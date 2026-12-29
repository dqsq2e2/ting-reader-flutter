import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ting_reader_flutter/src/core/captions/audio_pcm_decoder.dart';
import 'package:ting_reader_flutter/src/core/captions/caption_model_store.dart';
import 'package:ting_reader_flutter/src/core/captions/caption_models.dart';
import 'package:ting_reader_flutter/src/core/captions/caption_timeline.dart';

/// Valid `.tar.xz` containing all 7 `zipformer-zh-1.0/<file>` entries.
const String _zipformerPackTarXzBase64 =
    '/Td6WFoAAATm1rRGAgAhARAAAACocI6G4Cf/AOVdAD0aSmb91upGSxUX8KHEX9+2+wcATAFHWH9WibUkLN4Lbq3j5KSHa403fWlk523qvgdMOM/erNmyJfOGOHfudFR0hyNdvAyn2q5VZPHnA+Bi+3TGIUkTY43H9K+513LqEgVCaFywOI5vmEb2Yo5AjsFuFeW7oLPVpkXoatKyTgfoHGShvwDkm6UBk+iFmv3DtrcZHHA0rQsCmncbbpQiy/JfCtEPP89lGf3kb58S7uuF9/r/E1wAE5W9q+6aiewPtOhsccmi6rW10Z2AYeGBZlne5Ne+CWvaZu+u0/SKe/XXUT95jcwAAAAAhKvrwalPsGgAAYECgFAAAEvYnO2xxGf7AgAAAAAEWVo=';

/// Valid `.tar.xz` containing all 4 `sense-voice-multi-1.0/<file>` entries.
const String _senseVoicePackTarXzBase64 =
    '/Td6WFoAAATm1rRGAgAhARAAAACocI6G4Cf/AMBdADmZSit0v23brHAqt0IZmO7nNQx8UXwARpbhoXmI9ShZYuaCyP0a97ljL7SHrFEgq404wvl4VsxEFqDlbYiiZqosENw0fYfNQ4ENK1dyWg0LGgDcqPcAlho88DsC2X0tm+C3Stwbk3E2bE0j/yzjIMka6JflIWtHt/kajewYWnNEyMxoLI8B4VHNiP00eDL7EA4MpK6AO2/9kyadOP4XzNoyfE7+AeQSXftPFhwUyYXHj685cbI9+Ei62AkinhqQAAAQXOJeXdYFBgAB3AGAUAAAsrksGrHEZ/sCAAAAAARZWg==';

class _FakeBundledAssetBundle extends CachingAssetBundle {
  _FakeBundledAssetBundle(this.assets);

  final Map<String, Uint8List> assets;

  @override
  Future<ByteData> load(String key) async {
    final bytes = assets[key];
    if (bytes == null) {
      throw FlutterError('Unable to load asset: $key');
    }
    return ByteData.sublistView(bytes);
  }
}

