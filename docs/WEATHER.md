# Météo

La météo d'un corps est décidée par **le service météo** (`services/weather`, Rust). Le jeu ne fabrique rien :
il lit ce que le service publie, et ne calcule que le relevé en un point, avec `WeatherSampler`, la jumelle
voulue de `sampler.rs` du service.

## D'où vient la météo

1. Le service calcule les systèmes (dépressions, anticyclones, tempêtes de poussière, fronts de pluie) et les
   pousse à Horizon toutes les 30 s, comme objets `weather_system`.
2. Horizon les réplique aux serveurs de jeu et aux clients (`items_def/weather_system_def.json`).
3. Dans le jeu, chaque système est un nœud `WeatherSystem`
   (`scenes/_universe/environment/weather/weather_system.gd`), enfant de sa planète ; entre deux mises à jour
   il marche sur ses images-clés avec l'horloge partagée (`Globals.sim_time()`). Le serveur ne les endort
   jamais (`STREAM_ALWAYS_TYPES`, `server/server.gd`).
4. `ClimateWeather` (`scenes/planet/weather/climate_weather.gd`), la `WeatherSource` de la planète, lit ces
   nœuds (`systems(planète)`) et donne le relevé : vent moyen de la bande de latitude (profil climatique) plus
   les systèmes reçus. **Sans système reçu, c'est le climat de fond seul** : le repli prévu par le service.

Tout cela (1 à 3 et `WeatherSampler`, `WeatherLocal`, `ClimateProfile`, les profils) est repris tel quel de la
branche `wip/weather` du prototype d'octobre.

## Profils climatiques

`scenes/planet/climates/<corps>.tres` : générés, jamais édités à la main. Après un changement des données du
service :

1. dans `services/weather` : `WEATHER_EXPORT=1 cargo test -p weather-core --test export_derived`
   (réécrit `data/derived/tarsis.json` et les relevés de référence `data/golden/`) ;
2. dans le jeu : `addons/dyingstar/build_climate_profiles.gd` (il lit `../services/weather/data/derived/`) ;
3. copier `data/golden/tarsis_sandbox_samples.json` vers `test/data/weather/sandbox_samples.json`.

Régénérés le 24/11/2026 après la fusion de la PR `services` n° 54 (albédo 0,66, CO2 0,5 %), qui change le climat
dérivé de Sandbox : température d'équilibre 258,6 K → 217,4 K, écart équateur-pôle 33,5 K → 19,3 K, bord de Hadley
31,9° → 35,8°, vent de référence 9,56 → 8,47 m/s, hauteur d'échelle 10 371 m → 10 444 m. Les autres corps ne bougent
qu'au dernier chiffre (moins de 1e-11 en relatif) : les fichiers précédents venaient d'une autre chaîne de
compilation, ceux-ci du service bâti sous Linux, comme son image.

Les réponses enregistrées du service (`test/data/weather/sandbox_service_answers.json`) se refont en lançant le
service puis en relisant `/systems` et `/point` au même instant `t` et aux mêmes dix points que le fichier.

⚠️ `build_climate_profiles.gd` est un `EditorScript` : le lancer par `-s` hors de l'éditeur ne rend jamais la main.
Passer par le menu DyingStar ▸ Rebuild climate profiles, ou appeler sa fonction statique `build_all()` depuis un
script `extends SceneTree`.

**Un contrôle le rappelle** : `test/unit/test_derived_profiles_current.gd` refait en mémoire les profils de climat et
d'atmosphère depuis les données de `services` (posé à côté du projet, ou `DS_SERVICES_DIR`) et échoue en nommant la
première valeur qui a bougé. La CI clone le `develop` de `services` à côté du projet avant les tests. Côté `services`,
`weather/crates/weather-core/tests/derived_up_to_date.rs` fait de même pour le climat dérivé du service.

## Outils sans Horizon : lire le service directement

`WeatherService` (`scenes/planet/weather/weather_service.gd`) interroge l'API HTTP du service
(`GET /api/v1/<corps>/systems?t=`) toutes les 30 s et remet les systèmes à `ClimateWeather.feed`. Il sert à la
vue jeu de Nova et à la carte météo du panneau, qui tournent sans Horizon. Le jeu n'en a pas besoin.

- Adresse : `client.ini`, `[weather] service_url` (la racine du service, `http://127.0.0.1:9400` en local).
- Les identifiants des systèmes sont des entiers 64 bits non signés : lus comme texte.
- Service injoignable ou adresse vide : aucun système, climat de fond, et l'outil le dit (« service météo non
  joint » dans la ligne météo de la vue jeu et dans la légende de la carte).

Lancer le service en local (Rust installé) : dans `services/weather`,
`PORT=9400 SYSTEM_JSON=../resourcesDynamic/data/system/tarsis.json CLIMATE_JSON=data/climate/tarsis.json cargo run -p weather-service`.

## Champ du modèle d'atmosphère (`weather_field`)

Quand le modèle d'atmosphère du service tourne pour un corps, le service publie, par Horizon, **un objet
`weather_field` par corps**, enfant de sa planète (`items_def/weather_field_def.json`). Il porte la météo près du
sol sur une grille de 128 × 64 cases (longitude et latitude) : vent est et nord à 10 m (m/s), épaisseur optique
de la poussière, température de l'air (K) et pression ramenée à la sphère de référence (Pa).

- Dans le jeu : nœud `WeatherField` (`scenes/_universe/environment/weather/weather_field.gd`). Il décode
  `fields` (base64 → entiers 16 bits → `offset + scale × u`, une paire par grandeur dans `scales`), garde
  l'image précédente et la plus récente et lit entre les cases (bilinéaire, la longitude fait le tour, la
  latitude s'arrête aux pôles). Colonne `i` centrée sur la longitude −180 + (i + 0,5) × 360 / 128 vers l'est ;
  ligne `j` sur la latitude 90 − (j + 0,5) × 180 / 64 (ligne 0 au nord), la convention de `WeatherSampler`.
