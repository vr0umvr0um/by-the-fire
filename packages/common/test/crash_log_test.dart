import 'dart:io';

import 'package:btf_common/btf_common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('credentials never reach the log', () {
    expect(
      redactCredentials(
        'http://host:8080/player_api.php?username=me&password=s3cret '
        'http://me:s3cret@host/list.m3u http://host/live/me/s3cret/12.ts',
      ),
      'http://host:8080/player_api.php?username=***&password=*** '
      'http://***:***@host/list.m3u http://host/live/***/***/12.ts',
    );
  });

  test('errors are kept, then cleared', () {
    final dir = Directory.systemTemp.createTempSync('crash');
    addTearDown(() => dir.deleteSync(recursive: true));
    final log = CrashLog(File('${dir.path}/errors.log'));
    expect(log.read(), isEmpty);
    log.record(StateError('boom at /movie/me/pw/1.mkv'), null);
    expect(log.read(), contains('Bad state: boom at /movie/***/***/1.mkv'));
    log.clear();
    expect(log.read(), isEmpty);
  });

  testWidgets('on a phone, the buttons leave the text its width', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('crash');
    addTearDown(() => dir.deleteSync(recursive: true));
    CrashLog.current = CrashLog(File('${dir.path}/errors.log'))
      ..record(StateError('boom'), null);
    addTearDown(() => CrashLog.current = null);
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: CrashLogTile())),
    );
    final text = tester.getRect(find.textContaining('gardée'));
    expect(text.width, greaterThan(250));
    expect(
      tester.getTopLeft(find.text('Copier')).dy,
      greaterThanOrEqualTo(text.bottom),
    );
  });
}
