import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/widgets/app_dialog.dart';
import 'package:pgme/features/auth/providers/auth_provider.dart';
import 'package:pgme/features/home/providers/dashboard_provider.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/widgets/tappable.dart';
import 'package:pgme/features/home/widgets/home_body.dart';
import 'package:pgme/features/home/widgets/live_now_card.dart';

class GuestDashboardScreen extends StatefulWidget {
  const GuestDashboardScreen({super.key});

  @override
  State<GuestDashboardScreen> createState() => _GuestDashboardScreenState();
}

class _GuestDashboardScreenState extends State<GuestDashboardScreen> {
  /// Get display name (first name only) from AuthProvider
  /// First name for the greeting, or null when the profile has none (the
  /// greeting then reads "Hello!" rather than "Hello, User!").
  String? _getDisplayName(AuthProvider authProvider) {
    final fullName = authProvider.user?.name?.trim();
    if (fullName == null || fullName.isEmpty) return null;
    final firstName = fullName.split(RegExp(r'\s+')).first;
    return firstName.isNotEmpty ? firstName : null;
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.of(context).padding.top;
    final themeProvider = Provider.of<ThemeProvider>(context);
    final isDark = themeProvider.isDarkMode;
    final isTablet = ResponsiveHelper.isTablet(context);
    final isLandscape = ResponsiveHelper.isLandscape(context);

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
        builder: (context, authProvider, provider, _) {
          final userName = _getDisplayName(authProvider);

          return RefreshIndicator(
            onRefresh: provider.refresh,
            // Start below the status bar instead of under the clock.
            edgeOffset: topPadding,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: isTablet && isLandscape ? 900 : double.infinity,
                  ),
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Header Section
                  Padding(
                    padding: EdgeInsets.only(top: topPadding + 20, left: hPadding, right: hPadding),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: ResponsiveHelper.getMaxContentWidth(context),
                        ),
                        child: Row(
                      children: [
                        // Profile Icon
                        Tappable(
                          onTap: () => context.push('/profile'),
                          semanticLabel: 'Profile',
                          excludeChildSemantics: true,
                          child: Icon(
                            Icons.person_outline_rounded,
                            size: isTablet ? 34 : 28,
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
                                size: isTablet ? 34 : 22,
                                color: isDark ? AppColors.darkTextSecondary : const Color(0xFF555555),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                      ),
                    ),
                  ),

                  SizedBox(height: isTablet ? 40 : 25),

                  ...buildHomeBody(context, provider, isDark: isDark, textColor: textColor),
                ],
              ),
            ),
          ),
        ),
      );
        },
      ),
          ),
          // Backing behind the status bar (same as the subscriber home), so
          // scrolled content never sits under the clock. Ignores touches.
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

class _SubjectPickerSheet extends StatefulWidget {
  final bool isDark;
  final DashboardProvider provider;

  const _SubjectPickerSheet({
    required this.isDark,
    required this.provider,
  });

  @override
  State<_SubjectPickerSheet> createState() => _SubjectPickerSheetState();
}

class _SubjectPickerSheetState extends State<_SubjectPickerSheet> {
  String? _selectedSubjectId;

