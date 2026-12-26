import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/api/api_error.dart';
import '../../core/models/models.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/locale.dart';
import '../../shared/app_scope.dart';
import '../../shared/common/common_widgets.dart';

enum _BackupAction { export, restore, cancel }

class _BackupNotice {
  const _BackupNotice({required this.isError, required this.text});

  final bool isError;
  final String text;
}

class LibraryBackupPage extends StatefulWidget {
  const LibraryBackupPage({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  State<LibraryBackupPage> createState() => _LibraryBackupPageState();
}

class _LibraryBackupPageState extends State<LibraryBackupPage> {
  bool _loadingStatus = true;
  bool _pendingRestore = false;
  bool _unsupportedByServer = false;
  _BackupAction? _busyAction;
  double? _transferProgress;
  _BackupNotice? _notice;
  bool _initialized = false;
  CancelToken? _activeTransferCancel;

  bool get _isMobilePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    _loadStatus();
  }

  @override
  void dispose() {
    _activeTransferCancel?.cancel('Page disposed');
    super.dispose();
  }

  Future<void> _loadStatus() async {
    final appState = AppScope.appOf(context);
    if (mounted) {
      setState(() => _loadingStatus = true);
    }
    try {
      final response = await appState.api.get('/api/v1/system/restore');
      final data = asMap(response.data);
      if (!mounted) return;
      setState(() {
        _pendingRestore = data['pending'] == true;
        _unsupportedByServer = false;
      });
    } on DioException catch (error) {
      if (!mounted) return;
      if (error.response?.statusCode == 404) {
        setState(() {
          _unsupportedByServer = true;
          _pendingRestore = false;
        });
      }
    } catch (_) {
      // Keep status check best-effort, matching web behavior.
    } finally {
      if (mounted) {
        setState(() => _loadingStatus = false);
      }
    }
  }

  String _defaultBackupFilename() {
    final now = DateTime.now();
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return 'ting-reader-$y-$m-$d.sqlite';
  }

  Future<void> _exportBackup() async {
    if (_busyAction != null || _unsupportedByServer) return;
    final appState = AppScope.appOf(context);
    final l10n = context.l10n;
    final cancelToken = CancelToken();
    _activeTransferCancel = cancelToken;

    setState(() {
      _busyAction = _BackupAction.export;
      _transferProgress = null;
      _notice = null;
    });

    try {
      final response = await appState.api.downloadBytes(
        '/api/v1/system/backup',
        receiveTimeout: const Duration(minutes: 10),
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          if (!mounted || total <= 0) return;
          setState(() {
            _transferProgress = (received / total).clamp(0.0, 1.0);
          });
        },
      );
      if (!mounted) return;
      final rawData = response.data;
      final bytes = rawData is Uint8List
          ? rawData
          : rawData is List<int>
              ? Uint8List.fromList(rawData)
              : Uint8List(0);
      if (bytes.isEmpty) {
        throw StateError(l10n.mineBackupFailed);
      }

      final fileName = _defaultBackupFilename();
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: l10n.mineBackupExport,
        fileName: fileName,
        bytes: bytes,
        type: _isMobilePlatform ? FileType.any : FileType.custom,
        allowedExtensions: _isMobilePlatform ? null : const ['sqlite', 'db'],
      );
      if (!mounted) return;
      if (!kIsWeb && (savedPath == null || savedPath.trim().isEmpty)) {
        return;
      }
      setState(() {
        _notice = _BackupNotice(
          isError: false,
          text: l10n.mineBackupExportSuccess,
        );
      });
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || !mounted) return;
      setState(() {
        _notice = _BackupNotice(
          isError: true,
          text: ApiError.messageFor(error, fallback: l10n.mineBackupFailed),
        );
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _notice = _BackupNotice(
          isError: true,
          text: ApiError.messageFor(error, fallback: l10n.mineBackupFailed),
        );
      });
    } finally {
      if (identical(_activeTransferCancel, cancelToken)) {
        _activeTransferCancel = null;
      }
      if (mounted) {
        setState(() {
          _busyAction = null;
          _transferProgress = null;
        });
      }
    }
  }

  Future<void> _restoreBackup() async {
    if (_loadingStatus ||
        _busyAction != null ||
        _pendingRestore ||
        _unsupportedByServer) {
      return;
    }

    final picked = await FilePicker.platform.pickFiles(
      type: _isMobilePlatform ? FileType.any : FileType.custom,
      allowedExtensions: _isMobilePlatform ? null : const ['sqlite', 'db'],
      withData: kIsWeb,
    );
    if (!mounted) return;
    final file = picked?.files.firstOrNull;
    final path = file?.path;
    final bytes = file?.bytes;
    if (file == null ||
        ((path == null || path.isEmpty) && (bytes == null || bytes.isEmpty))) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        icon: const Icon(
          Icons.warning_amber_rounded,
          color: Color(0xffd97706),
          size: 32,
        ),
        title: Text(dialogContext.l10n.mineBackupRestore),
        content: Text(dialogContext.l10n.mineRestoreConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(dialogContext.l10n.commonCancel),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xffd97706),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(dialogContext.l10n.mineBackupRestore),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final appState = AppScope.appOf(context);
    final l10n = context.l10n;
    final cancelToken = CancelToken();
    _activeTransferCancel = cancelToken;

    setState(() {
      _busyAction = _BackupAction.restore;
      _transferProgress = null;
      _notice = null;
    });

    try {
      final multipartFile = path != null && path.isNotEmpty
          ? await MultipartFile.fromFile(path, filename: file.name)
          : MultipartFile.fromBytes(bytes!, filename: file.name);
      await appState.api.uploadFormData(
        '/api/v1/system/restore',
        data: FormData.fromMap({'backup': multipartFile}),
        sendTimeout: const Duration(minutes: 10),
        receiveTimeout: const Duration(minutes: 10),
        cancelToken: cancelToken,
        onSendProgress: (sent, total) {
          if (!mounted || total <= 0) return;
          setState(() {
            _transferProgress = (sent / total).clamp(0.0, 1.0);
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _pendingRestore = true;
        _notice = _BackupNotice(
          isError: false,
          text: l10n.mineRestorePending,
        );
      });
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || !mounted) return;
      setState(() {
        _notice = _BackupNotice(
          isError: true,
          text: ApiError.messageFor(error, fallback: l10n.mineBackupFailed),
        );
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _notice = _BackupNotice(
          isError: true,
          text: ApiError.messageFor(error, fallback: l10n.mineBackupFailed),
        );
      });
    } finally {
      if (identical(_activeTransferCancel, cancelToken)) {
        _activeTransferCancel = null;
      }
      if (mounted) {
        setState(() {
          _busyAction = null;
          _transferProgress = null;
        });
      }
    }
  }

  Future<void> _cancelPendingRestore() async {
    if (_busyAction != null) return;
    final appState = AppScope.appOf(context);
    final l10n = context.l10n;

    setState(() {
      _busyAction = _BackupAction.cancel;
      _notice = null;
    });

    try {
      await appState.api.delete('/api/v1/system/restore');
      if (!mounted) return;
      setState(() {
        _pendingRestore = false;
        _notice = _BackupNotice(
          isError: false,
          text: l10n.mineRestoreCancelled,
        );
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _notice = _BackupNotice(
          isError: true,
          text: ApiError.messageFor(error, fallback: l10n.mineBackupFailed),
        );
      });
    } finally {
      if (mounted) {
        setState(() => _busyAction = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final busy = _busyAction != null;

    return PageListView(
      onRefresh: _loadStatus,
      children: [
        AppBackButton(onPressed: widget.onBack),
        const SizedBox(height: 22),
        HeaderText(
          icon: Icons.backup_rounded,
          title: l10n.mineBackupTitle,
          subtitle: l10n.mineBackupSubtitle,
        ),
        const SizedBox(height: 20),
        if (_notice != null) ...[
          _BackupNoticeBanner(
            notice: _notice!,
            onDismiss: () => setState(() => _notice = null),
          ),
          const SizedBox(height: 16),
        ],
        if (_unsupportedByServer) ...[
          _BackupNoticeBanner(
            notice: _BackupNotice(
              isError: true,
              text: l10n.mineBackupUnsupportedServer,
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (_pendingRestore) ...[
          _PendingRestoreCard(
            busy: busy,
            cancelling: _busyAction == _BackupAction.cancel,
            onCancel: _cancelPendingRestore,
          ),
          const SizedBox(height: 16),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            final exportCard = _BackupActionCard(
              icon: Icons.download_rounded,
              iconColor: Colors.teal.shade600,
              iconBackground: context.isDark
                  ? Colors.teal.shade900.withValues(alpha: 0.32)
                  : Colors.teal.shade50,
              title: l10n.mineBackupExport,
              description: l10n.mineBackupExportDesc,
              buttonLabel: _busyAction == _BackupAction.export
                  ? l10n.mineBackupWorking
                  : l10n.mineBackupExport,
              buttonIcon: Icons.download_rounded,
              primary: true,
              working: _busyAction == _BackupAction.export,
              progress: _busyAction == _BackupAction.export
                  ? _transferProgress
                  : null,
              enabled: !busy && !_unsupportedByServer,
              onPressed: _exportBackup,
            );
            final restoreCard = _BackupActionCard(
              icon: Icons.upload_rounded,
              iconColor: Colors.amber.shade700,
              iconBackground: context.isDark
                  ? Colors.amber.shade900.withValues(alpha: 0.30)
                  : Colors.amber.shade50,
              title: l10n.mineBackupRestore,
              description: l10n.mineBackupRestoreDesc,
              buttonLabel: _busyAction == _BackupAction.restore
                  ? l10n.mineBackupWorking
                  : l10n.mineBackupRestore,
              buttonIcon: Icons.upload_rounded,
              primary: false,
              working: _busyAction == _BackupAction.restore,
              progress: _busyAction == _BackupAction.restore
                  ? _transferProgress
                  : null,
              enabled: !_loadingStatus &&
                  !busy &&
                  !_pendingRestore &&
                  !_unsupportedByServer,
              disabledHint:
                  _pendingRestore ? l10n.mineBackupRestoreDisabledHint : null,
              onPressed: _restoreBackup,
            );

            if (constraints.maxWidth >= 720) {
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: exportCard),
                    const SizedBox(width: 16),
                    Expanded(child: restoreCard),
                  ],
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                exportCard,
                const SizedBox(height: 16),
                restoreCard,
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        _BackupInfoCard(
          title: l10n.mineBackupScopeTitle,
          description: l10n.mineBackupHint,
        ),
      ],
    );
  }
}

class _BackupNoticeBanner extends StatelessWidget {
  const _BackupNoticeBanner({required this.notice, this.onDismiss});

  final _BackupNotice notice;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final background = notice.isError
        ? (isDark ? const Color(0x337f1d1d) : const Color(0xfffef2f2))
        : (isDark ? const Color(0x33064e3b) : const Color(0xffecfdf5));
    final border = notice.isError
        ? (isDark ? const Color(0x80991b1b) : const Color(0xfffecaca))
        : (isDark ? const Color(0x80065f46) : const Color(0xffa7f3d0));
    final foreground = notice.isError
        ? (isDark ? const Color(0xfffca5a5) : const Color(0xffdc2626))
        : (isDark ? const Color(0xff6ee7b7) : const Color(0xff047857));

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              notice.isError
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
              size: 18,
              color: foreground,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              notice.text,
              style: TextStyle(
                color: foreground,
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                height: 1.45,
              ),
            ),
          ),
          if (onDismiss != null)
            IconButton(
              onPressed: onDismiss,
              visualDensity: VisualDensity.compact,
              tooltip: context.l10n.commonCancel,
              icon: Icon(Icons.close_rounded, size: 16, color: foreground),
            ),
        ],
      ),
    );
  }
}

