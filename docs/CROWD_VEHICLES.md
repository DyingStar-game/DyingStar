# Les véhicules de fond

Suite de [CROWD_NEXT_STEPS.md](CROWD_NEXT_STEPS.md) (étapes du §9). État au 2026-12-26, mesuré sur M0001
(`ares_village_mining.tscn`).

| Étape | État |
|---|---|
| 1. Camions garés | Fait, **mis de côté et éteint** par l'utilisateur le 2026-12-26 (voir « Mis de côté »). Vu dans M0001 avec un vrai client (7 camions, bien posés) ; corps côté serveur pas encore essayés en jeu |
| 2. Trottoirs | Pas commencé (change la foule) |
| 3. Voies pures | Fait et testé. Rien ne s'en sert dans le jeu |
| 4. Un camion en navette | Fait **sur le banc seulement** |
| 5. S'arrêter devant un joueur | Pas commencé. Aucun camion ne doit rouler dans le jeu avant |

**Principe, le même que pour la foule :** rien n'est envoyé. Serveur et clients calculent les mêmes places et les mêmes poses
depuis la graine du village, son layout et l'horloge partagée. Aucune trigonométrie dans les places ni dans les voies.

## Activer

- **Camions garés, dans le jeu** : éteints (`TrafficSwitch.PARKED`). `DS_PARKED_TRUCKS=1` dans l'environnement du serveur **et** de chaque client les allume. Un seul côté activé = obstacles invisibles, ou camions qu'on
  traverse. Serveur et client lisent l'interrupteur au démarrage : il faut les relancer.
- **Banc** : `godot res://tools/traffic/traffic_bench.tscn` (flèches : tourner, C : changer de vue, Échap : quitter).
  Après `--` : `--shots=/dossier`, `--measure`, `--measure=moving`, `--hash` (sans fenêtre : deux processus doivent donner la
  même ligne), `--no-village`.
- **Après un changement du modèle du camion** : `godot --headless --path . res://tools/traffic/bake_background_truck.tscn`.
  `test_traffic_parking` échoue si la cuisson est périmée.

## Fichiers (`scenes/_universe/vehicles/traffic/`)

| Fichier | Rôle |
|---|---|
| `traffic_switch.gd` | L'interrupteur |
| `background_truck.gd/.tscn/.tres`, `background_truck_mesh.res` | Le camion des joueurs fondu en un maillage, avec ses matériaux partagés, sa boîte, ses 5 volumes de collision et ses essieux |
| `traffic_layout.gd`, `traffic_walls.gd` | Routes, garages et murs lus une fois dans le layout ; grille de 0,25 m |
| `traffic_parking.gd`, `traffic_looks.gd` | Quelles places sont prises ; quelle peinture et quel numéro |
| `traffic_ground.gd`, `parked_poses.gd` | Hauteur du sol ; calcul des poses sur un worker |
| `village_parking.gd` (client), `server/parked_bodies.gd` (serveur) | Dessin, un camion par image ; corps de collision |
| `traffic_track.gd`, `traffic_lanes.gd` | Tracé aux virages en arcs ; voies à droite, boucles, contrôle du gabarit |
| `traffic_run.gd` | Où est un camion à l'heure t : vitesse, freinage en virage, arrêt de 20 s |

Banc : `tools/traffic/`. Branchements dans l'existant : `layout_data.gd` (lecture du layout) et `poi_villages.gd`
(`_park_trucks`, `ParkingTimer`), tous deux sans effet quand l'interrupteur est éteint.

Les murs viennent des formes de collision **et** du CSG avec `use_collision` : la plupart des bâtiments du village n'ont que
lui. Ce qui est creusé dans un CSG compte comme plein. `CrowdFloors.add_box`, côté foule, ne garde que le dessus des boîtes et
ne peut donc pas servir ici.

## Décisions

- **Tranché par l'utilisateur, 2026-12-26 : pas de navette ni de transport en commun, seulement du décor.** Des camions de fret
  entre villages, qui montrent parfois ce que simule l'univers, sont à l'étude (branche `feat/crowd-travel`).
- **Tranché par l'utilisateur, 2026-12-26 : les PNJ au volant sont acceptés, comme simple décor** (ni métier, ni livraison).
  Le camion du banc a donc un chauffeur visible, pris dans les apparences de la foule.
- **Provisoire**, conseils du §10 en attendant une réponse :

