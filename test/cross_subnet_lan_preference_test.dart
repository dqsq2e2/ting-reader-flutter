import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ting_reader_flutter/src/core/state/app_state.dart';

Future<HttpServer> _startDelayedHealthyServer(
  List<String> hits,
  String tag, {
  Duration delay = Duration.zero,
  bool hangForever = false,
  Completer<void>? onFirstHit,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    hits.add('$tag:${request.uri.path}');
    if (onFirstHit != null && !onFirstHit.isCompleted) {
      onFirstHit.complete();
    }
    if (hangForever) return;
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    try {
      if (request.uri.path == '/api/health') {
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'status': 'healthy'}));
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    } catch (_) {
      // Client cancelled the losing probe socket.
    }
  });
  return server;
}

void main() {
  group('Concurrent LAN/WAN auto-probing', () {
    test('prefers LAN automatically even when WAN replies faster within grace',
        () async {
      SharedPreferences.setMockInitialValues({});
      final hits = <String>[];
      // Simulate cross-subnet VPN where WAN responds slightly faster (15ms)
      // while LAN/VPN replies at 90ms (well within the 300ms grace window).
      final lanServer = await _startDelayedHealthyServer(
        hits,
        'lan',
        delay: const Duration(milliseconds: 90),
      );
      final wanServer = await _startDelayedHealthyServer(
        hits,
        'wan',
        delay: const Duration(milliseconds: 15),
      );
      final lanUrl = 'http://${lanServer.address.address}:${lanServer.port}';
      final wanUrl = 'http://${wanServer.address.address}:${wanServer.port}';

      final app = AppState()
        ..debugLanPreferenceGraceWindow = const Duration(milliseconds: 300);
      try {
        await app.initialize();
        final res = await app.resolveBestServerUrl(
          server: wanUrl,
          localServer: lanUrl,
          force: true,
        );
        expect(res.resolvedUrl, lanUrl);
        expect(hits, contains('lan:/api/health'));
        expect(hits, contains('wan:/api/health'));
      } finally {
        app.dispose();
        await lanServer.close(force: true);
        await wanServer.close(force: true);
      }
    });

    test('switches quickly to WAN when LAN stalls (blackholed outside home)',
        () async {
      SharedPreferences.setMockInitialValues({});
      final hits = <String>[];
      final lanHit = Completer<void>();
      final lanServer = await _startDelayedHealthyServer(
        hits,
        'lan',
        hangForever: true,
        onFirstHit: lanHit,
      );
      final wanServer = await _startDelayedHealthyServer(
        hits,
        'wan',
        delay: const Duration(milliseconds: 15),
      );
      final lanUrl = 'http://${lanServer.address.address}:${lanServer.port}';
      final wanUrl = 'http://${wanServer.address.address}:${wanServer.port}';

      final app = AppState()
        ..debugLanPreferenceGraceWindow = const Duration(milliseconds: 150);
      try {
        await app.initialize();
        final sw = Stopwatch()..start();
        final res = await app.resolveBestServerUrl(
          server: wanUrl,
          localServer: lanUrl,
          force: true,
        );
        sw.stop();
        expect(res.resolvedUrl, wanUrl);
        // Must complete right after the grace window instead of waiting for LAN timeout (2.5s+).
        expect(sw.elapsedMilliseconds, lessThan(1200));
        expect(lanHit.isCompleted, isTrue);
      } finally {
        app.dispose();
        await lanServer.close(force: true);
        await wanServer.close(force: true);
      }
    });

    test('returns WAN immediately without grace delay when LAN fails quickly',
        () async {
      SharedPreferences.setMockInitialValues({});
      final hits = <String>[];
      // Respond immediately with 502 (not a healthy Ting Reader backend) so LAN
      // fails deterministically in milliseconds on every OS (Windows delays
      // ECONNREFUSED on closed loopback ports by ~2s).
      final badLanServer =
          await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      badLanServer.listen((request) async {
        hits.add('bad-lan:${request.uri.path}');
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
      });
      final wanServer = await _startDelayedHealthyServer(
        hits,
        'wan',
        delay: const Duration(milliseconds: 20),
      );
      final badLanUrl =
          'http://${badLanServer.address.address}:${badLanServer.port}';
      final wanUrl = 'http://${wanServer.address.address}:${wanServer.port}';

      final app = AppState()
        // Large grace window proves we do NOT wait on it once LAN has already failed.
        ..debugLanPreferenceGraceWindow = const Duration(seconds: 5);
      try {
        await app.initialize();
        final sw = Stopwatch()..start();
        final res = await app.resolveBestServerUrl(
          server: wanUrl,
          localServer: badLanUrl,
          force: true,
        );
        sw.stop();
        expect(res.resolvedUrl, wanUrl);
        expect(sw.elapsedMilliseconds, lessThan(1500));
        expect(hits, contains('wan:/api/health'));
      } finally {
        app.dispose();
        await badLanServer.close(force: true);
        await wanServer.close(force: true);
      }
    });

    test('falls back to WAN cleanly when LAN port is closed', () async {
      SharedPreferences.setMockInitialValues({});
      final hits = <String>[];
      final deadServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = deadServer.port;
      await deadServer.close(force: true);
      final wanServer = await _startDelayedHealthyServer(
        hits,
        'wan',
        delay: const Duration(milliseconds: 15),
      );
      final deadLanUrl = 'http://127.0.0.1:$deadPort';
      final wanUrl = 'http://${wanServer.address.address}:${wanServer.port}';

      final app = AppState()
        ..debugLanPreferenceGraceWindow = const Duration(milliseconds: 150);
      try {
        await app.initialize();
        final sw = Stopwatch()..start();
        final res = await app.resolveBestServerUrl(
          server: wanUrl,
          localServer: deadLanUrl,
          force: true,
        );
        sw.stop();
        expect(res.resolvedUrl, wanUrl);
        expect(sw.elapsedMilliseconds, lessThan(1200));
        expect(hits, contains('wan:/api/health'));
      } finally {
        app.dispose();
        await wanServer.close(force: true);
      }
    });

    test('keeps waiting for slower LAN when WAN is unreachable', () async {
      SharedPreferences.setMockInitialValues({});
      final hits = <String>[];
      final deadServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final deadWanPort = deadServer.port;
      await deadServer.close(force: true);
      final lanServer = await _startDelayedHealthyServer(
        hits,
        'lan',
        delay: const Duration(milliseconds: 220),
      );
      final lanUrl = 'http://${lanServer.address.address}:${lanServer.port}';
      final deadWanUrl = 'http://127.0.0.1:$deadWanPort';

      final app = AppState()
        ..debugLanPreferenceGraceWindow = const Duration(milliseconds: 50);
      try {
        await app.initialize();
        final res = await app.resolveBestServerUrl(
          server: deadWanUrl,
          localServer: lanUrl,
          force: true,
        );
        expect(res.resolvedUrl, lanUrl);
        expect(hits, contains('lan:/api/health'));
      } finally {
        app.dispose();
        await lanServer.close(force: true);
      }
    });

    test('cancelling parent CancelToken aborts both concurrent probes cleanly',
        () async {
      SharedPreferences.setMockInitialValues({});
      final hits = <String>[];
      final lanHit = Completer<void>();
      final wanHit = Completer<void>();
      final lanServer = await _startDelayedHealthyServer(
        hits,
        'lan',
        hangForever: true,
        onFirstHit: lanHit,
      );
      final wanServer = await _startDelayedHealthyServer(
        hits,
        'wan',
        hangForever: true,
        onFirstHit: wanHit,
      );
      final lanUrl = 'http://${lanServer.address.address}:${lanServer.port}';
      final wanUrl = 'http://${wanServer.address.address}:${wanServer.port}';

      final app = AppState();
      try {
        await app.initialize();
        final token = CancelToken();
        final pending = app.resolveBestServerUrl(
          server: wanUrl,
          localServer: lanUrl,
          force: true,
          cancelToken: token,
        );
        final rejected = expectLater(pending, throwsA(anything));
        await Future.wait([lanHit.future, wanHit.future])
            .timeout(const Duration(seconds: 5));
        token.cancel('User cancelled');
        await rejected.timeout(const Duration(seconds: 5));
        expect(app.resolvingRedirect, isFalse);
      } finally {
        app.dispose();
        await lanServer.close(force: true);
        await wanServer.close(force: true);
      }
    });
  });
}
