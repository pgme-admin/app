// A refused join (the server gives no meeting signature: class not open, no
// meeting, no access) must never touch the Zoom SDK. On iOS the old flow
// initialised MobileRTC, then on the refusal uninitialised and re-initialised
// it to retry, and MobileRTC crashed (EXC_BAD_ACCESS, simulator, 28 Nov).
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/zoom_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Refuses the signature like the backend does for a class that is not open.
class _Refusing implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    return ResponseBody.fromString(
      jsonEncode({
        'success': false,
        'error_code': 'CLASS_NOT_STARTED',
        'message': 'The next class starts on Wed 2 Dec at 7:00 PM IST.',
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
  final sdkCalls = <String>[];

  setUp(() {
    sdkCalls.clear();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('flutter_zoom_meeting_sdk'), (call) async {
      sdkCalls.add(call.method);
      return {'isSuccess': true, 'message': 'ok', 'action': call.method, 'params': <String, dynamic>{}};
    });
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async => call.method == 'readAll' ? <String, String>{} : null);
    SharedPreferences.setMockInitialValues({});
    ApiService().dio.httpClientAdapter = _Refusing();
  });

  test('a refused signature is a server refusal and never reaches the Zoom SDK', () async {
    final service = ZoomMeetingService();
    Object? thrown;
    try {
      await service.joinMeeting(sessionId: 's1', displayName: 'PGME Student');
    } catch (e) {
      thrown = e;
    }
    expect(thrown, isA<ZoomServerRefusedException>());
    // Still a ZoomJoinException, so the workshop page's handler shows it as before.
    expect(thrown, isA<ZoomJoinException>());
    expect(sdkCalls, isEmpty, reason: 'no initZoom / authZoom / unInitZoom on a refusal');
  });

  test('resetSDK never uninitialises an SDK this service did not start', () async {
    await ZoomMeetingService().resetSDK();
    expect(sdkCalls, isEmpty);
  });
}
