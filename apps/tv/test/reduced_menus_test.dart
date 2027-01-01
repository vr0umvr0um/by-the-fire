import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/main.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/works_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/playlist.dart';

void main() {
  /// The app on « Films », 60 films in 12 categories, the focus in the menu.
  Future<void> openFilms(WidgetTester tester, FormFactor formFactor) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(name: 'Test', url: 'x');
    await tester.runAsync(
      () async => importPlaylist(store, id, [
        for (var i = 10; i < 70; i++)
          Entry.movie('FR| GENRE ${i % 12}', 'FR| Film $i'),
      ]),
    );
    store.setSetting(
      ImportController.rulesSettingKey(id),
      '${TitleParser.rulesVersion}',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(formFactor),
          catalogStoreProvider.overrideWithValue(store),
        ],
        child: const ByTheFireTvApp(),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Films'));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  double gridLeft(WidgetTester tester) =>
      tester.getTopLeft(find.byType(GridView)).dx;

  bool labelsShown(WidgetTester tester) =>
      tester
          .widget<AnimatedOpacity>(
            find.ancestor(
              of: find.text('Réglages'),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity ==
      1;

  bool focusIn<T extends Widget>() =>
      FocusManager.instance.primaryFocus!.context!
          .findAncestorWidgetOfExactType<T>() !=
      null;

  testWidgets('with the remote, both menus are reduced among the posters', (
    tester,
  ) async {
    await openFilms(tester, FormFactor.tv);
    expect(labelsShown(tester), isTrue);
    final left = gridLeft(tester);
    final size = tester.getSize(find.byType(PosterTile).first);

    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(gridLeft(tester), left, reason: 'on the categories');
    await press(tester, LogicalKeyboardKey.arrowRight);
    // The filters may take two lines above the posters.
    if (!focusIn<PosterTile>()) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focusIn<PosterTile>(), isTrue);
    expect(labelsShown(tester), isFalse);
    expect(gridLeft(tester), left - 32 - 252);
    expect(tester.getSize(find.byType(PosterTile).first), size);

    // Down the list, the place is kept.
    for (var i = 0; i < 4; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusIn<PosterTile>(), isTrue);
    final scroll = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(GridView),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    final offset = scroll.pixels;
    expect(offset, greaterThan(0));

    // From one poster to the next, up to the first column.
    final firstColumn = tester.getCenter(find.byType(PosterTile).first).dx;
    while (FocusManager.instance.primaryFocus!.rect.center.dx >
        firstColumn + 1) {
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(labelsShown(tester), isFalse);
    }
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(gridLeft(tester), left);
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
      find.descendant(
        of: find.byElementPredicate((e) => e == focused),
        matching: find.text('Tous les films'),
      ),
      findsOneWidget,
    );
    expect(scroll.pixels, offset);

    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusIn<WorksScreen>(), isFalse);
    expect(labelsShown(tester), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('with a large text, nothing overflows', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openFilms(tester, FormFactor.tv);
    expect(tester.takeException(), isNull);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(labelsShown(tester), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('with the mouse too, and back over the menu', (tester) async {
    await openFilms(tester, FormFactor.desktop);
    final left = gridLeft(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 300));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(const Offset(610, 300));
    await tester.pumpAndSettle();
    expect(gridLeft(tester), lessThan(left));

    await mouse.moveTo(const Offset(80, 300));
    await tester.pumpAndSettle();
    expect(gridLeft(tester), left);
  });

  testWidgets('the menus of « Direct » stay as they are', (tester) async {
    await openFilms(tester, FormFactor.tv);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(labelsShown(tester), isFalse);
    await tester.tap(find.text('Direct'));
    await tester.pumpAndSettle();
    expect(labelsShown(tester), isTrue);
  });
}
