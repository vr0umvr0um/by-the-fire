/// `7` → `07`.
String twoDigits(int n) => n.toString().padLeft(2, '0');

/// `18:05`, local time.
String formatClock(DateTime t) {
  final l = t.toLocal();
  return '${twoDigits(l.hour)}:${twoDigits(l.minute)}';
}

/// `1:52:10` or `42:05`.
String formatPlayTime(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  return h > 0 ? '$h:${twoDigits(m)}:${twoDigits(s)}' : '$m:${twoDigits(s)}';
}

const _months = [
  'janvier',
  'février',
  'mars',
  'avril',
  'mai',
  'juin',
  'juillet',
  'août',
  'septembre',
  'octobre',
  'novembre',
  'décembre',
];

/// `12 mars 2027`; without the year when it is [now]'s.
String formatDay(DateTime d, {DateTime? now}) {
  final year = (now ?? DateTime.now()).year;
  final day = d.day == 1 ? '1er' : '${d.day}';
  return d.year == year
      ? '$day ${_months[d.month - 1]}'
      : '$day ${_months[d.month - 1]} ${d.year}';
}
