part of '../app_state.dart';

/// Owns direct-server discovery, redirect caching and probe HTTP clients.
/// It never changes account credentials or the selected application session.
class _AppConnectionResolver {
  _AppConnectionResolver({
    required SharedPreferences? Function() preferences,
    required this.textForLocale,
    required VoidCallback onChanged,
  })  : _preferences = preferences,
        _onChanged = onChanged;

  static const Duration defaultLanPreferenceGraceWindow =
      Duration(milliseconds: 450);

  final SharedPreferences? Function() _preferences;
  final String Function(String, String) textForLocale;
  final VoidCallback _onChanged;
  SharedPreferences? get _prefs => _preferences();
  Map<String, String> _redirectCache = {};
  final Map<Dio, CancelToken> _activeProbes = {};
  final Set<VoidCallback> _activeRaceDisposers = {};
  RedirectResolution? lastRedirectResolution;
  bool resolvingRedirect = false;
  bool _disposed = false;

  @visibleForTesting
  Duration lanPreferenceGraceWindow = defaultLanPreferenceGraceWindow;

  void _checkActive() {
    if (_disposed) throw const _StartupCancelled();
  }

  void dispose() {
    _disposed = true;
    for (final cancelRace in List<VoidCallback>.of(_activeRaceDisposers)) {
      cancelRace();
    }
    _activeRaceDisposers.clear();
    for (final entry in _activeProbes.entries) {
      final token = entry.value;
      if (!token.isCancelled) token.cancel('Server discovery disposed');
      entry.key.close(force: true);
    }
    _activeProbes.clear();
    _redirectCache.clear();
  }

  Future<RedirectResolution> resolveServerUrl(
    String source, {
    bool force = false,
  }) async {
    final normalizedSource = ApiClient.normalizeServerUrl(source);
    _checkActive();
    final cached = _redirectCache[normalizedSource];
    if (!force && cached != null) {
      final result = RedirectResolution(
        sourceUrl: normalizedSource,
        resolvedUrl: cached,
        fromCache: true,
      );
      lastRedirectResolution = result;
      _onChanged();
      return result;
    }

    resolvingRedirect = true;
    _onChanged();
    try {
      final resolved = await _probeRedirectTarget(normalizedSource);
      _checkActive();
      if (resolved == null) {
        throw StateError(textForLocale(
          '无法连接服务器',
          'Unable to connect to server',
        ));
      }
      _redirectCache[normalizedSource] = resolved;
      await _saveRedirectCache();
      final result = RedirectResolution(
        sourceUrl: normalizedSource,
        resolvedUrl: resolved,
        fromCache: false,
      );
      lastRedirectResolution = result;
      return result;
    } finally {
      resolvingRedirect = false;
      _onChanged();
    }
  }

  Future<RedirectResolution> resolveBestServerUrl({
    required String server,
    required String localServer,
    bool force = false,
    bool quick = false,
    CancelToken? cancelToken,
  }) async {
    _checkActive();
    void checkCancelled() {
      _checkActive();
      if (cancelToken?.isCancelled ?? false) {
        throw const _StartupCancelled();
      }
    }

    final wideArea = _normalizeOptionalServerUrl(server);
    final localArea = _normalizeOptionalServerUrl(localServer);
    if (wideArea.isEmpty && localArea.isEmpty) {
      throw StateError(textForLocale(
        '请填写广域网地址或局域网地址',
        'Enter a WAN or LAN server address',
      ));
    }

    resolvingRedirect = true;
    _onChanged();
    try {
      if (localArea.isEmpty || wideArea.isEmpty || localArea == wideArea) {
        final singleUrl = localArea.isNotEmpty ? localArea : wideArea;
        final resolution = await _resolveReachableServerUrl(
          singleUrl,
          force: force,
          quick: quick,
          cancelToken: cancelToken,
        );
        checkCancelled();
        if (resolution == null) {
          throw StateError(textForLocale(
            '无法连接服务器',
            'Unable to connect to server',
          ));
        }
        lastRedirectResolution = resolution;
        return resolution;
      }

      final resolution = await _raceLocalAndWideArea(
        localArea: localArea,
        wideArea: wideArea,
        force: force,
        quick: quick,
        cancelToken: cancelToken,
      );
      checkCancelled();
      lastRedirectResolution = resolution;
      return resolution;
    } finally {
      resolvingRedirect = false;
      _onChanged();
    }
  }

