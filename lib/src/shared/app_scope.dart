import 'package:flutter/widgets.dart';

import '../core/state/app_state.dart';
import '../core/state/caption_state.dart';
import '../core/state/download_state.dart';
import '../core/state/player_state.dart';

class AppScope extends StatefulWidget {
  const AppScope({
    super.key,
    required this.appState,
    required this.downloadState,
    required this.playerState,
    this.captionState,
    required this.child,
  });

  final AppState appState;
  final DownloadState downloadState;
  final PlayerState playerState;
  final CaptionState? captionState;
  final Widget child;

  static AppState appOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_AppStateScope>();
    assert(scope != null, 'No AppScope found in context');
    if (scope == null) throw StateError('No AppScope found in context');
    return scope.appState;
  }

  static PlayerState playerOf(BuildContext context, {bool listen = true}) {
    final scope = listen
        ? context.dependOnInheritedWidgetOfExactType<_PlayerStateScope>()
        : context.getInheritedWidgetOfExactType<_PlayerStateScope>();
    assert(scope != null, 'No PlayerScope found in context');
    if (scope == null) throw StateError('No AppScope found in context');
    return scope.playerState;
  }

  static DownloadState downloadOf(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<_DownloadStateScope>();
    assert(scope != null, 'No DownloadScope found in context');
    if (scope == null) throw StateError('No AppScope found in context');
    return scope.downloadState;
  }

  static CaptionState? maybeCaptionOf(BuildContext context,
      {bool listen = true}) {
    final scope = listen
        ? context.dependOnInheritedWidgetOfExactType<_CaptionStateScope>()
        : context.getInheritedWidgetOfExactType<_CaptionStateScope>();
    return scope?.captionState;
  }

  @override
  State<AppScope> createState() => _AppScopeState();
}

class _AppScopeState extends State<AppScope> {
  @override
  Widget build(BuildContext context) {
    Widget tree = _PlayerStateScope(
      playerState: widget.playerState,
      child: widget.child,
    );
    if (widget.captionState != null) {
      tree = _CaptionStateScope(
        captionState: widget.captionState!,
        child: tree,
      );
    }
    return _AppStateScope(
      appState: widget.appState,
      child: _DownloadStateScope(
        downloadState: widget.downloadState,
        child: tree,
      ),
    );
  }
}

class _AppStateScope extends InheritedNotifier<AppState> {
  const _AppStateScope({
    required this.appState,
    required super.child,
  }) : super(notifier: appState);

  final AppState appState;
}

class _PlayerStateScope extends InheritedNotifier<PlayerState> {
  const _PlayerStateScope({
    required this.playerState,
    required super.child,
  }) : super(notifier: playerState);

  final PlayerState playerState;
}

class _DownloadStateScope extends InheritedNotifier<DownloadState> {
  const _DownloadStateScope({
    required this.downloadState,
    required super.child,
  }) : super(notifier: downloadState);

  final DownloadState downloadState;
}

class _CaptionStateScope extends InheritedNotifier<CaptionState> {
  const _CaptionStateScope({
    required this.captionState,
    required super.child,
  }) : super(notifier: captionState);

  final CaptionState captionState;
}
