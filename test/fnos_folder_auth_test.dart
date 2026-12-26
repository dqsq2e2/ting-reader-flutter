import 'package:flutter_test/flutter_test.dart';
import 'package:ting_reader_flutter/src/features/admin/libraries/fnos_folder_auth_dialog.dart';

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
}
