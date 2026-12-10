/// Which cards the home screen's "For You" section shows, and with which
/// words. Pure Dart so every ownership combination is unit tested.
library;

import 'package:pgme/core/models/package_model.dart';
import 'package:pgme/core/models/video_model.dart';
import 'package:pgme/core/models/workshop_model.dart';
import 'package:pgme/core/utils/package_pricing.dart';

/// What the server says about playing the last-watched video (the additive
/// `has_access`, `is_free`, `package_id`, `access_expires_at` fields).
class ContinueAccess {
  /// Null: the server did not say (an older backend). Not offered then.
  final bool? hasAccess;
  final bool isFree;
  final String? packageId;

  /// When the access ends (null for free videos).
  final DateTime? accessExpiresAt;

  /// The player just played it in this app session, so it was playable.
  final bool playedThisSession;

  const ContinueAccess({
    this.hasAccess,
    this.isFree = false,
    this.packageId,
    this.accessExpiresAt,
    this.playedThisSession = false,
  });

  static const unknown = ContinueAccess();

  factory ContinueAccess.fromJson(Map<String, dynamic> json) {
    final has = json['has_access'];
    final exp = json['access_expires_at'];
    final pkg = json['package_id'];
    return ContinueAccess(
      hasAccess: has is bool ? has : null,
      isFree: json['is_free'] == true,
      packageId: pkg is String && pkg.isNotEmpty ? pkg : null,
      accessExpiresAt: exp is String ? DateTime.tryParse(exp)?.toUtc() : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'has_access': hasAccess,
        'is_free': isFree,
        'package_id': packageId,
        'access_expires_at': accessExpiresAt?.toIso8601String(),
      };

  ContinueAccess markPlayed() => ContinueAccess(
        hasAccess: hasAccess,
        isFree: isFree,
        packageId: packageId,
        accessExpiresAt: accessExpiresAt,
        playedThisSession: true,
      );
}

/// Whether "Continue where you left off" may be offered: only for a video
/// this student can play now (an owned, active package, or a free video).
/// When the server did not say, it is not offered: a card that opens "You do
/// not have access to this video" is worse than no card (Aviraj, 28 Nov).
bool continueIsPlayable(VideoModel? video, ContinueAccess? access, DateTime nowUtc) {
  if (video == null || access == null) return false;
  if (video.videoId.isEmpty) return false;
  if (access.playedThisSession) return true;
  if (access.hasAccess != true) return false;
  if (access.isFree) return true;
  final exp = access.accessExpiresAt;
  // A cached answer (offline) whose package has expired since.
  if (exp != null && !exp.isAfter(nowUtc.toUtc())) return false;
  return true;
}

enum ForYouSlotKind {
  /// Owned and active: the "View Classes" tile.
  owned,

  /// Not owned: a banner for the package, with its price and Enroll.
  banner,

  /// Not owned and nothing of this type to sell in the subject.
  hidden,
}

class ForYouSlot {
  final String typeSlug; // 'theory' or 'practical'
  final ForYouSlotKind kind;

  /// The package a banner sells (the first of its type in the server's
  /// display order, so the admin decides which one leads).
  final PackageModel? package;

  /// Other packages of the same type the student could also buy.
  final int alsoAvailable;

  const ForYouSlot(this.typeSlug, this.kind, {this.package, this.alsoAvailable = 0});

  bool get isOwned => kind == ForYouSlotKind.owned;
  bool get isBanner => kind == ForYouSlotKind.banner;
  bool get isHidden => kind == ForYouSlotKind.hidden;
}

class ForYouPlan {
  final bool showContinue;
  final ForYouSlot theory;
  final ForYouSlot practical;

  const ForYouPlan({required this.showContinue, required this.theory, required this.practical});

  List<ForYouSlot> get owned => [theory, practical].where((s) => s.isOwned).toList();
  List<ForYouSlot> get banners => [theory, practical].where((s) => s.isBanner).toList();

  /// Round 7: For You shows only what the student owns (Continue and the
  /// "View Classes" tiles); what is for sale is in the Packages section.
  bool get hasOwnedContent => showContinue || owned.isNotEmpty;