class _PendingRestoreCard extends StatelessWidget {
  const _PendingRestoreCard({
    required this.busy,
    required this.cancelling,
    required this.onCancel,
  });

  final bool busy;
  final bool cancelling;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isDark = context.isDark;
    final background =
        isDark ? const Color(0x3378350f) : const Color(0xfffffbeb);
    final border = isDark ? const Color(0x9992400e) : const Color(0xfffde68a);
    final titleColor =
        isDark ? const Color(0xfffde68a) : const Color(0xff78350f);
    final bodyColor =
        isDark ? const Color(0xfffcd34d) : const Color(0xff92400e);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 600;
          final info = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0x6678350f)
                      : const Color(0xfffef3c7),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  Icons.warning_amber_rounded,
                  color: isDark
                      ? const Color(0xfffbbf24)
                      : const Color(0xffd97706),
                  size: 22,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.mineRestorePendingTitle,
                      style: TextStyle(
                        color: titleColor,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.mineRestorePending,
                      style: TextStyle(
                        color: bodyColor,
                        fontSize: 13.5,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );

          final button = OutlinedButton.icon(
            onPressed: busy ? null : onCancel,
            icon: cancelling
                ? SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: titleColor,
                    ),
                  )
                : const Icon(Icons.close_rounded, size: 16),
            label: Text(l10n.mineCancelRestore),
            style: OutlinedButton.styleFrom(
              foregroundColor: titleColor,
              backgroundColor: context.cardColor,
              side: BorderSide(color: border),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          );

          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                info,
                const SizedBox(height: 14),
                button,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: info),
              const SizedBox(width: 16),
              button,
            ],
          );
        },
      ),
    );
  }
}

