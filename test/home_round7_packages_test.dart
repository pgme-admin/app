import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pgme/core/models/home_section_item_model.dart';
import 'package:pgme/core/models/package_model.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/features/home/logic/for_you_plan.dart';
import 'package:pgme/features/home/widgets/home_section_card.dart';
import 'package:pgme/features/home/widgets/home_shortcuts.dart';
import 'package:pgme/features/home/widgets/package_offers_section.dart';
import 'package:pgme/features/home/widgets/whole_image.dart';

/// Round 7 (Aviraj, 28 Nov voice note): one "Packages" section with Theory,
/// Practical and Combo, whole banners, Enroll below; no repetition; a small
/// shortcut row; calmer "Start here".

Map<String, dynamic> packageJson(
  String id, {
  required String slug,
  bool purchased = false,
  bool endedEarlier = false,
  int price = 5499,
  List<int>? planDays = const [180, 365],
  String subject = 'tecom',
  String? thumbnail,
  String? trailer,
}) =>
    {
      'package_id': id,
      'name': 'TECOM ${slug[0].toUpperCase()}${slug.substring(1)} Package $id',
      'package_type': '${slug[0].toUpperCase()}${slug.substring(1)}',
      'package_type_slug': slug,
      'subject_id': subject,
      'description': 'Recorded lectures, notes and previous-year questions.',
      'price': price,
      'duration_days': 180,
      'is_on_sale': false,
      'display_order': 0,
      'is_purchased': purchased,
      'access_revoked': false,
      'previous_access_ended': endedEarlier,
      'has_tiers': planDays != null && planDays.isNotEmpty,
      'starting_price': planDays != null && planDays.isNotEmpty ? price : null,
      'thumbnail_url': thumbnail,
      'trailer_video_url': trailer,
      'tiers': [
        for (var i = 0; i < (planDays ?? const []).length; i++)
          {
            'index': i,
            'name': 'Plan $i',
            'duration_days': planDays![i],
            'price': price + i * 2000,
            'effective_price': price + i * 2000,
            'display_order': i,
          },
      ],
    };

PackageModel pkg(String id, String slug,
        {bool purchased = false, bool endedEarlier = false, List<int>? planDays = const [180, 365], String subject = 'tecom', String? trailer}) =>
    PackageModel.fromJson(packageJson(id,
        slug: slug, purchased: purchased, endedEarlier: endedEarlier, planDays: planDays, subject: subject, trailer: trailer));

