// Tapping an in-app notification banner while the app is running opens its
// screen on top of the one on show (Back returns there), and never stacks
// the screen already on top a second time.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pgme/core/routes/deep_links.dart';
import 'package:pgme/core/services/push_notification_service.dart';

const _session = '0123456789abcdef01234567';

void main() {
  group('decideBannerLink', () {
    test('another screen: opened on top', () {
      expect(decideBannerLink('/session/$_session', '/notifications'),
          BannerLinkAction.push);
    });

    test('the screen already on top: nothing stacks', () {
      expect(decideBannerLink('/session/$_session', '/session/$_session'),
          BannerLinkAction.none);
      expect(
          decideBannerLink('/session/$_session?a=1&b=2',
              '/session/$_session?b=2&a=1'),
          BannerLinkAction.none,
          reason: 'same details in another order');
    });

    test('the same screen with other details: swapped, not stacked', () {
      expect(decideBannerLink('/session/$_session?join=1', '/session/$_session'),
          BannerLinkAction.replaceTop);
    });

    test('Home: goes Home rather than stacking a second one', () {
      expect(decideBannerLink('/home', '/session/$_session'),
          BannerLinkAction.goHome);
    });

    test('signed out or onboarding: kept until Home', () {
      expect(decideBannerLink('/session/$_session', '/login', canOpen: false),
          BannerLinkAction.hold);
    });

    test('nothing usable: nothing happens', () {
      expect(decideBannerLink('', '/home'), BannerLinkAction.none);
    });
  });

  group('openBannerLink', () {
    late GoRouter router;

    Future<void> pumpApp(WidgetTester tester) async {
      Widget screen(String name) => Scaffold(body: Text(name));
      router = GoRouter(initialLocation: '/home', routes: [
        GoRoute(path: '/home', builder: (_, __) => screen('home')),
        GoRoute(path: '/notifications', builder: (_, __) => screen('notifications')),
        GoRoute(
          path: '/session/:id',
          builder: (_, state) => screen(
              'session ${state.uri.queryParameters['join'] == '1' ? 'join' : 'view'}'),
        ),
      ]);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      router.push('/notifications');
      await tester.pumpAndSettle();
    }

    BuildContext ctx(WidgetTester tester) =>
        tester.element(find.byType(Navigator).first);

    int depth() => router.routerDelegate.currentConfiguration.matches.length;

    Future<void> back(WidgetTester tester) async {
      router.pop();
      await tester.pumpAndSettle();
    }

    testWidgets('opens on top of the screen on show; Back returns there',
        (tester) async {
      await pumpApp(tester);

      openBannerLink(ctx(tester), '/session/$_session');
      await tester.pumpAndSettle();
      expect(find.text('session view'), findsOneWidget);

      await back(tester);
      expect(find.text('notifications'), findsOneWidget,
          reason: 'used to land on Home: go() replaced the stack');
    });

    testWidgets('a second banner for the screen on top does not stack it',
        (tester) async {
      await pumpApp(tester);
      openBannerLink(ctx(tester), '/session/$_session');
      await tester.pumpAndSettle();
      final shown = depth();

      openBannerLink(ctx(tester), '/session/$_session');
      await tester.pumpAndSettle();
      expect(depth(), shown);

      // Same screen, other details: swapped in place.
      openBannerLink(ctx(tester), '/session/$_session?join=1');
      await tester.pumpAndSettle();
      expect(find.text('session join'), findsOneWidget);
      expect(depth(), shown);

      await back(tester);
      expect(find.text('notifications'), findsOneWidget);
    });

    testWidgets('a web link to an app screen opens that screen on top',
        (tester) async {
      await pumpApp(tester);

      openBannerLink(ctx(tester), 'https://pgmeessentials.com/sessions/$_session');
      await tester.pumpAndSettle();
      expect(find.text('session view'), findsOneWidget);

      await back(tester);
      expect(find.text('notifications'), findsOneWidget);
    });

    testWidgets('inside the tab shell: the pushed screen is the one on top',
        (tester) async {
      Widget screen(String name) => Scaffold(body: Text(name));
      router = GoRouter(initialLocation: '/home', routes: [
        ShellRoute(
          builder: (_, __, child) => child,
          routes: [
            GoRoute(path: '/home', builder: (_, __) => screen('home')),
            GoRoute(path: '/session/:id', builder: (_, __) => screen('session')),
          ],
        ),
      ]);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      router.push('/session/$_session');
      await tester.pumpAndSettle();
      expect(topLocation(router.routerDelegate.currentConfiguration),
          '/session/$_session');
      final shown = router.routerDelegate.currentConfiguration.matches.length;

      openBannerLink(ctx(tester), '/session/$_session');
      await tester.pumpAndSettle();

      await back(tester);
      expect(find.text('home'), findsOneWidget,
          reason: 'one Back: the session page was not stacked twice');
      expect(shown, greaterThan(0));
    });

    tearDown(DeepLinkPending.clear);
  });
}
