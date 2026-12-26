import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_catalog/src/import/import_writer.dart';

/// An entry of a playlist, as a provider lists it.
class Entry {
  const Entry.live(this.category, this.name, {this._id, this.epgId})
    : kind = ContentKind.live;

  const Entry.movie(this.category, this.name, {this._id})
    : kind = ContentKind.movie,
      epgId = null;

  const Entry.series(this.category, this.name, {this._id})
    : kind = ContentKind.series,
      epgId = null;

  final ContentKind kind;
  final String category;
  final String name;
  final String? epgId;
  final String? _id;

  String get id => _id ?? '$category/$name';
}

/// Fills [sourceId] with [entries], as an update from the provider would.
void importPlaylist(CatalogStore store, int sourceId, List<Entry> entries) {
  final parser = TitleParser();
  for (final kind in [
    ContentKind.live,
    ContentKind.movie,
    ContentKind.series,
  ]) {
    final own = entries.where((e) => e.kind == kind);
    writeCategories(store, sourceId, kind, [
      for (final c in {for (final e in own) e.category}) (id: c, name: c),
    ], parser);
    final writer = KindWriter(store, sourceId, kind);
    for (final e in own) {
      writer.add(
        ItemRecord(
          externalId: e.id,
          rawName: e.name,
          parsed: parser.parse(e.name, category: e.category),
          hash: Object.hash(e.name, e.category, e.epgId),
          categoryExternalId: e.category,
          container: kind == ContentKind.movie ? 'mkv' : null,
          epgId: e.epgId,
        ),
      );
    }
    writer.commit();
  }
}
