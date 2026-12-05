// Writes the app icons from the flame drawn in the apps (FlamePainter).
// Run from packages/ui after changing the drawing:
//   flutter test tool/make_icons_test.dart
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// The TV's flame on its night square; the tracker's ring, on nothing.
Future<ui.Image> _image(int side, {bool tracker = false}) {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final size = ui.Size.square(side.toDouble());
  tracker
      ? const TrackerPainter().paint(canvas, size)
      : const FlamePainter(background: true).paint(canvas, size);
  return recorder.endRecording().toImage(side, side);
}

Future<Uint8List> _png(int side, {bool tracker = false}) async {
  final image = await _image(side, tracker: tracker);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// The classic icon image (a bottom-up BGRA bitmap and its mask), read by
/// every Windows tool, Inno Setup included.
Future<Uint8List> _bitmap(int side) async {
  final image = await _image(side);
  final rgba = (await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  ))!.buffer.asUint8List();
  final maskRow = ((side + 31) ~/ 32) * 4;
  final out = ByteData(40 + side * side * 4 + maskRow * side)
    ..setUint32(0, 40, Endian.little)
    ..setInt32(4, side, Endian.little)
    ..setInt32(8, side * 2, Endian.little)
    ..setUint16(12, 1, Endian.little)
    ..setUint16(14, 32, Endian.little);
  var o = 40;
  for (var y = side - 1; y >= 0; y--) {
    for (var x = 0; x < side; x++) {
      final i = (y * side + x) * 4;
      out
        ..setUint8(o++, rgba[i + 2])
        ..setUint8(o++, rgba[i + 1])
        ..setUint8(o++, rgba[i])
        ..setUint8(o++, rgba[i + 3]);
    }
  }
  return out.buffer.asUint8List();
}

/// A Windows icon: bitmaps, and a PNG for the 256 px one (as Windows does).
Uint8List _ico(List<(int, Uint8List)> images) {
  final out = BytesBuilder();
  final header = ByteData(6)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, images.length, Endian.little);
  out.add(header.buffer.asUint8List());
  var offset = 6 + 16 * images.length;
  for (final (side, png) in images) {
    final entry = ByteData(16)
      ..setUint8(0, side >= 256 ? 0 : side)
      ..setUint8(1, side >= 256 ? 0 : side)
      ..setUint16(4, 1, Endian.little)
      ..setUint16(6, 32, Endian.little)
      ..setUint32(8, png.length, Endian.little)
      ..setUint32(12, offset, Endian.little);
    out.add(entry.buffer.asUint8List());
    offset += png.length;
  }
  for (final (_, png) in images) {
    out.add(png);
  }
  return out.toBytes();
}

void main() {
  testWidgets('make the app icons', (tester) async {
    await tester.runAsync(() async {
      const apps = ['../../apps/tv', '../../apps/tracker'];
      const android = {
        'mdpi': 48,
        'hdpi': 72,
        'xhdpi': 96,
        'xxhdpi': 144,
        'xxxhdpi': 192,
      };
      final ico = _ico([
        for (final side in [16, 24, 32, 48, 64, 128])
          (side, await _bitmap(side)),
        (256, await _png(256)),
      ]);
      for (final app in apps) {
        for (final MapEntry(key: density, value: side) in android.entries) {
          await File(
            '$app/android/app/src/main/res/mipmap-$density/ic_launcher.png',
          ).writeAsBytes(await _png(side, tracker: app.endsWith('tracker')));
        }
        final windows = Directory('$app/windows/runner/resources');
        if (windows.existsSync()) {
          await File('${windows.path}/app_icon.ico').writeAsBytes(ico);
        }
      }
      await File('build/flame_512.png').create(recursive: true);
      await File('build/flame_512.png').writeAsBytes(await _png(512));
      await File('build/tracker_512.png')
          .writeAsBytes(await _png(512, tracker: true));
    });
  });
}
