import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_tracker/main.dart';
import 'package:btf_tracker/src/notifications.dart';
import 'package:btf_tracker/src/person_screen.dart';
import 'package:btf_tracker/src/playlist.dart';
import 'package:btf_tracker/src/search_screen.dart';
import 'package:btf_tracker/src/settings_screen.dart';
import 'package:btf_tracker/src/stats_screen.dart';
import 'package:btf_tracker/src/transfer_tile.dart';
import 'package:btf_tracker/src/up_next_screen.dart';
import 'package:btf_tracker/src/data.dart';
import 'package:btf_tracker/src/library_screen.dart';
import 'package:btf_tracker/src/work_screen.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// TMDB, answering with [status] once [gate] opens.
class _SlowTmdb extends Fake
    implements HttpOverrides, HttpClient, HttpClientRequest {
  _SlowTmdb(this.status);

  final int status;
  final gate = Completer<void>();

  @override
  HttpClient createHttpClient(SecurityContext? context) => this;

  @override
  set connectionTimeout(Duration? value) {}

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => this;

  @override
  HttpHeaders get headers => _NoHeaders();

  @override
  Future<HttpClientResponse> close({bool force = false}) async {
    await gate.future;
    return _Answer(status);
  }
}

class _NoHeaders extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _Answer extends StreamView<List<int>> implements HttpClientResponse {
  _Answer(this.statusCode) : super(Stream.value(utf8.encode('{}')));

  @override
  final int statusCode;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Secrets kept in memory: no TMDB key, no Google account.
class _Secrets extends AppSecrets {
  final _values = <String, String>{};

  @override
  Future<String?> tmdbKey() async => _values['tmdb'];

  @override
  Future<void> saveTmdbKey(String? key) async =>
      key == null ? _values.remove('tmdb') : _values['tmdb'] = key;

  @override
  Future<String?> googleRefreshToken() async => null;
}

/// Connected to Google Drive, nothing synchronised yet.
class _Connected extends SyncController {
  @override
  SyncStatus build() => const SyncStatus(available: true, connected: true);
}

/// Two seasons: the first aired, the second's last episode far ahead.
TmdbShow _show() => TmdbShow.fromJson({
  'id': 1396,
  'name': 'Breaking Bad',
  'original_name': 'Breaking Bad',
  'first_air_date': '2008-01-20',
  'status': 'Returning Series',
  'seasons': [
    {'season_number': 1, 'name': 'Saison 1'},
    {'season_number': 2, 'name': 'Saison 2'},
  ],
  'season/1': {
    'season_number': 1,
    'episodes': [
      for (final e in [1, 2, 3])
        {'episode_number': e, 'name': 'Titre $e', 'air_date': '2008-01-2$e'},
    ],
  },
  'season/2': {
    'season_number': 2,
    'episodes': [
      {'episode_number': 1, 'name': 'Retour', 'air_date': '2009-03-08'},
      {'episode_number': 2, 'name': 'Futur', 'air_date': '2999-01-01'},
    ],
  },
});

/// Files given and saved in memory.
class _Files extends FileTransfer {
  Map<String, List<int>> toPick = {};
  final saved = <String, List<int>>{};

  @override
  Future<Map<String, List<int>>> pick() async => toPick;

