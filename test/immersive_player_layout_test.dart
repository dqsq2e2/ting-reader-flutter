import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ting_reader_flutter/l10n/app_localizations.dart';
import 'package:ting_reader_flutter/src/core/captions/audio_pcm_decoder.dart';
import 'package:ting_reader_flutter/src/core/captions/caption_model_store.dart';
import 'package:ting_reader_flutter/src/core/captions/caption_models.dart';
import 'package:ting_reader_flutter/src/core/captions/caption_worker.dart';
import 'package:ting_reader_flutter/src/core/models/models.dart';
import 'package:ting_reader_flutter/src/core/state/app_state.dart';
import 'package:ting_reader_flutter/src/core/state/caption_state.dart';
import 'package:ting_reader_flutter/src/core/state/download_state.dart';
import 'package:ting_reader_flutter/src/core/state/player_state.dart';
import 'package:ting_reader_flutter/src/features/mine/personalization/personalization_page.dart';
import 'package:ting_reader_flutter/src/features/player/mini_player.dart';
import 'package:ting_reader_flutter/src/shared/app_scope.dart';

class _FakeCaptionEngine implements CaptionInferenceEngine {
  bool initialized = false;
  CaptionRecognitionLanguage lastLanguage = CaptionRecognitionLanguage.auto;

  @override
  Future<void> initialize(
    InstalledCaptionModelPaths paths, {
    CaptionRecognitionLanguage language = CaptionRecognitionLanguage.auto,
  }) async {
    initialized = true;
    lastLanguage = language;
  }

  @override
  Future<CaptionWindowInferenceResult> transcribeWindow({
    required Float32List samples,
    required int sampleRate,
    required double windowStartSeconds,
    required bool enableSpeakerTurns,
  }) async {
    return CaptionWindowInferenceResult(
      tokens: <CaptionToken>[
        CaptionToken(text: '油', timestampSeconds: windowStartSeconds + 0.2),
        CaptionToken(text: '泪', timestampSeconds: windowStartSeconds + 0.4),
        CaptionToken(text: '的', timestampSeconds: windowStartSeconds + 0.6),
        CaptionToken(text: '气', timestampSeconds: windowStartSeconds + 0.8),
        CaptionToken(text: '味', timestampSeconds: windowStartSeconds + 1.0),
        CaptionToken(text: '很', timestampSeconds: windowStartSeconds + 1.2),
        CaptionToken(text: '明', timestampSeconds: windowStartSeconds + 1.4),
        CaptionToken(text: '显', timestampSeconds: windowStartSeconds + 1.6),
      ],
      punctuatedText: '油泪的气味很明显。',
      voiceTurns: const <VoiceTurnSegment>[],
    );
  }

  @override
  Future<void> dispose() async {}
}

Future<String> _createTempWavFile(Directory dir) async {
  final path = '${dir.path}${Platform.pathSeparator}chapter.wav';
  const sampleRate = 16000;
  const frames = sampleRate * 2;
  final bytes = Uint8List(44 + frames * 2);
  final bd = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  bd.setUint32(4, 36 + frames * 2, Endian.little);
  bytes.setRange(8, 12, 'WAVE'.codeUnits);
  bytes.setRange(12, 16, 'fmt '.codeUnits);
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little);
  bd.setUint16(22, 1, Endian.little);
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * 2, Endian.little);
  bd.setUint16(32, 2, Endian.little);
  bd.setUint16(34, 16, Endian.little);
  bytes.setRange(36, 40, 'data'.codeUnits);
  bd.setUint32(40, frames * 2, Endian.little);
  for (var i = 0; i < frames; i++) {
    final s = (math.sin(2 * math.pi * 300 * i / sampleRate) * 12000).round();
    bd.setInt16(44 + i * 2, s, Endian.little);
  }
  await File(path).writeAsBytes(bytes);
  return path;
}

