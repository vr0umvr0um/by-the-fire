import 'package:btf_tv/src/update/update_ui.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
