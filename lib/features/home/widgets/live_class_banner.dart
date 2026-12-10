import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/models/live_session_model.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/features/sessions/session_cta.dart';
import 'package:pgme/features/sessions/session_schedule.dart';
import 'package:pgme/features/sessions/widgets/session_timing_widgets.dart';
import 'package:pgme/features/sessions/widgets/subscription_required_sheet.dart';

/// A live session in the home carousel. Its state comes from the shared
/// session state function (features/sessions/session_schedule.dart): the
/// LIVE beam only while the server says the class is live, "Click here to
/// join" only while joining is open (it opens the session page with
/// ?join=1, which joins straight away, registering first when that is
/// free), IST times. The words are session_cta.dart's, as on the Live now
/// card.
class LiveClassBanner extends StatelessWidget {
  final LiveSessionModel session;

  /// When [session] was fetched, on ServerClock (optional).
  final DateTime? fetchedAt;

  const LiveClassBanner({
    super.key,
    required this.session,
    this.fetchedAt,
  });

  void _join(BuildContext context) {
    if (session.needsSubscription) {
      // Only package subscribers may join and this student is not one.
      openAccessPackage(context, session.accessPackageId);
      return;
    }
    context.push('/session/${session.sessionId}?join=1');
  }

  void _viewDetails(BuildContext context) {
    context.push('/session/${session.sessionId}');
  }

  /// Short enough for the small banner button.
  static String _joinButtonLabel(SessionTiming timing, LiveSessionModel session) {
    if (timing.canJoin) return joinWindowLabel(seatFromListing(session), isIOS: Platform.isIOS);
    switch (timing.phase) {
      case SessionPhase.opensSoon:
        return 'Opens in ${formatCountdown(timing.joinOpensAt!.difference(timing.now))}';
      case SessionPhase.completed:
      case SessionPhase.seriesCompleted:
      case SessionPhase.cancelled:
        return timing.badgeText;
      case SessionPhase.programme:
        return 'Join not available';
      default:
        return 'Not open yet';
    }
  }

  @override
  Widget build(BuildContext context) {
    return SessionTimingBuilder(
      session: session,
      fetchedAt: fetchedAt,
      builder: (context, timing) => _build(context, timing),
    );
  }

