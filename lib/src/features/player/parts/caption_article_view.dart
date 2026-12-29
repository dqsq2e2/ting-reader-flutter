part of '../mini_player.dart';

/// Article-style synchronized reading subtitle view for the immersive player.
///
/// Pure display view toggled by the player's Subtitles button; enabling local
/// recognition and managing/importing models live in Personalization Settings.
class _CaptionArticleView extends StatefulWidget {
  const _CaptionArticleView({
    required this.book,
    required this.chapter,
    required this.coverUrl,
    required this.accentColor,
    required this.player,
    required this.captionState,
    required this.wideLayout,
    required this.onTapCover,
    this.onOpenSettings,
  });

  final Book book;
  final Chapter chapter;
  final String coverUrl;
  final Color accentColor;
  final PlayerState player;
  final CaptionState? captionState;
  final bool wideLayout;
  final VoidCallback onTapCover;
  final VoidCallback? onOpenSettings;

  @override
  State<_CaptionArticleView> createState() => _CaptionArticleViewState();
}

class _CaptionArticleViewState extends State<_CaptionArticleView> {
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _paragraphKeys = {};
  final Map<int, TapGestureRecognizer> _cueRecognizers = {};
  final Map<int, double> _cueStartTimes = {};
  String? _lastScrolledChapterId;
  int _lastScrolledCueId = -1;
  double? _lastScrolledCueStart;
  double? _lastObservedCueStart;
  bool _userScrolling = false;
  Timer? _resumeAutoScrollTimer;

