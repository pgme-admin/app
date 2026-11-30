import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/epub_annotation_store.dart';
import 'package:pgme/core/utils/epub_file.dart';
import 'package:pgme/core/widgets/app_back_button.dart';
import 'package:pgme/core/widgets/epub_annotation_menu.dart';
import 'package:pgme/features/notes/screens/ebook_list_screen.dart';
import 'package:pgme/features/notes/screens/epub_viewer_screen.dart';
import 'package:pgme/features/notes/screens/notes_list_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Round 6 back navigation in the reader's screens (appnav's notes, 28 Nov):
// the on-screen back and Android's Back end in the same place; a reader
// opened with nothing under it (a link, a notification) goes Home instead of
// throwing; Back first closes the selection menu.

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

/// Every API call answers "nothing here".
class _EmptyApi implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    return ResponseBody.fromString(
        jsonEncode({
          'success': true,
          'data': {
            'highlights': [],
            'bookmarks': [],
            'packages': [],
            'selections': [],
          }
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json']
        });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory dir;

  setUp(() {
    EpubAnnotationStore.resetForTest();
    AppBack.debugResetRepeatGuard();
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('pgme_reader_back_test');
    InAppWebViewPlatform.instance = _NoWebView();
    ApiService().dio.httpClientAdapter = _EmptyApi();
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

  /// Lets a page transition finish (the reader has periodic timers, so
  /// pumpAndSettle cannot be used).
  Future<void> transition(WidgetTester tester) async {
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 3);
    await tester.pump(const Duration(minutes: 10));
  }

  GoRouter router(String initial) => GoRouter(
        initialLocation: initial,
        routes: [
          GoRoute(path: '/home', builder: (_, __) => const Text('HOME')),
          GoRoute(path: '/under', builder: (_, __) => const Text('UNDER')),
          GoRoute(
              path: '/epub',
              builder: (_, __) =>
                  const EpubViewerScreen(documentId: 'book1', title: 'A book')),
          GoRoute(
              path: '/notes', builder: (_, __) => const NotesListScreen()),
          GoRoute(
              path: '/store', builder: (_, __) => const EbookListScreen()),
        ],
      );

  Future<GoRouter> pump(WidgetTester tester, String initial) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final r = router(initial);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => ThemeProvider(),
      child: MaterialApp.router(routerConfig: r),
    ));
    await settle(tester, 2);
    return r;
  }

  Future<void> readerReady(WidgetTester tester) async {
    for (var i = 0; i < 60 && find.byType(EpubViewer).evaluate().isEmpty; i++) {
      await settle(tester, 1);
    }
    final viewer = tester.widget<EpubViewer>(find.byType(EpubViewer));
    viewer.onChaptersLoaded!([]);
    viewer.onEpubLoaded!();
    viewer.onRelocated!(EpubLocation(
        startCfi: 'epubcfi(/6/8!/4/2/1:0)',
        endCfi: 'epubcfi(/6/8!/4/6/1:0)',
        progress: 0.37));
    await settle(tester);
  }

  Finder readerBack() => find.descendant(
      of: find.byType(EpubViewerScreen),
      matching: find.byIcon(AppBackButton.glyph));

  testWidgets('EPUB reader opened alone (a link): back goes Home, no throw',
      (tester) async {
    await pump(tester, '/epub');
    await readerReady(tester);
    // ignore: avoid_print
    await tester.tap(readerBack().first);
    await transition(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('HOME'), findsOneWidget);
    expect(find.byType(EpubViewerScreen), findsNothing);
    await close(tester);
  });

  testWidgets('EPUB reader over another page: back returns to it',
      (tester) async {
    final r = await pump(tester, '/under');
    r.push('/epub');
    await settle(tester);
    await readerReady(tester);
    await tester.tap(readerBack().first);
    await transition(tester);
    expect(find.text('UNDER'), findsOneWidget);
    expect(find.byType(EpubViewerScreen), findsNothing);
    await close(tester);
  });

  testWidgets('Android Back first closes the selection menu, then leaves',
      (tester) async {
    final r = await pump(tester, '/under');
    r.push('/epub');
    await settle(tester);
    await readerReady(tester);
    final viewer = tester.widget<EpubViewer>(find.byType(EpubViewer));
    const at = 'epubcfi(/6/8!/4/2,/1:0,/1:14)';
    viewer.onTextSelected!(
        EpubTextSelection(selectedText: 'Heart failure', selectionCfi: at));
    viewer.onSelection!('Heart failure', at,
        const Rect.fromLTWH(60, 200, 120, 20), const Rect.fromLTWH(0, 0, 390, 600));
    await settle(tester, 3);
    expect(find.byType(EpubAnnotationMenu), findsOneWidget);

    await tester.binding.handlePopRoute(); // Android Back
    await settle(tester, 3);
    expect(find.byType(EpubAnnotationMenu), findsNothing);
    expect(find.byType(EpubViewerScreen), findsOneWidget);

    await tester.binding.handlePopRoute();
    await transition(tester);
    expect(find.text('UNDER'), findsOneWidget);
    expect(find.byType(EpubViewerScreen), findsNothing);
    await close(tester);
  });

  testWidgets('Notes list: the on-screen back pops like Android Back',
      (tester) async {
    final r = await pump(tester, '/under');
    r.push('/notes');
    await settle(tester);
    await tester.tap(find.byType(AppBackButton));
    await settle(tester);
    expect(find.text('UNDER'), findsOneWidget);
    expect(find.text('HOME'), findsNothing);
    await close(tester);
  });

  testWidgets('Notes list opened alone: back goes Home', (tester) async {
    await pump(tester, '/notes');
    await tester.tap(find.byType(AppBackButton));
    await settle(tester);
    expect(find.text('HOME'), findsOneWidget);
    await close(tester);
  });

  testWidgets('E-book store: a PopScope guards Back (open while no purchase '
      'runs; held while one does, as on package checkout)', (tester) async {
    final r = await pump(tester, '/under');
    r.push('/store');
    await settle(tester);
    final guard = find.descendant(
        of: find.byType(EbookListScreen),
        matching: find.byWidgetPredicate((w) => w is PopScope));
    expect(guard, findsWidgets);
    expect(tester.widget<PopScope>(guard.first).canPop, isTrue);
    await tester.tap(find.byType(AppBackButton));
    await transition(tester);
    expect(find.text('UNDER'), findsOneWidget);
    await close(tester);
  });
}
