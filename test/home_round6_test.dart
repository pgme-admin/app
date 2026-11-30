import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pgme/core/models/faculty_model.dart';
import 'package:pgme/core/models/package_model.dart';
import 'package:pgme/core/models/video_model.dart';
import 'package:pgme/core/models/workshop_model.dart';
import 'package:pgme/core/providers/theme_provider.dart';
import 'package:pgme/core/theme/app_theme.dart';
import 'package:pgme/features/home/logic/for_you_plan.dart';
import 'package:pgme/features/home/logic/live_now.dart';
import 'package:pgme/features/home/widgets/faculty_list.dart' show facultyCardSubjectLine;
import 'package:pgme/features/home/widgets/for_you_section.dart';
import 'package:pgme/features/home/widgets/live_now_card.dart';

/// Round 6 and 7 home rules: the Live now card, For You (owned only), the
/// Continue card, the Workshops rule and the iOS/Android store wording. The
/// round 7 Packages section has its own file (home_round7_packages_test).

// Wednesday 3 Dec 2026, 7:00 PM IST = 13:30 UTC; the class is 7 to 9 PM with
// 60 minutes of overtime (R6.2a).
final classStart = DateTime.utc(2026, 12, 3, 13, 30);
final classEnd = DateTime.utc(2026, 12, 3, 15, 30);
final joinCloses = DateTime.utc(2026, 12, 3, 16, 30);

Map<String, dynamic> sessionJson(
  String id, {
  DateTime? start,
  DateTime? end,
  String status = 'scheduled',
  bool? canJoinNow,
  DateTime? closes,
  int duration = 120,
  Map<String, dynamic> extra = const {},
}) =>
    {
      'session_id': id,
      'title': 'TECOM Special Live Session $id',
      'scheduled_start_time': (start ?? classStart).toIso8601String(),
      'scheduled_end_time': (end ?? classEnd).toIso8601String(),
      'duration_minutes': duration,
      'platform': 'zoom',
      'status': status,
      'faculty_name': 'Dr Venkataraghavan Subramaniam Iyer',
      'faculty_specialization': 'Community Medicine',
      'is_free': true,
      'price': 0,
      if (canJoinNow != null) 'can_join_now': canJoinNow,
      if (closes != null) 'join_closes_at': closes.toIso8601String(),
      ...extra,
    };

HomeLiveSession live(Map<String, dynamic> json, {DateTime? fetchedAt}) =>
    HomeLiveSession.tryParse(json, fetchedAt: fetchedAt)!;

Map<String, dynamic> packageJson(
  String id, {
  required String slug,
  bool purchased = false,
  bool endedEarlier = false,
  int price = 5499,
  bool tiers = true,
  String? thumbnail,
}) =>
    {
      'package_id': id,
      'name': '${slug[0].toUpperCase()}${slug.substring(1)} package $id',
      'package_type': '${slug[0].toUpperCase()}${slug.substring(1)}',
      'package_type_slug': slug,
      'description': 'Recorded lectures, notes and previous-year questions.',
      'price': price,
      'is_on_sale': false,
      'display_order': 0,
      'is_purchased': purchased,
      'access_revoked': false,
      'previous_access_ended': endedEarlier,
      'has_tiers': tiers,
      'starting_price': tiers ? price : null,
      'thumbnail_url': thumbnail,
      'tiers': tiers
          ? [
              {
                'index': 0,
                'name': '6 months',
                'duration_days': 180,
                'price': price,
                'effective_price': price,
                'display_order': 0,
              },
              {
                'index': 1,
                'name': '12 months',
                'duration_days': 365,
                'price': price + 2000,
                'effective_price': price + 2000,
                'display_order': 1,
              },
            ]
          : null,
    };

PackageModel pkg(String id, {required String slug, bool purchased = false, bool endedEarlier = false, bool tiers = true, int price = 5499}) =>
    PackageModel.fromJson(packageJson(id,
        slug: slug, purchased: purchased, endedEarlier: endedEarlier, tiers: tiers, price: price));

