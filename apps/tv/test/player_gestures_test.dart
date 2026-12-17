import 'package:btf_tv/src/ui/player_gestures.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late double volume;
  late List<Duration> seeks;
  late List<int> zaps;
  late int pauses;

  setUp(() {
    volume = 50;
    seeks = [];
    zaps = [];
    pauses = 0;
  });

  Widget player({bool live = false}) => MaterialApp(
    home: Scaffold(
      body: PlayerGestures(
        volume: () => volume,
        setVolume: (v) => volume = v,
        onSeekBy: live ? null : seeks.add,
        position: () => const Duration(minutes: 10),
        duration: () => const Duration(hours: 1),
        onZap: live ? zaps.add : null,
        onDoubleTap: () => pauses++,
        child: const ColoredBox(color: Colors.black),
      ),
    ),
  );

  testWidgets('sliding up on the right raises the volume, shown', (
    tester,
  ) async {
    await tester.pumpWidget(player());
    final size = tester.getSize(find.byType(PlayerGestures));
    await tester.dragFrom(
      Offset(size.width * 0.8, size.height * 0.7),
      Offset(0, -size.height * 0.2),
    );
    await tester.pump();
    expect(volume, greaterThan(60));
    expect(find.textContaining('Volume'), findsOneWidget);
    expect(find.byType(VolumeBar), findsOneWidget);
    await tester.pump(const Duration(seconds: 1)); // The pill goes.
    expect(find.textContaining('Volume'), findsNothing);
    expect(find.byType(VolumeBar), findsNothing);
  });

  testWidgets('the mouse wheel changes the volume by 5 %, within 0-100', (
    tester,
  ) async {
    volume = 97;
    await tester.pumpWidget(
      MaterialApp(
        home: WheelVolume(
          volume: () => volume,
          setVolume: (v) => volume = v,
          child: const ColoredBox(color: Colors.black),
        ),
      ),
    );
    final at = tester.getCenter(find.byType(WheelVolume));
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(at));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -40)));
    expect(volume, 100);
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 40)));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 40)));
    expect(volume, 90);
    await tester.pump();
    expect(find.byType(VolumeBar), findsOneWidget);
    expect(find.text('90 %'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(VolumeBar), findsNothing);
  });

  testWidgets('the touch lock ignores touches until unlocked', (tester) async {
    var presses = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: TouchLock(
          child: Scaffold(
            body: Column(
              children: [
                const TouchLockButton(),
                TextButton(
                  onPressed: () => presses++,
                  child: const Text('Pause'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Verrouiller l’écran tactile'));
    await tester.pump();
    await tester.tap(find.text('Pause'), warnIfMissed: false);
    await tester.pump();
    expect(presses, 0);
    await tester.tap(find.byTooltip('Déverrouiller'));
    await tester.pump();
    await tester.tap(find.text('Pause'));
    expect(presses, 1);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the lock keeps the orientation held, until let go', (
    tester,
  ) async {
    final asked = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          asked.add(call.arguments);
        }
        return null;
      },
    );
    tester.view.physicalSize = const Size(2400, 1080);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: OrientationLock())),
    );
    await tester.tap(find.byTooltip('Verrouiller l’orientation'));
    await tester.pump();
    expect(asked.last, [
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
    ]);
    await tester.pumpWidget(const SizedBox());
    expect(asked.last, isEmpty); // Let go when the player closes.
  });

  testWidgets('the screen turns upright or sideways, then is let go', (
    tester,
  ) async {
    final asked = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          asked.add(call.arguments);
        }
        return null;
      },
    );
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(1080, 2400);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: OrientationLock())),
    );
    await tester.tap(find.byTooltip('Passer à l’horizontale'));
    expect(asked.last, [
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
    ]);
    tester.view.physicalSize = const Size(2400, 1080);
    await tester.pump();
    await tester.tap(find.byTooltip('Passer à la verticale'));
    expect(asked.last, ['DeviceOrientation.portraitUp']);
    await tester.pump();
    await tester.tap(find.byTooltip('Libérer l’orientation'));
    expect(asked.last, isEmpty);
  });

  testWidgets('sliding up on the left is the brightness', (tester) async {
    await tester.pumpWidget(player());
    final size = tester.getSize(find.byType(PlayerGestures));
    await tester.dragFrom(
      Offset(size.width * 0.2, size.height * 0.7),
      Offset(0, -size.height * 0.2),
    );
    await tester.pump();
    expect(volume, 50); // Not the volume.
    expect(find.textContaining('Luminosité'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('sliding sideways moves in time, double tap by 10 s', (
    tester,
  ) async {
    await tester.pumpWidget(player());
    final size = tester.getSize(find.byType(PlayerGestures));
    await tester.dragFrom(
      Offset(size.width * 0.3, size.height / 2),
      Offset(size.width / 3, 0),
    );
    await tester.pump();
    expect(seeks.single.inSeconds, inInclusiveRange(25, 35));

    Future<void> doubleTap(double x) async {
      final at = Offset(size.width * x, size.height / 2);
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(at);
      await tester.pump(const Duration(seconds: 1));
    }

    await doubleTap(0.9);
    expect(seeks.last, const Duration(seconds: 10));
    await doubleTap(0.1);
    expect(seeks.last, const Duration(seconds: -10));
    await doubleTap(0.5);
    expect(pauses, 1);
  });

  testWidgets('live TV: a quick slide in the middle changes channel', (
    tester,
  ) async {
    await tester.pumpWidget(player(live: true));
    final size = tester.getSize(find.byType(PlayerGestures));
    await tester.flingFrom(
      Offset(size.width / 2, size.height * 0.7),
      Offset(0, -size.height * 0.3),
      1500,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(zaps, [1]);
    expect(volume, 50);
  });
}
