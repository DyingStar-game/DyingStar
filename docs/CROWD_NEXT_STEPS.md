# Après la foule : véhicules et autres suites (note de réflexion)

> **Statut : réflexion du 2026-12-26, rien n'est décidé par l'utilisateur, rien n'est codé.** Écrite par lecture seule du dépôt
> (branche `feat/crowd-prototype`, fichiers de la foule en cours de modification) : aucun lancement de Godot, aucune mesure nouvelle.
> **[V]** = vu dans le code ou les données. **[S]** = supposé, à prouver. **[P]** = proposition, chiffre de départ à régler.
> Les numéros de ligne peuvent bouger. À lire avec `docs/CROWD.md`.

## 1. En bref

1. **Copier le principe de la foule, pas son rendu.** Une position calculée depuis l'horloge, oui ; des milliers d'instances, non. Les
   voies carrossables de M0001 portent 4 à 8 camions, pas 4 000. On peut donc les calculer à chaque pas de physique, tous, et les
   dessiner avec le vrai modèle.
2. **Un camion ne peut pas être une pure fonction de l'heure.** Il doit s'arrêter devant un joueur. Il faut un petit état partagé :
   « le camion 3 s'arrête au mètre 212 à telle seconde ». Un message par événement, jamais par image.
3. **Avant tout camion, il faut libérer la chaussée.** Aujourd'hui les piétons marchent au milieu de la rue (§4).
4. **Ordre conseillé** : finir la foule, puis véhicules garés, puis un seul camion en navette, puis quelques camions, puis plusieurs
   villages. Trafic entre villages, faune et train viennent après.

## 2. Contradictions à connaître avant de commencer

| Sujet | Ce qui est écrit ailleurs | Conséquence |
|---|---|---|
| **PNJ au volant** | Mémoire `npc-only-real-gameplay` (2026-11-30) : la conduite par un PNJ fait partie du contenu **fictif à ne pas livrer** | Un camion avec chauffeur la contredit. La demande de véhicules est plus récente, mais il faut l'accord explicite (question 1) |
| **Marchandises** | ADR 0014 d'`universesimulator` : les caisses physiques sont la vérité, **les joueurs** les transportent | Un camion de fond ne doit ni livrer, ni montrer une cargaison qui aurait l'air réelle |
| **Train** | Sorti du périmètre du moteur de population le 2026-12-10 | Ici, seulement cité comme suite possible, dans un autre système |
| **Faune** | `tarsis_3` est un désert sans animaux, **par choix de lore** | Pas de faune sur cette planète ; attendre une planète à biomes |
| **Camion contre citoyen** | Plan de population §10.9 : « un camion est arrêté comme par un obstacle » | **Le code ne le fait sans doute pas** : le corps d'un citoyen est sur la couche joueur avec un masque 0 (`server/crowd_bodies.gd:184`, `:196`), et le camion ne scanne pas cette couche (masque 13, `truck.tscn:55` ; raison dans `globals.gd`, `MASK_DYNAMIC`). [V] pour les masques, [S] pour l'effet : le camion d'un joueur traverserait la foule |

Le dernier point concerne la foule **actuelle**, sans attendre les véhicules : à vérifier en jeu, en conduisant dans l'avenue.

## 3. Ce qui existe déjà [V]

**Véhicules**
- Un seul modèle terrestre : `scenes/_universe/vehicles/ground/trucks/truck.tscn` (3,43 × 1,86 m, 1 425 kg, empattement 2 m,
  14 116 triangles sur 26 morceaux), avec un plateau (`flatbed_small_mini_truck`).
- `vehicle.gd` (`VehicleBody3D`, 5 254 lignes) : moteur, portes, sièges, benne, dégâts, sons, poussière. Vitesse de pointe de
  référence : 28,8 m/s, soit 104 km/h (`test_vehicle_drive_spec.gd:169`).
