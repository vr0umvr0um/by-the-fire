import 'package:btf_catalog/btf_catalog.dart';

/// IPTV streams do not say where the opening credits end: marked once by
/// hand, it holds for every episode of the series, on every device.
String _key(String groupKey) => '${CatalogSync.introEndPrefix}$groupKey';

Duration? introEndOf(CatalogStore store, String groupKey) {
  final seconds = int.tryParse(store.setting(_key(groupKey)) ?? '');
  return seconds == null ? null : Duration(seconds: seconds);
}

void rememberIntroEnd(CatalogStore store, String groupKey, Duration at) =>
    store.setSetting(_key(groupKey), '${at.inSeconds}');

enum IntroOffer { none, skip, mark }

/// At [position] of an episode whose credits end at [end] (null: unknown):
/// « Passer le générique » before that end, « Fin du générique » to mark
/// it during the first ten minutes.
IntroOffer introOffer(Duration position, Duration? end) {
  if (end != null &&
      position >= const Duration(seconds: 3) &&
      position < end - const Duration(seconds: 2)) {
    return IntroOffer.skip;
  }
  final from = end == null
      ? const Duration(seconds: 10)
      : end - const Duration(seconds: 2);
  return position >= from && position < const Duration(minutes: 10)
      ? IntroOffer.mark
      : IntroOffer.none;
}
