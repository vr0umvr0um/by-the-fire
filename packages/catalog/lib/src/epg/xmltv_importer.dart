import 'dart:async';
import 'dart:io';

import '../store/catalog_store.dart';
import '../store/source_headers.dart';
import 'epg_store.dart';
import 'xmltv.dart';

/// Reads a full XMLTV guide into the catalog, as it downloads. Keeps the
/// programmes of the source's channels between one day ago and [ahead]
/// (by default the days chosen in the settings), and the names of every
/// guide channel (to link a channel by hand).
///
/// Programmes are written in small transactions: the app keeps reading and
/// writing meanwhile. Those of the previous guide are dropped at the end.
class XmltvImporter {
  XmltvImporter({
    required this.store,
    required this.sourceId,
    required this.location,
    HttpClient? httpClient,
    this.past = const Duration(days: 1),
    this.ahead,
    this.batchSize = 5000,
    this.onProgress,
  }) : _http = httpClient;

  final CatalogStore store;
  final int sourceId;

  /// URL or local file.
  final String location;
  final Duration past;
  final Duration? ahead;
  final int batchSize;

  /// Programmes kept so far.
  final void Function(int programmes)? onProgress;
  final HttpClient? _http;

  /// Returns the number of programmes kept.
  Future<int> run() async {
    final db = store.db;
    final now = DateTime.now();
    final from = now.subtract(past).millisecondsSinceEpoch;
    final to = now
        .add(ahead ?? Duration(days: store.guideDays))
        .millisecondsSinceEpoch;
    final wanted = store.wantedEpgChannels(sourceId);
    final generation = now.millisecondsSinceEpoch;
    final channels = <String, String>{};
    final icons = <String, String>{};
    final batch = <List<Object?>>[];
    var kept = 0;

    void flush() {
      if (batch.isEmpty) return;
      db.execute('BEGIN IMMEDIATE');
      try {
        final insert = db.prepare(
          'INSERT OR REPLACE INTO epg_programmes (source_id, channel, start, '
          'stop, title, description, category, generation) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        );
        for (final row in batch) {
          insert.execute(row);
        }
        insert.close();
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
      kept += batch.length;
      batch.clear();
      onProgress?.call(kept);
    }

    final http =
        _http ??
        (HttpClient()
          ..connectionTimeout = _timeout
          ..through(store.sourceProxy(sourceId)));
    try {
      await for (final record in readXmltv(await _open(http))) {
        switch (record) {
          case XmltvChannel(:final id, :final name, :final icon):
            channels.putIfAbsent(id, () => name);
            final key = id.toLowerCase();
            if (icon != null && wanted.contains(key)) {
              icons.putIfAbsent(key, () => icon);
            }
          case XmltvProgramme(:final channel, :final programme):
            final key = channel.toLowerCase();
            final start = programme.start.millisecondsSinceEpoch;
            final stop = programme.stop.millisecondsSinceEpoch;
            if (!wanted.contains(key) || stop < from || start > to) continue;
            batch.add([
              sourceId,
              key,
              start,
              stop,
              programme.title,
              programme.description,
              programme.category,
              generation,
            ]);
            if (batch.length >= batchSize) flush();
        }
      }
      flush();
    } finally {
      if (_http == null) http.close(force: true);
    }

    db.execute('BEGIN IMMEDIATE');
    try {
      db.execute(
        'DELETE FROM epg_programmes WHERE source_id = ? AND generation <> ?',
        [sourceId, generation],
      );
      db.execute('DELETE FROM epg_channels WHERE source_id = ?', [sourceId]);
      final insert = db.prepare(
        'INSERT OR REPLACE INTO epg_channels (source_id, id, name) '
        'VALUES (?, ?, ?)',
      );
      for (final e in channels.entries) {
        insert.execute([sourceId, e.key, e.value]);
      }
      insert.close();
      db.execute('DELETE FROM epg_icons WHERE source_id = ?', [sourceId]);
      final insertIcon = db.prepare(
        'INSERT INTO epg_icons (source_id, channel, icon) VALUES (?, ?, ?)',
      );
      for (final e in icons.entries) {
        insertIcon.execute([sourceId, e.key, e.value]);
      }
      insertIcon.close();
      db.execute(
        'INSERT OR REPLACE INTO epg_refreshes (source_id, refreshed_at, '
        'programme_count, channel_count) VALUES (?, ?, ?, ?)',
        [sourceId, generation, kept, channels.length],
      );
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    return kept;
  }

  static const _timeout = Duration(seconds: 30);

  Future<Stream<List<int>>> _open(HttpClient http) async {
    final uri = Uri.tryParse(location);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      final request = await http.getUrl(uri).timeout(_timeout);
      store.sourceHeaders(sourceId).forEach(request.headers.set);
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != 200) {
        await response.drain<void>();
        throw HttpException('HTTP ${response.statusCode}');
      }
      return response;
    }
    return File(location).openRead();
  }
}

/// The guide URL announced in the header of an M3U playlist
/// (`url-tvg` or `x-tvg-url`), read from its first line only.
Future<String?> m3uGuideUrl(
  String location, {
  HttpClient? httpClient,
  Map<String, String> headers = const {'User-Agent': defaultUserAgent},
  String? proxy,
}) async {
  final uri = Uri.tryParse(location);
  final remote = uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
  final http = httpClient ?? (HttpClient()..through(proxy));
  try {
    Stream<List<int>> bytes;
    if (remote) {
      final request = await http.getUrl(uri);
      headers.forEach(request.headers.set);
      final response = await request.close();
      if (response.statusCode != 200) return null;
      bytes = response;
    } else {
      bytes = File(location).openRead(0, 64 * 1024);
    }
    final head = StringBuffer();
    await for (final chunk in bytes) {
      head.write(String.fromCharCodes(chunk));
      if (head.toString().contains('\n') || head.length > 64 * 1024) break;
    }
    final line = head.toString().split('\n').first;
    if (!line.contains('#EXTM3U')) return null;
    final m = RegExp(
      r'(?:url-tvg|x-tvg-url)="([^"]+)"',
      caseSensitive: false,
    ).firstMatch(line);
    // Several guides may be listed, separated by commas: take the first.
    return m?[1]?.split(',').first.trim();
  } on Object {
    return null;
  } finally {
    if (httpClient == null) http.close(force: true);
  }
}