- Le temps : `valid_at` dit à quel instant (Unix) une image est vraie ; le service calcule une tranche
  d'avance. Entre deux images, le jeu passe de l'une à l'autre avec `Globals.sim_time()` ; après la plus
  récente, il la garde ; avec une seule image, il la prend telle quelle. Une image mal formée (taille fausse)
  est ignorée avec un seul avertissement.
- `ClimateWeather` prend le champ de sa planète comme **fond** tant qu'il est frais (pas plus de 2 h après
  la dernière `valid_at`) : vent, poussière, température, pression. Les systèmes `weather_system` ne
  comptent plus par-dessus (le modèle fait ses propres dépressions). Sans champ frais : profil climatique et
  systèmes, comme avant. Les phénomènes locaux (`WeatherRelief`, `WeatherLocal`, tourbillons, murs) se posent
  sur le fond, quel qu'il soit ; un relevé dit `weather_field` = vrai quand il vient du champ.
- Le serveur ne l'endort jamais (`STREAM_ALWAYS_TYPES`).
- `scales` voyage avec `fields` (zone 1, un seul message par image). Par prudence, s'ils arrivaient
  séparés, le nœud redécode l'image une fois quand ses `scales` arrivent après elle.
- Tests : `test/unit/test_weather_field.gd`. **Pas vérifié** : la chaîne réelle service → Horizon → jeu ;
  la carte météo des outils (Nova) ne lit pas encore le champ.

## Vérifié (21/11/2026)

- Service lancé en local, vue jeu de Nova : 26 systèmes reçus ; sur 10 points au même instant, le relevé du
  jeu et `/point` du service donnent la même pression, le même vent et la même poussière (écart 0).
- Test automatique sur une réponse enregistrée du service (`test/data/weather/sandbox_service_answers.json`) :
  `test/unit/test_climate_weather.gd`. Aussi : les nœuds `WeatherSystem` d'une planète sont lus, ceux d'un
  autre corps non ; une réponse qui n'est pas celle du service ne donne aucun système.
- Service arrêté : climat de fond, mention affichée.
- **Pas vérifié** : la chaîne service → Horizon → serveur de jeu → clients (il faut un environnement
  complet) ; la carte météo du panneau dans l'éditeur ; le jeu réel avec Tarsis 3 branché.

## Tarsis 3 dans le jeu

`scenes/systems/tarsis/tarsis_3.tscn` porte `weather_source = tarsis_3_weather.tres` et un nœud
`WeatherPhenomena`. Tout ce qui lit `Planet.weather_at` (poussière du vent, couche de poussière, son du vent,
cheveux, panache des volcans) suit donc la météo du service sur Tarsis 3 ; les autres corps gardent le vent
uniforme. `WeatherPhenomena` ne dessine rien sur un serveur dédié ni pour un œil à plus de deux rayons du
centre du corps.

## Ce que le jeu ajoute, déduit de la météo du service

Le service donne la météo à l'échelle de la planète. Par-dessus, le jeu pose ce que le relief et le jour en
font (`WeatherRelief`, `WeatherLocal`, `WeatherCanyon`). Ces phénomènes ne décident pas du temps qu'il fait :
ils en dépendent.

- **Tourbillons** : là où le vent donné par le service est faible (entier sous 4 m/s, aucun au-delà de 7), au
  soleil, aux basses latitudes, et hors de la poussière d'une tempête du service (aucun au-delà d'une épaisseur
  optique de 2,5). Vérifié en vue jeu : 25 tourbillons autour du joueur sans système, aucun au même endroit
  sous un anticyclone du service qui porte le vent à 8 m/s.
- **Murs de poussière** : le vent du service à l'endroit où le mur tombe le porte ou le retient (sa vitesse
  propre plus la composante du vent dans son sens, 30 m/s au plus) ; retenu sous le seuil de soulèvement du
  climat, il ne se forme pas ; dans l'air déjà brassé d'une tempête non plus. Vérifié en vue jeu : le même mur
  court à 16 m/s sans système, à 24 m/s porté par le vent du service.
- **Voile permanent, brise de plateau, rafales sous le vent** : ajoutés au vent et à la poussière du relevé du
  service.
- Le lieu et l'instant où un tourbillon ou un mur peut naître sont tirés du hachage du service
  (`WeatherHash`, jumeau de `hash.rs`, vérifié sur ses vecteurs de référence) : tous les joueurs voient les
  mêmes ; en partie, c'est le serveur qui les tire et les envoie (voir *Murs et tourbillons sur le
  réseau*).

Ce qui a été retiré le 21/11 : `weather_synoptic.gd`, qui recalculait les systèmes côté jeu. Pas repris du
prototype : `weather_forces.gd` (poussée du vent sur les véhicules), les nuages, sa carte en jeu.

Coût : 83 images/s devant un mur de 49 km avec 26 systèmes (RTX 4080, 1600×900, vue jeu de Nova). Un relevé
redemandé au même endroit dans le quart de seconde est rendu de mémoire avant tout calcul.

## Sirène d'alerte des villages