  /// Concurrently probes both LAN and WAN addresses so LAN is automatically
  /// selected whenever reachable (including cross-subnet VPN / routed LAN),
  /// while falling back rapidly to WAN when outside the local network.
  ///
  /// - If LAN succeeds first (at any time), LAN wins immediately and cancels WAN.
  /// - If WAN succeeds while LAN is still in-flight, WAN waits up to
  ///   [lanPreferenceGraceWindow] to let a slightly slower LAN/VPN reply win;
  ///   once LAN fails or the grace window expires, WAN wins and cancels LAN.
  /// - If one probe fails, the other continues uninterrupted to its full timeout.
  Future<RedirectResolution> _raceLocalAndWideArea({
    required String localArea,
    required String wideArea,
    required bool force,
    required bool quick,
    CancelToken? cancelToken,
  }) async {
    _checkActive();
    if (cancelToken?.isCancelled ?? false) {
      throw const _StartupCancelled();
    }

    final lanToken = CancelToken();
    final wanToken = CancelToken();
    final completer = Completer<RedirectResolution>();
    var lanDone = false;
    var wanDone = false;
    RedirectResolution? wanResult;
    Timer? graceTimer;

    void cancelTokenSafely(CancelToken token, String reason) {
      if (!token.isCancelled) token.cancel(reason);
    }

    void finishWithWinner(RedirectResolution winner, CancelToken loserToken) {
      if (completer.isCompleted) return;
      graceTimer?.cancel();
      graceTimer = null;
      cancelTokenSafely(loserToken, 'Alternative server route succeeded');
      completer.complete(winner);
    }

    void finishWithError(Object error) {
      if (completer.isCompleted) return;
      graceTimer?.cancel();
      graceTimer = null;
      cancelTokenSafely(lanToken, 'Server discovery ended');
      cancelTokenSafely(wanToken, 'Server discovery ended');
      completer.completeError(error);
    }

    void cancelRace() {
      finishWithError(const _StartupCancelled());
    }

    _activeRaceDisposers.add(cancelRace);
    cancelToken?.whenCancel.then((_) => cancelRace());

    Future<void> runLan() async {
      try {
        final result = await _probeReachableServerUrl(
          localArea,
          force: force,
          quick: quick,
          fastLanProbe: true,
          cancelToken: lanToken,
        );
        lanDone = true;
        if (completer.isCompleted || _disposed) return;
        if (result != null) {
          finishWithWinner(result, wanToken);
          return;
        }
        if (wanResult != null) {
          finishWithWinner(wanResult!, lanToken);
        } else if (wanDone) {
          finishWithError(StateError(textForLocale(
            '无法连接服务器',
            'Unable to connect to server',
          )));
        }
      } on _StartupCancelled {
        lanDone = true;
      } on DioException catch (error) {
        lanDone = true;
        if (CancelToken.isCancel(error)) {
          if ((cancelToken?.isCancelled ?? false) || _disposed) {
            cancelRace();
          }
          return;
        }
        if (!completer.isCompleted && !_disposed) {
          if (wanResult != null) {
            finishWithWinner(wanResult!, lanToken);
          } else if (wanDone) {
            finishWithError(StateError(textForLocale(
              '无法连接服务器',
              'Unable to connect to server',
            )));
          }
        }
      } catch (_) {
        lanDone = true;
        if (!completer.isCompleted && !_disposed) {
          if (wanResult != null) {
            finishWithWinner(wanResult!, lanToken);
          } else if (wanDone) {
            finishWithError(StateError(textForLocale(
              '无法连接服务器',
              'Unable to connect to server',
            )));
          }
        }
      }
    }

    Future<void> runWan() async {
      try {
        final result = await _probeReachableServerUrl(
          wideArea,
          force: force,
          quick: quick,
          fastLanProbe: false,
          cancelToken: wanToken,
        );
        wanDone = true;
        if (completer.isCompleted || _disposed) return;
        if (result != null) {
          wanResult = result;
          if (lanDone) {
            finishWithWinner(result, lanToken);
          } else if (lanPreferenceGraceWindow <= Duration.zero) {
            finishWithWinner(result, lanToken);
          } else {
            graceTimer ??= Timer(lanPreferenceGraceWindow, () {
              if (!completer.isCompleted && !_disposed) {
                finishWithWinner(result, lanToken);
              }
            });
          }
          return;
        }
        if (lanDone) {
          finishWithError(StateError(textForLocale(
            '无法连接服务器',
            'Unable to connect to server',
          )));
        }
      } on _StartupCancelled {
        wanDone = true;
      } on DioException catch (error) {
        wanDone = true;
        if (CancelToken.isCancel(error)) {
          if ((cancelToken?.isCancelled ?? false) || _disposed) {
            cancelRace();
          }
          return;
        }
        if (!completer.isCompleted && !_disposed && lanDone) {
          finishWithError(StateError(textForLocale(
            '无法连接服务器',
            'Unable to connect to server',
          )));
        }
      } catch (_) {
        wanDone = true;
        if (!completer.isCompleted && !_disposed && lanDone) {
          finishWithError(StateError(textForLocale(
            '无法连接服务器',
            'Unable to connect to server',
          )));
        }
      }
    }

    unawaited(runLan());
    unawaited(runWan());

    try {
      final winner = await completer.future;
      if (_disposed || (cancelToken?.isCancelled ?? false)) {
        throw const _StartupCancelled();
      }
      _redirectCache[winner.sourceUrl] = winner.resolvedUrl;
      await _saveRedirectCache();
      return winner;
    } finally {
      graceTimer?.cancel();
      _activeRaceDisposers.remove(cancelRace);
      cancelTokenSafely(lanToken, 'Server discovery finished');
      cancelTokenSafely(wanToken, 'Server discovery finished');
    }
  }

