import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pgme/core/models/package_model.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/core/utils/package_pricing.dart';
import 'package:pgme/core/utils/package_type_slug.dart';

/// Prices are not shown inside the iOS app (purchases happen on the web
/// store), so every widget here hides them there by default.
bool get _showPricesByDefault => !Platform.isIOS;

Color _accent(bool isDark) =>
    isDark ? const Color(0xFF0047CF) : const Color(0xFF0000D1);

/// Selectable plan (tier) cards: duration first ("6 months"), then price.
///
/// The selected card is filled with the accent colour and carries a check
/// mark, so the choice is obvious at a glance. The plan the customer already
/// owns is labelled "Your plan".
class PlanPicker extends StatelessWidget {
  final PackageModel package;
  final int selectedPosition;
  final ValueChanged<int> onSelected;
  final bool isDark;
  final bool isTablet;
  final bool? showPrices;

  /// Lay the cards out in a horizontal scroller (detail page) instead of a
  /// wrapping grid (dialogs).
  final bool horizontal;
  final EdgeInsetsGeometry horizontalPadding;

  const PlanPicker({
    super.key,
    required this.package,
    required this.selectedPosition,
    required this.onSelected,
    required this.isDark,
    required this.isTablet,
    this.showPrices,
    this.horizontal = false,
    this.horizontalPadding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final options = package.planOptions;
    if (options.isEmpty) return const SizedBox.shrink();
    final owned = package.ownedTierIndex;
    final prices = showPrices ?? _showPricesByDefault;

    Widget card(int i) => _PlanCard(
          tier: options[i],
          selected: i == selectedPosition,
          owned: owned != null && options[i].index == owned,
          showPrice: prices,
          isDark: isDark,
          isTablet: isTablet,
          onTap: () => onSelected(i),
        );

    if (horizontal && options.length == 2) {
      // The usual "6 months or 12 months": the two cards side by side,
      // sharing the width and growing with their content, so a narrow
      // phone or large system text never clips them.
      return Padding(
        padding: horizontalPadding,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: card(0)),
              SizedBox(width: isTablet ? 14 : 10),
              Expanded(child: card(1)),
            ],
          ),
        ),
      );
    }

    if (horizontal) {
      // Taller with large system text, so the card content never clips.
      final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
      return SizedBox(
        height: (isTablet ? 128 : (prices ? 112 : 92)) * scale,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: horizontalPadding,
          itemCount: options.length,
          separatorBuilder: (_, __) => SizedBox(width: isTablet ? 14 : 10),
          itemBuilder: (_, i) => SizedBox(width: isTablet ? 170 : 140, child: card(i)),
        ),
      );
    }

    return LayoutBuilder(builder: (context, constraints) {
      final gap = isTablet ? 10.0 : 8.0;
      final columns = options.length == 1 ? 1 : 2;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (var i = 0; i < options.length; i++) SizedBox(width: width, child: card(i)),
        ],
      );
    });
  }
}

class _PlanCard extends StatelessWidget {
  final PackageTier tier;
  final bool selected;
  final bool owned;
  final bool showPrice;
  final bool isDark;
  final bool isTablet;
  final VoidCallback onTap;

