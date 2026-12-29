part of 'personalization_page.dart';

class _AppearanceSection extends StatelessWidget {
  const _AppearanceSection({
    required this.theme,
    required this.onTheme,
    required this.toolMenuEnabled,
    required this.onToolMenuEnabled,
  });

  final String theme;
  final ValueChanged<String> onTheme;
  final bool toolMenuEnabled;
  final ValueChanged<bool> onToolMenuEnabled;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _SettingsSection(
      icon: Icons.monitor_rounded,
      iconColor: Colors.blue,
      title: l10n.settingsAppearance,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 560;
          final options = [
            _ThemeOption(
              id: 'light',
              icon: Icons.light_mode_rounded,
              label: l10n.settingsLight,
            ),
            _ThemeOption(
              id: 'dark',
              icon: Icons.dark_mode_rounded,
              label: l10n.settingsDark,
            ),
            _ThemeOption(
              id: 'system',
              icon: Icons.monitor_rounded,
              label: l10n.settingsSystem,
            ),
          ];
          return Column(
            children: [
              Row(
                children: [
                  for (var i = 0; i < options.length; i++) ...[
                    Expanded(
                      child: _ThemeChoiceCard(
                        option: options[i],
                        selected: theme == options[i].id ||
                            (theme == 'auto' && options[i].id == 'system'),
                        onTap: () => onTheme(options[i].id),
                        compact: compact,
                      ),
                    ),
                    if (i != options.length - 1)
                      SizedBox(width: compact ? 8 : 12),
                  ],
                ],
              ),
              const SizedBox(height: 22),
              _SettingDivider(),
              _ToggleSettingRow(
                title: l10n.settingsPluginToolMenu,
                subtitle: l10n.settingsPluginToolMenuDescription,
                value: toolMenuEnabled,
                onChanged: onToolMenuEnabled,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _LanguageSection extends StatelessWidget {
  const _LanguageSection({
    required this.language,
    required this.onLanguage,
    this.applicationTimeZone,
    this.timeZoneSaving = false,
    this.onTimeZoneChanged,
  });

  final String language;
  final ValueChanged<String> onLanguage;
  final String? applicationTimeZone;
  final bool timeZoneSaving;
  final ValueChanged<String>? onTimeZoneChanged;

  @override
  Widget build(BuildContext context) {
    final onTimeZoneChangedValue = onTimeZoneChanged;
    final applicationTimeZoneValue = applicationTimeZone;
    final l10n = context.l10n;
    return _SettingsSection(
      icon: Icons.language_rounded,
      iconColor: Colors.cyan,
      title: l10n.settingsLanguage,
      showHeader: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _LanguageSettingRow(
            language: language,
            onLanguage: onLanguage,
          ),
          if (applicationTimeZoneValue != null &&
              onTimeZoneChangedValue != null) ...[
            const SizedBox(height: 22),
            _SettingDivider(),
            const SizedBox(height: 22),
            _ApplicationTimeZoneSettingRow(
              value: applicationTimeZoneValue,
              saving: timeZoneSaving,
              onChanged: onTimeZoneChangedValue,
            ),
          ],
        ],
      ),
    );
  }
}

const _settingsSelectWidth = 280.0;

class _SettingsSelectRow extends StatelessWidget {
  const _SettingsSelectRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.description,
    required this.dropdown,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String description;
  final Widget dropdown;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 620;
        final copy = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: iconColor, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              description,
              style: TextStyle(color: context.mutedText, fontSize: 13),
            ),
          ],
        );
        if (compact) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              copy,
              const SizedBox(height: 14),
              dropdown,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: copy),
            const SizedBox(width: 20),
            SizedBox(width: _settingsSelectWidth, child: dropdown),
          ],
        );
      },
    );
  }
}

class _LanguageSettingRow extends StatelessWidget {
  const _LanguageSettingRow({
    required this.language,
    required this.onLanguage,
  });

  final String language;
  final ValueChanged<String> onLanguage;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _SettingsSelectRow(
      icon: Icons.translate_rounded,
      iconColor: Colors.cyan,
      title: l10n.settingsLanguage,
      description: l10n.settingsLanguageDescription,
      dropdown: _LanguageDropdown(
        value: language,
        onChanged: onLanguage,
      ),
    );
  }
}

