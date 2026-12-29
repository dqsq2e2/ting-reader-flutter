import 'dart:io';

/// Supported on-device speech recognition model packs.
enum CaptionModelPackId {
  /// Multilingual SenseVoice INT8 (Chinese / English / Japanese / Korean /
  /// Cantonese with auto language detection and built-in punctuation + ITN).
  senseVoiceMulti('sense-voice-multi-1.0'),

  /// Streaming Chinese Zipformer Transducer INT8 + CT-Transformer punctuation
  /// (per AUDIO_TO_TEXT_MODELS.md).
  zipformerZh('zipformer-zh-1.0');

  const CaptionModelPackId(this.id);
  final String id;

  static CaptionModelPackId fromId(String? raw) {
    for (final item in CaptionModelPackId.values) {
      if (item.id == raw) return item;
    }
    return CaptionModelPackId.senseVoiceMulti;
  }
}

/// ASR inference engine family used by a model pack.
enum CaptionEngineType {
  senseVoice,
  zipformer,
}

/// Target speech language for multilingual recognition packs (SenseVoice).
enum CaptionRecognitionLanguage {
  auto(''),
  zh('zh'),
  en('en'),
  ja('ja'),
  ko('ko'),
  yue('yue');

  const CaptionRecognitionLanguage(this.code);
  final String code;

  static CaptionRecognitionLanguage fromCode(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    for (final item in CaptionRecognitionLanguage.values) {
      if (item.code == normalized) return item;
    }
    return CaptionRecognitionLanguage.auto;
  }
}

/// Internal download routing strategy chosen automatically from user locale.
enum CaptionDownloadSource {
  auto('auto'),
  chinaMirror('china_mirror'),
  globalDirect('global_direct'),
  githubDirect('github_direct');

  const CaptionDownloadSource(this.value);
  final String value;

  static CaptionDownloadSource fromValue(String? raw) {
    for (final item in CaptionDownloadSource.values) {
      if (item.value == raw) return item;
    }
    return CaptionDownloadSource.auto;
  }
}

/// One direct individual model file hosted on HuggingFace / hf-mirror.
class CaptionDirectFileSpec {
  const CaptionDirectFileSpec({
    required this.targetFileName,
    required this.hfRepo,
    required this.hfFilePath,
    required this.expectedBytes,
  });

  final String targetFileName;
  final String hfRepo;
  final String hfFilePath;
  final int expectedBytes;

  String get hfMirrorUrl =>
      'https://hf-mirror.com/$hfRepo/resolve/main/$hfFilePath';

  String get huggingFaceUrl =>
      'https://huggingface.co/$hfRepo/resolve/main/$hfFilePath';
}

/// Specification of one downloadable artifact in a local caption model pack.
class CaptionModelArtifactSpec {
  const CaptionModelArtifactSpec({
    required this.id,
    required this.displayNameZh,
    required this.displayNameEn,
    required this.roleZh,
    required this.roleEn,
    required this.downloadUrl,
    required this.downloadBytes,
    required this.installedBytes,
    required this.isTarBz2,
    required this.expectedOutputs,
    this.directFiles = const <CaptionDirectFileSpec>[],
    this.chinaProxyDownloadUrl,
  });

  final String id;
  final String displayNameZh;
  final String displayNameEn;
  final String roleZh;
  final String roleEn;
  final String downloadUrl;
  final int downloadBytes;
  final int installedBytes;
  final bool isTarBz2;
  final List<String> expectedOutputs;
  final List<CaptionDirectFileSpec> directFiles;
  final String? chinaProxyDownloadUrl;
}

/// Complete metadata for one installable on-device caption model pack.
class CaptionModelPackDefinition {
  const CaptionModelPackDefinition({
    required this.packId,
    required this.engineType,
    required this.displayNameZh,
    required this.displayNameEn,
    required this.subtitleZh,
    required this.subtitleEn,
    required this.supportsLanguageSelection,
    required this.totalDownloadBytes,
    required this.totalInstalledBytes,
    required this.requiredSpaceBytes,
    required this.requiredInstalledFiles,
    required this.bundledAssetCandidates,
    required this.artifacts,
  });

  final CaptionModelPackId packId;
  final CaptionEngineType engineType;
  final String displayNameZh;
  final String displayNameEn;
  final String subtitleZh;
  final String subtitleEn;
  final bool supportsLanguageSelection;
  final int totalDownloadBytes;
  final int totalInstalledBytes;
  final int requiredSpaceBytes;
  final List<String> requiredInstalledFiles;
  final List<String> bundledAssetCandidates;
  final List<CaptionModelArtifactSpec> artifacts;