  const _PlanCard({
    required this.tier,
    required this.selected,
    required this.owned,
    required this.showPrice,
    required this.isDark,
    required this.isTablet,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = _accent(isDark);
    final surface = isDark ? AppColors.darkSurface : Colors.white;
    final border = isDark ? AppColors.darkDivider : const Color(0xFFDADFE6);
    final text = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondary = isDark ? AppColors.darkTextSecondary : const Color(0xFF666666);
    final fg = selected ? Colors.white : text;
    final fgSecondary = selected ? Colors.white70 : secondary;
    final subtitle = tierDisplaySubtitle(tier);
    final original = tier.originalPrice ?? tier.price;
    final hasStrike = showPrice && original > tier.effectivePrice;

    return Semantics(
      button: true,
      selected: selected,
      label: '${tierDisplayTitle(tier)}${showPrice ? ', ${formatRupees(tier.effectivePrice)}' : ''}'
          '${owned ? ', your current plan' : ''}',
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.all(isTablet ? 14 : 12),
          decoration: BoxDecoration(
            color: selected ? accent : surface,
            borderRadius: BorderRadius.circular(isTablet ? 16 : 12),
            border: Border.all(color: selected ? accent : border, width: selected ? 2 : 1.2),
            boxShadow: selected
                ? [BoxShadow(color: accent.withValues(alpha: 0.25), blurRadius: 10, offset: const Offset(0, 4))]
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tierDisplayTitle(tier),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: isTablet ? 17 : 15,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
                  ),
                  Icon(
                    selected ? Icons.check_circle : Icons.radio_button_unchecked,
                    size: isTablet ? 22 : 18,
                    color: selected ? Colors.white : border,
                  ),
                ],
              ),
              if (subtitle != null)
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: 'Poppins', fontSize: isTablet ? 13 : 11, color: fgSecondary),
                ),
              if (showPrice) ...[
                SizedBox(height: isTablet ? 6 : 4),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 6,
                  children: [
                    Text(
                      formatRupees(tier.effectivePrice),
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: isTablet ? 17 : 15,
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                    if (hasStrike)
                      Text(
                        formatRupees(original),
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: isTablet ? 13 : 11,
                          color: fgSecondary,
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                  ],
                ),
              ],
              if (owned) ...[
                SizedBox(height: isTablet ? 6 : 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: selected ? Colors.white.withValues(alpha: 0.2) : const Color(0xFF4CAF50).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    'Your plan',
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: isTablet ? 12 : 10,
                      fontWeight: FontWeight.w600,
                      color: selected ? Colors.white : const Color(0xFF2E7D32),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Read-only price line for a package card: "From ₹8,000 · 6 months or 12
/// months" for tiered packages, "₹8,000 / 6 months" otherwise. Uses the real
/// tier data, never the package-level price of a tiered package.
class PlanPriceSummary extends StatelessWidget {
  final PackageModel package;
  final Color textColor;
  final Color secondaryTextColor;
  final double priceSize;
  final double durationSize;
  final bool? showPrices;

  const PlanPriceSummary({
    super.key,
    required this.package,
    required this.textColor,
    required this.secondaryTextColor,
    this.priceSize = 24,
    this.durationSize = 12,
    this.showPrices,
  });

  @override
  Widget build(BuildContext context) {
    final prices = showPrices ?? _showPricesByDefault;
    final tiered = package.hasPlanOptions;
    final durations = package.durationOptionsLabel;
    final price = tiered ? package.lowestPrice : package.priceForPlan(0);
    final strike = !tiered && package.isOnSale && package.salePrice != null && package.price > package.salePrice!
        ? package.price
        : null;

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: 6,
      runSpacing: 2,
      children: [
        if (prices && tiered)
          Text('From', style: TextStyle(fontFamily: 'Poppins', fontSize: durationSize + 1, color: secondaryTextColor)),
        if (prices)
          Text(
            formatRupees(price),
            style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w700, fontSize: priceSize, color: textColor),
          ),
        if (prices && strike != null)
          Text(
            formatRupees(strike),
            style: TextStyle(
              fontFamily: 'Poppins',
              fontSize: durationSize + 2,
              color: secondaryTextColor,
              decoration: TextDecoration.lineThrough,
            ),
          ),
        if (durations.isNotEmpty)
          Text(
            prices ? (tiered ? durations : '/ $durations') : (tiered ? 'Plans: $durations' : '$durations access'),
            style: TextStyle(fontFamily: 'Poppins', fontSize: durationSize, color: secondaryTextColor),
          ),
      ],
    );
  }
}

/// "This combo includes" list built from the combo's `bundled_packages`.
/// Renders nothing when the contents are unknown, so a screen never claims
/// contents it hasn't been told about.
class BundleContents extends StatelessWidget {
  final List<BundledItem> items;
  final bool isDark;
  final bool isTablet;
  final String title;

  const BundleContents({
    super.key,
    required this.items,
    required this.isDark,
    required this.isTablet,
    this.title = 'This combo includes',
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final text = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondary = isDark ? AppColors.darkTextSecondary : const Color(0xFF666666);
    final iconColor = isDark ? const Color(0xFF00BEFA) : const Color(0xFF1847A2);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: TextStyle(
            fontFamily: 'Poppins',
            fontSize: isTablet ? 15 : 13,
            fontWeight: FontWeight.w600,
            color: text,
          ),
        ),
        SizedBox(height: isTablet ? 8 : 6),
        for (final item in items)
          Padding(
            padding: EdgeInsets.only(bottom: isTablet ? 8 : 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    _iconForType(item.typeLabel),
                    size: isTablet ? 20 : 17,
                    color: iconColor,
                  ),
                ),
                SizedBox(width: isTablet ? 10 : 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: item.name),
                      if (item.typeLabel != null)
                        TextSpan(text: '  ${item.typeLabel}', style: TextStyle(color: secondary, fontSize: isTablet ? 13 : 11)),
                    ]),
                    style: TextStyle(fontFamily: 'Poppins', fontSize: isTablet ? 15 : 13, color: text, height: 1.3),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  static IconData _iconForType(String? label) {
    final slug = PackageTypeSlug.derive(label);
    if (slug == PackageTypeSlug.practical) return Icons.science_outlined;
    if (slug == PackageTypeSlug.theory) return Icons.menu_book_outlined;
    return Icons.check_circle_outline;
  }
}

