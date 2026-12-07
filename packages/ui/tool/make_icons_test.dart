// Writes the app icons from the marks drawn in the apps: the flame in a
// television for By The Fire TV (TvPainter), in its ring for the Tracker
// (TrackerPainter), without background, on Android and Windows; on
// Android 8 and later, an adaptive icon (the mark on the night colour, see
// res/mipmap-anydpi-v26) whose foreground is also on the launch screen.
// Run from packages/ui after changing the drawing:
//   flutter test tool/make_icons_test.dart
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/widgets.dart' show CustomPainter;
import 'package:flutter_test/flutter_test.dart';

/// The app's mark, on nothing.
Future<ui.Image> _image(CustomPainter mark, int side) {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  mark.paint(canvas, ui.Size.square(side.toDouble()));
  return recorder.endRecording().toImage(side, side);
}

Future<Uint8List> _png(CustomPainter mark, int side) async {
  final image = await _image(mark, side);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// Foreground of the Android adaptive icon (108 dp): the mark inside the
/// 66 dp safe zone, which no launcher mask cuts. Also the picture of the
/// launch screen.
Future<Uint8List> _foreground(CustomPainter mark, int side) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final inside = side * 62 / 108;
  canvas.translate((side - inside) / 2, (side - inside) / 2);
  mark.paint(canvas, ui.Size.square(inside));
  final image = await recorder.endRecording().toImage(side, side);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// The classic icon image (a bottom-up BGRA bitmap and its mask), read by
/// every Windows tool, Inno Setup included.
Future<Uint8List> _bitmap(CustomPainter mark, int side) async {
  final image = await _image(mark, side);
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
      const apps = {
        '../../apps/tv': TvPainter(),
        '../../apps/tracker': TrackerPainter(),
      };
      const android = {
        'mdpi': 48,
        'hdpi': 72,
        'xhdpi': 96,
        'xxhdpi': 144,
        'xxxhdpi': 192,
      };
      for (final MapEntry(key: app, value: mark) in apps.entries) {
        for (final MapEntry(key: density, value: side) in android.entries) {
          final dir = '$app/android/app/src/main/res/mipmap-$density';
          await File('$dir/ic_launcher.png')
              .writeAsBytes(await _png(mark, side));
          // 108 dp where the legacy icon is 48 dp.
          await File('$dir/ic_launcher_foreground.png')
              .writeAsBytes(await _foreground(mark, side * 108 ~/ 48));
        }
        final windows = Directory('$app/windows/runner/resources');
        if (windows.existsSync()) {
          final ico = _ico([
            for (final side in [16, 24, 32, 48, 64, 128])
              (side, await _bitmap(mark, side)),
            (256, await _png(mark, 256)),
          ]);
          await File('${windows.path}/app_icon.ico').writeAsBytes(ico);
        }
        final name = app.split('/').last;
        await File('build/icon_${name}_512.png').create(recursive: true);
        await File('build/icon_${name}_512.png')
            .writeAsBytes(await _png(mark, 512));
      }
    });
  });
}
