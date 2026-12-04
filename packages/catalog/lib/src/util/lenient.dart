/// Xtream panels return the same field as a number, a string, an empty string
/// or null depending on the server. These helpers read them leniently.
library;

int? asInt(Object? value) => switch (value) {
  int v => v,
  double v => v.toInt(),
  String v when v.trim().isNotEmpty =>
    int.tryParse(v.trim()) ?? double.tryParse(v.trim())?.toInt(),
  _ => null,
};

double? asDouble(Object? value) => switch (value) {
  num v => v.toDouble(),
  String v when v.trim().isNotEmpty => double.tryParse(v.trim()),
  _ => null,
};

String? asString(Object? value) => switch (value) {
  null => null,
  String v => v.trim().isEmpty ? null : v.trim(),
  num v => v.toString(),
  _ => null,
};

/// 64-bit FNV-1a hash of [bytes], used to detect changed entries.
int fnv1a64(List<int> bytes) {
  var hash = 0xcbf29ce484222325;
  for (final b in bytes) {
    hash ^= b;
    hash *= 0x100000001b3;
  }
  return hash;
}
