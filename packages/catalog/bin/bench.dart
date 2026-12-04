// Benchmark of the catalog import on a real playlist.
//
// Usage, from the repository root:
//   dart run packages/catalog/bin/bench.dart
//
// Reads .bench/config.json (never committed) and writes, in .bench/:
//   catalog.db  the imported catalog
//   report.md   timings, language statistics and titles whose language was
//               not recognised (contains your playlist titles: keep it local)
//
// config.json, one of:
//   {"xtream": {"server": "http://host:port", "username": "…", "password": "…"}}
//   {"xtream_link": "http://host:port/get.php?username=…&password=…&type=m3u_plus"}
//   {"m3u": "C:/path/list.m3u"}            (or an http(s) URL)
// optional:
//   "queries": ["inception", "lupin"],      searches to time
//   "custom_tags": {"TRK": "tr"}            extra language rules
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:btf_catalog/btf_catalog.dart';

Future<void> main(List<String> args) async {
  final root = _repoRoot();
  final benchDir = Directory('${root.path}/.bench');
  final configFile = File(
    args.isNotEmpty ? args.first : '${benchDir.path}/config.json',
  );
  if (!configFile.existsSync()) {
    stderr.writeln('Missing ${configFile.path}. See the top of this file.');
    exit(2);
  }
  final config = jsonDecode(configFile.readAsStringSync()) as Map;
  final queries = [
    for (final q in (config['queries'] as List?) ?? const []) '$q',
  ];
  final customTags = {
    for (final e in ((config['custom_tags'] as Map?) ?? const {}).entries)
      '${e.key}': '${e.value}',
  };

  benchDir.createSync(recursive: true);
  final dbFile = File('${benchDir.path}/catalog.db');
  for (final suffix in ['', '-wal', '-shm']) {
    final f = File('${dbFile.path}$suffix');
    if (f.existsSync()) f.deleteSync();
  }
  final store = CatalogStore.open(dbFile.path);
  final parser = TitleParser(customTags: customTags);
  final out = StringBuffer();
  void log(String line) {
    stdout.writeln(line);
    out.writeln(line);
  }

  final xtream = switch (config) {
    {'xtream': final Map x} => XtreamCredentials(
      server: '${x['server']}',
      username: '${x['username']}',
      password: '${x['password']}',
    ),
    {'xtream_link': final String link} => XtreamCredentials.fromM3uLink(link),
    _ => null,
  };
  final m3u = config['m3u'] as String?;
  if (xtream == null && m3u == null) {
    stderr.writeln('config.json needs "xtream", "xtream_link" or "m3u".');
    exit(2);
  }

  out.writeln('# Banc d\'essai du catalogue\n');
  out.writeln('Date : ${DateTime.now().toIso8601String()}\n');
  out.writeln('```');

  Future<ImportReport> runImport(String label) async {
    log('\n== $label ==');
    void onProgress(ImportProgress p) => stdout.writeln('  $p');
    if (xtream != null) {
      final client = XtreamClient(xtream);
      try {
        final sourceId =
            store.sources().firstOrNull?.id ??
            store.addSource(
              kind: SourceKind.xtream,
              name: 'bench',
              url: xtream.server.toString(),
            );
        return await XtreamImporter(
          store: store,
          sourceId: sourceId,
          client: client,
          parser: parser,
          onProgress: onProgress,
        ).run();
      } finally {
        client.close();
      }
    }
    final sourceId =
        store.sources().firstOrNull?.id ??
        store.addSource(kind: SourceKind.m3u, name: 'bench', url: 'm3u');
    return M3uImporter(
      store: store,
      sourceId: sourceId,
      location: m3u!,
      parser: parser,
      onProgress: onProgress,
    ).run();
  }

  if (xtream != null) {
    final client = XtreamClient(xtream);
    try {
      final w = Stopwatch()..start();
      await client.accountInfo();
      log('Account check: OK in ${w.elapsedMilliseconds} ms');
    } on XtreamException catch (e) {
      stderr.writeln('Account check failed: ${e.message}');
      exit(1);
    } finally {
      client.close();
    }
  }

  final first = await runImport('First import (empty catalog)');
  log(first.toString());
  final second = await runImport('Refresh (nothing should have changed)');
  log(second.toString());

  log('\n== Search ==');
  final searches = queries.isNotEmpty ? queries : _sampleQueries(store);
  for (final q in searches) {
    final w = Stopwatch()..start();
    final hits = store.search(q, limit: 20);
    log(
      '"$q": ${hits.length} results in ${w.elapsedMilliseconds} ms'
      '${hits.isEmpty ? '' : ' - first: ${hits.first}'}',
    );
  }

  log('\n== Resources ==');
  log('Peak memory: ${(ProcessInfo.maxRss / 1048576).toStringAsFixed(0)} MB');
  store.db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
  log('Database: ${(dbFile.lengthSync() / 1048576).toStringAsFixed(1)} MB');
  out.writeln('```\n');

  _languageReport(store, out);
  store.close();

  final report = File('${benchDir.path}/report.md')
    ..writeAsStringSync(out.toString());
  stdout.writeln('\nReport written to ${report.path}');
}

