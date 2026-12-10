import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'package:pgme/core/models/package_model.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/responsive_helper.dart';
import 'package:pgme/core/utils/web_store_launcher.dart';
import 'package:pgme/core/widgets/tappable.dart';
import 'package:pgme/features/home/logic/for_you_plan.dart';
import 'package:pgme/features/home/widgets/home_ui.dart';
import 'package:pgme/features/home/widgets/whole_image.dart';

/// Home "Packages" (round 7, Aviraj 28 Nov): in the place the subject used
/// to be, the packages this student can buy (Theory, Practical, Combo), each
/// as its designed banner shown WHOLE, its name, one short line, and a clear
/// Enroll button below. The card and the button open the same page All
/// Packages opens (where the 6 or 12 month choice is). Stacked, never a
/// sideways scroll on phones. "See all packages" keeps the full catalogue
/// one tap away.
class PackageOffersSection extends StatefulWidget {
  final List<PackageOffer> offers;
  final bool isDark;
  final Color textColor;

  /// Filled buttons only when nothing else on screen is the main action
  /// (no live class, no Continue); tonal otherwise.
  final bool primary;

  /// Trailer per package type, for packages that have none of their own.
  final Map<String, String> typeTrailers;

  /// Shown instead of the cards when loading the packages failed.
  final String? error;
  final VoidCallback? onRetry;

  /// Null: the platform the app runs on.
  final bool? isIOS;

  /// Null: open the package the way All Packages does.
  final void Function(PackageModel package)? onOpenPackage;

  /// Image override for tests.
  final ImageProvider? Function(PackageModel package)? imageFor;

  const PackageOffersSection({
    super.key,
    required this.offers,
    required this.isDark,
    required this.textColor,
    this.primary = false,
    this.typeTrailers = const {},
    this.error,
    this.onRetry,
    this.isIOS,
    this.onOpenPackage,
    this.imageFor,
  });

  @override
  State<PackageOffersSection> createState() => _PackageOffersSectionState();
}

class _PackageOffersSectionState extends State<PackageOffersSection> {
  final _guard = HomeTapGuard();

  void _open(PackageModel package) {
    if (!_guard.allow()) return;
    homeHaptic();
    final custom = widget.onOpenPackage;
    if (custom != null) {
      custom(package);
      return;
    }
    // The page All Packages opens for a package that is not owned.
    if (WebStoreLauncher.shouldUseWebStore) {
      WebStoreLauncher.openProductPage(
        context,
        productType: 'packages',
        productId: package.packageId,
      );
    } else {
      context.push('/package-access?packageId=${Uri.encodeComponent(package.packageId)}');
    }
  }

  void _trailer(PackageModel package, String url) {
    if (!_guard.allow()) return;
    context.push('/trailer-video', extra: {
      'videoUrl': url,
      'videoTitle': '${package.name.trim()} - Trailer',
    });
  }

  @override
  Widget build(BuildContext context) {
    final wording = HomeStoreWording(isIOS: widget.isIOS ?? Platform.isIOS);
    final tablet = ResponsiveHelper.isTablet(context);
    final gap = HomeTokens.cardGap(context);

    final Widget body;
    if (widget.offers.isEmpty && widget.error != null) {
      body = _ErrorRow(isDark: widget.isDark, textColor: widget.textColor, onRetry: widget.onRetry);
    } else {
      final cards = [
        for (final o in widget.offers)
          PackageOfferCard(
            offer: o,
            wording: wording,
            isDark: widget.isDark,
            textColor: widget.textColor,
            primary: widget.primary,
            stretch: tablet && widget.offers.length > 1,
            trailerUrl: _trailerOf(o),
            image: widget.imageFor?.call(o.package),
            onOpen: () => _open(o.package),
            onTrailer: (url) => _trailer(o.package, url),
          ),
      ];
      // Tablets: side by side (no sideways scroll); phones: stacked.
      body = tablet && cards.length > 1
          ? IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < cards.length; i++) ...[
                    if (i > 0) SizedBox(width: gap),
                    Expanded(child: cards[i]),
                  ],
                ],
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < cards.length; i++) ...[
                  if (i > 0) SizedBox(height: gap),
                  cards[i],
                ],
              ],
            );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HomeSectionHeader(
          title: 'Packages',
          actionLabel: 'See all packages',
          onAction: () => context.push('/all-packages'),
          textColor: widget.textColor,
          isDark: widget.isDark,
        ),
        SizedBox(height: HomeTokens.headerGap(context)),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: HomeTokens.gutter(context)),
          child: body,
        ),
      ],
    );
  }

  String? _trailerOf(PackageOffer o) {
    final own = o.package.trailerVideoUrl?.trim();
    if (own != null && own.isNotEmpty) return own;
    return widget.typeTrailers[o.typeSlug];
  }
}

/// One package: the designed banner (whole), the name, one line, Enroll.
class PackageOfferCard extends StatelessWidget {
  final PackageOffer offer;
  final HomeStoreWording wording;
  final bool isDark;
  final Color textColor;
  final bool primary;

  /// In a side-by-side row: push the button to the bottom so the buttons
  /// line up.
  final bool stretch;
  final String? trailerUrl;
  final ImageProvider? image;
  final VoidCallback onOpen;
  final void Function(String url) onTrailer;

  const PackageOfferCard({
    super.key,
    required this.offer,
    required this.wording,
    required this.isDark,
    required this.textColor,
    required this.onOpen,
    required this.onTrailer,
    this.primary = false,
    this.stretch = false,
    this.trailerUrl,
    this.image,
  });

