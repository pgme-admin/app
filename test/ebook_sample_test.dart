import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pgme/core/models/book_model.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/ebook_access_service.dart'
    show NoConnectionException;
import 'package:pgme/core/services/ebook_sample_service.dart';
import 'package:pgme/core/utils/reader_sample.dart';
import 'package:pgme/core/widgets/sample_widgets.dart';
import 'package:pgme/features/notes/screens/ebook_sample_screen.dart';
import 'package:provider/provider.dart';

const epubBytes = [0x50, 0x4b, 0x03, 0x04, 1, 2, 3, 4];
const pdfBytes = [0x25, 0x50, 0x44, 0x46, 0x2d, 0x31, 0x2e, 0x37];

class FakeSamples extends EbookSampleService {
  FakeSamples(this.dir);
  final Directory dir;
  final files = <File>[];
  int fetches = 0, downloads = 0;
  Object? fetchError;
  List<int> bytes = epubBytes;

  /// How many downloads fail with an expired link before one works.
  int expiredLinks = 0;
  DateTime? expiresAt;
  Completer<void>? hold;

  @override
  Future<EbookSample> fetch(String bookId) async {
    fetches++;
    await hold?.future;
    if (fetchError != null) throw fetchError!;
    return EbookSample(
        url: 'https://files.example/$fetches',
        format: 'epub',
        title: 'Biomedical Waste',
        expiresAt: expiresAt);
  }

  @override
  Future<File> download(EbookSample sample,
      {required String bookId,
      CancelToken? cancelToken,
      void Function(double progress)? onProgress}) async {
    downloads++;
    if (expiredLinks > 0) {
      expiredLinks--;
      throw const SampleLinkExpired();
    }
    final file = File('${dir.path}/$bookId-$downloads.sample')
      ..writeAsBytesSync(bytes);
    files.add(file);
    return file;
  }
}

