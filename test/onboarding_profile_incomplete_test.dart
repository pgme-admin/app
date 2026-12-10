// A student who closed the app after OTP, before the profile form, reopens it:
// the splash sends them to subject selection, and finishing onboarding is
// refused with PROFILE_INCOMPLETE. That must surface as a typed exception so
// the screen can send them to the profile form instead of a dead-end error.
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/onboarding_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Server implements HttpClientAdapter {
  _Server(this.code);
  final String code;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    return ResponseBody.fromString(
      jsonEncode({
        'success': false,
        'error_code': code,
        'message': 'Please complete your profile before proceeding. Missing: UG College',
        'details': {
          'fields': [
            {'key': 'ug_college', 'label': 'UG College'}
          ]
        },
      }),
      400,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async => call.method == 'readAll' ? <String, String>{} : null);
    SharedPreferences.setMockInitialValues({});
  });

  test('PROFILE_INCOMPLETE becomes ProfileIncompleteException', () async {
    ApiService().dio.httpClientAdapter = _Server('PROFILE_INCOMPLETE');
    await expectLater(
      OnboardingService().completeOnboarding(),
      throwsA(isA<ProfileIncompleteException>()),
    );
  });

  test('any other refusal stays a plain error', () async {
    ApiService().dio.httpClientAdapter = _Server('SOMETHING_ELSE');
    await expectLater(
      OnboardingService().completeOnboarding(),
      throwsA(isNot(isA<ProfileIncompleteException>())),
    );
  });
}