  String get id => packId.id;
}

/// Registry of all supported local caption model packs.
class CaptionModelPackSpec {
  const CaptionModelPackSpec._();

  static const CaptionModelPackId defaultPackId =
      CaptionModelPackId.senseVoiceMulti;

  // Backward-compatible Chinese standard pack ID.
  static const String packId = 'zipformer-zh-1.0';

  // Standard installed filenames inside each pack directory.
  static const String senseVoiceModelFile = 'sense-voice.int8.onnx';
  static const String encoderFile = 'encoder.int8.onnx';
  static const String decoderFile = 'decoder.onnx';
  static const String joinerFile = 'joiner.int8.onnx';
  static const String tokensFile = 'tokens.txt';
  static const String punctuationFile = 'punctuation.int8.onnx';
  static const String speakerSegmentationFile =
      'speaker-segmentation.int8.onnx';
  static const String speakerEmbeddingFile = 'speaker-embedding.onnx';

  // Shared auxiliary diarization artifacts used by both packs.
  static const CaptionModelArtifactSpec _pyannoteArtifact =
      CaptionModelArtifactSpec(
    id: 'pyannote-segmentation',
    displayNameZh: '人声停顿分段',
    displayNameEn: 'Speech Segmentation',
    roleZh: '检测语音停顿区间',
    roleEn: 'Detects speech pauses and active segments',
    downloadUrl:
        'https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-segmentation-models/sherpa-onnx-pyannote-segmentation-3-0.tar.bz2',
    chinaProxyDownloadUrl:
        'https://gh-proxy.org/https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-segmentation-models/sherpa-onnx-pyannote-segmentation-3-0.tar.bz2',
    downloadBytes: 6958444,
    installedBytes: 1540506,
    isTarBz2: true,
    expectedOutputs: <String>[speakerSegmentationFile],
    directFiles: <CaptionDirectFileSpec>[
      CaptionDirectFileSpec(
        targetFileName: speakerSegmentationFile,
        hfRepo: 'csukuangfj/sherpa-onnx-pyannote-segmentation-3-0',
        hfFilePath: 'model.int8.onnx',
        expectedBytes: 1540506,
      ),
    ],
  );

  static const CaptionModelArtifactSpec _campplusArtifact =
      CaptionModelArtifactSpec(
    id: 'campplus-embedding',
    displayNameZh: '说话人声纹分段',
    displayNameEn: 'Speaker Turn Detection',
    roleZh: '辅助识别说话人切换并自动分段',
    roleEn: 'Detects speaker changes for natural paragraphs',
    downloadUrl:
        'https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx',
    chinaProxyDownloadUrl:
        'https://gh-proxy.org/https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx',
    downloadBytes: 28281139,
    installedBytes: 28281139,
    isTarBz2: false,
    expectedOutputs: <String>[speakerEmbeddingFile],
    directFiles: <CaptionDirectFileSpec>[
      CaptionDirectFileSpec(
        targetFileName: speakerEmbeddingFile,
        hfRepo: 'csukuangfj/speaker-embedding-models',
        hfFilePath: '3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx',
        expectedBytes: 28281139,
      ),
    ],
  );

  /// Default multilingual pack: SenseVoice INT8 (zh / en / ja / ko / yue)
  /// with built-in punctuation + ITN, plus pyannote + CAMPPlus paragraphing.
  static const CaptionModelPackDefinition senseVoiceMultiPack =
      CaptionModelPackDefinition(
    packId: CaptionModelPackId.senseVoiceMulti,
    engineType: CaptionEngineType.senseVoice,
    displayNameZh: '多语言通用',
    displayNameEn: 'Multilingual',
    subtitleZh: '中 / 英 / 日 / 韩 / 粤',
    subtitleEn: 'ZH / EN / JA / KO / Yue',
    supportsLanguageSelection: true,
    totalDownloadBytes: 201023461,
    totalInstalledBytes: 267253086,
    requiredSpaceBytes: 420000000,
    requiredInstalledFiles: <String>[
      senseVoiceModelFile,
      tokensFile,
      speakerSegmentationFile,
      speakerEmbeddingFile,
    ],
    bundledAssetCandidates: <String>[
      'assets/models/sense-voice-multi-1.0.tar.xz',
      'assets/models/sense-voice-multi-1.0.tar.bz2',
    ],
    artifacts: <CaptionModelArtifactSpec>[
      CaptionModelArtifactSpec(
        id: 'sense-voice-asr',
        displayNameZh: '多语言语音识别',
        displayNameEn: 'Multilingual Speech Recognition',
        roleZh: '支持中文、英语、日语、韩语、粤语自动识别与内置标点',
        roleEn:
            'Recognizes Chinese, English, Japanese, Korean, and Cantonese with built-in punctuation',
        downloadUrl:
            'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09.tar.bz2',
        chinaProxyDownloadUrl:
            'https://gh-proxy.org/https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09.tar.bz2',
        downloadBytes: 165783878,
        installedBytes: 237431441,
        isTarBz2: true,
        expectedOutputs: <String>[
          senseVoiceModelFile,
          tokensFile,
        ],
        directFiles: <CaptionDirectFileSpec>[
          CaptionDirectFileSpec(
            targetFileName: senseVoiceModelFile,
            hfRepo:
                'csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09',
            hfFilePath: 'model.int8.onnx',
            expectedBytes: 237115547,
          ),
          CaptionDirectFileSpec(
            targetFileName: tokensFile,
            hfRepo:
                'csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09',
            hfFilePath: 'tokens.txt',
            expectedBytes: 315894,
          ),
        ],
      ),
      _pyannoteArtifact,
      _campplusArtifact,
    ],
  );

