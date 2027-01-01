import 'dart:math';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/main.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/focus_tile.dart';
import 'package:btf_tv/src/ui/person_screen.dart';
import 'package:btf_tv/src/ui/playlist_editor_screen.dart';
import 'package:btf_tv/src/ui/watch_journal_screen.dart';
import 'package:btf_tv/src/ui/add_source_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/playlist.dart';
import 'support/programmes.dart';

const _screen = Size(960, 540);

const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;

FocusNode get _focus => FocusManager.instance.primaryFocus!;

String _name(FocusNode node) {
  final words = <String>[];
  void visit(Element e) {
    if (e.widget case final Text t) words.add(t.data ?? '');
    if (e.widget case final Icon i) words.add('${i.icon}');
    e.visitChildren(visit);
  }

  (node.context! as Element).visitChildren(visit);
  return '${words.take(3).join(' | ')} ${node.rect}';
}

/// The remote in hand, on a TV with a playlist, favourites, films begun and
/// a list.
Future<CatalogStore> _open(WidgetTester tester) async {
  tester.view.physicalSize = _screen;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  FlutterSecureStorage.setMockInitialValues({});
  final store = CatalogStore.inMemory();
  addTearDown(store.close);
  final id = store.addSource(name: 'Test', url: 'x');
  await tester.runAsync(
    () async => importPlaylist(store, id, [
      for (var i = 1; i < 40; i++)
        Entry.live('FR| GROUPE ${i % 9}', 'FR| Chaine $i HD', id: '$i'),
      for (var i = 10; i < 90; i++)
        Entry.movie('FR| GENRE ${i % 12}', 'FR| Film $i (2010)', id: '$i'),
      for (final q in ['HD', '4K', 'FHD'])
        Entry.movie('EN| GENRE', 'EN| Film 10 (2010) $q', id: 'v$q'),
      for (var i = 1; i < 30; i++)
        Entry.series('FR| SERIES ${i % 5}', 'FR| Serie $i', id: '$i'),
    ]),
  );
  store.setSetting(
    ImportController.rulesSettingKey(id),
    '${TitleParser.rulesVersion}',
  );
  final channels = store.items(id, ContentKind.live);
  for (final c in channels.take(8)) {
    store.setFavorite(id, ContentKind.live, c.externalId, true);
  }
  final now = DateTime.now();
  for (final c in channels) {
    saveProgrammes(store, id, c.epgId ?? '', [
      for (var h = -2; h < 8; h++)
        EpgProgramme(
          start: now.add(Duration(hours: h)),
          stop: now.add(Duration(hours: h + 1)),
          title: 'Programme $h',
        ),
    ]);
  }
  for (final m in store.items(id, ContentKind.movie).take(9)) {
    store.saveProgress(
      PlaybackProgress(
        sourceId: id,
        kind: ContentKind.movie,
        externalId: m.externalId,
        groupKey: m.groupKey,
        position: const Duration(minutes: 40),
        duration: const Duration(hours: 2),
        updatedAt: now,
      ),
    );
  }
  for (var i = 1; i < 12; i++) {
    store
      ..putInLibrary(
        LibraryEntry(
          kind: TmdbKind.movie,
          tmdbId: i,
          status: LibraryStatus.watchlist,
          title: 'À voir $i',
          addedAt: now,
        ),
      )
      ..logWatch(WatchTarget.movie(100 + i), device: 'TV', title: 'Vu $i');
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        formFactorProvider.overrideWithValue(FormFactor.tv),
        catalogStoreProvider.overrideWithValue(store),
        seriesDetailsProvider.overrideWith(
          (ref, key) async => SeriesDetails(
            seasons: {
              for (var s = 1; s < 4; s++)
                s: [
                  for (var e = 1; e < 9; e++)
                    SeriesEpisode(
                      id: '$s-$e',
                      season: s,
                      number: e,
                      title: 'Épisode $e',
                    ),
                ],
            },
          ),
        ),
      ],
      child: const ByTheFireTvApp(),
    ),
  );
  await tester.pumpAndSettle();
  return store;
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

/// From the menu, with the remote.
Future<void> _openTab(WidgetTester tester, String label) async {
  for (var i = 0; i < 9 && _focus.rect.left > 10; i++) {
    await _press(tester, _left);
  }
  for (var i = 0; i < 7; i++) {
    await _press(tester, _up);
  }
  while (!_name(_focus).contains(label)) {
    final before = _focus;
    await _press(tester, _down);
    expect(_focus, isNot(before), reason: '$label is not in the menu');
  }
  await _press(tester, LogicalKeyboardKey.select);
  await _press(tester, _right);
}

