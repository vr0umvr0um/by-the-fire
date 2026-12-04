import 'package:btf_catalog/btf_catalog.dart';

/// Short label of a language code on the tags: "FR", "MULTI", and "EXYU"
/// for Serbo-Croatian ("SH" says nothing; the providers write EXYU).
String languageLabel(String code) => switch (code) {
  multiLanguage => 'MULTI',
  'sh' => 'EXYU',
  _ => code.toUpperCase(),
};
