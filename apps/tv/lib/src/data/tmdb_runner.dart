import 'dart:async';
import 'dart:isolate';

import 'package:btf_catalog/btf_catalog.dart';

/// Key built into release builds (GitHub secret `TMDB_API_KEY`), if any.
/// A key saved in the settings takes precedence.
const builtInTmdbKey = String.fromEnvironment('TMDB_API_KEY');

sealed class TmdbEvent {
  const TmdbEvent();
}

class TmdbProgressed extends TmdbEvent {
  const TmdbProgressed(this.done, this.total, this.matched, this.refreshing);
  final int done;
  final int total;
  final int matched;
  final int refreshing;
}

class TmdbFinished extends TmdbEvent {
  const TmdbFinished(this.matched, this.total);
  final int matched;
  final int total;
}

class TmdbFailed extends TmdbEvent {
  const TmdbFailed(this.message, {this.badKey = false});
  final String message;
  final bool badKey;
}

/// Runs the TMDB matching in a background isolate with its own database
/// connection. It can take a while on a huge playlist (a few requests per
/// title); what is found is kept, so a stopped run resumes where it was.
class TmdbRunner {
  TmdbRunner._(this._port, this.events);

  final ReceivePort _port;
  Isolate? _isolate;
  final Stream<TmdbEvent> events;

  static TmdbRunner start({
    required String dbPath,
    required String key,
    required String language,
  }) {
    final port = ReceivePort();
    final controller = StreamController<TmdbEvent>();
    final runner = TmdbRunner._(port, controller.stream);
    port.listen((message) {
      final m = message! as List;
      final event = switch (m[0]) {
        'progress' => TmdbProgressed(
          m[1] as int,
          m[2] as int,
          m[3] as int,
          m[4] as int,
        ),
        'finished' => TmdbFinished(m[1] as int, m[2] as int),
        _ => TmdbFailed(m[1] as String, badKey: m[2] as bool),
      };
      controller.add(event);
      if (event is! TmdbProgressed) {
        port.close();
        controller.close();
        runner._isolate?.kill();
      }
    });
    Isolate.spawn(_main, (
      port.sendPort,
      dbPath,
      key,
      language,
    ), debugName: 'tmdb-match').then(
      (i) => runner._isolate = i,
      onError: (Object e) {
        controller
          ..add(TmdbFailed('$e'))
          ..close();
        port.close();
      },
    );
    return runner;
  }

  /// Stops the run; what was found so far is kept.
  void stop() {
    _isolate?.kill(priority: Isolate.immediate);
    _port.close();
  }

  static Future<void> _main((SendPort, String, String, String) args) async {
    final (send, dbPath, key, language) = args;
    CatalogStore? store;
    final client = TmdbClient(key, language: language);
    try {
      store = CatalogStore.open(dbPath);
      var total = 0;
      final matcher = TmdbMatcher(
        store: store,
        client: client,
        onProgress: (p) {
          total = p.total;
          send.send(['progress', p.done, p.total, p.matched, p.refreshing]);
        },
      );
      final matched = await matcher.run();
      send.send(['finished', matched, total]);
    } on TmdbException catch (e) {
      send.send([
        'failed',
        e.isAuthError ? 'Clé TMDB refusée.' : 'TMDB injoignable.',
        e.isAuthError,
      ]);
    } catch (e) {
      send.send(['failed', 'Correspondance TMDB interrompue : $e', false]);
    } finally {
      client.close();
      store?.close();
    }
  }
}
