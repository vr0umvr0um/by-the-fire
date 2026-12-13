import '../store/catalog_browse.dart';
import '../store/catalog_store.dart';
import '../tracking/watch_journal.dart';
import 'xmltv.dart';

/// A channel of the guide, to link a channel to it by hand.
class EpgChannel {
  const EpgChannel(this.id, this.name);
  final String id;
  final String name;
}

/// When the guide of a source was last read.
class EpgRefresh {
  const EpgRefresh({
    required this.refreshedAt,
    required this.programmeCount,
    required this.channelCount,
  });

  final DateTime refreshedAt;
  final int programmeCount;
  final int channelCount;
}

/// Setting: days of guide kept ahead, one of [guideDayChoices].
const guideDaysKey = 'epg.days';
const guideDayChoices = [1, 2, 3, 5, 7];

/// The programme guide: what is on now, next, and over the coming days.
extension CatalogEpg on CatalogStore {
  /// Days of guide kept ahead at the next reading, 3 by default.
  int get guideDays => switch (int.tryParse(setting(guideDaysKey) ?? '')) {
    final d? when guideDayChoices.contains(d) => d,
    _ => 3,
  };

  /// The programme on air ([now] included) and the one after, if known.
  ({EpgProgramme? current, EpgProgramme? next}) nowNext(
    int sourceId,
    String channel,
    DateTime now, {
    Duration? shift,
  }) {
    final rows = programmes(
      sourceId,
      channel,
      now,
      now.add(const Duration(days: 2)),
      limit: 2,
      shift: shift,
    );
    if (rows.isEmpty) return (current: null, next: null);
    final first = rows.first;
    if (first.isOnAir(now)) {
      return (current: first, next: rows.length > 1 ? rows[1] : null);
    }
    return (current: null, next: first);
  }

  /// How far the guide of a source is moved, for a provider whose times
  /// are off: set by hand, else the playlist's `tvg-shift`, else zero.
  Duration guideShift(int sourceId) => Duration(
    minutes:
        int.tryParse(
          setting('epg.shift.$sourceId') ??
              setting('epg.tvgshift.$sourceId') ??
              '',
        ) ??
        0,
  );

  /// Null: the playlist's `tvg-shift` again.
  void setGuideShift(int sourceId, Duration? shift) =>
      setSetting('epg.shift.$sourceId', shift?.inMinutes.toString());

  /// Whether the offset was set by hand.
  bool hasOwnGuideShift(int sourceId) => setting('epg.shift.$sourceId') != null;

  /// The `tvg-shift` the playlist gives (null: none).
  Duration? playlistGuideShift(int sourceId) =>
      switch (int.tryParse(setting('epg.tvgshift.$sourceId') ?? '')) {
        final minutes? => Duration(minutes: minutes),
        null => null,
      };

  void setPlaylistGuideShift(int sourceId, Duration? shift) =>
      setSetting('epg.tvgshift.$sourceId', shift?.inMinutes.toString());

  /// Programmes of a guide channel between [from] and [to], in order,
  /// moved by [shift] (by default [guideShift]).
  List<EpgProgramme> programmes(
    int sourceId,
    String channel,
    DateTime from,
    DateTime to, {
    int limit = 200,
    Duration? shift,
  }) {
    shift ??= guideShift(sourceId);
    return [
      for (final r in db.select(
        'SELECT start, stop, title, description, category FROM epg_programmes '
        'WHERE source_id = ? AND channel = ? AND stop > ? AND start < ? '
        'ORDER BY start LIMIT ?',
        [
          sourceId,
          channel,
          from.subtract(shift).millisecondsSinceEpoch,
          to.subtract(shift).millisecondsSinceEpoch,
          limit,
        ],
      ))
        EpgProgramme(
          start: DateTime.fromMillisecondsSinceEpoch(r['start'] as int),
          stop: DateTime.fromMillisecondsSinceEpoch(r['stop'] as int),
          title: r['title'] as String,
          description: r['description'] as String?,
          category: r['category'] as String?,
        ).shifted(shift),
    ];
  }

  /// Whether the guide of the source says what kind each programme is.
  bool hasEpgCategories(int sourceId) => db.select(
    'SELECT 1 FROM epg_programmes WHERE source_id = ? '
    'AND category IS NOT NULL LIMIT 1',
    [sourceId],
  ).isNotEmpty;

  /// Whether the guide knows [channel] until at least [until].
  bool hasGuideUntil(int sourceId, String channel, DateTime until) => db.select(
    'SELECT 1 FROM epg_programmes WHERE source_id = ? AND channel = ? '
    'AND stop >= ? LIMIT 1',
    [
      sourceId,
      channel,
      until.subtract(guideShift(sourceId)).millisecondsSinceEpoch,
    ],
  ).isNotEmpty;

