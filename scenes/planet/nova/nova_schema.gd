@tool
class_name NovaSchema
## Every setting Nova knows, with its type, default, bounds and help text.
##
## A setting is addressed by a flat key ("ground/tile_m", "scatter/s2/density") so a profile file stores
## only the keys it overrides, and two people editing different settings never touch the same line.
## The dock builds its widgets from this table; the runtime reads defaults from it.

## Number of scatter layers each variant has (s1 … sN).
const SCATTER_SLOTS := 14

## Value kinds.
const T_FLOAT := "float"
const T_INT := "int"
const T_BOOL := "bool"
## A resource path to a Texture2D.
const T_TEXTURE := "texture"
## A list of resource paths to meshes or scenes (.glb, .tscn, .res, .mesh).
const T_MESHES := "meshes"
## A colour (RGB, no alpha), white = no change.
const T_COLOR := "color"
## A resource path to a Material, or to a shader (.gdshader) drawn with its defaults.
const T_MATERIAL := "material"
## One choice among named ones, stored as its number (0 = the first): the row's 8th field lists the names.
const T_ENUM := "enum"

## Settings of the whole body, stored in its "_default" file and the same for every variant:
## [key, kind, default, min, max, label, help].
const BODY := [
	["body/sea_level_m", T_FLOAT, 0.0, -12000.0, 12000.0, "Niveau de la mer (m)",
		"Altitude de la mer du corps au-dessus de son rayon. Réglée ici, elle remplace PlanetData.water_level "
		+ "pour la session (non réglée : celle de la planète). Le sol se mouille au-dessus d'elle, sur la bande "
		+ "d'humidité de chaque type de zone, aussitôt ; la surface de la mer (PlanetData.sea_surface) n'y "
		+ "passe qu'au rechargement du corps : elle est cuite dans le terrain."],
	["body/sea_material", T_MATERIAL, "", 0, 0, "Matière de la mer",
		"Matière (.tres) ou shader (.gdshader) de la surface de la mer, de près (corps avec PlanetData.sea_surface). "
		+ "Vide = celle de la planète, sinon la mer de base (sea_surface.tres). Changée sans reconstruire le "
		+ "terrain : c'est le point d'échange du banc d'essai de l'eau. Un shader doit inclure "
		+ "terrain_far_light.gdshaderinc (indices 0 à 8) pour se montrer de loin."],
	["body/sea_material_far", T_MATERIAL, "", 0, 0, "Matière de la mer de loin",
		"Matière ou shader de la mer sur les chunks vus de loin : au-delà de « Distance de la mer de loin » et sur "
		+ "la couche céleste (au-delà d'environ 200 km d'altitude, où aucune lumière Godot ne les atteint). Doit "
		+ "être opaque et s'éclairer elle-même. Vide = PlanetData.sea_material_far, sinon la mer de base "
		+ "(sea_surface.tres), jamais celle de près, qui peut être transparente."],
	["body/sea_far_distance_m", T_FLOAT, 20000.0, 0.0, 45000.0, "Distance de la mer de loin (m)",
		"Au-delà de cette distance de la caméra (le point le plus proche du chunk), la mer d'un chunk prend la "
		+ "matière de loin. Une eau transparente (réfraction) lit l'air dans la table de la perspective "
		+ "aérienne, qui s'arrête à 50 km : la garder en dessous. Elle se fond dans la mer de loin de 60 à 90 % "
		+ "de cette distance. 0 = matière de près partout sauf sur la couche céleste."],
	["body/sea_wind_mps", T_FLOAT, -1.0, -1.0, 30.0, "Vent sur la mer (m/s)",
		"Vitesse du vent qui ride la mer (pentes de Cox et Munk : reflet du soleil plus large et plus pâle "
		+ "quand le vent forcit). -1 = le vent de la météo là où est la caméra ; sinon cette vitesse, dans la "
		+ "direction de la météo. Il fait aussi les vagues (« Vagues de la mer ») et l'écume."],
	["body/sea_absorption_r", T_FLOAT, 0.35, 0.0, 5.0, "Absorption de l'eau, rouge (1/m)",
		"Part de la lumière rouge que l'eau avale par mètre (loi de Beer-Lambert). Eau de mer claire : 0,3 "
		+ "à 0,45. Plus haut = le fond disparaît plus vite, l'eau tire vers le bleu-vert."],
	["body/sea_absorption_g", T_FLOAT, 0.06, 0.0, 5.0, "Absorption de l'eau, vert (1/m)",
		"Comme le rouge, en vert. Eau claire : 0,06 ; une eau côtière chargée d'algues : 0,1 à 0,3."],
	["body/sea_absorption_b", T_FLOAT, 0.015, 0.0, 5.0, "Absorption de l'eau, bleu (1/m)",
		"Comme le rouge, en bleu. Eau claire : 0,01 à 0,02 : le bleu traverse des dizaines de mètres."],
	["body/sea_backscatter_m", T_FLOAT, 0.003, 0.0, 0.2, "Diffusion de l'eau (1/m)",
		"Lumière que l'eau renvoie vers le haut par mètre, en bleu (le vert et le rouge moins, comme une eau "
		+ "pure). C'est la couleur propre de l'eau profonde : 0,003 = bleu marine d'océan ouvert ; plus haut = "
		+ "plus claire, laiteuse."],
	["body/sea_waves", T_ENUM, 4, 0, 4, "Vagues de la mer",
		"Technique des vagues (banc d'essai, étape 3), toutes avec la même optique et le même vent. Aucune = la mer "
		+ "de l'étape 2 (rides en bruit). Gerstner = une somme de vagues calculées dans le shader, la hauteur exacte "
		+ "aussi sur le processeur (flottaison). FFT précalculée = des tuiles de vagues calculées au chargement, qui "
		+ "bouclent dans le temps (de la mémoire vidéo, rien par image). FFT GPU = les mêmes tuiles recalculées à "
		+ "chaque image par le processeur graphique (Forward+ seulement ; sinon Gerstner). Une fois par image = les vagues "
		+ "de Gerstner, exactes, leur écume et toutes les petites vagues calculées une seule fois par image autour de la "
		+ "caméra, puis lues par les pixels (Forward+ ; sinon Gerstner). Changée sans reconstruire.",
		["Aucune", "Gerstner", "FFT précalculée", "FFT GPU", "Une fois par image"]],
	["body/sea_wave_quality", T_ENUM, 1, 0, 2, "Qualité des vagues",
		"Basse / moyenne / haute : nombre de vagues en relief (24, 44, 56, et la houle), taille des tuiles FFT (précalculée 64, "
		+ "64, 128 ; GPU 64, 128, 256), finesse du maillage déplacé près de la caméra. Ce qu'une qualité ne dessine "
		+ "pas reste dans le reflet statistique : la mer garde sa brillance, elle perd du détail.",
		["Basse", "Moyenne", "Haute"]],
	["body/sea_fetch_km", T_FLOAT, 200.0, 5.0, 2000.0, "Fetch du vent (km)",
		"Distance sur laquelle le vent a soufflé sur l'eau (spectre JONSWAP) : court = mer jeune, vagues courtes et "
		+ "creuses ; long = mer formée, houle plus longue. Au-delà d'environ 500 km la mer est pleinement formée."],
	["body/sea_wave_chop", T_FLOAT, 0.8, 0.0, 1.5, "Crêtes des vagues",
		"Déplacement horizontal des vagues : 0 = vagues rondes (sinus), 0,8 = crêtes pointues et creux larges "
		+ "comme en mer. Limité pour que les crêtes ne se retournent pas."],
	["body/sea_near_mesh", T_BOOL, true, 0, 0, "Vagues en relief près de la caméra",
		"Un maillage fin autour de la caméra (2 km) que les vagues soulèvent vraiment : les crêtes cachent la mer "
		+ "derrière elles, la ligne d'horizon n'est plus plate de près. Décoché : vagues dessinées en normales "
		+ "seulement (moins cher)."],
	["body/sea_foam", T_BOOL, true, 0, 0, "Écume",
		"Moutons blancs là où les crêtes se replient (le jacobien des vagues), en écume fraîche (albédo 0,7), sur la "
		+ "part de la mer qui rend la lumière moyenne des moutons mesurée par Koepke (0,22 sur la couverture de "
		+ "Monahan) : 0,09 % de la mer à 7 m/s, 1,2 % à 15 m/s ; de loin, la même part en statistique."],
	# Ocean step 5: the shore (docs/SEA.md, Shore). Every one changed without rebuilding.
	["body/sea_shallow_waves", T_BOOL, true, 0, 0, "Vagues limitées par leur longueur d'onde",
		"En eau peu profonde, chaque vague est limitée selon sa propre longueur d'onde (spectre TMA : une vague ne "
		+ "sent le fond qu'en dessous d'environ la moitié de sa longueur ; le déferlement ne retient que celles qui le "
		+ "sentent) : les rides de quelques centimètres vivent sur 2 cm d'eau, la houle non. Décoché : l'ancien "
		+ "plafond de l'étape 4 (hauteur < 0,78 x fond pour toutes les vagues ensemble : aucune ride sur la pellicule)."],
	["body/sea_fine_ripples", T_BOOL, true, 0, 0, "Rides fines près de la caméra",
		"Rides plus courtes que la plus petite vague dessinée (12 et 3 cm, vagues de capillarité), là où un pixel les "
		+ "voit : elles prennent leur part des pentes statistiques du vent. Elles vivent sur une pellicule d'eau et "
		+ "brisent le reflet de près. Décoché : comme à l'étape 4."],
	["body/sea_sky_blur", T_BOOL, true, 0, 0, "Reflet du ciel flouté par les pentes",
		"Le ciel reflété est lu dans une table (le ciel de l'atmosphère et la poussière du vent, vus de la mer sous la "
		+ "caméra, refaite à chaque image) floutée selon les pentes que les vagues dessinées ne portent pas : une mer "
		+ "ridée ne reflète plus le ciel comme un miroir parfait, et un rayon renvoyé sous l'horizon repart au-dessus "
		+ "(la vague suivante). Moins cher que la marche du ciel par pixel. Décoché : miroir parfait (étape 4)."],
	["body/sea_shore", T_ENUM, 1, 0, 2, "Vagues du rivage",
		"Ce que font les vagues là où elles sentent le fond. Analytiques = des vagues de rivage calculées : crêtes "
		+ "le long des lignes de profondeur (réfractées vers la côte), plus lentes et plus hautes en approchant, qui "
		+ "déferlent à 0,78 x le fond et deviennent des rouleaux d'écume. Spectrales = les vagues de la mer elles-mêmes, "
		+ "grossies par le haut-fond et aiguisées, qui déferlent là où une crête dépasse le fond (sans tourner vers la "
		+ "côte ni ralentir). Aucune = l'étape 4. Il faut des vagues (« Vagues de la mer »).",
		["Aucune", "Analytiques", "Spectrales"]],
	["body/sea_swash", T_BOOL, true, 0, 0, "Jet de rive et sable mouillé",
		"La ligne d'eau monte et descend sur la plage (niveau d'infragravité et jet de chaque vague, selon la pente du "
		+ "rivage et la houle : Stockdon 2006), une lame d'eau mince avec son bord d'écume ; derrière elle le sable "
		+ "reste brillant quelques secondes puis humide jusqu'à la laisse de la mer du moment, avec de fines lignes "
		+ "d'écume au sommet de chaque jet. Remplace la bande humide fixe de la plage. Technique de près A seulement."],
	["body/sea_caustics", T_BOOL, true, 0, 0, "Caustiques sur le fond",
		"La lumière du soleil concentrée sur le fond par les vagues (réseau de lignes claires qui bouge), dans l'eau "
		+ "peu profonde, calculée à partir des mêmes vagues. Technique de près A seulement."],
	["body/sea_surf_irregular", T_BOOL, true, 0, 0, "Déferlement irrégulier",
		"Étape 6 : chaque vague du rivage a sa propre hauteur et son propre écart avec la suivante, sa crête casse par "
		+ "endroits sur sa longueur (là où elle ne déferle pas, elle continue en simple houle), et le sable n'est remué "
		+ "que derrière les fronts qui déferlent, par nappes qui dérivent (l'eau reste claire entre elles). Sur une plage "
		+ "calculée (« Plage calculée au rivage »), les vagues avancent sur sa vraie distance au rivage. Décoché : le "
		+ "rivage de l'étape 5 (rouleaux réguliers, eau trouble uniforme). Changé sans reconstruire."],
	# Ocean step 6: the beach computed in the game (ShoreProfile, docs/SEA.md, Computed beach). Baked into the
	# terrain (mesh, collision, every height): seen once the view is started again. Only on a body whose PlanetData
	# opts in (shore_profile); unset here = the planet's own values (PlanetData.shore_*).
	["body/shore_profile", T_BOOL, true, 0, 0, "Plage calculée au rivage",
		"Le sol exporté est corrigé en plage sur une bande de part et d'autre de la ligne d'eau (courbe 0 m) : vers la "
		+ "mer un profil d'équilibre de Dean (1 m de fond à 30 m environ, 2,2 m à 100 m), vers la terre un estran en "
		+ "pente jusqu'à une berme, puis une arrière-plage qui redescend doucement vers le sol exporté. La ligne d'eau "
		+ "ne bouge pas ; rien sur une côte déjà raide (falaises). Seulement sur un corps dont PlanetData.shore_profile "
		+ "est coché. Cuit dans le terrain : visible après avoir relancé la vue."],
	["body/shore_face_slope_pct", T_FLOAT, 5.0, 1.0, 15.0, "Pente de l'estran (%)",
		"Pente de la plage entre la ligne d'eau et la berme (sable fin : 3 à 7 %). C'est aussi la pente du fond juste "
		+ "sous l'eau. Cuit dans le terrain : visible après avoir relancé la vue."],
	["body/shore_berm_m", T_FLOAT, 1.8, 0.3, 4.0, "Hauteur de la berme (m)",
		"Hauteur du haut de plage (la berme, où s'arrêtent les plus hautes vagues) au-dessus de la mer calme : 1,5 à "
		+ "2 m. Cuit dans le terrain : visible après avoir relancé la vue."],
	["body/shore_back_slope_pct", T_FLOAT, 0.5, 0.0, 3.0, "Pente de l'arrière-plage (%)",
		"Derrière la berme, le sol redescend de cette pente vers la terre jusqu'à retrouver le sol exporté (0 = haut "
		+ "de plage plat). Cuit dans le terrain : visible après avoir relancé la vue."],
	["body/shore_dean_a", T_FLOAT, 0.11, 0.05, 0.25, "Profil de Dean : A (m^1/3)",
		"Raideur du fond sous l'eau, profondeur = A x distance^(2/3) : 0,10 à 0,12 pour un sable fin à moyen, plus pour "
		+ "un sable grossier (fond plus raide). Cuit dans le terrain : visible après avoir relancé la vue."],
	["body/shore_closure_m", T_FLOAT, 3.0, 0.5, 10.0, "Profondeur de raccord (m)",
		"Le profil de Dean ne descend pas plus bas que cette profondeur ; au-delà, le fond exporté reprend là où il est "
		+ "plus profond. Cuit dans le terrain : visible après avoir relancé la vue."],
	["body/shore_land_band_m", T_FLOAT, 400.0, 50.0, 2000.0, "Largeur côté terre (m)",
		"Distance de la ligne d'eau jusqu'où la plage peut modifier le sol exporté, vers la terre (fondu sur ses "
		+ "derniers 30 %). Cuit dans le terrain : visible après avoir relancé la vue."],
	["body/shore_sea_band_m", T_FLOAT, 3000.0, 100.0, 8000.0, "Largeur côté mer (m)",
		"Distance de la ligne d'eau jusqu'où le profil de Dean peut creuser le fond exporté, vers le large (fondu sur "
		+ "ses derniers 30 %). Cuit dans le terrain : visible après avoir relancé la vue."],
	["body/shore_steep_pct", T_FLOAT, 1.5, 0.3, 10.0, "Côte raide laissée telle quelle (%)",
		"Là où le sol exporté est plus raide que cette pente (falaises, côtes rocheuses), la plage n'est pas posée "
		+ "(fondu de 0,7 à 1,3 fois cette pente). Cuit dans le terrain : visible après avoir relancé la vue."],
	["body/shore_fine_mesh", T_BOOL, true, 0, 0, "Maillage plus fin au rivage",
		"Les chunks les plus fins qui tiennent la ligne d'eau sont coupés une fois de plus (11,5 m entre les sommets "
		+ "au lieu de 23 m) et leur collision a deux fois plus de sommets : l'estran et la berme ont assez de sommets "
		+ "pour se voir. Cuit dans le terrain : visible après avoir relancé la vue."],
]

