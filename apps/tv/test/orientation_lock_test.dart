import 'package:btf_tv/src/ui/player_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('live, the orientation stays locked once the phone is turned', (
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
    final focus = FocusNode();
    addTearDown(focus.dispose);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 2.5;
    tester.view.physicalSize = const Size(1080, 2400);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: InfoOverlay(
              barFocus: focus,
              item: null,
              number: 1,
              total: 2,
              showButtons: true,
              onPrevious: () {},
              onNext: () {},
              onTracks: () {},
              onChannels: () {},
              favorite: false,
              onFavorite: () {},
              onBack: null,
              onClose: () {},
              orientationLock: GlobalKey(),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Passer à l’horizontale'));
    tester.view.physicalSize = const Size(2400, 1080);
    await tester.pump();
    expect(asked, [
      ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight'],
    ]);
    expect(find.byTooltip('Libérer l’orientation'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    expect(asked.last, isEmpty); // Let go when the player closes.
  });
}