  /// Mandarin streaming pack strictly matching AUDIO_TO_TEXT_MODELS.md.
  static const CaptionModelPackDefinition zipformerZhPack =
      CaptionModelPackDefinition(
    packId: CaptionModelPackId.zipformerZh,
    engineType: CaptionEngineType.zipformer,
    displayNameZh: '中文专精',
    displayNameEn: 'Mandarin Streaming',
    subtitleZh: '普通话长篇有声书',
    subtitleEn: 'Optimized for Mandarin',
    supportsLanguageSelection: false,
    totalDownloadBytes: 232591936,
    totalInstalledBytes: 272700000,
    requiredSpaceBytes: 405340000,
    requiredInstalledFiles: <String>[
      encoderFile,
      decoderFile,
      joinerFile,
      tokensFile,
      punctuationFile,
      speakerSegmentationFile,
      speakerEmbeddingFile,
    ],
    bundledAssetCandidates: <String>[
      'assets/models/zipformer-zh-1.0.tar.xz',
      'assets/models/zipformer-zh-1.0.tar.bz2',
    ],
    artifacts: <CaptionModelArtifactSpec>[
      CaptionModelArtifactSpec(
        id: 'zipformer-asr',
        displayNameZh: '中文流式识别',
        displayNameEn: 'Mandarin Streaming ASR',
        roleZh: '识别普通话并输出文字与时间戳',
        roleEn: 'Transcribes Mandarin speech with token timestamps',
        downloadUrl:
            'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30.tar.bz2',
        chinaProxyDownloadUrl:
            'https://gh-proxy.org/https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30.tar.bz2',
        downloadBytes: 132634597,
        installedBytes: 167360920,
        isTarBz2: true,
        expectedOutputs: <String>[
          encoderFile,
          decoderFile,
          joinerFile,
          tokensFile,
        ],
        directFiles: <CaptionDirectFileSpec>[
          CaptionDirectFileSpec(
            targetFileName: encoderFile,
            hfRepo:
                'csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30',
            hfFilePath: 'encoder.int8.onnx',
            expectedBytes: 161141793,
          ),
          CaptionDirectFileSpec(
            targetFileName: decoderFile,
            hfRepo:
                'csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30',
            hfFilePath: 'decoder.onnx',
            expectedBytes: 5165083,
          ),
          CaptionDirectFileSpec(
            targetFileName: joinerFile,
            hfRepo:
                'csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30',
            hfFilePath: 'joiner.int8.onnx',
            expectedBytes: 1033416,
          ),
          CaptionDirectFileSpec(
            targetFileName: tokensFile,
            hfRepo:
                'csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30',
            hfFilePath: 'tokens.txt',
            expectedBytes: 20628,
          ),
        ],
      ),
      CaptionModelArtifactSpec(
        id: 'ct-transformer-punct',
        displayNameZh: '智能标点恢复',
        displayNameEn: 'Punctuation Restoration',
        roleZh: '自动补全逗号、句号等标点',
        roleEn: 'Restores punctuation while keeping timestamps',
        downloadUrl:
            'https://github.com/k2-fsa/sherpa-onnx/releases/download/punctuation-models/sherpa-onnx-punct-ct-transformer-zh-en-vocab272727-2024-04-12-int8.tar.bz2',
        chinaProxyDownloadUrl:
            'https://gh-proxy.org/https://github.com/k2-fsa/sherpa-onnx/releases/download/punctuation-models/sherpa-onnx-punct-ct-transformer-zh-en-vocab272727-2024-04-12-int8.tar.bz2',
        downloadBytes: 64717756,
        installedBytes: 75519198,
        isTarBz2: true,
        expectedOutputs: <String>[punctuationFile],
        directFiles: <CaptionDirectFileSpec>[
          CaptionDirectFileSpec(
            targetFileName: punctuationFile,
            hfRepo:
                'ranger810/sherpa-onnx-punct-ct-transformer-zh-en-vocab272727-2024-04-12-int8',
            hfFilePath: 'model.int8.onnx',
            expectedBytes: 75519198,
          ),
        ],
      ),
      _pyannoteArtifact,
      _campplusArtifact,
    ],
  );

