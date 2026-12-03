part of '../player_state.dart';

// EndpointFormFactor: Headphones(3), Headset(5), Handset(6).
const Set<int> _personalOutputFormFactors = {3, 5, 6};
const List<String> _personalOutputNameHints = [
  '蓝牙',
  'bluetooth',
  '耳机',
  '耳麦',
  'headphone',
  'headset',
  'airpods',
  'hands-free',
  '免提',
];

bool _isPersonalOutput(
    ({String id, String name, int formFactor, String enumerator})? info) {
  if (info == null) return false;
  if (_personalOutputFormFactors.contains(info.formFactor)) return true;
  // 蓝牙音频端点（BTHENUM/BTHHFENUM）即使上报扬声器形态也属于私有输出。
  final enumerator = info.enumerator.toLowerCase();
  if (enumerator == 'bthenum' || enumerator == 'bthhfenum') return true;
  final name = info.name.toLowerCase();
  return _personalOutputNameHints.any(name.contains);
}

/// Windows: libmpv 一直绑定启动时选中的输出端点，默认播放设备变化后会继续
/// 向失效端点推进进度而没有声音。这里轮询 Windows 默认播放端点：
/// 蓝牙耳机等私有输出断开时立即暂停（绝不切到扬声器继续播放），
/// 端点稳定后重建播放器让其重新绑定新端点；耳机重连后自动续播。
extension _PlayerOutputRoute on PlayerState {
  void _startOutputRouteWatch() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    _outputRouteTimer ??= Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => unawaited(_checkOutputRoute()),
    );
  }

  void _cancelOutputResume() {
    _resumeWhenOutputReturns = false;
    _outputIntentRevision++;
  }

  Future<void> _checkOutputRoute() async {
    if (_disposed || _outputRouteChecking || _outputRoutePending) return;
    if (currentBook == null || currentChapter == null) {
      _lastOutputInfo = null;
      _outputRebindRetry = false;
      _cancelOutputResume();
      return;
    }
    _outputRouteChecking = true;
    try {
      final info = await DesktopWindow.instance.audioOutputInfo();
      if (_disposed || currentChapter == null) return;
      final previous = _lastOutputInfo;
      if (info == null) {
        if (_isPersonalOutput(previous)) {
          _outputRebindRetry = true;
          if (_audio.playing || _connectingPlayback) {
            _resumeWhenOutputReturns = true;
            _pauseForDisconnectedOutput();
          }
        }
        return;
      }
      _lastOutputInfo = info;
      if (previous == null) return;
      final changed = previous.id != info.id;
      final lostPersonalOutput =
          _isPersonalOutput(previous) && !_isPersonalOutput(info);
      if (lostPersonalOutput && (_audio.playing || _connectingPlayback)) {
        _resumeWhenOutputReturns = true;
        _pauseForDisconnectedOutput();
      }
      if (changed) _outputRebindRetry = true;
      if (!_outputRebindRetry) return;

      _outputRoutePending = true;
      if (changed) {
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }
      if (_disposed) return;
      final latest = await DesktopWindow.instance.audioOutputInfo();
      if (_disposed || latest == null || latest.id != info.id) return;
      if (_connectingPlayback || _applyingQueueStartSeek) return;

      final resume =
          _resumeWhenOutputReturns ? _isPersonalOutput(latest) : _audio.playing;
      final revision = _outputIntentRevision;
      final operation = _rebindAudioOutput(
        endpointId: latest.id,
        resumePlaying: resume,
        intentRevision: revision,
      );
      _outputRebind = operation;
      try {
        await operation;
      } finally {
        _outputRebind = null;
      }
    } catch (error) {
      debugPrint('rebind audio output failed: $error');
    } finally {
      _outputRoutePending = false;
      _outputRouteChecking = false;
    }
  }

  Future<void> _rebindAudioOutput({
    required String endpointId,
    required bool resumePlaying,
    required int intentRevision,
  }) async {
    final book = currentBook;
    final chapter = currentChapter;
    if (book == null || chapter == null || chapters.isEmpty) return;
    if (_audio.processingState == audio.ProcessingState.completed) {
      _outputRebindRetry = false;
      return;
    }
    if (!resumePlaying &&
        _audio.processingState == audio.ProcessingState.idle) {
      _outputRebindRetry = false;
      return;
    }
    final chapterList = List<Chapter>.of(chapters);
    final position = currentTime;
    _playGeneration++;
    _stopProgressTimers();
    await Future.wait([
      if (_positionSub != null) _positionSub!.cancel(),
      if (_durationSub != null) _durationSub!.cancel(),
      if (_playingSub != null) _playingSub!.cancel(),
      if (_completeSub != null) _completeSub!.cancel(),
      if (_indexSub != null) _indexSub!.cancel(),
      if (_errorSub != null) _errorSub!.cancel(),
    ]);
    await _audio.dispose();
    if (_disposed) return;
    _createAudioPlayer();
    _usingAudioQueue = false;
    _usingSegmentSource = false;
    await _playChapter(book, chapterList, chapter,
        startAt: position, autoPlay: false);
    if (_disposed || error != null) return;
    _outputRebindRetry = false;

    // A user action may arrive during disposal or while the source is opening.
    bool stillAllowed() =>
        !_disposed &&
        _outputIntentRevision == intentRevision &&
        currentChapter?.id == chapter.id;
    if (!resumePlaying || !stillAllowed()) return;
    final actual = await DesktopWindow.instance.audioOutputInfo();
    if (actual?.id != endpointId ||
        (_resumeWhenOutputReturns && !_isPersonalOutput(actual))) {
      _outputRebindRetry = true;
      return;
    }
    if (await _playWithSession(stillAllowed: stillAllowed) && stillAllowed()) {
      _resumeWhenOutputReturns = false;
    }
  }
}
