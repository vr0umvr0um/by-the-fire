import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('btf_busy_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('tryWrite gives up quickly while another connection writes', () {
    final path = '${dir.path}/catalog.db';
    final ui = CatalogStore.open(path);
    final worker = CatalogStore.open(path);
    addTearDown(() {
      ui.db.close();
      worker.db.close();
    });
    worker.db.execute('BEGIN IMMEDIATE');
    final watch = Stopwatch()..start();
    final done = ui.tryWrite(
      () => ui.db.execute("INSERT INTO settings VALUES ('a', '1')"),
      wait: const Duration(milliseconds: 100),
    );
    expect(done, isFalse);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    worker.db.execute('COMMIT');
    expect(
      ui.tryWrite(
        () => ui.db.execute("INSERT INTO settings VALUES ('a', '1')"),
      ),
      isTrue,
    );
  });
}
