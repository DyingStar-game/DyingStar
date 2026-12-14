// Dying Mountain rock, on the fine meshes laid over the terrain (DmFineMesh): the material of the Dying Mountain
// bench (runtime\\dying_mountain_v3\\jeu\\essai_m4\\dm_roche.gdshader), its vertex stage adapted to a mesh built in
// the planet's frame. Comments below are the bench's (French).
// Dying Mountain - matiere de roche pour le jeu (portage de la matiere v2 du banc Blender, banc/banc.py).
// Une seule matiere et un seul jeu de textures pour TOUTES les pieces, du caillou a la montagne :
//   - pas d'UV : les textures sont projetees a plat sur les trois axes et melangees selon la normale ;
//   - tuiles de taille FIXE en metres (l'echelle de la piece est compensee) ;
//   - chaque echelle s'efface avec la distance a la camera ;
//   - poussiere claire sur les replats, a bord irregulier.
// Les axes de projection restent locaux. Le depot de poussiere se mesure dans un repere commun.
shader_type spatial;
uniform float weathering : hint_range(0.0,1.0) = 1.0;

uniform float altitude_volcan = 0.0;      // 0 = montagne (aucune teinte volcanique) ; sinon hauteur nominale du volcan (m)
uniform float rayon_cratere = 1.0;        // m, autour de l'event place en (1200, -1200) dans le repere du banc

uniform sampler2D t_couleur : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D t_mineraux : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D t_bruit : filter_linear_mipmap, repeat_enable;        // trois bruits a histogramme plat
uniform vec4 tuiles = vec4(5.0, 6.7, 56.0, 224.0);                      // metres : detail A, detail B, moyen, large
uniform float moyenne = 0.03;                                           // clarte moyenne du scan (lineaire)
uniform float clarte = 0.105;                                            // clarte voulue de la roche
uniform float saturation = 0.35;
uniform vec3 poussiere : source_color = vec3(0.21, 0.19, 0.17);
// raccord au sol du JEU (essai M.5) : la poussiere prend la texture et la teinte du sol du biome, et pres de la base
// (hauteur de la piece entre pied.x et pied.y, en metres) tous les replats en sont couverts sans que la roche perce.
uniform sampler2D t_sol : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float sol_jeu = 0.0;                                            // 0 = poussiere unie, 1 = sol du jeu
uniform float sol_tuile = 9.0;
uniform vec3 sol_teinte = vec3(1.0);
uniform vec2 pied = vec2(0.0, 0.0);
uniform float relief_detail = 1.0;
uniform float relief_moyen = 1.6;

uniform mat4 monde_vers_site = mat4(1.0); // mesh frame -> site frame (x east, y up, z south; the vent at 1200, -1200)
varying vec3 site;
varying float verticale;
varying vec3 pm;      // position dans le repere de la piece, en metres
varying vec3 nm;      // normale dans le repere de la piece
varying float relief_h;   // hauteur du relief au-dessus du sol / 250 m (COLOR.r de DmFineMesh.BuildTile ; 1 sans)
varying vec3 teinte_sol;   // massif : la couleur de la plaine autour (COLOR.gba de DmMassifNative.BuildTile)
// Fondu au pied (12/12) : sous fondu_pied (en part de 250 m) la roche prend la couleur du sol du jeu.
uniform vec3 sol_couleur : source_color = vec3(0.0);
uniform vec2 fondu_pied = vec2(0.02, 0.22);

instance uniform vec3 dm_tile_origin = vec3(0.0);
// Pieces semees sur un massif (NovaScatter) : la couleur de la plaine et la hauteur a laquelle les teinter, par bloc
// (pas de COLOR dans ces maillages). x < 0 = lire COLOR comme le maillage fin.
instance uniform vec3 teinte_instance = vec3(-1.0);
instance uniform float relief_instance = 4.0;
// Massif Dying Mountain (13/12, retours d'Hugo : roche grise et uniforme, pied sans eboulis) : 1 = la roche varie
// a l'echelle du massif (provinces de plusieurs km, etages de roche selon la hauteur, strates lisibles de loin) et
// les pentes moyennes du bas portent des tabliers d'eboulis. 0 = chaines et volcans, inchanges.
uniform float massif = 0.0;

