# btf_catalog

Catalogue IPTV de By The Fire, en Dart pur (sans Flutter) :

- **Import Xtream** en flux : les listes de plusieurs centaines de milliers d'entrées sont lues entrée par entrée, sans jamais être décodées d'un bloc.
- **Import M3U** ligne par ligne, depuis une URL ou un fichier.
- **Import différentiel** : seules les entrées nouvelles, modifiées ou supprimées sont écrites ; un rafraîchissement sans changement n'analyse aucun titre. Chaque type est écrit dans une transaction : un échec réseau garde les données précédentes.
- **Analyse des titres** : titre propre, année, langues audio et sous-titres (balises, catégorie, écriture), qualité, plateforme, saison et épisode.
- **Base SQLite** locale (WAL) et **recherche** trigram (accents ignorés, toutes écritures), avec les versions d'une même œuvre regroupées.

Le mot de passe Xtream n'est jamais écrit dans la base.

Tests : `dart test`. Banc d'essai sur une vraie playlist : voir le README à la racine.
