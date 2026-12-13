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
| `crowd_plan.gd` | **Le cœur, pur.** Journée d'un citoyen : dort dans sa chambre → sort par sa porte → marche jusqu'au travail → travaille (3/4 à l'intérieur, cachés) → promenade du soir le long des rues → rentre. Le jour est celui de la **planète** (`PoiVillages.crowd_day_length_s` = `rotation_period_hours` × 3600, comme l'horloge des PNJ `planetary_hour = (unix/3600) mod rotation_h`) ; 1440 s (24 min) seulement sans planète qui tourne. Pour voir un jour entier en test : raccourcir `rotation_period_hours` de la planète. Durées de trajet, de porte et d'attente en **secondes** (allure constante, 1,4 m/s, quelle que soit la longueur du jour). Durée d'un trajet = longueur / 1,4 m/s (`leg_hours`). Aucune trigonométrie (déterminisme entre machines). |
| `crowd_places.gd` | Lieux d'un village lus **dans son layout** (le fichier que serveur et clients ont) : par **scène** (`dormitory` = logement, `cargo_depot`/`garage`/`mine_*`… = travail, `food_dispenser`/`teleporter` = loisir). Les chambres = les deux portes du dortoir ; repli sur les habs (appartements de joueurs) s'il n'y a pas de dortoir. |
| `crowd_routes.gd` | Graphe des rues (`LayoutRoads`), Dijkstra à égalité déterministe, point à la fraction t d'un trajet. Sans route : ligne droite. |
| `crowd_snapshot.gd` | La foule d'un village (graine, taille, plafond, révision), `to_wire`/`from_wire` (3 propriétés), `drawn()`. |
| `crowd_scene.gd` | **Où sont les citoyens dessinés maintenant** : plan + pas de côté pour les joueurs + écartement entre eux. Une seule source pour le client et le serveur. |
| `crowd_avoid.gd` | Un citoyen s'écarte d'un joueur (finit à ≥ 0,9 m de son centre, continu dès 1,6 m). |
| `crowd_separation.gd` | Deux citoyens ne s'interpénètrent jamais : celui qui marche passe à sa droite (donc deux qui se croisent de face passent de côtés opposés), celui qui est immobile est repoussé. Grille de 1 m. |
| `crowd_looks.gd` | **Qui ressemble à qui, pur.** 24 apparences par village (`CharacterAppearance.random`, graine tirée de `crowd_seed`), un citoyen en porte une (hachage entier) avec une taille à ±5 %. Rien n'est envoyé. |
| `crowd_far.gd` | **Client, de loin** : un corps cuit par apparence (`HumanMeshCache`, 24 au plus), dessiné par un `MultiMesh` par partie (corps+vêtements, tête, cheveux) pour tous ceux qui la portent. Pose du modèle (pas de cycle de marche). Glissement CPU entre deux calculs (`far_hz`). |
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

## Apparences (deux niveaux)

Les capsules restent en repli : un citoyen n'en est plus une dès que le corps de son apparence est cuit. **Non testé dans
Godot** (écrit sans le moteur) : à vérifier d'abord le sens des corps (`-Z` = devant, comme les mannequins), la place des
cheveux de loin (`baked.rests[Head] * hair_transform`), les couleurs de peau (paramètres d'instance du `MultiMesh`) et
le journal `[VillageCrowd] … far … (n/24 looks baked), … puppets`. Réglages : `far_hz`, `CrowdNear.pool_size/radius_m`,
`CrowdLooks.VARIANTS`. Le cache de corps (`HumanMeshCache.CAPACITY` = 48) est partagé avec les joueurs : 24 apparences
en laissent 24. Augmenter la population (`crowd_draw_cap`) seulement une fois ces chiffres bons.

## Parler à un citoyen (emprunt) — écrit, non testé dans Godot

Un citoyen n'est pas un objet réseau : pour lui parler, un **PNJ « parleur »** de ce serveur prend sa place le temps de la
conversation. Le cerveau reste dans le client du cluster NPC (la gateway ne fait que relayer).

```
joueur vise un citoyen (VillageCrowd.pick) ─ action "crowd_talk" ─▶ PlayerServer ─▶ CrowdBorrowServer (serveur Godot)
   valide avec CrowdScene (même plan que les clients, ≤ 4,5 m) ─▶ CrowdBorrows (pur : un parleur libre, partage, délais)
   ─▶ parleur téléporté à la place du citoyen (server_teleport_to), son apparence (CrowdLooks) + propriété `lent`
   ─▶ village `crowd_held` ("3,17") : le citoyen n'est plus dessiné chez personne
   gateway : Me.lent ─▶ client du cluster (client/citizen.rs : nom, caractère, métier tirés de la graine) ─▶ llm_turn
fin (90 s sans parole, 10 min au plus, joueur parti) : parleur renvoyé + apparence rendue ; le citoyen revient quand plus
personne ne voit sa place du plan (ou après 2 min).
```

- **Parleurs** : les PNJ dont le nom commence par `Parleur` (`CrowdBorrowServer.PARLEUR_PREFIX`). Dans le client du cluster :
  une définition nommée `Parleur` avec `count: N` (N = réglage ; un parleur coûte une session NPC et du LLM). Un parleur ne
  sert que les villages de **son** serveur.
- **À faire** : touche/visée dans le client (`PoiVillages.crowd_citizen_at` + `client_talk_to` existent, rien ne les appelle),
  affichage du refus (`crowd_talk.why` : `too_far`, `no_parleur`, `player_limit`, `ending`, `unknown`), nom au-dessus de la tête
  (le parleur affiche encore son propre nom), orientation du parleur, fichier `poi_village_def.json` côté Horizon
  (`crowd_held` y est ajouté dans le dépôt `horizonserver`, **à construire/déployer**), vérifier qu'Horizon et la gateway
  acceptent le déplacement d'un PNJ décidé par le serveur.

## Reste à faire

- **Lissage** : fait (capsules : shader `progress` ; corps lointains : interpolation CPU à `far_hz`), non vu dans Godot.
- **Marche des corps lointains** : pose figée ; piste : textures de squelette ou animation par sommets.
- **Visage vivant** des citoyens les plus proches (`HumanAppearance.set_life`).
- **Événements** (rassemblements voulus) : aucun mécanisme ; les amas ne doivent exister que sur événement.
- **Bâtiments** : les lieux de travail portent l'emprise de leur terrain (`bounds`, `LayoutFootprint.ground_of`) ; ceux qui travaillent
  à l'intérieur entrent par le point du mur le plus proche de la rue (`CrowdPlaces.entry_toward`) au lieu de traverser jusqu'à
  l'origine. Reste : bâtiments sans terrain (repli sur l'origine), emprise = boîte alignée aux axes, loisirs/dortoir non concernés.
- **Étages** des habs (non utilisés : passerelles et escaliers), **cimetière** (pas un lieu de la foule), **nourriture** (le jeu n'en a pas).
- **Mesure de performance côté Godot** (coût du dessin, du serveur de physique, du recalcul des plans à 900+ citoyens) : jamais faite.
- Pousser les branches (rien n'est poussé) : `DyingStar` `feat/crowd-prototype`, `horizonserver` `develop` (2 commits),
  `services` `feat/npc-llm-lore`, `kubernetes` `feat/npc-usim-client`.
