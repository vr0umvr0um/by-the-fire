import 'dart:async';
import 'dart:isolate';

import 'package:btf_catalog/btf_catalog.dart';

import 'import_runner.dart' show redactSecrets;

sealed class GuideEvent {
  const GuideEvent();
}

class GuideProgressed extends GuideEvent {
  const GuideProgressed(this.programmes);
  final int programmes;
}

class GuideFinished extends GuideEvent {
  const GuideFinished(this.programmes);
  final int programmes;
}

class GuideFailed extends GuideEvent {
  const GuideFailed(this.message);
  final String message;
}

/// Reads a full XMLTV guide in a background isolate, with its own database
/// connection. The guide URL may hold a password: it never appears in the
/// messages.
class GuideRunner {
  GuideRunner._(this._port, this.events);

  final ReceivePort _port;
  Isolate? _isolate;
  final Stream<GuideEvent> events;

  static GuideRunner start({
    required String dbPath,
    required int sourceId,
    required String location,
  }) {
    final port = ReceivePort();
    final controller = StreamController<GuideEvent>();
    final runner = GuideRunner._(port, controller.stream);
    port.listen((message) {
      final m = message! as List;
      final event = switch (m[0]) {
        'progress' => GuideProgressed(m[1] as int),
        'finished' => GuideFinished(m[1] as int),
        _ => GuideFailed(m[1] as String),
      };
      controller.add(event);
      if (event is! GuideProgressed) {
        port.close();
        controller.close();
        runner._isolate?.kill();
      }
    });
    Isolate.spawn(_main, (
      port.sendPort,
      dbPath,
      sourceId,
      location,
    ), debugName: 'guide').then(
      (i) => runner._isolate = i,
      onError: (Object e) {
        controller
          ..add(GuideFailed('$e'))
          ..close();
        port.close();
      },
    );
    return runner;
  }

  void stop() {
    _isolate?.kill(priority: Isolate.immediate);
    _port.close();
  }

  static Future<void> _main((SendPort, String, int, String) args) async {
    final (send, dbPath, sourceId, location) = args;
    CatalogStore? store;
    try {
      store = CatalogStore.open(dbPath);
      final kept = await XmltvImporter(
        store: store,
        sourceId: sourceId,
        location: location,
        onProgress: (n) => send.send(['progress', n]),
      ).run();
      send.send(['finished', kept]);
    } catch (e) {
      send.send([
        'failed',
        redactSecrets('Guide illisible : $e', m3uLocation: location),
      ]);
    } finally {
      store?.close();
    }
  }
}
