import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pgme/core/constants/api_constants.dart';
import 'package:pgme/core/models/device_limit.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/session_manager.dart';
import 'package:pgme/core/widgets/session_ended_overlay.dart';
import 'package:pgme/features/auth/providers/auth_provider.dart';
import 'package:pgme/features/auth/screens/device_limit_screen.dart';
import 'package:pgme/features/auth/widgets/session_invalidated_modal.dart';

/// Answers every request with [status] and [body]; never reaches the network.
class _FixedAdapter implements HttpClientAdapter {
  final int status;
  final Map<String, dynamic> body;
  final List<RequestOptions> seen = [];
  _FixedAdapter(this.status, this.body);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream, Future<void>? cancelFuture) async {
    seen.add(options);
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _terminated(String? reason) => {
      'success': false,
      'message': 'Session ended',
      'error_code': 'SESSION_TERMINATED',
      if (reason != null) 'details': {'reason': reason, 'ended_at': null},
    };

Map<String, dynamic> _refusal() => {
      'success': false,
      'message': 'You are already signed in on 1 device (iPhone 15). This account can be signed in on 1 device at a time. Sign out on one of them, then sign in again.',
      'error_code': 'DEVICE_LIMIT_REACHED',
      'details': {
        'max_devices': 1,
        'resolve_token': 'ticket-abc',
        'resolve_expires_in': 600,
        'devices': [
          {
            'session_id': '6b0923bc837702f103239a55',
            'device_name': 'iPhone 15',
            'device_type': 'iOS',
            'client': 'app',
            'last_active': DateTime.now().subtract(const Duration(hours: 3)).toUtc().toIso8601String(),
            'first_seen_at': '2026-10-01T10:00:00.000Z',
          },
          {'session_id': '6b0923bc837702f103239a56', 'device_name': 'Chrome on macOS', 'device_type': 'Web', 'client': 'web_store'},
          {'device_name': 'no id, dropped'},
        ],
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SessionManager().resetForTesting());

  group('reason codes from the server', () {
    test('each code maps to its own reason; unknown or missing codes stay neutral', () {
      expect(SessionEndReason.fromServer('signed_out_by_admin'), SessionEndReason.signedOutByAdmin);
      expect(SessionEndReason.fromServer('device_limit'), SessionEndReason.deviceLimit);
      expect(SessionEndReason.fromServer('signed_out_elsewhere'), SessionEndReason.signedOutElsewhere);
      expect(SessionEndReason.fromServer('expired'), SessionEndReason.expired);
      expect(SessionEndReason.fromServer('session_ended'), SessionEndReason.deviceSessionEnded);
      expect(SessionEndReason.fromServer('signed_out'), SessionEndReason.deviceSessionEnded);
      expect(SessionEndReason.fromServer(null), SessionEndReason.deviceSessionEnded);
      expect(SessionEndReason.fromServer('something_new'), SessionEndReason.deviceSessionEnded);
      expect(SessionEndReason.fromServer(null, fallback: SessionEndReason.expired), SessionEndReason.expired);
    });

    test('details.reason is read from a map or a JSON string, and is optional', () {
      expect(ApiService.terminationReasonOf(_terminated('device_limit')), 'device_limit');
      expect(ApiService.terminationReasonOf(jsonEncode(_terminated('expired'))), 'expired');
      expect(ApiService.terminationReasonOf(_terminated(null)), isNull);
      expect(ApiService.terminationReasonOf('not json'), isNull);
      expect(ApiService.terminationReasonOf(null), isNull);
    });
  });

  group('wording', () {
    const reasons = SessionEndReason.values;

    test('only the device limit says the student signed in on another device', () {
      for (final r in reasons) {
        final text = '${SessionInvalidatedModal.titleFor(r)} ${SessionInvalidatedModal.messageFor(r)}'.toLowerCase();
        expect(text, isNot(contains('logged in from another device')), reason: '$r');
        if (r == SessionEndReason.deviceLimit) {
          expect(text, contains('signed in on another device'));
        } else {
          expect(text, isNot(contains('signed in on another device')), reason: '$r');
        }
      }
    });

    test('each reason has its own title and explains what happened', () {
      expect(SessionInvalidatedModal.titleFor(SessionEndReason.signedOutByAdmin), 'Signed out by PGME support');
      expect(SessionInvalidatedModal.messageFor(SessionEndReason.signedOutByAdmin), contains('contact support'));
      expect(SessionInvalidatedModal.messageFor(SessionEndReason.signedOutElsewhere), contains('signed out from another of your devices'));
      expect(SessionInvalidatedModal.messageFor(SessionEndReason.expired), contains('expired'));
      expect(SessionInvalidatedModal.messageFor(SessionEndReason.deviceLimit), contains('limited number of devices'));
      // The neutral wording for old backends is unchanged
      expect(SessionInvalidatedModal.messageFor(SessionEndReason.deviceSessionEnded), contains('app update'));
      expect(reasons.map(SessionInvalidatedModal.titleFor).toSet(), hasLength(reasons.length));
    });
  });

  group('the interceptor uses the reason', () {
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({ApiConstants.accessTokenKey: 'access-token'});
      SharedPreferences.setMockInitialValues({});
    });

    Future<SessionEndReason?> call(String path, Map<String, dynamic> body) async {
      final dio = ApiService().dio;
      final previous = dio.httpClientAdapter;
      dio.httpClientAdapter = _FixedAdapter(401, body);
      try {
        await dio.get(path);
      } catch (_) {
        // expected: the 401 is passed on
      } finally {
        dio.httpClientAdapter = previous;
      }
      return SessionManager().reason;
    }

    test('SESSION_TERMINATED with signed_out_by_admin', () async {
      expect(await call('/users/profile', _terminated('signed_out_by_admin')), SessionEndReason.signedOutByAdmin);
    });

    test('SESSION_TERMINATED with device_limit', () async {
      expect(await call('/users/profile', _terminated('device_limit')), SessionEndReason.deviceLimit);
    });

    test('SESSION_TERMINATED from an older backend (no reason) stays neutral', () async {
      expect(await call('/users/profile', _terminated(null)), SessionEndReason.deviceSessionEnded);
    });

    test('a refused refresh says why; without a reason it reads as expired', () async {
      expect(await call(ApiConstants.refreshToken, _terminated('signed_out_elsewhere')), SessionEndReason.signedOutElsewhere);
      SessionManager().resetForTesting();
      // The first answer signed the app out (storage cleared); sign it back in
      FlutterSecureStorage.setMockInitialValues({ApiConstants.accessTokenKey: 'access-token'});
      expect(await call(ApiConstants.refreshToken, _terminated(null)), SessionEndReason.expired);
    });
  });

  group('refused at the device limit', () {
    test('the refusal is read with its devices and ticket', () {
      final now = DateTime(2026, 11, 27, 12);
      final limit = DeviceLimitException.fromResponse(_refusal(), now: now)!;
      expect(limit.maxDevices, 1);
      expect(limit.resolveToken, 'ticket-abc');
      expect(limit.devices.map((d) => d.deviceName), ['iPhone 15', 'Chrome on macOS']);
      expect(limit.devices.last.isWebStore, isTrue);
      expect(limit.expiresAt.isAfter(now.add(const Duration(minutes: 9))), isTrue);
      expect(limit.toString(), contains('iPhone 15'));
      expect(DeviceLimitException.fromResponse(_terminated('expired')), isNull);
      expect(DeviceLimitException.fromResponse(jsonEncode(_refusal())), isNotNull);
    });

    test('screen wording', () {
      final limit = DeviceLimitException.fromResponse(_refusal())!;
      expect(DeviceLimitScreen.messageFor(limit), 'Your account can be signed in on 1 device at a time. Sign out of one below to continue on this device.');
      final now = DateTime(2026, 11, 27, 12);
      expect(DeviceLimitScreen.lastActiveLabel(now.subtract(const Duration(minutes: 2)), now: now), 'Active now');
      expect(DeviceLimitScreen.lastActiveLabel(now.subtract(const Duration(hours: 1)), now: now), 'Last active 1 hour ago');
      expect(DeviceLimitScreen.lastActiveLabel(now.subtract(const Duration(days: 3)), now: now), 'Last active 3 days ago');
      expect(DeviceLimitScreen.lastActiveLabel(null), 'Last active: not known');
      expect(DeviceLimitScreen.deviceKind(limit.devices.last), 'Web store');
    });

    testWidgets('lists the devices the server returned, each with a way to sign it out', (tester) async {
      final auth = AuthProvider();
      auth.debugSetPendingDeviceLimit(DeviceLimitException.fromResponse(_refusal()));
      await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: const MaterialApp(home: DeviceLimitScreen()),
      ));
      expect(find.text('Device limit reached'), findsOneWidget);
      expect(find.text('iPhone 15'), findsOneWidget);
      expect(find.text('Chrome on macOS'), findsOneWidget);
      expect(find.text('Sign out'), findsNWidgets(2));
      expect(find.text('Not now'), findsOneWidget);
      expect(find.textContaining('Last active 3 hours ago'), findsOneWidget);
    });

    testWidgets('an expired ticket asks to sign in again', (tester) async {
      final auth = AuthProvider();
      auth.debugSetPendingDeviceLimit(null);
      await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: const MaterialApp(home: DeviceLimitScreen()),
      ));
      expect(find.text('This sign-in has expired. Please sign in again.'), findsOneWidget);
      expect(find.text('Sign in again'), findsOneWidget);
      expect(find.text('Sign out'), findsNothing);
    });
  });

  testWidgets('the app-wide card shows the server reason, and offline still never signs out', (tester) async {
    await tester.pumpWidget(MaterialApp(
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      builder: (context, child) => SessionEndedOverlay(onSignInRequested: () {}, child: child!),
      home: const Scaffold(body: Text('Reader')),
    ));
    SessionManager().reportConnectivityProblem();
    await tester.pump();
    expect(SessionManager().isSessionInvalidated, isFalse);
    expect(find.textContaining("You're offline"), findsOneWidget);

    SessionManager().markSessionInvalidated(SessionEndReason.signedOutByAdmin);
    await tester.pump();
    expect(find.text('Signed out by PGME support'), findsOneWidget);
    SessionManager().clearSessionInvalidation();
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });
}