## The body settings of the shore profile and the PlanetData property each one replaces for the session (NovaBody
## .shore_overrides; a key ending in "_pct" is a percentage of the property's tan).
const SHORE_KEYS := {
	"body/shore_profile": "shore_profile",
	"body/shore_face_slope_pct": "shore_face_slope",
	"body/shore_berm_m": "shore_berm_m",
	"body/shore_back_slope_pct": "shore_back_slope",
	"body/shore_dean_a": "shore_dean_a",
	"body/shore_closure_m": "shore_closure_m",
	"body/shore_land_band_m": "shore_land_band_m",
	"body/shore_sea_band_m": "shore_sea_band_m",
	"body/shore_steep_pct": "shore_steep_slope",
	"body/shore_fine_mesh": "shore_fine_mesh",
}

## Ground settings: [key, kind, default, min, max, label, help].
const GROUND := [
	["ground/albedo_texture", T_TEXTURE, "", 0, 0, "Texture d'albédo",
		"Texture de couleur multipliée à la teinte de la roche (rocks.json). Vide = aucune."],
	["ground/normal_texture", T_TEXTURE, "", 0, 0, "Normal map",
		"Normal map du sol (OpenGL, Y vers le haut). Vide = aucune."],
	["ground/orh_texture", T_TEXTURE, "", 0, 0, "Occlusion, rugosité, hauteur",
		"Une image, trois cartes : rouge = occlusion (ombre des creux), vert = rugosité (mat ou brillant, "
		+ "point par point), bleu = hauteur (les creux que la seconde matière remplit). Vide = aucune."],
	["ground/tile_m", T_FLOAT, 8.0, 0.5, 200.0, "Taille d'un motif (m)",
		"Taille au sol d'une répétition de la texture, en mètres. Plus grand = motif plus large."],
	["ground/detail_tile_m", T_FLOAT, 0.0, 0.0, 50.0, "Motif fin de près (m)",
		"Près de la caméra, la même texture relue avec ce motif plus petit : le grain aux pieds du joueur. "
		+ "Le grand motif reste pour la vue lointaine, où un petit se répéterait. 0 = aucun. "
		+ "Les objets posés (roches) utilisent ce motif."],
	["ground/texture_strength", T_FLOAT, 0.8, 0.0, 1.0, "Force de la texture",
		"0 = la teinte de la roche seule ; 1 = la texture module pleinement la teinte."],
	["ground/texture_gain", T_FLOAT, 1.6, 0.0, 4.0, "Gain de la texture",
		"Multiplie la texture avant de l'appliquer : remonte une texture sombre, baisse une claire."],
	["ground/texture_contrast", T_FLOAT, 1.0, 0.0, 3.0, "Contraste de la texture",
		"Écarte chaque point de la texture de sa couleur moyenne (seconde et troisième matières comprises) : "
		+ "au-dessus de 1 les pierres et leurs joints se détachent, même en plein soleil où le relief seul les "
		+ "dessinait ; le sol ne s'éclaircit ni ne s'assombrit dans l'ensemble. 1 = la texture telle quelle."],
	["ground/normal_strength", T_FLOAT, 1.0, 0.0, 4.0, "Force du relief",
		"Intensité de la normal map. 0 = sol lisse sous la lumière."],
	["ground/roughness", T_FLOAT, 0.85, 0.0, 1.0, "Rugosité",
		"0 = sol brillant (reflets nets) ; 1 = sol mat."],
	["ground/roughness_offset", T_FLOAT, 0.0, -1.0, 1.0, "Écart de rugosité",
		"Ajouté à la rugosité de la matière principale (après sa carte et « Rugosité ») : positif = plus mate, "
		+ "négatif = plus brillante. 0 = la sienne. Un sable sec est mat (0,9 et plus)."],
	["ground/tint", T_COLOR, Color(1.0, 1.0, 1.0), 0, 0, "Teinte de la matière",
		"Couleur multipliée à la matière principale. Blanc = aucune. Avec « Couleur propre » à 1, c'est la "
		+ "couleur même du sol (la texture n'apporte que ses clairs et ses sombres)."],
	["ground/own_color", T_FLOAT, 0.0, 0.0, 1.0, "Couleur propre",
		"0 = la couleur vient de la roche de la zone (rocks.json), multipliée par les teintes de ce sol ; "
		+ "1 = la roche ne compte plus, les teintes de ce sol sont sa couleur. Un sable pâle reste pâle "
		+ "quelle que soit la roche ; la luminosité finale passe encore par albedo_multiplier (0,4)."],
	["ground/night_share", T_FLOAT, 0.0, 0.0, 1.0, "Couleur du soir : force",
		"Une pierre caméléon (corindon au chrome et au vanadium) change de couleur quand la lumière rougit : 0 = la "
		+ "même du matin au soir, 1 = les teintes ci-dessous quand l'étoile se couche, et toute la nuit."],
	["ground/night_glow", T_FLOAT, 0.0, 0.0, 1.0, "Lueur de nuit",
		"La lumière que ce sol rend de lui-même la nuit, dans ses couleurs du soir (le chrome du corindon). 0 = aucune. "
		+ "Sous la mer de poussière la nuit est noire : 0,1 laisse deviner le sol, 0,3 l'éclaire franchement."],
	["ground/night_tint", T_COLOR, Color(1.0, 1.0, 1.0), 0, 0, "Couleur du soir : matière",
		"Remplace la « Teinte de la matière » le soir et la nuit (voir la force ci-dessus)."],
	["ground/layer2_night_tint", T_COLOR, Color(1.0, 1.0, 1.0), 0, 0, "Couleur du soir : seconde matière",
		"Remplace la teinte de la seconde matière le soir et la nuit."],
	["ground/layer3_night_tint", T_COLOR, Color(1.0, 1.0, 1.0), 0, 0, "Couleur du soir : troisième matière",
		"Remplace la teinte de la troisième matière le soir et la nuit."],
	["ground/far_color", T_COLOR, Color(0.0, 0.0, 0.0), 0, 0, "Couleur vue d'orbite",
		"Un morceau de terrain ne porte que quatre sols : vu d'orbite, où il est immense, un cinquième n'a plus que la "
		+ "couleur de son milieu. Celle-ci la remplace, pour qu'il se fonde dans ses voisins. Noir = celle du milieu. "
		+ "Demande un relief (min < max). Cuit dans le terrain : visible après avoir relancé la vue."],
	["ground/transition_m", T_FLOAT, 150.0, 0.0, 4000.0, "Largeur des transitions (m)",
		"Distance sur laquelle ce sol se mêle à ses voisins, de part et d'autre de la frontière, et sur "
		+ "laquelle ses rochers débordent chez eux. 0 = au plus net que permet le maillage. "
		+ "Cuit dans le terrain : visible après avoir relancé la vue."],
	["ground/blend_sharpness", T_FLOAT, 2.5, 1.0, 16.0, "Netteté des transitions",
		"Dans la bande de transition : 1 = fondu en voile, 16 = plaques bien découpées de chaque sol."],
	["ground/macro_strength", T_FLOAT, 0.0, 0.0, 1.0, "Variation à grande échelle",
		"Taches plus claires et plus sombres qui cassent l'uniformité vue de loin."],
	["ground/macro_size_m", T_FLOAT, 400.0, 10.0, 5000.0, "Taille des taches (m)",
		"Taille des taches de la variation à grande échelle, en mètres."],
	["ground/hex_tiling", T_BOOL, false, 0, 0, "Tuilage hexagonal",
		"Les textures du sol (les trois matières) sont décalées au hasard dans chaque maille d'un pavage et "
		+ "fondues aux bords, en suivant leur hauteur : plus de répétition visible, sans flou. Remplace "
		+ "l'anti-répétition. Garder un grand motif (15 à 25 m) pour les grandes formes vues de loin et "
		+ "un motif fin de près (3 m) pour le détail aux pieds."],
	["ground/ripples", T_FLOAT, 0.0, 0.0, 1.0, "Rides de vent",
		"Pour un sable : la première matière (son vent souffle vers le bas de l'image) est posée à plat dans le sens du "
		+ "vent de la latitude, à trois tailles à la fois : le « Motif fin de près », la « Taille d'un motif », et de "
		+ "loin huit fois cette taille. 0 = la pose ordinaire, 1 = des rides franches."],
	["ground/overcast_shade", T_FLOAT, 0.0, 0.0, 1.0, "Modelé sous la mer de poussière",
		"Sous la mer de poussière rien ne fait d'ombre et la lumière vient de partout : les pentes tournées vers "
		+ "l'étoile sont éclaircies, les autres assombries. 0 = aucun modelé. Sans effet au soleil."],
	["ground/parallax_cm", T_FLOAT, 0.0, 0.0, 40.0, "Relief simulé de près (cm)",
		"Profondeur du relief que la texture simule près de la caméra (parallaxe en escalier, jusqu'à 30 m) : "
		+ "pierres et fissures se masquent quand on bouge. 0 = aucun. Demande l'image occlusion / rugosité / "
		+ "hauteur. Au-delà de 10 cm les objets posés semblent flotter ; la silhouette du sol reste plate."],
	["ground/anti_tiling", T_FLOAT, 0.5, 0.0, 1.0, "Anti-répétition",
		"Mélange une seconde lecture tournée de la texture pour cacher la grille du motif."],
	["ground/layer2_share", T_FLOAT, 0.0, 0.0, 1.0, "Seconde matière : part du sol",
		"Part du sol couverte par la seconde matière (sable, poussière…), par plages. 0 = aucune."],
	["ground/layer2_patch_m", T_FLOAT, 60.0, 2.0, 2000.0, "Seconde matière : taille des plages (m)",
		"Taille des plages de la seconde matière. Elle remplit d'abord les creux de la première."],
	["ground/layer2_soft", T_FLOAT, 0.07, 0.02, 0.5, "Seconde matière : fondu du bord",
		"Largeur du bord des plages : 0,07 = un bord net, 0,3 et plus = la matière se mêle peu à peu à la première."],
	["ground/layer2_albedo", T_TEXTURE, "", 0, 0, "Seconde matière : albédo",
		"Texture de couleur de la seconde matière, teintée comme la première par la roche. Vide = aucune."],
	["ground/layer2_normal", T_TEXTURE, "", 0, 0, "Seconde matière : normal map",
		"Normal map de la seconde matière. Vide = aucune."],
	["ground/layer2_orh", T_TEXTURE, "", 0, 0, "Seconde matière : occlusion, rugosité, hauteur",
		"Même image à trois cartes pour la seconde matière. Vide = aucune."],
	["ground/layer2_tile_m", T_FLOAT, 6.0, 0.5, 200.0, "Seconde matière : taille d'un motif (m)",
		"Taille au sol d'une répétition de la seconde texture."],
	["ground/layer2_gain", T_FLOAT, 1.6, 0.0, 4.0, "Seconde matière : gain",
		"Multiplie la seconde texture : plus clair ou plus sombre que la première."],
	["ground/layer2_tint", T_COLOR, Color(1.0, 1.0, 1.0), 0, 0, "Seconde matière : teinte",
		"Couleur multipliée à la seconde matière (par exemple plus brune pour un sable humide). Blanc = aucune."],
	["ground/layer2_roughness", T_FLOAT, 0.0, -1.0, 1.0, "Seconde matière : écart de rugosité",
		"Ajouté à la rugosité de la seconde matière : négatif = plus brillante, positif = plus mate. 0 = la sienne."],
	["ground/layer2_wet_bias", T_FLOAT, 0.0, 0.0, 1.0, "Seconde matière : suit l'humidité",
		"0 = ses plages sont placées par le bruit seul ; 1 = elle couvre d'abord le sol mouillé (le bas de la "
		+ "bande d'humidité), avec un bord bruité. Sa part du sol règle jusqu'où elle monte."],
	["ground/layer3_share", T_FLOAT, 0.0, 0.0, 1.0, "Troisième matière : part du sol",
		"Part du sol couverte par une troisième matière (graviers, poussière…), par plages, par-dessus les "
		+ "deux premières. 0 = aucune."],
	["ground/layer3_patch_m", T_FLOAT, 15.0, 2.0, 2000.0, "Troisième matière : taille des plages (m)",
		"Taille des plages de la troisième matière."],
	["ground/layer3_albedo", T_TEXTURE, "", 0, 0, "Troisième matière : albédo",
		"Texture de la troisième matière, teintée par la roche comme les autres."],
	["ground/layer3_normal", T_TEXTURE, "", 0, 0, "Troisième matière : normal map",
		"Relief fin de la troisième matière. Vide = celui de la première."],
	["ground/layer3_orh", T_TEXTURE, "", 0, 0, "Troisième matière : occlusion, rugosité, hauteur",
		"Même image à trois cartes pour la troisième matière. Vide = aucune."],
	["ground/layer3_tile_m", T_FLOAT, 4.0, 0.5, 200.0, "Troisième matière : taille d'un motif (m)",
		"Taille au sol d'une répétition de la troisième texture."],
	["ground/layer3_gain", T_FLOAT, 1.6, 0.0, 4.0, "Troisième matière : gain",
		"Multiplie la troisième texture : plus clair ou plus sombre que les autres."],
	["ground/layer3_tint", T_COLOR, Color(1.0, 1.0, 1.0), 0, 0, "Troisième matière : teinte",
		"Couleur multipliée à la troisième matière. Blanc = aucune."],
	["ground/layer3_roughness", T_FLOAT, 0.0, -1.0, 1.0, "Troisième matière : écart de rugosité",
		"Ajouté à la rugosité de la troisième matière : négatif = plus brillante, positif = plus mate."],
	["ground/grain_strength", T_FLOAT, 0.0, 0.0, 2.0, "Grain fin : force",
		"Un grain de quelques millimètres (une texture commune à tous les sols, tools/nova/make_grain_texture.py) "
		+ "posé sur le sol près de la caméra : son relief et ses grains clairs et sombres, plein jusqu'à 20 fois "
		+ "la taille de son motif, disparu à 75 fois (4 m et 15 m pour 20 cm). 0 = aucun."],
	["ground/grain_tile_cm", T_FLOAT, 20.0, 5.0, 100.0, "Grain fin : taille du motif (cm)",
		"Taille au sol d'une répétition du grain. 20 cm = grains d'environ 1,2 mm et quelques gros grains de "
		+ "5 mm. Arrondie pour que le motif se referme tous les 16 m."],
	["ground/sparkle_strength", T_FLOAT, 0.0, 0.0, 1.0, "Scintillement : force",
		"Quelques grains font miroir et renvoient le soleil quand l'œil, le grain et le soleil s'alignent : "
		+ "des éclats qui s'allument et s'éteignent quand on bouge, fixés au sol, éteints au-delà de 30 m. "
		+ "La lumière vient du vrai soleil (ombres comprises). 0 = aucun."],
	["ground/sparkle_density", T_FLOAT, 0.3, 0.0, 1.0, "Scintillement : densité",
		"Part des grains qui peuvent scintiller. Seule une petite partie d'entre eux brille à un instant donné."],
	["ground/slab_m", T_FLOAT, 0.0, 0.0, 120.0, "Dalles : taille (m)",
		"Le sol en grandes dalles polygonales (cellules fixes sur la planète), chacune d'une teinte assez unie "
		+ "tirée des trois teintes du sol (la sienne, celles des matériaux 2 et 3) et d'un bordeaux, séparées "
		+ "par des joints fins et sombres. Taille moyenne d'une dalle. 0 = pas de dalles."],
	["ground/slab_joint_m", T_FLOAT, 0.35, 0.05, 3.0, "Dalles : largeur des joints (m)",
		"Largeur des joints sombres entre les dalles."],
	["ground/slab_vein", T_FLOAT, 0.0, 0.0, 1.0, "Dalles : veines",
		"Fines veines blanches qui traversent les dalles. 0 = aucune."],
	["ground/slab_gloss", T_FLOAT, 0.0, 0.0, 1.0, "Dalles : satiné",
		"Surface des dalles légèrement satinée (rugosité abaissée). 0 = celle du sol."],
	["ground/shore_slab_m", T_FLOAT, 0.0, 0.0, 120.0, "Falaise de rive : taille des dalles (m)",
		"Près d'une falaise de rive (Dying Cliffs), le dessus du plateau en dalles de roche : taille moyenne d'une "
		+ "dalle. Seulement dans la bande proche de la lèvre (ShoreSlabBand), fondue ensuite vers le sol habituel. "
		+ "0 = pas de dalles au bord des falaises."],
	["ground/shore_slab_joint_m", T_FLOAT, 0.35, 0.05, 3.0, "Falaise de rive : joints des dalles (m)",
		"Largeur des joints sombres entre les dalles du bord de falaise."],
	["ground/shore_slab_vein", T_FLOAT, 0.0, 0.0, 1.0, "Falaise de rive : veines des dalles",
		"Fines veines blanches qui traversent les dalles du bord de falaise. 0 = aucune."],
	["ground/shore_slab_gloss", T_FLOAT, 0.0, 0.0, 1.0, "Falaise de rive : satiné des dalles",
		"Surface des dalles du bord de falaise légèrement satinée. 0 = celle du sol."],
	["ground/shore_slab_tint1", T_COLOR, Color(1.0, 1.0, 1.0), 0, 0, "Falaise de rive : teinte 1 des dalles",
		"Première teinte des dalles du bord de falaise sur une roche blanche, c'est leur couleur même. Sur une autre "
		+ "roche, elle est tirée vers la teinte de la roche (« teinte de la roche » ci-dessous)."],
	["ground/shore_slab_tint2", T_COLOR, Color(1.0, 1.0, 1.0), 0, 0, "Falaise de rive : teinte 2 des dalles",
		"Deuxième teinte des dalles du bord de falaise (comme la première)."],
	["ground/shore_slab_tint3", T_COLOR, Color(1.0, 1.0, 1.0), 0, 0, "Falaise de rive : teinte 3 des dalles",
		"Troisième teinte des dalles du bord de falaise (comme la première)."],
	["ground/shore_rock_hue", T_FLOAT, 0.6, 0.0, 1.0, "Falaise de rive : teinte de la roche",
		"Combien la couleur de la roche du plateau (rocks.json) tire les teintes des dalles et de la paroi : 0 = les "
		+ "mêmes partout, 1 = toute la teinte de la roche. Une roche blanche ne change rien."],
	["ground/shore_wall_rock_tint", T_FLOAT, 0.0, 0.0, 1.0, "Falaise de rive : couleur de la roche dans la paroi",
		"En plus de la « teinte de la roche », les quatre teintes de la paroi (rose, bordeaux, vert, ocre) sont "
		+ "mêlées à la couleur même de la roche du plateau, à leur clarté : 0 = rien, 1 = la paroi toute de la couleur "
		+ "de la roche. Une roche blanche ne change rien."],
	["ground/corundum", T_BOOL, false, 0, 0, "Corindon : roche translucide",
		"Le sol est la roche du plateau elle-même (corundum_rock.gdshaderinc), aux deux couleurs de rocks.json : dessus "
		+ "poli et veiné, parois des canaux en piliers, fond de canal poussiéreux. Les textures de ce sol ne servent plus."],
	["ground/corundum_gloss", T_FLOAT, 0.7, 0.0, 1.0, "Corindon : brillance",
		"0 = pierre mate, 1 = pierre polie qui accroche le soleil."],
	["ground/corundum_vein", T_FLOAT, 0.8, 0.0, 1.0, "Corindon : veines dorées",
		"Poussière dorée dans les fissures refermées de la roche. 0 = aucune."],
	["ground/corundum_clarity", T_FLOAT, 0.8, 0.0, 1.0, "Corindon : limpidité",
		"Combien l'œil voit de plans clairs et sombres sous la surface. 0 = roche opaque."],
	["ground/wet_band_m", T_FLOAT, 0.0, 0.0, 200.0, "Humidité : hauteur de la bande (m)",
		"Au-dessus du niveau de la mer du corps (réglage du corps), hauteur sur laquelle le sol passe de trempé "
		+ "à sec : plus sombre, plus saturé et plus brillant en bas. 0 = jamais mouillé."],
	["ground/wet_darkening", T_FLOAT, 0.65, 0.2, 1.0, "Humidité : clarté trempée",
		"Part de la clarté que garde le sol trempé (un sable mouillé renvoie 0,6 à 0,7 de la lumière du sec)."],
	["ground/wet_roughness", T_FLOAT, 0.3, 0.02, 1.0, "Humidité : rugosité trempée",
		"Rugosité du sol trempé, au bas de la bande : l'eau entre les grains le rend lisse et brillant."],
	["ground/relief_min_m", T_FLOAT, 0.0, -20.0, 0.0, "Relief : creux (m)",
		"Le sol ondule entre ce creux et la bosse ci-dessous (vrai relief : maillage et collision). "
		+ "Aplani sur les routes, nivelé sous les bâtiments. Creux = bosse = 0 : le relief du biome. "
		+ "Pris en compte au rechargement du corps."],
	["ground/relief_max_m", T_FLOAT, 0.0, 0.0, 20.0, "Relief : bosse (m)",
		"Hauteur des bosses au-dessus du sol exporté."],
	["ground/relief_wavelength_m", T_FLOAT, 0.0, 0.0, 2000.0, "Relief : taille des ondulations (m)",
		"Distance d'une bosse à la suivante. 0 = celle du biome. Il faut au moins deux sommets du maillage "
		+ "par demi-ondulation : sur Tarsis 3 (un sommet tous les 25 m au plus fin, "
		+ "50 puis 100 m en s'éloignant), 200 m et plus pour que le relief tienne au loin."],
]

