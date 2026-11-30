// One back navigation (round 6): the shared back button, Android's Back and
// the iOS edge swipe end up in the same place on every kind of screen.

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pgme/core/routes/app_page.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/widgets/app_back_button.dart';
import 'package:pgme/core/widgets/payment_back_guard.dart';
import 'package:pgme/core/widgets/screen_title_bar.dart';
import 'package:pgme/core/widgets/shell_back_handler.dart';

/// A screen with the shared back button and its name.
Widget _screen(String name, {VoidCallback? onBack}) => Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppBackButton(onPressed: onBack),
            Text(name),
          ],
        ),
      ),
    );

GoRoute _route(String path, Widget child,
        {AloneBack aloneBack = AloneBack.none, bool iosSwipeBack = true}) =>
    GoRoute(
      path: path,
      pageBuilder: (context, state) => AppPage<Object?>(
        key: state.pageKey,
        child: child,
        aloneBack: aloneBack,
        iosSwipeBack: iosSwipeBack,
      ),
    );

Future<GoRouter> _pump(WidgetTester tester, GoRouter router) async {
  await tester.pumpWidget(MaterialApp.router(
    theme: AppTheme.lightTheme,
    routerConfig: router,
  ));
  await tester.pumpAndSettle();
  return router;
}

String _path(GoRouter router) =>
    router.routerDelegate.currentConfiguration.uri.path;

/// Android's Back (button, gesture or predictive back all arrive this way).
Future<void> _systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<void> _tapBack(WidgetTester tester) async {
  await tester.tap(find.byType(AppBackButton));
  await tester.pumpAndSettle();
}

