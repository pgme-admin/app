import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/display_format.dart';
import 'package:pgme/core/widgets/skeletons.dart';
import 'package:pgme/core/widgets/state_views.dart';
import 'package:pgme/core/widgets/tappable.dart';

/// The shared loading, empty and error states, the touch-target helper and
/// the price and date formats (appux, round 5).

Widget _host(Widget child, {double width = 360, double textScale = 1, bool dark = false}) {
  return MediaQuery(
    data: MediaQueryData(size: Size(width, 780), textScaler: TextScaler.linear(textScale)),
    child: MaterialApp(
      theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
      home: Scaffold(body: child),
    ),
  );
}

Future<void> _sized(WidgetTester tester, double width, {double height = 780}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  group('formatInr', () {
    test('Indian grouping', () {
      expect(formatInr(0), '₹0');
      expect(formatInr(999), '₹999');
      expect(formatInr(1000), '₹1,000');
      expect(formatInr(12500), '₹12,500');
      expect(formatInr(100000), '₹1,00,000');
      expect(formatInr(1234567), '₹12,34,567');
      expect(formatInr(123456789), '₹12,34,56,789');
    });

    test('decimals only when there are paise', () {
      expect(formatInr(4999.0), '₹4,999');
      expect(formatInr(499.5), '₹499.50');
      expect(formatInr(1499.999), '₹1,500');
      expect(formatInr(-500), '-₹500');
    });

    test('groupIndian', () {
      expect(groupIndian(5), '5');
      expect(groupIndian(12345), '12,345');
      expect(groupIndian(-1234567), '-12,34,567');
    });
  });

  group('IST dates', () {
    test('a UTC instant reads as India time', () {
      // 09:30 UTC is 15:00 IST.
      final t = DateTime.utc(2027, 3, 12, 9, 30);
      expect(formatIstDate(t), '12 Mar 2027');
      expect(formatIstTime(t), '3:00 PM');
      expect(formatIstDateTime(t), '12 Mar 2027, 3:00 PM');
      expect(formatIstDayMonth(t), '12 Mar');
    });

    test('late UTC evening is the next day in India', () {
      final t = DateTime.utc(2026, 12, 31, 20, 0); // 01:30 IST on 1 Jan
      expect(formatIstDate(t), '1 Jan 2027');
      expect(formatIstTime(t), '1:30 AM');
    });

    test('today and tomorrow', () {
      final now = DateTime.utc(2027, 3, 12, 4, 0); // 09:30 IST
      expect(formatIstRelativeDateTime(DateTime.utc(2027, 3, 12, 12, 30), now: now),
          'Today, 6:00 PM');
      expect(formatIstRelativeDateTime(DateTime.utc(2027, 3, 13, 3, 30), now: now),
          'Tomorrow, 9:00 AM');
      expect(formatIstRelativeDateTime(DateTime.utc(2027, 3, 20, 3, 30), now: now),
          '20 Mar 2027, 9:00 AM');
    });

    test('ranges', () {
      expect(formatIstDateRange(DateTime.utc(2027, 3, 12, 4), DateTime.utc(2027, 3, 14, 4)),
          '12–14 Mar 2027');
      expect(formatIstDateRange(DateTime.utc(2027, 3, 28, 4), DateTime.utc(2027, 4, 2, 4)),
          '28 Mar – 2 Apr 2027');
      expect(formatIstDateRange(DateTime.utc(2026, 12, 28, 4), DateTime.utc(2027, 1, 2, 4)),
          '28 Dec 2026 – 2 Jan 2027');
      expect(formatIstDateRange(DateTime.utc(2027, 3, 12, 4), DateTime.utc(2027, 3, 12, 10)),
          '12 Mar 2027');
    });

    test('parseApiDate', () {
      expect(parseApiDate(null), isNull);
      expect(parseApiDate(''), isNull);
      expect(parseApiDate('not a date'), isNull);
      expect(parseApiDate('2027-03-12T09:30:00.000Z'), DateTime.utc(2027, 3, 12, 9, 30));
    });
  });

  group('friendlyErrorMessage', () {
    test('keeps sentences, drops prefixes and developer text', () {
      expect(friendlyErrorMessage(Exception('Failed to load workshops')),
          'Failed to load workshops');
      expect(friendlyErrorMessage('Exception: Exception: Server error.'), 'Server error.');
      expect(friendlyErrorMessage("type 'Null' is not a subtype of type 'String'"),
          'Something went wrong. Please try again.');
      expect(friendlyErrorMessage('DioException [connection error]: boom'),
          'Something went wrong. Please try again.');
      expect(friendlyErrorMessage(null), 'Something went wrong. Please try again.');
      expect(friendlyErrorMessage('  '), 'Something went wrong. Please try again.');
    });
  });

  group('AppEmptyState', () {
    testWidgets('says what it is and offers the one action', (tester) async {
      var tapped = 0;
      await tester.pumpWidget(_host(AppEmptyState(
        icon: Icons.notifications_none,
        title: 'No notifications yet',
        message: 'Class reminders and updates will show up here.',
        actionLabel: 'Browse courses',
        onAction: () => tapped++,
      )));
      expect(find.text('No notifications yet'), findsOneWidget);
      expect(find.text('Class reminders and updates will show up here.'), findsOneWidget);
      await tester.tap(find.text('Browse courses'));
      expect(tapped, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('scrollable version works under pull to refresh', (tester) async {
      var refreshed = false;
      await tester.pumpWidget(_host(RefreshIndicator(
        onRefresh: () async => refreshed = true,
        child: const AppEmptyState(icon: Icons.inbox, title: 'Nothing here', scrollable: true),
      )));
      await tester.fling(find.text('Nothing here'), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(refreshed, isTrue);
    });

    testWidgets('fits 320 px at font scale 1.3 with long copy', (tester) async {
      await _sized(tester, 320, height: 568);
      await tester.pumpWidget(_host(
        AppEmptyState(
          icon: Icons.inbox,
          title: 'No downloaded lectures on this phone yet ' * 2,
          message: 'Lectures you download for offline viewing will appear here. ' * 3,
          actionLabel: 'Browse your courses and lectures',
          onAction: () {},
        ),
        width: 320,
        textScale: 1.3,
      ));
      expect(tester.takeException(), isNull);
    });
  });

  group('AppErrorState', () {
    testWidgets('plain sentence, Retry calls back, optional way out', (tester) async {
      var retries = 0;
      var back = 0;
      await tester.pumpWidget(_host(AppErrorState(
        message: 'Server error. Please try again later.',
        onRetry: () => retries++,
        secondaryLabel: 'Go back',
        onSecondary: () => back++,
      )));
      expect(find.text('Server error. Please try again later.'), findsOneWidget);
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.tap(find.text('Go back'));
      expect(retries, 1);
      expect(back, 1);
    });

    testWidgets('connection problems show the offline icon', (tester) async {
      await tester.pumpWidget(_host(AppErrorState(
        message: 'No internet connection. Please check your network.',
        onRetry: () {},
      )));
      expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);
    });

    testWidgets('fits 320 px at font scale 1.3, light and dark', (tester) async {
      await _sized(tester, 320, height: 568);
      for (final dark in [false, true]) {
        await tester.pumpWidget(_host(
          AppErrorState(
            title: "Couldn't load your sessions",
            message: "You're offline or we couldn't reach the server. Please check your connection and try again.",
            onRetry: () {},
            secondaryLabel: 'Go back',
            onSecondary: () {},
          ),
          width: 320,
          textScale: 1.3,
          dark: dark,
        ));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('refresh-failed banner keeps a Retry', (tester) async {
      var retries = 0;
      await _sized(tester, 320);
      await tester.pumpWidget(_host(
        Column(children: [
          RefreshFailedBanner(
            message: "Couldn't refresh. Showing what was loaded before.",
            onRetry: () => retries++,
          ),
        ]),
        width: 320,
        textScale: 1.3,
      ));
      await tester.tap(find.text('Retry'));
      expect(retries, 1);
      expect(tester.takeException(), isNull);
    });
  });

  group('skeletons', () {
    for (final width in [320.0, 390.0, 820.0]) {
      testWidgets('card, row and detail skeletons fit at $width px', (tester) async {
        await _sized(tester, width, height: 700);
        for (final skeleton in <Widget>[
          const SkeletonCardList(),
          const SkeletonRowList(),
          const SkeletonRowList(rowHeight: 88, circleLeading: true),
          SkeletonDetail(header: Container(height: 53, color: Colors.blue)),
        ]) {
          await tester.pumpWidget(_host(skeleton, width: width, textScale: 1.3));
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull, reason: '${skeleton.runtimeType} at $width');
        }
      });
    }

    testWidgets('screen readers hear one "Loading"', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(const SkeletonCardList()));
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('the detail skeleton keeps its header live', (tester) async {
      var back = 0;
      await tester.pumpWidget(_host(SkeletonDetail(
        header: TextButton(onPressed: () => back++, child: const Text('Back')),
      )));
      await tester.tap(find.text('Back'));
      expect(back, 1);
    });
  });

  group('Tappable', () {
    testWidgets('a 24 pt arrow takes taps 10 pt outside its edge', (tester) async {
      var taps = 0;
      await tester.pumpWidget(_host(Center(
        child: SizedBox(
          width: 200,
          height: 100,
          child: Center(
            child: HeaderBackButton(onTap: () => taps++, color: Colors.black),
          ),
        ),
      )));
      final box = tester.getRect(find.byType(HeaderBackButton));
      expect(box.size, const Size(24, 24)); // layout unchanged
      // Each tap stands alone: the back button ignores a second press within
      // AppBack.repeatGuard (a double tap must not close two screens), and
      // this test is about the 44 pt touch area, not that guard.
      AppBack.debugResetRepeatGuard();
      await tester.tapAt(box.center + const Offset(-20, 0));
      AppBack.debugResetRepeatGuard();
      await tester.tapAt(box.center + const Offset(0, 20));
      expect(taps, 2);
      AppBack.debugResetRepeatGuard();
      await tester.tapAt(box.center + const Offset(-30, 0)); // outside 44
      expect(taps, 2);
      AppBack.debugResetRepeatGuard();
    });

    testWidgets('icon-only controls have a label and a button role', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(Center(
        child: Tappable(
          onTap: () {},
          semanticLabel: 'Notifications',
          excludeChildSemantics: true,
          child: const Icon(Icons.notifications_outlined),
        ),
      )));
      expect(tester.getSemantics(find.bySemanticsLabel('Notifications')),
          isSemantics(isButton: true, label: 'Notifications'));
      handle.dispose();
    });

    testWidgets('dims while pressed and recovers', (tester) async {
      await tester.pumpWidget(_host(Center(
        child: Tappable(onTap: () {}, child: const SizedBox(width: 60, height: 60)),
      )));
      final gesture = await tester.startGesture(tester.getCenter(find.byType(Tappable)));
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity, lessThan(1));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity, 1);
    });

    testWidgets('disabled does nothing', (tester) async {
      await tester.pumpWidget(_host(const Center(
        child: Tappable(onTap: null, child: SizedBox(width: 60, height: 60)),
      )));
      await tester.tap(find.byType(Tappable));
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity, 1);
    });
  });
}
