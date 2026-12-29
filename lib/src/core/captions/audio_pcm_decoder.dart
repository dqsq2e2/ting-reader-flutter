import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A decoded window of mono 16 kHz Float32 PCM samples.
class DecodedPcmWindow {
  const DecodedPcmWindow({
    required this.samples,
    required this.sampleRate,
    required this.actualStartSeconds,
    required this.durationSeconds,
    required this.reachedEnd,
  });

  final Float32List samples;
  final int sampleRate;
  final double actualStartSeconds;
  final double durationSeconds;
  final bool reachedEnd;
}

/// Decodes time windows of local audio files into 16 kHz mono Float32 PCM.
///
/// Uses:
/// - Pure-Dart WAV decoding for `.wav` files (and unit tests);
/// - Native OS decoders via `ting_reader/audio_decoder` on Android (MediaCodec),
///   Windows (Media Foundation), iOS and macOS (AVFoundation);
/// - `ffmpeg` subprocess fallback on Linux or when a native codec does not
///   support a container (for example `.ogg` / `.opus` on Windows).
class AudioPcmDecoder {
  AudioPcmDecoder({
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('ting_reader/audio_decoder');

  static const int targetSampleRate = 16000;

  final MethodChannel _channel;

  Future<DecodedPcmWindow> decodeWindow({
    required String filePath,
    required double startSeconds,
    required double durationSeconds,
  }) async {
    final safeStart = math.max(0.0, startSeconds);
    final safeDuration = math.max(0.5, durationSeconds);

    // Pure-Dart WAV path works everywhere (including unit tests).
    if (filePath.toLowerCase().endsWith('.wav')) {
      final wavResult = await _tryDecodeWavWindow(
        filePath: filePath,
        startSeconds: safeStart,
        durationSeconds: safeDuration,
      );
      if (wavResult != null) return wavResult;
    }

    if (!kIsWeb &&
        (Platform.isAndroid ||
            Platform.isWindows ||
            Platform.isIOS ||
            Platform.isMacOS)) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'decodeWindow',
          <String, dynamic>{
            'path': filePath,
            'startSeconds': safeStart,
            'durationSeconds': safeDuration,
          },
        );
        if (raw != null) {
          final bytes = raw['pcmBytes'];
          final Uint8List pcmBytes = bytes is Uint8List ? bytes : Uint8List(0);
          final samples = _bytesToFloat32List(pcmBytes);
          final sampleRate =
              (raw['sampleRate'] as num?)?.toInt() ?? targetSampleRate;
          final actualStart =
              (raw['actualStartSeconds'] as num?)?.toDouble() ?? safeStart;
          final decodedDuration =
              (raw['durationSeconds'] as num?)?.toDouble() ??
                  (samples.length / sampleRate);
          final reachedEnd = raw['reachedEnd'] == true;
          return DecodedPcmWindow(
            samples: samples,
            sampleRate: sampleRate,
            actualStartSeconds: actualStart,
            durationSeconds: decodedDuration,
            reachedEnd: reachedEnd,
          );
        }
      } on MissingPluginException {
        // Fall through to ffmpeg fallback when running outside full platform runner.
      } on PlatformException {
        if (Platform.isWindows || Platform.isMacOS) {
          final fallback = await _tryDecodeWithFfmpeg(
            filePath: filePath,
            startSeconds: safeStart,
            durationSeconds: safeDuration,
          );
          if (fallback != null) return fallback;
        }
        rethrow;
      }
    }

    if (!kIsWeb &&
        (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
      final fallback = await _tryDecodeWithFfmpeg(
        filePath: filePath,
        startSeconds: safeStart,
        durationSeconds: safeDuration,
      );
      if (fallback != null) return fallback;
    }

    throw UnsupportedError('Audio PCM decoder is unavailable on this platform');
  }

  Future<DecodedPcmWindow?> _tryDecodeWithFfmpeg({
    required String filePath,
    required double startSeconds,
    required double durationSeconds,
  }) async {
    try {
      final result = await Process.run(
        'ffmpeg',
        [
          '-hide_banner',
          '-loglevel',
          'error',
          '-ss',
          startSeconds.toStringAsFixed(3),
          '-t',
          durationSeconds.toStringAsFixed(3),
          '-i',
          filePath,
          '-vn',
          '-ac',
          '1',
          '-ar',
          '$targetSampleRate',
          '-f',
          'f32le',
          'pipe:1',
        ],
        stdoutEncoding: null,
      );
      if (result.exitCode != 0) return null;
      final stdoutBytes = result.stdout is List<int>
          ? Uint8List.fromList(result.stdout as List<int>)
          : Uint8List(0);
      final samples = _bytesToFloat32List(stdoutBytes);
      final actualDuration = samples.length / targetSampleRate;
      final reachedEnd = actualDuration < (durationSeconds - 0.35);
      return DecodedPcmWindow(
        samples: samples,
        sampleRate: targetSampleRate,
        actualStartSeconds: startSeconds,
        durationSeconds: actualDuration,
        reachedEnd: reachedEnd,
      );
    } on ProcessException {
      return null;
    }
  }

