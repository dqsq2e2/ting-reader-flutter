import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ting_reader_flutter/src/core/state/app_state.dart';

Future<HttpServer> _startHealthyServer(List<String> hits, String tag) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    hits.add('$tag:${request.uri.path}');
    if (request.uri.path == '/api/health') {
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'status': 'healthy'}));
    } else {
      request.response.statusCode = HttpStatus.notFound;
    }
    await request.response.close();
  });
  return server;
}

void main() {
  group('Cross-subnet LAN preference (#14)', () {
    test('preferLocalServer tries LAN first even when on a different subnet',
        () async {
      SharedPreferences.setMockInitialValues({});
      final hits = <String>[];
      final lanServer = await _startHealthyServer(hits, 'lan');
      final wanServer = await _startHealthyServer(hits, 'wan');
      final lanUrl = 'http://${lanServer.address.address}:${lanServer.port}';
      final wanUrl = 'http://${wanServer.address.address}:${wanServer.port}';

      final app = AppState()..debugSameSubnetOverride = (_) async => false;
      try {
        await app.initialize();
        expect(app.preferLocalServer, isFalse);

        // Default: cross-subnet probes WAN first.
        final defaultRes = await app.resolveBestServerUrl(
          server: wanUrl,
          localServer: lanUrl,
          force: true,
        );
        expect(defaultRes.resolvedUrl, wanUrl);
        expect(hits.first, 'wan:/api/health');

        hits.clear();
        await app.setPreferLocalServer(true);
        expect(app.preferLocalServer, isTrue);

        // With preferLocalServer enabled: cross-subnet probes LAN first.
        final lanFirstRes = await app.resolveBestServerUrl(
          server: wanUrl,
          localServer: lanUrl,
          force: true,
        );
        expect(lanFirstRes.resolvedUrl, lanUrl);
        expect(hits.first, 'lan:/api/health');

        // Preference persists across restart.
        final reloaded = AppState();
        try {
          await reloaded.initialize();
          expect(reloaded.preferLocalServer, isTrue);
        } finally {
          reloaded.dispose();
        }
      } finally {
        app.dispose();
        await lanServer.close(force: true);
        await wanServer.close(force: true);
      }
    });

    test('preferLocalServer falls back to WAN when cross-subnet LAN fails',
        () async {
      SharedPreferences.setMockInitialValues({'prefer_local_server': true});
      final hits = <String>[];
      final deadServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = deadServer.port;
      await deadServer.close(force: true);
      final wanServer = await _startHealthyServer(hits, 'wan');
      final deadLanUrl = 'http://127.0.0.1:$deadPort';
      final wanUrl = 'http://${wanServer.address.address}:${wanServer.port}';

      final app = AppState()..debugSameSubnetOverride = (_) async => false;
      try {
        await app.initialize();
        expect(app.preferLocalServer, isTrue);
        final res = await app.resolveBestServerUrl(
          server: wanUrl,
          localServer: deadLanUrl,
          force: true,
        );
        expect(res.resolvedUrl, wanUrl);
        expect(hits, contains('wan:/api/health'));
      } finally {
        app.dispose();
        await wanServer.close(force: true);
      }
    });
  });
}
