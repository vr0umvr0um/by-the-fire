import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  test('bundled SQLite supports FTS5 trigram with diacritics removal', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute(
      "CREATE VIRTUAL TABLE t USING fts5(x, tokenize='trigram remove_diacritics 1')",
    );
    db.execute("INSERT INTO t(x) VALUES ('Amélie Poulain'), ('Матрица')");
    expect(db.select("SELECT x FROM t WHERE t MATCH '\"amelie\"'").length, 1);
    expect(db.select("SELECT x FROM t WHERE t MATCH '\"атри\"'").length, 1);
  });
}
