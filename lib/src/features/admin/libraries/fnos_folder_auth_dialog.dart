import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_win_floating/webview_plugin.dart';

import '../../../core/auth/fn_access_code.dart';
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

  bool get _webViewSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _initWebView();
    }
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
            _tryHandleCallbackUrl(url);
          },
          onUrlChange: (change) {
            final url = change.url;
            if (url != null) _tryHandleCallbackUrl(url);
          },
          onPageFinished: (_) {
            if (mounted && !_completed) {
              setState(() => _loading = false);
            }
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true && mounted && !_completed) {
              setState(() {
                _loading = false;
                _error = error.description;
              });
            }
          },
        ),
      );

      await _injectGatewayCookies(
        controller: controller,
        targetUri: widget.authUri,
        cookieHeader: appState.gatewayCookie,
      );

      final extraHeaders = FnAccessCode.headers(
        appState.savedGatewayProfile?.fnAccessCode,
      );
      if (defaultTargetPlatform == TargetPlatform.windows &&
          controller.platform is WindowsPlatformWebViewController &&
          extraHeaders.isNotEmpty) {
        await (controller.platform as WindowsPlatformWebViewController)
            .setRequestHeaders(widget.authUri, headers: extraHeaders);
      }

      if (!mounted) return;
      setState(() => _controller = controller);
      await controller.loadRequest(
        widget.authUri,
        headers: extraHeaders,
      );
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
  }) async {
    final rawCookie = cookieHeader?.trim() ?? '';
    if (rawCookie.isEmpty || targetUri.host.isEmpty) return;

    final windowsController = defaultTargetPlatform == TargetPlatform.windows &&
            controller.platform is WindowsPlatformWebViewController
        ? controller.platform as WindowsPlatformWebViewController
        : null;
    final cookieManager =
        windowsController == null ? WebViewCookieManager() : null;

    for (final pair in rawCookie.split(';')) {
      final separator = pair.indexOf('=');
      if (separator <= 0) continue;
      final name = pair.substring(0, separator).trim();
      final value = pair.substring(separator + 1).trim();
      if (name.isEmpty) continue;

      final cookie = WebViewCookie(
        name: name,
        value: value,
        domain: FnosGateway.cookieDomainForHost(targetUri.host),
        path: '/',
      );
      if (windowsController != null) {
        await windowsController.setCookie(cookie);
      } else {
        await cookieManager?.setCookie(cookie);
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
