import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ting_reader_flutter/l10n/app_localizations.dart';
import 'package:ting_reader_flutter/src/core/api/api_client.dart';
import 'package:ting_reader_flutter/src/core/models/models.dart';
import 'package:ting_reader_flutter/src/core/state/app_state.dart';
import 'package:ting_reader_flutter/src/core/state/download_state.dart';
import 'package:ting_reader_flutter/src/core/state/player_state.dart';
import 'package:ting_reader_flutter/src/features/home/home_page.dart';
import 'package:ting_reader_flutter/src/shared/app_scope.dart';

class _ProgressiveHomeApi extends ApiClient {
  final Map<String, Completer<Response<dynamic>>> pending = {};
  final Set<String> failPaths = {};
  final List<String> requestedPaths = [];
  List<Map<String, dynamic>> booksData = const [
    {
      'id': 'book-1',
      'library_id': 'lib-1',
      'title': 'Live Book Alpha',
      'author': 'Author A',
      'created_at': '2026-12-20T00:00:00Z',
    },
  ];
  List<Map<String, dynamic>> historyBooksData = const [
    {
      'book_id': 'book-1',
      'book_title': 'Live Book Alpha',
      'latest_chapter_id': 'ch-1',
      'latest_chapter_title': 'Chapter 1',
      'latest_position': 120.0,
      'latest_duration': 600.0,
      'updated_at': '2026-12-25T10:00:00Z',
    },
  ];

  @override
  Future<Response<dynamic>> get(
    String path, {
    Map<String, dynamic>? params,
    CancelToken? cancelToken,
  }) async {
    requestedPaths.add(path);
    if (pending.containsKey(path)) {
      return pending[path]!.future;
    }
    if (failPaths.contains(path)) {
      throw DioException(
        requestOptions: RequestOptions(path: path),
        type: DioExceptionType.connectionError,
        message: 'Simulated failure on $path',
      );
    }
    if (path == '/api/history/books') {
      return Response(
        requestOptions: RequestOptions(path: path),
        data: {'items': historyBooksData, 'total': historyBooksData.length},
      );
    }
    if (path == '/api/history/summary') {
      return Response(
        requestOptions: RequestOptions(path: path),
        data: {'position_seconds': 3600, 'chapters': 5},
      );
    }
    if (path == '/api/books') {
      return Response(
        requestOptions: RequestOptions(path: path),
        data: booksData,
      );
    }
    return Response(
      requestOptions: RequestOptions(path: path),
      data: const <dynamic>[],
    );
  }
}

class _ProgressiveHomeApp extends AppState {
  _ProgressiveHomeApp(this.progressiveApi);
  final _ProgressiveHomeApi progressiveApi;

  @override
  _ProgressiveHomeApi get api => progressiveApi;
}

class _NoopPlayer extends ChangeNotifier implements PlayerState {
  @override
  bool get isMiniCollapsed => false;
  @override
  bool get hasChapter => false;
  @override
  bool get isExpanded => false;
  @override
  void setExpanded(bool value) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'HomePage hydrates cache, renders fast sections while slow ones load, and retries failed sections (#14)',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _ProgressiveHomeApi();
      final slowHistory = Completer<Response<dynamic>>();
      final slowSeries = Completer<Response<dynamic>>();
      final slowBooks = Completer<Response<dynamic>>();
      api.pending['/api/history/books'] = slowHistory;
      api.pending['/api/v1/series'] = slowSeries;
      api.pending['/api/books'] = slowBooks;
      api.failPaths.add('/api/playlists');

      final app = _ProgressiveHomeApp(api)
        ..token = 'token-1'
        ..serverUrl = 'http://127.0.0.1:3000'
        ..user = const User(
          id: 'u-1',
          username: 'reader',
          role: 'user',
        );
      final cacheKey = 'home_cache_v1|${app.libraryCacheIdentity}';
      SharedPreferences.setMockInitialValues({
        cacheKey: jsonEncode({
          'books': [
            {
              'id': 'cached-book',
              'library_id': 'lib-1',
              'title': 'Cached Book Title',
              'author': 'Cached Author',
              'created_at': '2026-12-01T00:00:00Z',
            },
          ],
          'recent': [],
          'favorites': [],
          'series': [],
          'playlists': [],
        }),
      });

      final downloads = DownloadState(app);
      final player = _NoopPlayer();
      addTearDown(app.dispose);
      addTearDown(downloads.dispose);
      addTearDown(player.dispose);

      await tester.pumpWidget(
        AppScope(
          appState: app,
          downloadState: downloads,
          playerState: player,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: HomePage(
                openBook: (_) {},
                openBookshelf: () {},
                openHistory: () {},
                openSearch: () {},
                openPlaylists: () {},
              ),
            ),
          ),
        ),
      );

      // Phase 1: While all slow live endpoints are still pending, cached snapshot
      // renders immediately without blocking behind a full-screen spinner.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Cached Book Title'), findsWidgets);
      expect(api.requestedPaths, contains('/api/history/books'));
      expect(api.requestedPaths, contains('/api/history/summary'));

      // Phase 2: Fast history section resolves while /api/books and /api/v1/series
      // are STILL pending -> progressive rendering updates immediately.
      slowHistory.complete(
        Response(
          requestOptions: RequestOptions(path: '/api/history/books'),
          data: {'items': api.historyBooksData, 'total': 1},
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Live Book Alpha'), findsWidgets);

      // Phase 3: Remaining slow sections resolve, failed playlists shows Retry banner.
      slowBooks.complete(
        Response(
          requestOptions: RequestOptions(path: '/api/books'),
          data: api.booksData,
        ),
      );
      slowSeries.complete(
        Response(
          requestOptions: RequestOptions(path: '/api/v1/series'),
          data: const <dynamic>[],
        ),
      );
      await tester.pumpAndSettle();

      // Failed playlists section has an isolated Retry button; retrying succeeds.
      expect(find.text('Retry'), findsOneWidget);
      api.failPaths.remove('/api/playlists');
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsNothing);
    },
  );
}
