shader_type spatial;
// The crystals of Tarsis 3's crystal fields (biome crystalline-crystalline_fields): shards, blades and clusters of milky
// corundum, flat facets and no texture of their own. The model's vertex colours say where on the crystal a point is:
// red = along it (0 foot, 1 tip), green = the crystal's own draw, blue = how milky it is.
//  - white and milky at the tips, blue-green in the depth of the stone and in the patches where the ground is
//    (the ground's second material: the same noise at the same place, as nova_rock.gdshader's fringe);
//  - the big ones show planes of cleavage inside (deep), read along the ray bent into the stone.

group_uniforms colour;
/** The milky stone, at the tips. */
uniform vec3 milk : source_color = vec3(0.93, 0.95, 0.93);
/** The clear stone's depth, at the foot. */
uniform vec3 depth : source_color = vec3(0.62, 0.79, 0.77);
/** The milky stone in a blue-green patch. */
uniform vec3 patch_milk : source_color = vec3(0.55, 0.88, 0.83);
/** The clear stone's depth in a blue-green patch. */
uniform vec3 patch_depth : source_color = vec3(0.17, 0.62, 0.58);
/** The same four when the star is low and at night: a chameleon corundum (chromium, vanadium) turns purple and red as
 * the light reddens. */
uniform vec3 night_milk : source_color = vec3(0.60, 0.33, 1.0);
uniform vec3 night_depth : source_color = vec3(0.42, 0.13, 0.80);
uniform vec3 night_patch_milk : source_color = vec3(0.96, 0.20, 0.48);
uniform vec3 night_patch_depth : source_color = vec3(0.64, 0.05, 0.28);
/** Overall brightness (the ground's albedo goes through a multiplier of its own: this matches the two). */
uniform float gain : hint_range(0.1, 2.0) = 1.0;

group_uniforms patches;
/** Share of the ground in blue-green patches: the ground's layer2_share. */
uniform float patch_share : hint_range(0.0, 1.0) = 0.25;
/** Size of those patches, m: the ground's layer2_patch_m. */
uniform float patch_m : hint_range(1.0, 2000.0) = 14.0;
/** Softness of their edge: the ground's layer2_soft. */
uniform float patch_soft : hint_range(0.02, 0.5) = 0.07;

group_uniforms stone;
/** Roughness of the facets. */
uniform float gloss_roughness : hint_range(0.02, 1.0) = 0.26;
/** The facets' own waves (growth and breakage): only a part of a facet flashes, its milk is cloudy. 0 = a plane. */
uniform float wave : hint_range(0.0, 0.5) = 0.10;
/** Length of those waves, m. */
uniform float wave_m : hint_range(0.01, 5.0) = 0.09;
/** Light passing round inside the stone: how far its shaded facets lean to the sky, 0 = an opaque rock. */
uniform float glow : hint_range(0.0, 1.0) = 0.35;
/** Light coming through the stone, 0 = opaque. */
uniform float translucency : hint_range(0.0, 1.0) = 0.55;
/** Planes of cleavage seen inside (big crystals only: it costs a cell search per pixel). */
uniform bool deep = false;
/** How clear the big crystals are: their inside shows more of the depth's colour than of the milk. */
uniform float clarity : hint_range(0.0, 1.0) = 0.5;
/** Size of the cleavage cells, m. */
uniform float cell_m : hint_range(0.05, 5.0) = 0.55;

group_uniforms bed;
/** The ground's own texture instead of a facet's stone, for the body of a mound: colour, normal, occlusion/roughness. */
uniform bool bed = false;
uniform sampler2D bed_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D bed_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D bed_orh : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
/** The ground's close-up tile, m. */
uniform float bed_tile_m : hint_range(0.5, 20.0) = 2.4;
/** The ground's own tile, m, which takes over with distance (as the ground: DETAIL_NEAR and DETAIL_FAR of nova_body.gd). */
uniform float bed_far_tile_m : hint_range(0.5, 50.0) = 7.2;
/** How much a mound's slope is lit as the flat ground round it, 0 = as its own slope. */
uniform float bed_blend : hint_range(0.0, 1.0) = 0.45;
/** The ground's texture contrast and roughness (ground/texture_contrast, ground/roughness), its first texture's mean. */
uniform float bed_contrast = 1.0;
uniform float bed_roughness = 0.9;
uniform vec3 bed_mean = vec3(0.487, 0.540, 0.536);
/** The ground's tints (ground/tint, ground/layer2_tint) and its gain, albedo multiplier included. */
uniform vec3 bed_tint = vec3(1.0);
uniform vec3 bed_patch_tint = vec3(0.3, 0.8, 0.75);
uniform vec3 bed_night_tint = vec3(0.6, 0.35, 0.62);
uniform vec3 bed_night_patch_tint = vec3(0.6, 0.1, 0.2);
uniform float bed_gain = 0.9;
group_uniforms;

