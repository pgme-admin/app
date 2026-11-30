import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/session_manager.dart';
import 'package:pgme/core/widgets/session_ended_overlay.dart';
import 'package:pgme/features/auth/widgets/session_invalidated_modal.dart';

DioException dioError({int? status, DioExceptionType type = DioExceptionType.badResponse}) {
  final options = RequestOptions(path: '/auth/refresh-token');
  return DioException(
    requestOptions: options,
    type: type,
    response: status == null ? null : Response(requestOptions: options, statusCode: status),
  );
}

void main() {
  setUp(() => SessionManager().resetForTesting());

  group('refresh failure classification', () {
    test('a client error from the server ends the session', () {
      expect(ApiService.classifyRefreshFailure(dioError(status: 401)), RefreshOutcome.rejected);
      expect(ApiService.classifyRefreshFailure(dioError(status: 400)), RefreshOutcome.rejected);
    });

    test('offline, timeouts and server failures keep the user signed in', () {
      expect(
        ApiService.classifyRefreshFailure(dioError(type: DioExceptionType.connectionError)),
        RefreshOutcome.unreachable,
      );
      expect(
        ApiService.classifyRefreshFailure(dioError(type: DioExceptionType.receiveTimeout)),
        RefreshOutcome.unreachable,
      );
      expect(ApiService.classifyRefreshFailure(dioError(status: 503)), RefreshOutcome.unreachable);
      expect(ApiService.classifyRefreshFailure(dioError(status: 429)), RefreshOutcome.unreachable);
    });

    test('isNetworkFailure only for requests with no answer', () {
      expect(isNetworkFailure(dioError(type: DioExceptionType.connectionError)), isTrue);
      expect(isNetworkFailure(dioError(type: DioExceptionType.connectionTimeout)), isTrue);
      expect(isNetworkFailure(dioError(status: 401)), isFalse);
      expect(isNetworkFailure(Exception('x')), isFalse);
    });
  });

  group('SessionManager', () {
    test('keeps the first reason and notifies once', () {
      final sm = SessionManager();
      var notified = 0;
      void listener() => notified++;
      sm.addListener(listener);
      sm.markSessionInvalidated(SessionEndReason.deviceSessionEnded);
      sm.markSessionInvalidated(SessionEndReason.expired);
      sm.removeListener(listener);
      expect(sm.reason, SessionEndReason.deviceSessionEnded);
      expect(notified, 1);
    });

    test('a deliberate sign-out suppresses late 401s until the next session', () {
      final sm = SessionManager();
      sm.beginSignOut();
      sm.markSessionInvalidated(SessionEndReason.deviceSessionEnded);
      expect(sm.isSessionInvalidated, isFalse);
      sm.startNewSession();
      sm.markSessionInvalidated(SessionEndReason.expired);
      expect(sm.reason, SessionEndReason.expired);
    });

    test('offline notices are throttled', () {
      final sm = SessionManager();
      sm.reportConnectivityProblem();
      sm.reportConnectivityProblem();
      expect(sm.connectivityNoticeCount, 1);
      expect(sm.isSessionInvalidated, isFalse);
    });
  });

  test('device-session wording never claims a login from another device', () {
    final title = SessionInvalidatedModal.titleFor(SessionEndReason.deviceSessionEnded);
    final message = SessionInvalidatedModal.messageFor(SessionEndReason.deviceSessionEnded);
    expect(title, 'Please sign in again');
    expect(message.toLowerCase(), isNot(contains('logged in from another device')));
    expect(message, contains('app update'));
  });

  testWidgets('the overlay covers any screen when the session ends, and shows offline notices',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      builder: (context, child) => SessionEndedOverlay(
        onSignInRequested: () {},
        child: child!,
      ),
      // A screen outside the tab shell, e.g. a reader.
      home: const Scaffold(body: Text('Reader')),
    ));

    SessionManager().reportConnectivityProblem();
    await tester.pump();
    expect(find.textContaining("You're offline"), findsOneWidget);
    expect(find.text('Please sign in again'), findsNothing);

    SessionManager().markSessionInvalidated(SessionEndReason.deviceSessionEnded);
    await tester.pump();
    expect(find.text('Please sign in again'), findsOneWidget);
    expect(find.text('Reader'), findsOneWidget);

    SessionManager().clearSessionInvalidation();
    await tester.pump();
    expect(find.text('Please sign in again'), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });
}
