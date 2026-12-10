/// What a live session is doing right now, worked out in one place for every
/// screen that shows one: the session page, the series list, the Practical
/// Series cards, the home banners and the home Live now card.
///
/// The rules (round 6, weekly classes with an overtime buffer):
/// - **LIVE comes from the server only.** The beam, "LIVE" and "Live now"
///   show only while the server says `status: live`. The app never decides on
///   its own clock that a class is live. A `live` said before the class end
///   lasts until that end; a `live` said during the overtime buffer lasts
///   until joining closes. After that the server is asked again.
/// - **Joining** opens 10 minutes before a class starts and closes at
///   `join_closes_at` (the class end plus its overtime; the class end on an
///   older backend). It is also open whenever the server says
///   `can_join_now: true`. Time is [ServerClock.now], the phone's clock
///   corrected by the server's, so a phone with a wrong clock or time zone
///   neither opens nor closes joining at the wrong time. The server checks
///   every join again.
/// - **Overtime buffer:** after the class end and before joining closes, with
///   no live signal: "Class may be running over time", Join now, no beam.
///   With a live signal: the beam and "Running over time, ends 10:00 PM IST".
/// - **Safety net for old data:** a session that does not repeat and runs
///   longer than 12 hours is one "session" entered for a whole programme. It
///   never shows LIVE or Join, only its date range.
/// - Times show in India Standard Time, always with "IST".
library;

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:pgme/core/models/live_session_model.dart';
import 'package:pgme/core/utils/display_format.dart';
import 'package:pgme/features/sessions/server_clock.dart';

/// Joining opens this long before a class starts (the backend's rule).
const Duration kJoinOpensBefore = Duration(minutes: 10);

/// "Join opens in 42 min" counts down from this long before joining opens.
const Duration kJoinCountdownWindow = Duration(hours: 1);

/// No single class runs longer than this; a non-repeating session that does
/// is a programme entered as one session.
const int kLongestClassMinutes = 12 * 60;

/// A `live` class stays live this long past its end while the server is asked
/// again (whether it runs over is the server's call).
const Duration _liveGrace = Duration(minutes: 1);

/// A payload this fresh is believed over the clock.
const Duration _freshPayload = Duration(minutes: 2);

/// During the buffer the session page asks the server this often whether the
/// class is still running.
const Duration _overtimePoll = Duration(minutes: 2);

const Duration _istOffset = Duration(hours: 5, minutes: 30);

enum SessionPhase {
  /// A class later on; joining is not open yet.
  upcoming,

  /// Joining opens within the hour ("Join opens in 42 min").
  opensSoon,

  /// From 10 minutes before the class until the server says live.
  joinOpen,

  /// The server says live.
  live,

  /// After the class end, before joining closes, with no live signal: the
  /// class may be running over time. Joining is open; no beam.
  overtime,

  /// A repeating session with no class on now; the next class is known.
  betweenClasses,

  /// A repeating session whose last class is over.
  seriesCompleted,

  /// A one-off session that is over.
  completed,

  cancelled,

  /// Safety net: a non-repeating session longer than 12 hours (old data).
  programme,
}

/// The state of one session at one moment, with every text the screens show.
@immutable
class SessionTiming {
  final SessionPhase phase;

  /// The moment this was worked out (server-corrected, UTC).
  final DateTime now;

  /// The class this is about: running now, else the next one, else the last.
  /// [classEnd] includes an admin's extension.
  final DateTime? classStart;
  final DateTime? classEnd;

  /// The class end without overtime or extension (repeating sessions).
  final DateTime? normalEnd;

  /// When joining this class closes (class end plus overtime).
  final DateTime? joinClosesAt;

  /// Set when an admin extended this class.
  final DateTime? extendedUntil;

  final DateTime? seriesStart;
  final DateTime? seriesEnd;

  final bool isRepeating;
  final int? classNumber;
  final int? classesTotal;

  /// One class, in minutes (0 when unknown).
  final int classMinutes;

