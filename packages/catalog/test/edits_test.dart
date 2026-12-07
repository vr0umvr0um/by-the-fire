import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

void main() {
  late CatalogStore store;
  late int sourceId;
  late Directory dir;
  late File file;

  Future<void> import() =>
      M3uImporter(store: store, sourceId: sourceId, location: file.path).run();

  setUp(() async {
    store = CatalogStore.inMemory();
    sourceId = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    dir = await Directory.systemTemp.createTemp('btf');
    file = File('${dir.path}/list.m3u');
    await file.writeAsString(
      [
        '#EXTM3U',
        '#EXTINF:-1 tvg-id="tf1.fr" group-title="FR| GENERAL",FR| TF1 HD',
        'http://x/live/1.ts',
        '#EXTINF:-1 group-title="FR| GENERAL",FR| France 2',
        'http://x/live/2.ts',
        '#EXTINF:-1 group-title="FR| GENERAL",FR| France 3',
        'http://x/live/3.ts',
        '#EXTINF:-1 group-title="FR| SPORT",FR| Eurosport 1',
        'http://x/live/4.ts',
        '#EXTINF:-1 group-title="FR| SPORT",FR| beIN Sports 1',
        'http://x/live/5.ts',
        '#EXTINF:-1 group-title="FR| FILMS",FR| Le Parrain (1972)',
        'http://x/movie/6.mkv',
        '#EXTINF:-1 group-title="FR| FILMS",FR| Inception (2010)',
        'http://x/movie/7.mkv',
      ].join('\n'),
    );
    await import();
  });

  tearDown(() async {
    store.close();
    await dir.delete(recursive: true);
  });

  List<String> names(ContentKind kind) => [
    for (final c in store.categories(sourceId, kind)) c.name,
  ];
  List<String> channels([String? categoryId]) => [
    for (final i in store.items(
      sourceId,
      ContentKind.live,
      categoryId: categoryId,
    ))
      i.title,
  ];
  CatalogItem channel(String title) => store
      .items(sourceId, ContentKind.live, includeHidden: true)
      .firstWhere((i) => i.title == title);
  String categoryId(String name) => store
      .categories(sourceId, ContentKind.live, includeHidden: true)
      .firstWhere((c) => c.name == name)
      .externalId;

  test('categories: rename, hide, move, reset, undo', () async {
    final general = categoryId('FR| GENERAL');
    expect(names(ContentKind.live), ['FR| GENERAL', 'FR| SPORT']);

    final undoRename = store.renameCategory(
      sourceId,
      ContentKind.live,
      general,
      'Généralistes',
    );
    expect(names(ContentKind.live), ['Généralistes', 'FR| SPORT']);
    final edited = store.categories(sourceId, ContentKind.live).first;
    expect(edited.renamed, isTrue);
    expect(edited.originalName, 'FR| GENERAL');

    store.moveCategory(sourceId, ContentKind.live, general, 1);
    expect(names(ContentKind.live), ['FR| SPORT', 'Généralistes']);

    store.setCategoryHidden(sourceId, ContentKind.live, general, true);
    expect(names(ContentKind.live), ['FR| SPORT']);
    // Hidden categories hide their channels everywhere.
    expect(channels(), ['Eurosport 1', 'beIN Sports 1']);
    expect(store.search('france'), isEmpty);
    expect(
      store.categories(sourceId, ContentKind.live, includeHidden: true),
      hasLength(2),
    );

    // Edits survive a refresh.
    await import();
    expect(names(ContentKind.live), ['FR| SPORT']);

    store.resetCategory(sourceId, ContentKind.live, general);
    expect(names(ContentKind.live), ['FR| GENERAL', 'FR| SPORT']);
    undoRename(); // Back to before the rename: no edit at all.
    expect(names(ContentKind.live), ['FR| GENERAL', 'FR| SPORT']);
    expect(
      store.db.select('SELECT * FROM category_edits WHERE external_id = ?', [
        general,
      ]),
      isEmpty,
    );
  });

  test('channels: rename, hide, move, undo', () {
    final general = categoryId('FR| GENERAL');
    store.renameItems([channel('TF1')], 'TF1 Paris');
    expect(channels(general).first, 'TF1 Paris');
    expect(channel('TF1 Paris').renamed, isTrue);
    expect(channel('TF1 Paris').originalName, 'TF1');

    final undoHide = store.setItemsHidden([channel('France 2')], true);
    expect(channels(general), ['TF1 Paris', 'France 3']);
    expect(store.itemCount(sourceId, ContentKind.live), 4);
    expect(
      store.hiddenItems(sourceId, ContentKind.live).single.title,
      'France 2',
    );
    undoHide();
    expect(channels(general), ['TF1 Paris', 'France 2', 'France 3']);

    store.moveItem(channel('France 3'), -1);
    expect(channels(general), ['TF1 Paris', 'France 3', 'France 2']);
    store.moveItemToTop(channel('France 2'));
    expect(channels(general), ['France 2', 'TF1 Paris', 'France 3']);
    // The "all channels" list follows the same order.
    expect(channels().take(3), ['France 2', 'TF1 Paris', 'France 3']);
    final undoMove = store.moveItem(channel('France 2'), 1);
    expect(channels(general), ['TF1 Paris', 'France 2', 'France 3']);
    undoMove();
    expect(channels(general), ['France 2', 'TF1 Paris', 'France 3']);

    store.resetItems(store.items(sourceId, ContentKind.live, limit: 10));
    expect(channels(general), ['TF1', 'France 2', 'France 3']);
    expect(store.db.select('SELECT * FROM item_edits'), isEmpty);
  });

  test('« Rétablir » is offered only when something was changed', () {
    final general = categoryId('FR| GENERAL');
    bool categoryEdited(String id) => store
        .categories(sourceId, ContentKind.live, includeHidden: true)
        .firstWhere((c) => c.externalId == id)
        .edited;
    expect(channel('TF1').edited, isFalse);
    expect(categoryEdited(general), isFalse);

    final undo = store.renameItems([channel('TF1')], 'TF1 Paris');
    expect(channel('TF1 Paris').edited, isTrue);
    expect(channel('France 2').edited, isFalse);
    // A changed channel makes its category worth restoring too.
    expect(categoryEdited(general), isTrue);
    expect(categoryEdited(categoryId('FR| SPORT')), isFalse);

    undo();
    expect(channel('TF1').edited, isFalse);
    expect(categoryEdited(general), isFalse);
    store.setCategoryHidden(sourceId, ContentKind.live, general, true);
    expect(categoryEdited(general), isTrue);
  });

  test('custom groups mix categories and survive refreshes', () async {
    final sport = store.createGroup(ContentKind.live, 'Mes chaînes');
    store.addToGroup(sport, channel('beIN Sports 1'));
    store.addToGroup(sport, channel('TF1'));
    store.addToGroup(sport, channel('TF1')); // Twice: once in the group.
    expect(
      [for (final i in store.groupItems(sport)) i.title],
      ['beIN Sports 1', 'TF1'],
    );
    store.moveInGroup(sport, channel('TF1'), -1);
    expect(store.groupItems(sport).first.title, 'TF1');
    expect(store.groupsOf(channel('TF1')), {sport});

    await import();
    expect(store.customGroups(ContentKind.live).single.itemCount, 2);

    final other = store.createGroup(ContentKind.live, 'Enfants');
    store.moveGroup(ContentKind.live, other, -1);
    expect(
      [for (final g in store.customGroups(ContentKind.live)) g.name],
      ['Enfants', 'Mes chaînes'],
    );
    store.renameGroup(other, 'Jeunesse');
    final undoDelete = store.deleteGroup(sport);
    expect(store.customGroups(ContentKind.live).single.name, 'Jeunesse');
    undoDelete();
    expect(store.groupItems(sport), hasLength(2));
    store.removeFromGroup(sport, channel('TF1'));
    expect(store.groupItems(sport).single.title, 'beIN Sports 1');
  });

  test('works: hide and rename every version; manual TMDB match', () {
    final parrain = store
        .itemsByIds(store.workIds(sourceId, ContentKind.movie))
        .firstWhere((w) => w.title == 'Le Parrain');
    final versions = store.versions(
      sourceId,
      ContentKind.movie,
      parrain.groupKey,
    );
    store.renameItems(versions, 'The Godfather');
    final renamed = store.item(parrain.id)!;
    expect(renamed.title, 'The Godfather');
    expect(renamed.originalTitle, 'The Godfather');

    const match = TmdbCandidate(
      id: 238,
      title: 'Le Parrain',
      originalTitle: 'The Godfather',
      year: 1972,
      poster: '/p.jpg',
    );
    final inception = store
        .itemsByIds(store.workIds(sourceId, ContentKind.movie))
        .firstWhere((w) => w.title == 'Inception');
    store.setManualMatch([inception.groupKey, parrain.groupKey], match);
    expect(store.item(inception.id)!.tmdb!.id, 238);
    expect(store.hasManualMatch(inception.groupKey), isTrue);
    // The two titles are now one work.
    expect(store.workIds(sourceId, ContentKind.movie), hasLength(1));
    // Automatic matching leaves manual matches alone.
    final matcher = TmdbMatcher(store: store, client: TmdbClient('k'));
    expect(
      matcher.pending().map((q) => q.groupKey),
      isNot(contains(inception.groupKey)),
    );
    store.clearManualMatch([inception.groupKey, parrain.groupKey]);
    expect(store.item(inception.id)!.tmdb, isNull);

    store.setItemsHidden(versions, true);
    expect(
      store
          .itemsByIds(store.workIds(sourceId, ContentKind.movie))
          .map((w) => w.title),
      ['Inception'],
    );
  });

  test('M3U export applies the personal layer', () {
    final group = store.createGroup(ContentKind.live, 'Favoris "TV"');
    store.addToGroup(group, channel('Eurosport 1'));
    store.setItemsHidden([channel('France 3')], true);
    store.renameCategory(
      sourceId,
      ContentKind.live,
      categoryId('FR| SPORT'),
      'Sport',
    );
    final m3u = store.exportM3u(sourceId, (i) => i.url);
    final lines = m3u.trim().split('\n');
    expect(lines.first, '#EXTM3U');
    expect(lines[1], contains("group-title=\"Favoris 'TV'\""));
    expect(lines[1], endsWith(',Eurosport 1'));
    expect(m3u, contains('tvg-id="tf1.fr"'));
    expect(m3u, isNot(contains('France 3')));
    expect(m3u, contains('group-title="Sport",beIN Sports 1'));
    expect(m3u, isNot(contains('Le Parrain')));
    expect('\n'.allMatches(m3u).length, 1 + 2 * 5);
  });

  test('migration from v3 keeps TMDB matches', () {
    final db = store.db;
    expect(
      db.select('PRAGMA user_version').first.columnAt(0),
      CatalogStore.schemaVersion,
    );
    expect(
      db
          .select('PRAGMA table_info(tmdb_matches)')
          .map((r) => r['name'])
          .contains('manual'),
      isTrue,
    );
  });

  test('a wrong language is corrected, then put back', () {
    final film = store.items(sourceId, ContentKind.movie).first;
    expect(film.audio, {'fr'});
    final undo = store.setItemsAudio([film], {'mul', 'en'});
    final edited = store
        .items(sourceId, ContentKind.movie)
        .firstWhere((i) => i.id == film.id);
    expect(edited.audio, {'en', 'mul'});
    expect(edited.providerAudio, {'fr'});
    expect(edited.edited, isTrue);
    // Search shows the corrected language.
    final hit = store.search(film.title).single;
    expect(hit.languages, {'en', 'mul'});
    undo();
    expect(store.items(sourceId, ContentKind.movie).first.audio, {'fr'});
    store.setItemsAudio([film], {'en'});
    store.setItemsAudio([film], null);
    expect(store.items(sourceId, ContentKind.movie).first.audio, {'fr'});
    expect(store.db.select('SELECT * FROM item_edits'), isEmpty);
  });
}
