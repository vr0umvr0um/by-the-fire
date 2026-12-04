import '../model.dart';
import 'catalog_browse.dart';
import 'catalog_edits.dart';
import 'catalog_store.dart';

extension CatalogExport on CatalogStore {
  /// The channels of a source as an M3U playlist, with the personal layer
  /// applied: custom groups first, then the categories in the personal
  /// order, renamed, without what was hidden.
  ///
  /// [urlOf] gives each channel's stream URL (Xtream URLs contain the
  /// password: the file must stay private).
  String exportM3u(int sourceId, String? Function(CatalogItem item) urlOf) {
    final out = StringBuffer('#EXTM3U\n');
    void write(CatalogItem item, String group) {
      final url = urlOf(item);
      if (url == null) return;
      final attributes = [
        if (item.epgId != null && item.epgId!.isNotEmpty)
          'tvg-id="${_attribute(item.epgId!)}"',
        'tvg-name="${_attribute(item.title)}"',
        if (item.logo != null && item.logo!.isNotEmpty)
          'tvg-logo="${_attribute(item.logo!)}"',
        'group-title="${_attribute(group)}"',
      ];
      out
        ..writeln('#EXTINF:-1 ${attributes.join(' ')},${_line(item.title)}')
        ..writeln(_line(url));
    }

    for (final g in customGroups(ContentKind.live)) {
      for (final item in groupItems(g.id)) {
        if (item.sourceId == sourceId && !item.hidden) write(item, g.name);
      }
    }
    for (final c in categories(sourceId, ContentKind.live)) {
      const page = 1000;
      for (var offset = 0; ; offset += page) {
        final items = this.items(
          sourceId,
          ContentKind.live,
          categoryId: c.externalId,
          offset: offset,
          limit: page,
        );
        for (final item in items) {
          write(item, c.name);
        }
        if (items.length < page) break;
      }
    }
    return out.toString();
  }

  static String _line(String s) => s.replaceAll(RegExp(r'[\r\n]+'), ' ');

  static String _attribute(String s) => _line(s).replaceAll('"', "'");
}
