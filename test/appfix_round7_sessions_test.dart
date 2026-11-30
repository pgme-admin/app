// Round 7 (Aviraj, 28 Nov): one obvious live-session button on Home.
// "Click here to join" takes the student straight into the class, registering
// first when that is free; "Click here to register" when they must pay or
// need a package (the session page shows how; nothing is ever charged on its
// own). Promo banners that open a session say the same. iOS sells nothing.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Transitive (through cached_network_image): the image cache's index.
import 'package:sqflite/sqflite.dart' as sqflite;

import 'package:pgme/core/models/banner_model.dart';
import 'package:pgme/core/models/live_session_model.dart';
import 'package:pgme/core/models/session_access_model.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/features/home/logic/banner_session.dart';
import 'package:pgme/features/home/logic/live_now.dart';
import 'package:pgme/features/home/widgets/live_class_carousel.dart';
import 'package:pgme/features/sessions/screens/session_details_screen.dart';
import 'package:pgme/features/sessions/server_clock.dart';
import 'package:pgme/features/sessions/session_cta.dart';
import 'package:pgme/features/sessions/session_schedule.dart';

String iso(DateTime t) => t.toUtc().toIso8601String();

Map<String, dynamic> sessionJson({
  String id = 's1',
  required DateTime start,
  Duration length = const Duration(hours: 2),
  String status = 'scheduled',
  bool isFree = true,
  int price = 0,
  String accessMode = 'everyone',
  bool includedForYou = false,
  int? durationMinutes,
}) =>
    {
      'session_id': id,
      'title': 'TECOM Special Live Session',
      'scheduled_start_time': iso(start),
      'scheduled_end_time': iso(start.add(length)),
      'duration_minutes': durationMinutes ?? length.inMinutes,
      'platform': 'zoom',
      'status': status,
      'is_free': isFree,
      'price': price,
      'access_mode': accessMode,
      if (accessMode != 'everyone')
        'access_packages': [
          {'id': 'p1', 'name': 'Theory Package'}
        ],
      'included_for_you': includedForYou,
    };

LiveSessionModel model(Map<String, dynamic> json) => LiveSessionModel.fromJson(json);

/// The session page's (and the banner loader's) server, counting the calls
/// that matter: enroll, join and buy.
class _Server implements HttpClientAdapter {
  _Server(this.session, {Map<String, dynamic>? access, this.enrolled = false, this.enrollConflict = false})
      : access = access ?? const {'has_access': true, 'is_free': true, 'price': 0, 'access_mode': 'everyone'};

  Map<String, dynamic> session;
  final Map<String, dynamic> access;
  bool enrolled;

  /// The first enroll answers 409 "Already enrolled" (a stale page).
  bool enrollConflict;
  int enrolls = 0;
  int joins = 0;
  int orders = 0;
  final paths = <String>[];