void main() {
  group('Packages: which three', () {
    final theory = pkg('t1', 'theory');
    final practical = pkg('p1', 'practical');
    final combo = pkg('c1', 'combo');
    final all = [theory, practical, combo];

    List<String> offered(List<PackageModel> packages, {bool t = false, bool p = false}) =>
        planPackageOffers(packages: packages, hasTheory: t, hasPractical: p).map((o) => o.package.packageId).toList();

    test('owns nothing: Theory, Practical and Combo, in that order', () {
      expect(offered([combo, practical, theory]), ['t1', 'p1', 'c1']);
    });

    test('Theory owned: Practical only (no Theory, no Combo)', () {
      expect(offered([pkg('t1', 'theory', purchased: true), practical, combo], t: true), ['p1']);
    });

    test('Practical owned: Theory only', () {
      expect(offered([theory, pkg('p1', 'practical', purchased: true), combo], p: true), ['t1']);
    });

    test('both owned, or the combo owned (it grants both): nothing to offer', () {
      expect(offered(all, t: true, p: true), isEmpty);
      expect(offered([theory, practical, pkg('c1', 'combo', purchased: true)], t: true, p: true), isEmpty);
    });

    test('lapsed: the package they had leads its type; still owns neither, so Combo too', () {
      final lapsed = pkg('t-old', 'theory', endedEarlier: true);
      expect(offered([theory, lapsed, practical, combo]), ['t-old', 'p1', 'c1']);
    });

    test('a test package of another type owns neither: all three', () {
      expect(offered([pkg('x', 'test', purchased: true), ...all]), ['t1', 'p1', 'c1']);
    });

    test('several subjects (no subject chosen): the anchor subject leads every type', () {
      final list = [
        pkg('anatT', 'theory', subject: 'anatomy'),
        pkg('tecomT', 'theory', purchased: true),
        pkg('anatP', 'practical', subject: 'anatomy'),
        pkg('tecomP', 'practical'),
        pkg('anatC', 'combo', subject: 'anatomy'),
      ];
      // Owns TECOM Theory: TECOM leads, so Practical is TECOM's; no combo.
      expect(offered(list, t: true), ['tecomP']);
    });

    test('a type with nothing for sale is left out', () {
      expect(offered([theory]), ['t1']);
      expect(offered(const []), isEmpty);
    });

    test('one short line: "6 or 12 months"', () {
      expect(packagePlanLine(pkg('a', 'theory')), '6 or 12 months');
      expect(packagePlanLine(pkg('a', 'theory', planDays: [90, 180, 365])), '3, 6 or 12 months');
      expect(packagePlanLine(pkg('a', 'theory', planDays: null)), '6 months');
      expect(packagePlanLine(PackageModel.fromJson({...packageJson('a', slug: 'theory', planDays: null), 'duration_days': null})),
          isNull);
    });
  });

  group('shortcuts and Start here', () {
    test('E-Books always; Workshops only when on; All Packages only without the Packages section', () {
      List<String> labels({required bool w, required bool all}) =>
          homeShortcuts(ebooksLabel: 'E-Books', showWorkshops: w, showAllPackages: all).map((s) => s.label).toList();
      expect(labels(w: false, all: false), ['E-Books']);
      expect(labels(w: true, all: false), ['E-Books', 'Workshops']);
      expect(labels(w: true, all: true), ['E-Books', 'Workshops', 'All Packages']);
    });

    test('a title-only item is a slim row with an icon; anything richer keeps its card', () {
      HomeSectionItemModel item(Map<String, dynamic> extra) =>
          HomeSectionItemModel.fromJson({'_id': 'i', 'cardType': 'info_card', 'displayOrder': 1, ...extra});
      expect(isSparseHomeItem(item({'title': 'Watch a free lecture', 'linkType': 'none'})), isTrue);
      expect(isSparseHomeItem(item({'title': 'Watch', 'description': 'Ten minutes'})), isFalse);
      expect(isSparseHomeItem(item({'title': 'Watch', 'imageUrl': 'https://x/y.png'})), isFalse);
      expect(isSparseHomeItem(item({'title': 'Watch', 'buttonText': 'Go'})), isFalse);
      expect(homeItemIcon('Watch a free lecture'), Icons.play_circle_outline_rounded);
      expect(homeItemIcon('Join the community'), Icons.groups_outlined);
      expect(homeItemIcon('Something else'), Icons.auto_awesome_outlined);
    });
  });

  group('widgets', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      WholeImageRatios.clear();
    });

    Future<List<String>> pump(WidgetTester tester, Widget child, {double width = 320, double textScale = 1.0}) async {
      final opened = <String>[];
      tester.view.physicalSize = Size(width, 2400);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final router = GoRouter(routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: SingleChildScrollView(child: child),
            ),
          ),
        ),
        GoRoute(
            path: '/:rest(.*)',
            builder: (_, s) {
              opened.add(s.uri.toString());
              return Text('route ${s.uri}');
            }),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => ThemeProvider(),
        child: MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
      ));
      await tester.pump();
      return opened;
    }

    final offers = planPackageOffers(
      packages: [pkg('t1', 'theory', trailer: 'https://x/t.mp4'), pkg('p1', 'practical'), pkg('c1', 'combo')],
      hasTheory: false,
      hasPractical: false,
    );

    for (final scale in [1.3, 2.0]) {
      testWidgets('three package cards fit 320 pt at $scale; Android: price and Enroll; iOS: Learn more, no price',
          (tester) async {
        for (final ios in [false, true]) {
          await pump(
            tester,
            PackageOffersSection(offers: offers, isDark: ios, textColor: Colors.black, isIOS: ios),
            textScale: scale,
          );
          expect(tester.takeException(), isNull, reason: 'iOS $ios');
          expect(find.text('Packages'), findsOneWidget);
          expect(find.text('See all packages'), findsOneWidget);
          expect(find.text(ios ? 'Learn more' : 'Enroll'), findsNWidgets(3));
          expect(find.text(ios ? 'Enroll' : 'Learn more'), findsNothing);
          expect(find.text('6 or 12 months'), findsNWidgets(3));
          if (ios) {
            expect(find.textContaining('₹'), findsNothing);
          } else {
            expect(find.text('From ₹5,499'), findsNWidgets(3));
          }
          expect(find.text('Watch trailer'), findsOneWidget, reason: 'the Theory trailer');
          // Stacked: Theory above Practical above Combo.
          final ys = ['THEORY PACKAGE', 'PRACTICAL PACKAGE', 'COMBO PACKAGE']
              .map((t) => tester.getTopLeft(find.text(t)).dy)
              .toList();
          expect(ys[0] < ys[1] && ys[1] < ys[2], isTrue, reason: 'vertical, no sideways scroll');
        }
      });
    }

    testWidgets('Enroll and the card open the package page, once per double tap', (tester) async {
      final opened = <String>[];
      await pump(
        tester,
        PackageOffersSection(
          offers: offers,
          isDark: false,
          textColor: Colors.black,
          isIOS: false,
          onOpenPackage: (p) => opened.add(p.packageId),
        ),
      );
      await tester.tap(find.text('Enroll').first);
      await tester.tap(find.text('Enroll').first, warnIfMissed: false);
      await tester.pump();
      expect(opened, ['t1']);
    });

    testWidgets('the package banner is shown whole: its own aspect ratio, never cropped', (tester) async {
      // course.png is 1536 x 1024 (3:2).
      await pump(
        tester,
        PackageOffersSection(
          offers: offers.take(1).toList(),
          isDark: false,
          textColor: Colors.black,
          isIOS: false,
          imageFor: (_) => const AssetImage('assets/illustrations/course.png'),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump();
      final ratio = tester.widget<AspectRatio>(find.byType(AspectRatio).first).aspectRatio;
      expect(ratio, closeTo(1.5, 0.001));
      final image = tester.widget<Image>(find.descendant(of: find.byType(WholeImage), matching: find.byType(Image)));
      expect(image.fit, BoxFit.contain, reason: 'contain never crops');
    });

    testWidgets('an extreme shape is letterboxed, not cropped and not screen-filling', (tester) async {
      // bg.png is 752 x 1324 (taller than 4:5): kept at 4:5, drawn whole.
      await pump(
        tester,
        const WholeImage(
          url: 'test:bg',
          provider: AssetImage('assets/illustrations/bg.png'),
          background: Colors.white,
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump();
      expect(tester.widget<AspectRatio>(find.byType(AspectRatio)).aspectRatio, 0.8);
      expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.contain);
    });

    testWidgets('the shortcut row fits 320 pt at text scale 2.0', (tester) async {
      await pump(
        tester,
        HomeShortcutsRow(
          shortcuts: homeShortcuts(ebooksLabel: 'Buy E-Books', showWorkshops: true, showAllPackages: true),
          isDark: false,
        ),
        textScale: 2.0,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Buy E-Books'), findsOneWidget);
      expect(find.text('Workshops'), findsOneWidget);
      expect(find.text('All Packages'), findsOneWidget);
    });
  });
}
