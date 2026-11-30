import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/features/auth/providers/auth_provider.dart';
import 'package:pgme/features/home/providers/dashboard_provider.dart';
import 'package:pgme/features/home/screens/dashboard_screen.dart';
import 'package:pgme/features/home/screens/guest_dashboard_screen.dart';

/// Both home screens, end to end against a fake server: a class live now,
/// Theory owned (or nothing), a playable or unplayable last video, with or
/// without a workshop. Narrow phone at 200 % text and a common phone. No
/// network.

String _iso(Duration fromNow) => DateTime.now().toUtc().add(fromNow).toIso8601String();

class _Server implements HttpClientAdapter {
  _Server({
    required this.liveNow,
    required this.ownsTheory,
    required this.workshop,
    required this.videoPlayable,
    this.ownsPractical = false,
  });

  final bool liveNow;
  final bool ownsTheory;
  final bool ownsPractical;
  final bool workshop;
  final bool videoPlayable;

  Map<String, dynamic> _package(String id, String slug, {bool owned = false}) => {
        'package_id': id,
        'name': 'Community Medicine ${slug[0].toUpperCase()}${slug.substring(1)} Package with a long name',
        'package_type': '${slug[0].toUpperCase()}${slug.substring(1)}',
        'package_type_slug': slug,
        'description': 'Recorded lectures, notes and previous-year questions for the whole syllabus.',
        'price': 5499,
        'is_on_sale': false,
        'display_order': 0,
        'is_purchased': owned,
        'access_revoked': false,
        'has_tiers': false,
        'thumbnail_url': 'data:image/svg+xml;utf8,%3Csvg%3E',
      };