void main() {
  setUp(AppBack.debugResetRepeatGuard);

  group('the back button with nothing under the screen', () {
    testWidgets('goes Home instead of doing nothing', (tester) async {
      final router = await _pump(
          tester,
          GoRouter(initialLocation: '/notifications', routes: [
            _route('/home', const Scaffold(body: Text('home'))),
            _route('/notifications', _screen('notifications')),
          ]));
      expect(find.text('notifications'), findsOneWidget);

      await _tapBack(tester);

      expect(_path(router), '/home');
      expect(find.text('home'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Android Back goes Home too (it used to close the app)',
        (tester) async {
      final router = await _pump(
          tester,
          GoRouter(initialLocation: '/success', routes: [
            _route('/home', const Scaffold(body: Text('home'))),
            _route('/success', _screen('success'), aloneBack: AloneBack.goRoot),
          ]));

      await _systemBack(tester);

      expect(_path(router), '/home');
    });

    testWidgets('a PopScope of the page still comes first', (tester) async {
      var steps = 0;
      final router = await _pump(
          tester,
          GoRouter(initialLocation: '/video', routes: [
            _route('/home', const Scaffold(body: Text('home'))),
            _route(
              '/video',
              PopScope(
                canPop: false,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop) steps++; // e.g. leave full screen first
                },
                child: _screen('video'),
              ),
              aloneBack: AloneBack.goRoot,
            ),
          ]));

      await _systemBack(tester);
      expect(steps, 1);
      expect(_path(router), '/video', reason: 'the page decided to stay');

      await _tapBack(tester);
      expect(steps, 2, reason: 'the button asks the same PopScope');
      expect(_path(router), '/video');
    });
  });

  group('the back button with a screen under it', () {
    testWidgets('closes this screen only', (tester) async {
      final router = await _pump(
          tester,
          GoRouter(initialLocation: '/home', routes: [
            _route('/home', _screen('home')),
            _route('/a', _screen('a')),
          ]));
      router.push('/a');
      await tester.pumpAndSettle();

      await _tapBack(tester);

      expect(find.text('home'), findsOneWidget);
      expect(find.text('a'), findsNothing);
    });

    testWidgets('a double tap closes one screen, not two', (tester) async {
      final router = await _pump(
          tester,
          GoRouter(initialLocation: '/home', routes: [
            _route('/home', _screen('home')),
            _route('/a', _screen('a')),
            _route('/b', _screen('b')),
          ]));
      router.push('/a');
      await tester.pumpAndSettle();
      router.push('/b');
      await tester.pumpAndSettle();

      // Both taps land on the same spot. While b slides away it lets touches
      // through to a, whose back button is right there.
      final spot = tester.getCenter(find.byType(AppBackButton));
      await tester.tapAt(spot);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tapAt(spot);
      await tester.pumpAndSettle();

      expect(find.text('a'), findsOneWidget);
      expect(find.text('home'), findsNothing);
    });

    testWidgets('two separate presses still go back twice', (tester) async {
      final router = await _pump(
          tester,
          GoRouter(initialLocation: '/home', routes: [
            _route('/home', _screen('home')),
            _route('/a', _screen('a')),
            _route('/b', _screen('b')),
          ]));
      router.push('/a');
      await tester.pumpAndSettle();
      router.push('/b');
      await tester.pumpAndSettle();

      await _tapBack(tester);
      AppBack.debugResetRepeatGuard(); // the student waited
      await _tapBack(tester);

      expect(find.text('home'), findsOneWidget);
    });
  });

  group('payment in progress (workshop detail)', () {
    // The workshop page: ScreenTitleBar(onBack: _goBack) inside
    // PaymentBackGuard(busy: _isPurchasing), with _goBack = AppBack.back.
    // Its old _goBack (context.pop()) skipped the guard and left mid-payment.
    testWidgets('title bar back and Android Back ask while paying',
        (tester) async {
      var busy = false;
      late StateSetter setBusy;
      final router = await _pump(
          tester,
          GoRouter(initialLocation: '/home', routes: [
            _route('/home', _screen('home')),
            _route(
              '/workshop',
              StatefulBuilder(builder: (context, setState) {
                setBusy = setState;
                return PaymentBackGuard(
                  busy: busy,
                  startingText: PaymentBackGuard.startingMessageFor('this workshop'),
                  child: Scaffold(
                    body: Column(children: [
                      ScreenTitleBar(
                        title: 'Workshop',
                        color: Colors.black,
                        onBack: () => AppBack.back(context),
                      ),
                    ]),
                  ),
                );
              }),
            ),
          ]));
      router.push('/workshop');
      await tester.pumpAndSettle();

      setBusy(() => busy = true); // "Register" tapped: order being created
      await tester.pump();
      await _tapBack(tester);
      expect(find.text('Leave payment?'), findsOneWidget, reason: 'button asks');
      await tester.tap(find.text('Stay'));
      await tester.pumpAndSettle();
      expect(find.text('Workshop'), findsOneWidget);
      await _systemBack(tester);
      expect(find.text('Leave payment?'), findsOneWidget, reason: 'Android asks');
      await tester.tap(find.text('Stay'));
      await tester.pumpAndSettle();
      expect(find.text('Workshop'), findsOneWidget);

      setBusy(() => busy = false); // confirmed
      await tester.pump();
      AppBack.debugResetRepeatGuard();
      await _tapBack(tester);
      expect(find.text('home'), findsOneWidget);
    });
  });

  group('unsaved input', () {
    testWidgets('button and Android Back ask first; Keep Editing stays',
        (tester) async {
      final router = await _pump(
          tester,
          GoRouter(initialLocation: '/home', routes: [
            _route('/home', _screen('home')),
            _route(
              '/edit',
              UnsavedChangesGuard(
                hasChanges: () => true,
                child: _screen('edit'),
              ),
            ),
          ]));
      router.push('/edit');
      await tester.pumpAndSettle();

      await _systemBack(tester);
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep Editing'));
      await tester.pumpAndSettle();
      expect(find.text('edit'), findsOneWidget);

      await _tapBack(tester);
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('nothing changed: leaves without asking', (tester) async {
      final router = await _pump(
          tester,
          GoRouter(initialLocation: '/home', routes: [
            _route('/home', _screen('home')),
            _route(
              '/edit',
              UnsavedChangesGuard(
                hasChanges: () => false,
                child: _screen('edit'),
              ),
            ),
          ]));
      router.push('/edit');
      await tester.pumpAndSettle();

      await _tapBack(tester);

      expect(find.text('Discard changes?'), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });
  });

  group('tabs (ShellBackHandler)', () {
    GoRouter shellRouter() {
      final shellKey = GlobalKey<NavigatorState>();
      return GoRouter(initialLocation: '/home', routes: [
        ShellRoute(
          navigatorKey: shellKey,
          builder: (context, state, child) => ShellBackHandler(
            isHome: state.uri.path == '/home',
            shellNavigatorKey: shellKey,
            child: child,
          ),
          routes: [
            _route('/home', const Scaffold(body: Text('home'))),
            // A tab with a step of its own, like Theory and Practical.
            _route(
              '/theory',
              PopScope(
                canPop: false,
                onPopInvokedWithResult: (didPop, _) {
                  if (didPop) return;
                  _tabSteps++;
                  GoRouter.of(_tabContext!).go('/home');
                },
                child: Builder(builder: (context) {
                  _tabContext = context;
                  return _screen('theory');
                }),
              ),
            ),
            _route('/lecture', _screen('lecture')),
          ],
        ),
      ]);
    }

    testWidgets('Back on a tab other than Home asks the tab, then goes Home',
        (tester) async {
      _tabSteps = 0;
      final router = await _pump(tester, shellRouter());
      router.go('/theory');
      await tester.pumpAndSettle();

      await _systemBack(tester);

      expect(_tabSteps, 1, reason: "the tab's own PopScope ran");
      expect(_path(router), '/home');
    });

    testWidgets('Back on a page pushed over a tab closes that page',
        (tester) async {
      final router = await _pump(tester, shellRouter());
      router.go('/theory');
      await tester.pumpAndSettle();
      router.push('/lecture');
      await tester.pumpAndSettle();

      _tabSteps = 0;
      await _systemBack(tester);

      expect(find.text('theory'), findsOneWidget);
      expect(find.text('lecture'), findsNothing);
      expect(_tabSteps, 0, reason: 'the tab under the lecture was left alone');
    });
  });

  group('iOS edge swipe', () {
    testWidgets('a pushed screen swipes back; a reader does not',
        (tester) async {
      final router = await _pump(
          tester,
          GoRouter(initialLocation: '/home', routes: [
            _route('/home', _screen('home')),
            _route('/a', _screen('a')),
            _route('/reader', _screen('reader'), iosSwipeBack: false),
          ]));

      router.push('/a');
      await tester.pumpAndSettle();
      expect(ModalRoute.of(tester.element(find.text('a'))),
          isA<CupertinoRouteTransitionMixin<Object?>>());
      await tester.dragFrom(const Offset(5, 300), const Offset(500, 0));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);

      router.push('/reader');
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(5, 300), const Offset(500, 0));
      await tester.pumpAndSettle();
      expect(find.text('reader'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Android keeps its own transition (no Cupertino route)',
        (tester) async {
      final router = await _pump(
          tester,
          GoRouter(initialLocation: '/home', routes: [
            _route('/home', _screen('home')),
            _route('/a', _screen('a')),
          ]));
      router.push('/a');
      await tester.pumpAndSettle();
      expect(ModalRoute.of(tester.element(find.text('a'))),
          isNot(isA<CupertinoRouteTransitionMixin<Object?>>()));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  testWidgets('an AppBar\'s automatic back uses the same glyph',
      (tester) async {
    final router = await _pump(
        tester,
        GoRouter(initialLocation: '/home', routes: [
          _route('/home', const Scaffold(body: Text('home'))),
          _route('/plain', Scaffold(appBar: AppBar(title: const Text('plain')))),
        ]));
    router.push('/plain');
    await tester.pumpAndSettle();

    expect(find.byIcon(AppBackButton.glyph), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back), findsNothing);
  });

  testWidgets('look: one glyph, one size, 44 pt touch area, "Back" label',
      (tester) async {
    final handle = tester.ensureSemantics();
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 200,
            height: 100,
            child: Center(child: AppBackButton(onPressed: () => taps++)),
          ),
        ),
      ),
    ));
    final icon = tester.widget<Icon>(find.byIcon(AppBackButton.glyph));
    expect(icon.size, AppBackButton.glyphSize);
    expect(icon.color, AppColors.textPrimary);
    final box = tester.getRect(find.byType(AppBackButton));
    expect(box.size, const Size.square(AppBackButton.defaultBoxSize));
    expect(find.bySemanticsLabel('Back'), findsOneWidget);

    await tester.tapAt(box.center + const Offset(-21, 0)); // inside 44
    expect(taps, 1);
    AppBack.debugResetRepeatGuard();
    await tester.tapAt(box.center + const Offset(0, -21));
    expect(taps, 2);
    AppBack.debugResetRepeatGuard();
    await tester.tapAt(box.center + const Offset(0, 30)); // outside 44
    expect(taps, 2);
    handle.dispose();
  });
}

BuildContext? _tabContext;
var _tabSteps = 0;
