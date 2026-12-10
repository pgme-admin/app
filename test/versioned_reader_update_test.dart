import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/download_service.dart';
import 'package:pgme/core/services/epub_annotation_store.dart';
import 'package:pgme/core/services/reader_files_service.dart';
import 'package:pgme/features/notes/widgets/versioned_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'download_test_server.dart';

// Opening a book or note whose saved copy was replaced in the admin panel:
// the latest edition becomes the offline copy as it opens (one download),
// a failed update says so, and "Earlier edition notes" appears only when
// there are some. A .docx keeps the readers themselves out of the test.

/// The view-url, highlights and bookmarks endpoints.
class _Api implements HttpClientAdapter {
  String revision = 'b' * 64;
  String? edition;
  List<Map<String, dynamic>> highlights = [];

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = options.path;
    Object data;
    if (path.endsWith('/view-url')) {
      data = {
        'url': 'https://files.example/notes-$revision.docx?signature=x',
        'title': 'Anatomy notes',
        'file_format': 'docx',
        'file_revision': revision,
        'reader_edition': edition,
        'file_updated_at': null,
        'file_size_mb': null,
      };
    } else if (path.contains('document-highlights')) {
      data = {'highlights': highlights};
    } else if (path.contains('document-bookmarks')) {
      data = {'bookmarks': <Object>[]};
    } else {
      data = {};
    }
    return ResponseBody.fromString(
        jsonEncode({'success': true, 'data': data}), 200, headers: {
      Headers.contentTypeHeader: ['application/json']
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const item = ReaderItem(id: 'd1', title: 'Anatomy notes', format: 'docx');
  final first = 'a' * 64;
  late Directory dir;
  late _Api api;
  late File saved;

  setUp(() {
    EpubAnnotationStore.resetForTest();
    SharedPreferences.setMockInitialValues({
      'reader_download_u1_doc_d1': jsonEncode({
        'id': 'd1',
        'title': 'Anatomy notes',
        'format': 'docx',
        'ebook': false,
        'revision': first,
        'fileName': 'reader_u1_doc_d1_$first.docx',
      }),
    });
    dir = Directory.systemTemp.createTempSync('pgme_versioned_reader');
    api = _Api();
    ApiService().dio.httpClientAdapter = api;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => dir.path);
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async {
      if (call.method != 'read') return <String, String>{};
      return (call.arguments as Map)['key'] == 'user_id' ? 'u1' : null;
    });
    final downloads = Directory('${dir.path}/pgme_downloads')..createSync();
    saved = File('${downloads.path}/reader_u1_doc_d1_$first.docx')
      ..writeAsBytesSync([1, 2, 3]);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
        const MaterialApp(home: VersionedReader(item: item)));
    await settle(tester);
  }

  test('nothing is updating between tests', () {
    expect(ReaderFilesService.shared.isUpdating(item), isFalse);
  });

  testWidgets(
      'an outdated saved copy is replaced by the latest edition as it opens',
      (tester) async {
    final latest = Uint8List.fromList(List.filled(64, 7));
    DownloadService().downloadDio.httpClientAdapter = FileServer(latest);
    await open(tester);
    expect(find.text('This file format cannot be opened in PGME.'),
        findsOneWidget);
    expect(find.text('Updated to the latest edition'), findsOneWidget);
    expect(find.text('Update offline copy'), findsNothing);
    expect(saved.existsSync(), isFalse);
    final now =
        File('${dir.path}/pgme_downloads/reader_u1_doc_d1_${'b' * 64}.docx');
    expect(now.readAsBytesSync(), latest);
  });

  testWidgets(
      'when the update fails the old copy stays, the latest opens online, and '
      'a manual update reports the failure', (tester) async {
    DownloadService().downloadDio.httpClientAdapter = FileServer(Uint8List(0));
    await open(tester);
    expect(find.text('Updated to the latest edition'), findsNothing);
    expect(saved.existsSync(), isTrue);
    expect(find.text('Update offline copy'), findsOneWidget);

    await tester.tap(find.text('Update offline copy'));
    await settle(tester);
    expect(find.text('Offline copy updated'), findsNothing);
    expect(find.textContaining('Offline copy not updated.'), findsOneWidget);
    expect(saved.existsSync(), isTrue);
  });

  testWidgets('"Earlier edition notes" shows only when there are some',
      (tester) async {
    final edition = 'c' * 64;
    api
      ..revision = first
      ..edition = edition
      ..highlights = [
        {
          'highlight_id': 'h1',
          'reader_edition': edition,
          'highlighted_text': 'This edition',
          'page_number': 2,
        },
      ];
    await open(tester);
    expect(find.text('Earlier edition notes'), findsNothing);

    api.highlights.add({
      'highlight_id': 'h0',
      'reader_edition': null,
      'highlighted_text': 'Marked in the first edition',
      'page_number': 3,
    });
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    expect(find.text('Earlier edition notes'), findsOneWidget);
    await tester.tap(find.text('Earlier edition notes'));
    await settle(tester);
    expect(find.text('Marked in the first edition'), findsOneWidget);
  });
}

Future<void> settle(WidgetTester tester, [int rounds = 80]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}
