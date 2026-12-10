import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/models/device_limit.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/features/auth/providers/auth_provider.dart';

/// Shown when the server refused this sign-in because the account is at its
/// device limit. Lists the signed-in devices the server returned; signing
/// one out finishes this sign-in with the refusal's ticket (no new OTP).
class DeviceLimitScreen extends StatefulWidget {
  const DeviceLimitScreen({super.key});

  /// Title and explanation for a refusal, kept here so they can be tested.
  static String titleFor(DeviceLimitException limit) => 'Device limit reached';

  static String messageFor(DeviceLimitException limit) {
    final max = limit.maxDevices;
    if (max <= 0) {
      return 'Your account is signed in on the most devices it allows. '
          'Sign out of one below to continue on this device.';
    }
    return 'Your account can be signed in on $max ${max == 1 ? 'device' : 'devices'} at a time. '
        'Sign out of one below to continue on this device.';
  }

  static String deviceKind(DeviceLimitDevice d) {
    if (d.isWebStore) return 'Web store';
    switch (d.deviceType) {
      case 'iOS':
        return 'iPhone or iPad';
      case 'Android':
        return 'Android';
      case 'Tablet':
        return 'Tablet';
      case 'Web':
        return 'Browser';
      default:
        return 'Device';
    }
  }

  static String lastActiveLabel(DateTime? lastActive, {DateTime? now}) {
    if (lastActive == null) return 'Last active: not known';
    final diff = (now ?? DateTime.now()).difference(lastActive);
    if (diff.inMinutes < 5) return 'Active now';
    if (diff.inMinutes < 60) return 'Last active ${diff.inMinutes} minutes ago';
    if (diff.inHours < 24) return 'Last active ${diff.inHours} ${diff.inHours == 1 ? 'hour' : 'hours'} ago';
    return 'Last active ${diff.inDays} ${diff.inDays == 1 ? 'day' : 'days'} ago';
  }

  @override
  State<DeviceLimitScreen> createState() => _DeviceLimitScreenState();
}

class _DeviceLimitScreenState extends State<DeviceLimitScreen> {
  static const Color _blue = Color(0xFF0000D1);

  String? _busySessionId;
  String? _error;
  bool _expired = false;

  Future<void> _signOut(DeviceLimitDevice device) async {
    if (_busySessionId != null) return;
    setState(() {
      _busySessionId = device.sessionId;
      _error = null;
    });
    final provider = context.read<AuthProvider>();
    try {
      await provider.resolveDeviceLimit([device.sessionId]);
      if (!mounted) return;
      if (!provider.onboardingCompleted) {
        context.go('/data-collection');
      } else {
        context.go('/home');
      }
    } on DeviceLimitException {
      // Still no room (another device signed in meanwhile): the list updated.
      if (mounted) setState(() => _error = 'There is still no free place. Sign out of one more device.');
    } on DeviceLimitTicketExpiredException catch (e) {
      if (mounted) {
        setState(() {
          _expired = true;
          _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceAll('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busySessionId = null);
    }
  }

  void _backToLogin() {
    context.read<AuthProvider>().cancelDeviceLimit();
    context.go('/login');
  }

  @override
  Widget build(BuildContext context) {
    final isTablet = ResponsiveHelper.isTablet(context);
    final limit = context.watch<AuthProvider>().pendingDeviceLimit;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _backToLogin();
      },
      child: Scaffold(
        backgroundColor: _blue,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: isTablet ? 32 : 24, vertical: 20),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: isTablet ? 520 : 360),
                child: _card(context, limit, isTablet),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, DeviceLimitException? limit, bool isTablet) {
    final expired = _expired || limit == null || limit.isExpired;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: isTablet ? 28 : 20, vertical: isTablet ? 32 : 24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(isTablet ? 24 : 16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: isTablet ? 72 : 60,
              height: isTablet ? 72 : 60,
              decoration: BoxDecoration(
                color: const Color(0xFFE8EAFF),
                borderRadius: BorderRadius.circular(isTablet ? 20 : 16),
              ),
              child: Icon(Icons.devices_rounded, color: _blue, size: isTablet ? 38 : 32),
            ),
          ),
          const SizedBox(height: 20),
          Semantics(
            header: true,
            child: Text(
              limit != null ? DeviceLimitScreen.titleFor(limit) : 'Device limit reached',
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: 'Poppins', fontSize: isTablet ? 26 : 22, fontWeight: FontWeight.w700, color: Colors.black),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            expired
                ? 'This sign-in has expired. Please sign in again.'
                : DeviceLimitScreen.messageFor(limit),
            textAlign: TextAlign.center,
            style: TextStyle(fontFamily: 'Poppins', fontSize: isTablet ? 16 : 14, height: 1.5, color: const Color(0xFF555555)),
          ),
          if (!expired) ...[
            const SizedBox(height: 20),
            for (final device in limit.devices) ...[
              _deviceRow(device, isTablet),
              const SizedBox(height: 10),
            ],
          ],
          if (_error != null && !expired) ...[
            const SizedBox(height: 4),
            Semantics(
              liveRegion: true,
              child: Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontFamily: 'Poppins', fontSize: 13, color: Color(0xFFB3261E)),
              ),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            height: isTablet ? 56 : 48,
            child: expired
                ? ElevatedButton(
                    onPressed: _backToLogin,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _blue,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                    ),
                    child: const Text('Sign in again', style: TextStyle(fontFamily: 'Poppins', fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white)),
                  )
                : OutlinedButton(
                    onPressed: _busySessionId != null ? null : _backToLogin,
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: _blue),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                    ),
                    child: const Text('Not now', style: TextStyle(fontFamily: 'Poppins', fontSize: 16, fontWeight: FontWeight.w600, color: _blue)),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _deviceRow(DeviceLimitDevice device, bool isTablet) {
    final busy = _busySessionId == device.sessionId;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: isTablet ? 18 : 14, vertical: isTablet ? 14 : 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F5F7),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(
            device.isWebStore || device.deviceType == 'Web' ? Icons.language_rounded : Icons.smartphone_rounded,
            color: const Color(0xFF555555),
            size: 22,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  device.deviceName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: 'Poppins', fontSize: isTablet ? 16 : 14, fontWeight: FontWeight.w600, color: Colors.black),
                ),
                const SizedBox(height: 2),
                Text(
                  '${DeviceLimitScreen.deviceKind(device)} · ${DeviceLimitScreen.lastActiveLabel(device.lastActive)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: 'Poppins', fontSize: isTablet ? 13 : 12, color: const Color(0xFF777777)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: _busySessionId != null ? null : () => _signOut(device),
            style: TextButton.styleFrom(
              foregroundColor: _blue,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            child: busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation<Color>(_blue)))
                : Text('Sign out', semanticsLabel: 'Sign out ${device.deviceName}', style: const TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}
