// Round 6: every checkout (session, package, book, workshop) holds Back with
// the same PaymentBackGuard: "Leave payment?" while an order is set up or a
// payment confirmed, never a silent hold, never a trap; the question closes
// itself when the payment moves on; a confirmation that ends after the
// student left is reported in a SnackBar.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/widgets/app_back_button.dart';
import 'package:pgme/core/widgets/payment_back_guard.dart';
import 'package:pgme/features/books/providers/book_provider.dart';
import 'package:pgme/features/books/screens/book_confirm_screen.dart';
import 'package:pgme/features/purchase/screens/package_access_screen.dart';
import 'package:pgme/features/sessions/widgets/payment_back_guard.dart' as old_path;
import 'package:pgme/features/workshops/screens/workshop_details_screen.dart';

/// Each checkout and where its "nothing charged yet" text sends the student.
const _checkouts = <String, String>{
  'package access': 'this package',
  'book checkout': 'your cart',
  'workshop detail': 'this workshop',
};

/// Each checkout's server confirmation call.
const _verifyCalls = <String, String>{
  'package access': r'_dashboardService\.verifyPackagePayment\(',
  'book checkout': r'provider\.confirmSession\(',
  'workshop detail': r'_workshopService\.confirmSession\(',
};

/// Each checkout's widget, whose static afterLeavingText holds its words.
const _screens = <String, String>{
  'package access': 'PackageAccessScreen',
  'book checkout': 'BookConfirmScreen',
  'workshop detail': 'WorkshopDetailsScreen',
};

/// Each checkout's SnackBar text after leaving, from the screen itself.
final _texts = <String, String Function(bool)>{
  'package access': (ok) => PackageAccessScreen.afterLeavingText(ok, 'Theory Gold'),
  'book checkout': BookConfirmScreen.afterLeavingText,
  'workshop detail': (ok) => WorkshopDetailsScreen.afterLeavingText(ok, 'Ortho Workshop'),
};

const _files = <String, String>{
  'package access': 'lib/features/purchase/screens/package_access_screen.dart',
  'book checkout': 'lib/features/books/screens/book_confirm_screen.dart',
  'workshop detail': 'lib/features/workshops/screens/workshop_details_screen.dart',
};

/// A first page with the checkout pushed on top as an iOS-style route (the
/// one with the edge swipe), its guard driven by [busy] and [confirming].
class _Host extends StatefulWidget {
  const _Host({required this.guardKey, required this.place});
  final GlobalKey<PaymentBackGuardState> guardKey;
  final String place;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool busy = true;
  bool confirming = false;
  ModalRoute<Object?>? payRoute;