void main() {
  group('CaptionTimeline', () {
    test(
        'aligns CT-Transformer punctuation onto token timestamps and strips trailing punctuation when audio has not ended',
        () {
      const tokens = <CaptionToken>[
        CaptionToken(text: '油', timestampSeconds: 10.0),
        CaptionToken(text: '泪', timestampSeconds: 10.2),
        CaptionToken(text: '的', timestampSeconds: 10.4),
        CaptionToken(text: '气', timestampSeconds: 10.6),
        CaptionToken(text: '味', timestampSeconds: 10.8),
        CaptionToken(text: '可', timestampSeconds: 11.0),
        CaptionToken(text: '是', timestampSeconds: 11.2),
        CaptionToken(text: '相', timestampSeconds: 11.4),
        CaptionToken(text: '当', timestampSeconds: 11.6),
        CaptionToken(text: '明', timestampSeconds: 11.8),
        CaptionToken(text: '显', timestampSeconds: 12.0),
        CaptionToken(text: '的', timestampSeconds: 12.2),
      ];

      final midStreamCues = CaptionTimeline.buildCuesForWindow(
        tokens: tokens,
        punctuatedText: '油泪的气味，可是相当明显的。',
        voiceTurns: const <VoiceTurnSegment>[],
        reachedAudioEnd: false,
      );

      expect(midStreamCues, hasLength(1));
      expect(midStreamCues.first.text, '油泪的气味，可是相当明显的');
      expect(midStreamCues.first.isProvisional, isTrue);
      expect(midStreamCues.first.startSeconds, closeTo(10.0, 0.001));

      final endOfAudioCues = CaptionTimeline.buildCuesForWindow(
        tokens: tokens,
        punctuatedText: '油泪的气味，可是相当明显的。',
        voiceTurns: const <VoiceTurnSegment>[],
        reachedAudioEnd: true,
      );

      expect(endOfAudioCues, hasLength(1));
      expect(endOfAudioCues.first.text, '油泪的气味，可是相当明显的。');
      expect(endOfAudioCues.first.isProvisional, isFalse);
    });

    test(
        'reconstructs English SenseVoice SentencePiece tokens with proper spacing and capitalization',
        () {
      const tokens = <CaptionToken>[
        CaptionToken(text: '<|en|>', timestampSeconds: 0.0),
        CaptionToken(text: '\u2581the', timestampSeconds: 1.0),
        CaptionToken(text: '\u2581quick', timestampSeconds: 1.3),
        CaptionToken(text: '\u2581brown', timestampSeconds: 1.6),
        CaptionToken(text: '\u2581fox', timestampSeconds: 1.9),
        CaptionToken(text: '\u2581jump', timestampSeconds: 2.2),
        CaptionToken(text: 's', timestampSeconds: 2.4),
        CaptionToken(text: '\u2581well', timestampSeconds: 2.7),
      ];

      final cues = CaptionTimeline.buildCuesForWindow(
        tokens: tokens,
        punctuatedText: 'The quick brown fox jumps well.',
        voiceTurns: const <VoiceTurnSegment>[],
        reachedAudioEnd: true,
      );

      expect(cues, hasLength(1));
      expect(cues.first.text, 'The quick brown fox jumps well.');
      final paragraphs = CaptionTimeline.groupIntoParagraphs(cues);
      expect(CaptionTimeline.isCjkParagraph(paragraphs.first), isFalse);
    });

    test(
        'decodes SenseVoice SentencePiece UTF-8 byte-fallback tokens (<0xHH>) into clean CJK and Latin characters',
        () {
      const tokens = <CaptionToken>[
        CaptionToken(text: '<|zh|>', timestampSeconds: 0.0),
        // 袍 = E8 A2 8D
        CaptionToken(text: '<0xE8>', timestampSeconds: 1.00),
        CaptionToken(text: '<0xA2>', timestampSeconds: 1.04),
        CaptionToken(text: '<0x8D>', timestampSeconds: 1.08),
        CaptionToken(text: '府', timestampSeconds: 1.20),
        CaptionToken(text: '里', timestampSeconds: 1.35),
        CaptionToken(text: '头', timestampSeconds: 1.50),
        CaptionToken(text: '那', timestampSeconds: 1.65),
        CaptionToken(text: '双', timestampSeconds: 1.80),
        CaptionToken(text: '腿', timestampSeconds: 1.95),
        CaptionToken(text: '正', timestampSeconds: 2.10),
        CaptionToken(text: '在', timestampSeconds: 2.25),
        CaptionToken(text: '发', timestampSeconds: 2.40),
        // 颤 = E9 A2 A4
        CaptionToken(text: '<0xE9>', timestampSeconds: 2.55),
        CaptionToken(text: '<0xA2>', timestampSeconds: 2.59),
        CaptionToken(text: '<0xA4>', timestampSeconds: 2.63),
        CaptionToken(text: '呢', timestampSeconds: 2.75),
        CaptionToken(text: '有', timestampSeconds: 2.95),
        CaptionToken(text: '点', timestampSeconds: 3.10),
        CaptionToken(text: '支', timestampSeconds: 3.25),
        // 撑 = E6 92 91
        CaptionToken(text: '<0xE6>', timestampSeconds: 3.40),
        CaptionToken(text: '<0x92>', timestampSeconds: 3.44),
        CaptionToken(text: '<0x91>', timestampSeconds: 3.48),
        CaptionToken(text: '不', timestampSeconds: 3.60),
        CaptionToken(text: '住', timestampSeconds: 3.75),
        CaptionToken(text: '了', timestampSeconds: 3.90),
        CaptionToken(text: '他', timestampSeconds: 4.10),
        CaptionToken(text: '转', timestampSeconds: 4.25),
        CaptionToken(text: '过', timestampSeconds: 4.40),
        CaptionToken(text: '身', timestampSeconds: 4.55),
        CaptionToken(text: '去', timestampSeconds: 4.70),
        // 缓缓 = E7 BC 93 + E7 BC 93
        CaptionToken(text: '<0xE7>', timestampSeconds: 4.90),
        CaptionToken(text: '<0xBC>', timestampSeconds: 4.94),
        CaptionToken(text: '<0x93>', timestampSeconds: 4.98),
        CaptionToken(text: '<0xE7>', timestampSeconds: 5.10),
        CaptionToken(text: '<0xBC>', timestampSeconds: 5.14),
        CaptionToken(text: '<0x93>', timestampSeconds: 5.18),
        CaptionToken(text: '的', timestampSeconds: 5.30),
        CaptionToken(text: '离', timestampSeconds: 5.45),
        CaptionToken(text: '开', timestampSeconds: 5.60),
        CaptionToken(text: '墙', timestampSeconds: 5.75),
        CaptionToken(text: '边', timestampSeconds: 5.90),
      ];

      final cues = CaptionTimeline.buildCuesForWindow(
        tokens: tokens,
        punctuatedText: '袍府里头那双腿正在发颤呢，有点支撑不住了，他转过身去，缓缓的离开墙边。',
        voiceTurns: const <VoiceTurnSegment>[],
        reachedAudioEnd: true,
      );

      final combined = cues.map((c) => c.text).join();
      expect(combined, '袍府里头那双腿正在发颤呢，有点支撑不住了，他转过身去，缓缓的离开墙边。');
      expect(combined.contains('<0x'), isFalse);
      expect(cues.first.startSeconds, closeTo(1.0, 0.001));

      // Also verify 2-byte accented Latin byte fallback & duplicate punctuation guard.
      const frenchTokens = <CaptionToken>[
        CaptionToken(text: '\u2581caf', timestampSeconds: 1.0),
        CaptionToken(text: '<0xC3>', timestampSeconds: 1.2),
        CaptionToken(text: '<0xA9>', timestampSeconds: 1.24),
        CaptionToken(text: '，', timestampSeconds: 1.3),
        CaptionToken(text: '\u2581ok', timestampSeconds: 1.5),
      ];
      final frenchCues = CaptionTimeline.buildCuesForWindow(
        tokens: frenchTokens,
        punctuatedText: 'café，ok.',
        voiceTurns: const <VoiceTurnSegment>[],
        reachedAudioEnd: true,
      );
      expect(frenchCues.single.text, 'café， ok.');
    });

    test(
        'starts a new paragraph on speaker turn without injecting periods or changing words',
        () {
      const tokens = <CaptionToken>[
        CaptionToken(text: '你', timestampSeconds: 1.0),
        CaptionToken(text: '好', timestampSeconds: 1.2),
        CaptionToken(text: '呀', timestampSeconds: 1.4),
        CaptionToken(text: '我', timestampSeconds: 2.0),
        CaptionToken(text: '很', timestampSeconds: 2.2),
        CaptionToken(text: '好', timestampSeconds: 2.4),
      ];
      const turns = <VoiceTurnSegment>[
        VoiceTurnSegment(startSeconds: 0.9, endSeconds: 1.7, speakerId: 0),
        VoiceTurnSegment(startSeconds: 1.9, endSeconds: 2.8, speakerId: 1),
      ];

      final cues = CaptionTimeline.buildCuesForWindow(
        tokens: tokens,
        punctuatedText: '你好呀我很好',
        voiceTurns: turns,
        reachedAudioEnd: true,
      );

      expect(cues, hasLength(2));
      expect(cues[0].text, '你好呀');
      expect(cues[0].isParagraphStart, isTrue);
      expect(cues[1].text, '我很好');
      expect(cues[1].isParagraphStart, isTrue);

      final paragraphs = CaptionTimeline.groupIntoParagraphs(cues);
      expect(paragraphs, hasLength(2));
      expect(CaptionTimeline.isCjkParagraph(paragraphs.first), isTrue);
      expect(paragraphs[0].cues.single.text, '你好呀');
      expect(paragraphs[1].cues.single.text, '我很好');
    });

    test('deduplicates overlapping text across adjacent sliding windows', () {
      final timeline = CaptionTimeline();
      timeline.mergeWindowCues(
        const <CaptionCue>[
          CaptionCue(
            id: 0,
            startSeconds: 0.0,
            endSeconds: 4.5,
            text: '丢一根点燃的火，把过去烧掉。',
            isParagraphStart: true,
          ),
          CaptionCue(
            id: 1,
            startSeconds: 5.0,
            endSeconds: 9.8,
            text: '可斟酌之下他又放弃了这个想法',
            isParagraphStart: true,
            isProvisional: true,
          ),
        ],
        windowStartSeconds: 0.0,
        windowEndSeconds: 10.0,
      );

      timeline.mergeWindowCues(
        const <CaptionCue>[
          CaptionCue(
            id: 0,
            startSeconds: 7.5,
            endSeconds: 10.2,
            text: '可斟酌之下，他又放弃了这个想法。',
            isParagraphStart: true,
          ),
          CaptionCue(
            id: 1,
            startSeconds: 10.8,
            endSeconds: 15.0,
            text: '必须充分地高估他的嗅觉。',
            isParagraphStart: true,
          ),
        ],
        windowStartSeconds: 7.5,
        windowEndSeconds: 16.0,
      );

      expect(timeline.cues, hasLength(3));
      expect(timeline.cues[0].text, '丢一根点燃的火，把过去烧掉。');
      expect(timeline.cues[1].text, '可斟酌之下，他又放弃了这个想法。');
      expect(timeline.cues[2].text, '必须充分地高估他的嗅觉。');
    });

    test('tracks active cue accurately via binary search', () {
      final timeline = CaptionTimeline(cues: const <CaptionCue>[
        CaptionCue(id: 0, startSeconds: 1.0, endSeconds: 4.0, text: '第一句。'),
        CaptionCue(id: 1, startSeconds: 5.0, endSeconds: 9.0, text: '第二句。'),
        CaptionCue(id: 2, startSeconds: 10.0, endSeconds: 14.0, text: '第三句。'),
      ]);

      expect(timeline.activeCueIndexAt(0.5), 0);
      expect(timeline.activeCueIndexAt(2.5), 0);
      expect(timeline.activeCueIndexAt(6.2), 1);
      expect(timeline.activeCueIndexAt(11.0), 2);
      expect(timeline.activeCueIndexAt(40.0), -1);
    });

    test(
        'CaptionCoverage merges disjoint intervals, skips already-transcribed tails, and stitches seamlessly',
        () {
      // User starts at 600s and transcribes to end (900s).
      var ranges = CaptionCoverage.addRange(
        const <CaptionTimeRange>[],
        598.5,
        900.0,
      );
      expect(ranges, hasLength(1));
      expect(
        CaptionCoverage.isFullyCovered(ranges, reachedAudioTail: true),
        isFalse,
      );
      // Playhead at 700s is fully covered to chapter end -> no more work.
      expect(
        CaptionCoverage.nextUncoveredCursor(
          ranges: ranges,
          playhead: 700.0,
          horizon: 790.0,
          overlapSeconds: 2.5,
          reachedAudioTail: true,
          chapterDuration: 900.0,
        ),
        isNull,
      );

      // User rewinds to 100s -> must transcribe starting near 98.5s without discarding [598.5, 900].
      expect(
        CaptionCoverage.nextUncoveredCursor(
          ranges: ranges,
          playhead: 100.0,
          horizon: 190.0,
          overlapSeconds: 2.5,
          reachedAudioTail: true,
          chapterDuration: 900.0,
        ),
        closeTo(98.5, 0.01),
      );
      ranges = CaptionCoverage.addRange(ranges, 98.5, 190.0);
      expect(ranges, hasLength(2));
      expect(CaptionCoverage.nextRangeStartAfter(ranges, 190.0), 598.5);

      // Bridging [187.5, 599.0] merges into [98.5, 900.0], and then [0, 99.0] completes [0, 900].
      ranges = CaptionCoverage.addRange(ranges, 187.5, 599.0);
      expect(ranges, hasLength(1));
      expect(ranges.single.start, closeTo(98.5, 0.01));
      expect(ranges.single.end, closeTo(900.0, 0.01));

      ranges = CaptionCoverage.addRange(ranges, 0.0, 99.0);
      expect(ranges, hasLength(1));
      expect(
        CaptionCoverage.isFullyCovered(ranges, reachedAudioTail: true),
        isTrue,
      );

      // Also verify stitch-safe mergeWindowCues preserves existing cues past windowEnd.
      final timeline = CaptionTimeline(cues: const <CaptionCue>[
        CaptionCue(
            id: 0, startSeconds: 598.5, endSeconds: 601.5, text: '后半段第一句。'),
        CaptionCue(
            id: 1, startSeconds: 602.0, endSeconds: 605.0, text: '后半段第二句。'),
      ]);
      timeline.mergeWindowCues(
        const <CaptionCue>[
          CaptionCue(
              id: 0, startSeconds: 588.0, endSeconds: 593.0, text: '桥接第一句。'),
          CaptionCue(
              id: 1, startSeconds: 593.5, endSeconds: 598.2, text: '桥接第二句。'),
          CaptionCue(
              id: 2, startSeconds: 598.5, endSeconds: 599.4, text: '后半段'),
        ],
        windowStartSeconds: 588.0,
        windowEndSeconds: 599.5,
      );
      expect(
        timeline.cues.map((c) => c.text).toList(),
        <String>['桥接第一句。', '桥接第二句。', '后半段第一句。', '后半段第二句。'],
      );
    });
  });

  group('CaptionModelStore routing, manifest selection, and local import', () {
    test('routes download source silently by UI locale', () {
      expect(
        CaptionModelStore.resolveEffectiveSource(
          preference: CaptionDownloadSource.auto,
          languageCode: 'zh',
        ),
        CaptionDownloadSource.chinaMirror,
      );
      expect(
        CaptionModelStore.resolveEffectiveSource(
          preference: CaptionDownloadSource.auto,
          languageCode: 'en',
        ),
        CaptionDownloadSource.globalDirect,
      );

      final firstArtifact =
          CaptionModelPackSpec.senseVoiceMultiPack.artifacts.first;
      final firstFile = firstArtifact.directFiles.first;

      final zhDirect = CaptionModelStore.resolveDirectFileUrls(
        firstFile,
        effectiveSource: CaptionDownloadSource.chinaMirror,
      );
      expect(zhDirect.first, startsWith('https://hf-mirror.com/'));
      expect(zhDirect.last, startsWith('https://huggingface.co/'));

      final enDirect = CaptionModelStore.resolveDirectFileUrls(
        firstFile,
        effectiveSource: CaptionDownloadSource.globalDirect,
      );
      expect(enDirect.first, startsWith('https://huggingface.co/'));
      expect(enDirect.last, startsWith('https://hf-mirror.com/'));
    });

    test('selects exact files for SenseVoice multilingual and Zipformer packs',
        () {
      final senseVoice = CaptionModelStore.selectTargetFilesAcrossPack(
        packId: CaptionModelPackId.senseVoiceMulti,
        entryNames: const <String>[
          'sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09/model.int8.onnx',
          'sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09/tokens.txt',
          'sherpa-onnx-pyannote-segmentation-3-0/model.int8.onnx',
          '3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx',
        ],
      );
      expect(
        senseVoice[CaptionModelPackSpec.senseVoiceModelFile],
        endsWith('sense-voice-zh-en-ja-ko-yue-int8-2025-09-09/model.int8.onnx'),
      );
      expect(
        senseVoice[CaptionModelPackSpec.tokensFile],
        endsWith('tokens.txt'),
      );
      expect(
        senseVoice[CaptionModelPackSpec.speakerSegmentationFile],
        endsWith('pyannote-segmentation-3-0/model.int8.onnx'),
      );
      expect(
        senseVoice[CaptionModelPackSpec.speakerEmbeddingFile],
        endsWith('campplus_sv_zh-cn_16k-common.onnx'),
      );

      final zipformer = CaptionModelStore.selectTargetFiles(
        artifactId: 'zipformer-asr',
        entryNames: const <String>[
          'sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30/encoder-epoch-99-avg-1.int8.onnx',
          'sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30/decoder-epoch-99-avg-1.onnx',
          'sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30/joiner-epoch-99-avg-1.int8.onnx',
          'sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30/tokens.txt',
        ],
      );
      expect(zipformer, hasLength(4));
    });

    test('extracts bundled SenseVoice and Zipformer .tar.xz offline packs',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('ting_xz_bundle_');
      try {
        final store = CaptionModelStore(
          supportDirectoryProvider: () async => tmpDir,
          assetBundle: _FakeBundledAssetBundle(<String, Uint8List>{
            'assets/models/sense-voice-multi-1.0.tar.xz':
                base64Decode(_senseVoicePackTarXzBase64),
            'assets/models/zipformer-zh-1.0.tar.xz':
                base64Decode(_zipformerPackTarXzBase64),
          }),
        );

        final multiInstalled = await store.installFromBundledAsset(
          packId: CaptionModelPackId.senseVoiceMulti,
          onProgress: (_) {},
        );
        expect(multiInstalled.allFiles, hasLength(4));
        expect(
          await store.resolveInstalledPaths(CaptionModelPackId.senseVoiceMulti),
          isNotNull,
        );

        final zhInstalled = await store.installFromBundledAsset(
          packId: CaptionModelPackId.zipformerZh,
          onProgress: (_) {},
        );
        expect(zhInstalled.allFiles, hasLength(7));
        expect(
          await store.resolveInstalledPaths(CaptionModelPackId.zipformerZh),
          isNotNull,
        );
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });

    test('imports local .zip and loose model files cleanly for SenseVoice pack',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('ting_local_imp_');
      try {
        final sep = Platform.pathSeparator;
        final store = CaptionModelStore(
          supportDirectoryProvider: () async => tmpDir,
        );

        final archive = Archive();
        for (final name in const <String>[
          CaptionModelPackSpec.senseVoiceModelFile,
          CaptionModelPackSpec.tokensFile,
        ]) {
          final data = utf8.encode('data-$name');
          archive.addFile(
            ArchiveFile('sense-voice-multi-1.0/$name', data.length, data),
          );
        }
        final zipPath = '${tmpDir.path}${sep}partial.zip';
        await File(zipPath).writeAsBytes(ZipEncoder().encode(archive));

        final firstResult = await store.importLocalFiles(
          packId: CaptionModelPackId.senseVoiceMulti,
          filePaths: <String>[zipPath],
          onProgress: (_) {},
        );
        expect(firstResult.isComplete, isFalse);
        expect(firstResult.importedFiles, hasLength(2));
        expect(
          firstResult.missingFiles,
          unorderedEquals(<String>[
            CaptionModelPackSpec.speakerSegmentationFile,
            CaptionModelPackSpec.speakerEmbeddingFile,
          ]),
        );

        final segFile = File('${tmpDir.path}${sep}pyannote-segmentation.onnx');
        final embFile = File(
          '${tmpDir.path}${sep}3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx',
        );
        await segFile.writeAsBytes(<int>[1, 2, 3, 4]);
        await embFile.writeAsBytes(<int>[5, 6, 7, 8]);

        final secondResult = await store.importLocalFiles(
          packId: CaptionModelPackId.senseVoiceMulti,
          filePaths: <String>[segFile.path, embFile.path],
          onProgress: (_) {},
        );
        expect(secondResult.isComplete, isTrue);
        expect(
          await store.resolveInstalledPaths(CaptionModelPackId.senseVoiceMulti),
          isNotNull,
        );
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });
  });

  group('AudioPcmDecoder pure-Dart WAV window reader', () {
    test(
        'decodes and resamples stereo 44.1 kHz 16-bit WAV window to 16 kHz mono Float32',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('ting_wav_test_');
      try {
        final wavPath = '${tmpDir.path}${Platform.pathSeparator}sample.wav';
        const sampleRate = 44100;
        const channels = 2;
        const durationSec = 3;
        const totalFrames = sampleRate * durationSec;
        const pcmByteLen = totalFrames * channels * 2;
        final bytes = Uint8List(44 + pcmByteLen);
        final bd = ByteData.sublistView(bytes);

        bytes.setRange(0, 4, 'RIFF'.codeUnits);
        bd.setUint32(4, 36 + pcmByteLen, Endian.little);
        bytes.setRange(8, 12, 'WAVE'.codeUnits);
        bytes.setRange(12, 16, 'fmt '.codeUnits);
        bd.setUint32(16, 16, Endian.little);
        bd.setUint16(20, 1, Endian.little);
        bd.setUint16(22, channels, Endian.little);
        bd.setUint32(24, sampleRate, Endian.little);
        bd.setUint32(28, sampleRate * channels * 2, Endian.little);
        bd.setUint16(32, channels * 2, Endian.little);
        bd.setUint16(34, 16, Endian.little);
        bytes.setRange(36, 40, 'data'.codeUnits);
        bd.setUint32(40, pcmByteLen, Endian.little);

        for (var i = 0; i < totalFrames; i++) {
          final v = (math.sin(2 * math.pi * 440.0 * i / sampleRate) * 16000)
              .round()
              .clamp(-32768, 32767);
          final off = 44 + i * 4;
          bd.setInt16(off, v, Endian.little);
          bd.setInt16(off + 2, v, Endian.little);
        }
        await File(wavPath).writeAsBytes(bytes);

        final decoder = AudioPcmDecoder();
        final window = await decoder.decodeWindow(
          filePath: wavPath,
          startSeconds: 1.0,
          durationSeconds: 1.2,
        );

        expect(window.sampleRate, 16000);
        expect(window.reachedEnd, isFalse);
        expect(window.samples.length, inInclusiveRange(19100, 19300));
        expect(window.durationSeconds, closeTo(1.2, 0.02));
        expect(window.samples.any((s) => s.abs() > 0.2), isTrue);

        final tailWindow = await decoder.decodeWindow(
          filePath: wavPath,
          startSeconds: 2.5,
          durationSeconds: 2.0,
        );
        expect(tailWindow.reachedEnd, isTrue);
        expect(tailWindow.durationSeconds, closeTo(0.5, 0.03));
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });
  });
}