  /// Nothing to show: the section is left out.
  bool get isEmpty => !showContinue && owned.isEmpty && banners.isEmpty;
}

ForYouSlot _slot(String slug, bool owned, List<PackageModel> packages, String? anchorSubject) {
  if (owned) return ForYouSlot(slug, ForYouSlotKind.owned);
  final forSale = packages.where((p) => p.typeSlug == slug && !p.isPurchased).toList();
  if (forSale.isEmpty) return ForYouSlot(slug, ForYouSlotKind.hidden);
  // Packages of the anchor subject lead (stable, so server order is kept
  // within each group): the two banners then sell the same subject.
  if (anchorSubject != null) {
    final same = forSale.where((p) => p.subjectId == anchorSubject).toList();
    final other = forSale.where((p) => p.subjectId != anchorSubject).toList();
    forSale
      ..clear()
      ..addAll(same)
      ..addAll(other);
  }
  // A package the student had before (expired, refunded, revoked) leads its
  // type: it is the one they are most likely to take again.
  final hadBefore = forSale.where((p) => p.previousAccessEnded).toList();
  if (hadBefore.isNotEmpty) {
    final rest = forSale.where((p) => !p.previousAccessEnded).toList();
    forSale
      ..clear()
      ..addAll(hadBefore)
      ..addAll(rest);
  }
  return ForYouSlot(slug, ForYouSlotKind.banner,
      package: forSale.first, alsoAvailable: forSale.length - 1);
}

/// The subject both banners should come from when [packages] span several
/// subjects (a student with no subject chosen gets every subject's
/// packages): the subject of a Theory/Practical package they own, else of one
/// they had before, else of the first one for sale. With one subject this
/// changes nothing.
String? _anchorSubject(List<PackageModel> packages) {
  bool core(PackageModel p) =>
      (p.typeSlug == 'theory' || p.typeSlug == 'practical') && p.subjectId != null;
  for (final p in packages) {
    if (core(p) && p.isPurchased) return p.subjectId;
  }
  for (final p in packages) {
    if (core(p) && p.previousAccessEnded) return p.subjectId;
  }
  for (final p in packages) {
    if (core(p)) return p.subjectId;
  }
  return null;
}

/// The For You plan, per package type, for the subject's [packages].
///
/// [hasTheory] / [hasPractical] are the owned-and-active flags (a combo
/// grants both). A package whose access ended (expired, refunded, revoked)
/// is not owned: it gets the banner, like one never bought. A purchase of a
/// package of another type (a test package) owns neither type.
ForYouPlan planForYou({
  required List<PackageModel> packages,
  required bool hasTheory,
  required bool hasPractical,
  required bool continuePlayable,
}) {
  final anchor = _anchorSubject(packages);
  return ForYouPlan(
    showContinue: continuePlayable,
    theory: _slot('theory', hasTheory, packages, anchor),
    practical: _slot('practical', hasPractical, packages, anchor),
  );
}

/// One package the Home "Packages" section offers.
class PackageOffer {
  final String typeSlug; // 'theory', 'practical' or 'combo'
  final PackageModel package;

  /// Other packages of the same type the student could also buy (All
  /// Packages lists them).
  final int alsoAvailable;