void vertex() {
	// The mesh is built in the planet's frame, unscaled: its own coordinates are metres.
	// A tile carries its own origin (a chain is hundreds of km long): its offset in the relief's frame.
	vec3 pv = VERTEX + dm_tile_origin;
	pm = pv;
	nm = NORMAL;
	site = (monde_vers_site * vec4(pv, 1.0)).xyz;
	verticale = (mat3(monde_vers_site) * NORMAL).y;
	relief_h = teinte_instance.x >= 0.0 ? relief_instance : COLOR.r;
	teinte_sol = teinte_instance.x >= 0.0 ? teinte_instance : COLOR.gba;
}

vec2 pose(vec2 uv, float tuile, float rot, vec2 dec) {
	float c = cos(rot), s = sin(rot);
	return vec2(c * uv.x - s * uv.y, s * uv.x + c * uv.y) / tuile + dec;
}

vec3 tri(sampler2D t, vec3 p, vec3 w, float tuile, float rot, float dec) {
	return texture(t, pose(p.zy, tuile, rot, vec2(dec, 1.7 * dec))).rgb * w.x
		+ texture(t, pose(p.xz, tuile, rot + 0.9, vec2(dec + 0.37, 1.7 * dec + 0.21))).rgb * w.y
		+ texture(t, pose(p.xy, tuile, rot + 1.8, vec2(dec + 0.74, 1.7 * dec + 0.42))).rgb * w.z;
}

// Un seul acces par axe pour XY de normale, racine de luminance et occlusion.
vec4 scan_axe(vec2 uv, float tuile, float rot, vec2 dec) {
	vec4 e = texture(t_mineraux, pose(uv,tuile,rot,dec));
	vec2 g = e.rg * 2.0 - 1.0;
	float c = cos(rot), s = sin(rot);
	return vec4(c*g.x + s*g.y, -s*g.x + c*g.y, e.b*e.b / moyenne, e.a);
}

vec2 roche(vec3 p, vec3 w, float tuile, float rot, float dec, inout vec3 dn, float relief) {
	vec4 a = scan_axe(p.zy, tuile, rot, vec2(dec, 1.7 * dec)) * w.x;
	vec4 b = scan_axe(p.xz, tuile, rot + 0.9, vec2(dec + 0.37, 1.7 * dec + 0.21)) * w.y;
	vec4 c = scan_axe(p.xy, tuile, rot + 1.8, vec2(dec + 0.74, 1.7 * dec + 0.42)) * w.z;
	dn += vec3(b.x+c.x, a.y+c.y, a.x+b.y) * relief;
	return a.ba + b.ba + c.ba;
}

vec3 bruit(vec3 p, float periode) {
	return texture(t_bruit, (p.xz + p.y * vec2(0.37, 0.61)) / periode).rgb;
}

