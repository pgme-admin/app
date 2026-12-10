import 'package:flutter/material.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/widgets/shimmer_skeleton.dart';

/// Skeleton loading widget for the dashboard
class DashboardSkeleton extends StatelessWidget {
  const DashboardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.of(context).padding.top;
    final isTablet = ResponsiveHelper.isTablet(context);
    // Same section rhythm as the home screen (HomeTokens.sectionGap).
    final gap = isTablet ? 40.0 : 32.0;

    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: ResponsiveHelper.getMaxContentWidth(context),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header Skeleton
              _buildHeaderSkeleton(context, topPadding, isTablet),

              SizedBox(height: isTablet ? 40 : 25),

              // Promo banner (or the Live now card) at the top
              _buildLiveClassSkeleton(context, isTablet),

              SizedBox(height: gap),

              // For You Section Skeleton
              _buildForYouSkeleton(context, isTablet),

              SizedBox(height: gap),

              // Packages: header with "See all packages", one card
              _buildPackagesSkeleton(context, isTablet),

              SizedBox(height: gap),

              // Shortcuts row (E-Books, Workshops, All Packages)
              _buildShortcutsSkeleton(context, isTablet),

              SizedBox(height: gap),

              // Faculty Section Skeleton
              _buildFacultySkeleton(context, isTablet),

              SizedBox(height: isTablet ? 120 : 100),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeaderSkeleton(BuildContext context, double topPadding, bool isTablet) {
    return Padding(
      padding: EdgeInsets.only(
        top: topPadding + 20,
        left: isTablet ? 32 : 16,
        right: isTablet ? 32 : 16,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Profile icon
          ShimmerSkeleton.circle(size: isTablet ? 38 : 30),
          SizedBox(width: isTablet ? 16 : 10),
          // Hello text and subtitle
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShimmerSkeleton(
                  width: isTablet ? 240 : 180,
                  height: isTablet ? 32 : 24,
                  borderRadius: isTablet ? 8 : 6,
                ),
                SizedBox(height: isTablet ? 10 : 8),
                ShimmerSkeleton(
                  width: isTablet ? 300 : 220,
                  height: isTablet ? 22 : 16,
                  borderRadius: isTablet ? 6 : 4,
                ),
              ],
            ),
          ),
          // Theme toggle and notifications
          Row(
            children: [
              ShimmerSkeleton(
                width: isTablet ? 66 : 54,
                height: isTablet ? 30 : 26,
                borderRadius: 44,
              ),
              const SizedBox(width: 8),
              ShimmerSkeleton.circle(size: ResponsiveHelper.actionButtonSize(context)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLiveClassSkeleton(BuildContext context, bool isTablet) {
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isTablet ? ResponsiveHelper.horizontalPadding(context) : 16,
          ),
          child: ShimmerSkeleton(
            width: double.infinity,
            height: isTablet ? 260 : 140,
            borderRadius: isTablet ? 28 : 16,
          ),
        ),
        SizedBox(height: isTablet ? 16 : 12),
        // Indicator dots
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(
            3,
            (index) => Padding(
              padding: EdgeInsets.symmetric(horizontal: isTablet ? 6 : 4),
              child: ShimmerSkeleton(
                width: index == 0 ? (isTablet ? 32 : 24) : (isTablet ? 10 : 8),
                height: isTablet ? 10 : 8,
                borderRadius: isTablet ? 5 : 4,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPackagesSkeleton(BuildContext context, bool isTablet) {
    final hPad = isTablet ? ResponsiveHelper.horizontalPadding(context) : 16.0;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: hPad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ShimmerSkeleton(width: isTablet ? 130 : 100, height: isTablet ? 30 : 24, borderRadius: 6),
              ShimmerSkeleton(width: isTablet ? 150 : 110, height: isTablet ? 20 : 16, borderRadius: 4),
            ],
          ),
          const SizedBox(height: 16),
          // Banner (16:9 until the real one loads), name, line, Enroll.
          LayoutBuilder(
            builder: (context, c) => ShimmerSkeleton(
              width: double.infinity,
              height: c.maxWidth * 9 / 16,
              borderRadius: isTablet ? 24 : 16,
            ),
          ),
          const SizedBox(height: 16),
          ShimmerSkeleton(width: isTablet ? 280 : 200, height: isTablet ? 22 : 18, borderRadius: 4),
          const SizedBox(height: 8),
          ShimmerSkeleton(width: isTablet ? 160 : 120, height: isTablet ? 16 : 12, borderRadius: 4),
          const SizedBox(height: 16),
          ShimmerSkeleton(width: double.infinity, height: isTablet ? 52 : 48, borderRadius: 12),
        ],
      ),
    );
  }

