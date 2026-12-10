/// What the home screen's "Live now" card shows, decided in one place.
///
/// The per-session state comes from the sessions feature's
/// [sessionTiming] (appsessions), so the home card and the session page
/// always agree. This file only picks which sessions the card shows, in
/// which order, and words them for the home screen. Rules (build guide
/// R6.2, R6.2a, R6.2b):
///
/// * The card appears from 10 minutes before a class until joining closes
///   (the class end plus overtime, `join_closes_at`).
/// * The beam (pulsing LIVE) appears only when the server says `live`. In
///   the overtime buffer without that signal: "Class may be running over
///   time", Join now, no beam.
/// * A non-repeating window longer than 12 hours is old data (the 83,700-
///   minute production session that read "live" around the clock): never
///   shown.
/// * Time is the server-corrected clock ([ServerClock]); times are shown in
///   IST with "IST", whatever the phone's time zone.
library;

import 'package:pgme/core/models/live_session_model.dart';
import 'package:pgme/features/sessions/session_cta.dart';
import 'package:pgme/features/sessions/session_schedule.dart';

/// Joining opens this long before a class starts (the backend's rule).
const Duration kLiveJoinLead = kJoinOpensBefore;

const Duration _ist = Duration(hours: 5, minutes: 30);

DateTime? _date(Object? v) {
  if (v is! String || v.trim().isEmpty) return null;
  return DateTime.tryParse(v.trim())?.toUtc();
}