  /// Pure-Dart WAV PCM (16-bit integer & 32-bit IEEE float) windowed reader.
  Future<DecodedPcmWindow?> _tryDecodeWavWindow({
    required String filePath,
    required double startSeconds,
    required double durationSeconds,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) return null;
    final raf = await file.open();
    try {
      final fileLen = await raf.length();
      if (fileLen < 44) return null;
      final header = await raf.read(12);
      if (header.length < 12) return null;
      final riff = String.fromCharCodes(header.sublist(0, 4));
      final wave = String.fromCharCodes(header.sublist(8, 12));
      if (riff != 'RIFF' || wave != 'WAVE') return null;

      int audioFormat = 0;
      int numChannels = 0;
      int sampleRate = 0;
      int bitsPerSample = 0;
      int dataOffset = -1;
      int dataSize = 0;

      var offset = 12;
      while (offset + 8 <= fileLen) {
        await raf.setPosition(offset);
        final chunkHeader = await raf.read(8);
        if (chunkHeader.length < 8) break;
        final chunkId = String.fromCharCodes(chunkHeader.sublist(0, 4));
        final chunkData = ByteData.sublistView(chunkHeader);
        final chunkSize = chunkData.getUint32(4, Endian.little);
        final payloadOffset = offset + 8;

        if (chunkId == 'fmt ' && chunkSize >= 16) {
          final fmtBytes = await raf.read(16);
          if (fmtBytes.length < 16) break;
          final fmt = ByteData.sublistView(fmtBytes);
          audioFormat = fmt.getUint16(0, Endian.little);
          numChannels = fmt.getUint16(2, Endian.little);
          sampleRate = fmt.getUint32(4, Endian.little);
          bitsPerSample = fmt.getUint16(14, Endian.little);
        } else if (chunkId == 'data') {
          dataOffset = payloadOffset;
          dataSize = math.min(chunkSize, fileLen - payloadOffset);
          break;
        }

        // RIFF chunks are word-aligned (padded to even size).
        offset = payloadOffset + chunkSize + (chunkSize.isOdd ? 1 : 0);
      }

      if (dataOffset < 0 ||
          numChannels <= 0 ||
          sampleRate <= 0 ||
          (audioFormat != 1 && audioFormat != 3)) {
        return null;
      }
      final bytesPerSample = bitsPerSample ~/ 8;
      if (bytesPerSample <= 0) return null;
      final frameBytes = bytesPerSample * numChannels;
      final totalFrames = dataSize ~/ frameBytes;
      final startFrame =
          (startSeconds * sampleRate).floor().clamp(0, totalFrames);
      final requestedFrames = (durationSeconds * sampleRate).ceil();
      final endFrame = math.min(totalFrames, startFrame + requestedFrames);
      final takeFrames = math.max(0, endFrame - startFrame);

      if (takeFrames == 0) {
        return DecodedPcmWindow(
          samples: Float32List(0),
          sampleRate: targetSampleRate,
          actualStartSeconds: startSeconds,
          durationSeconds: 0,
          reachedEnd: true,
        );
      }

      await raf.setPosition(dataOffset + startFrame * frameBytes);
      final rawBytes = await raf.read(takeFrames * frameBytes);
      final view = ByteData.sublistView(rawBytes);
      final actualFrames = rawBytes.length ~/ frameBytes;
      final mono = Float32List(actualFrames);
      final invChannels = 1.0 / numChannels;

      for (var f = 0; f < actualFrames; f++) {
        var sum = 0.0;
        final base = f * frameBytes;
        for (var ch = 0; ch < numChannels; ch++) {
          final pos = base + ch * bytesPerSample;
          if (audioFormat == 3 && bitsPerSample == 32) {
            sum += view.getFloat32(pos, Endian.little);
          } else if (bitsPerSample == 16) {
            sum += view.getInt16(pos, Endian.little) / 32768.0;
          } else if (bitsPerSample == 8) {
            sum += (view.getUint8(pos) - 128) / 128.0;
          } else if (bitsPerSample == 32) {
            sum += view.getInt32(pos, Endian.little) / 2147483648.0;
          }
        }
        mono[f] = (sum * invChannels).clamp(-1.0, 1.0);
      }

      final resampled = resampleLinear(mono, sampleRate, targetSampleRate);
      return DecodedPcmWindow(
        samples: resampled,
        sampleRate: targetSampleRate,
        actualStartSeconds: startFrame / sampleRate,
        durationSeconds: resampled.length / targetSampleRate,
        reachedEnd: endFrame >= totalFrames,
      );
    } finally {
      await raf.close();
    }
  }

  static Float32List _bytesToFloat32List(Uint8List bytes) {
    final sampleCount = bytes.length ~/ 4;
    if (sampleCount == 0) return Float32List(0);
    final result = Float32List(sampleCount);
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i < sampleCount; i++) {
      result[i] = data.getFloat32(i * 4, Endian.little);
    }
    return result;
  }

  static Float32List resampleLinear(
    Float32List input,
    int srcRate,
    int dstRate,
  ) {
    if (input.isEmpty || srcRate <= 0 || srcRate == dstRate) return input;
    final ratio = srcRate / dstRate;
    final outLength = math.max(1, (input.length / ratio).ceil());
    final out = Float32List(outLength);
    final lastIdx = input.length - 1;
    for (var i = 0; i < outLength; i++) {
      final pos = i * ratio;
      final idx = pos.floor().clamp(0, lastIdx);
      final nextIdx = math.min(idx + 1, lastIdx);
      final frac = pos - idx;
      out[i] = input[idx] * (1.0 - frac) + input[nextIdx] * frac;
    }
    return out;
  }
}
