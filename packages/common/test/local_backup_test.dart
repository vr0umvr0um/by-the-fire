import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory dir;
  late CatalogStore store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('btf_backup_');
    store = CatalogStore.inMemory();
  });
  tearDown(() {
    store.close();
    dir.deleteSync(recursive: true);
  });

  test('a backup a week, the last four kept, brought back', () {
    final backups = LocalBackups(Directory('${dir.path}/backups'));
    store.setRating(TmdbKind.movie, 603, 9);
    expect(backups.last, isNull);
    expect(backups.runIfDue(store, now: DateTime(2026, 1, 1)), isNotNull);
    // Three days later: not due.
    expect(backups.runIfDue(store, now: DateTime(2026, 1, 4)), isNull);
    for (var week = 1; week <= 5; week++) {
      expect(
        backups.runIfDue(store, now: DateTime(2026, 1, 1 + 7 * week)),
        isNotNull,
      );
    }
    expect(backups.list(), hasLength(4));
    expect(backups.last, DateTime(2026, 2, 5));
    expect(backups.list().first.path, endsWith('by-the-fire-2026-02-05.json'));

    final other = CatalogStore.inMemory();
    addTearDown(other.close);
    final report = backups.restoreLatest(other, device: 'x')!;
    expect(report.ratingsAdded, 1);
    expect(other.rating(TmdbKind.movie, 603), 9);
  });

  test('the sync indicator says how it goes', () {
    expect(
      syncIndicatorLook(const SyncStatus(running: true)).$1,
      Icons.cloud_sync,
    );
    final failed = syncIndicatorLook(const SyncStatus(error: 'Hors ligne'));
    expect(failed.$1, Icons.cloud_off);
    expect(failed.$3, contains('Hors ligne'));
    expect(
      syncIndicatorLook(SyncStatus(last: DateTime(2026, 1, 1, 9, 5))).$3,
      startsWith('Synchronisé à 09:05'),
    );
  });
}