  final String? _scheduleLabel;
  final String? _overtimeLabel;

  /// A boundary passed that only the server can settle (a class should have
  /// started or ended, or may be running over): fetch the session again.
  final bool needsServerCheck;

  /// When this state next changes on its own (null: not on a timer).
  final DateTime? nextChangeAt;

  const SessionTiming._({
    required this.phase,
    required this.now,
    this.classStart,
    this.classEnd,
    this.normalEnd,
    this.joinClosesAt,
    this.extendedUntil,
    this.seriesStart,
    this.seriesEnd,
    this.isRepeating = false,
    this.classNumber,
    this.classesTotal,
    this.classMinutes = 0,
    String? scheduleLabel,
    String? overtimeLabel,
    this.needsServerCheck = false,
    this.nextChangeAt,
  })  : _scheduleLabel = scheduleLabel,
        _overtimeLabel = overtimeLabel;

  /// Joining is open now (the student's access is checked separately).
  bool get canJoin =>
      phase == SessionPhase.live || phase == SessionPhase.joinOpen || phase == SessionPhase.overtime;

  /// Only a class the server says is live gets the beam and "LIVE".
  bool get showsLiveBeam => phase == SessionPhase.live;

  /// Over for good: no joining, registering or buying.
  bool get isOver =>
      phase == SessionPhase.completed ||
      phase == SessionPhase.seriesCompleted ||
      phase == SessionPhase.cancelled;

  DateTime? get joinOpensAt => classStart?.subtract(kJoinOpensBefore);

  bool get _beforeStart => classStart != null && now.isBefore(classStart!);

  /// Live past the normal class end (an extension or a running meeting).
  bool get isRunningOver {
    if (phase != SessionPhase.live) return false;
    final normal = normalEnd ?? classEnd;
    return normal != null && !now.isBefore(normal);
  }

  /// When a class that runs over ends: its extension, else joining closes.
  DateTime? get _overtimeEnds {
    if (classEnd != null && now.isBefore(classEnd!)) return classEnd;
    return joinClosesAt ?? classEnd;
  }

  /// A label that changes every minute is on screen.
  bool get isCountingDown =>
      phase == SessionPhase.opensSoon || (phase == SessionPhase.joinOpen && _beforeStart);

  // ---------------------------------------------------------------------------
  // Texts
  // ---------------------------------------------------------------------------

  /// "2 hours", "1 hr 30 min"; empty for a programme or an unknown length.
  String get durationText => phase == SessionPhase.programme ? '' : formatClassDuration(classMinutes);

  /// "Every Wednesday, 7:00 PM to 9:00 PM IST" for a repeating session.
  String? get scheduleText => _withIst(isRepeating ? _scheduleLabel : null);

  /// The quiet second line: "May run until 10:00 PM IST". Null without
  /// overtime.
  String? get overtimeText => phase == SessionPhase.cancelled ? null : _withIst(_overtimeLabel);

  /// "Class 3 of 9", or "9 classes" when the class number is not known.
  String? get classCountText {
    if (!isRepeating) return null;
    final total = classesTotal;
    final number = classNumber;
    if (total != null && number != null) return 'Class $number of $total';
    if (total != null) return total == 1 ? '1 class' : '$total classes';
    if (number != null) return 'Class $number';
    return null;
  }

  /// "18 Nov 2026 – 13 Jan 2027": the programme, or a repeating series.
  String? get dateRangeText {
    if (phase == SessionPhase.programme || (phase == SessionPhase.completed && !isRepeating && _isLongSpan)) {
      if (classStart != null && classEnd != null) return formatIstDateRange(classStart!, classEnd!);
      return null;
    }
    if (isRepeating && seriesStart != null && seriesEnd != null) {
      return formatIstDateRange(seriesStart!, seriesEnd!);
    }
    return null;
  }

  bool get _isLongSpan =>
      classStart != null &&
      classEnd != null &&
      classEnd!.difference(classStart!).inMinutes > kLongestClassMinutes;

