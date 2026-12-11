# By The Fire

Deux applications Flutter qui partagent le même code de base :

| App | Plateformes | Dossier |
|---|---|---|
| **By The Fire TV** : lecteur IPTV (M3U, Xtream Codes) | Windows, Android, Android TV | `apps/tv` |
| **By The Fire Tracker** : suivi de séries et de films | Android | `apps/tracker` |

Lecteur uniquement : aucun contenu n'est fourni. Le plan complet est dans [PLAN.md](PLAN.md).

## Télécharger

Le code est privé. Les fichiers à installer sont publics, dans les [releases du dépôt `by-the-fire-releases`](https://github.com/vr0umvr0um/by-the-fire-releases/releases) :

- `ByTheFireTV-<version>-windows-setup.exe` : installateur Windows.
- `ByTheFireTV-<version>-windows-portable.zip` : version Windows sans installation.
- `ByTheFireTV-<version>-android-arm64-v8a.apk` : téléphones et TV récents.
- `ByTheFireTV-<version>-android-armeabi-v7a.apk` : box TV et appareils plus anciens.
- `ByTheFireTracker-<version>-android-*.apk` : app de suivi.
- `SHA256SUMS.txt` : empreintes des fichiers. Pour vérifier un téléchargement sous Windows, comparer avec `Get-FileHash <fichier>`.

**Mises à jour** : à partir de la 0.3.0, By The Fire TV cherche une nouvelle version au démarrage (et dans Réglages), dans `by-the-fire-releases` depuis la 0.9.0. Les workflows de release y publient chaque version avec le secret `RELEASES_TOKEN` : un jeton GitHub limité au contenu de ce dépôt. Elle la télécharge, vérifie son empreinte SHA-256, puis l'installe par-dessus : sources et réglages sont conservés. Sur Windows l'app redémarre seule ; sur Android, le système demande de confirmer l'installation (la première fois, il faut autoriser l'app à installer des applications).

**TMDB** : avec une clé API TMDB (gratuite, sur themoviedb.org → Paramètres → API), l'app reconnaît films et séries en arrière-plan : titre original sous l'affiche, affiches manquantes, versions traduites regroupées. La clé se saisit dans Réglages → TMDB ; elle est gardée dans le stockage sécurisé de l'appareil. Une clé peut aussi être intégrée aux releases via le secret GitHub `TMDB_API_KEY` (elle est alors lisible par quiconque décompile l'app).

## Structure

```
apps/tv/          By The Fire TV
apps/tracker/     By The Fire Tracker
packages/ui/      thème et composants partagés
packages/catalog/ catalogue IPTV : import Xtream et M3U, langues, base SQLite, recherche
installer/        script de l'installateur Windows (Inno Setup)
.github/workflows/
  ci.yml               contrôle et constructions à chaque push et pull request
  check.yml            format, analyse et tests, partagés par la CI et la release
  release.yml          release d'une app (tag tv-vX.Y.Z ou tracker-vX.Y.Z), depuis main
  build-android.yml    construction Android signée, utilisée par la release
```

Le dépôt est un *pub workspace* : un seul `flutter pub get` à la racine suffit.

## Construction

Toutes les constructions passent par GitHub Actions ; rien n'est compilé à la main pour une release.

- **Chaque push sur `main` et chaque pull request** : format, analyse, tests, puis compilation Android et Windows de contrôle.
- **Release** : pousser un tag.

  ```powershell
  git tag tv-v0.1.0
  git push origin tv-v0.1.0
  ```

  Le numéro de version vient du tag. Une version avec un suffixe (`tv-v0.2.0-beta.1`) est publiée en préversion.

Vérifications locales (Flutter 3.50.1) :

```powershell
flutter pub get
flutter analyze apps/tv apps/tracker packages/ui
```

## Banc d'essai du catalogue

Mesure l'import d'une vraie playlist : temps avant l'affichage des catégories, import complet, rafraîchissement, recherche, et rapport des titres dont la langue n'est pas reconnue.

1. Créer `.bench/config.json` (le dossier `.bench/` est ignoré par git ; il ne quitte jamais le PC) :

   ```json
   {
     "xtream": { "server": "http://hote:port", "username": "…", "password": "…" },
     "queries": ["inception", "lupin"]
   }
   ```

   Variantes : `"xtream_link": "http://hote:port/get.php?username=…&password=…&type=m3u_plus"` ou `"m3u": "C:/chemin/liste.m3u"`. Des règles de langue en plus : `"custom_tags": {"TRK": "tr"}`.

2. Lancer depuis la racine du dépôt :

   ```powershell
   dart run packages/catalog/bin/bench.dart
   ```

3. Lire `.bench/report.md`.

## Signature Android

Les APK de release sont signés avec une clé qui n'est **jamais** dans le dépôt. La release échoue tant que les trois secrets ci-dessous sont absents.

1. Créer la clé (une seule fois, à conserver précieusement : sans elle, les mises à jour ne s'installent plus par-dessus l'ancienne version) :

   ```powershell
   keytool -genkeypair -v -keystore "$HOME\bythefire-release.jks" -storetype PKCS12 -keyalg RSA -keysize 4096 -validity 10000 -alias bythefire
   ```

2. Enregistrer les secrets GitHub :

   ```powershell
   gh secret set ANDROID_KEYSTORE_BASE64 --repo vr0umvr0um/by-the-fire --body ([Convert]::ToBase64String([IO.File]::ReadAllBytes("$HOME\bythefire-release.jks")))
   ```

   ```powershell
   gh secret set ANDROID_KEY_ALIAS --repo vr0umvr0um/by-the-fire --body bythefire
   ```

   ```powershell
   gh secret set ANDROID_KEYSTORE_PASSWORD --repo vr0umvr0um/by-the-fire
   ```

   La dernière commande demande le mot de passe de façon interactive.

3. Sauvegarder `bythefire-release.jks` et son mot de passe hors de l'ordinateur (clé USB, gestionnaire de mots de passe). Les secrets GitHub ne se relisent pas : ils ne servent pas de sauvegarde.

## Sécurité du dépôt

- Seule l'administratrice du dépôt peut créer, déplacer ou supprimer les tags `tv-v*` et `tracker-v*` (règle « Tags de release »).
- `main` ne peut être ni supprimée ni réécrite (règle « Branche main »).
- Les actions GitHub sont figées sur un commit ; Dependabot propose chaque semaine les mises à jour (`.github/dependabot.yml`) et les correctifs de sécurité dès leur parution.
- Les workflows des pull requests n'ont accès à aucun secret ; seuls les workflows de release, lancés par un tag, utilisent la clé de signature.
