part of '../app_state.dart';

enum ServerProfileMode {
  direct,
  fnosGateway,
}

/// A previously-used server + credential bundle saved to local storage so the
/// user can quickly switch back without re-typing.
class SavedServerProfile {
  const SavedServerProfile({
    required this.serverUrl,
    this.localServerUrl = '',
    required this.activeUrl,
    required this.username,
    required this.password,
    required this.label,
    this.mode = ServerProfileMode.direct,
    this.fnId = '',
    this.fnosUsername = '',
    this.fnosPassword = '',
    this.gatewayCookie = '',
    this.gatewaySecret = '',
    this.gatewayLongToken = '',
    this.fnAccessCode = '',
    this.gatewayCookieAt,
    this.lastLoginAt,
  });

  final String serverUrl;
  final String localServerUrl;
  final String activeUrl;
  final String username;
  final String password;
  final String label;
  final ServerProfileMode mode;
  final String fnId;
  final String fnosUsername;
  final String fnosPassword;
  final String gatewayCookie;
  final String gatewaySecret;
  final String gatewayLongToken;

  /// 飞牛「访问码」（服务器未开启时为空）。随配置文件保存，
  /// 供静默重登与后续所有网关请求注入 `x-access-code` 头。
  final String fnAccessCode;
  final DateTime? gatewayCookieAt;
  final DateTime? lastLoginAt;

  bool get isFnosGateway =>
      mode == ServerProfileMode.fnosGateway || fnId.trim().isNotEmpty;

  factory SavedServerProfile.fromJson(Map<String, dynamic> json) {
    final rawFnId = json['fn_id']?.toString().trim() ?? '';
    final modeValue = json['mode']?.toString();
    return SavedServerProfile(
      serverUrl: json['server_url']?.toString() ?? '',
      localServerUrl: json['local_server_url']?.toString() ?? '',
      activeUrl: json['active_url']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      password: json['password']?.toString() ?? '',
      label: json['label']?.toString() ?? '',
      mode: _isFnosGatewayModeValue(modeValue) ||
              (modeValue == null && rawFnId.isNotEmpty)
          ? ServerProfileMode.fnosGateway
          : ServerProfileMode.direct,
      fnId: rawFnId,
      fnosUsername: json['fnos_username']?.toString() ?? '',
      fnosPassword: json['fnos_password']?.toString() ?? '',
      gatewayCookie: json['gateway_cookie']?.toString() ?? '',
      gatewaySecret: json['gateway_secret']?.toString() ?? '',
      gatewayLongToken: json['gateway_long_token']?.toString() ?? '',
      fnAccessCode: json['fn_access_code']?.toString() ?? '',
      gatewayCookieAt:
          DateTime.tryParse(json['gateway_cookie_at']?.toString() ?? ''),
      lastLoginAt: DateTime.tryParse(json['last_login_at']?.toString() ?? ''),
    );
  }

  SavedServerProfile copyWith({
    String? serverUrl,
    String? localServerUrl,
    String? activeUrl,
    String? username,
    String? password,
    String? label,
    ServerProfileMode? mode,
    String? fnId,
    String? fnosUsername,
    String? fnosPassword,
    String? gatewayCookie,
    String? gatewaySecret,
    String? gatewayLongToken,
    String? fnAccessCode,
    DateTime? gatewayCookieAt,
    DateTime? lastLoginAt,
  }) {
    return SavedServerProfile(
      serverUrl: serverUrl ?? this.serverUrl,
      localServerUrl: localServerUrl ?? this.localServerUrl,
      activeUrl: activeUrl ?? this.activeUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      label: label ?? this.label,
      mode: mode ?? this.mode,
      fnId: fnId ?? this.fnId,
      fnosUsername: fnosUsername ?? this.fnosUsername,
      fnosPassword: fnosPassword ?? this.fnosPassword,
      gatewayCookie: gatewayCookie ?? this.gatewayCookie,
      gatewaySecret: gatewaySecret ?? this.gatewaySecret,
      gatewayLongToken: gatewayLongToken ?? this.gatewayLongToken,
      fnAccessCode: fnAccessCode ?? this.fnAccessCode,
      gatewayCookieAt: gatewayCookieAt ?? this.gatewayCookieAt,
      lastLoginAt: lastLoginAt ?? this.lastLoginAt,
    );
  }

  Map<String, dynamic> toJson({bool includeSecrets = false}) => {
        'server_url': serverUrl,
        'local_server_url': localServerUrl,
        'active_url': activeUrl,
        'username': username,
        if (includeSecrets) 'password': password,
        'label': label,
        'mode': mode.name,
        if (fnId.isNotEmpty) 'fn_id': fnId,
        if (fnosUsername.isNotEmpty) 'fnos_username': fnosUsername,
        if (includeSecrets && fnosPassword.isNotEmpty)
          'fnos_password': fnosPassword,
        if (includeSecrets && gatewayCookie.isNotEmpty)
          'gateway_cookie': gatewayCookie,
        if (includeSecrets && gatewaySecret.isNotEmpty)
          'gateway_secret': gatewaySecret,
        if (includeSecrets && gatewayLongToken.isNotEmpty)
          'gateway_long_token': gatewayLongToken,
        if (includeSecrets && fnAccessCode.isNotEmpty)
          'fn_access_code': fnAccessCode,
        if (gatewayCookieAt case final time?)
          'gateway_cookie_at': time.toIso8601String(),
        if (lastLoginAt case final time?)
          'last_login_at': time.toIso8601String(),
      };
}

/// Result of resolving a redirect chain on the server URL.
class RedirectResolution {
  const RedirectResolution({
    required this.sourceUrl,
    required this.resolvedUrl,
    required this.fromCache,
  });

  final String sourceUrl;
  final String resolvedUrl;
  final bool fromCache;

  bool get redirected => sourceUrl != resolvedUrl;
}

/// Thrown internally by [AppState.initialize] to short-circuit startup when the
/// user cancels.
class _StartupCancelled implements Exception {
  const _StartupCancelled();
}

class _GatewaySessionExpired implements Exception {
  const _GatewaySessionExpired();
}
