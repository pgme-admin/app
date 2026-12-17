import 'package:flutter/material.dart';

import 'package:pgme/core/theme/app_theme.dart';

/// Shared empty, error and "refresh failed" states, in the look the list
/// screens already used (centred icon, Poppins title, muted line, the app's
/// rounded primary button), so every screen says it the same way.

const _fallbackError = 'Something went wrong. Please try again.';

/// A plain sentence for an error caught by a screen.
///
/// Services already turn network failures into sentences and throw them as
/// `Exception('...')`; this drops the "Exception: " prefix and replaces
/// anything that still looks like a developer message (a Dart type error, a
/// raw Dio dump) with a neutral sentence.
String friendlyErrorMessage(Object? error, {String fallback = _fallbackError}) {
  if (error == null) return fallback;
  var text = error.toString().trim();
  while (text.startsWith('Exception:')) {
    text = text.substring('Exception:'.length).trim();
  }
  if (text.isEmpty) return fallback;
  const technical = [
    'DioException',
    'DioError',
    'SocketException',
    'HandshakeException',
    'FormatException',
    'TypeError',
    "type '",
    'is not a subtype',
    'Null check operator',
    'NoSuchMethodError',
    'RangeError',
    'StateError',
    'Instance of',
    'XMLHttpRequest',
  ];
  for (final marker in technical) {
    if (text.contains(marker)) return fallback;
  }
  return text;
}

/// Whether a message is about the connection, so the error view can show the
/// offline icon.
bool looksOffline(String message) {
  final m = message.toLowerCase();
  return m.contains('offline') ||
      m.contains('internet') ||
      m.contains('network') ||
      m.contains('connection') ||
      m.contains('reach the server');
}

Color _accent(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? AppColors.secondaryBlue
        : AppColors.primaryBlue;

Color _primaryText(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? AppColors.darkTextPrimary
        : AppColors.textPrimary;

Color _secondaryText(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? AppColors.darkTextSecondary
        : AppColors.textSecondary;

/// "Nothing here yet" for a list: what the list is, and the one thing to do.
///
/// With [scrollable] it sits in an always-scrollable list so a surrounding
/// [RefreshIndicator] still works when the list is empty.
class AppEmptyState extends StatelessWidget {
  const AppEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.actionIcon,
    this.scrollable = false,
  });

  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final IconData? actionIcon;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final isTablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    final accent = _accent(context);
    final body = Padding(
      padding: EdgeInsets.symmetric(horizontal: isTablet ? 48 : 32, vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Icon(icon, size: isTablet ? 80 : 64, color: accent.withValues(alpha: 0.4)),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'Poppins',
              fontWeight: FontWeight.w500,
              fontSize: isTablet ? 20 : 16,
              height: 1.3,
              color: _primaryText(context),
            ),
          ),
          if (message != null && message!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              message!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Poppins',
                fontWeight: FontWeight.w400,
                fontSize: isTablet ? 16 : 13,
                height: 1.4,
                color: _secondaryText(context),
              ),
            ),
          ],
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 20),
            _StateButton(label: actionLabel!, icon: actionIcon, onPressed: onAction!),
          ],
        ],
      ),
    );

    if (!scrollable) {
      return Center(child: SingleChildScrollView(child: body));
    }
    return LayoutBuilder(
      builder: (context, constraints) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight.isFinite ? constraints.maxHeight * 0.8 : 0,
            ),
            child: Center(child: body),
          ),
        ],
      ),
    );
  }
}

/// A failed load with nothing to show: a plain sentence and Retry.
class AppErrorState extends StatelessWidget {
  const AppErrorState({
    super.key,
    required this.message,
    required this.onRetry,
    this.title,
    this.secondaryLabel,
    this.onSecondary,
    this.scrollable = false,
  });

  /// Already a sentence; pass errors through [friendlyErrorMessage].
  final String message;
  final VoidCallback onRetry;

  /// Optional bold line above [message], e.g. "Couldn't load workshops".
  final String? title;

  /// Optional second way out, e.g. "Go back".
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final isTablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    final accent = _accent(context);
    final offline = looksOffline('${title ?? ''} $message');
    final body = Padding(
      padding: EdgeInsets.symmetric(horizontal: isTablet ? 48 : 32, vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Icon(
              offline ? Icons.wifi_off_rounded : Icons.error_outline,
              size: isTablet ? 72 : 56,
              color: accent,
            ),
          ),
          const SizedBox(height: 16),
          if (title != null) ...[
            Text(
              title!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Poppins',
                fontWeight: FontWeight.w500,
                fontSize: isTablet ? 20 : 16,
                height: 1.3,
                color: _primaryText(context),
              ),
            ),
            const SizedBox(height: 6),
          ],
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Poppins',
                fontWeight: FontWeight.w400,
                fontSize: title == null ? (isTablet ? 18 : 15) : (isTablet ? 16 : 13),
                height: 1.4,
                color: title == null ? _primaryText(context) : _secondaryText(context),
              ),
            ),
          ),
          const SizedBox(height: 20),
          _StateButton(label: 'Retry', icon: Icons.refresh_rounded, onPressed: onRetry),
          if (secondaryLabel != null && onSecondary != null) ...[
            const SizedBox(height: 4),
            TextButton(
              onPressed: onSecondary,
              style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
              child: Text(
                secondaryLabel!,
                style: const TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ],
      ),
    );

    if (!scrollable) {
      return Center(child: SingleChildScrollView(child: body));
    }
    return LayoutBuilder(
      builder: (context, constraints) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight.isFinite ? constraints.maxHeight * 0.8 : 0,
            ),
            child: Center(child: body),
          ),
        ],
      ),
    );
  }
}

/// A slim strip above content that is still on screen after a refresh
/// failed: the old data stays, the student learns why it did not update.
class RefreshFailedBanner extends StatelessWidget {
  const RefreshFailedBanner({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final offline = looksOffline(message);
    final fg = isDark ? AppColors.darkTextPrimary : const Color(0xFF7A4B00);
    final bg = isDark ? const Color(0xFF3A2E12) : const Color(0xFFFFF4DE);
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
        child: Row(
          children: [
            Icon(offline ? Icons.wifi_off_rounded : Icons.info_outline_rounded, size: 18, color: fg),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontFamily: 'Poppins', fontSize: 12.5, height: 1.35, color: fg),
              ),
            ),
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: fg,
                minimumSize: const Size(44, 44),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: const Text(
                'Retry',
                style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StateButton extends StatelessWidget {
  const _StateButton({required this.label, required this.onPressed, this.icon});

  final String label;
  final IconData? icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final style = ElevatedButton.styleFrom(
      backgroundColor: isDark ? AppColors.secondaryBlue : AppColors.primaryBlue,
      foregroundColor: Colors.white,
      elevation: 0,
      minimumSize: const Size(120, 48),
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      textStyle: const TextStyle(fontFamily: 'Poppins', fontSize: 15, fontWeight: FontWeight.w600),
    );
    final text = Text(label, maxLines: 1, overflow: TextOverflow.ellipsis);
    if (icon == null) {
      return ElevatedButton(onPressed: onPressed, style: style, child: text);
    }
    return ElevatedButton.icon(
      onPressed: onPressed,
      style: style,
      icon: Icon(icon, size: 18),
      label: text,
    );
  }
}