  Future<void> _onSubjectTap(subject) async {
    final isCurrentlySelected = widget.provider.primarySubject?.subjectId == subject.subjectId;
    if (isCurrentlySelected) return;

    setState(() {
      _selectedSubjectId = subject.subjectId;
    });

    final success = await widget.provider.changePrimarySubject(subject);

    if (mounted) {
      Navigator.pop(context);
      if (success) {
        showAppDialog(context, message: 'Subject changed to ${subject.name}', type: AppDialogType.success);
      } else {
        showAppDialog(context, message: 'Failed to change subject');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final provider = widget.provider;
    final isTablet = ResponsiveHelper.isTablet(context);
    final backgroundColor = isDark ? AppColors.darkCardBackground : Colors.white;
    final textColor = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondaryTextColor = isDark ? AppColors.darkTextSecondary : AppColors.textSecondary;

    final sheetRadius = isTablet ? 32.0 : 24.0;
    final headerPadding = isTablet ? 28.0 : 20.0;
    final titleSize = isTablet ? 26.0 : 20.0;
    final closeIconSize = isTablet ? 30.0 : 24.0;
    final itemIconSize = isTablet ? 64.0 : 48.0;
    final itemIconRadius = isTablet ? 18.0 : 12.0;
    final itemNameSize = isTablet ? 20.0 : 16.0;
    final itemPaddingH = isTablet ? 28.0 : 20.0;
    final itemPaddingV = isTablet ? 16.0 : 12.0;
    final itemGap = isTablet ? 20.0 : 16.0;
    final trailingSize = isTablet ? 30.0 : 24.0;
    final handleWidth = isTablet ? 56.0 : 40.0;

    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
          maxWidth: isTablet ? 600.0 : double.infinity,
        ),
        child: Container(
          margin: isTablet ? const EdgeInsets.only(bottom: 24) : EdgeInsets.zero,
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: isTablet
                ? BorderRadius.circular(sheetRadius)
                : BorderRadius.vertical(top: Radius.circular(sheetRadius)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Handle bar
              Container(
                margin: EdgeInsets.only(top: isTablet ? 16 : 12),
                width: handleWidth,
                height: isTablet ? 5 : 4,
                decoration: BoxDecoration(
                  color: secondaryTextColor.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),

              // Header
              Padding(
                padding: EdgeInsets.all(headerPadding),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Select Subject',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontWeight: FontWeight.w600,
                        fontSize: titleSize,
                        color: textColor,
                      ),
                    ),
                    GestureDetector(
                      onTap: _selectedSubjectId != null ? null : () => Navigator.pop(context),
                      child: Icon(
                        Icons.close,
                        color: _selectedSubjectId != null
                            ? secondaryTextColor.withValues(alpha: 0.3)
                            : secondaryTextColor,
                        size: closeIconSize,
                      ),
                    ),
                  ],
                ),
              ),

              // Divider
              Divider(
                height: 1,
                color: secondaryTextColor.withValues(alpha: 0.2),
              ),

              // Content
              Flexible(
                child: ListenableBuilder(
                  listenable: provider,
                  builder: (context, _) {
                    if (provider.isLoadingAllSubjects) {
                      return const Center(
                        child: Padding(
                          padding: EdgeInsets.all(40),
                          child: CircularProgressIndicator(),
                        ),
                      );
                    }

                    if (provider.allSubjects.isEmpty) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(40),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.school_outlined,
                                size: isTablet ? 64 : 48,
                                color: secondaryTextColor,
                              ),
                              SizedBox(height: isTablet ? 18 : 12),
                              Text(
                                'No subjects available',
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: isTablet ? 20 : 16,
                                  color: secondaryTextColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    return ListView.builder(
                      shrinkWrap: true,
                      padding: EdgeInsets.symmetric(vertical: isTablet ? 12 : 8),
                      itemCount: provider.allSubjects.length,
                      itemBuilder: (context, index) {
                        final subject = provider.allSubjects[index];
                        final isCurrentlySelected = provider.primarySubject?.subjectId == subject.subjectId;
                        final isBeingSelected = _selectedSubjectId == subject.subjectId;
                        final isDisabled = _selectedSubjectId != null && !isBeingSelected;

                        return Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: (_selectedSubjectId != null || isCurrentlySelected)
                                ? null
                                : () => _onSubjectTap(subject),
                            splashColor: AppColors.primaryBlue.withValues(alpha: 0.1),
                            highlightColor: AppColors.primaryBlue.withValues(alpha: 0.05),
                            child: Opacity(
                              opacity: isDisabled ? 0.4 : 1.0,
                              child: Padding(
                                padding: EdgeInsets.symmetric(horizontal: itemPaddingH, vertical: itemPaddingV),
                                child: Row(
                                  children: [
                                    // Icon container
                                    Container(
                                      width: itemIconSize,
                                      height: itemIconSize,
                                      decoration: BoxDecoration(
                                        color: isCurrentlySelected || isBeingSelected
                                            ? AppColors.primaryBlue.withValues(alpha: 0.1)
                                            : (isDark ? AppColors.darkSurface : const Color(0xFFF5F5F5)),
                                        borderRadius: BorderRadius.circular(itemIconRadius),
                                        border: isBeingSelected
                                            ? Border.all(color: AppColors.primaryBlue, width: isTablet ? 3 : 2)
                                            : null,
                                      ),
                                      child: subject.iconUrl != null && subject.iconUrl!.isNotEmpty
                                          ? ClipRRect(
                                              borderRadius: BorderRadius.circular(itemIconRadius - 2),
                                              child: Image.network(
                                                subject.iconUrl!,
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, __, ___) => Icon(
                                                  Icons.school_outlined,
                                                  size: isTablet ? 32 : 24,
                                                  color: isCurrentlySelected || isBeingSelected
                                                      ? AppColors.primaryBlue
                                                      : secondaryTextColor,
                                                ),
                                              ),
                                            )
                                          : Icon(
                                              Icons.school_outlined,
                                              size: isTablet ? 32 : 24,
                                              color: isCurrentlySelected || isBeingSelected
                                                  ? AppColors.primaryBlue
                                                  : secondaryTextColor,
                                            ),
                                    ),
                                    SizedBox(width: itemGap),

                                    // Subject name
                                    Expanded(
                                      child: Text(
                                        subject.name,
                                        style: TextStyle(
                                          fontFamily: 'Poppins',
                                          fontWeight: isCurrentlySelected || isBeingSelected
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                          fontSize: itemNameSize,
                                          color: isCurrentlySelected || isBeingSelected
                                              ? AppColors.primaryBlue
                                              : textColor,
                                        ),
                                      ),
                                    ),

                                    // Trailing indicator
                                    if (isBeingSelected)
                                      SizedBox(
                                        width: trailingSize,
                                        height: trailingSize,
                                        child: const CircularProgressIndicator(
                                          strokeWidth: 2,
                                          valueColor: AlwaysStoppedAnimation<Color>(AppColors.primaryBlue),
                                        ),
                                      )
                                    else if (isCurrentlySelected)
                                      Icon(
                                        Icons.check_circle,
                                        color: AppColors.primaryBlue,
                                        size: trailingSize,
                                      )
                                    else
                                      Icon(
                                        Icons.arrow_forward_ios,
                                        color: secondaryTextColor.withValues(alpha: 0.5),
                                        size: isTablet ? 20 : 16,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),

              // Bottom padding to clear the floating nav bar
              SizedBox(height: MediaQuery.of(context).padding.bottom + (isTablet ? 100 : 90)),
            ],
          ),
        ),
      ),
    );
  }
}
