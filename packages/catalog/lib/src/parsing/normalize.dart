/// Text normalisation shared by grouping and search.
library;

const _from = 'àáâãäåāăąçćčďèéêëēėęěìíîïīįłñńňòóôõöøōőŕřśšşșťţțùúûüūůűųýÿžźż';
const _to = 'aaaaaaaaacccdeeeeeeeeiiiiiilnnnoooooooorrsssstttuuuuuuuuyyzzz';

final Map<int, int> _fold = {
  for (var i = 0; i < _from.length; i++) _from.codeUnitAt(i): _to.codeUnitAt(i),
};

/// Lower case, without Latin diacritics. Other scripts are kept as is.
String foldDiacritics(String input) {
  final lower = input.toLowerCase();
  final out = StringBuffer();
  for (final unit in lower.codeUnits) {
    final mapped = _fold[unit];
    if (mapped != null) {
      out.writeCharCode(mapped);
    } else if (unit == 0x00DF) {
      out.write('ss'); // ß
    } else if (unit == 0x00E6) {
      out.write('ae'); // æ
    } else if (unit == 0x0153) {
      out.write('oe'); // œ
    } else {
      out.writeCharCode(unit);
    }
  }
  return out.toString();
}

final _nonWord = RegExp(r"[^\p{L}\p{N}]+", unicode: true);

/// "2ème", "2e", "2nd", "2nde": an ordinal, written in many ways.
final _ordinal = RegExp(r'\b(\d+)(?:eme|e|er|ere|re|nd|nde|rd|th|st)\b');

/// Key used to recognise the same title written differently:
/// "Amélie (2001)" and "AMELIE" both give "amelie", "Le Parrain : 2ème
/// Partie" and "Le Parrain, 2e partie" both "le parrain 2 partie".
String normalizeTitle(String title) =>
    foldDiacritics(title)
        .replaceAll(_nonWord, ' ')
        .replaceAllMapped(_ordinal, (m) => m[1]!)
        .trim();
