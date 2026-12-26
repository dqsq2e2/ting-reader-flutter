import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_win_floating/webview_plugin.dart';

import '../../../core/auth/fn_access_code.dart';
import '../../../core/auth/fn_connect_client.dart';
import '../../../core/auth/fnos_gateway_auth.dart';
import '../../../core/state/app_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/external_links.dart';
import '../../../core/utils/locale.dart';
import '../../../shared/app_scope.dart';
import '../../../shared/common/common_widgets.dart';

enum FnosFolderAuthStatus { success, cancel, error }

class FnosFolderAuthResult {
  const FnosFolderAuthResult({
    required this.status,
    this.paths = const [],
    this.error,
  });

  final FnosFolderAuthStatus status;
  final List<String> paths;
  final String? error;

  bool get isSuccess => status == FnosFolderAuthStatus.success;
}

class FnosStorageEnvironment {
  const FnosStorageEnvironment({
    required this.fnosSharedAccess,
    this.fnosAppName,
  });

  static const unsupported = FnosStorageEnvironment(fnosSharedAccess: false);

  final bool fnosSharedAccess;
  final String? fnosAppName;

  bool get canAuthorize =>
      fnosSharedAccess &&
      (fnosAppName?.trim().isNotEmpty ?? false) &&
      fnosAppName?.trim().toLowerCase() != 'ting-reader-docker';

  factory FnosStorageEnvironment.fromJson(Map<String, dynamic> json) {
    final rawName = json['fnos_app_name']?.toString().trim();
    return FnosStorageEnvironment(
      fnosSharedAccess: json['fnos_shared_access'] == true,
      fnosAppName: rawName != null && rawName.isNotEmpty ? rawName : null,
    );
  }
}

class FnosFolderAuthHelper {
  const FnosFolderAuthHelper._();

  static const _sidebarGroups = 'myFiles,otherShare,external,favorites,storage';