/// Theory / Practical / Combo choice for one subject. Each option shows its
/// type, the package name, and for a combo what it includes, so "you took
/// Theory, you can also take the Combo" is visible on the page.
class PackageTypeSwitcher extends StatelessWidget {
  final List<PackageModel> packages;
  final String selectedPackageId;
  final ValueChanged<PackageModel> onSelected;
  final Map<String, List<BundledItem>> bundleContents;
  final bool isDark;
  final bool isTablet;

  const PackageTypeSwitcher({
    super.key,
    required this.packages,
    required this.selectedPackageId,
    required this.onSelected,
    required this.isDark,
    required this.isTablet,
    this.bundleContents = const {},
  });

  @override
  Widget build(BuildContext context) {
    if (packages.length < 2) return const SizedBox.shrink();
    final accent = _accent(isDark);
    final surface = isDark ? AppColors.darkSurface : Colors.white;
    final border = isDark ? AppColors.darkDivider : const Color(0xFFDADFE6);
    final text = isDark ? AppColors.darkTextPrimary : const Color(0xFF000000);
    final secondary = isDark ? AppColors.darkTextSecondary : const Color(0xFF666666);

    return Column(
      children: [
        for (final pkg in packages)
          Padding(
            padding: EdgeInsets.only(bottom: isTablet ? 10 : 8),
            child: Builder(builder: (context) {
              final selected = pkg.packageId == selectedPackageId;
              final contents = bundleContents[pkg.packageId] ?? const <BundledItem>[];
              final includes = contents.isEmpty
                  ? null
                  : 'Includes ${contents.map((c) => c.typeLabel ?? c.name).join(' + ')}';
              return Semantics(
                button: true,
                selected: selected,
                child: GestureDetector(
                  onTap: () => onSelected(pkg),
                  behavior: HitTestBehavior.opaque,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: EdgeInsets.symmetric(horizontal: isTablet ? 16 : 14, vertical: isTablet ? 14 : 12),
                    decoration: BoxDecoration(
                      color: selected ? accent.withValues(alpha: isDark ? 0.25 : 0.06) : surface,
                      borderRadius: BorderRadius.circular(isTablet ? 16 : 12),
                      border: Border.all(color: selected ? accent : border, width: selected ? 2 : 1.2),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                          size: isTablet ? 24 : 20,
                          color: selected ? accent : border,
                        ),
                        SizedBox(width: isTablet ? 12 : 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                packageTypeLabel(pkg),
                                style: TextStyle(
                                  fontFamily: 'Poppins',
                                  fontSize: isTablet ? 16 : 14,
                                  fontWeight: FontWeight.w700,
                                  color: text,
                                ),
                              ),
                              Text(
                                includes ?? pkg.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontFamily: 'Poppins', fontSize: isTablet ? 13 : 12, color: secondary),
                              ),
                            ],
                          ),
                        ),
                        if (pkg.isPurchased)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFF4CAF50).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Owned',
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: isTablet ? 12 : 11,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFF2E7D32),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
      ],
    );
  }
}


/// Plan choice + price for an enrollment popup: the plan cards when the
/// package has tiers, then the selected plan's price and duration.
class EnrollPlanSection extends StatelessWidget {
  final PackageModel package;
  final int selectedPosition;
  final ValueChanged<int> onSelected;
  final bool isDark;
  final bool isTablet;
  final Color textColor;
  final Color secondaryTextColor;

  const EnrollPlanSection({
    super.key,
    required this.package,
    required this.selectedPosition,
    required this.onSelected,
    required this.isDark,
    required this.isTablet,
    required this.textColor,
    required this.secondaryTextColor,
  });

  @override
  Widget build(BuildContext context) {
    final duration = formatPlanDuration(package.durationForPlan(selectedPosition));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (package.hasPlanOptions) ...[
          Text(
            'Choose your plan',
            style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w600, fontSize: isTablet ? 16 : 13, color: textColor),
          ),
          const SizedBox(height: 8),
          PlanPicker(
            package: package,
            selectedPosition: selectedPosition,
            isDark: isDark,
            isTablet: isTablet,
            onSelected: onSelected,
          ),
          const SizedBox(height: 12),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (!Platform.isIOS)
              Text(
                formatRupees(package.priceForPlan(selectedPosition)),
                style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w700, fontSize: isTablet ? 30 : 24, color: textColor),
              ),
            if (duration.isNotEmpty) ...[
              if (!Platform.isIOS) const SizedBox(width: 8),
              Text(
                Platform.isIOS ? '$duration access' : '/ $duration',
                style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w400, fontSize: isTablet ? 14 : 12, color: secondaryTextColor),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
