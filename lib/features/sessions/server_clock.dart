import 'dart:io' show HttpDate;

import 'package:dio/dio.dart';

/// The server's idea of "now", for live-class timing.
///
/// Every API response carries the server's time in its HTTP `Date` header.
/// When the phone's clock differs from it by a minute or more (a clock set by
/// hand, a dead battery reset, a wrong time zone with automatic time off),
/// [now] corrects the phone's clock by that difference. Smaller differences
/// are network delay and are ignored, so the clock never jitters. Until a
/// response with a `Date` header arrives, [now] is the phone's own clock.
class ServerClock {
  ServerClock._();

  /// Differences below this are network delay, not a wrong clock.
  static const Duration threshold = Duration(seconds: 60);

  static Duration _offset = Duration.zero;
  static final Expando<bool> _attached = Expando<bool>('ServerClock');

  /// Server time minus phone time (zero when the phone is right).
  static Duration get offset => _offset;

  /// The phone's clock corrected to the server's.
  static DateTime now() => DateTime.now().add(_offset);

  /// Records the server's time seen in a response received at [receivedAt]
  /// (the phone's clock; defaults to now).
  static void record(DateTime serverTime, {DateTime? receivedAt}) {
    final diff = serverTime.toUtc().difference((receivedAt ?? DateTime.now()).toUtc());
    _offset = diff.abs() >= threshold ? diff : Duration.zero;
  }

  /// Records an HTTP `Date` header value; ignores a missing or odd one.
  ///
  /// The production API sits behind CloudFront. A response served from a
  /// cache carries the `Date` of when it was first fetched, so a cache hit
  /// ([cacheStatus] such as "Hit from cloudfront") is ignored, and an `Age`
  /// header (seconds the response spent in a cache) is added to the date.
  static void recordHttpDate(
    String? value, {
    DateTime? receivedAt,
    String? age,
    String? cacheStatus,
  }) {
    if (value == null || value.trim().isEmpty) return;
    final cache = (cacheStatus ?? '').trim().toLowerCase();
    if (cache.startsWith('hit') || cache.contains('refreshhit')) return;
    try {
      final ageSeconds = int.tryParse((age ?? '').trim()) ?? 0;
      final served = HttpDate.parse(value.trim())
          .add(Duration(seconds: ageSeconds < 0 ? 0 : ageSeconds));
      record(served, receivedAt: receivedAt);
    } catch (_) {
      // An unreadable header says nothing about the clock.
    }
  }

  static void _recordHeaders(Headers? headers) {
    if (headers == null) return;
    recordHttpDate(
      headers.value('date'),
      age: headers.value('age'),
      cacheStatus: headers.value('x-cache'),
    );
  }

  /// Watches [dio]'s responses for the server's time. Safe to call often:
  /// each client is watched once. The watcher only reads a header.
  static void attach(Dio dio) {
    if (_attached[dio] == true) return;
    _attached[dio] = true;
    dio.interceptors.add(InterceptorsWrapper(
      onResponse: (response, handler) {
        _recordHeaders(response.headers);
        handler.next(response);
      },
      onError: (error, handler) {
        _recordHeaders(error.response?.headers);
        handler.next(error);
      },
    ));
  }

  /// Tests only: forget what was recorded.
  static void reset() => _offset = Duration.zero;
}
