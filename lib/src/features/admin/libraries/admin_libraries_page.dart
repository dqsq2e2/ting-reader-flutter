part of '../admin_pages.dart';

class AdminLibrariesPage extends StatefulWidget {
  const AdminLibrariesPage({super.key});

  @override
  State<AdminLibrariesPage> createState() => _AdminLibrariesPageState();
}

class _AdminLibrariesPageState extends State<AdminLibrariesPage> {
  bool _loading = true;
  bool _loaded = false;
  List<Library> _items = [];
  String? _scanningId;
  String? _authorizingId;
  FnosStorageEnvironment _storageEnv = FnosStorageEnvironment.unsupported;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      _load();
      _loadStorageEnvironment();
    }
  }

  Future<void> _loadStorageEnvironment() async {
    final env = await fetchFnosStorageEnvironment(AppScope.appOf(context));
    if (!mounted) return;
    setState(() => _storageEnv = env);
  }

  Future<void> _reauthorizeLibrary(Library library) async {
    final appName = _storageEnv.fnosAppName;
    final targetPath = library.url?.trim() ?? '';
    if (!_storageEnv.canAuthorize ||
        appName == null ||
        targetPath.isEmpty ||
        _authorizingId != null) {
      return;
    }
    setState(() => _authorizingId = library.id);
    try {
      final result = await showFnosFolderAuthDialog(
        context: context,
        appName: appName,
        authorizePath: targetPath,
      );
      if (!mounted || result == null) return;
      if (result.isSuccess) {
        _showSnack(context.localeText(
          '目录权限已重新授予，正在自动增量扫描新增文件',
          'Folder access re-granted; starting incremental scan',
        ));
        unawaited(_scan(library.id, mode: 'incremental'));
      } else if (result.status == FnosFolderAuthStatus.error) {
        _showSnack(context.localeText(
          '目录授权未完成，请确认以管理员身份登录飞牛网关',
          'Folder authorization did not complete. Ensure you are signed into fnOS gateway as an admin.',
        ));
      }
    } finally {
      if (mounted) setState(() => _authorizingId = null);
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await AppScope.appOf(context).api.get('/api/libraries');
      if (!mounted) return;
      final data = res.data;
      final list =
          data is Map ? asMapList(asMap(data)['libraries']) : asMapList(data);
      setState(() => _items = list.map(Library.fromJson).toList());
    } catch (error) {
      if (mounted) {
        _showSnack(ApiError.messageFor(error,
            fallback:
                context.localeText('获取存储库失败', 'Failed to load libraries')));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _scan(String id, {String mode = 'incremental'}) async {
    setState(() => _scanningId = id);
    try {
      await AppScope.appOf(context).api.post(
        '/api/libraries/$id/scan',
        data: {'mode': mode},
      );
      if (!mounted) return;
      _showSnack(mode == 'full'
          ? context.localeText('全量同步任务已启动', 'Full sync started')
          : context.localeText('增量同步任务已启动', 'Incremental sync started'));
    } catch (error) {
      if (!mounted) return;
      _showSnack(ApiError.messageFor(error,
          fallback: context.localeText('同步启动失败', 'Failed to start sync')));
    } finally {
      if (mounted) setState(() => _scanningId = null);
    }
  }

  Future<void> _delete(Library library) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => _DeleteLibraryDialog(libraryName: library.name),
    );
    if (ok != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await AppScope.appOf(context).api.delete('/api/libraries/${library.id}');
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
          content: Text(context.localeText('存储库已删除', 'Library deleted'))));
      await _load();
    } catch (error) {
      if (!mounted) return;
      _showSnack(ApiError.messageFor(error,
          fallback: context.localeText('删除失败', 'Delete failed')));
    }
  }

  Future<void> _openEditor([Library? library]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => library != null && library.isSource
          ? _SourceLibraryBooksDialog(library: library)
          : _LibraryEditorDialog(library: library),
    );
    if (mounted && (saved == true || library?.isSource == true)) await _load();
  }

  void _showSnack(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return PageListView(
      children: [
        _AdminLibrariesHeader(
          onAdd: () => _openEditor(),
        ),
        const SizedBox(height: 32),
        if (_loading)
          const TingCard(
            child: SizedBox(height: 120, child: Center(child: LoadingView())),
          )
        else if (_items.isEmpty)
          const _LibrariesEmptyState()
        else
          Column(
            children: [
              for (var i = 0; i < _items.length; i++) ...[
                _LibraryCard(
                  library: _items[i],
                  scanning: _scanningId == _items[i].id,
                  authorizing: _authorizingId == _items[i].id,
                  canReauthorize: _storageEnv.canAuthorize &&
                      _items[i].libraryType == 'local' &&
                      (_items[i].url?.trim().isNotEmpty ?? false),
                  onReauthorize: () => _reauthorizeLibrary(_items[i]),
                  onScanMode: (mode) => _scan(_items[i].id, mode: mode),
                  onEdit: () => _openEditor(_items[i]),
                  onDelete: () => _delete(_items[i]),
                ),
                if (i != _items.length - 1) const SizedBox(height: 24),
              ],
            ],
          ),
      ],
    );
  }
}

