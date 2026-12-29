# La foule de fond (crowd)

Les habitants d'un village qui ne sont pas des PNJ à part entière : des centaines de silhouettes qui dorment, sortent du
dortoir, vont travailler, se promènent le soir. Prototype, mesuré sur **M0001** (village minier, `ares_village_mining.tscn`).

**Principe : rien n'est envoyé citoyen par citoyen.** Un citoyen est une fonction pure de
`(graine du village, numéro, heure, lieux, rues)`. Le serveur (qui place les corps de collision) et chaque client (qui
dessine) calculent donc la même chose. Ce qui circule : trois propriétés du village, quand elles changent.

## La chaîne

```
universesimulator ──GET /api/internal/villages/{id}/population──▶ serveur Godot (MissionHeartbeat, 1 fois/min,
   (population vivante, notables,                                  et 3 s après le réveil d'un village)
    crowd_draw_cap)                                                       │ server_prop_update
                                                                          ▼
                                       Horizon ── canal 6 de poi_village (items_def/poi_village_def.json) ──▶ clients
                                       propriétés : crowd_seed, crowd_size, crowd_cap
```

- Le simulateur dit **combien** (`crowd` = habitants − notables, sur une grille fixe pour que la valeur bouge peu),
  **quelle graine** (`identitySeed`), **quel budget d'affichage** (`drawCap`, réglage `crowd_draw_cap`, 300 par défaut) et
  **à quel pas** (`revision`). Lecture atomique (le tick écrit cohortes + horloge dans une transaction).