void main() {
  late Directory dir;
  late FakeSamples samples;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pgme_sample_test');
    samples = FakeSamples(dir);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => dir.path);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  String? result;
  ReaderSample? shown;
  String? shownFormat;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
  }

  Future<void> open(WidgetTester tester) async {
    result = null;
    shown = null;
    shownFormat = null;
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body: TextButton(
            onPressed: () async {
              result = await context.push<String>('/sample') ?? 'closed';
            },
            child: const Text('Read free sample'),
          ),
        ),
      ),
      GoRoute(
        path: '/sample',
        builder: (_, __) => EbookSampleScreen(
          bookId: 'b1',
          title: 'From the card',
          service: samples,
          readerBuilder: (file, format, sample) {
            shown = sample;
            shownFormat = format;
            return Scaffold(body: Text('reading ${sample.bookId}'));
          },
        ),
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => ThemeProvider(),
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.tap(find.text('Read free sample'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('opens the sample in the reader', (tester) async {
    await open(tester);
    expect(find.text('reading b1'), findsOneWidget);
    expect(shownFormat, 'epub');
    expect(samples.fetches, 1);
  });

  testWidgets('while it opens: the title, the Sample marker, a spinner',
      (tester) async {
    samples.hold = Completer();
    await open(tester);
    expect(find.text('From the card'), findsOneWidget);
    expect(find.text('Sample'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    samples.hold!.complete();
    await settle(tester);
    expect(find.text('reading b1'), findsOneWidget);
  });

  testWidgets('the file itself decides which reader opens it', (tester) async {
    samples.bytes = pdfBytes;
    await open(tester);
    expect(shownFormat, 'pdf');
  });

  testWidgets('a file that is neither is refused, and removed', (tester) async {
    samples.bytes = '<html>error</html>'.codeUnits;
    await open(tester);
    expect(find.text('This sample could not be opened.'), findsOneWidget);
    expect(samples.files.single.existsSync(), isFalse);
  });

  testWidgets('offline: a clear message, and it opens once online',
      (tester) async {
    samples.fetchError = const NoConnectionException();
    await open(tester);
    expect(
        find.text(
            'You are offline. Connect to the internet to read this sample.'),
        findsOneWidget);
    samples.fetchError = null;
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('reading b1'), findsOneWidget);
  });

  testWidgets('an expired link: a new one is asked for', (tester) async {
    samples.expiredLinks = 1;
    await open(tester);
    expect(find.text('reading b1'), findsOneWidget);
    expect(samples.fetches, 2);
  });

  testWidgets('a link that keeps failing ends with a message, not a loop',
      (tester) async {
    samples.expiredLinks = 99;
    await open(tester);
    expect(find.text("Couldn't open this sample. Please try again."),
        findsOneWidget);
    expect(samples.fetches, 2);
  });

  testWidgets('a link already run out is replaced before downloading',
      (tester) async {
    samples.expiresAt = DateTime.now().subtract(const Duration(minutes: 1));
    await open(tester);
    expect(samples.fetches, 2);
    expect(samples.downloads, 1);
  });

  testWidgets('the sample is gone on the server: its message', (tester) async {
    samples.fetchError =
        const SampleException('This book has no free sample any more.');
    await open(tester);
    expect(find.text('This book has no free sample any more.'), findsOneWidget);
  });

  testWidgets('the last page offers what comes next; buy goes back to the list',
      (tester) async {
    await open(tester);
    expect(find.text('End of sample'), findsNothing);
    shown!.setAtEnd(true);
    await tester.pump();
    await tester.tap(find.text('End of sample'));
    await tester.pump();
    expect(
        find.text('You have reached the end of this sample'), findsOneWidget);
    expect(find.text('Biomedical Waste'), findsOneWidget);
    await tester.tap(find.text(ebookBuyLabel()));
    await tester.pumpAndSettle();
    expect(result, EbookSampleScreen.buyResult);
    expect(find.text('Read free sample'), findsOneWidget);
  });

  testWidgets('turning past the last page opens it too; back to the sample',
      (tester) async {
    await open(tester);
    shown!
      ..setAtEnd(true)
      ..goPastEnd();
    await tester.pump();
    expect(find.byType(SampleEndView), findsOneWidget);
    await tester.tap(find.text('Back to the sample'));
    await tester.pump();
    expect(find.byType(SampleEndView), findsNothing);
    expect(find.text('reading b1'), findsOneWidget);
    // Android back does the same.
    shown!.goPastEnd();
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(SampleEndView), findsNothing);
    expect(find.text('reading b1'), findsOneWidget);
    expect(result, isNull);
  });

  testWidgets('back from the last page goes back to reading it',
      (tester) async {
    await open(tester);
    shown!.setAtEnd(true);
    await tester.pump();
    shown!.setAtEnd(false);
    await tester.pump();
    expect(find.text('End of sample'), findsNothing);
  });

  testWidgets('closing deletes the temporary file', (tester) async {
    await open(tester);
    expect(samples.files.single.existsSync(), isTrue);
    shown!.goPastEnd();
    await tester.pump();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await settle(tester);
    expect(result, 'closed');
    expect(samples.files.single.existsSync(), isFalse);
  });

  testWidgets('closing while it downloads leaves nothing behind',
      (tester) async {
    samples.hold = Completer();
    await open(tester);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    samples.hold!.complete();
    await settle(tester);
    expect(samples.files.where((f) => f.existsSync()), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iOS words are the store words already used; never a price',
      (tester) async {
    expect(ebookBuyLabel(isIOS: true), 'View in Store');
    expect(ebookBuyLabel(isIOS: false), 'Buy Now');
    await tester.pumpWidget(MaterialApp(
        home: SampleEndView(
            title: 'Biomedical Waste',
            dark: true,
            isIOS: true,
            onBuy: () {},
            onBack: () {},
            onClose: () {})));
    expect(find.text('View in Store'), findsOneWidget);
    expect(find.textContaining('Buy'), findsNothing);
    expect(find.textContaining('₹'), findsNothing);
  });

  testWidgets('the end screen fits a small phone in landscape', (tester) async {
    tester.view.physicalSize = const Size(568, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: SampleEndView(
            title: 'A very long title ' * 8,
            dark: false,
            onBuy: () {},
            onBack: () {},
            onClose: () {})));
    expect(tester.takeException(), isNull);
  });

  group('link', () {
    test('reads what the server sends', () {
      final s = EbookSample.fromJson({
        'url': 'https://files.example/s.epub',
        'format': 'EPUB',
        'size_bytes': 120000,
        'expires_at': '2026-11-25T10:00:00.000Z',
        'title': 'Biomedical Waste',
      })!;
      expect(s.format, 'epub');
      expect(s.sizeBytes, 120000);
      expect(s.isExpired(DateTime.utc(2026, 11, 25, 9)), isFalse);
      expect(s.isExpired(DateTime.utc(2026, 11, 25, 10)), isTrue);
    });

    test('nothing to open without a web address', () {
      for (final raw in [
        null,
        <String, dynamic>{},
        {'url': ''},
        {'url': 5},
        {'url': 'file:///etc/passwd'},
        {'url': 'javascript:alert(1)'},
      ]) {
        expect(EbookSample.fromJson(raw), isNull, reason: '$raw');
      }
      // A link without a date never counts as expired.
      expect(
          EbookSample.fromJson({'url': 'https://x.example/a'})!
              .isExpired(DateTime.now()),
          isFalse);
    });

    test('what a failed request means', () {
      DioException failure(int? status, [Object? data]) => DioException(
            requestOptions: RequestOptions(path: '/books/b/sample'),
            type: status == null
                ? DioExceptionType.connectionError
                : DioExceptionType.badResponse,
            response: status == null
                ? null
                : Response(
                    requestOptions: RequestOptions(path: ''),
                    statusCode: status,
                    data: data),
          );
      expect(EbookSampleService.failureOf(failure(null)),
          isA<NoConnectionException>());
      expect('${EbookSampleService.failureOf(failure(404))}',
          'This book has no free sample any more.');
      expect(
          '${EbookSampleService.failureOf(failure(429, {
                'message': 'Too many sample requests.'
              }))}',
          'Too many sample requests.');
      expect(
          '${EbookSampleService.failureOf(failure(500, {'message': 'stack'}))}',
          "Couldn't open this sample. Please try again.");
    });
  });

  group('book', () {
    Map<String, dynamic> json([Map<String, dynamic> extra = const {}]) => {
          'book_id': 'b1',
          'title': 'T',
          'author': 'A',
          'price': 100,
          'ebook': true,
          ...extra,
        };

    test('has a sample only when the server says true', () {
      expect(BookModel.fromJson(json()).hasSample, isFalse);
      for (final odd in [null, false, 'true', 1]) {
        expect(BookModel.fromJson(json({'has_sample': odd})).hasSample, isFalse,
            reason: '$odd');
      }
      final b = BookModel.fromJson(
          json({'has_sample': true, 'sample_format': 'pdf'}));
      expect(b.hasSample, isTrue);
      expect(b.sampleFormat, 'pdf');
      expect(b.copyWith(title: 'x').hasSample, isTrue);
      expect(BookModel.fromJson(b.toJson()).hasSample, isTrue);
    });
  });

  test('a sample tells its end once, and nothing after it is closed', () {
    final sample = ReaderSample(bookId: 'b');
    var told = 0;
    sample.addListener(() => told++);
    sample
      ..setAtEnd(true)
      ..setAtEnd(true)
      ..goPastEnd()
      ..goPastEnd();
    expect(told, 2);
    sample.dispose();
    sample
      ..setAtEnd(false)
      ..goPastEnd();
  });
}