  static const List<CaptionModelPackDefinition> allPacks =
      <CaptionModelPackDefinition>[
    senseVoiceMultiPack,
    zipformerZhPack,
  ];

  static CaptionModelPackDefinition packFor(CaptionModelPackId id) {
    return switch (id) {
      CaptionModelPackId.senseVoiceMulti => senseVoiceMultiPack,
      CaptionModelPackId.zipformerZh => zipformerZhPack,
    };
  }

  // Backward-compatible aliases referencing the zipformerZh pack.
  static List<String> get requiredInstalledFiles =>
      zipformerZhPack.requiredInstalledFiles;
  static List<CaptionModelArtifactSpec> get artifacts =>
      zipformerZhPack.artifacts;
  static int get totalDownloadBytes => zipformerZhPack.totalDownloadBytes;
  static int get totalInstalledBytes => zipformerZhPack.totalInstalledBytes;
}

/// Resolved file paths for an installed caption model pack.
class InstalledCaptionModelPaths {
  const InstalledCaptionModelPaths({
    required this.packId,
    required this.directoryPath,
    required this.tokensPath,
    required this.speakerSegmentationPath,
    required this.speakerEmbeddingPath,
    this.senseVoiceModelPath = '',
    this.encoderPath = '',
    this.decoderPath = '',
    this.joinerPath = '',
    this.punctuationPath = '',
  });

  factory InstalledCaptionModelPaths.inDirectory(
    String dir, {
    CaptionModelPackId packId = CaptionModelPackId.zipformerZh,
  }) {
    final sep = Platform.pathSeparator;
    final clean = dir.endsWith(sep) ? dir.substring(0, dir.length - 1) : dir;
    if (packId == CaptionModelPackId.senseVoiceMulti) {
      return InstalledCaptionModelPaths(
        packId: packId,
        directoryPath: clean,
        senseVoiceModelPath:
            '$clean$sep${CaptionModelPackSpec.senseVoiceModelFile}',
        tokensPath: '$clean$sep${CaptionModelPackSpec.tokensFile}',
        speakerSegmentationPath:
            '$clean$sep${CaptionModelPackSpec.speakerSegmentationFile}',
        speakerEmbeddingPath:
            '$clean$sep${CaptionModelPackSpec.speakerEmbeddingFile}',
      );
    }
    return InstalledCaptionModelPaths(
      packId: packId,
      directoryPath: clean,
      encoderPath: '$clean$sep${CaptionModelPackSpec.encoderFile}',
      decoderPath: '$clean$sep${CaptionModelPackSpec.decoderFile}',
      joinerPath: '$clean$sep${CaptionModelPackSpec.joinerFile}',
      tokensPath: '$clean$sep${CaptionModelPackSpec.tokensFile}',
      punctuationPath: '$clean$sep${CaptionModelPackSpec.punctuationFile}',
      speakerSegmentationPath:
          '$clean$sep${CaptionModelPackSpec.speakerSegmentationFile}',
      speakerEmbeddingPath:
          '$clean$sep${CaptionModelPackSpec.speakerEmbeddingFile}',
    );
  }

  final CaptionModelPackId packId;
  final String directoryPath;
  final String senseVoiceModelPath;
  final String encoderPath;
  final String decoderPath;
  final String joinerPath;
  final String tokensPath;
  final String punctuationPath;
  final String speakerSegmentationPath;
  final String speakerEmbeddingPath;

  CaptionEngineType get engineType =>
      CaptionModelPackSpec.packFor(packId).engineType;

  List<String> get allFiles => packId == CaptionModelPackId.senseVoiceMulti
      ? <String>[
          senseVoiceModelPath,
          tokensPath,
          speakerSegmentationPath,
          speakerEmbeddingPath,
        ]
      : <String>[
          encoderPath,
          decoderPath,
          joinerPath,
          tokensPath,
          punctuationPath,
          speakerSegmentationPath,
          speakerEmbeddingPath,
        ];

