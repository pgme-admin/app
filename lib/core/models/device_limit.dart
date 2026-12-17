import 'dart:convert';

/// One of the student's signed-in devices, as listed when a sign-in is
/// refused at the device limit (`details.devices`).
class DeviceLimitDevice {
  final String sessionId;
  final String deviceName;
  final String deviceType;

  /// `app` or `web_store`.
  final String client;
  final DateTime? lastActive;
  final DateTime? firstSeenAt;

  const DeviceLimitDevice({
    required this.sessionId,
    required this.deviceName,
    required this.deviceType,
    this.client = 'app',
    this.lastActive,
    this.firstSeenAt,
  });

  bool get isWebStore => client == 'web_store';

  static DateTime? _date(dynamic v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

  static DeviceLimitDevice? fromJson(dynamic json) {
    if (json is! Map) return null;
    final id = json['session_id'];
    if (id is! String || id.isEmpty) return null;
    final name = json['device_name'];
    return DeviceLimitDevice(
      sessionId: id,
      deviceName: name is String && name.trim().isNotEmpty ? name.trim() : 'Unknown device',
      deviceType: json['device_type'] is String ? json['device_type'] as String : '',
      client: json['client'] is String ? json['client'] as String : 'app',
      lastActive: _date(json['last_active']),
      firstSeenAt: _date(json['first_seen_at']),
    );
  }
}

/// A sign-in the server refused because the account is at its device limit
/// (409 `DEVICE_LIMIT_REACHED`). Carries the devices to choose from and the
/// one-time ticket that finishes this sign-in once the student signs one of
/// them out, without asking for a new OTP.
class DeviceLimitException implements Exception {
  final String message;
  final int maxDevices;
  final List<DeviceLimitDevice> devices;
  final String resolveToken;
  final DateTime expiresAt;

  DeviceLimitException({
    required this.message,
    required this.maxDevices,
    required this.devices,
    required this.resolveToken,
    required this.expiresAt,
  });

  bool get isExpired => DateTime.now().isAfter(expiresAt);

  /// The refusal in a server answer, or null when the answer is something else.
  static DeviceLimitException? fromResponse(dynamic data, {DateTime? now}) {
    dynamic parsed = data;
    if (data is String) {
      try {
        parsed = jsonDecode(data);
      } catch (_) {
        return null;
      }
    }
    if (parsed is! Map || parsed['error_code'] != 'DEVICE_LIMIT_REACHED') return null;
    final details = parsed['details'];
    if (details is! Map) return null;
    final token = details['resolve_token'];
    if (token is! String || token.isEmpty) return null;
    final seconds = details['resolve_expires_in'] is num ? (details['resolve_expires_in'] as num).toInt() : 600;
    final rawDevices = details['devices'] is List ? details['devices'] as List : const [];
    final max = details['max_devices'] is num ? (details['max_devices'] as num).toInt() : 0;
    return DeviceLimitException(
      message: parsed['message'] is String
          ? parsed['message'] as String
          : 'This account is signed in on the most devices it allows.',
      maxDevices: max,
      devices: rawDevices.map(DeviceLimitDevice.fromJson).whereType<DeviceLimitDevice>().toList(),
      resolveToken: token,
      // A little early, so the app never sends a ticket the server just dropped.
      expiresAt: (now ?? DateTime.now()).add(Duration(seconds: seconds > 30 ? seconds - 15 : seconds)),
    );
  }

  @override
  String toString() => 'Exception: $message';
}

/// The one-time ticket of a refused sign-in expired or was used
/// (401 `DEVICE_LIMIT_TICKET_EXPIRED`): the student has to sign in again.
class DeviceLimitTicketExpiredException implements Exception {
  final String message;
  DeviceLimitTicketExpiredException([this.message = 'This sign-in has expired. Please sign in again.']);

  @override
  String toString() => 'Exception: $message';
}
