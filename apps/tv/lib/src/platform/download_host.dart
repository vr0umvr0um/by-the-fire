import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What the downloads ask of the system.
class DownloadHost {
  const DownloadHost();

  static const _window = MethodChannel('bythefire/window');
  static const _device = MethodChannel('app.bythefire.tv/device');

  /// Bytes left where [dir] is; null when unknown.
  Future<int?> freeSpace(Directory dir) => _ask<int>(
    windows: () => _window.invokeMethod('freeSpace', dir.path),
    android: () => _device.invokeMethod('freeSpace', {'path': dir.path}),
  );

  /// While [title] downloads, the computer does not sleep, and Android lets
  /// the app go on in the background, with a notification. Null: over.
  Future<void> keepGoing(String? title) => _ask<void>(
    windows: () => _window.invokeMethod('keepAwake', title != null),
    android: () => _device.invokeMethod('keepDownloading', {'title': title}),
  );

  Future<T?> _ask<T>({
    required Future<T?> Function() windows,
    required Future<T?> Function() android,
  }) async {
    try {
      if (Platform.isWindows) return await windows();
      if (Platform.isAndroid) return await android();
    } on Object {
      // An older app shell, or the tests.
    }
    return null;
  }
}

final downloadHostProvider = Provider((ref) => const DownloadHost());