- **Réseau** : le serveur simule, le client affiche. Position à 30 Hz jusqu'à 100 m, 10 Hz jusqu'à 200 m (`items_def/vehicle_def.json`).
- **Monter à bord** : action `enter_vehicle` (`player_server.gd:759`), siège libre, porte ouverte (`vehicle.gd:4438`). Aucun
  contrôle de propriétaire vu dans `server_enter`.
- **Dégâts** : Charpy mesure les chocs en joules (`docs/CHARPY.md`).
- **PNJ** : un véhicule garé devient un obstacle de navigation ; un véhicule qui roule est ignoré (`vehicle.gd:4232`).

**Précédent très utile** : `levels/menu_stage/stage_driver.gd` promène déjà un vrai camion **figé, hors réseau**, posé à chaque image
sur un trajet calculé. `Vehicle._process` prévoit ce cas : roues qui tournent et poussière (`vehicle.gd:3551`).

**Coûts déjà notés dans le code** : ~10 ms pour créer un véhicule côté serveur (`server.gd:2860`) ; ~1 ms par pas de physique pour
16 camions garés avant leur mise en veille allégée (`vehicle.gd`, `_physics_process_impl`) ; écrans de cabine : jusqu'à un cinquième du temps d'image
(`graphics_options.gd`, `vehicle_screen_rate`).

## 4. Le réseau de voies

### Dans M0001 [V, calculé depuis `ares_village_mining.tscn`]

| Voie | Type | Largeur | Longueur | Remarque |
|---|---|---|---|---|
| `Avenue` | route | 12 m (défaut) | 631 m | bout ouest en impasse, bout est sur `RoadSnapEast` |
| `CrusherAccessRoad` | route | 6 m | 150 m | part de l'avenue et y revient : **boucle naturelle** à l'ouest |
| `CrusherAccess1` à `4` | route | 3 m | 34 m | une seule file (camion : 1,86 m) |
| `RoadNorth` | route | 8 m | 246 m | finit sur un raccord de **chemin**, pas de route |
| `VillageRoad`, `VillageRoad2`, `WindfarmAccessPath` | chemin | 4 à 6 m | 575 m | à laisser aux piétons |

Lieux possibles : `Garage`, `TransportParking` (même scène `garage.tscn`), `cargo_depot`, concasseurs.

### Ce que `CrowdRoutes` donne, et ce qui manque

