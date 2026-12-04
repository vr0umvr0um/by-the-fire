/// Tables used to recognise languages and release tags in IPTV titles and
/// category names. Codes are ISO 639-1 (`fr`, `en`, …); `mul` means
/// "several audio tracks" (MULTI).
library;

/// Special code for MULTI releases (several audio languages).
const String multiLanguage = 'mul';

/// Short codes as written by IPTV providers (country or language codes).
/// Only recognised when written in upper case, to avoid words like "It".
const Map<String, String> languageCodes = {
  // French
  'FR': 'fr', 'FRA': 'fr', 'FRE': 'fr', 'QC': 'fr',
  // English
  'EN': 'en', 'ENG': 'en', 'UK': 'en', 'US': 'en', 'USA': 'en', 'GB': 'en',
  'AU': 'en',
  // German
  'DE': 'de', 'GER': 'de', 'DEU': 'de', 'AT': 'de',
  'GE': 'de', // common IPTV spelling for Germany (also Georgia, rarer)
  // Italian
  'IT': 'it', 'ITA': 'it',
  // Spanish
  'ES': 'es', 'ESP': 'es', 'SPA': 'es', 'LAT': 'es', 'MX': 'es',
  'ARG': 'es', 'CO': 'es', 'UY': 'es', 'CR': 'es', 'DO': 'es', 'CL': 'es',
  'PE': 'es', 'VE': 'es', 'EC': 'es',
  // Portuguese
  'PT': 'pt', 'POR': 'pt', 'BR': 'pt',
  // Dutch
  'NL': 'nl', 'NLD': 'nl', 'DUT': 'nl',
  // Arabic
  'AR': 'ar', 'ARA': 'ar',
  // Turkish
  'TR': 'tr', 'TUR': 'tr',
  // Eastern Europe
  'PL': 'pl', 'POL': 'pl', 'RU': 'ru', 'RUS': 'ru', 'UA': 'uk', 'UKR': 'uk',
  'RO': 'ro', 'ROM': 'ro', 'RUM': 'ro', 'HU': 'hu', 'HUN': 'hu',
  'CZ': 'cs', 'CZE': 'cs', 'SK': 'sk', 'SVK': 'sk', 'BG': 'bg', 'BUL': 'bg',
  'HR': 'hr', 'CRO': 'hr', 'RS': 'sr', 'SRB': 'sr', 'BA': 'bs', 'BOS': 'bs',
  'MK': 'mk', 'MKD': 'mk', 'SI': 'sl', 'SLO': 'sl', 'BIH': 'bs',
  'LV': 'lv', 'LT': 'lt', 'EE': 'et', 'EST': 'et',
  // Greek, Albanian
  'GR': 'el', 'GRE': 'el', 'AL': 'sq', 'ALB': 'sq',
  // Nordic
  'SE': 'sv',
  'SW': 'sv',
  'SWE': 'sv',
  'IS': 'is',
  'NO': 'no',
  'NOR': 'no',
  'DK': 'da',
  'DAN': 'da',
  'FI': 'fi', 'FIN': 'fi',
  // Middle East, Asia
  'IR': 'fa', 'PER': 'fa', 'FA': 'fa', 'KU': 'ku', 'KUR': 'ku',
  'ARM': 'hy', 'GEO': 'ka', 'AFG': 'fa', 'KO': 'ko', 'MY': 'ms',
  'MT': 'mt', 'IE': 'en', 'HT': 'fr', 'SU': 'nl',
  'IL': 'he', 'HEB': 'he', 'HI': 'hi', 'HIN': 'hi', 'IN': 'hi',
  'PK': 'ur', 'URD': 'ur', 'BD': 'bn', 'BEN': 'bn', 'CN': 'zh', 'CHI': 'zh',
  'ZH': 'zh', 'JP': 'ja', 'JPN': 'ja', 'JAP': 'ja', 'KR': 'ko', 'KOR': 'ko',
  'TH': 'th', 'THA': 'th', 'VN': 'vi', 'VIE': 'vi', 'ID': 'id',
  'PH': 'tl', 'FIL': 'tl', 'SO': 'so', 'SOM': 'so',
};

