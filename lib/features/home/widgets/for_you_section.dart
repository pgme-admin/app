import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:pgme/core/models/video_model.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/widgets/shimmer_skeleton.dart';
import 'package:pgme/core/widgets/tappable.dart';
import 'package:pgme/features/home/logic/for_you_plan.dart';
import 'package:pgme/features/home/widgets/home_ui.dart';

/// "For You": shown when the student has something to continue or owns a
/// package (what is for sale is in the Home Packages section):
/// * "Continue where you left off" only for a video this student can play;
/// * both "View Classes" tiles, Theory and Practical, as before round 7, so
///   the classes are one tap from Home (28 Nov review). A type the student
///   does not own shows the lock instead of play and opens its tab, which
///   shows the package.
///
/// Layout follows what there is: the Continue card beside the owned tiles
/// (the original two-column grid); everything grows with large system text
/// instead of clipping.
class ForYouSection extends StatefulWidget {
  final VideoModel? lastWatched;
  final bool isLoading;
  final String? error;
  final VoidCallback? onRetry;
  final bool hasTheorySubscription;
  final bool hasPracticalSubscription;

  /// What to show. Null: derived from the flags above (owned tiles, and the
  /// Continue card when [lastWatched] is set).
  final ForYouPlan? plan;

  const ForYouSection({
    super.key,
    this.lastWatched,
    this.isLoading = false,
    this.error,
    this.onRetry,
    this.hasTheorySubscription = false,
    this.hasPracticalSubscription = false,
    this.plan,
  });

  @override
  State<ForYouSection> createState() => _ForYouSectionState();
}

class _ForYouSectionState extends State<ForYouSection> {
  final _guard = HomeTapGuard();

  ForYouPlan get _plan =>
      widget.plan ??
      planForYou(
        packages: const [],
        hasTheory: widget.hasTheorySubscription,
        hasPractical: widget.hasPracticalSubscription,
        continuePlayable: widget.lastWatched != null,
      );

  /// A "View Classes" tile: opens that type's tab, as the app always did
  /// (the tab shows the classes, or the package with its lock if not owned).
  void _openTile(String slug, bool owned) {
    if (!_guard.allow()) return;
    context.push(slug == 'practical'
        ? '/practical-series?subscribed=$owned'
        : '/revision-series?subscribed=$owned');
  }

