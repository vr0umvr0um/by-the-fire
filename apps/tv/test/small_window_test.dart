import 'package:btf_tv/src/ui/fullscreen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const channel = MethodChannel('bythefire/window');

  testWidgets('the edges and corners resize the small window, the middle '
      'moves it', (tester) async {
    final calls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add([call.method, ?call.arguments].join(' '));
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    tester.view.physicalSize = const Size(480, 270);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [SmallWindowControls(visible: false, onExpand: () {})],
        ),
      ),
    );

    Future<void> drag(Offset from) async {
      await tester.dragFrom(from, const Offset(30, 30));
      await tester.pump();
    }

    await drag(const Offset(478, 268));
    await drag(const Offset(1, 135));
    await drag(const Offset(240, 1));
    await drag(const Offset(240, 135));
    expect(calls, [
      'startResize bottomRight',
      'startResize left',
      'startResize top',
      'startDrag',
    ]);
  });
}
