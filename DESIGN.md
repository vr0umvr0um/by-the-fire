# DESIGN.md · By The Fire

Direction visuelle commune à **By The Fire TV** (Android TV, téléphone, Windows) et **By The Fire Tracker** (Android, Windows). Le code de référence est `packages/ui` (`BtfColors`, `BtfTheme`, logos). En cas d'écart entre ce document et le code, corriger l'un ou l'autre, ne pas laisser les deux diverger.

## Lecture

Deux apps de salon pour regarder et suivre des films et des séries, le soir, souvent dans le noir. L'image (affiches TMDB, images d'épisodes, vidéo) est le contenu ; l'interface reste en retrait et se fait oublier.

Dial : ENERGY 1 / RHYTHM 2 / MOTION 1

- **ENERGY 1** : calme. Rien ne réclame l'attention à part le contenu et l'élément focalisé.
- **RHYTHM 2** : listes et grilles régulières, rompues par un élément principal par écran (carte « Continuer », lecteur, fiche).
- **MOTION 1** : retours d'interaction seulement (focus, appui, ouverture d'une feuille). Aucune animation en boucle.

## Thème

Sombre uniquement. C'est un choix de marque (un ciel de nuit autour d'un feu) et d'usage (écran de TV le soir). Le thème clair est une fonctionnalité refusée pour le Tracker : ne pas le proposer.

## Palette

