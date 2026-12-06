import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/data/reminders.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late CatalogStore store;
  late ProviderContainer container;
  final channel = CatalogItem(
    id: 7,
    sourceId: 1,
    kind: ContentKind.live,
    externalId: '101',
    title: 'TF1',
    rawName: 'FR: TF1',
    audio: const {},
    subtitles: const {},
    quality: const {},
    position: 0,
    groupKey: 'live:tf1',
  );
  final now = DateTime.now();
  final film = EpgProgramme(
    start: now.add(const Duration(minutes: 30)),
    stop: now.add(const Duration(hours: 2)),
    title: 'Le film',
  );

  setUp(() {
    store = CatalogStore.inMemory();
    container = ProviderContainer(
      overrides: [catalogStoreProvider.overrideWithValue(store)],
    );
  });

  tearDown(() {
    container.dispose();
    store.close();
  });

  test('a reminder is kept, then due when the programme starts', () {
    final reminders = container.read(remindersProvider.notifier);
    reminders.toggle(channel, film);
    expect(reminders.has(channel, film), isTrue);
    // Kept on the device.
    final again = ProviderContainer(
      overrides: [catalogStoreProvider.overrideWithValue(store)],
    );
    addTearDown(again.dispose);
    expect(again.read(remindersProvider).single.title, 'Le film');

    expect(reminders.takeDue(now), isEmpty);
    final due = reminders.takeDue(film.start);
    expect(due.single.channel, 'TF1');
    expect(container.read(remindersProvider), isEmpty);
  });

  test('toggling again removes it', () {
    final reminders = container.read(remindersProvider.notifier);
    reminders.toggle(channel, film);
    reminders.toggle(channel, film);
    expect(container.read(remindersProvider), isEmpty);
  });

  test('a reminder long past is dropped without being shown', () {
    final reminders = container.read(remindersProvider.notifier);
    reminders.toggle(channel, film);
    expect(
      reminders.takeDue(film.start.add(const Duration(hours: 1))),
      isEmpty,
    );
    expect(container.read(remindersProvider), isEmpty);
  });
}
