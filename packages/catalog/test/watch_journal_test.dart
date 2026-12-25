import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

void main() {
  test('taken back at the very moment it was marked, it is not watched', () {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final at = DateTime(2026, 12, 25, 20);
    for (var id = 1; id <= 20; id++) {
      final film = WatchTarget.movie(id);
      store.logWatch(film, device: 'Tel', at: at);
      store.logWatch(film, device: 'Tel', at: at, watched: false);
      expect(store.watchState(film), isFalse);
      store.logWatch(film, device: 'Tel', at: at);
      expect(store.watchState(film), isTrue);
    }
  });

  late CatalogStore store;
  setUp(() => store = CatalogStore.inMemory());
  tearDown(() => store.close());

  test('targets have a stable key', () {
    const ep = WatchTarget.episode(1399, 1, 2);
    expect(ep.key, 'episode:1399:1:2');
    expect(WatchTarget.parse(ep.key), ep);
    expect(WatchTarget.parse('movie:603'), const WatchTarget.movie(603));
    expect(WatchTarget.parse('nope'), isNull);
  });

  test('a watch is moved or deleted; the last one gone, not watched', () {
    const movie = WatchTarget.movie(603);
    final once = store.logWatch(
      movie,
      device: 'TV',
      title: 'Matrix',
      at: DateTime(2026, 5, 1, 12),
    );
    final twice = store.logWatch(movie, device: 'TV', at: DateTime(2026, 6, 1));
    expect(store.watches(movie).map((e) => e.id), [twice.id, once.id]);
    store.moveWatch(twice.id, DateTime(2026, 4, 1, 12));
    expect(store.watches(movie).map((e) => e.at), [
      DateTime(2026, 5, 1, 12),
      DateTime(2026, 4, 1, 12),
    ]);
    store.deleteWatch(once.id);
    store.deleteWatch(twice.id);
    expect(store.watches(movie), isEmpty);
    expect(store.watchState(movie), isNull);
  });

  test('watched, taken back, watched again', () {
    const movie = WatchTarget.movie(603);
    expect(store.watchState(movie), isNull);
    final t0 = DateTime(2026, 12, 1, 20);
    store.logWatch(movie, device: 'TV', title: 'Matrix', at: t0);
    expect(store.watchState(movie), isTrue);
    store.logWatch(
      movie,
      device: 'TV',
      watched: false,
      at: t0.add(const Duration(minutes: 1)),
    );
    expect(store.watchState(movie), isFalse);
    store.logWatch(movie, device: 'PC', at: t0.add(const Duration(days: 1)));
    expect(store.watchState(movie), isTrue);
    expect(store.watches(movie), hasLength(2));
    expect(store.lastWatched(movie), t0.add(const Duration(days: 1)));
    expect(store.watchHistory().map((e) => e.device), ['PC', 'TV', 'TV']);
  });

  test('the history leaves out what was taken back', () {
    const matrix = WatchTarget.movie(603);
    const alien = WatchTarget.movie(348);
    store.logWatch(matrix, device: 'TV', at: DateTime(2026, 5, 1));
    store.logWatch(alien, device: 'TV', at: DateTime(2026, 5, 2));
    store.logWatch(
      matrix,
      device: 'TV',
      watched: false,
      at: DateTime(2026, 5, 3),
    );
    expect(store.watchedHistory().map((e) => e.target), [alien]);
    store.logWatch(matrix, device: 'TV', at: DateTime(2026, 5, 4));
    expect(store.watchedHistory().map((e) => e.target), [matrix, alien]);
  });

  test('episodes of a series, journals merged without duplicates', () {
    store.logWatch(const WatchTarget.episode(1399, 1, 1), device: 'TV');
    store.logWatch(const WatchTarget.episode(1399, 1, 2), device: 'TV');
    store.logWatch(const WatchTarget.movie(603), device: 'TV');
    final states = store.watchStates(1399);
    expect(states.keys.map((t) => t.episode).toSet(), {1, 2});

    final other = CatalogStore.inMemory();
    addTearDown(other.close);
    final history = store.watchHistory();
    expect(other.mergeWatchEvents(history), 3);
    expect(other.mergeWatchEvents(history), 0);
    expect(other.watchState(const WatchTarget.episode(1399, 1, 2)), isTrue);
  });

  test('threshold setting', () {
    expect(store.watchThreshold, 0.9);
    store.watchThreshold = 0.8;
    expect(store.watchThreshold, 0.8);
    store.setSetting('watch.threshold', null);
    expect(store.watchThreshold, 0.9);
  });
}
