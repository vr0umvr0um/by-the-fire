import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// Saves a text file in the user's Downloads folder and returns where it
/// went, as shown to the user.
Future<String> saveDownload(String name, String content) async {
  if (Platform.isAndroid) {
    final where = await const MethodChannel('app.bythefire.tv/device')
        .invokeMethod<String>('saveDownload', {
          'name': name,
          'bytes': Uint8List.fromList(utf8.encode(content)),
        });
    if (where == null) throw const FileSystemException('Enregistrement refusé');
    return where;
  }
  final home =
      Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
  final dir = Directory(
    home == null
        ? Directory.systemTemp.path
        : '$home${Platform.pathSeparator}Downloads',
  );
  await dir.create(recursive: true);
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  await file.writeAsString(content);
  return file.path;
}
