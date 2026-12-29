import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ting_reader_flutter/l10n/app_localizations.dart';
import 'package:ting_reader_flutter/src/core/api/api_client.dart';
import 'package:ting_reader_flutter/src/core/auth/fn_connect_client.dart';
import 'package:ting_reader_flutter/src/core/models/models.dart';
import 'package:ting_reader_flutter/src/core/state/app_state.dart';
import 'package:ting_reader_flutter/src/core/state/download_state.dart';
import 'package:ting_reader_flutter/src/core/state/player_state.dart';
import 'package:ting_reader_flutter/src/core/state/player/playback_sleep.dart';
import 'package:ting_reader_flutter/src/core/state/navigation_state.dart';
import 'package:ting_reader_flutter/src/features/app_shell.dart';
import 'package:ting_reader_flutter/src/features/bookshelf/bookshelf_page.dart';
import 'package:ting_reader_flutter/src/features/bookshelf/series_detail/series_detail_page.dart';
import 'package:ting_reader_flutter/src/features/mine/bookmarks_page.dart';
import 'package:ting_reader_flutter/src/features/mine/history_page.dart';
import 'package:ting_reader_flutter/src/features/mine/mine_page.dart';
import 'package:ting_reader_flutter/src/features/player/mini_player.dart';
import 'package:ting_reader_flutter/src/features/login_page.dart';
import 'package:ting_reader_flutter/src/features/admin/users/admin_users_page.dart';
import 'package:ting_reader_flutter/src/features/bookshelf/book_picker_dialog.dart';
import 'package:ting_reader_flutter/src/shared/app_scope.dart';
import 'package:ting_reader_flutter/src/shared/cards/book_card.dart';
import 'package:ting_reader_flutter/src/shared/cards/bookshelf_list_tile.dart';
import 'package:ting_reader_flutter/src/shared/common/media_widgets.dart';
import 'package:ting_reader_flutter/src/shared/common/common_widgets.dart';
import 'package:ting_reader_flutter/src/shared/filter/display_filter_menu.dart';
import 'package:ting_reader_flutter/src/shared/dialogs/text_input_dialog.dart';
import 'package:ting_reader_flutter/src/shared/common/chapter_type_selector.dart';

class _ReadingApi extends ApiClient {
  final gets = <String>[];
  final deletes = <Map<String, dynamic>>[];
  final readStatuses = <Map<String, dynamic>>[];
  bool cleared = false;
  final pendingBookmarks = <String, Completer<Response<dynamic>>>{};
  bool includeOtherBook = false;
  int bookmarkCount = 1;
  String bookmarkNote = 'Remember this';
  final seriesUpdates = <Map<String, dynamic>>[];
  final bookDeletes = <Map<String, dynamic>>[];
  String seriesLibraryType = 'local';
  List<String> seriesBookIds = ['other-book', 'book', 'alpha-book'];
  final pendingSeries = <String, Completer<Response<dynamic>>>{};
  final settingsPayload = <String, dynamic>{};
  final settingsUpdates = <Map<String, dynamic>>[];
  int bookshelfBookCount = 1;
  String bookshelfBookTitle = 'Selected Book';
  String bookshelfSeriesTitle = 'Test Collection';
  bool includeBookshelfSeries = false;
  final statisticsPayload = <String, dynamic>{};

  Response<dynamic> _response(String path, dynamic value) =>
      Response(requestOptions: RequestOptions(path: path), data: value);

  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? params, CancelToken? cancelToken}) async {
    gets.add(path);
    if (pendingBookmarks.containsKey(path)) {
      return pendingBookmarks[path]!.future;
    }
    if (path == '/api/users') return _response(path, []);
    if (path == '/api/settings') return _response(path, settingsPayload);
    if (['/api/playlists', '/api/progress/recent', '/api/favorites']
        .contains(path)) {
      return _response(path, []);
    }
    if (path == '/api/system/statistics') {
      return _response(path, statisticsPayload);
    }
    if (pendingSeries.containsKey(path)) return pendingSeries[path]!.future;
    if (path.startsWith('/api/v1/series/')) {
      return _response(path, {
        'id': path.split('/').last,
        'library_id': 'lib',
        'title': path.endsWith('/series') ? 'Test Series' : 'Other Series',
        'books': [
          for (final id in seriesBookIds)
            {
              'id': id,
              'library_id': 'lib',
              'library_type': seriesLibraryType,
              'title': switch (id) {
                'book' => 'Selected Book',
                'other-book' => 'Other Book',
                'alpha-book' => 'Alpha Book',
                _ => 'Book $id',
              },
              'progress_percent': readStatuses
                          .where((status) =>
                              (status['book_ids'] as List).contains(id))
                          .lastOrNull?['read'] ==
                      true
                  ? 100
                  : 0,
            },
        ],
      });
    }
    if (path == '/api/libraries') {
      return _response(path, [
        {'id': 'lib', 'name': 'Library', 'type': 'local'},
      ]);
    }
    if (path == '/api/v1/series') {
      return _response(path, [
        if (includeBookshelfSeries)
          {
            'id': 'shelf-series',
            'library_id': 'lib',
            'title': bookshelfSeriesTitle,
            'books': [
              {'id': 'series-book', 'library_id': 'lib', 'title': 'Series Book'}
            ],
          },
      ]);
    }
    if (path == '/api/books') {
      return _response(path, [
        for (var index = 0; index < bookshelfBookCount; index++)
          {
            'id': index == 0 ? 'book' : 'book-$index',
            'library_id': 'lib',
            'title': index == 0
                ? bookshelfBookTitle
                : 'Book ${index.toString().padLeft(3, '0')}',
            'progress_percent': readStatuses.isEmpty ? 100 : 0,
          },
      ]);
    }
    if (path == '/api/history/books') {
      return _response(path, {
        'total': cleared ? 0 : 1,
        'items': cleared
            ? []
            : [
                {
                  'book_id': 'book',
                  'book_title': 'Large Book',
                  'chapter_count': 1500,
                  'latest_chapter_id': 'chapter-0',
                  'latest_chapter_title': 'Latest Chapter',
                  'latest_position': 90.0,
                  'latest_duration': 120.0,
                  'updated_at': '2026-09-30T00:00:00Z',
                }
              ],
      });
    }
    if (path == '/api/history/books/book/chapters') {
      final page = params?['page'] as int? ?? 1;
      return _response(path, {
        'total': 1500,
        'items': List.generate(50, (offset) {
          final index = (page - 1) * 50 + offset;
          return {
            'id': 'progress-$index',
            'book_id': 'book',
            'chapter_id': 'chapter-$index',
            'chapter_title': 'Chapter $index',
            'position': 30,
            'duration': 120,
            'updated_at': '2026-09-30T00:00:00Z',
          };
        }),
      });
    }
    if (path == '/api/bookmarks/books') {
      return _response(path, {
        'total': 1,
        'items': [
          {
            'book_id': 'book',
            'book_title': 'Book with bookmarks',
            'chapter_count': 1,
            'latest_chapter_title': 'Saved Chapter',
            'latest_position': 0,
            'latest_duration': 100,
          },
        ],
      });
    }
    if (path == '/api/bookmarks/books/book' ||
        path == '/api/bookmarks/books/other-book') {
      final bookId = path.split('/').last;
      return _response(path, {
        'total': bookmarkCount,
        'items': [
          for (var index = 0; index < bookmarkCount; index++)
            {
              'id': 'bookmark-$index',
              'book_id': bookId,
              'chapter_id': bookId == 'book' ? 'chapter' : 'other-chapter',
              'chapter_title':
                  bookId == 'book' ? 'Saved Chapter' : 'Other Chapter',
              'chapter_duration': 100,
              'position': 12.5,
              'note': bookmarkNote,
            },
          if (includeOtherBook)
            {
              'id': 'incorrect-book',
              'book_id': bookId == 'book' ? 'other-book' : 'book',
              'chapter_id': 'incorrect-chapter',
              'chapter_title': 'Incorrect book entry',
              'position': 30,
            },
        ],
      });
    }
    if (path == '/api/books/book') {
      return _response(
          path, {'id': 'book', 'title': 'Book', 'library_id': 'lib'});
    }
    if (path == '/api/books/book/chapters') {
      return _response(path, [
        {
          'id': 'chapter',
          'book_id': 'book',
          'title': 'Saved Chapter',
          'duration': 120,
        }
      ]);
    }
    throw StateError('Unexpected API request: $path');
  }

  @override
  Future<Response<dynamic>> post(String path,
      {Object? data,
      Map<String, dynamic>? params,
      CancelToken? cancelToken,
      Duration? receiveTimeout}) async {
    if (path == '/api/settings') {
      final patch = Map<String, dynamic>.from(data as Map);
      settingsUpdates.add(patch);
      final nested = {...asMap(settingsPayload['settings_json']), ...patch};
      settingsPayload['settings_json'] = nested;
      return _response(path, settingsPayload);
    }
    if (path == '/api/books/read-status') {
      readStatuses.add(Map<String, dynamic>.from(data as Map));
      return _response(path, null);
    }
    if (path != '/api/progress/recent/delete') {
      throw StateError('Unexpected mutation: $path');
    }
    deletes.add(Map<String, dynamic>.from(data as Map));
    cleared = true;
    return _response(path, {'deleted': 1500});
  }

  @override
  Future<Response<dynamic>> put(String path,
      {Object? data, CancelToken? cancelToken}) async {
    if (!path.startsWith('/api/v1/series/')) {
      throw StateError('Unexpected mutation: $path');
    }
    final body = Map<String, dynamic>.from(data as Map);
    seriesUpdates.add(body);
    seriesBookIds = List<String>.from(body['book_ids'] as List);
    return _response(path, null);
  }

  @override
  Future<Response<dynamic>> delete(String path,
      {Object? data,
      Map<String, dynamic>? params,
      CancelToken? cancelToken}) async {
    if (!path.startsWith('/api/books/')) {
      throw StateError('Unexpected mutation: $path');
    }
    bookDeletes.add({'path': path, ...?params});
    seriesBookIds.remove(path.split('/').last);
    return _response(path, null);
  }
}