// As nova_rock.gdshader: it grows out of the ground over the end of the distance it is drawn to.
global uniform vec3 nova_cam_cell;
global uniform vec3 nova_cam_rest;
// How far the evening is where the camera is (0 = day, 1 = evening and night, as the ground's nova_evening) and the world's axes to
// the planet's (PlanetTerrain).
global uniform float nova_evening_here;
global uniform mat3 nova_to_planet;
instance uniform vec3 fade_cell;
instance uniform vec3 fade_rest;
instance uniform float fade_end_m = 0.0;
instance uniform float grown = 1.0;
const float FADE_BAND = 0.2;
// The ground shader's tiling grid (WRAP in terrain_biome.gdshaderinc).
const float WRAP = 8192.0;
// As the ground shader: NOVA_DETAIL_NEAR and NOVA_DETAIL_FAR (in tiles), NOVA_AO, NOVA_ROUGH_REF.
const float DETAIL_NEAR = 5.0;
const float DETAIL_FAR = 18.0;
const float GROUND_AO = 0.85;
const float GROUND_ROUGH_REF = 0.9;
// The ground reads its texture three times over (hex_tiling): the mean of three is this much flatter than one.
const float GROUND_FLAT = 0.7;

varying vec3 l_pos;
varying vec3 l_eye;
varying vec3 l_nrm;
varying vec3 at;
varying flat float in_patch;
varying flat float seed;
varying flat float night;

float hash(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float noise(vec3 x, float period) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(mod(i, period)), hash(mod(i + vec3(1, 0, 0), period)), f.x),
			mix(hash(mod(i + vec3(0, 1, 0), period)), hash(mod(i + vec3(1, 1, 0), period)), f.x), f.y),
			mix(mix(hash(mod(i + vec3(0, 0, 1), period)), hash(mod(i + vec3(1, 0, 1), period)), f.x),
			mix(hash(mod(i + vec3(0, 1, 1), period)), hash(mod(i + vec3(1, 1, 1), period)), f.x), f.y), f.z);
}

// The stone's inside, where the ray [ray] meets a cleavage cell: the light that cell's plane sends back (it turns with
// the eye, as the facets behind a cut stone do), and the cell's edge.
vec2 inside(vec3 p, vec3 ray) {
	vec3 i = floor(p);
	vec3 f = p - i;
	float d1 = 9.0;
	float d2 = 9.0;
	float id = 0.0;
	for (int a = -1; a <= 1; a++) {
		for (int b = -1; b <= 1; b++) {
			for (int c = -1; c <= 1; c++) {
				vec3 g = vec3(float(a), float(b), float(c));
				vec3 k = i + g + 37.0;
				vec3 r = g + vec3(hash(k), hash(k + 7.7), hash(k + 13.1)) - f;
				float d = dot(r, r);
				if (d < d1) {
					d2 = d1;
					d1 = d;
					id = hash(k + 3.3);
				} else if (d < d2) {
					d2 = d;
				}
			}
		}
	}
	vec3 plane = normalize(vec3(hash(vec3(id * 91.0, 3.0, 7.0)), id, hash(vec3(5.0, id * 57.0, 11.0))) - 0.5 + 1e-3);
	return vec2(smoothstep(-0.35, 0.95, reflect(ray, plane).y), sqrt(d2) - sqrt(d1));
}

// How much of the ground at [p] is in a blue-green patch, its stones [h] high (nova_overlay_cover, second material).
float patch_at(vec3 p, float h) {
	float sp = max(round(WRAP / max(patch_m, 1.0)), 1.0) / WRAP;
	float where = noise(p * sp, WRAP * sp) * 0.65 + noise(p * sp * 2.0, WRAP * sp * 2.0) * 0.35;
	where = clamp((where - 0.5) * 1.8 + 0.5, 0.0, 1.0) + (0.5 - h) * 0.35;
	return smoothstep(1.0 - patch_share - patch_soft, 1.0 - patch_share + patch_soft, where);
}

// A mound's body reads the ground's texture as the ground does: its close-up tile near, its own tile far.
vec3 bed_read(sampler2D tex, vec2 p, float near) {
	return mix(texture(tex, p / bed_far_tile_m).rgb, texture(tex, p / bed_tile_m).rgb, near);
}

