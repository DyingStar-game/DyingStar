shader_type spatial;
#include "res://scenes/planet/nova/foliage/foliage.gdshaderinc"
// The limestone of the karst towers (Nova's scatter), the kopjes' shader at the scale of a cliff.
//
// Four scales, so that the rock holds from the horizon to arm's length: the piece's own colour, relief and hollows
// (baked, one texel for ten centimetres); a scanned rock face laid by position twice, its cracks at the size of a
// ledge then of a hand; a fine grain near only; and the moss, whose place is baked but whose edge is cut here.
// The fade in, the rain and the instance uniforms are nova_rock.gdshader's: the scatter drives both alike.

uniform sampler2D own_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D own_normal : hint_normal, filter_linear_mipmap_anisotropic;
// Occlusion (red), moss and small plants (green), dark streaks of the water (blue).
// How high the piece's own rock hides the sky, every 60 degrees round it (sine of the angle, formes.py): the shade it throws on itself.
uniform sampler2D horizon_a : hint_default_black, filter_linear_mipmap_anisotropic;
uniform sampler2D horizon_b : hint_default_black, filter_linear_mipmap_anisotropic;
uniform sampler2D own_masks : hint_default_white, filter_linear_mipmap_anisotropic;
// The scanned face: slope (red, green), light and dark (blue), height (alpha), all around 0.5.
uniform sampler2D face : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grain_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grain_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
// From which density (the piece's mask) a point is covered (red, over 1.25), light and dark (blue).
uniform sampler2D crusts : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 tint : source_color = vec3(0.385, 0.375, 0.35);
// The scanned face's two sizes (m).
uniform float face_tile_m = 6.0;
uniform float ledge_tile_m = 27.0;
uniform float grain_tile_m = 2.3;
uniform float crust_tile_m = 4.1;
// How much the scanned face lights, darkens and bends the surface.
uniform float face_light = 0.85;
uniform float face_relief = 1.25;
uniform float grain_relief = 0.6;
// Deepens the baked colours around their mean: ochre warmer, streaks darker, pale faces kept.
uniform float own_contrast = 1.5;
uniform vec3 moss_dark : source_color = vec3(0.16, 0.22, 0.08);
uniform vec3 moss_light : source_color = vec3(0.34, 0.41, 0.14);

// Mean of the baked colour and of the grain (linear): dividing by them makes both a modulation around 1.
const float OWN_MEAN = 0.45;
const float GRAIN_MEAN = 0.45;
// The crystals are gone past this distance (m): smaller than a pixel, they would only show their tile.
const vec2 GRAIN_RANGE = vec2(14.0, 55.0);
// Past this distance (m) a crust is smaller than a pixel: the rock takes the share of it they cover.
const vec2 CRUST_RANGE = vec2(60.0, 220.0);
// Where the paint takes over from the bushes it bears (m), which end at KarstTower.VIEWS_M[1]: its tops, its walls.
const vec2 TREES_END = vec2(420.0, 850.0);
const vec2 BUSHES_END = vec2(350.0, 780.0);
const float SHARPNESS = 6.0;

varying vec3 l_pos;
varying float foot_m;  // height over the piece's foot (m)
varying vec3 l_nrm;
varying vec3 hides_a;  // horizon_a and horizon_b there
varying vec3 hides_b;
varying vec3 axis_x;
varying vec3 axis_y;
varying vec3 axis_z;

global uniform vec3 nova_cam_cell;
global uniform vec4 wet_ground;  // wet_ground.gdshaderinc
global uniform vec3 nova_cam_rest;
instance uniform vec3 fade_cell;
instance uniform vec3 fade_rest;
instance uniform float fade_end_m = 0.0;
const float FADE_BAND = 0.2;

float hash(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float noise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x),
			mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x),
			mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void vertex() {
	float sc = length(MODEL_MATRIX[0].xyz);
	// each rock reads its own part of the tiles
	l_pos = VERTEX * sc + mod(INSTANCE_CUSTOM.xyz * vec3(3.7, 5.3, 2.9), 97.0);
	if (fade_end_m > 0.0) {
		float away = length((fade_cell - nova_cam_cell) + (fade_rest - nova_cam_rest) + INSTANCE_CUSTOM.xyz);
		VERTEX *= 1.0 - smoothstep(fade_end_m * (1.0 - FADE_BAND), fade_end_m, away);
	}
	foot_m = VERTEX.y * sc;
	l_nrm = NORMAL;
	axis_x = normalize(MODELVIEW_MATRIX[0].xyz);
	axis_y = normalize(MODELVIEW_MATRIX[1].xyz);
	axis_z = normalize(MODELVIEW_MATRIX[2].xyz);
}

