import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../core/state/download/download_models.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/urls.dart';
import '../app_scope.dart';

/// Shared status presentation; the chapter sheet keeps its simpler glyphs.
extension DownloadStatusPresentation on DownloadStatus {
  Color get downloadColor => switch (this) {
        DownloadStatus.queued => AppColors.slate500,
        DownloadStatus.downloading ||
        DownloadStatus.completed =>
          AppColors.primary600,
        DownloadStatus.paused => Colors.orange,
        DownloadStatus.failed => Colors.red,
      };

  IconData downloadIcon({bool simpleMark = false}) => switch (this) {
        DownloadStatus.queued => Icons.schedule_rounded,
        DownloadStatus.downloading => Icons.downloading_rounded,
        DownloadStatus.paused =>
          simpleMark ? Icons.pause_rounded : Icons.pause_circle_outline_rounded,
        DownloadStatus.completed =>
          simpleMark ? Icons.check_rounded : Icons.download_done_rounded,
        DownloadStatus.failed => Icons.error_outline_rounded,
      };
}

extension DownloadTaskPresentation on DownloadTask {
  String downloadLabel(bool english) => status == DownloadStatus.downloading
      ? '${((progress.isFinite ? progress : 0).clamp(0, 1) * 100).round()}%'
      : status.labelForLocale(english);
}

class ScrollingText extends StatefulWidget {
  const ScrollingText({
    super.key,
    this.gap = 44,
    this.millisecondsPerPixel = 38,
    this.minimumDuration = 5200,
    this.maximumDuration = 15000,
    required this.text,
    required this.style,
  });

  final double gap;
  final double millisecondsPerPixel;
  final int minimumDuration;
  final int maximumDuration;
  final String text;
  final TextStyle style;

  @override
  State<ScrollingText> createState() => _ScrollingTextState();
}

class _ScrollingTextState extends State<ScrollingText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 7000),
  );
  String? _lastText;
  double? _lastWidth;
  double? _lastDistance;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: 1,
          textDirection: direction,
        )..layout();
        final textWidth = painter.width;
        painter.dispose();
        final overflowing = textWidth > maxWidth;

        if (!overflowing ||
            maxWidth <= 0 ||
            (MediaQuery.maybeOf(context)?.disableAnimations ?? false)) {
          if (_controller.isAnimating) _controller.stop();
          _lastText = widget.text;
          _lastWidth = maxWidth;
          return Center(
            child: Text(
              widget.text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: style,
            ),
          );
        }

        final distance = textWidth + widget.gap;
        if (_lastText != widget.text ||
            _lastWidth != maxWidth ||
            _lastDistance != distance) {
          _lastText = widget.text;
          _lastWidth = maxWidth;
          _lastDistance = distance;
          _controller
            ..duration = Duration(
              milliseconds: (distance * widget.millisecondsPerPixel)
                  .round()
                  .clamp(widget.minimumDuration, widget.maximumDuration),
            )
            ..reset()
            ..repeat();
        } else if (!_controller.isAnimating) {
          _controller.repeat();
        }

        return ClipRect(
          child: OverflowBox(
            minWidth: 0,
            maxWidth: double.infinity,
            alignment: Alignment.centerLeft,
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, child) {
                return Transform.translate(
                  offset: Offset(-distance * _controller.value, 0),
                  child: child,
                );
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(widget.text, maxLines: 1, style: style),
                  SizedBox(width: widget.gap),
                  Text(widget.text, maxLines: 1, style: style),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class PlayingBars extends StatefulWidget {
  const PlayingBars({
    super.key,
    required this.color,
    this.compact = false,
  });

  final Color color;
  final bool compact;

  @override
  State<PlayingBars> createState() => _PlayingBarsState();
}

class _PlayingBarsState extends State<PlayingBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = widget.compact ? 16.0 : 20.0;
    final minHeight = widget.compact ? 5.0 : 6.0;
    return SizedBox(
      width: widget.compact ? 18 : 22,
      height: maxHeight,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < 3; i++) ...[
                _PlayingBar(
                  color: widget.color,
                  width: widget.compact ? 3 : 4,
                  height: minHeight +
                      (maxHeight - minHeight) *
                          (0.25 +
                              0.75 *
                                  math
                                      .sin(
                                        _controller.value * math.pi * 2 +
                                            i * math.pi / 2,
                                      )
                                      .abs()),
                ),
                if (i != 2) SizedBox(width: widget.compact ? 2 : 3),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _PlayingBar extends StatelessWidget {
  const _PlayingBar({
    required this.color,
    required this.width,
    required this.height,
  });

  final Color color;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(999),
      ),
    );
  }
}

