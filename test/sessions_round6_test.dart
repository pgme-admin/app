// Round 6: weekly live sessions with an overtime buffer, the one session state
// function, IST formatting, the old-backend safety net and the ?join=1 gate.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/models/live_session_model.dart';
import 'package:pgme/features/sessions/server_clock.dart';
import 'package:pgme/features/sessions/session_schedule.dart';
import 'package:pgme/features/sessions/widgets/session_timing_widgets.dart';

/// An IST wall-clock time as a UTC instant.
DateTime ist(int y, int m, int d, int h, [int min = 0, int s = 0]) =>
    DateTime.utc(y, m, d, h, min, s).subtract(const Duration(hours: 5, minutes: 30));

String iso(DateTime t) => t.toUtc().toIso8601String();

/// The old backend's payload: one plain session, nothing from round 6.
Map<String, dynamic> oldPayload({
  String status = 'scheduled',
  required DateTime start,
  required DateTime end,
  int? duration,
}) =>
    {
      'session_id': 's1',
      'title': 'Paediatrics live',
      'scheduled_start_time': iso(start),
      'scheduled_end_time': iso(end),
      'duration_minutes': duration ?? end.difference(start).inMinutes,
      'platform': 'zoom',
      'status': status,
      'price': 0,
      'is_free': true,
    };

/// The round 6 payload for "TECOM Special Live Sessions": every Wednesday
/// 7:00 to 9:00 PM IST with 60 minutes of overtime, 18 Nov 2026 to 13 Jan 2027
/// (9 classes). [classStart] is the class the server picked.
Map<String, dynamic> weeklyPayload({
  String status = 'scheduled',
  DateTime? classStart,
  int classNumber = 3,
  bool? canJoinNow,
  bool withJoinCloses = true,
  int overtime = 60,
}) {
  final start = classStart ?? ist(2026, 12, 2, 19);
  final end = start.add(const Duration(hours: 2));
  return {
    ...oldPayload(status: status, start: start, end: end, duration: 120),
    'title': 'TECOM Special Live Sessions',
    'repeat': {
      'weekly': true,
      'days': [3],
      'start_time': '19:00',
      'end_time': '21:00',
      'starts_on': '2026-11-18',
      'ends_on': '2027-01-13',
      'overtime_minutes': overtime,
    },
    'series_start_time': iso(ist(2026, 11, 18, 19)),
    'series_end_time': iso(ist(2027, 1, 13, 21)),
    'class_number': classNumber,
    'classes_total': 9,
    'schedule_label': 'Every Wednesday, 7:00 PM to 9:00 PM',
    if (overtime > 0) 'overtime_label': 'May run until 10:00 PM',
    if (canJoinNow != null) 'can_join_now': canJoinNow,
    if (withJoinCloses) 'join_closes_at': iso(end.add(Duration(minutes: overtime))),
  };
}

LiveSessionModel m(Map<String, dynamic> json) => LiveSessionModel.fromJson(json);

