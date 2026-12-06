import 'dart:convert';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';

/// A programme the user wants to be told about when it starts.
class Reminder {
  const Reminder({
    required this.itemId,
    required this.channel,
    required this.title,
    required this.start,
  });

  /// The live channel (catalog item id).
  final int itemId;
  final String channel;
  final String title;
  final DateTime start;

  bool isFor(int item, DateTime at) => itemId == item && start == at;

  Map<String, Object> toJson() => {
    'item': itemId,
    'channel': channel,
    'title': title,
    'start': start.millisecondsSinceEpoch,
  };

  static Reminder? fromJson(Object? j) => switch (j) {
    {
      'item': final int item,
      'channel': final String channel,
      'title': final String title,
      'start': final int start,
    } =>
      Reminder(
        itemId: item,
        channel: channel,
        title: title,
        start: DateTime.fromMillisecondsSinceEpoch(start),
      ),
    _ => null,
  };
}

/// Reminders of this device (not synced), in order of start.
final remindersProvider = NotifierProvider<Reminders, List<Reminder>>(
  Reminders.new,
);

class Reminders extends Notifier<List<Reminder>> {
  static const key = 'tv.reminders';

  /// How late a reminder is still worth showing (the app was closed).
  static const grace = Duration(minutes: 15);

  CatalogStore get _store => ref.read(catalogStoreProvider);

  @override
  List<Reminder> build() {
    final raw = _store.setting(key);
    if (raw == null) return const [];
    try {
      final now = DateTime.now();
      return [
        for (final j in jsonDecode(raw) as List)
          if (Reminder.fromJson(j) case final r?
              when r.start.add(grace).isAfter(now))
            r,
      ]..sort((a, b) => a.start.compareTo(b.start));
    } on Object {
      return const [];
    }
  }

  bool has(CatalogItem item, EpgProgramme p) =>
      state.any((r) => r.isFor(item.id, p.start));

  void toggle(CatalogItem item, EpgProgramme p) {
    _save(
      has(item, p)
          ? [
              for (final r in state)
                if (!r.isFor(item.id, p.start)) r,
            ]
          : [
              ...state,
              Reminder(
                itemId: item.id,
                channel: item.title,
                title: p.title,
                start: p.start,
              ),
            ],
    );
  }

  /// The reminders due at [now] (a minute ahead), taken off the list.
  List<Reminder> takeDue(DateTime now) {
    final soon = now.add(const Duration(minutes: 1));
    final due = [
      for (final r in state)
        if (!r.start.isAfter(soon)) r,
    ];
    if (due.isEmpty) return const [];
    _save([
      for (final r in state)
        if (r.start.isAfter(soon)) r,
    ]);
    return [
      for (final r in due)
        if (r.start.add(grace).isAfter(now)) r,
    ];
  }

  void _save(List<Reminder> reminders) {
    final sorted = [...reminders]..sort((a, b) => a.start.compareTo(b.start));
    _store.setSetting(key, jsonEncode([for (final r in sorted) r.toJson()]));
    state = sorted;
  }
}
