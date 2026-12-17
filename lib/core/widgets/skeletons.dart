import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

/// Loading placeholders shaped like the content that is on its way, so a
/// screen does not jump when the data lands. One shimmer runs over the whole
/// placeholder (cheaper than one per box), in the colours the existing
/// `ShimmerWidgets` use. Screen readers hear "Loading" once.

bool _isTablet(BuildContext context) => MediaQuery.sizeOf(context).shortestSide >= 600;

class _Shimmer extends StatelessWidget {
  const _Shimmer({required this.child, this.brightness});

  final Widget child;

  /// For screens that are always light (or dark) whatever the app theme.
  final Brightness? brightness;

  @override
  Widget build(BuildContext context) {
    final isDark = (brightness ?? Theme.of(context).brightness) == Brightness.dark;
    return Semantics(
      label: 'Loading',
      liveRegion: true,
      child: ExcludeSemantics(
        child: Shimmer.fromColors(
          baseColor: isDark ? const Color(0xFF2A2A2A) : const Color(0xFFE0E0E0),
          highlightColor: isDark ? const Color(0xFF3A3A3A) : const Color(0xFFF5F5F5),
          child: child,
        ),
      ),
    );
  }
}

/// A grey block inside a skeleton.
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({super.key, this.width, this.height = 14, this.radius = 6});

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// Cards with a 16:9 picture and two or three lines under it: workshops,
/// sessions, books with covers.
class SkeletonCardList extends StatelessWidget {
  const SkeletonCardList({
    super.key,
    this.itemCount = 3,
    this.padding,
    this.imageAspectRatio = 16 / 9,
    this.radius,
  });

  final int itemCount;
  final EdgeInsetsGeometry? padding;
  final double imageAspectRatio;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final isTablet = _isTablet(context);
    final r = radius ?? (isTablet ? 26.0 : 18.0);
    return _Shimmer(
      child: ListView.separated(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding ?? EdgeInsets.fromLTRB(isTablet ? 24 : 16, 4, isTablet ? 24 : 16, 16),
        itemCount: itemCount,
        separatorBuilder: (_, __) => SizedBox(height: isTablet ? 18 : 12),
        itemBuilder: (context, _) => Container(
          decoration: BoxDecoration(
            border: Border.all(color: Colors.white, width: 1),
            borderRadius: BorderRadius.circular(r),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: imageAspectRatio,
                child: const SkeletonBox(radius: 0),
              ),
              Padding(
                padding: EdgeInsets.all(isTablet ? 18 : 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(width: isTablet ? 120 : 80, height: 10),
                    const SizedBox(height: 10),
                    SkeletonBox(height: isTablet ? 20 : 16),
                    const SizedBox(height: 8),
                    SkeletonBox(width: isTablet ? 260 : 180, height: isTablet ? 15 : 12),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        SkeletonBox(width: isTablet ? 28 : 22, height: isTablet ? 28 : 22, radius: 20),
                        const SizedBox(width: 8),
                        SkeletonBox(width: isTablet ? 140 : 100, height: 12),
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

/// Rows with a square or round picture on the left and two lines of text:
/// notifications, notes, orders, downloads.
class SkeletonRowList extends StatelessWidget {
  const SkeletonRowList({
    super.key,
    this.itemCount = 6,
    this.padding,
    this.leadingSize,
    this.circleLeading = false,
    this.rowHeight,
    this.spacing,
    this.radius,
  });

  final int itemCount;
  final EdgeInsetsGeometry? padding;
  final double? leadingSize;
  final bool circleLeading;

  /// Height of each row's card. Null for a bare row without a card.
  final double? rowHeight;
  final double? spacing;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final isTablet = _isTablet(context);
    final lead = leadingSize ?? (isTablet ? 64.0 : 48.0);
    final r = radius ?? (isTablet ? 16.0 : 12.0);
    return _Shimmer(
      child: ListView.separated(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding ?? EdgeInsets.fromLTRB(isTablet ? 24 : 16, 8, isTablet ? 24 : 16, 16),
        itemCount: itemCount,
        separatorBuilder: (_, __) => SizedBox(height: spacing ?? (isTablet ? 14 : 10)),
        itemBuilder: (context, i) {
          final row = Row(
            children: [
              SkeletonBox(width: lead, height: lead, radius: circleLeading ? lead / 2 : r * 0.75),
              SizedBox(width: isTablet ? 16 : 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FractionallySizedBox(
                      widthFactor: i.isEven ? 0.9 : 0.7,
                      child: SkeletonBox(height: isTablet ? 18 : 14),
                    ),
                    const SizedBox(height: 8),
                    FractionallySizedBox(
                      widthFactor: i.isEven ? 0.55 : 0.45,
                      child: SkeletonBox(height: isTablet ? 14 : 11),
                    ),
                  ],
                ),
              ),
            ],
          );
          if (rowHeight == null) return row;
          return Container(
            height: rowHeight,
            padding: EdgeInsets.symmetric(horizontal: isTablet ? 16 : 12),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white, width: 1),
              borderRadius: BorderRadius.circular(r),
            ),
            child: row,
          );
        },
      ),
    );
  }
}

/// A detail page on its way: a wide picture, a title, a few facts and a
/// paragraph. [header] (the screen's own title bar) stays live above it so
/// Back works while loading.
class SkeletonDetail extends StatelessWidget {
  const SkeletonDetail({
    super.key,
    this.header,
    this.padding,
    this.showImage = true,
    this.imageAspectRatio = 16 / 9,
    this.radius,
  });