class _ReadingApp extends AppState {
  final _readingApi = _ReadingApi();

  @override
  _ReadingApi get api => _readingApi;
}

class _ControlledStatisticsApi extends _ReadingApi {
  final requests =
      <({CancelToken? token, Completer<Response<dynamic>> response})>[];
  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? params, CancelToken? cancelToken}) {
    if (path != '/api/system/statistics') {
      return super.get(path, params: params, cancelToken: cancelToken);
    }
    final response = Completer<Response<dynamic>>();
    requests.add((token: cancelToken, response: response));
    return response.future;
  }
}

class _StatisticsApp extends _ReadingApp {
  final _statisticsApi = _ControlledStatisticsApi();
  @override
  _ControlledStatisticsApi get api => _statisticsApi;
}

class _PromptApp extends _ReadingApp {
  _PromptApp(this.twofa);
  final bool twofa;
  @override
  Future<void> loginWithPrompts(
    SavedServerProfile profile, {
    SavedServerProfile? replaceProfile,
    Map<String, dynamic> settingsPatch = const {},
    Future<String?> Function(bool incorrect)? requestAccessCode,
    Future<FnTwofaAnswer?> Function()? requestTwofa,
    ValueChanged<FnConnectStage>? onStage,
    CancelToken? cancelToken,
  }) async {
    if (twofa) {
      await requestTwofa!();
    } else {
      await requestAccessCode!(false);
    }
  }
}

class _ReadingPlayer extends ChangeNotifier implements PlayerState {
  double? bookmarkPosition;
  int playCalls = 0;
  int seekCalls = 0;
  int resumeCalls = 0;
  @override
  Book? currentBook;
  @override
  Chapter? currentChapter;
  @override
  double currentTime = 6;
  @override
  bool isPlaying = true;
  @override
  String? error;
  @override
  double duration = 120;
  @override
  double volume = 1;
  @override
  double playbackSpeed = 1;
  @override
  bool isMiniCollapsed = false;
  @override
  bool get hasChapter => currentChapter != null;
  @override
  bool isExpanded = false;
  @override
  bool get isLoading => false;
  @override
  int? get sleepRemainingSeconds => null;
  @override
  int? get sleepEpisodesRemaining => null;
  @override
  List<Chapter> chapters = [];
  @override
  void setExpanded(bool value) {
    isExpanded = value;
    notifyListeners();
  }

  void advance() {
    currentTime++;
    notifyListeners();
  }

  @override
  Future<void> playChapter(Book book, List<Chapter> chapters, Chapter chapter,
      {double? startAt}) async {
    bookmarkPosition = startAt;
    playCalls++;
  }

  @override
  Future<void> seek(double position) async {
    seekCalls++;
    bookmarkPosition = position;
    currentTime = position;
  }

