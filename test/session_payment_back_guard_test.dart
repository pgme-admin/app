// Round 6: the session page holds Back while a payment runs, asks "Leave
// payment?" instead of trapping the student, and turns the iOS swipe off.
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/widgets/app_back_button.dart';
import 'package:pgme/features/sessions/widgets/payment_back_guard.dart';

/// A first page with a "pay" page pushed on top as an iOS-style route (the
/// one with the edge swipe), whose guard is driven by [busy]/[confirming].
class _Host extends StatefulWidget {
  const _Host({required this.guardKey});
  final GlobalKey<PaymentBackGuardState> guardKey;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  final navKey = GlobalKey<NavigatorState>();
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
      navigatorKey: navKey,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(CupertinoPageRoute<void>(
                builder: (context) => _PayPage(host: this),
              )),
              child: const Text('first page'),
            ),
          ),
        ),
      ),
    );
  }
}

class _PayPage extends StatelessWidget {
  const _PayPage({required this.host});
  final _HostState host;

  @override
  Widget build(BuildContext context) {
    host.payRoute = ModalRoute.of(context);
    return _GuardedBody(host: host);
  }
}

/// Rebuilds with the host's flags (the host's setState rebuilds the app,
/// and this reads them again).
class _GuardedBody extends StatefulWidget {
  const _GuardedBody({required this.host});
  final _HostState host;

  @override
  State<_GuardedBody> createState() => _GuardedBodyState();
}

class _GuardedBodyState extends State<_GuardedBody> {
  void refresh() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final host = widget.host;
    return PaymentBackGuard(
      key: host.widget.guardKey,
      busy: host.busy,
      confirming: host.confirming,
      child: Scaffold(
        body: Center(
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => AppBack.back(context),
              child: const Text('on-screen back'),
            ),
          ),
        ),
      ),
    );
  }
}

void main() {
  late GlobalKey<PaymentBackGuardState> guardKey;

  setUp(() {
    guardKey = GlobalKey<PaymentBackGuardState>();
    AppBack.debugResetRepeatGuard();
  });

  Future<_HostState> openPayPage(WidgetTester tester) async {
    await tester.pumpWidget(_Host(guardKey: guardKey));
    await tester.tap(find.text('first page'));
    await tester.pumpAndSettle();
    expect(find.text('on-screen back'), findsOneWidget);
    return tester.state<_HostState>(find.byType(_Host));
  }

  Future<void> rebuildPayPage(WidgetTester tester) async {
    tester.state<_GuardedBodyState>(find.byType(_GuardedBody)).refresh();
    await tester.pump();
  }

  testWidgets('while paying: Android Back asks "Leave payment?"; Stay stays, Leave goes', (tester) async {
    await openPayPage(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Leave payment?'), findsOneWidget);
    expect(find.text(PaymentBackGuard.startingMessage), findsOneWidget);

    await tester.tap(find.text('Stay'));
    await tester.pumpAndSettle();
    expect(find.text('Leave payment?'), findsNothing);
    expect(find.text('on-screen back'), findsOneWidget, reason: 'Stay keeps the page');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(find.text('on-screen back'), findsNothing, reason: 'never trapped: Leave goes');
    expect(find.text('first page'), findsOneWidget);
  });

  testWidgets('the on-screen back asks too (it goes through the same guard)', (tester) async {
    await openPayPage(tester);
    await tester.tap(find.text('on-screen back'));
    await tester.pumpAndSettle();
    expect(find.text('Leave payment?'), findsOneWidget);
    expect(find.text('on-screen back'), findsOneWidget);
    await tester.tap(find.text('Stay'));
    await tester.pumpAndSettle();
  });

  testWidgets('iOS swipe-back is off while paying and back on after', (tester) async {
    final host = await openPayPage(tester);
    expect(host.payRoute!.popGestureEnabled, isFalse);
    host.set(busy: false);
    await tester.pump();
    await rebuildPayPage(tester);
    expect(host.payRoute!.popGestureEnabled, isTrue);
  });

  testWidgets('with no payment running, Back just closes the page', (tester) async {
    final host = await openPayPage(tester);
    host.set(busy: false);
    await tester.pump();
    await rebuildPayPage(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Leave payment?'), findsNothing);
    expect(find.text('first page'), findsOneWidget);
  });

  testWidgets('while confirming, the question says the payment went through', (tester) async {
    final host = await openPayPage(tester);
    host.set(confirming: true);
    await tester.pump();
    await rebuildPayPage(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(PaymentBackGuard.confirmingMessage), findsOneWidget);
    await tester.tap(find.text('Stay'));
    await tester.pumpAndSettle();
  });

  testWidgets('when the result arrives while asking, the question closes and the page stays', (tester) async {
    await openPayPage(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(guardKey.currentState!.isAsking, isTrue);

    guardKey.currentState!.closeQuestion();
    await tester.pumpAndSettle();
    expect(find.text('Leave payment?'), findsNothing);
    expect(guardKey.currentState!.isAsking, isFalse);
    expect(find.text('on-screen back'), findsOneWidget, reason: 'closing the question is not leaving');
    // Nothing to close any more: a no-op.
    guardKey.currentState!.closeQuestion();
    await tester.pumpAndSettle();
    expect(find.text('on-screen back'), findsOneWidget);
  });
}
