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

  /// One plan at a time, in order.
  void plan(Ref ref) {
    final on = ref.read(notifyEnabledProvider);
    final store = ref.read(catalogStoreProvider);
    _last = _last.then((_) => _plan(store, on)).catchError((Object _) {});
  }

  Future<void> _plan(CatalogStore store, bool on) async {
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
    if (planned.isEmpty) return;
    if (await android?.requestNotificationsPermission() == false) return;
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'episodes',
        'Sorties d’épisodes',
        channelDescription:
            'Le jour où sort un épisode d’une série que tu regardes.',
      ),
    );
    for (final n in planned) {
      await _plugin.zonedSchedule(
        id: n.id,
        // An instant: the device's time zone needs no name.
        scheduledDate: tz.TZDateTime.from(n.at.toUtc(), tz.UTC),
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: n.title,
        body: n.body,
      );
    }
  }
}
