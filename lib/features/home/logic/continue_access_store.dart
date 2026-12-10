import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:pgme/features/home/logic/for_you_plan.dart';

/// The last access answers the server gave for watched videos, kept on the
/// phone so the offline "Continue" fallback applies the same check.
///
/// The cached last-watched video itself (OfflineStorageService) is written by
/// the player too, without any access information, and is not tied to a
/// user. This ledger is keyed by user and video: a video the server never
/// confirmed for this user is not offered offline.
class ContinueAccessStore {
  static const _key = 'pgme_home_continue_access_v1';
  static const _maxEntries = 8;

  Future<void> save(String userId, String videoId, ContinueAccess access) async {
    if (userId.isEmpty || videoId.isEmpty || access.hasAccess == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = _read(prefs);
      final entries = data['user'] == userId
          ? Map<String, dynamic>.from(data['entries'] as Map? ?? const {})
          : <String, dynamic>{};
      entries.remove(videoId);
      entries[videoId] = {
        ...access.toJson(),
        'checked_at': DateTime.now().toUtc().toIso8601String(),
      };
      while (entries.length > _maxEntries) {
        entries.remove(entries.keys.first);
      }
      await prefs.setString(_key, jsonEncode({'user': userId, 'entries': entries}));
    } catch (_) {
      // Best effort: without it the offline card is simply not offered.
    }
  }

  Future<ContinueAccess?> lookup(String userId, String videoId) async {
    if (userId.isEmpty || videoId.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = _read(prefs);
      if (data['user'] != userId) return null;
      final entry = (data['entries'] as Map?)?[videoId];
      if (entry is! Map) return null;
      return ContinueAccess.fromJson(Map<String, dynamic>.from(entry));
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _read(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final v = jsonDecode(raw);
      return v is Map<String, dynamic> ? v : const {};
    } catch (_) {
      return const {};
    }
  }
}
