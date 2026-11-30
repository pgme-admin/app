import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/epub_annotation_store.dart';
import 'package:pgme/core/utils/epub_file.dart';
import 'package:pgme/core/utils/epub_reader_theme.dart';
import 'package:pgme/core/utils/reader_sample.dart';
import 'package:pgme/core/widgets/epub_page_indicator.dart';
import 'package:pgme/features/notes/screens/epub_viewer_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The reader itself, with a stand-in for the web view and the server: the
// note's way from the selection menu to the server and back to the list.

class _NoWebView extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
          PlatformInAppWebViewWidgetCreationParams params) =>
      _NoWebViewWidget(params);
}

class _NoWebViewWidget extends PlatformInAppWebViewWidget {
  _NoWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      throw UnimplementedError();

  @override
  void dispose() {}
}

class FakeServer implements HttpClientAdapter {
  final rows = <Map<String, dynamic>>[];
  final log = <String>[];
  bool online = true;
  bool refusePosts = false;
  int _n = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (!online) {
      throw DioException(
          requestOptions: options, type: DioExceptionType.connectionError);
    }
    final path = options.path;
    log.add('${options.method} $path');
    Object data = {};
    var status = 200;
    final body = options.data is Map ? options.data as Map : const {};
    if (path.contains('document-highlights')) {
      switch (options.method) {
        case 'GET':
          data = {'highlights': rows};
        case 'POST':
          if (refusePosts) {
            status = 503;
          } else {
            final row = {
              for (final e in body.entries) '${e.key}': e.value,
              'highlight_id': 'h${++_n}',
              'created_at': '2026-11-25T10:00:0$_n.000Z',
            };
            rows.add(row);
            data = row;
            status = 201;
          }
        case 'PUT':
          final id = path.split('/').reversed.elementAt(1);
          final row = rows.where((r) => r['highlight_id'] == id).firstOrNull;
          if (row == null) {
            status = 404;
          } else {
            row['note'] = body['note'];
          }
        case 'DELETE':
          rows.removeWhere((r) => r['highlight_id'] == path.split('/').last);
      }
    } else if (path.contains('document-bookmarks')) {
      data = {'bookmarks': <dynamic>[]};
    }
    return ResponseBody.fromString(
        jsonEncode({'success': status < 400, 'data': data}), status,
        headers: {
          Headers.contentTypeHeader: ['application/json']
        });
  }

  @override
  void close({bool force = false}) {}
}

const cfi = 'epubcfi(/6/8!/4/2,/1:0,/1:14)';