  /// The short status pill (the beam itself shows "LIVE").
  String get badgeText {
    switch (phase) {
      case SessionPhase.live:
        return 'Live';
      case SessionPhase.joinOpen:
        return _beforeStart ? 'Starts in ${formatCountdown(classStart!.difference(now))}' : 'Starting now';
      case SessionPhase.opensSoon:
        return 'Starts in ${formatCountdown(classStart!.difference(now))}';
      case SessionPhase.overtime:
        return 'Overtime';
      case SessionPhase.upcoming:
      case SessionPhase.betweenClasses:
        return classStart != null && isSameIstDay(classStart!, now) ? 'Today' : 'Upcoming';
      case SessionPhase.programme:
        return 'Scheduled';
      case SessionPhase.completed:
      case SessionPhase.seriesCompleted:
        return 'Completed';
      case SessionPhase.cancelled:
        return 'Cancelled';
    }
  }

  /// One line for a card or banner.
  String get cardLine {
    switch (phase) {
      case SessionPhase.live:
        if (isRunningOver) {
          final ends = _overtimeEnds;
          return ends != null ? 'Running over time, ends ${istClock(ends)}' : 'Running over time';
        }
        if (classEnd == null) return 'Live now';
        return extendedUntil != null
            ? 'Live now, extended until ${istClock(classEnd!)}'
            : 'Live now, until ${istClock(classEnd!)}';
      case SessionPhase.joinOpen:
        if (classStart == null) return 'Starting now';
        return _beforeStart
            ? 'Starts in ${formatCountdown(classStart!.difference(now))}, ${istClock(classStart!)}'
            : 'Started at ${istClock(classStart!)}';
      case SessionPhase.overtime:
        return 'Class may be running over time';
      case SessionPhase.opensSoon:
      case SessionPhase.upcoming:
      case SessionPhase.betweenClasses:
        if (classStart == null) {
          return isRepeating ? 'Next class: time to be confirmed' : 'Time to be confirmed';
        }
        final when = istWhen(classStart!, now: now);
        return isRepeating ? 'Next class: $when' : when;
      case SessionPhase.programme:
        return dateRangeText ?? 'Scheduled programme';
      case SessionPhase.completed:
        if (_isLongSpan && dateRangeText != null) return 'Ended. Ran $dateRangeText';
        return classEnd != null ? 'Ended ${istDayDate(classEnd!, now: now)}' : 'Ended';
      case SessionPhase.seriesCompleted:
        return classesTotal != null ? 'Series completed: all $classesTotal classes are over' : 'Series completed';
      case SessionPhase.cancelled:
        return 'This session was cancelled';
    }
  }

  /// The class time row on the session page: "Wed 3 Dec, 7:00 PM IST to
  /// 9:00 PM IST", or "Now, until 9:00 PM IST" during a class. Null when
  /// there is none.
  String? get classTimeText {
    if (classStart == null) return null;
    switch (phase) {
      case SessionPhase.live:
        if (isRunningOver) {
          final ends = _overtimeEnds;
          return ends != null ? 'Now, running over time until ${istClock(ends)}' : 'Now, running over time';
        }
        return classEnd != null ? 'Now, until ${istClock(classEnd!)}' : 'Now';
      case SessionPhase.overtime:
        return joinClosesAt != null
            ? 'Now, may run over time until ${istClock(joinClosesAt!)}'
            : 'Now, may run over time';
      case SessionPhase.programme:
      case SessionPhase.cancelled:
        return null;
      case SessionPhase.completed:
      case SessionPhase.seriesCompleted:
        return istWhen(classStart!, now: now);
      default:
        final when = istWhen(classStart!, now: now);
        if (classEnd == null) return when;
        return '$when to ${istClock(classEnd!)}';
    }
  }