class _BackupActionCard extends StatelessWidget {
  const _BackupActionCard({
    required this.icon,
    required this.iconColor,
    required this.iconBackground,
    required this.title,
    required this.description,
    required this.buttonLabel,
    required this.buttonIcon,
    required this.primary,
    required this.working,
    required this.enabled,
    required this.onPressed,
    this.progress,
    this.disabledHint,
  });

  final IconData icon;
  final Color iconColor;
  final Color iconBackground;
  final String title;
  final String description;
  final String buttonLabel;
  final IconData buttonIcon;
  final bool primary;
  final bool working;
  final double? progress;
  final bool enabled;
  final String? disabledHint;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: context.cardColor,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: isDark ? AppColors.slate800 : AppColors.slate100,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: iconBackground,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, color: iconColor, size: 24),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                style: TextStyle(
                  color: context.primaryText,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                description,
                style: TextStyle(
                  color: context.mutedText,
                  fontSize: 13.5,
                  height: 1.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (working && progress != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 5,
                    color: AppColors.primary600,
                    backgroundColor:
                        isDark ? AppColors.slate800 : AppColors.slate100,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              SizedBox(
                height: 46,
                child: primary
                    ? ElevatedButton.icon(
                        onPressed: enabled ? onPressed : null,
                        icon: working
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Icon(buttonIcon, size: 18),
                        label: Text(buttonLabel),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary600,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      )
                    : ElevatedButton.icon(
                        onPressed: enabled ? onPressed : null,
                        icon: working
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: context.primaryText,
                                ),
                              )
                            : Icon(buttonIcon, size: 18),
                        label: Text(buttonLabel),
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              isDark ? AppColors.slate800 : AppColors.slate100,
                          foregroundColor: context.primaryText,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
              ),
              if (disabledHint != null) ...[
                const SizedBox(height: 8),
                Text(
                  disabledHint!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: context.mutedText,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _BackupInfoCard extends StatelessWidget {
  const _BackupInfoCard({required this.title, required this.description});

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.cardColor,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: isDark ? AppColors.slate800 : AppColors.slate100,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: isDark ? AppColors.slate800 : AppColors.slate100,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.info_outline_rounded,
              color: context.mutedText,
              size: 20,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: context.primaryText,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: TextStyle(
                    color: context.mutedText,
                    fontSize: 13.5,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
