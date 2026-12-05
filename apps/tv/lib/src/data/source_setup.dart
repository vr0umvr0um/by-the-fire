import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'guide.dart';
import 'providers.dart';
import 'source_secrets.dart';
import 'source_transfer.dart';

/// A source that cannot be saved, in words for the user.
class SourceSetupException implements Exception {
  const SourceSetupException(this.message);

  final String message;

  @override
  String toString() => message;
}

final sourceSetupProvider = Provider<SourceSetup>(SourceSetup.new);

/// Checks a source, keeps its secrets in the device's vault, then starts
/// its import: from the form, or as the phone sent it (step 9).
class SourceSetup {
  SourceSetup(this.ref);

  final Ref ref;

  /// Saves [draft] as a new source, or over [editing] (or over the source
  /// of the same identity, already here). Returns its id.
  Future<int> save(SourceDraft draft, {CatalogSource? editing}) async {
    final store = ref.read(catalogStoreProvider);
    final secrets = ref.read(sourceSecretsProvider);
    final existing =
        editing ??
        store
            .sources()
            .where((s) => s.uid != null && s.uid == draft.uid)
            .firstOrNull;
    final GuideSettings saved = existing == null
        ? const GuideSettings()
        : await secrets.guide(existing.id);
    final int id;
    String nameOr(String fallback) =>
        draft.name.trim().isEmpty ? fallback : draft.name.trim();

    int keep(SourceKind kind, String name, String url) {
      if (existing == null) {
        return store.addSource(
          kind: kind,
          name: name,
          url: url,
          uid: draft.uid,
        );
      }
      store.updateSource(existing.id, name: name, url: url);
      return existing.id;
    }

    try {
      if (draft.kind == SourceKind.xtream) {
        if (draft.server.trim().isEmpty) {
          throw const SourceSetupException('Adresse du serveur requise.');
        }
        final credentials = XtreamCredentials(
          server: draft.server,
          username: draft.username.trim(),
          password: draft.password,
        );
        if (credentials.username.isEmpty || credentials.password.isEmpty) {
          throw const SourceSetupException(
            'Identifiant et mot de passe requis.',
          );
        }
        final client = XtreamClient(credentials, retries: 1);
        try {
          await client.accountInfo();
        } on XtreamException catch (e) {
          throw SourceSetupException(
            e.isAuthError
                ? 'Identifiant ou mot de passe refusé par le serveur.'
                : 'Le serveur répond mal : ${e.message}',
          );
        } on Exception {
          throw const SourceSetupException(
            'Serveur injoignable. Vérifie l’adresse.',
          );
        } finally {
          client.close();
        }
        id = keep(
          SourceKind.xtream,
          nameOr(credentials.server.host),
          credentials.server.toString(),
        );
        await secrets.saveXtream(id, credentials);
      } else {
        final location = draft.m3u.trim();
        if (location.isEmpty) {
          throw const SourceSetupException('Adresse ou fichier M3U requis.');
        }
        final uri = Uri.tryParse(location);
        final remote = uri != null && uri.hasScheme && uri.host.isNotEmpty;
        id = keep(
          SourceKind.m3u,
          nameOr(remote ? uri.host : location.split(RegExp(r'[/\\]')).last),
          // The link may hold a password: only the host goes to the catalog.
          remote ? '${uri.scheme}://${uri.host}' : 'fichier local',
        );
        await secrets.saveM3u(id, location);
      }
    } on FormatException {
      // "http://mon serveur" and the like: Uri refuses it.
      throw const SourceSetupException('Adresse invalide. Vérifie-la.');
    }
    final guideUrl = draft.guideUrl?.trim();
    final guide = GuideSettings(
      url: guideUrl == null || guideUrl.isEmpty ? null : guideUrl,
      full: draft.kind == SourceKind.xtream && draft.guideFull,
    );
    await secrets.saveGuide(id, guide);
    ref.invalidate(xtreamCredentialsProvider(id));
    ref.read(catalogRevisionProvider.notifier).bump();
    ref.read(activeSourceProvider.notifier).select(id);
    if (guide.url != saved.url || guide.full != saved.full) {
      // Read after the import, which starts now.
      ref.read(guideControllerProvider.notifier).markForRefresh(id);
    }
    ref.read(importControllerProvider.notifier).refresh(id);
    return id;
  }

  /// A source of this device as the phone sends it.
  Future<SourceDraft?> draftOf(CatalogSource source) async {
    final secrets = ref.read(sourceSecretsProvider);
    final guide = await secrets.guide(source.id);
    if (source.kind == SourceKind.xtream) {
      final c = await secrets.xtream(source.id);
      if (c == null) return null;
      return SourceDraft(
        kind: SourceKind.xtream,
        name: source.name,
        uid: source.uid,
        server: c.server.toString(),
        username: c.username,
        password: c.password,
        guideUrl: guide.url,
        guideFull: guide.full,
      );
    }
    final location = await secrets.m3uLocation(source.id);
    if (location == null) return null;
    return SourceDraft(
      kind: SourceKind.m3u,
      name: source.name,
      uid: source.uid,
      m3u: location,
      guideUrl: guide.url,
    );
  }
}
