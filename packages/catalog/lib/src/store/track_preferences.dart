import 'dart:convert';

import 'catalog_store.dart';
import '../tracking/watch_journal.dart';

/// The audio and subtitle languages chosen for a work (a series: every
/// episode plays with them). Shared with the other devices.
class TrackPreference {
  const TrackPreference({this.audio, this.subtitle});

  /// Audio language code as the stream names it (`fre`, `en`…).
  final String? audio;

  /// Subtitle language code; [none] for "no subtitles".
  final String? subtitle;

  static const none = 'no';

  Map<String, Object?> toJson() => {'audio': audio, 'subtitle': subtitle};

  static TrackPreference? fromJson(String? text) {
    if (text == null) return null;
    try {
      final j = jsonDecode(text) as Map<String, Object?>;
      return TrackPreference(
        audio: j['audio'] as String?,
        subtitle: j['subtitle'] as String?,
      );
    } on Object {
      return null;
    }
  }
}

extension TrackPreferences on CatalogStore {
  static String _key(int sourceId, String groupKey) =>
      'tracks.$sourceId.$groupKey';

  /// The source and the work of a setting written here; null for another.
  static (int, String)? parseKey(String key) {
    final m = RegExp(r'^tracks\.(\d+)\.(.+)$', dotAll: true).firstMatch(key);
    return m == null ? null : (int.parse(m[1]!), m[2]!);
  }

  TrackPreference? trackPreference(int sourceId, String groupKey) =>
      TrackPreference.fromJson(setting(_key(sourceId, groupKey)));

  /// Remembers one or both choices; a null one keeps what was there.
  void setTrackPreference(
    int sourceId,
    String groupKey, {
    String? audio,
    String? subtitle,
  }) {
    final old = trackPreference(sourceId, groupKey);
    final next = TrackPreference(
      audio: audio ?? old?.audio,
      subtitle: subtitle ?? old?.subtitle,
    );
    saveTrackPreference(sourceId, groupKey, next);
  }

  /// Both choices as they are; null forgets them.
  void saveTrackPreference(
    int sourceId,
    String groupKey,
    TrackPreference? preference,
  ) => setSetting(
    _key(sourceId, groupKey),
    preference == null ? null : jsonEncode(preference.toJson()),
  );
}

/// The index of the track in [languages] that matches [wanted] (same code,
/// or the same language written another way: `fr`, `fre`, `fra`), or null.
int? matchLanguage(List<String?> languages, String? wanted) {
  if (wanted == null) return null;
  final w = _base(wanted);
  for (final (i, l) in languages.indexed) {
    if (l != null && _base(l) == w) return i;
  }
  return null;
}

/// ISO 639-1 for the common ISO 639-2 codes; the rest as written.
String _base(String code) {
  final c = code.toLowerCase().trim();
  return const {
        'fre': 'fr',
        'fra': 'fr',
        'eng': 'en',
        'ger': 'de',
        'deu': 'de',
        'spa': 'es',
        'ita': 'it',
        'por': 'pt',
        'dut': 'nl',
        'nld': 'nl',
        'ara': 'ar',
        'tur': 'tr',
        'jpn': 'ja',
        'kor': 'ko',
        'chi': 'zh',
        'zho': 'zh',
        'rus': 'ru',
        'pol': 'pl',
      }[c] ??
      c;
}
