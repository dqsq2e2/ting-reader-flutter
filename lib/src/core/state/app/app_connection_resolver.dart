part of '../app_state.dart';

/// Owns direct-server discovery, redirect caching and probe HTTP clients.
/// It never changes account credentials or the selected application session.
class _AppConnectionResolver {
  _AppConnectionResolver({
    required SharedPreferences? Function() preferences,
    required this.textForLocale,
    bool Function()? preferLocalServer,
    Future<bool?> Function(String serverUrl)? sameSubnetChecker,
    required VoidCallback onChanged,
  })  : _preferences = preferences,
        _preferLocalServer = preferLocalServer,
        _sameSubnetChecker = sameSubnetChecker ?? isServerOnCurrentIpv4Subnet,
        _onChanged = onChanged;

  final SharedPreferences? Function() _preferences;
  final String Function(String, String) textForLocale;
  final bool Function()? _preferLocalServer;
  final Future<bool?> Function(String serverUrl) _sameSubnetChecker;
  final VoidCallback _onChanged;
  SharedPreferences? get _prefs => _preferences();
  Map<String, String> _redirectCache = {};
  final Map<Dio, CancelToken> _activeProbes = {};
  RedirectResolution? lastRedirectResolution;
  bool resolvingRedirect = false;
  bool _disposed = false;

  void _checkActive() {
    if (_disposed) throw const _StartupCancelled();
  }

  void dispose() {
    _disposed = true;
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

    final plan = await _serverCandidatesPlan(
      server: server,
      localServer: localServer,
    );
    checkCancelled();
    if (plan.candidates.isEmpty) {
      throw StateError(textForLocale(
        '请填写广域网地址或局域网地址',
        'Enter a WAN or LAN server address',
      ));
    }

    resolvingRedirect = true;
    _onChanged();
    try {
      for (final entry in plan.candidates) {
        checkCancelled();
        final resolution = await _resolveReachableServerUrl(
          entry.url,
          force: force,
          quick: quick || entry.fastProbe,
          fastLanProbe: entry.fastProbe,
          cancelToken: cancelToken,
        );
        checkCancelled();
        if (resolution != null) {
          lastRedirectResolution = resolution;
          return resolution;
        }
      }
      throw StateError(textForLocale(
        '无法连接服务器',
        'Unable to connect to server',
      ));
    } finally {
      resolvingRedirect = false;
      _onChanged();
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

  Future<({List<({String url, bool fastProbe})> candidates})>
      _serverCandidatesPlan({
    required String server,
    required String localServer,
  }) async {
    final wideArea = _normalizeOptionalServerUrl(server);
    final localArea = _normalizeOptionalServerUrl(localServer);
    if (localArea.isEmpty) {
      return (
        candidates: wideArea.isEmpty
            ? const <({String url, bool fastProbe})>[]
            : [(url: wideArea, fastProbe: false)]
      );
    }
    if (wideArea.isEmpty) {
      return (candidates: [(url: localArea, fastProbe: false)]);
    }
    if (wideArea == localArea) {
      return (candidates: [(url: localArea, fastProbe: false)]);
    }

    final sameSubnet = await _sameSubnetChecker(localArea);
    if (sameSubnet == false) {
      if (_preferLocalServer?.call() ?? false) {
        // Cross-subnet VPN / routed LAN: probe LAN briefly first, then fall back to WAN.
        return (
          candidates: [
            (url: localArea, fastProbe: true),
            (url: wideArea, fastProbe: false),
          ]
        );
      }
      return (
        candidates: [
          (url: wideArea, fastProbe: false),
          (url: localArea, fastProbe: false),
        ]
      );
    }
    return (
      candidates: [
        (url: localArea, fastProbe: false),
        (url: wideArea, fastProbe: false),
      ]
    );
  }

  String _normalizeOptionalServerUrl(String input) {
    final trimmed = input.trim();
    return trimmed.isEmpty ? '' : ApiClient.normalizeServerUrl(trimmed);
  }

  Future<RedirectResolution?> _resolveReachableServerUrl(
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
        _redirectCache[normalizedSource] = resolved;
        await _saveRedirectCache();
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

      _redirectCache.remove(normalizedSource);
      await _saveRedirectCache();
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
    _redirectCache[normalizedSource] = resolved;
    await _saveRedirectCache();
    return RedirectResolution(
      sourceUrl: normalizedSource,
      resolvedUrl: resolved,
      fromCache: false,
    );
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
        ? const Duration(milliseconds: 1800)
        : (quick ? const Duration(seconds: 3) : const Duration(seconds: 8));
    final receiveTimeout = fastLanProbe
        ? const Duration(milliseconds: 2500)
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
