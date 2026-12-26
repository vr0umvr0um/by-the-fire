import 'dart:convert';
import 'dart:io';

import '../m3u/m3u_parser.dart';
import '../epg/epg_store.dart';
import '../model.dart';
import '../parsing/title_parser.dart';
import '../store/catalog_store.dart';
import '../sync/catalog_sync.dart';
import '../store/source_headers.dart';
import '../util/lenient.dart';
import 'import_report.dart';
import 'import_writer.dart';

/// Imports an M3U playlist (URL or local file) into the catalog, in one pass
/// and one transaction.
class M3uImporter {
  M3uImporter({
    required this.store,
    required this.sourceId,
    required this.location,
    TitleParser? parser,
    HttpClient? httpClient,
    this.onProgress,
    this.progressEvery = 5000,
  }) : parser = parser ?? TitleParser(),
       _http = httpClient;

  final CatalogStore store;
  final int sourceId;

  /// `http(s)://…` URL or local file path.
  final String location;
  final TitleParser parser;
  final void Function(ImportProgress)? onProgress;
  final int progressEvery;
  final HttpClient? _http;

  Future<ImportReport> run() async {
    final watch = Stopwatch()..start();
    final report = ImportReport();
    final kinds = [ContentKind.live, ContentKind.movie, ContentKind.episode];
    final db = store.db;
    db.execute('BEGIN IMMEDIATE');
    final writers = {
      for (final k in kinds)
        k: KindWriter(store, sourceId, k, ownTransaction: false),
    };
    final groups = {for (final k in kinds) k: <String>{}};
    var count = 0;
    final shifts = <int, int>{};
    final signature = parser.signature;
    try {
      await for (final e in parseM3u(await _open())) {
        final group = e.group;
        if (group != null) groups[e.kind]!.add(group);
        final name = e.name == e.url ? _unnamed(e.url) : e.name;
        if (e.kind == ContentKind.live && isSeparatorName(name)) continue;
        if (e.kind == ContentKind.live) {
          final hours = double.tryParse(e.attributes['tvg-shift'] ?? '');
          if (hours != null && hours.abs() <= 24) {
            final minutes = (hours * 60).round();
            shifts[minutes] = (shifts[minutes] ?? 0) + 1;
          }
        }
        final hash = fnv1a64(
          utf8.encode([signature, name, group, e.logo, e.tvgId].join('\u0001')),
        );
        writers[e.kind]!.addLazy(
          e.url,
          hash,
          () => ItemRecord(
            externalId: e.url,
            rawName: name,
            parsed: parser.parse(name, category: group),
            hash: hash,
            categoryExternalId: group,
            logo: e.logo,
            url: e.url,
            epgId: e.kind == ContentKind.live ? e.tvgId : null,
          ),
        );
        if (++count % progressEvery == 0) {
          onProgress?.call(
            ImportProgress(ImportPhase.entries, watch.elapsed, count: count),
          );
        }
      }
      for (final k in kinds) {
        writeCategories(
          store,
          sourceId,
          k,
          [for (final g in groups[k]!) (id: g, name: g)],
          parser,
          ownTransaction: false,
        );
        report.kinds.add(writers[k]!.commit());
      }
      store.adoptSharedIds(sourceId);
      // One offset for the whole guide: the one most channels give.
      final common = shifts.entries.fold<MapEntry<int, int>?>(
        null,
        (best, e) => best == null || e.value > best.value ? e : best,
      );
      store.setPlaylistGuideShift(
        sourceId,
        common == null ? null : Duration(minutes: common.key),
      );
      db.execute('COMMIT');
    } catch (_) {
      for (final w in writers.values) {
        w.rollback();
      }
      db.execute('ROLLBACK');
      rethrow;
    }
    report.categories = watch.elapsed;
    report.total = watch.elapsed;
    onProgress?.call(
      ImportProgress(ImportPhase.categoriesReady, watch.elapsed, count: count),
    );
    return report;
  }

  Future<Stream<List<int>>> _open() async {
    final uri = Uri.tryParse(location);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      final http = _http ?? HttpClient();
      final request = await http.getUrl(uri);
      store.sourceHeaders(sourceId).forEach(request.headers.set);
      final response = await request.close();
      if (response.statusCode != 200) {
        await response.drain<void>();
        throw HttpException('HTTP ${response.statusCode}', uri: uri);
      }
      return response;
    }
    return File(location).openRead();
  }
}

/// An entry without a name: its address may hold a password, so only the
/// number it ends with is shown.
String _unnamed(String url) {
  final number = RegExp(r'/(\d+)(\.\w+)?$').firstMatch(url)?[1];
  return number == null ? 'Sans nom' : 'Sans nom $number';
}
