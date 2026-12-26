# btf_tv

By The Fire TV : lecteur IPTV (M3U, Xtream Codes) pour Windows, Android et Android TV.

- `lib/src/data/` : sources, imports, guide, téléchargements et état de l'app (Riverpod).
- `lib/src/player/` : lecture avec mpv sur Windows, ExoPlayer sur Android.
- `lib/src/platform/` : appels au code natif (`windows/runner`, `android/app/src/main/kotlin`).
- `lib/src/ui/` : écrans.

Tests : `flutter test`. Installation et releases : voir le [README à la racine](../../README.md).