Chaque village a une sirène sur un mât (25 m au-dessus de son centre, entendue jusqu'à 3 km), la même avant
et pendant (`village-storm-siren.ogg`). Elle ne sonne **que pour un mur de poussière**.

- **Qui décide** : le serveur de jeu, pour chaque village qu'il tient (`poi_villages.gd`), toutes les 10 s.
  Il prévoit la météo au centre du village de maintenant à +10 min par pas de 30 s (`VillageAlarm`) : un mur
  (`ClimateWeather.walls_at`, déterministe) dont la poussière y dépasse 0,5. Les tempêtes du service ne
  comptent pas : larges de 2 000 km et plus, elles restent des jours sur un village, et la sirène sonnait en
  boucle tout ce temps (préprod, 13-17 décembre 2026). Elles assombrissent toujours le jour (lampadaires).
- **Le soleil du serveur** : la planète ne tourne pas sur le serveur (physique), mais il situe le soleil
  d'après la planète telle que les clients la placent à cette heure (`Planet.global_transform_at`,
  `ClimateWeather.star_lonlat`). Avant, son soleil était figé : chaque village y vivait une heure solaire
  éternelle, les murs naturels (nés en fin d'après-midi, heure solaire locale) n'étaient pas ceux des
  joueurs, et l'alerte ne sonnait pas pour eux (préprod, 1er décembre 2026).
- **Rythme** : arrivée prévue dans les 10 min = une sonnerie par minute (`warning`) ; sur le village = en
  boucle (`during`) ; puis arrêt (`off`). Monter est immédiat, descendre attend 60 s (pas de clignotement).
- **Réseau** : `alarm` et `alarm_since` (heure de référence du début) sur le canal zone 6 du village, écrits
  seulement au changement. Le client ne fait que jouer (`VillageSiren`), calé sur `alarm_since` : tout le
  monde l'entend au même moment, un joueur qui arrive en cours de route aussi.
- **Outils admin** (roue Alt+T, catégorie Météo) : *Exercice d'alerte* (30 s d'alerte, 30 s de sirène,
  arrêt) et *Mur de poussière sur le village* : un mur « appelé » (`ForcedDustWall`, prop `dust_wall`) posé
  sous le vent pour que son front dessiné atteigne le centre au bout de 3 min (`LEAD_S`), qui court avec le
  vent (vers le joueur s'il n'y en a pas). Comme `ClimateWeather.walls_at` l'ajoute aux murs du hachage, il
  est dessiné, soufflé, entendu et prévu par l'alerte partout ; le serveur le supprime une fois passé.
- **Un seul front** : le front dessiné ondule et se courbe vers ses bouts (`WeatherRelief.front_lead_m`) ;
  vent, poussière, lumière, son et alerte lisent ce même front (pas la ligne droite par le milieu du mur, qui
  laissait le mur dessiné avaler un village jusqu'à 500 m avant sa poussière). La poussière monte sur 300 m
  derrière le front (`WALL_DUST_RAMP_M`, comme le bord adouci du dessin), le vent sur 120 m (rafale franche),
  et le grondement de l'intérieur se lève dès 400 m avant le front (`DustWallSound.inside_lead_m`).
- **Sirène** : bus `VillageSiren` sous SFX avec une réverbe légère (la fin d'une sirène résonne au lieu de
  couper) ; quand l'alerte s'arrête en plein son, fondu de 1,2 s.

## Murs et tourbillons sur le réseau

Depuis le 1er décembre 2026, c'est le serveur de jeu qui décide des murs de poussière et des tourbillons ;
chaque client dessine ceux qu'il reçoit au lieu de les calculer lui-même. Seuls ceux du serveur comptent pour
le jeu (la sirène des villages, les rafales), et un objet léger qu'un tourbillon soulève ou qu'un mur pousse
demandera la physique du serveur (remarque de ddurieux). **Rien ne pousse encore rien** : les objets réseau
portent les données dont cette physique aura besoin.

- **Qui décide** : `WeatherSeeder` (`scenes/planet/weather/weather_seeder.gd`), un nœud ajouté sous chaque
  planète par le serveur (`server.gd`, `create_planet`). Toutes les 5 s, il tire les murs et les tourbillons
  autour de chaque joueur, avec le même calcul qu'avant (`ClimateWeather.computed_walls_at`,
  `computed_devils_near`). Toutes les 30 s, il tire aussi les murs autour de chaque village du registre du
  serveur (118 sur SandBox), pour que leur sirène les prévoie. Il prend aussi les murs qui naîtront dans les
  10 min (`AHEAD_S`, l'horizon de la sirène).
- **Les objets** : un mur naturel est un `ForcedDustWall` (prop `dust_wall`) avec `age0 = 0`, puisqu'il naît
  du sol, et `clear`, la part de poussière que son air lui laisse soulever. Un tourbillon est un
  `DustDevilProp` (prop `dust_devil`, `dust_devil_prop.tscn`). Ce sont des données pures : point de départ,
  sens, vitesse, taille, `born_at` et `dies_at` sur l'horloge partagée. Rien ne bouge sur le fil : chaque
  machine les fait courir à partir de ces nombres (`WeatherRelief.forced_wall`, `devil_from`). Le serveur
  supprime l'objet à `dies_at`, ce qui le supprime aussi pour Horizon.
- **Une seule fois** : l'identifiant d'un objet dérive de son tirage (`PropSpawn.stable_uuid`, une cellule
  pour un jour, ou un tourbillon pour sa vie). Un mur vu depuis deux villages, ou de nouveau après un
  redémarrage, reste donc le même objet.
- **Qui lit quoi** : `ClimateWeather.networked()` est vrai sur le serveur et sur un client en partie ; murs et
  tourbillons viennent alors des seuls objets. Hors partie (Nova, le menu, les tests), chaque machine les
  calcule elle-même, comme avant.
- **Horloge de dev** (+ / −) : elle ne bouge que le ciel du client. Murs et tourbillons restent à l'heure du
  serveur, comme le mur appelé.
- **Horizon** : `items_def/dust_devil_def.json` (zone 0 à 10 km, zone 6 pour la scène) et `age0` / `clear` dans
  `dust_wall_def.json`, avec les mêmes fichiers dans `ds_genericprops/props/` de horizonserver. Il faut
  reconstruire `horizon-data` en local.
- **Prévision** : un mur « dans 10 min » est tiré avec le soleil d'alors. Avant, l'heure solaire restait
  celle de maintenant, et un mur n'était connu qu'une fois né.
- **Réglage de test** (serveur, `[debug]` de son `.ini`) : `wall_hour=17.5` tire les murs autour des joueurs
  et des villages comme à 17 h 30 solaires, quelle que soit l'heure. Ce sont de vrais murs du relief,
  envoyés comme en jeu. L'heure avance ensuite normalement. Le serveur l'annonce au démarrage
  (`[WeatherSeeder] !! ... wall_hour`). Retirer la ligne pour revenir au réel.
- **Lumière** : les murs et les tourbillons ne sont pas éclairés par les lumières de la scène ; ils calculent
  la leur (`WeatherPhenomena._sunlight`, `_moonlight`). Elle reprend maintenant celle du sol : la teinte et la
  force du soleil à travers l'air, mesurées à mi-hauteur de l'objet (`GameLook.sun_light`), sans la couleur
  propre de l'étoile ; la nuit, la lumière des lunes (`MoonLights`). Avant, un tourbillon restait ocre sur le
  sol blanc à midi, un mur restait clair à l'aube sous 69 lux, et brun clair en pleine nuit (plancher de 8 %).
- **Journal du serveur** : `[WeatherSeeder] SandBox: N wall(s), M devil(s) networked (J player(s), L place(s))`
  à chaque passage qui en crée.

## Lumière dans un mur de poussière, lampadaires

- **La poussière d'une tempête absorbe** (`DustLight.STORM_ALBEDO` = 0,9 : albédo de diffusion simple des
  poussières désertiques dans le visible, 0,90-0,97 mesuré par AERONET, le bas de la fourchette pour un haboob
  sombre). Le faisceau direct du soleil suit Beer (`AtmosphereRenderer.transmittance_at`) ; le total direct +
  diffus sur sol plat suit le modèle à deux flux d'Eddington avec absorption (`DustLight.total`, Meador &
  Weaver 1980), qui redonne l'ancienne formule 1 / (1 + 0,225 τ) pour un albédo de 1. Dans un mur (τ = 8,
  `WeatherRelief.WALL_TAU`, environ 500 m de visibilité comme beaucoup de vrais haboobs) : **6,5 %** de la
  lumière du ciel clair (36 % sans absorption). La mer de corindon n'absorbe pas et ne change pas.
