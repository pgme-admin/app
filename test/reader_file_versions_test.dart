import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/services/download_service.dart';
import 'package:pgme/core/services/ebook_access_service.dart';
import 'package:pgme/core/services/reader_files_service.dart';
import 'package:pgme/core/utils/epub_file.dart';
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
  late Map<String, Map<String, dynamic>> files;
  late String userId;
  late List<String> notesSent;
  late List<String> asked;
  LiveFileFacts? stored;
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
    files = {};
    notesSent = [];
    asked = [];
    stored = null;
    service = ReaderFilesService(
      liveFile: (url) async {
        asked.add(url);
        return stored;
      },
      currentUser: () async => userId,
      fetchFile: (item) async {
        if (failure case final error?) throw error;
        return files[item.key] ?? file;
      },
      syncNotes: (user, id) async => notesSent.add('$user|$id'),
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
  // ── Copies saved by app 2.0.8 and earlier (no revision) ─────────────

  Directory downloadsDir() =>
      Directory('${dir.path}/pgme_downloads')..createSync(recursive: true);

  String iso(DateTime time) => time.toUtc().toIso8601String();

  test('legacy rule: anything that shows it is older decides', () {
    final saved = DateTime(2026, 11, 20);
    expect(legacyCopyIsCurrent(downloadedAt: saved), isTrue);
    expect(
        legacyCopyIsCurrent(
            downloadedAt: saved, fileUpdatedAt: DateTime(2026, 11, 19)),
        isTrue);
    expect(
        legacyCopyIsCurrent(
            downloadedAt: saved, fileUpdatedAt: DateTime(2026, 11, 21)),
        isFalse);
    const mb = 1048576;
    // A different size is a different file, whatever the dates say.
    expect(
        legacyCopyIsCurrent(
            downloadedAt: saved,
            fileUpdatedAt: DateTime(2026, 11, 19),
            localBytes: mb,
            serverMb: 9),
        isFalse);
    // No replacement date (files replaced before 7 Dec 2026).
    expect(
        legacyCopyIsCurrent(
            downloadedAt: saved, localBytes: 5 * mb, serverMb: 6.22),
        isFalse);
    // The server's size is rounded to 0.01 MB: 6518020 bytes is 6.22 MB.
    expect(
        legacyCopyIsCurrent(
            downloadedAt: saved, localBytes: 6518020, serverMb: 6.22),
        isTrue);
    expect(
        legacyCopyIsCurrent(
            localBytes: (4.31 * mb).round(), serverMb: 4.32),
        isTrue);
    expect(
        legacyCopyIsCurrent(
            localBytes: (4.31 * mb).round(), serverMb: 4.40),
        isFalse);
    // The stored file's own size is exact.
    expect(
        legacyCopyIsCurrent(
            downloadedAt: saved,
            localBytes: 6518020,
            serverMb: 6.22,
            serverBytes: 6518021),
        isFalse);
    expect(
        legacyCopyIsCurrent(localBytes: 6518020, serverBytes: 6518020), isTrue);
    expect(legacyCopyIsCurrent(serverMb: 4.40), isTrue);
    expect(legacyCopyIsCurrent(), isTrue);
  });

  test(
      'a 2.0.8 PDF download opens offline, is listed, and is recorded as the '
      'live edition where it is when the server shows it is current',
      () async {
    final legacy = File('${downloadsDir().path}/ebook_book1.pdf')
      ..writeAsBytesSync(pdf);
    offline();
    final opened = await service.open(item);
    expect(opened.localPath, legacy.path);
    expect((await service.downloads()).single.fileName, 'ebook_book1.pdf');

    failure = null;
    file['file_updated_at'] =
        iso(legacy.lastModifiedSync().subtract(const Duration(days: 1)));
    final online = await service.open(item);
    expect(online.localPath, legacy.path);
    expect(online.updateAvailable, isFalse);
    expect(online.download!.item.revision, 'a' * 64);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('reader_download_u1_ebook_book1'),
        contains('"fileName":"ebook_book1.pdf"'));
    expect(legacy.existsSync(), isTrue);

    // Later checks compare revisions.
    offline();
    expect((await service.open(item)).localPath, legacy.path);
    failure = null;
    file['file_revision'] = 'b' * 64;
    expect((await service.open(item)).updateAvailable, isTrue);
  });

  test(
      'a 2.0.8 copy replaced after it was downloaded is updated once, on '
      'opening, and kept until the new edition is verified', () async {
    final legacy = File('${downloadsDir().path}/ebook_book1.pdf')
      ..writeAsBytesSync(pdf)
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 10)));
    file['file_updated_at'] =
        iso(DateTime.now().subtract(const Duration(days: 2)));
    final latest = await service.open(item);
    expect(latest.updateAvailable, isTrue);
    expect(latest.localPath, isNull);

    DownloadService().downloadDio.httpClientAdapter =
        FileServer(Uint8List.fromList('<html>sign in</html>'.codeUnits))
          ..contentType = 'application/octet-stream';
    await expectLater(service.saveOpened(latest), throwsFormatException);
    expect(legacy.existsSync(), isTrue);
    offline();
    expect((await service.open(item)).localPath, legacy.path);

    final second =
        Uint8List.fromList('%PDF-1.7\nsecond edition\n%%EOF'.codeUnits);
    DownloadService().downloadDio.httpClientAdapter = FileServer(second);
    final updated = await service.saveOpened(latest);
    expect(File(updated.localPath!).readAsBytesSync(), second);
    expect(updated.updateAvailable, isFalse);
    expect(legacy.existsSync(), isFalse);
    expect(notesSent, ['u1|book1']);
    expect((await service.open(item)).localPath, updated.localPath);
  });

  // ── Files replaced before 7 Dec 2026: the server has no date for them ─

  const chapter = ReaderItem(
      id: 'd3', title: 'Healthcare Management', format: 'epub');
  final newChapter =
      Uint8List.fromList([0x50, 0x4b, 0x03, 0x04, 9, 9, 9, 9, 9, 9]);

  /// The copy 2.0.8 saved of [chapter], and the server's answer for it.
  File savedChapter({double? serverMb}) {
    file = {
      'url': 'https://files.example/chapter-new.epub?signature=x',
      'title': 'Healthcare Management',
      'file_format': 'epub',
      'file_revision': 'c' * 64,
      'reader_edition': 'c' * 64,
      'file_updated_at': null,
      'file_size_mb': serverMb,
    };
    final name = epubDownloadFileName('u1', 'd3', isDocument: true);
    return File('${downloadsDir().path}/$name')
      ..writeAsBytesSync(epub)
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 20)));
  }

  test('a saved chapter of another size than the live one is updated on opening',
      () async {
    final legacy = savedChapter(serverMb: 6.22);
    final opened = await service.open(chapter);
    expect(opened.updateAvailable, isTrue);
    expect(opened.localPath, isNull);
    expect(asked, isEmpty);

    DownloadService().downloadDio.httpClientAdapter = FileServer(newChapter);
    final updated = await service.saveOpened(opened);
    expect(File(updated.localPath!).readAsBytesSync(), newChapter);
    expect(legacy.existsSync(), isFalse);
    expect((await service.open(chapter)).updateAvailable, isFalse);
  });

  test(
      'a saved chapter whose rounded size matches is told apart by the stored '
      'file: its exact size, or the day it was stored', () async {
    final legacy = savedChapter(serverMb: 0);
    stored = (bytes: newChapter.length, storedAt: null);
    expect((await service.open(chapter)).updateAvailable, isTrue);
    expect(asked, ['https://files.example/chapter-new.epub?signature=x']);

    stored = (
      bytes: epub.length,
      storedAt: DateTime.now().subtract(const Duration(days: 2))
    );
    expect((await service.open(chapter)).updateAvailable, isTrue);

    // The same file, stored before it was downloaded: kept, and not asked
    // about again.
    stored = (
      bytes: epub.length,
      storedAt: DateTime.now().subtract(const Duration(days: 30))
    );
    final current = await service.open(chapter);
    expect(current.localPath, legacy.path);
    expect(current.updateAvailable, isFalse);
    asked.clear();
    expect((await service.open(chapter)).localPath, legacy.path);
    expect(asked, isEmpty);
  });

  test('when the stored file cannot be asked the copy opens, and is asked again',
      () async {
    final legacy = savedChapter();
    final opened = await service.open(chapter);
    expect(opened.localPath, legacy.path);
    expect(opened.updateAvailable, isFalse);
    expect(opened.download!.matches(opened.item), isTrue);

    stored = (bytes: newChapter.length, storedAt: null);
    expect((await service.open(chapter)).updateAvailable, isTrue);
    expect(asked, hasLength(2));
  });

  test('a copy the first 2.0.9 build wrongly took for the latest is updated',
      () async {
    final legacy = savedChapter();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'reader_download_u1_doc_d3',
        '{"id":"d3","title":"Healthcare Management","format":"epub",'
            '"ebook":false,"revision":"${'c' * 64}","edition":"${'c' * 64}",'
            '"fileName":"${legacy.uri.pathSegments.last}"}');
    stored = (bytes: newChapter.length, storedAt: null);
    final opened = await service.open(chapter);
    expect(opened.updateAvailable, isTrue);

    DownloadService().downloadDio.httpClientAdapter = FileServer(newChapter);
    final updated = await service.saveOpened(opened);
    expect(File(updated.localPath!).readAsBytesSync(), newChapter);
    expect(legacy.existsSync(), isFalse);

    // Offline it stays the new one.
    offline();
    expect(File((await service.open(chapter)).localPath!).readAsBytesSync(),
        newChapter);
  });

  test('a copy saved by 2.0.9 itself is never asked about', () async {
    expect(await service.save(item), isTrue);
    final prefs = await SharedPreferences.getInstance();
    // As build 53 wrote it, without the mark.
    final record = prefs.getString('reader_download_u1_ebook_book1')!;
    await prefs.setString('reader_download_u1_ebook_book1',
        record.replaceFirst(',"checked":true', ''));
    expect((await service.open(item)).localPath, isNotNull);
    await service.updateOutdated([
      ReaderItem(
          id: 'book1',
          title: 'Course book',
          format: 'pdf',
          isEbook: true,
          revision: 'a' * 64),
    ]);
    expect(asked, isEmpty);
  });

  test('the list updates a wrongly kept chapter in the background', () async {
    final legacy = savedChapter();
    stored = (bytes: newChapter.length, storedAt: null);
    DownloadService().downloadDio.httpClientAdapter = FileServer(newChapter);
    await service.updateOutdated([
      ReaderItem(
          id: 'd3',
          title: 'Healthcare Management',
          format: 'epub',
          revision: 'c' * 64),
    ]);
    expect(legacy.existsSync(), isFalse);
    offline();
    expect(File((await service.open(chapter)).localPath!).readAsBytesSync(),
        newChapter);
  });

  test('deleting a chapter also deletes the PDF 2.0.8 saved before its EPUB',
      () async {
    final legacy = savedChapter();
    final old = File('${downloadsDir().path}/doc_d3.pdf')
      ..writeAsBytesSync(pdf);
    await service.remove(chapter);
    expect(legacy.existsSync(), isFalse);
    expect(old.existsSync(), isFalse);
    expect(await service.downloads(), isEmpty);
  });

  test('the stored file is asked for one byte, and for nothing it cannot say',
      () async {
    final downloads = DownloadService();
    downloads.downloadDio.httpClientAdapter = _StoredFile({
      'content-range': ['bytes 0-0/6518020'],
      'content-length': ['1'],
      'last-modified': ['Wed, 09 Dec 2026 12:30:00 GMT'],
    }, status: 206);
    final facts = await downloads.liveFileFacts('https://files.example/x.epub');
    expect(facts?.bytes, 6518020);
    expect(facts?.storedAt, DateTime.utc(2026, 12, 9, 12, 30));
    final sent = downloads.downloadDio.httpClientAdapter as _StoredFile;
    expect(sent.range, 'bytes=0-0');

    // A server without Range says its size in full.
    downloads.downloadDio.httpClientAdapter = _StoredFile({
      'content-length': ['4096'],
    });
    expect(
        (await downloads.liveFileFacts('https://files.example/x.pdf'))?.bytes,
        4096);

    // A link that expired, a size nobody knows, a date that is not one.
    downloads.downloadDio.httpClientAdapter = _StoredFile({}, status: 403);
    expect(await downloads.liveFileFacts('https://files.example/x'), isNull);
    downloads.downloadDio.httpClientAdapter = _StoredFile({
      'content-range': ['bytes 0-0/*'],
      'last-modified': ['yesterday'],
    }, status: 206);
    expect(await downloads.liveFileFacts('https://files.example/x'), isNull);
  });

  test('a refusal still blocks a 2.0.8 PDF offline', () async {
    File('${downloadsDir().path}/ebook_book1.pdf').writeAsBytesSync(pdf);
    failure = serverError(403);
    await expectLater(service.open(item), throwsA(isA<DioException>()));
    offline();
    await expectLater(service.open(item), throwsA(isA<DioException>()));
  });

  test('item data from a list judges 2.0.8 copies without opening them',
      () async {
    final legacy = File('${downloadsDir().path}/doc_d1.pdf')
      ..writeAsBytesSync(pdf)
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 3)));
    ReaderItem listed(DateTime? updatedAt) => ReaderItem(
        id: 'd1',
        title: 'Anatomy notes',
        format: 'pdf',
        revision: 'd' * 64,
        updatedAt: updatedAt);
    final outdated = listed(DateTime.now().subtract(const Duration(days: 1)));
    final stale = (await service.downloads(known: [outdated])).single;
    expect(stale.matches(outdated), isFalse);
    expect(legacy.existsSync(), isTrue);

    final current = listed(DateTime.now().subtract(const Duration(days: 5)));
    final adopted = (await service.downloads(known: [current])).single;
    expect(adopted.matches(current), isTrue);
    expect(adopted.fileName, 'doc_d1.pdf');
    expect(adopted.item.title, 'Anatomy notes');
  });

  // ── Automatic and background updates ────────────────────────────────

  test(
      'item lists update outdated copies in the background, one at a time, '
      'and leave current ones alone', () async {
    expect(await service.save(item), isTrue);
    final note = File('${downloadsDir().path}/doc_d1.pdf')
      ..writeAsBytesSync(pdf);
    const noteItem =
        ReaderItem(id: 'd1', title: 'Anatomy notes', format: 'pdf');
    files[noteItem.key] = {
      'url': 'https://files.example/notes.pdf?signature=x',
      'file_format': 'pdf',
      'file_revision': 'e' * 64,
    };
    stored = (bytes: pdf.length, storedAt: null);
    file = {
      'url': 'https://files.example/book-two.pdf?signature=new',
      'file_format': 'pdf',
      'file_revision': 'b' * 64,
    };
    final second =
        Uint8List.fromList('%PDF-1.7\nsecond edition\n%%EOF'.codeUnits);
    final server = FileServer(second);
    DownloadService().downloadDio.httpClientAdapter = server;

    await service.updateOutdated([
      const ReaderItem(
          id: 'book1',
          title: 'Course book',
          format: 'pdf',
          isEbook: true,
          revision: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'),
      const ReaderItem(
          id: 'd1',
          title: 'Anatomy notes',
          format: 'pdf',
          revision: 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee'),
    ]);
    expect(server.requests, hasLength(1));
    offline();
    expect(File((await service.open(item)).localPath!).readAsBytesSync(),
        second);
    expect((await service.open(noteItem)).localPath, note.path);
    expect(note.existsSync(), isTrue);
  });

  test('a background update stops quietly when the server cannot be reached',
      () async {
    expect(await service.save(item), isTrue);
    offline();
    await service.updateOutdated([
      ReaderItem(
          id: 'book1',
          title: 'Course book',
          format: 'pdf',
          isEbook: true,
          revision: 'b' * 64),
    ]);
    expect(File((await service.open(item)).localPath!).readAsBytesSync(), pdf);

    // Not given up: back online, the next list load updates it.
    failure = null;
    file = {
      'url': 'https://files.example/book-two.pdf?signature=new',
      'file_format': 'pdf',
      'file_revision': 'b' * 64,
    };
    final second =
        Uint8List.fromList('%PDF-1.7\nsecond edition\n%%EOF'.codeUnits);
    DownloadService().downloadDio.httpClientAdapter = FileServer(second);
    await service.updateOutdated([
      ReaderItem(
          id: 'book1',
          title: 'Course book',
          format: 'pdf',
          isEbook: true,
          revision: 'b' * 64),
    ]);
    offline();
    expect(File((await service.open(item)).localPath!).readAsBytesSync(),
        second);
  });

  test(
      'a second update of the same item says it is already updating; delete '
      'waits; unfinished parts are cleaned except the one being written',
      () async {
    final held = _HeldServer(FileServer(pdf));
    DownloadService().downloadDio.httpClientAdapter = held;
    final first = service.save(item);
    await held.started.future;
    expect(service.isUpdating(item), isTrue);
    await expectLater(
        service.save(item),
        throwsA(isA<ReaderFileBusy>()
            .having((e) => e.message, 'message', 'Already updating')));
    await expectLater(service.remove(item), throwsA(isA<ReaderFileBusy>()));

    final downloads = downloadsDir().path;
    final active = File('$downloads/reader_u1_ebook_book1_${'a' * 64}.pdf.part')
      ..writeAsBytesSync([1]);
    final stale = [
      File('$downloads/reader_u1_doc_d9_${'f' * 64}.epub.part'),
      File('$downloads/reader_u1_doc_d9_${'f' * 64}.epub.part.json'),
      File('$downloads/doc_d2.pdf.part'),
      File('$downloads/u1_ebook_b2.epub.part'),
    ];
    for (final part in stale) {
      part.writeAsBytesSync([1]);
    }
    final video = File('$downloads/video_v1.mp4.part')..writeAsBytesSync([1]);
    await service.removeStalePartials();
    expect(active.existsSync(), isTrue);
    expect(video.existsSync(), isTrue);
    for (final part in stale) {
      expect(part.existsSync(), isFalse, reason: part.path);
    }

    held.release.complete();
    expect(await first, isTrue);
    expect(service.isUpdating(item), isFalse);
    await service.whenIdle(item);
    await service.remove(item);
    expect(await service.downloads(), isEmpty);
  });

  test('save errors are told plainly', () {
    expect(readerSaveErrorMessage(const ReaderFileBusy()), 'Already updating');
    expect(readerSaveErrorMessage(StateError('Sign in to open this resource.')),
        'Sign in to open this resource.');
    expect(
        readerSaveErrorMessage(DioException.connectionError(
            requestOptions: RequestOptions(path: '/x'), reason: 'offline')),
        contains('connection'));
    expect(readerSaveErrorMessage(const FormatException('bad')),
        contains('could not be read'));
    expect(readerSaveErrorMessage(const NoConnectionException()),
        contains('connection'));
  });
}

/// Answers every request with [headers] (an object in storage).
class _StoredFile implements HttpClientAdapter {
  _StoredFile(this.headers, {this.status = 200});
  final Map<String, List<String>> headers;
  final int status;
  String? range;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    range = options.headers['Range'] as String?;
    return ResponseBody.fromBytes([0], status, headers: headers);
  }

  @override
  void close({bool force = false}) {}
}

/// Holds the file download until [release] completes.
class _HeldServer implements HttpClientAdapter {
  _HeldServer(this.inner);
  final HttpClientAdapter inner;
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (!started.isCompleted) started.complete();
    await release.future;
    return inner.fetch(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}
