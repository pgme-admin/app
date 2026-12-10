import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/features/notes/screens/ebook_list_screen.dart';
import 'package:pgme/features/notes/screens/ebook_sample_screen.dart';
import 'package:provider/provider.dart';

/// The server, without a network.
class FakeApi implements HttpClientAdapter {
  FakeApi(this.books, {this.owned = const []});
  final List<Map<String, dynamic>> books;
  final List<String> owned;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    Object data = {};
    if (options.path.endsWith('/books')) {
      data = {
        'books': books,
        'pagination': {
          'current_page': 1,
          'total_pages': 1,
          'total_items': books.length,
          'items_per_page': 20,
          'has_next': false,
          'has_prev': false,
        },
      };
    } else if (options.path.contains('ebook-orders') ||
        options.path.contains('user-reads')) {
      data = {
        'ebooks': [
          for (final id in owned)
            {'purchase_id': 'p-$id', 'book_id': id, 'title': id}
        ]
      };
    } else if (options.path.contains('subjects')) {
      data = {'subjects': <dynamic>[]};
    }
    return ResponseBody.fromString(
        jsonEncode({'success': true, 'data': data}), 200,
        headers: {
          Headers.contentTypeHeader: ['application/json']
        });
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> book(String id, {Map<String, dynamic> extra = const {}}) =>
    {
      'book_id': id,
      'title': 'Biomedical Waste Management for Residents $id',
      'author': 'Dr A',
      'price': 1499,
      'original_price': 1999,
      'discount_percentage': 25,
      'pages': 320,
      'ebook': true,
      'ebook_file_format': 'epub',
      'subject': {'subject_id': 's', 'name': 'Community Medicine'},
      ...extra,
    };

void main() {
  setUp(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async => call.method == 'readAll' ? <String, String>{} : null);
  });

  String? sampleOf;
  String? answer;

  Future<void> open(
    WidgetTester tester,
    FakeApi api, {
    Size size = const Size(360, 780),
  }) async {
    sampleOf = null;
    answer = null;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ApiService().dio.httpClientAdapter = api;
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const EbookListScreen()),
      GoRoute(
        path: '/ebook-sample',
        name: 'ebook-sample',
        builder: (context, state) {
          sampleOf = state.uri.queryParameters['bookId'];
          return Scaffold(
            body: TextButton(
                onPressed: () => context.pop(answer),
                child: Text('sample of $sampleOf')),
          );
        },
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => ThemeProvider(),
      child: MaterialApp.router(routerConfig: router),
    ));
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('a card has the sample button only when there is a sample',
      (tester) async {
    await open(
        tester,
        FakeApi([
          book('a', extra: {'has_sample': true, 'sample_format': 'epub'}),
          book('b'),
        ]));
    expect(find.text('Read free sample'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Read free sample'));
    await tester.pumpAndSettle();
    expect(find.text('sample of a'), findsOneWidget);
  });

  testWidgets('an older server: no button, and the cards as before',
      (tester) async {
    await open(tester, FakeApi([book('a'), book('b')]));
    expect(find.text('Read free sample'), findsNothing);
    expect(find.textContaining('Biomedical'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a book already bought has Read, not a sample', (tester) async {
    await open(
        tester,
        FakeApi([
          book('a', extra: {'has_sample': true})
        ], owned: [
          'a'
        ]));
    expect(find.text('Read'), findsOneWidget);
    expect(find.text('Read free sample'), findsNothing);
  });

  testWidgets('cards fit small phones and tablets', (tester) async {
    for (final size in const [
      Size(320, 568),
      Size(360, 780),
      Size(430, 932),
      Size(820, 1180),
    ]) {
      await open(
          tester,
          FakeApi([
            book('a', extra: {'has_sample': true}),
            book('b', extra: {'has_sample': true, 'subject': null}),
          ]),
          size: size);
      expect(find.text('Read free sample'), findsNWidgets(2), reason: '$size');
      expect(tester.takeException(), isNull, reason: '$size');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the detail sheet has it too, above the buy row', (tester) async {
    await open(
        tester,
        FakeApi([
          book('a', extra: {
            'has_sample': true,
            'description': 'A long description. ' * 60
          })
        ]));
    await tester.tap(find.textContaining('Biomedical'));
    await tester.pumpAndSettle();
    final inSheet =
        find.widgetWithIcon(OutlinedButton, Icons.auto_stories_outlined);
    expect(inSheet, findsOneWidget);
    expect(tester.getBottomLeft(inSheet).dy,
        lessThan(tester.getTopLeft(find.text('Buy Now')).dy + 1));
    await tester.tap(inSheet);
    await tester.pumpAndSettle();
    expect(find.text('sample of a'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('buy on the last page runs the purchase of that book',
      (tester) async {
    await open(
        tester,
        FakeApi([
          book('a', extra: {'has_sample': true})
        ]));
    await tester.tap(find.text('Read free sample'));
    await tester.pumpAndSettle();
    answer = EbookSampleScreen.buyResult;
    await tester.tap(find.text('sample of a'));
    await tester.pumpAndSettle();
    // Off iOS this is the app's own confirmation (a dialog); on iOS the same
    // call opens the web store.
    expect(find.byType(Dialog), findsOneWidget);
  });

  testWidgets('just closing the sample buys nothing', (tester) async {
    await open(
        tester,
        FakeApi([
          book('a', extra: {'has_sample': true})
        ]));
    await tester.tap(find.text('Read free sample'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('sample of a'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Read free sample'), findsOneWidget);
  });
}
