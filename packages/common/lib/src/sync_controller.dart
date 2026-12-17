import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_providers.dart';

/// The app's Google Cloud client, given at build time (GitHub secrets).
/// Without it (local builds) the synchronisation is not offered.
const googleClient = GoogleClient(
  id: String.fromEnvironment('GOOGLE_CLIENT_ID'),
  secret: String.fromEnvironment('GOOGLE_CLIENT_SECRET'),
);

/// [googleClient], replaced in the tests.
final googleClientProvider = Provider<GoogleClient>((ref) => googleClient);

class SyncStatus {
  const SyncStatus({
    this.available = false,
    this.connected = false,
    this.refused = false,
    this.running = false,
    this.code,
    this.last,
    this.error,
    this.pending = 0,
  });

  /// This build can synchronise.
  final bool available;
  final bool connected;

  /// Connected here, but Google no longer accepts the access: sign in again.
  final bool refused;
  final bool running;

  /// While signing in: the code to type on google.com/device.
  final DeviceCode? code;
  final DateTime? last;
  final String? error;

  /// Sources of other devices not added here.
  final int pending;

  SyncStatus copyWith({
    bool? connected,
    bool? refused,
    bool? running,
    DeviceCode? Function()? code,
    DateTime? last,
    String? Function()? error,
    int? pending,
  }) => SyncStatus(
    available: available,
    connected: connected ?? this.connected,
    refused: refused ?? this.refused,
    running: running ?? this.running,
    code: code == null ? this.code : code(),
    last: last ?? this.last,
    error: error == null ? this.error : error(),
    pending: pending ?? this.pending,
  );
}

final syncControllerProvider = NotifierProvider<SyncController, SyncStatus>(
  SyncController.new,
);

/// Synchronisation with the other devices through the hidden folder of
/// the user's Google Drive: at start, after each change, on leaving and
/// coming back, and every ten minutes.
class SyncController extends Notifier<SyncStatus> {
  /// How long to wait after a change: a series of edits travels at once.
  static const settle = Duration(seconds: 15);
  static const every = Duration(minutes: 10);

  /// Offline, as when the app opens before the phone's network is back:
  /// tried again after these, then at the usual pace.
  static const offlineRetries = [
    Duration(seconds: 5),
    Duration(seconds: 20),
    Duration(minutes: 1),
  ];

  GoogleAuth? _auth;
  String? _refresh;
  Timer? _soon;
  Timer? _periodic;
  Completer<void>? _cancelSignIn;
  bool _again = false;
  int _offlineTries = 0;

  @override
  SyncStatus build() {
    ref.onDispose(() {
      _soon?.cancel();
      _periodic?.cancel();
      _cancelSignIn?.complete();
      _auth?.close();
    });
    if (!ref.read(googleClientProvider).isConfigured) return const SyncStatus();
    ref.listen(userDataRevisionProvider, (_, _) => _schedule());
    ref.listen(catalogRevisionProvider, (_, _) => _schedule());
    final lifecycle = AppLifecycleListener(
      onHide: () {
        if (_soon?.isActive ?? false) unawaited(sync());
      },
      onResume: () {
        final last = state.last;
        if (last == null ||
            DateTime.now().difference(last) > const Duration(minutes: 1)) {
          unawaited(sync());
        }
      },
    );
    ref.onDispose(lifecycle.dispose);
    unawaited(_restore());
    return SyncStatus(
      available: true,
      pending: ref.read(catalogStoreProvider).pendingSources().length,
    );
  }

  GoogleAuth get _google =>
      _auth ??= GoogleAuth(ref.read(googleClientProvider));

  Future<void> _restore() async {
    _refresh = await ref.read(appSecretsProvider).googleRefreshToken();
    if (_refresh == null) return;
    state = state.copyWith(connected: true);
    _periodic = Timer.periodic(every, (_) => sync());
    await sync();
  }

  void _schedule() {
    if (!state.connected) return;
    _soon?.cancel();
    _soon = Timer(settle, sync);
  }

  /// Signs in with a code typed on another screen, then synchronises.
  Future<void> connect() async {
    if (state.code != null) return;
    state = state.copyWith(error: () => null);
    try {
      final code = await _google.start();
      final cancel = _cancelSignIn = Completer<void>();
      state = state.copyWith(code: () => code);
      final token = await _google.finish(code, cancelled: cancel.future);
      if (token == null) return; // Cancelled.
      _refresh = token;
      await ref.read(appSecretsProvider).saveGoogleRefreshToken(token);
      state = state.copyWith(connected: true, refused: false, code: () => null);
      _periodic?.cancel();
      _periodic = Timer.periodic(every, (_) => sync());
      await sync();
    } on GoogleException catch (e) {
      state = state.copyWith(code: () => null, error: () => e.message);
    } catch (_) {
      state = state.copyWith(
        code: () => null,
        error: () => 'Connexion impossible pour l’instant. Recommence.',
      );
    } finally {
      _cancelSignIn = null;
    }
  }

  void cancelConnect() {
    _cancelSignIn?.complete();
    _cancelSignIn = null;
    state = state.copyWith(code: () => null);
  }

  /// Stops synchronising here. What was shared stays in the Drive for the
  /// other devices. The base stays too: without it, the next connection
  /// would date everything here from that moment and overwrite what the
  /// other devices changed meanwhile.
  Future<void> disconnect() async {
    _soon?.cancel();
    _periodic?.cancel();
    _refresh = null;
    _google.forget();
    await ref.read(appSecretsProvider).saveGoogleRefreshToken(null);
    state = SyncStatus(available: true, pending: state.pending);
  }

  Future<void> sync() async {
    final refresh = _refresh;
    if (refresh == null) return;
    if (state.running) {
      _again = true; // Once this one is done.
      return;
    }
    _soon?.cancel();
    state = state.copyWith(running: true, error: () => null);
    final store = ref.read(catalogStoreProvider);
    final drive = DriveSyncFile(
      () => _google.accessToken(refresh),
      onRefused: _google.forget,
    );
    try {
      final report = await SyncEngine(
        store,
        drive,
        path: ref.read(dbPathProvider),
      ).run();
      _offlineTries = 0;
      state = state.copyWith(
        running: false,
        refused: false,
        last: DateTime.now(),
        pending: report.pending,
      );
      if (report.applied > 0) {
        ref.read(catalogRevisionProvider.notifier).bump();
        ref.read(userDataRevisionProvider.notifier).bump();
      }
    } on GoogleException catch (e) {
      state = state.copyWith(
        running: false,
        refused: e.signedOut ? true : null,
        error: () => e.message,
      );
      if (e.offline && _offlineTries < offlineRetries.length) {
        _soon = Timer(offlineRetries[_offlineTries++], sync);
      }
    } catch (_) {
      // Anything else (a bad file, a bug): never stuck « en cours », the
      // next change or the next ten minutes try again.
      state = state.copyWith(
        running: false,
        error: () => 'Synchronisation impossible pour l’instant.',
      );
    } finally {
      drive.close();
    }
    if (_again) {
      _again = false;
      _schedule();
    }
  }
}
