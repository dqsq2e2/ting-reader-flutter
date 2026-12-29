import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../api/api_error.dart';
import '../api/api_http_adapter.dart';
import '../captions/audio_pcm_decoder.dart';
import '../captions/caption_model_store.dart';
import '../captions/caption_models.dart';
import '../captions/caption_timeline.dart';
import '../captions/caption_worker.dart';
import '../models/models.dart';
import 'app_state.dart';
import 'download_state.dart';
import 'player_state.dart';

/// Coordinates local on-device caption model installation (multilingual
/// SenseVoice + Mandarin streaming Zipformer), audio preparation, sliding-
/// window speech recognition, and article-style playback sync.
class CaptionState extends ChangeNotifier {
  CaptionState(
    this.appState,
    this.downloadState,
    this.playerState, {
    CaptionModelStore? modelStore,
    AudioPcmDecoder? audioDecoder,
    CaptionInferenceEngine? engine,
    Future<Directory> Function()? supportDirectoryProvider,
    Future<Directory> Function()? tempDirectoryProvider,
  })  : _modelStore = modelStore ?? CaptionModelStore(),
        _audioDecoder = audioDecoder ?? AudioPcmDecoder(),
        _engine = engine ?? SherpaOnnxCaptionWorker(),
        _supportDirectoryProvider =
            supportDirectoryProvider ?? getApplicationSupportDirectory,
        _tempDirectoryProvider =
            tempDirectoryProvider ?? getTemporaryDirectory {
    playerState.addListener(_onPlayerChanged);
    appState.addListener(_onAppSettingsChanged);
  }

  static const String _enabledSettingKey = 'caption_enabled';
  static const String _speakerTurnsSettingKey = 'caption_speaker_turns';
  static const String _packSettingKey = 'caption_model_pack';
  static const String _languageSettingKey = 'caption_recognition_language';
  static const String _mirrorSettingKey = 'caption_model_mirror';
  static const String _downloadSourceSettingKey = 'caption_download_source';

  static const double _initialWindowSeconds = 12.0;
  static const double _regularWindowSeconds = 20.0;
  static const double _overlapSeconds = 2.5;
  static const double _lookaheadSeconds = 90.0;
  static const int _maxCachedAudioBytes = 85 * 1024 * 1024;
  static const int _maxCachedAudioFiles = 3;
  static const int _maxCachedChapterFiles = 50;
  static const Duration _chapterCacheTtl = Duration(days: 30);

  final AppState appState;
  final DownloadState downloadState;
  final PlayerState playerState;
  final CaptionModelStore _modelStore;
  final AudioPcmDecoder _audioDecoder;
  final CaptionInferenceEngine _engine;
  final Future<Directory> Function() _supportDirectoryProvider;
  final Future<Directory> Function() _tempDirectoryProvider;

  final CaptionTimeline _timeline = CaptionTimeline();

  bool _disposed = false;
  bool _initialized = false;
  bool _enabled = false;
  bool _speakerTurnsEnabled = true;
  CaptionModelPackId _selectedPackId = CaptionModelPackSpec.defaultPackId;
  bool _hasExplicitPackPreference = false;
  CaptionRecognitionLanguage _recognitionLanguage =
      CaptionRecognitionLanguage.auto;
  String _modelDownloadMirror = '';
  CaptionDownloadSource _downloadSource = CaptionDownloadSource.auto;

  Set<CaptionModelPackId> _bundledPacks = const <CaptionModelPackId>{};
  final Map<CaptionModelPackId, bool> _installedPacks =
      <CaptionModelPackId, bool>{};
  List<String> _missingFiles =
      CaptionModelPackSpec.senseVoiceMultiPack.requiredInstalledFiles;

  CaptionModelStatus _modelStatus = CaptionModelStatus.notInstalled;
  double _downloadProgress = 0.0;
  int _downloadReceivedBytes = 0;
  int _downloadTotalBytes =
      CaptionModelPackSpec.senseVoiceMultiPack.totalInstalledBytes;
  String? _currentArtifactNameZh;
  String? _currentArtifactNameEn;
  int _installedBytes = 0;
  String? _modelError;
  CancelToken? _modelCancelToken;
  InstalledCaptionModelPaths? _installedPaths;

  String? _activeChapterId;
  int _activeCueIndex = -1;
  bool _isLoadingModel = false;
  bool _isPreparingAudio = false;
  bool _isTranscribing = false;
  bool _reachedAudioTail = false;
  bool _cacheLoadedForActiveChapter = false;
  bool _cacheDirty = false;
  List<CaptionTimeRange> _coveredRanges = const <CaptionTimeRange>[];
  double _activeCursorSeconds = -1;
  String? _runtimeError;

  int _jobGeneration = 0;
  bool _loopRunning = false;
  Timer? _seekRestartTimer;
  double? _pendingSeekTargetSeconds;
  String? _preparedChapterId;
  String? _preparedAudioPath;
  bool _preparedIsSegmentFile = false;
  CancelToken? _audioDownloadCancel;
  Dio? _audioDio;

  bool get isSupportedPlatform => !kIsWeb;
  bool get enabled => _enabled;
  bool get speakerTurnsEnabled => _speakerTurnsEnabled;
  CaptionModelPackId get selectedPackId => _selectedPackId;
  CaptionModelPackDefinition get selectedPack =>
      CaptionModelPackSpec.packFor(_selectedPackId);
  CaptionRecognitionLanguage get recognitionLanguage => _recognitionLanguage;
  String get modelDownloadMirror => _modelDownloadMirror;
  CaptionDownloadSource get downloadSource => _downloadSource;

  bool hasBundledPack(CaptionModelPackId packId) =>
      _bundledPacks.contains(packId);
  bool get hasBundledOfflinePack => hasBundledPack(_selectedPackId);
  bool isPackInstalled(CaptionModelPackId packId) =>
      _installedPacks[packId] == true;
  List<String> get missingFiles => List<String>.unmodifiable(_missingFiles);

  CaptionDownloadSource get effectiveDownloadSource =>
      CaptionModelStore.resolveEffectiveSource(
        preference: _downloadSource,
        languageCode: appState.languageCode,
      );

  CaptionModelStatus get modelStatus => _modelStatus;
  bool get isModelInstalled => _modelStatus == CaptionModelStatus.installed;
  bool get isModelBusy =>
      _modelStatus == CaptionModelStatus.downloading ||
      _modelStatus == CaptionModelStatus.extracting;
  double get downloadProgress => _downloadProgress;
  int get downloadReceivedBytes => _downloadReceivedBytes;
  int get downloadTotalBytes => _downloadTotalBytes;
  int get installedBytes => _installedBytes;
  String? get modelError => _modelError;

  String? currentArtifactName({required bool isEnglish}) =>
      isEnglish ? _currentArtifactNameEn : _currentArtifactNameZh;