  @override
  Future<void> togglePlay() async {
    resumeCalls++;
    isPlaying = !isPlaying;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
    WidgetTester tester, _ReadingApp app, _ReadingPlayer player, Widget child,
    {bool settle = true}) async {
  final downloads = DownloadState(app);
  addTearDown(downloads.dispose);
  await tester.pumpWidget(MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: AppScope(
      appState: app,
      downloadState: downloads,
      playerState: player,
      child: Scaffold(body: child),
    ),
  ));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('playback settings stay reachable above the phone keyboard',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final app = _ReadingApp()
      ..user = const User(id: 'admin', username: 'Admin', role: 'admin');
    final player = _ReadingPlayer()
      ..currentBook = const Book(id: 'book', libraryId: 'lib', title: 'Book')
      ..currentChapter = const Chapter(
          id: 'chapter',
          bookId: 'book',
          title: 'Chapter',
          path: '/chapter.mp3',
          chapterIndex: 0,
          duration: 120)
      ..isExpanded = true;
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player, const ExpandedPlayerOverlay());
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip Intro / Outro'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField).first);
    tester.view.viewInsets = const FakeViewPadding(bottom: 350);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Hide keyboard'), findsOneWidget);
    final save = find.widgetWithText(ElevatedButton, 'Save');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    expect(tester.getRect(save).bottom, lessThanOrEqualTo(844 - 350));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Hide keyboard'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<EditableText>(find.byType(EditableText).first)
            .focusNode
            .hasFocus,
        isFalse);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'shell retains shelf state and scroll when switching primary tabs',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    app.api.bookshelfBookCount = 100;
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player, const AppShell());
    await tester.tap(find.byIcon(Icons.library_books_rounded).last);
    await tester.pumpAndSettle();
    final shelfState = tester.state(find.byType(BookshelfPage));
    final scroll = tester.state<ScrollableState>(find
        .descendant(
            of: find.byType(BookshelfPage), matching: find.byType(Scrollable))
        .first);
    scroll.position.jumpTo(200);
    await tester.pumpAndSettle();
    final requests = app.api.gets.where((path) => path == '/api/books').length;
    await tester.tap(find.byIcon(Icons.playlist_play_rounded).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.library_books_rounded).last);
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(BookshelfPage)), same(shelfState));
    expect(scroll.position.pixels, 200);
    expect(app.api.gets.where((path) => path == '/api/books').length, requests);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shell refreshes retained shelf after leaving search',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player, const AppShell());
    await tester.tap(find.byIcon(Icons.library_books_rounded).last);
    await tester.pumpAndSettle();
    final shelfState = tester.state(find.byType(BookshelfPage));
    await tester.tap(find.byIcon(Icons.search_rounded).first);
    await tester.pumpAndSettle();
    app.api.bookshelfBookTitle = 'Newly Added Book';
    await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(BookshelfPage)), same(shelfState));
    expect(find.text('Newly Added Book'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('playback ticks do not rebuild the shell page subtree',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player, const AppShell());
    await tester.tap(find.byIcon(Icons.library_books_rounded).last);
    await tester.pumpAndSettle();
    final shelfElement = tester.element(find.byType(BookshelfPage));
    final shelfWidget = shelfElement.widget;
    final requests = app.api.gets.length;
    for (var tick = 0; tick < 5; tick++) {
      player.advance();
      await tester.pump();
      expect(shelfElement.widget, same(shelfWidget));
    }
    expect(app.api.gets.length, requests);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'creating a user initializes an empty form without an existing user',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player, const AdminUsersV2Page());
    await tester.tap(find.widgetWithText(ElevatedButton, 'Create'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'shared book picker searches author and prevents selecting existing books',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(
        tester,
        app,
        player,
        const BookPickerDialog(
          books: [
            Book(
                id: 'first',
                libraryId: 'lib',
                title: 'First',
                author: 'Writer A'),
            Book(
                id: 'second',
                libraryId: 'lib',
                title: 'Second',
                author: 'Writer B'),
          ],
          existingIds: {'first'},
          coverShape: CoverShape.square,
        ));
    await tester.enterText(find.byType(TextField), 'Writer B');
    await tester.pumpAndSettle();
    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'shared text input owns its controller through the closing animation',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    String? saved;
    await _pump(
        tester,
        app,
        player,
        Builder(
            builder: (context) => TextButton(
                onPressed: () async {
                  saved = await showTextInputDialog(context,
                      title: 'Edit note',
                      action: 'Save',
                      initialValue: 'Old note');
                },
                child: const Text('Open input'))));
    await tester.tap(find.text('Open input'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Updated note');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(saved, 'Updated note');
    expect(tester.takeException(), isNull);
  });

  testWidgets('chapter browsing and editor use the same main/extra selection',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    var selected = 'main';
    await _pump(
        tester,
        app,
        player,
        StatefulBuilder(
            builder: (context, update) => ChapterTypeSelector(
                activeTab: selected,
                mainCount: 10,
                extraCount: 2,
                onChanged: (tab) => update(() => selected = tab))));
    await tester.tap(find.text('Extra (2)'));
    await tester.pumpAndSettle();
    expect(selected, 'extra');
    await tester.tap(find.text('Main (10)'));
    await tester.pumpAndSettle();
    expect(selected, 'main');
    expect(tester.takeException(), isNull);
  });

  for (final twofa in [false, true]) {
    testWidgets(
        '${twofa ? "two-factor" : "access-code"} prompt releases its controller after dismissal',
        (tester) async {
      final app = _PromptApp(twofa);
      final player = _ReadingPlayer();
      addTearDown(app.dispose);
      addTearDown(player.dispose);
      app.savedServers = [
        const SavedServerProfile(
          serverUrl: 'https://server.test',
          activeUrl: 'https://server.test',
          username: 'user',
          password: 'password',
          label: 'Prompt server',
        )
      ];
      await _pump(tester, app, player, const LoginPage());
      await tester.tap(find.text('user'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final controller =
          tester.widget<TextField>(find.byType(TextField)).controller!;
      await tester.enterText(find.byType(TextField), '123456');
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(() => controller.addListener(() {}), throwsFlutterError);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'statistics refresh cancels previous queries and ignores a response after disposal',
      (tester) async {
    final app = _StatisticsApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player, const AdminStatisticsPage(),
        settle: false);
    app.api.requests.single.response
        .complete(app.api._response('/api/system/statistics', {}));
    await tester.pumpAndSettle();
    final refresh =
        tester.widget<PageListView>(find.byType(PageListView)).onRefresh!;
    final old = refresh();
    final current = refresh();
    expect(app.api.requests[1].token!.isCancelled, isTrue);
    app.api.requests[2].response
        .complete(app.api._response('/api/system/statistics', {
      'overview': {'total_libraries': 9, 'rss_libraries': 9}
    }));
    await current;
    app.api.requests[1].response
        .complete(app.api._response('/api/system/statistics', {
      'overview': {'total_libraries': 2, 'rss_libraries': 2}
    }));
    await old;
    await tester.pumpAndSettle();
    expect(find.text('Local 0 · WebDAV 0 · RSS 9'), findsOneWidget);
    final closing = refresh();
    await tester.pumpWidget(const SizedBox());
    expect(app.api.requests.last.token!.isCancelled, isTrue);
    app.api.requests.last.response
        .complete(app.api._response('/api/system/statistics', {}));
    await closing;
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'statistics failures show retry and a successful retry restores the report',
      (tester) async {
    final app = _StatisticsApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player, const AdminStatisticsPage(),
        settle: false);
    app.api.requests.single.response.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.byType(LoadErrorView), findsOneWidget);
    await tester.tap(find.text('Retry'));
    app.api.requests.last.response
        .complete(app.api._response('/api/system/statistics', {}));
    await tester.pumpAndSettle();
    expect(find.byType(LoadErrorView), findsNothing);
    expect(find.text('Statistics'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'sleep policies remain independent of views, pause minutes and replace each other',
      (tester) async {
    var playing = true;
    var expirations = 0;
    final sleep = PlaybackSleep(
        isPlaying: () => playing,
        onChanged: () {},
        onExpire: () async {
          expirations++;
        });
    sleep.minutes(1);
    await tester.pump(const Duration(seconds: 20));
    expect(sleep.seconds, 40);
    playing = false;
    await tester.pump(const Duration(seconds: 90));
    expect(sleep.seconds, 40);
    sleep.chapterCount(2, 'first');
    expect(sleep.seconds, isNull);
    expect(sleep.chapterChanged('first'), isFalse);
    expect(sleep.chapterChanged('second'), isFalse);
    expect(sleep.episodes, 1);
    expect(sleep.chapterChanged('third'), isTrue);
    expect(sleep.episodes, isNull);
    playing = true;
    sleep.chapterCount(2, 'third');
    sleep.minutes(1);
    expect(sleep.episodes, isNull);
    await tester.pump(const Duration(seconds: 60));
    expect(expirations, 1);
    expect(sleep.seconds, isNull);
    sleep.minutes(1);
    sleep.dispose();
    await tester.pump(const Duration(seconds: 90));
    expect(expirations, 1);
  });

  test(
      'shell navigation keeps detail routes exclusive and restores the correct parent',
      () {
    final navigation = ShellNavigation.fromQuery({
      'page': 'mine',
      'book': 'book',
      'chapter': 'chapter',
      'series': 'ignored-series',
      'playlist': 'ignored-playlist',
    });
    expect(navigation.bookId, 'book');
    expect(navigation.chapterId, 'chapter');
    expect(navigation.seriesId, isNull);
    expect(navigation.playlistId, isNull);
    expect(navigation.navDestination, AppDestination.bookshelf);
    navigation.closeDetail();
    expect(navigation.destination, AppDestination.mine);
    navigation.openSearch(AppDestination.playlists);
    expect(navigation.backDestination, AppDestination.playlists);
    navigation.openDetail(DetailDestination.series, 'series',
        chapter: 'ignored');
    expect(navigation.bookId, isNull);
    expect(navigation.chapterId, isNull);
    navigation.go(AppDestination.home);
    expect(navigation.hasDetail, isFalse);
    navigation.openPluginLogs(
        PluginItem.fromJson({'id': 'plugin', 'name': 'Plugin'}));
    expect(navigation.navDestination, AppDestination.plugins);
    expect(navigation.backDestination, AppDestination.plugins);
    navigation.openAbout('2.0.5');
    expect(navigation.activePluginLogs, isNull);
    expect(navigation.aboutBackendVersion, '2.0.5');
    expect(hidesMiniPlayer(navigation.destination), isTrue);
  });

  testWidgets('shared scrolling text stays bounded and releases its ticker',
      (tester) async {
    Widget content(String text, {bool disableAnimations = false}) =>
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: disableAnimations),
            child: Center(
                child: SizedBox(
                    width: 100,
                    height: 40,
                    child: ScrollingText(
                        text: text, style: const TextStyle(fontSize: 16)))),
          ),
        );
    await tester.pumpWidget(content('A very long chapter title that scrolls'));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(content('A very long chapter title that scrolls',
        disableAnimations: true));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(content('Short'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
  const book = Book(id: 'book', libraryId: 'lib', title: 'Book');
  const chapter = Chapter(
      id: 'chapter',
      bookId: 'book',
      title: 'Chapter',
      path: '/server/chapter.strm',
      chapterIndex: 0);
  const otherBook =
      Book(id: 'other-book', libraryId: 'lib', title: 'Other Book');

  testWidgets('display settings open collapsed and only expand one section',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    Widget menu() => DisplayFilterMenu(
          sortBy: 'title',
          sortOptions: const [
            DisplayFilterSortOption(value: 'title', label: 'Title order'),
          ],
          iconSize: IconSizeSetting.medium,
          coverShape: CoverShape.rect,
          viewMode: BookshelfViewMode.grid,
          onSortChanged: (_) {},
          onIconSizeChanged: (_) {},
          onCoverShapeChanged: (_) {},
          onViewModeChanged: (_) {},
        );
    await _pump(tester, app, player, menu());
    for (final hidden in ['List', 'Title order', 'Large', '3:4']) {
      expect(find.text(hidden), findsNothing);
    }
    await tester.tap(find.text('View Mode'));
    await tester.pump();
    expect(find.text('List'), findsOneWidget);
    await tester.tap(find.text('Sort'));
    await tester.pump();
    expect(find.text('List'), findsNothing);
    expect(find.text('Title order'), findsOneWidget);
    await tester.tap(find.text('Icon Size'));
    await tester.pump();
    expect(find.text('Title order'), findsNothing);
    expect(find.text('Large'), findsOneWidget);
    await tester.tap(find.text('Cover Shape'));
    await tester.pump();
    expect(find.text('Large'), findsNothing);
    expect(find.text('3:4'), findsOneWidget);
    await tester.tap(find.text('Cover Shape'));
    await tester.pump();
    expect(find.text('3:4'), findsNothing);
    await tester.tap(find.text('View Mode'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, app, player, menu());
    expect(find.text('List'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('series view mode persists without changing bookshelf mode',
      (tester) async {
    final app = _ReadingApp();
    app.api.settingsPayload['settings_json'] = {
      'bookshelf_view_mode': 'list',
      'series_view_mode': 'grid',
    };
    final player = _ReadingPlayer();
    final opened = <String>[];
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    Widget page() => SeriesDetailPage(
        seriesId: 'series', onBack: () {}, openBook: opened.add);
    await _pump(tester, app, player, page());
    expect(find.byType(BookshelfListTile), findsNothing);
    await tester.tap(find.byIcon(Icons.filter_list_rounded));
    await tester.pumpAndSettle();
    expect(find.text('List'), findsNothing);
    await tester.tap(find.text('View Mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('List'));
    await tester.pumpAndSettle();
    expect(app.api.settingsUpdates.single, {'series_view_mode': 'list'});
    expect(
        asMap(app.api.settingsPayload['settings_json'])['bookshelf_view_mode'],
        'list');
    expect(find.byType(BookshelfListTile), findsNWidgets(3));
    await tester.tap(find.text('Other Book'));
    expect(opened, ['other-book']);
    await tester.tap(find.text('Select Mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selected Book'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, app, player, page());
    expect(find.byType(BookshelfListTile), findsNWidgets(3));
    await tester.tap(find.byIcon(Icons.filter_list_rounded));
    await tester.pumpAndSettle();
    expect(find.text('List'), findsNothing);
    await tester.tap(find.text('View Mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grid (Default)'));
    await tester.pumpAndSettle();
    expect(app.api.settingsUpdates.last, {'series_view_mode': 'grid'});
    expect(
        asMap(app.api.settingsPayload['settings_json'])['bookshelf_view_mode'],
        'list');
    expect(find.byType(BookshelfListTile), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('player views do not add desktop window mode buttons',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _ReadingApp();
    final player = _ReadingPlayer()
      ..currentBook = book
      ..currentChapter = chapter;
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player, const MiniPlayer());
    expect(find.byTooltip('Chapters'), findsOneWidget);
    expect(find.byIcon(Icons.picture_in_picture_alt_rounded), findsNothing);
    expect(find.byTooltip('Mini window'), findsNothing);
    player.isExpanded = true;
    await _pump(tester, app, player, const ExpandedPlayerOverlay());
    expect(find.byIcon(Icons.picture_in_picture_alt_rounded), findsNothing);
    expect(find.byTooltip('Mini window'), findsNothing);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final coverShape in ['rect', 'square']) {
    for (final collapsed in [false, true]) {
      testWidgets(
          'mini cover stays square ($coverShape, collapsed: $collapsed)',
          (tester) async {
        final app = _ReadingApp();
        app.settings = {'bookshelf_cover_shape': coverShape};
        final player = _ReadingPlayer()
          ..currentBook = book
          ..currentChapter = chapter
          ..isMiniCollapsed = collapsed;
        addTearDown(app.dispose);
        addTearDown(player.dispose);
        await _pump(tester, app, player, const MiniPlayer());
        final cover = find.byType(CoverImage);
        expect(cover, findsOneWidget);
        final bounds = tester.getSize(cover);
        expect(bounds.width, bounds.height);
        expect(tester.widget<CoverImage>(cover).radius, 12);
        expect(find.ancestor(of: cover, matching: find.byType(ClipOval)),
            findsNothing);
        if (collapsed) {
          final squareContainer = find.ancestor(
              of: cover,
              matching: find.byWidgetPredicate((widget) =>
                  widget is Container &&
                  widget.decoration is BoxDecoration &&
                  (widget.decoration as BoxDecoration).shape ==
                      BoxShape.rectangle &&
                  (widget.decoration as BoxDecoration).borderRadius ==
                      BorderRadius.circular(14) &&
                  widget.clipBehavior == Clip.antiAlias));
          expect(squareContainer, findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('same STRM chapter bookmark seeks without reloading the source',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer()
      ..currentBook = book
      ..currentChapter = chapter
      ..isPlaying = false;
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player, const BookBookmarkPanel(book: book));
    await tester.tap(find.text('Remember this'));
    await tester.pumpAndSettle();
    expect(player.bookmarkPosition, 12.5);
    expect(player.seekCalls, 1);
    expect(player.playCalls, 0);
    expect(player.resumeCalls, 1);
    expect(app.api.gets, isNot(contains('/api/books/book/chapters')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('immersive bookmarks are compact and follow the playing book',
      (tester) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _ReadingApp();
    app.api.includeOtherBook = true;
    final player = _ReadingPlayer()
      ..currentBook = book
      ..currentChapter = chapter;
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player, const BookBookmarkDialog());
    expect(find.text('Book'), findsOneWidget);
    expect(find.text('Saved Chapter'), findsOneWidget);
    expect(find.text('Incorrect book entry'), findsNothing);
    expect(find.text('0/2000'), findsNothing);
    expect(
        tester.getSize(find.byType(BookBookmarkPanel)).height, lessThan(400));

    player.currentBook = otherBook;
    player.currentChapter = const Chapter(
        id: 'other-chapter',
        bookId: 'other-book',
        title: 'Other Chapter',
        path: '/server/other.strm',
        chapterIndex: 0);
    player.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Saved Chapter'), findsNothing);
    expect(find.text('Other Book'), findsOneWidget);
    expect(find.text('Other Chapter'), findsOneWidget);
    expect(find.text('Incorrect book entry'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('old bookmark response cannot replace the new book list',
      (tester) async {
    final app = _ReadingApp();
    final oldResponse = Completer<Response<dynamic>>();
    app.api.pendingBookmarks['/api/bookmarks/books/book'] = oldResponse;
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    // Keep the same widget state to exercise didUpdateWidget, not just keys.
    final selected = ValueNotifier<Book>(book);
    addTearDown(selected.dispose);
    final panel = ValueListenableBuilder<Book>(
        valueListenable: selected,
        builder: (context, value, child) => BookBookmarkPanel(book: value));
    await _pump(tester, app, player, panel, settle: false);
    selected.value = otherBook;
    await tester.pumpAndSettle();
    expect(find.text('Other Chapter'), findsOneWidget);
    oldResponse.complete(Response(
        requestOptions: RequestOptions(path: '/api/bookmarks/books/book'),
        data: {
          'total': 1,
          'items': [
            {
              'book_id': 'book',
              'chapter_title': 'Late old bookmark',
              'position': 30,
            }
          ]
        }));
    await tester.pumpAndSettle();
    expect(find.text('Other Chapter'), findsOneWidget);
    expect(find.text('Late old bookmark'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('many immersive bookmarks scroll within mobile dialog bounds',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _ReadingApp();
    app.api.bookmarkCount = 40;
    final player = _ReadingPlayer()
      ..currentBook = book
      ..currentChapter = chapter;
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player, const BookBookmarkDialog());
    expect(tester.getSize(find.byType(BookBookmarkPanel)).height,
        lessThanOrEqualTo(844 * 0.8));
    expect(find.byType(ListView), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('cover progress only marks true zero and hundred as unread/read',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    for (final (percentage, label) in [
      (0.0, 'Unread'),
      (100.0, 'Read'),
      (99.9, '99%'),
      (0.1, '1%'),
    ]) {
      await _pump(
          tester,
          app,
          player,
          SizedBox(
            width: 180,
            child: BookCard(
              book: Book(
                  id: 'book',
                  libraryId: 'lib',
                  title: 'Book',
                  progressPercent: percentage),
              onTap: () {},
            ),
          ));
      expect(find.text(label), findsOneWidget);
    }
    app.settings = {
      'settings_json': {'bookshelf_progress_enabled': false}
    };
    await _pump(
        tester,
        app,
        player,
        SizedBox(
            width: 180,
            child: BookCard(
                book: const Book(
                    id: 'book',
                    libraryId: 'lib',
                    title: 'Book',
                    progressPercent: 100),
                onTap: () {})));
    expect(find.text('Read'), findsNothing);
  });

  testWidgets(
      'book and series cards show only known author and narrator credits',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    for (final (author, narrator, listCredits, gridCredits)
        in <(String?, String?, String, String)>[
      (null, null, '', ''),
      ('Unknown', 'unknow', '', ''),
      (' 未知作者 ', '未知演播', '', ''),
      (' 作者 ', 'Unknown Narrator', '作者', '作者'),
      ('UNKNOWN AUTHOR', ' 演播者 ', '演播者', '演播者'),
      ('作者', '演播者', '作者 · 演播者', '作者'),
      ('未知君', 'Unknown Stories', '未知君 · Unknown Stories', '未知君'),
    ]) {
      expect(bookCredits(author, narrator), listCredits);
      expect(bookPrimaryCredit(author, narrator), gridCredits);
      for (final mode in BookshelfViewMode.values) {
        final expected =
            mode == BookshelfViewMode.grid ? gridCredits : listCredits;
        for (final series in [false, true]) {
          await _pump(
            tester,
            app,
            player,
            SizedBox(
              width: mode == BookshelfViewMode.list ? 360 : 180,
              child: series
                  ? SeriesCard(
                      series: Series(
                          id: 'series',
                          libraryId: 'lib',
                          title: 'Collection',
                          author: author,
                          narrator: narrator),
                      viewMode: mode,
                      onTap: () {},
                    )
                  : BookCard(
                      book: Book(
                          id: 'book',
                          libraryId: 'lib',
                          title: 'Book',
                          author: author,
                          narrator: narrator),
                      viewMode: mode,
                      onTap: () {},
                    ),
            ),
          );
          if (expected.isNotEmpty) {
            expect(find.text(expected), findsOneWidget);
          } else {
            expect(
                find.byWidgetPredicate(
                  (widget) => widget is Text && widget.data == '',
                ),
                findsNothing);
          }
          if (mode == BookshelfViewMode.grid && listCredits != gridCredits) {
            expect(find.text(listCredits), findsNothing);
          }
          for (final placeholder in [
            'Unknown',
            'unknow',
            '未知作者',
            '未知演播',
            'Unknown Author',
            'Unknown Narrator'
          ]) {
            expect(find.text(placeholder), findsNothing);
          }
          expect(tester.takeException(), isNull);
        }
      }
    }
  });

  testWidgets(
      '1500 chapter history is lazy, bounded and confirmed before clear',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(
        tester,
        app,
        player,
        HistoryPage(
            openBook: (bookId, chapterId) {},
            onBack: () {},
            openBookshelf: () {}));
    expect(app.api.gets, isNot(contains('/api/history/books/book/chapters')));
    expect(find.text('Latest Chapter'), findsOneWidget);
    expect(find.text('75%'), findsOneWidget);
    await tester.tap(find.text('Large Book'));
    await tester.pumpAndSettle();
    expect(find.text('Chapter 0'), findsOneWidget);
    expect(find.text('Chapter 50'), findsNothing);
    final next = find.byTooltip('Next chapters');
    await tester.scrollUntilVisible(next, 400);
    await tester.pumpAndSettle();
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('Chapter 0'), findsNothing);
    expect(find.text('Chapter 50'), findsOneWidget);
    final select = find.text('Select');
    await tester.scrollUntilVisible(select, -500);
    await tester.pumpAndSettle();
    await tester.tap(select);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    expect(app.api.deletes, isEmpty);
    expect(find.text('Also clear playback progress'), findsOneWidget);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(app.api.deletes.single['all'], isTrue);
    expect(app.api.deletes.single['clear_progress'], isTrue);
    expect(find.text('Large Book'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('book bookmark jumps to its exact fractional saved position',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(
        tester,
        app,
        player,
        const BookBookmarkPanel(
            book: Book(id: 'book', libraryId: 'lib', title: 'Book')));
    await tester.tap(find.text('Remember this'));
    await tester.pumpAndSettle();
    expect(player.bookmarkPosition, 12.5);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bookmark header hides position and expanded rows show progress',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player, BookmarksPage(onBack: () {}));
    expect(find.text('Book with bookmarks'), findsOneWidget);
    expect(find.text('00:00:00'), findsNothing);
    expect(find.text('Saved Chapter'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(app.api.gets, isNot(contains('/api/bookmarks/books/book')));
    await tester.tap(find.text('Book with bookmarks'));
    await tester.pumpAndSettle();
    expect(find.text('Saved Chapter'), findsOneWidget);
    expect(find.text('00:00:12'), findsOneWidget);
    expect(find.text('13%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 390.0, 1518.0]) {
    for (final note in ['', 'Remember this', 'Long note\n' * 8]) {
      testWidgets(
          'expanded bookmarks fit their contents at $width pixels (note length: ${note.length})',
          (tester) async {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final app = _ReadingApp();
        app.api.bookmarkNote = note;
        final player = _ReadingPlayer();
        addTearDown(app.dispose);
        addTearDown(player.dispose);
        await _pump(tester, app, player, BookmarksPage(onBack: () {}));
        await tester.tap(find.text('Book with bookmarks'));
        await tester.pumpAndSettle();

        final title = tester.getRect(find.text('Saved Chapter'));
        final time = tester.getRect(find.text('00:00:12'));
        final progress = tester.getRect(find.byType(LinearProgressIndicator));
        final panel = tester.getRect(find.byType(BookBookmarkPanel));
        expect(time.top, greaterThan(title.bottom));
        expect(progress.top, greaterThan(time.bottom));
        // Only the row padding and percentage label may follow the bar.
        expect(panel.bottom - progress.bottom, lessThan(32));
        final editButton = find.ancestor(
            of: find.byTooltip('Edit note'), matching: find.byType(IconButton));
        expect(tester.getTopLeft(editButton).dy, closeTo(title.top, 1));
        expect(find.byIcon(Icons.access_time_rounded), findsOneWidget);
        expect(find.text('No note'), findsNothing);
        if (note.isEmpty) {
          expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsNothing);
        } else {
          final noteRect = tester.getRect(find.text(note));
          expect(noteRect.top, greaterThan(time.bottom));
          expect(progress.top, greaterThan(noteRect.bottom));
          expect(
              find.byIcon(Icons.chat_bubble_outline_rounded), findsOneWidget);
          expect(tester.widget<Text>(find.text(note)).maxLines, 3);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('expanded bookmarks scroll with the page instead of a fixed box',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _ReadingApp();
    app.api.bookmarkCount = 12;
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player, BookmarksPage(onBack: () {}));
    await tester.tap(find.text('Book with bookmarks'));
    await tester.pumpAndSettle();
    final panel = find.byType(BookBookmarkPanel);
    final list = find.descendant(of: panel, matching: find.byType(ListView));
    expect(tester.widget<ListView>(list).physics,
        isA<NeverScrollableScrollPhysics>());
    final before = tester.getTopLeft(panel).dy;
    await tester.drag(find.text('Saved Chapter').first, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(panel).dy, lessThan(before - 100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('unread menu requires confirmation and cancel preserves progress',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(
        tester,
        app,
        player,
        BookshelfPage(
            openBook: (_) {},
            openSeries: (_) {},
            openLibraries: () {},
            openSearch: () {}));
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selected Book'));
    await tester.pumpAndSettle();
    expect(find.text('Mark as unread'), findsNothing);
    await tester.tap(find.byTooltip('Batch Actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as unread'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('all their playback progress'), findsOneWidget);
    expect(app.api.readStatuses, isEmpty);
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect(app.api.readStatuses, isEmpty);
    await tester.tap(find.byTooltip('Batch Actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as unread'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Mark as unread')));
    await tester.pumpAndSettle();
    expect(app.api.readStatuses.single['read'], isFalse);
    expect(app.api.readStatuses.single['book_ids'], ['book']);
    expect(find.text('Unread'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bookshelf switches modes, persists them and retains selection',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    final openedBooks = <String>[];
    final openedSeries = <String>[];
    app.api.includeBookshelfSeries = true;
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    final page = BookshelfPage(
        openBook: openedBooks.add,
        openSeries: openedSeries.add,
        openLibraries: () {},
        openSearch: () {});
    await _pump(tester, app, player, page);
    expect(find.byType(BookshelfListTile), findsNothing);
    await tester.tap(find.byIcon(Icons.filter_list_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View Mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('List'));
    await tester.pumpAndSettle();
    expect(app.api.settingsUpdates.last, {'bookshelf_view_mode': 'list'});
    expect(find.byType(BookshelfListTile), findsNWidgets(2));
    await tester.tap(find.text('Selected Book'));
    await tester.tap(find.text('Test Collection'));
    expect(openedBooks, ['book']);
    expect(openedSeries, ['shelf-series']);
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selected Book'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.filter_list_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View Mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grid (Default)'));
    await tester.pumpAndSettle();
    expect(app.api.settingsUpdates.last, {'bookshelf_view_mode': 'grid'});
    expect(tester.widget<BookCard>(find.byType(BookCard)).selected, isTrue);
    expect(openedBooks, ['book']);
    await tester.tap(find.byIcon(Icons.filter_list_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View Mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('List'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, app, player, page);
    expect(find.byType(BookshelfListTile), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  for (final width in [390.0, 1280.0]) {
    for (final selectionMode in [false, true]) {
      testWidgets(
          'list progress spans the content at $width pixels (selection: $selectionMode)',
          (tester) async {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final app = _ReadingApp();
        final player = _ReadingPlayer();
        addTearDown(app.dispose);
        addTearDown(player.dispose);
        Widget card(double progress) => Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: BookCard(
                  book: Book(
                      id: 'book',
                      libraryId: 'lib',
                      title: 'Book',
                      progressPercent: progress),
                  viewMode: BookshelfViewMode.list,
                  selectionMode: selectionMode,
                  selected: selectionMode,
                  onTap: () {},
                ),
              ),
            );
        for (final progress in [35.0, 100.0]) {
          await _pump(tester, app, player, card(progress));
          final tileRect = tester.getRect(find.byType(BookshelfListTile));
          final titleRect = tester.getRect(find.text('Book'));
          final progressRect =
              tester.getRect(find.byType(LinearProgressIndicator));
          expect(progressRect.left, closeTo(titleRect.left, 0.1));
          expect(progressRect.right, closeTo(tileRect.right - 12, 0.1));
          expect(progressRect.width, closeTo(tileRect.width - 100, 0.1));
          expect(
              tester
                  .widget<LinearProgressIndicator>(
                      find.byType(LinearProgressIndicator))
                  .value,
              progress / 100);
          expect(find.text(progress == 100 ? 'Read' : '35%'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
        app.settings = {
          'settings_json': {'bookshelf_progress_enabled': false}
        };
        await _pump(tester, app, player, card(100));
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(find.text('Read'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final viewMode in ['grid', 'list']) {
    for (final iconSize in ['small', 'medium', 'large']) {
      testWidgets(
          'long bookshelf titles stay on one line in $viewMode with $iconSize covers',
          (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final app = _ReadingApp();
        final player = _ReadingPlayer();
        app.api
          ..includeBookshelfSeries = true
          ..bookshelfBookTitle =
              '超长书名${List.filled(6, '用于验证单行省略的较长书籍名称').join()}'
          ..bookshelfSeriesTitle =
              '超长系列名${List.filled(6, '用于验证单行省略的较长系列名称').join()}';
        app.api.settingsPayload['settings_json'] = {
          'bookshelf_view_mode': viewMode,
          'bookshelf_icon_size': iconSize,
        };
        addTearDown(app.dispose);
        addTearDown(player.dispose);
        await _pump(
            tester,
            app,
            player,
            BookshelfPage(
                openBook: (_) {},
                openSeries: (_) {},
                openLibraries: () {},
                openSearch: () {}));
        for (final title in [
          app.api.bookshelfBookTitle,
          app.api.bookshelfSeriesTitle
        ]) {
          final finder = find.text(title);
          expect(tester.widget<Text>(finder).maxLines, 1);
          expect(tester.widget<Text>(finder).overflow, TextOverflow.ellipsis);
          expect(tester.getSize(finder).height, lessThan(25));
        }
        expect(tester.takeException(), isNull);
      });
    }
    for (final grouped in [false, true]) {
      testWidgets(
          'bookshelf $viewMode keeps incremental loading (grouped: $grouped)',
          (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final app = _ReadingApp();
        final player = _ReadingPlayer();
        app.api.bookshelfBookCount = 150;
        app.api.settingsPayload['settings_json'] = {
          'bookshelf_view_mode': viewMode,
          'bookshelf_sort_by': grouped ? 'title' : 'created_at',
        };
        addTearDown(app.dispose);
        addTearDown(player.dispose);
        await _pump(
            tester,
            app,
            player,
            BookshelfPage(
                openBook: (_) {},
                openSeries: (_) {},
                openLibraries: () {},
                openSearch: () {}));
        expect(find.byType(BookCard), findsNWidgets(50));
        expect(find.byType(BookshelfListTile),
            viewMode == 'list' ? findsNWidgets(50) : findsNothing);
        final mainScroll = find.byType(Scrollable).first;
        final scrollPosition =
            tester.state<ScrollableState>(mainScroll).position;
        scrollPosition.jumpTo(scrollPosition.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(find.byType(BookCard), findsNWidgets(100));
        scrollPosition.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.filter_list_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.text('View Mode'));
        await tester.pumpAndSettle();
        await tester
            .tap(find.text(viewMode == 'grid' ? 'List' : 'Grid (Default)'));
        await tester.pumpAndSettle();
        expect(find.byType(BookCard), findsNWidgets(100));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('series selection marks books through the operations menu',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    final openedBooks = <String>[];
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(
        tester,
        app,
        player,
        SeriesDetailPage(
            seriesId: 'series', onBack: () {}, openBook: openedBooks.add));
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    expect(find.text('Mark as read'), findsNothing);
    await tester.tap(find.text('Selected Book'));
    await tester.pumpAndSettle();
    expect(openedBooks, isEmpty);
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('Batch Actions'));
    await tester.pumpAndSettle();
    expect(find.text('Remove from series'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    await tester.tap(find.text('Mark as read'));
    await tester.pumpAndSettle();
    expect(app.api.readStatuses.single, {
      'book_ids': ['book'],
      'read': true
    });
    expect(find.text('Read'), findsOneWidget);
    expect(find.text('0 selected'), findsOneWidget);

    await tester.tap(find.text('Select All'));
    await tester.pumpAndSettle();
    expect(find.text('3 selected'), findsOneWidget);
    await tester.tap(find.text('Select All'));
    await tester.pumpAndSettle();
    expect(find.text('0 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selected Book'));
    await tester.pumpAndSettle();
    expect(openedBooks, ['book']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('series unread confirmation cancels safely and clears on confirm',
      (tester) async {
    final app = _ReadingApp();
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player,
        SeriesDetailPage(seriesId: 'series', onBack: () {}, openBook: (_) {}));
    await tester.tap(find.text('Select Mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selected Book'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Batch Actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as unread'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('all their playback progress'), findsOneWidget);
    expect(app.api.readStatuses, isEmpty);
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Cancel')));
    await tester.pumpAndSettle();
    expect(app.api.readStatuses, isEmpty);
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('Batch Actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as unread'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Mark as unread')));
    await tester.pumpAndSettle();
    expect(app.api.readStatuses.single, {
      'book_ids': ['book'],
      'read': false
    });
    expect(tester.takeException(), isNull);
  });

  for (final deleteSourceFiles in [false, true]) {
    testWidgets(
        'series deletion uses bookshelf confirmation (source files: $deleteSourceFiles)',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = _ReadingApp()
        ..user = const User(id: 'admin', username: 'Admin', role: 'admin');
      app.api.settingsPayload['series_sort_by'] = 'title';
      final player = _ReadingPlayer();
      addTearDown(app.dispose);
      addTearDown(player.dispose);
      await _pump(
          tester,
          app,
          player,
          SeriesDetailPage(
              seriesId: 'series', onBack: () {}, openBook: (_) {}));
      expect(find.byTooltip('Manage Series'), findsOneWidget);
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Selected Book'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alpha Book'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Batch Actions'));
      await tester.pumpAndSettle();
      expect(find.text('Remove from series'), findsNothing);
      await tester.tap(find.text('Delete'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Remove 2 selected books'), findsOneWidget);
      expect(find.text('Delete local source files too'), findsOneWidget);
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
      expect(app.api.bookDeletes, isEmpty);
      expect(app.api.seriesUpdates, isEmpty);
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Cancel')));
      await tester.pumpAndSettle();
      expect(app.api.bookDeletes, isEmpty);
      expect(find.text('2 selected'), findsOneWidget);
      expect(app.api.seriesUpdates, isEmpty);
      await tester.tap(find.byTooltip('Batch Actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pump(const Duration(milliseconds: 300));
      if (deleteSourceFiles) {
        await tester.tap(find.byType(Checkbox));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Delete')));
      await tester.pumpAndSettle();
      expect(app.api.seriesUpdates, isEmpty);
      expect(app.api.bookDeletes, [
        {'path': '/api/books/book', 'delete_files': deleteSourceFiles},
        {'path': '/api/books/alpha-book', 'delete_files': deleteSourceFiles},
      ]);
      expect(app.api.deletes, isEmpty);
      expect(find.text('Selected Book'), findsNothing);
      expect(find.text('Other Book'), findsOneWidget);
      expect(find.text('Alpha Book'), findsNothing);
      expect(find.text('Select'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('remote series deletion keeps source file option hidden',
      (tester) async {
    final app = _ReadingApp()
      ..user = const User(id: 'admin', username: 'Admin', role: 'admin');
    app.api.seriesLibraryType = 'webdav';
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player,
        SeriesDetailPage(seriesId: 'series', onBack: () {}, openBook: (_) {}));
    await tester.tap(find.text('Select Mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selected Book'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Batch Actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Delete local source files too'), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Delete')));
    await tester.pumpAndSettle();
    expect(app.api.bookDeletes.single,
        {'path': '/api/books/book', 'delete_files': false});
    expect(app.api.seriesUpdates, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('series marks more than 200 books in bounded batches',
      (tester) async {
    final app = _ReadingApp();
    app.api.seriesBookIds = List.generate(201, (index) => 'batch-$index');
    final player = _ReadingPlayer();
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    await _pump(tester, app, player,
        SeriesDetailPage(seriesId: 'series', onBack: () {}, openBook: (_) {}));
    await tester.tap(find.text('Select Mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select All'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Batch Actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as read'));
    await tester.pumpAndSettle();
    expect(app.api.readStatuses, hasLength(2));
    expect(app.api.readStatuses[0]['book_ids'], hasLength(200));
    expect(app.api.readStatuses[1]['book_ids'], ['batch-200']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('late series response cannot replace a newly opened series',
      (tester) async {
    final app = _ReadingApp();
    final response = Completer<Response<dynamic>>();
    app.api.pendingSeries['/api/v1/series/series'] = response;
    final player = _ReadingPlayer();
    final selected = ValueNotifier<String>('series');
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    addTearDown(selected.dispose);
    await _pump(
        tester,
        app,
        player,
        ValueListenableBuilder<String>(
          valueListenable: selected,
          builder: (context, id, child) =>
              SeriesDetailPage(seriesId: id, onBack: () {}, openBook: (_) {}),
        ),
        settle: false);
    selected.value = 'other-series';
    await tester.pumpAndSettle();
    expect(find.text('Other Series'), findsOneWidget);
    response.complete(Response(
      requestOptions: RequestOptions(path: '/api/v1/series/series'),
      data: {'id': 'series', 'title': 'Old Series', 'books': []},
    ));
    await tester.pumpAndSettle();
    expect(find.text('Old Series'), findsNothing);
    expect(find.text('Other Series'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (local, webdav, rss, percentage) in [
    (1, 1, 2, '50%'),
    (0, 0, 2, '100%'),
    (0, 0, 0, '0%'),
  ]) {
    testWidgets('statistics counts RSS libraries ($local/$webdav/$rss)',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = _ReadingApp();
      app.api.statisticsPayload.addAll({
        'overview': {
          'total_libraries': local + webdav + rss,
          'local_libraries': local,
          'webdav_libraries': webdav,
          'rss_libraries': rss,
        },
        'library_breakdown': rss == 0
            ? []
            : [
                {
                  'id': 'rss-library',
                  'name': 'RSS Fixture',
                  'library_type': 'rss',
                  'total_books': 1,
                  'total_chapters': 3,
                  'total_duration': 1800,
                }
              ],
      });
      final player = _ReadingPlayer();
      addTearDown(app.dispose);
      addTearDown(player.dispose);
      await _pump(tester, app, player, const AdminStatisticsPage());
      expect(find.text('Local $local · WebDAV $webdav · RSS $rss'),
          findsOneWidget);
      await tester.scrollUntilVisible(find.text('Library Mix'), 350);
      await tester.pumpAndSettle();
      final mix = find
          .ancestor(of: find.text('Library Mix'), matching: find.byType(Column))
          .first;
      expect(find.descendant(of: mix, matching: find.text('RSS')),
          findsNWidgets(2));
      final rssCount = find
          .ancestor(
              of: find.descendant(of: mix, matching: find.text('RSS')).first,
              matching: find.byType(Column))
          .first;
      expect(find.descendant(of: rssCount, matching: find.text('$rss')),
          findsOneWidget);
      final rssRow = find
          .ancestor(
              of: find.descendant(of: mix, matching: find.text('RSS')).last,
              matching: find.byType(Row))
          .first;
      expect(find.descendant(of: rssRow, matching: find.text(percentage)),
          findsOneWidget);
      final segments = find.descendant(
          of: mix,
          matching: find.byWidgetPredicate((widget) =>
              widget is Container &&
              widget.constraints?.maxWidth != null &&
              widget.constraints!.maxWidth.isFinite &&
              [Colors.orange, Colors.purple, const Color(0xff0ea5e9)]
                  .contains(widget.color)));
      expect(
          segments,
          findsNWidgets(
              [local, webdav, rss].where((count) => count > 0).length));
      if (rss > 0) {
        await tester.scrollUntilVisible(find.text('RSS Fixture'), 350);
        await tester.pumpAndSettle();
        expect(find.text('RSS Fixture'), findsOneWidget);
        expect(find.text('RSS'), findsWidgets);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
