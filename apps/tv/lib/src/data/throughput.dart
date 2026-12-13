import 'dart:async';
import 'dart:io';

/// What a few seconds of a stream gave.
class Throughput {
  const Throughput(this.bytes, this.elapsed);

  final int bytes;
  final Duration elapsed;

  double get mbps =>
      elapsed.inMicroseconds == 0 ? 0 : bytes * 8 / elapsed.inMicroseconds;
}

/// Reads [url] for [window] at most, or up to [maxBytes]. Null for an HLS
/// playlist: a few lines of text say nothing of the speed.
Future<Throughput?> measureThroughput(
  Uri url, {
  Map<String, String> headers = const {},
  Duration window = const Duration(seconds: 5),
  int maxBytes = 16 * 1024 * 1024,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final request = await client.getUrl(url);
    headers.forEach(request.headers.set);
    final response = await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode >= 400) {
      throw HttpException('HTTP ${response.statusCode}', uri: url);
    }
    final type = response.headers.contentType?.subType ?? '';
    if (url.path.endsWith('.m3u8') || type.contains('mpegurl')) return null;

    final watch = Stopwatch()..start();
    var bytes = 0;
    final done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    final timer = Timer(window, finish);
    final subscription = response.listen(
      (chunk) {
        bytes += chunk.length;
        if (bytes >= maxBytes) finish();
      },
      onError: (Object e, StackTrace s) {
        if (!done.isCompleted) done.completeError(e, s);
      },
      onDone: finish,
    );
    try {
      await done.future;
    } finally {
      timer.cancel();
      watch.stop();
      unawaited(subscription.cancel());
    }
    return Throughput(bytes, watch.elapsed);
  } finally {
    client.close(force: true);
  }
}
