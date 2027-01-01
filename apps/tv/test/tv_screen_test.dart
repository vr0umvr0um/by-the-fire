import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/main.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/player_screen.dart';
import 'package:btf_tv/src/ui/tv_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/playlist.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<CatalogStore> open(
    WidgetTester tester, {
    FormFactor device = FormFactor.tv,
    bool margins = true,
    String? textSize = 'xlarge',
  }) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(name: 'Test', url: 'x');
    await tester.runAsync(
      () async => importPlaylist(store, id, [
        for (var i = 1; i < 20; i++)
          Entry.live('FR| INFO', 'FR| Chaine $i HD', id: '$i'),
        for (var i = 10; i < 50; i++)
          Entry.movie('FR| DRAME', 'FR| Film $i (2010)', id: '$i'),
      ]),
    );
    store
      ..setSetting(
        ImportController.rulesSettingKey(id),
        '${TitleParser.rulesVersion}',
      )
      ..setSetting(marginsKey, margins ? 'true' : null)
      ..setSetting(textSizeKey, textSize);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(device),
          catalogStoreProvider.overrideWithValue(store),
        ],
        child: const ByTheFireTvApp(),
      ),
    );
    await tester.pumpAndSettle();
    return store;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  for (final tab in [
    'Accueil',
    'Suivie',
    'Direct',
    'Films',
    'Séries',
    'Recherche',
    'Réglages',
  ]) {
    testWidgets('$tab, very large texts inside the margins', (tester) async {
      await open(tester);
      await tester.tap(find.text(tab).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      const safe = Rect.fromLTRB(48, 27, 912, 513);
      for (final key in [
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowLeft,
      ]) {
        await press(tester, key);
        expect(tester.takeException(), isNull);
        final focus = FocusManager.instance.primaryFocus!.rect;
        expect(
          safe.inflate(8).expandToInclude(focus),
          safe.inflate(8),
          reason: '$tab, after ${key.keyLabel}: $focus',
        );
      }
    });
  }

  testWidgets('nothing changes by default, nor off a TV', (tester) async {
    await open(tester, margins: false, textSize: null);
    var media = MediaQuery.of(tester.element(find.byType(Scaffold).first));
    expect(media.size, const Size(960, 540));
    expect(media.textScaler.scale(10), 10);

    await tester.pumpWidget(const SizedBox());
    await open(tester, device: FormFactor.desktop);
    media = MediaQuery.of(tester.element(find.byType(Scaffold).first));
    expect(media.size, const Size(960, 540));
    expect(media.textScaler.scale(10), 10);
  });

  testWidgets('a video fills the screen, its controls keep to the margins', (
    tester,
  ) async {
    await open(tester);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    const video = Key('video');
    Navigator.of(tester.element(find.byType(Scaffold).first)).push(
      MaterialPageRoute<void>(
        builder: (_) => FullBleed(
          child: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(key: video, color: Colors.black),
                InfoOverlay(
                  barFocus: focus,
                  item: null,
                  number: 1,
                  total: 2,
                  showButtons: false,
                  onPrevious: () {},
                  onNext: () {},
                  onTracks: () {},
                  onChannels: () {},
                  favorite: false,
                  onFavorite: () {},
                  onBack: null,
                  onClose: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.byKey(video)),
      const Rect.fromLTWH(0, 0, 960, 540),
    );
    final last = tester.getRect(
      find.byTooltip('Liste des chaînes (L ou Guide)'),
    );
    expect(last.right, lessThanOrEqualTo(912));
    expect(last.bottom, lessThanOrEqualTo(513));
  });
}
