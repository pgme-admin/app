import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/services/download_service.dart';
import 'package:pgme/core/services/reader_files_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'download_test_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const item = ReaderItem(
      id: 'book1', title: 'Course book', format: 'pdf', isEbook: true);
  final pdf = Uint8List.fromList('%PDF-1.7\nfirst edition\n%%EOF'.codeUnits);
  final epub = Uint8List.fromList([0x50, 0x4b, 0x03, 0x04, 1, 2, 3, 4]);
  late Directory dir;
  late ReaderFilesService service;
  late Map<String, dynamic> file;
  late String userId;
  DioException? failure;

  DioException serverError(int status) {
    final request = RequestOptions(path: '/books/book1/view-url');
    return DioException.badResponse(
      statusCode: status,
      requestOptions: request,
      response: Response(requestOptions: request, statusCode: status),
    );
  }

  void offline() {
    failure = DioException.connectionError(
      requestOptions: RequestOptions(path: '/books/book1/view-url'),
      reason: 'Offline',
    );
  }

  setUp(() {
    userId = 'u1';
    dir = Directory.systemTemp.createTempSync('pgme_reader_versions');
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => dir.path);
    file = {
      'url': 'https://files.example/book-one.pdf?signature=first',
      'file_revision': 'a' * 64,
      'file_format': 'pdf',
      'title': item.title,
    };
    failure = null;
    service = ReaderFilesService(
      currentUser: () async => userId,
      fetchFile: (_) async {
        if (failure case final error?) throw error;
        return file;
      },
    );
    DownloadService().downloadDio.httpClientAdapter = FileServer(pdf);
  });

  tearDown(() {
    service.dispose();
    dir.deleteSync(recursive: true);
  });

  test('signing the same file again keeps its download and cache identity',
      () async {
    expect(await service.save(item), isTrue);
    final first = await service.open(item);
    file['url'] = 'https://files.example/book-one.pdf?signature=another';
    final next = await service.open(item);
    expect(next.cacheKey, first.cacheKey);
    expect(next.localPath, first.localPath);
    expect(next.updateAvailable, isFalse);
    expect(await service.save(item), isFalse);
  });

  test(
      'fresh online read uses the new format and keeps the old offline copy until replaced',
      () async {
    await service.save(item);
    final first = await service.open(item);
    file = {
      'url': 'https://files.example/book-two.epub?signature=new',
      'file_format': 'epub',
      'file_revision': 'b' * 64,
      'reader_edition': 'b' * 64,
    };
    final latest = await service.open(item);
    expect(latest.item.format, 'epub');
    expect(latest.cacheKey, isNot(first.cacheKey));
    expect(latest.localPath, isNull);
    expect(latest.updateAvailable, isTrue);
    expect(latest.edition, 'b' * 64);

    // An invalid replacement never takes away the readable offline copy.
    await expectLater(service.save(item), throwsFormatException);
    offline();
    final previous = await service.open(item);
    expect(previous.item.format, 'pdf');
    expect(await File(previous.localPath!).readAsBytes(), pdf);
    expect((await service.downloads()).single.item.title, 'Course book');

    failure = null;
    DownloadService().downloadDio.httpClientAdapter = FileServer(epub);
    expect(await service.save(item), isTrue);
    offline();
    final updated = await service.open(item);
    expect(updated.item.format, 'epub');
    expect(await File(updated.localPath!).readAsBytes(), epub);
    expect(File(first.localPath!).existsSync(), isFalse);
  });

  test(
      'an online denial blocks offline fallback and downloads never cross accounts',
      () async {
    await service.save(item);
    failure = serverError(403);
    await expectLater(service.open(item), throwsA(isA<DioException>()));
    offline();
    await expectLater(service.open(item), throwsA(isA<DioException>()));

    userId = 'u2';
    expect(await service.downloads(), isEmpty);
    await expectLater(service.open(item), throwsA(isA<DioException>()));
    userId = 'u1';
    failure = null;
    expect((await service.open(item)).localPath, isNotNull);
  });
}
