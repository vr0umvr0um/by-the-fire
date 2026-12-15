import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('app.bythefire.tv/device');

/// Opens a YouTube link in SmartTube (Android); false when it is not
/// installed, or elsewhere.
Future<bool> openInSmartTube(Uri url) async {
  if (!Platform.isAndroid) return false;
  try {
    final opened = await _channel.invokeMethod<bool>('openInSmartTube', {
      'url': url.toString(),
    });
    return opened == true;
  } on Object {
    return false; // An older app shell.
  }
}

/// Thrown by [recognizeSpeech] on a device without speech recognition.
class SpeechUnavailable implements Exception {}

/// Listens through the system's speech recognition (Android): what was
/// heard, or null when nothing was.
Future<String?> recognizeSpeech() async {
  try {
    return await _channel.invokeMethod<String>('recognizeSpeech');
  } on PlatformException catch (e) {
    if (e.code == 'unavailable') throw SpeechUnavailable();
    return null;
  } on MissingPluginException {
    throw SpeechUnavailable();
  }
}

/// Whether the network is not the mobile data: Wi-Fi or cable. Always true
/// on a computer.
Future<bool> onWifi() async {
  if (!Platform.isAndroid) return true;
  try {
    return await _channel.invokeMethod<bool>('onWifi') ?? true;
  } on MissingPluginException {
    return true; // An older app shell.
  }
}

/// Whether By The Fire Tracker is installed beside this app (Android).
Future<bool> trackerInstalled() async {
  if (!Platform.isAndroid) return false;
  try {
    return await _channel.invokeMethod<bool>('trackerInstalled') ?? false;
  } on MissingPluginException {
    return false; // An older app shell.
  }
}
