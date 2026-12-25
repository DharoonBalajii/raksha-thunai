const _dayNames = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];

/// Minutes since midnight; the end can be past 24:00.
typedef _Span = (int, int);

final _rule = RegExp(
  r'^(?:([A-Z][a-zH](?:[-,][A-Z][a-zH])*)\s+)?(24/7|off|closed|\d{1,2}:\d\d-\d{1,2}:\d\d(?:,\d{1,2}:\d\d-\d{1,2}:\d\d)*)$',
);

/// Whether OpenStreetMap opening hours such as "Mo-Sa 09:00-21:00; Su off"
/// cover [time]. Null if they are written in a way this doesn't understand,
/// which must not be taken for either answer.
///
/// Public holidays are not known here, so rules about them are skipped.
bool? isOpen(String hours, DateTime time) {
  final week = _parse(hours);
  if (week == null) return null;
  final today = time.weekday - 1;
  final minute = time.hour * 60 + time.minute;
  bool covers(int day, int minute) => week[day].any((span) => span.$1 <= minute && minute < span.$2);
  return covers(today, minute) || covers((today + 6) % 7, minute + 24 * 60);
}

/// The open spans of each day, Monday first.
List<List<_Span>>? _parse(String hours) {
  final week = List.filled(7, const <_Span>[]);
  var understood = false;
  for (final part in hours.split(';')) {
    final text = part.trim().replaceAllMapped(RegExp(r'\s*([,-])\s*'), (m) => m[1]!);
    if (text.isEmpty) continue;
    final match = _rule.firstMatch(text);
    if (match == null) return null;
    final days = _parseDays(match[1]);
    final spans = _parseSpans(match[2]!);
    if (days == null || spans == null) return null;
    // A later rule replaces an earlier one for the same day.
    for (final day in days) {
      week[day] = spans;
    }
    understood = true;
  }
  return understood ? week : null;
}

Set<int>? _parseDays(String? text) {
  if (text == null) return {0, 1, 2, 3, 4, 5, 6};
  final days = <int>{};
  for (final part in text.split(',')) {
    if (part == 'PH' || part == 'SH') continue;
    final ends = [for (final name in part.split('-')) _dayNames.indexOf(name)];
    if (ends.contains(-1) || ends.length > 2) return null;
    for (var day = ends.first;; day = (day + 1) % 7) {
      days.add(day);
      if (day == ends.last) break;
    }
  }
  return days;
}

List<_Span>? _parseSpans(String text) {
  if (text == '24/7') return [(0, 24 * 60)];
  if (text == 'off' || text == 'closed') return [];
  final spans = <_Span>[];
  for (final part in text.split(',')) {
    final [startHour, startMinute, endHour, endMinute] = [for (final n in part.split(RegExp('[:-]'))) int.parse(n)];
    final start = startHour * 60 + startMinute;
    final end = endHour * 60 + endMinute;
    if (startHour > 24 || startMinute > 59 || endHour > 48 || endMinute > 59 || start == end) return null;
    spans.add((start, end > start ? end : end + 24 * 60));
  }
  return spans;
}