  /// Only native fnOS unified gateway (`/app/ting-reader`) supports host
  /// `trim.file.sharedAccess`. Docker FPK (`/app/ting-reader-docker`) and
  /// direct / custom reverse proxy URLs must never display the auth controls.
  static bool isUnifiedGatewayUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      return false;
    }
    return FnosGateway.appPathFromUrl(trimmed) == FnosGateway.defaultAppPath;
  }

  static String createState() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static Uri? _gatewayOriginUri(String activeUrl) {
    if (!isUnifiedGatewayUrl(activeUrl)) return null;
    final uri = Uri.parse(activeUrl.trim());
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    );
  }

  static String _callbackPath(String appName) =>
      '/app/$appName/fnos-auth-callback';

  static Uri buildBootstrapUri(Uri authUri, {String? state}) => Uri(
        scheme: authUri.scheme,
        host: authUri.host,
        port: authUri.hasPort ? authUri.port : null,
        path: '/robots.txt',
        queryParameters: state != null && state.trim().isNotEmpty
            ? {'_tr_auth': state}
            : null,
      );

  static bool isBootstrapUri(Uri uri) =>
      uri.path.replaceAll(RegExp(r'/+$'), '') == '/robots.txt';

  static String _sanitizeCookieValue(String raw) =>
      raw.replaceAll(RegExp(r'[\r\n;]'), '').trim();

  /// 在同源轻量引导页（`/robots.txt`）上写入飞牛 Web SPA 所需的登录态，
  /// 随后跳转至 `/app-auth/*` 授权页：
  /// 1. 若服务器开启了访问码，先向 `/access_code_verify` 换取浏览器侧访问码 Cookie；
  /// 2. 写入 `localStorage['fnos-Secret']` 与 `os-keep-login`（供 WebSocket HMAC 签名）；
  /// 3. 同时写入新版飞牛（>= 1.2.0503 `ticket-cookie` 模式）读取的 `ost` / `osrt`
  ///    与旧版飞牛读取的 `fnos-token` / `fnos-long-token`，以及中继 `mode=relay`。
  static String buildSessionBootstrapScript({
    required Uri targetUri,
    String? token,
    String? secret,
    String? longToken,
    bool isRelay = false,
    String? accessCode,
  }) {
    final safeToken = _sanitizeCookieValue(token ?? '');
    final safeSecret = (secret ?? '').trim();
    final safeLongToken = _sanitizeCookieValue(longToken ?? '');
    final trimmedAccessCode = (accessCode ?? '').trim();
    final encodedAccessCode = trimmedAccessCode.isEmpty
        ? ''
        : base64.encode(utf8.encode(trimmedAccessCode));
    return '''
(async function() {
  var targetUrl = ${jsonEncode(targetUri.toString())};
  var accessCode = ${jsonEncode(encodedAccessCode)};
  var token = ${jsonEncode(safeToken)};
  var secret = ${jsonEncode(safeSecret)};
  var longToken = ${jsonEncode(safeLongToken)};
  var isRelay = ${isRelay ? 'true' : 'false'};
  try {
    if (accessCode) {
      await fetch('/access_code_verify', {
        method: 'GET',
        credentials: 'same-origin',
        headers: {
          'x-access-code': accessCode,
          'x-access-source': 'web'
        }
      }).catch(function() {});
    }
    if (secret) {
      try {
        window.localStorage.setItem('fnos-Secret', secret);
        window.localStorage.setItem('os-keep-login', '1');
      } catch (e) {}
    }
    if (token) {
      document.cookie = 'ost=' + token + '; path=/; SameSite=Lax';
      document.cookie = 'fnos-token=' + token + '; path=/; SameSite=Strict';
    }
    if (longToken) {
      document.cookie = 'osrt=' + longToken + '; path=/; SameSite=Lax';
      document.cookie = 'fnos-long-token=' + longToken + '; path=/; SameSite=Strict';
    }
    if (isRelay) {
      document.cookie = 'mode=relay; path=/';
    }
  } finally {
    window.location.replace(targetUrl);
  }
})();
''';
  }

  static Uri? buildPickSharedFileUri({
    required String activeUrl,
    required String appName,
    required String state,
  }) {
    final origin = _gatewayOriginUri(activeUrl);
    if (origin == null || appName.trim().isEmpty) return null;
    return origin.replace(
      path: '/app-auth/pick-shared-file',
      queryParameters: {
        'appName': appName.trim(),
        'redirectUri': _callbackPath(appName.trim()),
        'state': state,
        'sidebarGroup': _sidebarGroups,
      },
    );
  }

  static Uri? buildAuthorizeSharedFileUri({
    required String activeUrl,
    required String appName,
    required String path,
    required String state,
  }) {
    final origin = _gatewayOriginUri(activeUrl);
    if (origin == null || appName.trim().isEmpty || path.trim().isEmpty) {
      return null;
    }
    return origin.replace(
      path: '/app-auth/authorize-shared-file',
      queryParameters: {
        'appName': appName.trim(),
        'path': path.trim(),
        'redirectUri': _callbackPath(appName.trim()),
        'state': state,
      },
    );
  }

  static FnosFolderAuthResult? parseCallbackUri(
    Uri uri, {
    required String appName,
    required String expectedState,
  }) {
    final expectedPath = _callbackPath(appName.trim());
    final normalizedPath = uri.path.replaceAll(RegExp(r'/+$'), '');
    if (normalizedPath != expectedPath) {
      return null;
    }
    final returnedState = uri.queryParameters['state'];
    if (expectedState.isNotEmpty &&
        returnedState != null &&
        returnedState.isNotEmpty &&
        returnedState != expectedState) {
      return const FnosFolderAuthResult(
        status: FnosFolderAuthStatus.error,
        error: 'state_mismatch',
      );
    }

    final rawStatus =
        (uri.queryParameters['status'] ?? '').trim().toLowerCase();
    final status = switch (rawStatus) {
      'success' => FnosFolderAuthStatus.success,
      'cancel' => FnosFolderAuthStatus.cancel,
      _ => FnosFolderAuthStatus.error,
    };
    final paths = <String>[];
    for (final raw in uri.queryParametersAll['path'] ?? const <String>[]) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('[')) {
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is List) {
            for (final item in decoded) {
              if (item is String && item.trim().isNotEmpty) {
                paths.add(item.trim());
              }
            }
            continue;
          }
        } catch (_) {
          // Fall through to treat raw query value as a literal path.
        }
      }
      paths.add(trimmed);
    }
    return FnosFolderAuthResult(
      status: status,
      paths: paths,
      error: uri.queryParameters['error'],
    );
  }
}

