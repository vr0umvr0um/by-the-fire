import 'dart:convert';

import '../model.dart';

/// One playlist entry.
class M3uEntry {
  const M3uEntry({
    required this.name,
    required this.url,
    required this.kind,
    this.group,
    this.logo,
    this.tvgId,
    this.attributes = const {},
  });

  final String name;
  final String url;
  final ContentKind kind;
  final String? group;
  final String? logo;
  final String? tvgId;
  final Map<String, String> attributes;
}

const _videoFileExtensions = {
  'mp4',
  'mkv',
  'avi',
  'mov',
  'm4v',
  'webm',
  'wmv',
  'flv',
  'mpg',
  'mpeg',
};

final _attribute = RegExp(r'([A-Za-z0-9_-]+)="([^"]*)"');
final _episodeMarker = RegExp(r'\bS\d{1,2}\s?E\d{1,4}\b', caseSensitive: false);

/// Live, movie or episode, from the URL and the name.
ContentKind classifyM3uEntry(String url, String name) {
  final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
  if (path.contains('/series/')) return ContentKind.episode;
  if (path.contains('/movie/')) return ContentKind.movie;
  final dot = path.lastIndexOf('.');
  final ext = dot >= 0 ? path.substring(dot + 1) : '';
  if (_videoFileExtensions.contains(ext)) {
    return _episodeMarker.hasMatch(name)
        ? ContentKind.episode
        : ContentKind.movie;
  }
  return ContentKind.live;
}

/// Parses an M3U / M3U8 playlist line by line, so that very large files are
/// never held in memory.
Stream<M3uEntry> parseM3u(Stream<List<int>> bytes) async* {
  String? pendingInfo;
  String? pendingGroup;
  final lines = bytes
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());
  await for (var line in lines) {
    line = line.trim();
    if (line.isEmpty) continue;
    if (line.codeUnitAt(0) == 0xFEFF) line = line.substring(1);
    if (line.startsWith('#EXTINF')) {
      pendingInfo = line;
      continue;
    }
    if (line.startsWith('#EXTGRP:')) {
      pendingGroup = line.substring(8).trim();
      continue;
    }
    if (line.startsWith('#')) continue;

    final entry = _entry(line, pendingInfo, pendingGroup);
    pendingInfo = null;
    pendingGroup = null;
    yield entry;
  }
}

M3uEntry _entry(String url, String? info, String? extGroup) {
  final attributes = <String, String>{};
  var name = '';
  if (info != null) {
    // The name follows the first comma outside quotes.
    var inQuotes = false;
    var comma = -1;
    for (var i = 0; i < info.length; i++) {
      final c = info.codeUnitAt(i);
      if (c == 0x22) inQuotes = !inQuotes;
      if (c == 0x2C && !inQuotes) {
        comma = i;
        break;
      }
    }
    final head = comma >= 0 ? info.substring(0, comma) : info;
    name = comma >= 0 ? info.substring(comma + 1).trim() : '';
    for (final m in _attribute.allMatches(head)) {
      attributes[m[1]!.toLowerCase()] = m[2]!.trim();
    }
  }
  if (name.isEmpty) name = attributes['tvg-name'] ?? '';
  if (name.isEmpty) name = url;
  String? nonEmpty(String? s) => (s == null || s.isEmpty) ? null : s;
  return M3uEntry(
    name: name,
    url: url,
    kind: classifyM3uEntry(url, name),
    group: nonEmpty(attributes['group-title']) ?? nonEmpty(extGroup),
    logo: nonEmpty(attributes['tvg-logo']),
    tvgId: nonEmpty(attributes['tvg-id']),
    attributes: attributes,
  );
}