| Sujet | Hypothèse | Où la changer |
|---|---|---|
| Nombre de garés | 6 à 8 | `TrafficParking.FEWEST`, `MOST` |
| Chargement | Plateau vide | (rien n'est posé) |
| Prendre le camion | Impossible, sans message | - |
| Couleurs | Tous jaunes, comme ceux des joueurs | `TrafficLooks.PAINTS` |
| Vitesse | 30 km/h, moins en virage | `TrafficRun` |
| Voie | À droite, 2,8 m, virages de 7 m (4,6 m au moins) | `TrafficLanes` |

## Mis de côté : les camions garés (utilisateur, 2026-12-26)

Un joueur voudra ouvrir, conduire ou démonter un camion garé ; un décor muet casse l'immersion et entre en conflit avec le jeu.
Le code reste, éteint. Idées pour y revenir, **proposées, pas validées** :

- Le décor devient un vrai camion quand un joueur s'y intéresse (même place, même plaque), comme un citoyen prêté à un PNJ.
  Demande un état partagé du village, donc une mise à jour d'Horizon.
- D'abord une règle de propriété (Ares Corp ?), puis location au garage, prêt pour une mission, dépannage, vol en dernier.
- Pièges : camions gratuits à démonter et revendre, village vidé, camions abandonnés.

## Mesures

RX 7900 XTX, 7800X3D, 1920 × 1080, banc sans planète, machine partagée avec d'autres programmes.

| Quoi | Résultat |
|---|---|
| 7 camions garés à l'image | +0,03 à +0,06 ms de GPU, environ +110 appels de dessin |
| Arrivée des camions | pire image 5,4 et 9,5 ms (deux essais) ; leur code : 0,3 ms au plus |
| Lecture du layout (thread principal, une fois) | 3 à 5 ms |
| Murs (worker, une fois) | 330 ms |
| Places (worker, une fois) | 7 ms |
| Places libres à M0001 | 11, sur 18 qui évitent murs et routes |
| Une journée de 8 000 citoyens | 124 339 positions relevées, 0 dans un camion garé |
| Boucle des concasseurs | 221 m dans un sens, 248 m dans l'autre, virage le plus serré 6,9 m, aucun mur à moins de 0,3 m |
| Un tour de navette | 69 s, arrêt compris |
| Le camion mobile et son chauffeur, à 6 m | +0,16 ms de GPU, +0,07 ms de CPU de rendu ; pire image 8,7 ms (9,8 ms sans lui) |
| Écart entre le camion dessiné et son corps | 4 cm 95 % du temps, 7 cm au pire, 17 cm machine chargée (dans un même processus) |
| Deux processus, `--hash` | même résultat (même machine) |

Le banc plafonne à 144 images/s : la durée d'image n'y dit rien, seuls le GPU et le CPU de rendu comptent. Deux passages du
camion mobile faits pendant que la machine était occupée ont montré des images de 30 à 120 ms, camion caché compris ; les
chiffres du tableau viennent du passage au calme.

## Limites

- **Pas vérifié** : les corps côté serveur dans une vraie partie, la nuit, deux machines différentes.
- Un camion garé ne s'ouvre pas et ne dit pas pourquoi. Il ne bouge pas quand on le percute : c'est un mur.
- Un camion de joueur déjà garé sur une place se retrouverait dans un camion de fond : rien ne réserve la place.
- Le premier calcul des lieux de la foule (environ 640 ms) est fait sur le thread principal. Il est déjà payé quand la foule est
  là ; sans elle, les camions garés le déclencheraient.
- `background_truck.tscn` apparaît dans la bibliothèque du level design (catalogue généré) ; à exclure si ce n'est pas voulu.
- La navette ignore tout obstacle. L'avenue prise de bout en bout touche le portail de la mine à l'ouest : il faudra faire
  demi-tour avant.
- À vérifier, non corrigé : le corps d'un citoyen et le camion d'un joueur ne se voient probablement pas (masques de collision).

## Suite

1. Camions garés : attendre une décision sur leur usage par les joueurs.
2. Réserver la place quand un vrai véhicule y est (état partagé, comme `crowd_held`).
3. Trottoirs (étape 2) : les piétons marchent aujourd'hui sur l'axe des routes.
4. S'arrêter devant un joueur (étape 5), condition pour qu'un camion roule dans le village.
