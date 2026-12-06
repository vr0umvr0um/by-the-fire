import 'dart:convert';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';

/// The subscription of an Xtream source as last read, kept on this device.
String _key(int sourceId) => 'source.account.$sourceId';

XtreamAccount? storedAccount(CatalogStore store, int sourceId) {
  final raw = store.setting(_key(sourceId));
  if (raw == null) return null;
  try {
    return XtreamAccount.fromJson(
      (jsonDecode(raw) as Map).cast<String, Object?>(),
    );
  } on Object {
    return null;
  }
}

/// Reads the subscription of [sourceId] from the provider and keeps it.
/// Null when it cannot be read (offline, M3U); never throws.
Future<XtreamAccount?> checkAccount(Ref ref, int sourceId) async {
  try {
    final info = await withXtream(ref, sourceId, (c) => c.accountInfo());
    if (info == null) return null;
    return keepAccount(ref.read(catalogStoreProvider), sourceId, info);
  } on Object {
    return null;
  }
}

/// Keeps the subscription found in [info] (the account answer of the
/// provider) for the card of the source.
XtreamAccount keepAccount(
  CatalogStore store,
  int sourceId,
  Map<String, Object?> info,
) {
  final user = info['user_info'];
  // Only what the app shows: never the password the answer holds.
  final kept = {
    'user_info': {
      if (user is Map)
        for (final k in [
          'status',
          'exp_date',
          'is_trial',
          'max_connections',
          'active_cons',
        ])
          if (user[k] != null) k: user[k],
    },
  };
  store.setSetting(_key(sourceId), jsonEncode(kept));
  return XtreamAccount.fromJson(kept);
}

/// « jusqu'au 12/03/2027 », « expiré le … », or null without an end date.
String? accountLine(XtreamAccount a, DateTime now) {
  final end = a.expiresAt;
  if (!a.active) return 'Abonnement ${a.status!.toLowerCase()}';
  if (end == null) return null;
  final date = '${end.day}/${end.month}/${end.year}';
  final days = a.daysLeft(now)!;
  if (end.isBefore(now)) return 'Abonnement expiré le $date';
  if (days <= 7) {
    return 'Abonnement : plus que ${days <= 1 ? '1 jour' : '$days jours'} '
        '(jusqu’au $date)';
  }
  return 'Abonnement jusqu’au $date${a.trial ? ' (essai)' : ''}';
}

/// Whether the subscription ends within a week, or has ended.
bool accountEndsSoon(XtreamAccount a, DateTime now) =>
    !a.active || (a.daysLeft(now) != null && a.daysLeft(now)! <= 7);
