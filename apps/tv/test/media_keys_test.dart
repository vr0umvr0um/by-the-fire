import 'package:btf_tv/src/ui/fullscreen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('bythefire/window');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> press(String key) => messenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMethodCall(MethodCall('mediaKey', key)),
    (_) {},
  );

  test('on Android, the media session gives its keys to the player', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const session = MethodChannel('app.bythefire.tv/keys');
    final keys = <String>[];
    void toPlayer(String key) => keys.add(key);
    Future<void> next() => messenger.handlePlatformMessage(
      session.name,
      session.codec.encodeMethodCall(const MethodCall('mediaKey', 'next')),
      (_) {},
    );
    holdMediaKeys(toPlayer);
    await next();
    releaseMediaKeys(toPlayer);
    await next();
    expect(keys, ['next']);
  });

  test('the media keys go to the last player open, until it leaves', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final asked = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setMediaKeys') asked.add(call.arguments);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final first = <String>[];
    final second = <String>[];
    void toFirst(String key) => first.add(key);
    void toSecond(String key) => second.add(key);

    holdMediaKeys(toFirst);
    await press('playPause');
    holdMediaKeys(toSecond);
    // The first player leaves after the second one opened.
    releaseMediaKeys(toFirst);
    await press('next');
    expect(first, ['playPause']);
    expect(second, ['next']);
    expect(asked, [true, true]);
    releaseMediaKeys(toSecond);
    await press('next');
    expect(second, ['next']);
    expect(asked, [true, true, false]);
  });
}
