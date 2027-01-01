import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:btf_tv/main.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/ui/home_rows.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/data/source_transfer.dart';
import 'package:btf_tv/src/ui/focus_tile.dart';
import 'package:btf_tv/src/ui/player_extras.dart'
    show deinterlaceKey, passthroughKey;
import 'package:btf_tv/src/ui/player_screen.dart';
import 'package:btf_tv/src/ui/settings_screen.dart' show reduceMotionKey;
import 'package:btf_tv/src/ui/work_screen.dart';
import 'package:btf_tv/src/ui/works_screen.dart' show posterSizeKey;
import 'package:btf_tv/src/ui/source_transfer_screens.dart';
import 'package:btf_tv/src/ui/watch_link.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'support/programmes.dart';
import 'support/playlist.dart';

Widget _app(CatalogStore store, FormFactor formFactor) => ProviderScope(
  overrides: [
    formFactorProvider.overrideWithValue(formFactor),
    catalogStoreProvider.overrideWithValue(store),
  ],
  child: const ByTheFireTvApp(),
);

Future<CatalogStore> _storeWithChannels(
  int count, {
  List<Entry> extra = const [],
}) async {
  final store = CatalogStore.inMemory();
  final id = store.addSource(name: 'Test', url: 'x');
  importPlaylist(store, id, [
    for (var i = 1; i <= count; i++) ...[
      Entry.live('FR| INFO', 'FR| Chaîne $i HD', id: '$i'),
    ],
    ...extra,
  ]);
  // Read with the current title rules: no refresh at start.
  store.setSetting(
    ImportController.rulesSettingKey(id),
    '${TitleParser.rulesVersion}',
  );
  return store;
}

/// The app opens on « Accueil »: goes to « Direct ».
Future<void> _openLive(WidgetTester tester) async {
  await tester.tap(find.text('Direct').first);
  await tester.pump();
}

