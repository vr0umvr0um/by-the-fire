import 'dart:async';
import 'dart:isolate';

import 'package:btf_catalog/btf_catalog.dart';

/// What the UI learns about a running import.
sealed class ImportEvent {
  const ImportEvent();
}

/// Categories are stored: menus can be refreshed.
class ImportCategoriesReady extends ImportEvent {
  const ImportCategoriesReady();
}

class ImportProgressed extends ImportEvent {
  const ImportProgressed(this.kind, this.count);
  final ContentKind? kind;
  final int count;
}

/// One kind is written: its lists can be refreshed.
class ImportKindDone extends ImportEvent {
  const ImportKindDone(this.kind, this.count);
  final ContentKind kind;
  final int count;
}

class ImportFinished extends ImportEvent {
  const ImportFinished({
    required this.summary,
    required this.failures,
    required this.changed,
  });
  final String summary;

  /// Kinds that failed (previous data kept), with the error message.
  final Map<ContentKind, String> failures;
  final bool changed;
}

class ImportCrashed extends ImportEvent {
  const ImportCrashed(this.message);
  final String message;
}

/// Runs an import in a background isolate, with its own database
/// connection, so that the UI never freezes even on a huge playlist.
class ImportRunner {
  /// Starts the import of [sourceId] into the catalog at [dbPath].
  static Stream<ImportEvent> run({
    required String dbPath,
    required int sourceId,
    required XtreamCredentials xtream,
    Map<String, String> customTags = const {},
  }) {
    final controller = StreamController<ImportEvent>();
    final port = ReceivePort();
    final args = _Args(
      port.sendPort,
      dbPath,
      sourceId,
      xtream.toJson(),
      customTags,
    );
    Isolate? isolate;
    port.listen((message) {
      final event = _decode(message);
      controller.add(event);
      if (event is ImportFinished || event is ImportCrashed) {
        port.close();
        controller.close();
        isolate?.kill();
      }
    });
    Isolate.spawn(_main, args, debugName: 'catalog-import').then(
      (i) => isolate = i,
      onError: (Object e) {
        controller.add(ImportCrashed('$e'));
        port.close();
        controller.close();
      },
    );
    return controller.stream;
  }

  static Future<void> _main(_Args args) async {
    final xtream = XtreamCredentials.fromJson(args.xtream);
    // Network errors (HttpException, SocketException…) may quote the whole
    // URL, password included: nothing leaves the isolate unredacted.
    String clean(Object e) => redactSecrets('$e', xtream: xtream);
    final send = args.port.send;
    CatalogStore? store;
    try {
      store = CatalogStore.open(args.dbPath);
      final parser = TitleParser(customTags: args.customTags);
      void onProgress(ImportProgress p) => send(switch (p.phase) {
        ImportPhase.categoriesReady => ['categories'],
        ImportPhase.entries => ['progress', p.kind?.name, p.count],
        ImportPhase.kindDone => ['kindDone', p.kind!.name, p.count],
        ImportPhase.kindFailed => ['progress', p.kind?.name, 0],
      });
      final client = XtreamClient(
        xtream,
        userAgent: store.sourceUserAgent(args.sourceId) ?? defaultUserAgent,
        referer: store.sourceReferer(args.sourceId),
      );
      final ImportReport report;
      try {
        report = await XtreamImporter(
          store: store,
          sourceId: args.sourceId,
          client: client,
          parser: parser,
          onProgress: onProgress,
        ).run();
      } finally {
        client.close();
      }
      send([
        'finished',
        clean(report),
        {for (final f in report.failures.entries) f.key.name: clean(f.value)},
        report.changed,
      ]);
    } catch (e) {
      send(['crashed', clean(e)]);
    } finally {
      store?.close();
    }
  }

  static ImportEvent _decode(Object? message) {
    final m = message! as List;
    ContentKind? kind(Object? name) =>
        name == null ? null : ContentKind.byName(name as String);
    return switch (m[0]) {
      'categories' => const ImportCategoriesReady(),
      'progress' => ImportProgressed(kind(m[1]), m[2] as int),
      'kindDone' => ImportKindDone(kind(m[1])!, m[2] as int),
      'finished' => ImportFinished(
        summary: m[1] as String,
        failures: {
          for (final e in (m[2] as Map).entries)
            ContentKind.byName(e.key as String): e.value as String,
        },
        changed: m[3] as bool,
      ),
      _ => ImportCrashed(m[1] as String),
    };
  }
}

class _Args {
  const _Args(
    this.port,
    this.dbPath,
    this.sourceId,
    this.xtream,
    this.customTags,
  );
  final SendPort port;
  final String dbPath;
  final int sourceId;
  final Map<String, String> xtream;
  final Map<String, String> customTags;
}

/// Hides what must never be shown or logged: the Xtream password (raw and
/// URL-encoded) and the address of the guide, which often holds one.
String redactSecrets(
  String text, {
  XtreamCredentials? xtream,
  String? guideUrl,
}) {
  final secrets = <String>{
    if (guideUrl != null && guideUrl.isNotEmpty) guideUrl,
    if (xtream != null && xtream.password.isNotEmpty) ...[
      xtream.password,
      Uri.encodeQueryComponent(xtream.password),
      Uri.encodeComponent(xtream.password),
      Uri(pathSegments: [xtream.password]).toString(), // stream URLs
    ],
  }.toList()..sort((a, b) => b.length.compareTo(a.length));
  for (final secret in secrets) {
    text = text.replaceAll(secret, '***');
  }
  // Any other URL carrying credentials in its query.
  return text.replaceAllMapped(
    RegExp(r'(password=)[^&\s]*', caseSensitive: false),
    (m) => '${m[1]}***',
  );
}
