import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import 'data.dart';

/// Local setting (not synchronised): episode notifications, on by default.
const notifySetting = 'tracker.notify';

/// Days ahead with notifications planned; Android keeps a limited number.
const notifyDays = 30;
const notifyMax = 50;

/// Hour of the day the reminder is shown, local time.
const notifyHour = 9;

/// Whether the release notifications are on.
final notifyEnabledProvider = NotifierProvider<NotifyEnabled, bool>(
  NotifyEnabled.new,
);

class NotifyEnabled extends Notifier<bool> {
  @override
  bool build() => ref.watch(catalogStoreProvider).setting(notifySetting) != '0';

  void set(bool on) {
    ref.read(catalogStoreProvider).setSetting(notifySetting, on ? null : '0');
    state = on;
  }
}

/// A reminder: an episode on its air day.
class PlannedNotification {
  const PlannedNotification(this.id, this.at, this.title, this.body);

  final int id;
  final DateTime at;
  final String title;
  final String body;
}

/// A stable id for an episode, within Android's 31 bits.
int notificationId(int tmdbId, int season, int episode) =>
    ((tmdbId * 1009 + season) * 1013 + episode) & 0x7fffffff;

/// The reminders for [episodes]: at [notifyHour] on the air day, those
/// still ahead of [now], not watched yet, at most [notifyMax].
List<PlannedNotification> plannedNotifications(
  Iterable<CalendarEpisode> episodes,
  DateTime now,
) {
  final out = <PlannedNotification>[];
  for (final c in episodes) {
    if (c.watched) continue;
    final d = c.day;
    final at = DateTime(d.year, d.month, d.day, notifyHour);
    if (!at.isAfter(now)) continue;
    final e = c.episode;
    out.add(
      PlannedNotification(
        notificationId(c.show.id, e.season, e.number),
        at,
        c.entry.title,
        '${e.code}${e.name == null ? '' : ' · ${e.name}'} sort aujourd’hui',
      ),
    );
    if (out.length == notifyMax) break;
  }
  return out;
}

/// Local setting: the people whose new films and series are announced
/// (TMDB ids, `1,2`).
const peopleSetting = 'tracker.people';

/// The people followed, on this device.
final followedPeopleProvider = NotifierProvider<FollowedPeople, Set<int>>(
  FollowedPeople.new,
);

class FollowedPeople extends Notifier<Set<int>> {
  @override
  Set<int> build() => {
    for (final s
        in (ref.watch(catalogStoreProvider).setting(peopleSetting) ?? '').split(
          ',',
        ))
      ?int.tryParse(s),
  };

  void set(int id, bool follow) {
    final next = {...state};
    follow ? next.add(id) : next.remove(id);
    ref
        .read(catalogStoreProvider)
        .setSetting(peopleSetting, next.isEmpty ? null : next.join(','));
    state = next;
  }
}

/// The release days of the films and series of [people] coming in the
/// next [notifyDays] days, at [notifyHour]; each work once.
List<PlannedNotification> plannedReleases(
  Iterable<TmdbPersonSheet> people,
  DateTime now,
) {
  final done = <(TmdbKind, int)>{};
  final out = <PlannedNotification>[];
  for (final p in people) {
    for (final c in p.credits) {
      final d = c.work.released;
      if (d == null) continue;
      final at = DateTime(d.year, d.month, d.day, notifyHour);
      if (!at.isAfter(now) ||
          at.difference(now) > const Duration(days: notifyDays) ||
          !done.add((c.kind, c.work.id))) {
        continue;
      }
      final what = c.kind == TmdbKind.movie ? 'Nouveau film' : 'Nouvelle série';
      out.add(
        PlannedNotification(
          // Bit 30 set: apart from the episodes' ids.
          (0x40000000 | (c.work.id * 2 + c.kind.index)) & 0x7fffffff,
          at,
          c.work.title,
          '$what ${c.crew ? 'de' : 'avec'} ${p.person.name}, aujourd’hui',
        ),
      );
    }
  }
  return out;
}