- **Un mur est tracé dans son volume, pas lu au-dessus de l'œil** (`DustLight.wall_light`, 4 fois par seconde,
  `WeatherSky.walls_light`) : sa poussière tient du sol à son sommet (`WeatherRelief.wall_ray`, même part que
  `wall_effect`, colonne `WALL_TAU` × part, fondu `WALL_TOP_FADE_M` au-dessus). **Traîne** comme le mur dessiné :
  derrière le front la poussière s'éclaircit d'un facteur e toutes les 0,9 profondeurs (`WALL_TAIL_FALL`) jusqu'à
  5,15 profondeurs (`WALL_TAIL_DEPTHS`, la fin de la boîte dessinée, ~7,7 km) et la traîne s'abaisse vers 22 % de
  la hauteur (`WALL_TAIL_CREST`, `wall_tall_at`) ; vent, poussière, sirène, lampadaires, son et lumière la
  suivent. Le faisceau du soleil suit Beer le long de son rayon : il baisse dès que le mur est entre le joueur et
  le soleil (3 km de haut, soleil à 15° : 61 % de la lumière au sol à 9 km du front, 24 % au front, 29 % 750 m
  derrière, 60 % à 3 km, revenue vers 6 km). Mur appelé : sirène ~4 min 20 s, supprimé une fois sa traîne
  passée (`ForcedDustWall.passed_after_s`, ~14,5 min). Le ciel est regardé selon 32 lignes (pondérées
  par le cosinus) : chacune passe ce que laisse la tranche traversée (deux flux), le mur couvre jusqu'à la
  moitié du ciel au front, et sa face rend diffuse la lumière du soleil qu'il a diffusée. Rien ne saute au
  front ; au fond d'un mur large, c'est l'ancienne colonne. La part des murs est retirée de la colonne d'orage
  lue dans l'échantillon (`WeatherRelief.walls_dust_in`) pour ne pas compter deux fois. Sonde Alt+J :
  `eye.wall_beam_tau`, `wall_beam_share`, `wall_sky_through`, `wall_sky_covered`, `wall_sun_diffuse`.
- **Lampadaires** : le serveur calcule, au même tic de 10 s que la sirène, la poussière d'orage au centre du
  village (murs + tempêtes, `VillageAlarm.dust_tau_at`) et la part de lumière qu'elle laisse
  (`VillageAlarm.dust_light`, au centième), répliquée en `dust_light` sur le canal zone 6. Les photocellules
  lisent `Planet.daylight_through_weather_at` = lumière du ciel clair (`daylight_at`, inchangée) × `dust_light`
  du village qui les contient ; la ligne « light » du panneau de dev montre la même valeur (« storm dust x… »).
- **Seuils** : 1 900 / 3 100 lux. À 6,5 %, un mur allume les lampes tant que la lumière claire reste sous
  ~29 000 lux (matin, après-midi, soir) ; autour de midi (environ 100 000 lux clairs) il reste ~6 500 lux et
  elles restent éteintes : il faudrait τ ≈ 12 (1,7 %, ~330 m de visibilité).

## Mer de poussière (rendu) et sonde Alt+J

Sur un corps dont le profil d'atmosphère a une couche de corindon (Sandbox), la passe de perspective aérienne
dessine la **mer de poussière** (`DustSea`, `dust_sea.gdshaderinc`) : sommet mouvant vers 3 300 m,
base à 500 m (dessous, un dixième de sa poussière : ~10 km de visibilité au fond des bassins, dans la pénombre
de la mer), visibilité ~1 km dedans, réglée sur le modèle d'atmosphère du service (`sandbox.toml`, `[sea]`,
`below_share`). Le dessus ensoleillé montre la **gloire** (anneaux colorés autour de l'ombre de l'œil) et ses
bords fins vers le soleil des **irisations** : couleurs de la diffusion de Mie des grains de corindon, calculées
une fois par `tools/weather/mie_glory_table.py` (tables `dust_sea_mie.gdshaderinc` et `DustSeaMie`, forces
`DustSea.MIE_FORE_STRENGTH` et `MIE_BACK_STRENGTH`). Au-dessus de la mer, l'air et la fine poussière sont aussi
éclairés par-dessous par la mer blanche (`AtmosphereRenderer.sky_bounce`, albédo 0,66) : sans ce terme, le ciel
côté opposé au soleil était presque noir, avec un trait sombre à l'horizon. Sous la mer, le disque du soleil est
éteint par la même épaisseur que sa lumière (`star_disc_dust`). Tant qu'elle est dessinée, elle remplace le voile du profil par une fine poussière
au-dessus d'elle, atténue le soleil sous elle et éclaire le monde de son ciel couvert ; son épaisseur suit le
`dust_tau` du champ du service quand il en publie un. Les murs, tourbillons et éclairs y sont éclairés et noyés
de la même façon (`dust_sea_light.gdshaderinc`). `client.ini` `debug_no_dust_sea=true` l'éteint.

