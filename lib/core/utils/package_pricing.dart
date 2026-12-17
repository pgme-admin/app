/// One place for how a package's plans (tiers), prices and durations are
/// worded and chosen in the app.
///
/// Several screens used to format durations and pick prices on their own:
/// some read the package-level price and duration and ignored tiers entirely,
/// and one invented a price when none was loaded. Everything that shows a
/// plan to a customer should go through here.
library;

import 'package:pgme/core/models/package_model.dart';
import 'package:pgme/core/utils/package_type_slug.dart';
import 'package:pgme/core/utils/purchase_display.dart';

// formatRupees, formatPlanDuration, formatPlanDate and the access/renewal
// wording live in purchase_display.dart so the iOS tree words them the same.
export 'package:pgme/core/utils/purchase_display.dart';

/// Short tier label: the tier's duration ("6 months"), followed by the
/// admin's tier name only when it says something the duration doesn't
/// (e.g. "12 months - Pro"). Tier names like "6 Months" are not repeated.
String tierDisplayTitle(PackageTier tier) {
  final duration = formatPlanDuration(tier.durationDays);
  return duration.isEmpty ? tier.name : duration;
}

/// The admin's tier name when it adds information beyond the duration, else
/// null. Used as a secondary line under [tierDisplayTitle].
String? tierDisplaySubtitle(PackageTier tier) {
  final name = tier.name.trim();
  if (name.isEmpty) return null;
  final duration = formatPlanDuration(tier.durationDays);
  if (duration.isEmpty) return null;
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  final n = norm(name);
  // "6 Months", "6 month", "6m", "180 days", "1 Year" for 365 etc.
  if (n == norm(duration) ||
      n == norm(duration).replaceAll('months', 'month') ||
      n == '${tier.durationDays}days' ||
      (tier.durationDays % 365 == 0 &&
          (n == '${tier.durationDays ~/ 365}year' ||
              n == '${tier.durationDays ~/ 365}years'))) {
    return null;
  }
  return name;
}

extension PackagePlans on PackageModel {
  /// Whether the customer chooses between plans (tiers) for this package.
  bool get hasPlanOptions => hasTiers && (tiers?.isNotEmpty ?? false);

  /// Plans in display order. Empty for single-price packages.
  List<PackageTier> get planOptions => hasPlanOptions ? tiers! : const [];

  /// Tier index of the plan the customer currently owns, if any.
  int? get ownedTierIndex => currentTier?.tierIndex ?? currentTierIndex;

  /// Position in [planOptions] of the tier with server index [tierIndex].
  /// The server's `index` is the position in its display-order sort, which
  /// is also our list order, but match on the field to be safe.
  int? planPositionForTierIndex(int? tierIndex) {
    if (tierIndex == null) return null;
    final options = planOptions;
    for (var i = 0; i < options.length; i++) {
      if (options[i].index == tierIndex) return i;
    }
    return null;
  }

  /// The plan to pre-select: the requested one when valid, else the plan the
  /// customer owns, else the first.
  int initialPlanPosition({int? requestedTierIndex}) {
    if (!hasPlanOptions) return 0;
    return planPositionForTierIndex(requestedTierIndex) ??
        planPositionForTierIndex(ownedTierIndex) ??
        0;
  }

  /// Price of the plan at [position], or the package price for single-price
  /// packages. Never invents a number.
  int priceForPlan(int position) {
    final options = planOptions;
    if (options.isNotEmpty) {
      return options[position.clamp(0, options.length - 1)].effectivePrice;
    }
    if (isOnSale && salePrice != null) return salePrice!;
    return price;
  }

  /// Duration (days) of the plan at [position], or the package duration.
  int? durationForPlan(int position) {
    final options = planOptions;
    if (options.isNotEmpty) {
      return options[position.clamp(0, options.length - 1)].durationDays;
    }
    return durationDays;
  }

  /// Lowest price a customer can pay for this package.
  int get lowestPrice {
    final options = planOptions;
    if (options.isEmpty) return priceForPlan(0);
    return startingPrice ??
        options.map((t) => t.effectivePrice).reduce((a, b) => a < b ? a : b);
  }

  /// "6 months or 12 months" for tiered packages, "6 months" for a
  /// single-price one, '' when nothing is known.
  String get durationOptionsLabel {
    final options = planOptions;
    if (options.isEmpty) return formatPlanDuration(durationDays);
    final labels = <String>[];
    for (final t in options) {
      final l = formatPlanDuration(t.durationDays);
      if (l.isNotEmpty && !labels.contains(l)) labels.add(l);
    }
    if (labels.isEmpty) return '';
    if (labels.length == 1) return labels.first;
    return '${labels.sublist(0, labels.length - 1).join(', ')} or ${labels.last}';
  }

  /// Whether this package is a bundle of other packages. True when the server
  /// listed bundled packages, or when the type is the combo type.
  bool get isBundle => (bundledPackages?.isNotEmpty ?? false) || isCombo;
}

/// Short type label for a package, e.g. "Theory", "Practical", "Combo".
/// Uses the admin's display name when present, falling back to the slug.
String packageTypeLabel(PackageModel pkg) {
  final name = pkg.type?.trim();
  if (name != null && name.isNotEmpty && name.toLowerCase() != 'unknown') {
    return name;
  }
  switch (pkg.typeSlug) {
    case PackageTypeSlug.theory:
      return 'Theory';
    case PackageTypeSlug.practical:
      return 'Practical';
    case PackageTypeSlug.combo:
      return 'Combo';
  }
  return 'Package';
}

/// What a combo includes, resolved against the package list so each entry
/// can carry its type ("Theory", "Practical"). Entries the list doesn't know
/// keep the name the details endpoint sent and no type.
class BundledItem {
  final String packageId;
  final String name;
  final String? typeLabel;

  const BundledItem({required this.packageId, required this.name, this.typeLabel});
}

List<BundledItem> resolveBundledItems(
  PackageModel combo,
  Iterable<PackageModel> knownPackages,
) {
  final bundled = combo.bundledPackages;
  if (bundled == null || bundled.isEmpty) return const [];
  final byId = {for (final p in knownPackages) p.packageId: p};
  final items = <BundledItem>[];
  for (final b in bundled) {
    final known = byId[b.packageId];
    final name = (b.name?.trim().isNotEmpty ?? false) ? b.name!.trim() : known?.name;
    if (name == null || name.isEmpty) continue;
    items.add(BundledItem(
      packageId: b.packageId,
      name: name,
      typeLabel: known == null ? null : packageTypeLabel(known),
    ));
  }
  return items;
}