  void set({bool? busy, bool? confirming}) => setState(() {
        this.busy = busy ?? this.busy;
        this.confirming = confirming ?? this.confirming;
      });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(CupertinoPageRoute<void>(
                builder: (context) => _CheckoutPage(host: this),
              )),
              child: const Text('first page'),
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckoutPage extends StatefulWidget {
  const _CheckoutPage({required this.host});
  final _HostState host;

  @override
  State<_CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<_CheckoutPage> {
  void refresh() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final host = widget.host;
    host.payRoute = ModalRoute.of(context);
    return PaymentBackGuard(
      key: host.widget.guardKey,
      busy: host.busy,
      confirming: host.confirming,
      startingText: PaymentBackGuard.startingMessageFor(host.widget.place),
      child: const Scaffold(body: Center(child: AppBackButton())),
    );
  }
}

/// Answers every request with an empty success, so screens load.
class _Server implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    return ResponseBody.fromString(
      jsonEncode({'success': true, 'data': <String, dynamic>{}}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUp(AppBack.debugResetRepeatGuard);

  group('the shared guard', () {
    test('one widget, in core, still reachable from the sessions import', () {
      expect(old_path.PaymentBackGuard, PaymentBackGuard);
      expect(PaymentBackGuard.startingMessage,
          PaymentBackGuard.startingMessageFor('this session'),
          reason: "session detail's text is unchanged");
    });

    test('each checkout says where to start again; none says "session"', () {
      for (final place in _checkouts.values) {
        final text = PaymentBackGuard.startingMessageFor(place);
        expect(text, contains('nothing has been charged'));
        expect(text, contains('from $place later'));
        expect(text, isNot(contains('session')));
      }
    });

    testWidgets('tellAfterLeaving shows the result for 8 seconds', (tester) async {
      final key = GlobalKey<ScaffoldMessengerState>();
      await tester.pumpWidget(MaterialApp(
          scaffoldMessengerKey: key, home: const Scaffold(body: SizedBox())));
      PaymentBackGuard.tellAfterLeaving(key.currentState, 'Payment confirmed.');
      await tester.pump();
      expect(find.text('Payment confirmed.'), findsOneWidget);
      final bar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(bar.duration, const Duration(seconds: 8));
      PaymentBackGuard.tellAfterLeaving(null, 'nowhere'); // no messenger: no-op
      await tester.pump(const Duration(seconds: 9));
      await tester.pumpAndSettle();
    });
  });

  for (final entry in _checkouts.entries) {
    final name = entry.key;
    final place = entry.value;
    group(name, () {
      late GlobalKey<PaymentBackGuardState> guardKey;

      Future<_HostState> open(WidgetTester tester) async {
        guardKey = GlobalKey<PaymentBackGuardState>();
        await tester.pumpWidget(_Host(guardKey: guardKey, place: place));
        await tester.tap(find.text('first page'));
        await tester.pumpAndSettle();
        expect(find.byType(AppBackButton), findsOneWidget);
        return tester.state<_HostState>(find.byType(_Host));
      }

      Future<void> rebuild(WidgetTester tester) async {
        tester.state<_CheckoutPageState>(find.byType(_CheckoutPage)).refresh();
        await tester.pump();
      }

      testWidgets('order being set up: Back asks, with this checkout\'s words; '
          'Stay stays, Leave goes', (tester) async {
        await open(tester);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Leave payment?'), findsOneWidget);
        expect(find.text(PaymentBackGuard.startingMessageFor(place)), findsOneWidget);
        await tester.tap(find.text('Stay'));
        await tester.pumpAndSettle();
        expect(find.byType(AppBackButton), findsOneWidget);

        // The on-screen back asks the same question.
        await tester.tap(find.byType(AppBackButton));
        await tester.pumpAndSettle();
        expect(find.text('Leave payment?'), findsOneWidget);
        await tester.tap(find.text('Leave'));
        await tester.pumpAndSettle();
        expect(find.text('first page'), findsOneWidget, reason: 'never trapped');
      });

      testWidgets('payment being confirmed: the question says it went through',
          (tester) async {
        final host = await open(tester);
        host.set(confirming: true);
        await tester.pump();
        await rebuild(tester);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text(PaymentBackGuard.confirmingMessage), findsOneWidget);
        await tester.tap(find.text('Stay'));
        await tester.pumpAndSettle();
      });

      testWidgets('the question closes itself when the payment moves on',
          (tester) async {
        await open(tester);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        guardKey.currentState!.closeQuestion();
        await tester.pumpAndSettle();
        expect(find.text('Leave payment?'), findsNothing);
        expect(find.byType(AppBackButton), findsOneWidget,
            reason: 'closing the question is not leaving');
      });

      testWidgets('iOS swipe is off while busy, on again after', (tester) async {
        final host = await open(tester);
        expect(host.payRoute!.popGestureEnabled, isFalse);
        host.set(busy: false);
        await tester.pump();
        await rebuild(tester);
        expect(host.payRoute!.popGestureEnabled, isTrue);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Leave payment?'), findsNothing);
        expect(find.text('first page'), findsOneWidget);
      });

      test('its purchase flow drives the guard in the right order', () {
        // Line endings as on any checkout (the repo's 18 Dec clean-up
        // saved some screens with Windows line endings).
        final source = File(_files[name]!).readAsStringSync().replaceAll('\r\n', '\n');
        expect(source, contains('PaymentBackGuard('));
        expect(source, contains("startingText: PaymentBackGuard.startingMessageFor('$place')"));
        expect(RegExp(r'PopScope\(\s*canPop: !_(isProcessing|isLoading|isPurchasing)')
            .hasMatch(source), isFalse, reason: 'no silent hold left');

        final paymentPage = source.contains('openPaymentPage(')
            ? source.indexOf('await openPaymentPage(')
            : source.indexOf('push<GatewayResponse>(');
        final closeBefore = source.lastIndexOf('closeQuestion()', paymentPage);
        expect(paymentPage, greaterThan(0));
        expect(closeBefore, greaterThan(source.lastIndexOf('= true);', paymentPage)),
            reason: 'the question closes just before the payment page opens');

        // Verified through confirmPaid, once, with nothing that skips it when
        // the page has gone while the payment page was open.
        final confirm = source.indexOf('PaymentBackGuard.confirmPaid(');
        expect(confirm, greaterThan(paymentPage));
        expect('PaymentBackGuard.confirmPaid('.allMatches(source), hasLength(1));
        final verifyCall = RegExp(_verifyCalls[name]!);
        expect(verifyCall.allMatches(source), hasLength(1),
            reason: 'the server is asked to confirm in one place only');
        final call = verifyCall.firstMatch(source)!.start;
        expect(call, greaterThan(confirm));
        expect(call, lessThan(source.indexOf('onScreen:', confirm)),
            reason: 'the verify call is the one confirmPaid runs');
        final between = source.substring(paymentPage, confirm);
        expect(RegExp(r'result != null && mounted|result == null \|\| !mounted|if \(!mounted\) return')
            .hasMatch(between), isFalse,
            reason: 'a gone page no longer skips verification');
        final args = source.substring(confirm, source.indexOf(');', source.indexOf('guard:', confirm)));
        expect(args, contains('onScreen: () => mounted'));
        expect(args, contains('messenger: messenger'));
        expect(args, contains('${_screens[name]}.afterLeavingText'));
        expect(args, contains('guard: () => _paymentGuard.currentState'));
        expect(source.indexOf('if (verification == null) return;', confirm), greaterThan(confirm),
            reason: 'nothing on-screen runs once the page has gone');
        final messenger = source.lastIndexOf('ScaffoldMessenger.maybeOf(context)', paymentPage);
        expect(messenger, greaterThan(0), reason: 'messenger kept while mounted');
        expect(source.indexOf('_confirmingPayment = false;\n', confirm), greaterThan(confirm),
            reason: 'confirming is reset at the end (finally)');
      });

      Future<GlobalKey<ScaffoldMessengerState>> pumpMessenger(WidgetTester tester) async {
        final key = GlobalKey<ScaffoldMessengerState>();
        await tester.pumpWidget(MaterialApp(
            scaffoldMessengerKey: key, home: const Scaffold(body: SizedBox())));
        return key;
      }

      Future<void> drain(WidgetTester tester) async {
        await tester.pump(const Duration(seconds: 9));
        await tester.pumpAndSettle();
      }

      testWidgets('page gone: verification still runs once, SnackBar reports',
          (tester) async {
        final key = await pumpMessenger(tester);
        var calls = 0;
        var refreshed = 0;
        final answer = await PaymentBackGuard.confirmPaid<bool>(
          verify: () async {
            calls++;
            return true;
          },
          confirmed: (ok) => ok,
          onScreen: () => false, // the checkout was replaced meanwhile
          messenger: key.currentState,
          afterLeavingText: _texts[name]!,
          onConfirmedAfterLeaving: () => refreshed++,
        );
        await tester.pump();
        expect(answer, isNull, reason: 'nothing on-screen runs');
        expect(calls, 1);
        expect(refreshed, 1);
        expect(find.text(_texts[name]!(true)), findsOneWidget);
        expect(_texts[name]!(true), contains('Payment confirmed'));
        await drain(tester);
      });

      testWidgets('page gone and the server refuses or fails: still reported once',
          (tester) async {
        final key = await pumpMessenger(tester);
        var calls = 0;
        await PaymentBackGuard.confirmPaid<bool>(
          verify: () async {
            calls++;
            return false;
          },
          confirmed: (ok) => ok,
          onScreen: () => false,
          messenger: key.currentState,
          afterLeavingText: _texts[name]!,
        );
        await tester.pump();
        expect(calls, 1);
        expect(find.text(_texts[name]!(false)), findsOneWidget);
        await drain(tester);

        calls = 0;
        final answer = await PaymentBackGuard.confirmPaid<bool>(
          verify: () async {
            calls++;
            throw Exception('network');
          },
          confirmed: (ok) => ok,
          onScreen: () => false,
          messenger: key.currentState,
          afterLeavingText: _texts[name]!,
        );
        await tester.pump();
        expect(answer, isNull, reason: 'no error escapes once the page is gone');
        expect(calls, 1);
        expect(find.text(_texts[name]!(false)), findsOneWidget);
        await drain(tester);
      });

      testWidgets('still on screen: one verification, the answer goes to the screen, '
          'no SnackBar, and an open question closes', (tester) async {
        final host = await open(tester);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Leave payment?'), findsOneWidget);
        var calls = 0;
        final answer = await PaymentBackGuard.confirmPaid<bool>(
          verify: () async {
            calls++;
            return true;
          },
          confirmed: (ok) => ok,
          onScreen: () => true,
          messenger: null,
          afterLeavingText: _texts[name]!,
          guard: () => guardKey.currentState,
        );
        await tester.pumpAndSettle();
        expect(answer, isTrue);
        expect(calls, 1);
        expect(find.text('Leave payment?'), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        expect(host.mounted, isTrue);
      });
    });
  }

  group('the real screens sit in the guard, open while no payment runs', () {
    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
              (call) async => call.method == 'readAll' ? <String, String>{} : null);
      SharedPreferences.setMockInitialValues({});
      ApiService().dio.httpClientAdapter = _Server();
    });

    Future<void> pump(WidgetTester tester, Widget screen) async {
      final router = GoRouter(initialLocation: '/checkout', routes: [
        GoRoute(path: '/home', builder: (_, __) => const Scaffold(body: Text('home'))),
        GoRoute(path: '/checkout', builder: (_, __) => screen),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(create: (_) => BookProvider()),
        ],
        child: MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    void expectGuard(WidgetTester tester, String place) {
      final guard = tester.widget<PaymentBackGuard>(find.byType(PaymentBackGuard));
      expect(guard.busy, isFalse);
      expect(guard.confirming, isFalse);
      expect(guard.startingText, PaymentBackGuard.startingMessageFor(place));
    }

    testWidgets('workshop detail', (tester) async {
      await pump(tester, const WorkshopDetailsScreen(workshopId: 'w1'));
      expectGuard(tester, 'this workshop');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('book checkout', (tester) async {
      await pump(tester, const BookConfirmScreen());
      expectGuard(tester, 'your cart');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