  const PackageOffer(this.typeSlug, this.package, {this.alsoAvailable = 0});
}

/// The Home "Packages" section (Aviraj, 28 Nov: "TECOM Theory, Practical and
/// Combo ... packages are three"): Theory, Practical and Combo, in that order,
/// one of each, from the student's subject.
///
/// * Which one per type: the same rules as the For You banners were (the
///   student's subject leads when [packages] span several; a package they
///   had before leads its type; then the server's display order).
/// * A type the student owns is not offered.
/// * Combo only while the student owns neither Theory nor Practical (it
///   would sell them what they already have).
/// * Nothing of a type for sale: that type is left out.
List<PackageOffer> planPackageOffers({
  required List<PackageModel> packages,
  required bool hasTheory,
  required bool hasPractical,
}) {
  final anchor = _anchorSubject(packages);
  final offers = <PackageOffer>[];
  for (final (slug, owned) in [
    ('theory', hasTheory),
    ('practical', hasPractical),
    ('combo', hasTheory || hasPractical),
  ]) {
    final s = _slot(slug, owned, packages, anchor);
    if (s.isBanner) offers.add(PackageOffer(slug, s.package!, alsoAvailable: s.alsoAvailable));
  }
  return offers;
}

/// One short line about a package's plans: "6 or 12 months" when it has
/// plans, "6 months" for a single plan, else null.
String? packagePlanLine(PackageModel p) {
  final options = p.planOptions;
  final days = options.isNotEmpty ? options.map((t) => t.durationDays) : [if (p.durationDays != null) p.durationDays!];
  final labels = <String>[];
  for (final d in days) {
    final l = formatPlanDuration(d);
    if (l.isNotEmpty && !labels.contains(l)) labels.add(l);
  }
  if (labels.isEmpty) return null;
  if (labels.length == 1) return labels.first;
  final months = RegExp(r'^(\d+) months?$');
  if (labels.every(months.hasMatch)) {
    final n = labels.map((l) => months.firstMatch(l)!.group(1)!).toList();
    return '${n.sublist(0, n.length - 1).join(', ')} or ${n.last} months';
  }
  return '${labels.sublist(0, labels.length - 1).join(', ')} or ${labels.last}';
}

/// "Theory package", "Practical package", "Combo package".
String packageTypeTitle(String slug) {
  switch (slug) {
    case 'practical':
      return 'Practical package';
    case 'combo':
      return 'Combo package';
    default:
      return 'Theory package';
  }
}

/// Words that depend on the store rules of the platform. On iOS nothing
/// digital is sold in the app: no prices, and "Learn more" instead of
/// "Enroll" (the rule All Packages already follows). Takes the platform as
/// a value so it is testable on any host.
class HomeStoreWording {
  final bool isIOS;
  const HomeStoreWording({required this.isIOS});

  String get enrollCta => isIOS ? 'Learn more' : 'Enroll';

  /// "From ₹7,670" for a package with plans, "₹2,499" for a single price,
  /// null on iOS (no prices there).
  String? priceLine(PackageModel p) {
    if (isIOS) return null;
    final price = formatRupees(p.lowestPrice);
    return p.hasPlanOptions ? 'From $price' : price;
  }

  /// The second line of a banner: what the plan lengths are on iOS (instead
  /// of a price), the description elsewhere.
  String? detailLine(PackageModel p) {
    final desc = p.description?.trim();
    if (desc != null && desc.isNotEmpty) return desc;
    final d = p.durationOptionsLabel;
    return d.isEmpty ? null : d;
  }

  String get ebooksTitle => isIOS ? 'E-Books' : 'Buy E-Books';
  String get ebooksSubtitle =>
      isIOS ? 'Browse study materials' : 'Browse and purchase study materials';
}

/// "Theory" or "Practical" for a slot.
String forYouTypeLabel(String slug) => slug == 'practical' ? 'Practical' : 'Theory';

/// Workshops tile rule: at least one workshop the student can see that has
/// not finished and is not cancelled. The server's `upcoming_only` list is
/// already published-only, visibility-filtered and unfinished; this repeats
/// the status and end checks so a stale list never shows a dead tile.
bool anyActiveWorkshop(List<WorkshopModel> workshops, DateTime nowUtc) {
  for (final w in workshops) {
    final s = w.status.toLowerCase();
    if (s == 'cancelled' || s == 'completed') continue;
    final end = DateTime.tryParse(w.endDate)?.toUtc();
    if (end != null && !end.isAfter(nowUtc.toUtc())) continue;
    return true;
  }
  return false;
}

/// Only http(s) images can be drawn (the CMS also stores `data:` SVGs, which
/// the image loader cannot decode).
bool isDrawableImageUrl(String? url) {
  if (url == null) return false;
  final u = url.trim().toLowerCase();
  return u.startsWith('https://') || u.startsWith('http://');
}
