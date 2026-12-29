import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'caption_models.dart';

class CaptionModelDownloadProgress {
  const CaptionModelDownloadProgress({
    required this.stage,
    required this.artifactIndex,
    required this.artifactCount,
    required this.labelZh,
    required this.labelEn,
    required this.receivedBytes,
    required this.totalBytes,
  });

  final CaptionModelStatus stage;
  final int artifactIndex;
  final int artifactCount;
  final String labelZh;
  final String labelEn;
  final int receivedBytes;
  final int totalBytes;

  double get fraction => totalBytes <= 0
      ? 0.0
      : (receivedBytes / totalBytes).clamp(0.0, 1.0).toDouble();
}

/// Manages installing, extracting (from bundled offline asset or local
/// archives/files), downloading (with silent locale-aware routing and
/// fallback), verifying, and removing local caption model packs under
/// `<ApplicationSupport>/CaptionModels/<packId>/`.
class CaptionModelStore {
  CaptionModelStore({
    Dio? dio,
    Future<Directory> Function()? supportDirectoryProvider,
    AssetBundle? assetBundle,
  })  : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 25),
              receiveTimeout: const Duration(minutes: 5),
              followRedirects: true,
              maxRedirects: 8,
            )),
        _supportDirectoryProvider =
            supportDirectoryProvider ?? getApplicationSupportDirectory,
        _assetBundle = assetBundle ?? rootBundle;

  final Dio _dio;
  final Future<Directory> Function() _supportDirectoryProvider;
  final AssetBundle _assetBundle;

  Future<Directory> packDirectory([
    CaptionModelPackId packId = CaptionModelPackSpec.defaultPackId,
  ]) async {
    final base = await _supportDirectoryProvider();
    final sep = Platform.pathSeparator;
    return Directory('${base.path}${sep}CaptionModels$sep${packId.id}');
  }

  /// Checks whether this build includes a bundled offline archive for [packId].
  Future<String?> resolveBundledAssetPath([
    CaptionModelPackId packId = CaptionModelPackSpec.defaultPackId,
  ]) async {
    if (kIsWeb) return null;
    final candidates =
        CaptionModelPackSpec.packFor(packId).bundledAssetCandidates;
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(_assetBundle);
      final assets = manifest.listAssets();
      for (final candidate in candidates) {
        if (assets.contains(candidate)) return candidate;
      }
    } catch (_) {
      for (final candidate in candidates) {
        try {
          await _assetBundle.load(candidate);
          return candidate;
        } catch (_) {}
      }
    }
    return null;
  }

  Future<bool> hasBundledPack([
    CaptionModelPackId packId = CaptionModelPackSpec.defaultPackId,
  ]) async =>
      (await resolveBundledAssetPath(packId)) != null;

  Future<Set<CaptionModelPackId>> availableBundledPacks() async {
    final found = <CaptionModelPackId>{};
    for (final pack in CaptionModelPackSpec.allPacks) {
      if (await hasBundledPack(pack.packId)) {
        found.add(pack.packId);
      }
    }
    return found;
  }

  Future<List<String>> missingRequiredFiles([
    CaptionModelPackId packId = CaptionModelPackSpec.defaultPackId,
  ]) async {
    final requiredFiles =
        CaptionModelPackSpec.packFor(packId).requiredInstalledFiles;
    if (kIsWeb) return requiredFiles;
    final dir = await packDirectory(packId);
    if (!await dir.exists()) return requiredFiles;
    final sep = Platform.pathSeparator;
    final missing = <String>[];
    for (final name in requiredFiles) {
      final file = File('${dir.path}$sep$name');
      if (!await file.exists() || await file.length() <= 0) {
        missing.add(name);
      }
    }
    return missing;
  }

  Future<InstalledCaptionModelPaths?> resolveInstalledPaths([
    CaptionModelPackId packId = CaptionModelPackSpec.defaultPackId,
  ]) async {
    if (kIsWeb) return null;
    final dir = await packDirectory(packId);
    if (!await dir.exists()) return null;
    final paths =
        InstalledCaptionModelPaths.inDirectory(dir.path, packId: packId);
    for (final filePath in paths.allFiles) {
      final file = File(filePath);
      if (!await file.exists() || await file.length() <= 0) return null;
    }
    return paths;
  }

  Future<int> installedSizeBytes([
    CaptionModelPackId packId = CaptionModelPackSpec.defaultPackId,
  ]) async {
    if (kIsWeb) return 0;
    final dir = await packDirectory(packId);
    if (!await dir.exists()) return 0;
    final sep = Platform.pathSeparator;
    var total = 0;
    for (final name
        in CaptionModelPackSpec.packFor(packId).requiredInstalledFiles) {
      final file = File('${dir.path}$sep$name');
      if (await file.exists()) {
        total += await file.length();
      }
    }
    return total;
  }

  Future<void> deleteModelPack([
    CaptionModelPackId packId = CaptionModelPackSpec.defaultPackId,
  ]) async {
    if (kIsWeb) return;
    final dir = await packDirectory(packId);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// Resolves the effective download source strategy silently from locale.
  static CaptionDownloadSource resolveEffectiveSource({
    required CaptionDownloadSource preference,
    required String languageCode,
  }) {
    if (preference != CaptionDownloadSource.auto) return preference;
    return languageCode.toLowerCase().startsWith('zh')
        ? CaptionDownloadSource.chinaMirror
        : CaptionDownloadSource.globalDirect;
  }

  /// Applies an optional user-specified mirror prefix to an artifact URL.
  static String resolveDownloadUrl(String originalUrl, {String? mirrorPrefix}) {
    final prefix = mirrorPrefix?.trim() ?? '';
    if (prefix.isEmpty) return originalUrl;
    if (prefix.contains('{url}')) {
      return prefix.replaceAll('{url}', originalUrl);
    }
    final normalized = prefix.endsWith('/') ? prefix : '$prefix/';
    return '$normalized$originalUrl';
  }

  /// Returns ordered archive fallback URLs for an artifact.
  static List<String> resolveArchiveCandidates(
    CaptionModelArtifactSpec artifact, {
    required CaptionDownloadSource effectiveSource,
    String? customMirrorPrefix,
  }) {
    final custom = customMirrorPrefix?.trim() ?? '';
    if (custom.isNotEmpty) {
      return <String>[
        resolveDownloadUrl(artifact.downloadUrl, mirrorPrefix: custom),
        artifact.downloadUrl,
      ];
    }
    return switch (effectiveSource) {
      CaptionDownloadSource.chinaMirror => <String>[
          if (artifact.chinaProxyDownloadUrl != null)
            artifact.chinaProxyDownloadUrl!,
          artifact.downloadUrl,
        ],
      CaptionDownloadSource.globalDirect ||
      CaptionDownloadSource.githubDirect ||
      CaptionDownloadSource.auto =>
        <String>[artifact.downloadUrl],
    };
  }

  /// Returns ordered direct-file URLs for one file under a given strategy.
  static List<String> resolveDirectFileUrls(
    CaptionDirectFileSpec fileSpec, {
    required CaptionDownloadSource effectiveSource,
  }) {
    return switch (effectiveSource) {
      CaptionDownloadSource.chinaMirror => <String>[
          fileSpec.hfMirrorUrl,
          fileSpec.huggingFaceUrl,
        ],
      CaptionDownloadSource.globalDirect => <String>[
          fileSpec.huggingFaceUrl,
          fileSpec.hfMirrorUrl,
        ],
      CaptionDownloadSource.githubDirect ||
      CaptionDownloadSource.auto =>
        const <String>[],
    };
  }

  /// Installs [packId] from the offline bundled Flutter asset.
  Future<InstalledCaptionModelPaths> installFromBundledAsset({
    required void Function(CaptionModelDownloadProgress progress) onProgress,
    CaptionModelPackId packId = CaptionModelPackSpec.defaultPackId,
  }) async {
    if (kIsWeb) {
      throw UnsupportedError('Bundled caption models are not supported on web');
    }
    final assetPath = await resolveBundledAssetPath(packId);
    if (assetPath == null) {
      throw StateError('No bundled offline caption model archive found');
    }

    final pack = CaptionModelPackSpec.packFor(packId);
    final dir = await packDirectory(packId);
    await dir.create(recursive: true);
    final sep = Platform.pathSeparator;
    final stagingDir = Directory('${dir.path}$sep.staging');
    await stagingDir.create(recursive: true);

    final archiveName = assetPath.split('/').last;
    final stagedArchive = '${stagingDir.path}$sep$archiveName';
    try {
      onProgress(CaptionModelDownloadProgress(
        stage: CaptionModelStatus.extracting,
        artifactIndex: 0,
        artifactCount: 1,
        labelZh: '正在读取内置模型…',
        labelEn: 'Reading bundled models…',
        receivedBytes: 0,
        totalBytes: pack.totalInstalledBytes,
      ));

      final copiedBytes = await _copyBundledAssetToFile(
        assetPath,
        stagedArchive,
      );

      onProgress(CaptionModelDownloadProgress(
        stage: CaptionModelStatus.extracting,
        artifactIndex: 0,
        artifactCount: 1,
        labelZh: '正在解压内置模型…',
        labelEn: 'Extracting bundled models…',
        receivedBytes: copiedBytes,
        totalBytes: pack.totalInstalledBytes,
      ));

      await extractLocalArchiveToPack(
        archivePath: stagedArchive,
        stagingDirPath: stagingDir.path,
        destinationDirPath: dir.path,
        packId: packId,
      );
    } finally {
      await _deleteIfExists(stagedArchive);
      try {
        if (await stagingDir.exists()) {
          await stagingDir.delete(recursive: true);
        }
      } catch (_) {}
    }

    final installed = await resolveInstalledPaths(packId);
    if (installed == null) {
      throw StateError(
        'Bundled archive for ${pack.id} is incomplete',
      );
    }
    return installed;
  }

  /// Copies a bundled asset to disk in a dedicated frame so the ByteData buffer
  /// can be garbage-collected before decompression runs in a worker isolate.
  Future<int> _copyBundledAssetToFile(
    String assetPath,
    String destinationPath,
  ) async {
    final data = await _assetBundle.load(assetPath);
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    await File(destinationPath).writeAsBytes(bytes, flush: true);
    return bytes.length;
  }

  /// Imports user-selected local archives (`.tar.xz`, `.tar.bz2`, `.zip`)
  /// and/or raw model files (`.onnx`, `tokens.txt`) into [packId]'s directory.
  Future<CaptionModelImportResult> importLocalFiles({
    required List<String> filePaths,
    required void Function(CaptionModelDownloadProgress progress) onProgress,
    CaptionModelPackId packId = CaptionModelPackSpec.defaultPackId,
  }) async {
    if (kIsWeb) {
      throw UnsupportedError('Local model import is not supported on web');
    }
    if (filePaths.isEmpty) {
      return CaptionModelImportResult(
        importedFiles: const <String>[],
        missingFiles: await missingRequiredFiles(packId),
      );
    }

    final dir = await packDirectory(packId);
    await dir.create(recursive: true);
    final sep = Platform.pathSeparator;
    final stagingDir = Directory('${dir.path}$sep.staging');
    await stagingDir.create(recursive: true);

    final imported = <String>{};
    try {
      for (var i = 0; i < filePaths.length; i++) {
        final srcPath = filePaths[i];
        final srcFile = File(srcPath);
        if (!await srcFile.exists()) continue;

        final fileName = _baseName(srcPath);
        final lower = fileName.toLowerCase();
        onProgress(CaptionModelDownloadProgress(
          stage: CaptionModelStatus.extracting,
          artifactIndex: i,
          artifactCount: filePaths.length,
          labelZh: '正在导入 $fileName',
          labelEn: 'Importing $fileName',
          receivedBytes: i,
          totalBytes: filePaths.length,
        ));

        if (lower.endsWith('.tar.xz') ||
            lower.endsWith('.txz') ||
            lower.endsWith('.tar.bz2') ||
            lower.endsWith('.tbz2') ||
            lower.endsWith('.zip') ||
            lower.endsWith('.tar')) {
          final extracted = await extractLocalArchiveToPack(
            archivePath: srcPath,
            stagingDirPath: stagingDir.path,
            destinationDirPath: dir.path,
            packId: packId,
          );
          imported.addAll(extracted);
        } else {
          final targetName = mapLooseFileNameToTarget(fileName, packId: packId);
          if (targetName != null) {
            final destPath = '${dir.path}$sep$targetName';
            await _deleteIfExists(destPath);
            await srcFile.copy(destPath);
            imported.add(targetName);
          }
        }
      }
    } finally {
      try {
        if (await stagingDir.exists()) {
          await stagingDir.delete(recursive: true);
        }
      } catch (_) {}
    }

    final missing = await missingRequiredFiles(packId);
    return CaptionModelImportResult(
      importedFiles: imported.toList()..sort(),
      missingFiles: missing,
    );
  }

  /// Downloads and installs all artifacts for [packId] on demand.
  Future<InstalledCaptionModelPaths> installPack({
    required void Function(CaptionModelDownloadProgress progress) onProgress,
    CaptionModelPackId packId = CaptionModelPackSpec.defaultPackId,
    CancelToken? cancelToken,
    CaptionDownloadSource sourcePreference = CaptionDownloadSource.auto,
    String languageCode = 'zh',
    String? mirrorPrefix,
  }) async {
    if (kIsWeb) {
      throw UnsupportedError('Local caption models are not supported on web');
    }

    final pack = CaptionModelPackSpec.packFor(packId);
    final effectiveSource = resolveEffectiveSource(
      preference: sourcePreference,
      languageCode: languageCode,
    );
    final hasCustomMirror = (mirrorPrefix?.trim() ?? '').isNotEmpty;

    final dir = await packDirectory(packId);
    await dir.create(recursive: true);
    final sep = Platform.pathSeparator;
    final stagingDir = Directory('${dir.path}$sep.staging');
    await stagingDir.create(recursive: true);

    // Reuse shared speaker-turn files from any already-installed sibling pack
    // to avoid downloading ~30 MB twice.
    await _copySharedAuxiliaryFilesFromSiblings(packId, dir.path);

    final artifacts = pack.artifacts;
    final useDirectFilesFirst = !hasCustomMirror &&
        (effectiveSource == CaptionDownloadSource.chinaMirror ||
            effectiveSource == CaptionDownloadSource.globalDirect);

    final totalExpected = useDirectFilesFirst
        ? pack.totalInstalledBytes
        : pack.totalDownloadBytes;
    var completedBytes = 0;

    for (var i = 0; i < artifacts.length; i++) {
      _checkCancelled(cancelToken, artifacts[i].downloadUrl);
      final artifact = artifacts[i];
      final artifactWeight = useDirectFilesFirst
          ? artifact.installedBytes
          : artifact.downloadBytes;

      if (await _outputsPresent(dir.path, artifact.expectedOutputs)) {
        completedBytes += artifactWeight;
        onProgress(CaptionModelDownloadProgress(
          stage: CaptionModelStatus.downloading,
          artifactIndex: i,
          artifactCount: artifacts.length,
          labelZh: artifact.displayNameZh,
          labelEn: artifact.displayNameEn,
          receivedBytes: completedBytes.clamp(0, totalExpected),
          totalBytes: totalExpected,
        ));
        continue;
      }

      var installedViaDirect = false;
      if (useDirectFilesFirst && artifact.directFiles.isNotEmpty) {
        try {
          var subCompleted = 0;
          for (final fileSpec in artifact.directFiles) {
            _checkCancelled(cancelToken, fileSpec.hfMirrorUrl);
            final targetPath = '${dir.path}$sep${fileSpec.targetFileName}';
            final targetFile = File(targetPath);
            if (await targetFile.exists() && await targetFile.length() > 0) {
              subCompleted += fileSpec.expectedBytes;
              continue;
            }
            final stagedPath =
                '${stagingDir.path}$sep${fileSpec.targetFileName}';
            final urls = resolveDirectFileUrls(
              fileSpec,
              effectiveSource: effectiveSource,
            );
            await _downloadFromCandidates(
              urls: urls,
              destinationPath: stagedPath,
              expectedBytes: fileSpec.expectedBytes,
              cancelToken: cancelToken,
              onBytes: (receivedInFile, _) {
                final cur = completedBytes + subCompleted + receivedInFile;
                onProgress(CaptionModelDownloadProgress(
                  stage: CaptionModelStatus.downloading,
                  artifactIndex: i,
                  artifactCount: artifacts.length,
                  labelZh: artifact.displayNameZh,
                  labelEn: artifact.displayNameEn,
                  receivedBytes: cur.clamp(0, totalExpected),
                  totalBytes: totalExpected,
                ));
              },
            );
            await _deleteIfExists(targetPath);
            await File(stagedPath).rename(targetPath);
            subCompleted += fileSpec.expectedBytes;
          }
          installedViaDirect =
              await _outputsPresent(dir.path, artifact.expectedOutputs);
        } on DioException catch (err) {
          if (err.type == DioExceptionType.cancel) rethrow;
          installedViaDirect = false;
        } catch (_) {
          installedViaDirect = false;
        }
      }

      if (!installedViaDirect) {
        final candidates = resolveArchiveCandidates(
          artifact,
          effectiveSource: effectiveSource,
          customMirrorPrefix: mirrorPrefix,
        );
        final targetFileName = artifact.isTarBz2
            ? '${artifact.id}.tar.bz2'
            : '${artifact.id}.onnx';
        final tempPath = '${stagingDir.path}$sep$targetFileName';

        await _downloadFromCandidates(
          urls: candidates,
          destinationPath: tempPath,
          expectedBytes: artifact.downloadBytes,
          cancelToken: cancelToken,
          onBytes: (receivedInFile, _) {
            final cur = completedBytes + receivedInFile;
            onProgress(CaptionModelDownloadProgress(
              stage: CaptionModelStatus.downloading,
              artifactIndex: i,
              artifactCount: artifacts.length,
              labelZh: artifact.displayNameZh,
              labelEn: artifact.displayNameEn,
              receivedBytes: cur.clamp(0, totalExpected),
              totalBytes: totalExpected,
            ));
          },
        );

        onProgress(CaptionModelDownloadProgress(
          stage: CaptionModelStatus.extracting,
          artifactIndex: i,
          artifactCount: artifacts.length,
          labelZh: artifact.displayNameZh,
          labelEn: artifact.displayNameEn,
          receivedBytes:
              (completedBytes + artifactWeight).clamp(0, totalExpected),
          totalBytes: totalExpected,
        ));

        if (artifact.isTarBz2) {
          final tarTempPath = '${stagingDir.path}$sep${artifact.id}.tar';
          try {
            await extractNeededFilesFromTarBz2(
              archivePath: tempPath,
              tempTarPath: tarTempPath,
              destinationDirPath: dir.path,
              artifactId: artifact.id,
            );
          } finally {
            await _deleteIfExists(tarTempPath);
            await _deleteIfExists(tempPath);
          }
        } else {
          final outputPath = '${dir.path}$sep${artifact.expectedOutputs.first}';
          await _deleteIfExists(outputPath);
          await File(tempPath).rename(outputPath);
        }
      }

      completedBytes += artifactWeight;
      if (!await _outputsPresent(dir.path, artifact.expectedOutputs)) {
        throw StateError(
          'Model installation for ${artifact.id} did not produce expected files',
        );
      }
    }

    try {
      if (await stagingDir.exists()) {
        await stagingDir.delete(recursive: true);
      }
    } catch (_) {}

    final installed = await resolveInstalledPaths(packId);
    if (installed == null) {
      throw StateError('Model pack verification failed after installation');
    }
    return installed;
  }

  Future<void> _copySharedAuxiliaryFilesFromSiblings(
    CaptionModelPackId targetPackId,
    String targetDirPath,
  ) async {
    final sep = Platform.pathSeparator;
    const sharedFiles = <String>[
      CaptionModelPackSpec.speakerSegmentationFile,
      CaptionModelPackSpec.speakerEmbeddingFile,
    ];
    for (final sibling in CaptionModelPackSpec.allPacks) {
      if (sibling.packId == targetPackId) continue;
      final siblingDir = await packDirectory(sibling.packId);
      if (!await siblingDir.exists()) continue;
      for (final name in sharedFiles) {
        final dest = File('$targetDirPath$sep$name');
        if (await dest.exists() && await dest.length() > 0) continue;
        final src = File('${siblingDir.path}$sep$name');
        if (await src.exists() && await src.length() > 0) {
          try {
            await src.copy(dest.path);
          } catch (_) {}
        }
      }
    }
  }

  Future<void> _downloadFromCandidates({
    required List<String> urls,
    required String destinationPath,
    required int expectedBytes,
    required void Function(int received, int total) onBytes,
    CancelToken? cancelToken,
  }) async {
    Object? lastError;
    for (final url in urls) {
      _checkCancelled(cancelToken, url);
      try {
        await _downloadResumable(
          url: url,
          destinationPath: destinationPath,
          expectedBytes: expectedBytes,
          onBytes: onBytes,
          cancelToken: cancelToken,
        );
        return;
      } on DioException catch (err) {
        if (err.type == DioExceptionType.cancel) rethrow;
        lastError = err;
        await _deleteIfExists('$destinationPath.part');
      } catch (err) {
        lastError = err;
        await _deleteIfExists('$destinationPath.part');
      }
    }
    throw lastError ?? StateError('All download sources failed');
  }

  Future<bool> _outputsPresent(String dirPath, List<String> outputs) async {
    final sep = Platform.pathSeparator;
    for (final name in outputs) {
      final file = File('$dirPath$sep$name');
      if (!await file.exists() || await file.length() <= 0) return false;
    }
    return true;
  }

  Future<void> _downloadResumable({
    required String url,
    required String destinationPath,
    required int expectedBytes,
    required void Function(int received, int total) onBytes,
    CancelToken? cancelToken,
  }) async {
    final partPath = '$destinationPath.part';
    final destFile = File(destinationPath);
    if (await destFile.exists() && await destFile.length() > 0) {
      final len = await destFile.length();
      if (expectedBytes <= 0 || (len - expectedBytes).abs() < 4096) {
        onBytes(len, expectedBytes);
        return;
      }
      await destFile.delete();
    }

    const maxAttempts = 3;
    Object? lastError;

    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _checkCancelled(cancelToken, url);
      final partFile = File(partPath);
      var existing = await partFile.exists() ? await partFile.length() : 0;
      if (expectedBytes > 0 && existing > expectedBytes) {
        await partFile.delete();
        existing = 0;
      }

      try {
        final headers = <String, dynamic>{
          if (existing > 0) 'Range': 'bytes=$existing-',
        };
        final response = await _dio.get<ResponseBody>(
          url,
          options: Options(
            responseType: ResponseType.stream,
            headers: headers.isEmpty ? null : headers,
            validateStatus: (status) =>
                status != null && (status == 200 || status == 206),
          ),
          cancelToken: cancelToken,
        );

        final isPartial = response.statusCode == 206 && existing > 0;
        final mode = isPartial ? FileMode.append : FileMode.writeOnly;
        var received = isPartial ? existing : 0;
        final contentLength = int.tryParse(
              response.headers.value(HttpHeaders.contentLengthHeader) ?? '',
            ) ??
            0;
        final total = contentLength > 0
            ? (isPartial ? existing + contentLength : contentLength)
            : expectedBytes;

        final sink = partFile.openWrite(mode: mode);
        try {
          final stream = response.data?.stream;
          if (stream == null) {
            throw StateError('Empty response stream for $url');
          }
          await for (final chunk in stream) {
            _checkCancelled(cancelToken, url);
            sink.add(chunk);
            received += chunk.length;
            onBytes(received, total);
          }
          await sink.flush();
        } finally {
          await sink.close();
        }

        if (received <= 0) {
          throw StateError('Downloaded 0 bytes from $url');
        }
        if (expectedBytes > 0 && received < (expectedBytes * 0.90).round()) {
          throw StateError(
              'Incomplete download ($received / $expectedBytes B)');
        }
        await _deleteIfExists(destinationPath);
        await partFile.rename(destinationPath);
        return;
      } on DioException catch (err) {
        if (err.type == DioExceptionType.cancel) rethrow;
        lastError = err;
        if (attempt + 1 < maxAttempts) {
          await Future<void>.delayed(Duration(seconds: attempt + 1));
        }
      } catch (err) {
        lastError = err;
        if (attempt + 1 < maxAttempts) {
          await Future<void>.delayed(Duration(seconds: attempt + 1));
        }
      }
    }

    throw lastError ?? StateError('Download failed for $url');
  }

  /// Extracts matching caption model files from a `.tar.xz`, `.tar.bz2`,
  /// `.tar`, or `.zip` archive in a background isolate with disk-backed streaming.
  static Future<List<String>> extractLocalArchiveToPack({
    required String archivePath,
    required String stagingDirPath,
    required String destinationDirPath,
    CaptionModelPackId packId = CaptionModelPackSpec.defaultPackId,
  }) {
    final packIdStr = packId.id;
    return Isolate.run(() {
      return _extractGenericArchiveSync(
        archivePath: archivePath,
        stagingDirPath: stagingDirPath,
        destinationDirPath: destinationDirPath,
        packId: CaptionModelPackId.fromId(packIdStr),
      );
    });
  }

  static List<String> _extractGenericArchiveSync({
    required String archivePath,
    required String stagingDirPath,
    required String destinationDirPath,
    required CaptionModelPackId packId,
  }) {
    final lower = archivePath.toLowerCase();
    final sep = Platform.pathSeparator;
    String? tempTarPath;
    Archive archive;

    if (lower.endsWith('.zip')) {
      final zipInput = InputFileStream(archivePath);
      try {
        archive = ZipDecoder().decodeStream(zipInput);
        return _writeMatchedArchiveFiles(archive, destinationDirPath, packId);
      } finally {
        zipInput.closeSync();
      }
    }

    try {
      String tarPath;
      if (lower.endsWith('.tar.xz') || lower.endsWith('.txz')) {
        tempTarPath =
            '$stagingDirPath${sep}extract_${DateTime.now().microsecondsSinceEpoch}.tar';
        final xzIn = InputFileStream(archivePath);
        final tarOut = OutputFileStream(tempTarPath);
        try {
          XZDecoder().decodeStream(xzIn, tarOut);
        } finally {
          tarOut.closeSync();
          xzIn.closeSync();
        }
        tarPath = tempTarPath;
      } else if (lower.endsWith('.tar.bz2') || lower.endsWith('.tbz2')) {
        tempTarPath =
            '$stagingDirPath${sep}extract_${DateTime.now().microsecondsSinceEpoch}.tar';
        final bzIn = InputFileStream(archivePath);
        final tarOut = OutputFileStream(tempTarPath);
        try {
          BZip2Decoder().decodeStream(bzIn, tarOut);
        } finally {
          tarOut.closeSync();
          bzIn.closeSync();
        }
        tarPath = tempTarPath;
      } else {
        tarPath = archivePath;
      }

      final tarIn = InputFileStream(tarPath);
      try {
        archive = TarDecoder().decodeStream(tarIn);
        return _writeMatchedArchiveFiles(archive, destinationDirPath, packId);
      } finally {
        tarIn.closeSync();
      }
    } finally {
      if (tempTarPath != null) {
        try {
          final f = File(tempTarPath);
          if (f.existsSync()) f.deleteSync();
        } catch (_) {}
      }
    }
  }

  static List<String> _writeMatchedArchiveFiles(
    Archive archive,
    String destinationDirPath,
    CaptionModelPackId packId,
  ) {
    final fileEntries = archive.files
        .where((e) => e.isFile && e.size > 0)
        .toList(growable: false);
    final entryNames = [for (final e in fileEntries) e.name];
    final mapping = selectTargetFilesAcrossPack(
      entryNames: entryNames,
      packId: packId,
    );
    final byName = <String, ArchiveFile>{
      for (final e in fileEntries) e.name: e,
    };
    final sep = Platform.pathSeparator;
    final extracted = <String>[];

    for (final pair in mapping.entries) {
      final entry = byName[pair.value];
      if (entry == null) continue;
      final outPath = '$destinationDirPath$sep${pair.key}';
      final outStream = OutputFileStream(outPath);
      try {
        entry.writeContent(outStream);
      } finally {
        outStream.closeSync();
      }
      extracted.add(pair.key);
    }
    return extracted;
  }

  static Future<void> extractNeededFilesFromTarBz2({
    required String archivePath,
    required String tempTarPath,
    required String destinationDirPath,
    required String artifactId,
  }) {
    return Isolate.run(() {
      _extractTarBz2Sync(
        archivePath: archivePath,
        tempTarPath: tempTarPath,
        destinationDirPath: destinationDirPath,
        artifactId: artifactId,
      );
    });
  }

  static void _extractTarBz2Sync({
    required String archivePath,
    required String tempTarPath,
    required String destinationDirPath,
    required String artifactId,
  }) {
    final bzInput = InputFileStream(archivePath);
    final tarOut = OutputFileStream(tempTarPath);
    try {
      BZip2Decoder().decodeStream(bzInput, tarOut);
    } finally {
      tarOut.closeSync();
      bzInput.closeSync();
    }

    final tarInput = InputFileStream(tempTarPath);
    try {
      final archive = TarDecoder().decodeStream(tarInput);
      final fileEntries = archive.files
          .where((entry) => entry.isFile && entry.size > 0)
          .toList(growable: false);
      final mapping = selectTargetFiles(
        artifactId: artifactId,
        entryNames: [for (final e in fileEntries) e.name],
      );
      final byName = <String, ArchiveFile>{
        for (final entry in fileEntries) entry.name: entry,
      };
      final sep = Platform.pathSeparator;
      for (final pair in mapping.entries) {
        final targetName = pair.key;
        final sourceEntry = byName[pair.value];
        if (sourceEntry == null) continue;
        final outPath = '$destinationDirPath$sep$targetName';
        final outStream = OutputFileStream(outPath);
        try {
          sourceEntry.writeContent(outStream);
        } finally {
          outStream.closeSync();
        }
      }
    } finally {
      tarInput.closeSync();
    }
  }

  /// Maps any unified or single-model archive listing to the standard files
  /// required by [packId].
  static Map<String, String> selectTargetFilesAcrossPack({
    required List<String> entryNames,
    CaptionModelPackId packId = CaptionModelPackId.zipformerZh,
  }) {
    final pack = CaptionModelPackSpec.packFor(packId);
    final selected = <String, String>{};
    for (final name in entryNames) {
      final lower = _baseName(name).toLowerCase();
      for (final standard in pack.requiredInstalledFiles) {
        if (lower == standard) {
          selected[standard] = name;
        }
      }
    }

    final artifactIds = packId == CaptionModelPackId.senseVoiceMulti
        ? const ['sense-voice-asr', 'pyannote-segmentation']
        : const [
            'zipformer-asr',
            'ct-transformer-punct',
            'pyannote-segmentation',
          ];

    for (final artifactId in artifactIds) {
      final matched = selectTargetFiles(
        artifactId: artifactId,
        entryNames: entryNames,
      );
      for (final pair in matched.entries) {
        if (selected.containsKey(pair.key)) continue;
        final lowerFull = pair.value.replaceAll('\\', '/').toLowerCase();
        if (pair.key == CaptionModelPackSpec.senseVoiceModelFile &&
            (lowerFull.contains('pyannote') ||
                lowerFull.contains('segmentation') ||
                lowerFull.contains('punct'))) {
          continue;
        }
        if (pair.key == CaptionModelPackSpec.punctuationFile &&
            (lowerFull.contains('pyannote') ||
                lowerFull.contains('sense-voice'))) {
          continue;
        }
        if (pair.key == CaptionModelPackSpec.speakerSegmentationFile &&
            (lowerFull.contains('punct') ||
                lowerFull.contains('ct-transformer') ||
                lowerFull.contains('sense-voice'))) {
          continue;
        }
        if (pair.key == CaptionModelPackSpec.speakerSegmentationFile &&
            !lowerFull.contains('pyannote') &&
            !lowerFull.contains('segmentation') &&
            selected.containsValue(pair.value)) {
          continue;
        }
        if (pair.key == CaptionModelPackSpec.punctuationFile &&
            !lowerFull.contains('punct') &&
            !lowerFull.contains('ct-transformer') &&
            selected.containsValue(pair.value)) {
          continue;
        }
        if (pair.key == CaptionModelPackSpec.senseVoiceModelFile &&
            !lowerFull.contains('sense-voice') &&
            !lowerFull.contains('sensevoice') &&
            selected.containsValue(pair.value)) {
          continue;
        }
        selected[pair.key] = pair.value;
      }
    }

    if (!selected.containsKey(CaptionModelPackSpec.speakerEmbeddingFile)) {
      for (final name in entryNames) {
        final lower = _baseName(name).toLowerCase();
        if ((lower.contains('campplus') ||
                lower.contains('3dspeaker') ||
                lower.contains('embedding')) &&
            lower.endsWith('.onnx')) {
          selected[CaptionModelPackSpec.speakerEmbeddingFile] = name;
          break;
        }
      }
    }

    return selected;
  }

  /// Maps an individual uploaded loose file to one of the pack's filenames.
  static String? mapLooseFileNameToTarget(
    String fileName, {
    CaptionModelPackId packId = CaptionModelPackId.zipformerZh,
  }) {
    final pack = CaptionModelPackSpec.packFor(packId);
    final lower = _baseName(fileName).toLowerCase();
    for (final standard in pack.requiredInstalledFiles) {
      if (lower == standard) return standard;
    }
    if (lower == 'tokens.txt') return CaptionModelPackSpec.tokensFile;
    if ((lower.contains('pyannote') || lower.contains('segmentation')) &&
        lower.endsWith('.onnx')) {
      return CaptionModelPackSpec.speakerSegmentationFile;
    }
    if ((lower.contains('campplus') ||
            lower.contains('3dspeaker') ||
            lower.contains('embedding')) &&
        lower.endsWith('.onnx')) {
      return CaptionModelPackSpec.speakerEmbeddingFile;
    }

    if (packId == CaptionModelPackId.senseVoiceMulti) {
      if ((lower.contains('sense-voice') ||
              lower.contains('sensevoice') ||
              lower == 'model.int8.onnx' ||
              lower == 'model.onnx') &&
          lower.endsWith('.onnx')) {
        return CaptionModelPackSpec.senseVoiceModelFile;
      }
      return null;
    }

    if (lower.contains('encoder') && lower.endsWith('.onnx')) {
      return CaptionModelPackSpec.encoderFile;
    }
    if (lower.contains('decoder') && lower.endsWith('.onnx')) {
      return CaptionModelPackSpec.decoderFile;
    }
    if (lower.contains('joiner') && lower.endsWith('.onnx')) {
      return CaptionModelPackSpec.joinerFile;
    }
    if ((lower.contains('punct') || lower.contains('ct-transformer')) &&
        lower.endsWith('.onnx')) {
      return CaptionModelPackSpec.punctuationFile;
    }
    return null;
  }

  /// Maps target installed filenames to matching archive entry names for one artifact.
  static Map<String, String> selectTargetFiles({
    required String artifactId,
    required List<String> entryNames,
  }) {
    String? pickFirst(
      bool Function(String lowerBase, String lowerFull) predicate,
    ) {
      for (final name in entryNames) {
        final lowerBase = _baseName(name).toLowerCase();
        final lowerFull = name.replaceAll('\\', '/').toLowerCase();
        if (predicate(lowerBase, lowerFull)) return name;
      }
      return null;
    }

    final selected = <String, String>{};
    if (artifactId == 'sense-voice-asr') {
      final model = pickFirst(
            (b, f) =>
                (b.contains('sense-voice') ||
                    b.contains('sensevoice') ||
                    f.contains('sense-voice')) &&
                b.endsWith('.int8.onnx'),
          ) ??
          pickFirst((b, _) => b == 'model.int8.onnx') ??
          pickFirst((b, _) => b.endsWith('.int8.onnx')) ??
          pickFirst((b, _) => b.endsWith('.onnx'));
      final tokens = pickFirst((b, _) => b == 'tokens.txt');
      if (model != null) {
        selected[CaptionModelPackSpec.senseVoiceModelFile] = model;
      }
      if (tokens != null) {
        selected[CaptionModelPackSpec.tokensFile] = tokens;
      }
    } else if (artifactId == 'zipformer-asr') {
      final encoder = pickFirst(
            (b, _) => b.contains('encoder') && b.endsWith('.int8.onnx'),
          ) ??
          pickFirst((b, _) => b.contains('encoder') && b.endsWith('.onnx'));
      final decoder = pickFirst(
            (b, _) =>
                b.contains('decoder') &&
                b.endsWith('.onnx') &&
                !b.endsWith('.int8.onnx'),
          ) ??
          pickFirst((b, _) => b.contains('decoder') && b.endsWith('.onnx'));
      final joiner = pickFirst(
            (b, _) => b.contains('joiner') && b.endsWith('.int8.onnx'),
          ) ??
          pickFirst((b, _) => b.contains('joiner') && b.endsWith('.onnx'));
      final tokens = pickFirst((b, _) => b == 'tokens.txt');
      if (encoder != null) selected[CaptionModelPackSpec.encoderFile] = encoder;
      if (decoder != null) selected[CaptionModelPackSpec.decoderFile] = decoder;
      if (joiner != null) selected[CaptionModelPackSpec.joinerFile] = joiner;
      if (tokens != null) selected[CaptionModelPackSpec.tokensFile] = tokens;
    } else if (artifactId == 'ct-transformer-punct') {
      final punct = pickFirst(
            (b, f) =>
                (b.contains('punct') || f.contains('punct')) &&
                b.endsWith('.int8.onnx'),
          ) ??
          pickFirst((b, _) => b == 'model.int8.onnx') ??
          pickFirst((b, _) => b.endsWith('.int8.onnx')) ??
          pickFirst((b, _) => b.endsWith('.onnx'));
      if (punct != null) {
        selected[CaptionModelPackSpec.punctuationFile] = punct;
      }
    } else if (artifactId == 'pyannote-segmentation') {
      final seg = pickFirst(
            (b, f) =>
                (b.contains('segmentation') || f.contains('pyannote')) &&
                b.endsWith('.int8.onnx'),
          ) ??
          pickFirst((b, _) => b == 'model.int8.onnx') ??
          pickFirst((b, _) => b.endsWith('.int8.onnx')) ??
          pickFirst((b, _) => b.endsWith('.onnx'));
      if (seg != null) {
        selected[CaptionModelPackSpec.speakerSegmentationFile] = seg;
      }
    }
    return selected;
  }

  static String _baseName(String raw) {
    final normalized = raw.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }

  static void _checkCancelled(CancelToken? token, String url) {
    if (token?.isCancelled == true) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(path: url),
        reason: 'Model download cancelled',
      );
    }
  }

  static Future<void> _deleteIfExists(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