/// The release days of the films of « À voir » coming in the next
/// [notifyDays] days, at [notifyHour].
List<PlannedNotification> plannedFilms(
  Iterable<WatchlistFilm> films,
  DateTime now,
) => [
  for (final f in films)
    if (f.released case final d?)
      if (DateTime(d.year, d.month, d.day, notifyHour) case final at
          when at.isAfter(now) &&
              at.difference(now) <= const Duration(days: notifyDays))
        PlannedNotification(
          // As in [plannedReleases]: the same film is told once.
          (0x40000000 | (f.entry.tmdbId * 2 + TmdbKind.movie.index)) &
              0x7fffffff,
          at,
          f.entry.title,
          'Un film de ta liste sort aujourd’hui',
        ),
];

/// Local setting: the seasons known of each series followed
/// (`1396:5,1399:8`), to tell when one more is announced.
const seasonsSetting = 'tracker.seasons';

/// The series of [shows] with more seasons (specials left out) than
/// [known] says, with the number of their last season; and the counts to
/// keep. A series never counted is only counted.
(List<(LibraryEntry, int)>, Map<int, int>) newSeasons(
  Map<int, int> known,
  Iterable<(LibraryEntry, TmdbShow)> shows,
) {
  final fresh = <(LibraryEntry, int)>[];
  final counts = <int, int>{};
  for (final (entry, show) in shows) {
    final n = show.seasons.where((s) => !s.isSpecials).length;
    counts[show.id] = n;
    if (known[show.id] case final before? when n > before) {
      fresh.add((entry, n));
    }
  }
  return (fresh, counts);
}

/// Local setting: the series followed known ended (`1396:1,1399:0`), to
/// tell when one is cancelled or ends.
const endedSetting = 'tracker.ended';

/// The series of [shows] ended or cancelled since [known] (true when
/// cancelled); and what to keep. A series never seen is only kept.
(List<(LibraryEntry, bool)>, Map<int, bool>) endedSeries(
  Map<int, bool> known,
  Iterable<(LibraryEntry, TmdbShow)> shows,
) {
  final fresh = <(LibraryEntry, bool)>[];
  final now = <int, bool>{};
  for (final (entry, show) in shows) {
    now[show.id] = show.ended;
    if (show.ended && known[show.id] == false) {
      fresh.add((entry, show.status == 'Canceled'));
    }
  }
  return (fresh, now);
}

/// Plans the notifications again when the series followed, what was
/// watched or the setting change. Android only: nothing elsewhere, nor in
/// the tests.
final notificationSchedulerProvider = Provider<void>((ref) {
  if (kIsWeb || !Platform.isAndroid) return;
  final scheduler = _Scheduler();
  void plan() => scheduler.plan(ref);
  ref.listen(upNextProvider, (_, next) {
    if (next.hasValue) plan();
  }, fireImmediately: true);
  ref.listen(notifyEnabledProvider, (_, _) => plan());
  ref.listen(followedPeopleProvider, (_, _) => plan());
  ref.listen(watchlistFilmsProvider, (_, next) {
    if (next.hasValue) plan();
  });
});

class _Scheduler {
  final _plugin = FlutterLocalNotificationsPlugin();
  Future<bool>? _ready;
  Future<void> _last = Future.value();

  Future<bool> _init() async {
    final ok = await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    return ok ?? false;
  }

  /// The sheets of the people followed, with when they were read.
  final _sheets = <int, (DateTime, TmdbPersonSheet)>{};

  /// One plan at a time, in order.
  void plan(Ref ref) {
    final on = ref.read(notifyEnabledProvider);
    final store = ref.read(catalogStoreProvider);
    final people = ref.read(followedPeopleProvider);
    final key = ref.read(tmdbKeyProvider.future);
    final language = ref.read(tmdbLanguageProvider);
    final films = ref.read(watchlistFilmsProvider).value ?? const [];
    _last = _last
        .then(
          (_) async =>
              _plan(store, on, await _people(people, key, language), films),
        )
        .catchError((Object _) {});
  }