- Le serveur ne remplace un instantané que par un `revision` **supérieur ou égal** (un reset de palier ne bouge pas l'horloge).
- Les clients ne questionnent jamais le service eux-mêmes : ils lisent les propriétés du village.
- `DS_CROWD_FORCE=M0001=5000` (env du serveur) force une taille sans simulateur (outil de mesure).

## Les fichiers (`scenes/_universe/characters/crowd/`, `server/`)

| Fichier | Rôle |
|---|---|
| `crowd_plan.gd` | **Le cœur, pur.** Journée d'un citoyen : dort dans sa chambre → sort par sa porte → marche jusqu'au travail → travaille (3/4 à l'intérieur, cachés) → promenade du soir le long des rues → rentre. Le jour est celui de la **planète** (`PoiVillages.crowd_day_length_s` = `rotation_period_hours` × 3600, comme l'horloge des PNJ), calé sur le **soleil du village** (`PoiVillages.crowd_time`, `Planet.solar_shift_s` : midi quand l'étoile est au plus haut ; même calcul dans la passerelle des PNJ, `solar.rs`) ; 1440 s (24 min) seulement sans planète qui tourne. Pour voir un jour entier en test : raccourcir `rotation_period_hours` de la planète. Durées de trajet, de porte et d'attente en **secondes** (allure constante, 1,4 m/s, quelle que soit la longueur du jour). Durée d'un trajet = longueur / 1,4 m/s (`leg_hours`). Aucune trigonométrie (déterminisme entre machines). |
| `crowd_places.gd` | Lieux d'un village lus **dans son layout** (le fichier que serveur et clients ont) : par **scène** (`dormitory` = logement, `cargo_depot`/`garage`/`mine_*`… = travail, `food_dispenser`/`teleporter` = loisir). Les chambres = les deux portes du dortoir ; repli sur les habs (appartements de joueurs) s'il n'y a pas de dortoir. |
| `crowd_routes.gd` | Graphe des rues (`LayoutRoads`), Dijkstra à égalité déterministe, point à la fraction t d'un trajet. Sans route : ligne droite. |
| `crowd_snapshot.gd` | La foule d'un village (graine, taille, plafond, révision), `to_wire`/`from_wire` (3 propriétés), `drawn()`. |
| `crowd_scene.gd` | **Où sont les citoyens dessinés maintenant** : plan + pas de côté pour les joueurs + écartement entre eux. Une seule source pour le client et le serveur. |
| `crowd_avoid.gd` | Un citoyen s'écarte d'un joueur (finit à ≥ 0,9 m de son centre, continu dès 1,6 m). |
| `crowd_separation.gd` | Deux citoyens ne s'interpénètrent jamais : celui qui marche passe à sa droite (donc deux qui se croisent de face passent de côtés opposés), celui qui est immobile est repoussé. Grille de 1 m. |
| `crowd_looks.gd` | **Qui ressemble à qui, pur.** 24 apparences par village (`CharacterAppearance.random`, graine tirée de `crowd_seed`), un citoyen en porte une (hachage entier) avec une taille à ±5 %. Rien n'est envoyé. |
| `crowd_far.gd` | **Client** : les corps légers (`crowd_body.gd`), deux `MultiMesh` par apparence. Voir « Apparences et performance ». |
| `crowd_near.gd` | **Client, de près** : jusqu'à `pool_size` (24) vrais `human_puppet` (Walk/Idle de la bibliothèque) pour les citoyens à moins de `radius_m` (35 m) de la caméra, dans la même apparence que leur copie lointaine, qu'ils masquent une fois leur corps cuit. |
| `village_crowd.gd` | **Client** : chef d'orchestre, enfant du village : demande au plan où est chacun et le passe à `CrowdNear`, `CrowdFar`, `CrowdCapsules`. Journal `[VillageCrowd] …`. |
| `crowd_capsules.gd` | **Client** : capsules (une couleur par activité), mesure et repli tant qu'un corps n'est pas cuit ; glissement dans le shader. |
| `crowd_borrows.gd`, `crowd_pick.gd` | Emprunt d'un citoyen par un parleur (pur) ; citoyen visé par un joueur (pur). |
| `server/village_crowds.gd` | **Serveur** : lit les faits du simulateur, garde l'instantané, `DS_CROWD_FORCE`. |
| `server/crowd_bodies.gd` | **Serveur** : corps cinématiques (serveur de physique, sans nœud) pour les citoyens à < 12 m d'un joueur, 96 au plus par village, couche joueur, déplacés toutes les 0,2 s avec leur vitesse. Ni les endormis ni ceux qui travaillent à l'intérieur n'ont de corps. |
| `poi_villages.gd` | Branche le tout : réplique `crowd_*` côté serveur, crée `VillageCrowd` côté client (`_ready` + nouvel essai si le village n'a pas encore son uuid), minuterie des corps. |
| `mission_heartbeat.gd` | `_sync_crowds` (60 s) et `request_crowd_sync` (3 s après le réveil d'un village). |
| `items_def/poi_village_def.json` | Doit lister `crowd_seed`, `crowd_size`, `crowd_cap`. **Une copie existe côté Horizon** (`ds_genericprops/props/`, image `horizon-data`). |

Tests GUT : `test/unit/test_crowd_*.gd` (**jamais lancés** par l'auteur : pas de Godot dans son environnement).

## Mettre en route (dev local, k3d + Telepresence)

1. **Rescan des classes** après tout `class_name` nouveau : `godot --headless --path . --import` (le serveur lancé par le
   panneau tourne sans éditeur et ignore sinon les classes ajoutées : cascade de « Failed to compile depended scripts »).
2. Simulateur reconstruit (migrations 0019 à 0022) et déployé ; `./universesimulator import seeds/tarsis_3-ares.json` dans le pod ;
   moteur allumé (`population_state.enabled`).
3. `horizon-data` reconstruit **et pod Horizon supprimé** (les définitions de propriétés sont dans l'image).
4. `server.ini` du serveur Godot : section `[auth]` (client `svc-game`) : **sans identité de service, le battement est endormi**
   et le serveur ne lit jamais le simulateur. Ne pas committer ce changement local.
5. Telepresence : jeu `server-idle` (`./scripts_linux/sets-dev.sh add server-idle`), une seule interception.
6. Palier : `POST /api/admin/population/reset { "villageId": "<uuid>", "perVillage": 5000, "confirm": true }` (ou en base),
   plafond d'affichage : réglage `crowd_draw_cap` du village. Voir `universesimulator/docs/reflexions/2026-12-10-plan-implementation-population.md`.

## Pièges rencontrés

- Propriétés reçues **avant** que le village soit dans l'arbre : un appel différé les perdait pour toujours.
- `preload` de `poi_villages.gd` (pas de `class_name`) obligatoire dans `crowd_places.gd`.
- Les types de props ne disent pas tout (`garage`, portail de mine, téléporteur = `simple_building`) : on lit les **scènes**.
- Une méthode C# appelée depuis GDScript doit recevoir **tous** ses arguments (les valeurs par défaut n'existent pas) : `GDS_Enable`.
- Le client lancé par le panneau n'a aucune option : tout réglage doit venir du simulateur/serveur.

## Apparences et performance (revu le 2026-12-26, vu dans le jeu)

- **De près** (`crowd_near.gd`) : les `pool_size` citoyens les plus proches sont de vrais personnages (le `human_puppet` des joueurs) ;
  une prime à celui qui a déjà le sien (`KEEP_BIAS`). Un sur 12, à moins de 5 m, a ses cheveux mèche par mèche ; les autres un volume de
  cheveux (`CrowdBody.wig`) : 40 chevelures coûtaient 20 ms par image.
- **Tous les autres** (`crowd_far.gd`, `crowd_body.gd`) : un corps léger par apparence (24), animé sur la carte graphique, en trois
  finesses : jusqu'à 14 m avec les vraies textures (`crowd_cloth`, `crowd_skin`), jusqu'à 45 m, puis au loin. Un `MultiMesh` n'a qu'un
  niveau de détail pour toutes ses instances : ne jamais y remettre le corps complet.
- **Pas de clones** (`CrowdLooks.colours_of`) : sur les 24 corps, chacun a sa teinture (9), ses cheveux (6), sa peau (4), sa taille et sa
  carrure. La teinture d'un vrai personnage est un paramètre d'instance (`garment_dye`) : changer de matériau donne un à-coup de ~40 ms.
- **Ombres** : le corps lointain, seulement à moins de 14 m, dans une boîte serrée autour de la caméra. Avec la boîte du village,
  chaque lampadaire redessinait toute la foule (660 M de triangles).
- **Les plans** se calculent sur un worker (`village_crowd.gd`, et `CrowdBodies.step_ahead` côté serveur), en plusieurs morceaux dès 2 500 citoyens ; ce qui ne change pas
  dans la journée d'un citoyen est gardé (`CrowdPlan.Profile`, `CrowdSnapshot`).
- **Vie** (`crowd_plan.gd`) : 12 % travaillent la nuit ; le soir, petits groupes le long des rues, face à face, entre deux marches.
- **Écart** (`crowd_separation.gd`) : après le pas de côté, 8 passes écartent ceux qui se touchent. À 8 000 : personne à moins de 45 cm.
- **Sol** : `crowd_ground.gd` lit la hauteur du terrain (rues de M0001 : -0,5 à +0,6 m) et de la chaussée, pareil sur client et serveur ;
  `crowd_floors.gd` ajoute dalles et rampes, lues dans les formes de collision du plan du village.
- **Vêtements** (`garment_tint.gd`) : la `tint` déjà prévue par `CharacterAppearance` est dessinée ; seule la foule s'en sert.
- **Réglages du joueur** (Graphismes > Monde) : `crowd_max` (300 / 900 / 4000 / 16000 selon le niveau) garde les plus proches,
  jamais moins que `CrowdBodies.POOL_MAX` : personne d'invisible à heurter ; `crowd_people` (8 / 16 / 24 / 40).
  Le serveur borne le tout par `crowd_draw_cap`.
- **Personnages détaillés** : tous préparés à l'arrivée (`CrowdNear.prepare`) et jamais rhabillés ensuite. Changer le corps ou la
  tête d'un personnage sur le chemin donne un à-coup de ~40 ms (vu dans le jeu). La réserve survit au village (`_reserve`).
- **De loin** : quatre fois moins de mises à jour au-delà de 400 m du village, plus rien de dessiné au-delà de 2,5 km.
- **Serveur** (`CrowdBodies`) : tout le village une fois par seconde, sinon seulement les citoyens à moins de 18 m d'un joueur ; tout
  sur un worker. 96 corps au plus pour un joueur, 24 de plus par joueur, 320 au total, les plus proches d'abord.
- **Mesuré (2026-12-26)**, RX 7900 XTX + 7800X3D, 2560x1440 ultra, 40 personnages complets, au milieu de la rue la plus dense, soleil ajouté.
  Chaque image forcée : une fenêtre cachée n'est pas dessinée et affiche quand même 145 fps (les chiffres d'avant étaient faux).
  Serveur : banc sans rendu, worker par passage, à finir en 200 ms ; thread principal toujours sous 1 ms.

  | Citoyens | Image (GPU) | Serveur, 1 / 30 joueurs | Trop serrés (< 45 cm), à 45 m |
  |---|---|---|---|
  | sans foule | 5 ms | | |
  | 16 000 | 18 ms | 4 / 56 ms | 1 % |
  | 24 000 | 24 ms (avant) | 6 / 71 ms | |
  | 32 000 | 22 ms | 7 / 103 ms | 15 % |
  | 48 000 | 27 ms | 9 / 171 ms (pointes à 212) | 32 % |

  L'écartement a un jumeau C# (`CrowdSeparationNative.cs`, à compiler ; sinon le GDScript donne les mêmes places, bien plus lentement).
  La limite est désormais la **place dans les rues** de M0001 : au-delà de ~16 000 on recommence à se chevaucher. Quitter le village et y revenir (1,2 km en 3,5 s) : 1 à 4 images de plus de 33 ms, 0 ou 1 sans
  foule. Non mesurés : coût du moteur physique, plusieurs villages, cartes plus modestes.
- **Refaire la mesure** (fenêtre visible, sinon les fps ne veulent rien dire) : `godot res://tools/crowd/crowd_bench.tscn -- --capacity` (ou `--hours=12,19.5 --shots=/dossier`).

## Parler à un citoyen (emprunt) — écrit, non testé dans Godot

Un citoyen n'est pas un objet réseau : pour lui parler, un **PNJ « parleur »** de ce serveur prend sa place le temps de la
conversation. Le cerveau reste dans le client du cluster NPC (la gateway ne fait que relayer).

```
joueur vise un citoyen (VillageCrowd.pick) ─ action "crowd_talk" ─▶ PlayerServer ─▶ CrowdBorrowServer (serveur Godot)
   valide avec CrowdScene (même plan que les clients, ≤ 4,5 m) ─▶ CrowdBorrows (pur : un parleur libre, partage, délais)
   ─▶ parleur téléporté à la place du citoyen (server_teleport_to), propriété `lent` (chaque client l'habille d'après le plan)
   ─▶ village `crowd_held` ("3,17") : le citoyen n'est plus dessiné chez personne
   gateway : Me.lent ─▶ client du cluster (client/citizen.rs : nom, caractère, métier tirés de la graine) ─▶ llm_turn
fin (90 s sans parole du parleur ni des joueurs, `Player.lines_said`, 10 min au plus, joueur parti) : parleur renvoyé + apparence rendue ; le citoyen revient quand plus
personne ne voit sa place du plan (ou après 2 min).
```

- **Parleurs** : les PNJ dont le nom commence par `Parleur` (`CrowdBorrowServer.PARLEUR_PREFIX`). Dans le client du cluster :
  une définition nommée `Parleur` avec `count: N` et `numbered: true` (N = réglage ; un parleur coûte une session NPC et du LLM). Un parleur ne
  sert que les villages de **son** serveur.
- **Changement de serveur** (un village passe à un autre serveur, server meshing) : le parleur et les PNJ installés pour de bon
  passent avec lui ; leur propriété `lent` dit au nouveau serveur qui ils remplacent (`n` : place dans la foule, `x` : d'où vient le parleur)
  et il reprend la conversation (`CrowdBorrowServer.adopt`). Les citoyens cachés dont personne ne prend la place réapparaissent après 5 s.
  Essayé avec deux serveurs simulés (`test_crowd_servers.gd`), pas encore avec le vrai Horizon. Limites : un serveur sans parleur refuse
  de parler (`no_parleur`) ; un parleur dont la maison est restée sur l'autre serveur reste où il est ; Horizon évite de couper un village,
  mais s'il doit le faire, le joueur qui est de l'autre côté n'a pas les corps solides des citoyens.
- **À faire** : touche/visée dans le client (`PoiVillages.crowd_citizen_at` + `client_talk_to` existent, rien ne les appelle),
  affichage du refus (`crowd_talk.why` : `too_far`, `no_parleur`, `player_limit`, `ending`, `unknown`), nom au-dessus de la tête
  (le parleur affiche encore son propre nom), orientation du parleur, fichier `poi_village_def.json` côté Horizon
  (`crowd_held` y est ajouté dans le dépôt `horizonserver`, **à construire/déployer**), vérifier qu'Horizon et la gateway
  acceptent le déplacement d'un PNJ décidé par le serveur.

## Réactions de la foule (2026-12-26)

- **Véhicules** (`crowd_avoid.gd`) : les gens s'écartent d'un véhicule qui approche. La foule affichée a 0,3 à 0,5 s de retard,
  compensé par `CAR_LEAD_S`. Vu côté client ; pas encore essayé sur le vrai serveur.
- **Regard** (`crowd_glance.gd`, `crowd_near.gd`) : ceux qui sont proches tournent la tête vers le joueur.
- **Son** (`crowd_sound.gd`) : quatre murmures autour du joueur, plus les pas des 6 marcheurs les plus proches. Boucle
  `crowd_murmur_001.ogg`, crédit dans le `.txt` voisin (CC0). Niveaux mesurés, qualité **jamais écoutée**.
- **Tempête** (`crowd_alert.gd`, `crowd_shelters.gd`) : à la sirène, la nouvelle se propage à 9 m/s depuis quelques personnes (tout le
  monde sait en 4,2 s au plus). Chacun s'arrête et réagit à sa façon : 15 % partent aussitôt, 20 % restent figés, 15 % sursautent ; les
  autres cherchent la tempête des yeux, ou pressent ceux avec qui ils parlaient. Beaucoup se tournent vers le mur de poussière
  (`alert.storm`, lu dans la météo ; change seulement le regard). Puis ils courent à la porte la plus proche **à pied**, en
  contournant murs et clôtures.
- **Portes** : 5 personnes entrent par seconde (plus à une porte très demandée : sa file dure 75 s environ). Les autres attendent en
  demi-cercle, regardent derrière eux ou pressent ceux de devant. À 6 000, le dernier entre après 83 s. L'ordre de passage est
  calculé une fois par alerte, le même sur le serveur et les clients.
- **Retardataires** : environ 1 % (à moins de 60 m d'une porte) restent sidérés 25 à 60 s, puis courent seuls dans la rue vide.
- **Chutes** : 4,5 % sont désignés pour tomber en courant (moins en pratique : pas dans la file ; 130 sur 6 000 mesurés). Ils se
  relèvent en 2,7 s ; des proches qui passent à ce moment s'agenouillent près d'eux.
- **Gestes** (`crowd_gestures.gd`) : découpés dans les animations du jeu (visage protégé, main à la tête, chute, relevé, dispute, poussée) ;
  `CrowdLooks.clip_of` choisit. Un geste joué une seule fois avance avec `beat` (0..1), pas avec l'horloge.
- **Vent avant le mur** (`village_gust.gd`, `poi_villages._gust`) : poussière au sol et son, de 28 s avant le front jusqu'à lui.
  Seulement pour les yeux et les oreilles : `WeatherRelief` n'est pas modifié, rien n'est poussé.
- **Voix** (`crowd_sound.gd`) : clameur, course, cris isolés, sursaut à la sirène. Sons CC0 (fiche `.txt` à côté de chacun).
- **Lampadaires** (`photocell.gd`) : une tempête qui ne laisse pas la moitié du jour les allume à toute heure, en 10 s au plus.
- **Coût** : aucun écart mesuré avec ou sans gestes, sons et vent, en vie normale (7,5 ms par image, 6 000 habitants, 2026-12-26). Mesurer
  25 s après l'arrivée au village : avant, le jeu charge encore.
- **Lieux** : portes lues dans le village (`*Door*`) ; un lieu sans porte (garage, mine) est rejoint au mur côté rue. M0001 : 48
  portes, trajet médian 25 m. À la fin de l'alerte, ils ressortent petit à petit.
- **Visages, de près** : surprise, puis peur. Gestes écartés parce que bizarres : `Surprise` en boucle au loin, `Idle_Rail_Call`
  (plié sur une rambarde absente).
- **Direction du corps** : celle du trajet prévu (`aim`), pas du déplacement : une bousculade faisait pivoter les gens.
  L'anti-chevauchement suit la même règle : jugés sur leur déplacement, les gens arrêtés s'écartaient « à leur droite » sans fin et
  tournaient en petits cercles.
- **Clôtures** : aucune course n'en traverse (test sur les courses des habitants à trois heures différentes).
- **Sens de marche** : un corps de la foule regarde vers **+Z** (`atan2(dir.x, dir.z)`) ; avant, tous marchaient à reculons.
- **Gel du serveur** : ne jamais attendre un groupe de tâches en tenant `CrowdScene._lock`.

Pour filmer : la planète avance de 140 km toutes les 4 s sur son orbite. Une caméra `top_level` doit être recalée après
`process_frame`, puis `force_update_transform()`, sinon une image montre un autre endroit. Un joueur n'est pas concerné.

## La vie d'ARES (2026-12-27, écrit et testé hors du jeu, pas encore vu en jeu)

- **Règles du village** : propriété `crowd_rules` (`CrowdRules`), écrite par universesimulator : jour des mutations, heure du
  couvre-feu, part de ceux qui restent, inspection annoncée, citoyens gardés. Une place (0 à 99 999) change d'occupant à chaque
  mutation (`holder`) ; ceux qui comptent pour un joueur (`kept`) gardent la leur.
- **Convoi de réfugiés** (`crowd_convoy.gd`) : le simulateur dit un moment et un numéro (`events.convoy`, deux jours avant) ; le
  jeu le fait passer à 10 h du village ce jour-là. 4 % des places de la production changent d'occupant : les anciens vont à pied
  au dépôt, les nouveaux en sortent en file, attendent aux services municipaux, puis rejoignent leur dortoir. Qui compte pour
  un joueur ne part pas.
- **Liens** (`crowd_ties.gd`) : famille, ami, rival, tirés de la graine, réciproques ; seul un citoyen prêté les emporte.
- **Statuts** (`CrowdStatus`) : brigades de dix qui vont et viennent ensemble, rondes de gardes, itinérants, convois de réfugiés,
  visite du capo. On baisse le ton près d'un garde (`around`, 12 m).
- **Gardes d'ARES** (`crowd_guards.gd`, client seul) : tenue sombre qui leur est réservée et casque (`guard_gear.gd`). À l'arrêt,
  un garde se tourne vers qui se tient à moins de 3,5 m et contrôle son badge ; il fait circuler le joueur (4 m) et rappelle le
  couvre-feu. Il ne déplace personne : les positions restent celles du plan, les mêmes partout.
- **Mineurs** (`MineCrowd`, client seul) : jusqu'à dix, parmi ceux du village au travail à cette heure et habillés pour. Certains
  forent la paroi avec le perforateur des joueurs, les autres le portent à la ceinture. Décor : ni collision, ni parole ;
  ils n'extraient rien.
- **Ascenseur de la mine** (`MineLiftRiders`) : trois mineurs au plus l'empruntent, et les joueurs passent avant : ils ne
  l'appellent ni ne le retiennent, montent 5 s après l'arrêt, laissent sa place à un joueur et tout le pont à un véhicule,
  descendent au niveau suivant. Jamais au fond (le pont s'arrête au-dessus de la fosse). Chaque client les dessine de son côté :
  deux joueurs peuvent ne pas voir les mêmes.

**Postes du village.** Le Second et le Greffier (`officers` du simulateur) sont des cadres du village, choisis après les
dirigeants d'entreprise (`CrowdBorrowServer.head_of`). Ils deviennent PNJ au premier mot, et prennent alors le poste dans
`social`. ARES est fermée aux joueurs (`federation.npcOnly`).

**Manque de travail.** Quand le site manque de marchandises (`workIsShort`), les habitants en parlent selon leur statut.

## Interaction avec une personne (à faire évoluer)

Aujourd'hui, parler à un PNJ et parler à un citoyen suivent deux chemins de code. Avant d'ajouter d'autres actions, prévoir
**une seule entrée** : « la personne sous le viseur », avec une seule touche, qu'elle soit joueur, PNJ ou citoyen.

- Le joueur ne doit pas voir de quel genre de personne il s'agit : même portée, même invite, même place à l'écran.
- La personne visée donne ses actions : joueur (saluer, échanger, grouper…), PNJ (parler, mission…), citoyen (parler).
- Le serveur vérifie la portée et le droit à l'action ; un refus s'affiche de la même façon pour tous (trop loin, occupé, s'en
  va, tempête).
- À décider : la liste des actions entre joueurs, et une touche unique ou un petit menu quand il y en a plusieurs.

## Reste à faire

- **Lissage** : fait (shader `progress`), vu dans Godot.
- **Reflets verts** sur des jambes et des chaussures près du concasseur : cause non trouvée.
- **Pieds** un peu enfoncés sur la dalle du concasseur ; marcheurs qui traversent encore des convoyeurs.
- **Visage vivant** des citoyens les plus proches (`HumanAppearance.set_life`).
- **Événements** (rassemblements voulus) : aucun mécanisme ; les amas ne doivent exister que sur événement.
- **Bâtiments** : les lieux de travail portent l'emprise de leur terrain (`bounds`, `LayoutFootprint.ground_of`) ; ceux qui travaillent
  à l'intérieur entrent par le point du mur le plus proche de la rue (`CrowdPlaces.entry_toward`) au lieu de traverser jusqu'à
  l'origine. Reste : bâtiments sans terrain (repli sur l'origine), emprise = boîte alignée aux axes, loisirs/dortoir non concernés.
- **Étages** des habs (non utilisés : passerelles et escaliers), **cimetière** (pas un lieu de la foule), **nourriture** (le jeu n'en a pas).
- **Mesure sur un vrai serveur chargé** (plusieurs villages, vrais joueurs) : à faire.
- Pousser les branches (rien n'est poussé) : `DyingStar` `feat/crowd-prototype`, `horizonserver` `develop` (2 commits),
  `services` `feat/npc-llm-lore`, `kubernetes` `feat/npc-usim-client`.

## Pièges à connaître

- **Terre au pied des murs (`TerrainBlend`)** : l'effet du village prend tout ce qui est sous lui. La foule et les camions garés
  sont dans `TerrainBlend.NO_FRINGE_GROUP`, sinon : jambes couvertes de neige, bras noirs, taches bleues dans les cheveux.
- M0001 est réglé à **6 000** habitants affichés (2026-12-26), pour laisser de la place aux véhicules.