class _AdminLibrariesHeader extends StatelessWidget {
  const _AdminLibrariesHeader({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final addButton = PrimaryButton(
      label: context.localeText('添加库', 'Add Library'),
      icon: Icons.add_rounded,
      onPressed: onAdd,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final header = HeaderText(
          icon: Icons.storage_rounded,
          title: context.localeText('存储库管理', 'Library Management'),
          subtitle: context.localeText('配置您的 WebDAV、本地存储或 RSS 订阅并同步资源',
              'Configure WebDAV, local storage, or RSS feeds and sync resources'),
        );

        if (constraints.maxWidth < 720) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: Alignment.centerLeft, child: header),
              const SizedBox(height: 18),
              addButton,
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: header),
            const SizedBox(width: 16),
            addButton,
          ],
        );
      },
    );
  }
}

class _LibrariesEmptyState extends StatelessWidget {
  const _LibrariesEmptyState();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 80),
      decoration: BoxDecoration(
        color: context.isDark
            ? AppColors.slate900.withValues(alpha: 0.5)
            : AppColors.slate50,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: context.faintBorder,
          width: 2,
        ),
      ),
      child: Column(
        children: [
          const Icon(Icons.storage_rounded,
              size: 48, color: AppColors.slate300),
          const SizedBox(height: 16),
          Text(
            context.localeText('暂无存储库，点击右上角添加',
                'No libraries yet. Add one from the top right.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: context.mutedText),
          ),
        ],
      ),
    );
  }
}

class _LibraryCard extends StatelessWidget {
  const _LibraryCard({
    required this.library,
    required this.scanning,
    required this.authorizing,
    required this.canReauthorize,
    required this.onReauthorize,
    required this.onScanMode,
    required this.onEdit,
    required this.onDelete,
  });

  final Library library;
  final bool scanning;
  final bool authorizing;
  final bool canReauthorize;
  final VoidCallback onReauthorize;
  final ValueChanged<String> onScanMode;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: context.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: context.isDark ? AppColors.slate800 : AppColors.slate100,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: context.isDark ? 0.12 : 0.05),
            blurRadius: 2,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 760;
          final content = Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: context.isDark
                      ? AppColors.primary700.withValues(alpha: 0.18)
                      : AppColors.primary50,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: Icon(
                  library.isSource
                      ? Icons.menu_book_rounded
                      : library.libraryType == 'rss'
                          ? Icons.rss_feed_rounded
                          : Icons.storage_rounded,
                  size: 28,
                  color: AppColors.primary600,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          localizedLibraryName(context, library),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        _LibraryTypeChip(type: library.libraryType),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 16,
                      runSpacing: 6,
                      children: [
                        if (!library.isSource && library.libraryType != 'local')
                          _LibraryInfoLine(
                            icon: Icons.public_rounded,
                            text: library.url ?? '',
                          ),
                        if (!library.isSource && library.libraryType != 'rss')
                          _LibraryInfoLine(
                            icon: Icons.folder_rounded,
                            text: library.libraryType == 'local'
                                ? (library.url != null &&
                                        library.url?.isNotEmpty == true
                                    ? (library.url ?? '')
                                    : library.rootPath)
                                : library.rootPath,
                          ),
                        if (library.isSource)
                          Text(
                              context.localeText('管理从此书源加入的书籍',
                                  'Manage books added from this source'),
                              style: TextStyle(color: context.mutedText)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );

          final actions = Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: compact ? WrapAlignment.start : WrapAlignment.end,
            children: [
              if (library.isSource)
                OutlinedButton.icon(
                  onPressed: scanning ? null : () => onScanMode('incremental'),
                  icon: scanning
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync_rounded, size: 18),
                  label: Text(context.localeText('同步', 'Sync')),
                )
              else
                _LibrarySyncButton(scanning: scanning, onSelected: onScanMode),
              if (canReauthorize)
                _SoftIconButton(
                  icon: authorizing
                      ? Icons.hourglass_top_rounded
                      : Icons.verified_user_outlined,
                  tooltip:
                      context.localeText('重新授权目录权限', 'Re-authorize folder'),
                  onPressed: authorizing ? null : onReauthorize,
                ),
              _SoftIconButton(
                icon: Icons.edit_rounded,
                tooltip: context.localeText('编辑存储库', 'Edit library'),
                onPressed: onEdit,
              ),
              _SoftIconButton(
                icon: Icons.delete_outline_rounded,
                tooltip: context.localeText('删除存储库', 'Delete library'),
                danger: true,
                onPressed: onDelete,
              ),
            ],
          );

          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                content,
                const SizedBox(height: 20),
                actions,
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: content),
              const SizedBox(width: 24),
              actions,
            ],
          );
        },
      ),
    );
  }
}