Cinq couleurs, définies dans `packages/ui/lib/src/colors.dart`. Pas de dégradé, pas de lueur, pas de couleur hors de cette liste (sauf le rouge d'erreur `BtfColors.error` et le blanc du texte).

| Nom | Valeur | Rôle |
|---|---|---|
| `night` | `#011638` | Fond de page. |
| `dusk` | `#2E294E` | Cartes, barre latérale, feuilles, affiche manquante, fond des barres de progression du Tracker (sur TV : blanc à 24 %, lisible aussi sur une carte). |
| `violet` | `#9055A2` | Surfaces pleines : élément sélectionné, bouton plein, étiquette forte. Texte blanc dessus. |
| `rose` | `#D499B9` | Accent sur fond sombre : focus, progression, icônes qui signalent, titres de section. |
| `blush` | `#E8C1C5` | Texte secondaire. |

Texte principal : blanc.

Exceptions, parce qu'elles portent une information ou la lisibilité :

- le voile noir dégradé derrière les commandes du lecteur, et l'ombre des sous-titres et du numéro de chaîne, pour lire du texte sur la vidéo ;
- la couleur du genre au bord d'un programme, dans la grille du guide ;
- l'orange pour un abonnement bientôt terminé.

### Contrastes mesurés (WCAG)

| Texte sur fond | Rapport | Usage permis |
|---|---|---|
| blanc sur `night` | 17,9 | tout |
| `blush` sur `night` | 11,0 | tout |
| `rose` sur `night` | 7,7 | tout |
| blanc sur `dusk` | 13,6 | tout |
| `blush` sur `dusk` | 8,3 | tout |
| `rose` sur `dusk` | 5,9 | tout |
| blanc sur `violet` | 5,2 | tout |
| `night` sur `rose` | 7,7 | tout |
| `violet` sur `night` | 3,4 | **jamais pour du texte courant** ; icônes et grands titres seulement |

### L'accent

Le rose est l'accent unique. Il marque ce qui compte à cet instant : l'élément focalisé, une progression, un état réel (épinglée, nouveau, disponible dans la playlist), un titre de section. Le texte secondaire, même à côté d'un élément rose, reste en `blush`. Si un écran devient rose partout, retirer le rose des éléments secondaires avant d'en ajouter ailleurs.

## Typographie

Police système de Material (Roboto sur Android, Segoe UI sur Windows) : pas de police ajoutée. Les styles viennent de `Theme.of(context).textTheme`.

| Rôle | Style |
|---|---|
| Titre d'écran | `AppBar` |
| Titre de section | `titleMedium` en `rose` |
| Titre d'un bloc des réglages | `titleLarge` |
| Sous-titre de section | 13, `blush` |
| Texte courant | taille par défaut, blanc |
| Ligne secondaire (durée, date, compteur) | 12, `blush` |
| Étiquette, badge | 11 |

Jamais en dessous de 11. Pas de majuscules espacées, pas de police à chasse fixe pour décorer. Le texte doit tenir en grand texte système sur un petit téléphone : couper avec `ellipsis` ou passer à la ligne, jamais déborder (un test le vérifie dans chaque app).

## Formes

| Rayon | Usage |
|---|---|
| 4 | Étiquettes, badges, pastilles de langue et de qualité. |
| 6 | Affiches, images d'épisode. |
| 10 | Tuiles focalisables de la TV (`FocusTile`). |
| 12 | Cartes et feuilles. |

Pas de forme en pilule par défaut. Pas d'ombre portée : les surfaces sont posées à plat, `dusk` sur `night` suffit à séparer. Pas de verre dépoli.

## Motif d'identité

- **La flamme** (`FlamePainter`) au cœur des deux marques ; le Tracker l'entoure d'un anneau de progression rose (`TrackerLogo`).
- **Les affiches et les images d'épisode** portent la couleur de l'écran ; l'interface n'en ajoute pas.
- **Le point médian « · »** sépare les informations d'une ligne : « S01E02 · 45 min · Sorti hier ».

## Par appareil

### Android TV (télécommande)

- Tout se fait au pavé directionnel. L'élément focalisé a une bordure `rose` de 4 px, un voile `rose` et un léger zoom (4 % au plus, 120 ms). Une ligne de réglage ou de menu, sans bordure, prend un fond `rose` à 35 %.
- Il y a toujours un élément focalisé, entièrement visible. Haut et Bas restent dans la zone (`Pane`) ; Gauche et Droite passent à la zone voisine, là où on l'avait laissée. Gauche mène toujours à l'onglet ouvert.
- L'action principale d'un écran ou d'une boîte de dialogue a le focus à l'ouverture (`autofocus`).
- Rien ne dépend du survol ou de l'appui long seul : un appui long ouvre un menu qui reste joignable autrement.
- Les boutons pleins sont `violet` : la bordure `rose` du focus doit rester visible dessus.
- Les logos de chaînes sont posés sur une carte `dusk` de rayon 6, tous de la même taille dans une liste.
- Deux réglages propres à l'appareil : la taille du texte, et des marges élargies pour les télés qui rognent les bords. Les lecteurs vidéo gardent tout l'écran.
- Pas de téléchargement sur la TV (stockage limité).
- Dans Films et Séries, la barre latérale et les catégories se réduisent quand on parcourt les affiches (150 ms) et se rouvrent dès qu'on y revient. Les affiches glissent sans changer de taille ni de place dans la liste. Sous Windows, la souris fait de même.

### Téléphone (tactile)

- Cibles de 48 dp au moins. Barre de navigation en bas.
- Sur une fiche, les actions courantes (statut, vu, note) sont dans une barre en bas ; les actions rares restent dans la page.
- Les cartes d'affiche font 104 dp de large, avec le titre puis une ligne d'information dessous (`PosterCaption`). Seule la Bibliothèque change de taille, par un réglage.
- Les gestes (glisser une série, appui long) ont un équivalent visible : un bouton ou un menu.
- En portrait, les commandes du lecteur passent sur deux lignes plutôt que de se chevaucher.

### Windows (souris et clavier)

- Navigation au clavier complète (Tab, Entrée, Échap), raccourcis listés par F1.
- Barre latérale comme sur la TV.

## Mouvement

- Transitions de retour d'interaction de 200 ms au plus : focus, appui, feuille, navigation.
- Chargement : squelettes (`SkeletonList`) qui reprennent la forme réelle de la liste.
- Aucune animation qui tourne en boucle, aucune pulsation décorative.

## États

- **Vide** : dire pourquoi et donner l'action qui remplit l'écran (« Aucune série suivie pour l'instant. » + « Chercher une série »).
- **Chargement** : squelette, pas de cercle seul au milieu de l'écran.
- **Erreur** : dire ce qui a échoué et quoi faire (« Tire vers le bas pour réessayer. »). Les mots de passe sont masqués dans tout message.
- **Interrompu** : dire pourquoi quand on le sait (« Interrompu : plus de place »), sinon « Interrompu, à reprendre ».

## Textes

- Français, tutoiement.
- Guillemets « » avec espaces, apostrophe typographique ’.
- Pas de tiret cadratin, pas d'emoji, pas de flèche décorative sur les boutons.
- Boutons nommés par leur effet : « Marquer S01E02 vu », « Lire sur la TV », « Télécharger la saison ». Jamais « Commencer » ou « En savoir plus ».
- Seulement des chiffres réels (compteurs, durées, tailles) ; une donnée inconnue est omise, pas inventée.

## À ne pas faire

Dégradés, lueurs, verre dépoli, ombres larges, grilles ou points en fond, icônes « magie » ou étincelles, badges décoratifs (« Nouveau » seulement pour un épisode sorti depuis moins de 7 jours), illustrations génériques, données d'exemple déguisées en vraies.