void fragment() {
	vec3 n = normalize(nm);
	vec3 w = pow(abs(n), vec3(6.0)); w /= (w.x + w.y + w.z);
	float dist = length(VERTEX);
	float f_det = smoothstep(80.0, 300.0, dist);          // le detail s'efface vers 300 m
	float f_moy = smoothstep(1200.0, 5800.0, dist);        // le moyen vers 5,8 km
	float modulation = bruit(site, 200.0).r;
	vec3 dn = vec3(0.0);
	vec2 det = vec2(1.0);
	vec2 moy = vec2(1.0);
	if (f_det < 1.0) {
		det = mix(roche(pm, w, tuiles.x, 0.0, 0.0, dn, (1.0-f_det)*relief_detail), det, f_det);
	}
	if (f_moy < 1.0) {
		moy = mix(roche(pm, w, tuiles.z, 0.5, 0.71, dn, (1.0-f_moy)*relief_moyen), moy, f_moy);
	}
	vec3 col = vec3(moyenne * det.x * mix(1.0,moy.x,0.75));
	col = mix(col, col * tri(t_couleur, pm, w, tuiles.w, 0.8, 0.19) / moyenne, 0.6);
	float v = max(col.r, max(col.g, col.b));
	col = (v - (v - col) * saturation) * (clarte / moyenne);
	float tn = bruit(site, 1300.0).g;                       // grandes plages de teinte
	vec3 teinte = tn < 0.5 ? mix(vec3(0.80, 0.80, 0.86), vec3(1.10, 0.98, 0.88), clamp((tn - 0.3) / 0.2, 0.0, 1.0))
		: mix(vec3(1.10, 0.98, 0.88), vec3(0.92, 0.98, 1.08), clamp((tn - 0.5) / 0.2, 0.0, 1.0));
	col *= teinte * mix(vec3(0.74,0.68,0.66),vec3(1.24,1.15,1.05),modulation);
	float bn = texture(t_bruit, vec2((site.y + 24.0 * (modulation - 0.5) + 0.09 * site.x) / 110.0, 0.3 + (site.x + site.z) / 4000.0)).b;      // bancs de strates
	col = mix(col, col * mix(vec3(0.62), vec3(1.22, 1.18, 1.13), smoothstep(0.1, 0.9, bn)), 0.31 * (1.0 - smoothstep(450.0, 2300.0, dist)));

	// Poussiere et grain communs a tous les objets, y compris les blocs inclines.
	vec3 depot = bruit(site, 55.0);
	float eboulis = 0.0;
	if (massif > 0.0) {
		float h_m = relief_h * 250.0;                          // hauteur au-dessus de la plaine (m)
		vec3 prov = bruit(site, 7600.0);                       // provinces de roche, plusieurs km
		col *= mix(vec3(0.80, 0.77, 0.80), vec3(1.16, 1.02, 0.86), smoothstep(0.2, 0.8, prov.r)) * (0.86 + 0.28 * prov.g);
		// Etages : roche chaude et oxydee en bas, froide et claire vers les sommets.
		float etage = smoothstep(350.0, 2300.0, h_m + 380.0 * (prov.b - 0.5) + 160.0 * (modulation - 0.5));
		col *= mix(vec3(1.10, 0.90, 0.76), vec3(0.94, 0.98, 1.08), etage);
		// Grandes strates (env. 170 m) lisibles jusqu'a 16 km, plus marquees sur les parois.
		float gb = texture(t_bruit, vec2((site.y + 60.0 * (prov.r - 0.5) + 0.05 * site.x) / 170.0, 0.7 + (site.x - site.z) / 9000.0)).b;
		float paroi = 1.0 - smoothstep(0.42, 0.86, verticale);
		col = mix(col, col * mix(vec3(0.70, 0.68, 0.70), vec3(1.20, 1.14, 1.06), smoothstep(0.15, 0.85, gb)),
				0.42 * paroi * (1.0 - smoothstep(9000.0, 16000.0, dist)));
		// Tabliers d'eboulis : pentes moyennes du bas, bord irregulier.
		float pente = smoothstep(0.50, 0.66, verticale) * (1.0 - smoothstep(0.86, 0.95, verticale));
		float bas = 1.0 - smoothstep(180.0, 900.0, h_m + 260.0 * (depot.r - 0.5) + 200.0 * (prov.g - 0.5));
		eboulis = 0.7 * pente * bas * smoothstep(0.25, 0.6, bruit(site, 90.0).g + 0.3);
		vec3 gravier = mix(col * 1.12, poussiere * 1.15, 0.35) * (0.82 + 0.36 * depot.b);
		col = mix(col, gravier, eboulis);
		// Teinte du biome (Hugo, 13/12) : la roche prend la teinte de la plaine qui l'entoure, franche au pied, de
		// moins en moins vers les sommets ; la texture reste (la teinte multiplie, sa clarte est normalisee).
		float lum_sol = max(dot(teinte_sol, vec3(0.299, 0.587, 0.114)), 0.04);
		vec3 teinte_biome = clamp(teinte_sol / lum_sol, vec3(0.3), vec3(2.2));
		float part = mix(0.75, 0.18, smoothstep(60.0, 1600.0, h_m + 250.0 * (prov.b - 0.5)));
		col *= mix(vec3(1.0), teinte_biome, part);
		// Clarte : le pied se rapproche de celle de la plaine (sol clair = roche plus claire en bas).
		col *= mix(1.0, clamp(lum_sol / max(dot(col, vec3(0.299, 0.587, 0.114)), 0.02), 0.6, 2.4), 0.45 * part);
	}
	float plat = smoothstep(0.66,0.95,verticale + 0.23*(depot.r-.5));
	plat *= mix(.52,1.0,smoothstep(.1,.9,bruit(site,11.0).g));
	if (pied.y > pied.x) {
		float hauteur = site.y + (depot.g-.5)*7.0;
		plat = mix(smoothstep(0.58,0.92,verticale),plat,smoothstep(pied.x,pied.y,hauteur));
	}
	vec3 pous = poussiere;
	if (sol_jeu > 0.0 && plat > 0.001) {
		vec2 q = site.xz / sol_tuile + 0.16 * (bruit(site, 240.0).rg - 0.5);
		vec3 ts = mix(texture(t_sol,q).rgb, texture(t_sol,vec2(q.y,-q.x)*0.233+0.31).rgb,0.45);
		pous = mix(pous, mix(ts * sol_teinte, poussiere, 0.72) * (0.86 + 0.28 * modulation), sol_jeu);
	}
	float ao = clamp(det.y * mix(1.0,moy.y,0.55),0.2,1.0);
	if (dist < 65.0) {
		float poids = 1.0 - smoothstep(12.0,65.0,dist);
		vec2 grain = roche(pm,w,0.83,1.03,0.42,dn,0.39*poids);
		pous *= mix(1.0,clamp(grain.x,0.38,1.8),0.33*poids);
		col *= mix(1.0,clamp(grain.x,0.38,1.8),0.14*poids);
	}
	// Apply ash and oxidation to the exposed rock before depositing dust.
	if (altitude_volcan > 0.0) {      // volcans seulement : cendre en bas, oxydes vers le sommet, cratere assombri
		float h = site.y / altitude_volcan;
		float distance_vent = length(site.xz - vec2(1200., -1200.)) / rayon_cratere;
		float cendre = smoothstep(0.0, .25, h);
		float oxyde = smoothstep(.55, .94, h + .28 * (depot.b - .5)) * smoothstep(.25, .72, modulation + .18 * depot.r);
		col *= mix(vec3(1.), vec3(.48, .51, .57), cendre);
		col *= mix(vec3(1.), vec3(1.85, .72, .43), oxyde);
		col *= mix(.64, 1., smoothstep(.72, 1.14, distance_vent));
	}
	// Broken mineral beds on steep faces. Reuse existing samples at all distances.
	float face = 1.0 - smoothstep(0.36, 0.83, verticale);
	float vein = smoothstep(0.56, 0.79, bn + 0.20 * (depot.g - 0.5));
	float chip = smoothstep(0.20, 0.77, modulation + 0.26 * (depot.b - 0.5));
	vec3 beds = mix(vec3(0.72, 0.77, 0.84), vec3(1.19, 1.09, 0.96), chip);
	col *= mix(vec3(1.0), beds * (0.90 + 0.24 * vein), face);
	// Retain the ground hue on dusty ledges, fading the fine breakup in the distance.
	float shelf = smoothstep(0.48, 0.86, verticale + (depot.g - 0.5) * 0.31);
	plat = max(plat, shelf * 0.39 * (1.0 - smoothstep(1700.0, 6200.0, dist)));
	// Separate cool, exposed rock from oxidised seams and wind-deposited sediment.
	// Keep the scale in metres and the same projection across the LOD boundary.
	float wear = weathering * (1.0 - smoothstep(4100.0, 11500.0, dist));
	float bank = smoothstep(0.25, 0.78, tn + 0.32 * (modulation - 0.5));
	vec3 basalt = mix(vec3(0.56,0.64,0.74),vec3(0.97,0.90,0.83),bank);
	float ledge = smoothstep(0.26,0.79,verticale+0.38*(depot.r-0.5));
	float patina = smoothstep(0.45,0.72,bn+0.32*(depot.b-0.5));
	vec3 mineral = mix(basalt,vec3(1.23,0.98,0.73),patina * 0.67);
	col *= mix(vec3(1.0),mineral*(0.78+0.4*chip),wear*face);
	plat = mix(plat,max(plat,ledge*(0.35+0.50*depot.g)),wear);
	// Au loin le maillage grossier adoucit les pentes : moins de poussiere, la roche dessine la silhouette (12/12).
	plat *= 1.0 - 0.6 * smoothstep(6000.0, 20000.0, dist);
	// Massif : la roche domine, la poussiere ne garde que les vrais replats (sinon tout le massif vire au sable).
	plat *= 1.0 - 0.45 * massif;
	ALBEDO = mix(col, pous, plat);
	if (sol_couleur.r + sol_couleur.g + sol_couleur.b > 0.0) {
		// Le pied se fond dans le sol : plus de liseré de roche ni de poussière grise sur la plaine.
		float pied_sol = 1.0 - smoothstep(fondu_pied.x, fondu_pied.y, relief_h + 0.05 * (depot.g - 0.5));
		vec3 sol_ici = massif > 0.0 ? teinte_sol : sol_couleur;
		ALBEDO = mix(ALBEDO, sol_ici * (0.9 + 0.2 * modulation), pied_sol);
	}
	ROUGHNESS = mix(0.86, 0.95, plat);
	METALLIC = 0.0;
	AO = mix(ao, 1.0, plat);
	AO_LIGHT_AFFECT = 0.45;
	vec3 nf = normalize(n + dn * (1.0 - 0.84 * plat) * (1.0 - 0.5 * eboulis));
	NORMAL = normalize((VIEW_MATRIX * (MODEL_MATRIX * vec4(nf, 0.0))).xyz);
}
