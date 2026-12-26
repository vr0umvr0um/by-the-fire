import 'package:btf_catalog/btf_catalog.dart';

/// Puts programmes in the guide of [channel], without reading an XMLTV file.
void saveProgrammes(
  CatalogStore store,
  int sourceId,
  String channel,
  List<EpgProgramme> programmes,
) {
  for (final p in programmes) {
    store.db.execute(
      'INSERT OR REPLACE INTO epg_programmes '
      '(source_id, channel, start, stop, title, description) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      [
        sourceId,
        channel,
        p.start.millisecondsSinceEpoch,
        p.stop.millisecondsSinceEpoch,
        p.title,
        p.description,
      ],
    );
  }
}
