// Round 6: the session page against the old and the new backend, and the
// home "Join now" deep link (/session/<id>?join=1) firing exactly once.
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
import 'package:pgme/features/sessions/screens/session_details_screen.dart';
import 'package:pgme/features/sessions/server_clock.dart';
import 'package:pgme/features/sessions/widgets/payment_back_guard.dart';

String iso(DateTime t) => t.toUtc().toIso8601String();

/// Answers the session page's requests and counts join calls.
class _Server implements HttpClientAdapter {
  _Server(this.session);
  Map<String, dynamic> session;
  int joins = 0;

  Object? _data(String path) {
    if (path.endsWith('/join')) {
      joins++;
      return {'joined': true};
    }
    if (path.endsWith('/access-status')) {
      return {'has_access': true, 'is_free': true, 'price': 0, 'access_mode': 'everyone'};
    }
    if (path.endsWith('/enrollment-status')) return {'is_enrolled': true};
    if (RegExp(r'/live-sessions/[^/]+$').hasMatch(path)) return {'session': session};
    if (path.contains('live-sessions')) return {'sessions': <dynamic>[]};
    return <String, dynamic>{};
  }

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    return ResponseBody.fromString(
      jsonEncode({'success': true, 'data': _data(options.path)}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _base(DateTime start, DateTime end, {String status = 'scheduled', int? duration}) => {
      'session_id': 's1',
      'title': 'TECOM Special Live Sessions',
      'description': 'Every Wednesday 7 to 9 PM.',
      'scheduled_start_time': iso(start),
      'scheduled_end_time': iso(end),
      'duration_minutes': duration ?? end.difference(start).inMinutes,
      'platform': 'zoom',
      'status': status,
      'price': 0,
      'is_free': true,
    };

Map<String, dynamic> _weekly(DateTime start, {String status = 'scheduled', bool? canJoinNow}) => {
      ..._base(start, start.add(const Duration(hours: 2)), status: status, duration: 120),
      'repeat': {
        'weekly': true,
        'days': [3],
        'start_time': '19:00',
        'end_time': '21:00',
        'starts_on': '2026-11-18',
        'ends_on': '2027-01-13',
        'overtime_minutes': 60,
      },
      'series_start_time': iso(start.subtract(const Duration(days: 14))),
      'series_end_time': iso(start.add(const Duration(days: 42, hours: 2))),
      'class_number': 3,
      'classes_total': 9,
      'schedule_label': 'Every Wednesday, 7:00 PM to 9:00 PM',
      'overtime_label': 'May run until 10:00 PM',
      if (canJoinNow != null) 'can_join_now': canJoinNow,
      'join_closes_at': iso(start.add(const Duration(hours: 3))),
    };

void main() {
  late _Server server;

  setUp(() {
    ServerClock.reset();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async => call.method == 'readAll' ? <String, String>{} : null);
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> open(WidgetTester tester, Map<String, dynamic> session, {bool join = false}) async {
    server = _Server(session);
    ApiService().dio.httpClientAdapter = server;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: join ? '/session/s1?join=1' : '/session/s1',
      routes: [
        GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('home'))),
        GoRoute(
          path: '/session/:id',
          builder: (_, s) => SessionDetailsScreen(sessionId: s.pathParameters['id']!),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => ThemeProvider(),
      child: MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> scrollToEnd(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -400), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('old backend, one 58-day "session" the server calls live: no beam, no Join, dates only',
      (tester) async {
    final now = DateTime.now().toUtc();
    await open(
        tester,
        _base(now.subtract(const Duration(days: 10)), now.add(const Duration(days: 48)),
            status: 'live', duration: 83700));
    expect(tester.takeException(), isNull);
    expect(find.text('LIVE'), findsNothing);
    expect(find.text('Join now'), findsNothing);
    expect(find.textContaining('83700'), findsNothing);
    expect(find.textContaining('minutes'), findsNothing);
    expect(find.text('SCHEDULED'), findsOneWidget);
    expect(find.text('Dates'), findsOneWidget);
    await scrollToEnd(tester);
    expect(find.text('Join not available'), findsOneWidget);
    await close(tester);
  });

  testWidgets('weekly session between classes: schedule, overtime note, class count, hours', (tester) async {
    final next = DateTime.now().toUtc().add(const Duration(days: 3));
    await open(tester, _weekly(next));
    expect(tester.takeException(), isNull);
    expect(find.text('LIVE'), findsNothing);
    expect(find.text('WEEKLY'), findsOneWidget);
    expect(find.text('2 HOURS A CLASS'), findsOneWidget);
    expect(find.text('Every Wednesday, 7:00 PM to 9:00 PM IST'), findsOneWidget);
    expect(find.text('May run until 10:00 PM IST'), findsOneWidget);
    expect(find.text('Class 3 of 9'), findsOneWidget);
    expect(find.text('2 hours a class'), findsOneWidget);
    expect(find.textContaining('Join opens'), findsOneWidget);
    expect(find.text('Join now'), findsNothing);
    await close(tester);
  });

  testWidgets('overtime buffer without a live signal: Join now, no beam', (tester) async {
    // The class ended 15 minutes ago; joining is open for 45 more.
    final start = DateTime.now().toUtc().subtract(const Duration(hours: 2, minutes: 15));
    await open(tester, _weekly(start, canJoinNow: true));
    expect(tester.takeException(), isNull);
    expect(find.text('LIVE'), findsNothing);
    expect(find.text('OVERTIME'), findsOneWidget);
    await scrollToEnd(tester);
    expect(find.text('Join now'), findsOneWidget);
    expect(find.textContaining('may be running over time'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the session page sits in the payment guard, which is open while no payment runs',
      (tester) async {
    final next = DateTime.now().toUtc().add(const Duration(days: 3));
    await open(tester, _weekly(next));
    final guard = tester.widget<PaymentBackGuard>(find.byType(PaymentBackGuard));
    expect(guard.busy, isFalse);
    expect(guard.confirming, isFalse);
    await close(tester);
  });

  testWidgets('?join=1 when the class is not open: explains, never joins', (tester) async {
    final next = DateTime.now().toUtc().add(const Duration(days: 3));
    await open(tester, _weekly(next), join: true);
    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.textContaining('No class is on right now'), findsWidgets);
    expect(server.joins, 0);
    await close(tester);
  });

  testWidgets('?join=1 during a live class joins once, not again on rebuild or resume', (tester) async {
    final start = DateTime.now().toUtc().subtract(const Duration(minutes: 30));
    await open(tester, _weekly(start, status: 'live'), join: true);
    expect(server.joins, 1);
    // The in-app Zoom SDK is not there in a test: its error dialog shows.
    // Dismiss it, rebuild, and come back from the background.
    if (find.text('Cancel').evaluate().isNotEmpty) {
      await tester.tap(find.text('Cancel'));
      await tester.pump(const Duration(milliseconds: 300));
    }
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(server.joins, 1);
    tester.takeException();
    await close(tester);
  });
}
