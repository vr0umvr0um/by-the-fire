import 'dart:async';
import 'dart:io';

import 'package:xml/xml_events.dart';

/// One programme of the guide.
class EpgProgramme {
  const EpgProgramme({
    required this.start,
    required this.stop,
    required this.title,
    this.description,
    this.category,
  });

  final DateTime start;
  final DateTime stop;
  final String title;
  final String? description;

  /// The guide's first category (« Film », « Sport », « Magazine »…).
  final String? category;

  /// The kind of programme, read from [category].
  EpgGenre get genre => EpgGenre.of(category);

  bool isOnAir(DateTime now) => !now.isBefore(start) && now.isBefore(stop);

  /// The same programme, [by] later.
  EpgProgramme shifted(Duration by) => by == Duration.zero
      ? this
      : EpgProgramme(
          start: start.add(by),
          stop: stop.add(by),
          title: title,
          description: description,
          category: category,
        );

  /// Share already shown, from 0 to 1.
  double progress(DateTime now) {
    final total = stop.difference(start).inSeconds;
    if (total <= 0) return 0;
    return (now.difference(start).inSeconds / total).clamp(0, 1).toDouble();
  }
}

/// Broad kinds of programmes, for colours and filters of the guide.
enum EpgGenre {
  movie('Films'),
  series('Séries'),
  sport('Sport'),
  news('Info'),
  kids('Jeunesse'),
  documentary('Docs'),
  other('Autres');

  const EpgGenre(this.label);
  final String label;

  static const _words = <EpgGenre, List<String>>{
    // Before « film »: « téléfilm » is still a film, « film d'animation »
    // for children is a film too.
    movie: ['film', 'movie', 'cinéma', 'cinema'],
    kids: ['jeunesse', 'enfant', 'children', 'kids', 'dessin anim', 'cartoon'],
    series: ['série', 'serie', 'feuilleton', 'sitcom', 'soap'],
    sport: [
      'sport', 'football', 'rugby', 'tennis', 'basket', 'cyclisme', //
      'formule 1', 'golf', 'boxe', 'handball',
    ],
    news: ['info', 'news', 'journal', 'actualit', 'météo', 'politique'],
    documentary: ['document', 'découverte', 'nature', 'histoire', 'science'],
  };

  /// The genre a guide category names; [other] when none.
  static EpgGenre of(String? category) {
    if (category == null || category.isEmpty) return other;
    final c = category.toLowerCase();
    for (final MapEntry(:key, :value) in _words.entries) {
      if (value.any(c.contains)) return key;
    }
    return other;
  }
}

/// What an XMLTV file holds, in order.
sealed class XmltvRecord {
  const XmltvRecord();
}

class XmltvChannel extends XmltvRecord {
  const XmltvChannel(this.id, this.name, [this.icon]);
  final String id;

  /// First display name, or the id.
  final String name;

  /// Logo URL of the channel, if the guide gives one.
  final String? icon;
}

class XmltvProgramme extends XmltvRecord {
  const XmltvProgramme(this.channel, this.programme);
  final String channel;
  final EpgProgramme programme;
}

/// Reads an XMLTV guide as it downloads, gzip or not: a guide of several
/// hundred megabytes is never held in memory.
Stream<XmltvRecord> readXmltv(Stream<List<int>> bytes) async* {
  String? channelId;
  String? channelName;
  String? channelIcon;
  String? programmeChannel;
  DateTime? start;
  DateTime? stop;
  String? title;
  String? description;
  String? category;
  String? field;
  final text = StringBuffer();

  await for (final events in gunzipIfNeeded(bytes).toXmlEvents()) {
    for (final event in events) {
      switch (event) {
        case XmlStartElementEvent(:final name, :final attributes):
          String? attribute(String n) =>
              attributes.where((a) => a.name == n).firstOrNull?.value;
          switch (name) {
            case 'channel':
              channelId = attribute('id');
              channelName = null;
              channelIcon = null;
            case 'icon' when channelId != null:
              channelIcon ??= _clean(attribute('src') ?? '');
            case 'programme':
              programmeChannel = attribute('channel');
              start = parseXmltvTime(attribute('start'));
              stop = parseXmltvTime(attribute('stop'));
              title = null;
              description = null;
              category = null;
            case 'display-name' || 'title' || 'desc' || 'category':
              field = name;
              text.clear();
          }
          if (event.isSelfClosing) field = null;
        case XmlTextEvent(:final value) when field != null:
          text.write(value);
        case XmlCDATAEvent(:final value) when field != null:
          text.write(value);
        case XmlEndElementEvent(:final name):
          switch (name) {
            case 'display-name' when channelId != null:
              channelName ??= _clean(text.toString());
              field = null;
            case 'title' when programmeChannel != null:
              title ??= _clean(text.toString());
              field = null;
            case 'desc' when programmeChannel != null:
              description ??= _clean(text.toString());
              field = null;
            case 'category' when programmeChannel != null:
              category ??= _clean(text.toString());
              field = null;
            case 'channel':
              final id = channelId;
              if (id != null && id.isNotEmpty) {
                yield XmltvChannel(id, channelName ?? id, channelIcon);
              }
              channelId = null;
            case 'programme':
              final channel = programmeChannel;
              if (channel != null &&
                  start != null &&
                  stop != null &&
                  stop.isAfter(start)) {
                yield XmltvProgramme(
                  channel,
                  EpgProgramme(
                    start: start,
                    stop: stop,
                    title: title ?? '',
                    description: description,
                    category: category,
                  ),
                );
              }
              programmeChannel = null;
            default:
              if (name == field) field = null;
          }
        default:
      }
    }
  }
}

String? _clean(String s) {
  final t = s.trim();
  return t.isEmpty ? null : t;
}

/// `20261204183000 +0100` (seconds and offset optional) in UTC.
DateTime? parseXmltvTime(String? value) {
  if (value == null) return null;
  final m = RegExp(
    r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?\s*([+-])?(\d{2})?(\d{2})?',
  ).firstMatch(value.trim());
  if (m == null) return null;
  int n(int i) => int.parse(m[i] ?? '0');
  final local = DateTime.utc(n(1), n(2), n(3), n(4), n(5), n(6));
  if (m[7] == null) return local;
  final offset = Duration(hours: n(8), minutes: n(9));
  return m[7] == '+' ? local.subtract(offset) : local.add(offset);
}

/// Decompresses the stream if it starts with the gzip signature.
Stream<List<int>> gunzipIfNeeded(Stream<List<int>> input) async* {
  final it = StreamIterator(input);
  if (!await it.moveNext()) return;
  final first = it.current;
  Stream<List<int>> all() async* {
    yield first;
    while (await it.moveNext()) {
      yield it.current;
    }
  }

  final gz = first.length >= 2 && first[0] == 0x1f && first[1] == 0x8b;
  yield* gz ? all().transform(gzip.decoder) : all();
}
