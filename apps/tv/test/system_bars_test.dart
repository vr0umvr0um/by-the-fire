import 'package:btf_tv/src/ui/fullscreen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the system bars come back when the last player closes', (
    tester,
  ) async {
    final asked = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method.startsWith('SystemChrome.setEnabledSystemUI')) {
          asked.add('${call.arguments}');
        }
        return null;
      },
    );
    hideSystemBars();
    hideSystemBars(); // A reminder opens a player over the first.
    showSystemBars();
    expect(asked, ['SystemUiMode.immersiveSticky']);
    showSystemBars();
    expect(asked.last, '[SystemUiOverlay.top, SystemUiOverlay.bottom]');
  });
}
