import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/downloads.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/downloads_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<CatalogStore> open(WidgetTester tester, FormFactor device) async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(device),
          catalogStoreProvider.overrideWithValue(store),
          downloadsDirProvider.overrideWith(
            (ref) async => throw const FileSystemException('none'),
          ),
        ],
        child: const MaterialApp(home: DownloadsScreen()),
      ),
    );
    await tester.pump();
    return store;
  }

  testWidgets('« Wi-Fi uniquement » is on at first, and can be turned off', (
    tester,
  ) async {
    final store = await open(tester, FormFactor.mobile);
    const label = 'Télécharger en Wi-Fi uniquement';
    expect(
      tester
          .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, label))
          .value,
      isTrue,
    );
    await tester.tap(find.text(label));
    await tester.pump();
    expect(store.setting(downloadWifiKey), 'false');
  });

  testWidgets('no Wi-Fi setting on a computer', (tester) async {
    await open(tester, FormFactor.desktop);
    expect(find.textContaining('Wi-Fi'), findsNothing);
  });
}
