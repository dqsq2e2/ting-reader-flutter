import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

import 'caption_models.dart';

/// Raw inference output for one decoded 16 kHz PCM audio window.
class CaptionWindowInferenceResult {
  const CaptionWindowInferenceResult({
    required this.tokens,
    required this.punctuatedText,
    required this.voiceTurns,
  });

  final List<CaptionToken> tokens;
  final String punctuatedText;
  final List<VoiceTurnSegment> voiceTurns;
}

/// Interface for local caption inference (allows dependency injection in tests).
abstract class CaptionInferenceEngine {
  Future<void> initialize(
    InstalledCaptionModelPaths paths, {
    CaptionRecognitionLanguage language = CaptionRecognitionLanguage.auto,
  });

  Future<CaptionWindowInferenceResult> transcribeWindow({
    required Float32List samples,
    required int sampleRate,
    required double windowStartSeconds,
    required bool enableSpeakerTurns,
  });

  Future<void> dispose();
}

/// Dedicated background-isolate worker hosting `sherpa_onnx` models so model
/// loading and ONNX CPU inference never block the Flutter UI thread.
class SherpaOnnxCaptionWorker implements CaptionInferenceEngine {
  Isolate? _isolate;
  SendPort? _workerPort;
  ReceivePort? _receivePort;
  StreamSubscription<dynamic>? _receiveSub;
  int _nextRequestId = 1;
  final Map<int, Completer<Map<Object?, Object?>>> _pending = {};
  InstalledCaptionModelPaths? _loadedPaths;
  CaptionRecognitionLanguage _loadedLanguage = CaptionRecognitionLanguage.auto;
  bool _disposed = false;

  @override
  Future<void> initialize(
    InstalledCaptionModelPaths paths, {
    CaptionRecognitionLanguage language = CaptionRecognitionLanguage.auto,
  }) async {
    if (_disposed) {
      throw StateError('SherpaOnnxCaptionWorker is disposed');
    }
    if (kIsWeb) {
      throw UnsupportedError(
        'Local Sherpa-ONNX worker is not supported on web',
      );
    }
    final languageMatches = paths.engineType != CaptionEngineType.senseVoice ||
        _loadedLanguage == language;
    if (_loadedPaths != null &&
        _loadedPaths!.directoryPath == paths.directoryPath &&
        _loadedPaths!.packId == paths.packId &&
        languageMatches &&
        _workerPort != null) {
      return;
    }

    await _ensureIsolateStarted();
    await _sendRequest(<String, Object?>{
      'type': 'init',
      'paths': paths.toMap(),
      'language': language.code,
    });
    _loadedPaths = paths;
    _loadedLanguage = language;
  }