Son dessus **coule** autour de l'œil (`DustSeaFlow`) : le relief affiché, vu du ciel, donne le fond ; une couche de
poussière lourde poussée par le vent y est simulée sur la carte graphique, sur trois plans emboîtés de 2, 8 et 32 km
(pas fixes de 0,05 / 0,1 / 0,2 s, un plan au plus par image, 0,1 à 0,3 ms). Elle s'empile contre les falaises de rive et
se creuse derrière. Elle s'arrête à la côte : elle entre d'environ un kilomètre dans les canaux qui y débouchent, en
descendant vers leur fond, et ceux de l'intérieur restent secs même sous 3 300 m (`INLAND_GLSL`, le chemin depuis la mer
ouverte ; `DustSea.in_sea` pour la visibilité). Un dernier calcul donne l'ombre des falaises sur elle. Au-delà des plans,
la même houle sans relief (`dust_sea_pattern.gdshaderinc`, commune à la simulation et au dessin). Vue
d'au-dessus la mer est crème et modelée par le soleil (`DustSea.TOP_*`) ; dessous, et de 4 à 30 km de haut
(`TOP_FAR_FROM_M`, `TOP_FAR_FULL_M`), elle retrouve le blanc des réglages communs. `client.ini` `debug_no_sea_flow=true` éteint
la simulation seule.

Vue **d'orbite** (`OrbitView`), la mer montre des courants de poussière sombre et claire au lieu d'un blanc uni, une fine
poussière voile les plateaux, les côtes s'effilochent, le bord de la planète redevient bleu et les zones de couleur du sol se
fondent les unes dans les autres au lieu d'être coupées droit. Tout vient avec la distance (`FAR_FROM_M`, `FAR_FULL_M` pour la
mer ; de 20 à 90 km d'altitude pour le sol) : près du sol et en vol rien ne change, et ni le relief, ni les biomes, ni les
données de l'atmosphère ne sont touchés. Deux cartes de la planète entière portent ce dessin
(`assets/planets/<planète>/environment/orbit/`) ; elles sont tirées de la carte publiée : **à refaire si ses zones ou ses côtes
changent**. Une planète sans ces cartes garde la vue d'avant.

**Sonde Alt+J** (outil de développement, versions debug et éditeur seulement) : un appui écrit dans
`user://dust_sea_probe/` (chemin affiché dans la sortie) un JSON de tout ce qui est réellement envoyé au rendu
(paramètres de la mer et de la poussière, état de `DustSea`, œil, soleil, ambiance, météo à l'œil, et pour chaque
mur ou tourbillon dessiné ses couleurs envoyées et celle du sol sous son front), plus trois captures : l'écran,
la branche prise par chaque pixel (rouge terrain, bleu ciel, luminosité = transparence de la mer) et la lumière
de la mer seule. À joindre à tout retour sur le rendu de la mer.

## Brume de tempête sur les effets transparents

La passe de perspective aérienne pose l'air et la poussière du vent (`dust_layer.gdshaderinc`) sur ce qui a écrit
sa profondeur. Les effets transparents n'en écrivent pas : la fumée des volcans, les murs, tourbillons et éclairs
de poussière, les cheveux. En tempête, ils restaient nets et clairs au loin alors que la brume cachait le volcan
lui-même (préprod, 1er décembre 2026). Chacun pose maintenant cette brume sur lui-même à sa propre distance,
comme la passe le fait pour le sol derrière lui (`air_between.gdshaderinc`) :
`couleur prémultipliée × transmission + opacité × lumière`. Les cheveux passent par la sortie `FOG` de Godot.

- **Les réglages** sont ceux de la passe, copiés à chaque image vers les matériaux inscrits par
  `AtmosphereRenderer.share_air(material)` (seulement ce qui a changé ; sans danger depuis un fil de travail).
  Un nouvel effet transparent inclut `air_between.gdshaderinc` (après `atmosphere_common`, `weather_common` et
  `dust_layer`) et inscrit son matériau.
- **Le coût** : l'air et la poussière sont lus dans la table de la passe (`aerial_perspective_lut.gdshader`),
  qui porte en bandes 2 et 3 l'air **et** la poussière du vent, calculés une fois par case de la grille (sans
  les masques des bâtiments). Refaite à chaque pixel d'un mur qui remplit l'écran, la marche de la poussière
  coûtait ~4 ms de GPU en 3440×1440 ; lue dans la table, rien de mesurable. Au-delà de la table (50 km), un
  effet marche lui-même, avec moins de pas (`AtmosphereRenderer.AIR_OWN`).
- **Leur lumière** : la fumée n'est plus éclairée par un ciel de beau temps écrit en dur. Le soleil y est réduit de
  ce que la poussière arrête, et le ciel vire à sa lueur diffuse (`VolcanoPlume.through_dust`,
  `AtmosphereRenderer.dust_light_here`).
- **La mer de poussière** reste à part : les effets la traversent déjà pas à pas (`dust_sea_light.gdshaderinc`).

**Outils de mesure (`client.ini`)**
- `debug_storm_tau=2.0` : une tempête de cette épaisseur dessinée à l'œil, avec un vent de 30 m/s, quelle que
  soit la météo. Ce client seulement : la météo du serveur, les alarmes et les forces n'en savent rien.
- `debug_air_haze_ab=6` : la brume des effets allumée et éteinte toutes les 6 s, chaque bascule écrite
  (`air haze A/B: ON/OFF`), pour lire son coût dans les lignes `[CPerf]` (`rgpu`) sans bouger.
