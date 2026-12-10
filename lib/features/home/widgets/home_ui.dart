import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/widgets/tappable.dart';

/// The home screen's small design system (round 6). One spacing rhythm, one
/// radius per kind of surface, one shadow, one section header and one
/// Poppins type scale, so the sections read as one calm page rather than a
/// stack of differently sized blocks. Brand: cobalt, sky, ink.
class HomeTokens {
  HomeTokens._();

  static const Color cobalt = AppColors.primaryBlue; // #0000C8
  static const Color sky = AppColors.secondaryBlue; // #00BEFA
  static const Color ink = Color(0xFF0A0E2C);
  static const Color liveRed = Color(0xFFE53935);

  /// Side gutter: 16 on phones, the centred column on tablets.
  static double gutter(BuildContext context) =>
      ResponsiveHelper.isTablet(context) ? ResponsiveHelper.horizontalPadding(context) : 16.0;

  // An 8-pt rhythm (round 7): 8, 16, 24, 32, 40.

  /// Between sections.
  static double sectionGap(BuildContext context) => ResponsiveHelper.isTablet(context) ? 40.0 : 32.0;

  /// Between a section header and its content.
  static double headerGap(BuildContext context) => 16.0;

  /// Between stacked cards inside a section (packages, shortcuts).
  static double cardGap(BuildContext context) => ResponsiveHelper.isTablet(context) ? 24.0 : 16.0;

  /// Between the tiles of the For You grid.
  static double gridGap(BuildContext context) => ResponsiveHelper.isTablet(context) ? 16.0 : 8.0;

  static double cardPadding(BuildContext context) => ResponsiveHelper.isTablet(context) ? 24.0 : 16.0;

  /// Large surfaces (hero, banners).
  static double heroRadius(BuildContext context) => ResponsiveHelper.isTablet(context) ? 26.0 : 20.0;

  /// Buttons and pills inside cards.
  static const double controlRadius = 14.0;

  /// One soft shadow in light mode; dark mode uses a hairline instead.
  static List<BoxShadow> shadow(bool isDark) => isDark
      ? const []
      : [
          BoxShadow(
            color: ink.withValues(alpha: 0.08),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ];

  static BoxBorder? hairline(bool isDark) =>
      isDark ? Border.all(color: Colors.white.withValues(alpha: 0.08)) : null;

  static Color accent(bool isDark) => isDark ? sky : cobalt;

  // Type scale (Poppins). Text still follows the system text size.
  static TextStyle sectionTitle(BuildContext context, Color color) => TextStyle(
        fontFamily: 'Poppins',
        fontWeight: FontWeight.w600,
        fontSize: ResponsiveHelper.isTablet(context) ? 26 : 20,
        height: 1.25,
        letterSpacing: -0.2,
        color: color,
      );

  static TextStyle cardTitle(BuildContext context, Color color) => TextStyle(
        fontFamily: 'Poppins',
        fontWeight: FontWeight.w600,
        fontSize: ResponsiveHelper.isTablet(context) ? 21 : 17,
        height: 1.3,
        color: color,
      );

  static TextStyle body(BuildContext context, Color color, {FontWeight weight = FontWeight.w400}) =>
      TextStyle(
        fontFamily: 'Poppins',
        fontWeight: weight,
        fontSize: ResponsiveHelper.isTablet(context) ? 16 : 14,
        height: 1.4,
        color: color,
      );

  static TextStyle caption(BuildContext context, Color color, {FontWeight weight = FontWeight.w500}) =>
      TextStyle(
        fontFamily: 'Poppins',
        fontWeight: weight,
        fontSize: ResponsiveHelper.isTablet(context) ? 14 : 12,
        height: 1.35,
        color: color,
      );

  static TextStyle overline(BuildContext context, Color color) => TextStyle(
        fontFamily: 'Poppins',
        fontWeight: FontWeight.w600,
        fontSize: ResponsiveHelper.isTablet(context) ? 13 : 11,
        height: 1.3,
        letterSpacing: 0.6,
        color: color,
      );

  /// Whether to animate (the system "reduce motion" switch).
  static bool animate(BuildContext context) => !MediaQuery.of(context).disableAnimations;
}

/// Section title with an optional trailing action ("Browse All Subjects").
/// The title wraps (never clipped) and the action keeps a 44 pt touch area.
class HomeSectionHeader extends StatelessWidget {
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Color textColor;
  final bool isDark;

  const HomeSectionHeader({
    super.key,
    required this.title,
    required this.textColor,
    required this.isDark,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: HomeTokens.gutter(context)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: HomeTokens.sectionTitle(context, textColor)),
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 12),
            Flexible(
              // Flush with the right edge of the cards below. Without the
              // Align the link started at the middle of the row and ended
              // short of the edge ("See all packages", 28 Nov 2026).
              child: Align(
                alignment: Alignment.centerRight,
                child: Tappable(
                  onTap: onAction,
                  child: Text(
                    actionLabel!,
                    textAlign: TextAlign.end,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: HomeTokens.body(context, HomeTokens.accent(isDark), weight: FontWeight.w500),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Ignores a second tap that lands within [window] of the first, so a double
/// tap never opens a page twice. One per screen or card.
class HomeTapGuard {
  HomeTapGuard({this.window = const Duration(milliseconds: 800)});

  final Duration window;
  DateTime? _last;

  bool allow() {
    final now = DateTime.now();
    final last = _last;
    if (last != null && now.difference(last) < window) return false;
    _last = now;
    return true;
  }
}

/// A light tap on primary actions (Join now, Enroll, Continue).
void homeHaptic() {
  HapticFeedback.lightImpact();
}
