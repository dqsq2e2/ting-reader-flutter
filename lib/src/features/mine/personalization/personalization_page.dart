import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/api/api_error.dart';
import '../../../core/captions/caption_models.dart';
import '../../../core/models/models.dart';
import '../../../core/state/caption_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/home_layout.dart';
import '../../../core/utils/application_time_zone.dart';
import '../../../core/utils/locale.dart';
import '../../../shared/app_scope.dart';
import '../../../shared/common/common_widgets.dart';

part 'settings_sections.dart';
part 'settings_components.dart';
part 'settings_dialogs.dart';

class PersonalizationPage extends StatefulWidget {
  const PersonalizationPage({
    super.key,
    this.openDownloads,
    this.onBack,
    this.focusAiSubtitlesToken = 0,
  });

  final VoidCallback? openDownloads;
  final VoidCallback? onBack;
  final int focusAiSubtitlesToken;

  @override
  State<PersonalizationPage> createState() => _PersonalizationPageState();
}

class _PersonalizationPageState extends State<PersonalizationPage> {
  final _widgetCssController = TextEditingController();
  final _scrollController = ScrollController();
  final _aiSubtitleSectionKey = GlobalKey();
  int _handledAiScrollToken = 0;

  bool _loading = true;
  bool _saving = false;
  bool _saved = false;
  Timer? _savedTimer;
  final Map<String, dynamic> _pendingSettingsPatch = {};

  String _theme = 'system';
  String _language = 'zh';
  HomeLayoutSettings _homeLayout = const HomeLayoutSettings();
  double _playbackSpeed = 1.0;
  bool _autoPreload = true;
  bool _autoCache = false;
  bool _ignoreAudioFocus = true;
  bool _pluginToolMenuEnabled = true;
  bool _bookshelfProgressEnabled = true;
  String _widgetEmbedType = 'private';
  String _desktopCloseBehavior = 'exit';
  String _applicationTimeZone = defaultApplicationTimeZone;
  bool _timeZoneSaving = false;

