/// `7` → `07`.
String twoDigits(int n) => n.toString().padLeft(2, '0');

/// A time typed to go to: `1:23:00`, `83:05`, `1h05`, or minutes alone
/// (`45`). Null when it does not read.
Duration? parsePlayTime(String text) {
  final t = text.trim().toLowerCase();
  // `1h05`, `1h`: hours and minutes.
  if (RegExp(r'^\d+h(\d{1,2})?$').firstMatch(t) case final m?) {
    final hours = int.parse(t.substring(0, t.indexOf('h')));
    final minutes = int.tryParse(m[1] ?? '') ?? 0;
    return minutes < 60 ? Duration(hours: hours, minutes: minutes) : null;
  }
  if (!RegExp(r'^\d+(:\d+){0,2}$').hasMatch(t)) return null;
  final parts = [for (final p in t.split(':')) int.parse(p)];
  if (parts.length == 1) return Duration(minutes: parts[0]);
  // The last parts are minutes and seconds: under 60.
  if (parts.skip(1).any((p) => p >= 60)) return null;
  return parts.length == 2
      ? Duration(minutes: parts[0], seconds: parts[1])
      : Duration(hours: parts[0], minutes: parts[1], seconds: parts[2]);
}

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

/// `9 h`, `1 h 20`, `45 min`.
String formatMinutes(int minutes) {
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '$h h' : '$h h ${twoDigits(m)}';
}

/// `3 400`.
String groupDigits(int n) =>
    '$n'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => '\u202f');

/// `8,9`: one decimal.
String formatDecimal(double n) => n.toStringAsFixed(1).replaceAll('.', ',');

const monthNames = [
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
      ? '$day ${monthNames[d.month - 1]}'
      : '$day ${monthNames[d.month - 1]} ${d.year}';
}