void main() {
  late Directory dir;
  late FakeServer server;

  // Real letter widths (the test font's are square), from the Flutter SDK.
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'];
    final font =
        File('$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
    if (!font.existsSync()) return;
    for (final family in ['Roboto', 'SF Pro Display', 'Poppins', 'Inter']) {
      await (FontLoader(family)
            ..addFont(
                Future.value(ByteData.sublistView(font.readAsBytesSync()))))
          .load();
    }
  });

  setUp(() {
    EpubAnnotationStore.resetForTest();
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('pgme_reader_test');
    server = FakeServer();
    InAppWebViewPlatform.instance = _NoWebView();
    ApiService().dio.httpClientAdapter = server;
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
    File('${downloads.path}/${epubDownloadFileName('u1', 'book1', isDocument: false)}')
        .writeAsBytesSync([0x50, 0x4b, 0x03, 0x04, 0, 0]);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> settle(WidgetTester tester, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 8)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  EpubViewer viewer(WidgetTester tester) =>
      tester.widget<EpubViewer>(find.byType(EpubViewer));

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 3);
    // Reader timers (marks, snack bars).
    await tester.pump(const Duration(minutes: 10));
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    EdgeInsets padding = const EdgeInsets.only(top: 47, bottom: 34),
    ReaderSample? sample,
    bool ready = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = FakeViewPadding(
        top: padding.top,
        bottom: padding.bottom,
        left: padding.left,
        right: padding.right);
    tester.view.viewPadding = tester.view.padding;
    addTearDown(tester.view.reset);
    final file = File('${dir.path}/s.sample')
      ..writeAsBytesSync([0x50, 0x4b, 0x03, 0x04, 0, 0]);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => ThemeProvider(),
      child: MaterialApp(
        home: sample != null
            ? EpubViewerScreen(
                filePath: file.path, sample: sample, title: 'A book')
            : const EpubViewerScreen(documentId: 'book1', title: 'A book'),
      ),
    ));
    for (var i = 0; i < 60 && find.byType(EpubViewer).evaluate().isEmpty; i++) {
      await settle(tester, 1);
    }
    if (!ready) return;
    viewer(tester).onChaptersLoaded!([]);
    viewer(tester).onEpubLoaded!();
    viewer(tester).onRelocated!(EpubLocation(
        startCfi: 'epubcfi(/6/8!/4/2/1:0)',
        endCfi: 'epubcfi(/6/8!/4/6/1:0)',
        progress: 0.37));
    await settle(tester);
  }

  Future<void> select(WidgetTester tester, String text, String at) async {
    viewer(tester).onTextSelected!(
        EpubTextSelection(selectedText: text, selectionCfi: at));
    viewer(tester).onSelection!(text, at, const Rect.fromLTWH(60, 200, 120, 20),
        const Rect.fromLTWH(0, 0, 390, 600));
    await settle(tester, 3);
  }

  testWidgets('highlight, add a note, find it in the list, reopen the book',
      (tester) async {
    await open(tester);
    await select(tester, 'test highlight', cfi);
    await tester.tap(find.byTooltip('Add note'));
    await settle(tester);
    expect(find.text('test highlight'), findsOneWidget, reason: 'quoted');
    await tester.enterText(find.byType(TextField), 'my note');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(server.rows.single['note'], 'my note');
    expect(server.rows.single['highlighted_text'], 'test highlight');

    await tester.tap(find.text('Notes'));
    await settle(tester);
    expect(find.text('my note'), findsOneWidget);
    final quote = tester.widget<Text>(find.text('test highlight'));
    expect(
        quote.style!.backgroundColor, epubHighlightFill('yellow', dark: false));
    await close(tester);

    await open(tester);
    await tester.tap(find.text('Notes'));
    await settle(tester);
    expect(find.text('my note'), findsOneWidget);
    await close(tester);
  });

  testWidgets('offline: the note stays, says so, and is saved when back',
      (tester) async {
    await open(tester);
    server.online = false;
    await select(tester, 'test highlight', cfi);
    await tester.tap(find.byTooltip('Add note'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'my note');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(server.rows, isEmpty);
    expect(find.text('1 not saved'), findsOneWidget);
    expect(find.textContaining('kept on this phone'), findsWidgets);
    // The book is closed offline and opened again later, online.
    await close(tester);
    server.online = true;
    await open(tester);
    await settle(tester);
    expect(server.rows.single['note'], 'my note');
    expect(find.text('1 not saved'), findsNothing);
    await tester.tap(find.text('Notes'));
    await settle(tester);
    expect(find.text('my note'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a refusing server: retry from the reader', (tester) async {
    await open(tester);
    server.refusePosts = true;
    await select(tester, 'words', cfi);
    await tester.tap(find.byTooltip('Add note'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'n');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.text('1 not saved'), findsOneWidget);
    server.refusePosts = false;
    await tester.tap(find.text('1 not saved'));
    await settle(tester);
    expect(server.rows.single['note'], 'n');
    expect(find.text('1 not saved'), findsNothing);
    await close(tester);
  });

  testWidgets('notes that could not be loaded are not "no notes"',
      (tester) async {
    server.rows.add({
      'highlight_id': 'old',
      'annotation_type': 'highlight',
      'note': 'saved earlier',
      'color': 'pink',
      'highlighted_text': 'words',
      'page_number': 1,
      'bounds_data': [
        {'text': cfi}
      ],
    });
    server.online = false;
    await open(tester);
    await tester.tap(find.text('Notes'));
    await settle(tester);
    expect(find.text('Your notes could not be loaded.'), findsOneWidget);
    expect(find.text('No highlights or notes yet'), findsNothing);
    server.online = true;
    await tester.tap(find.text('Retry').last);
    await settle(tester);
    expect(find.text('saved earlier'), findsOneWidget);
    // The stored page_number of 1 is not a page in this book.
    expect(find.textContaining('Page 1'), findsNothing);
    await close(tester);
  });

  testWidgets('undo takes the highlight back; its note can come back too',
      (tester) async {
    await open(tester);
    await select(tester, 'words', cfi);
    await tester.tap(find.byTooltip('Add note'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'keep me');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await settle(tester);
    await tester.tap(find.text('Undo (1)'));
    await settle(tester);
    expect(server.rows, isEmpty);
    await tester.tap(find.widgetWithText(SnackBarAction, 'Undo'));
    await settle(tester);
    expect(server.rows.single['note'], 'keep me');
    await close(tester);
  });

  testWidgets('a highlight pressed after the selection is gone marks nothing',
      (tester) async {
    await open(tester);
    await select(tester, 'left behind', cfi);
    viewer(tester).onDeselection!();
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.text('Highlight'));
    await settle(tester);
    expect(server.rows, isEmpty);
    expect(find.textContaining('Select text first'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the bottom bar still works in the moment it deselects',
      (tester) async {
    await open(tester);
    await select(tester, 'words', cfi);
    viewer(tester).onDeselection!();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Highlight'));
    await settle(tester);
    expect(server.rows, hasLength(1));
    await close(tester);
  });

  group('page indicator in the reader', () {
    testWidgets(
        'above the bottom bar, below the text, in portrait and '
        'landscape', (tester) async {
      for (final (size, padding) in const [
        (Size(390, 844), EdgeInsets.only(top: 47, bottom: 34)),
        (Size(844, 390), EdgeInsets.only(left: 47, right: 47, bottom: 21)),
        (Size(320, 568), EdgeInsets.only(top: 20)),
        (Size(1180, 820), EdgeInsets.only(top: 24, bottom: 20)),
      ]) {
        await open(tester, size: size, padding: padding);
        expect(tester.takeException(), isNull, reason: '$size');
        final line = tester.getRect(find.byType(EpubPageIndicator));
        final book = tester.getRect(find.byType(EpubViewer));
        expect(line.top, book.bottom, reason: '$size');
        expect(line.bottom,
            lessThanOrEqualTo(tester.getRect(find.text('Highlight')).top));
        // Without counted pages the reader shows the percentage, as before.
        expect(
            find.descendant(
                of: find.byType(EpubPageIndicator), matching: find.text('37%')),
            findsOneWidget);
        await close(tester);
      }
    });

    testWidgets(
        'the book keeps its size while it opens and with the controls '
        'hidden', (tester) async {
      await open(tester, ready: false);
      final opening = tester.getSize(find.byType(EpubViewer));
      viewer(tester).onChaptersLoaded!([]);
      viewer(tester).onEpubLoaded!();
      await settle(tester);
      expect(tester.getSize(find.byType(EpubViewer)), opening);
      await close(tester);
    });
  });

  testWidgets('a sample: marked as one, nothing sent, no saved place',
      (tester) async {
    final sample = ReaderSample(bookId: 'b1');
    await open(tester, sample: sample);
    expect(find.text('Sample'), findsOneWidget);
    expect(find.byIcon(Icons.bookmark_border), findsNothing);
    await select(tester, 'words', cfi);
    await tester.tap(find.text('Highlight'));
    await settle(tester);
    expect(find.text(ReaderSample.annotationsMessage), findsOneWidget);
    await tester.tap(find.text('Notes'));
    await settle(tester);
    expect(find.text('Notes & Highlights'), findsNothing);
    expect(server.log, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(
        prefs.getKeys().where((k) => k.startsWith('epub_position')), isEmpty);
    expect(prefs.getKeys().where((k) => k.contains('notes')), isEmpty);
    await close(tester);
    sample.dispose();
  });
}