  /// Saves the programmes of one channel (short guide of an Xtream
  /// channel), replacing those they overlap. Old programmes are dropped.
  void saveProgrammes(
    int sourceId,
    String channel,
    List<EpgProgramme> programmes,
  ) {
    if (programmes.isEmpty) return;
    final from = programmes
        .map((p) => p.start.millisecondsSinceEpoch)
        .reduce((a, b) => a < b ? a : b);
    final to = programmes
        .map((p) => p.stop.millisecondsSinceEpoch)
        .reduce((a, b) => a > b ? a : b);
    db.execute('BEGIN IMMEDIATE');
    try {
      db.execute(
        'DELETE FROM epg_programmes WHERE source_id = ? AND channel = ? '
        'AND ((start < ? AND stop > ?) OR stop < ?)',
        [
          sourceId,
          channel,
          to,
          from,
          DateTime.now()
              .subtract(const Duration(days: 1))
              .millisecondsSinceEpoch,
        ],
      );
      final insert = db.prepare(
        'INSERT OR REPLACE INTO epg_programmes '
        '(source_id, channel, start, stop, title, description) '
        'VALUES (?, ?, ?, ?, ?, ?)',
      );
      for (final p in programmes) {
        insert.execute([
          sourceId,
          channel,
          p.start.millisecondsSinceEpoch,
          p.stop.millisecondsSinceEpoch,
          p.title,
          p.description,
        ]);
      }
      insert.close();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Guide channels whose name or id contains [query].
  List<EpgChannel> epgChannels(int sourceId, String query, {int limit = 50}) {
    final like = '%${query.trim().replaceAll('%', '').replaceAll('_', '')}%';
    return [
      for (final r in db.select(
        'SELECT id, name FROM epg_channels WHERE source_id = ? '
        'AND (name LIKE ? OR id LIKE ?) ORDER BY length(name), name LIMIT ?',
        [sourceId, like, like, limit],
      ))
        EpgChannel(r['id'] as String, r['name'] as String),
    ];
  }

  int epgChannelCount(int sourceId) =>
      db
              .select('SELECT COUNT(*) FROM epg_channels WHERE source_id = ?', [
                sourceId,
              ])
              .first
              .columnAt(0)
          as int;

  /// Guide channels the channels of a source point to (lower case).
  Set<String> wantedEpgChannels(int sourceId) => {
    for (final r in db.select(
      '''
      SELECT DISTINCT lower(COALESCE(ie.epg_id, i.epg_id)) AS id
      FROM items i LEFT JOIN item_edits ie ON ie.source_id = i.source_id
        AND ie.kind = i.kind AND ie.external_id = i.external_id
      WHERE i.source_id = ? AND i.kind = 'live'
        AND COALESCE(ie.epg_id, i.epg_id) <> ''
      ''',
      [sourceId],
    ))
      r['id'] as String,
  };

  /// Forgets the full guide of a source (when it no longer has one).
  void clearGuide(int sourceId) {
    for (final table in [
      'epg_programmes',
      'epg_channels',
      'epg_icons',
      'epg_refreshes',
    ]) {
      db.execute('DELETE FROM $table WHERE source_id = ?', [sourceId]);
    }
  }

  /// Channels (stream ids) of a source sharing guide id [epgId], those
  /// with the provider's own id first: where to ask for a short guide when
  /// one copy of a channel has none.
  List<String> streamsOfGuide(int sourceId, String epgId, {int limit = 4}) => [
    for (final r in db.select(
      "SELECT external_id FROM items WHERE source_id = ? AND kind = 'live' "
      'AND lower(epg_id) = ? ORDER BY position LIMIT ?',
      [sourceId, epgId.toLowerCase(), limit],
    ))
      r['external_id'] as String,
  ];

  EpgRefresh? epgRefresh(int sourceId) {
    final rows = db.select('SELECT * FROM epg_refreshes WHERE source_id = ?', [
      sourceId,
    ]);
    if (rows.isEmpty) return null;
    final r = rows.first;
    return EpgRefresh(
      refreshedAt: DateTime.fromMillisecondsSinceEpoch(
        r['refreshed_at'] as int,
      ),
      programmeCount: r['programme_count'] as int,
      channelCount: r['channel_count'] as int,
    );
  }

  /// The channel's programmes on air now and next (see [nowNext]).
  ({EpgProgramme? current, EpgProgramme? next}) nowNextOf(
    CatalogItem item,
    DateTime now, {
    Duration? shift,
  }) => nowNext(item.sourceId, item.epgKey, now, shift: shift);
}