class _ApplicationTimeZoneSettingRow extends StatelessWidget {
  const _ApplicationTimeZoneSettingRow({
    required this.value,
    required this.saving,
    required this.onChanged,
  });

  final String value;
  final bool saving;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final options = applicationTimeZoneOptions;
    final selected =
        options.contains(value) ? value : defaultApplicationTimeZone;
    final dropdown = DropdownButtonFormField<String>(
      initialValue: selected,
      isExpanded: true,
      icon: const Icon(Icons.keyboard_arrow_down_rounded),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.public_rounded, size: 19),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: context.faintBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: context.faintBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.primary600, width: 1.5),
        ),
      ),
      items: options
          .map((zone) => DropdownMenuItem(value: zone, child: Text(zone)))
          .toList(),
      onChanged: saving
          ? null
          : (next) {
              if (next != null) onChanged(next);
            },
    );
    return _SettingsSelectRow(
      icon: Icons.public_rounded,
      iconColor: Colors.indigo,
      title: l10n.settingsTimeZone,
      description: l10n.settingsTimeZoneDescription,
      dropdown: dropdown,
    );
  }
}

class _DesktopSection extends StatelessWidget {
  const _DesktopSection({
    required this.closeBehavior,
    required this.onCloseBehavior,
  });

  final String closeBehavior;
  final ValueChanged<String> onCloseBehavior;

