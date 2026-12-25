// The scalp under a head of hair's strands (HairGroom._shell, style "scalp"): the skin there is seen through
// the hairs, darkened by their roots and by their shade, never a painted cap. A layer half a millimetre over
// the skin, blended: as opaque as the hair is dense (COLOR.a), fading out over the whole hairline -- where an
// opaque cap appeared at a density of 0.85 and drew a hard edge 1.5 cm in from the hairline, with stippled
// specks along it.
//
// The vertex colour: R, G = how far it is from the parting's line and past its end (HairGroom.PART_TOLD), B = how much of the
// skin hair as long as it is there hides (HairGroom.HIDES_OVER: a buzz cut or clipped sides are this shade alone, lighter the
// shorter they are), A = the hair's density there. Drawn before the strands (render_priority -1, CharacterMaterials), writing
// no depth: the strands blend over it.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, diffuse_burley, specular_schlick_ggx;
// The air and the wind's dust between the eye and the hair (air_between, its uniforms copied by
// AtmosphereRenderer.share_air), laid through FOG: hair is see-through and writes no depth at its edges, so the
// aerial pass hazed the ground behind it and none of it -- a bright halo round every head in a storm.
#include "res://scenes/_universe/environment/atmosphere_common.gdshaderinc"
#include "res://scenes/_universe/environment/weather_common.gdshaderinc"
#include "res://scenes/_universe/environment/dust_layer.gdshaderinc"
#include "res://scenes/_universe/environment/air_between.gdshaderinc"
// The dust sea fades the hair as the aerial pass fades the body under it (sea_fog_near_eye; DustSea values
// sent by AtmosphereRenderer with the air): a head stayed crisp over a body the sea had hidden.
#include "res://scenes/planet/weather/dust_sea_light.gdshaderinc"

#include "res://assets/_universe/characters/human/shaders/human_hair_bsdf.gdshaderinc"
#include "res://assets/_universe/characters/human/shaders/human_lamp.gdshaderinc"

// One dot per hair, tiling (hair_shell.png): G = a random value per hair. Read filtered: from a few pixels
// away a scalp's roots are a shade, not specks.
uniform sampler2D dot_texture : filter_linear_mipmap, repeat_enable;
// Tiles of the dot texture in a metre of scalp (UV: metres over the scalp, HairGroom._shell).
uniform float tiling : hint_range(1.0, 400.0) = 20.0;
// How much lighter or darker hair is from one tuft to the next where this layer is all there is of it, 0..1: even, a cut of a
// few millimetres was a china bowl over the skull.
uniform float tuft_variation : hint_range(0.0, 1.0) = 0.3;
// The tufts' two sizes (m).
const vec2 TUFTS = vec2(0.005, 0.013);
// How much of the skin the roots and the hairs' shade hide where the hair is dense, 0..1: lower = the skin
// shows between the hairs (a parting, a thin crown), higher = a full head of hair.
uniform float scalp_cover : hint_range(0.0, 1.0) = 0.97;
// How the cover follows the density, from the hairline in: 1 = in proportion, higher = the cover comes in
// later (more skin at the hairline), lower = sooner.
uniform float cover_curve : hint_range(0.3, 3.0) = 1.3;
// How much darker than the hair colour the roots are, 0..1: the light barely reaches the skin under the hair.
uniform float root_shadow : hint_range(0.0, 1.0) = 0.45;
// Half the width of a parting (m) where it is widest: the scalp is drawn there over the skin, for the skin in the hair's
// shade was a line of orange. Higher = a wider parting.
uniform float part_width : hint_range(0.0, 0.01) = 0.0022;
// The scalp along it, on the lightest skin and on the darkest: paler than the face, for it never sees the sun.
uniform vec3 scalp_light : source_color = vec3(0.77, 0.65, 0.57);
uniform vec3 scalp_dark : source_color = vec3(0.27, 0.19, 0.15);
// How much of the skin under it is hidden along the line, 0..1.
uniform float part_cover : hint_range(0.0, 1.0) = 0.65;
// How much of the light a parting loses to the hair that rises on both sides of it, 0..1: all of what comes from the side,
// none of what comes straight down on it. Higher = a darker line.
uniform float part_shade : hint_range(0.0, 1.0) = 0.7;
// How much of a parting the roots and the hairs that leave it hide, 0..1: they cross it as fine dark lines. Higher = more
// hidden.
uniform float part_crossed : hint_range(0.0, 1.0) = 0.6;
// HairGroom.PART_TOLD; HairPortraitNative's PartStray and PartWave (m), the same line as the hairs'.
const vec2 PART_TOLD = vec2(0.02, 0.16);
const float PART_STRAY = 0.0006;
const float PART_WAVE = 0.031;
// How much darker than the hair colour, 0..1 (as the other hair shaders).
uniform float darken : hint_range(0.0, 1.0) = 0.0;
// How much lighter or darker the roots vary from one spot to the next, 0..1.
uniform float strand_variation : hint_range(0.0, 1.0) = 0.25;
// How much the ambient light is dimmed under the hair, 0..1.
uniform float ambient_shade : hint_range(0.0, 1.0) = 0.6;
// Strength of the roots' highlights, 0..2 (1 = Karis' hair): faint, under the hair.
uniform float spec_strength : hint_range(0.0, 2.0) = 0.05;
// How rough the roots are, 0..1.
uniform float roughness : hint_range(0.1, 1.0) = 0.6;
// How far light wraps around the head, 0..1.
uniform float wrap : hint_range(0.0, 1.0) = 0.1;

