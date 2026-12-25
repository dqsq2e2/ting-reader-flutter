import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api/api_error.dart';
import '../../core/models/models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/application_time_zone.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/home_layout.dart';
import '../../core/utils/locale.dart';
import '../../core/utils/urls.dart';
import '../../shared/app_scope.dart';
import '../../shared/cards/book_card.dart';
import '../../shared/common/common_widgets.dart';
import '../../shared/common/media_widgets.dart';

part 'home_hero.dart';
part 'home_sections.dart';
part 'home_models.dart';

enum _HomeSectionKey { recent, books, favorites, series, playlists }

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.openBook,
    required this.openBookshelf,
    required this.openHistory,
    required this.openSearch,
    required this.openPlaylists,
  });

  final ValueChanged<String> openBook;
  final VoidCallback openBookshelf;
  final VoidCallback openHistory;
  final VoidCallback openSearch;
  final VoidCallback openPlaylists;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _cacheKeyPrefix = 'home_cache_v1|';

  final Map<_HomeSectionKey, bool> _sectionLoading = {
    for (final key in _HomeSectionKey.values) key: true,
  };
  final Map<_HomeSectionKey, String?> _sectionErrors = {};
  final Set<_HomeSectionKey> _sectionLoaded = {};

  List<ProgressItem> _recent = [];
  int? _summaryListenMinutes;
  int? _summaryRecentCount;
  List<Book> _books = [];
  List<Book> _favorites = [];
  List<Series> _series = [];
  List<Playlist> _playlists = [];
  int _playlistCoverSeed = DateTime.now().microsecondsSinceEpoch;
  String? _activeHeroId;
  bool _hasCachedSnapshot = false;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _initializeAndLoad();
    });
  }

  String _cacheKeyFor(BuildContext context) {
    final identity = AppScope.appOf(context).libraryCacheIdentity;
    return '$_cacheKeyPrefix$identity';
  }

  void _initializeAndLoad() {
    final cachedPrefs = AppScope.appOf(context).cachedPreferences;
    if (cachedPrefs != null) {
      _applyCachedSnapshotFromPrefs(cachedPrefs);
    } else {
      unawaited(_restoreCachedSnapshotAsync());
    }
    unawaited(_load());
  }

  void _applyCachedSnapshotFromPrefs(SharedPreferences prefs) {
    if (!mounted) return;
    try {
      final raw = prefs.getString(_cacheKeyFor(context));
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final map = Map<String, dynamic>.from(decoded);
      setState(() {
        if (!_sectionLoaded.contains(_HomeSectionKey.recent)) {
          _recent =
              asMapList(map['recent']).map(ProgressItem.fromJson).toList();
          _summaryListenMinutes = _optionalInt(map['listen_minutes']);
          _summaryRecentCount = _optionalInt(map['recent_count']);
        }
        if (!_sectionLoaded.contains(_HomeSectionKey.books)) {
          _books = asMapList(map['books']).map(Book.fromJson).toList();
        }
        if (!_sectionLoaded.contains(_HomeSectionKey.favorites)) {
          _favorites = asMapList(map['favorites']).map(Book.fromJson).toList();
        }
        if (!_sectionLoaded.contains(_HomeSectionKey.series)) {
          _series = asMapList(map['series']).map(Series.fromJson).toList();
        }
        if (!_sectionLoaded.contains(_HomeSectionKey.playlists)) {
          _playlists =
              asMapList(map['playlists']).map(Playlist.fromJson).toList();
        }
        _hasCachedSnapshot = true;
      });
    } catch (_) {
      // Ignore corrupt cache; live requests will refresh all sections.
    }
  }

  Future<void> _restoreCachedSnapshotAsync() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      _applyCachedSnapshotFromPrefs(prefs);
    } catch (_) {
      // Ignore unavailable cache in headless or restricted environments.
    }
  }

  Future<void> _persistCachedSnapshot() async {
    if (!mounted) return;
    try {
      final prefs = AppScope.appOf(context).cachedPreferences ??
          await SharedPreferences.getInstance();
      if (!mounted) return;
      final payload = <String, dynamic>{
        'recent': _recent.take(20).map(_progressToCacheMap).toList(),
        'books': _books.take(60).map(_bookToCacheMap).toList(),
        'favorites': _favorites.take(30).map(_bookToCacheMap).toList(),
        'series': _series.take(20).map(_seriesToCacheMap).toList(),
        'playlists': _playlists.take(20).map(_playlistToCacheMap).toList(),
        if (_summaryListenMinutes != null)
          'listen_minutes': _summaryListenMinutes,
        if (_summaryRecentCount != null) 'recent_count': _summaryRecentCount,
      };
      await prefs.setString(_cacheKeyFor(context), jsonEncode(payload));
    } catch (_) {
      // Caching is best-effort.
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      for (final key in _HomeSectionKey.values) {
        _sectionLoading[key] = true;
        _sectionErrors.remove(key);
      }
    });

    await Future.wait([
      _loadSection(_HomeSectionKey.recent, generation: generation),
      _loadSection(_HomeSectionKey.books, generation: generation),
      _loadSection(_HomeSectionKey.favorites, generation: generation),
      _loadSection(_HomeSectionKey.series, generation: generation),
      _loadSection(_HomeSectionKey.playlists, generation: generation),
    ]);
    if (!mounted || generation != _loadGeneration) return;
    if (_sectionLoaded.isNotEmpty) {
      unawaited(_persistCachedSnapshot());
    }
  }

  Future<void> _retrySection(_HomeSectionKey key) async {
    final generation = _loadGeneration;
    setState(() {
      _sectionLoading[key] = true;
      _sectionErrors.remove(key);
    });
    await _loadSection(key, generation: generation);
    if (mounted &&
        generation == _loadGeneration &&
        _sectionLoaded.contains(key)) {
      unawaited(_persistCachedSnapshot());
    }
  }

  Future<void> _loadSection(
    _HomeSectionKey key, {
    required int generation,
  }) async {
    final appState = AppScope.appOf(context);
    try {
      switch (key) {
        case _HomeSectionKey.recent:
          await _fetchRecentSection(appState, generation);
          break;
        case _HomeSectionKey.books:
          final res = await appState.api
              .get('/api/books')
              .timeout(const Duration(seconds: 45));
          if (!mounted || generation != _loadGeneration) return;
          setState(() {
            _books = asMapList(res.data).map(Book.fromJson).toList();
            _sectionLoaded.add(key);
            _sectionErrors.remove(key);
          });
          break;
        case _HomeSectionKey.favorites:
          final res = await appState.api
              .get('/api/favorites')
              .timeout(const Duration(seconds: 45));
          if (!mounted || generation != _loadGeneration) return;
          setState(() {
            _favorites = asMapList(res.data).map(Book.fromJson).toList();
            _sectionLoaded.add(key);
            _sectionErrors.remove(key);
          });
          break;
        case _HomeSectionKey.series:
          final res = await appState.api
              .get('/api/v1/series')
              .timeout(const Duration(seconds: 45));
          if (!mounted || generation != _loadGeneration) return;
          setState(() {
            _series = asMapList(res.data).map(Series.fromJson).toList();
            _sectionLoaded.add(key);
            _sectionErrors.remove(key);
          });
          break;
        case _HomeSectionKey.playlists:
          final res = await appState.api
              .get('/api/playlists')
              .timeout(const Duration(seconds: 45));
          if (!mounted || generation != _loadGeneration) return;
          setState(() {
            _playlists = asMapList(res.data).map(Playlist.fromJson).toList();
            _playlistCoverSeed = DateTime.now().microsecondsSinceEpoch;
            _sectionLoaded.add(key);
            _sectionErrors.remove(key);
          });
          break;
      }
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _sectionErrors[key] = _shortError(error);
      });
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _sectionLoading[key] = false);
      }
    }
  }

  Future<void> _fetchRecentSection(AppState appState, int generation) async {
    try {
      final results = await Future.wait<dynamic>([
        appState.api.get(
          '/api/history/books',
          params: {'page': 1, 'page_size': 10},
        ),
        appState.api.get('/api/history/summary'),
      ]).timeout(const Duration(seconds: 45));
      if (!mounted || generation != _loadGeneration) return;
      if (results[0].data is! Map || results[1].data is! Map) {
        throw const FormatException('Unexpected history response shape');
      }
      final page = asMap(results[0].data);
      final items = asMapList(page['items']);
      final summary = asMap(results[1].data);
      final recentItems = items.map((item) {
        return ProgressItem(
          id: item['latest_chapter_id']?.toString() ??
              item['book_id']?.toString() ??
              '',
          bookId: item['book_id']?.toString() ?? '',
          chapterId: item['latest_chapter_id']?.toString() ?? '',
          position: _optionalDouble(item['latest_position']) ?? 0,
          duration: _optionalDouble(item['latest_duration']) ?? 0,
          updatedAt: item['updated_at']?.toString(),
          bookTitle: item['book_title']?.toString(),
          coverUrl: item['cover_url']?.toString(),
          libraryId: item['library_id']?.toString(),
          chapterTitle: item['latest_chapter_title']?.toString(),
        );
      }).toList();
      final totalSeconds = _optionalDouble(summary['position_seconds']) ?? 0;
      final totalChapters =
          _optionalInt(summary['chapters']) ?? recentItems.length;
      setState(() {
        _recent = recentItems;
        _summaryListenMinutes = (totalSeconds / 60).round();
        _summaryRecentCount = totalChapters;
        _sectionLoaded.add(_HomeSectionKey.recent);
        _sectionErrors.remove(_HomeSectionKey.recent);
      });
      return;
    } catch (_) {
      // Fall back to /api/progress/recent for older servers that do not expose
      // paginated history endpoints.
    }

    final res = await appState.api.get('/api/progress/recent',
        params: {'limit': 200}).timeout(const Duration(seconds: 45));
    if (!mounted || generation != _loadGeneration) return;
    setState(() {
      _recent = asMapList(res.data).map(ProgressItem.fromJson).toList();
      _summaryListenMinutes = null;
      _summaryRecentCount = null;
      _sectionLoaded.add(_HomeSectionKey.recent);
      _sectionErrors.remove(_HomeSectionKey.recent);
    });
  }

  String _shortError(Object error) {
    return ApiError.messageFor(error);
  }

  bool get _hasAnyContent => _hasCachedSnapshot || _sectionLoaded.isNotEmpty;

  bool get _allLoading => _sectionLoading.values.every((loading) => loading);

  bool get _allFailed =>
      !_hasAnyContent &&
      !_sectionLoading.values.any((loading) => loading) &&
      _sectionErrors.length == _HomeSectionKey.values.length;

  List<Book> get _recentlyAdded {
    final list = [..._books];
    list.sort((a, b) {
      final ad = DateTime.tryParse(a.createdAt ?? '') ?? DateTime(1970);
      final bd = DateTime.tryParse(b.createdAt ?? '') ?? DateTime(1970);
      return bd.compareTo(ad);
    });
    return list.take(10).toList();
  }

  Map<String, Book> get _bookMap => {
        for (final book in _books)
          if (book.id.isNotEmpty) book.id: book,
      };

  List<ProgressItem> get _recentBookPlays {
    final map = <String, ProgressItem>{};
    for (final progress in _recent) {
      if (progress.bookId.isEmpty) continue;
      final existing = map[progress.bookId];
      if (existing == null ||
          _progressTime(progress).isAfter(_progressTime(existing))) {
        map[progress.bookId] = progress;
      }
    }
    final items = map.values.toList();
    items.sort((a, b) => _progressTime(b).compareTo(_progressTime(a)));
    return items;
  }

  DateTime _progressTime(ProgressItem item) {
    return DateTime.tryParse(item.updatedAt ?? '') ?? DateTime(1970);
  }

  List<_HeroItem> get _heroItems {
    final seen = <String>{};
    final items = <_HeroItem>[];
    final map = _bookMap;

    for (final progress in _recentBookPlays) {
      final book = map[progress.bookId];
      final id = book?.id ?? progress.bookId;
      if (id.isEmpty || seen.contains(id)) continue;
      seen.add(id);
      items.add(
        _HeroItem(
          id: id,
          title: book?.title ??
              progress.bookTitle ??
              context.localeText('未知书籍', 'Unknown Book'),
          subtitle: progress.chapterTitle?.isNotEmpty == true
              ? context.localeText(
                  '上次听到 ${progress.chapterTitle}',
                  'Last listened: ${progress.chapterTitle}',
                )
              : book?.author ?? context.localeText('继续收听', 'Continue'),
          description: _inlineDescription(
            book?.description,
            context.localeText(
              '继续从上次的位置开始，接上你的听书进度。',
              'Resume from where you left off.',
            ),
          ),
          coverUrl: book?.coverUrl ?? progress.coverUrl,
          libraryId: book?.libraryId ?? progress.libraryId,
          book: book,
          progress: progress,
        ),
      );
    }

    for (final book in [..._favorites, ..._recentlyAdded]) {
      if (book.id.isEmpty || seen.contains(book.id)) continue;
      seen.add(book.id);
      items.add(
        _HeroItem(
          id: book.id,
          title: localizedBookTitle(context, book),
          subtitle: book.author?.isNotEmpty == true
              ? (book.author ?? '')
              : context.localeText('今日推荐', 'Today Pick'),
          description: _inlineDescription(
            book.description,
            context.localeText(
              '从书架里挑一本作品，开启今天的听书时间。',
              'Pick a book from your shelf and start listening today.',
            ),
          ),
          coverUrl: book.coverUrl,
          libraryId: book.libraryId,
          book: book,
        ),
      );
    }
    return items.take(10).toList();
  }

  List<Book> get _recommendedBooks {
    final seen = <String>{};
    final source = <Book?>[
      _activeHero?.book,
      ..._favorites,
      ..._recentBookPlays.map((item) => _bookMap[item.bookId]),
      ..._recentlyAdded,
    ];
    return source
        .whereType<Book>()
        .where((book) {
          if (seen.contains(book.id)) return false;
          seen.add(book.id);
          return true;
        })
        .take(6)
        .toList();
  }

  _HeroItem? get _activeHero {
    final items = _heroItems;
    if (items.isEmpty) return null;
    return items.firstWhere(
      (item) => item.id == _activeHeroId,
      orElse: () => items.first,
    );
  }

  _HeroItem? get _nextHero {
    final items = _heroItems;
    final active = _activeHero;
    if (items.length <= 1 || active == null) return null;
    final index = items.indexWhere((item) => item.id == active.id);
    return items[(index + 1) % items.length];
  }

  int get _listenMinutes {
    if (_summaryListenMinutes != null) return _summaryListenMinutes!;
    final seconds = _recent.fold<double>(0, (sum, item) => sum + item.position);
    return (seconds / 60).round();
  }

  int get _recentCount => _summaryRecentCount ?? _recent.length;

  void _cycleHero() {
    final next = _nextHero;
    if (next == null) return;
    setState(() => _activeHeroId = next.id);
  }

  Widget _buildSectionRetryBanner(
    BuildContext context,
    _HomeSectionKey key,
    String errorText,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TingCard(
        radius: 14,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            const Icon(Icons.error_outline_rounded,
                color: Colors.orange, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                context.localeText(
                  '该区块加载失败：$errorText',
                  'Section failed to load: $errorText',
                ),
                style: TextStyle(fontSize: 12.5, color: context.mutedText),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => _retrySection(key),
              child: Text(context.localeText('重试', 'Retry')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionLoadingPlaceholder() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 16),
      child: LinearProgressIndicator(minHeight: 3),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasAnyContent && _allLoading) {
      return const LoadingView();
    }
    if (_allFailed) {
      final firstError = _sectionErrors.values.firstWhere(
        (v) => v != null && v.isNotEmpty,
        orElse: () => context.localeText('网络连接失败', 'Network error'),
      );
      return Center(
        child: EmptyState(
          icon: Icons.cloud_off_rounded,
          title: context.localeText('加载失败', 'Load Failed'),
          message: context.localeText(
            '首页数据加载失败：$firstError',
            'Failed to load home data: $firstError',
          ),
          action: PrimaryButton(
            icon: Icons.refresh_rounded,
            label: context.localeText('重试', 'Retry'),
            onPressed: _load,
          ),
        ),
      );
    }

    final appState = AppScope.appOf(context);
    final coverShape = coverShapeFromAppSettings(appState.settings);
    final homeLayout = HomeLayoutSettings.fromSettings(appState.settings);
    final recentLoading = _sectionLoading[_HomeSectionKey.recent] ?? false;
    final booksLoading = _sectionLoading[_HomeSectionKey.books] ?? false;
    final collectionsLoading =
        (_sectionLoading[_HomeSectionKey.playlists] ?? false) &&
            (_sectionLoading[_HomeSectionKey.series] ?? false);

    return PageListView(
      onRefresh: _load,
      children: [
        _HomeHeader(onSearch: widget.openSearch),
        if (homeLayout.hasHeroArea) ...[
          const SizedBox(height: 28),
          _HeroSection(
            item: _activeHero,
            next: _nextHero,
            listenMinutes: _listenMinutes,
            favoritesCount: _favorites.length,
            playlistsCount: _playlists.length,
            recentCount: _recentCount,
            coverShape: coverShape,
            showHero: homeLayout.showHero,
            showStats: homeLayout.showStats,
            onCycle: _cycleHero,
            onPrimary: () {
              final item = _activeHero;
              if (item != null && item.id.isNotEmpty) {
                widget.openBook(item.id);
              } else {
                widget.openBookshelf();
              }
            },
            onPlaylists: widget.openPlaylists,
          ),
        ],
        if (homeLayout.showRecommended) ...[
          const SizedBox(height: 34),
          _SectionTitle(
            icon: Icons.auto_awesome_rounded,
            iconColor: Colors.amber,
            title: context.localeText('为你推荐', 'Recommended'),
            action: context.localeText('查看书架', 'Bookshelf'),
            onAction: widget.openBookshelf,
          ),
          const SizedBox(height: 16),
          if (_recommendedBooks.isEmpty && booksLoading)
            _buildSectionLoadingPlaceholder()
          else
            _RecommendedShelf(
              books: _recommendedBooks,
              coverShape: coverShape,
              onBook: widget.openBook,
            ),
        ],
        if (homeLayout.showRecent) ...[
          const SizedBox(height: 34),
          _SectionTitle(
            icon: Icons.history_rounded,
            iconColor: AppColors.primary600,
            title: context.localeText('最近收听', 'Recently Listened'),
            action: context.localeText('查看历史', 'History'),
            onAction: widget.openHistory,
          ),
          const SizedBox(height: 16),
          if (_sectionErrors[_HomeSectionKey.recent] case final err?)
            _buildSectionRetryBanner(context, _HomeSectionKey.recent, err),
          if (_recentBookPlays.isEmpty && recentLoading)
            _buildSectionLoadingPlaceholder()
          else if (_recentBookPlays.isEmpty)
            EmptyState(
              icon: Icons.play_arrow_rounded,
              title: context.localeText('暂无播放记录', 'No Playback Yet'),
              message: context.localeText(
                '去书架挑一本书，首页会记录你的听书节奏。',
                'Pick a book from the shelf and your rhythm will appear here.',
              ),
              action: PrimaryButton(
                label: context.localeText('去书架', 'Go to Bookshelf'),
                icon: Icons.library_books_rounded,
                onPressed: widget.openBookshelf,
              ),
            )
          else
            _RecentGrid(
              items: _recentBookPlays.take(4).toList(),
              coverShape: coverShape,
              onBook: widget.openBook,
            ),
        ],
        if (homeLayout.showRecentlyAdded) ...[
          const SizedBox(height: 34),
          _SectionTitle(
            icon: Icons.trending_up_rounded,
            iconColor: Colors.green,
            title: context.localeText('最近上新', 'Recently Added'),
            action: context.localeText('更多', 'More'),
            onAction: widget.openBookshelf,
          ),
          const SizedBox(height: 16),
          if (_sectionErrors[_HomeSectionKey.books] case final err?)
            _buildSectionRetryBanner(context, _HomeSectionKey.books, err),
          if (_recentlyAdded.isEmpty && booksLoading)
            _buildSectionLoadingPlaceholder()
          else
            _RecentlyAddedGrid(
              books: _recentlyAdded.take(6).toList(),
              coverShape: coverShape,
              onBook: widget.openBook,
            ),
        ],
        if (homeLayout.showCollections) ...[
          const SizedBox(height: 34),
          _SectionTitle(
            icon: Icons.queue_music_rounded,
            iconColor: Colors.orange,
            title: context.localeText('书单与系列', 'Playlists & Series'),
            action: context.localeText('管理书单', 'Manage'),
            onAction: widget.openPlaylists,
          ),
          const SizedBox(height: 16),
          if (_sectionErrors[_HomeSectionKey.playlists] case final err?)
            _buildSectionRetryBanner(context, _HomeSectionKey.playlists, err),
          if (_sectionErrors[_HomeSectionKey.series] case final err?)
            _buildSectionRetryBanner(context, _HomeSectionKey.series, err),
          if (_playlists.isEmpty && _series.isEmpty && collectionsLoading)
            _buildSectionLoadingPlaceholder()
          else
            _CollectionsGrid(
              playlists: _playlists.take(4).toList(),
              series: _series.take(math.max(0, 4 - _playlists.length)).toList(),
              playlistCoverSeed: _playlistCoverSeed,
              onPlaylists: widget.openPlaylists,
            ),
        ],
        const SafeBottomSpacer(),
      ],
    );
  }
}