  @override
  void initState() {
    super.initState();
    // _load 读取 AppScope（InheritedWidget），initState 内同步调用会抛异常。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void didUpdateWidget(covariant PersonalizationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusAiSubtitlesToken != oldWidget.focusAiSubtitlesToken &&
        widget.focusAiSubtitlesToken > 0 &&
        !_loading) {
      _scheduleScrollToAiSubtitles();
    }
  }

  @override
  void dispose() {
    _savedTimer?.cancel();
    _scrollController.dispose();
    _widgetCssController.dispose();
    super.dispose();
  }

  void _scheduleScrollToAiSubtitles() {
    if (widget.focusAiSubtitlesToken <= _handledAiScrollToken) return;
    _handledAiScrollToken = widget.focusAiSubtitlesToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _aiSubtitleSectionKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.12,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
        return;
      }
      if (!_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final mountedCtx = _aiSubtitleSectionKey.currentContext;
        if (mountedCtx != null) {
          Scrollable.ensureVisible(
            mountedCtx,
            alignment: 0.12,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        }
      });
    });
  }

  void _markSaved() {
    if (!mounted) return;
    _savedTimer?.cancel();
    setState(() => _saved = true);
    _savedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _saved = false);
    });
  }

  Future<void> _load() async {
    final appState = AppScope.appOf(context);
    try {
      await appState.loadSettings(silent: true);
      await appState.loadApplicationTimeZone(silent: true);
      _applySettings(appState.settings);
      _applicationTimeZone = appState.applicationTimeZone;
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        if (widget.focusAiSubtitlesToken > 0) {
          _scheduleScrollToAiSubtitles();
        }
      }
    }
  }

  void _applySettings(Map<String, dynamic> data) {
    final nested = asMap(data['settings_json']);
    _homeLayout = HomeLayoutSettings.fromSettings(data);
    final theme = _stringValue(data, 'theme', fallback: 'system');
    _theme = theme == 'auto' ? 'system' : theme;
    _language = normalizeLanguage(
      _stringValue(data, 'language',
          nested: nested, fallback: appStateLanguage),
    );
    _playbackSpeed =
        _numValue(data, 'playback_speed', fallback: 1.0).toDouble();
    _autoPreload = _boolValue(
      data,
      'auto_preload',
      nested: nested,
      fallback: true,
    );
    _autoCache = _boolValue(
      data,
      'auto_cache',
      nested: nested,
      fallback: false,
    );
    _ignoreAudioFocus = _boolValue(
      data,
      'ignore_audio_focus',
      nested: nested,
      fallback: true,
    );
    _pluginToolMenuEnabled = _boolValue(
      data,
      'plugin_tool_menu_enabled',
      nested: nested,
      fallback: true,
    );
    _bookshelfProgressEnabled = _boolValue(
      data,
      'bookshelf_progress_enabled',
      nested: nested,
      fallback: true,
    );
    _desktopCloseBehavior = _stringValue(
      data,
      'desktop_close_behavior',
      nested: nested,
      fallback: 'exit',
    );
    final widgetCss = _stringValue(
      data,
      'widget_css',
      nested: nested,
      fallback: '',
    );
    if (_widgetCssController.text != widgetCss) {
      _widgetCssController.text = widgetCss;
    }
  }

  String get appStateLanguage => AppScope.appOf(context).languageCode;

  Future<void> _saveSettings(Map<String, dynamic> patch) async {
    if (_saving) {
      _pendingSettingsPatch.addAll(patch);
      return;
    }
    setState(() {
      _saving = true;
      _saved = false;
    });

    final appState = AppScope.appOf(context);
    final playerState = AppScope.playerOf(context);
    try {
      await appState.updateSettings(patch);
      _applySettings(appState.settings);
      if (patch.containsKey('language')) {
        await appState.setLanguage(_language, syncRemote: false);
      }
      if (patch.containsKey('playback_speed')) {
        await playerState.setSpeed(_playbackSpeed);
      }
      if (patch.containsKey('ignore_audio_focus')) {
        await playerState.setIgnoreAudioFocus(_ignoreAudioFocus);
      }
      if (!mounted) return;
      _markSaved();
    } catch (error) {
      if (!mounted) return;
      _applySettings(appState.settings);
      setState(() {});
      _showSnack(context.l10n.commonSaveFailed(ApiError.messageFor(error)));
    } finally {
      final pending = Map<String, dynamic>.from(_pendingSettingsPatch);
      _pendingSettingsPatch.clear();
      if (mounted) {
        setState(() => _saving = false);
        if (pending.isNotEmpty) {
          unawaited(_saveSettings(pending));
        }
      }
    }
  }

  Future<void> _saveAudioFocusSettings({
    required bool ignoreAudioFocus,
  }) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _saved = false;
      _ignoreAudioFocus = ignoreAudioFocus;
    });

    final appState = AppScope.appOf(context);
    final playerState = AppScope.playerOf(context);
    try {
      await appState.updateLocalSettings({
        'ignore_audio_focus': ignoreAudioFocus,
      });
      _applySettings(appState.settings);
      await playerState.setIgnoreAudioFocus(_ignoreAudioFocus);
      if (!mounted) return;
      _markSaved();
    } catch (error) {
      if (!mounted) return;
      _showSnack(context.l10n.commonSaveFailed(ApiError.messageFor(error)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveDesktopCloseBehavior(String value) async {
    setState(() {
      _desktopCloseBehavior = value;
      _saved = false;
    });
    final appState = AppScope.appOf(context);
    try {
      await appState.updateLocalSettings({
        'desktop_close_behavior': value,
      });
      _applySettings(appState.settings);
      if (!mounted) return;
      _markSaved();
    } catch (error) {
      if (!mounted) return;
      _applySettings(appState.settings);
      setState(() {});
      _showSnack(context.l10n.commonSaveFailed(ApiError.messageFor(error)));
    }
  }

  Future<void> _saveHomeLayout(HomeLayoutSettings next) async {
    setState(() => _homeLayout = next);
    await _saveSettings({'home_layout': next.toJson()});
  }

  Future<void> _saveApplicationTimeZone(String value) async {
    if (_timeZoneSaving) return;
    setState(() => _timeZoneSaving = true);
    try {
      final appState = AppScope.appOf(context);
      await appState.updateApplicationTimeZone(value);
      if (!mounted) return;
      _applicationTimeZone = appState.applicationTimeZone;
      _markSaved();
    } catch (error) {
      if (mounted) {
        _showSnack(context.l10n.commonSaveFailed(ApiError.messageFor(error)));
      }
    } finally {
      if (mounted) setState(() => _timeZoneSaving = false);
    }
  }

  void _showSnack(String text) {
    final messenger = ScaffoldMessenger.of(context);
    final compact = MediaQuery.sizeOf(context).width < 520;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.slate900,
        duration: const Duration(seconds: 2),
        margin: EdgeInsets.only(
          left: compact ? 20 : 96,
          right: compact ? 20 : 96,
          bottom: 24,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _showSnack(context.l10n.settingsCopied);
  }

  String get _clientOrigin {
    final uri = Uri.base;
    if ((uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty) {
      return uri.origin;
    }
    return AppScope.appOf(context).activeUrl;
  }

  String get _widgetTokenSuffix {
    final token = AppScope.appOf(context).token;
    if (_widgetEmbedType != 'private' || token == null || token.isEmpty) {
      return '';
    }
    return '?token=$token';
  }

  String get _iframeCode {
    return '<iframe src="$_clientOrigin/widget$_widgetTokenSuffix" width="100%" height="150" frameborder="0" allow="autoplay; fullscreen"></iframe>';
  }

  String get _fixedBottomCode {
    return '<div style="position: fixed; bottom: 0; left: 0; width: 100%; z-index: 9999;">\n'
        '  $_iframeCode\n'
        '</div>';
  }

  String get _floatingCode {
    return '<div style="position: fixed; bottom: 20px; right: 20px; width: 350px; height: 150px; z-index: 9999; border-radius: 16px; overflow: hidden; box-shadow: 0 4px 20px rgba(0,0,0,0.15);">\n'
        '  <iframe src="$_clientOrigin/widget$_widgetTokenSuffix" width="100%" height="100%" frameborder="0" allow="autoplay; fullscreen"></iframe>\n'
        '</div>';
  }

  @override
  Widget build(BuildContext context) {
    final onBackValue = widget.onBack;
    if (_loading) return const LoadingView();
    final appState = AppScope.appOf(context);
    final l10n = context.l10n;
    final platform = Theme.of(context).platform;
    final isMobilePlatform =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    return Stack(
      children: [
        PageListView(
          controller: _scrollController,
          children: [
            if (onBackValue != null) ...[
              AppBackButton(onPressed: onBackValue),
              const SizedBox(height: 24),
            ],
            LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 720;
                final header = HeaderText(
                  icon: Icons.settings_rounded,
                  title: l10n.settingsTitle,
                  subtitle: l10n.settingsSubtitle,
                );
                final saved = _SavedBadge(
                  visible: _saved,
                  label: l10n.commonSaved,
                );
                if (compact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      header,
                      if (_saved) ...[
                        const SizedBox(height: 12),
                        saved,
                      ],
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: header),
                    saved,
                  ],
                );
              },
            ),
            const SizedBox(height: 24),
            _AppearanceSection(
              theme: _theme,
              onTheme: (value) {
                setState(() => _theme = value);
                _saveSettings({'theme': value});
              },
              toolMenuEnabled: _pluginToolMenuEnabled,
              onToolMenuEnabled: (value) {
                setState(() => _pluginToolMenuEnabled = value);
                _saveSettings({'plugin_tool_menu_enabled': value});
              },
            ),
            const SizedBox(height: 24),
            _LanguageSection(
              language: _language,
              onLanguage: (value) {
                setState(() => _language = value);
                _saveSettings({'language': value});
              },
              applicationTimeZone:
                  appState.isAdmin ? _applicationTimeZone : null,
              timeZoneSaving: _timeZoneSaving,
              onTimeZoneChanged:
                  appState.isAdmin ? _saveApplicationTimeZone : null,
            ),
            const SizedBox(height: 24),
            _HomeLayoutSection(
              value: _homeLayout,
              onChanged: _saveHomeLayout,
            ),
            const SizedBox(height: 24),
            _PlaybackSection(
              playbackSpeed: _playbackSpeed,
              bookshelfProgressEnabled: _bookshelfProgressEnabled,
              autoPreload: _autoPreload,
              autoCache: _autoCache,
              ignoreAudioFocus: _ignoreAudioFocus,
              // 混音开关仅在 Android 展示。
              // 来源 sliencio/ting-reader-flutter@9eaba9a
              showAudioFocusSetting:
                  Theme.of(context).platform == TargetPlatform.android,
              onSpeed: (value) {
                setState(() => _playbackSpeed = value);
                AppScope.playerOf(context).setSpeed(value);
              },
              onSpeedEnd: (value) {
                _saveSettings({'playback_speed': value});
              },
              onBookshelfProgress: (value) {
                setState(() => _bookshelfProgressEnabled = value);
                _saveSettings({'bookshelf_progress_enabled': value});
              },
              onAutoPreload: (value) {
                setState(() => _autoPreload = value);
                _saveSettings({'auto_preload': value});
              },
              onAutoCache: (value) {
                setState(() => _autoCache = value);
                _saveSettings({'auto_cache': value});
              },
              onIgnoreAudioFocus: (value) {
                _saveAudioFocusSettings(ignoreAudioFocus: value);
              },
            ),
            if (AppScope.maybeCaptionOf(context) != null &&
                AppScope.maybeCaptionOf(context)!.isSupportedPlatform) ...[
              const SizedBox(height: 24),
              KeyedSubtree(
                key: _aiSubtitleSectionKey,
                child: _AiSubtitleSection(
                  captionState: AppScope.maybeCaptionOf(context)!,
                  onMessage: _showSnack,
                ),
              ),
            ],
            if (platform == TargetPlatform.windows) ...[
              const SizedBox(height: 24),
              _DesktopSection(
                closeBehavior: _desktopCloseBehavior,
                onCloseBehavior: _saveDesktopCloseBehavior,
              ),
            ],
            if (appState.isAdmin && !isMobilePlatform) ...[
              const SizedBox(height: 24),
              _WidgetSection(
                controller: _widgetCssController,
                embedType: _widgetEmbedType,
                iframeCode: _iframeCode,
                fixedBottomCode: _fixedBottomCode,
                floatingCode: _floatingCode,
                onEmbedType: (value) =>
                    setState(() => _widgetEmbedType = value),
                onSaveCss: () => _saveSettings({
                  'widget_css': _widgetCssController.text,
                }),
                onCopy: _copy,
              ),
            ],
            const SizedBox(height: 34),
          ],
        ),
      ],
    );
  }
}