  @override
  Future<CaptionWindowInferenceResult> transcribeWindow({
    required Float32List samples,
    required int sampleRate,
    required double windowStartSeconds,
    required bool enableSpeakerTurns,
  }) async {
    if (_disposed || _workerPort == null || _loadedPaths == null) {
      throw StateError('SherpaOnnxCaptionWorker is not initialized');
    }
    if (samples.isEmpty) {
      return const CaptionWindowInferenceResult(
        tokens: <CaptionToken>[],
        punctuatedText: '',
        voiceTurns: <VoiceTurnSegment>[],
      );
    }

    final transferable = TransferableTypedData.fromList(<TypedData>[samples]);
    final response = await _sendRequest(<String, Object?>{
      'type': 'transcribe',
      'pcm': transferable,
      'sampleRate': sampleRate,
      'windowStartSeconds': windowStartSeconds,
      'enableSpeakerTurns': enableSpeakerTurns,
    });

    final rawTokens = (response['tokens'] as List<Object?>?) ?? const [];
    final rawTimes = (response['timestamps'] as List<Object?>?) ?? const [];
    final tokenCount =
        rawTokens.length < rawTimes.length ? rawTokens.length : rawTimes.length;
    final tokens = <CaptionToken>[
      for (var i = 0; i < tokenCount; i++)
        CaptionToken(
          text: rawTokens[i]?.toString() ?? '',
          timestampSeconds:
              (rawTimes[i] as num?)?.toDouble() ?? windowStartSeconds,
        ),
    ];

    final punctuatedText = response['punctuatedText']?.toString() ?? '';

    final rawTurns = (response['voiceTurns'] as List<Object?>?) ?? const [];
    final voiceTurns = <VoiceTurnSegment>[];
    for (final item in rawTurns) {
      if (item is List<Object?> && item.length >= 3) {
        voiceTurns.add(VoiceTurnSegment(
          startSeconds: (item[0] as num?)?.toDouble() ?? windowStartSeconds,
          endSeconds: (item[1] as num?)?.toDouble() ?? windowStartSeconds,
          speakerId: (item[2] as num?)?.toInt() ?? 0,
        ));
      }
    }

    return CaptionWindowInferenceResult(
      tokens: tokens,
      punctuatedText: punctuatedText,
      voiceTurns: voiceTurns,
    );
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    final port = _workerPort;
    _workerPort = null;
    _loadedPaths = null;

    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('Caption worker disposed'));
      }
    }
    _pending.clear();

    if (port != null) {
      try {
        port.send(<String, Object?>{'type': 'shutdown'});
      } catch (_) {}
    }

    await _receiveSub?.cancel();
    _receiveSub = null;
    _receivePort?.close();
    _receivePort = null;

    final iso = _isolate;
    _isolate = null;
    if (iso != null) {
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        try {
          iso.kill(priority: Isolate.immediate);
        } catch (_) {}
      });
    }
  }

  Future<void> _ensureIsolateStarted() async {
    if (_workerPort != null) return;
    final receivePort = ReceivePort();
    _receivePort = receivePort;
    final ready = Completer<SendPort>();

    _receiveSub = receivePort.listen((dynamic message) {
      if (message is SendPort) {
        if (!ready.isCompleted) ready.complete(message);
        return;
      }
      if (message is Map<Object?, Object?>) {
        final id = (message['id'] as num?)?.toInt();
        if (id == null) return;
        final completer = _pending.remove(id);
        if (completer == null || completer.isCompleted) return;
        final error = message['error'];
        if (error != null) {
          completer.completeError(Exception(error.toString()));
        } else {
          completer.complete(message);
        }
      }
    });

    _isolate = await Isolate.spawn<SendPort>(
      _captionWorkerEntryPoint,
      receivePort.sendPort,
      debugName: 'ting_caption_sherpa_worker',
    );
    _workerPort = await ready.future.timeout(const Duration(seconds: 15));
  }

  Future<Map<Object?, Object?>> _sendRequest(Map<String, Object?> payload) {
    final port = _workerPort;
    if (port == null) {
      return Future<Map<Object?, Object?>>.error(
        StateError('Caption worker isolate is not running'),
      );
    }
    final id = _nextRequestId++;
    final completer = Completer<Map<Object?, Object?>>();
    _pending[id] = completer;
    port.send(<String, Object?>{
      ...payload,
      'id': id,
    });
    return completer.future;
  }
}