/// Full language or country words, recognised in any case.
const Map<String, String> languageWords = {
  'FRENCH': 'fr',
  'FRANCAIS': 'fr',
  'FRANÇAIS': 'fr',
  'FRANCE': 'fr',
  'ENGLISH': 'en',
  'GERMAN': 'de',
  'DEUTSCH': 'de',
  'GERMANY': 'de',
  'ITALIAN': 'it',
  'ITALIANO': 'it',
  'ITALIA': 'it',
  'ITALY': 'it',
  'SPANISH': 'es',
  'ESPAÑOL': 'es',
  'ESPANOL': 'es',
  'CASTELLANO': 'es',
  'LATINO': 'es',
  'SPAIN': 'es',
  'ESPAÑA': 'es',
  'ESPANA': 'es',
  'PORTUGUESE': 'pt',
  'PORTUGUES': 'pt',
  'PORTUGUÊS': 'pt',
  'PORTUGAL': 'pt',
  'BRASIL': 'pt',
  'BRAZIL': 'pt',
  'DUTCH': 'nl',
  'NEDERLANDS': 'nl',
  'ARABIC': 'ar',
  'ARAB': 'ar',
  'ARABE': 'ar',
  'عربي': 'ar',
  'TURKISH': 'tr',
  'TURK': 'tr',
  'TÜRK': 'tr',
  'TURKIYE': 'tr',
  'TÜRKIYE': 'tr',
  'TURKEY': 'tr',
  'POLISH': 'pl',
  'POLSKI': 'pl',
  'POLSKA': 'pl',
  'RUSSIAN': 'ru',
  'UKRAINIAN': 'uk',
  'ROMANIAN': 'ro',
  'ROMANIA': 'ro',
  'HUNGARIAN': 'hu',
  'CZECH': 'cs',
  'SLOVAK': 'sk',
  'BULGARIAN': 'bg',
  'CROATIAN': 'hr',
  'SERBIAN': 'sr',
  'BOSNIAN': 'bs',
  'MACEDONIAN': 'mk',
  'SLOVENIAN': 'sl',
  'GREEK': 'el',
  'ALBANIAN': 'sq',
  'SHQIP': 'sq',
  'SWEDISH': 'sv',
  'NORWEGIAN': 'no',
  'DANISH': 'da',
  'FINNISH': 'fi',
  'PERSIAN': 'fa',
  'FARSI': 'fa',
  'IRAN': 'fa',
  'KURDISH': 'ku',
  'HEBREW': 'he',
  'HINDI': 'hi',
  'URDU': 'ur',
  'BANGLA': 'bn',
  'BENGALI': 'bn',
  'TAMIL': 'ta',
  'TELUGU': 'te',
  'MALAYALAM': 'ml',
  'PUNJABI': 'pa',
  'CHINESE': 'zh',
  'MANDARIN': 'zh',
  'CANTONESE': 'zh',
  'JAPANESE': 'ja',
  'KOREAN': 'ko',
  'THAI': 'th',
  'VIETNAMESE': 'vi',
  'INDONESIAN': 'id',
  'FILIPINO': 'tl',
  'SOMALI': 'so',
  // Ex-Yugoslavia: Serbo-Croatian.
  'EXYU': 'sh', 'BALKAN': 'sh', 'SERIJE': 'sh', 'FILMOVI': 'sh',
  // Country names used in category names.
  'LATIN': 'es', 'MEXICO': 'es', 'ARGENTINA': 'es', 'COLOMBIA': 'es',
  'CHILE': 'es', 'PERU': 'es', 'AUSTRALIA': 'en', 'IRELAND': 'en',
  'SCOTLAND': 'en', 'NIGERIA': 'en', 'PAKISTAN': 'ur', 'INDIA': 'hi',
  'GREECE': 'el', 'ALBANIA': 'sq', 'SWEDEN': 'sv', 'SVENSK': 'sv',
  'NORWAY': 'no', 'DENMARK': 'da', 'FINLAND': 'fi', 'ICELAND': 'is',
  'MALTA': 'mt', 'POLAND': 'pl', 'BULGARIA': 'bg', 'HUNGARY': 'hu',
  'NETHERLANDS': 'nl', 'AUSTRIA': 'de', 'ALGERIA': 'ar', 'MOROCCO': 'ar',
  'TUNISIA': 'ar', 'EGYPT': 'ar', 'SENEGAL': 'fr', 'ARMENIA': 'hy',
  'GEORGIA': 'ka', 'LATVIA': 'lv', 'LITHUANIA': 'lt', 'ESTONIA': 'et',
  'UKRAINE': 'uk', 'RUSSIA': 'ru', 'CHINA': 'zh', 'JAPAN': 'ja',
  'KOREA': 'ko', 'MALAYSIA': 'ms', 'THAILAND': 'th', 'VIETNAM': 'vi',
  'PHILIPPINES': 'tl', 'INDONESIA': 'id', 'ISRAEL': 'he',
  'KURDISTAN': 'ku', 'AFGHANISTAN': 'fa',
};

/// Prefix words that are neither part of the title nor a language: removed
/// with the language tags ("VIP| …", "24/7-GR| …", "UEFA-UK| …").
/// Noise words recognised in any case ("[Dubbed]", "MULTISUB/Audio").
const Set<String> anyCaseNoiseTags = {
  'AUDIO',
  'DUBBED',
  'DUB',
  'UNCEN',
  'UNCENSORED',
};

const Set<String> noiseTags = {
  'VIP',
  'PPV',
  'XMAS',
  'DSTV',
  'UEFA',
  '247',
  'EVENT',
  'EVENTS',
  'LIVE',
  'NEW',
  'TOP',
  'HOT',
};