int? _int(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

String? _text(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

/// A live session as the home screen needs it: the app's model, when it was
/// fetched (a fresh `live` is believed over the clock), and the weekly
/// fields read straight from the JSON so they work whichever model fields
/// exist. Every extra field is null on servers that do not send it.
class HomeLiveSession {
  final LiveSessionModel session;

  /// When this payload arrived, on the server-corrected clock.
  final DateTime? fetchedAt;

  /// The class running now, else the next class (UTC).
  final DateTime start;

  /// That class's end (UTC).
  final DateTime end;

  final bool isRepeating;
  final String? scheduleLabel;
  final int? classNumber;
  final int? classesTotal;

  /// The server's "joining is open right now" (R6.2a). Null on old servers.
  final bool? canJoinNow;

  /// When joining closes (R6.2a). Null on old servers.
  final DateTime? joinClosesAt;

  /// The list's `access_reason_code` for this student (FREE, INCLUDED,
  /// PURCHASED, PAYMENT_REQUIRED, SUBSCRIPTION_REQUIRED). Null on old
  /// servers and when signed out.
  final String? accessReasonCode;

  const HomeLiveSession({
    required this.session,
    required this.start,
    required this.end,
    this.fetchedAt,
    this.isRepeating = false,
    this.scheduleLabel,
    this.classNumber,
    this.classesTotal,
    this.canJoinNow,
    this.joinClosesAt,
    this.accessReasonCode,
  });

  /// Null when the entry cannot be shown (no id, unreadable times).
  static HomeLiveSession? tryParse(Map<String, dynamic> json, {DateTime? fetchedAt}) {
    try {
      final start = _date(json['scheduled_start_time']);
      final end = _date(json['scheduled_end_time']);
      if (start == null || end == null) return null;
      final session = LiveSessionModel.fromJson(json);
      if (session.sessionId.isEmpty) return null;
      final total = _int(json['classes_total']);
      return HomeLiveSession(
        session: session,
        fetchedAt: fetchedAt?.toUtc(),
        start: start,
        end: end,
        isRepeating: json['repeat'] is Map,
        scheduleLabel: _text(json['schedule_label']),
        classNumber: _int(json['class_number']),
        classesTotal: total != null && total > 0 ? total : null,
        canJoinNow: json['can_join_now'] is bool ? json['can_join_now'] as bool : null,
        joinClosesAt: _date(json['join_closes_at']),
        accessReasonCode: _text(json['access_reason_code']),
      );
    } catch (_) {
      return null;
    }
  }

  String get id => session.sessionId;

  /// Free, pay, package-only or ready for this student (registration is not
  /// in the list: the session page settles it).
  SessionSeat get seat => seatFromListing(session, reasonCode: accessReasonCode);

  /// The shared session state at [nowUtc].
  SessionTiming timingAt(DateTime nowUtc) =>
      sessionTiming(session, now: nowUtc, fetchedAt: fetchedAt);

  /// "Class 3 of 8", or null when the server does not number classes.
  String? get classLine {
    final n = classNumber;
    final t = classesTotal;
    if (n == null || n <= 0) return null;
    if (t == null) return 'Class $n';
    return 'Class $n of ${n > t ? n : t}';
  }
}

enum LiveNowPhase {
  /// 10 minutes or less before the start. No beam.
  startingSoon,

  /// The server says live. Beam.
  live,

  /// Class time has begun but the data we hold still says scheduled (it was
  /// fetched before the start; a refetch is on its way). No beam.
  startedAwaitingSignal,

  /// After the class end, joining still open, no live signal. No beam.
  overtimeBuffer,
}

class LiveNowItem {
  final HomeLiveSession entry;
  final LiveNowPhase phase;
  final SessionTiming timing;

  const LiveNowItem(this.entry, this.phase, this.timing);

  bool get showsBeam => phase == LiveNowPhase.live;

  /// The class this item is about (the shared timing may have moved on to
  /// the next weekly class).
  DateTime get classStart => timing.classStart ?? entry.start;
}

class LiveNowState {
  /// Primary first. Empty when nothing is live or about to start.
  final List<LiveNowItem> items;

  /// The next moment the answer can change (a start, an end, joining
  /// closing). The screen refetches when it passes.
  final DateTime? nextBoundary;

  /// A boundary passed that only the server can settle (should have started,
  /// may be running over): the screen asks again.
  final bool needsServerCheck;

  const LiveNowState(this.items, this.nextBoundary, {this.needsServerCheck = false});

  static const none = LiveNowState([], null);

  bool get isVisible => items.isNotEmpty;
  LiveNowItem? get primary => items.isEmpty ? null : items.first;
  List<LiveNowItem> get others => items.length <= 1 ? const [] : items.sublist(1);

  /// Ids and phases: changes whenever what the card shows changes.
  String get signature => items.map((i) => '${i.entry.id}:${i.phase.name}').join('|');
}

int _rank(LiveNowPhase p) {
  switch (p) {
    case LiveNowPhase.live:
    case LiveNowPhase.startedAwaitingSignal:
      return 0;
    case LiveNowPhase.startingSoon:
      return 1;
    case LiveNowPhase.overtimeBuffer:
      return 2;
  }
}

/// The card's phase for a session's shared [timing], or null when the card
/// must not show it (later, between classes, over, cancelled, old data).
LiveNowPhase? liveNowPhaseFor(SessionTiming timing, DateTime nowUtc) {
  switch (timing.phase) {
    case SessionPhase.live:
      return LiveNowPhase.live;
    case SessionPhase.joinOpen:
      final start = timing.classStart;
      if (start != null && nowUtc.isBefore(start)) return LiveNowPhase.startingSoon;
      return LiveNowPhase.startedAwaitingSignal;
    case SessionPhase.overtime:
      return LiveNowPhase.overtimeBuffer;
    case SessionPhase.upcoming:
    case SessionPhase.opensSoon:
    case SessionPhase.betweenClasses:
    case SessionPhase.seriesCompleted:
    case SessionPhase.completed:
    case SessionPhase.cancelled:
    case SessionPhase.programme:
      return null;
  }
}

/// Decide the card for [sessions] at [nowUtc] (server-corrected).
///
/// Several at once: classes running now first, then the one starting next,
/// then any in the overtime buffer; inside each group the earliest start
/// first. Earliest-first keeps the order stable across re-evaluations (a
/// card never swaps under a thumb), and the class that has been running
/// longest is the one a student opening the app is most likely late for.
LiveNowState resolveLiveNow(List<HomeLiveSession> sessions, DateTime nowUtc) {
  final now = nowUtc.toUtc();
  final items = <LiveNowItem>[];
  var check = false;
  DateTime? next;
  void boundary(DateTime? t) {
    if (t == null) return;
    final u = t.toUtc();
    if (u.isAfter(now) && (next == null || u.isBefore(next!))) next = u;
  }

  final seen = <String>{};
  for (final e in sessions) {
    if (!seen.add(e.id)) continue;
    final t = e.timingAt(now);
    boundary(t.nextChangeAt);
    if (t.classStart != null) {
      boundary(t.classStart!.subtract(kLiveJoinLead));
      boundary(t.classStart);
    }
    boundary(t.normalEnd);
    boundary(t.classEnd);
    boundary(t.joinClosesAt);
    final phase = liveNowPhaseFor(t, now);
    if (phase == null) continue;
    if (t.needsServerCheck) check = true;
    items.add(LiveNowItem(e, phase, t));
  }
  items.sort((a, b) {
    final r = _rank(a.phase).compareTo(_rank(b.phase));
    if (r != 0) return r;
    final s = a.classStart.compareTo(b.classStart);
    if (s != 0) return s;
    return a.entry.id.compareTo(b.entry.id);
  });
  return LiveNowState(items, next, needsServerCheck: check);
}

/// "7:02 PM" in IST, whatever the phone's time zone.
String formatIstClock(DateTime t) {
  final ist = t.toUtc().add(_ist);
  final h24 = ist.hour;
  final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
  final mm = ist.minute.toString().padLeft(2, '0');
  return '$h12:$mm ${h24 < 12 ? 'AM' : 'PM'}';
}

/// "6 min" (rounded up, so 5 min 10 s reads "6 min"); "1 min" at the end.
String formatMinutesUntil(Duration d) {
  final secs = d.inSeconds;
  if (secs <= 60) return '1 min';
  return '${(secs / 60).ceil()} min';
}

/// The status line under the beam.
String liveNowStatusLine(LiveNowItem item, DateTime nowUtc) {
  final t = item.timing;
  final start = item.classStart;
  switch (item.phase) {
    case LiveNowPhase.startingSoon:
      return 'Starts in ${formatMinutesUntil(start.difference(nowUtc.toUtc()))}, '
          'at ${formatIstClock(start)} IST';
    case LiveNowPhase.live:
      if (t.isRunningOver) {
        final ends = t.joinClosesAt ?? t.classEnd;
        return ends == null ? 'Running over time' : 'Running over time, ends ${formatIstClock(ends)} IST';
      }
      return 'Live now, started ${formatIstClock(start)} IST';
    case LiveNowPhase.startedAwaitingSignal:
      return 'Started at ${formatIstClock(start)} IST';
    case LiveNowPhase.overtimeBuffer:
      return 'Class may be running over time';
  }
}

/// The main button's words while joining is open (the client's words, 28
/// Nov): "Click here to join" when the class is free for this student (a
/// free session, or one included with their package, registered or not:
/// the session page registers them and joins in the same tap); "Click here
/// to register" when they must pay or need a package, and the session page
/// shows how (never an automatic charge). On iOS nothing is sold in the app:
/// a paid seat reads "Get access" and a package-only session "View package",
/// the session page's own iOS words.
String liveNowCtaLabel(LiveSessionModel s, {required bool isIOS, String? reasonCode}) =>
    joinWindowLabel(seatFromListing(s, reasonCode: reasonCode), isIOS: isIOS);

/// The route the card opens: the session page, which joins at once when it
/// may (registering first when that is free) or says why not.
String liveNowRoute(HomeLiveSession e) => sessionPageRoute(e.id, intent: SessionOpenIntent.join);
