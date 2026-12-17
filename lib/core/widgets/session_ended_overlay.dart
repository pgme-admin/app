import 'package:flutter/material.dart';
import 'package:pgme/core/services/session_manager.dart';
import 'package:pgme/features/auth/widgets/session_invalidated_modal.dart';

/// Messenger for app-wide notices that aren't tied to one screen.
/// Passed to `MaterialApp.router(scaffoldMessengerKey: ...)`.
final GlobalKey<ScaffoldMessengerState> rootScaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// The one place that reacts to the session ending, for every screen.
///
/// Mounted from `MaterialApp.router`'s builder, i.e. above the navigator, so
/// the "please sign in again" card covers whatever is open: the tab shell,
/// but also profile, the PDF/EPUB readers, downloads, package pages, the
/// video player and any dialog. It used to live inside `AppScaffold` only,
/// so on those screens the session silently died and requests just failed.
///
/// It also shows the non-blocking "offline" notice when a session refresh
/// couldn't reach the server (the user stays signed in).
class SessionEndedOverlay extends StatefulWidget {
  final Widget child;

  /// Navigate to the login screen. Called after the local sign-out.
  final VoidCallback onSignInRequested;

  const SessionEndedOverlay({
    super.key,
    required this.child,
    required this.onSignInRequested,
  });

  @override
  State<SessionEndedOverlay> createState() => _SessionEndedOverlayState();
}

class _SessionEndedOverlayState extends State<SessionEndedOverlay> {
  final SessionManager _session = SessionManager();
  late int _seenNotices;

  @override
  void initState() {
    super.initState();
    _seenNotices = _session.connectivityNoticeCount;
    _session.addListener(_onSessionChanged);
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    if (_session.connectivityNoticeCount != _seenNotices) {
      _seenNotices = _session.connectivityNoticeCount;
      // A session that has just ended takes precedence over "offline".
      if (!_session.isSessionInvalidated) {
        rootScaffoldMessengerKey.currentState
          ?..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(
            content: Text(
              "You're offline or we couldn't reach the server. You're still signed in; we'll try again.",
            ),
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 4),
          ));
      }
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final reason = _session.reason;
    return Stack(
      children: [
        widget.child,
        if (reason != null)
          Positioned.fill(
            child: SessionInvalidatedModal(
              reason: reason,
              onAcknowledged: widget.onSignInRequested,
            ),
          ),
      ],
    );
  }
}