  @override
  void didUpdateWidget(covariant _CaptionArticleView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chapter.id != widget.chapter.id) {
      _resetScrollTracking();
      _disposeAllRecognizers();
    }
  }

  void _resetScrollTracking() {
    _resumeAutoScrollTimer?.cancel();
    _userScrolling = false;
    _lastScrolledChapterId = null;
    _lastScrolledCueId = -1;
    _lastScrolledCueStart = null;
    _lastObservedCueStart = null;
  }

  @override
  void dispose() {
    _resumeAutoScrollTimer?.cancel();
    _disposeAllRecognizers();
    _scrollController.dispose();
    super.dispose();
  }

  void _disposeAllRecognizers() {
    for (final r in _cueRecognizers.values) {
      r.dispose();
    }
    _cueRecognizers.clear();
    _cueStartTimes.clear();
  }

  void _pruneRecognizers(Set<int> validCueIds) {
    final removed = <int>[];
    for (final id in _cueRecognizers.keys) {
      if (!validCueIds.contains(id)) {
        removed.add(id);
      }
    }
    for (final id in removed) {
      _cueRecognizers.remove(id)?.dispose();
      _cueStartTimes.remove(id);
    }
  }

  static int _cueRecognizerKey(CaptionCue cue) =>
      (cue.startSeconds * 100).round();

  TapGestureRecognizer _recognizerForCue(CaptionCue cue) {
    final key = _cueRecognizerKey(cue);
    _cueStartTimes[key] = cue.startSeconds;
    return _cueRecognizers.putIfAbsent(key, () {
      return TapGestureRecognizer()
        ..onTap = () {
          final targetSeconds = _cueStartTimes[key];
          if (targetSeconds == null) return;
          _resumeAutoScrollTimer?.cancel();
          if (_userScrolling) {
            setState(() => _userScrolling = false);
          }
          unawaited(widget.player.seek(targetSeconds));
        };
    });
  }

  void _pauseAutoFollowTemporarily() {
    if (!_userScrolling) {
      setState(() => _userScrolling = true);
    }
    _resumeAutoScrollTimer?.cancel();
    _resumeAutoScrollTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      setState(() => _userScrolling = false);
      _scrollToActiveCue(animated: true);
    });
  }

  double? _cueStartSeconds(CaptionState? state, int activeCueIndex) {
    if (state == null || activeCueIndex < 0) return null;
    final cues = state.cues;
    if (activeCueIndex < cues.length &&
        cues[activeCueIndex].id == activeCueIndex) {
      return cues[activeCueIndex].startSeconds;
    }
    for (final cue in cues) {
      if (cue.id == activeCueIndex) return cue.startSeconds;
    }
    return null;
  }

  void _jumpBackToActiveCue() {
    _resumeAutoScrollTimer?.cancel();
    final state = widget.captionState;
    final activeIdx = state?.activeCueIndex ?? -1;
    _lastScrolledChapterId = widget.chapter.id;
    _lastScrolledCueId = activeIdx;
    _lastScrolledCueStart = _cueStartSeconds(state, activeIdx);
    if (_userScrolling) {
      setState(() => _userScrolling = false);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollToActiveCue(animated: true);
    });
  }

  void _scheduleAutoScrollIfNeeded(
    CaptionState state,
    List<CaptionParagraph> paragraphs,
    int activeCueIndex,
  ) {
    if (paragraphs.isEmpty) {
      // Cues were cleared (for example after seeking to an un-transcribed part);
      // clear tracking so the next batch of cues auto-scrolls immediately.
      _resumeAutoScrollTimer?.cancel();
      _userScrolling = false;
      _lastScrolledChapterId = null;
      _lastScrolledCueId = -1;
      _lastScrolledCueStart = null;
      _lastObservedCueStart = null;
      return;
    }
    if (activeCueIndex < 0) return;

    final cueStart = _cueStartSeconds(state, activeCueIndex);
    final prevObserved = _lastObservedCueStart;
    _lastObservedCueStart = cueStart;

    // If playback jumped discontinuously (progress slider drag or ±15s seek),
    // immediately resume auto-follow even if the user had recently scrolled.
    final isDiscontinuousSeek = prevObserved != null &&
        cueStart != null &&
        ((cueStart - prevObserved) > 12.0 || (prevObserved - cueStart) > 2.5);
    if (isDiscontinuousSeek && _userScrolling) {
      _resumeAutoScrollTimer?.cancel();
      _userScrolling = false;
    }

    if (_userScrolling) return;
    final chapterId = widget.chapter.id;
    if (_lastScrolledChapterId == chapterId &&
        _lastScrolledCueId == activeCueIndex &&
        _lastScrolledCueStart == cueStart) {
      return;
    }
    _lastScrolledChapterId = chapterId;
    _lastScrolledCueId = activeCueIndex;
    _lastScrolledCueStart = cueStart;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _userScrolling) return;
      _scrollToParagraphContaining(paragraphs, activeCueIndex, animated: true);
    });
  }

  void _scrollToActiveCue({required bool animated}) {
    final state = widget.captionState;
    if (state == null) return;
    final activeIdx = state.activeCueIndex;
    if (activeIdx < 0) return;
    _scrollToParagraphContaining(
      state.paragraphs,
      activeIdx,
      animated: animated,
    );
  }

  void _scrollToParagraphContaining(
    List<CaptionParagraph> paragraphs,
    int activeCueIndex, {
    required bool animated,
  }) {
    if (!_scrollController.hasClients) return;
    int targetParagraph = -1;
    for (final p in paragraphs) {
      if (p.cues.any((c) => c.id == activeCueIndex)) {
        targetParagraph = p.index;
        break;
      }
    }
    if (targetParagraph < 0) return;
    final key = _paragraphKeys[targetParagraph];
    final targetContext = key?.currentContext;
    final renderObject = targetContext?.findRenderObject();
    if (renderObject == null || !renderObject.attached) return;
    final viewport = RenderAbstractViewport.maybeOf(renderObject);
    if (viewport == null) {
      Scrollable.ensureVisible(
        targetContext!,
        alignment: 0.36,
        duration: animated ? const Duration(milliseconds: 360) : Duration.zero,
        curve: Curves.easeOutCubic,
      );
      return;
    }
    final position = _scrollController.position;
    final targetOffset = viewport
        .getOffsetToReveal(renderObject, 0.36)
        .offset
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (animated) {
      _scrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scrollController.jumpTo(targetOffset);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.captionState;
    if (state == null || !state.isSupportedPlatform) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildCompactHeader(context, null),
          const SizedBox(height: 10),
          Expanded(
            child: _buildHintCard(
              context,
              icon: Icons.subtitles_off_outlined,
              title: context.localeText(
                  '当前平台暂不支持本地字幕', 'Local subtitles unavailable'),
              subtitle: context.localeText(
                '请在桌面端或移动端客户端中使用本地 AI 字幕识别功能。',
                'On-device subtitle recognition is available on mobile and desktop apps.',
              ),
            ),
          ),
        ],
      );
    }

    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final paragraphs = state.paragraphs;
        final activeCueIndex = state.activeCueIndex;
        _scheduleAutoScrollIfNeeded(state, paragraphs, activeCueIndex);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildCompactHeader(context, state),
            const SizedBox(height: 10),
            Expanded(
              child: _buildBody(context, state, paragraphs, activeCueIndex),
            ),
          ],
        );
      },
    );
  }

  Color _effectiveAccent(BuildContext context) {
    final base = widget.accentColor;
    if (!context.isDark) return base;
    final hsl = HSLColor.fromColor(base);
    if (hsl.lightness >= 0.56) return base;
    return hsl
        .withLightness(0.66)
        .withSaturation(hsl.saturation < 0.45 ? 0.45 : hsl.saturation)
        .toColor();
  }

  Widget _buildCompactHeader(BuildContext context, CaptionState? state) {
    final statusLabel = _statusLabel(context, state);
    final accent = _effectiveAccent(context);
    final isBusy = state != null &&
        (state.isModelBusy ||
            state.isLoadingModel ||
            state.isPreparingAudio ||
            state.isTranscribing);
    final canRetranscribe =
        state != null && state.enabled && state.isModelInstalled;

    return Row(
      children: [
        GestureDetector(
          onTap: widget.onTapCover,
          child: Tooltip(
            message: context.localeText('切回封面', 'Show cover'),
            child: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: context.isDark
                      ? AppColors.slate700
                      : Colors.white.withValues(alpha: 0.9),
                  width: 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black
                        .withValues(alpha: context.isDark ? 0.32 : 0.12),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: CoverImage(url: widget.coverUrl, radius: 9),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                localizedChapterTitle(context, widget.chapter),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                ),
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  if (isBusy) ...[
                    SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: accent,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      statusLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: context.mutedText,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (canRetranscribe) ...[
          const SizedBox(width: 8),
          IconButton(
            onPressed: isBusy ? null : () => state.retranscribeCurrentChapter(),
            tooltip: context.localeText('重新识别本集', 'Re-transcribe chapter'),
            icon: const Icon(Icons.refresh_rounded, size: 19),
            style: IconButton.styleFrom(
              foregroundColor: context.mutedText,
              backgroundColor: context.isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : Colors.black.withValues(alpha: 0.045),
              fixedSize: const Size(36, 36),
              padding: EdgeInsets.zero,
            ),
          ),
        ],
      ],
    );
  }

  String _statusLabel(BuildContext context, CaptionState? state) {
    if (state == null || !state.isSupportedPlatform) {
      return context.localeText('当前平台暂不支持本地字幕', 'Unavailable on this platform');
    }
    if (state.isModelBusy) {
      return state.modelStatus == CaptionModelStatus.extracting
          ? context.localeText(
              '正在解压本地字幕模型…', 'Extracting local caption models…')
          : context.localeText(
              '正在下载模型 ${(state.downloadProgress * 100).round()}%',
              'Downloading models ${(state.downloadProgress * 100).round()}%',
            );
    }
    if (!state.enabled) {
      return context.localeText('未开启', 'Off');
    }
    if (!state.isModelInstalled) {
      return context.localeText('未安装模型', 'Model not installed');
    }
    if (state.isLoadingModel) {
      return context.localeText('正在加载本地语音识别模型…', 'Loading local ASR models…');
    }
    if (state.isPreparingAudio) {
      return context.localeText('正在准备当前章节音频…', 'Preparing chapter audio…');
    }
    if (state.isTranscribing) {
      return context.localeText(
        '本地实时识别中 · 点击句子可跳转',
        'Transcribing locally · Tap any sentence to seek',
      );
    }
    if (state.runtimeError != null) {
      return context.localeText('识别中断', 'Transcription interrupted');
    }
    if (state.cues.isNotEmpty) {
      return state.reachedChapterEnd
          ? context.localeText(
              '本地识别完成 · 点击句子可跳转',
              'Transcribed locally · Tap any sentence to seek',
            )
          : context.localeText(
              '本地字幕已同步 · 点击句子可跳转',
              'Captions synced · Tap any sentence to seek',
            );
    }
    return context.localeText('等待音频片段识别…', 'Waiting for audio segment…');
  }

  Widget _buildBody(
    BuildContext context,
    CaptionState state,
    List<CaptionParagraph> paragraphs,
    int activeCueIndex,
  ) {
    final accent = _effectiveAccent(context);
    if (state.isModelBusy) {
      final isEn = context.isEnglishLocale;
      return Center(
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: context.isDark
                ? AppColors.slate900.withValues(alpha: 0.62)
                : Colors.white.withValues(alpha: 0.78),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: context.faintBorder),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.subtitles_rounded,
                size: 32,
                color: accent,
              ),
              const SizedBox(height: 12),
              Text(
                state.modelStatus == CaptionModelStatus.extracting
                    ? context.localeText('正在准备本地字幕模型', 'Preparing local models')
                    : context.localeText(
                        '正在下载本地字幕模型', 'Downloading local models'),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: state.modelStatus == CaptionModelStatus.extracting
                      ? null
                      : state.downloadProgress,
                  minHeight: 7,
                  color: accent,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                state.currentArtifactName(isEnglish: isEn) ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: context.mutedText),
              ),
            ],
          ),
        ),
      );
    }

    if (!state.enabled) {
      return _buildHintCard(
        context,
        icon: Icons.subtitles_outlined,
        title: context.localeText('本地 AI 字幕未开启', 'Local AI Subtitles Off'),
        actionLabel: context.localeText('前往设置', 'Open Settings'),
        onAction: widget.onOpenSettings,
      );
    }

    if (!state.isModelInstalled) {
      return _buildHintCard(
        context,
        icon: Icons.downloading_rounded,
        title: context.localeText('尚未安装字幕模型', 'Caption Models Not Installed'),
        actionLabel: context.localeText('前往设置', 'Open Settings'),
        onAction: widget.onOpenSettings,
      );
    }

    if (state.runtimeError != null && paragraphs.isEmpty) {
      return Center(
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: context.isDark
                ? AppColors.slate900.withValues(alpha: 0.6)
                : Colors.white.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: context.faintBorder),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 32,
                color: Color(0xffe11d48),
              ),
              const SizedBox(height: 10),
              Text(
                state.runtimeError!,
                textAlign: TextAlign.center,
                style: TextStyle(color: context.mutedText, fontSize: 13),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: () => state.retranscribeCurrentChapter(),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(context.localeText('重试识别', 'Retry')),
                style: ElevatedButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor:
                      ThemeData.estimateBrightnessForColor(accent) ==
                              Brightness.light
                          ? AppColors.slate950
                          : Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (paragraphs.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.6,
                color: accent,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              _statusLabel(context, state),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.mutedText,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              context.localeText(
                '纯设备本地运行，首次加载模型约需数秒',
                'Running fully on-device; initial model load takes a few seconds',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.tertiaryText,
                fontSize: 12,
              ),
            ),
          ],
        ),
      );
    }

    final validCueKeys = <int>{
      for (final p in paragraphs)
        for (final c in p.cues) _cueRecognizerKey(c),
    };
    _pruneRecognizers(validCueKeys);
    final validIndices = {for (final p in paragraphs) p.index};
    _paragraphKeys.removeWhere((k, _) => !validIndices.contains(k));

    final isDark = context.isDark;
    final normalTextColor = isDark
        ? Colors.white.withValues(alpha: 0.78)
        : AppColors.slate800.withValues(alpha: 0.82);
    final activeTextColor = isDark ? Colors.white : AppColors.slate950;
    final activeHighlightColor = isDark
        ? Color.alphaBlend(
            accent.withValues(alpha: 0.24),
            Colors.white.withValues(alpha: 0.10),
          )
        : widget.accentColor.withValues(alpha: 0.16);
    final fontSize = widget.wideLayout ? 19.0 : 18.0;
    final platform = Theme.of(context).platform;
    final hideScrollbar = !widget.wideLayout ||
        platform == TargetPlatform.android ||
        platform == TargetPlatform.iOS;

    final paragraphWidgets = <Widget>[
      for (final paragraph in paragraphs)
        _buildParagraphWidget(
          paragraph: paragraph,
          activeCueIndex: activeCueIndex,
          fontSize: fontSize,
          normalTextColor: normalTextColor,
          activeTextColor: activeTextColor,
          activeHighlightColor: activeHighlightColor,
        ),
      if (state.isTranscribing)
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.8,
                  color: accent.withValues(alpha: 0.85),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                context.localeText(
                  '正在继续识别后续内容…',
                  'Transcribing ahead…',
                ),
                style: TextStyle(
                  fontSize: 12,
                  color: context.tertiaryText,
                ),
              ),
            ],
          ),
        ),
    ];

    Widget scrollView = SingleChildScrollView(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 42),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: paragraphWidgets,
      ),
    );
    if (hideScrollbar) {
      scrollView = ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: scrollView,
      );
    }

    return Stack(
      children: [
        NotificationListener<UserScrollNotification>(
          onNotification: (notification) {
            if (notification.direction != ScrollDirection.idle) {
              _pauseAutoFollowTemporarily();
            }
            return false;
          },
          child: ShaderMask(
            shaderCallback: (rect) {
              return const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.black,
                  Colors.black,
                  Colors.transparent,
                ],
                stops: [0.0, 0.07, 0.91, 1.0],
              ).createShader(rect);
            },
            blendMode: BlendMode.dstIn,
            child: scrollView,
          ),
        ),
        if (_userScrolling && activeCueIndex >= 0)
          Positioned(
            right: 6,
            bottom: 10,
            child: Tooltip(
              message: context.localeText('回到当前', 'Back to current'),
              child: Material(
                color: context.cardColor.withValues(alpha: 0.94),
                elevation: 4,
                shadowColor: Colors.black.withValues(alpha: 0.22),
                shape: CircleBorder(
                  side: BorderSide(color: context.faintBorder),
                ),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _jumpBackToActiveCue,
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(
                      Icons.my_location_rounded,
                      size: 20,
                      color: accent,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildParagraphWidget({
    required CaptionParagraph paragraph,
    required int activeCueIndex,
    required double fontSize,
    required Color normalTextColor,
    required Color activeTextColor,
    required Color activeHighlightColor,
  }) {
    final key = _paragraphKeys.putIfAbsent(
      paragraph.index,
      () => GlobalKey(),
    );

    final isCjk = CaptionTimeline.isCjkParagraph(paragraph);
    final firstRecognizer = paragraph.cues.isNotEmpty
        ? _recognizerForCue(paragraph.cues.first)
        : null;
    final spans = <InlineSpan>[
      if (isCjk)
        TextSpan(
          text: '\u3000\u3000',
          recognizer: firstRecognizer,
          style: TextStyle(
            fontSize: fontSize,
            height: 1.76,
            color: normalTextColor,
          ),
        ),
    ];

    for (var cIdx = 0; cIdx < paragraph.cues.length; cIdx++) {
      final cue = paragraph.cues[cIdx];
      final isActive = cue.id == activeCueIndex;
      final recognizer = _recognizerForCue(cue);

      if (!isCjk && cIdx > 0) {
        spans.add(
          TextSpan(
            text: ' ',
            recognizer: recognizer,
            style: TextStyle(
              fontSize: fontSize,
              height: 1.76,
              color: normalTextColor,
            ),
          ),
        );
      }

      spans.add(
        TextSpan(
          text: cue.text,
          recognizer: recognizer,
          style: TextStyle(
            fontSize: fontSize,
            height: 1.76,
            letterSpacing: isCjk ? 0.3 : 0.0,
            color: isActive ? activeTextColor : normalTextColor,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
            background:
                isActive ? (Paint()..color = activeHighlightColor) : null,
          ),
        ),
      );
    }

    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 16),
      child: Text.rich(
        TextSpan(children: spans),
        textAlign: TextAlign.start,
      ),
    );
  }

  Widget _buildHintCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    String? subtitle,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final accent = _effectiveAccent(context);
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
        decoration: BoxDecoration(
          color: context.isDark
              ? AppColors.slate900.withValues(alpha: 0.62)
              : Colors.white.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: context.faintBorder),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 32, color: accent),
            const SizedBox(height: 10),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  color: context.mutedText,
                  height: 1.5,
                ),
              ),
            ],
            if (actionLabel != null) ...[
              const SizedBox(height: 12),
              TextButton(
                onPressed: onAction,
                style: TextButton.styleFrom(
                  foregroundColor: accent,
                  backgroundColor: accent.withValues(
                    alpha: context.isDark ? 0.14 : 0.10,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      actionLabel,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 2),
                    const Icon(Icons.chevron_right_rounded, size: 17),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
