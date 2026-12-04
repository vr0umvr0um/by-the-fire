import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

void main() {
  final parser = TitleParser(currentYear: 2026);

  ParsedTitle p(String name, {String? category}) =>
      parser.parse(name, category: category);

  group('language prefixes', () {
    final cases = <String, (String, Set<String>)>{
      'FR - Le Comte de Monte-Cristo': ('Le Comte de Monte-Cristo', {'fr'}),
      'FR: TF1': ('TF1', {'fr'}),
      '|FR| Les Bronzés': ('Les Bronzés', {'fr'}),
      '[EN] The Matrix': ('The Matrix', {'en'}),
      'DE | Dark': ('Dark', {'de'}),
      'AR - مسلسل': ('مسلسل', {'ar'}),
      'TR: Diriliş Ertuğrul': ('Diriliş Ertuğrul', {'tr'}),
      '4K-FR - Dune': ('Dune', {'fr'}),
      'FR - EN - Inception': ('Inception', {'fr', 'en'}),
      'FR/EN | Inception': ('Inception', {'fr', 'en'}),
      'ES • La Casa de Papel': ('La Casa de Papel', {'es'}),
      'ITALIAN: Gomorra': ('Gomorra', {'it'}),
    };
    cases.forEach((raw, expected) {
      test(raw, () {
        final r = p(raw);
        expect(r.title, expected.$1);
        expect(r.audio, expected.$2);
        expect(r.languageSource, LanguageSource.title);
      });
    });
  });

  group('release tags', () {
    test('VOSTFR means French subtitles', () {
      final r = p('Squid Game VOSTFR');
      expect(r.title, 'Squid Game');
      expect(r.subtitles, {'fr'});
      expect(r.audio, isEmpty);
    });

    test('MULTI in brackets', () {
      final r = p('Avatar [MULTI]');
      expect(r.title, 'Avatar');
      expect(r.audio, {multiLanguage});
    });

    test('VF, year and quality at the end', () {
      final r = p('Intouchables 2011 VF FHD');
      expect(r.title, 'Intouchables');
      expect(r.year, 2011);
      expect(r.audio, {'fr'});
      expect(r.quality, {'FHD'});
    });

    test('year in parentheses', () {
      final r = p('FR - Amélie (2001)');
      expect(r.title, 'Amélie');
      expect(r.year, 2001);
    });

    test('H.265 and HDR', () {
      final r = p('Oppenheimer (2023) [4K HDR H.265]');
      expect(r.title, 'Oppenheimer');
      expect(r.quality, {'4K', 'HDR', 'HEVC'});
    });

    test('VO without language', () {
      final r = p('Parasite (VO)');
      expect(r.title, 'Parasite');
      expect(r.original, isTrue);
      expect(r.hasLanguage, isFalse);
    });
  });

  test('episode names without the show and the code', () {
    expect(
      episodeTitle('7 Days Out [MULTI-SUB] - S01E01 - Westminster Dog Show'),
      'Westminster Dog Show',
    );
    expect(episodeTitle('Lupin - S02E03'), isNull);
    expect(episodeTitle('Le grand départ'), 'Le grand départ');
    expect(episodeTitle('Friends 1x05 : The One'), 'The One');
  });

  test('separators and adult categories', () {
    expect(isSeparatorName('✦✦✦ FIFA WC-REPLAYS ✦✦✦'), isTrue);
    expect(isSeparatorName('##### FRANCE #####'), isTrue);
    expect(isSeparatorName('FR: TF1'), isFalse);
    expect(isSeparatorName('*** Star ***'), isTrue);
    expect(isSeparatorName('M6+'), isFalse);
    expect(isSeparatorName('✦✦✦| GENERAL FHD |✦✦✦'), isTrue);
    expect(isSeparatorName('Account Information'), isTrue);
    expect(isSeparatorName('✦●✦ FIFA WC-REPLAYS ✦●✦'), isTrue);
    expect(isSeparatorName('✦●✦PPV| HUB PREMIER ✦●✦'), isTrue);
    expect(isSeparatorName('Information TV'), isFalse);
    expect(isAdultCategory('XX | FOR ADULT'), isTrue);
    expect(isAdultCategory('FR | ADULTES'), isFalse);
    expect(isAdultCategory('EN | 18+'), isTrue);
    expect(isAdultCategory('FR | XXL'), isFalse);
    expect(isAdultCategory('FR | SPORT'), isFalse);
  });

  group('seen in the second PC test', () {
    test('two prefixes: country, then language', () {
      final r = p('IN| TELUGU| Hanuman Ansh - 2026');
      expect(r.title, 'Hanuman Ansh');
      expect(r.year, 2026);
      // Telugu only: "IN" alone would mean Hindi.
      expect(r.audio, ['te']);
      expect(p('IN| MALAYALAM| Orijinal - 2026').title, 'Orijinal');
      expect(p('IN| Summer Holidays - 2026').audio, ['hi']);
    });
    test('cinema recordings: a quality, not part of the title', () {
      final r = p('IN| Yeh Prem Mol Liya - 2026 [HDTS]');
      expect(r.title, 'Yeh Prem Mol Liya');
      expect(r.year, 2026);
      expect(r.quality, {'CAM'});
      expect(p('Hershey - 2026 [HDCAM]').title, 'Hershey');
    });
    test('misspelled and combined MULTI tags', () {
      for (final name in [
        'Dune [MUTLI-SUB]',
        'Dune [MULIT-SUB]',
        'Dune [MULTI-UB]',
        'Dune [MULTI-SUB-AUDIO]',
        'Dune [MULTI-SUB/Audio]',
        'Dune [Dubbed]',
      ]) {
        expect(p(name).title, 'Dune', reason: name);
      }
      expect(p('Dune [MUTLI-SUB]').subtitles, {multiLanguage});
    });
    test('a title starting with In stays whole', () {
      expect(p('In Bruges').title, 'In Bruges');
      expect(p('EN| In a Holidaze - 2026').title, 'In a Holidaze');
    });
  });

  group('MULTI-SUB and friends', () {
    test('several subtitles, not several audio tracks', () {
      final r = p('7 Days Out [MULTI-SUB]');
      expect(r.title, '7 Days Out');
      expect(r.audio, isEmpty);
      expect(r.subtitles, {multiLanguage});
    });
    test('quality and year behind the tag', () {
      final a = p('10 Cloverfield Lane 4K [MULTI-SUB]');
      expect(a.title, '10 Cloverfield Lane');
      expect(a.quality, {'4K'});
      final b = p('Operation Kabul - 2025 [MULTI-AUDIO]');
      expect(b.title, 'Operation Kabul');
      expect(b.year, 2025);
      expect(b.audio, {multiLanguage});
      expect(p('10,000 BC [MULTI-SUB]').title, '10,000 BC');
      expect(
        p('Pride and Prejudice [MULTI SUBS]').title,
        'Pride and Prejudice',
      );
    });
    test('subtitled', () {
      final r = p('Our Blues [SUB]');
      expect(r.title, 'Our Blues');
      expect(r.original, isTrue);
    });
  });

  group('platforms', () {
    test('platform prefix is removed and kept', () {
      final r = p('NETFLIX - FR - The Crown');
      expect(r.title, 'The Crown');
      expect(r.platform, 'NETFLIX');
      expect(r.audio, {'fr'});
    });
  });

  group('flags', () {
    test('flag emoji gives the language', () {
      final r = p('🇫🇷 Lupin');
      expect(r.title, 'Lupin');
      expect(r.audio, {'fr'});
    });

    test('Argentina flag is Spanish, not Arabic', () {
      expect(p('🇦🇷 Relatos Salvajes').audio, {'es'});
    });
  });

  group('episodes', () {
    test('SxxEyy is extracted', () {
      final r = p('FR - Lupin S02E05');
      expect(r.title, 'Lupin');
      expect(r.season, 2);
      expect(r.episode, 5);
      expect(r.audio, {'fr'});
    });

    test('S01 E10 with a space and an episode title', () {
      final r = p('The Office S01 E10 - Hot Girl');
      expect(r.title, 'The Office');
      expect(r.season, 1);
      expect(r.episode, 10);
    });
  });

  group('titles that must not be broken', () {
    final unchanged = [
      'It',
      'It Chapter Two',
      'Spider-Man: No Way Home',
      'Mission: Impossible',
      'The Italian Job',
      'Star Wars: A New Hope',
      'Blade Runner 2049',
      'Love Actually',
    ];
    for (final title in unchanged) {
      test(title, () => expect(p(title).title, title));
    }

    test('a number title keeps its number', () {
      final r = p('1917 (2019)');
      expect(r.title, '1917');
      expect(r.year, 2019);
    });

    test('an all-caps title keeps a language word', () {
      expect(p('THE ITALIAN').title, 'THE ITALIAN');
    });

    test('a title made only of a tag is kept', () {
      expect(p('MULTI').title, 'MULTI');
    });
  });

  group('category fallback', () {
    test('language from "FR | FILMS"', () {
      final r = p('Le Dîner de cons', category: 'FR | FILMS');
      expect(r.audio, {'fr'});
      expect(r.languageSource, LanguageSource.category);
    });

    test('language word anywhere in the category', () {
      expect(parser.languagesOfCategory('NETFLIX ARABIC SERIES'), {'ar'});
    });

    test('"IN CINEMA" is not Hindi but "IN | MOVIES" is', () {
      expect(parser.languagesOfCategory('NOW IN CINEMA'), isEmpty);
      expect(parser.languagesOfCategory('IN | MOVIES'), {'hi'});
    });

    test('title tag wins over the category', () {
      final r = p('EN - Friends', category: 'FR | SERIES');
      expect(r.audio, {'en'});
      expect(r.languageSource, LanguageSource.title);
    });
  });

  group('script fallback', () {
    final cases = {
      'Ирония судьбы': 'ru',
      'باب الحارة': 'ar',
      '사랑의 불시착': 'ko',
      'となりのトトロ': 'ja',
      '霸王别姬': 'zh',
      'Ο Θίασος': 'el',
    };
    cases.forEach((title, lang) {
      test(title, () {
        final r = p(title);
        expect(r.audio, {lang});
        expect(r.languageSource, LanguageSource.script);
      });
    });

    test('Latin text has no script language', () {
      expect(p('Matrix').languageSource, LanguageSource.none);
    });
  });

  group('provider conventions seen in a real playlist', () {
    final cases = <String, (String, Set<String>)>{
      'GE| Malcolm Mittendrin': ('Malcolm Mittendrin', {'de'}),
      'SW| SVT 1 HD': ('SVT 1', {'sv'}),
      'KO| Gonjiam: Haunted Asylum - 2018': ('Gonjiam: Haunted Asylum', {'ko'}),
      'MY| TV1 HD': ('TV1', {'ms'}),
      'EXYU| BANOVINA TV HD': ('BANOVINA TV', {'sh'}),
      'ARG| CANAL ORBE 21 HD': ('CANAL ORBE 21', {'es'}),
      'IE| S4C FHD': ('S4C', {'en'}),
      '24/7-GR| Fraggle Rock: Back to the Rock': (
        'Fraggle Rock: Back to the Rock',
        {'el'},
      ),
      'UEFA-UK| BBC 1 HD': ('BBC 1', {'en'}),
      'LATIN-LT| DAZN LALIGA 1 HD': ('DAZN LALIGA 1', {'es', 'lt'}),
    };
    cases.forEach((raw, expected) {
      test(raw, () {
        final r = p(raw);
        expect(r.title, expected.$1);
        expect(r.audio, expected.$2);
      });
    });

    test('noise-only prefix is removed without a language', () {
      final r = p('VIP| SHAHID CINEMA 1');
      expect(r.title, 'SHAHID CINEMA 1');
      expect(r.hasLanguage, isFalse);
    });

    test('region-prefixed categories', () {
      expect(parser.languagesOfCategory('AM | USA ESPN PLUS'), {'en'});
      expect(parser.languagesOfCategory('EU | UK GENERAL'), {'en'});
      expect(parser.languagesOfCategory('AS | PAKISTAN'), {'ur'});
      expect(parser.languagesOfCategory('[CH] CHINA'), {'zh'});
      expect(parser.languagesOfCategory('[EXYU] STRANI FILMOVI'), {'sh'});
      expect(parser.languagesOfCategory('EU | GREECE ΚΙΝΗΜΑΤΟΓΡΑΦΟς'), {'el'});
    });

    test('Switzerland-style CH prefix falls back to the category', () {
      final r = p('CH| Table for Six', category: '[CH] CHINA');
      expect(r.title, 'Table for Six');
      expect(r.audio, {'zh'});
    });
  });

  group('custom rules', () {
    test('user tag is recognised', () {
      final custom = TitleParser(customTags: {'TRK': 'tr'}, currentYear: 2026);
      final r = custom.parse('TRK - Kurtlar Vadisi');
      expect(r.title, 'Kurtlar Vadisi');
      expect(r.audio, {'tr'});
    });
  });

  group('grouping', () {
    test('accents, case and tags do not split a group', () {
      final a = p('FR - Amélie (2001)');
      final b = p('EN | AMELIE (2001) [4K]');
      expect(
        groupKeyFor(kind: 'movie', title: a.title, year: a.year),
        groupKeyFor(kind: 'movie', title: b.title, year: b.year),
      );
    });

    test('TMDB id wins over the title', () {
      expect(
        groupKeyFor(kind: 'movie', title: 'x', tmdbId: 603),
        'movie:tmdb:603',
      );
    });
  });

  test('ordinals written differently make the same work', () {
    String key(String name) {
      final r = TitleParser().parse(name);
      return groupKeyFor(kind: 'movie', title: r.title, year: r.year);
    }

    expect(
      key('FR| Le Parrain : 2ème Partie'),
      key('FR| Le Parrain, 2e partie'),
    );
    expect(key('Rocky 2nd Round'), key('Rocky 2 Round'));
    // A word that only ends like an ordinal stays whole.
    expect(normalizeTitle('Ste Anne'), 'ste anne');
    expect(normalizeTitle('The 1st'), 'the 1');
  });
}