  @override
  Widget build(BuildContext context) {
    final selected = ['exit', 'minimize', 'tray'].contains(closeBehavior)
        ? closeBehavior
        : 'exit';
    final options = [
      _ThemeOption(
        id: 'exit',
        icon: Icons.power_settings_new_rounded,
        label: context.localeText('退出程序', 'Exit app'),
      ),
      _ThemeOption(
        id: 'minimize',
        icon: Icons.minimize_rounded,
        label: context.localeText('最小化到任务栏', 'Minimize to taskbar'),
      ),
      _ThemeOption(
        id: 'tray',
        icon: Icons.dock_rounded,
        label: context.localeText('最小化到托盘', 'Minimize to tray'),
      ),
    ];

    return _SettingsSection(
      icon: Icons.desktop_windows_rounded,
      iconColor: Colors.blueGrey,
      title: context.localeText('桌面窗口', 'Desktop window'),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 560;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.localeText(
                  '关闭主窗口时的行为',
                  'Action when closing the main window',
                ),
                style: TextStyle(
                  color: context.mutedText,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  for (var i = 0; i < options.length; i++) ...[
                    Expanded(
                      child: _ThemeChoiceCard(
                        option: options[i],
                        selected: selected == options[i].id,
                        onTap: () => onCloseBehavior(options[i].id),
                        compact: compact,
                      ),
                    ),
                    if (i != options.length - 1)
                      SizedBox(width: compact ? 8 : 12),
                  ],
                ],
              ),
              if (selected == 'tray') ...[
                const SizedBox(height: 12),
                Text(
                  context.localeText(
                    '隐藏到通知区域后仍可后台播放，双击托盘图标即可恢复窗口。',
                    'Playback continues in the notification area. Double-click the tray icon to restore.',
                  ),
                  style: TextStyle(
                    color: context.tertiaryText,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _HomeLayoutSection extends StatelessWidget {
  const _HomeLayoutSection({
    required this.value,
    required this.onChanged,
  });

  final HomeLayoutSettings value;
  final ValueChanged<HomeLayoutSettings> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final items = [
      _HomeLayoutItem(
        title: l10n.settingsHomeHero,
        description: l10n.settingsHomeHeroDescription,
        checked: value.showHero,
        onTap: () => onChanged(value.copyWith(showHero: !value.showHero)),
      ),
      _HomeLayoutItem(
        title: l10n.settingsHomeStats,
        description: l10n.settingsHomeStatsDescription,
        checked: value.showStats,
        onTap: () => onChanged(value.copyWith(showStats: !value.showStats)),
      ),
      _HomeLayoutItem(
        title: l10n.settingsHomeRecommended,
        description: l10n.settingsHomeRecommendedDescription,
        checked: value.showRecommended,
        onTap: () => onChanged(
          value.copyWith(showRecommended: !value.showRecommended),
        ),
      ),
      _HomeLayoutItem(
        title: l10n.settingsHomeRecent,
        description: l10n.settingsHomeRecentDescription,
        checked: value.showRecent,
        onTap: () => onChanged(value.copyWith(showRecent: !value.showRecent)),
      ),
      _HomeLayoutItem(
        title: l10n.settingsHomeRecentlyAdded,
        description: l10n.settingsHomeRecentlyAddedDescription,
        checked: value.showRecentlyAdded,
        onTap: () => onChanged(
          value.copyWith(showRecentlyAdded: !value.showRecentlyAdded),
        ),
      ),
      _HomeLayoutItem(
        title: l10n.settingsHomeCollections,
        description: l10n.settingsHomeCollectionsDescription,
        checked: value.showCollections,
        onTap: () => onChanged(
          value.copyWith(showCollections: !value.showCollections),
        ),
      ),
    ];

    return _SettingsSection(
      icon: Icons.home_rounded,
      iconColor: const Color(0xff10b981),
      title: l10n.settingsHomeLayout,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth < 720 ? 1 : 2;
          const spacing = 12.0;
          final width =
              (constraints.maxWidth - spacing * (columns - 1)) / columns;
          return Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: [
              for (final item in items)
                SizedBox(
                  width: width,
                  child: item,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _HomeLayoutItem extends StatelessWidget {
  const _HomeLayoutItem({
    required this.title,
    required this.description,
    required this.checked,
    required this.onTap,
  });

  final String title;
  final String description;
  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = checked
        ? (context.isDark
            ? AppColors.primary700.withValues(alpha: 0.16)
            : AppColors.primary50.withValues(alpha: 0.8))
        : (context.isDark
            ? AppColors.slate800.withValues(alpha: 0.5)
            : AppColors.slate50);
    final border = checked
        ? (context.isDark
            ? AppColors.primary700.withValues(alpha: 0.55)
            : AppColors.primary200)
        : context.faintBorder;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.mutedText,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              _CustomSwitch(value: checked, onChanged: (_) => onTap()),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaybackSection extends StatelessWidget {
  const _PlaybackSection({
    required this.playbackSpeed,
    required this.bookshelfProgressEnabled,
    required this.autoPreload,
    required this.autoCache,
    required this.ignoreAudioFocus,
    required this.showAudioFocusSetting,
    required this.onSpeed,
    required this.onSpeedEnd,
    required this.onBookshelfProgress,
    required this.onAutoPreload,
    required this.onAutoCache,
    required this.onIgnoreAudioFocus,
  });

  final double playbackSpeed;
  final bool bookshelfProgressEnabled;
  final bool autoPreload;
  final bool autoCache;
  final bool ignoreAudioFocus;
  final bool showAudioFocusSetting;
  final ValueChanged<double> onSpeed;
  final ValueChanged<double> onSpeedEnd;
  final ValueChanged<bool> onBookshelfProgress;
  final ValueChanged<bool> onAutoPreload;
  final ValueChanged<bool> onAutoCache;
  final ValueChanged<bool> onIgnoreAudioFocus;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _SettingsSection(
      icon: Icons.fast_forward_rounded,
      iconColor: Colors.orange,
      title: l10n.settingsPlayback,
      child: Column(
        children: [
          _ToggleSettingRow(
            title: context.localeText(
                '书架显示阅读进度', 'Show reading progress on covers'),
            subtitle: context.localeText('显示已读、未读或阅读百分比',
                'Show read status or completion percentage on book covers'),
            value: bookshelfProgressEnabled,
            onChanged: onBookshelfProgress,
          ),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 720;
              final speedPicker = _SpeedPicker(
                speed: playbackSpeed,
                onSpeed: onSpeed,
                onSpeedEnd: onSpeedEnd,
              );
              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SettingCopy(
                      title: l10n.settingsPlaybackSpeed,
                      subtitle: l10n.settingsPlaybackSpeedDescription,
                    ),
                    const SizedBox(height: 14),
                    SizedBox(width: double.infinity, child: speedPicker),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(
                    child: _SettingCopy(
                      title: l10n.settingsPlaybackSpeed,
                      subtitle: l10n.settingsPlaybackSpeedDescription,
                    ),
                  ),
                  SizedBox(width: 280, child: speedPicker),
                ],
              );
            },
          ),
          const SizedBox(height: 22),
          _SettingDivider(),
          _ToggleSettingRow(
            title: l10n.settingsAutoPreload,
            subtitle: l10n.settingsAutoPreloadDescription,
            value: autoPreload,
            onChanged: onAutoPreload,
          ),
          _SettingDivider(),
          _ToggleSettingRow(
            title: l10n.settingsAutoCache,
            subtitle: l10n.settingsAutoCacheDescription,
            value: autoCache,
            onChanged: onAutoCache,
          ),
          if (showAudioFocusSetting) ...[
            _SettingDivider(),
            _ToggleSettingRow(
              title: l10n.settingsAudioFocus,
              subtitle: l10n.settingsAudioFocusDescription,
              value: ignoreAudioFocus,
              onChanged: onIgnoreAudioFocus,
            ),
          ],
        ],
      ),
    );
  }
}

class _WidgetSection extends StatelessWidget {
  const _WidgetSection({
    required this.controller,
    required this.embedType,
    required this.iframeCode,
    required this.fixedBottomCode,
    required this.floatingCode,
    required this.onEmbedType,
    required this.onSaveCss,
    required this.onCopy,
  });

  final TextEditingController controller;
  final String embedType;
  final String iframeCode;
  final String fixedBottomCode;
  final String floatingCode;
  final ValueChanged<String> onEmbedType;
  final VoidCallback onSaveCss;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _SettingsSection(
      icon: Icons.code_rounded,
      iconColor: Colors.purple,
      title: l10n.settingsWidget,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.settingsCustomCss,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                l10n.settingsWidgetOnly,
                style: TextStyle(
                  color: context.tertiaryText,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: controller,
            minLines: 4,
            maxLines: 6,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            decoration: const InputDecoration(
              hintText: '.widget-mode { background: transparent !important; }',
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: onSaveCss,
              icon: const Icon(Icons.save_rounded, size: 18),
              label: Text(l10n.settingsSaveCss),
            ),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: context.isDark ? AppColors.slate800 : AppColors.slate50,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: context.faintBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxWidth < 640;
                    final title = Text(
                      l10n.settingsEmbedCode,
                      style: TextStyle(
                        color: context.tertiaryText,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    );
                    final toggle = _EmbedTypeToggle(
                      value: embedType,
                      onChanged: onEmbedType,
                    );
                    if (compact) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          title,
                          const SizedBox(height: 10),
                          toggle,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: title),
                        toggle,
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                _CodeBlock(code: iframeCode, onCopy: () => onCopy(iframeCode)),
                const SizedBox(height: 12),
                _WidgetSecurityHint(embedType: embedType),
                const SizedBox(height: 18),
                _SettingDivider(),
                Text(
                  l10n.settingsLayoutCode,
                  style: TextStyle(
                    color: context.tertiaryText,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxWidth < 780;
                    final blocks = [
                      _LayoutCodePanel(
                        title: l10n.settingsFixedBottom,
                        code: fixedBottomCode,
                        onCopy: () => onCopy(fixedBottomCode),
                      ),
                      _LayoutCodePanel(
                        title: l10n.settingsFloatingRight,
                        code: floatingCode,
                        onCopy: () => onCopy(floatingCode),
                      ),
                    ];
                    if (compact) {
                      return Column(
                        children: [
                          blocks.first,
                          const SizedBox(height: 12),
                          blocks.last,
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: blocks.first),
                        const SizedBox(width: 12),
                        Expanded(child: blocks.last),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

const _aiSuccessColor = Color(0xff10b981);
const _aiDangerColor = Color(0xffef4444);

class _AiSubtitleSection extends StatefulWidget {
  const _AiSubtitleSection({
    required this.captionState,
    required this.onMessage,
  });

  final CaptionState captionState;
  final ValueChanged<String> onMessage;

  @override
  State<_AiSubtitleSection> createState() => _AiSubtitleSectionState();
}

class _AiSubtitleSectionState extends State<_AiSubtitleSection> {
  late final TextEditingController _mirrorController;
  bool _showCustomMirror = false;

  @override
  void initState() {
    super.initState();
    final initialMirror = widget.captionState.modelDownloadMirror;
    _mirrorController = TextEditingController(text: initialMirror);
    _showCustomMirror = initialMirror.isNotEmpty;
  }

  @override
  void dispose() {
    _mirrorController.dispose();
    super.dispose();
  }

  String _formatMb(int bytes) {
    final mb = bytes / 1000000.0;
    return '${mb.toStringAsFixed(mb >= 100 ? 1 : 2)} MB';
  }

  String _languageLabel(
    BuildContext context,
    CaptionRecognitionLanguage lang,
  ) {
    return switch (lang) {
      CaptionRecognitionLanguage.auto => context.localeText('自动', 'Auto'),
      CaptionRecognitionLanguage.zh => '中文',
      CaptionRecognitionLanguage.en => 'English',
      CaptionRecognitionLanguage.ja => '日本語',
      CaptionRecognitionLanguage.ko => '한국어',
      CaptionRecognitionLanguage.yue => context.localeText('粤语', 'Cantonese'),
    };
  }

  Future<void> _importLocalModels() async {
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    try {
      final picked = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: isMobile ? FileType.any : FileType.custom,
        allowedExtensions: isMobile
            ? null
            : const ['xz', 'bz2', 'txz', 'tbz2', 'tar', 'zip', 'onnx', 'txt'],
        dialogTitle: context.localeText(
          '选择本地模型包或模型文件',
          'Select Model Pack or Files',
        ),
      );
      if (!mounted || picked == null) return;
      final paths = picked.files
          .map((file) => file.path)
          .whereType<String>()
          .where((p) => p.isNotEmpty)
          .toList(growable: false);
      if (paths.isEmpty) {
        widget.onMessage(
          context.localeText('无法读取所选文件', 'Unable to read selected files'),
        );
        return;
      }

      final result = await widget.captionState.importLocalModelFiles(paths);
      if (!mounted) return;
      if (result.isComplete) {
        widget.onMessage(
          context.localeText('模型导入完成', 'Models imported'),
        );
      } else if (result.importedFiles.isNotEmpty) {
        widget.onMessage(
          context.localeText(
            '已导入 ${result.importedFiles.length} 个文件，仍缺少 ${result.missingFiles.length} 个',
            'Imported ${result.importedFiles.length} file(s); ${result.missingFiles.length} missing',
          ),
        );
      } else {
        widget.onMessage(
          context.localeText(
            '未识别到有效模型文件',
            'No valid model files found',
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      widget.onMessage(
        context.localeText('导入失败：$error', 'Import failed: $error'),
      );
    }
  }

  Future<void> _confirmDeleteModels() async {
    final pack = widget.captionState.selectedPack;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.localeText('删除模型？', 'Delete models?')),
        content: Text(
          context.localeText(
            '将删除当前已安装的“${pack.displayNameZh}”模型文件（约 ${_formatMb(pack.totalInstalledBytes)}），之后可随时重新下载或导入。',
            'Removes the installed "${pack.displayNameEn}" model files (~${_formatMb(pack.totalInstalledBytes)}). You can download or import them again anytime.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(backgroundColor: _aiDangerColor),
            child: Text(context.localeText('删除', 'Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await widget.captionState.deleteModelPack();
    if (!mounted) return;
    widget.onMessage(
      context.localeText('已删除模型', 'Models removed'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.captionState;
    final isEn = context.isEnglishLocale;

    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final pack = state.selectedPack;
        final installed = state.isModelInstalled;
        final busy = state.isModelBusy;
        final hasBundled = state.hasBundledOfflinePack;
        final totalRequired = pack.requiredInstalledFiles.length;
        final installedCount = totalRequired - state.missingFiles.length;
        final isPartial = !installed && installedCount > 0;

        final sizeLabel = _formatMb(
          state.installedBytes > 0
              ? state.installedBytes
              : pack.totalInstalledBytes,
        );
        final statusText = installed
            ? context.localeText('已安装 · $sizeLabel', 'Installed · $sizeLabel')
            : isPartial
                ? context.localeText(
                    '已导入 $installedCount/$totalRequired 个文件',
                    'Imported $installedCount/$totalRequired files',
                  )
                : hasBundled
                    ? context.localeText(
                        '已内置离线模型 · 约 $sizeLabel',
                        'Offline models bundled · ~$sizeLabel',
                      )
                    : context.localeText(
                        '未安装 · 约 $sizeLabel',
                        'Not installed · ~$sizeLabel',
                      );

        return _SettingsSection(
          icon: Icons.subtitles_rounded,
          iconColor: Colors.deepPurple,
          title: context.localeText('AI 识别', 'AI Subtitles'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ToggleSettingRow(
                title: context.localeText('本地字幕', 'On-device subtitles'),
                subtitle: context.localeText(
                  '播放时在本地生成同步字幕，不上传音频',
                  'Generates synchronized subtitles locally on device',
                ),
                value: state.enabled,
                onChanged: (next) async {
                  if (next && !installed) {
                    if (hasBundled) {
                      widget.onMessage(
                        context.localeText(
                          '正在解压内置模型，完成后将自动开启',
                          'Extracting bundled models…',
                        ),
                      );
                      await state.installFromBundledPack(autoEnable: true);
                      return;
                    }
                    widget.onMessage(
                      context.localeText(
                        '请先下载或导入识别模型',
                        'Download or import a speech model first',
                      ),
                    );
                    return;
                  }
                  await state.setEnabled(next);
                },
              ),
              _SettingDivider(),
              _ToggleSettingRow(
                title: context.localeText('智能分段', 'Smart paragraphs'),
                subtitle: context.localeText(
                  '根据停顿与说话人变化自动分段',
                  'Splits paragraphs by pauses and speaker turns',
                ),
                value: state.speakerTurnsEnabled,
                onChanged: state.setSpeakerTurnsEnabled,
              ),
              _SettingDivider(),
              const SizedBox(height: 18),
              Text(
                context.localeText('识别模型', 'Speech model'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 520;
                  final cards = [
                    for (final item in CaptionModelPackSpec.allPacks)
                      _ModelPackChoiceCard(
                        icon: item.packId == CaptionModelPackId.senseVoiceMulti
                            ? Icons.translate_rounded
                            : Icons.record_voice_over_rounded,
                        title: isEn ? item.displayNameEn : item.displayNameZh,
                        subtitle: isEn ? item.subtitleEn : item.subtitleZh,
                        installed: state.isPackInstalled(item.packId),
                        selected: state.selectedPackId == item.packId,
                        enabled: !busy,
                        onTap: () => state.setSelectedPack(item.packId),
                      ),
                  ];
                  if (compact) {
                    return Column(
                      children: [
                        cards.first,
                        const SizedBox(height: 10),
                        cards.last,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: cards.first),
                      const SizedBox(width: 12),
                      Expanded(child: cards.last),
                    ],
                  );
                },
              ),
              if (pack.supportsLanguageSelection) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    Text(
                      context.localeText('识别语言', 'Language'),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: context.mutedText,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final lang in CaptionRecognitionLanguage.values)
                            _CompactChoiceChip(
                              label: _languageLabel(context, lang),
                              selected: state.recognitionLanguage == lang,
                              onTap: () => state.setRecognitionLanguage(lang),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color:
                      context.isDark ? AppColors.slate800 : AppColors.slate50,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: context.faintBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          installed
                              ? Icons.check_circle_rounded
                              : Icons.inventory_2_outlined,
                          size: 16,
                          color:
                              installed ? _aiSuccessColor : context.mutedText,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            statusText,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: installed ? null : context.mutedText,
                            ),
                          ),
                        ),
                        if (!busy)
                          TextButton(
                            onPressed: () => setState(
                              () => _showCustomMirror = !_showCustomMirror,
                            ),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              context.localeText('下载镜像', 'Mirror'),
                              style: TextStyle(
                                fontSize: 12,
                                color: context.mutedText,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (busy) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              state.currentArtifactName(isEnglish: isEn) ??
                                  context.localeText(
                                    '正在准备模型…',
                                    'Preparing models…',
                                  ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: context.mutedText,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${(state.downloadProgress * 100).round()}%',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          minHeight: 6,
                          value: state.downloadProgress > 0
                              ? state.downloadProgress
                              : null,
                          backgroundColor: context.faintBorder,
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            AppColors.primary600,
                          ),
                        ),
                      ),
                      if (state.modelStatus ==
                          CaptionModelStatus.downloading) ...[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: state.cancelModelDownload,
                            child: Text(context.l10n.commonCancel),
                          ),
                        ),
                      ],
                    ],
                    if (state.modelError != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        state.modelError!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: _aiDangerColor,
                          height: 1.4,
                        ),
                      ),
                    ],
                    if (!busy) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          if (!installed && hasBundled)
                            FilledButton.icon(
                              onPressed: () => state.installFromBundledPack(),
                              icon: const Icon(
                                Icons.unarchive_rounded,
                                size: 17,
                              ),
                              label: Text(
                                context.localeText('解压内置模型', 'Extract Models'),
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.primary600,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          if (!installed)
                            hasBundled
                                ? OutlinedButton.icon(
                                    onPressed: () => state.downloadModelPack(),
                                    icon: const Icon(
                                      Icons.download_rounded,
                                      size: 17,
                                    ),
                                    label: Text(
                                      context.localeText(
                                        '下载模型',
                                        'Download',
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                  )
                                : FilledButton.icon(
                                    onPressed: () => state.downloadModelPack(),
                                    icon: const Icon(
                                      Icons.download_rounded,
                                      size: 17,
                                    ),
                                    label: Text(
                                      isPartial
                                          ? context.localeText(
                                              '补齐模型',
                                              'Download Missing',
                                            )
                                          : context.localeText(
                                              '下载模型',
                                              'Download Models',
                                            ),
                                    ),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: AppColors.primary600,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                  ),
                          OutlinedButton.icon(
                            onPressed: _importLocalModels,
                            icon: const Icon(
                              Icons.upload_file_rounded,
                              size: 17,
                            ),
                            label: Text(
                              context.localeText('导入本地模型', 'Import Local'),
                            ),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                          if (installed || isPartial)
                            OutlinedButton.icon(
                              onPressed: _confirmDeleteModels,
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 17,
                              ),
                              label: Text(
                                context.localeText('删除模型', 'Delete'),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: _aiDangerColor,
                                side: BorderSide(
                                  color: _aiDangerColor.withValues(alpha: 0.4),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (_showCustomMirror && !busy) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _mirrorController,
                              style: const TextStyle(fontSize: 13),
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: context.localeText(
                                  '可选：自定义镜像地址前缀',
                                  'Optional custom mirror prefix',
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton(
                            onPressed: () async {
                              await state.setModelDownloadMirror(
                                _mirrorController.text,
                              );
                              if (!context.mounted) return;
                              widget.onMessage(
                                context.localeText('已保存', 'Saved'),
                              );
                            },
                            child: Text(context.l10n.commonSave),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ModelPackChoiceCard extends StatelessWidget {
  const _ModelPackChoiceCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.installed,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool installed;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? (context.isDark
              ? AppColors.primary700.withValues(alpha: 0.16)
              : AppColors.primary50)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? AppColors.primary600 : context.faintBorder,
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? AppColors.primary600 : context.mutedText,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: selected ? AppColors.primary600 : null,
                            ),
                          ),
                        ),
                        if (installed) ...[
                          const SizedBox(width: 6),
                          const Icon(
                            Icons.check_circle_rounded,
                            size: 14,
                            color: _aiSuccessColor,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: context.mutedText,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactChoiceChip extends StatelessWidget {
  const _CompactChoiceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? (context.isDark
              ? AppColors.primary700.withValues(alpha: 0.22)
              : AppColors.primary50)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? AppColors.primary600 : context.faintBorder,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? AppColors.primary600 : context.mutedText,
            ),
          ),
        ),
      ),
    );
  }
}