Future<FnosStorageEnvironment> fetchFnosStorageEnvironment(
  AppState appState,
) async {
  if (!FnosFolderAuthHelper.isUnifiedGatewayUrl(appState.activeUrl)) {
    return FnosStorageEnvironment.unsupported;
  }
  try {
    final res = await appState.api.get('/api/storage/environment');
    if (res.data is Map) {
      return FnosStorageEnvironment.fromJson(
        Map<String, dynamic>.from(res.data as Map),
      );
    }
  } catch (_) {
    // Optional capability probe; fall back cleanly on older servers.
  }
  return FnosStorageEnvironment.unsupported;
}

Future<FnosFolderAuthResult?> showFnosFolderAuthDialog({
  required BuildContext context,
  required String appName,
  String? authorizePath,
}) async {
  final appState = AppScope.appOf(context);
  final state = FnosFolderAuthHelper.createState();
  final authUri = authorizePath != null && authorizePath.trim().isNotEmpty
      ? FnosFolderAuthHelper.buildAuthorizeSharedFileUri(
          activeUrl: appState.activeUrl,
          appName: appName,
          path: authorizePath,
          state: state,
        )
      : FnosFolderAuthHelper.buildPickSharedFileUri(
          activeUrl: appState.activeUrl,
          appName: appName,
          state: state,
        );
  if (authUri == null) return null;

  return showDialog<FnosFolderAuthResult>(
    context: context,
    barrierDismissible: true,
    builder: (context) => _FnosFolderAuthWebViewDialog(
      authUri: authUri,
      appName: appName,
      expectedState: state,
      title: authorizePath != null && authorizePath.trim().isNotEmpty
          ? context.localeText('飞牛重新授权目录', 'Re-authorize fnOS Folder')
          : context.localeText('飞牛目录授权', 'Authorize fnOS Folder'),
    ),
  );
}

class _FnosFolderAuthWebViewDialog extends StatefulWidget {
  const _FnosFolderAuthWebViewDialog({
    required this.authUri,
    required this.appName,
    required this.expectedState,
    required this.title,
  });

  final Uri authUri;
  final String appName;
  final String expectedState;
  final String title;

  @override
  State<_FnosFolderAuthWebViewDialog> createState() =>
      _FnosFolderAuthWebViewDialogState();
}