  String? get activeChapterId => _activeChapterId;
  List<CaptionCue> get cues => _timeline.cues;
  List<CaptionParagraph> get paragraphs => _timeline.paragraphs;
  int get activeCueIndex => _activeCueIndex;
  bool get isLoadingModel => _isLoadingModel;
  bool get isPreparingAudio => _isPreparingAudio;
  bool get isTranscribing => _isTranscribing;
  bool get reachedChapterEnd => CaptionCoverage.isFullyCovered(
        _coveredRanges,
        reachedAudioTail: _reachedAudioTail,
      );
  List<CaptionTimeRange> get coveredRanges =>
      List<CaptionTimeRange>.unmodifiable(_coveredRanges);
  double get transcribedUntilSeconds =>
      _coveredRanges.isEmpty ? 0.0 : _coveredRanges.last.end;
  String? get runtimeError => _runtimeError;

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    _syncSettingsFromApp();
    _bundledPacks = await _modelStore.availableBundledPacks();

    // Probe all supported packs so we know which are already installed on disk.
    for (final pack in CaptionModelPackSpec.allPacks) {
      final installed = await _modelStore.resolveInstalledPaths(pack.packId);
      if (_disposed) return;
      _installedPacks[pack.packId] = installed != null;
    }

    // If user hasn't picked a pack explicitly yet, prefer any bundled offline
    // pack, or preserve an already-installed legacy pack before defaulting.
    if (!_hasExplicitPackPreference) {
      if (_bundledPacks.isNotEmpty &&
          !_bundledPacks.contains(_selectedPackId)) {
        _selectedPackId = _bundledPacks.first;
      } else if (_installedPacks[_selectedPackId] != true) {
        for (final pack in CaptionModelPackSpec.allPacks) {
          if (_installedPacks[pack.packId] == true) {
            _selectedPackId = pack.packId;
            break;
          }
        }
      }
    }