- `debug_no_air_haze=true` : aucun effet ne reçoit la brume.

## Banc des volumes : murs, panaches, tourbillons (`--medium-bench`)

Les murs, les panaches de volcan et les tourbillons sont chacun un objet transparent qui calcule son propre
volume. Godot les trie objet par objet, par la distance de leur boîte, jamais pixel par pixel : deux volumes qui
se croisent n'ont pas d'ordre juste. Un mur passé derrière une fumée est alors dessiné par-dessus (vu le
1er décembre 2026), et la lueur d'un cratère n'éclaire ni les murs ni les tourbillons. Le banc mesure ces volumes
avant de les regrouper en une seule passe.

- **Lancer** : `Godot --path . -- --medium-bench` (ajouter `--bench-shots` pour une image par fenêtre). Hors
  ligne, sur la scène du menu (`levels/menu_stage/medium_bench.gd`). Il prend le volcan actif le plus proche de
  (-39,79 ; 24,37), au sud-ouest du plateau de départ, et le met 600 s dans sa première éruption après une date
  fixe. Il pose un mur immobile (`ForcedDustWall`, 30 km × 2,2 km) à 4 km de la cheminée, et 12 tourbillons
  (`DustDevilProp`). Ce sont les mêmes données à chaque passage.
- **Six vues**, mesurées chacune sans les volumes (`none`), avec chacun son objet (`old`), puis avec le milieu
  (`new`, ci-dessous), 6 s par fenêtre :
  mur devant le panache (`wall_plume`), panache devant le mur vu de haut (`plume_wall`, le cas du bug), œil
  dans le mur (`in_wall`), panache de près (`plume_close`), 12 tourbillons (`devils`), et de nuit à la lueur du
  cratère (`night_glow`).
- **Rapport** : `user://benchmarks/medium_bench_<date>.txt`. La dernière colonne donne le coût des volumes : le
  temps GPU de la fenêtre moins celui de la même vue sans eux.
- Le jeu plante en se fermant, après le rapport (`indexing did not unpair geometries from light`, moteur) : les
  chiffres sont déjà écrits.
- **Chiffres de départ** (2 décembre 2026, RTX 3090, 1920 × 1080, moyenne GPU sur 6 s) :

  | Vue | Sans volumes | Avec | Coût des volumes |
  |---|---|---|---|
  | `wall_plume` | 8,2 ms | 12,7 ms | 4,4 ms |
  | `plume_wall` | 12,6 ms | 23,8 ms | 11,2 ms |
  | `in_wall` | 8,9 ms | 20,1 ms | 11,2 ms |
  | `plume_close` | 9,5 ms | 33,1 ms | 23,6 ms |
  | `devils` | 12,2 ms | 24,5 ms | 12,3 ms |
  | `night_glow` | 7,7 ms | 18,1 ms | 10,4 ms |

  D'un passage à l'autre, une même fenêtre varie de 1 à 3 ms : comparer deux façons de dessiner dans le même
  passage, pas deux passages.

### Le milieu : une passe pour les volumes qui se croisent

- **Ce qu'elle fait** : `MediumPass` (`scenes/player/medium_pass.gd`) dessine les murs et le panache le plus
  proche en une seule passe plein écran (`medium.gdshader`), après la passe d'air (priorité −90). Le long de
  chaque rayon, le mur et la fumée marchent avec leurs propres calculs, recopiés sans changement dans
  `wall_medium.gdshaderinc` et `plume_medium.gdshaderinc`. Ce que chacun montre est posé de l'œil vers le
  fond : ce qui est devant cache ce qui est derrière, quel que soit l'effet.
- **Seulement là où il le faut** : chaque image, le script projette à l'écran les boîtes des murs (6 au plus)
  et celle du panache. La passe ne prend la main que si deux d'entre elles se recouvrent ; sinon chacun garde
  son propre dessin, où l'ordre ne peut pas être faux.
- **Rangement** : sur un rayon où deux volumes se chevauchent, chaque pas va dans l'une de 16 tranches de
  distance. Ailleurs, chaque volume est sommé seul et les volumes sont posés dans l'ordre où le rayon y entre.
  C'est exact, et sans tableau : écrire chaque pas dans une tranche choisie au vol est lent sur une carte
  graphique.
- **Les murs et le panache restent fabriqués comme avant** : la passe lit leurs réglages (matériaux,
  instances, repères) à chaque image et retire leur propre dessin de l'écran. Les tourbillons, la lumière
  commune et la lueur du cratère viendront ensuite.
- **Réglage** : allumée par défaut (validée en jeu le 2 décembre 2026 : un mur derrière la fumée, puis devant).
  `client.ini` `debug_no_medium_pass=true` la coupe, pour comparer : chaque volume reprend alors son propre dessin.
  Au banc, le mode `new`.
- **Au moment où elle prend ou rend la main**, l'image change à peine : le mur garde la courbe d'opacité de son
  shader (opaque dès 93 % de couverture), et l'air entre l'œil et chaque volume est posé à la distance de ce volume,
  comme le faisaient leurs shaders.
