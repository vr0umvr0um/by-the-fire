import 'package:btf_tv/src/data/providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 13, 9, 30);

  test('without an hour: refreshed after 12 h', () {
    expect(sourceIsStale(null, now, null), isTrue);
    expect(sourceIsStale(DateTime(2026, 12, 13, 1), now, null), isFalse);
    expect(sourceIsStale(DateTime(2026, 12, 12, 21), now, null), isTrue);
  });

  test('at 5 h: once 5 h is past, if read before it', () {
    expect(sourceIsStale(DateTime(2026, 12, 13, 4, 59), now, 5), isTrue);
    expect(sourceIsStale(DateTime(2026, 12, 13, 5, 10), now, 5), isFalse);
  });

  test('at 22 h, in the morning: the one of yesterday evening counts', () {
    expect(sourceIsStale(DateTime(2026, 12, 12, 23), now, 22), isFalse);
    expect(sourceIsStale(DateTime(2026, 12, 12, 21), now, 22), isTrue);
  });
}
