import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/widgets/app_scaffold.dart';
import 'package:pgme/core/widgets/tappable.dart';
import 'package:pgme/features/home/logic/for_you_plan.dart';
import 'package:pgme/features/home/providers/dashboard_provider.dart';
import 'package:pgme/features/home/widgets/faculty_list.dart';
import 'package:pgme/features/home/widgets/for_you_section.dart';
import 'package:pgme/features/home/widgets/home_sections_list.dart';
import 'package:pgme/features/home/widgets/home_shortcuts.dart';
import 'package:pgme/features/home/widgets/home_ui.dart';
import 'package:pgme/features/home/widgets/live_class_carousel.dart';
import 'package:pgme/features/home/widgets/live_now_card.dart';
import 'package:pgme/features/home/widgets/package_offers_section.dart';

/// Everything under the Home header, the same on both home screens (the one
/// for students with a purchase and the one for students without), in the
/// order Aviraj asked for on 28 Nov (round 7):
///
/// 1. the Live now card, while a class is live or about to start;
/// 2. the promo carousel (below For You while the Live now card shows);
/// 3. For You: only what the student owns (Continue, "View Classes");
/// 4. Packages: Theory, Practical, Combo not owned, whole banners, Enroll;
/// 5. shortcuts: E-Books, Workshops (when on), All Packages (when the
///    Packages section is not there to link it);
/// 6. Start here (the admin's home sections);
/// 7. Your Faculty.
///
/// No Subject section (changing subject is in Profile), no What We Offer,
/// no All Packages tile and no package banners in For You: one place per
/// package, no repetition.
List<Widget> buildHomeBody(
  BuildContext context,
  DashboardProvider provider, {
  required bool isDark,
  required Color textColor,
  bool? isIOS,
}) {
  final ios = isIOS ?? Platform.isIOS;
  final live = LiveNowScope.of(context);
  final now = LiveNowScope.nowOf(context);
  final liveFirst = live.isVisible;
  final gap = SizedBox(height: HomeTokens.sectionGap(context));
  final plan = provider.forYouPlan;
  final offers = provider.packageOffers;
  final packages = provider.packages;
  final packagesFailed = provider.contentError != null && packages.isEmpty;

  final showComingSoon = !provider.isLoadingContent &&
      provider.contentError == null &&
      packages.isEmpty &&
      provider.primarySubject != null;
  final showForYou = plan.hasOwnedContent;
  final showPackages = offers.isNotEmpty || packagesFailed;

  final carousel = provider.banners.isNotEmpty
      ? LiveClassCarousel(
          sessions: const [], // Live classes have their own card above
          banners: provider.banners,
        )
      : null;

  final shortcuts = homeShortcuts(
    ebooksLabel: HomeStoreWording(isIOS: ios).ebooksTitle,
    showWorkshops: provider.showWorkshops,
    // The Packages header links All Packages; without it, the row does.
    showAllPackages: !showPackages,
  );

  final sections = <Widget>[
    if (liveFirst)
      HomeFadeIn(
        key: ValueKey('live-${live.primary!.entry.id}'),
        child: LiveNowCard(state: live, now: now, isDark: isDark),
      ),
    if (!liveFirst && carousel != null) carousel,
    if (showForYou)
      ForYouSection(
        lastWatched: provider.lastWatchedVideo,
        isLoading: provider.isLoadingContent,
        error: provider.contentError,
        onRetry: provider.retryContent,
        hasTheorySubscription: provider.hasTheorySubscription,
        hasPracticalSubscription: provider.hasPracticalSubscription,
        plan: plan,
      ),
    if (liveFirst && carousel != null) carousel,
    if (showComingSoon) HomeComingSoon(isDark: isDark, textColor: textColor),
    if (showPackages)
      PackageOffersSection(
        offers: offers,
        isDark: isDark,
        textColor: textColor,
        // One main action at a time: the Live now card, else Continue,
        // else Enroll.
        primary: !liveFirst && !plan.showContinue,
        typeTrailers: provider.packageTypeTrailers,
        error: packagesFailed ? provider.contentError : null,
        onRetry: provider.retryContent,
        isIOS: ios,
      ),
    HomeShortcutsRow(shortcuts: shortcuts, isDark: isDark),
  ];

  return [
    for (final s in sections) ...[s, gap],
    // Start here (the admin's home sections); each ends with its own gap.
    if (provider.homeSections.isNotEmpty) HomeSectionsList(sections: provider.homeSections),
    FacultyList(
      faculty: provider.facultyList,
      isLoading: provider.isLoadingFaculty,
      error: provider.facultyError,
      onRetry: provider.retryFaculty,
    ),
    // Clears the floating bottom nav (and the mini player), whatever the
    // phone's bottom inset: home indicator, gesture bar or 3-button bar.
    SizedBox(
      height: math.max(
        ResponsiveHelper.isTablet(context) ? 120.0 : 100.0,
        AppScaffold.bottomContentInset(context),
      ),
    ),
  ];
}

/// A short fade when the Live now card appears; none under reduced motion.
class HomeFadeIn extends StatelessWidget {
  final Widget child;
  const HomeFadeIn({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!HomeTokens.animate(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      builder: (context, t, c) => Opacity(opacity: t, child: c),
      child: child,
    );
  }
}

/// "We will be live soon" when the student's subject has no packages yet,
/// with the "Join the PGME Team" link (unchanged).
class HomeComingSoon extends StatelessWidget {
  final bool isDark;
  final Color textColor;

  const HomeComingSoon({super.key, required this.isDark, required this.textColor});

  @override
  Widget build(BuildContext context) {
    final isTablet = ResponsiveHelper.isTablet(context);
    final accent = isDark ? const Color(0xFF00BEFA) : const Color(0xFF0000C8);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: HomeTokens.gutter(context)),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(
          vertical: isTablet ? 48 : 32,
          horizontal: isTablet ? 32 : 24,
        ),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkCardBackground : const Color(0xFFF5F8FF),
          borderRadius: BorderRadius.circular(isTablet ? 24 : 16),
        ),
        child: Column(
          children: [
            Icon(Icons.auto_awesome_rounded, size: isTablet ? 56 : 40, color: accent),
            SizedBox(height: isTablet ? 16 : 12),
            Text(
              'We will be live soon',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Poppins',
                fontWeight: FontWeight.w600,
                fontSize: isTablet ? 22 : 17,
                color: textColor,
              ),
            ),
            SizedBox(height: isTablet ? 16 : 8),
            Tappable(
              onTap: () => context.push('/careers'),
              child: Text.rich(
                TextSpan(
                  text: 'You can ',
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontWeight: FontWeight.w400,
                    fontSize: isTablet ? 16 : 13,
                    color: isDark ? AppColors.darkTextSecondary : const Color(0xFF666666),
                  ),
                  children: [
                    TextSpan(
                      text: 'Join the PGME Team',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontWeight: FontWeight.w600,
                        fontSize: isTablet ? 16 : 13,
                        color: accent,
                        decoration: TextDecoration.underline,
                        decorationColor: accent,
                      ),
                    ),
                  ],
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