void _captionWorkerEntryPoint(SendPort mainPort) {
  final workerPort = ReceivePort();
  mainPort.send(workerPort.sendPort);

  var bindingsInitialized = false;
  CaptionEngineType activeEngine = CaptionEngineType.senseVoice;
  sherpa_onnx.OnlineRecognizer? onlineRecognizer;
  sherpa_onnx.OfflineRecognizer? offlineRecognizer;
  sherpa_onnx.OfflinePunctuation? punctuator;
  sherpa_onnx.OfflineSpeakerDiarization? diarizer;

  void freeNativeModels() {
    try {
      onlineRecognizer?.free();
    } catch (_) {}
    onlineRecognizer = null;
    try {
      offlineRecognizer?.free();
    } catch (_) {}
    offlineRecognizer = null;
    try {
      punctuator?.free();
    } catch (_) {}
    punctuator = null;
    try {
      diarizer?.free();
    } catch (_) {}
    diarizer = null;
  }

  workerPort.listen((dynamic raw) {
    if (raw is! Map<Object?, Object?>) return;
    final type = raw['type']?.toString();
    final id = raw['id'];

    if (type == 'shutdown') {
      freeNativeModels();
      workerPort.close();
      return;
    }

    try {
      if (type == 'init') {
        if (!bindingsInitialized) {
          sherpa_onnx.initBindings();
          bindingsInitialized = true;
        }
        freeNativeModels();
        final pathsMap = raw['paths'] as Map<Object?, Object?>;
        final paths = InstalledCaptionModelPaths.fromMap(pathsMap);
        final languageCode = (raw['language']?.toString() ?? '').trim();
        activeEngine = paths.engineType;

        if (activeEngine == CaptionEngineType.senseVoice) {
          // Multilingual SenseVoice INT8 (zh / en / ja / ko / yue) with
          // built-in punctuation and inverse text normalization.
          offlineRecognizer = sherpa_onnx.OfflineRecognizer(
            sherpa_onnx.OfflineRecognizerConfig(
              feat: const sherpa_onnx.FeatureConfig(
                sampleRate: 16000,
                featureDim: 80,
              ),
              model: sherpa_onnx.OfflineModelConfig(
                senseVoice: sherpa_onnx.OfflineSenseVoiceModelConfig(
                  model: paths.senseVoiceModelPath,
                  language: languageCode,
                  useInverseTextNormalization: true,
                ),
                tokens: paths.tokensPath,
                numThreads: 2,
                provider: 'cpu',
                debug: false,
              ),
              decodingMethod: 'greedy_search',
            ),
          );
        } else {
          // Streaming Zipformer Transducer INT8 + CT-Transformer Punctuation.
          onlineRecognizer = sherpa_onnx.OnlineRecognizer(
            sherpa_onnx.OnlineRecognizerConfig(
              feat: const sherpa_onnx.FeatureConfig(
                sampleRate: 16000,
                featureDim: 80,
              ),
              model: sherpa_onnx.OnlineModelConfig(
                transducer: sherpa_onnx.OnlineTransducerModelConfig(
                  encoder: paths.encoderPath,
                  decoder: paths.decoderPath,
                  joiner: paths.joinerPath,
                ),
                tokens: paths.tokensPath,
                numThreads: 2,
                provider: 'cpu',
                debug: false,
              ),
              decodingMethod: 'greedy_search',
              enableEndpoint: false,
            ),
          );

          punctuator = sherpa_onnx.OfflinePunctuation(
            config: sherpa_onnx.OfflinePunctuationConfig(
              model: sherpa_onnx.OfflinePunctuationModelConfig(
                ctTransformer: paths.punctuationPath,
                numThreads: 1,
                provider: 'cpu',
                debug: false,
              ),
            ),
          );
        }

        // Auxiliary pyannote + CAMPPlus speaker-turn & pause analyzer.
        try {
          diarizer = sherpa_onnx.OfflineSpeakerDiarization(
            sherpa_onnx.OfflineSpeakerDiarizationConfig(
              segmentation: sherpa_onnx.OfflineSpeakerSegmentationModelConfig(
                pyannote:
                    sherpa_onnx.OfflineSpeakerSegmentationPyannoteModelConfig(
                  model: paths.speakerSegmentationPath,
                ),
                numThreads: 1,
                provider: 'cpu',
                debug: false,
              ),
              embedding: sherpa_onnx.SpeakerEmbeddingExtractorConfig(
                model: paths.speakerEmbeddingPath,
                numThreads: 1,
                provider: 'cpu',
                debug: false,
              ),
              clustering: const sherpa_onnx.FastClusteringConfig(
                numClusters: -1,
                threshold: 0.55,
              ),
              minDurationOn: 0.25,
              minDurationOff: 0.55,
            ),
          );
        } catch (_) {
          diarizer = null;
        }

        mainPort.send(<String, Object?>{'id': id, 'ok': true});
        return;
      }

      if (type == 'transcribe') {
        final transferable = raw['pcm'] as TransferableTypedData;
        final byteBuffer = transferable.materialize();
        final samples = byteBuffer.asFloat32List();
        final sampleRate = (raw['sampleRate'] as num?)?.toInt() ?? 16000;
        final windowStart =
            (raw['windowStartSeconds'] as num?)?.toDouble() ?? 0.0;
        final enableSpeakerTurns = raw['enableSpeakerTurns'] == true;

        late final List<String> rawTokens;
        late final List<double> rawTimestamps;
        var punctuated = '';

        if (activeEngine == CaptionEngineType.senseVoice) {
          final activeOffline = offlineRecognizer;
          if (activeOffline == null) {
            throw StateError('Offline recognizer not initialized');
          }
          final stream = activeOffline.createStream();
          try {
            stream.acceptWaveform(samples: samples, sampleRate: sampleRate);
            activeOffline.decode(stream);
            final result = activeOffline.getResult(stream);
            rawTokens = result.tokens;
            rawTimestamps = result.timestamps;
            punctuated = result.text;
          } finally {
            stream.free();
          }
        } else {
          final activeOnline = onlineRecognizer;
          if (activeOnline == null) {
            throw StateError('Online recognizer not initialized');
          }
          final stream = activeOnline.createStream();
          try {
            final chunkSamples = sampleRate ~/ 2;
            for (var offset = 0;
                offset < samples.length;
                offset += chunkSamples) {
              final end = (offset + chunkSamples) > samples.length
                  ? samples.length
                  : (offset + chunkSamples);
              stream.acceptWaveform(
                samples: Float32List.sublistView(samples, offset, end),
                sampleRate: sampleRate,
              );
              while (activeOnline.isReady(stream)) {
                activeOnline.decode(stream);
              }
            }
            stream.acceptWaveform(
              samples: Float32List((sampleRate * 0.4).round()),
              sampleRate: sampleRate,
            );
            stream.inputFinished();
            while (activeOnline.isReady(stream)) {
              activeOnline.decode(stream);
            }
            final result = activeOnline.getResult(stream);
            rawTokens = result.tokens;
            rawTimestamps = result.timestamps;
            punctuated = result.text;
          } finally {
            stream.free();
          }

          final activePunctuator = punctuator;
          if (activePunctuator != null && punctuated.trim().isNotEmpty) {
            try {
              final restored = activePunctuator.addPunct(punctuated);
              if (restored.trim().isNotEmpty) {
                punctuated = restored;
              }
            } catch (_) {}
          }
        }

        final shiftedTimestamps = <double>[
          for (final ts in rawTimestamps) windowStart + ts,
        ];

        final voiceTurns = <List<Object>>[];
        final activeDiarizer = diarizer;
        if (enableSpeakerTurns &&
            activeDiarizer != null &&
            samples.length >= sampleRate * 2) {
          try {
            final segments = activeDiarizer.process(samples: samples);
            for (final seg in segments) {
              voiceTurns.add(<Object>[
                windowStart + seg.start,
                windowStart + seg.end,
                seg.speaker,
              ]);
            }
          } catch (_) {}
        }

        mainPort.send(<String, Object?>{
          'id': id,
          'tokens': rawTokens,
          'timestamps': shiftedTimestamps,
          'punctuatedText': punctuated,
          'voiceTurns': voiceTurns,
        });
        return;
      }
    } catch (err) {
      mainPort.send(<String, Object?>{
        'id': id,
        'error': err.toString(),
      });
    }
  });
}