void vertex() {
	float sc = length(MODEL_MATRIX[0].xyz);
	l_pos = VERTEX * sc;
	l_nrm = NORMAL;
	l_eye = (inverse(MODELVIEW_MATRIX) * vec4(0.0, 0.0, 0.0, 1.0)).xyz * sc;
	seed = hash(INSTANCE_CUSTOM.xyz);
	night = nova_evening_here;
	// The point where the ground reads its patches: the crystal's foot, or each point of a mound's body.
	at = mod(fade_cell, WRAP) + fade_rest + INSTANCE_CUSTOM.xyz;
	in_patch = bed ? 0.0 : patch_at(at, 0.5);
	at += nova_to_planet * (mat3(MODEL_MATRIX) * VERTEX);
	if (fade_end_m > 0.0) {
		float away = length((fade_cell - nova_cam_cell) + (fade_rest - nova_cam_rest) + INSTANCE_CUSTOM.xyz);
		VERTEX *= 1.0 - smoothstep(fade_end_m * (1.0 - FADE_BAND), fade_end_m, away);
	}
	VERTEX *= grown;
}

void fragment() {
	vec3 n = normalize(l_nrm);
	vec3 v = normalize(l_eye - l_pos);
	if (bed) {
		vec2 uv = l_pos.xz + seed * 53.0;
		float near = 1.0 - smoothstep(bed_tile_m * DETAIL_NEAR, bed_tile_m * DETAIL_FAR, length(VERTEX));
		vec3 orh = bed_read(bed_orh, uv, near);
		float green = patch_at(at, orh.b);
		vec3 tone = mix(mix(bed_tint, bed_patch_tint, green), mix(bed_night_tint, bed_night_patch_tint, green), night);
		vec3 tex = max(bed_mean + (bed_read(bed_albedo, uv, near) - bed_mean) * bed_contrast * GROUND_FLAT, vec3(0.0));
		ALBEDO = tex * bed_gain * tone * mix(1.0, orh.r, GROUND_AO * GROUND_FLAT);
		vec2 nm = (bed_read(bed_normal, uv, near).rg * 2.0 - 1.0) * GROUND_FLAT;
		vec3 x = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(1.0, 0.0, 0.0, 0.0)).xyz);
		vec3 z = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(0.0, 0.0, 1.0, 0.0)).xyz);
		vec3 up = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
		NORMAL = normalize(mix(NORMAL, up, bed_blend) + x * nm.x - z * nm.y);
		ROUGHNESS = clamp(orh.g * bed_roughness / GROUND_ROUGH_REF, 0.04, 1.0);
	} else {
		float along = COLOR.r;
		float draw = COLOR.g;
		// Milky at the tip, clear and deep at the foot, more or less from one crystal to the next.
		float t = clamp(0.12 + 0.95 * along + 0.55 * (COLOR.b - 0.5), 0.0, 1.0);
		vec3 q = l_pos * (6.28 / wave_m);
		vec3 w = sin(q.yzx * 0.8 + 3.1 * sin(q.zxy * 0.43 + seed * 40.0) + 1.9 * sin(q * 0.29 + draw * 25.0));
		t = clamp(t + 0.14 * w.x * w.y, 0.0, 1.0);
		// One crystal in a few leans to the patch's colour, or away from it.
		float green = clamp(in_patch * (0.55 + 0.75 * draw) + 0.35 * step(0.86, draw), 0.0, 1.0);
		vec3 lit = mix(mix(milk, patch_milk, green), mix(night_milk, night_patch_milk, green), night);
		vec3 dark = mix(mix(depth, patch_depth, green), mix(night_depth, night_patch_depth, green), night);
		float edge = 0.0;
		if (deep) {
			vec3 ray = refract(-v, n, 1.0 / 1.77);
			vec2 a = inside((l_pos + ray * cell_m * 0.8) / cell_m + seed * 19.0, ray);
			vec2 b = inside((l_pos + ray * cell_m * 0.25) / (cell_m * 0.4) + seed * 41.0, ray);
			float sent = a.x * 0.75 + b.x * 0.25;
			// Seen edge on the stone is thin and bright, face on it is deep.
			float thin = pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 1.5);
			t = clamp(mix(t, t * 0.55 + 0.5 * sent * sent + 0.35 * thin, clarity), 0.0, 1.0);
			edge = max(1.0 - smoothstep(0.0, 0.03, a.y), 0.4 * (1.0 - smoothstep(0.0, 0.03, b.y)));
		}
		vec3 c = mix(dark, lit, t);
		c = mix(c, lit, 0.4 * edge);
		// Each facet its own tone: the stone's own light and dark, whatever the sun does.
		c *= 0.80 + 0.34 * hash(floor(n * 23.0) + draw * 17.0);
		float rim = pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 3.0);
		ALBEDO = clamp(mix(c, lit, 0.4 * rim) * gain, vec3(0.0), vec3(1.0));
		NORMAL = normalize(NORMAL + mat3(VIEW_MATRIX) * w * wave + (VIEW_MATRIX * MODEL_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz / length(MODEL_MATRIX[1].xyz) * glow);
		BACKLIGHT = mix(dark, lit, 0.4) * translucency * (0.35 + 0.65 * along);
		ROUGHNESS = gloss_roughness + 0.16 * draw;
		SPECULAR = 0.69;
	}
}
