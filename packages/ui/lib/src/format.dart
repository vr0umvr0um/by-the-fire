/// `18:05`, local time.
String formatClock(DateTime t) {
  final l = t.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:'
      '${l.minute.toString().padLeft(2, '0')}';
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
