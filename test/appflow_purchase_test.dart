// Round 5 (appflow): a package whose access ended is buyable again, the
// tester price at checkout, and fresh ownership after a re-purchase or a
// "reset to new buyer". Covers both app trees (Android: core/ + features/,
// iOS: core_ios/ + features_ios/).
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:pgme/core/models/gateway_models.dart';
import 'package:pgme/core/models/package_model.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/utils/purchase_display.dart';
import 'package:pgme/core_ios/models/package_model.dart' as ios;
import 'package:pgme/core_ios/providers/theme_provider.dart' as ios_theme;
import 'package:pgme/core_ios/services/api_service.dart' as ios_api;
import 'package:pgme/features/home/providers/dashboard_provider.dart';
import 'package:pgme/features/purchase/screens/all_packages_screen.dart';
import 'package:pgme/features/purchase/screens/package_access_screen.dart';
import 'package:pgme/features/purchase/widgets/checkout_payment_page.dart';
import 'package:pgme/features/purchase/widgets/purchase_states.dart';
import 'package:pgme/features_ios/home/providers/dashboard_provider.dart' as ios_dash;
import 'package:pgme/features_ios/purchase/screens/all_packages_screen.dart' as ios_screen;

/// A package as the student API sends it. [ended] adds the newer server's
/// previous-access fields; [revoked] is the older server's only signal.
Map<String, dynamic> packageJson(
  String id, {
  String name = 'Pathology Theory',
  String type = 'Theory',
  String slug = 'theory',
  bool owned = false,
  bool revoked = false,
  bool ended = false,
  String? endedAt,
}) =>
    {
      'package_id': id,
      'name': name,
      'subject_id': 's1',
      'package_type': type,
      'package_type_slug': slug,
      'description': 'Every topic, with notes.',
      'price': 4999,
      'original_price': 5999,
      'is_on_sale': false,
      'duration_days': 180,
      'features': ['Video lectures', 'Notes'],
      'display_order': 0,
      'is_purchased': owned,
      'access_revoked': revoked,
      if (ended) 'previous_access_ended': true,
      if (ended) 'previous_access_ended_at': endedAt,
      'expires_at': owned ? '2027-03-12T00:00:00.000Z' : null,
      'has_tiers': true,
      'tiers': [
        {'index': 0, 'name': '6 Months', 'duration_days': 180, 'price': 4999, 'original_price': 5999, 'effective_price': 4999, 'display_order': 0},
        {'index': 1, 'name': '12 Months', 'duration_days': 365, 'price': 7999, 'original_price': null, 'effective_price': 7999, 'display_order': 1},
      ],
      'starting_price': 4999,
      'current_tier_index': owned ? 0 : null,
      'current_tier_name': owned ? '6 Months' : null,
    };

/// The server, without a network. [packages] can be swapped between pumps
/// to play a purchase, a refund or an admin reset.
class FakeStore implements HttpClientAdapter {
  FakeStore(this.packages);
  List<Map<String, dynamic>> packages;
  int listCalls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = options.path;
    Object data = {};
    final series = RegExp(r'/packages/([^/]+)/series$').firstMatch(path);
    final details = RegExp(r'/packages/([^/]+)$').firstMatch(path);
    if (path.endsWith('/packages')) {
      listCalls++;
      data = {'packages': packages};
    } else if (series != null) {
      final p = packages.firstWhere((p) => p['package_id'] == series.group(1));
      data = {
        'is_purchased': p['is_purchased'],
        'access_revoked': p['access_revoked'],
        'previous_access_ended': p['previous_access_ended'] ?? false,
        'previous_access_ended_at': p['previous_access_ended_at'],
        'series': <dynamic>[],
      };
    } else if (details != null) {
      final p = packages.where((p) => p['package_id'] == details.group(1)).firstOrNull;
      if (p != null) {
        data = {
          ...p,
          'is_enrolled': p['is_purchased'],
          'bundled_packages': <dynamic>[],
          'current_tier': p['is_purchased'] == true
              ? {'tier_index': 0, 'tier_name': '6 Months', 'expires_at': '2027-03-12T00:00:00.000Z', 'days_remaining': 40, 'purchase_id': 'pu1'}
              : null,
        };
      }
    }
    return ResponseBody.fromString(jsonEncode({'success': true, 'data': data}), 200,
        headers: {
          Headers.contentTypeHeader: ['application/json']
        });
  }

  @override
  void close({bool force = false}) {}
}