void _push(WidgetTester tester, Widget screen) {
  tester
      .state<NavigatorState>(find.byType(Navigator).first)
      .push(MaterialPageRoute<void>(builder: (_) => screen));
}

bool _onMenu(FocusNode node) =>
    node.rect.left < 10 && node.rect.width > 50 && node.rect.width < 90;

/// The arrows, 120 times at random: something has the focus each time, and
/// it is wholly in sight.
Future<void> _wander(WidgetTester tester, String where) async {
  final random = Random(7);
  final problems = <String>{};
  var before = 'opening';
  for (var i = 0; i < 120; i++) {
    final node = _focus;
    final rect = node is FocusScopeNode || node.context == null
        ? null
        : node.rect;
    if (rect == null) {
      problems.add('$before: nothing has the focus');
    } else if (rect.width <= _screen.width &&
        rect.height <= _screen.height &&
        !(Offset.zero & _screen).inflate(1).contains(rect.topLeft) |
            !(Offset.zero & _screen).inflate(1).contains(rect.bottomRight)) {
      problems.add('$before: out of sight, ${_name(node)}');
    }
    final key = [
      _down,
      _down,
      _down,
      _right,
      _right,
      _left,
      _up,
    ][random.nextInt(7)];
    before = '${rect == null ? '?' : _name(node)} then ${key.keyLabel}';
    final inMenu = rect != null && _onMenu(node);
    await _press(tester, key);
    if (rect != null &&
        (key == _up || key == _down) &&
        inMenu != _onMenu(_focus)) {
      problems.add('$before: across the menu, ${_name(_focus)}');
    }
  }
  expect(problems, isEmpty, reason: where);
  expect(tester.takeException(), isNull, reason: where);
}

void main() {
  for (final tab in [
    'Accueil',
    'Suivie',
    'Direct',
    'Films',
    'Séries',
    'Recherche',
    'Réglages',
  ]) {
    testWidgets('$tab: the focus is always in sight', (tester) async {
      await _open(tester);
      await _openTab(tester, tab);
      await _wander(tester, tab);
      // Left leads to the entry of this tab, and stays there.
      for (var i = 0; i < 12 && _focus.rect.left > 10; i++) {
        if (_focus.context!.findAncestorWidgetOfExactType<EditableText>() !=
            null) {
          await _press(tester, _down);
        }
        await _press(tester, _left);
      }
      expect(_name(_focus), contains(tab));
      await _press(tester, _left);
      expect(_name(_focus), contains(tab));
    });
  }

  for (final view in ['Guide', 'En ce moment']) {
    testWidgets('$view: the focus is always in sight', (tester) async {
      await _open(tester);
      await _openTab(tester, 'Direct');
      await _press(tester, _right);
      final button = find.text(view).evaluate().isNotEmpty
          ? find.text(view)
          : find.byTooltip(view);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await _press(tester, _down);
      await _wander(tester, view);
    });
  }

  testWidgets('a film, a series: the focus is always in sight', (tester) async {
    await _open(tester);
    for (final tab in ['Films', 'Séries']) {
      await _openTab(tester, tab);
      await _press(tester, _right);
      await _press(tester, LogicalKeyboardKey.select);
      expect(find.byType(BackButton), findsOneWidget, reason: tab);
      await _wander(tester, 'page of $tab');
      await _press(tester, LogicalKeyboardKey.escape);
    }
  });

  for (final (name, screen) in <(String, Widget Function(CatalogStore))>[
    ('playlist editor', (_) => const PlaylistEditorScreen()),
    ('history', (_) => const WatchJournalScreen()),
    ('new source', (_) => const AddSourceScreen()),
    ('person', (_) => const PersonScreen(id: 1, name: 'Une actrice')),
  ]) {
    testWidgets('$name: the focus is always in sight', (tester) async {
      final store = await _open(tester);
      _push(tester, screen(store));
      await tester.pumpAndSettle();
      // A page still empty: the first arrow takes the focus.
      if (_focus is FocusScopeNode) await _press(tester, _down);
      await _wander(tester, name);
    });
  }

  testWidgets('the card taken out of a row leaves the focus beside it', (
    tester,
  ) async {
    await _open(tester);
    await _press(tester, _down);
    expect(_name(_focus), contains('Film'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Retirer de « Continuer »'), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.select);
    expect(find.text('Retirer de « Continuer »'), findsNothing);
    expect(_focus, isNot(isA<FocusScopeNode>()));
    expect(_name(_focus), contains('Film'));
  });

  testWidgets('a menu of actions: the focus is always in sight', (
    tester,
  ) async {
    await _open(tester);
    await _openTab(tester, 'Direct');
    await _press(tester, _right);
    await tester.longPress(find.byType(FocusTile).last);
    await tester.pumpAndSettle();
    await _wander(tester, 'actions');
  });
}