class CoverImage extends StatefulWidget {
  const CoverImage({
    super.key,
    required this.url,
    this.radius = 8,
    this.fit = BoxFit.cover,
    this.placeholderIcon = Icons.menu_book_rounded,
  });

  final String url;
  final double radius;
  final BoxFit fit;
  final IconData placeholderIcon;

  @override
  State<CoverImage> createState() => _CoverImageState();
}

class _CoverImageState extends State<CoverImage> with WidgetsBindingObserver {
  Future<File?>? _cachedCover;
  String? _cacheRequest;
  bool _recoveringRedirect = false;
  int _retryEpoch = 0;
  String? _failedUrl;
  String? _recoveredUrl;
  CancelToken? _recoveryToken;
  Timer? _retryTimer;
  int _retryCount = 0;
  bool _failed = false;
  void Function()? _stopWatching;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant CoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _recoveryToken?.cancel('Cover changed');
      _retryTimer?.cancel();
      _retryTimer = null;
      _retryCount = 0;
      _failed = false;
      _stopWatching?.call();
      _stopWatching = null;
      _cacheRequest = null;
      _failedUrl = null;
      _recoveredUrl = null;
      _recoveringRedirect = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _retryTimer?.cancel();
    _stopWatching?.call();
    _recoveryToken?.cancel('Cover disposed');
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _failed) {
      _retryCount = 0;
      _retry();
    }
  }

  void _retry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (!mounted) return;
    setState(() {
      _cacheRequest = null;
      _retryEpoch++;
    });
  }

  void _scheduleRetry() {
    _failed = true;
    const delays = [1, 3, 8];
    if (_retryTimer != null || _retryCount >= delays.length) return;
    _retryTimer = Timer(Duration(seconds: delays[_retryCount++]), _retry);
  }

  @override
  Widget build(BuildContext context) {
    final url = _recoveredUrl ?? widget.url;
    final localPath = localCoverFilePath(url);
    final localFile = localPath == null ? null : File(localPath);
    // 指向当前服务器的封面需要携带完整认证头（fnos-token cookie /
    // 访问码 x-access-code）；第三方图床 URL 绝不附带，避免凭据外泄。
    final appState = AppScope.appOf(context);
    final imageHeaders =
        localFile == null && url.isNotEmpty && appState.usesActiveOrigin(url)
            ? appState.api.authHeaders
            : const <String, String>{};
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: url.isEmpty
          ? _placeholder(context)
          : localFile != null
              ? Image.file(
                  localFile,
                  fit: widget.fit,
                  width: double.infinity,
                  height: double.infinity,
                  errorBuilder: (context, error, stackTrace) =>
                      _placeholder(context),
                )
              : _cachedImage(context, url, imageHeaders),
    );
  }

  // 封面缓存下载及解码校验。官方版适配统一缓存。
  // 来源 sliencio/ting-reader-flutter@c64017c、115c59a
  Widget _cachedImage(
      BuildContext context, String url, Map<String, String> headers) {
    final app = AppScope.appOf(context);
    final ownOrigin = app.usesActiveOrigin(url);
    final resource =
        app.libraryCache.coverResource(url, serverResource: ownOrigin);
    // Disk identity survives token/route changes; failed requests must not.
    final request = '${app.libraryCacheIdentity}:$resource:$url:'
        '${ownOrigin ? app.api.authRevision : 0}';
    if (_cacheRequest != request) {
      _retryTimer?.cancel();
      _retryTimer = null;
      if (_cacheRequest != null) _retryCount = 0;
      _stopWatching?.call();
      _cacheRequest = request;
      _stopWatching = app.libraryCache
          .watchCover(app.libraryCacheIdentity, resource, (file) async {
        await FileImage(file).evict();
        if (!mounted || _cacheRequest != request) return;
        _retryTimer?.cancel();
        _retryTimer = null;
        setState(() {
          _cachedCover = Future.value(file);
          _failed = false;
          _retryCount = 0;
          _retryEpoch++;
        });
      });
      _cachedCover = app.libraryCache.cover(app.libraryCacheIdentity, resource,
          (cancel) async {
        final Response<dynamic> response;
        if (ownOrigin) {
          response = await app.api.getBytes(url, cancelToken: cancel);
        } else {
          final client = Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 30)));
          try {
            response = await client.get<List<int>>(url,
                cancelToken: cancel,
                options: Options(responseType: ResponseType.bytes),
                onReceiveProgress: (received, total) {
              if (received > 8 * 1024 * 1024 || total > 8 * 1024 * 1024) {
                cancel.cancel('Cover too large');
              }
            });
          } finally {
            client.close();
          }
        }
        final bytes = Uint8List.fromList(List<int>.from(response.data as List));
        final codec = await ui.instantiateImageCodec(bytes, targetWidth: 64);
        try {
          final frame = await codec.getNextFrame();
          frame.image.dispose();
        } finally {
          codec.dispose();
        }
        return bytes;
      });
    }
    return FutureBuilder<File?>(
        key: ValueKey(request),
        future: _cachedCover,
        builder: (context, snapshot) {
          final file = snapshot.data;
          if (file != null) {
            return Image.file(file,
                key: ValueKey('$request:$_retryEpoch'),
                fit: widget.fit,
                width: double.infinity,
                height: double.infinity,
                cacheWidth: 1024,
                errorBuilder: (context, error, stackTrace) =>
                    _networkImage(context, url, headers));
          }
          if (snapshot.connectionState != ConnectionState.done) {
            return _placeholder(context);
          }
          return _networkImage(context, url, headers);
        });
  }

  Widget _networkImage(
          BuildContext context, String url, Map<String, String> imageHeaders) =>
      Image.network(
        url,
        key: ValueKey('$url:$_retryEpoch'),
        headers: imageHeaders.isEmpty ? null : imageHeaders,
        fit: widget.fit,
        width: double.infinity,
        height: double.infinity,
        frameBuilder: (context, child, frame, synchronouslyLoaded) {
          if (frame != null) {
            _retryTimer?.cancel();
            _retryTimer = null;
            _failed = false;
            _retryCount = 0;
          }
          return child;
        },
        errorBuilder: (context, error, stackTrace) {
          _scheduleRetry();
          _recoverRedirectAndRetry(url);
          return _placeholder(context, loading: _recoveringRedirect);
        },
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return _placeholder(context, loading: true);
        },
      );

  void _recoverRedirectAndRetry(String url) {
    if (_recoveringRedirect || _failedUrl == url) return;
    final appState = AppScope.appOf(context);
    if (!appState.usesActiveOrigin(url)) return;
    _failedUrl = url;
    _recoveringRedirect = true;
    final token = CancelToken();
    _recoveryToken = token;
    Future<void>(() async {
      final recovered =
          await appState.recoverResourceUrl(url, cancelToken: token);
      if (!mounted || token.isCancelled || !identical(_recoveryToken, token)) {
        return;
      }
      setState(() {
        _recoveringRedirect = false;
        if (recovered != null && recovered != url) {
          _recoveredUrl = recovered;
          _retryEpoch++;
        }
      });
    }).catchError((Object _) {
      if (mounted && !token.isCancelled && identical(_recoveryToken, token)) {
        setState(() => _recoveringRedirect = false);
      }
    });
  }

  Widget _placeholder(BuildContext context, {bool loading = false}) {
    return Container(
      color: context.isDark ? AppColors.slate800 : AppColors.slate100,
      alignment: Alignment.center,
      child: loading
          ? const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(widget.placeholderIcon, color: AppColors.slate400, size: 32),
    );
  }
}