// ── Per avatar ──────────────────────────────────────────────────────────────────────────────────────
// Linear hair colour (CharacterAppearance.hair_colour). Index 9, the characters' 8..11.
instance uniform vec4 hair_colour : instance_index(9) = vec4(0.1, 0.07, 0.05, 1.0);
// x = the skin's tone (human_skin.gdshader). Index 8.
instance uniform vec4 skin_look : instance_index(8) = vec4(0.2, 0.5, 0.0, 0.5);

varying vec3 hair_direction;
varying float bare;  // how much of the scalp is seen along a parting, 0..1
varying float fair;  // how light the hair is, 0..1

float scalp_random(vec2 cell) {
	return fract(sin(dot(cell, vec2(12.9898, 78.233))) * 43758.5453);
}

float scalp_noise(vec2 at) {
	vec2 cell = floor(at);
	vec2 in_cell = smoothstep(vec2(0.0), vec2(1.0), fract(at));
	return mix(mix(scalp_random(cell), scalp_random(cell + vec2(1.0, 0.0)), in_cell.x),
			mix(scalp_random(cell + vec2(0.0, 1.0)), scalp_random(cell + vec2(1.0, 1.0)), in_cell.x), in_cell.y);
}

// How much of the scalp is seen at a point [at] (m: across the parting's line, along it from its end), 0..1: a line that
// strays, wide here and closed there, its edges broken by the roots of the hairs that leave it to either side.
float parted(vec2 at) {
	float wave = at.y / PART_WAVE * TAU;
	float across = abs(at.x - PART_STRAY * (0.8 * sin(wave) + 0.2 * sin(wave * 2.7)));
	float wide = part_width * (0.45 + 0.55 * scalp_noise(vec2(at.y / 0.009, 3.0)));
	float roots = scalp_noise(vec2(at.x / 0.0018, at.y / 0.0006));
	float hairs = scalp_noise(vec2(at.x / 0.004 + (at.x > 0.0 ? 40.0 : 0.0), at.y / 0.00035));
	return (1.0 - smoothstep(0.0, wide, across + (roots - 0.4) * 0.001)) * smoothstep(0.0, 0.02, at.y)
			* (1.0 - part_crossed * smoothstep(0.35, 0.65, hairs));
}

// 1 = its hairs are drawn over it one by one, the shortest too (HairPortrait): it is what little light reaches the skin
// between them, no longer the hairs as well.
uniform float hairs_over : hint_range(0.0, 1.0) = 0.0;
// Under those hairs it hides less, by this power of what hair as long hides.
const float UNDER_HAIRS = 1.3;
// Farther off, from hair that hides the first share of the skin to hair that hides the second, it hides all of it: its first
// strands (HairCut.SHAVED_BELOW, 9 mm) are wide and far apart, flecks where they were seen against the skin.
const vec2 HIDES_ALL = vec2(0.7, 0.87);
// How much of the scalp seen between the hairs is drawn by this layer, dull, 0..1: the skin's own shone through a cut of a few
// millimetres as a bald man's.
const float SCALP_DULL = 0.7;
// ... and is this much of its shade: it is seen between them for the hairs they are not.
const float SHADE_BETWEEN = 0.5;
// How much lighter the fairest hair is than its own colour there: it passes the light on from hair to hair.
const float FAIR_LIGHT = 0.35;

// The engine simplifies the skin and this layer over it each on its own, by an error of up to this many pixels: from three
// metres on, the skin came through it in pale patches.
global uniform float mesh_lod_threshold;
// It is drawn as much nearer the eye than it is, the more so the more aslant it is seen, up to so many metres (less than an
// ear stands off the head). (Nearer, not farther off the head: its two edges where the skin's square is cut would part.)
const float CLEAR_AT_MOST = 0.015;