void main() {
  setUp(ServerClock.reset);

  group('model parsing', () {
    test('an old payload parses exactly as before, with every new field null', () {
      final s = m(oldPayload(start: ist(2026, 12, 1, 15), end: ist(2026, 12, 1, 17)));
      expect(s.sessionId, 's1');
      expect(s.durationMinutes, 120);
      expect(s.status, 'scheduled');
      expect(s.accessMode, 'everyone');
      expect(s.repeat, isNull);
      expect(s.isRepeating, isFalse);
      expect(s.seriesStartTime, isNull);
      expect(s.seriesEndTime, isNull);
      expect(s.classNumber, isNull);
      expect(s.classesTotal, isNull);
      expect(s.scheduleLabel, isNull);
      expect(s.overtimeLabel, isNull);
      expect(s.canJoinNow, isNull);
      expect(s.joinClosesAt, isNull);
      expect(s.classExtendedUntil, isNull);
    });

    test('a weekly payload parses every round 6 field', () {
      final s = m(weeklyPayload(canJoinNow: false));
      expect(s.isRepeating, isTrue);
      expect(s.repeat!.days, [3]);
      expect(s.repeat!.startTime, '19:00');
      expect(s.repeat!.endTime, '21:00');
      expect(s.repeat!.startsOn, '2026-11-18');
      expect(s.repeat!.endsOn, '2027-01-13');
      expect(s.repeat!.overtimeMinutes, 60);
      expect(s.classNumber, 3);
      expect(s.classesTotal, 9);
      expect(s.scheduleLabel, 'Every Wednesday, 7:00 PM to 9:00 PM');
      expect(s.overtimeLabel, 'May run until 10:00 PM');
      expect(s.canJoinNow, isFalse);
      expect(parseDate(s.joinClosesAt), ist(2026, 12, 2, 22));
      expect(parseDate(s.seriesEndTime), ist(2027, 1, 13, 21));
    });

    test('odd values become null instead of crashing the list', () {
      final json = weeklyPayload()
        ..['repeat'] = {
          'weekly': 'yes',
          'days': [3, '5', 9, -1, 'x', 3.0, null],
          'start_time': '',
          'overtime_minutes': 'lots',
        }
        ..['class_number'] = '4'
        ..['classes_total'] = 'nine'
        ..['schedule_label'] = '   '
        ..['can_join_now'] = 'true'
        ..['join_closes_at'] = 42
        ..['class_extended_until'] = null;
      final s = m(json);
      expect(s.repeat!.weekly, isFalse, reason: 'only a real true repeats');
      expect(s.isRepeating, isFalse);
      expect(s.repeat!.days, [3, 5]);
      expect(s.repeat!.startTime, isNull);
      expect(s.repeat!.overtimeMinutes, isNull);
      expect(s.classNumber, 4);
      expect(s.classesTotal, isNull);
      expect(s.scheduleLabel, isNull);
      expect(s.canJoinNow, isNull);
      expect(s.joinClosesAt, isNull);
    });

    test('repeat that is not an object is no repeat', () {
      for (final odd in ['weekly', 1, true, <dynamic>[]]) {
        final s = m(weeklyPayload()..['repeat'] = odd);
        expect(s.repeat, isNull);
        expect(s.isRepeating, isFalse);
      }
    });

    test('toJson round-trips the new fields and copyWith keeps them', () {
      final s = m(weeklyPayload(canJoinNow: true));
      final again = m(s.toJson());
      expect(again.isRepeating, isTrue);
      expect(again.repeat!.overtimeMinutes, 60);
      expect(again.classNumber, 3);
      expect(again.canJoinNow, isTrue);
      expect(again.scheduleLabel, s.scheduleLabel);
      final copy = s.copyWith(title: 'x');
      expect(copy.repeat, same(s.repeat));
      expect(copy.classesTotal, 9);
      expect(copy.joinClosesAt, s.joinClosesAt);
    });
  });

  group('formatting', () {
    test('class length reads as hours, never raw minutes', () {
      expect(formatClassDuration(0), '');
      expect(formatClassDuration(-5), '');
      expect(formatClassDuration(45), '45 min');
      expect(formatClassDuration(60), '1 hour');
      expect(formatClassDuration(90), '1 hr 30 min');
      expect(formatClassDuration(120), '2 hours');
      expect(formatClassDuration(180), '3 hours');
      expect(formatClassDuration(83700), '58 days 3 hr');
    });

    test('countdowns round up to whole minutes', () {
      expect(formatCountdown(const Duration(seconds: 5)), '1 min');
      expect(formatCountdown(const Duration(minutes: 8, seconds: 1)), '9 min');
      expect(formatCountdown(const Duration(minutes: 42)), '42 min');
      expect(formatCountdown(const Duration(minutes: 65)), '1 hr 5 min');
      expect(formatCountdown(const Duration(seconds: -3)), '1 min');
    });

    test('times are India time with IST, whatever the phone is set to', () {
      final seven = ist(2026, 12, 2, 19);
      expect(istClock(seven), '7:00 PM IST');
      // The same instant given as a phone-local time reads the same.
      expect(istClock(seven.toLocal()), '7:00 PM IST');
      final sat = ist(2026, 11, 28, 10);
      expect(istWhen(seven, now: sat), 'Wed 2 Dec, 7:00 PM IST');
      expect(istWhen(seven, now: ist(2026, 12, 2, 9)), 'Today, 7:00 PM IST');
      expect(istWhen(seven, now: ist(2026, 12, 1, 23, 59)), 'Tomorrow, 7:00 PM IST');
      expect(istWhen(ist(2027, 1, 13, 19), now: sat), 'Wed 13 Jan 2027, 7:00 PM IST');
      // 1:00 AM IST on Thursday is still Wednesday in UTC: the IST day wins.
      expect(istDayDate(ist(2026, 12, 3, 1), now: sat), 'Thu 3 Dec');
    });

    test('schedule and overtime labels from the repeat', () {
      final r = m(weeklyPayload()).repeat;
      expect(weeklyScheduleLabel(r), 'Every Wednesday, 7:00 PM to 9:00 PM');
      expect(overtimeLabelFor(r), 'May run until 10:00 PM');
      expect(
          weeklyScheduleLabel(const SessionRepeat(weekly: true, days: [5, 1, 3], startTime: '07:30', endTime: '09:00')),
          'Every Monday, Wednesday and Friday, 7:30 AM to 9:00 AM');
      expect(weeklyScheduleLabel(const SessionRepeat(weekly: true, days: [0, 6], startTime: '18:00', endTime: '19:00')),
          'Every Saturday and Sunday, 6:00 PM to 7:00 PM');
      expect(overtimeLabelFor(const SessionRepeat(weekly: true, days: [3], startTime: '19:00', endTime: '21:00')),
          isNull);
      expect(weeklyScheduleLabel(null), isNull);
    });

    test('the next weekly class, in IST', () {
      final r = m(weeklyPayload()).repeat!;
      // Saturday 28 Nov -> Wednesday 2 Dec, 7 to 9 PM IST.
      final next = nextWeeklyClass(r, after: ist(2026, 11, 28, 10))!;
      expect(next.start, ist(2026, 12, 2, 19));
      expect(next.end, ist(2026, 12, 2, 21));
      // During a class it is that class.
      expect(nextWeeklyClass(r, after: ist(2026, 12, 2, 20))!.start, ist(2026, 12, 2, 19));
      // Just after it ends: the following Wednesday.
      expect(nextWeeklyClass(r, after: ist(2026, 12, 2, 21))!.start, ist(2026, 12, 9, 19));
      // After the last class: none.
      expect(nextWeeklyClass(r, after: ist(2027, 1, 13, 21, 1)), isNull);
      // Before the series starts: the first class.
      expect(nextWeeklyClass(r, after: ist(2026, 11, 1, 10))!.start, ist(2026, 11, 18, 19));
      // A class that crosses midnight (Wednesday 11 PM to 1 AM).
      const late = SessionRepeat(weekly: true, days: [3], startTime: '23:00', endTime: '01:00');
      final l = nextWeeklyClass(late, after: ist(2026, 12, 3, 0, 30))!;
      expect(l.start, ist(2026, 12, 2, 23));
      expect(l.end, ist(2026, 12, 3, 1));
    });
  });

  group('state function: weekly class with overtime (new backend)', () {
    SessionTiming at(DateTime now, {Map<String, dynamic>? json, DateTime? fetchedAt}) =>
        sessionTiming(m(json ?? weeklyPayload()), now: now, fetchedAt: fetchedAt);

    test('days before: between classes, the next class and its number', () {
      final t = at(ist(2026, 11, 28, 10));
      expect(t.phase, SessionPhase.betweenClasses);
      expect(t.canJoin, isFalse);
      expect(t.showsLiveBeam, isFalse);
      expect(t.cardLine, 'Next class: Wed 2 Dec, 7:00 PM IST');
      expect(t.scheduleText, 'Every Wednesday, 7:00 PM to 9:00 PM IST');
      expect(t.overtimeText, 'May run until 10:00 PM IST');
      expect(t.classCountText, 'Class 3 of 9');
      expect(t.durationText, '2 hours');
      expect(t.dateRangeText, '18 Nov 2026 – 13 Jan 2027');
      expect(t.joinLabel, 'Join opens Wed 2 Dec');
      expect(t.badgeText, 'Upcoming');
      expect(t.joinReason, contains('No class is on right now. Next class: Wed 2 Dec, 7:00 PM IST.'));
    });

    test('the first class is "upcoming", not "between classes"', () {
      final t = at(ist(2026, 11, 16, 10), json: weeklyPayload(classStart: ist(2026, 11, 18, 19), classNumber: 1));
      expect(t.phase, SessionPhase.upcoming);
      expect(t.classCountText, 'Class 1 of 9');
    });

    test('within the hour before joining opens: a countdown', () {
      final t = at(ist(2026, 12, 2, 18, 20));
      expect(t.phase, SessionPhase.opensSoon);
      expect(t.canJoin, isFalse);
      expect(t.joinLabel, 'Join opens in 30 min');
      expect(t.badgeText, 'Starts in 40 min');
      expect(t.isCountingDown, isTrue);
    });

    test('9 minutes before: Join now, no beam', () {
      final t = at(ist(2026, 12, 2, 18, 51));
      expect(t.phase, SessionPhase.joinOpen);
      expect(t.canJoin, isTrue);
      expect(t.showsLiveBeam, isFalse);
      expect(t.joinLabel, 'Join now');
      expect(t.badgeText, 'Starts in 9 min');
      expect(t.cardLine, 'Starts in 9 min, 7:00 PM IST');
    });

    test('the 10-minute boundary, to the second', () {
      expect(at(ist(2026, 12, 2, 18, 49, 59)).canJoin, isFalse);
      expect(at(ist(2026, 12, 2, 18, 50)).canJoin, isTrue);
    });

    test('class time, server still says scheduled: join open, no beam, ask the server', () {
      final t = at(ist(2026, 12, 2, 19, 1));
      expect(t.phase, SessionPhase.joinOpen);
      expect(t.canJoin, isTrue);
      expect(t.showsLiveBeam, isFalse);
      expect(t.needsServerCheck, isTrue);
      expect(t.cardLine, 'Started at 7:00 PM IST');
    });

    test('live: the beam and "Live now, until 9:00 PM IST"', () {
      final t = at(ist(2026, 12, 2, 19, 30), json: weeklyPayload(status: 'live'));
      expect(t.phase, SessionPhase.live);
      expect(t.showsLiveBeam, isTrue);
      expect(t.canJoin, isTrue);
      expect(t.isRunningOver, isFalse);
      expect(t.cardLine, 'Live now, until 9:00 PM IST');
      expect(t.classTimeText, 'Now, until 9:00 PM IST');
    });

    test('buffer without a live signal: "Class may be running over time", Join now, no beam', () {
      final t = at(ist(2026, 12, 2, 21, 20),
          json: weeklyPayload(canJoinNow: true), fetchedAt: ist(2026, 12, 2, 21, 19));
      expect(t.phase, SessionPhase.overtime);
      expect(t.canJoin, isTrue);
      expect(t.showsLiveBeam, isFalse);
      expect(t.cardLine, 'Class may be running over time');
      expect(t.joinLabel, 'Join now');
      expect(t.badgeText, 'Overtime');
      expect(t.joinReason, 'The class was due to end at 9:00 PM IST and may be running over time. '
          'You can join until 10:00 PM IST.');
      expect(t.needsServerCheck, isTrue, reason: 'the class may go live (Zoom) during the buffer');
    });

    test('buffer is joinable on the clock even without can_join_now (stale payload)', () {
      final t = at(ist(2026, 12, 2, 21, 30));
      expect(t.phase, SessionPhase.overtime);
      expect(t.canJoin, isTrue);
      expect(t.showsLiveBeam, isFalse);
    });

    test('buffer with the Zoom live signal: the beam and "Running over time, ends 10:00 PM IST"', () {
      final t = at(ist(2026, 12, 2, 21, 30),
          json: weeklyPayload(status: 'live', canJoinNow: true), fetchedAt: ist(2026, 12, 2, 21, 10));
      expect(t.phase, SessionPhase.live);
      expect(t.showsLiveBeam, isTrue);
      expect(t.isRunningOver, isTrue);
      expect(t.cardLine, 'Running over time, ends 10:00 PM IST');
      expect(t.joinReason, 'The class is running over time and ends at 10:00 PM IST.');
    });

    test('a live said before the end does not carry the beam into the buffer', () {
      final t = at(ist(2026, 12, 2, 21, 5),
          json: weeklyPayload(status: 'live'), fetchedAt: ist(2026, 12, 2, 20, 30));
      expect(t.phase, SessionPhase.overtime);
      expect(t.showsLiveBeam, isFalse);
      expect(t.canJoin, isTrue);
      expect(t.needsServerCheck, isTrue);
    });

    test('the buffer polls the server every two minutes, not every tick', () {
      final a = at(ist(2026, 12, 2, 21, 20, 10));
      final b = at(ist(2026, 12, 2, 21, 21, 50));
      final c = at(ist(2026, 12, 2, 21, 22, 10));
      expect(a.serverCheckKey, b.serverCheckKey);
      expect(a.serverCheckKey, isNot(c.serverCheckKey));
    });

    test('a fresh can_join_now: true is believed a little past join_closes_at', () {
      final t = at(ist(2026, 12, 2, 22, 0, 30),
          json: weeklyPayload(canJoinNow: true), fetchedAt: ist(2026, 12, 2, 21, 59, 50));
      expect(t.canJoin, isTrue);
    });

    test('after joining closes: the next class from the repeat, and ask the server', () {
      final t = at(ist(2026, 12, 2, 22, 5),
          json: weeklyPayload(canJoinNow: true), fetchedAt: ist(2026, 12, 2, 21, 50));
      expect(t.canJoin, isFalse);
      expect(t.phase, SessionPhase.betweenClasses);
      expect(t.classStart, ist(2026, 12, 9, 19));
      expect(t.classCountText, 'Class 4 of 9');
      expect(t.needsServerCheck, isTrue);
      expect(t.cardLine, 'Next class: Wed 9 Dec, 7:00 PM IST');
    });

    test('can_join_now: true opens joining even when the phone clock is behind', () {
      final t = at(ist(2026, 12, 2, 18, 0),
          json: weeklyPayload(canJoinNow: true), fetchedAt: ist(2026, 12, 2, 17, 59, 30));
      expect(t.canJoin, isTrue);
      expect(t.showsLiveBeam, isFalse);
    });

    test('the server-built schedule label already naming IST is not doubled', () {
      final json = weeklyPayload()..['schedule_label'] = 'Every Wednesday, 7:00 PM to 9:00 PM IST';
      expect(at(ist(2026, 11, 28, 10), json: json).scheduleText, 'Every Wednesday, 7:00 PM to 9:00 PM IST');
    });

    test('no schedule_label from the server: built from the repeat', () {
      final json = weeklyPayload()
        ..remove('schedule_label')
        ..remove('overtime_label');
      final t = at(ist(2026, 11, 28, 10), json: json);
      expect(t.scheduleText, 'Every Wednesday, 7:00 PM to 9:00 PM IST');
      expect(t.overtimeText, 'May run until 10:00 PM IST');
    });

    test('series completed', () {
      final done = at(ist(2027, 1, 20, 10),
          json: weeklyPayload(status: 'completed', classStart: ist(2027, 1, 13, 19), classNumber: 9));
      expect(done.phase, SessionPhase.seriesCompleted);
      expect(done.canJoin, isFalse);
      expect(done.isOver, isTrue);
      expect(done.joinLabel, 'Series completed');
      expect(done.cardLine, 'Series completed: all 9 classes are over');
      // A stale payload for the last class, after the series end: completed too.
      final stale = at(ist(2027, 1, 13, 22, 30),
          json: weeklyPayload(classStart: ist(2027, 1, 13, 19), classNumber: 9));
      expect(stale.phase, SessionPhase.seriesCompleted);
      expect(stale.needsServerCheck, isTrue);
    });

    test('cancelled', () {
      final t = at(ist(2026, 12, 2, 19, 30), json: weeklyPayload(status: 'cancelled'));
      expect(t.phase, SessionPhase.cancelled);
      expect(t.canJoin, isFalse);
      expect(t.showsLiveBeam, isFalse);
      expect(t.isOver, isTrue);
      expect(t.joinLabel, 'Session cancelled');
    });

    test('the phone time zone does not matter: the same instant, the same state', () {
      final utc = ist(2026, 12, 2, 18, 51);
      expect(at(utc).signature, at(utc.toLocal()).signature);
    });
  });

  group('state function: old backend', () {
    test('a normal session behaves as before: upcoming, join 10 min before, live, ended', () {
      final start = ist(2026, 12, 1, 15);
      final end = ist(2026, 12, 1, 17);
      final json = oldPayload(start: start, end: end);
      expect(sessionTiming(m(json), now: ist(2026, 11, 29, 10)).phase, SessionPhase.upcoming);
      final before = sessionTiming(m(json), now: ist(2026, 12, 1, 14, 51));
      expect(before.canJoin, isTrue);
      expect(before.showsLiveBeam, isFalse);
      final live = sessionTiming(m(oldPayload(status: 'live', start: start, end: end)), now: ist(2026, 12, 1, 16));
      expect(live.showsLiveBeam, isTrue);
      expect(live.cardLine, 'Live now, until 5:00 PM IST');
      expect(live.durationText, '2 hours');
      expect(live.scheduleText, isNull);
      expect(live.classCountText, isNull);
      expect(live.overtimeText, isNull);
      // No buffer on an old backend: joining closes at the end.
      final after = sessionTiming(m(oldPayload(status: 'live', start: start, end: end)),
          now: ist(2026, 12, 1, 17, 2), fetchedAt: ist(2026, 12, 1, 16, 50));
      expect(after.phase, SessionPhase.completed);
      expect(after.canJoin, isFalse);
      expect(after.needsServerCheck, isTrue);
    });

    test('a fresh "live" wins over a wrong phone clock', () {
      final json = oldPayload(status: 'live', start: ist(2026, 12, 1, 15), end: ist(2026, 12, 1, 17));
      // Phone two days ahead, payload just fetched: still live.
      final t = sessionTiming(m(json), now: ist(2026, 12, 3, 16), fetchedAt: ist(2026, 12, 3, 15, 59));
      expect(t.showsLiveBeam, isTrue);
    });

    test('safety net: one 58-day "session" the server calls live shows no beam, no LIVE, no Join', () {
      final json = oldPayload(
          status: 'live', start: ist(2026, 11, 18, 19), end: ist(2027, 1, 13, 22), duration: 83700);
      final t = sessionTiming(m(json), now: ist(2026, 11, 28, 14), fetchedAt: ist(2026, 11, 28, 14));
      expect(t.phase, SessionPhase.programme);
      expect(t.showsLiveBeam, isFalse);
      expect(t.canJoin, isFalse);
      expect(t.badgeText, 'Scheduled');
      expect(t.cardLine, '18 Nov 2026 – 13 Jan 2027');
      expect(t.dateRangeText, '18 Nov 2026 – 13 Jan 2027');
      expect(t.durationText, '', reason: 'never "83700 minutes"');
      expect(t.joinLabel, 'Join not available');
      expect(t.badgeText.toUpperCase(), isNot(contains('LIVE')));
    });

    test('safety net also before it starts, after it ends, and when only the span is long', () {
      final json = oldPayload(start: ist(2026, 11, 18, 19), end: ist(2027, 1, 13, 22), duration: 83700);
      expect(sessionTiming(m(json), now: ist(2026, 11, 18, 18, 55)).phase, SessionPhase.programme);
      expect(sessionTiming(m(json), now: ist(2026, 11, 18, 18, 55)).canJoin, isFalse);
      final over = sessionTiming(m(json), now: ist(2027, 1, 14, 10));
      expect(over.phase, SessionPhase.completed);
      expect(over.cardLine, 'Ended. Ran 18 Nov 2026 – 13 Jan 2027');
      // duration_minutes says 180 but the span is 58 days: still a programme.
      final span = oldPayload(status: 'live', start: ist(2026, 11, 18, 19), end: ist(2027, 1, 13, 22), duration: 180);
      expect(sessionTiming(m(span), now: ist(2026, 11, 28, 14)).phase, SessionPhase.programme);
      // 12 hours exactly is still one class; a minute more is not.
      final twelve = oldPayload(status: 'live', start: ist(2026, 12, 1, 8), end: ist(2026, 12, 1, 20));
      expect(sessionTiming(m(twelve), now: ist(2026, 12, 1, 9)).showsLiveBeam, isTrue);
      final more = oldPayload(status: 'live', start: ist(2026, 12, 1, 8), end: ist(2026, 12, 1, 20, 1));
      expect(sessionTiming(m(more), now: ist(2026, 12, 1, 9)).showsLiveBeam, isFalse);
    });

    test('the safety net still applies on the new backend (repeat: null), even with can_join_now', () {
      final json = oldPayload(status: 'live', start: ist(2026, 11, 18, 19), end: ist(2027, 1, 13, 22), duration: 83700)
        ..['repeat'] = null
        ..['can_join_now'] = true;
      final t = sessionTiming(m(json), now: ist(2026, 11, 28, 14), fetchedAt: ist(2026, 11, 28, 14));
      expect(t.phase, SessionPhase.programme);
      expect(t.canJoin, isFalse);
    });

    test('bad data: no start time, end before start', () {
      final noStart = oldPayload(start: ist(2026, 12, 1, 15), end: ist(2026, 12, 1, 17))
        ..['scheduled_start_time'] = 'soon';
      final t = sessionTiming(m(noStart), now: ist(2026, 12, 1, 15));
      expect(t.phase, SessionPhase.upcoming);
      expect(t.canJoin, isFalse);
      expect(t.cardLine, 'Time to be confirmed');
      final backwards = oldPayload(start: ist(2026, 12, 1, 15), end: ist(2026, 12, 1, 14), duration: 90);
      final b = sessionTiming(m(backwards), now: ist(2026, 12, 1, 15, 30));
      expect(b.classEnd, ist(2026, 12, 1, 16, 30), reason: 'the end comes from the duration');
      expect(b.canJoin, isTrue);
    });
  });

  group('server clock', () {
    test('a phone clock off by a minute or more is corrected; less is ignored', () {
      final phone = DateTime.utc(2026, 12, 2, 13, 0);
      ServerClock.record(phone.add(const Duration(hours: 2)), receivedAt: phone);
      expect(ServerClock.offset, const Duration(hours: 2));
      ServerClock.record(phone.add(const Duration(seconds: 20)), receivedAt: phone);
      expect(ServerClock.offset, Duration.zero);
      ServerClock.record(phone.subtract(const Duration(minutes: 3)), receivedAt: phone);
      expect(ServerClock.offset, const Duration(minutes: -3));
    });

    test('reads the HTTP Date header and ignores a bad one', () {
      final phone = DateTime.utc(2026, 12, 2, 13, 0);
      ServerClock.recordHttpDate('Wed, 02 Dec 2026 15:00:00 GMT', receivedAt: phone);
      expect(ServerClock.offset, const Duration(hours: 2));
      ServerClock.recordHttpDate('not a date', receivedAt: phone);
      ServerClock.recordHttpDate(null, receivedAt: phone);
      expect(ServerClock.offset, const Duration(hours: 2));
    });

    test('a CloudFront cache hit is ignored and Age is added to Date', () {
      final phone = DateTime.utc(2026, 12, 2, 13, 0);
      // Cached copy first fetched 3 hours ago: must not drag the clock back.
      ServerClock.recordHttpDate('Wed, 02 Dec 2026 10:00:00 GMT',
          receivedAt: phone, cacheStatus: 'Hit from cloudfront', age: '10800');
      expect(ServerClock.offset, Duration.zero);
      ServerClock.recordHttpDate('Wed, 02 Dec 2026 10:00:00 GMT',
          receivedAt: phone, cacheStatus: 'RefreshHit from cloudfront');
      expect(ServerClock.offset, Duration.zero);
      // A shared cache that still says Age: Date + Age is the real time.
      ServerClock.recordHttpDate('Wed, 02 Dec 2026 12:00:00 GMT',
          receivedAt: phone, age: '3600');
      expect(ServerClock.offset, Duration.zero);
      // A miss is a fresh origin answer and counts.
      ServerClock.recordHttpDate('Wed, 02 Dec 2026 15:00:00 GMT',
          receivedAt: phone, cacheStatus: 'Miss from cloudfront', age: '0');
      expect(ServerClock.offset, const Duration(hours: 2));
    });
  });

  group('?join=1 gate', () {
    test('fires once: waits for access, then joins, then never again', () {
      final gate = AutoJoinGate(requested: true, route: Object());
      expect(gate.next(ready: false, canJoinNow: true), AutoJoinStep.wait);
      expect(gate.next(ready: true, canJoinNow: true), AutoJoinStep.join);
      // Rebuilds, app resume, back from the meeting:
      for (var i = 0; i < 5; i++) {
        expect(gate.next(ready: true, canJoinNow: true), AutoJoinStep.none);
      }
    });

    test('cannot join now: explains once and never joins later on its own', () {
      final gate = AutoJoinGate(requested: true);
      expect(gate.next(ready: true, canJoinNow: false), AutoJoinStep.explain);
      expect(gate.next(ready: true, canJoinNow: true), AutoJoinStep.none);
    });

    test('a re-created screen on the same route does not join again; a new push does', () {
      final route = Object();
      expect(AutoJoinGate(requested: true, route: route).next(ready: true, canJoinNow: true), AutoJoinStep.join);
      final again = AutoJoinGate(requested: true, route: route);
      expect(again.next(ready: true, canJoinNow: true), AutoJoinStep.none);
      expect(AutoJoinGate(requested: true, route: Object()).next(ready: true, canJoinNow: true), AutoJoinStep.join);
    });

    test('without ?join=1 nothing happens', () {
      final gate = AutoJoinGate(requested: false, route: Object());
      expect(gate.next(ready: true, canJoinNow: true), AutoJoinStep.none);
    });

    test('auto-joins during the overtime buffer when the server says can_join_now', () {
      final t = sessionTiming(m(weeklyPayload(canJoinNow: true)),
          now: ist(2026, 12, 2, 21, 40), fetchedAt: ist(2026, 12, 2, 21, 39));
      final gate = AutoJoinGate(requested: true, route: Object());
      expect(gate.next(ready: true, canJoinNow: t.canJoin), AutoJoinStep.join);
    });
  });

  group('status badge', () {
    Future<void> pump(WidgetTester tester, SessionTiming t) => tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Center(child: SessionStatusBadge(timing: t)))));

    testWidgets('LIVE only for a live class', (tester) async {
      await pump(tester, sessionTiming(m(weeklyPayload(status: 'live')), now: ist(2026, 12, 2, 19, 30)));
      expect(find.text('LIVE'), findsOneWidget);
      await pump(tester, sessionTiming(m(weeklyPayload()), now: ist(2026, 12, 2, 21, 30)));
      expect(find.text('LIVE'), findsNothing);
      expect(find.text('Overtime'), findsOneWidget);
      final programme = oldPayload(
          status: 'live', start: ist(2026, 11, 18, 19), end: ist(2027, 1, 13, 22), duration: 83700);
      await pump(tester, sessionTiming(m(programme), now: ist(2026, 11, 28, 14)));
      expect(find.text('LIVE'), findsNothing);
      expect(find.text('Scheduled'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}

DateTime? parseDate(String? s) => s == null ? null : DateTime.parse(s).toUtc();