/// Language statistics and the titles whose language was not recognised.
void _languageReport(CatalogStore store, StringBuffer out) {
  final db = store.db;
  out.writeln('## Détection des langues\n');
  out.writeln('| Type | Total | Titre | Catégorie | Écriture | Aucune |');
  out.writeln('|---|---:|---:|---:|---:|---:|');
  for (final kind in ContentKind.values) {
    final rows = db.select(
      'SELECT language_source, COUNT(*) AS n FROM items WHERE kind = ? '
      'GROUP BY language_source',
      [kind.name],
    );
    if (rows.isEmpty) continue;
    final by = {
      for (final r in rows) r['language_source'] as String: r['n'] as int,
    };
    final total = by.values.fold(0, (a, b) => a + b);
    String pct(String s) {
      final n = by[s] ?? 0;
      return '$n (${(100 * n / total).toStringAsFixed(1)} %)';
    }

    out.writeln(
      '| ${kind.name} | $total | ${pct('title')} | ${pct('category')} | '
      '${pct('script')} | ${pct('none')} |',
    );
  }

  out.writeln('\n## Langues trouvées\n');
  final langCounts = <String, int>{};
  for (final r in db.select(
    "SELECT audio, subtitles FROM items WHERE audio <> '' OR subtitles <> ''",
  )) {
    void count(String label, String values) {
      for (final l in values.split(',')) {
        if (l.isEmpty) continue;
        langCounts['$label $l'] = (langCounts['$label $l'] ?? 0) + 1;
      }
    }

    count('audio', r['audio'] as String);
    count('sous-titres', r['subtitles'] as String);
  }
  final sortedLangs = langCounts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  for (final e in sortedLangs.take(40)) {
    out.writeln('- ${e.key} : ${e.value}');
  }

  out.writeln('\n## Préfixes fréquents sans langue reconnue\n');
  out.writeln(
    'Premier mot ou préfixe des titres sans langue. Un code récurrent ici '
    'est peut-être une convention du fournisseur, à ajouter dans '
    '`custom_tags`.\n',
  );
  final prefix = RegExp(r'^\s*([^\s:|\-–—•]{1,12})\s*(?::|\||\s[-–—]\s|•)?');
  final counts = <String, int>{};
  final examples = <String, String>{};
  final unknown = db.select(
    "SELECT kind, raw_name FROM items WHERE language_source = 'none'",
  );
  for (final r in unknown) {
    final raw = r['raw_name'] as String;
    final m = prefix.firstMatch(raw);
    if (m == null) continue;
    final key = m[1]!;
    counts[key] = (counts[key] ?? 0) + 1;
    examples.putIfAbsent(key, () => raw);
  }
  final sortedPrefixes = counts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  out.writeln('| Préfixe | Titres | Exemple |');
  out.writeln('|---|---:|---|');
  for (final e in sortedPrefixes.take(40)) {
    out.writeln('| `${e.key}` | ${e.value} | ${_cell(examples[e.key]!)} |');
  }

  out.writeln('\n## Catégories sans langue reconnue\n');
  out.writeln('| Type | Catégorie | Titres |');
  out.writeln('|---|---|---:|');
  for (final r in db.select('''
    SELECT c.kind, c.name, COUNT(i.id) AS n FROM categories c
    LEFT JOIN items i ON i.source_id = c.source_id AND i.kind = c.kind
      AND i.category_external_id = c.external_id
    WHERE c.languages = ''
    GROUP BY c.id ORDER BY n DESC LIMIT 60
  ''')) {
    out.writeln('| ${r['kind']} | ${_cell(r['name'] as String)} | ${r['n']} |');
  }

  out.writeln('\n## Échantillon de titres sans langue\n');
  final random = Random(42);
  final sample = [...unknown]..shuffle(random);
  for (final r in sample.take(80)) {
    out.writeln('- ${r['kind']} : ${_cell(r['raw_name'] as String)}');
  }

  out.writeln('\n## Échantillon d\'analyses (à vérifier à l\'œil)\n');
  out.writeln(
    '| Nom fournisseur | Titre | Année | Audio | ST | Qualité | Source |',
  );
  out.writeln('|---|---|---|---|---|---|---|');
  final all = db.select(
    'SELECT raw_name, title, year, audio, subtitles, quality, '
    'language_source FROM items ORDER BY random() LIMIT 60',
  );
  for (final r in all) {
    out.writeln(
      '| ${_cell(r['raw_name'] as String)} | ${_cell(r['title'] as String)} | '
      '${r['year'] ?? ''} | ${r['audio']} | ${r['subtitles']} | '
      '${r['quality']} | ${r['language_source']} |',
    );
  }
}

List<String> _sampleQueries(CatalogStore store) => [
  for (final r in store.db.select(
    "SELECT title FROM items WHERE kind IN ('movie', 'series') "
    'ORDER BY random() LIMIT 5',
  ))
    (r['title'] as String).split(' ').take(2).join(' '),
  'the',
];

String _cell(String s) => s.replaceAll('|', '\\|').replaceAll('\n', ' ');

Directory _repoRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    final pubspec = File('${dir.path}/pubspec.yaml');
    if (pubspec.existsSync() &&
        pubspec.readAsStringSync().contains('workspace:')) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) return Directory.current;
    dir = parent;
  }
}
