shader_type spatial;
// Chameleon corundum rock of Tarsis 3 (rocky desert scatter: whalebacks, domes, boulders, wind-cut stones).
// A polished, milky blue-green stone, as the wiki paints it:
//  - its colour is its own (body_deep to body_milky by cloudy zones), whatever rock the zone has; the model's baked
//    base colour only gives its large light and dark, its normal map its relief, its ORM its hollows;
//  - the fine detail (milky veins, stained hairline cracks, parting lines, sand pits) is laid over it by position in
//    the rock's own space, in metres (three projections, two scales): sharp at any size, a 40 m whaleback included;
//  - polish: a low roughness and a clear coat on the wind-polished stone, matte where dust lies;
//  - chameleon: the colour leans from blue-green face-on to mauve at grazing angles (pleochroism), with a faint
//    thin-film shimmer, as the corundum sand of the sand desert does (corundum_sand_iridescent.gdshader);
//  - dust: pale corundum dust settled on the flat tops by patches, in the cracks, and climbing the foot of the
//    rock, so the rock belongs to the ground it stands on.
// Each model has its own material (.tres) with its textures; the settings below are per material.

uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
// R occlusion, G roughness, B metallic (glTF ORM).
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
/** Detail mask, tiled: R milky veins, G stained cracks and parting lines, B milkiness. */
uniform sampler2D detail_mask : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
/** Detail normal map (OpenGL), tiled. */
uniform sampler2D detail_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

group_uniforms colour;
/** The deep blue-green of the clear stone. */
uniform vec3 body_deep : source_color = vec3(0.30, 0.58, 0.58);
/** The pale, milky blue-green of the cloudy zones. */
uniform vec3 body_milky : source_color = vec3(0.56, 0.78, 0.77);
/** Colour of the milky veins. */
uniform vec3 vein_color : source_color = vec3(0.86, 0.90, 0.86);
/** Colour of the dust (in the cracks, on the tops, at the foot). */
uniform vec3 dust_color : source_color = vec3(0.72, 0.70, 0.64);
/** How much the model's own baked light and dark modulates the colour (0 = none, 1 = all of it). */
uniform float own_share : hint_range(0.0, 1.0) = 0.55;
/** Mean (linear) of the model's baked base colour: divided out, the bake is a modulation around 1. */
uniform float own_mean : hint_range(0.05, 1.0) = 0.2;
/** Strength of the veins (0 = none). */
uniform float vein_strength : hint_range(0.0, 1.0) = 0.18;
/** Strength of the stained cracks and parting lines (0 = none). */
uniform float crack_strength : hint_range(0.0, 1.0) = 0.75;

group_uniforms detail;
/** Size of one tile of the detail, m, for the large reading (veins seen from afar). */
uniform float detail_tile_m : hint_range(0.5, 40.0) = 5.0;
/** Size of one tile of the close reading, m (hairlines at arm's length), faded out with the distance. */
uniform float fine_tile_m : hint_range(0.2, 10.0) = 1.3;
/** Distance where the close reading has faded out, m. */
uniform float fine_fade_m : hint_range(2.0, 200.0) = 35.0;
/** How strongly the detail bends the light. */
uniform float detail_normal_strength : hint_range(0.0, 3.0) = 0.8;

group_uniforms polish;
/** Roughness of the polished stone (0 = mirror). The baked roughness still roughens hollows and scars. */
uniform float polish_roughness : hint_range(0.02, 1.0) = 0.24;
/** How much of the baked roughness is kept (0 = polished everywhere, 1 = the bake's own). */
uniform float baked_roughness_share : hint_range(0.0, 1.0) = 0.35;
/** Clear coat on the polished stone (a wet, lacquered highlight over the stone's own). */
uniform float clearcoat_strength : hint_range(0.0, 1.0) = 0.5;
uniform float clearcoat_gloss : hint_range(0.0, 1.0) = 0.85;
/** Light passing through thin edges (milky translucency), 0 = opaque. */
uniform float translucency : hint_range(0.0, 1.0) = 0.25;
/** Share of tiny crystal faces that flash in the sun near the camera. */
uniform float glint_density : hint_range(0.0, 1.0) = 0.06;

group_uniforms chameleon;
/** Strength of the colour shift with the viewing angle (0 = none). */
uniform float chameleon_strength : hint_range(0.0, 1.0) = 0.3;
/** Colour the stone leans to at grazing angles. */
uniform vec3 chameleon_color : source_color = vec3(0.66, 0.50, 0.86);
/** Faint rainbow over the shift (thin-film shimmer), 0 = none. */
uniform float shimmer : hint_range(0.0, 1.0) = 0.08;
/** Sheen at the rim of the forms. */
uniform float rim_strength : hint_range(0.0, 1.0) = 0.1;