  /// What the join button says.
  String get joinLabel {
    switch (phase) {
      case SessionPhase.live:
      case SessionPhase.joinOpen:
      case SessionPhase.overtime:
        return 'Join now';
      case SessionPhase.opensSoon:
        return 'Join opens in ${formatCountdown(joinOpensAt!.difference(now))}';
      case SessionPhase.upcoming:
      case SessionPhase.betweenClasses:
        final opens = joinOpensAt;
        if (opens == null) return 'Not open yet';
        if (isSameIstDay(opens, now)) return 'Join opens at ${istClock(opens)}';
        return 'Join opens ${istDayDate(opens, now: now)}';
      case SessionPhase.programme:
        return 'Join not available';
      case SessionPhase.completed:
        return 'Session ended';
      case SessionPhase.seriesCompleted:
        return 'Series completed';
      case SessionPhase.cancelled:
        return 'Session cancelled';
    }
  }

  /// Why joining is (not) possible, one or two sentences under the button.
  String get joinReason {
    switch (phase) {
      case SessionPhase.live:
        if (isRunningOver) {
          final ends = _overtimeEnds;
          return ends != null
              ? 'The class is running over time and ends at ${istClock(ends)}.'
              : 'The class is running over time.';
        }
        return classEnd != null
            ? 'The class is live now and ends at ${istClock(classEnd!)}.'
            : 'The class is live now.';
      case SessionPhase.joinOpen:
        if (classStart == null) return 'You can join now.';
        return _beforeStart
            ? 'The class starts at ${istClock(classStart!)}. You can join now.'
            : 'The class started at ${istClock(classStart!)}. You can join now.';
      case SessionPhase.overtime:
        final due = classEnd != null ? 'The class was due to end at ${istClock(classEnd!)} and may be running over time.' : 'The class may be running over time.';
        return joinClosesAt != null ? '$due You can join until ${istClock(joinClosesAt!)}.' : due;
      case SessionPhase.opensSoon:
      case SessionPhase.upcoming:
        final opens = joinOpensAt;
        if (opens == null) return 'The class time is not confirmed yet.';
        return 'Joining opens 10 minutes before the class starts: ${istWhen(opens, now: now)}.';
      case SessionPhase.betweenClasses:
        if (classStart == null) {
          return 'No class is on right now. Pull down to refresh for the next class time.';
        }
        return 'No class is on right now. Next class: ${istWhen(classStart!, now: now)}. '
            'Joining opens 10 minutes before it starts.';
      case SessionPhase.programme:
        final range = dateRangeText;
        return '${range != null ? 'Runs $range. ' : ''}'
            'Class times for this programme are not set up in the app yet, so it cannot be joined here. '
            'See About This Session for the class days and times.';
      case SessionPhase.completed:
        return 'This session has ended.';
      case SessionPhase.seriesCompleted:
        return classesTotal != null
            ? 'All $classesTotal classes of this series are over.'
            : 'Every class of this series is over.';
      case SessionPhase.cancelled:
        return 'This session was cancelled.';
    }
  }

  /// Changes whenever anything on screen would change: rebuild only then.
  String get signature => '${phase.name}|$badgeText|$cardLine|$joinLabel|$classTimeText';

  /// One server check per boundary; during the buffer, one every two
  /// minutes (the class may go live again or end).
  String get serverCheckKey {
    final bucket = phase == SessionPhase.overtime ? now.millisecondsSinceEpoch ~/ _overtimePoll.inMilliseconds : 0;
    return '${phase.name}|${classStart?.millisecondsSinceEpoch}|${classEnd?.millisecondsSinceEpoch}|$bucket';
  }

  static String? _withIst(String? label) {
    if (label == null) return null;
    return label.contains('IST') ? label : '$label IST';
  }
}

DateTime _later(DateTime a, DateTime b) => a.isAfter(b) ? a : b;

