import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/models/ebook_access_model.dart';
import 'package:pgme/core/models/library_item_model.dart';
import 'package:pgme/core/models/selectable_document.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/epub_annotation_store.dart';
import 'package:pgme/core/utils/epub_file.dart';
import 'package:pgme/core/widgets/epub_appearance_sheet.dart';
import 'package:pgme/core/widgets/app_back_button.dart';
import 'package:pgme/core/widgets/resizable_split_view.dart';
import 'package:pgme/core_ios/providers/theme_provider.dart' as ios_theme;
import 'package:pgme/core_ios/services/api_service.dart' as ios_api;
import 'package:pgme/features/courses/widgets/split_document_reader.dart';
import 'package:pgme/features/notes/screens/epub_viewer_screen.dart';
import 'package:pgme/features_ios/courses/widgets/split_document_reader.dart'
    as ios_split;
import 'package:pgme/features_ios/notes/screens/epub_viewer_screen.dart'
    as ios_epub;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Read Notes Alongside with an EPUB (Aviraj, 27 Nov): the EPUB reader in the
// pane beside the video, as the video screen builds it (ResizableSplitView in
// an OrientationBuilder), with a stand-in for the web view and the server.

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

/// Highlights and bookmarks as the backend keeps them (both app trees talk
/// to it through their own ApiService; both are pointed here).
class FakeServer implements HttpClientAdapter {
  final rows = <Map<String, dynamic>>[];
  final bookmarks = <Map<String, dynamic>>[];
  final log = <String>[];
  bool online = true;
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
          final row = {
            for (final e in body.entries) '${e.key}': e.value,
            'highlight_id': 'h${++_n}',
            'created_at': '2026-11-27T10:00:0$_n.000Z',
          };
          rows.add(row);
          data = row;
          status = 201;
        case 'DELETE':
          rows.removeWhere((r) => r['highlight_id'] == path.split('/').last);
      }
    } else if (path.contains('document-bookmarks')) {
      switch (options.method) {
        case 'GET':
          data = {'bookmarks': bookmarks};
        case 'POST':
          final row = {
            for (final e in body.entries) '${e.key}': e.value,
            'bookmark_id': 'b${++_n}',
          };
          bookmarks.add(row);
          data = row;
          status = 201;
      }
    } else if (path.endsWith('/book1/view-url') || path.endsWith('/doc1/view-url')) {
      data = {
        'url': 'https://downloads.example/owned.epub',
        'file_format': 'epub',
        'file_revision': 'a' * 64,
      };
    } else if (path.contains('view-url')) {
      // Not bought (a sample-only e-book) or a locked document.
      status = 403;
      return ResponseBody.fromString(
          jsonEncode({
            'success': false,
            'message': path.contains('documents')
                ? 'You do not have access to this content. Please purchase '
                    'the required package.'
                : 'You have not purchased this ebook',
          }),
          status,
          headers: {
            Headers.contentTypeHeader: ['application/json']
          });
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

final epubNote = SelectableDocument.fromLibraryItem(LibraryItemModel(
    libraryId: 'l1',
    documentId: 'doc1',
    title: 'Cardiology notes',
    fileFormat: 'epub'));
final epubBook = SelectableDocument.fromEbook(EbookAccessModel(
    purchaseId: 'p1',
    bookId: 'book1',
    title: 'Essentials of Medicine',
    ebookFileFormat: 'epub'));

void main() {
  late Directory dir;
  late FakeServer server;

  setUp(() {
    EpubAnnotationStore.resetForTest();
    SharedPreferences.setMockInitialValues({
      for (final doc in [epubBook, epubNote])
        'reader_download_u1_${doc.source == DocumentSource.ebook ? 'ebook' : 'doc'}_${doc.id}':
          jsonEncode({
            'id': doc.id,
            'title': doc.title,
            'format': 'epub',
            'ebook': doc.source == DocumentSource.ebook,
            'revision': 'a' * 64,
            'fileName': 'reader_u1_${doc.source == DocumentSource.ebook ? 'ebook' : 'doc'}_${doc.id}_${'a' * 64}.epub',
          }),
    });
    dir = Directory.systemTemp.createTempSync('pgme_split_reader_test');
    server = FakeServer();
    InAppWebViewPlatform.instance = _NoWebView();
    ApiService().dio.httpClientAdapter = server;
    ios_api.ApiService().dio.httpClientAdapter = server;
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
    // Both books are downloaded (as from Your Notes / the e-book list).
    final downloads = Directory('${dir.path}/pgme_downloads')..createSync();
    for (final name in [
      epubDownloadFileName('u1', 'book1', isDocument: false),
      epubDownloadFileName('u1', 'doc1', isDocument: true),
      'reader_u1_ebook_book1_${'a' * 64}.epub',
      'reader_u1_doc_doc1_${'a' * 64}.epub',
    ]) {
      File('${downloads.path}/$name')
          .writeAsBytesSync([0x50, 0x4b, 0x03, 0x04, 0, 0]);
    }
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

  void setScreen(WidgetTester tester, Size size, EdgeInsets padding) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = FakeViewPadding(
        top: padding.top,
        bottom: padding.bottom,
        left: padding.left,
        right: padding.right);
    tester.view.viewPadding = tester.view.padding;
  }

  /// The video screen's split view (see VideoPlayerScreen._buildSplitView).
  Widget splitView(Widget reader,
          {double Function(Axis axis)? minExtent}) =>
      Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          child: OrientationBuilder(builder: (context, orientation) {
            final axis = orientation == Orientation.portrait
                ? Axis.vertical
                : Axis.horizontal;
            return ResizableSplitView(
              key: const ValueKey('video-pdf-split'),
              axis: axis,
              initialRatio: 0.4,
              minRatio: 0.25,
              maxRatio: 0.75,
              minSecondExtent: (minExtent ??
                  (axis) => splitReaderMinExtent(epubBook, axis))(axis),
              firstChild: const ColoredBox(
                  color: Colors.black, key: ValueKey('video')),
              secondChild: reader,
            );
          }),
        ),
      );

  Future<void> pumpPane(
    WidgetTester tester,
    SelectableDocument? doc, {
    VoidCallback? onClose,
    Size size = const Size(390, 844),
    EdgeInsets padding = const EdgeInsets.only(top: 47, bottom: 34),
    bool ready = true,
  }) async {
    setScreen(tester, size, padding);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => ThemeProvider(),
      child: MaterialApp(
        home: doc == null
            ? const SizedBox()
            : splitView(buildSplitDocumentReader(doc,
                onClose: onClose ?? () {})),
      ),
    ));
    if (doc == null) return;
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

  Future<void> closeAll(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 3);
    await tester.pump(const Duration(minutes: 10));
  }

  Future<void> select(WidgetTester tester, String text, String at) async {
    viewer(tester).onTextSelected!(
        EpubTextSelection(selectedText: text, selectionCfi: at));
    viewer(tester).onSelection!(text, at, const Rect.fromLTWH(60, 120, 120, 20),
        const Rect.fromLTWH(0, 0, 390, 300));
    await settle(tester, 3);
  }

  group('main app (lib/main.dart)', () {
    testWidgets(
        'fits the pane on phones and tablets, portrait and landscape, with '
        'every tool and a close button', (tester) async {
      for (final (size, padding) in const [
        (Size(390, 844), EdgeInsets.only(top: 47, bottom: 34)), // iPhone
        (Size(360, 640), EdgeInsets.only(top: 24, bottom: 48)), // small Android
        (Size(874, 402), EdgeInsets.only(left: 62, right: 62, bottom: 21)),
        (Size(800, 360), EdgeInsets.only(top: 24)), // Android landscape
        (Size(820, 1180), EdgeInsets.only(top: 24, bottom: 20)), // iPad
        (Size(1180, 820), EdgeInsets.only(top: 24, bottom: 20)),
      ]) {
        var closed = 0;
        await pumpPane(tester, epubBook,
            size: size, padding: padding, onClose: () => closed++);
        expect(tester.takeException(), isNull, reason: '$size');
        for (final label in [
          'Highlight',
          'Underline',
          'Notes',
          'Undo',
          'Text',
          'Contents'
        ]) {
          expect(find.text(label), findsOneWidget, reason: '$label $size');
        }
        expect(find.byIcon(AppBackButton.glyph), findsNothing);
        final pane = tester.getRect(find.byType(EpubViewerScreen));
        final video = tester.getRect(find.byKey(const ValueKey('video')));
        expect(pane.overlaps(video), isFalse, reason: '$size');
        if (size.width > size.height) {
          expect(pane.width, greaterThanOrEqualTo(360), reason: '$size');
        }
        await tester.tap(find.byTooltip('Close reader'));
        await tester.pump();
        expect(closed, 1, reason: '$size');
        await closeAll(tester);
      }
    });

    testWidgets('the video at its largest: the pane still fits',
        (tester) async {
      for (final (size, padding) in const [
        (Size(360, 640), EdgeInsets.only(top: 24, bottom: 48)),
        (Size(390, 844), EdgeInsets.only(top: 47, bottom: 34)),
        (Size(874, 402), EdgeInsets.only(left: 62, right: 62, bottom: 21)),
      ]) {
        await pumpPane(tester, epubBook, size: size, padding: padding);
        final divider = find.descendant(
            of: find.byType(ResizableSplitView),
            matching: find.byType(MouseRegion));
        final portrait = size.height > size.width;
        await tester.drag(
            divider.first, portrait ? const Offset(0, 600) : const Offset(600, 0));
        await settle(tester, 3);
        expect(tester.takeException(), isNull, reason: '$size');
        expect(tester.getSize(find.byType(EpubViewerScreen)).shortestSide,
            greaterThanOrEqualTo(240 - 0.01),
            reason: '$size');
        expect(find.byTooltip('Close reader'), findsOneWidget);
        expect(find.text('Highlight'), findsOneWidget);
        await closeAll(tester);
      }
    });

    testWidgets(
        'a highlight made beside the video is saved with its location and '
        'is there full screen', (tester) async {
      await pumpPane(tester, epubBook);
      await select(tester, 'test highlight', cfi);
      await tester.tap(find.text('Highlight'));
      await settle(tester);
      final row = server.rows.single;
      expect(row['document_id'], 'book1');
      expect(row['annotation_type'], 'highlight');
      expect(row['highlighted_text'], 'test highlight');
      // The location anchor, and the copy older apps read.
      expect(row['location'], cfi);
      expect((row['bounds_data'] as List).first['text'], cfi);
      expect(row['client_id'], isA<String>());
      await closeAll(tester);

      // The same book from the e-book list (no source = 'ebook').
      setScreen(tester, const Size(390, 844),
          const EdgeInsets.only(top: 47, bottom: 34));
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => ThemeProvider(),
        child: const MaterialApp(
            home: EpubViewerScreen(documentId: 'book1', title: 'Essentials')),
      ));
      for (var i = 0;
          i < 60 && find.byType(EpubViewer).evaluate().isEmpty;
          i++) {
        await settle(tester, 1);
      }
      viewer(tester).onChaptersLoaded!([]);
      viewer(tester).onEpubLoaded!();
      viewer(tester).onRelocated!(EpubLocation(
          startCfi: 'epubcfi(/6/8!/4/2/1:0)',
          endCfi: 'epubcfi(/6/8!/4/6/1:0)',
          progress: 0.37));
      await settle(tester);
      expect(find.byIcon(AppBackButton.glyph), findsOneWidget,
          reason: 'full screen has its back button');
      await tester.tap(find.text('Notes'));
      await settle(tester);
      expect(find.text('test highlight'), findsOneWidget);
      await closeAll(tester);
    });

    testWidgets(
        'notes saved full screen (location only) are listed beside the '
        'video', (tester) async {
      server.rows.add({
        'highlight_id': 'old',
        'document_id': 'doc1',
        'annotation_type': 'highlight',
        'note': 'remember this',
        'color': 'green',
        'highlighted_text': 'mitral valve',
        'page_number': 1,
        'location': cfi,
      });
      await pumpPane(tester, epubNote);
      expect(server.log.any((l) => l.startsWith('GET') && l.contains('document-highlights')),
          isTrue);
      await tester.tap(find.text('Notes'));
      await settle(tester);
      expect(find.text('remember this'), findsOneWidget);
      expect(find.text('mitral valve'), findsOneWidget);
      await closeAll(tester);
    });

    testWidgets('a stale PDF listing opens the live EPUB edition', (tester) async {
      final staleListing = SelectableDocument.fromEbook(EbookAccessModel(
        purchaseId: 'p1', bookId: 'book1', title: 'Essentials of Medicine', ebookFileFormat: 'pdf',
      ));
      await pumpPane(tester, staleListing);
      expect(find.byType(EpubViewerScreen), findsOneWidget);
      await closeAll(tester);
    });

    testWidgets(
        'rotating and dragging the divider keep the open book; another '
        'document gets a new reader; closing disposes it', (tester) async {
      await pumpPane(tester, epubBook);
      final state = tester.state(find.byType(EpubViewerScreen));
      final generation = viewer(tester).key;

      // Divider drag.
      final divider = find.descendant(
          of: find.byType(ResizableSplitView),
          matching: find.byType(MouseRegion));
      await tester.drag(divider.first, const Offset(0, 120));
      await settle(tester, 3);
      // Rotation to landscape and back.
      setScreen(tester, const Size(844, 390),
          const EdgeInsets.only(left: 47, right: 47, bottom: 21));
      await settle(tester, 3);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(EpubViewerScreen)).width,
          greaterThanOrEqualTo(360));
      setScreen(tester, const Size(390, 844),
          const EdgeInsets.only(top: 47, bottom: 34));
      await settle(tester, 3);
      expect(tester.state(find.byType(EpubViewerScreen)), same(state));
      expect(viewer(tester).key, generation, reason: 'not reloaded');

      // Another document (an EPUB note).
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => ThemeProvider(),
        child: MaterialApp(
            home: splitView(buildSplitDocumentReader(epubNote, onClose: () {}))),
      ));
      for (var i = 0; i < 60 && find.byType(EpubViewerScreen).evaluate().isEmpty; i++) {
        await settle(tester, 1);
      }
      expect(find.byType(EpubViewerScreen), findsOneWidget);
      expect(tester.state(find.byType(EpubViewerScreen)), isNot(same(state)));
      expect(tester.widget<EpubViewerScreen>(find.byType(EpubViewerScreen))
          .source, 'document');

      // Pane closed.
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => ThemeProvider(),
        child: const MaterialApp(home: SizedBox()),
      ));
      await settle(tester, 3);
      expect(find.byType(EpubViewer), findsNothing);
      await closeAll(tester);
    });

    testWidgets('search beside the video opens above the keyboard',
        (tester) async {
      await pumpPane(tester, epubBook);
      final pane = tester.getRect(find.byType(EpubViewerScreen));
      await tester.tap(find.descendant(
          of: find.byType(EpubViewerScreen),
          matching: find.byIcon(Icons.search)));
      await settle(tester, 3);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Search in book...'),
          findsOneWidget);
      // The pane did not change size.
      expect(tester.getRect(find.byType(EpubViewerScreen)), pane);
      await tester.tap(find.byTooltip('Close search'));
      await settle(tester, 3);
      expect(find.byType(BottomSheet), findsNothing);
      await closeAll(tester);
    });

    testWidgets('portrait lock and two pages: kept for full screen',
        (tester) async {
      await pumpPane(tester, epubBook);
      await tester.tap(find.text('Text'));
      await settle(tester, 3);
      await tester.scrollUntilVisible(
          find.text('Lock reader to portrait'), 200,
          scrollable: find
              .descendant(
                  of: find.byType(BottomSheet),
                  matching: find.byType(Scrollable))
              .first);
      expect(
          find.descendant(
              of: find.ancestor(
                  of: find.text('Lock reader to portrait'),
                  matching: find.byType(SwitchListTile)),
              matching: find.text('Applies when reading full screen')),
          findsOneWidget);
      await closeAll(tester);
    });

    testWidgets(
        'page turns (round 6): the book page never turns on its own swipe, '
        'and the previous/next buttons show on every platform',
        (tester) async {
      await pumpPane(tester, epubBook);
      // One source of page turns: the reader's own swipe recognition. The
      // page's Android swipe detector (and epub.js snap paging) stay off.
      expect(viewer(tester).pageHandlesSwipes, isFalse);
      // The buttons used to be iOS-only; tests run on neither platform.
      expect(find.byTooltip('Previous page'), findsOneWidget);
      expect(find.byTooltip('Next page'), findsOneWidget);
      await closeAll(tester);
    });

    testWidgets('reader settings: plain words for page turning, line guide '
        'and portrait lock', (tester) async {
      await pumpPane(tester, epubBook);
      await tester.tap(find.text('Text'));
      await settle(tester, 3);
      final sheet = find
          .descendant(
              of: find.byType(BottomSheet), matching: find.byType(Scrollable))
          .first;
      await tester.scrollUntilVisible(
          find.textContaining('Slide: the page slides away sideways.'), 200,
          scrollable: sheet);
      expect(find.text('Turning pages'), findsOneWidget);
      await tester.tap(find.text('Fast fade'));
      await settle(tester, 3);
      expect(find.textContaining('Fast fade: the next page fades in'),
          findsOneWidget);
      await tester.scrollUntilVisible(find.text('Line guide'), 200,
          scrollable: sheet);
      expect(find.textContaining('To move it, tap the line you want'),
          findsOneWidget);
      expect(find.byType(EpubLineGuidePreview), findsOneWidget);
      await closeAll(tester);
    });

    testWidgets('offline and not downloaded: says so, with Retry and Close',
        (tester) async {
      server.online = false;
      final notDownloaded = SelectableDocument.fromLibraryItem(LibraryItemModel(
          libraryId: 'l9',
          documentId: 'doc9',
          title: 'Not downloaded',
          fileFormat: 'epub'));
      var closed = 0;
      await pumpPane(tester, notDownloaded,
          ready: false, onClose: () => closed++);
      await settle(tester);
      expect(find.textContaining('You are offline.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Close reader'));
      expect(closed, 1);
      await closeAll(tester);
    });

    testWidgets('not bought or locked: the reason, never a crash',
        (tester) async {
      final notOwned = SelectableDocument.fromEbook(EbookAccessModel(
          purchaseId: 'p2',
          bookId: 'sample-only',
          title: 'Sample only',
          ebookFileFormat: 'epub'));
      await pumpPane(tester, notOwned, ready: false);
      await settle(tester);
      expect(find.textContaining('free sample'), findsOneWidget);
      await closeAll(tester);

      final locked = SelectableDocument.fromLibraryItem(LibraryItemModel(
          libraryId: 'l8',
          documentId: 'locked1',
          title: 'Locked',
          fileFormat: 'epub'));
      await pumpPane(tester, locked, ready: false);
      await settle(tester);
      expect(find.textContaining('Please purchase the required package'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await closeAll(tester);
    });

    testWidgets('a broken book: a clear message and Retry', (tester) async {
      // The downloaded file is a ZIP header only: the reader never opens it.
      await pumpPane(tester, epubBook, ready: false);
      await tester.pump(const Duration(seconds: 91));
      await settle(tester);
      expect(find.textContaining('could not be opened'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      await closeAll(tester);
    });
  });

  group('main_ios app (lib/main_ios.dart)', () {
    Future<void> pumpIosPane(WidgetTester tester, SelectableDocument doc,
        {VoidCallback? onClose,
        Size size = const Size(390, 844),
        EdgeInsets padding = const EdgeInsets.only(top: 47, bottom: 34)}) async {
      setScreen(tester, size, padding);
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => ios_theme.ThemeProvider(),
        child: MaterialApp(
          home: splitView(
              ios_split.buildSplitDocumentReader(doc,
                  key: GlobalKey(), onClose: onClose ?? () {}),
              minExtent: (axis) => ios_split.splitReaderMinExtent(doc, axis)),
        ),
      ));
      for (var i = 0;
          i < 60 && find.byType(EpubViewer).evaluate().isEmpty;
          i++) {
        await settle(tester, 1);
      }
      viewer(tester).onChaptersLoaded!([]);
      viewer(tester).onEpubLoaded!();
      viewer(tester).onRelocated!(EpubLocation(
          startCfi: 'epubcfi(/6/8!/4/2/1:0)',
          endCfi: 'epubcfi(/6/8!/4/6/1:0)',
          progress: 0.37));
      await settle(tester);
    }

    testWidgets('fits the pane, closes, and saves highlights with location',
        (tester) async {
      for (final (size, padding) in const [
        (Size(360, 640), EdgeInsets.only(top: 24, bottom: 48)),
        (Size(874, 402), EdgeInsets.only(left: 62, right: 62, bottom: 21)),
        (Size(390, 844), EdgeInsets.only(top: 47, bottom: 34)),
      ]) {
        var closed = 0;
        await pumpIosPane(tester, epubBook,
            size: size, padding: padding, onClose: () => closed++);
        expect(tester.takeException(), isNull, reason: '$size');
        expect(find.byType(ios_epub.EpubViewerScreen), findsOneWidget);
        expect(find.text('Highlight'), findsOneWidget, reason: '$size');
        await tester.tap(find.byTooltip('Close reader'));
        expect(closed, 1);
        await closeAll(tester);
      }

      await pumpIosPane(tester, epubBook);
      await select(tester, 'troponin', cfi);
      await tester.tap(find.text('Highlight'));
      await settle(tester);
      final row = server.rows.single;
      expect(row['location'], cfi);
      expect((row['bounds_data'] as List).first['text'], cfi);
      await closeAll(tester);
    });

    testWidgets('the video at its largest: the pane still fits',
        (tester) async {
      for (final (size, padding) in const [
        (Size(360, 640), EdgeInsets.only(top: 24, bottom: 48)),
        (Size(874, 402), EdgeInsets.only(left: 62, right: 62, bottom: 21)),
      ]) {
        await pumpIosPane(tester, epubBook, size: size, padding: padding);
        final divider = find.descendant(
            of: find.byType(ResizableSplitView),
            matching: find.byType(MouseRegion));
        final portrait = size.height > size.width;
        await tester.drag(divider.first,
            portrait ? const Offset(0, 600) : const Offset(600, 0));
        await settle(tester, 3);
        expect(tester.takeException(), isNull, reason: '$size');
        expect(find.byTooltip('Close reader'), findsOneWidget);
        await closeAll(tester);
      }
    });

    testWidgets('reads a saved bookmark by its location', (tester) async {
      server.bookmarks.add({
        'bookmark_id': 'bm1',
        'page_number': 1,
        'location': 'epubcfi(/6/8!/4/2/1:0)',
      });
      await pumpIosPane(tester, epubBook);
      // The page the reader is on is bookmarked: the toolbar says so.
      expect(find.byIcon(Icons.bookmark), findsOneWidget);
      await closeAll(tester);
    });
  });
}