group_uniforms dust;
/** Dust settled on the flat tops (0 = none), by patches. */
uniform float top_dust : hint_range(0.0, 1.0) = 0.35;
/** Size of the dust patches, m. */
uniform float top_dust_patch_m : hint_range(0.2, 30.0) = 3.0;
/** Height the ground's dust climbs the foot of the rock, m (0 = none). The model's ground is at height 0. */
uniform float foot_dust_m : hint_range(0.0, 3.0) = 0.35;
/** The same as a share of the instance's scale: a big whaleback wears a taller skirt (0 = fixed height). */
uniform float foot_dust_scaled : hint_range(0.0, 1.0) = 0.0;
group_uniforms;

varying vec3 l_pos;
varying vec3 l_nrm;
varying float l_h;
varying vec3 l_off;
varying vec3 axis_x;
varying vec3 axis_y;
varying vec3 axis_z;

// Fade in, as nova_rock.gdshader: the rock grows out of the ground over the last fifth of the distance it is drawn
// to. NovaScatter sets these on every block it draws; elsewhere (TurnTable) fade_end_m stays 0.
global uniform vec3 nova_cam_cell;
global uniform vec3 nova_cam_rest;
instance uniform vec3 fade_cell;
instance uniform vec3 fade_rest;
instance uniform float fade_end_m = 0.0;
// How far a rock laid in plain view has come up out of the ground (NovaScatter.GROW_MS), 1 = whole.
instance uniform float grown = 1.0;
const float FADE_BAND = 0.2;
const float SHARPNESS = 8.0;

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

vec3 hash33(vec3 p) {
	p = vec3(dot(p, vec3(127.1, 311.7, 74.7)), dot(p, vec3(269.5, 183.3, 246.1)), dot(p, vec3(113.5, 271.9, 124.6)));
	return fract(sin(p) * 43758.5453123);
}