class _LibraryTypeChip extends StatelessWidget {
  const _LibraryTypeChip({required this.type});

  final String type;

  @override
  Widget build(BuildContext context) {
    final local = type == 'local';
    final rss = type == 'rss';
    final bg = local
        ? const Color(0xfffffbeb)
        : rss
            ? const Color(0xffecfdf5)
            : (context.isDark
                ? AppColors.primary700.withValues(alpha: 0.22)
                : AppColors.primary100);
    final fg = local
        ? const Color(0xffd97706)
        : rss
            ? const Color(0xff059669)
            : AppColors.primary600;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: context.isDark && local
            ? const Color(0xff78350f).withValues(alpha: 0.22)
            : context.isDark && rss
                ? const Color(0xff064e3b).withValues(alpha: 0.24)
                : bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        type == 'source'
            ? context.localeText('在线书源', 'Online source')
            : local
                ? context.localeText('本地存储', 'Local')
                : rss
                    ? context.localeText('RSS订阅', 'RSS')
                    : 'WebDAV',
        style: TextStyle(
          fontSize: 11,
          height: 1.2,
          color: fg,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _LibraryInfoLine extends StatelessWidget {
  const _LibraryInfoLine({
    required this.icon,
    required this.text,
  });

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: context.mutedText),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text.isEmpty ? '-' : text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: context.mutedText),
            ),
          ),
        ],
      ),
    );
  }
}

class _LibrarySyncButton extends StatefulWidget {
  const _LibrarySyncButton({
    required this.scanning,
    required this.onSelected,
  });

  final bool scanning;
  final ValueChanged<String> onSelected;

  @override
  State<_LibrarySyncButton> createState() => _LibrarySyncButtonState();
}

class _LibrarySyncButtonState extends State<_LibrarySyncButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final activeHover = _hovered && !widget.scanning;
    final background = activeHover
        ? (context.isDark
            ? AppColors.primary700.withValues(alpha: 0.2)
            : AppColors.primary50)
        : (context.isDark ? AppColors.slate800 : AppColors.slate100);
    final foreground = activeHover
        ? AppColors.primary600
        : (context.isDark ? AppColors.slate400 : AppColors.slate600);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: PopupMenuButton<String>(
        enabled: !widget.scanning,
        tooltip: context.localeText('同步', 'Sync'),
        onSelected: widget.onSelected,
        offset: const Offset(0, 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        itemBuilder: (context) => [
          PopupMenuItem(
            value: 'incremental',
            child: _SyncModeMenuItem(
              icon: Icons.sync_rounded,
              label: context.localeText('增量同步', 'Incremental Sync'),
              description: context.localeText(
                  '只同步新增和变化的资源', 'Sync only new and changed resources'),
            ),
          ),
          PopupMenuItem(
            value: 'full',
            child: _SyncModeMenuItem(
              icon: Icons.restart_alt_rounded,
              label: context.localeText('全量同步', 'Full Sync'),
              description: context.localeText(
                  '重新扫描并校准整个存储库', 'Rescan and reconcile the whole library'),
            ),
          ),
        ],
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.scanning)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(Icons.sync_rounded, size: 18, color: foreground),
              const SizedBox(width: 8),
              Text(
                context.localeText('同步', 'Sync'),
                style: TextStyle(
                  color: widget.scanning ? AppColors.slate400 : foreground,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: widget.scanning ? AppColors.slate400 : foreground,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SyncModeMenuItem extends StatelessWidget {
  const _SyncModeMenuItem({
    required this.icon,
    required this.label,
    required this.description,
  });

  final IconData icon;
  final String label;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: AppColors.primary600),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Text(
                description,
                style: TextStyle(fontSize: 12, color: context.mutedText),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SoftIconButton extends StatefulWidget {
  const _SoftIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.danger = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool danger;

  @override
  State<_SoftIconButton> createState() => _SoftIconButtonState();
}

class _SoftIconButtonState extends State<_SoftIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final hoverColor =
        widget.danger ? const Color(0xffef4444) : AppColors.primary600;
    final hoverBackground = widget.danger
        ? (context.isDark
            ? const Color(0xff7f1d1d).withValues(alpha: 0.2)
            : const Color(0xfffff1f2))
        : (context.isDark
            ? AppColors.primary700.withValues(alpha: 0.2)
            : AppColors.primary50);

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) {
          if (enabled) setState(() => _hovered = true);
        },
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: enabled && _hovered ? hoverBackground : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: IconButton(
            onPressed: widget.onPressed,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
            splashRadius: 20,
            color: _hovered ? hoverColor : AppColors.slate400,
            disabledColor: AppColors.slate400.withValues(alpha: 0.45),
            icon: Icon(widget.icon, size: 20),
          ),
        ),
      ),
    );
  }
}

