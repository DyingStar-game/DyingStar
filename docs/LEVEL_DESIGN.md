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
| **Tab** | La bibliothèque (recherche, catégories, vignettes ; format .tscn / .glb ; « Fichiers » : tous les modèles du jeu, dossier par dossier, sous leur nom de fichier ; « Tout » les montre aussi, après les objets nommés) |
| **Clic** (outil au neutre) | Sélectionner l'objet visé : ses poignées apparaissent |
| **Re-clic** sur la sélection | Fenêtre d'édition : position au cm (coordonnées du bloc, celles de la carte), tailles, cap et inclinaisons, murs, lumière… Entrée applique et garde la fenêtre (pour essayer une autre valeur), « Appliquer » applique et ferme, Échap ferme. Flèches et molette d'un champ : son pas, ×10 avec Ctrl, ×100 avec Maj (1 cm, 10 cm, 1 m). **Pivot** (centre, bas, haut, gauche, droite, avant, arrière) : le point que montrent X / Y / Z, et qui reste fixe quand on tape une taille ou une rotation (centre par défaut ; bas : un volume grandi garde son pied ; gauche : une porte tourne sur son bord). La fenêtre se **déplace** en glissant son titre et revient là où on l'a laissée (double-clic sur le titre : retour près du viseur) |
| **Poignées** (maintenir, viser, relâcher) | Flèche : glisser sur l'axe · cube : pousser / tirer cette face · anneau : tourner (pas de 15°, Maj : au degré). Elles se tiennent sur le pivot choisi dans la fenêtre d'édition |
| **L** | Poignées selon les axes de l'objet (elles tournent avec lui) ou ceux du bloc (toujours droits) ; rappelé dans la barre du bas |
| **Maj + clic** | Ajouter / retirer de la sélection multiple (les poignées agissent sur toute la sélection) |
| **Ctrl + G** / **Ctrl + Maj + G** | **Grouper** la sélection / la dégrouper (aussi dans le panneau, « Sélection »). Un clic sur un volume d'un groupe les prend tous ; un 2ᵉ clic sur l'un d'eux le prend seul (un 3ᵉ ouvre sa fenêtre). Déplacer, tourner, peindre, supprimer, répéter agissent sur tout le groupe. Un prefab posé arrive groupé ; la copie d'un groupe (répéter, dupliquer un plan, export / import) est un nouveau groupe. Partagé entre level designers, annulable par Ctrl + Z |
| **Clic droit** | Revenir au neutre ; encore une fois : vider la sélection |
| **J** | Grille 1 m / 50 / 25 / 10 / 1 cm |
| **K** | Tourner le volume visé (une sélection ou un groupe tournent ensemble, autour de leur milieu) |
| **Ctrl + molette** (en Déplacer) | Éloigner / rapprocher le volume porté |
| **Suppr** | Supprimer la cible (ou la sélection) |
| **Ctrl + Z** | Annuler sa dernière action |
| **AltGr** (réglable : Options ▸ Contrôles ▸ Debug ▸ « Panneaux : prendre la souris ») | Libérer la souris dans le panneau de gauche (un clic dans le jeu ou Échap pour revenir) |
| **Mode vol** (touche du vol libre : la touche `$` d'un AZERTY, `]` en QWERTY ; Options ▸ Contrôles ▸ Debug, « Vol libre ») | Voler, traverser les murs, dans le bloc et jusqu'à 5 km de haut |

### Les fonctions de la zapette (couleur du rayon)

| Fonction | Rayon | Geste |
|---|---|---|
| Neutre | blanc | viser, cliquer pour éditer |
| Poser | vert | clic, étirer la base, clic, étirer la hauteur, clic (un objet ou un gabarit : un clic). La grille suit la face visée : sur un mur, même tourné, la base se dessine sur le mur et le volume en sort |
| Déplacer | bleu | clic pour attraper, clic pour lâcher |
| Peindre | violet | clic : couleur (et étiquette) courante |
| Supprimer | rouge | clic |
| Mesurer | jaune | deux clics : une règle visible par tous |
| Crayon | orange | maintenir le clic : dessiner sur un mur ou au sol, dans la couleur choisie (roue : Crayon ▸ couleur) |

### Formes, objets, bibliothèque

- **Formes** : boîte, cylindre, rampe, escalier, percement (soustraction), et trois formes cotées avant la
  pose : pièce (murs, sol, plafond en option), mur courbe, couloir courbe.
- **Percement** : visez un mur, un clic par coin ; le trou le traverse tout seul. Au sol, il s'étire comme une
  boîte. Il ne troue que les volumes **de son plan** : dessiné sur un volume, il rejoint le plan de ce volume, quel que soit le plan actif. Son fantôme rouge n'est visible que zapette sortie ; le trou, lui, reste. Les gabarits porte / fenêtre en posent un en un clic.
  Le trou est **exactement** celui dessiné : un seuil au niveau du sol voisin, des montants dans l'alignement du
  mur d'à côté. Seules les faces qui débouchent à la surface du volume dépassent de 2 cm, pour ne laisser
  aucune pellicule dans l'ouverture (`LdGeometry.cut_part`).
- **Percement rond** (roue ▸ Forme) : sur un mur, un clic au centre, un clic pour le rayon : un hublot, un
  passage de tuyau, qui traverse le mur. Sur un dessus, il s'enfonce dans le volume (une tasse) : après la
  base, la visée règle la profondeur. Un percement — rond ou non — commencé sur une face d'un volume part
  toujours **vers l'intérieur** ; commencé sur le sol nu, il monte comme une boîte.
- **Circuits** : lampes et interrupteurs d'un même **circuit** (même nom, même plan) vont ensemble. Zapette
  sortie, un trait pointillé de la couleur du circuit relie chaque interrupteur à ses lampes, et le nom du circuit
  s'affiche à côté du picto. Dans la fenêtre d'édition, les circuits du plan sont proposés en pastilles ; sur un
  interrupteur, « Relier des lampes… » puis un clic par lampe les met sur son circuit (clic droit : terminé).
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
  l'éditeur (volumes en CSG, percements en soustraction, lampes, décors en instances ; un marqueur avec son
  piquet, son drapeau et son nom, un interrupteur avec l'interrupteur mural du projet sur son circuit).
- **Capture** : un PNG du plan vu de dessus, à l'échelle, coté.
- **Dupliquer** : une copie à côté. **Déplacer ici** : le plan vient là où on est.
- **Importer** (bas de la liste) : un `.tscn` devient un nouveau plan (plan exporté, ou scène faite à la main
  avec des `CSGBox3D` / `CSGCylinder3D`).

- **Capture** : volumes, murs, percements, objets, noms des décors, objets du jeu posés sur le plan et
  annotations au crayon.
- **Carte (B)** : la molette zoome jusqu'au centimètre ; de près, elle montre le contenu des plans et les
  objets du jeu.

Les touches suivent la **position** sur le clavier (même place en AZERTY et en QWERTY) et se changent dans
Options ▸ Contrôles ▸ Debug ▸ Level design.

**Préfabriqués** : partagés par tous, dans la bibliothèque (Tab ▸ Préfabriqués), rangés en dossiers et
sous-dossiers. Le chemin en haut permet de remonter ; « Nouveau dossier », « Renommer », « Supprimer » (un
dossier vide seulement). On range un préfabriqué en lâchant sa carte sur un dossier ou dans le chemin ; on le
nomme `Dossier/Nom` à l'enregistrement pour le ranger directement. Le dossier est écrit dans le nom
(`Maisons/Portes/Porte simple`), un dossier vide est gardé par un préfabriqué sans volume nommé `Maisons/`.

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
| L'outil et son interface | `ld_tool.gd`, `ld_aim.gd`, `ld_gesture.gd`, `ld_gizmo.gd`, `ld_pivot.gd`, `ld_prefs.gd`, `ld_client.gd`, `ld_hud.gd`, `ld_panel.gd`, `ld_editor.gd`, `ld_library.gd`, `ld_map.gd` |
| Les objets du jeu vus par les outils (visée, carte, capture) | `ld_props.gd` |
| Export / import / capture | `ld_export.gd`, `ld_import.gd` |
| Tests | `test/unit/test_ld_*.gd` |

Points à connaître :

- **Monde physique propre** : à 1,5e11 m le float32 ne distingue plus rien. Le serveur pose le bloc à
  l'origine d'un `SubViewport` à lui (`Server._add_to_world`), sa vraie position est une donnée
  (`_anchor_offset`), et son `PropSync` ne publie **jamais** sa pose (`server_publishes_pose = false`).
  La visée de l'outil est analytique, en coordonnées du bloc (`LdAim`), y compris vers les objets du jeu
  (`LdProps`, par leur boîte) : un rayon physique ne touche rien à cette distance.
- **Rotation** : un volume tourne sur les 3 axes (`rot_deg` dans les requêtes, `rotation` répliquée) ; une
  requête `yaw_deg` seule garde l'inclinaison.
- **Annotations** : un trait de crayon est un `ld_volume` de `kind = "note"` (points relatifs dans `item`),
  donc aucune def Horizon de plus.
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
