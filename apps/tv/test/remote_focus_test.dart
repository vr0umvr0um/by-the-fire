import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/main.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/edit_actions.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _ring = BorderSide(color: BtfColors.rose, width: 3);

BorderSide? _side(ShapeBorder? shape) =>
    shape is OutlinedBorder ? shape.side : null;

BorderSide? _buttonSide(WidgetTester tester, String label) => _side(
  tester
      .widget<Material>(
        find
            .ancestor(of: find.text(label), matching: find.byType(Material))
            .first,
      )
      .shape,
);

BorderSide? _lineSide(WidgetTester tester, String label) => _side(
  (tester
              .widget<Ink>(
                find
                    .ancestor(of: find.text(label), matching: find.byType(Ink))
                    .first,
              )
              .decoration!
          as ShapeDecoration)
      .shape,
);

Future<BuildContext> _open(WidgetTester tester, FormFactor formFactor) async {
  final store = CatalogStore.inMemory();
  addTearDown(store.close);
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
  return tester.element(find.byType(Scaffold).first);
}

void main() {
  testWidgets('the remote is seen on the lines of an action menu', (
    tester,
  ) async {
    final context = await _open(tester, FormFactor.tv);
    unawaited(
      showActions(context, 'Lupin', [
        EditAction(Icons.edit, 'Renommer', () {}),
        EditAction(Icons.close, 'Retirer', () {}),
      ]),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_lineSide(tester, 'Retirer'), _ring);
    expect(_lineSide(tester, 'Renommer'), isNot(_ring));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_lineSide(tester, 'Renommer'), _ring);
    expect(_lineSide(tester, 'Retirer'), isNot(_ring));
  });

  testWidgets('the remote is seen on the buttons of a dialog', (tester) async {
    final context = await _open(tester, FormFactor.tv);
    unawaited(
      confirm(context, title: 'Effacer ?', text: 'Tout.', action: 'Effacer'),
    );
    await tester.pumpAndSettle();
    expect(_buttonSide(tester, 'Effacer'), _ring);
    expect(_buttonSide(tester, 'Annuler'), isNot(_ring));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(_buttonSide(tester, 'Annuler'), _ring);
    expect(_buttonSide(tester, 'Effacer'), isNot(_ring));
  });

  testWidgets('a phone shows no ring without a remote', (tester) async {
    final context = await _open(tester, FormFactor.mobile);
    unawaited(
      confirm(context, title: 'Effacer ?', text: 'Tout.', action: 'Effacer'),
    );
    await tester.pumpAndSettle();
    expect(_buttonSide(tester, 'Effacer'), isNot(_ring));
    Navigator.of(tester.element(find.text('Effacer'))).pop();
    await tester.pumpAndSettle();
    unawaited(
      showActions(context, 'Lupin', [EditAction(Icons.edit, 'Ouvrir', () {})]),
    );
    await tester.pumpAndSettle();
    expect(_lineSide(tester, 'Ouvrir'), isNot(_ring));
  });
}
