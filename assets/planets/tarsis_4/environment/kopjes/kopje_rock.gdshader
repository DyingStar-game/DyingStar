shader_type spatial;
// The granite of the savanna's kopjes (Nova's scatter).
//
// Four scales, so that the rock holds from the horizon to arm's length: the piece's own colour, relief and
// hollows (baked, one texel for two to four centimetres); the cracks and scales of a scanned rock face laid by
// position (metres); the crystals of the granite (millimetres, near only); and two lichens whose place is baked
// but whose edge is cut here by the grain, crisp at any distance.
// The fade in, the rain and the instance uniforms are nova_rock.gdshader's: the scatter drives both alike.

uniform sampler2D own_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D own_normal : hint_normal, filter_linear_mipmap_anisotropic;
// Occlusion (red), yellow lichen (green), black lichen (blue).
uniform sampler2D own_masks : hint_default_white, filter_linear_mipmap_anisotropic;
// The scanned face: slope (red, green), light and dark (blue), height (alpha), all around 0.5.
uniform sampler2D face : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grain_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grain_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
// The crusts of the two lichens: from which density (the piece's mask) a point is covered (red: yellow lichen, green: black
// one, over 1.25), light and dark (blue).
uniform sampler2D crusts : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 tint : source_color = vec3(0.6);
uniform float face_tile_m = 5.3;
uniform float grain_tile_m = 1.9;
uniform float crust_tile_m = 3.7;
// How much the scanned face lights, darkens and bends the surface.
uniform float face_light = 1.35;
uniform float face_relief = 1.4;
uniform float grain_relief = 0.8;
// Deepens the baked colours around their mean: rust redder, streaks darker, pale faces kept.
uniform float own_contrast = 1.4;
uniform vec3 lichen_yellow : source_color = vec3(0.62, 0.60, 0.36);
uniform vec3 lichen_grey : source_color = vec3(0.66, 0.67, 0.60);
uniform vec3 lichen_black : source_color = vec3(0.25, 0.245, 0.235);
uniform vec3 soil : source_color = vec3(0.55, 0.43, 0.28);
// Where the ground meets the model (its own height, before the instance's scale).
uniform float foot_y = 0.0;

// Mean of the baked colour and of the grain (linear): dividing by them makes both a modulation around 1.
const float OWN_MEAN = 0.45;
const float GRAIN_MEAN = 0.45;
// The crystals are gone past this distance (m): smaller than a pixel, they would only show their tile.
const vec2 GRAIN_RANGE = vec2(14.0, 55.0);
// Past this distance (m) a crust is smaller than a pixel: the rock takes the share of it they cover.
const vec2 CRUST_RANGE = vec2(35.0, 110.0);
const float SHARPNESS = 6.0;

varying vec3 l_pos;
varying vec3 l_nrm;
varying vec3 axis_x;
varying vec3 axis_y;
varying vec3 axis_z;
varying float foot_h;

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
	foot_h = (VERTEX.y - foot_y) * sc;
	if (fade_end_m > 0.0) {
		float away = length((fade_cell - nova_cam_cell) + (fade_rest - nova_cam_rest) + INSTANCE_CUSTOM.xyz);
		VERTEX *= 1.0 - smoothstep(fade_end_m * (1.0 - FADE_BAND), fade_end_m, away);
	}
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
	// The scanned face, read twice (another size, another place) and swapped by patches: no tile shows.
	float s = 1.0 / face_tile_m;
	vec3 q = l_pos * 0.77 + vec3(1.7, 3.1, 4.3);
	float swap = smoothstep(0.42, 0.58, noise(l_pos * 0.31));
	vec4 fx = mix(texture(face, l_pos.zy * s), texture(face, q.zy * s), swap);
	vec4 fy = mix(texture(face, l_pos.xz * s), texture(face, q.xz * s), swap);
	vec4 fz = mix(texture(face, l_pos.xy * s), texture(face, q.xy * s), swap);
	vec4 f = fx * w.x + fy * w.y + fz * w.z;
	vec3 bend = slope(fx.rg - 0.5, fy.rg - 0.5, fz.rg - 0.5, w) * 2.0 * face_relief;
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
	float light = f.b * 2.0 - 1.0;
	vec3 masks = texture(own_masks, UV).rgb;
	vec3 rock = tint * pow(texture(own_albedo, UV).rgb / OWN_MEAN, vec3(own_contrast)) * grain;
	// the hollows of the face hold rust and dust, its fresh edges are pale
	rock *= mix(vec3(1.0), light > 0.0 ? vec3(1.42, 1.40, 1.36) : vec3(0.36, 0.30, 0.25), min(abs(light) * face_light, 1.0));
	// The lichens: the piece says how dense, their crusts say where, down to the centimetre.
	float c = 1.0 / crust_tile_m;
	vec3 crust = texture(crusts, l_pos.zy * c).rgb * w.x + texture(crusts, l_pos.xz * c).rgb * w.y + texture(crusts, l_pos.xy * c).rgb * w.z;
	float far = smoothstep(CRUST_RANGE.x, CRUST_RANGE.y, away);
	float shade = (0.72 + 0.28 * dot(grain, vec3(0.333)) + 0.5 * light) * (0.6 + 0.8 * crust.b);
	vec2 dense = masks.gb + (f.a - 0.5) * 0.25 * step(0.02, masks.gb);
	vec2 cover = mix(smoothstep(crust.rg * 1.25 - 0.03, crust.rg * 1.25 + 0.05, dense), smoothstep(0.1, 1.0, dense), far);
	rock = mix(rock, tint / 0.6 * mix(lichen_yellow, lichen_grey, smoothstep(0.35, 0.65, noise(l_pos * 0.7 + 11.0))) * shade, cover.x * 0.75);
	rock = mix(rock, tint / 0.6 * lichen_black * shade, cover.y * 0.72);
	// earth splashed on the foot
	float foot = 1.0 - smoothstep(0.0, 0.9, foot_h + (f.a - 0.5) * 1.2);
	rock = mix(rock, tint / 0.6 * soil * shade * 0.8, foot * 0.55);
	ALBEDO = clamp(rock, vec3(0.0), vec3(1.0));
	// The grass and the next rock send light back under the overhangs: never the black of a cellar.
	AO = mix(0.6, 1.0, masks.r) * clamp(0.80 + 0.6 * (f.a - 0.2), 0.55, 1.0);
	AO_LIGHT_AFFECT = 0.25;
	ROUGHNESS = 0.93 - 0.06 * cover.y;
	// soaked by the rain (CloudSky)
	ALBEDO *= mix(vec3(1.0), 0.60 + 0.28 * ALBEDO, wet_ground.x);
	ROUGHNESS = mix(ROUGHNESS, min(ROUGHNESS, 0.40), wet_ground.x * 0.85);
	METALLIC = 0.0;
	SPECULAR = 0.35;
	vec2 nm = texture(own_normal, UV).rg * 2.0 - 1.0;
	vec3 n = normalize(TANGENT * nm.x + BINORMAL * nm.y + NORMAL * sqrt(max(1.0 - dot(nm, nm), 0.0)));
	NORMAL = normalize(n + axis_x * bend.x + axis_y * bend.y + axis_z * bend.z);
}