  Widget _buildShortcutsSkeleton(BuildContext context, bool isTablet) {
    final hPad = isTablet ? ResponsiveHelper.horizontalPadding(context) : 16.0;
    final gap = isTablet ? 24.0 : 16.0;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: hPad),
      child: Row(
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) SizedBox(width: gap),
            Expanded(
              child: ShimmerSkeleton(width: double.infinity, height: isTablet ? 112 : 96, borderRadius: 16),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildForYouSkeleton(BuildContext context, bool isTablet) {
    return Column(
      children: [
        // Section Header
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isTablet ? ResponsiveHelper.horizontalPadding(context) : 16,
          ),
          child: Row(
            children: [
              ShimmerSkeleton(
                width: isTablet ? 110 : 80,
                height: isTablet ? 30 : 24,
                borderRadius: isTablet ? 8 : 6,
              ),
            ],
          ),
        ),
        SizedBox(height: isTablet ? 16 : 12),

        // Content Cards
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isTablet ? ResponsiveHelper.horizontalPadding(context) : 16,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final availableWidth = constraints.maxWidth;
              const gap = 9.0;
              final resumeCardWidth = (availableWidth - gap) * 0.49;
              final rightColumnWidth = (availableWidth - gap) * 0.51;
              final cardHeight = ResponsiveHelper.forYouCardHeight(context);
              final rightCardHeight = (cardHeight - gap) / 2;

              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Resume Card (Left - Tall)
                  ShimmerSkeleton(
                    width: resumeCardWidth,
                    height: cardHeight,
                    borderRadius: isTablet ? 24 : 18,
                  ),
                  const SizedBox(width: gap),

                  // Right Column
                  SizedBox(
                    width: rightColumnWidth,
                    child: Column(
                      children: [
                        ShimmerSkeleton(
                          width: rightColumnWidth,
                          height: rightCardHeight,
                          borderRadius: isTablet ? 24 : 18,
                        ),
                        const SizedBox(height: 9),
                        ShimmerSkeleton(
                          width: rightColumnWidth,
                          height: rightCardHeight,
                          borderRadius: isTablet ? 24 : 18,
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildFacultySkeleton(BuildContext context, bool isTablet) {
    return Column(
      children: [
        // Section Header
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isTablet ? ResponsiveHelper.horizontalPadding(context) : 16,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ShimmerSkeleton(
                width: isTablet ? 160 : 120,
                height: isTablet ? 32 : 24,
                borderRadius: isTablet ? 8 : 6,
              ),
              ShimmerSkeleton(
                width: isTablet ? 90 : 70,
                height: isTablet ? 22 : 16,
                borderRadius: isTablet ? 6 : 4,
              ),
            ],
          ),
        ),
        SizedBox(height: isTablet ? 20 : 16),

        // Faculty Cards - using Row instead of ListView
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.symmetric(
            horizontal: isTablet ? ResponsiveHelper.horizontalPadding(context) : 16,
          ),
          child: Row(
            children: List.generate(4, (index) {
              return Padding(
                padding: EdgeInsets.only(right: isTablet ? 16 : 12),
                child: Column(
                  children: [
                    ShimmerSkeleton(
                      width: isTablet ? 140 : 100,
                      height: isTablet ? 140 : 100,
                      borderRadius: isTablet ? 16 : 12,
                    ),
                    SizedBox(height: isTablet ? 10 : 8),
                    ShimmerSkeleton(
                      width: isTablet ? 110 : 80,
                      height: isTablet ? 18 : 14,
                      borderRadius: isTablet ? 6 : 4,
                    ),
                    SizedBox(height: isTablet ? 6 : 4),
                    ShimmerSkeleton(
                      width: isTablet ? 80 : 60,
                      height: isTablet ? 16 : 12,
                      borderRadius: isTablet ? 6 : 4,
                    ),
                  ],
                ),
              );
            }),
          ),
        ),
      ],
    );
  }
}
