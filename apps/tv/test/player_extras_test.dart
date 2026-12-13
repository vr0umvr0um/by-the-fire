import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/player/playback.dart';
import 'package:btf_tv/src/ui/player_extras.dart';
import 'package:btf_tv/src/ui/tracks_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('the bar stays 4 s, or as set; an odd value falls back', () {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    expect(overlayDelayOf(store), const Duration(seconds: 4));
    store.setSetting(overlayDelayKey, '15');
    expect(overlayDelayOf(store), const Duration(seconds: 15));
    store.setSetting(overlayDelayKey, '7');
    expect(overlayDelayOf(store), const Duration(seconds: 4));
  });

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

  test('the subtitles keep their height and colour', () {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    ProviderContainer open() => ProviderContainer(
      overrides: [catalogStoreProvider.overrideWithValue(store)],
    );
    final first = open();
    expect(first.read(subtitleLookProvider).lift, SubtitleLook.lifts.first);
    first
        .read(subtitleLookProvider.notifier)
        .set(lift: SubtitleLook.lifts.last, color: SubtitleLook.colors.last);
    first.dispose();
    final look = open().read(subtitleLookProvider);
    expect(look.lift, SubtitleLook.lifts.last);
    expect(look.color, SubtitleLook.colors.last);
  });

  test('a jump step out of the list falls back to 10 s', () {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    expect(seekStepOf(store), const Duration(seconds: 10));
    store.setSetting(seekStepKey, '30');
    expect(seekStepOf(store), const Duration(seconds: 30));
    store.setSetting(seekStepKey, '7');
    expect(seekStepOf(store), const Duration(seconds: 10));
  });

  testWidgets('« Aller à » gives the time typed, or says it does not read', (
    tester,
  ) async {
    Duration? at;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => at = await askPlayTime(context),
            child: const Text('ouvrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '1:2x');
    await tester.tap(find.text('Aller'));
    await tester.pump();
    expect(find.textContaining('Exemples'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '1:23:00');
    await tester.tap(find.text('Aller'));
    await tester.pumpAndSettle();
    expect(at, const Duration(hours: 1, minutes: 23));
  });
}