/// Works out [session]'s state at [now] (default: the server-corrected
/// clock). [fetchedAt] is when the session was fetched, on the same clock: a
/// fresh payload is believed even if the clock disagrees, and a `live` sent
/// during the overtime buffer lasts until joining closes.
SessionTiming sessionTiming(LiveSessionModel session, {DateTime? now, DateTime? fetchedAt}) {
  final at = (now ?? ServerClock.now()).toUtc();
  final fetched = fetchedAt?.toUtc();
  final fresh = fetched != null && at.difference(fetched) < _freshPayload;
  final status = session.status.trim().toLowerCase();
  final repeating = session.isRepeating;

  final start = parseApiDate(session.scheduledStartTime)?.toUtc();
  var end = parseApiDate(session.scheduledEndTime)?.toUtc();
  if (start != null && (end == null || !end.isAfter(start)) && session.durationMinutes > 0) {
    end = start.add(Duration(minutes: session.durationMinutes));
  }
  final extendedUntil = parseApiDate(session.classExtendedUntil)?.toUtc();
  if (end != null && extendedUntil != null) end = _later(end, extendedUntil);

  final spanMinutes = start != null && end != null ? end.difference(start).inMinutes : 0;
  final classMinutes = session.durationMinutes > 0 ? session.durationMinutes : (spanMinutes > 0 ? spanMinutes : 0);

  // The class end without overtime: start + one class for a repeating
  // session, never later than the (possibly extended) end.
  DateTime? normalEndOf(DateTime? s, DateTime? e) {
    if (!repeating || s == null || session.durationMinutes <= 0) return e;
    final n = s.add(Duration(minutes: session.durationMinutes));
    return e == null || n.isBefore(e) ? n : e;
  }

  final overtime = repeating ? (session.repeat!.overtimeMinutes ?? 0) : 0;
  // When joining closes: the server's own time, else the class end plus
  // overtime; never before the class ends.
  DateTime? closesOf(DateTime? s, DateTime? e, {bool useServer = true}) {
    if (e == null) return null;
    final server = useServer ? parseApiDate(session.joinClosesAt)?.toUtc() : null;
    if (server != null) return _later(server, e);
    return _later(e, normalEndOf(s, e)!.add(Duration(minutes: overtime)));
  }

  final total = (session.classesTotal ?? 0) > 0 ? session.classesTotal : null;
  var number = (session.classNumber ?? 0) > 0 ? session.classNumber : null;
  if (number != null && total != null && number > total) number = total;
  final seriesStart = parseApiDate(session.seriesStartTime)?.toUtc();
  final seriesEnd = parseApiDate(session.seriesEndTime)?.toUtc();
  final label = repeating ? (session.scheduleLabel ?? weeklyScheduleLabel(session.repeat)) : null;
  final overtimeLabel = repeating ? (session.overtimeLabel ?? overtimeLabelFor(session.repeat)) : session.overtimeLabel;

  SessionTiming make(
    SessionPhase phase, {
    DateTime? classStart,
    DateTime? classEnd,
    DateTime? closes,
    int? classNo,
    bool check = false,
    DateTime? next,
    bool extended = false,
  }) =>
      SessionTiming._(
        phase: phase,
        now: at,
        classStart: classStart,
        classEnd: classEnd,
        normalEnd: normalEndOf(classStart, classEnd),
        joinClosesAt: closes,
        extendedUntil: extended ? extendedUntil : null,
        seriesStart: seriesStart,
        seriesEnd: seriesEnd,
        isRepeating: repeating,
        classNumber: classNo,
        classesTotal: total,
        classMinutes: classMinutes,
        scheduleLabel: label,
        overtimeLabel: overtimeLabel,
        needsServerCheck: check,
        nextChangeAt: next,
      );

  // A class at [s]..[e] that is not known to be live. [serverSaysJoin]: the
  // server said can_join_now and it still holds.
  SessionTiming notLive(DateTime s, DateTime? e, DateTime? closes,
      {int? classNo, bool serverSaysJoin = false, bool check = false, bool extended = false}) {
    final opens = s.subtract(kJoinOpensBefore);
    final inWindow = !at.isBefore(opens) && (closes == null || at.isBefore(closes));
    if (serverSaysJoin || inWindow) {
      if (e != null && !at.isBefore(e)) {
        // Past the class end, joining still open: the overtime buffer.
        return make(SessionPhase.overtime,
            classStart: s, classEnd: e, closes: closes, classNo: classNo, check: true, next: closes, extended: extended);
      }
      final started = !at.isBefore(s);
      return make(SessionPhase.joinOpen,
          classStart: s,
          classEnd: e,
          closes: closes,
          classNo: classNo,
          check: check || started,
          next: started ? e : s,
          extended: extended);
    }
    final countdownFrom = opens.subtract(kJoinCountdownWindow);
    if (!at.isBefore(countdownFrom)) {
      return make(SessionPhase.opensSoon,
          classStart: s, classEnd: e, closes: closes, classNo: classNo, check: check, next: opens, extended: extended);
    }
    final phase = repeating && (classNo ?? 1) > 1 ? SessionPhase.betweenClasses : SessionPhase.upcoming;
    return make(phase,
        classStart: s, classEnd: e, closes: closes, classNo: classNo, check: check, next: countdownFrom, extended: extended);
  }

  if (status == 'cancelled' || status == 'canceled') {
    return make(SessionPhase.cancelled, classStart: start, classEnd: end, classNo: number);
  }
  if (status == 'completed' || status == 'ended') {
    return make(repeating ? SessionPhase.seriesCompleted : SessionPhase.completed,
        classStart: start, classEnd: end, classNo: number);
  }

  // Safety net: one non-repeating "session" for a whole programme.
  final programme =
      !repeating && (session.durationMinutes > kLongestClassMinutes || spanMinutes > kLongestClassMinutes);
  if (programme) {
    if (end != null && !at.isBefore(end)) {
      return make(SessionPhase.completed, classStart: start, classEnd: end, check: true);
    }
    return make(SessionPhase.programme, classStart: start, classEnd: end, next: end);
  }

  final closes = closesOf(start, end);
  final hasExtension = extendedUntil != null;

  if (status == 'live') {
    // A live said during the buffer (or for an extended class) holds until
    // joining closes; one said before the class end holds until that end.
    final saidInBuffer = fetched != null && end != null && !fetched.isBefore(end);
    final liveUntil = saidInBuffer ? (closes ?? end) : end;
    if (liveUntil == null || at.isBefore(liveUntil.add(_liveGrace)) || fresh) {
      return make(SessionPhase.live,
          classStart: start,
          classEnd: end,
          closes: closes,
          classNo: number,
          next: liveUntil?.add(_liveGrace),
          extended: hasExtension);
    }
    // An old live: treated as not live below, and the server is asked.
  }

  final serverSaysJoin = session.canJoinNow == true && (fresh || closes == null || at.isBefore(closes));
  final windowOver = closes != null && !at.isBefore(closes);

  if (windowOver && !serverSaysJoin) {
    // The class in this payload is over and the server has not said what is
    // next yet: ask it, and meanwhile show the next class from the repeat.
    if (!repeating) {
      return make(SessionPhase.completed, classStart: start, classEnd: end, check: true);
    }
    final upcoming = nextWeeklyClass(session.repeat!, after: at);
    if (upcoming != null && (seriesEnd == null || !upcoming.start.isAfter(seriesEnd))) {
      final nextNo = number != null ? (total != null && number >= total ? total : number + 1) : null;
      return notLive(upcoming.start, upcoming.end, closesOf(upcoming.start, upcoming.end, useServer: false),
          classNo: nextNo, check: true);
    }
    if (seriesEnd != null && at.isBefore(seriesEnd)) {
      return make(SessionPhase.betweenClasses, check: true, next: seriesEnd);
    }
    return make(SessionPhase.seriesCompleted, classStart: start, classEnd: end, classNo: number, check: true);
  }

  if (start == null) {
    // No class time at all (bad data): nothing to count down to. Joining
    // only if the server says so.
    return make(serverSaysJoin ? SessionPhase.joinOpen : SessionPhase.upcoming, classNo: number);
  }
  return notLive(start, end, closes,
      classNo: number, serverSaysJoin: serverSaysJoin, check: status == 'live', extended: hasExtension);
}