// The three projections of an OpenGL slope map, back on the model's axes (its green runs against the image's v).
vec3 slope(vec2 x, vec2 y, vec2 z, vec3 w) {
	return vec3(0.0, -x.y, x.x) * w.x + vec3(y.x, 0.0, -y.y) * w.y + vec3(z.x, -z.y, 0.0) * w.z;
}

void fragment() {
	vec3 w = pow(abs(normalize(l_nrm)), vec3(SHARPNESS));
	w /= w.x + w.y + w.z;
	float away = length(VERTEX);
	// The scanned face at its two sizes, the larger one bent: no tile shows.
	float s = 1.0 / face_tile_m;
	vec3 q = (l_pos + 4.0 * vec3(noise(l_pos * 0.05), noise(l_pos * 0.05 + 31.0), 0.0)) / ledge_tile_m;
	vec4 fx = mix(texture(face, l_pos.zy * s), texture(face, q.zy), 0.5);
	vec4 fy = mix(texture(face, l_pos.xz * s), texture(face, q.xz), 0.5);
	vec4 fz = mix(texture(face, l_pos.xy * s), texture(face, q.xy), 0.5);
	vec4 f = fx * w.x + fy * w.y + fz * w.z;
	vec3 bend = slope(fx.rg - 0.5, fy.rg - 0.5, fz.rg - 0.5, w) * 3.2 * face_relief;
	// The crystals.
	float near = 1.0 - smoothstep(GRAIN_RANGE.x, GRAIN_RANGE.y, away);
	vec3 grain = vec3(1.0);
	if (near > 0.0) {
		float g = 1.0 / grain_tile_m;
		grain = texture(grain_albedo, l_pos.zy * g).rgb * w.x + texture(grain_albedo, l_pos.xz * g).rgb * w.y
				+ texture(grain_albedo, l_pos.xy * g).rgb * w.z;
		grain = mix(vec3(1.0), grain / GRAIN_MEAN, near);
		bend += slope(texture(grain_normal, l_pos.zy * g).rg - 0.5, texture(grain_normal, l_pos.xz * g).rg - 0.5,
				texture(grain_normal, l_pos.xy * g).rg - 0.5, w) * 2.0 * grain_relief * near;
	}
	float light = (f.b * 2.0 - 1.0) * 1.5;
	vec3 masks = texture(own_masks, UV).rgb;
	vec3 rock = tint * pow(texture(own_albedo, UV).rgb / OWN_MEAN, vec3(own_contrast)) * grain;
	// the flutes are black at the bottom: algae, and no light
	rock *= mix(vec3(0.40, 0.42, 0.42), vec3(1.0), smoothstep(0.30, 0.95, masks.r));
	// What the rain draws from top to bottom, black algae and pale lime, metres wide and tens of metres long: it holds the wall from afar.
	// Read soft (a stain has no fibres: fine lines this long would be bark), softer still with the distance, and half as strong under the nose.
	vec2 run = vec2(1.0 / 17.0, 1.0 / 95.0);
	float soft = max(5.0, log2(away * 0.14));
	float drawn = (textureLod(face, l_pos.zy * run, soft).b * w.x + textureLod(face, l_pos.xy * run + 0.37, soft).b * w.z + 0.5 * w.y) * 2.0 - 1.0;
	drawn += 0.6 * ((textureLod(face, l_pos.zy * run * 2.7 + 0.2, soft + 1.4).b * w.x
			+ textureLod(face, l_pos.xy * run * 2.7 + 0.6, soft + 1.4).b * w.z + 0.5 * w.y) * 2.0 - 1.0);
	rock *= clamp(1.0 + mix(1.0, 2.0, smoothstep(20.0, 120.0, away)) * drawn, 0.42, 1.45) * (1.0 - 0.40 * masks.b);
	// the hollows of the face hold rust and dust, its fresh edges are pale
	rock *= mix(vec3(1.0), light > 0.0 ? vec3(1.30, 1.29, 1.26) : vec3(0.42, 0.37, 0.32), min(abs(light) * face_light, 1.0));
	// The moss and the small plants: the piece says how dense, their crusts say where, down to the centimetre.
	float c = 1.0 / crust_tile_m;
	vec3 crust = texture(crusts, l_pos.zy * c).rgb * w.x + texture(crusts, l_pos.xz * c).rgb * w.y + texture(crusts, l_pos.xy * c).rgb * w.z;
	float far = smoothstep(CRUST_RANGE.x, CRUST_RANGE.y, away);
	float shade = (0.72 + 0.28 * dot(grain, vec3(0.333)) + 0.4 * light) * (0.6 + 0.8 * crust.b);
	float dense = masks.g + (f.a - 0.5) * 0.3 * step(0.02, masks.g);
	float cover = mix(smoothstep(crust.r - 0.05, crust.r + 0.10, dense), smoothstep(0.12, 0.85, dense), far);
	// Too far for its trees to be drawn, the rock wears their green where they stand: its tops and its ledges.
	cover = max(cover, smoothstep(TREES_END.x, TREES_END.y, away) * smoothstep(0.16, 0.50, normalize(l_nrm).y + 0.5 * (noise(l_pos * 0.09) - 0.5) + 0.35 * masks.g));
	// and its walls the shade and the green of the bushes of their cracks.
	float bushes = smoothstep(BUSHES_END.x, BUSHES_END.y, away);
	float clump = 0.55 * noise(l_pos * vec3(0.06, 0.035, 0.06) + 7.0) + 0.45 * noise(l_pos * vec3(0.24, 0.20, 0.24) + 3.0);  // patches of round bushes
	cover = max(cover, bushes * smoothstep(0.50, 0.56, clump + 0.10 * masks.g));
	rock *= 1.0 - bushes * (0.12 + 0.35 * smoothstep(0.42, 0.52, clump));  // and what they shade round them
	rock = mix(rock, mix(moss_dark, moss_light, smoothstep(0.3, 0.7, noise(l_pos * 0.45 + 11.0))) * shade, cover * 0.92);
	ALBEDO = clamp(rock, vec3(0.0), vec3(1.0));
	// The grass and the next rock send light back under the overhangs: never the black of a cellar.
	hides_a = texture(horizon_a, UV).rgb;
	hides_b = texture(horizon_b, UV).rgb;
	AO = mix(0.35, 1.0, masks.r) * clamp(0.80 + 0.6 * (f.a - 0.2), 0.55, 1.0);
	AO_LIGHT_AFFECT = 0.15;
	ROUGHNESS = 0.92 - 0.08 * masks.b * (1.0 - cover);
	// soaked by the rain (CloudSky)
	ALBEDO *= mix(vec3(1.0), 0.60 + 0.28 * ALBEDO, wet_ground.x);
	ROUGHNESS = mix(ROUGHNESS, min(ROUGHNESS, 0.40), wet_ground.x * 0.85);
	METALLIC = 0.0;
	SPECULAR = 0.35;
	vec2 nm = texture(own_normal, UV).rg * 2.0 - 1.0;
	vec3 n = normalize(TANGENT * nm.x + BINORMAL * nm.y + NORMAL * sqrt(max(1.0 - dot(nm, nm), 0.0)));
	NORMAL = normalize(n + axis_x * bend.x + axis_y * bend.y + axis_z * bend.z);
	// The banks of mist that lie over the forest (FoliageField): they drown its foot, hardly its top.
	float veil = foliage_bank(to_ground * (mat3(INV_VIEW_MATRIX) * VERTEX), away, smoothstep(20.0, 130.0, foot_m));
	ALBEDO *= 1.0 - veil;
	EMISSION = foliage_bank_light(VIEW, normalize((VIEW_MATRIX * vec4(sun_to, 0.0)).xyz)) * veil;
}