  /// The sheets of [ids], read again from TMDB twice a day; those TMDB
  /// does not give are left out.
  Future<List<TmdbPersonSheet>> _people(
    Set<int> ids,
    Future<String?> key,
    String language,
  ) async {
    final now = DateTime.now();
    final stale = [
      for (final id in ids)
        if (_sheets[id] == null ||
            now.difference(_sheets[id]!.$1) > showRefresh)
          id,
    ];
    final k = stale.isEmpty ? null : await key;
    if (k != null) {
      final client = TmdbClient(k, language: language, retries: 1);
      try {
        for (final id in stale) {
          try {
            if (await client.person(id) case final s?) _sheets[id] = (now, s);
          } on Object {
            // Offline: the sheet read before, if any.
          }
        }
      } finally {
        client.close();
      }
    }
    return [for (final id in ids) ?_sheets[id]?.$2];
  }

  Future<void> _plan(
    CatalogStore store,
    bool on,
    List<TmdbPersonSheet> people,
    List<WatchlistFilm> films,
  ) async {
    if (!await (_ready ??= _init())) return;
    // Pending only: a reminder already shown stays.
    await _plugin.cancelAllPendingNotifications();
    if (!on) return;
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final now = DateTime.now();
    final planned = plannedNotifications(
      store.calendar(now, now.add(const Duration(days: notifyDays))),
      now,
    );
    final releases = [
      ...plannedReleases(people, now),
      ...plannedFilms(films, now),
    ];
    final followed = [
      for (final e in store.library(
        kind: TmdbKind.tv,
        status: LibraryStatus.following,
      ))
        if (store.cachedShow(e.tmdbId)?.show case final show?) (e, show),
    ];
    final (seasons, counts) = newSeasons({
      for (final pair in (store.setting(seasonsSetting) ?? '').split(','))
        if (pair.split(':') case [final id, final n])
          if ((int.tryParse(id), int.tryParse(n)) case (final i?, final c?))
            i: c,
    }, followed);
    final (endings, ended) = endedSeries({
      for (final pair in (store.setting(endedSetting) ?? '').split(','))
        if (pair.split(':') case [final id, final e])
          ?int.tryParse(id): e == '1',
    }, followed);
    store.setSetting(
      endedSetting,
      ended.isEmpty
          ? null
          : [for (final e in ended.entries) '${e.key}:${e.value ? 1 : 0}']
                .join(','),
    );
    store.setSetting(
      seasonsSetting,
      counts.isEmpty
          ? null
          : [for (final c in counts.entries) '${c.key}:${c.value}'].join(','),
    );
    if (planned.isEmpty &&
        releases.isEmpty &&
        seasons.isEmpty &&
        endings.isEmpty) {
      return;
    }
    if (await android?.requestNotificationsPermission() == false) return;
    for (final (entry, cancelled) in endings) {
      await _plugin.show(
        id: (0x10000000 | entry.tmdbId) & 0x3fffffff,
        title: entry.title,
        body: cancelled ? 'La série est annulée' : 'La série est terminée',
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'endings',
            'Fins de séries',
            channelDescription:
                'Quand une série que tu regardes est annulée ou se termine.',
          ),
        ),
      );
    }
    for (final (entry, n) in seasons) {
      await _plugin.show(
        id: (0x20000000 | entry.tmdbId) & 0x3fffffff,
        title: entry.title,
        body: 'Saison $n annoncée',
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'seasons',
            'Nouvelles saisons',
            channelDescription:
                'Quand une nouvelle saison d’une série que tu regardes est '
                'annoncée.',
          ),
        ),
      );
    }
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'episodes',
        'Sorties d’épisodes',
        channelDescription:
            'Le jour où sort un épisode d’une série que tu regardes.',
      ),
    );
    const releaseDetails = NotificationDetails(
      android: AndroidNotificationDetails(
        'releases',
        'Sorties de films et séries',
        channelDescription:
            'Le jour où sort un film de ta liste, ou un film ou une série '
            'd’une personne que tu suis.',
      ),
    );
    for (final (n, d) in [
      for (final n in planned) (n, details),
      for (final n in releases) (n, releaseDetails),
    ]) {
      await _plugin.zonedSchedule(
        id: n.id,
        // An instant: the device's time zone needs no name.
        scheduledDate: tz.TZDateTime.from(n.at.toUtc(), tz.UTC),
        notificationDetails: d,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: n.title,
        body: n.body,
      );
    }
  }
}
