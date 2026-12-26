import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ting_reader_flutter/l10n/app_localizations.dart';
import 'package:ting_reader_flutter/src/core/api/api_client.dart';
import 'package:ting_reader_flutter/src/core/models/models.dart';
import 'package:ting_reader_flutter/src/core/state/app_state.dart';
import 'package:ting_reader_flutter/src/core/state/download_state.dart';
import 'package:ting_reader_flutter/src/core/state/navigation_state.dart';
import 'package:ting_reader_flutter/src/core/state/player_state.dart';
import 'package:ting_reader_flutter/src/features/mine/backup_page.dart';
import 'package:ting_reader_flutter/src/shared/app_scope.dart';

class _FakeBackupFilePicker extends FilePicker {
  PlatformFile? nextPickedFile;
  String? nextSavePath = '/tmp/ting-reader-export.sqlite';
  Uint8List? lastSavedBytes;
  String? lastSavedFileName;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    return nextPickedFile == null ? null : FilePickerResult([nextPickedFile!]);
  }

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    lastSavedFileName = fileName;
    lastSavedBytes = bytes;
    return nextSavePath;
  }
}

class _FakeBackupApi extends ApiClient {
  _FakeBackupApi({required this.backupPayload});

  final Uint8List backupPayload;
  bool pending = false;
  bool return404 = false;
  String? uploadedFieldName;
  String? uploadedFileName;
  int exportCalls = 0;
  int restoreCalls = 0;
  int cancelCalls = 0;

  @override
  Future<Response<dynamic>> get(
    String path, {
    Map<String, dynamic>? params,
    CancelToken? cancelToken,
  }) async {
    if (path == '/api/v1/system/restore') {
      if (return404) {
        throw DioException.badResponse(
          statusCode: 404,
          requestOptions: RequestOptions(path: path),
          response: Response<dynamic>(
            requestOptions: RequestOptions(path: path),
            statusCode: 404,
          ),
        );
      }
      return Response<dynamic>(
        requestOptions: RequestOptions(path: path),
        statusCode: 200,
        data: {'pending': pending},
      );
    }
    throw UnimplementedError('Unexpected GET $path');
  }

  @override
  Future<Response<dynamic>> downloadBytes(
    String path, {
    Duration? receiveTimeout,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    exportCalls++;
    onReceiveProgress?.call(backupPayload.length, backupPayload.length);
    return Response<dynamic>(
      requestOptions: RequestOptions(path: path),
      statusCode: 200,
      data: backupPayload,
    );
  }

  @override
  Future<Response<dynamic>> uploadFormData(
    String path, {
    required FormData data,
    CancelToken? cancelToken,
    Duration? sendTimeout,
    Duration? receiveTimeout,
    ProgressCallback? onSendProgress,
  }) async {
    restoreCalls++;
    if (data.files.isNotEmpty) {
      uploadedFieldName = data.files.first.key;
      uploadedFileName = data.files.first.value.filename;
    }
    onSendProgress?.call(100, 100);
    pending = true;
    return Response<dynamic>(
      requestOptions: RequestOptions(path: path),
      statusCode: 202,
    );
  }

  @override
  Future<Response<dynamic>> delete(
    String path, {
    Object? data,
    Map<String, dynamic>? params,
    CancelToken? cancelToken,
  }) async {
    cancelCalls++;
    pending = false;
    return Response<dynamic>(
      requestOptions: RequestOptions(path: path),
      statusCode: 204,
    );
  }
}

class _BackupTestAppState extends AppState {
  _BackupTestAppState(this._fakeApi);

  final _FakeBackupApi _fakeApi;

