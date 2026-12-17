/// How prices, plan lengths and purchase states are worded to students.
///
/// Pure Dart with no model imports, so the Android tree (`core/` +
/// `features/`) and the iOS tree (`core_ios/` + `features_ios/`) word things
/// the same way even though each has its own package model.
library;

import 'package:pgme/core/utils/display_format.dart';

/// Rupees with Indian digit grouping: 999 -> "₹999", 12500 -> "₹12,500",
/// 150000 -> "₹1,50,000". Paise are shown only when there are any:
/// 5898.82 -> "₹5,898.82".
String formatRupees(num amount) {
  final cents = (amount.abs() * 100).round();
  final whole = (cents ~/ 100).toString();
  final paise = cents % 100;
  String grouped;
  if (whole.length <= 3) {
    grouped = whole;
  } else {
    final head = whole.substring(0, whole.length - 3).replaceAllMapped(
          RegExp(r'(\d)(?=(\d{2})+$)'),
          (m) => '${m[1]},',
        );
    grouped = '$head,${whole.substring(whole.length - 3)}';
  }
  final sign = amount < 0 && cents > 0 ? '-' : '';
  final tail = paise == 0 ? '' : '.${paise.toString().padLeft(2, '0')}';
  return '$sign₹$grouped$tail';
}

/// Human duration for a plan length in days.
///
/// 180 -> "6 months", 365 -> "12 months", 730 -> "24 months", other whole
/// 30-day months -> "N months" (30 -> "1 month", 90 -> "3 months"), anything
/// else -> "N days". Years are spelled as months on purpose: the plans are
/// sold as "6 months or 12 months", so the two must read as the same unit.
String formatPlanDuration(int? days) {
  if (days == null || days <= 0) return '';
  if (days % 365 == 0) {
    final months = (days ~/ 365) * 12;
    return '$months months';
  }
  if (days % 30 == 0) {
    final months = days ~/ 30;
    return months == 1 ? '1 month' : '$months months';
  }
  return days == 1 ? '1 day' : '$days days';
}

/// "12 Mar 2027" for an ISO date from the API, or null when it can't be read.
String? formatPlanDate(String? iso) {
  if (iso == null || iso.isEmpty) return null;
  final dt = DateTime.tryParse(iso);
  if (dt == null) return null;
  // India time, like the admin panel and the emails, whatever the phone's zone.
  return formatIstDate(dt);
}

/// Whether the student had this package before and has no access now.
///
/// Access can end for any business reason (a refund, a dispute, an admin
/// decision, or simply the plan running out). Such a package is sold again
/// exactly like one the student never had; only a quiet note says so.
///
/// Newer servers send `previous_access_ended` / `previous_access_ended_at`.
/// Older ones only send `access_revoked`, which means the same thing for the
/// app: not owned, buyable, with no date to show.
bool hadEarlierAccess({
  required bool owned,
  bool previousAccessEnded = false,
  bool accessRevoked = false,
  String? endedAt,
}) {
  if (owned) return false;
  return previousAccessEnded || accessRevoked || (endedAt?.isNotEmpty ?? false);
}

/// The one neutral line shown on a package whose earlier access ended, or
/// null when there is nothing to say. Never says why access ended.
String? previousAccessNote({
  required bool owned,
  bool previousAccessEnded = false,
  bool accessRevoked = false,
  String? endedAt,
}) {
  if (!hadEarlierAccess(
    owned: owned,
    previousAccessEnded: previousAccessEnded,
    accessRevoked: accessRevoked,
    endedAt: endedAt,
  )) {
    return null;
  }
  final date = formatPlanDate(endedAt);
  return date == null
      ? 'Your earlier access to this package has ended.'
      : 'Your earlier access to this package ended on $date.';
}

/// What a renewal does, in the web store's words: the new plan starts when
/// the current one ends, so no paid day is lost.
String renewalNote(int? durationDays, String? currentEndIso) {
  final plan = formatPlanDuration(durationDays);
  final what = plan.isEmpty ? 'the new plan' : plan;
  final end = formatPlanDate(currentEndIso);
  return end == null
      ? 'Adds $what after your current plan ends, so you keep every day you have left.'
      : 'Adds $what after your current end date $end, so you keep every day you have left.';
}

/// A tester's order, priced by the server at a token amount (Rs 1) instead of
/// the real price. Only the server decides this; the app only shows it.
class TesterPrice {
  /// What the tester pays, before tax (1).
  final num amount;

  /// The real price a student would pay, shown struck through, when known.
  final num? regularAmount;

  const TesterPrice({required this.amount, this.regularAmount});

  /// "Tester price: ₹1".
  String get label => 'Tester price: ${formatRupees(amount)}';

  /// The real price worth striking through: only when it is higher.
  num? get struckAmount =>
      (regularAmount != null && regularAmount! > amount) ? regularAmount : null;

  /// Reads the create-order / init-session answer (and the upgrade and
  /// combo order answers). The server marks a tester's order `is_test: true`
  /// with `test_price` (1) and `list_amount` (the real price before tax and
  /// coupon). Null for every normal student (`is_test: false`) and for
  /// servers that predate the Tester flow, so a normal checkout is unchanged.
  static TesterPrice? fromJson(Map<String, dynamic>? json) {
    if (json == null || json['is_test'] != true) return null;
    num? numOf(Object? v) => v is num ? v : (v is String ? num.tryParse(v) : null);
    final amount = numOf(json['test_price']) ?? numOf(json['base_amount']) ?? numOf(json['amount']);
    if (amount == null) return null;
    return TesterPrice(amount: amount, regularAmount: numOf(json['list_amount']));
  }
}