  @override
  Widget build(BuildContext context) {
    final pkg = offer.package;
    final tablet = ResponsiveHelper.isTablet(context);
    final pad = HomeTokens.cardPadding(context);
    final radius = tablet ? 24.0 : 16.0;
    final cardColor = isDark ? AppColors.darkCardBackground : Colors.white;
    final letterbox = isDark ? const Color(0xFF1F2440) : const Color(0xFFEEF3FF);
    final accent = HomeTokens.accent(isDark);
    final secondary = isDark ? AppColors.darkTextSecondary : AppColors.textSecondary;
    final typeTitle = packageTypeTitle(offer.typeSlug);
    final name = pkg.name.trim().isEmpty ? typeTitle : pkg.name.trim();
    final line = packagePlanLine(pkg) ?? _firstLine(pkg.description);
    final price = wording.priceLine(pkg);
    final hasImage = image != null || isDrawableImageUrl(pkg.thumbnailUrl);

    final header = hasImage
        ? WholeImage(
            url: image != null ? 'asset:${pkg.packageId}' : pkg.thumbnailUrl!.trim(),
            provider: image,
            background: letterbox,
            borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
            error: _BrandHeader(slug: offer.typeSlug, title: typeTitle),
          )
        : ClipRRect(
            borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
            child: _BrandHeader(slug: offer.typeSlug, title: typeTitle),
          );

    final enroll = _EnrollButton(
      label: wording.enrollCta,
      primary: primary,
      isDark: isDark,
      onTap: onOpen,
    );

    return Semantics(
      container: true,
      label: [typeTitle, name, if (line != null) line, if (price != null) price].join(', '),
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          excludeFromSemantics: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE3E8F4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ExcludeSemantics(child: header),
                Padding(
                  padding: EdgeInsets.fromLTRB(pad, pad, pad, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExcludeSemantics(
                        child: Text(typeTitle.toUpperCase(), style: HomeTokens.overline(context, accent)),
                      ),
                      const SizedBox(height: 4),
                      ExcludeSemantics(
                        child: Text(
                          name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: HomeTokens.cardTitle(context, textColor),
                        ),
                      ),
                      if (line != null) ...[
                        const SizedBox(height: 4),
                        ExcludeSemantics(
                          child: Text(
                            line,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: HomeTokens.caption(context, secondary, weight: FontWeight.w400),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (stretch) const Spacer() else const SizedBox(height: 16),
                if (stretch) const SizedBox(height: 16),
                Padding(
                  padding: EdgeInsets.fromLTRB(pad, 0, pad, trailerUrl == null ? pad : 8),
                  child: price == null
                      ? enroll
                      : Row(
                          children: [
                            Expanded(
                              child: ExcludeSemantics(
                                child: Text(
                                  price,
                                  maxLines: 2,
                                  style: HomeTokens.body(context, textColor, weight: FontWeight.w600),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Flexible(flex: 2, child: enroll),
                          ],
                        ),
                ),
                if (trailerUrl != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(pad - 4, 0, pad, pad - 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Tappable(
                        onTap: () => onTrailer(trailerUrl!),
                        semanticLabel: 'Watch trailer, $name',
                        excludeChildSemantics: true,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.play_circle_outline_rounded, size: 20, color: accent),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text('Watch trailer',
                                    style: HomeTokens.caption(context, accent, weight: FontWeight.w600)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String? _firstLine(String? text) {
    final t = text?.trim();
    if (t == null || t.isEmpty) return null;
    return t.split('\n').first;
  }
}

class _EnrollButton extends StatelessWidget {
  final String label;
  final bool primary;
  final bool isDark;
  final VoidCallback onTap;

  const _EnrollButton({required this.label, required this.primary, required this.isDark, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final tablet = ResponsiveHelper.isTablet(context);
    final accent = HomeTokens.accent(isDark);
    final bg = primary ? HomeTokens.cobalt : accent.withValues(alpha: isDark ? 0.18 : 0.10);
    final fg = primary ? Colors.white : accent;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: tablet ? 52 : 48, minWidth: double.infinity),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Center(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontWeight: FontWeight.w600,
                    fontSize: tablet ? 17 : 15,
                    height: 1.25,
                    color: fg,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The brand banner for a package without a drawable picture.
class _BrandHeader extends StatelessWidget {
  final String slug;
  final String title;

  const _BrandHeader({required this.slug, required this.title});

  @override
  Widget build(BuildContext context) {
    final colors = switch (slug) {
      'practical' => const [HomeTokens.ink, HomeTokens.cobalt],
      'combo' => const [HomeTokens.ink, HomeTokens.sky],
      _ => const [HomeTokens.cobalt, HomeTokens.sky],
    };
    final icon = switch (slug) {
      'practical' => Icons.science_outlined,
      'combo' => Icons.workspaces_outline,
      _ => Icons.menu_book_outlined,
    };
    final tablet = ResponsiveHelper.isTablet(context);
    return Container(
      constraints: BoxConstraints(minHeight: tablet ? 112 : 88),
      padding: EdgeInsets.all(tablet ? 20 : 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
      ),
      child: Row(
        children: [
          Container(
            width: tablet ? 52 : 44,
            height: tablet ? 52 : 44,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: Colors.white, size: tablet ? 28 : 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(title, style: HomeTokens.cardTitle(context, Colors.white)),
          ),
        ],
      ),
    );
  }
}

class _ErrorRow extends StatelessWidget {
  final bool isDark;
  final Color textColor;
  final VoidCallback? onRetry;

  const _ErrorRow({required this.isDark, required this.textColor, this.onRetry});

  @override
  Widget build(BuildContext context) {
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
          Expanded(child: Text('Could not load the packages.', style: HomeTokens.body(context, textColor))),
          if (onRetry != null)
            Tappable(
              onTap: onRetry,
              child: Text('Try again',
                  style: HomeTokens.body(context, HomeTokens.accent(isDark), weight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }
}
