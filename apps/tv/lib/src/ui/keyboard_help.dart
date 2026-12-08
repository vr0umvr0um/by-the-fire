import 'package:btf_ui/btf_ui.dart';
import 'package:material_ui/material_ui.dart';

/// The keys of the app, for the computer (F1) and the remote.
const keyboardHelp = <(String, List<(String, String)>)>[
  (
    'Partout',
    [
      ('Flèches', 'Se déplacer'),
      ('Entrée · OK', 'Ouvrir, valider'),
      ('Échap · Retour', 'Revenir en arrière'),
      ('F1', 'Cette aide'),
    ],
  ),
  (
    'En direct',
    [
      ('Haut · Bas · Page haut/bas', 'Chaîne précédente ou suivante'),
      ('Chiffres', 'Aller au numéro de chaîne'),
      ('0 · R', 'Revenir à la chaîne d’avant'),
      ('Touche rouge · S', 'Ajouter ou retirer des favoris'),
      ('Entrée · OK · I', 'Afficher les informations'),
      ('Menu · T', 'Pistes, mise en veille'),
      ('Guide · L', 'Liste des chaînes'),
      ('Espace', 'Pause'),
    ],
  ),
  (
    'Films et séries',
    [
      ('Gauche · Droite', 'Reculer ou avancer de 10 s'),
      ('Retour/Avance rapide', 'Reculer ou avancer de 30 s'),
      ('Entrée · OK · Espace', 'Lecture ou pause'),
      ('N', 'Épisode suivant'),
      ('Menu · T', 'Pistes, vitesse, mise en veille'),
    ],
  ),
  (
    'Sur l’ordinateur',
    [
      ('F · F11 · double clic', 'Plein écran'),
      ('C', 'Capture de l’image dans Images › By The Fire'),
      ('Bouton « précédent » de la souris', 'Revenir en arrière'),
    ],
  ),
];

Future<void> showKeyboardHelp(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Raccourcis clavier'),
    content: SizedBox(
      width: 520,
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final (section, keys) in keyboardHelp) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 12, 0, 6),
              child: Text(
                section,
                style: const TextStyle(
                  color: BtfColors.rose,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (final (key, what) in keys)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 200,
                      child: Text(
                        key,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Expanded(child: Text(what)),
                  ],
                ),
              ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        autofocus: true,
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Fermer'),
      ),
    ],
  ),
);