  Object _dataFor(String path) {
    if (path.contains('subject-selections')) {
      return {
        'selections': [
          {
            'selection_id': 's',
            'subject_id': 'sub1',
            'subject_name': 'Community Medicine',
            'is_primary': true,
            'selected_at': _iso(Duration.zero),
          }
        ]
      };
    }
    if (path.contains('/users/activity/access-level') || path.contains('subscription')) {
      return {'has_theory': ownsTheory, 'has_practical': ownsPractical};
    }
    if (path.contains('/users/activity') || path.contains('purchases')) {
      return {
        'purchases': ownsTheory || ownsPractical ? [{'purchase_id': 'p'}] : <dynamic>[]
      };
    }
    if (path.contains('package-types')) return {'packageTypes': <dynamic>[]};
    if (path.contains('/packages')) {
      return {
        'packages': [
          _package('t1', 'theory', owned: ownsTheory),
          _package('p1', 'practical', owned: ownsPractical),
          _package('c1', 'combo'),
        ]
      };
    }
    if (path.contains('last-watched')) {
      return {
        'videos': [
          {
            'video_id': 'v1',
            'title': 'Epidemiology: measures of disease frequency',
            'duration_seconds': 3600,
            'position_seconds': 600,
            'watch_percentage': 16,
            'completed': false,
            'has_access': videoPlayable,
            'is_free': false,
            'package_id': 't1',
            'access_expires_at': _iso(const Duration(days: 30)),
          }
        ]
      };
    }
    if (path.endsWith('/workshops')) {
      return {
        'workshops': workshop
            ? [
                {
                  'workshop_id': 'w1',
                  'title': 'Biostatistics workshop',
                  'start_date': _iso(const Duration(days: 3)),
                  'end_date': _iso(const Duration(days: 5)),
                  'day_count': 3,
                  'price': 0,
                  'status': 'scheduled',
                }
              ]
            : <dynamic>[]
      };
    }
    if (path.contains('live-sessions')) {
      return {
        'sessions': liveNow
            ? [
                {
                  'session_id': 'live1',
                  'title': 'TECOM Special Live Session: Screening tests and their evaluation',
                  'scheduled_start_time': _iso(const Duration(minutes: -5)),
                  'scheduled_end_time': _iso(const Duration(minutes: 115)),
                  'duration_minutes': 120,
                  'platform': 'zoom',
                  'status': 'live',
                  'faculty_name': 'Dr Venkataraghavan Subramaniam Iyer',
                  'faculty_specialization': 'Community Medicine',
                  'is_free': true,
                  'price': 0,
                  'can_join_now': true,
                  'join_closes_at': _iso(const Duration(minutes: 175)),
                  'schedule_label': 'Every Wednesday, 7:00 PM to 9:00 PM',
                  'class_number': 3,
                  'classes_total': 8,
                }
              ]
            : <dynamic>[]
      };
    }
    if (path.contains('/faculty')) {
      return {
        'faculty': [
          {
            'faculty_id': 'f1',
            'name': 'Dr Venkataraghavan Subramaniam Iyer',
            'specialization': 'Community Medicine',
            'is_active': true,
            'subjects': ['Community Medicine', 'Forensic Medicine'],
          }
        ]
      };
    }
    if (path.contains('/banners')) return {'banners': <dynamic>[]};
    if (path.contains('home-sections')) return {'sections': <dynamic>[]};
    return <String, dynamic>{};
  }

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    return ResponseBody.fromString(
      jsonEncode({'success': true, 'data': _dataFor(options.path)}),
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
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async => call.method == 'readAll' ? <String, String>{} : null);
    SharedPreferences.setMockInitialValues({});
  });

  Future<DashboardProvider> pumpHome(
    WidgetTester tester,
    Widget screen,
    _Server server, {
    required double width,
    required double textScale,
  }) async {
    ApiService().dio.httpClientAdapter = server;
    tester.view.physicalSize = Size(width, 700);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final dash = DashboardProvider();
    await tester.runAsync(() => dash.loadDashboard());
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => screen),
      GoRoute(path: '/:rest(.*)', builder: (_, s) => Scaffold(body: Text('route ${s.uri}'))),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ChangeNotifierProvider<AuthProvider>(create: (_) => AuthProvider()),
        ChangeNotifierProvider<DashboardProvider>.value(value: dash),
      ],
      child: MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
    ));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return dash;
  }

  Future<void> scrollThrough(WidgetTester tester) async {
    final scrollables = find.byType(Scrollable);
    for (var i = 0; i < 8; i++) {
      await tester.drag(scrollables.first, const Offset(0, -400), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  double topOf(WidgetTester tester, Finder f) => tester.getTopLeft(f.first).dy;

  /// Round 7 (Aviraj, 28 Nov): no Subject section, no What We Offer, no
  /// All Packages tile next to the Packages section, nothing repeated.
  void expectNoRepetition() {
    for (final gone in ['Subject', 'Browse All Subjects', 'What We Offer', 'Theory, Practical & Combos']) {
      expect(find.text(gone, skipOffstage: false), findsNothing, reason: gone);
    }
  }

  for (final (width, scale) in const [(320.0, 2.0), (390.0, 1.0)]) {
    testWidgets('subscriber home, class live, Theory owned: card on top; For You, Packages, shortcuts; fits $width at $scale',
        (tester) async {
      final dash = await pumpHome(tester, const DashboardScreen(),
          _Server(liveNow: true, ownsTheory: true, workshop: true, videoPlayable: true),
          width: width, textScale: scale);
      expect(tester.takeException(), isNull);
      expect(dash.liveSessions, hasLength(1));
      expect(find.text('LIVE'), findsOneWidget);
      expect(find.text('Click here to join'), findsOneWidget);
      expect(find.textContaining('Live now, started'), findsOneWidget);
      // The live card sits above For You.
      expect(topOf(tester, find.text('Click here to join')), lessThan(topOf(tester, find.text('For You'))));
      await scrollThrough(tester);
      expect(tester.takeException(), isNull);
      expectNoRepetition();
      // For You: Continue + both View Classes tiles (Practical, not owned, is
      // locked). Packages: Practical only (Theory owned, so no Combo).
      expect(find.text('View Classes', skipOffstage: false), findsNWidgets(2));
      expect(find.bySemanticsLabel('Practical, View Classes, locked', skipOffstage: false), findsOneWidget);
      expect(find.bySemanticsLabel('Theory, View Classes', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('Continue where', skipOffstage: false), findsOneWidget);
      expect(find.text('Enroll', skipOffstage: false), findsOneWidget);
      expect(find.text('PRACTICAL PACKAGE', skipOffstage: false), findsOneWidget);
      expect(find.text('COMBO PACKAGE', skipOffstage: false), findsNothing);
      expect(find.text('See all packages', skipOffstage: false), findsOneWidget);
      // Shortcuts: E-Books and Workshops; All Packages is in the Packages header.
      expect(find.text('Workshops', skipOffstage: false), findsOneWidget);
      expect(find.text('All Packages', skipOffstage: false), findsNothing);
      expect(find.textContaining('Forensic Medicine', skipOffstage: false), findsWidgets);
      // Order: For You, Packages, shortcuts, Start here / Your Faculty.
      final y = [
        topOf(tester, find.text('For You', skipOffstage: false)),
        topOf(tester, find.text('Packages', skipOffstage: false)),
        topOf(tester, find.text('Workshops', skipOffstage: false)),
        topOf(tester, find.text('Your Faculty', skipOffstage: false)),
      ];
      expect(y, orderedEquals([...y]..sort()), reason: 'For You, Packages, shortcuts, Faculty');
      await finish(tester);
    });

    testWidgets('subscriber home, nothing live, no workshop, video not playable: fits $width at $scale',
        (tester) async {
      await pumpHome(tester, const DashboardScreen(),
          _Server(liveNow: false, ownsTheory: true, workshop: false, videoPlayable: false),
          width: width, textScale: scale);
      expect(tester.takeException(), isNull);
      expect(find.text('Click here to join'), findsNothing);
      await scrollThrough(tester);
      expect(tester.takeException(), isNull);
      expectNoRepetition();
      expect(find.text('Workshops', skipOffstage: false), findsNothing);
      expect(find.textContaining('Continue where', skipOffstage: false), findsNothing);
      // Theory owned: both tiles, Practical locked.
      expect(find.text('View Classes', skipOffstage: false), findsNWidgets(2));
      await finish(tester);
    });

    testWidgets('both owned: no Packages section; All Packages moves to the shortcuts; fits $width at $scale',
        (tester) async {
      await pumpHome(tester, const DashboardScreen(),
          _Server(liveNow: false, ownsTheory: true, ownsPractical: true, workshop: false, videoPlayable: true),
          width: width, textScale: scale);
      await scrollThrough(tester);
      expect(tester.takeException(), isNull);
      expectNoRepetition();
      expect(find.text('View Classes', skipOffstage: false), findsNWidgets(2));
      expect(find.text('Enroll', skipOffstage: false), findsNothing);
      expect(find.text('See all packages', skipOffstage: false), findsNothing);
      expect(find.text('All Packages', skipOffstage: false), findsOneWidget);
      await finish(tester);
    });

    testWidgets('home for a student who owns nothing: live card, Theory, Practical and Combo; fits $width at $scale',
        (tester) async {
      await pumpHome(tester, const GuestDashboardScreen(),
          _Server(liveNow: true, ownsTheory: false, workshop: true, videoPlayable: false),
          width: width, textScale: scale);
      expect(tester.takeException(), isNull);
      expect(find.text('Click here to join'), findsOneWidget);
      await scrollThrough(tester);
      expect(tester.takeException(), isNull);
      expectNoRepetition();
      expect(find.text('Enroll', skipOffstage: false), findsNWidgets(3));
      expect(find.text('View Classes', skipOffstage: false), findsNothing);
      expect(find.text('For You', skipOffstage: false), findsNothing, reason: 'owns nothing, nothing to continue');
      expect(find.textContaining('Continue where', skipOffstage: false), findsNothing);
      expect(find.text('Workshops', skipOffstage: false), findsOneWidget);
      await finish(tester);
    });
  }
}