// The sun, where the piece itself does not hide it: right at any distance, past the end of the shadow map too.
float sees(vec3 to_light) {
	vec3 l = vec3(dot(to_light, axis_x), dot(to_light, axis_y), dot(to_light, axis_z));
	float turn = fract(atan(-l.z, l.x) / TAU) * 6.0;
	// each direction's share, a tent sixty degrees to either side
	vec3 far_a = abs(mod(turn - vec3(0.0, 1.0, 2.0) + 3.0, 6.0) - 3.0);
	vec3 far_b = abs(mod(turn - vec3(3.0, 4.0, 5.0) + 3.0, 6.0) - 3.0);
	float h = dot(hides_a, max(1.0 - far_a, 0.0)) + dot(hides_b, max(1.0 - far_b, 0.0));
	return smoothstep(h - 0.10, h + 0.08, l.y);
}

void light() {
	float nl = dot(NORMAL, LIGHT);
	if (nl > 0.0) {
		vec3 come = LIGHT_COLOR * ATTENUATION * (LIGHT_IS_DIRECTIONAL ? sees(LIGHT) : 1.0);
		DIFFUSE_LIGHT += come * nl / PI;
		vec3 h = normalize(LIGHT + VIEW);
		float nh = max(dot(NORMAL, h), 0.0), nv = max(dot(NORMAL, VIEW), 0.05);
		float a = ROUGHNESS * ROUGHNESS;
		float d = nh * nh * (a * a - 1.0) + 1.0;
		SPECULAR_LIGHT += come * nl * 0.02 * a * a / (PI * d * d * 2.0 * mix(2.0 * nl * nv, nl + nv, a));
	}
}