  Map<String, String> toMap() => <String, String>{
        'packId': packId.id,
        'directoryPath': directoryPath,
        'senseVoiceModelPath': senseVoiceModelPath,
        'encoderPath': encoderPath,
        'decoderPath': decoderPath,
        'joinerPath': joinerPath,
        'tokensPath': tokensPath,
        'punctuationPath': punctuationPath,
        'speakerSegmentationPath': speakerSegmentationPath,
        'speakerEmbeddingPath': speakerEmbeddingPath,
      };

  factory InstalledCaptionModelPaths.fromMap(Map<Object?, Object?> map) {
    return InstalledCaptionModelPaths(
      packId: CaptionModelPackId.fromId(map['packId'] as String?),
      directoryPath: map['directoryPath'] as String? ?? '',
      senseVoiceModelPath: map['senseVoiceModelPath'] as String? ?? '',
      encoderPath: map['encoderPath'] as String? ?? '',
      decoderPath: map['decoderPath'] as String? ?? '',
      joinerPath: map['joinerPath'] as String? ?? '',
      tokensPath: map['tokensPath'] as String? ?? '',
      punctuationPath: map['punctuationPath'] as String? ?? '',
      speakerSegmentationPath: map['speakerSegmentationPath'] as String? ?? '',
      speakerEmbeddingPath: map['speakerEmbeddingPath'] as String? ?? '',
    );
  }
}

enum CaptionModelStatus {
  notInstalled,
  downloading,
  extracting,
  installed,
  error,
}

/// Summary returned after importing user-supplied model files or archives.
class CaptionModelImportResult {
  const CaptionModelImportResult({
    required this.importedFiles,
    required this.missingFiles,
  });

  final List<String> importedFiles;
  final List<String> missingFiles;

  bool get isComplete => missingFiles.isEmpty;
}

/// One ASR token with its chapter-relative timestamp in seconds.
class CaptionToken {
  const CaptionToken({
    required this.text,
    required this.timestampSeconds,
  });

  final String text;
  final double timestampSeconds;

  Map<String, dynamic> toJson() => <String, dynamic>{
        't': text,
        's': timestampSeconds,
      };

  factory CaptionToken.fromJson(Map<String, dynamic> json) {
    return CaptionToken(
      text: json['t'] as String? ?? '',
      timestampSeconds: (json['s'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// A speaker-diarization voice interval returned by pyannote + CAMPPlus.
class VoiceTurnSegment {
  const VoiceTurnSegment({
    required this.startSeconds,
    required this.endSeconds,
    required this.speakerId,
  });

  final double startSeconds;
  final double endSeconds;
  final int speakerId;
}

/// One synchronized reading sentence inside an article paragraph.
class CaptionCue {
  const CaptionCue({
    required this.id,
    required this.startSeconds,
    required this.endSeconds,
    required this.text,
    this.isParagraphStart = false,
    this.isProvisional = false,
  });

  final int id;
  final double startSeconds;
  final double endSeconds;
  final String text;
  final bool isParagraphStart;
  final bool isProvisional;

  CaptionCue copyWith({
    int? id,
    double? startSeconds,
    double? endSeconds,
    String? text,
    bool? isParagraphStart,
    bool? isProvisional,
  }) {
    return CaptionCue(
      id: id ?? this.id,
      startSeconds: startSeconds ?? this.startSeconds,
      endSeconds: endSeconds ?? this.endSeconds,
      text: text ?? this.text,
      isParagraphStart: isParagraphStart ?? this.isParagraphStart,
      isProvisional: isProvisional ?? this.isProvisional,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'start': startSeconds,
        'end': endSeconds,
        'text': text,
        'para': isParagraphStart,
      };

  factory CaptionCue.fromJson(Map<String, dynamic> json) {
    return CaptionCue(
      id: (json['id'] as num?)?.toInt() ?? 0,
      startSeconds: (json['start'] as num?)?.toDouble() ?? 0.0,
      endSeconds: (json['end'] as num?)?.toDouble() ?? 0.0,
      text: json['text'] as String? ?? '',
      isParagraphStart: json['para'] == true,
    );
  }
}

/// A reading paragraph composed of one or more [CaptionCue] sentences.
class CaptionParagraph {
  const CaptionParagraph({
    required this.index,
    required this.cues,
  });

  final int index;
  final List<CaptionCue> cues;

  double get startSeconds => cues.isEmpty ? 0.0 : cues.first.startSeconds;
  double get endSeconds => cues.isEmpty ? 0.0 : cues.last.endSeconds;
}