## Scatter settings of ONE layer, keys relative to "scatter/sN/": [key, kind, default, min, max, label, help].
const SCATTER := [
	["enabled", T_BOOL, false, 0, 0, "Activée", "Pose cette couche sur la variante."],
	["meshes", T_MESHES, [], 0, 0, "Objets",
		"Modèles posés (.glb, .tscn, .res). Chaque objet est choisi au hasard (déterministe) par cellule."],
	["cell_m", T_FLOAT, 6.0, 0.5, 500.0, "Espacement (m)",
		"Taille d'une cellule de la grille : au plus un objet par cellule. Arrondi à la grille de la planète."],
	["density", T_FLOAT, 0.3, 0.0, 1.0, "Densité",
		"Probabilité qu'une cellule porte un objet. 1 = une par cellule."],
	["scale_min", T_FLOAT, 0.6, 0.05, 50.0, "Échelle min", "Plus petite échelle tirée."],
	["scale_max", T_FLOAT, 1.4, 0.05, 50.0, "Échelle max", "Plus grande échelle tirée."],
	["sink", T_FLOAT, 0.15, 0.0, 1.0, "Enfoncement",
		"Part de la hauteur de l'objet enfoncée dans le sol, pour qu'il ne flotte pas sur une pente."],
	["align", T_FLOAT, 0.6, 0.0, 1.0, "Alignement sur le sol",
		"0 = droit (vertical de la planète) ; 1 = couché sur la pente du sol."],
	["wind_align", T_FLOAT, 0.0, 0.0, 1.0, "Orientation au vent",
		"0 = chaque objet est tourné au hasard. 1 = l'avant du modèle (son axe +X) pointe là où souffle le vent "
		+ "dominant du lieu (alizés, vents d'ouest, vents polaires selon la latitude : NovaWind) ; entre les deux, "
		+ "l'objet s'en écarte d'autant plus. Pour les dunes, les traînées de sable, les pierres taillées par le vent."],
	["regular", T_FLOAT, 0.0, 0.0, 1.0, "Régularité de l'espacement",
		"0 = l'objet est posé n'importe où dans sa cellule (deux voisins peuvent se toucher). 1 = au milieu de sa "
		+ "cellule : les objets sont espacés régulièrement de l'« Espacement » et ne se chevauchent pas s'ils sont "
		+ "plus petits que lui. Pour un champ de dunes, des rangées de cultures, des dalles."],
	["max_slope_deg", T_FLOAT, 35.0, 0.0, 90.0, "Pente max (°)",
		"Pas d'objet sur une pente plus raide que cet angle."],
	["min_slope_deg", T_FLOAT, 0.0, 0.0, 90.0, "Pente min (°)",
		"0 = pas de minimum. Sinon la couche est faite de morceaux de falaise : posés seulement sur les parois d'un massif "
		+ "plus raides que cet angle, couchés contre la roche (l'avant du modèle, +X, vers le haut de la pente). "
		+ "À régler avec « Où » = Massif."],
	["shore_min_m", T_FLOAT, 0.0, 0.0, 20000.0, "Distance min à la mer (m)",
		"0 = sans minimum. Sinon rien n'est posé plus près de l'eau que cette distance (ni dans l'eau). Seulement sur un "
		+ "corps qui a une plage calculée (PlanetData.shore_profile)."],
	["shore_max_m", T_FLOAT, 0.0, 0.0, 20000.0, "Distance max à la mer (m)",
		"0 = sans maximum. Sinon rien n'est posé plus loin dans les terres : laisse de mer, plantes de haut de plage."],
	["bank_min_m", T_FLOAT, 0.0, -200.0, 500.0, "Distance min à une rivière (m)",
		"Avec « Distance max à une rivière » : à partir de combien de mètres du bord de l'eau la couche est posée. "
		+ "Sous 0 = dans le lit (gros blocs, galets)."],
	["bank_max_m", T_FLOAT, 0.0, -200.0, 500.0, "Distance max à une rivière (m)",
		"0 = la couche n'a rien à voir avec les rivières (elle n'est alors jamais posée dans l'eau). Sinon elle n'est posée "
		+ "que le long des rivières, jusqu'à cette distance du bord. Réglée dans « Sol hors zone », elle vaut pour toutes "
		+ "les rivières du corps, quel que soit le biome traversé."],
	["bank_coarse", T_FLOAT, 0.0, -1.0, 3.0, "Rives de galets ou de limon",
		"0 = toutes les rives. Au-dessus = seulement les rives au moins aussi caillouteuses (0,3 rivière large et lente, "
		+ "1 torrent). Sous 0 = seulement les rives de limon, au plus aussi caillouteuses que cette valeur sans son signe. "
		+ "2 = seulement les rives des marais, 3 = seulement celles des lacs, où aucune autre couche de rive ne pousse."],
	["bank_face_m", T_FLOAT, 0.0, -1.0, 10.0, "Face à l'eau d'un marais (m)",
		"0 = l'objet reste où il est tiré, tourné au hasard, posé sur le sol ; sous 0 = de même, mais il flotte sur l'eau. "
		+ "Au-dessus, il glisse jusqu'à cette distance de l'eau, à la hauteur de la rive, "
		+ "son avant (+X) tourné vers l'eau : les racines et les arbres modelés sur la rive (1,2 m pour ceux de Tarsis IV)."],
	["clump_m", T_FLOAT, 0.0, 0.0, 5000.0, "Taille des amas (m)",
		"0 = semis uniforme. Sinon les objets se regroupent en amas de cette taille, séparés par du sol dégagé."],
	["clump_share", T_FLOAT, 0.35, 0.05, 1.0, "Part du sol en amas",
		"Part du terrain couverte par les amas. Petit = quelques amas isolés ; 1 = partout."],
	["spill_m", T_FLOAT, 0.0, 0.0, 5000.0, "Débord sur les voisins (m)",
		"0 = la couche s'éclaircit à la lisière sur la largeur de transition du sol. Sinon elle s'éclaircit sur cette largeur-là, plus "
		+ "loin chez les voisins : les arbres épars entre une forêt et une prairie."],
	["clump_of", T_INT, 0, 0, 12, "Mêmes amas que la couche",
		"0 = ses propres amas. Sinon le numéro d'une autre couche de la variante : celle-ci suit ses amas et ses clairières "
		+ "(même « Taille des amas » et même « Part du sol » à régler). Pour les étages d'une même forêt."],
	["like_ground", T_BOOL, true, 0, 0, "Teinte de la roche",
		"L'objet prend la couleur de la roche de sa zone : un modèle sans texture porte aussi celles du sol, "
		+ "un modèle texturé (roche scannée ou sculptée) garde les siennes. Décoche pour ne rien changer au modèle."],
	["own_texture", T_FLOAT, 1.0, 0.0, 1.0, "Part de la texture du modèle",
		"Le grain fin d'un modèle texturé vient de la texture de roche du sol, posée par position (nette à "
		+ "toute taille). Sa propre couleur ne fait que la moduler : 1 = entièrement (roche scannée), "
		+ "0 = pas du tout (son relief et ses creux restent)."],
	["view_m", T_FLOAT, 0.0, 0.0, 20000.0, "Distance de vue (m)",
		"Au-delà, la couche n'est ni posée ni dessinée. 0 = automatique (120 fois la taille de l'objet). "
		+ "Une valeur courte permet une couche dense de petits débris autour du joueur."],
	["solid", T_BOOL, true, 0, 0, "Arrête joueurs et véhicules",
		"Les gros objets de la couche (1 m de long, 0,5 m de haut au moins) sont solides. Décoche pour un tapis de petites "
		+ "pierres : on marche et on roule alors sur le sol qu'il recouvre."],
	["site", T_ENUM, 0, 0, 17, "Où",
		"Partout = la couche est posée sur toute la variante, fonds de canyon compris. Sinon elle n'est posée que dans "
		+ "ce relief, ou dans une de ses zones : Canyon = tout son fond (talus, replats, lit) ; pied des parois = "
		+ "cônes d'éboulis, talus, replats et bord du lit contre les parois (blocs tombés, sable) ; milieu du lit = "
		+ "le fond loin des parois (galets, boue séchée). Réglée dans « Sol hors zone », une couche de relief "
		+ "vaut pour tout le corps, quel que soit le biome traversé. Hors des canyons = la couche du biome n'est "
		+ "pas posée dans les canyons qui le traversent (leurs propres couches y sont). Massif = sous un massif Dying "
		+ "Mountain (rien n'y paraît, sa roche le recouvre) ; Massif : pied des parois = la bande où le massif sort "
		+ "de la plaine (gros blocs, éboulis) ; pentes et arêtes = posée sur la roche du massif, sur ses pentes ou sur "
		+ "ses arêtes et sommets. Canal du plateau = les canaux du corindon : pied des parois (leur talus de pierres) ou "
		+ "milieu du fond. Kopje = les tertres rocheux d'une plaine sèche (savane, steppe) ; sommet = leur dos. "
		+ "Partout, et sur les massifs = les arbres du pays montent sur leurs pentes, jusqu'à la limite des arbres. "
		+ "Éboulis = les pierres tombées au pied des parois d'un massif (Tarsis IV). Pitons = les tours de calcaire d'un massif "
		+ "de collines boisées, avec leurs plantes. Liste : nova_sites.gd.",
		["Partout", "Canyon", "Canyon : pied des parois", "Canyon : milieu du lit", "Hors des canyons", "Massif",
				"Massif : pied des parois", "Massif : pentes", "Massif : arêtes et sommets", "Canal du plateau",
				"Canal du plateau : pied des parois", "Canal du plateau : milieu du fond",
				"Plateau : passages entre les grands blocs", "Kopje", "Kopje : sommet", "Partout, et sur les massifs",
				"Massif : éboulis sous les parois", "Massif : pitons de calcaire"]],
	["seed", T_INT, 0, 0, 999999, "Graine",
		"Change la disposition sans changer la densité. Même graine = mêmes positions pour tous."],
]