`LayoutRoads.of()` fournit déjà type, largeur et points, identiques sur toutes les machines. `CrowdRoutes.from_roads` en fait un graphe,
mais **sans type, sans largeur, sans sens de circulation, avec des angles vifs** (jusqu'à 46° entre deux segments). Il faut un graphe à part :

- **Routes seulement**, avec une ligne par sens. Rouler à droite : la règle existe (`RoadTerrain.RIGHT_HAND_TRAFFIC`).
- **Virages arrondis.** Rayon minimal théorique de l'essieu arrière : 2 / tan 30° ≈ 3,5 m. Prévoir 6 m ou plus [P].
- **Pas de trigonométrie** pour les positions, comme dans `crowd_plan.gd` : courbes polynomiales et directions normalisées.
- **Pas de demi-tour sur place** : boucles, ou manœuvre à l'intérieur d'un garage. Le bout ouest de l'avenue est inutilisable, la
  boucle des concasseurs le remplace.
- Contrôle automatique : le gabarit balayé du camion ne touche aucun mur ni convoyeur (`CrowdFloors.is_free` sert de base ; il
  raisonne en rayon et ne regarde que jusqu'à 1,7 m, le camion fait près de 1,9 m).

### Conflit actuel avec les piétons [V]

Les marcheurs sont à ±2,2 m du milieu de la rue (`CrowdPlan.WALK_M`), les groupes du soir à 3 m d'un nœud (`CORNER_M`). Sur l'avenue, un
camion centré à 3 m occupe la bande de 2,1 à 3,9 m : **il roulerait dans la foule**. Il faut donc d'abord, pour les **routes** :
marche sur les bords (4,5 à 5,5 m du milieu sur l'avenue [P]), groupes hors chaussée, traversées à des points fixes.
Client et serveur doivent changer ensemble, puisque chacun recalcule les positions.

### Entre villages

Les routes de la planète sont dans le pack de terrain : `PlanetData.get_whole_roads()` et `get_whole_road(fid)` rendent des lignes
entières, ponts et profils à part. `assets/qgis/export/layout_snaps.json` dit où elles rejoignent un village.
À vol d'oiseau depuis M0001 : M0073 à 13,6 km, M0002 à 17,1 km, F0001 à 17,6 km. Compter plus de 15 minutes à 50 km/h.

## 5. Ce qui se réutilise, ce qui casse

**Tel quel ou presque** : horloge commune `Globals.reference_time()`, graine et hachage entier (`CrowdPlan.mix`, `unit`), lecture du plan
du village, calcul préparé d'avance sur worker, réserve de modèles qui survit au départ du village (`CrowdNear._reserve`), propriétés
du village pour l'état partagé, modèle de prêt `crowd_held` (l'objet de fond s'efface devant le vrai).

| Point | Pour un marcheur | Pour un camion à 30 km/h (8,3 m/s) | Réponse proposée |
|---|---|---|---|
| **Retard** | serveur à 5 Hz, client à 4 Hz : 0,3 m en 0,2 s | 1,7 m en 0,2 s, 2,1 m en 0,25 s | calcul à chaque pas de physique (serveur) et à chaque image (client) |
| **Horloge** | une erreur de 0,1 s ne se voit pas | 0,8 m d'écart entre l'image et le corps | mesurer l'écart ; rattraper en douceur, jamais d'un saut |
| **Corps à 12 m d'un joueur** | large | 1,4 s de route, alors que tout le village n'est revu qu'une fois par seconde | un corps pour **tous** les camions actifs du village, ou à 60 m et plus [P] |
| **Taille** | capsule | boîte de 3,4 m, il faut l'orientation | boîtes du modèle (`Col_*`), corps orienté |
| **Inertie** | départ immédiat | accélération, freinage, ralentissement en virage | profil de vitesse calculé d'avance le long du trajet |
| **Écartement** | un pas de côté | impossible | horaires sans conflit + arrêt ; ce sont les piétons qui s'écartent |
| **Priorités** | aucune | deux camions au même carrefour | réservation calculée d'avance, même ordre partout (numéro du camion en cas d'égalité) |
| **Joueur percuté** | poussé doucement | corps cinématique de masse infinie : choc violent, risque d'être coincé contre un mur | freiner avant ; vitesse basse en ville ; ne jamais pousser un joueur |
| **Camion d'un joueur percuté** | — | obstacle de masse infinie, donc dégâts Charpy excessifs [S] | arrêt avant contact ; passage en vrai véhicule si contact |
| **Passagers** | — | un joueur debout sur un plateau hors réseau n'a pas de parent à suivre (`parent_id` exige un uuid) | plateau occupé ou bâché au début ; sinon passage en vrai véhicule |

**Premières secondes de connexion [V]** : Horizon envoie l'heure en secondes entières et `Globals.sync_clock` s'affine peu à peu, avec un
décalage qui peut atteindre presque 1 s au départ. Un camion ferait alors un bond de 8 m. Ne pas montrer le trafic avant que l'horloge
soit stable, ou étaler la correction.

## 6. Architecture proposée [P]

### Trois états pour un véhicule

| État | Quand | Coût réseau |
|---|---|---|
| **Fond** | roule seul, position = trajet + horloge + arrêts connus | aucun, sauf arrêt et départ |
| **Arrêté** | un obstacle est devant lui | un message à l'arrêt, un au départ |
| **Vrai** (`Vehicle` en réseau) | un joueur le prend, le percute, charge le plateau | celui d'un camion actuel |

Alternatives écartées :
- **Tout en vrais véhicules avec chauffeur PNJ** : le plus simple à comprendre, mais physique complète et position à 30 Hz pour chacun,
  plus une conduite automatique à écrire. Contraire à « Horizon ne voit que des événements ».
- **Purement déterministe** : zéro message, mais le camion passe à travers ou écrase celui qui bloque la route.

### L'arrêt, cœur du système

1. Le serveur connaît tous les joueurs, véhicules et obstacles devant chaque camion, dans un couloir de la largeur du gabarit.
2. À 30 km/h, avec un freinage de 3 m/s², l'arrêt demande 11,5 m. En ajoutant 0,3 s d'annonce et une marge, surveiller 20 m [P].
3. Il publie l'arrêt **un peu dans le futur** : numéro du camion, instant de début, point d'arrêt. Tous les clients appliquent le même
   freinage au même moment. Un message en retard se rattrape en freinant plus fort, sans marche arrière.
4. Obstacle parti : il publie le départ. Le retard est gardé, puis résorbé aux arrêts prévus de la tournée.
5. Le camion suivant s'arrête derrière, par la même règle, calculée des deux côtés.
6. Si un joueur surgit trop près pour freiner : arrêt immédiat du corps côté serveur. Mieux vaut une image qui recule un peu qu'un joueur écrasé.

L'état tient dans une propriété du village, par exemple `traffic_state`, sur le modèle de `crowd_held` : à déclarer dans
`items_def/poi_village_def.json` **et** dans la copie côté Horizon. Un joueur qui arrive reçoit ainsi les arrêts en cours.

**Blocage prolongé** : klaxon (`sfx_horn` existe), puis attente. Pas de contournement au début. Un joueur peut donc figer le trafic : c'est
acceptable tant que rien d'utile n'en dépend.

### Piétons et camions

Calculer les camions **d'abord**, les citoyens ensuite, pour éviter toute dépendance circulaire :
- traversées à des passages fixes, avec un cycle tiré de l'horloge : tantôt les piétons, tantôt les camions ;
- en sécurité, un citoyen s'écarte de la boîte d'un camion. `CrowdAvoid` ne connaît que des points et 0,9 m : à étendre ;
- la même extension devrait servir aux **camions des joueurs**, aujourd'hui vus au mieux comme la position de leur conducteur.

### Prendre un véhicule

1. Le joueur ouvre la porte d'un camion **arrêté**.
2. Le serveur le marque « prêté » et crée au même endroit un vrai `Vehicle`, avec la même apparence.
3. Le client garde l'image de fond jusqu'à ce que le vrai camion soit prêt, puis échange. `server_adopt_velocity` existe si un jour on
   veut prendre un camion en marche.
4. Le retour au fond ne se fait que loin de tout regard, comme pour un citoyen emprunté.

Que devient le chauffeur ? Le camion est-il gratuit ? Peut-on le voler ? Rien n'existe pour cela : **à trancher** (§10). Au départ, portes
verrouillées et refus affiché : simple et honnête.

### Fichiers envisagés

`scenes/_universe/vehicles/traffic/` : `traffic_lanes.gd` (voies, pur), `traffic_plan.gd` (tournées, profils, réservations, pur),
`traffic_holds.gd` (arrêts, pur), `traffic_looks.gd` (apparences, pur), `village_traffic.gd` (client) ; `server/traffic_bodies.gd` (corps).
Le pur se teste sans jeu, comme pour la foule.

## 7. Apparence : pas de clones, pas de différence visible

- **Règle** : un joueur ne doit pas pouvoir dire « celui-là est faux ». Même modèle, mêmes matières, mêmes sons, poussière, phares et roues.
  Et l'inverse : **toute variante donnée au fond doit exister sur les vrais camions**, sinon la couleur trahit le décor.
- **Couleur** : aujourd'hui tous les camions sont jaunes. Tirer la peinture de l'identifiant du véhicule donne la même partout **sans
  réseau**, y compris pour les camions des joueurs. Des peintures existent déjà : `mat_metal_smart_painted_blue`, `_darkgrey`,
  `_orange`, `_yellow`, `mat_metal_painted_red`, `_ochre`.
- **Autres variations** : plaque, usure par le sable et petites bosses (Charpy sait déjà les dessiner), plateau vide ou bâché.
- **Peu de carrosseries reste la vraie limite.** Un seul modèle : au-delà d'environ 6 camions visibles, l'effet clone revient. Un deuxième
  modèle vaut mieux que dix couleurs.
- **Chauffeur** : un vrai `human_puppet` assis, pris dans une réserve. Cabine vide = effet fantôme immédiat.
- **Modèle allégé hors réseau** : sans écrans de cabine ni caméras de rétroviseur, sans zones d'interaction. Tout préparer à l'arrivée au
  village, ne rien changer ensuite (leçon des 40 ms de la foule).
- **MultiMesh** : inutile sous une trentaine de véhicules proches [S]. À garder pour des convois lointains ou un grand parking.

## 8. Budget de performance

Objectifs [P], à comparer à la foule seule, mêmes machine et réglages :

| Mesure | Cible | Comment |
|---|---|---|
| Serveur, fil principal | ≤ 0,2 ms par pas de physique pour 8 camions et 30 joueurs | banc sans rendu, sur le modèle de `tools/crowd/crowd_bench.gd` |
| Serveur, moteur physique | connu, puis borné | même scène avec et sans corps. **Le coût des corps de la foule n'est toujours pas mesuré : commencer par là** |
| Client, 8 camions proches | ≤ 0,5 ms par image, aucune image au-dessus de 18 ms | banc client avec 0, 4, 8 et 16 camions, avec et sans ombres |
| Arrivée au village et retour | aucun à-coup dû au trafic | aller-retour à 1 km, trois fois |
| Écart image / corps | < 0,3 m à 30 km/h, 95 % du temps | journal : position du client et du serveur au même instant |
| Réseau | 0 message par seconde sans obstacle | compter les mises à jour de la propriété |

À mesurer aussi sur une **carte modeste** : rien n'est connu en dessous de la RX 7900 XTX. Prévoir un réglage joueur pour les
détails (chauffeur, ombres, poussière), mais **pas pour le nombre de camions** : un camion caché resterait un obstacle invisible.

## 9. Étapes conseillées

Chaque étape s'arrête là si le résultat ne plaît pas.

| # | Étape | Réussi quand |
|---|---|---|
| 0 | **Finir la foule** : traversée des convoyeurs, coût physique des corps, camion d'un joueur dans la foule | le coût est chiffré ; un camion de joueur ne traverse plus personne |
| 1 | **Véhicules garés** variés près du garage et du parking, hors réseau, avec corps serveur | personne ne les distingue d'un camion de joueur garé ; on ne les traverse pas ; aucun à-coup à l'arrivée |
| 2 | **Trottoirs** : piétons sur les bords des routes, groupes hors chaussée, passages fixes | sur une journée simulée, aucun citoyen sur la chaussée hors passage ; la rue reste vivante à l'œil |
| 3 | **Voies** pures : sens, virages arrondis, contrôle du gabarit | tests : aucun mur touché, même résultat dans deux processus |
| 4 | **Un camion en navette**, sans arrêt sur obstacle, sur un banc puis en local | écart image / corps < 0,3 m, mouvement lisse à 145 images par seconde |
| 5 | **Arrêt devant un joueur**, puis devant un véhicule ou une caisse | 100 essais, à pied et en courant : aucun joueur poussé ni coincé ; deux clients voient le même arrêt |
| 6 | **Plusieurs camions** (4, puis 8), carrefours, piétons aux passages | une journée accélérée sans collision ni blocage définitif ; budget du §8 tenu |
| 7 | **Prendre un camion**, si l'utilisateur le veut | échange invisible ; ni doublon ni disparition, même si le joueur se déconnecte pendant l'échange |
| 8 | **Plusieurs villages** | voir ci-dessous |

L'étape 1 est la moins chère et donne déjà de la vie. Les étapes 2 et 5 sont les plus risquées.

### Autres suites, dans l'ordre conseillé

1. **Plusieurs villages avec foule.** À faire avant le trafic entre eux. Point repéré [V] : `CrowdScene._lock` est un verrou **unique
   pour tout le processus**, tenu pendant le calcul. Plusieurs villages actifs sur un serveur calculent donc l'un après l'autre. Avec 46 ms
   par passage (8 000 citoyens, 30 joueurs), 4 villages remplissent presque les 200 ms disponibles [S]. Un verrou par village
   suffirait peut-être : à étudier après mesure.
2. **Trafic entre villages.** Même formule sur les routes de la planète, par tronçons. Un camion ne prend forme que près d'un joueur ; ailleurs ce
   n'est qu'un horaire. Difficultés : relief, ponts, changement de serveur, camions rapides donc arrêts plus longs. Pour M0001, une
   seule sortie de type route : `RoadSnapEast`. Il faut dessiner le camion assez loin pour qu'il ne disparaisse jamais à la vue.
3. **Train.** Le plus simple à calculer (une voie, un horaire), mais **décidé comme un système séparé**. Peut réutiliser le profil de vitesse
   et les arrêts annoncés. Voyager à bord est un sujet à part entière.
4. **Faune.** Sur une planète à biomes seulement. Le rendu de loin et le calcul sur worker se réutilisent ; le comportement non, car un
   animal qui fuit ou chasse réagit et n'est pas une fonction de l'heure.

## 10. Questions à trancher par l'utilisateur

1. **Des PNJ au volant : d'accord ?** Cela revient sur la règle du 2026-11-30. Sinon : véhicules garés seulement.
   *Conseil : oui, en décor assumé, sans métier ni livraison.*
   **Décidé par l'utilisateur le 2026-12-26 : oui, comme décor.**
2. **Que transportent-ils ?** *Conseil : plateau vide ou bâché, jamais de caisse qui ressemble à une vraie marchandise.*
3. **Peut-on les prendre ou les voler ?** *Conseil : portes verrouillées au début, prise possible plus tard.*
4. **Que se passe-t-il si un joueur bloque la route ?** *Conseil : le camion s'arrête, klaxonne et attend.*
5. **Un camion de fond peut-il blesser un joueur ?** *Conseil : non.* Aucune règle de blessure par véhicule n'a été trouvée.
6. **Quelle ambiance à M0001 ?** *Conseil : 2 à 4 camions en mouvement, 6 à 8 garés, 20 à 30 km/h.*
7. **Les camions des joueurs peuvent-ils changer de couleur ?** Nécessaire pour varier sans trahir le décor. Et quelqu'un peut-il
   modéliser un **deuxième véhicule** ?
8. **Après les camions : plusieurs villages, ou trafic entre deux villages ?** *Conseil : plusieurs villages.*

## 11. Risques

| Risque | Parade |
|---|---|
| Joueur poussé, écrasé ou coincé | vitesse basse, arrêt annoncé, arrêt immédiat en secours ; étape 5 bloquante |
| Obstacle invisible ou camion fantôme (horloges décalées, message perdu) | état complet dans la propriété du village, écart mesuré, corps retiré si l'état est incohérent |
| Trafic figé pour toujours | délai maximal, puis retour à l'horaire **hors de la vue** des joueurs |
| Les trottoirs abîment une foule qui plaît | étape séparée, comparée en images avant et après |
| Client et serveur de versions différentes | numéro de version du plan dans l'état partagé ; trafic masqué **et** sans corps si différent |
| Un détail trahit le faux camion | même modèle, mêmes sons, test à l'aveugle avec l'utilisateur |
| Plan de village modifié plus tard | contrôle automatique des voies dans les tests |
| Trop d'ambition pour du décor | s'arrêter à l'étape 1 ou 6 reste un bon résultat |

## 12. Non vérifié

- Comportement réel, dans Jolt, d'un camion contre un citoyen, et d'un corps cinématique rapide contre un joueur.
- Écart d'horloge réel entre un client et le serveur, et temps nécessaire pour qu'il se stabilise.
- Coût d'un `truck.tscn` hors réseau côté client, et temps de sa préparation.
- Hauteur, portes et place de manœuvre des deux `garage.tscn` pour y cacher un demi-tour.
- Continuité réelle entre `RoadSnapEast` et la route de la planète, et tracé des routes vers les villages voisins.
- Le passage d'un camion de fond d'un serveur de zone à un autre.