  void _openContinue(VideoModel video) {
    if (!_guard.allow()) return;
    homeHaptic();
    context.push('/video/${Uri.encodeComponent(video.videoId)}?resume=${video.positionSeconds}');
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Provider.of<ThemeProvider>(context).isDarkMode;
    final textColor = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final isTablet = ResponsiveHelper.isTablet(context);
    final plan = _plan;
    final gap = HomeTokens.gridGap(context);
    final gutter = HomeTokens.gutter(context);

    final video = plan.showContinue ? widget.lastWatched : null;
    // Both "View Classes" tiles whenever For You shows (Continue or anything
    // owned), as before round 7: one tap from Home to the classes. A type
    // the student does not own keeps its tile, with the lock instead of play.
    final owned = plan.hasOwnedContent ? [plan.theory, plan.practical] : const <ForYouSlot>[];

    Widget body;
    if (!plan.hasOwnedContent && widget.isLoading) {
      body = _loadingPlaceholder(context, isTablet);
    } else if (!plan.hasOwnedContent && widget.error != null) {
      body = _errorRow(context, isDark, textColor);
    } else {
      final rows = <Widget>[];

      // Continue + owned tiles: the original grid.
      if (video != null && owned.isNotEmpty) {
        final minH = owned.length == 2
            ? ResponsiveHelper.forYouCardHeight(context)
            : ResponsiveHelper.forYouSmallCardHeight(context) * 1.35;
        rows.add(ConstrainedBox(
          constraints: BoxConstraints(minHeight: minH),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 49, child: _continueCard(context, isDark, video, isTablet, compact: true)),
                SizedBox(width: gap),
                Expanded(
                  flex: 51,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < owned.length; i++) ...[
                        if (i > 0) SizedBox(height: gap),
                        Expanded(child: _ownedTile(context, isDark, owned[i].typeSlug, isTablet, owned: owned[i].isOwned)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ));
      } else if (video != null) {
        rows.add(_continueCard(context, isDark, video, isTablet, compact: false));
      } else if (owned.length == 2) {
        rows.add(ConstrainedBox(
          constraints: BoxConstraints(minHeight: ResponsiveHelper.forYouSmallCardHeight(context)),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _ownedTile(context, isDark, owned[0].typeSlug, isTablet, owned: owned[0].isOwned)),
                SizedBox(width: gap),
                Expanded(child: _ownedTile(context, isDark, owned[1].typeSlug, isTablet, owned: owned[1].isOwned)),
              ],
            ),
          ),
        ));
      } else if (owned.length == 1) {
        rows.add(ConstrainedBox(
          constraints: BoxConstraints(minHeight: ResponsiveHelper.forYouSmallCardHeight(context)),
          child: _ownedTile(context, isDark, owned[0].typeSlug, isTablet, owned: owned[0].isOwned),
        ));
      }

      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) SizedBox(height: gap),
            rows[i],
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HomeSectionHeader(title: 'For You', textColor: textColor, isDark: isDark),
        SizedBox(height: HomeTokens.headerGap(context)),
        Padding(padding: EdgeInsets.symmetric(horizontal: gutter), child: body),
      ],
    );
  }

  Widget _loadingPlaceholder(BuildContext context, bool isTablet) {
    final h = ResponsiveHelper.forYouSmallCardHeight(context);
    return Row(
      children: [
        Expanded(child: ShimmerSkeleton(width: double.infinity, height: h, borderRadius: isTablet ? 22 : 14)),
        SizedBox(width: HomeTokens.gridGap(context)),
        Expanded(child: ShimmerSkeleton(width: double.infinity, height: h, borderRadius: isTablet ? 22 : 14)),
      ],
    );
  }

  Widget _errorRow(BuildContext context, bool isDark, Color textColor) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(HomeTokens.cardPadding(context)),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCardBackground : const Color(0xFFF5F8FF),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(Icons.cloud_off_rounded, color: HomeTokens.accent(isDark)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Could not load your classes.',
              style: HomeTokens.body(context, textColor),
            ),
          ),
          if (widget.onRetry != null)
            Tappable(
              onTap: widget.onRetry,
              child: Text('Try again',
                  style: HomeTokens.body(context, HomeTokens.accent(isDark), weight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }

  Widget _continueCard(BuildContext context, bool isDark, VideoModel video, bool isTablet, {required bool compact}) {
    final labelColor = isDark ? AppColors.darkTextSecondary : const Color(0xFF555555);
    final titleColor = isDark ? Colors.white : const Color(0xFF000000);
    final accent = isDark ? const Color(0xFF00BEFA) : AppColors.primaryBlue;
    final pad = isTablet ? 26.0 : 16.0;
    final playSize = isTablet ? 50.0 : 36.0;
    final remaining = video.remainingMinutes;
    final finished = video.completed || remaining <= 0;
    final timeText = finished ? 'Watched' : '$remaining min left';
    final progress = (video.watchPercentage.clamp(0, 100)) / 100.0;

    final card = Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(isTablet ? 26 : 18),
        gradient: LinearGradient(
          begin: const Alignment(-0.5, -0.5),
          end: const Alignment(0.5, 0.5),
          colors: isDark
              ? const [Color(0xFF1A3A5C), Color(0xFF2D5A9E)]
              : const [Color(0xFFCDE5FF), Color(0xFF8FC6FF)],
        ),
      ),
      padding: EdgeInsets.all(pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('RESUME', style: HomeTokens.overline(context, labelColor)),
              SizedBox(height: compact ? (isTablet ? 20 : 12) : 8),
              Text(
                compact ? 'Continue where\nyou left off' : 'Continue where you left off',
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontWeight: FontWeight.w600,
                  fontSize: isTablet ? 26 : 18,
                  height: 1.3,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                video.title.trim().isEmpty ? 'Your last class' : video.title,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontWeight: FontWeight.w400,
                  fontSize: isTablet ? 19 : 14,
                  height: 1.3,
                  color: accent,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          SizedBox(height: isTablet ? 18 : 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 4,
                  backgroundColor: (isDark ? Colors.white : AppColors.primaryBlue).withValues(alpha: 0.15),
                  valueColor: AlwaysStoppedAnimation<Color>(accent),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      timeText,
                      maxLines: 2,
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontWeight: FontWeight.w500,
                        fontSize: isTablet ? 19 : 14,
                        color: titleColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _roundIcon(isDark, playSize, Icons.play_arrow),
                ],
              ),
            ],
          ),
        ],
      ),
    );

    return Semantics(
      button: true,
      label: 'Continue where you left off, ${video.title}, $timeText',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openContinue(video),
        child: compact ? card : ConstrainedBox(constraints: const BoxConstraints(minHeight: 150), child: card),
      ),
    );
  }

  Widget _ownedTile(BuildContext context, bool isDark, String slug, bool isTablet, {bool owned = true}) {
    final practical = slug == 'practical';
    final imageWidth = practical ? (isTablet ? 180.0 : 123.0) : (isTablet ? 160.0 : 101.0);
    final imageHeight = practical ? (isTablet ? 135.0 : 85.0) : (isTablet ? 130.0 : 78.0);
    final btnSize = isTablet ? 48.0 : 32.0;
    final radius = isTablet ? 22.0 : 12.0;
    final pad = isTablet ? 24.0 : 12.0;
    final label = practical ? 'PRACTICAL' : 'THEORY';

    return Semantics(
      button: true,
      label: '${practical ? 'Practical' : 'Theory'}, View Classes${owned ? '' : ', locked'}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openTile(slug, owned),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            gradient: LinearGradient(
              begin: const Alignment(-0.5, -0.5),
              end: const Alignment(0.8, 0.8),
              colors: isDark
                  ? const [Color(0xFF1A3A5C), Color(0xFF2D5A9E)]
                  : const [Color(0xFFCDE5FF), Color(0xFF8FC6FF)],
              stops: practical ? const [0.0689, 0.899] : const [0.1132, 0.9348],
            ),
          ),
          child: Stack(
            children: [
              Positioned(
                right: 0,
                bottom: 0,
                child: ClipRRect(
                  borderRadius: BorderRadius.only(bottomRight: Radius.circular(radius)),
                  child: Image.asset(
                    practical ? 'assets/illustrations/2.png' : 'assets/illustrations/1.png',
                    width: imageWidth,
                    height: imageHeight,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) =>
                        SizedBox(width: imageWidth, height: imageHeight),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.all(pad),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label,
                        style: HomeTokens.overline(
                            context, isDark ? AppColors.darkTextSecondary : const Color(0xFF555555))),
                    SizedBox(height: isTablet ? 14 : 8),
                    Text(
                      'View Classes',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontWeight: FontWeight.w600,
                        fontSize: isTablet ? 22 : 16,
                        height: 1.25,
                        color: isDark ? Colors.white : const Color(0xFF000000),
                      ),
                    ),
                    // Room for the play button, so text never runs under it.
                    SizedBox(height: btnSize + (isTablet ? 8 : 4)),
                  ],
                ),
              ),
              Positioned(
                bottom: isTablet ? 20 : 12,
                right: isTablet ? 20 : 12,
                child: _roundIcon(isDark, btnSize, owned ? Icons.play_arrow : Icons.lock),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _roundIcon(bool isDark, double size, IconData icon) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : Colors.white,
        shape: BoxShape.circle,
        border: Border.all(
          color: isDark ? AppColors.darkTextSecondary : const Color(0xFF000000),
          width: 1.5,
        ),
      ),
      child: Center(
        child: Icon(icon, size: size * 0.56, color: isDark ? Colors.white : const Color(0xFF000000)),
      ),
    );
  }
}
