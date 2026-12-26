import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ting_reader_flutter/src/core/auth/fn_connect_client.dart';
import 'package:ting_reader_flutter/src/core/models/models.dart';
import 'package:ting_reader_flutter/src/core/state/app_state.dart';
import 'package:ting_reader_flutter/src/features/admin/libraries/fnos_folder_auth_dialog.dart';

class _FakeSecretFnConnectClient extends FnConnectClient {
  int loginCalls = 0;

  @override
  Future<FnConnectSession> login({
    required String relayHost,
    required String username,
    required String password,
    String? accessCode,
    String? deviceId,
    Future<FnTwofaAnswer?> Function()? onTwofaRequired,
    bool ignoreSsl = true,
    CancelToken? cancelToken,
  }) async {
    loginCalls++;
    return FnConnectSession(
      token: 'fresh-fnos-token',
      relayHost: relayHost,
      secret: 'ZGVjcnlwdGVkLXNlY3JldA==',
      longToken: 'fresh-long-token',
    );
  }
}

void main() {
  test('only native fnOS unified gateway URLs enable folder authorization', () {
    expect(
      FnosFolderAuthHelper.isUnifiedGatewayUrl(
        'https://demo.fnos.net/app/ting-reader',
      ),
      isTrue,
    );
    expect(
      FnosFolderAuthHelper.isUnifiedGatewayUrl(
        'http://192.168.1.214:5666/app/ting-reader/',
      ),
      isTrue,
    );
    expect(
      FnosFolderAuthHelper.isUnifiedGatewayUrl(
        'https://demo.fnos.net/app/ting-reader-docker',
      ),
      isFalse,
    );
    expect(
      FnosFolderAuthHelper.isUnifiedGatewayUrl(
        'http://192.168.1.214:5666/app/ting-reader-docker/',
      ),
      isFalse,
    );
    expect(
      FnosFolderAuthHelper.buildPickSharedFileUri(
        activeUrl: 'https://demo.fnos.net/app/ting-reader-docker',
        appName: 'ting-reader-docker',
        state: 'state-docker',
      ),
      isNull,
    );
    expect(
      const FnosStorageEnvironment(
        fnosSharedAccess: true,
        fnosAppName: 'ting-reader-docker',
      ).canAuthorize,
      isFalse,
    );
    expect(
      FnosFolderAuthHelper.isUnifiedGatewayUrl('http://192.168.1.214:3000'),
      isFalse,
    );
    expect(
      FnosFolderAuthHelper.isUnifiedGatewayUrl('https://ting.example.com'),
      isFalse,
    );
    expect(FnosFolderAuthHelper.isUnifiedGatewayUrl(''), isFalse);
  });

  test('builds official app-auth URLs with gateway origin and callback path',
      () {
    final pickUri = FnosFolderAuthHelper.buildPickSharedFileUri(
      activeUrl: 'https://demo.fnos.net/app/ting-reader',
      appName: 'ting-reader',
      state: 'state-123',
    );
    expect(pickUri, isNotNull);
    expect(pickUri!.origin, 'https://demo.fnos.net');
    expect(pickUri.path, '/app-auth/pick-shared-file');
    expect(pickUri.queryParameters['appName'], 'ting-reader');
    expect(
      pickUri.queryParameters['redirectUri'],
      '/app/ting-reader/fnos-auth-callback',
    );
    expect(pickUri.queryParameters['state'], 'state-123');

    final authUri = FnosFolderAuthHelper.buildAuthorizeSharedFileUri(
      activeUrl: 'http://192.168.1.214:5666/app/ting-reader/',
      appName: 'ting-reader',
      path: '/vol1/1000/听书',
      state: 'state-456',
    );
    expect(authUri, isNotNull);
    expect(authUri!.origin, 'http://192.168.1.214:5666');
    expect(authUri.path, '/app-auth/authorize-shared-file');
    expect(authUri.queryParameters['path'], '/vol1/1000/听书');
    expect(authUri.queryParameters['state'], 'state-456');
  });

  test('parses callback URLs and rejects mismatched state', () {
    final jsonSuccess = FnosFolderAuthHelper.parseCallbackUri(
      Uri.parse(
        'https://demo.fnos.net/app/ting-reader/fnos-auth-callback'
        '?status=success&state=abc'
        '&path=%5B%22%2Fvol1%2F1000%2Fbooks%22%2C%22%2Fvol1%2F1000%2Faudio%22%5D',
      ),
      appName: 'ting-reader',
      expectedState: 'abc',
    );
    expect(jsonSuccess, isNotNull);
    expect(jsonSuccess!.status, FnosFolderAuthStatus.success);
    expect(jsonSuccess.paths, ['/vol1/1000/books', '/vol1/1000/audio']);

    final success = FnosFolderAuthHelper.parseCallbackUri(
      Uri.parse(
        'https://demo.fnos.net/app/ting-reader/fnos-auth-callback'
        '?status=success&state=abc&path=%2Fvol1%2F1000%2Fbooks',
      ),
      appName: 'ting-reader',
      expectedState: 'abc',
    );
    expect(success, isNotNull);
    expect(success!.status, FnosFolderAuthStatus.success);
    expect(success.paths, ['/vol1/1000/books']);

    final mismatch = FnosFolderAuthHelper.parseCallbackUri(
      Uri.parse(
        'https://demo.fnos.net/app/ting-reader/fnos-auth-callback'
        '?status=success&state=wrong',
      ),
      appName: 'ting-reader',
      expectedState: 'abc',
    );
    expect(mismatch, isNotNull);
    expect(mismatch!.status, FnosFolderAuthStatus.error);
    expect(mismatch.error, 'state_mismatch');

    final unrelated = FnosFolderAuthHelper.parseCallbackUri(
      Uri.parse('https://demo.fnos.net/app-auth/pick-shared-file'),
      appName: 'ting-reader',
      expectedState: 'abc',
    );
    expect(unrelated, isNull);
  });

  test('decrypts fnOS login secret with matching AES-256-CBC key and IV', () {
    final keySeed = Uint8List.fromList(List<int>.generate(16, (i) => i + 1));
    final keyHex =
        keySeed.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final keyBytes = Uint8List.fromList(utf8.encode(keyHex));
    final ivBytes = Uint8List.fromList(List<int>.generate(16, (i) => 200 - i));
    final rawSecretBytes = Uint8List.fromList(
      utf8.encode('0123456789abcdef-hmac-key'),
    );

    final aes = enc.Encrypter(
      enc.AES(enc.Key(keyBytes), mode: enc.AESMode.cbc),
    );
    final encrypted = aes.encryptBytes(rawSecretBytes, iv: enc.IV(ivBytes));

    expect(
      FnConnectClient.decryptLoginSecret(
        encryptedSecret: encrypted.base64,
        keyBytes: keyBytes,
        ivBytes: ivBytes,
      ),
      base64Encode(rawSecretBytes),
    );
    expect(
      FnConnectClient.decryptLoginSecret(
        encryptedSecret: 'not-valid-ciphertext',
        keyBytes: keyBytes,
        ivBytes: ivBytes,
      ),
      isEmpty,
    );
  });

  test('builds same-origin bootstrap URL and WebView session injection script',
      () {
    final authUri = Uri.parse(
      'https://demo.fnos.net/app-auth/authorize-shared-file'
      '?appName=ting-reader&path=%2Fvol1%2F1000%2Fbooks',
    );
    final bootstrapUri = FnosFolderAuthHelper.buildBootstrapUri(
      authUri,
      state: 'abc123',
    );
    expect(
      bootstrapUri.toString(),
      'https://demo.fnos.net/robots.txt?_tr_auth=abc123',
    );
    expect(FnosFolderAuthHelper.isBootstrapUri(bootstrapUri), isTrue);
    expect(FnosFolderAuthHelper.isBootstrapUri(authUri), isFalse);

    final script = FnosFolderAuthHelper.buildSessionBootstrapScript(
      targetUri: authUri,
      token: 'abc+123/==',
      secret: 'c2VjcmV0',
      longToken: 'long-tok',
      isRelay: true,
      accessCode: 'safe-code',
    );
    expect(script, contains("window.localStorage.setItem('fnos-Secret'"));
    expect(script, contains("window.localStorage.setItem('os-keep-login'"));
    expect(script, contains("'ost=' + token"));
    expect(script, contains("'osrt=' + longToken"));
    expect(script, contains("'fnos-token=' + token"));
    expect(script, contains("'fnos-long-token=' + longToken"));
    expect(script, contains("'mode=relay; path=/'"));
    expect(script, contains('/access_code_verify'));
    expect(script, contains(base64.encode(utf8.encode('safe-code'))));
    expect(script, contains(jsonEncode(authUri.toString())));
  });

  test('ensureGatewayWebSessionCredentials refreshes missing fnos-Secret once',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});

    final client = _FakeSecretFnConnectClient();
    final state = AppState(fnConnect: client)
      ..serverMode = ServerProfileMode.fnosGateway
      ..fnId = 'demo.fnos.net'
      ..serverUrl = 'https://demo.fnos.net'
      ..activeUrl = 'https://demo.fnos.net/app/ting-reader'
      ..token = 'tr-token'
      ..user = const User(id: '1', username: 'admin', role: 'admin')
      ..gatewayCookie = 'fnos-token=old-token; mode=relay'
      ..savedServers = const [
        SavedServerProfile(
          serverUrl: 'https://demo.fnos.net',
          activeUrl: 'https://demo.fnos.net/app/ting-reader',
          username: 'admin',
          password: 'tr-password',
          label: 'admin',
          mode: ServerProfileMode.fnosGateway,
          fnId: 'demo.fnos.net',
          fnosUsername: 'fn-admin',
          fnosPassword: 'fn-password',
          gatewayCookie: 'fnos-token=old-token; mode=relay',
        ),
      ];
    addTearDown(state.dispose);

    final first = await state.ensureGatewayWebSessionCredentials();
    expect(first, isTrue);
    expect(client.loginCalls, 1);
    expect(state.gatewaySecret, 'ZGVjcnlwdGVkLXNlY3JldA==');
    expect(state.gatewayLongToken, 'fresh-long-token');
    expect(state.gatewayCookie, 'fnos-token=fresh-fnos-token; mode=relay');

    // Second invocation reuses persisted secret without hitting fnConnect again.
    final second = await state.ensureGatewayWebSessionCredentials();
    expect(second, isTrue);
    expect(client.loginCalls, 1);
  });
}
