import 'dart:io';

import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'update/updater.dart';

/// The errors the app did not handle, in a small file on the device: never
/// sent anywhere, copied from the settings when something went wrong.
class CrashLog {
  CrashLog(this.file);

  final File file;

  /// The log of this app, beside its database; set by [install].
  static CrashLog? current;

  static const _maxLength = 64 * 1024;

  /// Keeps Flutter's and the platform's errors from now on, in [file].
  static void install(File file) {
    final log = current = CrashLog(file);
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      log.record(details.exception, details.stack);
      previous?.call(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      log.record(error, stack);
      return false;
    };
  }

  /// Adds [error] at the end, the oldest lines dropped past 64 kB.
  void record(Object error, StackTrace? stack) {
    try {
      final entry =
          '--- ${DateTime.now().toIso8601String()} · version '
          '${currentVersion.isEmpty ? 'développement' : currentVersion}\n'
          '${redactCredentials('$error')}\n${stack ?? ''}\n';
      final all = (file.existsSync() ? file.readAsStringSync() : '') + entry;
      file.writeAsStringSync(
        all.length > _maxLength ? all.substring(all.length - _maxLength) : all,
      );
    } on Object {
      // A log that cannot be written must not crash the app in turn.
    }
  }

  String read() {
    try {
      return file.existsSync() ? file.readAsStringSync() : '';
    } on Object {
      return '';
    }
  }

  void clear() {
    try {
      if (file.existsSync()) file.deleteSync();
    } on Object {
      // Nothing to clear.
    }
  }
}

/// [text] without the passwords and accounts it may hold: query
/// parameters, `user:password@`, and Xtream's `/live/user/password/`.
String redactCredentials(String text) => text
    .replaceAllMapped(
      RegExp(
        r'\b(password|pass|pwd|username|user)=[^&\s]+',
        caseSensitive: false,
      ),
      (m) => '${m[1]}=***',
    )
    .replaceAll(RegExp(r'//[^/\s:@]+:[^/\s@]+@'), '//***:***@')
    .replaceAllMapped(
      RegExp(r'/(live|movie|series|timeshift)/[^/\s]+/[^/\s]+/'),
      (m) => '/${m[1]}/***/***/',
    );

/// Settings: the last errors, to copy and send by hand, or to clear.
/// Nothing when there is none.
class CrashLogTile extends StatefulWidget {
  const CrashLogTile({super.key});

  @override
  State<CrashLogTile> createState() => _CrashLogTileState();
}

class _CrashLogTileState extends State<CrashLogTile> {
  @override
  Widget build(BuildContext context) {
    final log = CrashLog.current;
    final text = log?.read() ?? '';
    if (log == null || text.isEmpty) return const SizedBox.shrink();
    final count = '--- '.allMatches(text).length;
    return ListTile(
      leading: const Icon(Icons.bug_report_outlined),
      title: const Text('Rapport d’erreurs'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$count erreur${count > 1 ? 's' : ''} gardée${count > 1 ? 's' : ''} '
            'sur cet appareil, rien n’est envoyé.',
            style: const TextStyle(color: BtfColors.blush),
          ),
          Wrap(
            spacing: 4,
            children: [
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: text));
                  if (!context.mounted) return;
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    const SnackBar(content: Text('Rapport copié')),
                  );
                },
                child: const Text('Copier'),
              ),
              TextButton(
                onPressed: () => setState(log.clear),
                child: const Text('Effacer'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
