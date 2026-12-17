import 'package:flutter/foundation.dart';

/// Why the signed-in session ended. Decides the wording the user sees.
///
/// Backends from Phase 3 on send the cause with `SESSION_TERMINATED` as
/// `details.reason`; [fromServer] maps it. Older backends send no reason, and
/// then the neutral [deviceSessionEnded] / [expired] wording is used.
enum SessionEndReason {
  /// An authenticated request came back 401 `SESSION_TERMINATED` without a
  /// reason the app knows: the server has no active session for this device
  /// id. That happens when this device was signed out from another device or
  /// by an admin, when it sat idle past the refresh-token lifetime, and also
  /// when the app starts sending a different device id (e.g. after updating
  /// from a build that used the OS device id). The server could not tell
  /// these apart, so the message must not claim "another device".
  deviceSessionEnded,

  /// The access token was rejected and the refresh token was rejected too
  /// (expired, invalid, or the account is gone), or the server said
  /// `expired`. Plain "session expired".
  expired,

  /// `signed_out_by_admin`: PGME support signed this device out (or the
  /// account was blocked).
  signedOutByAdmin,

  /// `device_limit`: the student signed in on another device while the
  /// account was at its device limit. The only reason that may say "you
  /// signed in on another device".
  deviceLimit,

  /// `signed_out_elsewhere`: the student signed this device out from another
  /// of their devices (or chose "sign out everywhere").
  signedOutElsewhere;

  /// The reason for a server's `details.reason`, or [fallback] when the
  /// server sent none or one this build does not know.
  static SessionEndReason fromServer(
    String? code, {
    SessionEndReason fallback = SessionEndReason.deviceSessionEnded,
  }) {
    switch (code) {
      case 'signed_out_by_admin':
        return SessionEndReason.signedOutByAdmin;
      case 'device_limit':
        return SessionEndReason.deviceLimit;
      case 'signed_out_elsewhere':
        return SessionEndReason.signedOutElsewhere;
      case 'expired':
        return SessionEndReason.expired;
      default:
        // 'signed_out', 'session_ended', null, or a code added later.
        return fallback;
    }
  }
}

/// Singleton that carries session state from the API interceptor to the UI.
///
/// The interceptor reports; the app-level [SessionEndedOverlay] listens and
/// shows the message on whatever screen is open (it is mounted above the
/// navigator, so readers, video, downloads and dialogs are covered too).
class SessionManager extends ChangeNotifier {
  static final SessionManager _instance = SessionManager._internal();
  factory SessionManager() => _instance;
  SessionManager._internal();

  SessionEndReason? _reason;

  /// Set while the user is signing out on purpose, so late 401s from
  /// requests already in flight don't pop "session ended" over the login
  /// screen. Cleared when a new session starts.
  bool _signingOut = false;

  DateTime? _lastConnectivityNotice;
  int _connectivityNoticeCount = 0;

  /// Check if current session has been invalidated.
  bool get isSessionInvalidated => _reason != null;

  /// Why it ended, or null while the session is fine.
  SessionEndReason? get reason => _reason;

  /// Increments each time [reportConnectivityProblem] decides the user should
  /// be told; listeners show a non-blocking "offline" notice when it changes.
  int get connectivityNoticeCount => _connectivityNoticeCount;

  /// Mark session as invalidated (called by API interceptor on a terminal 401).
  void markSessionInvalidated([SessionEndReason reason = SessionEndReason.expired]) {
    if (_signingOut) return;
    // Keep the first reason: later 401s from parallel requests are echoes.
    if (_reason != null) return;
    _reason = reason;
    notifyListeners();
  }

  /// Clear the invalidation flag (called after user acknowledges logout).
  void clearSessionInvalidation() {
    if (_reason == null) return;
    _reason = null;
    notifyListeners();
  }

  /// Call before a deliberate sign-out.
  void beginSignOut() => _signingOut = true;

  /// Call when a new session starts (successful sign-in).
  void startNewSession() {
    _signingOut = false;
    clearSessionInvalidation();
  }

  /// The server couldn't be reached while refreshing the session. The user
  /// stays signed in; tell them once in a while rather than on every request.
  void reportConnectivityProblem() {
    final now = DateTime.now();
    final last = _lastConnectivityNotice;
    if (last != null && now.difference(last) < const Duration(seconds: 30)) return;
    _lastConnectivityNotice = now;
    _connectivityNoticeCount++;
    notifyListeners();
  }

  @visibleForTesting
  void resetForTesting() {
    _reason = null;
    _signingOut = false;
    _lastConnectivityNotice = null;
    _connectivityNoticeCount = 0;
  }
}
