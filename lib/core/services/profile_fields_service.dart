import 'package:flutter/foundation.dart';
import 'package:pgme/core/models/profile_field_rules.dart';
import 'package:pgme/core/services/api_service.dart';

/// The student profile field rules from the server, kept for a few minutes.
///
/// Never throws: when the server cannot be reached, or is older than the
/// rules (404), the last rules read or [ProfileFieldRules.fallback] (the
/// app's behaviour from before) are returned.
class ProfileFieldsService {
  static final ProfileFieldsService _instance = ProfileFieldsService._internal();
  factory ProfileFieldsService() => _instance;
  ProfileFieldsService._internal();

  /// Public endpoint (no sign-in needed). Kept here, not in api_constants.
  static const String path = '/app-settings/profile-fields';
  static const Duration _keep = Duration(minutes: 5);

  ProfileFieldRules? _cached;
  DateTime? _cachedAt;

  /// The rules read last in this session, without waiting (null before the first read).
  ProfileFieldRules? get cached => _cached;

  Future<ProfileFieldRules> getRules({bool forceRefresh = false}) async {
    final at = _cachedAt;
    if (!forceRefresh && _cached != null && at != null && DateTime.now().difference(at) < _keep) {
      return _cached!;
    }
    try {
      final response = await ApiService().dio.get(path).timeout(const Duration(seconds: 10));
      final body = response.data;
      if (response.statusCode == 200 && body is Map && body['success'] == true && body['data'] is Map) {
        final rules = ProfileFieldRules.fromJson(Map<String, dynamic>.from(body['data'] as Map));
        if (rules.fromServer) {
          _cached = rules;
          _cachedAt = DateTime.now();
          return rules;
        }
      }
    } catch (e) {
      debugPrint('ProfileFieldsService: rules not loaded, using the app defaults: $e');
    }
    return _cached ?? ProfileFieldRules.fallback();
  }

  @visibleForTesting
  void clear() {
    _cached = null;
    _cachedAt = null;
  }
}
