import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/models/package_model.dart';
import 'package:pgme/core/utils/package_pricing.dart';
import 'package:pgme/features/purchase/widgets/plan_picker.dart';

PackageTier tier(int index, String name, int days, int price, {int? original}) => PackageTier(
      index: index,
      name: name,
      durationDays: days,
      price: price,
      originalPrice: original,
      effectivePrice: price,
      displayOrder: index,
    );

PackageModel pkg({
  String id = 'p1',
  String name = 'Pathology Theory',
  String? type = 'Theory',
  String? slug = 'theory',
  int price = 999,
  int? durationDays,
  bool isOnSale = false,
  int? salePrice,
  List<PackageTier>? tiers,
  int? startingPrice,
  int? currentTierIndex,
  List<BundledPackage>? bundled,
}) =>
    PackageModel(
      packageId: id,
      name: name,
      type: type,
      packageTypeSlug: slug,
      price: price,
      durationDays: durationDays,
      isOnSale: isOnSale,
      salePrice: salePrice,
      displayOrder: 0,
      isPurchased: currentTierIndex != null,
      accessRevoked: false,
      hasTiers: tiers != null && tiers.isNotEmpty,
      tiers: tiers,
      startingPrice: startingPrice,
      currentTierIndex: currentTierIndex,
      bundledPackages: bundled,
    );

void main() {
  group('formatPlanDuration', () {
    test('sells 6 and 12 month plans in the same unit', () {
      expect(formatPlanDuration(180), '6 months');
      expect(formatPlanDuration(365), '12 months');
      expect(formatPlanDuration(730), '24 months');
    });

    test('whole 30-day months read as months', () {
      expect(formatPlanDuration(30), '1 month');
      expect(formatPlanDuration(90), '3 months');
    });

    test('anything else is shown in days', () {
      expect(formatPlanDuration(45), '45 days');
      expect(formatPlanDuration(200), '200 days');
      expect(formatPlanDuration(1), '1 day');
    });

    test('unknown or non-positive is empty, never a made-up default', () {
      expect(formatPlanDuration(null), '');
      expect(formatPlanDuration(0), '');
    });
  });

  group('tier labels', () {
    test('duration leads; a name that only repeats it is dropped', () {
      final t = tier(0, '6 Months', 180, 5000);
      expect(tierDisplayTitle(t), '6 months');
      expect(tierDisplaySubtitle(t), isNull);
      expect(tierDisplaySubtitle(tier(1, '1 Year', 365, 8000)), isNull);
      expect(tierDisplaySubtitle(tier(1, '12 Months', 365, 8000)), isNull);
    });

    test('a name that adds information is kept as the subtitle', () {
      expect(tierDisplaySubtitle(tier(1, 'Pro', 365, 8000)), 'Pro');
    });
  });

  group('PackagePlans', () {
    final tiered = pkg(
      price: 1, // package-level price must be ignored for tiered packages
      durationDays: 90,
      tiers: [tier(0, '6 Months', 180, 5000, original: 6000), tier(1, '12 Months', 365, 8000)],
      startingPrice: 5000,
    );

    test('prices and durations come from the tiers', () {
      expect(tiered.hasPlanOptions, isTrue);
      expect(tiered.priceForPlan(0), 5000);
      expect(tiered.priceForPlan(1), 8000);
      expect(tiered.durationForPlan(1), 365);
      expect(tiered.lowestPrice, 5000);
      expect(tiered.durationOptionsLabel, '6 months or 12 months');
    });

    test('single-price packages use the sale price when on sale', () {
      final p = pkg(price: 4000, isOnSale: true, salePrice: 3000, durationDays: 180);
      expect(p.hasPlanOptions, isFalse);
      expect(p.priceForPlan(0), 3000);
      expect(p.durationOptionsLabel, '6 months');
    });

    test('pre-selects the requested tier, then the owned tier, then the first', () {
      final owned = pkg(
        tiers: [tier(0, '6 Months', 180, 5000), tier(1, '12 Months', 365, 8000)],
        currentTierIndex: 1,
      );
      expect(owned.initialPlanPosition(), 1);
      expect(owned.initialPlanPosition(requestedTierIndex: 0), 0);
      expect(owned.initialPlanPosition(requestedTierIndex: 7), 1);
      expect(tiered.initialPlanPosition(), 0);
    });
  });

  group('bundled_packages', () {
    test('parses the details payload and skips malformed entries', () {
      final model = PackageModel.fromJson({
        'package_id': 'combo1',
        'name': 'Pathology Combo',
        'price': 12000,
        'bundled_packages': [
          {'package_id': 't1', 'name': 'Pathology Theory', 'thumbnail_url': null},
          {'package_id': 'p1', 'name': 'Pathology Practical'},
          {'name': 'no id'},
          'junk',
        ],
      });
      expect(model.bundledPackages!.map((b) => b.packageId), ['t1', 'p1']);
      expect(model.isBundle, isTrue);
    });

    test('a list payload without the field still parses', () {
      final model = PackageModel.fromJson({'package_id': 'x', 'name': 'X', 'price': 1});
      expect(model.bundledPackages, isNull);
    });

    test('contents carry the type from the package list', () {
      final combo = pkg(
        id: 'combo1',
        type: 'Combos',
        slug: 'combo',
        bundled: [
          BundledPackage(packageId: 't1', name: 'Pathology Theory'),
          BundledPackage(packageId: 'p1', name: 'Pathology Practical'),
          BundledPackage(packageId: 'gone', name: 'Old Package'),
        ],
      );
      final known = [
        pkg(id: 't1', type: 'Theory', slug: 'theory'),
        pkg(id: 'p1', type: 'Practical', slug: 'practical'),
      ];
      final items = resolveBundledItems(combo, known);
      expect(items.map((i) => i.name), ['Pathology Theory', 'Pathology Practical', 'Old Package']);
      expect(items.map((i) => i.typeLabel), ['Theory', 'Practical', null]);
    });
  });

  group('PlanPicker', () {
    testWidgets('shows durations and marks the selected and owned plans', (tester) async {
      final p = pkg(
        tiers: [tier(0, '6 Months', 180, 5000), tier(1, '12 Months', 365, 8000)],
        currentTierIndex: 1,
      );
      int? tapped;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: PlanPicker(
              package: p,
              selectedPosition: 0,
              isDark: false,
              isTablet: false,
              showPrices: true,
              onSelected: (i) => tapped = i,
            ),
          ),
        ),
      ));

      expect(find.text('6 months'), findsOneWidget);
      expect(find.text('12 months'), findsOneWidget);
      expect(find.text('₹5,000'), findsOneWidget);
      expect(find.text('Your plan'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);

      await tester.tap(find.text('12 months'));
      expect(tapped, 1);
    });
  });
}
