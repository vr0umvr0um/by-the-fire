import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_secrets.dart';

/// Path of the database, set in `main`. Null in tests: the database is
/// then in memory and every query runs on the UI isolate.
final dbPathProvider = Provider<String?>((ref) => null);

/// UI-side connection to the database (reads, small writes).
final catalogStoreProvider = Provider<CatalogStore>((ref) {
  final path = ref.watch(dbPathProvider);
  final store = path == null
      ? CatalogStore.inMemory()
      : CatalogStore.open(path);
  store.preferredLanguages = ref.read(preferredLanguagesProvider);
  ref.onDispose(store.close);
  return store;
});

/// The device's secrets: TMDB key, Google access.
final appSecretsProvider = Provider<AppSecrets>((ref) => AppSecrets());

/// Bumped each time imported data changes: lists watching it reload.
final catalogRevisionProvider = NotifierProvider<CatalogRevision, int>(
  CatalogRevision.new,
);

class CatalogRevision extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Bumped when the user's own data change (favorites, progress, the
/// tracker's library): cheaper than a catalog reload.
final userDataRevisionProvider = NotifierProvider<CatalogRevision, int>(
  CatalogRevision.new,
);

/// Languages shown first (versions, search, TMDB). From the device
/// language, French otherwise.
final preferredLanguagesProvider = Provider<List<String>>((ref) {
  final device = Platform.localeName.split(RegExp('[_-]')).first.toLowerCase();
  return {if (device.length == 2) device, 'fr'}.toList();
});

/// Built-in TMDB key, given at build time; empty in local builds (the
/// user then types their own).
const builtInTmdbKey = String.fromEnvironment('TMDB_API_KEY');

/// The TMDB key to use: the user's, else the built-in one, else null.
Future<String?> tmdbApiKey(Ref ref) async {
  final own = await ref.read(appSecretsProvider).tmdbKey();
  if (own != null && own.isNotEmpty) return own;
  return builtInTmdbKey.isEmpty ? null : builtInTmdbKey;
}
