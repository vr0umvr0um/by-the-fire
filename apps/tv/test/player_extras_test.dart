import 'package:btf_tv/src/ui/player_extras.dart';
import 'package:btf_tv/src/ui/tracks_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the sleep timer warns a minute before, then stops', (
    tester,
  ) async {
    var warned = 0, slept = 0;
    final timer = SleepTimer(onWarn: () => warned++, onSleep: () => slept++)
      ..set(const Duration(minutes: 30));
    expect(timer.at, isNotNull);
    await tester.pump(const Duration(minutes: 28, seconds: 59));
    expect(warned, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(warned, 1);
    expect(slept, 0);
    await tester.pump(const Duration(minutes: 1));
    expect(slept, 1);
    expect(timer.at, isNull);

    // Turned off before the end: nothing happens.
    timer.set(const Duration(minutes: 15));
    await tester.pump(const Duration(minutes: 5));
    timer.set(null);
    await tester.pump(const Duration(hours: 1));
    expect(slept, 1);
    expect(warned, 1);
  });

  test('labels', () {
    expect(sleepLabel(const Duration(minutes: 30)), '30 min');
    expect(sleepLabel(const Duration(minutes: 60)), '1 h');
    expect(sleepLabel(const Duration(minutes: 90)), '1 h 30');
    expect(TracksDialog.speedLabel(1), '1×');
    expect(TracksDialog.speedLabel(1.25), '1,25×');
    expect(TracksDialog.speedLabel(0.75), '0,75×');
    expect(TracksDialog.speedLabel(2), '2×');
  });

  test('player errors say what to do, never the address', () {
    const url = 'http://host/live/user/secret/1.ts';
    final denied = playbackErrorMessage(
      'Failed to open $url: HTTP error 403 Forbidden',
      live: true,
    );
    expect(denied, contains('refuse'));
    expect(denied, isNot(contains('secret')));
    expect(
      playbackErrorMessage('HTTP error 404 Not Found', live: false),
      contains('n’existe plus'),
    );
    expect(
      playbackErrorMessage('Connection timed out', live: true),
      contains('ne répond pas'),
    );
    expect(playbackErrorMessage(null, live: true), startsWith('Flux'));
    expect(playbackErrorMessage('?', live: false), startsWith('Lecture'));
  });

  testWidgets('the banner offers its choices', (tester) async {
    var cancelled = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              PlayerBanner(
                text: 'Épisode suivant dans 7 s',
                actions: [('Annuler', () => cancelled = true)],
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Épisode suivant dans 7 s'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    expect(cancelled, isTrue);
  });
}