void vertex() {
	vec3 at = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	bool flat_view = PROJECTION_MATRIX[3][3] > 0.5;
	float pixel = (flat_view ? 2.0 : -at.z * 2.0) / abs(PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	vec3 to_eye = flat_view ? vec3(0.0, 0.0, 1.0) : -normalize(at);
	float facing = max(dot(normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz), to_eye), 0.2);
	at += to_eye * min(mesh_lod_threshold * pixel / facing, CLEAR_AT_MOST);
	POSITION = PROJECTION_MATRIX * vec4(at, 1.0);
	// Fair hair lights its own roots, dark hair does not: the shade under it was brown specks.
	fair = smoothstep(0.02, 0.35, dot(hair_colour.rgb, vec3(0.2126, 0.7152, 0.0722)));
}

void fragment() {
	vec3 air_light;
	vec3 air_t;
	air_between(SCREEN_UV, FRAGCOORD.xy, normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz), length(VERTEX),
			air_light, air_t);
	float air_cover = 1.0 - dot(air_t, vec3(1.0 / 3.0));
	FOG = vec4(air_cover > 1e-4 ? air_light / air_cover : vec3(0.0), air_cover);
	float density = COLOR.a;
	float grain = texture(dot_texture, UV * tiling).g;
	// (At the rim of a sliver of a triangle MSAA reads it outside of what its corners say.)
	float told = clamp(COLOR.b, 0.0, 1.0);
	float hides = mix(mix(told, 1.0, smoothstep(HIDES_ALL.x, HIDES_ALL.y, told)), pow(told, UNDER_HAIRS), hairs_over);
	// (Seen aslant, through as much more of it: half the way is the eye's.)
	hides = 1.0 - pow(1.0 - min(hides, 0.999), 0.5 + 0.5 / max(dot(NORMAL, VIEW), 0.25));
	// What it does not hide is the scalp, for the most part this layer's own.
	float scalp = (1.0 - hides) * SCALP_DULL;
	ALPHA = scalp_cover * pow(clamp(density, 0.0, 1.0), cover_curve) * (hides + scalp);
	// The blackest hair's colour, as the strands' (human_hair_strands).
	vec3 base = mix(max(hair_colour.rgb, vec3(0.004, 0.0035, 0.003)), vec3(0.012, 0.01, 0.009), darken);
	base *= 1.0 + (grain - 0.5) * 2.0 * strand_variation;
	// (Each size told apart until a pixel is as large.)
	vec2 seen = 1.0 - smoothstep(vec2(0.35), vec2(1.0), vec2(length(fwidth(UV))) / TUFTS);
	float tufts = (scalp_noise(UV / TUFTS.x + 100.0) - 0.5) * seen.x + (scalp_noise(UV / TUFTS.y + 200.0) - 0.5) * seen.y;
	base *= 1.0 + tufts * 2.0 * tuft_variation * (1.0 - hairs_over);
	vec2 at_part = vec2(COLOR.r * 2.0 - 1.0, COLOR.g * 1.125 - 0.125) * PART_TOLD;
	bare = abs(at_part.x) < 0.008 ? parted(at_part) * smoothstep(0.1, 0.7, density) : 0.0;
	ALPHA = mix(ALPHA, part_cover, bare);
	ALPHA *= sea_fog_near_eye(length(VERTEX));
	float shade = (1.0 - fair) * mix(SHADE_BETWEEN, 1.0, hairs_over);
	float hairs = hides / (hides + scalp);
	vec3 skin = mix(scalp_light, scalp_dark, pow(skin_look.x, 0.6));
	ALBEDO = mix(mix(skin, base * (1.0 + FAIR_LIGHT * fair) * (1.0 - root_shadow * shade), hairs), skin, bare);
	AO = 1.0 - ambient_shade * mix(shade * hairs, part_shade, bare);
	hair_direction = normalize(TANGENT + NORMAL * 0.3);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}

void light() {
	vec3 lit = lamp_colour(LIGHT_COLOR, LIGHT_IS_AREA, LIGHT_AREA_DIFFUSE_MULTIPLIER, dot(NORMAL, LIGHT)) * ATTENUATION;
	float faces = dot(NORMAL, LIGHT);
	lit *= 1.0 - bare * part_shade * (1.0 - smoothstep(0.4, 1.0, faces));
	lit *= smoothstep(-0.25, 0.15, faces);  // (a hair passes the light on, the skull does not)
	DIFFUSE_LIGHT += lit * hair_scatter(hair_direction, NORMAL, LIGHT, wrap);
	SPECULAR_LIGHT += lit * hair_highlights(hair_direction, VIEW, LIGHT, ALBEDO, roughness, radians(3.0),
			spec_strength, 1.0, 1.0);
}
