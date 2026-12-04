import 'dart:convert';
import 'dart:typed_data';

/// Thrown when a response is not the expected JSON array.
class NotAJsonArrayException implements Exception {
  NotAJsonArrayException(this.start);

  /// Beginning of the response, for diagnostics.
  final String start;

  @override
  String toString() => 'Expected a JSON array, got: $start';
}

/// Splits a JSON array of objects, received as a byte stream, into the raw
/// bytes of each object, without ever decoding the whole array.
///
/// A very large Xtream list (hundreds of thousands of entries, tens of
/// megabytes) is therefore processed with a memory use close to the size of
/// one entry.
Stream<Uint8List> splitJsonArrayObjects(Stream<List<int>> input) async* {
  const openBrace = 0x7B, closeBrace = 0x7D;
  const openBracket = 0x5B, closeBracket = 0x5D;
  const quote = 0x22, backslash = 0x5C;

  var started = false; // seen the opening '['
  var finished = false;
  var depth = 0; // 1 = inside the array
  var inString = false;
  var escaped = false;
  final head = BytesBuilder(copy: true); // response start, for errors
  final current = BytesBuilder(copy: false);
  var capturing = false;

  await for (final chunk in input) {
    if (finished) continue;
    var segmentStart = -1;
    for (var i = 0; i < chunk.length; i++) {
      final b = chunk[i];
      if (!started) {
        if (b == 0x20 ||
            b == 0x0A ||
            b == 0x0D ||
            b == 0x09 ||
            b == 0xEF ||
            b == 0xBB ||
            b == 0xBF) {
          continue; // whitespace or UTF-8 BOM
        }
        if (b != openBracket) {
          head.add(chunk.sublist(i, (i + 200).clamp(0, chunk.length)));
          throw NotAJsonArrayException(
            utf8.decode(head.takeBytes(), allowMalformed: true),
          );
        }
        started = true;
        depth = 1;
        continue;
      }
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (b == backslash) {
          escaped = true;
        } else if (b == quote) {
          inString = false;
        }
        continue;
      }
      switch (b) {
        case quote:
          inString = true;
        case openBrace || openBracket:
          if (depth == 1 && b == openBrace) {
            capturing = true;
            segmentStart = i;
          }
          depth++;
        case closeBrace || closeBracket:
          depth--;
          if (depth == 1 && capturing && b == closeBrace) {
            final start = segmentStart >= 0 ? segmentStart : 0;
            current.add(
              Uint8List.sublistView(
                chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
                start,
                i + 1,
              ),
            );
            yield current.takeBytes();
            capturing = false;
            segmentStart = -1;
          } else if (depth == 0) {
            finished = true;
          }
      }
      if (finished) break;
    }
    if (capturing) {
      final start = segmentStart >= 0 ? segmentStart : 0;
      current.add(Uint8List.fromList(chunk.sublist(start)));
    }
  }
  if (!started) throw NotAJsonArrayException('(empty response)');
}