VideoModel video([String id = 'v1']) => VideoModel.fromJson({
      'video_id': id,
      'title': 'Epidemiology: measures of disease frequency and association in cohort studies',
      'duration_seconds': 3600,
      'position_seconds': 1200,
      'watch_percentage': 33,
      'completed': false,
    });

WorkshopModel workshop(String status, {required DateTime end}) => WorkshopModel.fromJson({
      'workshop_id': 'w-$status',
      'title': 'Workshop',
      'start_date': end.subtract(const Duration(days: 2)).toIso8601String(),
      'end_date': end.toIso8601String(),
      'day_count': 3,
      'price': 0,
      'status': status,
    });

void main() {
  group('Live now: when the card shows', () {
    test('nothing scheduled: no card', () {
      expect(resolveLiveNow(const [], classStart).isVisible, isFalse);
    });

    test('starts in 12 min: hidden (joining opens 10 minutes before)', () {
      final s = resolveLiveNow([live(sessionJson('a'))], classStart.subtract(const Duration(minutes: 12)));
      expect(s.isVisible, isFalse);
      // ...but the screen knows when to look again.
      expect(s.nextBoundary, classStart.subtract(kLiveJoinLead));
    });

    test('starts in 9 min: "Starts in", no beam', () {
      final now = classStart.subtract(const Duration(minutes: 9));
      final s = resolveLiveNow([live(sessionJson('a'))], now);
      expect(s.primary!.phase, LiveNowPhase.startingSoon);
      expect(s.primary!.showsBeam, isFalse);
      expect(liveNowStatusLine(s.primary!, now), 'Starts in 9 min, at 7:00 PM IST');
    });

    test('live: beam, "Live now, started 7:00 PM IST"', () {
      final now = classStart.add(const Duration(minutes: 2));
      final s = resolveLiveNow([live(sessionJson('a', status: 'live'))], now);
      expect(s.primary!.phase, LiveNowPhase.live);
      expect(s.primary!.showsBeam, isTrue);
      expect(liveNowStatusLine(s.primary!, now), 'Live now, started 7:00 PM IST');
    });

    test('class time but our copy still says scheduled: card stays, no beam until the server says live', () {
      final now = classStart.add(const Duration(minutes: 1));
      final s = resolveLiveNow([live(sessionJson('a'))], now);
      expect(s.primary!.phase, LiveNowPhase.startedAwaitingSignal);
      expect(s.primary!.showsBeam, isFalse);
    });

    test('just ended (older server, no overtime fields): hidden', () {
      final s = resolveLiveNow([live(sessionJson('a', status: 'live'))], classEnd.add(const Duration(minutes: 1)));
      expect(s.isVisible, isFalse);
    });

    test('overtime buffer with can_join_now: "Class may be running over time", no beam', () {
      final now = classEnd.add(const Duration(minutes: 20));
      final s = resolveLiveNow([live(sessionJson('a', canJoinNow: true, closes: joinCloses))], now);
      expect(s.primary!.phase, LiveNowPhase.overtimeBuffer);
      expect(s.primary!.showsBeam, isFalse);
      expect(liveNowStatusLine(s.primary!, now), 'Class may be running over time');
    });

    test('server says live after the normal end: beam, "Running over time, ends 10:00 PM IST"', () {
      final now = classEnd.add(const Duration(minutes: 20));
      final s = resolveLiveNow(
          [live(sessionJson('a', status: 'live', canJoinNow: true, closes: joinCloses), fetchedAt: now)], now);
      expect(s.primary!.showsBeam, isTrue);
      expect(liveNowStatusLine(s.primary!, now), 'Running over time, ends 10:00 PM IST');
    });

    test('a live fetched during the class does not carry the beam into the buffer', () {
      final fetched = classStart.add(const Duration(minutes: 30));
      final now = classEnd.add(const Duration(minutes: 20));
      final s = resolveLiveNow(
          [live(sessionJson('a', status: 'live', canJoinNow: true, closes: joinCloses), fetchedAt: fetched)], now);
      expect(s.primary!.phase, LiveNowPhase.overtimeBuffer);
      expect(s.primary!.showsBeam, isFalse);
      expect(s.needsServerCheck, isTrue, reason: 'the screen asks the server again');
    });

    test('joining closed, or an older server with no overtime: hidden', () {
      expect(
          resolveLiveNow([live(sessionJson('a', status: 'live', canJoinNow: true, closes: joinCloses), fetchedAt: classEnd)],
                  joinCloses.add(const Duration(minutes: 2)))
              .isVisible,
          isFalse);
      // No join_closes_at: joining ends with the class.
      expect(resolveLiveNow([live(sessionJson('a'))], classEnd.add(const Duration(minutes: 20))).isVisible, isFalse);
      // join_closes_at known, can_join_now missing: joining is still open
      // until then by the contract, so the buffer card stays (no beam).
      final buffer = resolveLiveNow([live(sessionJson('a', closes: joinCloses))], classEnd.add(const Duration(minutes: 20)));
      expect(buffer.primary!.phase, LiveNowPhase.overtimeBuffer);
    });

    test('two live: earliest start first, the other listed below', () {
      final now = classStart.add(const Duration(minutes: 40));
      final later = live(sessionJson('b', status: 'live', start: classStart.add(const Duration(minutes: 30))));
      final earlier = live(sessionJson('a', status: 'live'));
      final s = resolveLiveNow([later, earlier], now);
      expect(s.items.map((i) => i.entry.id), ['a', 'b']);
      expect(s.others.single.entry.id, 'b');
    });

    test('order: live, then starting soon, then overtime buffer', () {
      final now = classEnd.add(const Duration(minutes: 5));
      final buffer = live(sessionJson('buffer', canJoinNow: true, closes: joinCloses));
      final soon = live(sessionJson('soon',
          start: now.add(const Duration(minutes: 5)), end: now.add(const Duration(hours: 2))));
      final running = live(sessionJson('running',
          status: 'live', start: now.subtract(const Duration(minutes: 30)), end: now.add(const Duration(minutes: 90))));
      final s = resolveLiveNow([buffer, soon, running], now);
      expect(s.items.map((i) => i.entry.id), ['running', 'soon', 'buffer']);
    });

    test('the 83,700-minute production session never shows, even when it says live', () {
      final s = live(sessionJson('tecom',
          status: 'live', start: DateTime.utc(2026, 11, 18, 13, 30), end: DateTime.utc(2027, 1, 13, 16, 30),
          duration: 83700));
      expect(resolveLiveNow([s], classStart).isVisible, isFalse);
    });

    test('cancelled, or completed during class time: hidden', () {
      final now = classStart.add(const Duration(minutes: 5));
      expect(resolveLiveNow([live(sessionJson('a', status: 'cancelled'))], now).isVisible, isFalse);
      expect(resolveLiveNow([live(sessionJson('a', status: 'completed'))], now).isVisible, isFalse);
    });

    test('times are IST whatever the phone zone, with AM/PM', () {
      expect(formatIstClock(DateTime.utc(2026, 12, 3, 13, 32)), '7:02 PM');
      expect(formatIstClock(DateTime.utc(2026, 12, 3, 18, 30)), '12:00 AM');
      expect(formatIstClock(DateTime.utc(2026, 12, 3, 6, 30)), '12:00 PM');
      expect(formatIstClock(DateTime.parse('2026-12-03T19:00:00+05:30')), '7:00 PM');
      expect(formatMinutesUntil(const Duration(minutes: 5, seconds: 10)), '6 min');
      expect(formatMinutesUntil(const Duration(seconds: 20)), '1 min');
    });

    test('weekly fields are read when present and null-safe when absent', () {
      final weekly = live(sessionJson('a', extra: {
        'repeat': {'weekly': true, 'days': [3]},
        'schedule_label': 'Every Wednesday, 7:00 PM to 9:00 PM',
        'overtime_label': 'May run until 10:00 PM',
        'class_number': 3,
        'classes_total': 8,
        'can_join_now': 'yes', // not a bool: ignored
      }));
      expect(weekly.isRepeating, isTrue);
      expect(weekly.scheduleLabel, 'Every Wednesday, 7:00 PM to 9:00 PM');
      expect(weekly.classLine, 'Class 3 of 8');
      expect(weekly.canJoinNow, isNull);
      final old = live(sessionJson('b'));
      expect([old.isRepeating, old.scheduleLabel, old.classLine, old.canJoinNow, old.joinClosesAt],
          [false, null, null, null, null]);
      expect(HomeLiveSession.tryParse({'session_id': 'x', 'title': 't'}), isNull);
    });

    test('the button says what will happen; iOS never says buy', () {
      LiveNowItem item(Map<String, dynamic> extra) => resolveLiveNow(
              [live(sessionJson('a', status: 'live', extra: extra))], classStart.add(const Duration(minutes: 1)))
          .primary!;
      // Round 7 (Aviraj, 28 Nov): "Click here to join" / "Click here to
      // register"; iOS keeps the session page's words for anything paid.
      final free = item(const {});
      expect(liveNowCtaLabel(free.entry.session, isIOS: false), 'Click here to join');
      final paid = item(const {'is_free': false, 'price': 499});
      expect(liveNowCtaLabel(paid.entry.session, isIOS: false), 'Click here to register');
      expect(liveNowCtaLabel(paid.entry.session, isIOS: true), 'Get access');
      final subsOnly = item(const {'access_mode': 'subscribers_only', 'included_for_you': false});
      expect(liveNowCtaLabel(subsOnly.entry.session, isIOS: false), 'Click here to register');
      // iOS: a live session never reads like a package (28 Nov 2026)
      expect(liveNowCtaLabel(subsOnly.entry.session, isIOS: true), 'View Details');
      final included = item(const {'access_mode': 'subscribers_only', 'included_for_you': true, 'is_free': false, 'price': 499});
      expect(liveNowCtaLabel(included.entry.session, isIOS: true), 'Click here to join');
      expect(liveNowRoute(free.entry), '/session/a?join=1');
    });
  });

  group('For You: per package type', () {
    final theory = pkg('t1', slug: 'theory');
    final theory2 = pkg('t2', slug: 'theory', price: 3999);
    final practical = pkg('p1', slug: 'practical');

    ForYouPlan plan(List<PackageModel> packages, {bool t = false, bool p = false, bool c = false}) =>
        planForYou(packages: packages, hasTheory: t, hasPractical: p, continuePlayable: c);

    test('owns nothing: both package banners', () {
      final fp = plan([theory, practical]);
      expect(fp.owned, isEmpty);
      expect(fp.banners.map((s) => s.package!.packageId), ['t1', 'p1']);
    });

    test('Theory only: Theory tile, Practical banner', () {
      final fp = plan([pkg('t1', slug: 'theory', purchased: true), practical], t: true);
      expect(fp.theory.isOwned, isTrue);
      expect(fp.practical.isBanner, isTrue);
    });

    test('Practical only: Practical tile, Theory banner', () {
      final fp = plan([theory, pkg('p1', slug: 'practical', purchased: true)], p: true);
      expect(fp.practical.isOwned, isTrue);
      expect(fp.theory.isBanner, isTrue);
    });

    test('both: two tiles, no banners', () {
      final fp = plan([theory, practical], t: true, p: true);
      expect(fp.owned.length, 2);
      expect(fp.banners, isEmpty);
    });

    test('expired only: sold again like a package never bought', () {
      final expired = pkg('t1', slug: 'theory', endedEarlier: true);
      final fp = plan([expired, practical]);
      expect(fp.theory.isBanner, isTrue);
      expect(fp.theory.package!.packageId, 't1');
      expect(fp.practical.isBanner, isTrue);
    });

    test('a test package only (owns neither type): both banners', () {
      final testPkg = pkg('x1', slug: 'test', purchased: true);
      final fp = plan([testPkg, theory, practical]);
      expect(fp.banners.length, 2);
      expect(fp.owned, isEmpty);
    });

    test('the first package of a type leads, the rest are counted', () {
      final fp = plan([theory, theory2, practical]);
      expect(fp.theory.package!.packageId, 't1');
      expect(fp.theory.alsoAvailable, 1);
    });

    test('no subject chosen (packages of every subject): both banners sell one subject', () {
      PackageModel inSubject(String id, String slug, String subject, {bool purchased = false}) =>
          PackageModel.fromJson({...packageJson(id, slug: slug, purchased: purchased), 'subject_id': subject});
      // Server order as seen on the simulator: TECOM theory first, but Anatomy practical first.
      final list = [
        inSubject('tecomT', 'theory', 'tecom'),
        inSubject('anatT', 'theory', 'anatomy'),
        inSubject('anatP', 'practical', 'anatomy'),
        inSubject('tecomP', 'practical', 'tecom'),
      ];
      final fp = plan(list);
      expect(fp.theory.package!.packageId, 'tecomT');
      expect(fp.practical.package!.packageId, 'tecomP');
      expect(fp.practical.alsoAvailable, 1);

      // Owning Anatomy theory: the practical banner sells Anatomy practical.
      final owned = [
        inSubject('tecomT', 'theory', 'tecom'),
        inSubject('anatT', 'theory', 'anatomy', purchased: true),
        inSubject('tecomP', 'practical', 'tecom'),
        inSubject('anatP', 'practical', 'anatomy'),
      ];
      expect(plan(owned, t: true).practical.package!.packageId, 'anatP');

      // Theory that ended (expired): that subject anchors, and the package they
      // had leads its type, so the banner offers it again.
      PackageModel ended(String id, String slug, String subject) => PackageModel.fromJson(
          {...packageJson(id, slug: slug, endedEarlier: true), 'subject_id': subject});
      final lapsed = [
        inSubject('anatT', 'theory', 'anatomy'),
        inSubject('anatP', 'practical', 'anatomy'),
        ended('tecomT', 'theory', 'tecom'),
        inSubject('tecomP', 'practical', 'tecom'),
      ];
      final lp = plan(lapsed);
      expect(lp.theory.package!.packageId, 'tecomT');
      expect(lp.practical.package!.packageId, 'tecomP');

      // One subject (the normal case): server order unchanged.
      final one = [inSubject('a', 'theory', 's'), inSubject('b', 'theory', 's'), inSubject('c', 'practical', 's')];
      expect(plan(one).theory.package!.packageId, 'a');
    });

    test('nothing of a type to sell: that slot is left out; nothing at all: section empty', () {
      final fp = plan([theory]);
      expect(fp.practical.isHidden, isTrue);
      expect(plan(const []).isEmpty, isTrue);
      expect(plan(const [], c: true).isEmpty, isFalse);
    });
  });

  group('Continue card: only for a playable video', () {
    final now = DateTime.utc(2026, 12, 1);
    test('every case', () {
      expect(continueIsPlayable(null, const ContinueAccess(hasAccess: true), now), isFalse);
      expect(continueIsPlayable(video(), null, now), isFalse);
      // Older server: no access field. Not offered.
      expect(continueIsPlayable(video(), ContinueAccess.fromJson(const {}), now), isFalse);
      expect(continueIsPlayable(video(), ContinueAccess.fromJson(const {'has_access': false}), now), isFalse);
      expect(
          continueIsPlayable(video(),
              ContinueAccess.fromJson(const {'has_access': true, 'access_expires_at': '2027-01-01T00:00:00Z'}), now),
          isTrue);
      expect(continueIsPlayable(video(), ContinueAccess.fromJson(const {'has_access': true, 'is_free': true}), now),
          isTrue);
      // Offline copy whose package expired since it was saved.
      expect(
          continueIsPlayable(video(),
              ContinueAccess.fromJson(const {'has_access': true, 'access_expires_at': '2026-11-30T00:00:00Z'}), now),
          isFalse);
      // Just played in this session (the player saves only after it loaded).
      expect(continueIsPlayable(video(), ContinueAccess.unknown.markPlayed(), now), isTrue);
    });

    test('the access answer survives the offline ledger round trip', () {
      final a = ContinueAccess.fromJson(
          const {'has_access': true, 'package_id': 'p1', 'access_expires_at': '2027-01-01T00:00:00.000Z'});
      final b = ContinueAccess.fromJson(a.toJson());
      expect([b.hasAccess, b.packageId, b.accessExpiresAt], [true, 'p1', DateTime.utc(2027)]);
    });
  });

  group('Workshops tile and store wording', () {
    final now = DateTime.utc(2026, 12, 1);
    test('shown only for an upcoming or live workshop', () {
      expect(anyActiveWorkshop(const [], now), isFalse);
      expect(anyActiveWorkshop([workshop('cancelled', end: DateTime.utc(2026, 12, 9))], now), isFalse);
      expect(anyActiveWorkshop([workshop('completed', end: DateTime.utc(2026, 12, 9))], now), isFalse);
      expect(anyActiveWorkshop([workshop('scheduled', end: DateTime.utc(2026, 11, 30))], now), isFalse);
      expect(anyActiveWorkshop([workshop('scheduled', end: DateTime.utc(2026, 12, 9))], now), isTrue);
      expect(anyActiveWorkshop([workshop('live', end: DateTime.utc(2026, 12, 2))], now), isTrue);
    });

    test('iOS: no prices, "Learn more", "E-Books"; Android: price, "Enroll", "Buy E-Books"', () {
      const ios = HomeStoreWording(isIOS: true);
      const android = HomeStoreWording(isIOS: false);
      final tiered = pkg('t1', slug: 'theory', price: 7670);
      final single = pkg('t2', slug: 'theory', price: 2499, tiers: false);
      expect([ios.enrollCta, ios.priceLine(tiered), ios.ebooksTitle], ['Learn more', null, 'E-Books']);
      expect([android.enrollCta, android.priceLine(tiered), android.priceLine(single), android.ebooksTitle],
          ['Enroll', 'From ₹7,670', '₹2,499', 'Buy E-Books']);
      expect(ios.ebooksSubtitle, 'Browse study materials');
    });

    test('only http(s) pictures are drawn (the CMS also stores data: SVGs)', () {
      expect(isDrawableImageUrl('https://cdn.example/x.jpg'), isTrue);
      expect(isDrawableImageUrl('data:image/svg+xml;utf8,%3Csvg'), isFalse);
      expect(isDrawableImageUrl(null), isFalse);
    });

    test('faculty card: every subject, tidy; older servers: the specialization', () {
      FacultyModel f(List<String> subjects) => FacultyModel.fromJson({
            'faculty_id': 'f',
            'name': 'Dr A',
            'specialization': 'Medicine',
            'is_active': true,
            'subjects': subjects,
          });
      expect(facultyCardSubjectLine(f(const [])), 'Medicine');
      expect(facultyCardSubjectLine(f(const ['Anatomy'])), 'Anatomy');
      expect(facultyCardSubjectLine(f(const ['Anatomy', 'Physiology'])), 'Anatomy · Physiology');
      expect(facultyCardSubjectLine(f(const ['Anatomy', 'Physiology', 'Biochemistry'])), 'Anatomy +2 more');
    });
  });

  group('widgets at 320 pt with large text', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<void> pump(WidgetTester tester, Widget child,
        {double width = 320, double textScale = 1.3, bool reduceMotion = true, List<String>? opened}) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final router = GoRouter(routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
              child: SingleChildScrollView(child: child),
            ),
          ),
        ),
        GoRoute(path: '/:rest(.*)', builder: (_, s) {
          opened?.add(s.uri.toString());
          return Text('route ${s.uri}');
        }),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => ThemeProvider(),
        child: MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
      ));
      await tester.pump();
    }

    for (final scale in [1.3, 2.0]) {
      testWidgets('For You shows Continue and both View Classes tiles (unowned locked), and fits at text scale $scale', (tester) async {
        final theory = pkg('t1', slug: 'theory');
        final practical = pkg('p1', slug: 'practical');
        final cases = <String, ForYouPlan>{
          'theory only + continue': planForYou(
              packages: [pkg('t1', slug: 'theory', purchased: true), practical],
              hasTheory: true, hasPractical: false, continuePlayable: true),
          'both + continue': planForYou(packages: [theory, practical], hasTheory: true, hasPractical: true, continuePlayable: true),
          'both, no history': planForYou(packages: [theory, practical], hasTheory: true, hasPractical: true, continuePlayable: false),
          'free video only': planForYou(packages: const [], hasTheory: false, hasPractical: false, continuePlayable: true),
        };
        for (final entry in cases.entries) {
          await pump(tester, ForYouSection(plan: entry.value, lastWatched: video()), textScale: scale);
          expect(tester.takeException(), isNull, reason: entry.key);
          // Round 7: nothing for sale inside For You (the Packages section sells).
          expect(find.text('Enroll'), findsNothing, reason: entry.key);
          expect(find.text('Learn more'), findsNothing, reason: entry.key);
          // 28 Nov review: both tiles whenever For You shows, as before round 7;
          // a type not owned keeps its tile with the lock (semantics "locked").
          expect(find.text('View Classes'), findsNWidgets(2), reason: entry.key);
          final locked = [entry.value.theory, entry.value.practical].where((s) => !s.isOwned).length;
          expect(find.bySemanticsLabel(RegExp(r'View Classes, locked$')), findsNWidgets(locked), reason: entry.key);
          expect(find.textContaining('Continue where'), entry.value.showContinue ? findsOneWidget : findsNothing);
        }
        // Owns nothing and nothing to continue: no For You at all.
        expect(planForYou(packages: [theory, practical], hasTheory: false, hasPractical: false, continuePlayable: false)
            .hasOwnedContent, isFalse);
      });

      testWidgets('Live now card states fit at text scale $scale', (tester) async {
        final states = <String, (LiveNowState, DateTime)>{
          'starting soon': (
            resolveLiveNow([live(sessionJson('a'))], classStart.subtract(const Duration(minutes: 9))),
            classStart.subtract(const Duration(minutes: 9))
          ),
          'live': (
            resolveLiveNow([live(sessionJson('a', status: 'live'))], classStart.add(const Duration(minutes: 2))),
            classStart.add(const Duration(minutes: 2))
          ),
          'two live': (
            resolveLiveNow([
              live(sessionJson('a', status: 'live')),
              live(sessionJson('b', status: 'live', start: classStart.add(const Duration(minutes: 5)))),
            ], classStart.add(const Duration(minutes: 10))),
            classStart.add(const Duration(minutes: 10))
          ),
          'overtime buffer': (
            resolveLiveNow([live(sessionJson('a', canJoinNow: true, closes: joinCloses))],
                classEnd.add(const Duration(minutes: 10))),
            classEnd.add(const Duration(minutes: 10))
          ),
        };
        for (final e in states.entries) {
          final (state, now) = e.value;
          await pump(tester, LiveNowCard(state: state, now: now, isDark: false, isIOS: false), textScale: scale);
          expect(tester.takeException(), isNull, reason: e.key);
          expect(find.text('Click here to join'), findsOneWidget, reason: e.key);
          expect(find.text('LIVE'), state.primary!.showsBeam ? findsOneWidget : findsNothing, reason: e.key);
        }
        expect(find.textContaining('Class may be running over time'), findsOneWidget);
      });
    }

    testWidgets('Click here to join opens the session with join=1, once per double tap', (tester) async {
      final opened = <String>[];
      final now = classStart.add(const Duration(minutes: 2));
      await pump(
        tester,
        LiveNowCard(
          state: resolveLiveNow([live(sessionJson('s1', status: 'live'))], now),
          now: now,
          isDark: true,
          isIOS: false,
          onOpen: opened.add,
        ),
      );
      await tester.tap(find.text('Click here to join'));
      await tester.tap(find.text('Click here to join'));
      await tester.pump();
      expect(opened, ['/session/s1?join=1']);
    });

    testWidgets('the beam pulses, and stays still under reduced motion', (tester) async {
      final now = classStart.add(const Duration(minutes: 2));
      final state = resolveLiveNow([live(sessionJson('a', status: 'live'))], now);
      await pump(tester, LiveNowCard(state: state, now: now, isDark: false, isIOS: false), reduceMotion: true);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.hasScheduledFrame, isFalse, reason: 'no animation frames under reduced motion');
      await pump(tester, LiveNowCard(state: state, now: now, isDark: false, isIOS: false), reduceMotion: false);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.hasScheduledFrame, isTrue, reason: 'pulsing');
      await tester.pumpWidget(const SizedBox());
    });
  });
}
