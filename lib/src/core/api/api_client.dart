import 'dart:convert';

import 'package:dio/dio.dart';

import 'api_http_adapter.dart';

class ApiClient {
  ApiClient() {
    _dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 30),
        followRedirects: false,
        maxRedirects: 0,
        headers: {'Content-Type': 'application/json'},
      ),
    );
    configureApiHttpAdapter(
      _dio,
      allowBadCertificate: () => allowBadCertificate?.call() ?? false,
    );
  }

  late final Dio _dio;
  String _baseUrl = 'http://localhost:3000';
  String? _token;
  String? _cookie;
  int _authRevision = 0;
  Map<String, String> _clientHeaders = const {};
  Map<String, String> _gatewayExtraHeaders = const {};
  String _languageCode = 'zh';
  final Map<String, Future<Response<dynamic>>> _inFlightMutations = {};
  int _mutationSequence = 0;
  Future<String?> Function(String failedBaseUrl, CancelToken? cancelToken)?
      recoverBaseUrl;
  bool Function()? isGatewaySession;
  bool Function()? allowBadCertificate;
  Future<bool> Function()? onGatewaySessionExpired;
  // 直连会话恢复回调和请求身份。
  // 来源 sliencio/ting-reader-flutter@94ea593
  Future<bool> Function()? onSessionExpired;
  String Function()? sessionIdentity;

  String get baseUrl => _baseUrl;
  String? get token => _token;
  String? get cookie => _cookie;
  int get authRevision => _authRevision;
  Map<String, String> get clientHeaders => _clientHeaders;
  bool get hasGatewayCredentials =>
      (_cookie?.isNotEmpty ?? false) || _gatewayExtraHeaders.isNotEmpty;
  void close() => _dio.close(force: true);

  /// Headers required by native media clients as well as ordinary API calls.
  ///
  /// Unlike Dio, native audio backends do not share its default headers or
  /// cookie jar, so expose the complete authenticated set explicitly.
  Map<String, String> get authHeaders {
    final cookieValue = _cookie;
    final tokenValue = _token;
    final headers = <String, String>{
      'Accept-Language': _languageCode,
      ..._gatewayExtraHeaders,
      ..._clientHeaders,
    };
    if (tokenValue != null && tokenValue.isNotEmpty) {
      headers['Authorization'] = 'Bearer $tokenValue';
    }
    if (cookieValue != null && cookieValue.isNotEmpty) {
      headers['Cookie'] = cookieValue;
    }
    return Map.unmodifiable(headers);
  }

  void configure({required String baseUrl, String? token, String? cookie}) {
    final normalizedBaseUrl = normalizeServerUrl(baseUrl);
    if (_baseUrl != normalizedBaseUrl || _token != token || _cookie != cookie) {
      _authRevision++;
    }
    _baseUrl = normalizedBaseUrl;
    _token = token;
    _cookie = cookie;
    _dio.options.baseUrl = _baseUrl;
  }

  void setClientHeaders(Map<String, String> headers) {
    _clientHeaders = Map.unmodifiable(headers);
  }

  /// 网关层的附加请求头（如飞牛「访问码」的 `x-access-code` /
  /// `x-access-source`）。与 token/cookie 解耦：路由切换、静默重登只换
  /// token/cookie，访问码头在整个网关会话期间保持不变。
  /// 同时作用于 Dio 请求与原生媒体请求（[authHeaders]）。
  void setGatewayExtraHeaders(Map<String, String> headers) {
    _gatewayExtraHeaders = Map.unmodifiable(headers);
  }

  void setLanguage(String languageCode) {
    _languageCode = languageCode.toLowerCase().startsWith('en') ? 'en' : 'zh';
  }

  static String normalizeServerUrl(String input) {
    var value = input.trim();
    if (value.isEmpty) return 'http://localhost:3000';
    if (!value.startsWith(RegExp(r'https?://', caseSensitive: false))) {
      value = 'http://$value';
    }
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  /// Returns an HTTP(S) origin while preserving IPv6 address brackets.
  static String originFromUri(Uri uri) {
    if ((uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      throw FormatException('Invalid HTTP server URI: $uri');
    }
    return uri.origin;
  }

  Future<Response<dynamic>> get(
    String path, {
    Map<String, dynamic>? params,
    CancelToken? cancelToken,
  }) {
    return _send(
      () => _dio.get<dynamic>(
        path,
        queryParameters: params,
        options: _authOptions(),
        cancelToken: cancelToken,
      ),
      cancelToken: cancelToken,
    );
  }

  /// A null response means the server did not mark this as a resolver response.
  /// A response with a null URL uses the server's media proxy.
  Future<({Uri? url})?> resolveSourceAudio(
    String chapterId, {
    required CancelToken cancelToken,
  }) async {
    try {
      final response = await _dio.get<ResponseBody>(
        '/api/stream/${Uri.encodeComponent(chapterId)}',
        queryParameters: {'resolve_source': true},
        options: Options(
          headers: {...authHeaders, 'Accept': 'application/json'},
          followRedirects: false,
          receiveTimeout: const Duration(seconds: 35),
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
        ),
        cancelToken: cancelToken,
      );
      if (response.headers.value('x-ting-source-resolve') != '1') return null;

      final contentType = response.headers
          .value(Headers.contentTypeHeader)
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      final body = response.data;
      Object? result;
      if (contentType == 'application/json' && body != null) {
        final bytes = <int>[];
        await for (final chunk in body.stream) {
          if (bytes.length + chunk.length > 16 * 1024) {
            throw const FormatException('Source resolution response too large');
          }
          bytes.addAll(chunk);
        }
        result = jsonDecode(utf8.decode(bytes));
      }

      final status = response.statusCode;
      if (status != 200) {
        throw DioException.badResponse(
          statusCode: status ?? 0,
          requestOptions: response.requestOptions,
          response: Response(
            requestOptions: response.requestOptions,
            statusCode: status,
            headers: response.headers,
            data: result,
          ),
        );
      }

      if (result is! Map || !result.containsKey('url')) {
        throw const FormatException('Invalid source resolution response');
      }
      final rawUrl = result['url'];
      if (rawUrl == null) return (url: null);
      final uri = rawUrl is String ? Uri.tryParse(rawUrl) : null;
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        throw const FormatException('Invalid resolved audio URL');
      }
      return (url: uri);
    } on DioException catch (failure) {
      if (CancelToken.isCancel(failure)) return null;
      rethrow;
    } finally {
      // Older servers may send audio rather than JSON. Close the response as
      // soon as its headers identify it, without draining the body.
      cancelToken.cancel();
    }
  }

  /// Fetch a text asset from an absolute URL with the same credentials as API
  /// requests. Plugin UI HTML is an API asset, not an SPA fallback, so callers
  /// need a plain-text response and must not rely on the WebView's document
  /// navigation semantics.
  Future<Response<dynamic>> getTextUri(
    Uri uri, {
    String accept = 'text/html,application/xhtml+xml',
  }) {
    return _send(
      () => _dio.getUri<dynamic>(
        uri,
        options: Options(
          // Decode plugin documents explicitly in the caller. Some plugin
          // responses omit charset even though their files are UTF-8.
          responseType: ResponseType.bytes,
          headers: {
            'Accept': accept,
            ...authHeaders,
          },
        ),
      ),
    );
  }

  Future<Response<dynamic>> getBytes(String url, {CancelToken? cancelToken}) {
    final cancellation = cancelToken ?? CancelToken();
    return _send(
        () => _dio.get<dynamic>(url, cancelToken: cancellation,
                onReceiveProgress: (received, total) {
              if (received > 8 * 1024 * 1024 || total > 8 * 1024 * 1024) {
                cancellation.cancel('Cover too large');
              }
            },
                options: Options(
                    responseType: ResponseType.bytes, headers: authHeaders)),
        cancelToken: cancellation);
  }

  /// Downloads a binary response (such as a SQLite database backup) without the
  /// 8 MiB cover-art cap, preserving authentication and gateway recovery.
  Future<Response<dynamic>> downloadBytes(
    String path, {
    Duration? receiveTimeout,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) {
    return _send(
      () => _dio.get<dynamic>(
        path,
        cancelToken: cancelToken,
        onReceiveProgress: onReceiveProgress,
        options: Options(
          responseType: ResponseType.bytes,
          headers: authHeaders,
          receiveTimeout: receiveTimeout,
        ),
      ),
      cancelToken: cancelToken,
    );
  }

  Future<Response<dynamic>> uploadFormData(
    String path, {
    required FormData data,
    CancelToken? cancelToken,
    Duration? sendTimeout,
    Duration? receiveTimeout,
    ProgressCallback? onSendProgress,
  }) {
    final idempotencyKey = _idempotencyKey();
    return _send(
      () => _dio.post<dynamic>(
        path,
        data: data.clone(),
        cancelToken: cancelToken,
        onSendProgress: onSendProgress,
        options: _authOptions(
          idempotencyKey: idempotencyKey,
          sendTimeout: sendTimeout,
          receiveTimeout: receiveTimeout,
          isMultipart: true,
        ),
      ),
      cancelToken: cancelToken,
    );
  }

  Future<Response<dynamic>> post(
    String path, {
    Object? data,
    Map<String, dynamic>? params,
    CancelToken? cancelToken,
    Duration? receiveTimeout,
  }) {
    final idempotencyKey = _idempotencyKey();
    return _sendMutation(
      'POST',
      path,
      data: data,
      params: params,
      cancelToken: cancelToken,
      () => _dio.post<dynamic>(
        path,
        data: data is FormData ? data.clone() : data,
        queryParameters: params,
        cancelToken: cancelToken,
        options: _authOptions(
          idempotencyKey: idempotencyKey,
          receiveTimeout: receiveTimeout,
          isMultipart: data is FormData,
        ),
      ),
    );
  }

  Future<Response<dynamic>> put(String path,
      {Object? data, CancelToken? cancelToken}) {
    final idempotencyKey = _idempotencyKey();
    return _sendMutation(
      'PUT',
      path,
      data: data,
      cancelToken: cancelToken,
      () => _dio.put<dynamic>(
        path,
        data: data,
        cancelToken: cancelToken,
        options: _authOptions(idempotencyKey: idempotencyKey),
      ),
    );
  }

  Future<Response<dynamic>> patch(String path,
      {Object? data, CancelToken? cancelToken}) {
    final idempotencyKey = _idempotencyKey();
    return _sendMutation(
      'PATCH',
      path,
      data: data,
      cancelToken: cancelToken,
      () => _dio.patch<dynamic>(
        path,
        data: data,
        cancelToken: cancelToken,
        options: _authOptions(idempotencyKey: idempotencyKey),
      ),
    );
  }

  Future<Response<dynamic>> delete(
    String path, {
    Object? data,
    Map<String, dynamic>? params,
    CancelToken? cancelToken,
  }) {
    final idempotencyKey = _idempotencyKey();
    return _sendMutation(
      'DELETE',
      path,
      data: data,
      params: params,
      cancelToken: cancelToken,
      () => _dio.delete<dynamic>(
        path,
        data: data,
        queryParameters: params,
        cancelToken: cancelToken,
        options: _authOptions(idempotencyKey: idempotencyKey),
      ),
    );
  }

  Future<Response<dynamic>> _sendMutation(
    String method,
    String path,
    Future<Response<dynamic>> Function() request, {
    Object? data,
    Map<String, dynamic>? params,
    CancelToken? cancelToken,
  }) {
    // Requests owned by separate cancellable operations must not share a
    // transport: disposing one page must not cancel another page's mutation.
    if (cancelToken != null || data is FormData || data is List<int>) {
      return _send(request, cancelToken: cancelToken);
    }
    final fingerprint = _mutationFingerprint(method, path, data, params);
    final existing = _inFlightMutations[fingerprint];
    if (existing != null) return existing;

    final future = _send(request).whenComplete(() {
      _inFlightMutations.remove(fingerprint);
    });
    _inFlightMutations[fingerprint] = future;
    return future;
  }

  String _mutationFingerprint(
    String method,
    String path,
    Object? data,
    Map<String, dynamic>? params,
  ) {
    return '$method|$_baseUrl|$_authRevision|${_stableEncode(authHeaders)}|$path|${_stableEncode(params)}|${_stableEncode(data)}';
  }

  String _idempotencyKey() {
    final now = DateTime.now();
    return '${now.microsecondsSinceEpoch}-${_mutationSequence++}';
  }

  String _stableEncode(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return '{${keys.map((key) => '$key:${_stableEncode(value[key])}').join(',')}}';
    }
    if (value is Iterable) {
      return '[${value.map(_stableEncode).join(',')}]';
    }
    try {
      return jsonEncode(value);
    } catch (_) {
      return value.toString();
    }
  }

  Future<Response<dynamic>> _send(
    Future<Response<dynamic>> Function() request, {
    bool retrying = false,
    bool authRetrying = false,
    CancelToken? cancelToken,
  }) async {
    var gatewaySessionExpiredNotified = false;
    final requestAuthRevision = _authRevision;
    // 直连会话失效检测与安全重试。
    // 来源 sliencio/ting-reader-flutter@94ea593
    final requestIdentity = sessionIdentity?.call() ?? _baseUrl;
    try {
      final response = await request();
      if (_isExpiredSessionResponse(response)) {
        gatewaySessionExpiredNotified = true;
        if (requestIdentity != (sessionIdentity?.call() ?? _baseUrl)) {
          throw DioException(
              requestOptions: response.requestOptions,
              response: response,
              type: DioExceptionType.badResponse,
              message: '会话已切换，取消旧请求');
        }
        if (!authRetrying && requestAuthRevision != _authRevision) {
          return await _send(
            request,
            retrying: retrying,
            authRetrying: true,
            cancelToken: cancelToken,
          );
        }
        final recovered = !authRetrying && await _notifySessionExpired();
        if (recovered &&
            requestIdentity == (sessionIdentity?.call() ?? _baseUrl) &&
            !(cancelToken?.isCancelled ?? false)) {
          return await _send(
            request,
            retrying: retrying,
            authRetrying: true,
            cancelToken: cancelToken,
          );
        }
        throw DioException(
          requestOptions: response.requestOptions,
          response: response,
          type: DioExceptionType.badResponse,
          message: 'Gateway session returned invalid token',
        );
      }
      if (_isHtmlFallbackForApi(response)) {
        throw DioException(
          requestOptions: response.requestOptions,
          response: response,
          type: DioExceptionType.badResponse,
          message: 'API endpoint returned an HTML page',
        );
      }
      return response;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      if (!gatewaySessionExpiredNotified &&
          _isExpiredSessionResponse(error.response)) {
        gatewaySessionExpiredNotified = true;
        if (requestIdentity != (sessionIdentity?.call() ?? _baseUrl)) rethrow;
        if (!authRetrying && requestAuthRevision != _authRevision) {
          return await _send(
            request,
            retrying: retrying,
            authRetrying: true,
            cancelToken: cancelToken,
          );
        }
        final recovered = !authRetrying && await _notifySessionExpired();
        if (recovered &&
            requestIdentity == (sessionIdentity?.call() ?? _baseUrl) &&
            !(cancelToken?.isCancelled ?? false)) {
          return await _send(
            request,
            retrying: retrying,
            authRetrying: true,
            cancelToken: cancelToken,
          );
        }
      }
      final recover = recoverBaseUrl;
      if (retrying || !_shouldTryRecover(error) || recover == null) {
        rethrow;
      }

      final recovered = await recover(_baseUrl, cancelToken);
      if (cancelToken?.isCancelled ?? false) {
        throw DioException(
          requestOptions: error.requestOptions,
          type: DioExceptionType.cancel,
          message: 'Request cancelled',
        );
      }
      if (recovered == null || recovered.isEmpty) rethrow;
      configure(baseUrl: recovered, token: _token, cookie: _cookie);
      return await _send(
        request,
        retrying: true,
        authRetrying: authRetrying,
        cancelToken: cancelToken,
      );
    }
  }

  // 直连会话失效回调及响应判断。
  // 来源 sliencio/ting-reader-flutter@94ea593
  Future<bool> _notifySessionExpired() async {
    final handler = (isGatewaySession?.call() ?? false)
        ? onGatewaySessionExpired
        : onSessionExpired;
    if (handler == null) return false;
    try {
      return await handler();
    } catch (_) {
      // Session detection must not hide the original API response.
      return false;
    }
  }

  bool _isExpiredSessionResponse(Response<dynamic>? response) {
    if (isGatewaySession?.call() ?? false) {
      return _isExpiredGatewaySessionResponse(response);
    }
    if (response?.statusCode != 401 || (_token?.isEmpty ?? true)) return false;
    final uri = response!.requestOptions.uri;
    final base = Uri.tryParse(_baseUrl);
    if (base == null || uri.origin != base.origin) return false;
    final prefix = base.path.replaceFirst(RegExp(r'/$'), '');
    if (prefix.isNotEmpty && !uri.path.startsWith('$prefix/')) return false;
    return !uri.path.contains('/api/auth/');
  }

  bool _isExpiredGatewaySessionResponse(Response<dynamic>? response) {
    if (response == null) return false;
    if (!(isGatewaySession?.call() ?? false)) return false;
    final path = response.requestOptions.uri.path;
    if (path.endsWith('/api/auth/login') ||
        path.endsWith('/api/auth/token-login')) {
      return false;
    }

    final status = response.statusCode;
    if (status == 401) return true;
    if (status != null && status >= 300 && status < 400) return true;
    if (isInvalidGatewayTokenPayload(response.data)) return true;

    // Expired fnOS cookies may return the gateway login/SPA HTML with HTTP
    // 200. API endpoints never legitimately return HTML apart from the plugin
    // document routes explicitly exempted by [_isHtmlFallbackForApi].
    return _isHtmlFallbackForApi(response);
  }

  /// Whether a gateway response explicitly reports an expired fnOS session.
  ///
  /// fnOS Connect can report this condition with HTTP 200, so callers must not
  /// treat generic transport or progress-sync errors as a reason to re-login.
  static bool isInvalidGatewayTokenPayload(Object? payload) {
    if (payload is Map) {
      for (final key in const ['error', 'message', 'detail', 'code', 'type']) {
        if (_isInvalidTokenText(payload[key]?.toString())) return true;
      }
      return false;
    }
    if (payload is List<int>) {
      return _isInvalidTokenText(utf8.decode(payload, allowMalformed: true));
    }
    return _isInvalidTokenText(payload?.toString());
  }

  static bool _isInvalidTokenText(String? value) {
    var normalized =
        value?.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), ' ') ?? '';
    if (normalized.length >= 2 &&
        normalized.startsWith('"') &&
        normalized.endsWith('"')) {
      normalized = normalized.substring(1, normalized.length - 1).trim();
    }
    return normalized == 'invalid token' ||
        normalized == 'token is invalid' ||
        normalized == 'invalid fnos token';
  }

  bool _isHtmlFallbackForApi(Response<dynamic> response) {
    final path = response.requestOptions.uri.path;
    if (!path.contains('/api/')) return false;

    // Plugin UI documents are intentionally served as text/html from an API
    // asset route. They must not be mistaken for the application's SPA shell.
    if (path.contains('/api/v1/plugin-assets/') ||
        path.contains('/api/plugin-assets/')) {
      return false;
    }

    final contentType =
        response.headers.value(Headers.contentTypeHeader)?.toLowerCase() ?? '';
    if (contentType.contains('text/html')) return true;

    final body = response.data;
    if (body is! String) return false;
    final trimmed = body.trimLeft().toLowerCase();
    return trimmed.startsWith('<!doctype html') ||
        trimmed.startsWith('<html') ||
        trimmed.startsWith('<head');
  }

  bool _shouldTryRecover(DioException error) {
    final status = error.response?.statusCode;
    if (status == null) return true;
    return status == 502 || status == 503 || status == 504;
  }

  Options _authOptions({
    String? idempotencyKey,
    Duration? sendTimeout,
    Duration? receiveTimeout,
    bool isMultipart = false,
  }) {
    final cookieValue = _cookie;
    final tokenValue = _token;
    final headers = <String, dynamic>{
      if (!isMultipart) 'Content-Type': 'application/json',
      'Accept-Language': _languageCode,
      ..._gatewayExtraHeaders,
      ..._clientHeaders,
    };
    if (tokenValue != null && tokenValue.isNotEmpty) {
      headers['Authorization'] = 'Bearer $tokenValue';
    }
    if (cookieValue != null && cookieValue.isNotEmpty) {
      headers['Cookie'] = cookieValue;
    }
    if (idempotencyKey != null) {
      headers['Idempotency-Key'] = idempotencyKey;
    }
    return Options(
      headers: headers,
      sendTimeout: sendTimeout,
      receiveTimeout: receiveTimeout,
    );
  }
}