/// The next class of a weekly repeat that has not ended by [after], or null.
/// Classes are on [SessionRepeat.days] (0 = Sunday) from start_time to
/// end_time in IST (an end at or before the start ends the next day), between
/// starts_on and ends_on.
({DateTime start, DateTime end})? nextWeeklyClass(SessionRepeat repeat, {required DateTime after}) {
  final startMin = _minutesOfDay(repeat.startTime);
  final endMin = _minutesOfDay(repeat.endTime);
  if (startMin == null || endMin == null || repeat.days.isEmpty) return null;
  var length = endMin - startMin;
  if (length <= 0) length += 24 * 60;
  final firstDay = _istDay(repeat.startsOn);
  final lastDay = _istDay(repeat.endsOn);
  final istNow = toIst(after);
  // From yesterday: a class that started yesterday may cross midnight.
  var day = DateTime.utc(istNow.year, istNow.month, istNow.day).subtract(const Duration(days: 1));
  if (firstDay != null && firstDay.isAfter(day)) day = firstDay;
  for (var i = 0; i < 9; i++, day = day.add(const Duration(days: 1))) {
    if (lastDay != null && day.isAfter(lastDay)) return null;
    if (!repeat.days.contains(day.weekday % 7)) continue;
    final start = day.add(Duration(minutes: startMin)).subtract(_istOffset);
    final end = start.add(Duration(minutes: length));
    if (end.isAfter(after)) return (start: start, end: end);
  }
  return null;
}

