import 'dart:convert';

import '../model.dart';
import '../parsing/title_parser.dart';
import '../store/catalog_store.dart';
import '../util/lenient.dart';
import '../xtream/xtream_client.dart';
import 'import_report.dart';
import 'import_writer.dart';

/// Imports an Xtream account into the catalog.
///
/// Categories come first (a few small requests) so that menus can be shown
/// right away; entries follow, streamed and written kind by kind. Only what
/// changed since the previous import is written.
class XtreamImporter {
  XtreamImporter({
    required this.store,
    required this.sourceId,
    required this.client,
    TitleParser? parser,
    this.kinds = const [
      ContentKind.live,
      ContentKind.movie,
      ContentKind.series,
    ],
    this.onProgress,
    this.progressEvery = 5000,
  }) : parser = parser ?? TitleParser();

  final CatalogStore store;
  final int sourceId;
  final XtreamClient client;
  final TitleParser parser;
  final List<ContentKind> kinds;
  final void Function(ImportProgress)? onProgress;
  final int progressEvery;

  Future<ImportReport> run() async {
    final watch = Stopwatch()..start();
    final report = ImportReport();
    void progress(ImportPhase phase, {ContentKind? kind, int count = 0}) =>
        onProgress?.call(
          ImportProgress(phase, watch.elapsed, kind: kind, count: count),
        );

    // 1. Categories, in parallel.
    final lists = await Future.wait(kinds.map(client.categories));
    final categoryNames = <ContentKind, Map<String, String>>{};
    for (var i = 0; i < kinds.length; i++) {
      final categories = [
        for (final c in lists[i])
          if (asString(c['category_id']) case final id?)
            (id: id, name: asString(c['category_name']) ?? id),
      ];
      writeCategories(store, sourceId, kinds[i], categories, parser);
      categoryNames[kinds[i]] = {for (final c in categories) c.id: c.name};
    }
    report.categories = watch.elapsed;
    progress(ImportPhase.categoriesReady);

    // 2. Entries, kind by kind.
    for (final kind in kinds) {
      final writer = KindWriter(store, sourceId, kind);
      try {
        await for (final entry in client.entries(kind)) {
          final e = _entry(kind, entry.json, categoryNames[kind]!);
          if (e == null) continue;
          writer.addLazy(e.id, e.hash, e.build);
          if (writer.stats.total % progressEvery == 0) {
            progress(
              ImportPhase.entries,
              kind: kind,
              count: writer.stats.total,
            );
          }
        }
        report.kinds.add(writer.commit());
        progress(ImportPhase.kindDone, kind: kind, count: writer.stats.total);
      } catch (e) {
        writer.rollback();
        report.failures[kind] = e;
        progress(ImportPhase.kindFailed, kind: kind);
      }
    }
    report.total = watch.elapsed;
    return report;
  }

  late final String _signature = parser.signature;

  /// Id and change hash of an entry, and how to build its record (title
  /// parsing is only done when the hash changed).
  ({String id, int hash, ItemRecord Function() build})? _entry(
    ContentKind kind,
    Map<String, Object?> j,
    Map<String, String> categoryNames,
  ) {
    final id = asString(
      kind == ContentKind.series ? j['series_id'] : j['stream_id'],
    );
    final name = asString(j['name']);
    if (id == null || name == null) return null;

    var categoryId = asString(j['category_id']);
    if (categoryId == null) {
      if (j['category_ids'] case [final first, ...]) {
        categoryId = asString(first);
      }
    }
    final logo = asString(
      kind == ContentKind.series ? j['cover'] : j['stream_icon'],
    );
    final container = kind == ContentKind.movie
        ? asString(j['container_extension'])
        : null;
    final epgId = kind == ContentKind.live
        ? asString(j['epg_channel_id'])
        : null;
    final archiveDays = kind == ContentKind.live && asInt(j['tv_archive']) == 1
        ? (asInt(j['tv_archive_duration']) ?? 1).clamp(1, 30)
        : null;
    final tmdbId = asInt(j['tmdb']) ?? asInt(j['tmdb_id']);
    final rating = asDouble(j['rating']);
    final addedAt = asInt(
      kind == ContentKind.series ? j['last_modified'] : j['added'],
    );
    final releaseYear = switch (asString(j['releaseDate']) ??
        asString(j['release_date']) ??
        asString(j['year'])) {
      final d? when d.length >= 4 => int.tryParse(d.substring(0, 4)),
      _ => null,
    };

    final categoryName = categoryNames[categoryId];
    if (kind == ContentKind.live && isSeparatorName(name)) return null;

    // The "num" field is the position in the list: left out of the hash so
    // that an insertion at the top does not mark everything as changed.
    final hash = fnv1a64(
      utf8.encode(
        [
          _signature,
          name,
          categoryId,
          categoryName,
          logo,
          container,
          epgId,
          tmdbId,
          rating,
          addedAt,
          releaseYear,
          // Only when set: the hashes of channels without replay stay the
          // same, so nothing is rewritten after the update.
          ?archiveDays,
        ].join('\u0001'),
      ),
    );

    ItemRecord build() => ItemRecord(
      externalId: id,
      rawName: name,
      parsed: parser
          .parse(name, category: categoryName)
          .withFallbackYear(releaseYear),
      hash: hash,
      categoryExternalId: categoryId,
      logo: logo,
      container: container,
      epgId: epgId,
      tmdbId: tmdbId,
      rating: rating,
      addedAt: addedAt,
      archiveDays: archiveDays,
    );

    return (id: id, hash: hash, build: build);
  }
}