  final Widget? header;
  final EdgeInsetsGeometry? padding;
  final bool showImage;
  final double imageAspectRatio;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final isTablet = _isTablet(context);
    final r = radius ?? (isTablet ? 28.0 : 20.0);
    final body = _Shimmer(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding ?? EdgeInsets.fromLTRB(isTablet ? 24 : 16, 8, isTablet ? 24 : 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showImage) ...[
              AspectRatio(
                aspectRatio: imageAspectRatio,
                child: SkeletonBox(radius: r),
              ),
              SizedBox(height: isTablet ? 22 : 18),
            ],
            SkeletonBox(width: isTablet ? 120 : 90, height: 12),
            const SizedBox(height: 12),
            SkeletonBox(height: isTablet ? 26 : 20),
            const SizedBox(height: 8),
            SkeletonBox(width: isTablet ? 320 : 200, height: isTablet ? 26 : 20),
            SizedBox(height: isTablet ? 22 : 18),
            for (var i = 0; i < 3; i++) ...[
              Row(
                children: [
                  SkeletonBox(width: isTablet ? 22 : 18, height: isTablet ? 22 : 18, radius: 20),
                  const SizedBox(width: 10),
                  SkeletonBox(width: isTablet ? 220 : 150, height: 12),
                ],
              ),
              const SizedBox(height: 12),
            ],
            SizedBox(height: isTablet ? 12 : 8),
            for (var i = 0; i < 4; i++) ...[
              FractionallySizedBox(
                widthFactor: i == 3 ? 0.6 : 1,
                child: const SkeletonBox(height: 12),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
      ),
    );
    if (header == null) return body;
    return Column(
      children: [
        header!,
        Expanded(child: body),
      ],
    );
  }
}

/// A grid of tiles, e.g. the subject picker.
class SkeletonGrid extends StatelessWidget {
  const SkeletonGrid({
    super.key,
    this.crossAxisCount = 2,
    this.childAspectRatio = 1,
    this.itemCount = 6,
    this.spacing = 16,
    this.padding,
    this.radius = 16,
    this.brightness,
  });

  final int crossAxisCount;
  final double childAspectRatio;
  final int itemCount;
  final double spacing;
  final EdgeInsetsGeometry? padding;
  final double radius;

  /// Set for screens that stay light in dark mode.
  final Brightness? brightness;

  @override
  Widget build(BuildContext context) {
    return _Shimmer(
      brightness: brightness,
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding ?? const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          crossAxisSpacing: spacing,
          mainAxisSpacing: spacing,
          childAspectRatio: childAspectRatio,
        ),
        itemCount: itemCount,
        itemBuilder: (_, __) => SkeletonBox(radius: radius),
      ),
    );
  }
}