class _DeleteLibraryDialog extends StatelessWidget {
  const _DeleteLibraryDialog({required this.libraryName});

  final String libraryName;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 390),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: const BoxDecoration(
                  color: Color(0xfffff1f2),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.error_outline_rounded,
                  color: Color(0xffef4444),
                  size: 34,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                context.localeText('确认删除？', 'Delete library?'),
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              Text(
                context.localeText(
                    '此操作将永久删除“$libraryName”及其所有关联的书籍、章节和播放进度，且不可恢复。',
                    'This will permanently delete "$libraryName" and all related books, chapters, and playback progress.'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: context.mutedText),
              ),
              const SizedBox(height: 28),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        context.l10n.commonCancel,
                        style: TextStyle(
                          color: context.mutedText,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(context, true),
                      style: ElevatedButton.styleFrom(
                        elevation: 0,
                        backgroundColor: const Color(0xffef4444),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        context.localeText('确认删除', 'Delete'),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const Map<String, dynamic> _defaultLibraryScraperConfig = {
  'extract_audio_cover': true,
  'extract_extra_chapters': true,
  'auto_generate_series': true,
  'metadata_priority': [
    'filename',
    'local_metadata',
    'audio_metadata',
    'scraper'
  ],
  'nfo_writing_enabled': false,
  'metadata_writing_enabled': false,
  'webdav_metadata_writing_enabled': false,
  'disable_watcher': false,
  'cloud_mode': false,
  'scheduled_sync_enabled': false,
  'scheduled_sync_interval': 'daily',
};

const Map<String, dynamic> _defaultLibrarySyncConfig = {
  'scheduled_sync_enabled': false,
  'scheduled_sync_interval': 'daily',
};

Map<String, dynamic>? _parseRssSyncConfig(String text) {
  if (text.isEmpty) return null;
  try {
    final decoded = jsonDecode(text);
    if (decoded is! Map) return null;

    final config = <String, dynamic>{};
    final enabled = decoded['scheduled_sync_enabled'];
    if (enabled is bool) {
      config['scheduled_sync_enabled'] = enabled;
    }
    final interval = decoded['scheduled_sync_interval'];
    if (interval is String &&
        const {'hourly', 'daily', 'weekly', 'monthly'}.contains(interval)) {
      config['scheduled_sync_interval'] = interval;
    }
    return config.isEmpty ? null : config;
  } catch (_) {
    // RSS has no scraper JSON to validate. Ignore stale hidden text.
    return null;
  }
}

String _prettyRssSyncJson(Object? value) {
  if (value is! Map) return '';
  final config = _parseRssSyncConfig(jsonEncode(value));
  if (config == null) return '';
  return const JsonEncoder.withIndent('  ').convert(config);
}

String _prettyLibraryJson(Object? value) {
  return const JsonEncoder.withIndent('  ')
      .convert(value ?? _defaultLibraryScraperConfig);
}