/// "Every Wednesday, 7:00 PM to 9:00 PM" from a repeat, when the server did
/// not send its own label. Null when the repeat lacks days or times.
String? weeklyScheduleLabel(SessionRepeat? repeat) {
  if (repeat == null || !repeat.weekly || repeat.days.isEmpty) return null;
  final startMin = _minutesOfDay(repeat.startTime);
  final endMin = _minutesOfDay(repeat.endTime);
  if (startMin == null || endMin == null) return null;
  const names = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
  // Monday first, the way a week is read in India.
  final ordered = [...repeat.days]..sort((a, b) => ((a + 6) % 7).compareTo((b + 6) % 7));
  final dayNames = ordered.map((d) => names[d]).toList();
  final days = dayNames.length == 7
      ? 'day'
      : dayNames.length == 1
          ? dayNames.first
          : '${dayNames.sublist(0, dayNames.length - 1).join(', ')} and ${dayNames.last}';
  return 'Every $days, ${_clock(startMin)} to ${_clock(endMin)}';
}

/// "May run until 10:00 PM" from a repeat with overtime, when the server did
/// not send its own label. Null without overtime.
String? overtimeLabelFor(SessionRepeat? repeat) {
  final extra = repeat?.overtimeMinutes ?? 0;
  final endMin = _minutesOfDay(repeat?.endTime);
  if (repeat == null || !repeat.weekly || extra <= 0 || endMin == null) return null;
  return 'May run until ${_clock((endMin + extra) % (24 * 60))}';
}

// ---------------------------------------------------------------------------
// Formatting (IST)
// ---------------------------------------------------------------------------

/// A class length a person reads: "45 min", "1 hour", "3 hours",
/// "1 hr 30 min". Very long spans read in days ("58 days 3 hr"). Empty for 0
/// or less. Never raw minutes past an hour.
String formatClassDuration(int minutes) {
  if (minutes <= 0) return '';
  final days = minutes ~/ (24 * 60);
  final hours = (minutes % (24 * 60)) ~/ 60;
  final mins = minutes % 60;
  if (days > 0) {
    final d = days == 1 ? '1 day' : '$days days';
    return hours > 0 ? '$d $hours hr' : d;
  }
  if (hours == 0) return '$mins min';
  if (mins == 0) return hours == 1 ? '1 hour' : '$hours hours';
  return '$hours hr $mins min';
}

