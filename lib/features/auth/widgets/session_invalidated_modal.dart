import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/services/session_manager.dart';
import 'package:pgme/features/auth/providers/auth_provider.dart';
import 'package:pgme/core/utils/responsive_helper.dart';

/// Blocking "please sign in again" card shown by [SessionEndedOverlay].
///
/// The wording follows what the server can actually tell us. Backends from
/// Phase 3 on send the cause (`details.reason`); without it a
/// `SESSION_TERMINATED` only means "no active session for this device id",
/// which covers being signed out from another device but also an app update
/// that changed the device id. Only [SessionEndReason.deviceLimit] (the
/// server says another device signed in at the device limit) may say "you
/// signed in on another device".
class SessionInvalidatedModal extends StatelessWidget {
  final SessionEndReason reason;

  /// Called after local sign-out; navigates to the login screen.
  final VoidCallback onAcknowledged;

  const SessionInvalidatedModal({
    super.key,
    required this.reason,
    required this.onAcknowledged,
  });

  static String titleFor(SessionEndReason reason) => switch (reason) {
        SessionEndReason.deviceSessionEnded => 'Please sign in again',
        SessionEndReason.expired => 'Session expired',
        SessionEndReason.signedOutByAdmin => 'Signed out by PGME support',
        SessionEndReason.deviceLimit => 'Signed in on another device',
        SessionEndReason.signedOutElsewhere => 'Signed out from another device',
      };

  static String messageFor(SessionEndReason reason) => switch (reason) {
        SessionEndReason.deviceSessionEnded =>
          'You have been signed out on this device. This can happen after an app update, '
              'or if this device was signed out from another device. Sign in again to continue.',
        SessionEndReason.expired =>
          'Your session has expired. Please sign in again to continue.',
        SessionEndReason.signedOutByAdmin =>
          'PGME support signed this device out of your account. Sign in again to continue. '
              'If you did not expect this, contact support.',
        SessionEndReason.deviceLimit =>
          'You signed in on another device, and your account can be used on a limited '
              'number of devices at a time, so this device was signed out. Sign in again '
              'to use it here.',
        SessionEndReason.signedOutElsewhere =>
          'This device was signed out from another of your devices. Sign in again to continue.',
      };

  @override
  Widget build(BuildContext context) {
    final isTablet = ResponsiveHelper.isTablet(context);

    return PopScope(
      canPop: false, // Prevent back button from dismissing
      child: Material(
        color: Colors.black.withValues(alpha: 0.7),
        child: Center(
          child: Container(
            width: isTablet ? 480 : 320,
            margin: const EdgeInsets.symmetric(horizontal: 24),
            padding: EdgeInsets.all(isTablet ? 32 : 24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(isTablet ? 24 : 16),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Warning Icon
                Container(
                  width: isTablet ? 80 : 64,
                  height: isTablet ? 80 : 64,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF6B6B),
                    borderRadius: BorderRadius.circular(isTablet ? 20 : 16),
                  ),
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: isTablet ? 44 : 36,
                    color: Colors.white,
                  ),
                ),
                SizedBox(height: isTablet ? 24 : 20),

                // Title
                Text(
                  titleFor(reason),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: isTablet ? 26 : 22,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF000000),
                  ),
                ),
                SizedBox(height: isTablet ? 12 : 10),

                // Message
                Text(
                  messageFor(reason),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: isTablet ? 16 : 14,
                    fontWeight: FontWeight.w400,
                    height: 1.5,
                    color: const Color(0xFF666666),
                  ),
                ),
                SizedBox(height: isTablet ? 32 : 24),

                // Logout Button
                SizedBox(
                  width: double.infinity,
                  height: isTablet ? 56 : 48,
                  child: ElevatedButton(
                    onPressed: () async {
                      final authProvider = context.read<AuthProvider>();
                      await authProvider.handleSessionInvalidationLogout();
                      onAcknowledged();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0000D1),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(isTablet ? 28 : 24),
                      ),
                      elevation: 0,
                    ),
                    child: Text(
                      'Sign in',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: isTablet ? 18 : 16,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