  ({int status, Object? data, String? message}) _answer(RequestOptions o) {
    final path = o.path;
    paths.add('${o.method} $path');
    if (path.endsWith('/enroll') && o.method == 'POST') {
      enrolls++;
      enrolled = true;
      if (enrollConflict) {
        enrollConflict = false;
        return (status: 409, data: null, message: 'Already enrolled in this session');
      }
      return (status: 200, data: {'enrollment_status': 'confirmed', 'enrollment_type': 'free'}, message: null);
    }
    if (path.endsWith('/join')) {
      joins++;
      return (status: 200, data: {'joined': true}, message: null);
    }
    if (path.contains('create-order') || path.contains('init-session')) {
      orders++;
      return (status: 200, data: <String, dynamic>{}, message: null);
    }
    if (path.endsWith('/access-status')) return (status: 200, data: access, message: null);
    // Like the real server: `is_enrolled` is null (not false) without an enrollment.
    if (path.endsWith('/enrollment-status')) return (status: 200, data: {'is_enrolled': enrolled ? true : null}, message: null);
    if (RegExp(r'/live-sessions/[^/]+$').hasMatch(path)) return (status: 200, data: {'session': session}, message: null);
    if (path.contains('live-sessions')) return (status: 200, data: {'sessions': <dynamic>[]}, message: null);
    return (status: 200, data: <String, dynamic>{}, message: null);
  }

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final a = _answer(options);
    final body = a.status >= 400
        ? {'success': false, 'message': a.message}
        : {'success': true, 'data': a.data};
    return ResponseBody.fromString(jsonEncode(body), a.status, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUp(() {
    ServerClock.reset();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async => call.method == 'readAll' ? <String, String>{} : null);
    SharedPreferences.setMockInitialValues({});
    // Banner pictures: the image cache keeps files in a temp folder and its
    // index in sqflite; neither plugin exists in widget tests.
    final tmp = Directory.systemTemp.createTempSync('appfix7_').path;
    addTearDown(() {
      try {
        Directory(tmp).deleteSync(recursive: true);
      } catch (_) {}
    });
    sqflite.databaseFactory = sqflite.databaseFactorySqflitePlugin;
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => tmp);
    messenger.setMockMethodCallHandler(const MethodChannel('com.tekartik.sqflite'), (call) async {
      switch (call.method) {
        case 'getDatabasesPath':
          return tmp;
        case 'openDatabase':
          return 1;
        case 'query':
          return {'columns': <String>[], 'rows': <List<Object?>>[]};
        case 'insert':
          return 1;
        case 'update':
        case 'delete':
          return 0;
        case 'batch':
          return <Object?>[];
        default:
          return null;
      }
    });
  });

  final now = DateTime.now().toUtc();
  SessionTiming timingOf(Map<String, dynamic> json) => sessionTiming(model(json), now: now, fetchedAt: now);
  final liveJson = sessionJson(start: now.subtract(const Duration(minutes: 5)), status: 'live');
  final laterJson = sessionJson(start: now.add(const Duration(days: 2)));

  group('who the class is free for (the round 4 access rules)', () {
    test('seatFor: the session page\'s own answers', () {
      final free = model(sessionJson(start: now));
      expect(seatFor(free), SessionSeat.free);
      expect(seatFor(free, enrolled: true), SessionSeat.ready);
      final paid = model(sessionJson(start: now, isFree: false, price: 499));
      final noAccess = SessionAccessStatus(hasAccess: false, isFree: false, price: 499);
      final bought = SessionAccessStatus(hasAccess: true, isFree: false, price: 499, reasonCode: 'PURCHASED');
      expect(seatFor(paid, access: noAccess), SessionSeat.pay);
      expect(seatFor(paid, access: bought), SessionSeat.ready);
      expect(seatFor(paid), SessionSeat.pay, reason: 'access unknown: pay, the page settles it');
      final subsOnly = model(sessionJson(start: now, accessMode: 'subscribers_only'));
      expect(seatFor(subsOnly), SessionSeat.needsPackage);
      expect(seatFor(subsOnly, access: SessionAccessStatus(hasAccess: true, isFree: true, price: 0)), SessionSeat.free,
          reason: 'bought a seat before the rule changed: free path, registers');
      // Included with the package: the server sends is_free true, price 0.
      final included = model(sessionJson(start: now, accessMode: 'subscribers_only', includedForYou: true));
      expect(seatFor(included), SessionSeat.free);
      final subsFreeOther = model(sessionJson(start: now, accessMode: 'subscribers_free', isFree: false, price: 299));
      expect(seatFor(subsFreeOther, access: SessionAccessStatus(hasAccess: false, isFree: false, price: 299)),
          SessionSeat.pay);
    });

    test('seatFromListing: the list\'s access_reason_code first, else the session\'s fields', () {
      final paid = model(sessionJson(start: now, isFree: false, price: 499));
      expect(seatFromListing(paid), SessionSeat.pay);
      expect(seatFromListing(paid, reasonCode: 'PURCHASED'), SessionSeat.ready);
      expect(seatFromListing(paid, reasonCode: 'PAYMENT_REQUIRED'), SessionSeat.pay);
      final free = model(sessionJson(start: now));
      expect(seatFromListing(free), SessionSeat.free);
      expect(seatFromListing(free, reasonCode: 'FREE'), SessionSeat.free);
      final subsOnly = model(sessionJson(start: now, accessMode: 'subscribers_only'));
      expect(seatFromListing(subsOnly), SessionSeat.needsPackage);
      expect(seatFromListing(subsOnly, reasonCode: 'SUBSCRIPTION_REQUIRED'), SessionSeat.needsPackage);
      final included = model(sessionJson(start: now, accessMode: 'subscribers_only', includedForYou: true));
      expect(seatFromListing(included, reasonCode: 'INCLUDED'), SessionSeat.free);
    });

    test('the Home list keeps access_reason_code', () {
      final e = HomeLiveSession.tryParse({...liveJson, 'access_reason_code': 'PURCHASED', 'is_free': false, 'price': 499})!;
      expect(e.accessReasonCode, 'PURCHASED');
      expect(e.seat, SessionSeat.ready);
      expect(liveNowCtaLabel(e.session, isIOS: false, reasonCode: e.accessReasonCode), kClickToJoin,
          reason: 'a bought seat joins, it is not asked to pay again');
      expect(HomeLiveSession.tryParse(liveJson)!.accessReasonCode, isNull);
    });
  });

  group('what the button says and opens', () {
    SessionCta cta(Map<String, dynamic> json, SessionSeat? seat, {bool? registered, bool ios = false}) =>
        sessionCta(sessionId: 's1', timing: timingOf(json), seat: seat, registered: registered, isIOS: ios);

    test('while joining is open', () {
      for (final ios in [false, true]) {
        expect(cta(liveJson, SessionSeat.free, ios: ios).label, kClickToJoin);
        expect(cta(liveJson, SessionSeat.free, ios: ios).route, '/session/s1?join=1');
        expect(cta(liveJson, SessionSeat.ready, ios: ios).kind, SessionCtaKind.join);
      }
      expect(cta(liveJson, SessionSeat.pay).label, kClickToRegister);
      expect(cta(liveJson, SessionSeat.pay).route, '/session/s1?join=1');
      expect(cta(liveJson, SessionSeat.needsPackage).label, kClickToRegister);
      expect(cta(liveJson, SessionSeat.pay, ios: true).label, 'Get access');
      // iOS: a live session never reads like a package (28 Nov 2026)
      expect(cta(liveJson, SessionSeat.needsPackage, ios: true).label, 'View Details');
      // 9 minutes before: joining is open too.
      final soon = sessionJson(start: now.add(const Duration(minutes: 9)));
      expect(cta(soon, SessionSeat.free).label, kClickToJoin);
    });

    test('before the class', () {
      expect(cta(laterJson, SessionSeat.free, registered: false).label, kClickToRegister);
      expect(cta(laterJson, SessionSeat.free, registered: false).route, '/session/s1?register=1');
      expect(cta(laterJson, SessionSeat.free, registered: false, ios: true).label, kClickToRegister,
          reason: 'free registration is fine on iOS');
      expect(cta(laterJson, SessionSeat.free, registered: true).label, kViewDetails);
      expect(cta(laterJson, SessionSeat.free).label, kViewDetails, reason: 'registration not known yet');
      expect(cta(laterJson, SessionSeat.ready).label, kViewDetails);
      expect(cta(laterJson, SessionSeat.pay).label, kClickToRegister);
      expect(cta(laterJson, SessionSeat.pay).route, '/session/s1?register=1');
      expect(cta(laterJson, SessionSeat.pay, ios: true).label, 'Get access');
      // 11 minutes before: not open yet.
      final eleven = sessionJson(start: now.add(const Duration(minutes: 11)));
      expect(cta(eleven, SessionSeat.free, registered: false).label, kClickToRegister);
    });

    test('over, cancelled, old programme, or not known: View Details', () {
      final over = sessionJson(start: now.subtract(const Duration(days: 2)), status: 'completed');
      final cancelled = sessionJson(start: now.add(const Duration(days: 2)), status: 'cancelled');
      final programme = sessionJson(
          start: now.subtract(const Duration(days: 10)),
          length: const Duration(days: 58),
          status: 'live',
          durationMinutes: 83700);
      for (final json in [over, cancelled, programme]) {
        for (final seat in SessionSeat.values) {
          expect(cta(json, seat, registered: false).label, kViewDetails);
        }
      }
      expect(cta(liveJson, null).label, kViewDetails);
      expect(cta(liveJson, null).route, '/session/s1');
    });

    test('iOS never shows a price or "Buy"', () {
      for (final json in [liveJson, laterJson]) {
        for (final seat in SessionSeat.values) {
          for (final registered in [null, false, true]) {
            final label = cta(json, seat, registered: registered, ios: true).label;
            expect(label.contains('₹') || label.toLowerCase().contains('buy'), isFalse, reason: label);
          }
        }
      }
    });
  });

  group('the session page, opened from the button', () {
    test('the intent comes from the link', () {
      expect(openIntentOf(const {'join': '1'}), SessionOpenIntent.join);
      expect(openIntentOf(const {'register': '1'}), SessionOpenIntent.register);
      expect(openIntentOf(const {}), SessionOpenIntent.none);
    });

    test('decideOpenStep: joins, registers then joins, registers, or explains; never pays', () {
      SessionOpenStep step(SessionOpenIntent i, SessionSeat s, {bool open = true, bool closed = false}) =>
          decideOpenStep(intent: i, joinOpen: open, seat: s, registrationClosed: closed);
      expect(step(SessionOpenIntent.join, SessionSeat.ready), SessionOpenStep.join);
      expect(step(SessionOpenIntent.join, SessionSeat.free), SessionOpenStep.registerThenJoin);
      expect(step(SessionOpenIntent.join, SessionSeat.pay), SessionOpenStep.explain);
      expect(step(SessionOpenIntent.join, SessionSeat.needsPackage), SessionOpenStep.explain);
      expect(step(SessionOpenIntent.join, SessionSeat.free, open: false), SessionOpenStep.explain);
      expect(step(SessionOpenIntent.join, SessionSeat.free, closed: true), SessionOpenStep.explain);
      expect(step(SessionOpenIntent.register, SessionSeat.free, open: false), SessionOpenStep.register);
      expect(step(SessionOpenIntent.register, SessionSeat.free), SessionOpenStep.register,
          reason: 'register asked: registers, does not join on its own');
      expect(step(SessionOpenIntent.register, SessionSeat.pay), SessionOpenStep.explain);
      expect(step(SessionOpenIntent.register, SessionSeat.ready), SessionOpenStep.explain);
      expect(step(SessionOpenIntent.register, SessionSeat.free, closed: true), SessionOpenStep.explain);
      expect(step(SessionOpenIntent.none, SessionSeat.free), SessionOpenStep.explain);
    });

    late _Server server;

    Future<void> open(WidgetTester tester, _Server s, String location) async {
      server = s;
      ApiService().dio.httpClientAdapter = s;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = GoRouter(initialLocation: location, routes: [
        GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('home'))),
        GoRoute(path: '/session/:id', builder: (_, st) => SessionDetailsScreen(sessionId: st.pathParameters['id']!)),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => ThemeProvider(),
        child: MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
      ));
      await settle(tester);
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      tester.takeException();
    }

    testWidgets('free class, live, not registered: one tap registers and joins, once', (tester) async {
      await open(tester, _Server(liveJson), '/session/s1?join=1');
      expect(server.enrolls, 1);
      expect(server.joins, 1);
      expect(find.text('Successfully enrolled!'), findsNothing, reason: 'no dialog between registering and joining');
      // Rebuild, background and back: nothing happens again.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(server.enrolls, 1);
      expect(server.joins, 1);
      final enrollAt = server.paths.indexWhere((p) => p.endsWith('/enroll'));
      final joinAt = server.paths.indexWhere((p) => p.endsWith('/join'));
      expect(enrollAt, lessThan(joinAt), reason: 'registered before joining');
      await close(tester);
    });

    testWidgets('already registered: joins without registering again', (tester) async {
      await open(tester, _Server(liveJson, enrolled: true), '/session/s1?join=1');
      expect(server.enrolls, 0);
      expect(server.joins, 1);
      await close(tester);
    });

    testWidgets('a stale page ("Already enrolled"): still joins, once', (tester) async {
      await open(tester, _Server(liveJson, enrollConflict: true), '/session/s1?join=1');
      expect(server.enrolls, 1);
      expect(server.joins, 1);
      await close(tester);
    });

    testWidgets('included with the package (subscribers only): registers and joins', (tester) async {
      final json = sessionJson(
          start: now.subtract(const Duration(minutes: 5)),
          status: 'live',
          accessMode: 'subscribers_only',
          includedForYou: true);
      await open(
          tester,
          _Server(json, access: {
            'has_access': true,
            'is_free': true,
            'price': 0,
            'access_mode': 'subscribers_only',
            'included': true,
            'reason_code': 'INCLUDED'
          }),
          '/session/s1?join=1');
      expect(server.enrolls, 1);
      expect(server.joins, 1);
      await close(tester);
    });

    testWidgets('paid class, live, not bought: no charge, no join; the page shows how', (tester) async {
      final json = sessionJson(start: now.subtract(const Duration(minutes: 5)), status: 'live', isFree: false, price: 499);
      await open(
          tester,
          _Server(json, access: {
            'has_access': false,
            'is_free': false,
            'price': 499,
            'access_mode': 'everyone',
            'reason_code': 'PAYMENT_REQUIRED'
          }),
          '/session/s1?join=1');
      expect(server.enrolls, 0);
      expect(server.joins, 0);
      expect(server.orders, 0);
      expect(find.textContaining('Get access below'), findsWidgets);
      await close(tester);
    });

    testWidgets('package only, not a subscriber: nothing joins; says which package', (tester) async {
      final json = sessionJson(start: now.subtract(const Duration(minutes: 5)), status: 'live', accessMode: 'subscribers_only');
      await open(
          tester,
          _Server(json, access: {
            'has_access': false,
            'is_free': true,
            'price': 0,
            'access_mode': 'subscribers_only',
            'reason_code': 'SUBSCRIPTION_REQUIRED'
          }),
          '/session/s1?join=1');
      expect(server.enrolls, 0);
      expect(server.joins, 0);
      expect(find.textContaining('Only Theory Package subscribers can join'), findsWidgets);
      await close(tester);
    });

    testWidgets('?register=1 before the class: registers once, does not join', (tester) async {
      await open(tester, _Server(laterJson), '/session/s1?register=1');
      expect(server.enrolls, 1);
      expect(server.joins, 0);
      expect(find.text('Successfully enrolled!'), findsOneWidget);
      await close(tester);
    });

    // Aviraj, 28 Nov 2026: he revoked his own registration in the CMS and the
    // open page kept saying "You're Enrolled", with no register button.
    testWidgets('revoked while the page stayed open: back in the app, the register button shows again', (tester) async {
      await open(tester, _Server(laterJson, enrolled: true), '/session/s1');
      expect(find.text("You're Enrolled"), findsOneWidget);
      // An admin revokes it; the student comes back to the app two minutes later
      server.enrolled = false;
      ServerClock.record(DateTime.now().add(const Duration(minutes: 2)));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(find.text("You're Enrolled"), findsNothing);
      expect(find.text(Platform.isIOS ? 'ACCESS FOR FREE' : 'ENROLL FOR FREE'), findsOneWidget);
      expect(server.enrolls, 0, reason: 'nothing registers on its own');
      await close(tester);
    });

    testWidgets('?register=1 on a paid class: no charge; says how', (tester) async {
      final json = sessionJson(start: now.add(const Duration(days: 2)), isFree: false, price: 499);
      await open(
          tester,
          _Server(json, access: {'has_access': false, 'is_free': false, 'price': 499, 'access_mode': 'everyone'}),
          '/session/s1?register=1');
      expect(server.enrolls, 0);
      expect(server.orders, 0);
      expect(find.textContaining('Get access below to register'), findsWidgets);
      await close(tester);
    });
  });

  group('promo banners that open a session', () {
    test('which links are a session', () {
      const id = '0123456789abcdef01234567';
      expect(bannerSessionId(linkType: 'internal', linkUrl: '/session/$id'), id);
      expect(bannerSessionId(linkType: 'internal', linkUrl: '/session/$id?join=1'), id);
      expect(bannerSessionId(linkType: 'external', linkUrl: 'https://pgmeessentials.com/sessions/$id'), id);
      expect(bannerSessionId(linkType: 'external', linkUrl: 'https://www.pgmeessentials.com/sessions/$id'), id);
      expect(bannerSessionId(linkType: 'internal', linkUrl: '/series-sessions/$id'), isNull);
      expect(bannerSessionId(linkType: 'internal', linkUrl: '/workshop/$id'), isNull);
      expect(bannerSessionId(linkType: 'internal', linkUrl: '/package-access?packageId=$id'), isNull);
      expect(bannerSessionId(linkType: 'external', linkUrl: 'https://example.com/sessions/$id'), isNull);
      expect(bannerSessionId(linkType: 'none', linkUrl: '/session/$id'), isNull);
      expect(bannerSessionId(linkType: 'internal', linkUrl: ''), isNull);
      expect(bannerSessionId(linkType: 'internal', linkUrl: null), isNull);
    });

    late List<String> opened;

    Future<void> pumpCarousel(WidgetTester tester, _Server s, List<BannerModel> banners,
        {bool ios = false, double width = 390, double textScale = 1}) async {
      ApiService().dio.httpClientAdapter = s;
      opened = [];
      tester.view.physicalSize = Size(width, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = GoRouter(initialLocation: '/', routes: [
        GoRoute(
          path: '/',
          builder: (_, __) => Scaffold(
            body: Column(children: [LiveClassCarousel(sessions: const [], banners: banners, isIOS: ios)]),
          ),
        ),
        GoRoute(
          path: '/session/:id',
          builder: (_, st) {
            opened.add(st.uri.toString());
            return const Scaffold(body: Text('session page'));
          },
        ),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => ThemeProvider(),
        child: MaterialApp.router(
          theme: AppTheme.lightTheme,
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
      ));
    }

    Future<void> tapThrough(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> finish(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
      tester.takeException();
    }

    BannerModel banner(String id, String? link, {String type = 'internal'}) => BannerModel(
        id: id, title: 'Banner $id', imageUrl: 'https://example.invalid/$id.png', linkUrl: link, linkType: type);

    testWidgets('live class: "View Details" on the first paint, then "Click here to join", which joins',
        (tester) async {
      await pumpCarousel(tester, _Server(liveJson), [banner('b1', '/session/s1')]);
      expect(find.text(kViewDetails), findsOneWidget, reason: 'the first paint does not wait');
      await settle(tester);
      expect(find.text(kClickToJoin), findsOneWidget);
      await tester.tap(find.text(kClickToJoin));
      await tester.tap(find.text(kClickToJoin), warnIfMissed: false);
      await tapThrough(tester);
      expect(opened, ['/session/s1?join=1'], reason: 'one tap, one page; a double tap does not open two');
      await finish(tester);
    });

    testWidgets('carousel: advances every 5 s, never while touched, and waits a full 5 s after a swipe',
        (tester) async {
      await pumpCarousel(tester, _Server(liveJson), [banner('a', null, type: 'none'), banner('b', null, type: 'none')]);
      await settle(tester);
      double page() => tester.widget<PageView>(find.byType(PageView)).controller!.page!;
      final start = page().round();
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 500));
      expect(page().round(), (start + 1) % 2, reason: 'moves on by itself after 5 s');

      final held = page().round();
      final g = await tester.startGesture(tester.getCenter(find.byType(PageView)));
      await tester.pump(const Duration(seconds: 12));
      expect(page().round(), held, reason: 'never moves while the finger is on it');
      await g.up();
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 400));
      expect(page().round(), held, reason: 'a full 5 s after letting go, not sooner');
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 500));
      expect(page().round(), (held + 1) % 2);
      await finish(tester);
    });

    testWidgets('before the class, not registered: "Click here to register"; other banners keep View Details',
        (tester) async {
      await pumpCarousel(tester, _Server(laterJson), [
        banner('b1', '/session/s1'),
        banner('b2', '/all-packages'),
      ]);
      await settle(tester);
      // One slide shows at a time: the session banner is first.
      expect(find.text(kClickToRegister), findsOneWidget);
      await tester.tap(find.text(kClickToRegister));
      await tapThrough(tester);
      expect(opened, ['/session/s1?register=1']);
      await finish(tester);
    });

    testWidgets('before the class, registered: View Details', (tester) async {
      await pumpCarousel(tester, _Server(laterJson, enrolled: true), [banner('b1', '/session/s1')]);
      await settle(tester);
      expect(find.text(kViewDetails), findsOneWidget);
      expect(find.text(kClickToRegister), findsNothing);
      await finish(tester);
    });

    testWidgets('opened from the picture, registered there: back on Home the banner says View Details',
        (tester) async {
      // 30 Nov 2026: only the button re-read the banner on return, so after
      // registering from the picture's page Home kept "Click here to register"
      // until the app resumed or 5 minutes passed.
      final s = _Server(laterJson);
      await pumpCarousel(tester, s, [banner('b1', '/session/s1')]);
      await settle(tester);
      expect(find.text(kClickToRegister), findsOneWidget);

      // The picture (above the title and button) opens the plain page
      await tester.tapAt(tester.getTopLeft(find.byType(LiveClassCarousel)) + const Offset(195, 60));
      await tapThrough(tester);
      expect(opened, ['/session/s1']);

      // Registered on that page, then back to Home
      s.enrolled = true;
      GoRouter.of(tester.element(find.text('session page'))).pop();
      await settle(tester);
      expect(find.text(kViewDetails), findsOneWidget);
      expect(find.text(kClickToRegister), findsNothing);
      await finish(tester);
    });

    testWidgets('paid class on iOS: the session page\'s words, no price', (tester) async {
      final json = sessionJson(start: now.subtract(const Duration(minutes: 5)), status: 'live', isFree: false, price: 499);
      final s = _Server(json, access: {'has_access': false, 'is_free': false, 'price': 499, 'access_mode': 'everyone'});
      await pumpCarousel(tester, s, [banner('b1', '/session/s1')], ios: true);
      await settle(tester);
      expect(find.text('Get access'), findsOneWidget);
      expect(find.textContaining('₹'), findsNothing);
      await finish(tester);
      await pumpCarousel(tester, s, [banner('b1', '/session/s1')]);
      await settle(tester);
      expect(find.text(kClickToRegister), findsOneWidget, reason: 'Android');
      await finish(tester);
    });

    testWidgets('a narrow phone at large text: the longer words fit', (tester) async {
      await pumpCarousel(tester, _Server(laterJson), [banner('b1', '/session/s1')], width: 320, textScale: 1.3);
      await settle(tester);
      expect(find.text(kClickToRegister), findsOneWidget);
      expect(tester.takeException(), isNull);
      await finish(tester);
    });
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}