class _FnosFolderAuthWebViewDialogState
    extends State<_FnosFolderAuthWebViewDialog> {
  WebViewController? _controller;
  bool _loading = true;
  bool _unsupported = false;
  bool _completed = false;
  String? _error;
  bool _started = false;
  bool _bootstrapping = false;
  bool _bootstrapScriptSent = false;
  Timer? _bootstrapTimer;
  String? _sessionToken;
  String? _sessionSecret;
  String? _sessionLongToken;
  String? _accessCode;
  bool _isRelay = false;
  Map<String, String> _extraHeaders = const {};

  bool get _webViewSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows);

  @override
  void dispose() {
    _bootstrapTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _initWebView();
    }
  }

  Future<void> _fallbackLoadAuthUri(WebViewController controller) async {
    _bootstrapTimer?.cancel();
    if (!mounted || _completed || !_bootstrapping) return;
    _bootstrapping = false;
    await controller.loadRequest(
      widget.authUri,
      headers: _extraHeaders,
    );
  }

  Future<void> _initWebView() async {
    if (!_webViewSupported) {
      setState(() {
        _unsupported = true;
        _loading = false;
      });
      return;
    }

    try {
      final appState = AppScope.appOf(context);
      await appState.ensureGatewayWebSessionCredentials();
      if (!mounted) return;

      _sessionToken = FnConnectClient.tokenFromCookie(appState.gatewayCookie);
      _sessionSecret = appState.gatewaySecret?.trim();
      _sessionLongToken = appState.gatewayLongToken?.trim();
      _accessCode = appState.savedGatewayProfile?.fnAccessCode.trim();
      _isRelay = appState.fnConnectCurrentIsRelay;
      _extraHeaders = FnAccessCode.headers(_accessCode);

      final controller = defaultTargetPlatform == TargetPlatform.windows
          ? WebViewController.fromPlatformCreationParams(
              const WindowsWebViewControllerCreationParams(
                // Keep the native HWND surface active across dialog rebuilds.
                suspendDuringDeactive: false,
              ),
            )
          : WebViewController();

      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (_tryHandleCallbackUrl(request.url)) {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageStarted: (url) {
            if (_tryHandleCallbackUrl(url)) return;
            final uri = Uri.tryParse(url);
            if (_bootstrapping &&
                _bootstrapScriptSent &&
                uri != null &&
                (uri.scheme == 'http' || uri.scheme == 'https') &&
                !FnosFolderAuthHelper.isBootstrapUri(uri)) {
              _bootstrapTimer?.cancel();
            }
          },
          onUrlChange: (change) {
            final url = change.url;
            if (url != null) _tryHandleCallbackUrl(url);
          },
          onPageFinished: (url) {
            if (!mounted || _completed) return;
            final uri = Uri.tryParse(url);
            final isHttp =
                uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
            if (_bootstrapping) {
              if (!isHttp) return;
              if (!_bootstrapScriptSent &&
                  FnosFolderAuthHelper.isBootstrapUri(uri)) {
                _bootstrapScriptSent = true;
                _bootstrapTimer?.cancel();
                final script = FnosFolderAuthHelper.buildSessionBootstrapScript(
                  targetUri: widget.authUri,
                  token: _sessionToken,
                  secret: _sessionSecret,
                  longToken: _sessionLongToken,
                  isRelay: _isRelay,
                  accessCode: _accessCode,
                );
                controller.runJavaScript(script).catchError((_) {
                  _fallbackLoadAuthUri(controller);
                });
                return;
              }
              if (_bootstrapScriptSent &&
                  !FnosFolderAuthHelper.isBootstrapUri(uri)) {
                _bootstrapping = false;
                _bootstrapTimer?.cancel();
                setState(() => _loading = false);
              }
              return;
            }
            if (isHttp) {
              setState(() => _loading = false);
            }
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame != true || !mounted || _completed) return;
            if (_bootstrapping && !_bootstrapScriptSent) {
              _fallbackLoadAuthUri(controller);
              return;
            }
            setState(() {
              _loading = false;
              _error = error.description;
            });
          },
        ),
      );

      await _injectGatewayCookies(
        controller: controller,
        targetUri: widget.authUri,
        cookieHeader: appState.gatewayCookie,
        longToken: _sessionLongToken,
      );

      if (defaultTargetPlatform == TargetPlatform.windows &&
          controller.platform is WindowsPlatformWebViewController &&
          _extraHeaders.isNotEmpty) {
        await (controller.platform as WindowsPlatformWebViewController)
            .setRequestHeaders(widget.authUri, headers: _extraHeaders);
      }

      final shouldBootstrap = (_sessionToken?.isNotEmpty ?? false) ||
          (_sessionSecret?.isNotEmpty ?? false) ||
          (_accessCode?.isNotEmpty ?? false);

      if (!mounted) return;
      setState(() => _controller = controller);
      if (shouldBootstrap) {
        _bootstrapping = true;
        _bootstrapScriptSent = false;
        _bootstrapTimer?.cancel();
        _bootstrapTimer = Timer(const Duration(seconds: 6), () {
          _fallbackLoadAuthUri(controller);
        });
        await controller.loadRequest(
          FnosFolderAuthHelper.buildBootstrapUri(
            widget.authUri,
            state: widget.expectedState,
          ),
          headers: _extraHeaders,
        );
      } else {
        await controller.loadRequest(
          widget.authUri,
          headers: _extraHeaders,
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _injectGatewayCookies({
    required WebViewController controller,
    required Uri targetUri,
    required String? cookieHeader,
    String? longToken,
  }) async {
    final rawCookie = cookieHeader?.trim() ?? '';
    final trimmedLongToken = longToken?.trim() ?? '';
    if ((rawCookie.isEmpty && trimmedLongToken.isEmpty) ||
        targetUri.host.isEmpty) {
      return;
    }

    final windowsController = defaultTargetPlatform == TargetPlatform.windows &&
            controller.platform is WindowsPlatformWebViewController
        ? controller.platform as WindowsPlatformWebViewController
        : null;
    final cookieManager =
        windowsController == null ? WebViewCookieManager() : null;

    final pairs = <(String, String)>[];
    for (final pair in rawCookie.split(';')) {
      final separator = pair.indexOf('=');
      if (separator <= 0) continue;
      final name = pair.substring(0, separator).trim();
      final value = pair.substring(separator + 1).trim();
      if (name.isEmpty) continue;
      pairs.add((name, value));
      if (name.toLowerCase() == 'fnos-token' && value.isNotEmpty) {
        pairs.add(('ost', value));
      }
    }
    if (trimmedLongToken.isNotEmpty) {
      pairs.add(('osrt', trimmedLongToken));
      pairs.add(('fnos-long-token', trimmedLongToken));
    }

    // Android CookieManager 将 domain 作为 URL 写入 Host Cookie；
    // 必须同时写入精确 host（如 fnid.fnos.net）与中继父域，避免子域读不到 fnos-token。
    final domains = <String>{
      targetUri.host,
      FnosGateway.cookieDomainForHost(targetUri.host),
    };

    for (final domain in domains) {
      for (final (name, value) in pairs) {
        final cookie = WebViewCookie(
          name: name,
          value: value,
          domain: domain,
          path: '/',
        );
        if (windowsController != null) {
          await windowsController.setCookie(cookie);
        } else {
          await cookieManager?.setCookie(cookie);
        }
      }
    }
  }

  bool _tryHandleCallbackUrl(String rawUrl) {
    if (_completed) return true;
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return false;
    final result = FnosFolderAuthHelper.parseCallbackUri(
      uri,
      appName: widget.appName,
      expectedState: widget.expectedState,
    );
    if (result == null) return false;
    _completed = true;
    if (mounted) {
      Navigator.of(context).pop(result);
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final dialogWidth = (size.width * 0.92).clamp(320.0, 760.0);
    final dialogHeight = (size.height * 0.84).clamp(420.0, 680.0);

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
              child: Row(
                children: [
                  const Icon(
                    Icons.verified_user_outlined,
                    color: AppColors.primary600,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: context.localeText('关闭', 'Close'),
                    onPressed: () => Navigator.of(context).pop(
                      const FnosFolderAuthResult(
                        status: FnosFolderAuthStatus.cancel,
                      ),
                    ),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _unsupported
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              context.localeText(
                                '当前平台不支持内置授权窗口，请在系统浏览器中完成飞牛目录授权后返回刷新。',
                                'Embedded authorization view is unavailable on this platform. Complete authorization in your browser, then return and refresh.',
                              ),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: context.mutedText),
                            ),
                            const SizedBox(height: 16),
                            PrimaryButton(
                              label: context.localeText(
                                '在浏览器中打开授权页',
                                'Open Authorization in Browser',
                              ),
                              icon: Icons.open_in_new_rounded,
                              onPressed: () async {
                                await openExternalUrl(
                                    widget.authUri.toString());
                              },
                            ),
                          ],
                        ),
                      ),
                    )
                  : _error != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.error_outline_rounded,
                                  color: Colors.redAccent,
                                  size: 36,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  context.localeText(
                                    '无法加载飞牛目录授权页面，请确认当前通过飞牛统一网关访问。',
                                    'Failed to load fnOS folder authorization page. Make sure you are connected through fnOS unified gateway.',
                                  ),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: context.mutedText),
                                ),
                                const SizedBox(height: 16),
                                OutlinedButton(
                                  onPressed: () => Navigator.of(context).pop(
                                    const FnosFolderAuthResult(
                                      status: FnosFolderAuthStatus.error,
                                    ),
                                  ),
                                  child:
                                      Text(context.localeText('关闭', 'Close')),
                                ),
                              ],
                            ),
                          ),
                        )
                      : Stack(
                          children: [
                            if (_controller != null)
                              WebViewWidget(controller: _controller!),
                            if (_loading)
                              const Center(
                                child: CircularProgressIndicator(
                                  color: AppColors.primary600,
                                ),
                              ),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
