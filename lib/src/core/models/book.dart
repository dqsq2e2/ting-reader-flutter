import '_helpers.dart';

class Book {
  const Book({
    required this.id,
    required this.libraryId,
    required this.title,
    this.author,
    this.narrator,
    this.description,
    this.coverUrl,
    this.themeColor,
    this.duration,
    this.size,
    this.path,
    this.hash,
    this.createdAt,
    this.updatedAt,
    this.isFavorite = false,
    this.libraryType,
    this.canWriteMetadataFiles = false,
    this.manualCorrected = false,
    this.skipIntro = 0,
    this.skipOutro = 0,
    this.tags,
    this.genre,
    this.year,
    this.chapterRegex,
    this.progressPercent = 0,
  });

  final String id;
  final String libraryId;
  final String title;
  final String? author;
  final String? narrator;
  final String? description;
  final String? coverUrl;
  final String? themeColor;
  final int? duration;
  final int? size;
  final String? path;
  final String? hash;
  final String? createdAt;
  final String? updatedAt;
  final bool isFavorite;
  final String? libraryType;
  final bool canWriteMetadataFiles;
  final bool manualCorrected;
  final int skipIntro;
  final int skipOutro;
  final String? tags;
  final String? genre;
  final int? year;
  final String? chapterRegex;
  final double progressPercent;

  // 书籍缓存序列化字段。
  // 来源 sliencio/ting-reader-flutter@c64017c
  Map<String, dynamic> toJson() => {
        'id': id,
        'library_id': libraryId,
        'title': title,
        'author': author,
        'narrator': narrator,
        'description': description,
        'cover_url': coverUrl,
        'theme_color': themeColor,
        'duration': duration,
        'size': size,
        'path': path,
        'hash': hash,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'is_favorite': isFavorite,
        'library_type': libraryType,
        'can_write_metadata_files': canWriteMetadataFiles,
        'manual_corrected': manualCorrected,
        'skip_intro': skipIntro,
        'skip_outro': skipOutro,
        'tags': tags,
        'genre': genre,
        'year': year,
        'chapter_regex': chapterRegex,
        'progress_percent': progressPercent,
      };

  factory Book.fromJson(Map<String, dynamic> json) {
    return Book(
      id: readString(json, 'id') ?? '',
      libraryId: readString(json, 'library_id') ?? '',
      title: readString(json, 'title') ?? '',
      author: readString(json, 'author'),
      narrator: readString(json, 'narrator'),
      description: readString(json, 'description'),
      coverUrl: readString(json, 'cover_url'),
      themeColor: readString(json, 'theme_color'),
      duration: readInt(json, 'duration'),
      size: readInt(json, 'size'),
      path: readString(json, 'path'),
      hash: readString(json, 'hash'),
      createdAt: readString(json, 'created_at'),
      updatedAt: readString(json, 'updated_at'),
      isFavorite: readBool(json, 'is_favorite') ?? false,
      libraryType: readString(json, 'library_type'),
      canWriteMetadataFiles: readBool(json, 'can_write_metadata_files') ??
          (readString(json, 'library_type') == 'local'),
      manualCorrected: readBool(json, 'manual_corrected') ?? false,
      skipIntro: readInt(json, 'skip_intro') ?? 0,
      skipOutro: readInt(json, 'skip_outro') ?? 0,
      tags: readString(json, 'tags'),
      genre: readString(json, 'genre'),
      year: readInt(json, 'year'),
      chapterRegex: readString(json, 'chapter_regex'),
      progressPercent:
          (readDouble(json, 'progress_percent') ?? 0).clamp(0, 100).toDouble(),
    );
  }

  Book copyWith({
    String? title,
    String? author,
    String? narrator,
    String? description,
    String? coverUrl,
    String? themeColor,
    bool? isFavorite,
    bool? manualCorrected,
    int? skipIntro,
    int? skipOutro,
    String? tags,
    String? genre,
    int? year,
    String? chapterRegex,
    double? progressPercent,
  }) {
    return Book(
      id: id,
      libraryId: libraryId,
      title: title ?? this.title,
      author: author ?? this.author,
      narrator: narrator ?? this.narrator,
      description: description ?? this.description,
      coverUrl: coverUrl ?? this.coverUrl,
      themeColor: themeColor ?? this.themeColor,
      duration: duration,
      size: size,
      path: path,
      hash: hash,
      createdAt: createdAt,
      updatedAt: updatedAt,
      isFavorite: isFavorite ?? this.isFavorite,
      libraryType: libraryType,
      canWriteMetadataFiles: canWriteMetadataFiles,
      manualCorrected: manualCorrected ?? this.manualCorrected,
      skipIntro: skipIntro ?? this.skipIntro,
      skipOutro: skipOutro ?? this.skipOutro,
      tags: tags ?? this.tags,
      genre: genre ?? this.genre,
      year: year ?? this.year,
      chapterRegex: chapterRegex ?? this.chapterRegex,
      progressPercent: progressPercent ?? this.progressPercent,
    );
  }
}