Future<void> _seedFakeInstalledModels(
  Directory supportDir, {
  CaptionModelPackId packId = CaptionModelPackId.senseVoiceMulti,
}) async {
  final sep = Platform.pathSeparator;
  final packDir = Directory(
    '${supportDir.path}${sep}CaptionModels$sep${packId.id}',
  );
  await packDir.create(recursive: true);
  for (final name
      in CaptionModelPackSpec.packFor(packId).requiredInstalledFiles) {
    await File('${packDir.path}$sep$name').writeAsBytes(<int>[1, 2, 3, 4]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'immersive player has 3-element header, 5-button action bar, pure subtitle display toggle, and clean More sheet',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    late Directory tmpDir;
    late String wavPath;
    await tester.runAsync(() async {
      tmpDir = await Directory.systemTemp.createTemp('ting_player_ui_');
      await _seedFakeInstalledModels(tmpDir);
      wavPath = await _createTempWavFile(tmpDir);
    });
    addTearDown(() async {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    final appState = AppState();
    final downloadState = DownloadState(appState);
    final playerState = PlayerState(appState, downloadState);
    final fakeEngine = _FakeCaptionEngine();
    final captionState = CaptionState(
      appState,
      downloadState,
      playerState,
      modelStore: CaptionModelStore(
        supportDirectoryProvider: () async => tmpDir,
      ),
      audioDecoder: AudioPcmDecoder(),
      engine: fakeEngine,
      supportDirectoryProvider: () async => tmpDir,
      tempDirectoryProvider: () async => tmpDir,
    );
    addTearDown(() {
      captionState.dispose();
      playerState.dispose();
      downloadState.dispose();
      appState.dispose();
    });

    await tester.runAsync(() => captionState.initialize());
    expect(captionState.isModelInstalled, isTrue);
    expect(captionState.enabled, isFalse);

    const book = Book(
      id: 'book-1',
      title: '宿命之环',
      author: '爱潜水的乌贼',
      narrator: '8082原班',
      libraryId: 'lib-1',
      coverUrl: null,
      skipIntro: 10,
      skipOutro: 5,
    );
    final chapter = Chapter(
      id: 'chap-43',
      bookId: 'book-1',
      title: '第43集 布置（上）',
      path: Uri.file(wavPath).toString(),
      duration: 120,
      chapterIndex: 43,
    );

    playerState.currentBook = book;
    playerState.chapters = <Chapter>[chapter];
    playerState.currentChapter = chapter;
    playerState.duration = 120;
    playerState.currentTime = 0.5;
    playerState.setExpanded(true);

    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    var openedAiSettings = false;

    await tester.pumpWidget(
      AppScope(
        appState: appState,
        downloadState: downloadState,
        playerState: playerState,
        captionState: captionState,
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ExpandedPlayerOverlay(
              onOpenAiSettings: () => openedAiSettings = true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // 1) Top bar: strictly 3 elements (collapse, title + author/narrator, more).
    expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsOneWidget);
    expect(find.text('宿命之环'), findsOneWidget);
    expect(find.text('爱潜水的乌贼 / 8082原班'), findsOneWidget);
    expect(find.byIcon(Icons.more_horiz_rounded), findsOneWidget);
    expect(find.byIcon(Icons.cast_rounded), findsNothing);
    expect(find.byIcon(Icons.settings_rounded), findsNothing);

    // 2) Chapter title + 5 quick-action buttons below it.
    expect(find.text('第43集 布置（上）'), findsOneWidget);
    expect(find.text('1x'), findsOneWidget);
    expect(find.text('字幕'), findsOneWidget);
    expect(find.text('书签'), findsOneWidget);
    expect(find.text('定时'), findsOneWidget);
    expect(find.text('选集'), findsOneWidget);
    expect(find.text('下载'), findsNothing);

    // 3) Tap More Settings button -> opens unified More sheet WITHOUT AI settings.
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('更多设置'), findsOneWidget);
    expect(find.text('下载当前章节'), findsOneWidget);
    expect(find.text('投放到 DLNA 设备'), findsOneWidget);
    expect(find.text('音量'), findsOneWidget);
    expect(find.text('AI 本地字幕与模型'), findsNothing);

    // Close More sheet.
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // 4) Tap Subtitles quick action when captions are OFF -> ONLY toggles view
    //    and offers a clickable "前往设置" link to open AI settings.
    await tester.tap(find.text('字幕'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(captionState.enabled, isFalse);
    expect(find.text('本地 AI 字幕未开启'), findsOneWidget);
    expect(find.text('前往设置'), findsOneWidget);
    expect(find.byIcon(Icons.tune_rounded), findsNothing);
    await tester.tap(find.text('前往设置'));
    await tester.pump();
    expect(openedAiSettings, isTrue);

    // 5) Enable local AI subtitles -> article captions render live.
    await tester.runAsync(() async {
      await captionState.setEnabled(true);
      for (var i = 0; i < 40 && captionState.cues.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(captionState.enabled, isTrue);
    expect(fakeEngine.initialized, isTrue);
    expect(find.byIcon(Icons.tune_rounded), findsNothing);
    // Re-transcribe action now lives in the subtitle view header.
    expect(find.byTooltip('重新识别本集'), findsOneWidget);
    // Mobile subtitle view renders no Scrollbar.
    expect(find.byType(RawScrollbar), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is RichText &&
            w.text.toPlainText().contains('\u3000\u3000油泪的气味很明显。'),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
      'subtitle pure-icon back-to-current button reliably scrolls back from far away on mobile with no scrollbar',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    late Directory tmpDir;
    late String wavPath;
    await tester.runAsync(() async {
      tmpDir = await Directory.systemTemp.createTemp('ting_sync_btn_');
      await _seedFakeInstalledModels(tmpDir);
      wavPath = await _createTempWavFile(tmpDir);
    });
    addTearDown(() async {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    // Seed a 30-paragraph cached chapter so the subtitle article is very tall.
    final sep = Platform.pathSeparator;
    final cacheDir = Directory('${tmpDir.path}${sep}CaptionCache');
    await tester.runAsync(() async {
      await cacheDir.create(recursive: true);
      final cues = <Map<String, dynamic>>[
        for (var i = 0; i < 30; i++)
          CaptionCue(
            id: i,
            startSeconds: i * 4.0,
            endSeconds: i * 4.0 + 3.5,
            text: '第${i + 1}段测试字幕内容，用来验证长文章滚动很远之后点击纯图标回到当前按钮能够准确滚回正在播放的位置。',
            isParagraphStart: true,
          ).toJson(),
      ];
      await File(
        '${cacheDir.path}${sep}chap-long_sense-voice-multi-1.0_auto.json',
      ).writeAsString(jsonEncode(<String, dynamic>{
        'pack': 'sense-voice-multi-1.0_auto',
        'reachedEnd': true,
        'ranges': <Map<String, dynamic>>[
          <String, dynamic>{'start': 0.0, 'end': 120.0},
        ],
        'savedAt': DateTime.now().toIso8601String(),
        'cues': cues,
      }));
    });

    final appState = AppState();
    final downloadState = DownloadState(appState);
    final playerState = PlayerState(appState, downloadState);
    final captionState = CaptionState(
      appState,
      downloadState,
      playerState,
      modelStore: CaptionModelStore(
        supportDirectoryProvider: () async => tmpDir,
      ),
      audioDecoder: AudioPcmDecoder(),
      engine: _FakeCaptionEngine(),
      supportDirectoryProvider: () async => tmpDir,
      tempDirectoryProvider: () async => tmpDir,
    );
    addTearDown(() {
      captionState.dispose();
      playerState.dispose();
      downloadState.dispose();
      appState.dispose();
    });

    const book = Book(id: 'book-long', title: '长字幕测试', libraryId: 'lib-1');
    final chapter = Chapter(
      id: 'chap-long',
      bookId: 'book-long',
      title: '第1集',
      path: Uri.file(wavPath).toString(),
      duration: 120,
      chapterIndex: 1,
    );
    playerState.currentBook = book;
    playerState.chapters = <Chapter>[chapter];
    playerState.currentChapter = chapter;
    playerState.duration = 120;
    playerState.currentTime = 1.0; // Active cue is paragraph 0 at the very top.
    playerState.setExpanded(true);

    await tester.runAsync(() async {
      await captionState.initialize();
      await captionState.setEnabled(true);
      for (var i = 0; i < 40 && captionState.cues.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });

    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      AppScope(
        appState: appState,
        downloadState: downloadState,
        playerState: playerState,
        captionState: captionState,
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: ExpandedPlayerOverlay()),
        ),
      ),
    );
    await tester.pump();

    // Open subtitle view.
    await tester.tap(find.text('字幕'));
    await tester.pumpAndSettle();

    // Confirm no scrollbar on mobile subtitle view.
    expect(find.byType(RawScrollbar), findsNothing);

    final scrollFinder = find.byType(SingleChildScrollView);
    expect(scrollFinder, findsOneWidget);

    // Drag far down away from paragraph 0.
    await tester.drag(scrollFinder, const Offset(0, -1400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final scrolledView = tester.widget<SingleChildScrollView>(scrollFinder);
    final controller = scrolledView.controller!;
    expect(controller.offset, greaterThan(400));

    // Pure-icon sync button appears (no visible "回到当前" text label).
    expect(find.byIcon(Icons.my_location_rounded), findsOneWidget);
    expect(find.text('回到当前'), findsNothing);

    // Tap the pure-icon button -> reliably scrolls back to paragraph 0 (~0.0).
    await tester.tap(find.byIcon(Icons.my_location_rounded));
    await tester.pumpAndSettle();

    expect(controller.offset, lessThan(20));
    expect(find.byIcon(Icons.my_location_rounded), findsNothing);

    // Tap-to-seek survives live playback ticks occurring between PointerDown and PointerUp!
    const targetCueText = '第4段测试字幕内容，用来验证长文章滚动很远之后点击纯图标回到当前按钮能够准确滚回正在播放的位置。';
    final targetParagraphFinder = find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText().contains(targetCueText),
    );
    expect(targetParagraphFinder, findsOneWidget);
    final tapPoint = tester.getCenter(targetParagraphFinder);
    final gesture = await tester.startGesture(tapPoint);
    // Simulate 3 playback ticks rebuilding ExpandedPlayer mid-tap.
    for (var i = 1; i <= 3; i++) {
      playerState.currentTime = 1.0 + i * 0.08;
      playerState.notifyListeners();
      await tester.pump(const Duration(milliseconds: 40));
    }
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Cue 3 starts at 12.0s -> playerState.seek(12.0) must have fired!
    expect(playerState.currentTime, closeTo(12.0, 0.05));
    expect(captionState.activeCueIndex, 3);
  });

  testWidgets(
      'personalization settings shows clean multilingual AI controls and switches desktop close behavior even when stale local exit existed',
      (tester) async {
    // Reproduce the exact stale local_app_settings bug: old build wrote
    // `desktop_close_behavior: exit` into local_app_settings.
    SharedPreferences.setMockInitialValues({
      'local_app_settings': jsonEncode({
        'desktop_close_behavior': 'exit',
      }),
    });

    late Directory tmpDir;
    await tester.runAsync(() async {
      tmpDir = await Directory.systemTemp.createTemp('ting_settings_ai_');
    });
    addTearDown(() async {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    final appState = AppState();
    final downloadState = DownloadState(appState);
    final playerState = PlayerState(appState, downloadState);
    final captionState = CaptionState(
      appState,
      downloadState,
      playerState,
      modelStore: CaptionModelStore(
        supportDirectoryProvider: () async => tmpDir,
      ),
      supportDirectoryProvider: () async => tmpDir,
      tempDirectoryProvider: () async => tmpDir,
    );
    addTearDown(() {
      captionState.dispose();
      playerState.dispose();
      downloadState.dispose();
      appState.dispose();
    });
    await tester.runAsync(() => captionState.initialize());

    tester.view.physicalSize = const Size(960, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      AppScope(
        appState: appState,
        downloadState: downloadState,
        playerState: playerState,
        captionState: captionState,
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: PersonalizationPage()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // Scroll to AI Subtitles section: clean UI with multilingual model + language chips,
    // and NO exposed internal mirror routing jargon.
    await tester.scrollUntilVisible(
      find.text('AI 识别'),
      350,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();

    expect(find.text('AI 识别'), findsOneWidget);
    expect(find.text('多语言通用'), findsOneWidget);
    expect(find.text('中文专精'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(find.text('下载模型'), findsOneWidget);
    expect(find.text('导入本地模型'), findsOneWidget);
    expect(find.text('重新识别本集'), findsNothing);
    expect(find.textContaining('国内直连'), findsNothing);
    expect(find.textContaining('海外官方'), findsNothing);
    expect(find.textContaining('hf-mirror'), findsNothing);

    // Scroll to Desktop Window section and switch from Exit to Minimize to Tray.
    await tester.scrollUntilVisible(
      find.text('桌面窗口'),
      350,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();

    expect(find.text('桌面窗口'), findsOneWidget);
    expect(find.text('退出程序'), findsOneWidget);
    expect(find.text('最小化到任务栏'), findsOneWidget);
    expect(find.text('最小化到托盘'), findsOneWidget);

    await tester.tap(find.text('最小化到托盘'));
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    expect(appState.settings['desktop_close_behavior'], 'tray');
    final prefs = await SharedPreferences.getInstance();
    final savedLocal = jsonDecode(prefs.getString('local_app_settings') ?? '{}')
        as Map<String, dynamic>;
    expect(savedLocal['desktop_close_behavior'], 'tray');
  });

  test(
      'CaptionState does not spam restarts during playback ticks while model is loading at mid-chapter position',
      () async {
    SharedPreferences.setMockInitialValues({});
    final tmpDir = await Directory.systemTemp.createTemp('ting_tick_guard_');
    try {
      await _seedFakeInstalledModels(tmpDir);
      final wavPath = await _createTempWavFile(tmpDir);

      final appState = AppState();
      final downloadState = DownloadState(appState);
      final playerState = PlayerState(appState, downloadState);

      var initCalls = 0;
      final slowEngine = _SlowInitCaptionEngine(
        onInit: () => initCalls++,
        delay: const Duration(milliseconds: 250),
      );

      final captionState = CaptionState(
        appState,
        downloadState,
        playerState,
        modelStore: CaptionModelStore(
          supportDirectoryProvider: () async => tmpDir,
        ),
        audioDecoder: AudioPcmDecoder(),
        engine: slowEngine,
        supportDirectoryProvider: () async => tmpDir,
        tempDirectoryProvider: () async => tmpDir,
      );
      try {
        await captionState.initialize();
        const book = Book(
          id: 'book-xm',
          title: '十国千娇',
          libraryId: 'lib-1',
        );
        final chapter = Chapter(
          id: 'chap-852',
          bookId: 'book-xm',
          title: '第852集',
          path: Uri.file(wavPath).toString(),
          duration: 985,
          chapterIndex: 852,
        );
        playerState.currentBook = book;
        playerState.chapters = <Chapter>[chapter];
        playerState.currentChapter = chapter;
        playerState.duration = 985;
        // Start deep inside the chapter (> 3.0s) where the old bug looped.
        playerState.currentTime = 624.0;

        await captionState.setEnabled(true);

        // Simulate 10 rapid 25ms playhead ticks while model is still loading.
        for (var i = 1; i <= 10; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          playerState.currentTime = 624.0 + i * 0.05;
          playerState.notifyListeners();
        }
        await Future<void>.delayed(const Duration(milliseconds: 350));

        // Must have initialized ONLY ONCE (zero restart storms!).
        expect(initCalls, 1);
      } finally {
        captionState.dispose();
        playerState.dispose();
        downloadState.dispose();
        appState.dispose();
      }
    } finally {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    }
  });

  test(
      'CaptionState persists chapter subtitles and reuses them across sessions',
      () async {
    SharedPreferences.setMockInitialValues({});
    final tmpDir = await Directory.systemTemp.createTemp('ting_cache_life_');
    try {
      await _seedFakeInstalledModels(tmpDir);
      final wavPath = await _createTempWavFile(tmpDir);

      const book = Book(id: 'book-c', title: '缓存测试', libraryId: 'lib-1');
      final chapter = Chapter(
        id: 'chap-cache',
        bookId: 'book-c',
        title: '第1集',
        path: Uri.file(wavPath).toString(),
        duration: 2,
        chapterIndex: 1,
      );

      // First session: engine transcribes once and persists chapter captions to disk.
      final app1 = AppState();
      final dl1 = DownloadState(app1);
      final player1 = PlayerState(app1, dl1);
      var firstInitCalls = 0;
      final engine1 = _SlowInitCaptionEngine(
        onInit: () => firstInitCalls++,
        delay: const Duration(milliseconds: 10),
      );
      final captions1 = CaptionState(
        app1,
        dl1,
        player1,
        modelStore: CaptionModelStore(
          supportDirectoryProvider: () async => tmpDir,
        ),
        audioDecoder: AudioPcmDecoder(),
        engine: engine1,
        supportDirectoryProvider: () async => tmpDir,
        tempDirectoryProvider: () async => tmpDir,
      );
      try {
        await captions1.initialize();
        player1.currentBook = book;
        player1.chapters = <Chapter>[chapter];
        player1.currentChapter = chapter;
        player1.duration = 2;
        player1.currentTime = 0.2;
        await captions1.setEnabled(true);
        for (var i = 0; i < 40 && !captions1.reachedChapterEnd; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(firstInitCalls, 1);
        expect(captions1.cues.single.text, '油泪的气味很明显。');
      } finally {
        captions1.dispose();
        player1.dispose();
        dl1.dispose();
        app1.dispose();
      }

      // Second session: cached captions load immediately with zero engine initialization.
      final app2 = AppState();
      final dl2 = DownloadState(app2);
      final player2 = PlayerState(app2, dl2);
      var secondInitCalls = 0;
      final engine2 = _SlowInitCaptionEngine(
        onInit: () => secondInitCalls++,
        delay: const Duration(milliseconds: 10),
      );
      final captions2 = CaptionState(
        app2,
        dl2,
        player2,
        modelStore: CaptionModelStore(
          supportDirectoryProvider: () async => tmpDir,
        ),
        audioDecoder: AudioPcmDecoder(),
        engine: engine2,
        supportDirectoryProvider: () async => tmpDir,
        tempDirectoryProvider: () async => tmpDir,
      );
      try {
        await captions2.initialize();
        player2.currentBook = book;
        player2.chapters = <Chapter>[chapter];
        player2.currentChapter = chapter;
        player2.duration = 2;
        player2.currentTime = 0.5;
        await captions2.setEnabled(true);
        for (var i = 0; i < 40 && captions2.cues.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(secondInitCalls, 0);
        expect(captions2.reachedChapterEnd, isTrue);
        expect(captions2.cues.single.text, '油泪的气味很明显。');
      } finally {
        captions2.dispose();
        player2.dispose();
        dl2.dispose();
        app2.dispose();
      }
    } finally {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    }
  });

  test(
      'CaptionState keeps tracking subtitles when seeking forward and backward during active playback ticks',
      () async {
    SharedPreferences.setMockInitialValues({});
    final tmpDir = await Directory.systemTemp.createTemp('ting_seek_track_');
    try {
      await _seedFakeInstalledModels(tmpDir);
      final wavPath = await _createTempWavFile(tmpDir);

      final appState = AppState();
      final downloadState = DownloadState(appState);
      final playerState = PlayerState(appState, downloadState);
      final decoder = _FakeLongAudioDecoder(totalSeconds: 600.0);
      final engine = _PositionEchoCaptionEngine();

      final captionState = CaptionState(
        appState,
        downloadState,
        playerState,
        modelStore: CaptionModelStore(
          supportDirectoryProvider: () async => tmpDir,
        ),
        audioDecoder: decoder,
        engine: engine,
        supportDirectoryProvider: () async => tmpDir,
        tempDirectoryProvider: () async => tmpDir,
      );
      try {
        await captionState.initialize();
        const book = Book(id: 'book-seek', title: '拖动测试', libraryId: 'lib-1');
        final chapter = Chapter(
          id: 'chap-seek',
          bookId: 'book-seek',
          title: '第1集',
          path: Uri.file(wavPath).toString(),
          duration: 600,
          chapterIndex: 1,
        );
        playerState.currentBook = book;
        playerState.chapters = <Chapter>[chapter];
        playerState.currentChapter = chapter;
        playerState.duration = 600;
        playerState.currentTime = 5.0;

        await captionState.setEnabled(true);
        for (var i = 0; i < 40 && captionState.cues.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(captionState.activeCueIndex, greaterThanOrEqualTo(0));

        // 1) Seek far ahead to 300s WHILE playback ticks keep firing every 50ms.
        playerState.currentTime = 300.0;
        playerState.notifyListeners();
        for (var tick = 1; tick <= 12; tick++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          playerState.currentTime = 300.0 + tick * 0.05;
          playerState.notifyListeners();
        }

        // Wait briefly for the post-seek window to land.
        for (var i = 0; i < 30 && captionState.activeCueIndex < 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          playerState.currentTime += 0.03;
          playerState.notifyListeners();
        }

        expect(captionState.activeCueIndex, greaterThanOrEqualTo(0));
        final forwardCue = captionState.cues[captionState.activeCueIndex];
        expect(forwardCue.startSeconds, greaterThanOrEqualTo(295.0));
        expect(forwardCue.startSeconds, lessThanOrEqualTo(305.0));

        // 2) Seek backward into already-covered 40s -> tracks instantly without re-transcribing!
        engine.transcribedWindows.clear();
        playerState.currentTime = 40.0;
        playerState.notifyListeners();
        expect(captionState.activeCueIndex, greaterThanOrEqualTo(0));
        final cachedBackCue = captionState.cues[captionState.activeCueIndex];
        expect(cachedBackCue.startSeconds, greaterThanOrEqualTo(35.0));
        expect(cachedBackCue.startSeconds, lessThanOrEqualTo(45.0));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(engine.transcribedWindows, isEmpty);

        // 3) Seek backward into uncovered gap (180s) WHILE playback ticks keep firing every 50ms.
        playerState.currentTime = 180.0;
        playerState.notifyListeners();
        for (var tick = 1; tick <= 12; tick++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          playerState.currentTime = 180.0 + tick * 0.05;
          playerState.notifyListeners();
        }
        for (var i = 0; i < 30 && captionState.activeCueIndex < 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          playerState.currentTime += 0.03;
          playerState.notifyListeners();
        }

        expect(captionState.activeCueIndex, greaterThanOrEqualTo(0));
        final backwardCue = captionState.cues[captionState.activeCueIndex];
        expect(backwardCue.startSeconds, greaterThanOrEqualTo(175.0));
        expect(backwardCue.startSeconds, lessThanOrEqualTo(185.0));
      } finally {
        captionState.dispose();
        playerState.dispose();
        downloadState.dispose();
        appState.dispose();
      }
    } finally {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    }
  });

  test(
      'CaptionState preserves already-transcribed tail when rewinding to the start and never re-transcribes it',
      () async {
    SharedPreferences.setMockInitialValues({});
    final tmpDir = await Directory.systemTemp.createTemp('ting_tail_cache_');
    try {
      await _seedFakeInstalledModels(tmpDir);
      final wavPath = await _createTempWavFile(tmpDir);

      final appState = AppState();
      final downloadState = DownloadState(appState);
      final playerState = PlayerState(appState, downloadState);
      final decoder = _FakeLongAudioDecoder(totalSeconds: 180.0);
      final engine = _PositionEchoCaptionEngine();

      final captionState = CaptionState(
        appState,
        downloadState,
        playerState,
        modelStore: CaptionModelStore(
          supportDirectoryProvider: () async => tmpDir,
        ),
        audioDecoder: decoder,
        engine: engine,
        supportDirectoryProvider: () async => tmpDir,
        tempDirectoryProvider: () async => tmpDir,
      );
      try {
        await captionState.initialize();
        const book = Book(id: 'book-tail', title: '分段缓存测试', libraryId: 'lib-1');
        final chapter = Chapter(
          id: 'chap-tail',
          bookId: 'book-tail',
          title: '第1集',
          path: Uri.file(wavPath).toString(),
          duration: 180,
          chapterIndex: 1,
        );
        playerState.currentBook = book;
        playerState.chapters = <Chapter>[chapter];
        playerState.currentChapter = chapter;
        playerState.duration = 180;
        // Start mid-chapter at 120s and transcribe all the way to the end (180s).
        playerState.currentTime = 120.0;

        await captionState.setEnabled(true);
        for (var i = 0;
            i < 60 && captionState.isTranscribing || captionState.cues.isEmpty;
            i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(captionState.coveredRanges, hasLength(1));
        expect(captionState.coveredRanges.first.start, closeTo(118.5, 0.5));
        expect(captionState.coveredRanges.first.end, closeTo(180.0, 0.5));

        final tailCallCountBeforeRewind = engine.transcribedWindows.length;
        engine.transcribedWindows.clear();

        // Now rewind to 0s! Only [0..~119.5s] should be transcribed, NEVER re-transcribing >= 120s!
        playerState.currentTime = 0.0;
        playerState.notifyListeners();
        await Future<void>.delayed(const Duration(milliseconds: 350));
        for (var i = 0; i < 60 && captionState.isTranscribing; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }

        // Advance playhead to 60s so lookahead covers up to 150s -> bridges into [118.5, 180.0]!
        playerState.currentTime = 60.0;
        playerState.notifyListeners();
        for (var i = 0; i < 60 && !captionState.reachedChapterEnd; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }

        expect(tailCallCountBeforeRewind, greaterThan(0));
        expect(captionState.reachedChapterEnd, isTrue);
        expect(captionState.coveredRanges, hasLength(1));
        expect(captionState.coveredRanges.first.start, closeTo(0.0, 0.1));
        expect(captionState.coveredRanges.first.end, closeTo(180.0, 0.5));
        // None of the post-rewind windows may start inside the already-transcribed >= 119s tail!
        expect(
          engine.transcribedWindows.every((start) => start < 119.0),
          isTrue,
        );

        // Jumping back to 150s now hits cached cues immediately with ZERO extra transcription!
        engine.transcribedWindows.clear();
        playerState.currentTime = 150.0;
        playerState.notifyListeners();
        await Future<void>.delayed(const Duration(milliseconds: 350));
        expect(engine.transcribedWindows, isEmpty);
        expect(captionState.activeCueIndex, greaterThanOrEqualTo(0));
      } finally {
        captionState.dispose();
        playerState.dispose();
        downloadState.dispose();
        appState.dispose();
      }
    } finally {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    }
  });
}

class _FakeLongAudioDecoder extends AudioPcmDecoder {
  _FakeLongAudioDecoder({required this.totalSeconds});

  final double totalSeconds;

  @override
  Future<DecodedPcmWindow> decodeWindow({
    required String filePath,
    required double startSeconds,
    required double durationSeconds,
  }) async {
    final safeStart = math.max(0.0, startSeconds);
    if (safeStart >= totalSeconds) {
      return DecodedPcmWindow(
        samples: Float32List(0),
        sampleRate: AudioPcmDecoder.targetSampleRate,
        actualStartSeconds: safeStart,
        durationSeconds: 0.0,
        reachedEnd: true,
      );
    }
    final actualDur = math.min(durationSeconds, totalSeconds - safeStart);
    return DecodedPcmWindow(
      samples: Float32List(math.max(1, (actualDur * 100).round())),
      sampleRate: 100,
      actualStartSeconds: safeStart,
      durationSeconds: actualDur,
      reachedEnd: safeStart + actualDur >= totalSeconds - 0.1,
    );
  }
}

class _PositionEchoCaptionEngine implements CaptionInferenceEngine {
  final List<double> transcribedWindows = <double>[];

  @override
  Future<void> initialize(
    InstalledCaptionModelPaths paths, {
    CaptionRecognitionLanguage language = CaptionRecognitionLanguage.auto,
  }) async {}

  @override
  Future<CaptionWindowInferenceResult> transcribeWindow({
    required Float32List samples,
    required int sampleRate,
    required double windowStartSeconds,
    required bool enableSpeakerTurns,
  }) async {
    transcribedWindows.add(windowStartSeconds);
    final duration = sampleRate > 0 ? samples.length / sampleRate : 12.0;
    final tokens = <CaptionToken>[];
    final textBuf = StringBuffer();
    for (var offset = 0.2; offset + 1.5 < duration; offset += 4.0) {
      final sec = (windowStartSeconds + offset).round();
      final sentence = '位于$sec秒处的字幕。';
      textBuf.write(sentence);
      final chars = sentence.split('');
      for (var i = 0; i < chars.length; i++) {
        tokens.add(CaptionToken(
          text: chars[i],
          timestampSeconds: windowStartSeconds + offset + i * 0.2,
        ));
      }
    }
    return CaptionWindowInferenceResult(
      tokens: tokens,
      punctuatedText: textBuf.toString(),
      voiceTurns: const <VoiceTurnSegment>[],
    );
  }

  @override
  Future<void> dispose() async {}
}

class _SlowInitCaptionEngine extends _FakeCaptionEngine {
  _SlowInitCaptionEngine({required this.onInit, required this.delay});

  final VoidCallback onInit;
  final Duration delay;

  @override
  Future<void> initialize(
    InstalledCaptionModelPaths paths, {
    CaptionRecognitionLanguage language = CaptionRecognitionLanguage.auto,
  }) async {
    onInit();
    await Future<void>.delayed(delay);
    await super.initialize(paths, language: language);
  }
}
