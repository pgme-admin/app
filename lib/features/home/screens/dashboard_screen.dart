import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/theme/app_theme.dart';

import 'package:pgme/features/auth/providers/auth_provider.dart';
import 'package:pgme/features/home/providers/dashboard_provider.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/widgets/tappable.dart';
import 'package:pgme/features/home/widgets/home_body.dart';
import 'package:pgme/features/home/widgets/live_now_card.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  /// Get display name (first name only)
  /// First name for the greeting, or null when the profile has none (the
  /// greeting then reads "Hello!" rather than "Hello, User!").
  String? _getDisplayName(AuthProvider authProvider) {
    final fullName = authProvider.user?.name?.trim();
    if (fullName == null || fullName.isEmpty) return null;
    final firstName = fullName.split(RegExp(r'\s+')).first;
    return firstName.isNotEmpty ? firstName : null;
  }

  /// Everything under the header, in order. While a class is live (or
  /// about to start) the Live now card takes the top spot and the promo
  /// carousel moves below For You; otherwise the carousel stays on top, as
  /// before (Aviraj, 28 Nov).

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.of(context).padding.top;
    final themeProvider = Provider.of<ThemeProvider>(context);
    final isDark = themeProvider.isDarkMode;
    final isTablet = ResponsiveHelper.isTablet(context);

    // Theme-aware colors
    final backgroundColor = isDark ? AppColors.darkBackground : Colors.white;
    final textColor = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);

    // Responsive sizes
    final actionBtnSize = ResponsiveHelper.actionButtonSize(context);
    final greetingFontSize = isTablet ? 30.0 : 20.0;
    final subtitleFontSize = isTablet ? 18.0 : 13.0;
    final hPadding = isTablet ? ResponsiveHelper.horizontalPadding(context) : 16.0;

    return Scaffold(
      backgroundColor: backgroundColor,
      body: Stack(
        children: [
          LiveNowScope(
            child: Consumer2<AuthProvider, DashboardProvider>(
        builder: (context, authProvider, dashboardProvider, _) {
          final userName = _getDisplayName(authProvider);

          return RefreshIndicator(
            onRefresh: dashboardProvider.refresh,
            // Start below the status bar instead of under the clock.
            edgeOffset: topPadding,
            displacement: 40,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: ClampingScrollPhysics(),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: ResponsiveHelper.getMaxContentWidth(context),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header Section
                      Padding(
                        padding: EdgeInsets.only(top: topPadding + 20, left: hPadding, right: hPadding),
                        child: Row(
                              children: [
                                // Profile Icon
                                Tappable(
                                  onTap: () => context.push('/profile'),
                                  semanticLabel: 'Profile',
                                  excludeChildSemantics: true,
                                  child: Icon(
                                    Icons.person_outline_rounded,
                                    size: isTablet ? 38 : 30,
                                    color: isDark ? AppColors.darkTextSecondary : const Color(0xFF555555),
                                  ),
                                ),
                                SizedBox(width: isTablet ? 16 : 10),
                                // Greeting
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        userName == null ? 'Hello!' : 'Hello, $userName!',
                                        style: TextStyle(
                                          fontFamily: 'Poppins',
                                          fontWeight: FontWeight.w600,
                                          fontSize: greetingFontSize,
                                          height: 1.2,
                                          letterSpacing: -0.3,
                                          color: textColor,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'What do you want to learn today?',
                                        style: TextStyle(
                                          fontFamily: 'Poppins',
                                          fontWeight: FontWeight.w400,
                                          fontSize: subtitleFontSize,
                                          height: 1.3,
                                          color: isDark ? AppColors.darkTextTertiary : const Color(0xFF999999),
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                // Theme toggle
                                Tappable(
                                  onTap: () => themeProvider.toggleDarkMode(),
                                  semanticLabel: isDark ? 'Switch to light mode' : 'Switch to dark mode',
                                  excludeChildSemantics: true,
                                  child: Container(
                                    width: isTablet ? 66 : 54,
                                    height: isTablet ? 30 : 26,
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? const Color(0xFF1A1A2E)
                                          : const Color(0xFFE4F4FF),
                                      borderRadius: BorderRadius.circular(44),
                                      border: Border.all(
                                        color: isDark
                                            ? const Color(0xFF00BEFA).withValues(alpha: 0.3)
                                            : const Color(0xFF0000C8).withValues(alpha: 0.15),
                                        width: 1.5,
                                      ),
                                    ),
                                    child: AnimatedAlign(
                                      duration: const Duration(milliseconds: 200),
                                      alignment: isDark ? Alignment.centerRight : Alignment.centerLeft,
                                      child: Container(
                                        width: isTablet ? 24 : 20,
                                        height: isTablet ? 24 : 20,
                                        margin: const EdgeInsets.symmetric(horizontal: 2),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: isDark ? const Color(0xFF00BEFA) : const Color(0xFF0000C8),
                                        ),
                                        child: Icon(
                                          isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                                          size: isTablet ? 15 : 13,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Tappable(
                                  onTap: () => context.push('/notifications'),
                                  semanticLabel: 'Notifications',
                                  excludeChildSemantics: true,
                                  child: Container(
                                    width: actionBtnSize,
                                    height: actionBtnSize,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: isDark ? AppColors.darkSurface : const Color(0xFFF5F5F5),
                                    ),
                                    child: Center(
                                      child: Icon(
                                        Icons.notifications_outlined,
                                        size: isTablet ? 38 : 26,
                                        color: isDark ? AppColors.darkTextSecondary : const Color(0xFF555555),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                      ),

                      SizedBox(height: isTablet ? 40 : 25),

                      ...buildHomeBody(context, dashboardProvider, isDark: isDark, textColor: textColor),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
          ),
          // Backing behind the status bar, so scrolled content never sits
          // under the clock and battery icons. Ignores touches.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topPadding,
            child: IgnorePointer(child: ColoredBox(color: backgroundColor)),
          ),
        ],
      ),
    );
  }
}
