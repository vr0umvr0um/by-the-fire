import 'dart:async';
import 'dart:io';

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

/// An address as pasted: without the spaces around it nor the invisible
/// characters a web page or a message slips in (zero-width spaces, word
/// joiners, byte-order marks).
String cleanAddress(String text) =>
    text.replaceAll(RegExp('[​-‍⁠﻿]'), '').trim();

/// Why a server could not be reached, in words for the user, without the
/// address (it may hold the password).
String unreachableReason(Object error) {
  if (error is TimeoutException) return 'il ne répond pas (délai dépassé)';
  if (error is HandshakeException || error is TlsException) {
    return 'son certificat est refusé (https)';
  }
  if (error is FormatException) {
    return 'il ne répond pas comme un serveur Xtream (page bloquée ou '
        'adresse d’un site ?)';
  }
  if (error is SocketException) {
    final code = error.osError?.errorCode;
    final text = '${error.message} ${error.osError?.message ?? ''}'
        .toLowerCase();
    // Windows, Linux/Android and macOS codes.
    if (text.contains('host lookup') ||
        const {11001, 11004, 7, -2, 8}.contains(code)) {
      return 'son nom est introuvable (DNS, ou bloqué par le fournisseur '
          'd’accès)';
    }
    if (const {10061, 111, 61}.contains(code) || text.contains('refused')) {
      return 'la connexion est refusée (port fermé ?)';
    }
    if (const {10060, 110, 60}.contains(code) || text.contains('timed out')) {
      return 'il ne répond pas (délai dépassé)';
    }
    if (const {10051, 10065, 101, 113}.contains(code)) {
      return 'pas de réseau vers lui';
    }
    return 'erreur réseau${code == null ? '' : ' $code'}';
  }
  if (error is HttpException) {
    return 'la connexion a été coupée (antivirus ou pare-feu ?)';
  }
  return error.runtimeType.toString();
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

    int? added;
    int keepNew(SourceKind kind, String name, String url) {
      final id = keep(kind, name, url);
      if (existing == null) added = id;
      return id;
    }

    final GuideSettings guide;
    final String? proxy;
    try {
      proxy = parseProxy(cleanAddress(draft.proxy ?? ''));
    } on FormatException {
      throw const SourceSetupException(
        'Proxy invalide : il faut adresse:port, sans identifiant.',
      );
    }

    try {
      if (draft.kind == SourceKind.xtream) {
        final server = cleanAddress(draft.server).replaceAll(RegExp(r'\s'), '');
        if (server.isEmpty) {
          throw const SourceSetupException('Adresse du serveur requise.');
        }
        final XtreamCredentials credentials;
        try {
          credentials = XtreamCredentials(
            server: server,
            username: cleanAddress(draft.username),
            password: draft.password,
          );
        } on FormatException {
          // "http://mon serveur:80a" and the like: Uri refuses it.
          throw const SourceSetupException('Adresse invalide. Vérifie-la.');
        }
        if (credentials.username.isEmpty || credentials.password.isEmpty) {
          throw const SourceSetupException(
            'Identifiant et mot de passe requis.',
          );
        }
        final headers = httpHeaders(
          _clean(draft.userAgent),
          _clean(draft.referer),
        );
        final client = XtreamClient(
          credentials,
          retries: 1,
          userAgent: headers['User-Agent']!,
          referer: headers['Referer'],
          proxy: proxy,
        );
        try {
          await client.accountInfo();
        } on XtreamException catch (e) {
          throw SourceSetupException(
            e.isAuthError
                ? 'Identifiant ou mot de passe refusé par le serveur.'
                : 'Le serveur répond mal : ${e.message}',
          );
        } on Exception catch (e) {
          throw SourceSetupException(
            'Serveur injoignable : ${unreachableReason(e)}. '
            'Vérifie l’adresse${proxy == null ? '' : ' et le proxy'}.',
          );
        } finally {
          client.close();
        }
        id = keepNew(
          SourceKind.xtream,
          nameOr(credentials.server.host),
          credentials.server.toString(),
        );
        await _vault(() => secrets.saveXtream(id, credentials));
      } else {
        final location = cleanAddress(draft.m3u);
        if (location.isEmpty) {
          throw const SourceSetupException('Adresse ou fichier M3U requis.');
        }
        final uri = Uri.tryParse(location);
        final remote = uri != null && uri.hasScheme && uri.host.isNotEmpty;
        id = keepNew(
          SourceKind.m3u,
          nameOr(remote ? uri.host : location.split(RegExp(r'[/\\]')).last),
          // The link may hold a password: only the host goes to the catalog.
          remote ? '${uri.scheme}://${uri.host}' : 'fichier local',
        );
        await _vault(() => secrets.saveM3u(id, location));
      }
      final guideUrl = cleanAddress(draft.guideUrl ?? '');
      guide = GuideSettings(
        url: guideUrl.isEmpty ? null : guideUrl,
        full: draft.kind == SourceKind.xtream && draft.guideFull,
      );
      await _vault(() => secrets.saveGuide(id, guide));
      store
        ..setSourceHeaders(
          id,
          userAgent: draft.userAgent,
          referer: draft.referer,
        )
        ..setSourceProxy(id, proxy)
        ..setSourceLiveHls(
          id,
          draft.kind == SourceKind.xtream && draft.liveHls,
        );
    } on SourceSetupException {
      // Never a source without its logins: the form stays, to try again.
      if (added case final id?) store.removeSource(id);
      rethrow;
    }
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

  static String? _clean(String? v) =>
      v == null || v.trim().isEmpty ? null : v.trim();

  /// Writes in the device's vault, twice if need be: on Windows a damaged
  /// vault file is thrown away by the first try, and the second works.
  static Future<void> _vault(Future<void> Function() write) async {
    try {
      await write();
    } on Object {
      try {
        await write();
      } on Object {
        throw const SourceSetupException(
          'Impossible d’enregistrer les identifiants sur cet appareil. '
          'Réessaie.',
        );
      }
    }
  }

  /// A source of this device as the phone sends it.
  Future<SourceDraft?> draftOf(CatalogSource source) async {
    final secrets = ref.read(sourceSecretsProvider);
    final store = ref.read(catalogStoreProvider);
    final userAgent = store.sourceUserAgent(source.id);
    final referer = store.sourceReferer(source.id);
    final proxy = store.sourceProxy(source.id);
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
        userAgent: userAgent,
        referer: referer,
        proxy: proxy,
        liveHls: store.sourceLiveHls(source.id),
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
      userAgent: userAgent,
      referer: referer,
      proxy: proxy,
    );
  }
}
