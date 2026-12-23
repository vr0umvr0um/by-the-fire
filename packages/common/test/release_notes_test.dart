import 'package:btf_common/btf_common.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _long = [for (var i = 1; i <= 40; i++) '### feat: nouveauté $i']
    .join('\n\n');

class _LongNotes extends Updater {
  _LongNotes() : super(tvUpdates);

  @override
  Future<String> notesOf([String? version]) async => _long;
}

/// The arrows go through the whole text, and [button] keeps the focus.
Future<void> _scrolls(WidgetTester tester, String button) async {
  final position = tester
      .state<ScrollableState>(find.byType(Scrollable).first)
      .position;
  expect(position.maxScrollExtent, greaterThan(0));
  Future<void> press(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  for (var i = 0; i < 40; i++) {
    await press(LogicalKeyboardKey.arrowDown);
  }
  expect(position.pixels, position.maxScrollExtent);
  for (var i = 0; i < 40; i++) {
    await press(LogicalKeyboardKey.arrowUp);
  }
  expect(position.pixels, 0);
  expect(Focus.of(tester.element(find.text(button))).hasFocus, isTrue);
}

void main() {
  test('wrapped commit lines become sentences again', () {
    const notes =
        '### Corrections après le test\n\n'
        'Les films en tête suivent\nl’ordre des catégories.\n'
        '- un point\n- un autre\n\n'
        '**Full Changelog**: https://x';
    expect(
      releaseNotesText(notes),
      'Corrections après le test\n\n'
      'Les films en tête suivent l’ordre des catégories.\n'
      '- un point\n- un autre',
    );
  });

  test('the type of a commit is not shown', () {
    expect(
      releaseNotesText(
        '### fix: ne plus rogner les affiches\n\n'
        '### feat(tv): écouter une radio\n\n'
        '### Suite : un titre sans type',
      ),
      'Ne plus rogner les affiches\n\n'
      'Écouter une radio\n\n'
      'Suite : un titre sans type',
    );
  });

  test('technical commits are left out, with their details', () {
    expect(
      releaseNotesText(
        '### chore: bump file_picker 13.6.3\n\n'
        '- détail du commit\n\nEncore un détail.\n\n'
        '### fix: afficher les images\n\nDétail utile.\n\n'
        '### refactor(tv): découper le guide\n\n'
        '### Chorégraphie : un titre sans type',
      ),
      'Afficher les images\n\nDétail utile.\n\n'
      'Chorégraphie : un titre sans type',
    );
    expect(releaseNotesText('### chore: bump flutter\n'), '');
  });

  testWidgets('the remote scrolls the notes of the version', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [updaterProvider(tvUpdates).overrideWithValue(_LongNotes())],
        child: const MaterialApp(home: ReleaseNotesDialog(target: tvUpdates)),
      ),
    );
    await tester.pumpAndSettle();
    await _scrolls(tester, 'Fermer');
  });

  testWidgets('the remote scrolls the notes of an update', (tester) async {
    final update = AvailableUpdate(
      version: AppVersion.tryParse('9.9.9')!,
      notes: _long,
      pageUrl: Uri(),
      asset: (name: 'app.apk', url: Uri(), size: 1),
      checksums: Uri(),
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showUpdateDialog(context, tvUpdates, update),
              child: const Text('Ouvrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    await _scrolls(tester, 'Mettre à jour');
  });
}
