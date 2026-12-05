import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_tracker/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

void main() {
  late CatalogStore store;

  setUp(() => store = CatalogStore.inMemory());
  tearDown(() => store.close());

  Future<void> start(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogStoreProvider.overrideWithValue(store),
          appSecretsProvider.overrideWithValue(_Secrets()),
          preferredLanguagesProvider.overrideWithValue(['fr']),
        ],
        child: const ByTheFireTrackerApp(),
      ),
    );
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

  testWidgets('starts on « À suivre », empty, in French', (tester) async {
    await start(tester);
    expect(find.text('À suivre'), findsWidgets);
    expect(find.textContaining('Aucune série suivie'), findsOneWidget);
    expect(find.text('Bibliothèque'), findsOneWidget);
  });

  testWidgets('« À suivre » marks the next episode and can undo it', (
    tester,
  ) async {
    follow();
    await start(tester);
    expect(find.text('À regarder'), findsOneWidget);
    expect(find.text('S01E01 · Titre 1'), findsOneWidget);
    expect(find.text('0/5 · encore 4'), findsOneWidget);

    await tester.tap(find.byTooltip('Marquer S01E01 vu'));
    await tester.pumpAndSettle();
    expect(find.text('S01E02 · Titre 2'), findsOneWidget);
    expect(store.watchedEpisodes(1396), {
      const WatchTarget.episode(1396, 1, 1),
    });
    expect(store.watchHistory().single.device, startsWith('Téléphone'));

    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(find.text('S01E01 · Titre 1'), findsOneWidget);
    expect(store.watchedEpisodes(1396), isEmpty);
  });

  testWidgets('a series up to date waits for its next episode', (tester) async {
    follow();
    final show = _show();
    store.markEpisodes(show, show.episodes.take(4), device: 'TV');
    await start(tester);
    expect(find.text('Bientôt'), findsOneWidget);
    expect(find.text('S02E02 le 1er janvier 2999'), findsOneWidget);
    expect(find.byTooltip('Marquer S02E02 vu'), findsNothing);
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

    // Season 1's box marks its three episodes.
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(store.watchedEpisodes(1396).length, 3);
    expect(find.text('3/3 vus'), findsOneWidget);

    // Unticked again.
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(store.watchedEpisodes(1396), isEmpty);

    // « Tout vu jusqu'ici » on season 2's first episode.
    await tester.scrollUntilVisible(find.text('Saison 2'), 100);
    await tester.tap(find.text('Saison 2'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('É1 · Retour'), 100);
    final retour = find.ancestor(
      of: find.text('É1 · Retour'),
      matching: find.byType(ListTile),
    );
    await tester.tap(
      find.descendant(
        of: retour,
        matching: find.byTooltip('Tout vu jusqu’ici'),
      ),
    );
    await tester.pumpAndSettle();
    expect(store.watchedEpisodes(1396).length, 4);
    expect(find.text('4 épisodes marqués vus'), findsOneWidget);
    // The episode to come cannot be ticked.
    await tester.scrollUntilVisible(find.text('É2 · Futur'), 100);
    final futur = find.ancestor(
      of: find.text('É2 · Futur'),
      matching: find.byType(ListTile),
    );
    final box = tester.widget<Checkbox>(
      find.descendant(of: futur, matching: find.byType(Checkbox)),
    );
    expect(box.onChanged, isNull);
  });

  testWidgets('status, note and removal from the series screen', (
    tester,
  ) async {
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

    await tester.tap(find.text('Ajouter une note'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Reprendre à Noël');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(store.libraryEntry(TmdbKind.tv, 1396)!.note, 'Reprendre à Noël');
    expect(find.text('Reprendre à Noël'), findsOneWidget);

    await tester.tap(find.text('Retirer'));
    await tester.pumpAndSettle();
    expect(store.libraryEntry(TmdbKind.tv, 1396), isNull);
    expect(find.text('Retirer'), findsNothing);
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
    expect(find.text('Je regarde (1)'), findsOneWidget);
    expect(find.text('À voir (1)'), findsOneWidget);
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
  });

  testWidgets('settings show the synchronisation and TMDB', (tester) async {
    await start(tester);
    await tester.tap(find.text('Réglages').last);
    await tester.pumpAndSettle();
    expect(find.text('Synchronisation'), findsOneWidget);
    expect(find.textContaining('Ta bibliothèque'), findsOneWidget);
    expect(find.text('Aucune clé.'), findsOneWidget);
    await tester.tap(find.text('Ajouter une clé'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Colle ta clé d’API TMDB.'), findsOneWidget);
  });
}