- **Mesures** (2 décembre 2026, RTX 3090, 1920 × 1080, coût des volumes au-dessus de la scène sans eux, les deux
  colonnes dans le même passage) :

  | Vue | Chaque volume seul (`old`) | Passe si croisement (`new`) |
  |---|---|---|
  | `wall_plume` (croisement) | 5,2 ms | 5,8 ms |
  | `plume_wall` (croisement, le bug) | 13,6 ms | 14,2 ms |
  | `in_wall` (l'œil dans un mur) | 13,9 ms | 13,2 ms |
  | `plume_close` | 17,9 ms | 17,9 ms |
  | `devils` | 14,4 ms | 13,0 ms |
  | `night_glow` | 10,6 ms | 9,4 ms |

  Passe allumée partout, elle coûtait 11 % de plus que les volumes séparés sur les murs, et 35 à 39 % de plus
  sur le panache : le shader commun, plus gros, fait tourner moins de pixels à la fois.

## Détail des phénomènes locaux


- **Météo locale** (18/11) : `scenes/planet/weather/weather_relief.gd` (`WeatherRelief`), les phénomènes locaux
  du rapport, posés par-dessus le climat. Fonctions pures comme le reste : même lieu, même instant, même
  météo pour tous les joueurs. Tests : `test/unit/test_weather_relief.gd`.
  - *Brise de plateau* : l'air monte les pentes le jour (maximum à 15 h, 6 m/s sur une pente pleine) et les
    redescend la nuit, à 60 %. Au-delà de 60° de latitude la pente draine toute la journée (15 m/s).
  - *Rafales sous le vent* : dans les vents d'ouest, derrière un massif (sol 10 km en amont plus haut), le
    vent gagne jusqu'à ×2,5, par rafales de 20 s.
  - *Voile permanent* : poussière entre 500 et 3500 m d'altitude (épaisseur optique 0,6, soit 6,5 km de
    visibilité), 35 % sous la couche, rien au-dessus : les plateaux hauts restent dégagés.
  - *Tourbillons* : basses latitudes, soleil haut, vent faible ; 5 à 150 m de rayon, 100 à 2500 m de haut,
    5 minutes de vie, vent tournant de 10 à 30 m/s.
  - *Murs de poussière* : entre 16 h 30 et 18 h, l'air froid tombe de la pente la plus raide d'une cellule de
    30 km et court 40 minutes (10 à 18 m/s, 15 à 50 km de front, 0,5 à 3 km de haut) en s'amincissant.
  - Un relevé porte en plus `haze_tau`, `updraft_m_s` (ascendance au-dessus d'un plateau ensoleillé) et
    `phenomena` (noms de ce qui est ressenti sur place).
- Le relief vient de la carte des hauteurs au niveau 256 (une hauteur tous les 700 m : plateaux et vallées,
  pas les rochers), lu par `ClimateWeather.relief_at` et gardé par cellule de 250 m. Réglages dans
  `tarsis_3_weather.tres` : `local_enabled`, `haze_base_m`, `haze_top_m`, `haze_tau`.
- **Dessin** : `scenes/planet/weather/weather_phenomena.gd` (`WeatherPhenomena`, enfant de la planète) dessine
  les tourbillons (12 km autour de l'œil) et les murs que la météo annonce, aux mêmes endroits que leur vent
  et leur poussière (`dust_devil.gdshader`, `dust_wall_volume.gdshader`). Le voile et la poussière d'un mur qui passe
  sur le joueur sont rendus par la couche de poussière existante, qui lit `dust_tau`.
- **Vue jeu de Nova** : une ligne « Météo ici » (vent, température, visibilité, phénomènes) et la carte météo
  de la planète sur la touche M, avec la position du joueur (`addons/nova/nova_weather_hud.gd`).
- **Mur en volume** (18/11) : le mur est une boîte de poussière (`dust_wall_volume.gdshader`). Le rayon de
  chaque pixel traverse la boîte (48 pas au plus, de 90 m, plus longs de loin et dans l'air clair) ; à chaque
  pas la densité est lue (une forme rongée par des volutes de bruit 3D) et 3 pas vers le soleil disent
  combien de poussière fait de l'ombre. Vu de l'intérieur, c'est le même volume.
  - *Forme* : front en arc (les deux bouts traînent de 12 % de la demi-longueur) qui serpente (trois ondes
    de longueurs qui ne retombent jamais en phase), crête qui monte et descend sans se répéter, poussière
    qui s'éclaircit derrière le front (divisée par e tous les 0,9 profondeur de mur) jusqu'à une traîne
    basse en lambeaux (la boîte fait 6 fois la profondeur du mur). Le bruit est lu en biais : le long du
    front les mêmes volutes ne reviennent jamais.
  - *Relief* (`wall_ground.gd`, `WallGround`) : une petite carte des hauteurs du sol sous la boîte (64 × 24
    points, niveau 256 de la carte des hauteurs, relue toutes les 8 s sur un fil de travail). La poussière
    se tient sur le terrain, en bas dans les plaines et en haut sur les plateaux. Les hauteurs sont
    absolues (au-dessus de la sphère de référence) et la carte reste posée sur le sol où elle a été lue :
    le mur glisse dessus jusqu'à la suivante. La boîte va de 250 m sous le sol le plus bas à la hauteur du
    mur au-dessus du sol le plus haut. Avant la première carte (une seconde), le sol est pris plat.
  - *Défaut corrigé le 19/11* : la hauteur du mur était calée sur le sol sous son milieu, relu deux fois
    par seconde ; quand ce point passait sur une crête, tout le front montait d'un coup puis redescendait.
    Mesure après correction, mur poussé à 60 m/s sur 4,8 km de relief, caméra fixe : le sol sous le milieu
    varie de 800 m, le haut de la boîte reste à 9 125 m (± 35 m) et la crête à l'écran bouge de 2 à 8
    pixels entre deux captures, sans saut. Pas de mesure équivalente avant correction.
  - *Vie* (`WeatherRelief` : `grown`, `spent`) : le mur naît bas et court (20 % de sa hauteur, 45 % de sa
    longueur) et grandit en 3 minutes ; à partir de 55 % de sa vie il s'affaisse (jusqu'à 45 % de sa hauteur),
    ses bords s'adoucissent, les volutes le rongent et sa poussière s'éclaircit jusqu'à rien.
  - *Éclairs* (`dust_sparks.gd`, `DustSparks`, `dust_bolt.gdshader`) : dans un mur fort, jusqu'à 5 petits
    arcs à la fois. Chacun est un tracé fin et tordu avec 3 ramifications, haut de 180 à 520 m, posé 15 à
    110 m derrière le front, près de l'œil, allumé 0,1 à 0,3 s en scintillant, puis muet 0,6 à 3,2 s. La
    poussière autour s'éclaire faiblement (140 m). Purement visuels : pas de son, pas d'effet sur le joueur,
    et pas les mêmes pour deux joueurs.
  - *Coût* (RTX 4080, 1600×900, mur de 40 km posé devant la caméra) : 111 images par seconde à 6 km, 104 à
    9 km d'altitude, 109 à 60 km, 93 de nuit à 2,2 km ; 120 sans mur.
  - *Limites* : le mur est dessiné après la brume du jeu, donc il n'est pas voilé par elle alors que le
    terrain à la même distance l'est ; de très haut la traîne se voit peu ; les tourbillons restent en
    coquilles ; la carte du sol est au niveau 256 (un point tous les 700 m environ), le pied du mur ne suit
    pas les petits reliefs.
  - Captures : `meteo_mur_jour.png`, `_devant`, `_proche`, `_dedans`, `_eclair`, `_naissance`, `_fin`,
    `_altitude`, `_orbite`.
- **Aller voir** (vue jeu) : touche **P**, aller devant un mur de poussière (les heures où ils tombent sont
  parcourues, le plus imposant à moins de 60 km est gardé, le joueur est posé 2,5 km devant, face à lui ;
  il arrive en 2 à 4 minutes) ; touche **T**, aller voir le plus gros tourbillon à moins de 12 km (l'heure
  passe à 13 h s'il fait nuit). Un message dit ce qu'on regarde. Captures d'un mur réel qui arrive puis
  passe sur le joueur : `meteo_mur_devant.png`, `meteo_mur_proche.png`, `meteo_mur_dedans.png`.
- Les murs tombent entre 16 h 30 et 18 h (40 minutes de vie) : plus tard il fait nuit noire et ils ne se
  voient pas. Le rapport dit « début de soirée ».
- L'horloge de la vue jeu ne retrouve midi qu'au quart d'heure près : remettre la même heure donne un autre
  instant, donc une autre météo. « Aller voir » garde l'instant exact et ne remet pas l'heure en déplaçant
  le joueur (`_place(..., keep_clock)`).
- Mesuré en vue jeu (18/11) : 114 images par seconde, 0,08 ms par relevé. Un mur réel est passé sur le
  joueur : vent de 5 à 16,6 m/s, visibilité de 999 à 2 km. Captures : `docs/nova_captures/meteo_*.png`.
- La saison : `ClimateWeather.sun_over` borne la déclinaison de l'étoile à l'inclinaison du climat. La vue jeu
  de Nova place l'étoile à 39° nord pour une planète inclinée de 15° ; sans cette borne tout l'hémisphère
  nord était en été extrême.
- Écarts connus au rapport : le seuil de vent des tourbillons est adouci (entier sous 4 m/s, nul à 7, le
  rapport dit 5) parce que les alizés du modèle sont à 5,2 m/s ; le phénomène inverse du matin (renverse
  montante) n'est pas fait ; les murs ne suivent pas les vallées, ils courent droit dans le sens de la pente.
- Aspect repris le 18/11 : un tourbillon est fait de 3 coquilles tournant chacune à sa vitesse (bord
  déchiqueté, colonne qui ploie, jupe de poussière au pied, côté soleil plus clair) ; un mur de 7 nappes
  (front bombé en son milieu, crête irrégulière qui s'abaisse aux deux bouts, volutes). La poussière prend
  la couleur du sol où le phénomène se tient, pâlie de moitié (`WeatherPhenomena.DUST_PALE`), et s'efface
  au contact du terrain. Les captures du mur et des tourbillons sont faites avec des phénomènes posés devant
  la caméra par la sonde. Reste visible : quelques arêtes de nappes sur les bords du mur. Le voile, lui,
  prend la couleur du sol sous le joueur (règle de la couche de poussière existante) : vert sur le sol par
  défaut de l'équateur.
- Pas porté, du prototype : nuages d'eau (humidité 0 sur Tarsis 3 : le rapport les exclut), forces du vent
  sur le joueur et les véhicules (côté serveur, touche à l'existant).
- **Plantage à la fermeture (exit 139)**, vu de temps en temps après des tests ou une vue jeu réussis : il
  vient de l'extension de chat vocal `addons/godot-livekit`, pas de Nova ni de la météo. Windows l'a
  enregistré dans `livekit_ffi.dll_unloaded` (la bibliothèque est déchargée alors qu'un de ses fils tourne
  encore). Mesuré le 18/11 sur `test_nova` : 1 plantage sur 12 lancements avec l'extension, 0 sur 36 sans
  (liste `.godot/extension_list.cfg` vidée le temps de l'essai, puis remise). Le travail est fini quand il
  survient : les résultats sont bons, seul le code de sortie est faux. À signaler à qui maintient l'extension.
- **Atmosphère changée le 20/10/2026** (wiki ↔ JSON) : CO2 0,5 %, N2 78,7 %, O2 19,5 % (au lieu de CO2 2 %).
  `scenes/planet/climates/tarsis_3.tres` est généré par le service météo depuis l'ancien `tarsis.json` : à
  régénérer par le service, pas à la main (effet de serre, masse molaire, donc température de surface et
  hauteur d'échelle). Rien dans le dépôt du jeu ne porte la composition.
- **Grottes** : ce que `WeatherPhenomena` dessine (murs, éclairs, tourbillons) s'efface quand l'œil passe sous
  la surface du terrain, entier jusqu'à 10 m dessous et nul à 25 m (`CAVE_FULL_M`, `CAVE_GONE_M`). La couche
  de poussière existante n'est déjà pas dessinée sous le sol (`WeatherSky`) et le son du vent est coupé par
  la roche (`PlaceWatcher.buried`). Reste : le relevé météo lui-même (vent, `dust_tau`) ne sait pas qu'on est
  dans une grotte, donc un consommateur qui le lit directement, comme la ligne « Météo ici », annonce encore
  le mur ; et dans les dix premiers mètres d'une entrée le mur reste dessiné à travers la roche.
- La direction du vent saute aux limites de bande (31,9° et 60°), comme dans le prototype.
- Le temps du jeu (`Globals.sim_time`) n'est celui du service que si les deux partent de la même époque.