/// Lets the fake network answer and the screen rebuild.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> pumpAndroid(
  WidgetTester tester,
  Widget screen, {
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => screen),
    GoRoute(path: '/all-packages', builder: (_, __) => const Scaffold(body: Text('all packages'))),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => ThemeProvider()),
      ChangeNotifierProvider(create: (_) => DashboardProvider()),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
    ),
  ));
  await settle(tester);
}

Future<void> pumpIos(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(routes: [GoRoute(path: '/', builder: (_, __) => screen)]);
  addTearDown(router.dispose);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => ios_theme.ThemeProvider()),
      ChangeNotifierProvider(create: (_) => ios_dash.DashboardProvider()),
    ],
    child: MaterialApp.router(routerConfig: router),
  ));
  await settle(tester);
}

/// No student ever reads the word "revoked".
void expectNoRevokedWording() {
  expect(find.textContaining(RegExp('revoked', caseSensitive: false)), findsNothing);
  expect(find.text('Access Revoked'), findsNothing);
}

void main() {
  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async => call.method == 'readAll' ? <String, String>{} : null);
  });

  group('wording helpers', () {
    test('rupees use Indian digit grouping everywhere', () {
      expect(formatRupees(0), '₹0');
      expect(formatRupees(1), '₹1');
      expect(formatRupees(999), '₹999');
      expect(formatRupees(12500), '₹12,500');
      expect(formatRupees(150000), '₹1,50,000');
      expect(formatRupees(12345678), '₹1,23,45,678');
      expect(formatRupees(5898.82), '₹5,898.82');
      expect(formatRupees(1.5), '₹1.50');
    });

    test('earlier access note: dated with the new fields, undated on an old server', () {
      expect(
        previousAccessNote(owned: false, previousAccessEnded: true, endedAt: '2026-11-12T10:00:00.000Z'),
        'Your earlier access to this package ended on 12 Nov 2026.',
      );
      expect(previousAccessNote(owned: false, accessRevoked: true),
          'Your earlier access to this package has ended.');
      expect(previousAccessNote(owned: false), isNull);
      // Bought again: the history is not mentioned any more.
      expect(previousAccessNote(owned: true, previousAccessEnded: true, endedAt: '2026-11-12'), isNull);
    });

    test('renewal note keeps the remaining days, in the web store words', () {
      expect(renewalNote(365, '2027-03-12T00:00:00.000Z'),
          'Adds 12 months after your current end date 12 Mar 2027, so you keep every day you have left.');
      expect(renewalNote(180, null),
          'Adds 6 months after your current plan ends, so you keep every day you have left.');
    });
  });

  group('package model, both trees', () {
    test('newer server: previous access fields are read', () {
      final json = packageJson('p1', ended: true, endedAt: '2026-11-12T10:00:00.000Z');
      final android = PackageModel.fromJson(json);
      final iosPkg = ios.PackageModel.fromJson(json);
      for (final p in [android.earlierAccessNote, iosPkg.earlierAccessNote]) {
        expect(p, 'Your earlier access to this package ended on 12 Nov 2026.');
      }
      expect(android.isPurchased, isFalse);
      expect(android.hadEarlierAccessEnded, isTrue);
      expect(iosPkg.isTheory, isTrue);
    });

    test('older server: only access_revoked, still buyable, undated note', () {
      final json = packageJson('p1', revoked: true);
      final android = PackageModel.fromJson(json);
      final iosPkg = ios.PackageModel.fromJson(json);
      expect(android.previousAccessEnded, isFalse);
      expect(android.previousAccessEndedAt, isNull);
      expect(android.earlierAccessNote, 'Your earlier access to this package has ended.');
      expect(iosPkg.earlierAccessNote, 'Your earlier access to this package has ended.');
    });

    test('odd values never break parsing', () {
      final json = packageJson('p1')
        ..['previous_access_ended'] = 'yes'
        ..['previous_access_ended_at'] = 12345;
      final android = PackageModel.fromJson(json);
      expect(android.previousAccessEnded, isFalse);
      expect(android.previousAccessEndedAt, isNull);
      expect(android.earlierAccessNote, isNull);
    });

    test('iOS reads the stable type slug, so "Combos" is a combo', () {
      final combo = ios.PackageModel.fromJson(packageJson('c1', type: 'Combos', slug: 'combo'));
      final oldServer = ios.PackageModel.fromJson(packageJson('c2', type: 'Combos', slug: '')..remove('package_type_slug'));
      expect(combo.isCombo, isTrue);
      expect(oldServer.isCombo, isTrue);
    });
  });

  group('tester price', () {
    Map<String, dynamic> order({bool test = false}) => {
          'payment_session_id': 'ps_1',
          'amount': test ? 1 : 5898.82,
          'base_amount': test ? 1 : 4999,
          'coupon_discount': 0,
          'currency': 'INR',
          'reference_number': 'PGME-PKG-1',
          'package': {'name': 'Pathology Theory', 'tier_name': '6 Months', 'tier_index': 0},
          'is_test': test,
          if (test) 'test_price': 1,
          if (test) 'list_amount': 4999,
        };

    test('read from a tester order, absent for a student and on an old server', () {
      final tester = GatewaySession.fromJson(order(test: true));
      expect(tester.testerPrice, isNotNull);
      expect(tester.testerPrice!.label, 'Tester price: ₹1');
      expect(tester.testerPrice!.struckAmount, 4999);
      expect(tester.baseAmount, 1);

      expect(GatewaySession.fromJson(order()).testerPrice, isNull);
      expect(GatewaySession.fromJson(order()..remove('is_test')).testerPrice, isNull);
    });

    Future<void> pumpBar(WidgetTester tester, GatewaySession session) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: CheckoutSummaryBar(
              session: session,
              isDark: false,
              summary: const CheckoutSummary(title: 'Pathology Theory', detail: 'Renewal · 12 months'),
            ),
          ),
        ),
      ));
    }

    testWidgets('payment page shows "Tester price: ₹1" with the real price struck', (tester) async {
      await pumpBar(tester, GatewaySession.fromJson(order(test: true)));
      expect(find.text('Tester price: ₹1'), findsOneWidget);
      final struck = tester.widget<Text>(find.text('₹4,999'));
      expect(struck.style?.decoration, TextDecoration.lineThrough);
      expect(find.text('Renewal · 12 months'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a normal student sees the plan and total, no tester wording', (tester) async {
      await pumpBar(tester, GatewaySession.fromJson(order()));
      expect(find.textContaining('Tester'), findsNothing);
      expect(find.text('₹5,898.82'), findsOneWidget);
      expect(find.text('Total incl. GST'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Android: all packages', () {
    testWidgets('earlier access ended (new fields): ordinary Enroll Now, quiet dated note', (tester) async {
      ApiService().dio.httpClientAdapter =
          FakeStore([packageJson('p1', ended: true, endedAt: '2026-11-12T10:00:00.000Z')]);
      await pumpAndroid(tester, const AllPackagesScreen());
      expect(find.text('Enroll Now'), findsOneWidget);
      expect(find.text('Your earlier access to this package ended on 12 Nov 2026.'), findsOneWidget);
      expect(find.text('Go to Content'), findsNothing);
      expectNoRevokedWording();
      expect(tester.takeException(), isNull);
    });

    testWidgets('older server (access_revoked only): still Enroll Now, undated note', (tester) async {
      ApiService().dio.httpClientAdapter = FakeStore([packageJson('p1', revoked: true)]);
      await pumpAndroid(tester, const AllPackagesScreen());
      expect(find.text('Enroll Now'), findsOneWidget);
      expect(find.text('Your earlier access to this package has ended.'), findsOneWidget);
      expectNoRevokedWording();
    });

    testWidgets('never bought: no note at all', (tester) async {
      ApiService().dio.httpClientAdapter = FakeStore([packageJson('p1')]);
      await pumpAndroid(tester, const AllPackagesScreen());
      expect(find.text('Enroll Now'), findsOneWidget);
      expect(find.byType(EarlierAccessNote), findsNothing);
    });

    testWidgets('re-purchase then reset: pull to refresh follows the server, no stale state', (tester) async {
      final store = FakeStore([packageJson('p1', ended: true, endedAt: '2026-11-12T10:00:00.000Z')]);
      ApiService().dio.httpClientAdapter = store;
      await pumpAndroid(tester, const AllPackagesScreen());
      expect(find.text('Enroll Now'), findsOneWidget);

      // Bought again.
      store.packages = [packageJson('p1', owned: true)];
      final calls = store.listCalls;
      tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show();
      await settle(tester);
      expect(store.listCalls, greaterThan(calls));
      expect(find.text('Go to Content'), findsOneWidget);
      expect(find.text('PURCHASED'), findsOneWidget);
      expect(find.byType(EarlierAccessNote), findsNothing);

      // Admin "Reset to new buyer": nothing owned, no history shown.
      store.packages = [packageJson('p1')];
      tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show();
      await settle(tester);
      expect(find.text('Enroll Now'), findsOneWidget);
      expect(find.text('PURCHASED'), findsNothing);
      expect(find.byType(EarlierAccessNote), findsNothing);
    });

    testWidgets('fits a 320 px phone with large text (1.3x)', (tester) async {
      ApiService().dio.httpClientAdapter =
          FakeStore([packageJson('p1', ended: true, endedAt: '2026-11-12T10:00:00.000Z')]);
      await pumpAndroid(tester, const AllPackagesScreen(), size: const Size(320, 640), textScale: 1.3);
      expect(find.text('Enroll Now'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Android: package page', () {
    testWidgets('earlier access ended: the normal page with Buy Now, never a dead end', (tester) async {
      ApiService().dio.httpClientAdapter =
          FakeStore([packageJson('p1', ended: true, endedAt: '2026-11-12T10:00:00.000Z')]);
      await pumpAndroid(tester, const PackageAccessScreen(packageId: 'p1'));
      expect(find.text('Buy Now'), findsOneWidget);
      expect(find.text('Choose your plan'), findsOneWidget);
      expect(find.text('Your earlier access to this package ended on 12 Nov 2026.'), findsOneWidget);
      expect(find.text('Go Back'), findsNothing);
      expectNoRevokedWording();
      expect(tester.takeException(), isNull);
    });

    testWidgets('older server (access_revoked only): Buy Now and the undated note', (tester) async {
      ApiService().dio.httpClientAdapter = FakeStore([packageJson('p1', revoked: true)]);
      await pumpAndroid(tester, const PackageAccessScreen(packageId: 'p1'));
      expect(find.text('Buy Now'), findsOneWidget);
      expect(find.text('Your earlier access to this package has ended.'), findsOneWidget);
      expectNoRevokedWording();
    });

    testWidgets('after re-purchase a refresh shows the owned plan and Renew / Extend', (tester) async {
      final store = FakeStore([packageJson('p1', ended: true, endedAt: '2026-11-12T10:00:00.000Z')]);
      ApiService().dio.httpClientAdapter = store;
      await pumpAndroid(tester, const PackageAccessScreen(packageId: 'p1'));
      expect(find.text('Buy Now'), findsOneWidget);

      store.packages = [packageJson('p1', owned: true)];
      tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show();
      await settle(tester);
      expect(find.text('Renew / Extend'), findsOneWidget);
      expect(find.text('Choose a plan to renew or extend'), findsOneWidget);
      expect(find.textContaining('so you keep every day you have left'), findsOneWidget);
      expect(find.text('Upgrade plan'), findsOneWidget);
      expect(find.byType(EarlierAccessNote), findsNothing);
      expect(find.text('Renewal · 6 months'), findsOneWidget);
    });

    testWidgets('fits a 320 px phone with large text (1.3x)', (tester) async {
      ApiService().dio.httpClientAdapter = FakeStore([packageJson('p1', owned: true)]);
      await pumpAndroid(tester, const PackageAccessScreen(packageId: 'p1'),
          size: const Size(320, 640), textScale: 1.3);
      expect(find.text('Renew / Extend'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('iOS: all packages', () {
    testWidgets('earlier access ended: Learn More to the web store, quiet note, combos kept', (tester) async {
      ios_api.ApiService().dio.httpClientAdapter = FakeStore([
        packageJson('p1', ended: true, endedAt: '2026-11-12T10:00:00.000Z'),
        packageJson('c1', name: 'Pathology Combo', type: 'Combos', slug: 'combo'),
      ]);
      await pumpIos(tester, const ios_screen.AllPackagesScreen());
      expect(find.text('Learn More'), findsOneWidget);
      expect(find.text('Your earlier access to this package ended on 12 Nov 2026.'), findsOneWidget);
      expect(find.text('Pathology Combo'), findsOneWidget);
      // No prices inside the iOS app.
      expect(find.textContaining('₹'), findsNothing);
      expectNoRevokedWording();
      expect(tester.takeException(), isNull);
    });

    testWidgets('older server (access_revoked only): Learn More, undated note', (tester) async {
      ios_api.ApiService().dio.httpClientAdapter = FakeStore([packageJson('p1', revoked: true)]);
      await pumpIos(tester, const ios_screen.AllPackagesScreen());
      expect(find.text('Learn More'), findsOneWidget);
      expect(find.text('Your earlier access to this package has ended.'), findsOneWidget);
      expectNoRevokedWording();
    });
  });
}