## "scatter/s2/density" from slot 2 and "density".
static func scatter_key(slot: int, field: String) -> String:
	return "scatter/s%d/%s" % [slot, field]


## The grass (GrassField): true blades drawn round the camera by the graphics card, on every kind of zone that turns it on.
## Changed without rebuilding the terrain.
const GRASS := [
	["grass/enabled", T_BOOL, false, 0, 0, "Herbe",
		"De vrais brins d'herbe autour de la caméra, calculés à chaque image par la carte graphique (rien en mémoire, rien sur le "
		+ "réseau : la même prairie pour tous les joueurs). Il faut Forward+."],
	["grass/height_m", T_FLOAT, 0.7, 0.05, 2.5, "Hauteur (m)", "Hauteur des plus grands brins, sans les épis."],
	["grass/spread", T_FLOAT, 0.45, 0.0, 0.95, "Écart de hauteur", "0 = une pelouse tondue ; plus haut = des brins de toutes les tailles."],
	["grass/width_mm", T_FLOAT, 7.0, 1.0, 40.0, "Largeur d'un brin (mm)", "Herbe fine de savane : 5 à 7 ; prairie grasse : 8 à 12."],
	["grass/density", T_FLOAT, 0.9, 0.0, 1.0, "Densité", "Part des 500 places par mètre carré qui portent un brin. Moins = moins cher."],
	["grass/tufts", T_FLOAT, 0.6, 0.0, 1.0, "Touffes",
		"0 = un tapis égal ; 0,9 = des touffes, chacune sa hauteur et sa pose ; 1 = des mottes séparées, comme en steppe."],
	["grass/bare", T_FLOAT, 0.2, 0.0, 1.0, "Sol nu", "Part du sol laissée nue, par taches."],
	["grass/patch_m", T_FLOAT, 12.0, 1.0, 200.0, "Taille des taches (m)", "Taille des endroits drus et des endroits maigres ou nus."],
	["grass/lean_deg", T_FLOAT, 28.0, 0.0, 85.0, "Pose penchée (°)", "De combien un brin retombe sans vent."],
	["grass/stiffness", T_FLOAT, 1.0, 0.3, 5.0, "Raideur", "Plus haut = le vent la plie moins."],
	["grass/dry", T_FLOAT, 0.3, 0.0, 1.0, "Part d'herbe sèche", "Brins et touffes secs, et pointes sèches des brins verts."],
	["grass/ears", T_FLOAT, 0.03, 0.0, 0.5, "Épis", "Part des brins qui sont une tige avec son épi."],
	["grass/flowers", T_FLOAT, 0.0, 0.0, 0.5, "Fleurs", "Part des brins qui sont une fleur (par plages)."],
	["grass/clear_of", T_INT, 0, 0, 12, "Clairières de la couche",
		"0 = l'herbe pousse partout. Sinon le numéro d'une couche d'objets en amas de la même zone (les arbres) : l'herbe est drue "
		+ "dans ses clairières et rare sous elle."],
	["grass/under_trees", T_FLOAT, 0.12, 0.0, 1.0, "Herbe sous les arbres",
		"Avec « Clairières de la couche » : part de l'herbe qui reste sous les arbres."],
	["grass/sea_m", T_FLOAT, 1.5, -100.0, 500.0, "Au-dessus de la mer (m)", "Pas d'herbe plus bas que cette hauteur au-dessus de la mer."],
	["grass/shore_min_m", T_FLOAT, 0.0, 0.0, 5000.0, "Distance min à la mer (m)", "Pas d'herbe plus près du rivage. 0 = pas de limite."],
	["grass/shore_max_m", T_FLOAT, 0.0, 0.0, 20000.0, "Distance max à la mer (m)",
		"Pas d'herbe plus loin du rivage : une herbe de dune. Le sol garde alors son sable entre les touffes. 0 = pas de limite."],
	["grass/root_color", T_COLOR, Color(0.24, 0.27, 0.10), 0, 0, "Couleur du pied", "Couleur des brins près du sol."],
	["grass/tip_color", T_COLOR, Color(0.46, 0.55, 0.21), 0, 0, "Couleur des pointes", "Couleur des brins vers le haut."],
	["grass/dry_color", T_COLOR, Color(0.70, 0.60, 0.34), 0, 0, "Couleur sèche", "Couleur des brins secs et des pointes sèches."],
	["grass/ear_color", T_COLOR, Color(0.74, 0.65, 0.42), 0, 0, "Couleur des épis", "Couleur des épis."],
	["grass/flower_color", T_COLOR, Color(0.9, 0.85, 0.95), 0, 0, "Couleur des fleurs", "Couleur des pétales."],
	["grass/through", T_FLOAT, 0.55, 0.0, 1.0, "Lumière à travers",
		"Lumière que les brins laissent passer : l'herbe qui s'allume à contre-jour."],
	["grass/gloss", T_FLOAT, 0.5, 0.0, 1.0, "Brillance", "Reflet du soleil sur les brins."],
]


