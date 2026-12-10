import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pgme/core/models/book_model.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/widgets/sample_widgets.dart';
import 'package:pgme/features/notes/screens/ebook_list_screen.dart';
import 'package:pgme/features/notes/screens/ebook_sample_screen.dart';
import 'package:provider/provider.dart';

/// Free e-books (Aviraj, 29 Nov 2026): "Get" puts the e-book in the library
/// with no payment. The server, without a network.
class FakeApi implements HttpClientAdapter {
  FakeApi(this.books, {this.claimStatus = 201, this.claimMessage});
  final List<Map<String, dynamic>> books;
  final int claimStatus;
  final String? claimMessage;
  final owned = <String>{};
  final posts = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    var status = 200;
    Map<String, dynamic> body = {'success': true, 'data': {}};
    if (options.method == 'POST') {
      posts.add(options.path);
      if (options.path.endsWith('/claim-free')) {
        final id = (options.data as Map)['book_id'] as String;
        status = claimStatus;
        if (status == 201) {
          owned.add(id);
          body = {
            'success': true,
            'message': 'Added to your library',
            'data': {'purchase_id': 'p-$id', 'book_id': id, 'already_owned': false},
          };
        } else {
          body = {'success': false, 'message': claimMessage ?? 'Refused'};
        }
      }
    } else if (options.path.endsWith('/books')) {
      body['data'] = {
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
      body['data'] = {
        'ebooks': [
          for (final id in owned)
            {'purchase_id': 'p-$id', 'book_id': id, 'title': id}
        ]
      };
    } else if (options.path.contains('subjects')) {
      body['data'] = {'subjects': <dynamic>[]};
    }
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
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

  String? sampleQuery;
  String? answer;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester tester, FakeApi api,
      {Size size = const Size(360, 780)}) async {
    sampleQuery = null;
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
          sampleQuery = state.uri.query;
          return Scaffold(
            body: TextButton(
                onPressed: () => context.pop(answer),
                child: const Text('the sample')),
          );
        },
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => ThemeProvider(),
      child: MaterialApp.router(routerConfig: router),
    ));
    await settle(tester);
  }

  test('ebook_free is read from the server, false when it is not sent', () {
    expect(BookModel.fromJson(book('a', extra: {'ebook_free': true})).ebookFree,
        isTrue);
    expect(BookModel.fromJson(book('a')).ebookFree, isFalse);
    expect(BookModel.fromJson(book('a', extra: {'ebook_free': null})).ebookFree,
        isFalse);
  });

  testWidgets('a free e-book says Free and Get; a paid one is unchanged',
      (tester) async {
    await open(
        tester,
        FakeApi([
          book('a', extra: {'ebook_free': true}),
          book('b'),
        ]));
    expect(find.text('Free'), findsOneWidget);
    expect(find.text('Get'), findsOneWidget);
    expect(find.text('Buy'), findsOneWidget); // the paid book
    expect(tester.takeException(), isNull);
  });

  testWidgets('Get adds it to the library with no payment, then it reads',
      (tester) async {
    final api = FakeApi([book('a', extra: {'ebook_free': true})]);
    await open(tester, api);
    await tester.tap(find.text('Get'));
    await settle(tester);
    // Straight to the library: no confirmation, address sheet or checkout
    expect(api.posts, ['/ebook-orders/claim-free']);
    expect(find.text('Added to your library. Tap Read to open it.'),
        findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Read'), findsOneWidget);
    expect(find.text('Get'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a refusal from the server is shown, nothing is added',
      (tester) async {
    final api = FakeApi([book('a', extra: {'ebook_free': true})],
        claimStatus: 400, claimMessage: 'This e-book is not free');
    await open(tester, api);
    await tester.tap(find.text('Get'));
    await settle(tester);
    expect(find.text('This e-book is not free'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Get'), findsOneWidget);
    expect(find.text('Read'), findsNothing);
  });

  testWidgets('the details sheet: Free and Get it free', (tester) async {
    final api = FakeApi([book('a', extra: {'ebook_free': true})]);
    await open(tester, api);
    await tester.tap(find.textContaining('Biomedical'));
    await tester.pumpAndSettle();
    expect(find.text('Get it free'), findsOneWidget);
    expect(find.text('Buy Now'), findsNothing);
    expect(find.text('25% OFF'), findsNothing);
    await tester.tap(find.text('Get it free'));
    await settle(tester);
    expect(api.posts, ['/ebook-orders/claim-free']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('from the end of a free sample: the sample knows, Get adds it',
      (tester) async {
    final api =
        FakeApi([book('a', extra: {'ebook_free': true, 'has_sample': true})]);
    await open(tester, api);
    await tester.tap(find.text('Read free sample'));
    await tester.pumpAndSettle();
    expect(sampleQuery, contains('free=1'));
    answer = EbookSampleScreen.buyResult;
    await tester.tap(find.text('the sample'));
    await settle(tester);
    expect(api.posts, ['/ebook-orders/claim-free']);
  });

  testWidgets('the end of a free sample offers Get it free', (tester) async {
    Future<void> pumpEnd({required bool free}) => tester.pumpWidget(
        MaterialApp(
            home: SampleEndView(
                title: 'A book',
                dark: false,
                free: free,
                isIOS: false,
                onBuy: () {},
                onBack: () {},
                onClose: () {})));
    await pumpEnd(free: true);
    expect(find.text('Get it free'), findsOneWidget);
    await pumpEnd(free: false);
    expect(find.text('Buy Now'), findsOneWidget);
  });
}