/// A countdown in whole minutes, rounded up: "1 min", "42 min", "1 hr 5 min".
String formatCountdown(Duration d) {
  final minutes = d.isNegative ? 0 : (d.inSeconds + 59) ~/ 60;
  if (minutes <= 1) return '1 min';
  if (minutes < 60) return '$minutes min';
  return formatClassDuration(minutes);
}

/// "7:00 PM IST".
String istClock(DateTime t) => '${formatIstTime(t)} IST';

/// "Wed 3 Dec", with the year when it is not this year in India.
String istDayDate(DateTime t, {DateTime? now}) {
  final ist = toIst(t);
  final thisYear = toIst(now ?? ServerClock.now()).year;
  return DateFormat(ist.year == thisYear ? 'EEE d MMM' : 'EEE d MMM yyyy').format(ist);
}

/// "Today, 7:00 PM IST", "Tomorrow, 7:00 PM IST", "Yesterday, 7:00 PM IST"
/// or "Wed 3 Dec, 7:00 PM IST" (with the year when it is not this year).
String istWhen(DateTime t, {DateTime? now}) {
  final reference = now ?? ServerClock.now();
  final String day;
  if (isSameIstDay(t, reference)) {
    day = 'Today';
  } else if (isSameIstDay(t, reference.add(const Duration(days: 1)))) {
    day = 'Tomorrow';
  } else if (isSameIstDay(t, reference.subtract(const Duration(days: 1)))) {
    day = 'Yesterday';
  } else {
    day = istDayDate(t, now: reference);
  }
  return '$day, ${istClock(t)}';
}

int? _minutesOfDay(String? hhmm) {
  if (hhmm == null) return null;
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(hhmm.trim());
  if (m == null) return null;
  final h = int.parse(m.group(1)!);
  final min = int.parse(m.group(2)!);
  if (h > 23 || min > 59) return null;
  return h * 60 + min;
}

DateTime? _istDay(String? ymd) {
  if (ymd == null) return null;
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(ymd.trim());
  if (m == null) return null;
  return DateTime.utc(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
}

String _clock(int minutesOfDay) =>
    DateFormat('h:mm a').format(DateTime.utc(2000, 1, 1, minutesOfDay ~/ 60, minutesOfDay % 60));

// ---------------------------------------------------------------------------
// ?join=1
// ---------------------------------------------------------------------------

enum AutoJoinStep {
  /// Not asked for, or already handled.
  none,

  /// Asked for; the session or the student's access is still loading.
  wait,

  /// Start the join flow now (returned once).
  join,

  /// Asked for, but the student cannot join now: show why.
  explain,
}

/// Decides, once, whether a session page opened with `?join=1` starts joining.
///
/// [next] returns [AutoJoinStep.join] or [AutoJoinStep.explain] at most once
/// per page: rebuilds, app resumes, coming back from the meeting and a
/// re-created screen state on the same route all get [AutoJoinStep.none]
/// afterwards. [route] is the page's route object (a new push is a new
/// route, so tapping Join now on Home again joins again).
class AutoJoinGate {
  AutoJoinGate({required this.requested, Object? route}) : _route = route;

  final bool requested;
  final Object? _route;
  bool _handled = false;

  static final Expando<bool> _usedRoutes = Expando<bool>('AutoJoinGate');

  bool get handled => _handled;

  AutoJoinStep next({required bool ready, required bool canJoinNow}) {
    if (!requested || _handled) return AutoJoinStep.none;
    final route = _route;
    if (route != null && _usedRoutes[route] == true) {
      _handled = true;
      return AutoJoinStep.none;
    }
    if (!ready) return AutoJoinStep.wait;
    _handled = true;
    if (route != null) _usedRoutes[route] = true;
    return canJoinNow ? AutoJoinStep.join : AutoJoinStep.explain;
  }
}
