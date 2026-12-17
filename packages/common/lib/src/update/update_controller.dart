import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'updater.dart';

sealed class UpdateState {
  const UpdateState();
}

class UpdateIdle extends UpdateState {
  const UpdateIdle();
}

class UpdateChecking extends UpdateState {
  const UpdateChecking();
}

class UpdateUpToDate extends UpdateState {
  UpdateUpToDate({DateTime? checkedAt})
    : checkedAt = checkedAt ?? DateTime.now();

  /// When GitHub said so: the app may stay open for days.
  final DateTime checkedAt;
}

class UpdateAvailable extends UpdateState {
  const UpdateAvailable(this.update);
  final AvailableUpdate update;
}

class UpdateDownloading extends UpdateState {
  const UpdateDownloading(this.update, this.progress);
  final AvailableUpdate update;
  final double progress;
}

/// The installer is running (Windows: the app is about to close).
class UpdateInstalling extends UpdateState {
  const UpdateInstalling(this.update);
  final AvailableUpdate update;
}

class UpdateFailed extends UpdateState {
  const UpdateFailed(this.message, [this.update]);
  final String message;
  final AvailableUpdate? update;
}

/// The updater of an app ([tvUpdates], [trackerUpdates]).
final updaterProvider = Provider.family<Updater, UpdateTarget>((ref, target) {
  final updater = Updater(target);
  ref.onDispose(updater.close);
  return updater;
});

final updateControllerProvider =
    NotifierProvider.family<UpdateController, UpdateState, UpdateTarget>(
      UpdateController.new,
    );

class UpdateController extends Notifier<UpdateState> {
  UpdateController(this.target);

  final UpdateTarget target;

  @override
  UpdateState build() => const UpdateIdle();

  Updater get _updater => ref.read(updaterProvider(target));

  bool get supported => _updater.supported;

  /// Looks for a newer version. Returns it, or null.
  Future<AvailableUpdate?> check() async {
    if (!supported || state is UpdateDownloading || state is UpdateInstalling) {
      return null;
    }
    state = const UpdateChecking();
    try {
      final update = await _updater.check();
      state = update == null ? UpdateUpToDate() : UpdateAvailable(update);
      return update;
    } on Object catch (e) {
      state = UpdateFailed(updateErrorMessage(e));
      return null;
    }
  }

  /// Downloads, checks and installs [update]. On Windows the app quits so
  /// that the installer can replace it; the new version starts by itself.
  Future<void> install(AvailableUpdate update) async {
    final updater = _updater;
    try {
      state = UpdateDownloading(update, 0);
      // Android: the folder update_paths.xml shares with the installer.
      // Windows: the temp folder is shared by both apps.
      final dir = Directory(
        '${(await getTemporaryDirectory()).path}${Platform.pathSeparator}'
        '${Platform.isAndroid ? 'updates' : '${updater.target.filePrefix}-updates'}',
      );
      if (await dir.exists()) await dir.delete(recursive: true);
      final file = await updater.download(
        update,
        dir,
        onProgress: (p) => state = UpdateDownloading(update, p),
      );
      state = UpdateInstalling(update);
      await updater.install(file);
      if (Platform.isWindows) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await SystemNavigator.pop();
        exit(0);
      }
      // Android: the system installer is on screen; if it is dismissed the
      // update stays available.
      state = UpdateAvailable(update);
    } on Object catch (e) {
      state = UpdateFailed(updateErrorMessage(e), update);
    }
  }
}

/// What went wrong with GitHub or the installation, in words.
String updateErrorMessage(Object e) => switch (e) {
  UpdateException(:final message) => message,
  SocketException() ||
  HttpException() ||
  TlsException() => 'Pas de connexion à GitHub. Réessaie plus tard.',
  _ => 'Opération impossible : $e',
};
