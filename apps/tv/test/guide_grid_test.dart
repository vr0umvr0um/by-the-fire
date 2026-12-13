import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/ui/guide_grid.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the guide shows 2, 3 or 4 hours, 3 by default', () {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    expect(guideSpanOf(store), const Duration(hours: 3));
    store.setSetting(guideSpanKey, '4');
    expect(guideSpanOf(store), const Duration(hours: 4));
    store.setSetting(guideSpanKey, '9');
    expect(guideSpanOf(store), const Duration(hours: 3));
  });

  test('times every half hour while they fit, else every hour', () {
    expect(guideTickMinutes(perMinute: 2), 30);
    expect(guideTickMinutes(perMinute: 1), 60);
  });
}