## The schema row of [param key] ([key, kind, default, min, max, label, help]), or [] when unknown.
static func field(key: String) -> Array:
	for f: Array in GROUND:
		if f[0] == key:
			return f
	for f: Array in BODY:
		if f[0] == key:
			return f
	for f: Array in GRASS:
		if f[0] == key:
			return f
	if key.begins_with("scatter/s"):
		var rest := key.substr(len("scatter/s"))
		var slash := rest.find("/")
		if slash > 0:
			var fname := rest.substr(slash + 1)
			for f: Array in SCATTER:
				if f[0] == fname:
					var row := f.duplicate()
					row[0] = key
					if fname == "seed":
						row[2] = int(rest.substr(0, slash)) * 7919
					return row
	return []


## The default value of [param key] (null when unknown). Arrays come back as copies.
static func default_of(key: String) -> Variant:
	var f := field(key)
	if f.is_empty():
		return null
	var v: Variant = f[2]
	if v is Array:
		return (v as Array).duplicate()
	return v


## [param value] coerced to the kind of [param key] and clamped to its bounds.
static func coerce(key: String, value: Variant) -> Variant:
	var f := field(key)
	if f.is_empty():
		return value
	match f[1]:
		T_FLOAT:
			return clampf(float(value), float(f[3]), float(f[4]))
		T_INT, T_ENUM:
			return clampi(int(value), int(f[3]), int(f[4]))
		T_BOOL:
			return bool(value)
		T_TEXTURE, T_MATERIAL:
			return str(value) if value != null else ""
		T_COLOR:
			return _color(value)
		T_MESHES:
			var out: Array = []
			if value is Array or value is PackedStringArray:
				for p in value:
					if str(p) != "":
						out.append(str(p))
			return out
	return value


## A colour from a Color, "#rrggbb" (or a named colour) or [r, g, b] (0..1), opaque, each channel in 0..1.
## Anything else is white.
static func _color(value: Variant) -> Color:
	var c := Color(1.0, 1.0, 1.0)
	if value is Color:
		c = value
	elif value is String or value is StringName:
		c = Color.from_string(str(value), Color(1.0, 1.0, 1.0))
	elif (value is Array or value is PackedFloat32Array or value is PackedFloat64Array) and value.size() >= 3:
		c = Color(float(value[0]), float(value[1]), float(value[2]))
	return Color(clampf(c.r, 0.0, 1.0), clampf(c.g, 0.0, 1.0), clampf(c.b, 0.0, 1.0), 1.0)
