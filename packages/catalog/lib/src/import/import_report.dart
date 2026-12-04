import '../model.dart';
import 'import_writer.dart';

/// Phases reported while an import runs.
enum ImportPhase {
  /// Categories are stored: the UI can show the menus.
  categoriesReady,

  /// Entries of [ImportProgress.kind] are being written.
  entries,

  /// One kind is complete.
  kindDone,

  /// One kind failed; its previous data was kept.
  kindFailed,
}

class ImportProgress {
  const ImportProgress(this.phase, this.elapsed, {this.kind, this.count = 0});
  final ImportPhase phase;
  final Duration elapsed;
  final ContentKind? kind;
  final int count;

  @override
  String toString() =>
      '${phase.name}${kind == null ? '' : ' ${kind!.name}'} $count '
      '@${elapsed.inMilliseconds} ms';
}

class ImportReport {
  Duration categories = Duration.zero;
  Duration total = Duration.zero;
  final kinds = <KindImportStats>[];
  final failures = <ContentKind, Object>{};

  bool get changed => kinds.any((k) => k.changed);

  @override
  String toString() => [
    'categories ready in ${categories.inMilliseconds} ms',
    ...kinds.map((k) => k.toString()),
    for (final f in failures.entries) '${f.key.name} FAILED: ${f.value}',
    'total ${total.inMilliseconds} ms',
  ].join('\n');
}