void main() {
  testWidgets('« Depuis mon téléphone » shows a QR code', (tester) async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final receiver = (await tester.runAsync(
      () => SourceReceiver.start(host: '127.0.0.1'),
    ))!;
    addTearDown(() => tester.runAsync(receiver.close));
    var noNetwork = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(FormFactor.tv),
          catalogStoreProvider.overrideWithValue(store),
          sourceReceiverStarterProvider.overrideWithValue(
            () async => noNetwork
                ? throw const TransferException('Aucun réseau local.')
                : receiver,
          ),
        ],
        child: const ByTheFireTvApp(),
      ),
    );
    await tester.tap(find.text('Ajouter une source'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Depuis mon téléphone'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(
      tester.widget<QrImageView>(find.byType(QrImageView)).semanticsLabel,
      'QR code à scanner',
    );
    expect(find.textContaining('même Wi-Fi'), findsOneWidget);

    noNetwork = true;
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ajouter une source'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Depuis mon téléphone'));
    await tester.pumpAndSettle();
    expect(find.text('Aucun réseau local.'), findsOneWidget);
    expect(find.text('Nouveau QR code'), findsOneWidget);
  });

  testWidgets('without a source, the app invites to add one', (tester) async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.desktop));
    expect(find.text('By The Fire TV'), findsOneWidget);
    expect(find.text('Ajouter une source'), findsOneWidget);
    // Flutter's own texts (back button, copy and paste) are French too.
    final context = tester.element(find.text('Ajouter une source'));
    expect(MaterialLocalizations.of(context).backButtonTooltip, 'Retour');
  });

  testWidgets('on the TV, the welcome screen offers the phone first', (
    tester,
  ) async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
      find.descendant(
        of: find.byElementPredicate((e) => e == focused),
        matching: find.text('Depuis mon téléphone'),
      ),
      findsOneWidget,
    );
    expect(find.text('Ajouter une source'), findsOneWidget);
  });

  testWidgets('F1 shows the keyboard shortcuts', (tester) async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.desktop));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.f1);
    await tester.pumpAndSettle();
    expect(find.text('Raccourcis clavier'), findsOneWidget);
    expect(find.text('Revenir à la chaîne d’avant'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Raccourcis clavier'), findsNothing);
  });

  testWidgets('live TV lists categories and channels', (tester) async {
    final store = (await tester.runAsync(() => _storeWithChannels(250)))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.pump();
    await _openLive(tester);
    expect(find.text('Toutes les chaînes'), findsOneWidget);
    expect(find.text('Info'), findsOneWidget);
    expect(find.text('Chaîne 1'), findsOneWidget);
    expect(find.text('FR'), findsWidgets);
    expect(find.text('HD'), findsWidgets);
    // The side menu's background runs the whole height of the window.
    final rail = find.ancestor(
      of: find.text('Direct'),
      matching: find.byWidgetPredicate(
        (w) => w is Container && w.color == BtfColors.dusk,
      ),
    );
    expect(
      tester.getSize(rail).height,
      tester.view.physicalSize.height / tester.view.devicePixelRatio,
    );
  });

  testWidgets('a channel is found by its name among all', (tester) async {
    final store = (await tester.runAsync(() => _storeWithChannels(250)))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.desktop));
    await tester.pump();
    await _openLive(tester);
    await tester.enterText(find.byType(TextField), 'chaine 249');
    await tester.pumpAndSettle();
    expect(find.text('Chaîne 249'), findsOneWidget);
    expect(find.text('Chaîne 1'), findsNothing);
  });

  testWidgets('reduced animations: screens change without a transition', (
    tester,
  ) async {
    final store = (await tester.runAsync(() => _storeWithChannels(2)))!;
    addTearDown(store.close);
    store.setSetting(reduceMotionKey, 'true');
    await tester.pumpWidget(_app(store, FormFactor.desktop));
    await tester.pump();
    final context = tester.element(find.text('Direct').first);
    expect(MediaQuery.of(context).disableAnimations, isTrue);
    final builders = Theme.of(context).pageTransitionsTheme.builders;
    expect(
      builders[Theme.of(context).platform].runtimeType.toString(),
      'NoPageTransition',
    );
  });

  testWidgets('a fast scroll shows the letter of the channels', (tester) async {
    final store = (await tester.runAsync(() => _storeWithChannels(250)))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.desktop));
    await tester.pump();
    await _openLive(tester);
    expect(find.text('C'), findsNothing);
    await tester.fling(find.text('Chaîne 1'), const Offset(0, -3000), 8000);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('C'), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('C'), findsNothing);
  });

  testWidgets('« Lire sur la TV » from the phone is offered on « Accueil »', (
    tester,
  ) async {
    final store = (await tester.runAsync(() => _storeWithChannels(2)))!;
    addTearDown(store.close);
    store.setPlayRequest(
      PlayRequest(
        kind: TmdbKind.tv,
        tmdbId: 1396,
        title: 'Breaking Bad · S01E02',
        at: DateTime.now(),
        season: 1,
        episode: 2,
      ),
    );
    await tester.pumpWidget(_app(store, FormFactor.desktop));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(
      find.text('Demandé depuis le téléphone : Breaking Bad · S01E02'),
      findsOneWidget,
    );
    await tester.tap(find.text('Lire'));
    await tester.pumpAndSettle();
    expect(store.playRequest(), isNull);
    // Not in this playlist: said so.
    expect(find.textContaining('n’est pas dans « Test »'), findsOneWidget);
  });

  testWidgets('« Accueil » shows the favorite channels, unless hidden', (
    tester,
  ) async {
    final store = (await tester.runAsync(() => _storeWithChannels(3)))!;
    addTearDown(store.close);
    final id = store.sources().single.id;
    final channel = store.items(id, ContentKind.live).first;
    store.setFavorite(id, ContentKind.live, channel.externalId, true);
    store.recordChannel(id, channel.externalId);
    // Rows since removed, saved by an older version: left out.
    store.setSetting(homeRowsKey, 'onNow,-recentChannels,favorites');
    await tester.pumpWidget(_app(store, FormFactor.desktop));
    await tester.pump();
    expect(homeRows(store).first, (HomeRow.favorites, true));
    expect(find.text('Chaînes favorites'), findsOneWidget);
    expect(find.text('Chaînes récentes'), findsNothing);
    expect(find.text('En ce moment'), findsNothing);
    expect(find.text('Dernière chaîne'), findsNothing);
    // « Ma liste » has a page of its own.
    expect(find.text('Ma liste'), findsNothing);
    await tester.tap(find.text('Suivie').first);
    await tester.pump();
    expect(find.text('Ma liste'), findsOneWidget);
    expect(find.text('Chaînes favorites'), findsNothing);

    saveHomeRows(store, [(HomeRow.favorites, false)]);
    expect(homeRows(store).first, (HomeRow.favorites, false));
    expect(homeRows(store).length, HomeRow.values.length);
    await tester.tap(find.text('Accueil').first);
    await tester.pump();
    expect(find.text('Chaînes favorites'), findsNothing);
  });

  testWidgets('« Accueil »: the focus follows its favorite channel', (
    tester,
  ) async {
    final store = (await tester.runAsync(() => _storeWithChannels(3)))!;
    addTearDown(store.close);
    final id = store.sources().single.id;
    final items = store.items(id, ContentKind.live);
    store.setFavorite(id, ContentKind.live, items[1].externalId, true);
    store.setFavorite(id, ContentKind.live, items[2].externalId, true);
    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.pump();
    Focus.of(tester.element(find.text('Chaîne 3'))).requestFocus();
    await tester.pump();
    // The channel before it leaves the row: the focus stays on its own.
    store.setFavorite(id, ContentKind.live, items[1].externalId, false);
    ProviderScope.containerOf(tester.element(find.byType(HomeRows)))
        .read(userDataRevisionProvider.notifier)
        .bump();
    await tester.pump();
    expect(find.text('Chaîne 2'), findsNothing);
    expect(Focus.of(tester.element(find.text('Chaîne 3'))).hasFocus, isTrue);
  });

  testWidgets('a channel is starred from the list, with the remote too', (
    tester,
  ) async {
    final store = (await tester.runAsync(() => _storeWithChannels(3)))!;
    addTearDown(store.close);
    final id = store.sources().single.id;
    List<String> favorites() => [
      for (final c in store.favoriteChannels(id)) c.title,
    ];
    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.pump();
    await _openLive(tester);
    await tester.tap(find.byTooltip('Ajouter aux favoris').first);
    await tester.pump();
    expect(favorites(), ['Chaîne 1']);

    Focus.of(tester.element(find.text('Chaîne 2'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(favorites(), unorderedEquals(['Chaîne 1', 'Chaîne 2']));

    await tester.tap(find.text('Favoris'));
    await tester.pump();
    expect(find.text('Chaîne 3'), findsNothing);
    await tester.tap(find.byTooltip('Retirer des favoris').first);
    await tester.pump();
    await tester.tap(find.byTooltip('Retirer des favoris').first);
    await tester.pump();
    expect(favorites(), isEmpty);
    expect(find.textContaining('Aucune chaîne favorite'), findsOneWidget);
  });

  testWidgets('a source of another device can be added here', (tester) async {
    final store = (await tester.runAsync(() => _storeWithChannels(2)))!;
    addTearDown(store.close);
    store.saveSyncBase({
      syncKey('source', ['other-device']): SyncEntry(
        canonicalJson({
          'kind': 'xtream',
          'name': 'Playlist du salon',
          'server': 'http://example.com:8080',
        }),
        1,
      ),
    });
    await tester.pumpWidget(_app(store, FormFactor.desktop));
    await tester.pump();
    await tester.tap(find.text('Réglages'));
    await tester.pumpAndSettle();
    expect(find.text('Playlist du salon'), findsOneWidget);
    expect(find.text('Xtream · http://example.com:8080'), findsOneWidget);
    // Without a Google client given at build time, no synchronisation.
    expect(
      find.text('Cette version n’inclut pas la synchronisation.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Playlist du salon'));
    await tester.pumpAndSettle();
    expect(find.text('Ajouter « Playlist du salon » ici'), findsOneWidget);
    expect(find.text('http://example.com:8080'), findsOneWidget);
    expect(find.text('Xtream Codes'), findsNothing); // The kind is known.
  });

  testWidgets('the side menu squares are all the same, labels inside', (
    tester,
  ) async {
    final store = (await tester.runAsync(() => _storeWithChannels(2)))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.pump();
    Rect tile(String label) => tester.getRect(
      find.ancestor(of: find.text(label), matching: find.byType(FocusTile)),
    );
    final settings = tile('Réglages');
    expect(tile('Direct').width, settings.width);
    expect(tile('Films').width, settings.width);
    final text = tester.getRect(find.text('Réglages'));
    expect(text.left - settings.left, greaterThanOrEqualTo(4));
    expect(settings.right - text.right, greaterThanOrEqualTo(4));
  });

  testWidgets('on a phone, the seven tabs show their icons only', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 900) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final store = (await tester.runAsync(() => _storeWithChannels(1)))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.mobile));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).labelBehavior,
      NavigationDestinationLabelBehavior.alwaysHide,
    );
  });

  testWidgets('a tile is announced as a button', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [formFactorProvider.overrideWithValue(FormFactor.tv)],
        child: MaterialApp(
          home: FocusTile(
            selected: true,
            onTap: () {},
            child: const Text('Direct'),
          ),
        ),
      ),
    );
    expect(
      tester.getSemantics(find.text('Direct')),
      isSemantics(
        label: 'Direct',
        isButton: true,
        isSelected: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });
  for (final (formFactor, height) in [
    (FormFactor.mobile, 48.0),
    (FormFactor.tv, 36.0),
  ]) {
    testWidgets('a line is $height px high on ${formFactor.name}', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [formFactorProvider.overrideWithValue(formFactor)],
          child: MaterialApp(
            home: Center(
              child: FocusTile(onTap: () {}, child: const Text('Films')),
            ),
          ),
        ),
      );
      final tile = tester.getRect(find.byType(FocusTile));
      expect(tile.height, height);
      expect(tester.getRect(find.text('Films')).center.dy, tile.center.dy);
    });
  }
  testWidgets('on a phone, a source takes the width, its buttons below', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final store = (await tester.runAsync(() => _storeWithChannels(1)))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.mobile));
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pump(const Duration(milliseconds: 500));
    final card = tester.getRect(
      find.ancestor(of: find.text('Test'), matching: find.byType(FocusTile)),
    );
    expect(card.width, greaterThan(300));
    final remove = tester.getRect(find.byTooltip('Supprimer'));
    expect(remove.top, greaterThanOrEqualTo(card.bottom));
    expect(remove.right, lessThanOrEqualTo(360));
  });
  for (final (formFactor, size, scale) in [
    (FormFactor.mobile, const Size(360, 640), 1.6),
    (FormFactor.tv, const Size(960, 540), 1.3),
  ]) {
    testWidgets('nothing overflows: ${formFactor.name}, text × $scale', (
      tester,
    ) async {
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final store = (await tester.runAsync(
        () => _storeWithChannels(
          3,
          extra: [
            const Entry.movie(
              'FR| FILMS',
              'FR| Le Seigneur des anneaux : la communauté de l’anneau '
                  '(2001) MULTI 4K',
              id: '1',
            ),
            Entry.series('FR| SÉRIES', 'FR| Les Revenants', id: '1'),
          ],
        ),
      ))!;
      addTearDown(store.close);
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      final overflows = <String>[];
      var screen = 'Direct';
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
        await tester.pumpWidget(_app(store, formFactor));
        await settle();
        await tester.tap(find.text('Direct').first);
        await settle();
        if (formFactor == FormFactor.tv) {
          screen = 'Guide';
          await tester.tap(find.text('Guide'));
          await settle();
        }
        for (final tab in ['Suivie', 'Films', 'Séries', 'Recherche']) {
          screen = tab;
          await tester.tap(find.text(tab).last);
          await settle();
        }
        screen = 'Fiche film';
        await tester.tap(find.text('Films').last);
        await settle();
        final movie = find.textContaining('Seigneur des anneaux');
        if (movie.evaluate().isNotEmpty) {
          await tester.tap(movie.first);
          await settle();
          tester.state<NavigatorState>(find.byType(Navigator)).pop();
          await settle();
        }
        screen = 'Réglages';
        await tester.tap(find.text('Réglages').last);
        await settle();
        await tester.drag(find.byType(Scrollable).last, const Offset(0, -3000));
        await settle();
        await tester.pumpWidget(const SizedBox());
      } finally {
        FlutterError.onError = onError;
      }
      expect(overflows, isEmpty, reason: overflows.join('\n\n'));
    });
  }

  testWidgets('channels with programmes fit on a phone with large text', (
    tester,
  ) async {
    // Wider than a phone: every letter of the test font is a square.
    tester.view.physicalSize = const Size(960, 1480);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = (await tester.runAsync(() => _storeWithChannels(3)))!;
    addTearDown(store.close);
    final id = store.sources().single.id;
    final now = DateTime.now();
    for (final c in store.items(id, ContentKind.live)) {
      saveProgrammes(store, id, c.epgKey, [
        EpgProgramme(
          start: now.subtract(const Duration(minutes: 20)),
          stop: now.add(const Duration(minutes: 40)),
          title: 'Le journal de la nuit',
        ),
        EpgProgramme(
          start: now.add(const Duration(minutes: 40)),
          stop: now.add(const Duration(minutes: 130)),
          title: 'Le film du dimanche',
        ),
      ]);
    }
    await tester.pumpWidget(_app(store, FormFactor.mobile));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.live_tv_outlined).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Toutes les chaînes'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Le journal de la nuit'), findsWidgets);
    expect(tester.takeException(), isNull, reason: 'Liste');
    await tester.tap(find.text('Guide'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'Guide');
    await tester.tap(find.byIcon(Icons.view_column_outlined));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'En ce moment');
  });

  testWidgets('an empty TMDB key is not erased without asking', (tester) async {
    final store = (await tester.runAsync(() => _storeWithChannels(1)))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.desktop));
    await tester.pump();
    await tester.tap(find.text('Réglages'));
    await tester.pumpAndSettle();
    // Tall enough for the whole settings page.
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ajouter une clé TMDB'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Effacer la clé TMDB ?'), findsOneWidget);
    await tester.tap(find.text('Annuler').last);
    await tester.pumpAndSettle();
    expect(find.text('Effacer la clé TMDB ?'), findsNothing);
    // Still editing: nothing was saved.
    expect(find.text('Enregistrer'), findsOneWidget);
  });

  testWidgets('the settings are grouped under titles', (tester) async {
    final store = (await tester.runAsync(() => _storeWithChannels(1)))!;
    addTearDown(store.close);
    tester.view.physicalSize = const Size(1280, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(store, FormFactor.desktop));
    await tester.pump();
    await tester.tap(find.text('Réglages'));
    await tester.pumpAndSettle();
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    for (final (title, setting) in [
      ('Affichage', 'Réduire les animations'),
      ('Lecture', 'Inverser Haut et Bas pour zapper'),
      ('Guide et playlists', 'Jours de guide gardés'),
    ]) {
      expect(top(title), lessThan(top(setting)), reason: title);
    }
    expect(top('Réduire les animations'), lessThan(top('Lecture')));
    expect(
      top('Bandeau du lecteur affiché'),
      lessThan(top('Guide et playlists')),
    );
  });

  testWidgets('the remote reaches the buttons of a source', (tester) async {
    final store = (await tester.runAsync(() => _storeWithChannels(1)))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.pump();
    await tester.tap(find.text('Réglages'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test').first);
    await tester.pumpAndSettle();
    bool focused(IconData icon) =>
        Focus.of(tester.element(find.byIcon(icon))).hasPrimaryFocus;
    for (final icon in [
      Icons.refresh,
      Icons.network_check,
      Icons.edit_outlined,
      Icons.delete_outline,
    ]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(focused(icon), isTrue, reason: '$icon');
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(focused(Icons.edit_outlined), isTrue);
  });

  testWidgets('« Désentrelacer » and the amplifier on Windows only', (
    tester,
  ) async {
    final store = (await tester.runAsync(() => _storeWithChannels(1)))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.desktop));
    await tester.pump();
    await tester.tap(find.text('Réglages'));
    await tester.pumpAndSettle();
    final option = find.text('Désentrelacer les chaînes');
    await tester.scrollUntilVisible(
      option,
      300,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(option);
    await tester.pumpAndSettle();
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(store.setting(deinterlaceKey), 'true');
    final amplifier = find.text('Envoyer le son Dolby et DTS à l’ampli');
    await tester.ensureVisible(amplifier);
    await tester.pumpAndSettle();
    await tester.tap(amplifier);
    await tester.pumpAndSettle();
    expect(store.setting(passthroughKey), 'true');

    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.pumpAndSettle();
    expect(find.text('Désentrelacer les chaînes'), findsNothing);
    expect(amplifier, findsNothing);
  });

  testWidgets('a source can be deleted', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = (await tester.runAsync(() => _storeWithChannels(1)))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.pump();
    await tester.tap(find.text('Réglages'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Supprimer'));
    await tester.pumpAndSettle();
    expect(store.sources(), isEmpty);
    expect(find.text('Suppression…'), findsNothing);
  });

  testWidgets('the arrows leave a text field of the source form', (
    tester,
  ) async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.tap(find.text('Ajouter une source'));
    await tester.pumpAndSettle();
    EditableText field(String label) => tester.widget<EditableText>(
      find.descendant(
        of: find.widgetWithText(TextField, label),
        matching: find.byType(EditableText),
      ),
    );
    await tester.tap(find.widgetWithText(TextField, 'Nom (facultatif)'));
    await tester.pump();
    await tester.enterText(
      find.widgetWithText(TextField, 'Nom (facultatif)'),
      'Salon',
    );
    expect(field('Nom (facultatif)').focusNode.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    const server = 'Serveur ou lien M3U Xtream';
    expect(field(server).focusNode.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(field('Identifiant').focusNode.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(field('Nom (facultatif)').focusNode.hasFocus, isTrue);
    expect(find.text('Salon'), findsOneWidget); // Nothing typed was lost.
  });

  testWidgets('resting on a category with the arrows opens it', (tester) async {
    final store = (await tester.runAsync(
      () => _storeWithChannels(
        3,
        extra: [Entry.live('FR| SPORT', 'FR| Sport 1', id: '99')],
      ),
    ))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.pump();
    await _openLive(tester);
    expect(find.text('Chaîne 1'), findsOneWidget);
    Focus.of(tester.element(find.text('Sport'))).requestFocus();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Chaîne 1'), findsOneWidget); // Only passing by.
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Chaîne 1'), findsNothing);
    expect(find.text('Sport 1'), findsOneWidget);

    // Back to the menu with "Left": on the open category, not the top one.
    Focus.of(tester.element(find.text('Sport 1'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(milliseconds: 500));
    expect(Focus.of(tester.element(find.text('Sport'))).hasFocus, isTrue);
    expect(find.text('Sport 1'), findsOneWidget);
  });

  testWidgets('programme guide: now in the list, grid of the hours', (
    tester,
  ) async {
    final store = (await tester.runAsync(() => _storeWithChannels(3)))!;
    addTearDown(store.close);
    final source = store.sources().single;
    final channel = store.items(source.id, ContentKind.live).first;
    final now = DateTime.now();
    saveProgrammes(store, source.id, channel.epgKey, [
      EpgProgramme(
        start: now.subtract(const Duration(minutes: 20)),
        stop: now.add(const Duration(minutes: 40)),
        title: 'Le journal',
      ),
      EpgProgramme(
        start: now.add(const Duration(minutes: 40)),
        stop: now.add(const Duration(minutes: 130)),
        title: 'Le film',
        description: 'Une histoire vraie.',
      ),
    ]);
    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.pump();
    await _openLive(tester);
    expect(find.textContaining('Le journal'), findsOneWidget);
    expect(find.textContaining('Ensuite'), findsOneWidget);
    expect(find.textContaining('Le film'), findsOneWidget);

    await tester.tap(find.text('Guide'));
    await tester.pump();
    expect(find.text('Le journal'), findsOneWidget);
    expect(find.text('Le film'), findsOneWidget);
    await tester.tap(find.text('Le film'));
    await tester.pumpAndSettle();
    expect(find.text('Une histoire vraie.'), findsOneWidget);
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('En ce moment'));
    await tester.pump();
    expect(find.text('Maintenant'), findsOneWidget);
    expect(find.text('Ensuite'), findsOneWidget);
    expect(find.textContaining('Le journal'), findsOneWidget);
    expect(find.textContaining('Le film'), findsOneWidget);
  });

  testWidgets('guide: Right from the categories goes to the channels', (
    tester,
  ) async {
    final store = (await tester.runAsync(() => _storeWithChannels(3)))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.pump();
    await _openLive(tester);
    await tester.tap(find.text('Guide'));
    await tester.pump();
    Focus.of(tester.element(find.text('Toutes les chaînes'))).requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    Finder focusedIn(Type type) => find.ancestor(
      of: find.byElementPredicate(
        (e) => e == FocusManager.instance.primaryFocus?.context,
      ),
      matching: find.byType(type),
      matchRoot: true,
    );
    expect(focusedIn(IconButton), findsNothing); // Not the day arrows.
    expect(
      find.descendant(
        of: focusedIn(FocusTile).first,
        matching: find.text('Chaîne 1'),
      ),
      findsOneWidget,
    );

    // Up from the first channel still reaches the day and its arrows (the
    // guide is wide enough to write the day between them).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(focusedIn(TextButton), findsOneWidget);
  });

  testWidgets('personal layer: groups, renamed and hidden channels', (
    tester,
  ) async {
    final store = (await tester.runAsync(() => _storeWithChannels(3)))!;
    addTearDown(store.close);
    final source = store.sources().single;
    final channels = store.items(source.id, ContentKind.live);
    final category = store.categories(source.id, ContentKind.live).single;
    store.renameCategory(
      source.id,
      ContentKind.live,
      category.externalId,
      'Infos',
    );
    store.setItemsHidden([channels[1]], true);
    final group = store.createGroup(ContentKind.live, 'Ma sélection');
    store.addToGroup(group, channels[2]);

    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.pump();
    await _openLive(tester);
    expect(find.text('Infos'), findsOneWidget);
    expect(find.text('Ma sélection'), findsOneWidget);
    expect(find.text('Chaîne 2'), findsNothing);

    // Holding OK on a channel opens its menu instead of the player.
    expect(find.text('Chaîne 1'), findsOneWidget);
    Focus.of(tester.element(find.text('Chaîne 1'))).requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Ajouter à un groupe…'), findsOneWidget);
    await tester.tap(find.text('Masquer'));
    await tester.pumpAndSettle();
    expect(find.text('Annuler'), findsOneWidget);
    expect(store.itemCount(source.id, ContentKind.live), 1);
    // The undo is offered a few seconds, then the bar goes away.
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text('Annuler'), findsNothing);
  });

  test('the zapping playlist reads channels page by page', () async {
    final store = await _storeWithChannels(250);
    addTearDown(store.close);
    final source = store.sources().single;
    final playlist = LivePlaylist(store, source.id, null);
    expect(playlist.length, 250);
    expect(playlist[0]!.title, 'Chaîne 1');
    expect(playlist[149]!.title, 'Chaîne 150');
    expect(playlist[249]!.title, 'Chaîne 250');
    expect(playlist[250], isNull);
    expect(playlist[-1], isNull);
  });

  group('movies', () {
    const movies = [
      Entry.movie('FR| FILMS', 'FR| Inception (2010) HD', id: '1'),
      Entry.movie('EN| MOVIES', 'EN| Inception (2010) 4K', id: '2'),
      Entry.movie('EN| MOVIES', 'EN| Alien (1979)', id: '3'),
    ];

    testWidgets('sorted from A to Z, a letter is reached at once', (
      tester,
    ) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(
          1,
          extra: [
            for (var c = 0x41; c <= 0x5A; c++)
              for (final n in ['un', 'deux', 'trois', 'quatre'])
                Entry.movie(
                  'FR| FILMS',
                  'FR| ${String.fromCharCode(c)} titre $n',
                ),
          ],
        ),
      ))!;
      addTearDown(store.close);
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Films'));
      await tester.pumpAndSettle();
      while (find.text('Tri : A-Z').evaluate().isEmpty) {
        await tester.tap(find.textContaining('Tri : '));
        await tester.pumpAndSettle();
      }
      expect(find.text('A titre deux'), findsWidgets);

      await tester.tap(find.text('Aller à la lettre'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('M'));
      await tester.pumpAndSettle();
      expect(find.text('M titre deux'), findsWidgets);
      expect(find.text('A titre deux'), findsNothing);
    });

    testWidgets('large posters when chosen in the settings', (tester) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(1, extra: movies),
      ))!;
      addTearDown(store.close);
      store.setSetting(posterSizeKey, 'large');
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Films'));
      await tester.pumpAndSettle();
      final grid = tester.widget<GridView>(find.byType(GridView).first);
      final delegate =
          grid.gridDelegate as SliverGridDelegateWithMaxCrossAxisExtent;
      expect(delegate.maxCrossAxisExtent, 170 * 1.25);
    });

    testWidgets('one poster per work, versions on the detail page', (
      tester,
    ) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Films'));
      await tester.pumpAndSettle();
      expect(find.text('Tous les films'), findsOneWidget);
      expect(find.text('2 films'), findsOneWidget);
      // Caption + title on the plain card that stands in for the poster.
      expect(find.text('Inception'), findsNWidgets(2));
      expect(find.text('Alien'), findsNWidgets(2));

      await tester.tap(find.text('Inception').last);
      await tester.pumpAndSettle();
      expect(find.text('2 versions'), findsOneWidget);
      expect(find.text('FR'), findsOneWidget);
      expect(find.text('EN'), findsOneWidget);
      expect(find.text('4K'), findsOneWidget);
      expect(find.text('FR| FILMS'), findsOneWidget);

      await tester.tap(find.text('Ajouter aux favoris'));
      await tester.pumpAndSettle();
      expect(find.text('Dans mes favoris'), findsOneWidget);
      final source = store.sources().single;
      expect(store.favoriteWorkIds(source.id, ContentKind.movie), hasLength(1));
    });

    for (final (formFactor, size) in [
      (FormFactor.mobile, const Size(360, 780)),
      (FormFactor.desktop, const Size(1280, 780)),
    ]) {
      testWidgets('a film started keeps its version readable '
          '(${formFactor.name})', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final store = (await tester.runAsync(
          () => _storeWithChannels(1, extra: movies),
        ))!;
        addTearDown(store.close);
        final source = store.sources().single.id;
        final film = store
            .items(source, ContentKind.movie)
            .firstWhere((m) => m.title == 'Alien');
        store.saveProgress(
          PlaybackProgress(
            sourceId: source,
            kind: ContentKind.movie,
            externalId: film.externalId,
            groupKey: film.groupKey,
            position: const Duration(hours: 1, minutes: 2, seconds: 3),
            duration: const Duration(hours: 2),
            updatedAt: DateTime(2026),
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              formFactorProvider.overrideWithValue(formFactor),
              catalogStoreProvider.overrideWithValue(store),
            ],
            child: MaterialApp(home: WorkScreen(item: film)),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final category = tester.getRect(find.text('EN| MOVIES'));
        final resume = tester.getRect(find.textContaining('Reprendre à'));
        final restart = tester.getRect(find.text('Depuis le début'));
        expect(restart.right, lessThanOrEqualTo(size.width));
        if (formFactor == FormFactor.mobile) {
          expect(category.width, greaterThan(100));
          expect(resume.top, greaterThanOrEqualTo(category.bottom));
          expect(restart.top, greaterThanOrEqualTo(resume.bottom));
        } else {
          expect(resume.left, greaterThan(category.right));
          expect(restart.left, greaterThan(resume.right));
        }
      });
    }
    testWidgets('« Non vus » leaves out a film as soon as it is watched', (
      tester,
    ) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Films'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vus et non vus'));
      await tester.pumpAndSettle();
      expect(find.text('2 films'), findsOneWidget);

      await tester.tap(find.text('Alien').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Modifier'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Marquer comme vu'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('1 film'), findsOneWidget);
      expect(find.text('Alien'), findsNothing);

      await tester.tap(find.text('Non vus'));
      await tester.pumpAndSettle();
      expect(find.text('2 films'), findsOneWidget);
    });

    testWidgets('back from a work, the focus is on its poster again', (
      tester,
    ) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      await tester.pumpWidget(_app(store, FormFactor.tv));
      await tester.pump();
      await tester.tap(find.text('Films'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alien').last);
      await tester.pumpAndSettle();
      expect(find.text('Tous les films'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(
        find.descendant(
          of: find.byElementPredicate((e) => e == focused),
          matching: find.text('Alien'),
        ),
        findsWidgets,
      );
    });

    testWidgets('a version begun is never folded with the others', (
      tester,
    ) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(
          1,
          extra: [
            for (final group in ['FR', 'EN', 'DE', 'ES', 'IT', 'PT'])
              Entry.movie(
                '$group| FILMS',
                '$group| Inception (2010)',
                id: group,
              ),
          ],
        ),
      ))!;
      addTearDown(store.close);
      final source = store.sources().single.id;
      final film = store.items(source, ContentKind.movie).first;
      final versions = store.versions(source, ContentKind.movie, film.groupKey);
      expect(versions, hasLength(6));
      store.saveProgress(
        PlaybackProgress(
          sourceId: source,
          kind: ContentKind.movie,
          externalId: versions.last.externalId,
          groupKey: film.groupKey,
          position: const Duration(minutes: 10),
          duration: const Duration(minutes: 100),
          updatedAt: DateTime(2026),
        ),
      );
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Films'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inception').last);
      await tester.pumpAndSettle();
      expect(find.text('6 versions'), findsOneWidget);
      expect(find.textContaining('Reprendre à'), findsOneWidget);
      expect(find.text('2 autres versions'), findsOneWidget);
    });

    testWidgets('« Regarder » from the tracker opens the work', (tester) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      final source = store.sources().single;
      store.setManualMatch(
        {
          for (final i in store.items(source.id, ContentKind.movie))
            if (i.title == 'Inception') i.groupKey,
        },
        const TmdbCandidate(
          id: 27205,
          title: 'Inception',
          originalTitle: 'Inception',
        ),
      );
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      // As Android gives it: the path and the query of the link.
      navigator.pushNamed('/watch?kind=movie&tmdb=27205');
      await tester.pumpAndSettle();
      expect(find.text('2 versions'), findsOneWidget);
      navigator.pop();
      await tester.pumpAndSettle();

      navigator.pushNamed('/watch?kind=movie&tmdb=238');
      await tester.pumpAndSettle();
      expect(find.textContaining('n’est pas dans « Test »'), findsOneWidget);
      await tester.tap(find.text('Retour'));
      await tester.pumpAndSettle();
      expect(find.text('Retour'), findsNothing);
    });

    test('links of the tracker', () {
      final link = WatchLink.parse('/watch?kind=tv&tmdb=1396&s=2&e=3')!;
      expect(
        (link.kind, link.tmdbId, link.season, link.episode),
        (TmdbKind.tv, 1396, 2, 3),
      );
      expect(WatchLink.parse('/watch?kind=book&tmdb=1'), isNull);
      expect(WatchLink.parse('/other?kind=tv&tmdb=1'), isNull);
      expect(WatchLink.parse(null), isNull);
    });

    testWidgets('a film is rated from its page', (tester) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      store.setManualMatch(
        {
          for (final i in store.items(
            store.sources().single.id,
            ContentKind.movie,
          ))
            if (i.title == 'Inception') i.groupKey,
        },
        const TmdbCandidate(
          id: 27205,
          title: 'Inception',
          originalTitle: 'Inception',
        ),
      );
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Films').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inception').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Noter'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('8'));
      await tester.pumpAndSettle();
      expect(store.rating(TmdbKind.movie, 27205), 8);
      await tester.tap(find.text('Ma note : 8/10'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retirer la note'));
      await tester.pumpAndSettle();
      expect(store.rating(TmdbKind.movie, 27205), isNull);
      expect(find.text('Noter'), findsOneWidget);
    });

    testWidgets('« Ajouter à ma liste », then « Suivie »', (tester) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      final source = store.sources().single;
      store.setManualMatch(
        {
          for (final i in store.items(source.id, ContentKind.movie))
            if (i.title == 'Inception') i.groupKey,
        },
        const TmdbCandidate(
          id: 27205,
          title: 'Inception',
          originalTitle: 'Inception',
          year: 2010,
        ),
      );
      // From the tracker app: a movie the playlist does not have.
      store.putInLibrary(
        LibraryEntry(
          kind: TmdbKind.movie,
          tmdbId: 238,
          status: LibraryStatus.watchlist,
          title: 'Le Parrain',
          addedAt: DateTime(2026, 12, 1),
        ),
      );
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Films').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inception').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ajouter à ma liste'));
      await tester.pumpAndSettle();
      expect(find.text('Dans ma liste'), findsOneWidget);
      expect(store.libraryEntry(TmdbKind.movie, 27205)?.title, 'Inception');
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Suivie'));
      await tester.pumpAndSettle();
      // Available first; the other one greyed, waiting.
      expect(find.text('Inception'), findsWidgets);
      expect(find.text('Pas encore dans ta playlist'), findsOneWidget);
      final grey = tester.widget<Opacity>(
        find
            .ancestor(
              of: find.text('Le Parrain').first,
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(grey.opacity, lessThan(1));
      await tester.tap(find.text('Le Parrain').last);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('pas encore dans ta playlist'),
        findsOneWidget,
      );

      // Watched: it leaves « Suivie ».
      store.logWatch(const WatchTarget.movie(27205), device: 'TV');
      ProviderScope.containerOf(tester.element(find.text('Suivie')))
          .read(userDataRevisionProvider.notifier)
          .bump();
      await tester.pumpAndSettle();
      expect(find.text('Inception'), findsNothing);
    });

    testWidgets('watch journal: mark a movie watched, see it', (tester) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      final source = store.sources().single;
      final inception = store
          .items(source.id, ContentKind.movie)
          .where((i) => i.title == 'Inception');
      store.setManualMatch(
        {for (final i in inception) i.groupKey},
        const TmdbCandidate(
          id: 27205,
          title: 'Inception',
          originalTitle: 'Inception',
          year: 2010,
        ),
      );
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Films'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check), findsNothing);
      await tester.tap(find.text('Inception').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Modifier'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Marquer comme vu'));
      await tester.pumpAndSettle();
      expect(store.watchState(const WatchTarget.movie(27205)), isTrue);
      expect(find.text('Vu'), findsNWidgets(2));

      // Escape goes back, as Back on a remote.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check), findsOneWidget);

      await tester.tap(find.text('Réglages'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Voir l’historique'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Voir l’historique'));
      await tester.pumpAndSettle();
      expect(find.text('Inception'), findsOneWidget);
      expect(find.textContaining('Vu le'), findsOneWidget);
    });

    testWidgets('a poster menu takes a film out of « En cours »', (
      tester,
    ) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      final source = store.sources().single;
      final alien = store
          .items(source.id, ContentKind.movie)
          .firstWhere((i) => i.title == 'Alien');
      store.saveProgress(
        PlaybackProgress(
          sourceId: source.id,
          kind: ContentKind.movie,
          externalId: alien.externalId,
          groupKey: alien.groupKey,
          position: const Duration(minutes: 10),
          duration: const Duration(minutes: 100),
          updatedAt: DateTime(2026),
        ),
      );
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Films'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('En cours'));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Alien').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retirer de « En cours »'));
      await tester.pumpAndSettle();
      expect(store.continueWatching(source.id), isEmpty);
      // Empty, the category leaves the menu: back to all the films.
      expect(find.text('En cours'), findsNothing);
      expect(find.text('Retiré de « En cours »'), findsOneWidget);
    });

    testWidgets('the settings clear the history, not the journal', (
      tester,
    ) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      final source = store.sources().single;
      final channel = store.items(source.id, ContentKind.live).first;
      store.recordChannel(source.id, channel.externalId);
      final alien = store
          .items(source.id, ContentKind.movie)
          .firstWhere((i) => i.title == 'Alien');
      store.saveProgress(
        PlaybackProgress(
          sourceId: source.id,
          kind: ContentKind.movie,
          externalId: alien.externalId,
          groupKey: alien.groupKey,
          position: const Duration(minutes: 10),
          duration: const Duration(minutes: 100),
          updatedAt: DateTime(2026),
        ),
      );
      store.logWatch(const WatchTarget.movie(27205), device: 'test');
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Réglages'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Effacer l’historique…'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(find.text('Effacer l’historique…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Effacer l’historique…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Effacer'));
      await tester.pumpAndSettle();
      expect(store.recentChannelIds(source.id), isEmpty);
      expect(store.continueWatching(source.id), isEmpty);
      expect(store.watchState(const WatchTarget.movie(27205)), isTrue);
    });

    testWidgets('the history page is emptied, the journal stays', (
      tester,
    ) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      store.logWatch(const WatchTarget.movie(27205), device: 'test');
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Réglages'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Effacer l’historique…'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(find.text('Effacer l’historique…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Effacer l’historique…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vider aussi la page « Historique »'));
      await tester.pump();
      await tester.tap(find.text('Effacer'));
      await tester.pumpAndSettle();
      expect(store.shownHistory(), isEmpty);
      // Still watched, here and in the tracker.
      expect(store.watchState(const WatchTarget.movie(27205)), isTrue);
      expect(store.watchedHistory(), hasLength(1));
      expect(
        store.syncElements().values.keys.where((k) => k.contains('hidden')),
        isEmpty,
      );
    });

    testWidgets('search groups versions and shows languages', (tester) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Recherche'));
      await tester.pumpAndSettle();
      // Ready to type: the field has the focus, not the menu.
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.focusNode!.hasFocus, isTrue);
      await tester.enterText(find.byType(TextField), 'incep');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Inception (2010)'), findsOneWidget);
      expect(find.text('2 versions'), findsOneWidget);
      expect(find.text('Film'), findsOneWidget);
      expect(find.text('EN'), findsOneWidget);
      expect(find.text('FR'), findsOneWidget);
      // "Down" leaves the field for the filters and results.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(field.focusNode!.hasFocus, isFalse);
      // Dictation is for the TV's remote.
      expect(find.text('Dicter'), findsNothing);
    });

    testWidgets('search results are grouped by kind', (tester) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(
          1,
          extra: [
            ...movies,
            Entry.live('FR| INFO', 'Inception Live', id: '9'),
          ],
        ),
      ))!;
      addTearDown(store.close);
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Recherche'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'incep');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Films · 1'), findsOneWidget);
      expect(find.text('Chaînes · 1'), findsOneWidget);
    });

    testWidgets('the words of a result opened come back as a recent search', (
      tester,
    ) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      await tester.pumpWidget(_app(store, FormFactor.desktop));
      await tester.pump();
      await tester.tap(find.text('Recherche'));
      await tester.pumpAndSettle();
      expect(find.text('Dernières recherches'), findsNothing);
      await tester.enterText(find.byType(TextField), 'incep');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Inception (2010)'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Dernières recherches'), findsOneWidget);
      await tester.tap(find.text('incep'));
      await tester.pump();
      expect(find.text('Inception (2010)'), findsOneWidget);
    });

    testWidgets('on the TV, a title is typed with the A-Z keys', (
      tester,
    ) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      await tester.pumpWidget(_app(store, FormFactor.tv));
      await tester.pump();
      await tester.tap(find.text('Recherche'));
      await tester.pumpAndSettle();
      for (final key in ['I', 'N', 'C', 'X']) {
        await tester.tap(find.text(key));
        await tester.pump();
      }
      await tester.tap(find.byTooltip('Effacer une lettre'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'inc',
      );
      expect(find.text('Inception (2010)'), findsOneWidget);
    });

    testWidgets('on the TV, a title can be dictated', (tester) async {
      final store = (await tester.runAsync(
        () => _storeWithChannels(3, extra: movies),
      ))!;
      addTearDown(store.close);
      const device = MethodChannel('app.bythefire.tv/device');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        device,
        (call) async => call.method == 'recognizeSpeech' ? ' incep ' : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      await tester.pumpWidget(_app(store, FormFactor.tv));
      await tester.pump();
      await tester.tap(find.text('Recherche'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dicter'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'incep',
      );
      expect(find.text('Inception (2010)'), findsOneWidget);
    });
  });
}