  void _loadRedirectCache() {
    final raw = _prefs?.getString('redirect_cache');
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _redirectCache = decoded.map(
          (key, value) => MapEntry(key.toString(), value.toString()),
        );
      }
    } catch (_) {
      _redirectCache = {};
    }
  }

  Future<void> _saveRedirectCache() async {
    await _prefs?.setString('redirect_cache', jsonEncode(_redirectCache));
  }

  String _normalizeOptionalServerUrl(String input) {
    final trimmed = input.trim();
    return trimmed.isEmpty ? '' : ApiClient.normalizeServerUrl(trimmed);
  }

  /// Probes [normalizedSource] (falling back to cached redirect target when
  /// applicable) without mutating [_redirectCache], safe for concurrent races.
  Future<RedirectResolution?> _probeReachableServerUrl(
    String normalizedSource, {
    required bool force,
    bool quick = false,
    bool fastLanProbe = false,
    CancelToken? cancelToken,
  }) async {
    void checkCancelled() {
      _checkActive();
      if (cancelToken?.isCancelled ?? false) {
        throw const _StartupCancelled();
      }
    }

    if (normalizedSource.isEmpty) return null;

    final cached = _redirectCache[normalizedSource];
    if (!force && cached != null && cached.isNotEmpty) {
      final resolved = await _probeRedirectTarget(
        normalizedSource,
        quick: quick,
        fastLanProbe: fastLanProbe,
        cancelToken: cancelToken,
      );
      checkCancelled();
      if (resolved != null) {
        return RedirectResolution(
          sourceUrl: normalizedSource,
          resolvedUrl: resolved,
          fromCache: resolved == cached,
        );
      }

      if (cached != normalizedSource) {
        final reachable = await _probeRedirectTarget(
          cached,
          quick: quick,
          fastLanProbe: fastLanProbe,
          cancelToken: cancelToken,
        );
        checkCancelled();
        if (reachable != null) {
          return RedirectResolution(
            sourceUrl: normalizedSource,
            resolvedUrl: cached,
            fromCache: true,
          );
        }
      }

      return null;
    }

    final resolved = await _probeRedirectTarget(
      normalizedSource,
      quick: quick,
      fastLanProbe: fastLanProbe,
      cancelToken: cancelToken,
    );
    checkCancelled();
    if (resolved == null) return null;
    return RedirectResolution(
      sourceUrl: normalizedSource,
      resolvedUrl: resolved,
      fromCache: false,
    );
  }

  Future<RedirectResolution?> _resolveReachableServerUrl(
    String normalizedSource, {
    required bool force,
    bool quick = false,
    bool fastLanProbe = false,
    CancelToken? cancelToken,
  }) async {
    final result = await _probeReachableServerUrl(
      normalizedSource,
      force: force,
      quick: quick,
      fastLanProbe: fastLanProbe,
      cancelToken: cancelToken,
    );
    if (result != null) {
      _redirectCache[result.sourceUrl] = result.resolvedUrl;
      await _saveRedirectCache();
      return result;
    }
    if (!force && _redirectCache.remove(normalizedSource) != null) {
      await _saveRedirectCache();
    }
    return null;
  }

  Future<String?> _probeRedirectTarget(
    String sourceUrl, {
    bool quick = false,
    bool fastLanProbe = false,
    CancelToken? cancelToken,
  }) async {
    _checkActive();
    if (cancelToken?.isCancelled ?? false) {
      throw const _StartupCancelled();
    }
    final connectTimeout = fastLanProbe
        ? (quick
            ? const Duration(milliseconds: 2000)
            : const Duration(milliseconds: 2500))
        : (quick ? const Duration(seconds: 3) : const Duration(seconds: 8));
    final receiveTimeout = fastLanProbe
        ? (quick
            ? const Duration(milliseconds: 3000)
            : const Duration(milliseconds: 3500))
        : (quick ? const Duration(seconds: 4) : const Duration(seconds: 12));
    final dio = Dio(
      BaseOptions(
        connectTimeout: connectTimeout,
        receiveTimeout: receiveTimeout,
        followRedirects: true,
        maxRedirects: 8,
        validateStatus: (_) => true,
      ),
    );

    final probeToken = cancelToken ?? CancelToken();
    _activeProbes[dio] = probeToken;
    try {
      for (final path in ['/api/health', '/api/me']) {
        try {
          final response = await dio.getUri<dynamic>(
            Uri.parse('$sourceUrl$path'),
            options: Options(responseType: ResponseType.plain),
            cancelToken: probeToken,
          );
          if (_isBackendProbeResponse(path, response)) {
            return ApiClient.originFromUri(response.realUri);
          }
        } on DioException catch (error) {
          if (CancelToken.isCancel(error)) rethrow;
          // Transport/connection failures mean the host or port is unreachable;
          // probing a second path on the same origin would only double the wait.
          if (_isTransportFailure(error)) return null;
          // Try the next probe path.
        } catch (_) {
          // Try the next probe path.
        }
      }
    } finally {
      _activeProbes.remove(dio);
      dio.close(force: true);
    }

    return null;
  }

  bool _isTransportFailure(DioException error) {
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.connectionError ||
      DioExceptionType.badCertificate =>
        true,
      _ => false,
    };
  }

  bool _isBackendProbeResponse(String path, Response<dynamic> response) {
    final status = response.statusCode ?? 0;
    if (path == '/api/health') {
      if (status < 200 || status >= 300) return false;
      final data = response.data;
      if (data is Map) {
        return data['status']?.toString().toLowerCase() == 'healthy';
      }
      final text = data?.toString() ?? '';
      return text.contains('"status"') && text.contains('healthy');
    }
    return status == 401 || status == 403;
  }
}
