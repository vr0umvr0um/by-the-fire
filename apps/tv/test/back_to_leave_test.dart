import 'package:btf_tv/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Back leaves the app only when pressed twice within two seconds', () {
    var left = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'SystemNavigator.pop') left++;
          return null;
        });
    final t = DateTime(2026, 12, 13, 20);

    leaveOnSecondBack(t);
    leaveOnSecondBack(t.add(const Duration(seconds: 3)));
    expect(left, 0);

    leaveOnSecondBack(t.add(const Duration(seconds: 4)));
    expect(left, 1);

    leaveOnSecondBack(t.add(const Duration(seconds: 5)));
    expect(left, 1);
  });
}
