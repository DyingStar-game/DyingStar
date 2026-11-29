# Bac à sable level design

Un bloc plat de **5 km × 5 km** perdu dans le vide (1 UA sous le plan des orbites, loin de tout astre), sol
quadrillé au mètre, gravité normale, où les level designers se retrouvent **ensemble sur la préprod** pour
étudier, tester et construire en whitebox : volumes, percements, pièces, lumières, objets du jeu, décors.
Tout est répliqué par Horizon et survit aux redémarrages.

- **Tout joueur** peut le visiter (F5). Seuls les comptes au rôle Keycloak **`leveldesigner`** (ou admin)
  y construisent, et seulement à l'intérieur du bloc.
- Outil `level_design` de `Globals.ENABLED_DEV_TOOLS` : actif en dev et en préprod, **coupé par les builds
  de production** (`build-server-prod.yaml`, client taggé).

## Raccourcis

| Touche | Effet |
|---|---|
| **F5** | Aller au bac à sable ; F5 à nouveau : revenir là d'où on venait |
| **B** | Carte du bloc : plans, collègues ; un clic pour s'y rendre (visiteurs compris) |
| **2** (zapette) | Sortir / ranger l'outil |
| **G** (maintenu) | La roue : fonction, forme, grille, couleur, objets (Lumière / Gameplay / Gabarits), bibliothèque, nouveau plan, carte |
| **Tab** | La bibliothèque (recherche, catégories, vignettes) |
| **Clic** (outil au neutre) | Fenêtre d'édition de l'objet visé : tailles, rotation, murs, lumière… Entrée applique, Échap ferme |
| **Maj + clic** | Ajouter / retirer de la sélection multiple |
| **Clic droit** | Revenir au neutre ; encore une fois : vider la sélection |
| **J** | Grille 1 / 0,5 / 0,25 m |
| **K** | Tourner le volume visé |
| **Ctrl + molette** | Pousser / tirer la face visée |
| **Suppr** | Supprimer la cible (ou la sélection) |
| **Ctrl + Z** | Annuler sa dernière action |
| **AltGr** | Libérer la souris dans le panneau de gauche (un clic dans le jeu ou Échap pour revenir) |
| **Mode vol** (touche du vol libre) | Voler, traverser les murs, borné au bloc |

### Les fonctions de la zapette (couleur du rayon)

| Fonction | Rayon | Geste |
|---|---|---|
| Neutre | blanc | viser, cliquer pour éditer |
| Poser | vert | clic, étirer la base, clic, étirer la hauteur, clic (un objet ou un gabarit : un clic) |
| Déplacer | bleu | clic pour attraper, clic pour lâcher |
| Peindre | violet | clic : couleur (et étiquette) courante |
| Supprimer | rouge | clic |
| Mesurer | jaune | deux clics : une règle visible par tous |

### Formes, objets, bibliothèque

- **Formes** : boîte, cylindre, rampe, escalier, percement (soustraction), et trois formes cotées avant la
  pose : pièce (murs, sol, plafond en option), mur courbe, couloir courbe.
- **Objets** : lampe, spot, interrupteur (lampes et interrupteurs d'un même **circuit** vont ensemble),
  marqueurs (apparition, objectif, couverture, danger, silhouette), zone de gravité, règle. Un picto les
  signale au-dessus d'eux.
- **Gabarits** : porte, double porte, fenêtre, sas, couloirs 2 et 3 m, pièce, hangar.
- **Bibliothèque** : les objets vivants du jeu (apparaissent devant soi) et les décors inertes (meubles,
  bâtiments, maquettes de véhicules, **personnages pour l'échelle**). Un clic le prend en main ; on peut
  aussi **glisser** la vignette dans le monde.

### Plans (panneau de gauche)

Un plan est un calque nommé : auteur, couleur, visible / masqué, verrou (seul l'auteur ou un admin y touche).
Sous chaque plan :

- **Exporter** : `Documents/DyingStar/level_design/<plan>_<date>.tscn`, une scène Godot à ouvrir dans
  l'éditeur (volumes en CSG, percements en soustraction, lampes, marqueurs, décors en instances).
- **Capture** : un PNG du plan vu de dessus, à l'échelle, coté.
- **Dupliquer** : une copie à côté. **Déplacer ici** : le plan vient là où on est.
- **Importer** (bas de la liste) : un `.tscn` devient un nouveau plan (plan exporté, ou scène faite à la main
  avec des `CSGBox3D` / `CSGCylinder3D`).

Le bas du panneau : préfabriqués (une sélection enregistrée), répétition (N copies à pas régulier), heure du
bac à sable (la même pour tous).

## Pour les devs

| Quoi | Où |
|---|---|
| Le lieu, son monde physique, l'heure, le sauvetage | `scenes/level_design/ld_sandbox.gd` |
| Les règles et plafonds (rôle, portée, nombres) | `ld_rules.gd` |
| Les actions serveur (poser, éditer, annuler, importer…) | `ld_actions.gd`, `ld_undo.gd` |
| Volumes, plans, préfabriqués (objets réseau) | `ld_volume.gd`, `ld_plan.gd`, `ld_prefab.gd` ; defs `items_def/ld_*_def.json` (Horizon) |
| Formes et géométrie | `ld_shapes.gd`, `ld_geometry.gd`, `ld_cutters.gd`, `materials/ld_grid.gdshader` |
| Objets, gabarits, décors | `ld_items.gd`, `ld_templates.gd`, `ld_decor.gd` |
| L'outil et son interface | `ld_tool.gd`, `ld_aim.gd`, `ld_gesture.gd`, `ld_client.gd`, `ld_hud.gd`, `ld_panel.gd`, `ld_editor.gd`, `ld_library.gd`, `ld_map.gd` |
| Export / import / capture | `ld_export.gd`, `ld_import.gd` |
| Tests | `test/unit/test_ld_*.gd` |

Points à connaître :

- **Monde physique propre** : à 1,5e11 m le float32 ne distingue plus rien. Le serveur pose le bloc à
  l'origine d'un `SubViewport` à lui (`Server._add_to_world`), sa vraie position est une donnée
  (`_anchor_offset`), et son `PropSync` ne publie **jamais** sa pose (`server_publishes_pose = false`).
  La visée de l'outil est analytique, en coordonnées du bloc (`LdAim`).
- **Création sans fichier de départ** : `LdSandbox.ensure()` au `initial_object_end`, uuid stable : un
  second appel ne crée rien.
- **Garde** : toutes les actions `ld_*` sont dans `PlayerServer.DEV_TOOL_OF_ACTION` ; construire exige le rôle
  vérifié par Horizon **et** d'être dans le bloc (`LdRules.is_allowed`). Le client n'affiche que ce que
  son jeton permet.
- **Décors** : jamais instanciés depuis une `.tscn` du jeu. Leurs maillages et matériaux sont recopiés depuis
  le `SceneState` (`LdDecor.inert_copy`), donc aucun script ne tourne. L'import lit le `.tscn` **comme du
  texte** pour la même raison.
- **Nouveau type d'objet réseau** : sa def dans `horizonserver/ds_genericprops/props/`, recopiée dans
  `items_def/`, puis rebâtir `horizon-data`.
- **Rôle** : `leveldesigner` est un rôle de realm Keycloak, donné à la main. Le jeton dure 24 h : il faut se
  reconnecter après l'attribution.
