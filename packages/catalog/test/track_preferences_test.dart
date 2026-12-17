import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

void main() {
  test('the languages chosen for a series are remembered', () {
    final store = CatalogStore.inMemory();
    expect(store.trackPreference(1, 'dark'), isNull);
    store.setTrackPreference(1, 'dark', audio: 'ger');
    store.setTrackPreference(1, 'dark', subtitle: 'fre');
    final p = store.trackPreference(1, 'dark')!;
    expect(p.audio, 'ger');
    expect(p.subtitle, 'fre');
    // Another source, another work: nothing.
    expect(store.trackPreference(2, 'dark'), isNull);
    expect(store.trackPreference(1, 'lost'), isNull);
    // Source 1 does not exist: nothing to share.
    expect(store.syncElements().values, isEmpty);
  });

  test('a source removed takes its languages with it', () {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    int add() => store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    final old = add();
    store.setTrackPreference(old, 'dark', audio: 'ger');
    store.removeSource(old);
    expect(add(), old);
    expect(store.trackPreference(old, 'dark'), isNull);
  });

  test('a language matches however it is written', () {
    expect(matchLanguage(['eng', 'fre'], 'fr'), 1);
    expect(matchLanguage(['en', 'fra'], 'fre'), 1);
    expect(matchLanguage([null, 'EN'], 'eng'), 1);
    expect(matchLanguage(['eng'], 'fre'), isNull);
    expect(matchLanguage(['eng'], null), isNull);
  });
}