/// Region prefixes of category names ("AM | USA …", "EU | UK …"): the token
/// after them is a country code.
const Set<String> regionTags = {'AM', 'EU', 'AS', 'AF', 'OC', 'LATAM', 'MENA'};

/// Country flags (emoji) mapped to the main language of the country.
const Map<String, String> flagCountries = {
  'FR': 'fr',
  'GB': 'en',
  'US': 'en',
  'AU': 'en',
  'IE': 'en',
  'DE': 'de',
  'AT': 'de',
  'IT': 'it',
  'ES': 'es',
  'MX': 'es',
  'AR': 'es',
  'CO': 'es',
  'CL': 'es',
  'PE': 'es',
  'PT': 'pt',
  'BR': 'pt',
  'NL': 'nl',
  'TR': 'tr',
  'PL': 'pl',
  'RU': 'ru',
  'UA': 'uk',
  'RO': 'ro',
  'GR': 'el',
  'AL': 'sq',
  'IN': 'hi',
  'PK': 'ur',
  'BD': 'bn',
  'CN': 'zh',
  'TW': 'zh',
  'HK': 'zh',
  'JP': 'ja',
  'KR': 'ko',
  'SE': 'sv',
  'NO': 'no',
  'DK': 'da',
  'FI': 'fi',
  'HU': 'hu',
  'CZ': 'cs',
  'SK': 'sk',
  'BG': 'bg',
  'HR': 'hr',
  'RS': 'sr',
  'BA': 'bs',
  'MK': 'mk',
  'SI': 'sl',
  'IR': 'fa',
  'IL': 'he',
  'TH': 'th',
  'VN': 'vi',
  'ID': 'id',
  'PH': 'tl',
  'SO': 'so',
  'SA': 'ar',
  'AE': 'ar',
  'EG': 'ar',
  'MA': 'ar',
  'DZ': 'ar',
  'TN': 'ar',
  'LB': 'ar',
  'IQ': 'ar',
  'SY': 'ar',
  'JO': 'ar',
  'KW': 'ar',
  'QA': 'ar',
};

/// French release tags: audio language, subtitles, MULTI, original version.
/// Recognised in any case when at least 4 letters long, upper case otherwise.
const Map<String, ReleaseTag> releaseTags = {
  'VF': ReleaseTag.audio('fr'),
  'VFF': ReleaseTag.audio('fr'),
  'VFQ': ReleaseTag.audio('fr'),
  'VFI': ReleaseTag.audio('fr'),
  'VF2': ReleaseTag.audio('fr'),
  'TRUEFRENCH': ReleaseTag.audio('fr'),
  'VOSTFR': ReleaseTag.subtitles('fr'),
  'SUBFRENCH': ReleaseTag.subtitles('fr'),
  'VOST': ReleaseTag.subtitles('fr'),
  'MULTI': ReleaseTag.audio(multiLanguage),
  // "[MULTI-SUB]" is joined into one word before parsing: several
  // subtitle languages, not several audio tracks.
  'MULTISUB': ReleaseTag.subtitles(multiLanguage),
  'MULTISUBS': ReleaseTag.subtitles(multiLanguage),
  'SUB': ReleaseTag.original(),
  'SUBS': ReleaseTag.original(),
  'SUBBED': ReleaseTag.original(),
  'VO': ReleaseTag.original(),
  'VOA': ReleaseTag.original(),
};

/// Quality tags, mapped to a canonical label.
const Map<String, String> qualityTags = {
  '4K': '4K',
  'UHD': '4K',
  '2160P': '4K',
  '4K+': '4K',
  'FHD': 'FHD',
  '1080P': 'FHD',
  '1080': 'FHD',
  'HD': 'HD',
  '720P': 'HD',
  'HQ': 'HD',
  'SD': 'SD',
  '480P': 'SD',
  'LQ': 'SD',
  'HEVC': 'HEVC',
  'H265': 'HEVC',
  'X265': 'HEVC',
  'H264': 'H264',
  'X264': 'H264',
  'HDR': 'HDR',
  'HDR10': 'HDR',
  'DV': 'DV',
  '3D': '3D',
  '60FPS': '60FPS',
  '50FPS': '50FPS',
  // Filmed in a cinema: worth knowing before playing.
  'HDTS': 'CAM',
  'HDCAM': 'CAM',
  'HDTC': 'CAM',
  'CAM': 'CAM',
  'CAMRIP': 'CAM',
  'TELESYNC': 'CAM',
};

enum ReleaseTagKind { audio, subtitles, original }

class ReleaseTag {
  const ReleaseTag.audio(this.language) : kind = ReleaseTagKind.audio;
  const ReleaseTag.subtitles(this.language) : kind = ReleaseTagKind.subtitles;
  const ReleaseTag.original() : kind = ReleaseTagKind.original, language = null;

  final ReleaseTagKind kind;
  final String? language;
}
