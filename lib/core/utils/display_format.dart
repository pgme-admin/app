/// One way to show money and dates to a student, used by both app trees.
///
/// Prices: "₹12,34,567" (rupee sign, Indian digit grouping, no decimals for
/// whole rupees). Dates: India Standard Time, "12 Mar 2027" for a day,
/// "3:00 PM" for a time and "12 Mar 2027, 3:00 PM" for both, whatever time
/// zone the phone is set to. Sessions are scheduled in IST, so a student
/// travelling abroad still sees the time the class was announced at.
library;

import 'package:intl/intl.dart';

const Duration _istOffset = Duration(hours: 5, minutes: 30);

/// "₹12,34,567" for 1234567. Whole rupees have no decimals; anything else
/// keeps two ("₹499.50"). Negative amounts read "-₹500".
String formatInr(num amount) {
  final negative = amount < 0;
  final value = amount.abs();
  final whole = value.truncate();
  final fraction = value - whole;
  final roundedPaise = (fraction * 100).round();

  var rupees = whole;
  var paise = roundedPaise;
  if (paise == 100) {
    rupees += 1;
    paise = 0;
  }

  final digits = groupIndian(rupees);
  final text = paise == 0 ? digits : '$digits.${paise.toString().padLeft(2, '0')}';
  return '${negative ? '-' : ''}₹$text';
}

/// Indian digit grouping without a currency sign: 1234567 -> "12,34,567".
/// The last three digits form one group, every group before it has two.
String groupIndian(int value) {
  final negative = value < 0;
  final s = value.abs().toString();
  if (s.length <= 3) return negative ? '-$s' : s;
  final last3 = s.substring(s.length - 3);
  var rest = s.substring(0, s.length - 3);
  final groups = <String>[];
  while (rest.length > 2) {
    groups.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) groups.insert(0, rest);
  final out = '${groups.join(',')},$last3';
  return negative ? '-$out' : out;
}

/// The same instant as a wall-clock time in India. The result is a UTC
/// [DateTime] whose fields (year, month, day, hour, minute) read as IST, so
/// it can be formatted directly but must not be compared with local times.
DateTime toIst(DateTime time) => time.toUtc().add(_istOffset);

/// Parses a date from the API. Null for null, empty or unreadable input.
DateTime? parseApiDate(String? iso) {
  if (iso == null || iso.trim().isEmpty) return null;
  return DateTime.tryParse(iso.trim());
}

/// "12 Mar 2027" in IST.
String formatIstDate(DateTime time) => DateFormat('d MMM yyyy').format(toIst(time));

/// "12 Mar" in IST.
String formatIstDayMonth(DateTime time) => DateFormat('d MMM').format(toIst(time));

/// "Mon, 12 Mar" in IST.
String formatIstWeekdayDayMonth(DateTime time) =>
    DateFormat('EEE, d MMM').format(toIst(time));

/// "3:00 PM" in IST.
String formatIstTime(DateTime time) => DateFormat('h:mm a').format(toIst(time));

/// "12 Mar 2027, 3:00 PM" in IST.
String formatIstDateTime(DateTime time) =>
    '${formatIstDate(time)}, ${formatIstTime(time)}';

/// " IST" when the phone is not set to India time, else "". Appended to
/// class times so a student abroad knows the time is India's, while the
/// screen reads exactly as before for everyone in India. [deviceOffset] is
/// for tests.
String istSuffix({Duration? deviceOffset}) {
  final offset = deviceOffset ?? DateTime.now().timeZoneOffset;
  return offset == _istOffset ? '' : ' IST';
}

/// Whether two instants fall on the same calendar day in India.
bool isSameIstDay(DateTime a, DateTime b) {
  final x = toIst(a);
  final y = toIst(b);
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

/// "Today, 3:00 PM", "Tomorrow, 3:00 PM" or "12 Mar 2027, 3:00 PM", in IST.
/// [now] is for tests.
String formatIstRelativeDateTime(DateTime time, {DateTime? now}) {
  final reference = now ?? DateTime.now();
  if (isSameIstDay(time, reference)) return 'Today, ${formatIstTime(time)}';
  if (isSameIstDay(time, reference.add(const Duration(days: 1)))) {
    return 'Tomorrow, ${formatIstTime(time)}';
  }
  return formatIstDateTime(time);
}

/// "12–14 Mar 2027" for a run inside one month, "28 Mar – 2 Apr 2027" across
/// months, "28 Dec 2026 – 2 Jan 2027" across years and "12 Mar 2027" for a
/// single day. All in IST.
String formatIstDateRange(DateTime start, DateTime end) {
  final s = toIst(start);
  final e = toIst(end);
  if (s.year == e.year && s.month == e.month && s.day == e.day) {
    return formatIstDate(start);
  }
  if (s.year == e.year && s.month == e.month) {
    return '${s.day}–${e.day} ${DateFormat('MMM yyyy').format(s)}';
  }
  if (s.year == e.year) {
    return '${DateFormat('d MMM').format(s)} – ${DateFormat('d MMM yyyy').format(e)}';
  }
  return '${DateFormat('d MMM yyyy').format(s)} – ${DateFormat('d MMM yyyy').format(e)}';
}