    await refreshModelStatus();
    if (hasBundledOfflinePack && !isModelInstalled && !isModelBusy) {
      unawaited(installFromBundledPack());
      return;
    }
    if (_enabled && isModelInstalled && playerState.hasChapter) {
      _scheduleForCurrentChapter(forceRestart: true);
    }
  }

  Future<void> refreshModelStatus() async {
    if (!isSupportedPlatform) {
      _modelStatus = CaptionModelStatus.notInstalled;
      _notify();
      return;
    }
    for (final pack in CaptionModelPackSpec.allPacks) {
      final resolved = await _modelStore.resolveInstalledPaths(pack.packId);
      if (_disposed) return;
      _installedPacks[pack.packId] = resolved != null;
    }

    final paths = await _modelStore.resolveInstalledPaths(_selectedPackId);
    final missing = await _modelStore.missingRequiredFiles(_selectedPackId);
    if (_disposed) return;
    _missingFiles = missing;
    if (paths != null) {
      _installedPaths = paths;
      _installedBytes = await _modelStore.installedSizeBytes(_selectedPackId);
      if (_disposed) return;
      _modelStatus = CaptionModelStatus.installed;
      _modelError = null;
    } else {
      _installedPaths = null;
      _installedBytes = await _modelStore.installedSizeBytes(_selectedPackId);
      if (_disposed) return;
      if (!isModelBusy) {
        _modelStatus = CaptionModelStatus.notInstalled;
      }
    }
    _notify();
  }

  void _resetActiveChapterTimeline() {
    _timeline.clear();
    _activeCueIndex = -1;
    _coveredRanges = const <CaptionTimeRange>[];
    _activeCursorSeconds = -1;
    _reachedAudioTail = false;
    _cacheLoadedForActiveChapter = false;
    _cacheDirty = false;
    _runtimeError = null;
  }

  Future<void> setSelectedPack(CaptionModelPackId packId) async {
    if (_selectedPackId == packId || isModelBusy) return;
    _flushDirtyCacheIfNeeded();
    _selectedPackId = packId;
    _hasExplicitPackPreference = true;
    _modelError = null;
    _cancelActiveTranscription();
    _resetActiveChapterTimeline();
    _notify();

    try {
      await appState.updateLocalSettings(<String, dynamic>{
        _packSettingKey: packId.id,
      });
    } catch (_) {}

    await refreshModelStatus();
    if (_enabled && isModelInstalled && playerState.hasChapter) {
      _scheduleForCurrentChapter(forceRestart: true);
    }
  }

  Future<void> setRecognitionLanguage(
    CaptionRecognitionLanguage language,
  ) async {
    if (_recognitionLanguage == language) return;
    _flushDirtyCacheIfNeeded();
    _recognitionLanguage = language;
    _notify();
    try {
      await appState.updateLocalSettings(<String, dynamic>{
        _languageSettingKey: language.code,
      });
    } catch (_) {}

    if (_enabled &&
        isModelInstalled &&
        selectedPack.supportsLanguageSelection &&
        playerState.hasChapter) {
      _cancelActiveTranscription();
      _resetActiveChapterTimeline();
      _notify();
      _scheduleForCurrentChapter(forceRestart: true);
    }
  }

  Future<void> setEnabled(bool value) async {
    if (_enabled == value) return;
    if (!value) {
      _flushDirtyCacheIfNeeded();
    }
    _enabled = value;
    _runtimeError = null;
    _notify();
    try {
      await appState.updateLocalSettings(<String, dynamic>{
        _enabledSettingKey: value,
      });
    } catch (_) {}

    if (!_enabled) {
      _cancelActiveTranscription();
      return;
    }
    if (!isModelInstalled || _installedPaths == null) {
      await refreshModelStatus();
    }
    if (isModelInstalled && playerState.hasChapter) {
      _scheduleForCurrentChapter(forceRestart: true);
    }
  }

  Future<void> setSpeakerTurnsEnabled(bool value) async {
    if (_speakerTurnsEnabled == value) return;
    _speakerTurnsEnabled = value;
    _notify();
    try {
      await appState.updateLocalSettings(<String, dynamic>{
        _speakerTurnsSettingKey: value,
      });
    } catch (_) {}
  }

  Future<void> setModelDownloadMirror(String value) async {
    final trimmed = value.trim();
    if (_modelDownloadMirror == trimmed) return;
    _modelDownloadMirror = trimmed;
    _notify();
    try {
      await appState.updateLocalSettings(<String, dynamic>{
        _mirrorSettingKey: trimmed,
      });
    } catch (_) {}
  }

  Future<void> setDownloadSource(CaptionDownloadSource source) async {
    if (_downloadSource == source) return;
    _downloadSource = source;
    _notify();
    try {
      await appState.updateLocalSettings(<String, dynamic>{
        _downloadSourceSettingKey: source.value,
      });
    } catch (_) {}
  }

  Future<bool> installFromBundledPack({bool autoEnable = false}) async {
    if (!isSupportedPlatform || isModelBusy || !hasBundledOfflinePack) {
      return false;
    }
    final packId = _selectedPackId;
    _modelStatus = CaptionModelStatus.extracting;
    _downloadProgress = 0.0;
    _modelError = null;
    _notify();
    try {
      final installed = await _modelStore.installFromBundledAsset(
        packId: packId,
        onProgress: (progress) {
          if (_disposed) return;
          _modelStatus = progress.stage;
          _downloadProgress = progress.fraction;
          _downloadReceivedBytes = progress.receivedBytes;
          _downloadTotalBytes = progress.totalBytes;
          _currentArtifactNameZh = progress.labelZh;
          _currentArtifactNameEn = progress.labelEn;
          _notify();
        },
      );
      if (_disposed) return false;
      _installedPaths = installed;
      _installedPacks[packId] = true;
      _missingFiles = const <String>[];
      _installedBytes = await _modelStore.installedSizeBytes(packId);
      if (_disposed) return false;
      _modelStatus = CaptionModelStatus.installed;
      _downloadProgress = 1.0;
      _modelError = null;
      _notify();
      if (autoEnable) {
        await setEnabled(true);
      } else if (_enabled && playerState.hasChapter) {
        _scheduleForCurrentChapter(forceRestart: true);
      }
      return true;
    } catch (err) {
      if (_disposed) return false;
      _modelStatus = CaptionModelStatus.error;
      _modelError = err.toString();
      _notify();
      return false;
    }
  }

  Future<CaptionModelImportResult> importLocalModelFiles(
    List<String> filePaths, {
    bool autoEnableIfComplete = false,
  }) async {
    if (!isSupportedPlatform || isModelBusy) {
      return CaptionModelImportResult(
        importedFiles: const <String>[],
        missingFiles: _missingFiles,
      );
    }
    final packId = _selectedPackId;
    _modelStatus = CaptionModelStatus.extracting;
    _downloadProgress = 0.0;
    _modelError = null;
    _notify();

    try {
      final result = await _modelStore.importLocalFiles(
        packId: packId,
        filePaths: filePaths,
        onProgress: (progress) {
          if (_disposed) return;
          _modelStatus = progress.stage;
          _downloadProgress = progress.fraction;
          _downloadReceivedBytes = progress.receivedBytes;
          _downloadTotalBytes = progress.totalBytes;
          _currentArtifactNameZh = progress.labelZh;
          _currentArtifactNameEn = progress.labelEn;
          _notify();
        },
      );
      if (_disposed) return result;
      await refreshModelStatus();
      if (result.isComplete && autoEnableIfComplete) {
        await setEnabled(true);
      } else if (result.isComplete && _enabled && playerState.hasChapter) {
        _scheduleForCurrentChapter(forceRestart: true);
      }
      return result;
    } catch (err) {
      if (_disposed) {
        return CaptionModelImportResult(
          importedFiles: const <String>[],
          missingFiles: _missingFiles,
        );
      }
      _modelStatus = CaptionModelStatus.error;
      _modelError = err.toString();
      _notify();
      rethrow;
    }
  }

  Future<bool> downloadModelPack({bool autoEnable = false}) async {
    if (!isSupportedPlatform || isModelBusy) return false;
    final packId = _selectedPackId;
    final pack = CaptionModelPackSpec.packFor(packId);
    final token = CancelToken();
    _modelCancelToken = token;
    _modelStatus = CaptionModelStatus.downloading;
    _downloadProgress = 0.0;
    _downloadReceivedBytes = 0;
    _downloadTotalBytes = pack.totalInstalledBytes;
    _currentArtifactNameZh = pack.artifacts.first.displayNameZh;
    _currentArtifactNameEn = pack.artifacts.first.displayNameEn;
    _modelError = null;
    _notify();

    try {
      final installed = await _modelStore.installPack(
        packId: packId,
        cancelToken: token,
        sourcePreference: _downloadSource,
        languageCode: appState.languageCode,
        mirrorPrefix: _modelDownloadMirror,
        onProgress: (progress) {
          if (_disposed) return;
          _modelStatus = progress.stage;
          _downloadProgress = progress.fraction;
          _downloadReceivedBytes = progress.receivedBytes;
          _downloadTotalBytes = progress.totalBytes;
          _currentArtifactNameZh = progress.labelZh;
          _currentArtifactNameEn = progress.labelEn;
          _notify();
        },
      );
      if (_disposed) return false;
      _installedPaths = installed;
      _installedPacks[packId] = true;
      _missingFiles = const <String>[];
      _installedBytes = await _modelStore.installedSizeBytes(packId);
      if (_disposed) return false;
      _modelStatus = CaptionModelStatus.installed;
      _downloadProgress = 1.0;
      _modelError = null;
      _notify();

      if (autoEnable) {
        await setEnabled(true);
      } else if (_enabled && playerState.hasChapter) {
        _scheduleForCurrentChapter(forceRestart: true);
      }
      return true;
    } on DioException catch (err) {
      if (_disposed) return false;
      if (err.type == DioExceptionType.cancel) {
        _modelStatus = CaptionModelStatus.notInstalled;
        _modelError = null;
      } else {
        _modelStatus = CaptionModelStatus.error;
        _modelError = ApiError.messageFor(err);
      }
      _notify();
      return false;
    } catch (err) {
      if (_disposed) return false;
      _modelStatus = CaptionModelStatus.error;
      _modelError = err.toString();
      _notify();
      return false;
    } finally {
      if (identical(_modelCancelToken, token)) {
        _modelCancelToken = null;
      }
    }
  }

  void cancelModelDownload() {
    _modelCancelToken?.cancel('Cancelled by user');
  }

  Future<void> deleteModelPack() async {
    final packId = _selectedPackId;
    _cacheDirty = false;
    cancelModelDownload();
    _cancelActiveTranscription();
    if (_enabled) {
      _enabled = false;
      try {
        await appState.updateLocalSettings(<String, dynamic>{
          _enabledSettingKey: false,
        });
      } catch (_) {}
    }
    await _engine.dispose();
    await _modelStore.deleteModelPack(packId);
    await _deleteChapterCachesForPack(packId);
    if (_disposed) return;
    _installedPaths = null;
    _installedPacks[packId] = false;
    _missingFiles = CaptionModelPackSpec.packFor(packId).requiredInstalledFiles;
    _installedBytes = 0;
    _modelStatus = CaptionModelStatus.notInstalled;
    _downloadProgress = 0.0;
    _downloadReceivedBytes = 0;
    _modelError = null;
    _timeline.clear();
    _activeCueIndex = -1;
    _notify();
  }

  Future<void> clearCurrentChapterCache() async {
    final chapterId = _activeChapterId ?? playerState.currentChapter?.id;
    if (chapterId == null) return;
    _cacheDirty = false;
    if (_activeChapterId == chapterId) {
      _cancelActiveTranscription();
    }
    final file = await _chapterCacheFile(chapterId);
    if (await file.exists()) {
      try {
        await file.delete();
      } catch (_) {}
    }
    if (_activeChapterId == chapterId) {
      _resetActiveChapterTimeline();
      _notify();
    }
  }

  Future<void> retranscribeCurrentChapter() async {
    await clearCurrentChapterCache();
    if (_enabled && isModelInstalled && playerState.hasChapter) {
      _scheduleForCurrentChapter(forceRestart: true);
    }
  }

  void _onAppSettingsChanged() {
    if (_disposed) return;
    _syncSettingsFromApp();
  }

  void _syncSettingsFromApp() {
    final settings = appState.settings;
    final nested = asMap(settings['settings_json']);
    final nextEnabled = _readBool(settings, nested, _enabledSettingKey, false);
    final nextTurns =
        _readBool(settings, nested, _speakerTurnsSettingKey, true);
    final rawPack = _readString(settings, nested, _packSettingKey, '');
    final nextLanguage = CaptionRecognitionLanguage.fromCode(
      _readString(settings, nested, _languageSettingKey, ''),
    );
    final nextMirror = _readString(settings, nested, _mirrorSettingKey, '');
    final nextSource = CaptionDownloadSource.fromValue(
      _readString(settings, nested, _downloadSourceSettingKey, 'auto'),
    );

    var changed = false;
    if (rawPack.isNotEmpty) {
      _hasExplicitPackPreference = true;
      final parsedPack = CaptionModelPackId.fromId(rawPack);
      if (parsedPack != _selectedPackId) {
        _selectedPackId = parsedPack;
        changed = true;
        unawaited(refreshModelStatus());
      }
    }
    if (nextLanguage != _recognitionLanguage) {
      _recognitionLanguage = nextLanguage;
      changed = true;
    }
    if (nextEnabled != _enabled) {
      _enabled = nextEnabled;
      changed = true;
      if (!_enabled) {
        _cancelActiveTranscription();
      } else if (isModelInstalled && playerState.hasChapter) {
        _scheduleForCurrentChapter(forceRestart: true);
      }
    }
    if (nextTurns != _speakerTurnsEnabled) {
      _speakerTurnsEnabled = nextTurns;
      changed = true;
    }
    if (nextMirror != _modelDownloadMirror) {
      _modelDownloadMirror = nextMirror;
      changed = true;
    }
    if (nextSource != _downloadSource) {
      _downloadSource = nextSource;
      changed = true;
    }
    if (changed) _notify();
  }

  void _onPlayerChanged() {
    if (_disposed) return;
    final chapter = playerState.currentChapter;
    if (chapter == null) {
      if (_activeChapterId != null) {
        _flushDirtyCacheIfNeeded();
        _cancelActiveTranscription();
        _activeChapterId = null;
        _resetActiveChapterTimeline();
        _notify();
      }
      return;
    }

    if (chapter.id != _activeChapterId) {
      _flushDirtyCacheIfNeeded();
      _seekRestartTimer?.cancel();
      _seekRestartTimer = null;
      _pendingSeekTargetSeconds = null;
      _activeChapterId = chapter.id;
      _resetActiveChapterTimeline();
      _notify();
      if (_enabled && isModelInstalled) {
        _scheduleForCurrentChapter(forceRestart: true);
      }
      return;
    }

    if (!_enabled || !isModelInstalled) return;

    final pos = playerState.currentTime;
    final nextIndex = _timeline.activeCueIndexAt(pos);
    if (nextIndex != _activeCueIndex) {
      _activeCueIndex = nextIndex;
      _notify();
    }

    // Do not spam restarts while an error is shown (wait for Retry/chapter change),
    // or while model loading / chapter audio download is still in flight
    // (once ready, the loop automatically starts from the live playhead).
    if (_runtimeError != null) return;
    if (reachedChapterEnd) return;
    if (_isLoadingModel || _isPreparingAudio) return;

    if (!_cacheLoadedForActiveChapter) {
      if (!_loopRunning) {
        _scheduleForCurrentChapter(forceRestart: true);
      }
      return;
    }

    final posCoveredOrInFlight = _isPositionCoveredOrInFlight(pos);
    if (!posCoveredOrInFlight) {
      final pending = _pendingSeekTargetSeconds;
      final alreadyScheduledNearby = _seekRestartTimer != null &&
          _seekRestartTimer!.isActive &&
          pending != null &&
          (pos - pending).abs() <= 2.5;
      if (!alreadyScheduledNearby) {
        // Normal playback ticks advance by ~0.05-0.25s; keep the existing timer
        // alive instead of cancelling and starving it forever while playing.
        _pendingSeekTargetSeconds = pos;
        _seekRestartTimer?.cancel();
        _seekRestartTimer = Timer(const Duration(milliseconds: 250), () {
          _seekRestartTimer = null;
          _pendingSeekTargetSeconds = null;
          if (_disposed || !_enabled || !isModelInstalled) return;
          if (_runtimeError != null || _isLoadingModel || _isPreparingAudio) {
            return;
          }
          _scheduleForCurrentChapter(forceRestart: true);
        });
      }
      return;
    }

    _seekRestartTimer?.cancel();
    _seekRestartTimer = null;
    _pendingSeekTargetSeconds = null;

    if (!_loopRunning) {
      final chapterDuration = playerState.duration > 0
          ? playerState.duration
          : chapter.duration.toDouble();
      final nextCursor = CaptionCoverage.nextUncoveredCursor(
        ranges: _coveredRanges,
        playhead: pos,
        horizon: pos + (_lookaheadSeconds * 0.55),
        overlapSeconds: _overlapSeconds,
        reachedAudioTail: _reachedAudioTail,
        chapterDuration: chapterDuration,
      );
      if (nextCursor != null) {
        _scheduleForCurrentChapter(forceRestart: false);
      }
    }
  }

  bool _isPositionCoveredOrInFlight(double pos) {
    if (CaptionCoverage.rangeCovering(_coveredRanges, pos) != null) {
      return true;
    }
    if (_loopRunning && _activeCursorSeconds >= 0) {
      final minStart =
          _activeCursorSeconds <= 2.0 ? 0.0 : _activeCursorSeconds - 2.0;
      if (pos >= minStart &&
          pos <= _activeCursorSeconds + _regularWindowSeconds + 4.0) {
        return true;
      }
    }
    return false;
  }

  void _cancelActiveTranscription() {
    _seekRestartTimer?.cancel();
    _seekRestartTimer = null;
    _pendingSeekTargetSeconds = null;
    _jobGeneration++;
    _audioDownloadCancel?.cancel('Cancelled');
    _audioDownloadCancel = null;
    _isPreparingAudio = false;
    _isTranscribing = false;
    _isLoadingModel = false;
    _loopRunning = false;
    _activeCursorSeconds = -1;
    _notify();
  }

  void _scheduleForCurrentChapter({required bool forceRestart}) {
    final chapter = playerState.currentChapter;
    if (chapter == null || !_enabled || !isModelInstalled || _disposed) return;

    _activeChapterId = chapter.id;
    _seekRestartTimer?.cancel();
    _seekRestartTimer = null;
    _pendingSeekTargetSeconds = null;
    if (forceRestart) {
      // Preserve already-transcribed cues & covered ranges for this chapter so
      // seeking backwards or forwards never wipes previously recognized audio.
      _jobGeneration++;
      _audioDownloadCancel?.cancel('Restarted');
      _audioDownloadCancel = null;
      _activeCursorSeconds = -1;
      _runtimeError = null;
      _activeCueIndex = _timeline.activeCueIndexAt(playerState.currentTime);
      _notify();
    } else if (_loopRunning) {
      return;
    }

    final gen = _jobGeneration;
    unawaited(_runTranscriptionLoop(chapter, gen));
  }

  Future<void> _runTranscriptionLoop(
    Chapter chapter,
    int generation,
  ) async {
    _loopRunning = true;
    try {
      final chapterDuration = playerState.duration > 0
          ? playerState.duration
          : chapter.duration.toDouble();

      if (!_cacheLoadedForActiveChapter) {
        final cached = await _loadChapterCache(chapter.id);
        if (!_isJobAlive(generation, chapter.id)) return;
        _cacheLoadedForActiveChapter = true;
        if (cached != null && cached.cues.isNotEmpty) {
          _timeline.replaceAll(cached.cues);
          _coveredRanges = cached.ranges;
          _reachedAudioTail = cached.reachedEnd;
          _cacheDirty = false;
          _activeCueIndex = _timeline.activeCueIndexAt(playerState.currentTime);
          _runtimeError = null;
          _notify();
        }
      }

      final initialPlayhead = math.max(0.0, playerState.currentTime);
      final initialCursor = CaptionCoverage.nextUncoveredCursor(
        ranges: _coveredRanges,
        playhead: initialPlayhead,
        horizon: initialPlayhead + _lookaheadSeconds,
        overlapSeconds: _overlapSeconds,
        reachedAudioTail: _reachedAudioTail,
        chapterDuration: chapterDuration,
      );
      if (initialCursor == null) {
        return;
      }

      final paths = _installedPaths ??
          await _modelStore.resolveInstalledPaths(_selectedPackId);
      if (!_isJobAlive(generation, chapter.id)) return;
      if (paths == null) {
        _modelStatus = CaptionModelStatus.notInstalled;
        _notify();
        return;
      }
      _installedPaths = paths;

      _isLoadingModel = true;
      _runtimeError = null;
      _notify();
      await _engine.initialize(paths, language: _recognitionLanguage);
      if (!_isJobAlive(generation, chapter.id)) return;
      _isLoadingModel = false;
      _notify();

      final audioSource = await _prepareAudioFile(chapter, generation);
      if (!_isJobAlive(generation, chapter.id)) return;
      if (audioSource == null) {
        _runtimeError = appState.textForLocale(
          '暂无法获取当前章节音频用于字幕识别',
          'Unable to load chapter audio for subtitle recognition',
        );
        _notify();
        return;
      }

      _isTranscribing = true;
      _notify();

      final chapterOffset =
          audioSource.isSegmentFile ? chapter.startSeconds : 0.0;
      var windowsSinceSave = 0;
      var isFirstWindow = true;

      while (_isJobAlive(generation, chapter.id)) {
        final playhead = math.max(0.0, playerState.currentTime);
        final effectiveDuration = playerState.duration > 0
            ? playerState.duration
            : chapter.duration.toDouble();
        final horizon = playhead + _lookaheadSeconds;
        final cursor = CaptionCoverage.nextUncoveredCursor(
          ranges: _coveredRanges,
          playhead: playhead,
          horizon: horizon,
          overlapSeconds: _overlapSeconds,
          reachedAudioTail: _reachedAudioTail,
          chapterDuration: effectiveDuration,
        );
        if (cursor == null) {
          break;
        }
        _activeCursorSeconds = cursor;

        final desiredLen =
            isFirstWindow ? _initialWindowSeconds : _regularWindowSeconds;
        var windowLen = desiredLen;
        var expectedChapterEnd = false;
        final nextCoveredStart =
            CaptionCoverage.nextRangeStartAfter(_coveredRanges, cursor);
        if (nextCoveredStart != null &&
            cursor + windowLen >= nextCoveredStart) {
          // Bridge cleanly into the already-transcribed segment without
          // re-transcribing it.
          windowLen = math.max(1.0, (nextCoveredStart + 1.0) - cursor);
        }
        if (effectiveDuration > 0 && cursor + windowLen >= effectiveDuration) {
          windowLen = math.max(0.5, effectiveDuration - cursor);
          expectedChapterEnd = true;
        }

        final decoded = await _audioDecoder.decodeWindow(
          filePath: audioSource.filePath,
          startSeconds: chapterOffset + cursor,
          durationSeconds: windowLen,
        );
        if (!_isJobAlive(generation, chapter.id)) return;

        final windowReachedEnd = decoded.reachedEnd || expectedChapterEnd;
        final windowStart =
            math.max(0.0, decoded.actualStartSeconds - chapterOffset);
        final windowEnd = decoded.samples.isNotEmpty
            ? windowStart + decoded.durationSeconds
            : cursor + windowLen;

        if (decoded.samples.isNotEmpty) {
          final result = await _engine.transcribeWindow(
            samples: decoded.samples,
            sampleRate: decoded.sampleRate,
            windowStartSeconds: windowStart,
            enableSpeakerTurns: _speakerTurnsEnabled,
          );
          if (!_isJobAlive(generation, chapter.id)) return;

          final windowCues = CaptionTimeline.buildCuesForWindow(
            tokens: result.tokens,
            punctuatedText: result.punctuatedText,
            voiceTurns: result.voiceTurns,
            reachedAudioEnd: windowReachedEnd,
          );
          _timeline.mergeWindowCues(
            windowCues,
            windowStartSeconds: windowStart,
            windowEndSeconds: windowEnd,
          );
        }

        final coveredEnd = windowReachedEnd && effectiveDuration > 0
            ? math.max(windowEnd, effectiveDuration)
            : math.max(windowEnd, cursor + 0.5);
        _coveredRanges = CaptionCoverage.addRange(
          _coveredRanges,
          math.min(cursor, windowStart),
          coveredEnd,
        );
        if (windowReachedEnd) {
          _reachedAudioTail = true;
        }
        _cacheDirty = _cacheDirty || !_timeline.isEmpty;
        windowsSinceSave++;
        _activeCueIndex = _timeline.activeCueIndexAt(playerState.currentTime);
        _runtimeError = null;
        _notify();

        if (windowReachedEnd) {
          if (!_timeline.isEmpty) {
            await _persistActiveChapterCache(chapter.id);
          }
          break;
        }

        if (windowsSinceSave >= 3 && _cacheDirty && !_timeline.isEmpty) {
          windowsSinceSave = 0;
          unawaited(_persistActiveChapterCache(chapter.id));
        }

        isFirstWindow = false;
      }

      if (_isJobAlive(generation, chapter.id) &&
          _cacheDirty &&
          !_timeline.isEmpty) {
        await _persistActiveChapterCache(chapter.id);
      }
    } catch (err) {
      if (_isJobAlive(generation, chapter.id)) {
        _runtimeError = ApiError.messageFor(err);
      }
    } finally {
      if (_isJobAlive(generation, chapter.id)) {
        _isLoadingModel = false;
        _isPreparingAudio = false;
        _isTranscribing = false;
        _loopRunning = false;
        _activeCursorSeconds = -1;
        _notify();
      } else if (generation == _jobGeneration) {
        _loopRunning = false;
        _activeCursorSeconds = -1;
      }
    }
  }

  Future<_PreparedAudioSource?> _prepareAudioFile(
    Chapter chapter,
    int generation,
  ) async {
    if (_preparedChapterId == chapter.id && _preparedAudioPath != null) {
      if (await File(_preparedAudioPath!).exists()) {
        return _PreparedAudioSource(
          filePath: _preparedAudioPath!,
          isSegmentFile: _preparedIsSegmentFile,
        );
      }
    }

    final rawPath = chapter.path.trim();
    final uri = Uri.tryParse(rawPath);
    if (uri != null && uri.scheme == 'file') {
      final local = uri.toFilePath();
      if (await File(local).exists()) {
        _rememberPrepared(chapter.id, local, chapter.isSegmented);
        return _PreparedAudioSource(
          filePath: local,
          isSegmentFile: chapter.isSegmented,
        );
      }
    }

    final downloaded = await downloadState.localPathForChapter(chapter.id);
    if (!_isJobAlive(generation, chapter.id)) return null;
    if (downloaded != null && await File(downloaded).exists()) {
      _rememberPrepared(chapter.id, downloaded, chapter.isSegmented);
      return _PreparedAudioSource(
        filePath: downloaded,
        isSegmentFile: chapter.isSegmented,
      );
    }

    if (appState.offlineMode || appState.activeUrl.isEmpty) return null;

    _isPreparingAudio = true;
    _notify();

    try {
      final cacheDir = await _audioCacheDirectory();
      final sep = Platform.pathSeparator;
      final safeId = chapter.id.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final existingCached = await _findExistingCachedAudio(cacheDir, safeId);
      if (existingCached != null) {
        _rememberPrepared(chapter.id, existingCached, chapter.isSegmented);
        return _PreparedAudioSource(
          filePath: existingCached,
          isSegmentFile: chapter.isSegmented,
        );
      }

      final cancel = CancelToken();
      _audioDownloadCancel = cancel;
      final dio = _audioDio ??= _createAudioDio();

      final headers = Map<String, String>.from(appState.api.authHeaders)
        ..removeWhere((k, _) => k.toLowerCase() == 'authorization');

      final url = _audioFetchUrl(chapter.id);
      final response = await _requestAudioStreamWithRetry(
        dio: dio,
        url: url,
        headers: headers,
        cancelToken: cancel,
        generation: generation,
        chapterId: chapter.id,
      );
      if (response == null || !_isJobAlive(generation, chapter.id)) return null;

      final resolvedExt = _audioExtensionFromResponse(response, chapter);
      final targetPath = '${cacheDir.path}$sep$safeId$resolvedExt';
      final targetFile = File(targetPath);
      final partPath = '$targetPath.part';
      final partFile = File(partPath);

      final contentLength = int.tryParse(
            response.headers.value(HttpHeaders.contentLengthHeader) ?? '',
          ) ??
          0;
      if (contentLength > _maxCachedAudioBytes && chapter.isSegmented) {
        // Drain the unused full-file response before requesting chapter MP3.
        try {
          await response.data?.stream.take(0).drain<void>();
        } catch (_) {}
        final fallbackUrl = _audioFetchUrl(
          chapter.id,
          transcodeFormat: 'mp3',
          seek: chapter.startSeconds,
        );
        final mp3TargetPath = '${cacheDir.path}$sep$safeId.mp3';
        final mp3PartFile = File('$mp3TargetPath.part');
        await _streamToFile(
          dio: dio,
          url: fallbackUrl,
          headers: headers,
          partFile: mp3PartFile,
          maxBytes: _maxCachedAudioBytes,
          cancelToken: cancel,
        );
        if (!_isJobAlive(generation, chapter.id)) {
          await _safeDelete(mp3PartFile);
          return null;
        }
        final mp3TargetFile = File(mp3TargetPath);
        if (await mp3TargetFile.exists()) await mp3TargetFile.delete();
        await mp3PartFile.rename(mp3TargetPath);
        unawaited(_pruneAudioCache(cacheDir, keepPath: mp3TargetPath));
        _rememberPrepared(chapter.id, mp3TargetPath, false);
        return _PreparedAudioSource(
          filePath: mp3TargetPath,
          isSegmentFile: false,
        );
      }

      final sink = partFile.openWrite(mode: FileMode.writeOnly);
      var written = 0;
      try {
        final stream = response.data?.stream;
        if (stream == null) return null;
        await for (final chunk in stream) {
          if (!_isJobAlive(generation, chapter.id) || cancel.isCancelled) {
            throw DioException.requestCancelled(
              requestOptions: response.requestOptions,
              reason: 'Cancelled',
            );
          }
          sink.add(chunk);
          written += chunk.length;
          if (written >= _maxCachedAudioBytes) break;
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (!_isJobAlive(generation, chapter.id)) {
        await _safeDelete(partFile);
        return null;
      }

      if (await targetFile.exists()) await targetFile.delete();
      await partFile.rename(targetPath);
      unawaited(_pruneAudioCache(cacheDir, keepPath: targetPath));
      _rememberPrepared(chapter.id, targetPath, chapter.isSegmented);
      return _PreparedAudioSource(
        filePath: targetPath,
        isSegmentFile: chapter.isSegmented,
      );
    } on DioException catch (err) {
      if (err.type == DioExceptionType.cancel) return null;
      rethrow;
    } finally {
      _audioDownloadCancel = null;
      if (_isJobAlive(generation, chapter.id)) {
        _isPreparingAudio = false;
        _notify();
      }
    }
  }

  Dio _createAudioDio() {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(minutes: 3),
      followRedirects: true,
      maxRedirects: 6,
    ));
    configureApiHttpAdapter(
      dio,
      allowBadCertificate: () => appState.fnConnectIgnoreSsl,
    );
    return dio;
  }

  String _audioFetchUrl(
    String chapterId, {
    String? transcodeFormat,
    double? seek,
  }) {
    final base = playerState.streamUrl(
      chapterId,
      transcodeFormat: transcodeFormat,
      seek: seek,
    );
    final uri = Uri.tryParse(base);
    if (uri == null) return base;
    final params = Map<String, String>.from(uri.queryParameters);
    params['download'] = '1';
    return uri.replace(queryParameters: params).toString();
  }

  Future<Response<ResponseBody>?> _requestAudioStreamWithRetry({
    required Dio dio,
    required String url,
    required Map<String, String> headers,
    required CancelToken cancelToken,
    required int generation,
    required String chapterId,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (!_isJobAlive(generation, chapterId) || cancelToken.isCancelled) {
        return null;
      }
      final response = await dio.get<ResponseBody>(
        url,
        options: Options(
          responseType: ResponseType.stream,
          headers: headers.isEmpty ? null : headers,
          validateStatus: (_) => true,
        ),
        cancelToken: cancelToken,
      );
      final status = response.statusCode ?? 0;
      if (status >= 200 && status < 300) {
        return response;
      }
      final errorMessage = await _readStreamErrorMessage(response);
      if ((status == 502 || status == 503) && attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        continue;
      }
      throw StateError(errorMessage);
    }
    return null;
  }

  Future<String> _readStreamErrorMessage(
    Response<ResponseBody> response,
  ) async {
    final status = response.statusCode ?? 0;
    final body = response.data;
    if (body != null) {
      final bytes = <int>[];
      try {
        await for (final chunk in body.stream) {
          bytes.addAll(chunk);
          if (bytes.length >= 16384) break;
        }
      } catch (_) {}
      if (bytes.isNotEmpty) {
        final rawText = utf8.decode(bytes, allowMalformed: true).trim();
        try {
          final parsed = jsonDecode(rawText);
          final apiError = ApiError.from(parsed);
          final msg = apiError?.message?.trim();
          if (msg != null && msg.isNotEmpty) {
            if (msg.contains('XM session limit reached')) {
              return appState.textForLocale(
                '服务端加密音频解密通道已占满，请稍后重试或在服务端重启应用',
                'Server decryption sessions are busy; please retry shortly',
              );
            }
            return msg;
          }
        } catch (_) {}
      }
    }
    return appState.textForLocale(
      '获取章节音频失败（HTTP $status）',
      'Failed to fetch chapter audio (HTTP $status)',
    );
  }

  Future<String?> _findExistingCachedAudio(
    Directory cacheDir,
    String safeId,
  ) async {
    try {
      final prefix = '$safeId.';
      await for (final entity in cacheDir.list()) {
        if (entity is! File) continue;
        final name =
            entity.uri.pathSegments.isEmpty ? '' : entity.uri.pathSegments.last;
        if (name.startsWith(prefix) && !name.endsWith('.part')) {
          if (await entity.length() > 0) return entity.path;
        }
      }
    } catch (_) {}
    return null;
  }

  static String _audioExtensionFromResponse(
    Response<ResponseBody> response,
    Chapter chapter,
  ) {
    final downloadExt =
        response.headers.value('x-download-extension')?.trim().toLowerCase();
    if (downloadExt != null && downloadExt.isNotEmpty) {
      return downloadExt.startsWith('.') ? downloadExt : '.$downloadExt';
    }
    final contentType = response.headers
            .value(HttpHeaders.contentTypeHeader)
            ?.split(';')
            .first
            .trim()
            .toLowerCase() ??
        '';
    if (contentType.contains('mp4') || contentType.contains('m4a')) {
      return '.m4a';
    }
    if (contentType.contains('mpeg') || contentType.contains('mp3')) {
      return '.mp3';
    }
    if (contentType.contains('flac')) return '.flac';
    if (contentType.contains('ogg')) return '.ogg';
    if (contentType.contains('opus')) return '.opus';
    if (contentType.contains('wav')) return '.wav';
    if (contentType.contains('aac')) return '.aac';
    return _audioExtensionForChapter(chapter);
  }

  Future<void> _streamToFile({
    required Dio dio,
    required String url,
    required Map<String, String> headers,
    required File partFile,
    required int maxBytes,
    required CancelToken cancelToken,
  }) async {
    final response = await dio.get<ResponseBody>(
      url,
      options: Options(
        responseType: ResponseType.stream,
        headers: headers.isEmpty ? null : headers,
      ),
      cancelToken: cancelToken,
    );
    final sink = partFile.openWrite(mode: FileMode.writeOnly);
    var written = 0;
    try {
      final stream = response.data?.stream;
      if (stream == null) return;
      await for (final chunk in stream) {
        if (cancelToken.isCancelled) break;
        sink.add(chunk);
        written += chunk.length;
        if (written >= maxBytes) break;
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  void _rememberPrepared(String chapterId, String path, bool isSegmentFile) {
    _preparedChapterId = chapterId;
    _preparedAudioPath = path;
    _preparedIsSegmentFile = isSegmentFile;
  }

  bool _isJobAlive(int generation, String chapterId) {
    return !_disposed &&
        _enabled &&
        generation == _jobGeneration &&
        playerState.currentChapter?.id == chapterId;
  }

  Future<Directory> _audioCacheDirectory() async {
    final tmp = await _tempDirectoryProvider();
    final sep = Platform.pathSeparator;
    final dir = Directory('${tmp.path}${sep}caption_audio_cache');
    await dir.create(recursive: true);
    return dir;
  }

  Future<void> _pruneAudioCache(Directory dir, {String? keepPath}) async {
    try {
      final files = await dir
          .list()
          .where((e) => e is File && !e.path.endsWith('.part'))
          .cast<File>()
          .toList();
      if (files.length <= _maxCachedAudioFiles) return;
      final stats = <({File file, DateTime modified})>[];
      for (final f in files) {
        stats.add((file: f, modified: (await f.stat()).modified));
      }
      stats.sort((a, b) => b.modified.compareTo(a.modified));
      for (final item in stats.skip(_maxCachedAudioFiles)) {
        if (item.file.path == keepPath) continue;
        await _safeDelete(item.file);
      }
    } catch (_) {}
  }

  String get _activeCacheSignature {
    final lang = selectedPack.supportsLanguageSelection
        ? (_recognitionLanguage.code.isEmpty
            ? 'auto'
            : _recognitionLanguage.code)
        : 'zh';
    return '${_selectedPackId.id}_$lang';
  }

  Future<File> _chapterCacheFile(
    String chapterId, {
    String? signature,
  }) async {
    final base = await _supportDirectoryProvider();
    final sep = Platform.pathSeparator;
    final dir = Directory('${base.path}${sep}CaptionCache');
    await dir.create(recursive: true);
    final safe = chapterId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return File(
      '${dir.path}$sep${safe}_${signature ?? _activeCacheSignature}.json',
    );
  }

  void _flushDirtyCacheIfNeeded() {
    final chapterId = _activeChapterId;
    if (!_cacheDirty ||
        chapterId == null ||
        _timeline.isEmpty ||
        _coveredRanges.isEmpty) {
      return;
    }
    _cacheDirty = false;
    final cues = List<CaptionCue>.from(_timeline.cues);
    final ranges = List<CaptionTimeRange>.from(_coveredRanges);
    final reachedEnd = _reachedAudioTail;
    final signature = _activeCacheSignature;
    unawaited(_saveChapterCacheSnapshot(
      chapterId: chapterId,
      signature: signature,
      cues: cues,
      ranges: ranges,
      reachedEnd: reachedEnd,
    ));
  }

  Future<void> _persistActiveChapterCache(String chapterId) async {
    if (_timeline.isEmpty || _coveredRanges.isEmpty) return;
    _cacheDirty = false;
    await _saveChapterCacheSnapshot(
      chapterId: chapterId,
      signature: _activeCacheSignature,
      cues: List<CaptionCue>.from(_timeline.cues),
      ranges: List<CaptionTimeRange>.from(_coveredRanges),
      reachedEnd: _reachedAudioTail,
    );
  }

  Future<_CachedChapterCaptions?> _loadChapterCache(String chapterId) async {
    if (!isSupportedPlatform) return null;
    try {
      final file = await _chapterCacheFile(chapterId);
      if (!await file.exists()) return null;

      final stat = await file.stat();
      if (DateTime.now().difference(stat.modified) > _chapterCacheTtl) {
        await _safeDelete(file);
        return null;
      }

      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map<String, dynamic>) {
        await _safeDelete(file);
        return null;
      }
      if (raw['pack'] != _activeCacheSignature) {
        return null;
      }
      final savedAt = DateTime.tryParse(raw['savedAt']?.toString() ?? '');
      if (savedAt != null &&
          DateTime.now().difference(savedAt) > _chapterCacheTtl) {
        await _safeDelete(file);
        return null;
      }
      final list = raw['cues'];
      if (list is! List<dynamic>) return null;
      final cues = list
          .whereType<Map<String, dynamic>>()
          .map(CaptionCue.fromJson)
          .where((c) => c.text.trim().isNotEmpty)
          .toList(growable: false);
      if (cues.isEmpty) {
        await _safeDelete(file);
        return null;
      }

      final rawRanges = raw['ranges'];
      final List<CaptionTimeRange> ranges;
      if (rawRanges is List<dynamic> && rawRanges.isNotEmpty) {
        ranges = CaptionCoverage.normalize(
          rawRanges
              .whereType<Map<String, dynamic>>()
              .map(CaptionTimeRange.fromJson)
              .toList(growable: false),
        );
      } else {
        final startSeconds = (raw['startSeconds'] as num?)?.toDouble() ??
            cues.first.startSeconds;
        final untilSeconds =
            (raw['untilSeconds'] as num?)?.toDouble() ?? cues.last.endSeconds;
        ranges = CaptionCoverage.normalize(<CaptionTimeRange>[
          CaptionTimeRange(start: startSeconds, end: untilSeconds),
        ]);
      }
      if (ranges.isEmpty) return null;

      final reachedEnd = raw['reachedEnd'] == true;
      try {
        await file.setLastModified(DateTime.now());
      } catch (_) {}
      return _CachedChapterCaptions(
        cues: cues,
        ranges: ranges,
        reachedEnd: reachedEnd,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveChapterCacheSnapshot({
    required String chapterId,
    required String signature,
    required List<CaptionCue> cues,
    required List<CaptionTimeRange> ranges,
    required bool reachedEnd,
  }) async {
    if (!isSupportedPlatform || cues.isEmpty || ranges.isEmpty) return;
    try {
      final file = await _chapterCacheFile(chapterId, signature: signature);
      final normalizedRanges = CaptionCoverage.normalize(ranges);
      final payload = jsonEncode(<String, dynamic>{
        'pack': signature,
        'reachedEnd': reachedEnd,
        'ranges': [for (final range in normalizedRanges) range.toJson()],
        'savedAt': DateTime.now().toIso8601String(),
        'cues': [for (final cue in cues) cue.toJson()],
      });
      await file.writeAsString(payload);
      unawaited(_pruneChapterCache(file.parent, keepPath: file.path));
    } catch (_) {}
  }

  Future<void> _deleteChapterCachesForPack(CaptionModelPackId packId) async {
    if (!isSupportedPlatform) return;
    try {
      final base = await _supportDirectoryProvider();
      final sep = Platform.pathSeparator;
      final dir = Directory('${base.path}${sep}CaptionCache');
      if (!await dir.exists()) return;
      final marker = '_${packId.id}_';
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.json')) {
          final name = entity.uri.pathSegments.isEmpty
              ? ''
              : entity.uri.pathSegments.last;
          if (name.contains(marker)) {
            await _safeDelete(entity);
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _pruneChapterCache(Directory dir, {String? keepPath}) async {
    try {
      final files = await dir
          .list()
          .where((e) => e is File && e.path.endsWith('.json'))
          .cast<File>()
          .toList();
      final now = DateTime.now();
      final stats = <({File file, DateTime modified})>[];
      for (final f in files) {
        final modified = (await f.stat()).modified;
        if (f.path != keepPath && now.difference(modified) > _chapterCacheTtl) {
          await _safeDelete(f);
          continue;
        }
        stats.add((file: f, modified: modified));
      }
      if (stats.length <= _maxCachedChapterFiles) return;
      stats.sort((a, b) => b.modified.compareTo(a.modified));
      for (final item in stats.skip(_maxCachedChapterFiles)) {
        if (item.file.path == keepPath) continue;
        await _safeDelete(item.file);
      }
    } catch (_) {}
  }

  static String _audioExtensionForChapter(Chapter chapter) {
    final path = chapter.path.toLowerCase();
    for (final ext in const [
      '.m4a',
      '.m4b',
      '.mp3',
      '.flac',
      '.ogg',
      '.opus',
      '.wav',
      '.aac',
      '.wma'
    ]) {
      if (path.endsWith(ext)) return ext;
    }
    return '.mp3';
  }

  static Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  static bool _readBool(
    Map<String, dynamic> settings,
    Map<String, dynamic> nested,
    String key,
    bool fallback,
  ) {
    for (final src in [settings, nested]) {
      final val = src[key];
      if (val is bool) return val;
      if (val is num) return val != 0;
      if (val is String) {
        final low = val.trim().toLowerCase();
        if (low == 'true' || low == '1') return true;
        if (low == 'false' || low == '0') return false;
      }
    }
    return fallback;
  }

  static String _readString(
    Map<String, dynamic> settings,
    Map<String, dynamic> nested,
    String key,
    String fallback,
  ) {
    for (final src in [settings, nested]) {
      final val = src[key];
      if (val is String) return val;
    }
    return fallback;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _flushDirtyCacheIfNeeded();
    _disposed = true;
    _seekRestartTimer?.cancel();
    _jobGeneration++;
    _modelCancelToken?.cancel('Disposed');
    _audioDownloadCancel?.cancel('Disposed');
    _audioDio?.close(force: true);
    playerState.removeListener(_onPlayerChanged);
    appState.removeListener(_onAppSettingsChanged);
    unawaited(_engine.dispose());
    super.dispose();
  }
}

class _PreparedAudioSource {
  const _PreparedAudioSource({
    required this.filePath,
    required this.isSegmentFile,
  });

  final String filePath;
  final bool isSegmentFile;
}

class _CachedChapterCaptions {
  const _CachedChapterCaptions({
    required this.cues,
    required this.ranges,
    required this.reachedEnd,
  });

  final List<CaptionCue> cues;
  final List<CaptionTimeRange> ranges;
  final bool reachedEnd;
}