int? _optionalInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return value == null ? null : int.tryParse(value.toString());
}

double? _optionalDouble(Object? value) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  return value == null ? null : double.tryParse(value.toString());
}

Map<String, dynamic> _progressToCacheMap(ProgressItem item) => {
      'id': item.id,
      'book_id': item.bookId,
      'chapter_id': item.chapterId,
      'position': item.position,
      'duration': item.duration,
      'updated_at': item.updatedAt,
      'book_title': item.bookTitle,
      'cover_url': item.coverUrl,
      'library_id': item.libraryId,
      'chapter_title': item.chapterTitle,
    };

Map<String, dynamic> _bookToCacheMap(Book book) => {
      'id': book.id,
      'library_id': book.libraryId,
      'title': book.title,
      'author': book.author,
      'narrator': book.narrator,
      'cover_url': book.coverUrl,
      'description': book.description,
      'created_at': book.createdAt,
      'library_type': book.libraryType,
      'progress_percent': book.progressPercent,
    };

Map<String, dynamic> _seriesToCacheMap(Series series) => {
      'id': series.id,
      'library_id': series.libraryId,
      'title': series.title,
      'author': series.author,
      'narrator': series.narrator,
      'cover_url': series.coverUrl,
      'description': series.description,
      'books': series.books.take(4).map(_bookToCacheMap).toList(),
    };

Map<String, dynamic> _playlistToCacheMap(Playlist playlist) => {
      'id': playlist.id,
      'user_id': playlist.userId,
      'title': playlist.title,
      'description': playlist.description,
      'book_ids': playlist.bookIds,
      'books': playlist.books.take(4).map(_bookToCacheMap).toList(),
      'items': playlist.items
          .take(4)
          .map((item) => {
                'item_type': item.itemType,
                'item_id': item.itemId,
                'order': item.order,
                if (item.book != null) 'book': _bookToCacheMap(item.book!),
                if (item.series != null)
                  'series': _seriesToCacheMap(item.series!),
              })
          .toList(),
    };