float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash13(i), hash13(i + vec3(1, 0, 0)), f.x),
			mix(hash13(i + vec3(0, 1, 0)), hash13(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(hash13(i + vec3(0, 0, 1)), hash13(i + vec3(1, 0, 1)), f.x),
			mix(hash13(i + vec3(0, 1, 1)), hash13(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void vertex() {
	float sc = length(MODEL_MATRIX[0].xyz);
	l_pos = VERTEX * sc;
	l_h = VERTEX.y * sc;
	l_nrm = NORMAL;
	// Each rock reads the detail somewhere else (from its own turn and size, which never change).
	l_off = hash33(floor(MODEL_MATRIX[0].xyz * 61.0)) * 40.0;
	if (fade_end_m > 0.0) {
		float away = length((fade_cell - nova_cam_cell) + (fade_rest - nova_cam_rest) + INSTANCE_CUSTOM.xyz);
		VERTEX *= 1.0 - smoothstep(fade_end_m * (1.0 - FADE_BAND), fade_end_m, away);
	}
	VERTEX *= grown;
	axis_x = normalize(MODELVIEW_MATRIX[0].xyz);
	axis_y = normalize(MODELVIEW_MATRIX[1].xyz);
	axis_z = normalize(MODELVIEW_MATRIX[2].xyz);
}

vec3 tri_read(sampler2D tex, vec3 p, vec3 w, float s) {
	return texture(tex, p.zy * s).rgb * w.x + texture(tex, p.xz * s).rgb * w.y + texture(tex, p.xy * s).rgb * w.z;
}

vec3 tri_normal(sampler2D tex, vec3 p, vec3 w, float s) {
	vec2 dx = texture(tex, p.zy * s).rg * 2.0 - 1.0;
	vec2 dy = texture(tex, p.xz * s).rg * 2.0 - 1.0;
	vec2 dz = texture(tex, p.xy * s).rg * 2.0 - 1.0;
	return vec3(0.0, dx.y, dx.x) * w.x + vec3(dy.x, 0.0, dy.y) * w.y + vec3(dz.x, dz.y, 0.0) * w.z;
}

void fragment() {
	vec3 ln = normalize(l_nrm);
	vec3 w = pow(abs(ln), vec3(SHARPNESS));
	w /= w.x + w.y + w.z;
	float dist = length(VERTEX);
	float near = 1.0 - smoothstep(fine_fade_m * 0.4, fine_fade_m, dist);
	float s_big = 1.0 / max(detail_tile_m, 0.05);
	float s_fine = 1.0 / max(fine_tile_m, 0.05);

	vec3 own = texture(albedo_tex, UV).rgb;
	vec3 orm = texture(orm_tex, UV).rgb;
	float own_lum = dot(own, vec3(0.2126, 0.7152, 0.0722));
	float shade = mix(1.0, clamp(own_lum / own_mean, 0.35, 1.9), own_share);

	// The detail, large then close.
	vec3 dp = l_pos + l_off;
	vec3 m = tri_read(detail_mask, dp, w, s_big);
	vec3 d = tri_normal(detail_normal, dp, w, s_big);
	// Milkiness: broad clouds that never repeat over the texture's own, calmer far away.
	float cloud = vnoise(dp * s_big * 0.37) * 0.6 + vnoise(dp * s_big * 1.1 + 5.0) * 0.4;
	m.b = mix(m.b, smoothstep(0.42, 0.9, cloud), 0.7);
	m.b = mix(m.b, 0.32, 0.5 * smoothstep(40.0, 160.0, dist));
	if (near > 0.001) {
		vec3 mf = tri_read(detail_mask, dp + vec3(3.7, 1.9, 5.3), w, s_fine);
		m.g = max(m.g, mf.g * near * 0.3);
		m.b = mix(m.b, mix(m.b, mf.b, 0.35), near);
		d += tri_normal(detail_normal, dp + vec3(3.7, 1.9, 5.3), w, s_fine) * near;
	}
	float vein = m.r * vein_strength;
	// Dust keeps to the cracks of the detail and to the baked hollows (occlusion).
	float hollow = 1.0 - smoothstep(0.35, 0.8, orm.r);
	float crack = clamp(hollow * 0.8 * crack_strength, 0.0, 1.0);
	float hair = m.g * crack_strength * 0.35;

	vec3 col = mix(body_deep, body_milky, clamp(m.b + 0.5 * vein, 0.0, 1.0)) * shade;
	col = mix(col, vein_color * min(shade, 1.2), vein);
	col *= 1.0 - hair;

	// Dust: on the flat tops by patches, up the foot from the ground.
	float up = clamp(ln.y, 0.0, 1.0);
	float patch_n = vnoise(l_pos / max(top_dust_patch_m, 0.05)) * 0.65 + vnoise(l_pos / max(top_dust_patch_m, 0.05) * 2.7 + 9.0) * 0.35;
	float dust = top_dust * smoothstep(0.75, 0.98, up) * smoothstep(0.42, 0.7, patch_n);
	float sc = length(MODEL_MATRIX[0].xyz);
	float foot_h = max(foot_dust_m * mix(1.0, sc, foot_dust_scaled), 0.0);
	if (foot_h > 0.0) {
		float n = vnoise(l_pos * 1.7) * 0.7 + vnoise(l_pos * 6.0) * 0.3;
		float t = clamp(1.0 - l_h / (foot_h * (0.45 + 1.1 * n)), 0.0, 1.0);
		dust = max(dust, t * t * 0.95);
	}
	dust = max(dust, crack);
	col = mix(col, dust_color * mix(1.0, shade, 0.5), dust);

	// The relief: the model's bake, then the detail over it (turned from the model's axes to the view's).
	vec2 nm = texture(normal_tex, UV).rg * 2.0 - 1.0;
	vec3 n = normalize(TANGENT * nm.x + BINORMAL * nm.y + NORMAL * sqrt(max(1.0 - dot(nm, nm), 0.0)));
	n = normalize(n + (axis_x * d.x + axis_y * d.y + axis_z * d.z) * detail_normal_strength);

	float rough = mix(polish_roughness, max(orm.g, polish_roughness), baked_roughness_share);
	rough = mix(rough, 0.92, dust);

	// Glints: a few crystal faces are tiny mirrors tilted at random; the sun picks them out near the camera.
	vec3 cell = floor(l_pos / 0.008);
	float glint = (1.0 - smoothstep(8.0, 25.0, dist)) * smoothstep(0.4, 1.5, dist)
			* step(1.0 - glint_density, hash13(cell)) * (1.0 - dust);
	if (glint > 0.0) {
		vec3 t = hash33(cell + 17.0) * 2.0 - 1.0;
		n = normalize(mix(n, normalize(n + (axis_x * t.x + axis_y * t.y + axis_z * t.z) * 0.35), glint));
		rough = mix(rough, 0.05, glint);
	}

	// Chameleon: blue-green face-on, mauve at grazing angles, a faint shimmer across the angles.
	float ndv = clamp(dot(n, normalize(VIEW)), 0.0, 1.0);
	float graze = smoothstep(0.45, 1.0, 1.0 - ndv);
	float lum = dot(col, vec3(0.2126, 0.7152, 0.0722));
	vec3 warm = chameleon_color * lum / max(dot(chameleon_color, vec3(0.2126, 0.7152, 0.0722)), 0.05);
	float k = chameleon_strength * graze * (1.0 - dust);
	col = mix(col, warm, k);
	float h = 1.4 * (1.0 - ndv) + 0.2 * vnoise(l_pos * 2.0);
	vec3 rainbow = 0.5 + 0.5 * cos(6.28318 * (h + vec3(0.0, 0.33, 0.67)));
	col *= mix(vec3(1.0), 0.6 + 0.8 * rainbow, shimmer * (0.3 + 0.7 * graze) * (1.0 - dust));

	ALBEDO = col;
	NORMAL = n;
	ROUGHNESS = clamp(rough, 0.04, 1.0);
	METALLIC = orm.b * (1.0 - dust);
	AO = orm.r;
	AO_LIGHT_AFFECT = 0.5;
	CLEARCOAT = clearcoat_strength * (1.0 - dust);
	CLEARCOAT_ROUGHNESS = 1.0 - clearcoat_gloss;
	RIM = rim_strength * (1.0 - dust);
	RIM_TINT = 0.7;
	BACKLIGHT = body_milky * translucency * (1.0 - dust);
}