  @override
  Future<bool> save(String name, List<int> bytes, String mimeType) async {
    saved[name] = bytes;
    return true;
  }
}

String _date(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// A series airing now: an episode two days ago, one in three days, one in
/// a year (beyond the reminders).
TmdbShow _airing() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  return TmdbShow.fromJson({
    'id': 100,
    'name': 'Severance',
    'first_air_date': '2022-02-18',
    'status': 'Returning Series',
    'seasons': [
      {'season_number': 3, 'name': 'Saison 3'},
    ],
    'season/3': {
      'season_number': 3,
      'episodes': [
        for (final (n, days) in [(1, -2), (2, 3), (3, 365)])
          {
            'episode_number': n,
            'name': 'Épisode $n',
            'air_date': _date(today.add(Duration(days: days))),
          },
      ],
    },
  });
}

void main() {
  late CatalogStore store;
  late _Files files;
  late List<Uri> opened;
  var canOpen = true;

  setUp(() {
    opened = [];
    canOpen = true;
    store = CatalogStore.inMemory();
    files = _Files();
  });
  tearDown(() => store.close());

  Future<void> start(
    WidgetTester tester, {
    bool settle = true,
    bool upNext = true,
    List<Override> overrides = const [],
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...overrides,
          catalogStoreProvider.overrideWithValue(store),
          appSecretsProvider.overrideWithValue(_Secrets()),
          preferredLanguagesProvider.overrideWithValue(['fr']),
          fileTransferProvider.overrideWithValue(files),
          linkOpenerProvider.overrideWithValue((uri) async {
            opened.add(uri);
            return canOpen;
          }),
        ],
        child: const ByTheFireTrackerApp(),
      ),
    );
    // The app opens on « Accueil »; most tests are about « À suivre ».
    if (upNext) {
      await tester.pump();
      await tester.tap(find.text('À suivre').last);
    }
    if (settle) await tester.pumpAndSettle();
  }

  /// « Vu quand ? »: today.
  Future<void> today(WidgetTester tester) async {
    await tester.tap(find.text('Aujourd’hui'));
    await tester.pumpAndSettle();
  }

  void follow() {
    store.cacheShow(_show(), language: 'fr');
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 1396,
        status: LibraryStatus.following,
        title: 'Breaking Bad',
        addedAt: DateTime(2026, 12, 1),
      ),
    );
  }

  testWidgets('starts on « Accueil », then « À suivre », empty, in French', (
    tester,
  ) async {
    await start(tester, upNext: false);
    expect(find.text('Accueil'), findsWidgets);
    expect(find.textContaining('Rien à suivre'), findsOneWidget);
    await tester.tap(find.text('À suivre').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Aucune série suivie'), findsOneWidget);
    expect(find.text('Bibliothèque'), findsOneWidget);
  });

  testWidgets('« À suivre » marks the next episode and can undo it', (
    tester,
  ) async {
    follow();
    await start(tester);
    expect(find.text('En retard'), findsOneWidget);
    expect(find.text('S01E01 · Titre 1'), findsOneWidget);
    expect(find.text('0/5 · encore 4'), findsOneWidget);

    await tester.tap(find.byTooltip('Marquer S01E01 vu'));
    await tester.pumpAndSettle();
    expect(find.text('Vu quand ?'), findsOneWidget);
    await today(tester);
    expect(find.text('S01E02 · Titre 2'), findsOneWidget);
    // The week is told on « Accueil ».
    expect(find.textContaining('Cette semaine'), findsNothing);
    await tester.tap(find.text('Accueil').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Cette semaine : 1 épisode'), findsOneWidget);
    await tester.tap(find.text('À suivre').last);
    await tester.pumpAndSettle();
    expect(store.watchedEpisodes(1396), {
      const WatchTarget.episode(1396, 1, 1),
    });
    expect(store.watchHistory().single.device, startsWith('Téléphone'));

    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(find.text('S01E01 · Titre 1'), findsOneWidget);
    expect(store.watchedEpisodes(1396), isEmpty);
  });

  testWidgets('swiping a series marks its next episode', (tester) async {
    follow();
    await start(tester);
    await tester.drag(find.text('Breaking Bad'), const Offset(500, 0));
    await tester.pumpAndSettle();
    await today(tester);
    expect(store.watchedEpisodes(1396), {
      const WatchTarget.episode(1396, 1, 1),
    });
    expect(find.text('S01E02 · Titre 2'), findsOneWidget);
    expect(find.text('Breaking Bad · S01E01 vu'), findsOneWidget);
  });

  testWidgets('from a series: the whole season, on another day', (
    tester,
  ) async {
    follow();
    await start(tester);
    await tester.longPress(find.text('Breaking Bad'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Toute la saison 1 vue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Un autre jour…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(store.watchedEpisodes(1396).length, 3);
  });

  testWidgets('from a series: the whole season, a pause, then back', (
    tester,
  ) async {
    follow();
    await start(tester);
    await tester.longPress(find.text('Breaking Bad'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Toute la saison 1 vue'));
    await tester.pumpAndSettle();
    await today(tester);
    expect(store.watchedEpisodes(1396).length, 3);

    await tester.drag(find.text('Breaking Bad').first, const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mettre en pause'));
    await tester.pumpAndSettle();
    expect(find.text('En pause (1)'), findsOneWidget);
    expect(find.text('Breaking Bad'), findsNothing);

    await tester.tap(find.text('En pause (1)'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Breaking Bad'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reprendre'));
    await tester.pumpAndSettle();
    expect(find.text('En pause (1)'), findsNothing);
    expect(find.text('Breaking Bad'), findsOneWidget);
  });

  testWidgets('the next episode is sent to the TV', (tester) async {
    follow();
    await start(tester);
    await tester.longPress(find.text('Breaking Bad'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lire S01E01 sur la TV'));
    await tester.pumpAndSettle();
    final r = store.playRequest()!;
    expect((r.tmdbId, r.season, r.episode), (1396, 1, 1));
    expect(r.title, 'Breaking Bad · S01E01');
  });

  testWidgets('« À suivre »: series only, search, playlist filter, views', (
    tester,
  ) async {
    follow();
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.movie,
        tmdbId: 603,
        status: LibraryStatus.watchlist,
        title: 'Matrix',
        year: 1999,
        addedAt: DateTime(2026, 12, 2),
      ),
    );
    store.cacheShow(_airing(), language: 'fr');
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 100,
        status: LibraryStatus.following,
        title: 'Severance',
        addedAt: DateTime(2026, 12, 2),
      ),
    );
    store.applySync({
      'available:["src1","tv",1396]': '{"langs":["fr"],"name":"Maison"}',
    });
    await start(tester);
    expect(find.text('Severance'), findsOneWidget);
    // The films are on « Accueil » and in « Bibliothèque ».
    expect(find.text('Films à voir'), findsNothing);
    expect(find.text('Matrix'), findsNothing);
    expect(find.text('FR'), findsOneWidget); // Next to the playlist mark.

    await tester.tap(find.byTooltip('Dans ma playlist seulement'));
    await tester.pumpAndSettle();
    expect(find.text('Severance'), findsNothing);
    expect(find.text('Breaking Bad'), findsOneWidget);
    await tester.tap(find.byTooltip('Tout afficher'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Chercher'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'sever');
    await tester.pumpAndSettle();
    expect(find.text('Breaking Bad'), findsNothing);
    expect(find.text('Severance'), findsOneWidget);
    await tester.tap(find.byTooltip('Fermer la recherche'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Affichage : Liste'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Galerie'));
    await tester.pumpAndSettle();
    expect(store.setting(upNextViewKey), 'gallery');
    expect(find.text('S01E01'), findsOneWidget);
    expect(find.byTooltip('Marquer S01E01 vu'), findsNothing);

    await tester.tap(find.byTooltip('Affichage : Galerie'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Compacte'));
    await tester.pumpAndSettle();
    expect(find.text('S01E01 · Titre 1'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('« À suivre » without an episode leads to the library', (
    tester,
  ) async {
    follow();
    store.cacheShow(
      TmdbShow.fromJson({
        'id': 1396,
        'name': 'Breaking Bad',
        'status': 'Ended',
        'seasons': [
          {'season_number': 1},
        ],
        'season/1': {
          'season_number': 1,
          'episodes': [
            {'episode_number': 1, 'air_date': '2008-01-20'},
          ],
        },
      }),
      language: 'fr',
    );
    store.logWatch(const WatchTarget.episode(1396, 1, 1), device: 'TV');
    await start(tester);
    expect(find.text('Aucun épisode à voir ni annoncé.'), findsOneWidget);
    await tester.tap(find.text('Ouvrir la bibliothèque'));
    await tester.pumpAndSettle();
    expect(find.text('Terminées (1)'), findsOneWidget);
  });

  testWidgets('« À suivre » says when the episodes could not be read', (
    tester,
  ) async {
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 5,
        status: LibraryStatus.following,
        title: 'Hors ligne',
        addedAt: DateTime(2026, 12, 2),
      ),
    );
    await start(tester);
    expect(find.text('Aucun épisode à voir ni annoncé.'), findsNothing);
    expect(
      find.text('Les épisodes n’ont pas pu être chargés.'),
      findsOneWidget,
    );
  });

  testWidgets('an empty « À suivre » leads to the search', (tester) async {
    await start(tester);
    await tester.tap(find.text('Chercher une série'));
    await tester.pumpAndSettle();
    expect(find.text('Rechercher'), findsWidgets);
    expect(find.byType(TextField), findsWidgets);
  });

  testWidgets('a work is rated out of 10', (tester) async {
    follow();
    await start(tester);
    await tester.tap(find.text('Breaking Bad'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Noter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('9'));
    await tester.pumpAndSettle();
    expect(store.rating(TmdbKind.tv, 1396), 9);
    expect(find.text('Ma note : 9/10'), findsOneWidget);

    await tester.tap(find.text('Ma note : 9/10'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retirer la note'));
    await tester.pumpAndSettle();
    expect(store.rating(TmdbKind.tv, 1396), isNull);
  });

  testWidgets('the library is filtered by decade and rating', (tester) async {
    follow();
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 2,
        status: LibraryStatus.following,
        title: 'Alien',
        year: 1979,
        addedAt: DateTime(2026),
      ),
    );
    store.setRating(TmdbKind.tv, 2, 9);
    await start(tester);
    await tester.tap(find.text('Bibliothèque').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Filtrer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('9 et plus'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Années 1970'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('Ma note'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Alien'), findsOneWidget);
    expect(find.text('Breaking Bad'), findsNothing);
  });

  testWidgets('the library is searched and sorted', (tester) async {
    follow();
    for (final (id, title, year) in [(1, 'Été 85', 2020), (2, 'Alien', 1979)]) {
      store.putInLibrary(
        LibraryEntry(
          kind: TmdbKind.tv,
          tmdbId: id,
          status: LibraryStatus.following,
          title: title,
          year: year,
          addedAt: DateTime(2026, 1, id),
        ),
      );
    }
    store.setRating(TmdbKind.tv, 2, 10);
    await start(tester);
    await tester.tap(find.text('Bibliothèque').last);
    await tester.pumpAndSettle();
    // Followed, nothing seen yet.
    expect(find.text('Pas commencées (3)'), findsOneWidget);
    // Posters only, read row by row.
    expect(find.byTooltip('Afficher en liste'), findsNothing);
    bool before(String a, String b) {
      final (pa, pb) = (
        tester.getTopLeft(find.text(a)),
        tester.getTopLeft(find.text(b)),
      );
      return pa.dy < pb.dy || pa.dy == pb.dy && pa.dx < pb.dx;
    }

    // Newest first, then by rating.
    expect(before('Breaking Bad', 'Alien'), isTrue);
    await tester.tap(find.byTooltip('Trier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ma note'));
    await tester.pumpAndSettle();
    expect(before('Alien', 'Breaking Bad'), isTrue);
    expect(find.text('1979 · ★ 10'), findsOneWidget);

    // Accents do not matter.
    await tester.enterText(find.byType(TextField).first, 'ete');
    await tester.pumpAndSettle();
    expect(find.text('Pas commencées (1)'), findsOneWidget);
    expect(find.text('Été 85'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('Aucune série « zzz » ici.'), findsOneWidget);
  });

  testWidgets('the library shows the title of the sheet', (tester) async {
    store.cacheShow(
      TmdbShow.fromJson({
        'id': 16997,
        'name': 'Le Pacifique',
        'original_name': 'The Pacific',
      }),
      language: 'fr',
    );
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 16997,
        status: LibraryStatus.following,
        title: 'The Pacific',
        addedAt: DateTime(2026),
      ),
    );
    await start(tester);
    await tester.tap(find.text('Bibliothèque').last);
    await tester.pumpAndSettle();
    expect(find.text('Le Pacifique'), findsOneWidget);
    expect(find.text('The Pacific'), findsNothing);
  });

  testWidgets('the title bar is whole beside the synchronisation icon', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await start(
      tester,
      settle: false,
      overrides: [syncControllerProvider.overrideWith(_Connected.new)],
    );
    for (final tab in ['Bibliothèque', 'Rechercher']) {
      await tester.tap(find.text(tab).last);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byIcon(Icons.cloud_queue), findsOneWidget);
      final title = find.descendant(
        of: find.byType(AppBar).first,
        matching: find.text(tab),
      );
      expect(
        tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
        isFalse,
        reason: tab,
      );
    }
  });
  testWidgets('a series up to date waits for its next episode', (tester) async {
    follow();
    final show = _show();
    store.markEpisodes(show, show.episodes.take(4), device: 'TV');
    await start(tester);
    expect(find.text('Bientôt'), findsOneWidget);
    expect(find.textContaining('S02E02 · dans'), findsOneWidget);
    expect(find.textContaining('(1er janvier 2999)'), findsOneWidget);
    expect(find.byTooltip('Marquer S02E02 vu'), findsNothing);
  });

  testWidgets('the sheet: TMDB rating, creator, channel, seasons, age', (
    tester,
  ) async {
    follow();
    await start(
      tester,
      overrides: [
        sheetProvider((TmdbKind.tv, 1396)).overrideWith(
          (ref) async => const TmdbSheet(
            voteAverage: 8.91,
            voteCount: 15000,
            makers: [TmdbCastMember(id: 66633, name: 'Vince Gilligan')],
            networks: ['AMC'],
            certification: '16',
          ),
        ),
      ],
    );
    await tester.tap(find.text('Breaking Bad'));
    await tester.pumpAndSettle();
    expect(find.text('TMDB ★ 8,9 · 15\u202f000 votes'), findsOneWidget);
    expect(find.text('Création :'), findsOneWidget);
    expect(find.text('Vince Gilligan'), findsOneWidget);
    expect(find.textContaining('AMC · 2 saisons · 5 épisodes'), findsOneWidget);
    expect(find.textContaining('16+'), findsOneWidget);
  });

  testWidgets('a saga says how many of its films are seen', (tester) async {
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.movie,
        tmdbId: 603,
        status: LibraryStatus.watchlist,
        title: 'Matrix',
        year: 1999,
        addedAt: DateTime(2026, 12, 2),
      ),
    );
    store.logWatch(const WatchTarget.movie(604), device: 'TV');
    TmdbCandidate film(int id, String title) =>
        TmdbCandidate(id: id, title: title, originalTitle: title);
    await start(
      tester,
      upNext: false,
      overrides: [
        sheetProvider((TmdbKind.movie, 603)).overrideWith(
          (ref) async =>
              const TmdbSheet(collection: (id: 2344, name: 'Matrix - Saga')),
        ),
        collectionProvider(2344).overrideWith(
          (ref) async => [
            film(603, 'Matrix'),
            film(604, 'Matrix Reloaded'),
            film(605, 'Matrix Revolutions'),
          ],
        ),
      ],
    );
    await tester.tap(find.text('Matrix'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('Matrix - Saga'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Matrix - Saga · 1 sur 3 vus'), findsOneWidget);
  });

  testWidgets('the series screen marks a season and « tout jusqu’ici »', (
    tester,
  ) async {
    follow();
    await start(tester);
    await tester.tap(find.text('Breaking Bad'));
    await tester.pumpAndSettle();
    expect(find.text('2008 · 0/5 épisodes vus'), findsOneWidget);
    expect(find.text('0/3 vus'), findsOneWidget);

    final page = find.byType(Scrollable).first;
    // « Toute la saison vue » marks season 1's three episodes.
    await tester.scrollUntilVisible(
      find.text('Toute la saison vue'),
      100,
      scrollable: page,
    );
    await tester.tap(find.text('Toute la saison vue'));
    await tester.pumpAndSettle();
    // On their air days, each its own.
    await tester.tap(find.text('À leur date de diffusion'));
    await tester.pumpAndSettle();
    expect(store.watchedEpisodes(1396).length, 3);
    expect(store.watchHistory().map((e) => e.at).toSet(), {
      for (final d in [21, 22, 23]) DateTime(2008, 1, d, 12),
    });
    expect(find.text('3/3 vus'), findsOneWidget);

    // Unticked again.
    await tester.tap(find.text('Saison non vue'));
    await tester.pumpAndSettle();
    expect(store.watchedEpisodes(1396), isEmpty);

    // « Tout vu jusqu'ici » on season 2's first episode.
    await tester.scrollUntilVisible(
      find.text('Saison 2'),
      100,
      scrollable: page,
    );
    await tester.tap(find.text('Saison 2'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('É1 · Retour'),
      100,
      scrollable: page,
    );
    final retour = find.ancestor(
      of: find.text('É1 · Retour'),
      matching: find.byType(Card),
    );
    await tester.tap(
      find.descendant(
        of: retour,
        matching: find.byTooltip('Tout vu jusqu’ici'),
      ),
    );
    await tester.pumpAndSettle();
    await today(tester);
    expect(store.watchedEpisodes(1396).length, 4);
    expect(find.text('4 épisodes marqués vus'), findsOneWidget);
    // The episode to come cannot be ticked.
    await tester.scrollUntilVisible(
      find.text('É2 · Futur'),
      100,
      scrollable: page,
    );
    final futur = find.ancestor(
      of: find.text('É2 · Futur'),
      matching: find.byType(Card),
    );
    final box = tester.widget<Checkbox>(
      find.descendant(of: futur, matching: find.byType(Checkbox)),
    );
    expect(box.onChanged, isNull);
  });

  testWidgets('a whole series marked watched, undone, and the history', (
    tester,
  ) async {
    follow();
    await start(tester);
    await tester.tap(find.byTooltip('Historique'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rien de vu'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    Future<void> markAll() async {
      await tester.scrollUntilVisible(
        find.text('Série entièrement vue'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Série entièrement vue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Série entièrement vue'));
      await tester.pumpAndSettle();
      await today(tester);
    }

    await tester.tap(find.text('Breaking Bad'));
    await tester.pumpAndSettle();
    await markAll();
    // The episode to come is left out.
    expect(store.watchedEpisodes(1396).length, 4);
    expect(find.text('4 épisodes marqués vus'), findsOneWidget);
    expect(find.text('Série entièrement vue'), findsNothing);

    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(store.watchedEpisodes(1396), isEmpty);
    await markAll();

    store.logWatch(
      const WatchTarget.movie(603),
      device: 'test',
      title: 'Matrix',
      at: DateTime(2020, 3, 1, 12),
    );
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Historique'));
    await tester.pumpAndSettle();
    expect(find.text('4 épisodes · S01E01 à S02E01'), findsOneWidget);
    expect(find.text('Matrix'), findsOneWidget);
    expect(find.text('1er mars 2020'), findsOneWidget);
    await tester.tap(find.text('4 épisodes · S01E01 à S02E01'));
    await tester.pumpAndSettle();
    expect(find.text('2008 · 4/5 épisodes vus'), findsOneWidget);
  });

  testWidgets('status and removal from the series screen', (tester) async {
    follow();
    await start(tester);
    await tester.tap(find.text('Breaking Bad'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arrêtée'));
    await tester.pumpAndSettle();
    expect(
      store.libraryEntry(TmdbKind.tv, 1396)!.status,
      LibraryStatus.stopped,
    );

    // No personal note any more.
    expect(find.text('Ajouter une note'), findsNothing);

    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    expect(store.libraryEntry(TmdbKind.tv, 1396), isNull);
    expect(find.text('Retirer'), findsNothing);
  });

  test('the library: watched lately, time left, and its filters', () {
    LibraryEntry e(int id, int year) => LibraryEntry(
      kind: TmdbKind.tv,
      tmdbId: id,
      status: LibraryStatus.following,
      title: 'S$id',
      year: year,
      addedAt: DateTime(2026),
    );
    final all = [e(1, 1995), e(2, 2008), e(3, 2021)];
    List<int> ids(List<LibraryEntry> l) => [for (final x in l) x.tmdbId];
    expect(
      ids(
        sortLibrary(
          all,
          LibrarySort.lastSeen,
          const {},
          lastSeen: {2: DateTime(2026, 12), 3: DateTime(2025)},
        ),
      ),
      [2, 3, 1],
    );
    expect(
      ids(
        sortLibrary(
          all,
          LibrarySort.timeLeft,
          const {},
          minutesLeft: {1: 600, 2: 45},
        ),
      ),
      [2, 1, 3],
    );

    const none = LibraryFilter();
    expect(none.isEmpty, isTrue);
    expect(none.matches(year: null, rating: null, genres: null), isTrue);
    const nineties = LibraryFilter(decade: 1990);
    expect(nineties.matches(year: 1995, rating: null, genres: null), isTrue);
    expect(nineties.matches(year: 2001, rating: null, genres: null), isFalse);
    const good = LibraryFilter(minRating: 8);
    expect(good.matches(year: null, rating: 8, genres: null), isTrue);
    expect(good.matches(year: null, rating: 7, genres: null), isFalse);
    expect(good.matches(year: null, rating: null, genres: null), isFalse);
    const drama = LibraryFilter(genre: 'Drame');
    expect(drama.matches(year: null, rating: null, genres: ['Drame']), isTrue);
    // Genres never read from TMDB: left out.
    expect(drama.matches(year: null, rating: null, genres: null), isFalse);
    // Kept in English by an older version of the app.
    const kids = LibraryFilter(genre: 'Enfants');
    expect(kids.matches(year: null, rating: null, genres: ['Kids']), isTrue);
  });

  testWidgets('the library sorts series and movies', (tester) async {
    follow();
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 1,
        status: LibraryStatus.watchlist,
        title: 'Plus tard',
        addedAt: DateTime(2026, 12, 2),
      ),
    );
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.movie,
        tmdbId: 603,
        status: LibraryStatus.watchlist,
        title: 'Matrix',
        addedAt: DateTime(2026, 12, 2),
      ),
    );
    store.logWatch(
      const WatchTarget.movie(238),
      device: 'TV',
      title: 'Le Parrain',
      at: DateTime(2025, 3, 4),
    );
    await start(tester);
    await tester.tap(find.text('Bibliothèque').last);
    await tester.pumpAndSettle();
    // Followed, nothing seen yet.
    expect(find.text('Pas commencées (1)'), findsOneWidget);
    expect(find.text('À commencer (1)'), findsOneWidget);
    expect(find.text('Plus tard'), findsOneWidget);

    await tester.tap(find.text('Films'));
    await tester.pumpAndSettle();
    expect(find.text('Matrix'), findsOneWidget);
    expect(find.text('Le Parrain'), findsOneWidget);
    expect(find.text('Vu le 4 mars 2025'), findsOneWidget);

    // Watched: Matrix leaves « À voir » for « Vus ».
    await tester.tap(find.text('Matrix'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Marquer vu'));
    await tester.pumpAndSettle();
    expect(find.text('Vu encore une fois'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(find.text('À voir'), findsNothing);
    expect(find.text('Matrix'), findsOneWidget);
  });

  testWidgets('search asks for a TMDB key first', (tester) async {
    await start(tester);
    await tester.tap(find.text('Rechercher').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Breaking Bad');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.textContaining('Ajoute ta clé TMDB'), findsOneWidget);
    // The filters start at the left, under the kinds.
    expect(
      tester.getTopLeft(find.widgetWithText(InputChip, 'Année')).dx,
      tester.getTopLeft(find.byType(ChoiceChip).first).dx,
    );
  });

  testWidgets('the keyboard opens the search and the help', (tester) async {
    await start(tester);
    expect(find.byType(TextField), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.f1);
    await tester.pumpAndSettle();
    expect(find.text('Raccourcis clavier'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Raccourcis clavier'), findsNothing);
  });

  testWidgets('a year out of range says which ones are', (tester) async {
    await start(tester);
    await tester.tap(find.text('Rechercher').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Année'));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    final error = find.textContaining('Tape une année entre 1870 et ');
    for (final wrong in ['1500', '']) {
      await tester.enterText(field, wrong);
      await tester.pumpAndSettle();
      expect(error, findsNothing);
      await tester.tap(find.text('Filtrer'));
      await tester.pumpAndSettle();
      expect(error, findsOneWidget);
    }
    await tester.enterText(field, '2008');
    await tester.tap(find.text('Filtrer'));
    await tester.pumpAndSettle();
    expect(find.text('Année 2008'), findsOneWidget);
  });

  testWidgets('a year alone searches, with a TMDB key', (tester) async {
    await start(tester);
    await tester.tap(find.text('Rechercher').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Séries').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Année'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '2008');
    await tester.tap(find.text('Filtrer'));
    await tester.pumpAndSettle();
    expect(find.text('Année 2008'), findsOneWidget);
    expect(find.textContaining('Ajoute ta clé TMDB'), findsOneWidget);

    // Actors have no year.
    await tester.tap(find.text('Acteurs'));
    await tester.pumpAndSettle();
    expect(find.text('Année 2008'), findsNothing);
  });

  test('search filters: year and genre', () {
    TmdbSearchHit work(int id, int? year, List<int> genres) => TmdbSearchHit(
      kind: TmdbKind.movie,
      work: TmdbCandidate(
        id: id,
        title: '$id',
        originalTitle: '$id',
        year: year,
        genreIds: genres,
      ),
    );
    const person = TmdbSearchHit(person: TmdbPerson(id: 9, name: 'Ana'));
    final hits = [
      work(1, 2008, [18]),
      work(2, 2008, [35]),
      work(3, 1999, [18]),
      work(4, null, [18]),
      person,
    ];
    List<int> ids(List<TmdbSearchHit> h) => [for (final x in h) x.work!.id];
    expect(filterHits(hits), hits);
    expect(ids(filterHits(hits, year: 2008)), [1, 2]);
    expect(ids(filterHits(hits, genre: 18)), [1, 3, 4]);
    expect(ids(filterHits(hits, year: 2008, genre: 18)), [1]);

    final now = DateTime(2026, 12, 6);
    expect(parseYear(' 2008 ', now: now), 2008);
    expect(parseYear('2031', now: now), 2031);
    expect(parseYear('2032', now: now), isNull);
    expect(parseYear('1869', now: now), isNull);
    expect(parseYear('abc', now: now), isNull);
  });

  for (final (status, answer) in [(200, 'accepted'), (401, 'refused')]) {
    testWidgets('a TMDB key given up while checked, then $answer', (
      tester,
    ) async {
      final tmdb = _SlowTmdb(status);
      final before = HttpOverrides.current;
      HttpOverrides.global = tmdb;
      addTearDown(() => HttpOverrides.global = before);
      tester.view.physicalSize = const Size(1200, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await start(tester);
      await tester.tap(find.byTooltip('Réglages'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ajouter une clé'));
      await tester.pumpAndSettle();
      final field = find.widgetWithText(TextField, 'Clé d’API TMDB');
      await tester.enterText(field, 'abandon');
      await tester.tap(find.text('Enregistrer'));
      await tester.pump();
      expect(find.text('Vérification…'), findsOneWidget);
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
      tmdb.gate.complete();
      await tester.pumpAndSettle();

      expect(find.text('Aucune clé.'), findsOneWidget);
      expect(find.textContaining('Clé refusée'), findsNothing);
    });
  }

  testWidgets('settings show the synchronisation and TMDB', (tester) async {
    await start(tester);
    await tester.tap(find.byTooltip('Réglages'));
    await tester.pumpAndSettle();
    expect(find.text('Synchronisation'), findsOneWidget);
    expect(find.textContaining('Ta bibliothèque'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('ni approuvé ni certifié'),
      200,
      scrollable: find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Aucune clé.'), findsOneWidget);
    await tester.tap(find.text('Ajouter une clé'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Colle ta clé d’API TMDB.'), findsOneWidget);
  });

  testWidgets('release notifications can be turned off', (tester) async {
    await start(tester);
    await tester.tap(find.byTooltip('Réglages'));
    await tester.pumpAndSettle();
    expect(find.text('Notifications de sortie'), findsOneWidget);
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Notifications de sortie'),
          )
          .value,
      isTrue,
    );
    await tester.tap(find.text('Notifications de sortie'));
    await tester.pumpAndSettle();
    expect(store.setting(notifySetting), '0');
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Notifications de sortie'),
          )
          .value,
      isFalse,
    );
    await tester.tap(find.text('Notifications de sortie'));
    await tester.pumpAndSettle();
    expect(store.setting(notifySetting), isNull);
  });

  testWidgets('specials can be counted, from the settings', (tester) async {
    await start(tester);
    await tester.tap(find.byTooltip('Réglages'));
    await tester.pumpAndSettle();
    expect(store.withSpecials, isFalse);
    await tester.tap(find.text('Compter les épisodes spéciaux'));
    await tester.pumpAndSettle();
    expect(store.withSpecials, isTrue);
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(
              SwitchListTile,
              'Compter les épisodes spéciaux',
            ),
          )
          .value,
      isTrue,
    );
  });

  test('people followed: their next films on the release day', () {
    final now = DateTime(2026, 12, 8, 10);
    String day(int d) => '2026-12-${d.toString().padLeft(2, '0')}';
    final villeneuve = TmdbPersonSheet.fromJson({
      'id': 1,
      'name': 'Denis Villeneuve',
      'combined_credits': {
        'crew': [
          for (final (id, title, date) in [
            (10, 'Dune 3', day(18)),
            (11, 'Déjà sorti', day(1)),
            (12, 'Trop loin', '2027-06-01'),
            (13, 'Sans date', null),
          ])
            {
              'media_type': 'movie',
              'id': id,
              'title': title,
              'release_date': ?date,
              'job': 'Director',
            },
        ],
      },
    });
    final zendaya = TmdbPersonSheet.fromJson({
      'id': 2,
      'name': 'Zendaya',
      'combined_credits': {
        'cast': [
          {
            'media_type': 'movie',
            'id': 10,
            'title': 'Dune 3',
            'release_date': day(18),
            'character': 'Chani',
          },
        ],
      },
    });
    final planned = plannedReleases([villeneuve, zendaya], now);
    final n = planned.single;
    expect(n.at, DateTime(2026, 12, 18, notifyHour));
    expect(n.title, 'Dune 3');
    expect(n.body, 'Nouveau film de Denis Villeneuve, aujourd’hui');
    expect(n.id, isNot(notificationId(10, 0, 0)));
    expect(n.id, inInclusiveRange(0, 0x7fffffff));
  });

  test('films of « À voir » on their release day; seasons announced', () {
    final now = DateTime(2026, 12, 8, 10);
    LibraryEntry film(int id, String title) => LibraryEntry(
      kind: TmdbKind.movie,
      tmdbId: id,
      status: LibraryStatus.watchlist,
      title: title,
      addedAt: DateTime(2026),
    );
    final planned = plannedFilms([
      (entry: film(1, 'Bientôt'), released: DateTime(2026, 12, 20)),
      (entry: film(2, 'Déjà sorti'), released: DateTime(2026, 11, 1)),
      (entry: film(3, 'Sans date'), released: null),
    ], now);
    final n = planned.single;
    expect(n.at, DateTime(2026, 12, 20, notifyHour));
    expect(n.title, 'Bientôt');
    expect(n.body, 'Un film de ta liste sort aujourd’hui');

    final show = _show();
    final entry = LibraryEntry(
      kind: TmdbKind.tv,
      tmdbId: show.id,
      status: LibraryStatus.following,
      title: 'Breaking Bad',
      addedAt: DateTime(2026),
    );
    // Never counted: nothing to tell, the count is kept.
    var (fresh, known) = newSeasons(const {}, [(entry, show)]);
    expect(fresh, isEmpty);
    expect(known, {show.id: 2});
    (fresh, known) = newSeasons({show.id: 1}, [(entry, show)]);
    expect(fresh.single.$2, 2);
    expect(known, {show.id: 2});
  });

  test('a series followed that is cancelled or ends is told once', () {
    TmdbShow withStatus(String status) =>
        TmdbShow.fromJson({'id': 7, 'name': 'Sept', 'status': status});
    final entry = LibraryEntry(
      kind: TmdbKind.tv,
      tmdbId: 7,
      status: LibraryStatus.following,
      title: 'Sept',
      addedAt: DateTime(2026),
    );
    // Never seen: only kept, even ended.
    var (fresh, known) = endedSeries(const {}, [(entry, withStatus('Ended'))]);
    expect(fresh, isEmpty);
    expect(known, {7: true});
    (fresh, known) = endedSeries(
      {7: false},
      [(entry, withStatus('Returning Series'))],
    );
    expect(fresh, isEmpty);
    (fresh, known) = endedSeries({7: false}, [(entry, withStatus('Canceled'))]);
    expect(fresh.single.$2, isTrue);
    expect(known, {7: true});
    (fresh, _) = endedSeries(known, [(entry, withStatus('Canceled'))]);
    expect(fresh, isEmpty);
  });

  test('reminders: at 9 h on the air day, ahead, not watched', () {
    final show = _airing();
    final entry = LibraryEntry(
      kind: TmdbKind.tv,
      tmdbId: 100,
      status: LibraryStatus.following,
      title: 'Severance',
      addedAt: DateTime(2026, 12, 1),
    );
    final [e1, e2, e3] = show.episodes.toList();
    final now = DateTime.now();
    final planned = plannedNotifications([
      CalendarEpisode(entry, show, e1),
      CalendarEpisode(entry, show, e2),
      CalendarEpisode(entry, show, e3, watched: true),
    ], now);
    final n = planned.single;
    final d = e2.airDate!;
    expect(n.at, DateTime(d.year, d.month, d.day, notifyHour));
    expect(n.title, 'Severance');
    expect(n.body, 'S03E02 · Épisode 2 sort aujourd’hui');
    expect(n.id, notificationId(100, 3, 2));
    expect(n.id, isNot(notificationId(100, 3, 1)));
    expect(n.id, inInclusiveRange(0, 0x7fffffff));

    // Today before 9 h: still planned; after: not.
    final today = CalendarEpisode(entry, show, e1);
    final morning = DateTime(
      e1.airDate!.year,
      e1.airDate!.month,
      e1.airDate!.day,
      8,
    );
    expect(plannedNotifications([today], morning), hasLength(1));
    expect(
      plannedNotifications([today], morning.add(const Duration(hours: 2))),
      isEmpty,
    );
    expect(
      plannedNotifications(
        List.filled(80, CalendarEpisode(entry, show, e2)),
        now,
      ),
      hasLength(notifyMax),
    );
  });

  testWidgets('import and export from the settings', (tester) async {
    follow();
    await start(tester);
    await tester.tap(find.byTooltip('Réglages'));
    await tester.pumpAndSettle();
    await tester.drag(find.text('Synchronisation'), const Offset(0, -300));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Exporter en JSON'));
    await tester.pumpAndSettle();
    expect(find.text('Export JSON enregistré.'), findsOneWidget);
    final json = files.saved.entries.single;
    expect(json.key, startsWith('by-the-fire-suivi-'));
    expect(json.key, endsWith('.json'));

    await tester.tap(find.text('Exporter en CSV'));
    await tester.pumpAndSettle();
    expect(files.saved.keys.last, endsWith('-csv.zip'));

    // The export of another device, with one movie.
    files.toPick = {
      'other.json': utf8.encode(
        jsonEncode({
          'format': trackerExportFormat,
          'journal': [
            {
              'id': 'other-1',
              'type': 'movie',
              'tmdb': 603,
              'at': '2024-05-02T21:00:00.000Z',
              'title': 'Matrix',
            },
          ],
        }),
      ),
    };
    await tester.tap(find.text('Importer…'));
    await tester.pumpAndSettle();
    expect(find.text('Importé : 1 visionnage.'), findsOneWidget);
    expect(store.watches(const WatchTarget.movie(603)), hasLength(1));

    // Our own export again: already there.
    files.toPick = {'export.json': json.value};
    await tester.tap(find.text('Importer…'));
    await tester.pumpAndSettle();
    expect(find.text('Rien de nouveau : tout était déjà là.'), findsOneWidget);

    files.toPick = {'x.json': utf8.encode('[1]')};
    await tester.tap(find.text('Importer…'));
    await tester.pumpAndSettle();
    expect(find.text('« x.json » n’est pas un export connu.'), findsOneWidget);
  });

  test('import summaries', () {
    expect(
      importSummary(
        TrackerImportReport()
          ..watchesAdded = 3
          ..libraryAdded = 1
          ..skipped = 2,
      ),
      'Importé : 3 visionnages et 1 œuvre dans la bibliothèque. '
      '2 éléments sans identifiant TMDB laissés de côté.',
    );
    expect(
      importSummary(
        TrackerImportReport()
          ..watchesAdded = 2
          ..ratingsAdded = 4
          ..favoritesAdded = 1,
      ),
      'Importé : 2 visionnages, 4 notes et 1 favori.',
    );
  });

  for (final (size, beside) in [
    (const Size(1280, 720), true),
    (const Size(360, 740), false),
  ]) {
    testWidgets('« Continuer » on ${size.width.toInt()} px: the picture '
        '${beside ? 'beside' : 'above'} the title', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final show = TmdbShow.fromJson({
        'id': 1396,
        'name': 'Breaking Bad',
        'seasons': [
          {'season_number': 1, 'name': 'Saison 1'},
        ],
        'season/1': {
          'season_number': 1,
          'episodes': [
            for (final e in [1, 2])
              {
                'episode_number': e,
                'name': 'Titre $e',
                'air_date': '2008-01-2$e',
                'still_path': '/e$e.jpg',
              },
          ],
        },
      });
      follow();
      store.cacheShow(show, language: 'fr');
      store.markEpisodes(show, [
        show.seasons.first.episodes.first,
      ], device: 'x');
      await start(tester, upNext: false);
      final picture = tester.getRect(find.byType(AspectRatio).first);
      final title = tester.getRect(find.text('Breaking Bad').first);
      expect(title.bottom, lessThan(size.height));
      expect(title.left >= picture.right, beside);
      expect(title.top >= picture.bottom, !beside);
    });
  }
  testWidgets('« Accueil » does not say it is empty while it loads', (
    tester,
  ) async {
    final loading = Completer<List<UpNext>>();
    await start(
      tester,
      upNext: false,
      settle: false,
      overrides: [upNextProvider.overrideWith((ref) => loading.future)],
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Rien à suivre pour l’instant.'), findsNothing);
    expect(find.byType(SkeletonList), findsOneWidget);
    loading.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('Rien à suivre pour l’instant.'), findsOneWidget);
  });
  testWidgets('statistics: two tiles side by side on a small phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    store.logWatch(const WatchTarget.movie(603), device: 'TV');
    await start(tester);
    await tester.tap(find.byTooltip('Statistiques'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('épisodes')).dy,
      tester.getTopLeft(find.textContaining('regardées')).dy,
    );
  });
  testWidgets('statistics: the actors seen the most open their page', (
    tester,
  ) async {
    const keanu = TmdbCastMember(id: 6384, name: 'Keanu Reeves');
    for (final id in [603, 604]) {
      store.logWatch(WatchTarget.movie(id), device: 'TV');
      store.cacheFacts(TmdbKind.movie, id, const TmdbFacts(cast: [keanu]));
    }
    await start(tester);
    await tester.tap(find.byTooltip('Statistiques'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Keanu Reeves'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Acteurs les plus vus'), findsOneWidget);
    expect(find.text('2 titres'), findsOneWidget);
    await tester.tap(find.text('Keanu Reeves'));
    await tester.pumpAndSettle();
    expect(find.byType(PersonScreen), findsOneWidget);
  });

  testWidgets('statistics: the best rated, best first, open their sheet', (
    tester,
  ) async {
    follow();
    for (final (id, title, rating) in [
      (2, 'Alien', 8),
      (3, 'Dune', 10),
      (4, 'Bof', 4),
    ]) {
      store.putInLibrary(
        LibraryEntry(
          kind: TmdbKind.movie,
          tmdbId: id,
          status: LibraryStatus.watchlist,
          title: title,
          addedAt: DateTime(2026),
        ),
      );
      store.setRating(TmdbKind.movie, id, rating);
    }
    store.logWatch(const WatchTarget.movie(3), device: 'TV');
    await start(tester);
    await tester.tap(find.byTooltip('Statistiques'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('8/10'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Tes films les mieux notés'), findsOneWidget);
    expect(find.text('Tes séries les mieux notées'), findsNothing);
    expect(find.text('Bof'), findsNothing);
    expect(
      tester.getTopLeft(find.text('10/10')).dy,
      lessThan(tester.getTopLeft(find.text('8/10')).dy),
    );
    await tester.ensureVisible(find.text('Alien'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alien'));
    await tester.pumpAndSettle();
    expect(find.byType(WorkScreen), findsOneWidget);
  });

  testWidgets('statistics: empty, then counts and series', (tester) async {
    await start(tester);
    await tester.tap(find.byTooltip('Statistiques'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rien de vu'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();

    follow();
    final show = _show();
    store.markEpisodes(show, show.episodes.take(4), device: 'TV');
    store.logWatch(const WatchTarget.movie(603), device: 'TV');
    store.cacheFacts(
      TmdbKind.movie,
      603,
      const TmdbFacts(runtime: 136, genres: ['Action']),
    );
    await tester.tap(find.byTooltip('Statistiques'));
    await tester.pumpAndSettle();
    expect(find.text('épisodes'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    expect(find.text('films'), findsOneWidget);
    // 4 episodes without a running time (40 min) and Matrix.
    expect(find.text('${(4 * episodeGuess + 136) ~/ 60} h'), findsOneWidget);
    expect(find.text('Heures par mois'), findsOneWidget);
    expect(find.text('Action'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('4 épisodes'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Breaking Bad'), findsOneWidget);
  });

  test('durations', () {
    expect(formatDuration(45), '45 min');
    expect(formatDuration(150), '2 h');
    expect(formatDuration(123456), '2 057 h');
  });

  testWidgets('« Dans ta playlist » and « Regarder »', (tester) async {
    follow();
    // The index the TV shared by the synchronisation.
    store.applySync({
      'available:["src1","tv",1396]': '{"langs":["en","fr"],"name":"Maison"}',
    });
    await start(tester);
    expect(
      find.byTooltip('Dans ta playlist « Maison » · EN, FR'),
      findsOneWidget,
    );

    await tester.tap(find.text('Breaking Bad'));
    await tester.pumpAndSettle();
    expect(find.text('Dans ta playlist « Maison » · EN, FR'), findsOneWidget);
    await tester.tap(find.text('Regarder S01E01'));
    await tester.pumpAndSettle();
    expect(
      opened.single.toString(),
      'bythefire://open/watch?kind=tv&tmdb=1396&s=1&e=1',
    );

    canOpen = false;
    await tester.tap(find.text('Regarder S01E01'));
    await tester.pumpAndSettle();
    expect(find.textContaining('n’est pas installée'), findsOneWidget);
  });

  testWidgets('the library keeps only what is in the playlist', (tester) async {
    follow();
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 2,
        status: LibraryStatus.following,
        title: 'Alien',
        addedAt: DateTime(2026, 1, 2),
      ),
    );
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.movie,
        tmdbId: 603,
        status: LibraryStatus.watchlist,
        title: 'Matrix',
        addedAt: DateTime(2026, 1, 3),
      ),
    );
    store.applySync({
      'available:["src1","tv",1396]': '{"langs":["fr"],"name":"Maison"}',
    });
    await start(tester);
    await tester.tap(find.text('Bibliothèque').last);
    await tester.pumpAndSettle();
    expect(find.text('Alien'), findsOneWidget);

    await tester.tap(find.byTooltip('Dans ma playlist'));
    await tester.pumpAndSettle();
    expect(find.text('Breaking Bad'), findsOneWidget);
    expect(find.text('Alien'), findsNothing);
    await tester.tap(find.text('Films'));
    await tester.pumpAndSettle();
    expect(
      find.text('Aucun film de ta bibliothèque dans ta playlist.'),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Dans ma playlist'));
    await tester.pumpAndSettle();
    expect(find.text('Matrix'), findsOneWidget);
  });

  test('links and lines of the playlist', () {
    expect(
      watchUri(TmdbKind.movie, 603).toString(),
      'bythefire://open/watch?kind=movie&tmdb=603',
    );
    expect(availabilityLine(null), isNull);
    expect(
      availabilityLine(const [
        PlaylistVersion('A', ['fr']),
        PlaylistVersion('B', ['fr', 'mul']),
      ]),
      'Dans tes playlists · FR, MULTI',
    );
  });

  testWidgets('nothing overflows on a small phone with large text', (
    tester,
  ) async {
    // A small phone (360 × 640 dp), the system text at 160 %.
    tester.view.physicalSize = const Size(360 * 3, 640 * 3);
    tester.view.devicePixelRatio = 3;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final overflows = <String>[];
    var screen = 'À suivre';

    // Fixed steps: a spinner never settles.
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    follow();
    store.cacheShow(_airing(), language: 'fr');
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 100,
        status: LibraryStatus.following,
        title: 'Severance',
        addedAt: DateTime(2026, 12, 2),
      ),
    );
    // Overflows are noted (with the screen), the other errors fail as usual;
    // the handler is given back before any expect.
    final onError = FlutterError.onError;
    FlutterError.onError = (details) {
      final text = details.exceptionAsString();
      if (text.contains('overflowed')) {
        final where = details.informationCollector?.call().take(2) ?? [];
        overflows.add('[$screen] $text\n${where.join('\n')}');
      } else {
        onError?.call(details);
      }
    };
    try {
      await start(tester, settle: false);
      await settle();
      for (final tab in ['Bibliothèque', 'Rechercher']) {
        screen = tab;
        await tester.tap(find.text(tab).last);
        await settle();
      }
      screen = 'Réglages';
      await tester.tap(find.byTooltip('Réglages'));
      await settle();
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -2000));
      await settle();
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await settle();
      screen = 'Fiche série';
      await tester.tap(find.text('Bibliothèque').last);
      await settle();
      await tester.tap(find.text('Breaking Bad').first);
      await settle();
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await settle();
      screen = 'Statistiques';
      await tester.tap(find.byTooltip('Statistiques'));
      await settle();
      // Nothing left running (the facts reading has no key here).
      await tester.pumpWidget(const SizedBox());
    } finally {
      FlutterError.onError = onError;
    }
    expect(overflows, isEmpty, reason: overflows.join('\n\n'));
  });

  testWidgets('favorites, and a film given up', (tester) async {
    store.logWatch(
      const WatchTarget.movie(238),
      device: 'TV',
      title: 'Le Parrain',
      at: DateTime(2025, 3, 4),
    );
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.movie,
        tmdbId: 603,
        status: LibraryStatus.watchlist,
        title: 'Matrix',
        addedAt: DateTime(2026, 12, 2),
      ),
    );
    await start(tester);
    await tester.tap(find.text('Bibliothèque').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Films'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Le Parrain'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Le Parrain'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ajouter aux favoris'));
    await tester.pumpAndSettle();
    expect(store.isTrackerFavorite(TmdbKind.movie, 238), isTrue);
    expect(find.byTooltip('Retirer des favoris'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    // Scrolled down: the headers may be above the screen.
    expect(find.text('Favoris (1)', skipOffstage: false), findsOneWidget);

    await tester.ensureVisible(find.text('Matrix'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Matrix'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Abandonné'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abandonné'));
    await tester.pumpAndSettle();
    expect(
      store.libraryEntry(TmdbKind.movie, 603)!.status,
      LibraryStatus.stopped,
    );
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(find.text('Abandonnés (1)', skipOffstage: false), findsOneWidget);
    expect(find.text('À voir (1)', skipOffstage: false), findsNothing);
  });

  testWidgets('a film: « Ajouter à ma liste » comes before « Marquer vu »', (
    tester,
  ) async {
    store.logWatch(
      const WatchTarget.movie(238),
      device: 'TV',
      title: 'Le Parrain',
      at: DateTime(2025, 3, 4),
    );
    await start(tester);
    await tester.tap(find.text('Bibliothèque').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Films'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Le Parrain'));
    await tester.pumpAndSettle();
    final add = tester.getTopLeft(find.text('Ajouter à ma liste'));
    final seen = tester.getTopLeft(find.text('Vu encore une fois'));
    expect(add.dy < seen.dy || (add.dy == seen.dy && add.dx < seen.dx), isTrue);
    await tester.tap(find.text('Ajouter à ma liste'));
    await tester.pumpAndSettle();
    expect(store.libraryEntry(TmdbKind.movie, 238), isNotNull);
    expect(find.text('Dans ma liste'), findsOneWidget);
  });

  testWidgets('a film or a series removed takes its history with it', (
    tester,
  ) async {
    follow();
    const episode = WatchTarget.episode(1396, 1, 1);
    const film = WatchTarget.movie(238);
    // The same TMDB number, for a film: not the series removed.
    const other = WatchTarget.movie(1396);
    store.logWatch(episode, device: 'TV', title: 'Breaking Bad · S01E01');
    store.logWatch(other, device: 'TV', title: 'Autre');
    store.logWatch(film, device: 'TV', title: 'Le Parrain');
    store.setRewatchRound(1396, 2);

    Future<void> open(TmdbKind kind, int id) async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            catalogStoreProvider.overrideWithValue(store),
            tmdbKeyProvider.overrideWith((ref) async => null),
          ],
          child: MaterialApp(
            home: WorkScreen(kind: kind, id: id, title: 'Titre'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retirer'));
      await tester.pumpAndSettle();
    }

    await open(TmdbKind.tv, 1396);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(store.libraryEntry(TmdbKind.tv, 1396), isNotNull);
    expect(store.watchState(episode), isTrue);

    await open(TmdbKind.tv, 1396);
    await tester.tap(find.text('Retirer').last);
    await tester.pumpAndSettle();
    expect(store.libraryEntry(TmdbKind.tv, 1396), isNull);
    expect(store.watchState(episode), isNull);
    expect(store.rewatchRound(1396), isNull);
    expect(store.watchState(other), isTrue);

    // Seen without being in the list: it can be removed all the same.
    await open(TmdbKind.movie, 238);
    await tester.tap(find.text('Retirer').last);
    await tester.pumpAndSettle();
    expect(store.watchState(film), isNull);
    expect(find.text('Retirer'), findsNothing);
  });

  testWidgets('a film: a date it was seen on is deleted', (tester) async {
    const parrain = WatchTarget.movie(238);
    store.logWatch(
      parrain,
      device: 'TV',
      title: 'Le Parrain',
      at: DateTime(2025, 3, 4),
    );
    store.logWatch(
      parrain,
      device: 'TV',
      title: 'Le Parrain',
      at: DateTime(2025, 6, 7),
    );
    await start(tester);
    await tester.tap(find.text('Bibliothèque').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Films'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Le Parrain'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dates'));
    await tester.pumpAndSettle();
    expect(find.text('7 juin 2025'), findsOneWidget);
    await tester.tap(find.byTooltip('Supprimer le 4 mars 2025'));
    await tester.pumpAndSettle();
    expect(find.text('4 mars 2025'), findsNothing);
    expect(store.watches(parrain).map((e) => e.at), [DateTime(2025, 6, 7)]);
  });

  testWidgets('the home shows the trends, less what is kept', (tester) async {
    follow();
    TmdbCandidate work(int id, String title) =>
        TmdbCandidate(id: id, title: title, originalTitle: title);
    await start(
      tester,
      upNext: false,
      overrides: [
        trendingProvider(TmdbKind.tv).overrideWith(
          (ref) async => [work(1396, 'Déjà suivie'), work(5, 'Une série')],
        ),
        trendingProvider(TmdbKind.movie)
            .overrideWith((ref) async => [work(6, 'Un film')]),
      ],
    );
    await tester.scrollUntilVisible(
      find.text('Un film'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Séries tendances de la semaine'), findsOneWidget);
    expect(find.text('Films tendances de la semaine'), findsOneWidget);
    expect(find.text('Une série'), findsOneWidget);
    expect(find.text('Déjà suivie'), findsNothing);
    expect(find.text('Pour toi'), findsNothing);
  });

  test('the works liked: the best rated, then the others', () {
    follow();
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 2,
        status: LibraryStatus.following,
        title: 'Alien',
        addedAt: DateTime(2026, 1, 2),
      ),
    );
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 3,
        status: LibraryStatus.following,
        title: 'Bof',
        addedAt: DateTime(2026, 1, 3),
      ),
    );
    store.setRating(TmdbKind.tv, 2, 9);
    store.setRating(TmdbKind.tv, 3, 4);
    expect(
      [for (final (_, t) in likedWorks(store, TmdbKind.tv)) t],
      ['Alien', 'Breaking Bad'],
    );
  });
}