  @override
  ApiClient get api => _fakeApi;
}

void main() {
  test('ShellNavigation routes backup under mine and hides mini player', () {
    final nav = ShellNavigation.fromQuery({'page': 'backup'});
    expect(nav.destination, AppDestination.backup);
    expect(nav.backDestination, AppDestination.mine);
    expect(isMineDestination(AppDestination.backup), isTrue);
    expect(hidesMiniPlayer(AppDestination.backup), isTrue);
  });

  test('ApiClient downloadBytes and uploadFormData work over HTTP', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);

    final backupPayload =
        Uint8List.fromList(utf8.encode('SQLite format 3\x00'));
    var lastExportAuthHeader = '';
    var receivedRestoreMultipart = false;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.method == 'GET' &&
          request.uri.path == '/api/v1/system/backup') {
        lastExportAuthHeader =
            request.headers.value(HttpHeaders.authorizationHeader) ?? '';
        request.response.headers.contentType =
            ContentType('application', 'vnd.sqlite3');
        request.response.add(backupPayload);
      } else if (request.method == 'POST' &&
          request.uri.path == '/api/v1/system/restore') {
        final bodyBytes = await request.fold<List<int>>(
          <int>[],
          (prev, chunk) => prev..addAll(chunk),
        );
        final bodyText = utf8.decode(bodyBytes, allowMalformed: true);
        receivedRestoreMultipart = bodyText.contains('name="backup"') &&
            bodyText.contains('SQLite format 3');
        request.response.statusCode = HttpStatus.accepted;
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });

    final api = ApiClient()
      ..configure(
        baseUrl: 'http://127.0.0.1:${server.port}',
        token: 'admin-jwt',
      );
    addTearDown(api.close);

    final downloadRes = await api.downloadBytes('/api/v1/system/backup');
    expect(lastExportAuthHeader, 'Bearer admin-jwt');
    expect(downloadRes.data, backupPayload);

    final uploadRes = await api.uploadFormData(
      '/api/v1/system/restore',
      data: FormData.fromMap({
        'backup': MultipartFile.fromBytes(
          backupPayload,
          filename: 'backup.sqlite',
        ),
      }),
    );
    expect(uploadRes.statusCode, 202);
    expect(receivedRestoreMultipart, isTrue);
  });

  testWidgets('LibraryBackupPage supports export, restore, and cancel flows',
      (tester) async {
    final backupPayload =
        Uint8List.fromList(utf8.encode('SQLite format 3\x00'));
    final fakeApi = _FakeBackupApi(backupPayload: backupPayload);
    final picker = _FakeBackupFilePicker()
      ..nextPickedFile = PlatformFile(
        name: 'backup.sqlite',
        bytes: backupPayload,
        size: backupPayload.length,
      );
    FilePicker.platform = picker;

    final appState = _BackupTestAppState(fakeApi)
      ..token = 'admin-jwt'
      ..user = const User(id: '1', username: 'admin', role: 'admin');
    final downloadState = DownloadState(appState);
    final playerState = PlayerState(appState, downloadState);
    addTearDown(() {
      playerState.dispose();
      downloadState.dispose();
      appState.dispose();
    });

    await tester.pumpWidget(
      AppScope(
        appState: appState,
        downloadState: downloadState,
        playerState: playerState,
        child: MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Scaffold(
            body: LibraryBackupPage(onBack: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Export backup
    await tester.tap(find.widgetWithText(ElevatedButton, '下载备份'));
    await tester.pumpAndSettle();
    expect(fakeApi.exportCalls, 1);
    expect(picker.lastSavedBytes, backupPayload);
    expect(picker.lastSavedFileName, startsWith('ting-reader-'));
    expect(picker.lastSavedFileName, endsWith('.sqlite'));
    expect(find.text('备份文件已保存。'), findsOneWidget);

    // 2. Restore backup (opens confirm dialog, then uploads multipart field "backup")
    await tester.tap(find.widgetWithText(ElevatedButton, '从文件恢复'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(ElevatedButton, '从文件恢复'),
      ),
    );
    await tester.pumpAndSettle();
    expect(fakeApi.restoreCalls, 1);
    expect(fakeApi.uploadedFieldName, 'backup');
    expect(fakeApi.uploadedFileName, 'backup.sqlite');
    expect(find.text('存在待执行的恢复任务'), findsOneWidget);
    expect(find.text('取消待恢复任务'), findsOneWidget);

    // 3. Cancel pending restore
    await tester.tap(find.text('取消待恢复任务'));
    await tester.pumpAndSettle();
    expect(fakeApi.cancelCalls, 1);
    expect(find.text('存在待执行的恢复任务'), findsNothing);
    expect(find.text('已取消待恢复任务。'), findsOneWidget);
  });
}