  Widget _build(BuildContext context, SessionTiming timing) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    final isDark = themeProvider.isDarkMode;
    final isTablet = ResponsiveHelper.isTablet(context);
    // Responsive sizes
    final titleSize = isTablet ? 20.0 : 14.0;
    final badgeFontSize = isTablet ? 14.0 : 10.0;
    final timeFontSize = isTablet ? 15.0 : 11.0;
    final buttonFontSize = isTablet ? 15.0 : 11.0;
    final buttonPaddingH = isTablet ? 24.0 : 14.0;
    final buttonPaddingV = isTablet ? 10.0 : 6.0;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: isTablet ? 24 : 16),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: ResponsiveHelper.getMaxContentWidth(context),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Banner image with status badge overlay
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(isTablet ? 20 : 14),
                    gradient: LinearGradient(
                      begin: const Alignment(-0.85, 0),
                      end: const Alignment(0.85, 0),
                      colors: isDark
                          ? [const Color(0xFF0D2A5C), const Color(0xFF2D5A9E)]
                          : [const Color(0xFF1847A2), const Color(0xFF8EC6FF)],
                      stops: const [0.3469, 0.7087],
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(isTablet ? 20 : 14),
                    child: Stack(
                      children: [
                        // Background image
                        Positioned.fill(
                          child: session.thumbnailUrl != null
                              ? Image.network(
                                  session.thumbnailUrl!,
                                  width: double.infinity,
                                  height: double.infinity,
                                  fit: BoxFit.cover,
                                  errorBuilder: (context, error, stackTrace) {
                                    return Image.asset(
                                      'assets/illustrations/home.png',
                                      width: double.infinity,
                                      height: double.infinity,
                                      fit: BoxFit.cover,
                                    );
                                  },
                                )
                              : Image.asset(
                                  'assets/illustrations/home.png',
                                  width: double.infinity,
                                  height: double.infinity,
                                  fit: BoxFit.cover,
                                  errorBuilder: (context, error, stackTrace) {
                                    return const SizedBox.expand();
                                  },
                                ),
                        ),

                        // Status badge in top-left
                        Positioned(
                          top: isTablet ? 14 : 8,
                          left: isTablet ? 14 : 8,
                          child: SessionStatusBadge(
                            timing: timing,
                            fontSize: badgeFontSize,
                            borderRadius: isTablet ? 8 : 6,
                          ),
                        ),

                        // Who can join (package rule), top-right
                        if (session.hasAccessRule)
                          Positioned(
                            top: isTablet ? 14 : 8,
                            right: isTablet ? 14 : 8,
                            child: SessionAccessChip(session: session, fontSize: badgeFontSize, isTablet: isTablet),
                          ),
                      ],
                    ),
                  ),
                ),
              ),

              // Text content + buttons below the image
              Padding(
                padding: EdgeInsets.only(
                  top: isTablet ? 10 : 7,
                  left: 2,
                  right: 2,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Title
                    Text(
                      session.title,
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontWeight: FontWeight.w600,
                        fontSize: titleSize,
                        color: isDark ? Colors.white : const Color(0xFF1A1A1A),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: isTablet ? 2 : 1),

                    // Timing
                    Text(
                      timing.cardLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontWeight: FontWeight.w400,
                        fontSize: timeFontSize,
                        color: isDark
                            ? Colors.white70
                            : const Color(0xFF666666),
                      ),
                    ),
                    SizedBox(height: isTablet ? 10 : 6),

                    // Buttons
                    Row(
                      children: [
                        // Join Button: "Join now" only while joining is
                        // open; otherwise disabled and says why.
                        Flexible(
                          child: Semantics(
                            button: true,
                            enabled: timing.canJoin,
                            child: GestureDetector(
                              onTap: timing.canJoin ? () => _join(context) : null,
                              child: Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: buttonPaddingH,
                                  vertical: buttonPaddingV,
                                ),
                                decoration: BoxDecoration(
                                  color: timing.canJoin
                                      ? (timing.showsLiveBeam
                                          ? Colors.green
                                          : const Color(0xFF2470E4))
                                      : Colors.grey,
                                  borderRadius: BorderRadius.circular(isTablet ? 10 : 7),
                                ),
                                child: Text(
                                  _joinButtonLabel(timing, session),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    fontWeight: FontWeight.w500,
                                    fontSize: buttonFontSize,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(width: isTablet ? 12 : 8),

                        // View Details Button
                        GestureDetector(
                          onTap: () => _viewDetails(context),
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: buttonPaddingH,
                              vertical: buttonPaddingV,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.15)
                                  : const Color(0xFFF0F0F0),
                              borderRadius: BorderRadius.circular(isTablet ? 10 : 7),
                            ),
                            child: Text(
                              'View Details',
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontWeight: FontWeight.w500,
                                fontSize: buttonFontSize,
                                color: isDark
                                    ? Colors.white
                                    : AppColors.primaryBlue,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Included", "Subscribers only" or "Free for subscribers" on the banner
/// image; the details screen says it in full.
/// "Included" / "Subscribers only" / "Free for subscribers" on a session card.
/// Shared by the home banner and the series session cards.
class SessionAccessChip extends StatelessWidget {
  final LiveSessionModel session;
  final double fontSize;
  final bool isTablet;

  const SessionAccessChip({super.key, required this.session, required this.fontSize, required this.isTablet});

  @override
  Widget build(BuildContext context) {
    final String label;
    final Color color;
    if (session.includedForYou) {
      label = 'Included';
      color = const Color(0xFF10B981);
    } else if (session.isSubscribersOnly) {
      label = 'Subscribers only';
      color = const Color(0xFF2470E4);
    } else {
      label = 'Free for subscribers';
      color = const Color(0xFF10B981);
    }
    return Semantics(
      label: session.accessLabel ?? label,
      child: Container(
        constraints: BoxConstraints(maxWidth: isTablet ? 260 : 170),
        padding: EdgeInsets.symmetric(horizontal: isTablet ? 12 : 8, vertical: isTablet ? 6 : 4),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(isTablet ? 8 : 6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              session.isSubscribersOnly && !session.includedForYou ? Icons.lock : Icons.workspace_premium_outlined,
              color: Colors.white,
              size: fontSize + 2,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w600, fontSize: fontSize, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
