// Human skin, close up, on the Vitruvian body.
//
// One set of maps per body zone (face, torso, arms, legs), shared by every avatar; what differs from one
// person to the next is a few numbers (skin_look, and the details of human_skin_detail.gdshaderinc). Colour: a light and a dark painted skin mixed by the
// person's tone. Relief: the sculpt's normal map, old-age wrinkles faded in with age, and a tiling micro
// relief of pores. Roughness from its map.
//
// The lighting is MatMADNESS's Human Shaders skin (MIT, see HUMAN_SHADERS_LICENSE.md;
// https://github.com/matmadness/HumanShaders), adapted: light scatters under skin, so it is lit by a blurred
// normal (the normal map read at a coarser mip) and wrapped past the terminator, the red a little further --
// soft, reddish shadow edges without a screen-space pass doing all the work -- and the highlight is two
// lobes, a sharp one over a broad one, as oily skin shows.
// Godot's own subsurface pass (skin mode) and transmittance through thin parts stay on top.
//
// What is fine on a skin -- its pores, its lines, its specks -- is DARK, hardly redder: its red falls with its green and blue
// (mark_hue). Spared the red, as they once were here, they made a skin of red spots.
//
// Costs one more normal-map read per light and pixel: human_skin_far.gdshader takes over at a distance.
// Opaque and depth-writing: an avatar must hide what is behind it from depth-reading effects (mine dust).
shader_type spatial;
render_mode sss_mode_skin, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Base colour of light skin (this zone's UV layout).
uniform sampler2D albedo_light : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
// Base colour of dark skin, same layout.
uniform sampler2D albedo_dark : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
// Relief of the skin (tangent-space normal map).
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
// Old-age wrinkles (tangent-space normal map), added with the person's age: the body's only. The face's was one sculpt's,
// with a ridge down from each corner of the mouth like a scar; a face has its own lines (human_skin_detail's line_maps).
uniform sampler2D age_normal_texture : hint_normal, filter_linear_mipmap, repeat_disable;
// Roughness map, 0..1.
uniform sampler2D roughness_texture : hint_roughness_r, filter_linear_mipmap, repeat_disable;
// Tiling micro relief of the pores: normal in red / green, occlusion in blue (Human Shaders, MIT).
uniform sampler2D micro_detail_texture : filter_linear_mipmap_anisotropic, repeat_enable;
// How many times the micro relief repeats over the zone's UV square.
uniform float micro_scale = 60.0;
// Micro relief strength, 0..1.
uniform float micro_normal_strength : hint_range(0.0, 1.0) = 0.6;
// Darkening in the pores, 0..1 (with grain_pores, pore_marks and GRAIN_DARKNESS the lightness of a forehead's grain: as uneven as on the
// studio photos of 42 people, at each size from 0.7 to 2.5 mm: tools/character/face_survey/skin_patches.py).
uniform float micro_ao_strength : hint_range(0.0, 1.0) = 0.15;
// The skin's grain, tiling (tools/character/skin_detail/make_skin_grain.py): R = blood showing unevenly (0.5 = none),
// G = pigment specks (0.5 = none), B = pores (1 = none), A = sheen (0.5 = the roughness map's).
uniform sampler2D grain_texture : filter_linear_mipmap_anisotropic, repeat_enable;
// How many times the grain repeats over the zone's UV square (a face's square is a head: ~7 cm a tile at 6).
uniform float grain_scale = 6.0;
// How much the blood's mottling shows, 0..2: 0 = the painted skin, even as a doll's.
uniform float grain_blood : hint_range(0.0, 2.0) = 1.0;
// How much the pigment's specks show, 0..3.
uniform float grain_pigment : hint_range(0.0, 3.0) = 1.0;
// The face's own pores and fine lines, as dark marks in its colour (tools/character/skin_detail/bake_face_pores.py): red,
// 0.5 = the skin's own lightness. The face's only (smile_map = 1 there).
uniform sampler2D pore_texture : filter_linear_mipmap_anisotropic, repeat_disable;
// How much of them shows, 0..2.
uniform float pore_marks : hint_range(0.0, 2.0) = 0.45;
// How dark the pores' pits are, 0..1.
uniform float grain_pores : hint_range(0.0, 1.0) = 0.2;
// How far the sheen varies from place to place (roughness, +-), 0..0.5.
uniform float grain_sheen : hint_range(0.0, 0.5) = 0.12;
// How uneven a face's shine is over patches of 3 to 10 mm (roughness, either way): skin is oilier here than there, and an even
// shine over a forehead was a mask's.
uniform float sheen_patches : hint_range(0.0, 1.0) = 0.18;
// How far a face's skin swells and dips over 3 to 10 mm (m, from the grain's blotches): under a light from the side a real
// cheek is not a sphere's. 0 = smooth between its pores.
uniform float swell_height = 0.00025;
// The zone's own shade (tools/character/skin_detail/bake_face_ao.py): 1 = open to the sky, 0 = shut in a fold. The
// face's only; white elsewhere.
uniform sampler2D occlusion_texture : hint_default_white, filter_linear_mipmap, repeat_disable;
// How much of that shade dims the lights too (the ambient light takes all of it), 0..1.
uniform float occlusion_on_lights : hint_range(0.0, 1.0) = 0.45;
// The same on the lips: closed, they shade each other down to the line between them, whatever the light.
uniform float occlusion_on_lips : hint_range(0.0, 1.0) = 1.0;
// How much of the skin's shine a colour worn on them leaves the lips, and how rough they are then, over what they are bare: on FFHQ's women
// with a lipstick the brightest 2 % of the lower lip are 0.66 (ln) lighter than its middle, 0.57 on bare lips. Whole and as rough as
// they are, that shine lay over the lower lip as a white veil: it was a fifth lighter than theirs, and its red paler by 6 (Lab's a).
uniform float lip_paint_shine : hint_range(0.0, 2.0) = 0.55;
uniform float lip_paint_roughness : hint_range(0.3, 1.5) = 0.82;
// How much of that shade is kept, 0..1. It is the neutral face's: on a nose made wide or a jaw made heavy the folds
// it darkens are no longer there, and at full strength it drew a dark band across the nose's wings.
uniform float occlusion_strength : hint_range(0.0, 1.0) = 0.8;
// Relief strength: 1 = as baked, lower = smoother skin.
uniform float normal_strength : hint_range(0.0, 2.0) = 1.5;
// How much of the sculpt's relief, and of the pores' (their micro relief and their pits), a woman's skin keeps, 0..1
// of a man's (skin_look.w): hers is finer, and with a man's relief her cheek sparkled under a lamp. The cheeks'
// lightness high-passed at 3 % of the distance between the eyes, on European faces of FFHQ remade from their
// photo: 0.87 on the photos of 28 women and 1.16 on those of 14 men, 1.47 and 1.38 on their renders with one relief
// for all, 1.01 and 1.29 with these (1.15 for the women at 0.75 and 0.4). (female_pores: human_skin_detail.)
uniform float female_relief : hint_range(0.0, 1.0) = 0.6;
// How uneven her shine is, and how much her skin swells, 0..1 of a man's, and how much duller it is (its roughness, over the map's). With
// a man's shine a cheek of twenty was crackled in patches, like wet leather, and looked ten years older: 1.15 to 1.27 times the contrast
// photos of women of that age have from 0.6 to 5 mm, and 1.4 to 1.5 beside the nose; a man's is right (skin_texture_measure.py, 2026-12-26).
uniform float female_sheen : hint_range(0.0, 1.0) = 0.35;
uniform float female_dullness : hint_range(1.0, 1.5) = 1.15;
// Roughness multiplier over the map: lower = oilier, shinier skin.
uniform float roughness_scale : hint_range(0.0, 2.0) = 1.0;
// Roughness added to the map: the sculpt's map alone reads as wet skin under a hard sun.
uniform float roughness_floor : hint_range(0.0, 1.0) = 0.1;
// Specular level, 0..1 (0.5 = 4 % reflectance; skin is about 0.35).
uniform float specular_level : hint_range(0.0, 1.0) = 0.4;
// How blurred the normal that lights the skin is (mip levels): higher = softer, waxier skin. Half of it where the engine's
// own scattering is on, which blurs the light once more (CharacterMaterials).
uniform float skin_smoothness : hint_range(0.0, 10.0) = 3.2;
// Width of the light's fall-off past the terminator: higher = softer shadow edges.
uniform float falloff_softness : hint_range(0.7, 2.0) = 1.0;
// Subsurface scattering strength of the engine's skin pass, 0..1.
uniform float sss_strength : hint_range(0.0, 1.0) = 0.3;
// How much more or less a fine dark mark (a pore, a speck, a line) takes of each colour than it does of green: scattered, the light
// round it fills it in, the red furthest, and it shows redder and yellower than it is. In a studio a mark reddens (ln red/green) by a
// quarter to a third of what it darkens on a forehead, by 0.4 to 0.5 on a cheek; so do ours with this. Where the red was left alone, by
// as much as it darkened: spots. (With no scattering a mark has to be drawn as red as it shows: CharacterMaterials.)
uniform vec3 mark_hue = vec3(2.2, 1.0, 0.8);
// The same of a wrinkle, on the brow and about the eyes: on the 601 faces of FFHQ whose lines were traced by hand they take half to three
// quarters as much of the red as of the green, and 1.13 to 1.3 times as much of the blue (ln: lines_stats.py hue); with a pore's hue ours
// took 1.3 to 1.4 times. The lines beside the mouth, on the cheeks and on the chin are wider and have mark_hue: in a studio they take 0.7 to
// 0.75 of the red and 1.25 to 1.4 times of the blue; with this one they were blue-grey bars, with fold_hue orange ones (0.35 and 1.55).
uniform vec3 line_hue = vec3(2.2, 1.0, 0.45);
// The same of the lids' folds. On FFHQ's women under 35 a fold is a brown line, a quarter darker than the lid about it (ln) and 0.07 redder;
// ours, with the red spared (0.9), was an orange one, as light as the lid.
uniform vec3 lid_hue = vec3(1.35, 1.0, 0.85);
// The same of a smile's folds beside the mouth, too wide for the scattered light to fill in: on 240 smiles of people of 18 to 27 they take
// two thirds as much of the red as of the green, and a fifth more of the blue (tools/character/face_survey/fold_measure.py).
uniform vec3 fold_hue = vec3(1.1, 1.0, 1.05);
// How open to the sky (occlusion_texture) the skin must be to scatter fully: under it, in a hollow, less and less.
uniform float sss_open : hint_range(0.0, 1.0) = 0.5;
// Colour of light that passes through thin parts (ears, fingers) when backlit.
uniform vec4 transmittance_color : source_color = vec4(0.85, 0.3, 0.22, 1.0);
// Thickness (m) under which back light still passes through.
uniform float transmittance_depth = 0.08;
// Extra back light passed through thin parts, 0..1.
uniform float transmittance_boost : hint_range(0.0, 1.0) = 0.15;
// How much further the red of a sun's light reaches into its shadow's edge than its green and blue, 0..1: the
// light that enters the skin beside a shadow comes out inside it, red.
uniform float shadow_bleed : hint_range(0.0, 1.0) = 0.3;
// How much of the skin's shine the eyelids lack, 0..1: they have next to no oil, and the sculpt's drew a white patch under
// each eye and a white line along its rim (what shines there is the tear film, human_eye_wet.gdshader).
uniform float lid_dullness : hint_range(0.0, 1.0) = 0.7;
// The least roughness the eyelids have, 0..1.
uniform float lid_roughness : hint_range(0.0, 1.0) = 0.55;
// Roughness added towards the silhouette (alpha, at the very edge): 0 = a wet rim under a back light.
uniform float grazing_roughness : hint_range(0.0, 1.0) = 0.5;
// Roughness added where the relief changes within a pixel (alpha per unit of the normal's variance): 0 = sparkles.
uniform float spec_antialias : hint_range(0.0, 4.0) = 1.0;
// Soft light the face's down catches along the silhouette, 0..1.
uniform float fuzz : hint_range(0.0, 1.0) = 0.12;
// How much the old-age wrinkles' relief is deepened over its map (which is shy), 1 = as painted.
uniform float age_relief : hint_range(0.0, 6.0) = 1.4;
// How much of the wrinkles', the expression lines' and a smile's folds' relief the light scattered in the skin
// follows, 0..1. At 0 they are in the lights' shine alone, thin bright lines, and an old face is smooth under any lamp.
uniform float line_scatter : hint_range(0.0, 1.0) = 0.5;

// ── Per avatar (HumanAppearance) ────────────────────────────────────────────────────────────────────
// x = skin tone (0 lightest .. 1 darkest), y = nothing yet, z = age wrinkles (0 none .. 1 full),
// w = how much of a man the body is (0 a woman .. 1 a man).
// instance_index is explicit (Godot allows 0..15): the instance uniform buffer is shared by every
// material of an instance, and indexless uniforms collide (see terrain_blend.gdshader, which holds
// 11..15). The characters own 8..10.
instance uniform vec4 skin_look : instance_index(8) = vec4(0.2, 0.5, 0.0, 0.5);

// How much of the skin's shine a beard keeps off it where it is thickest, 0..1: lower = the skin shines through a moustache.
uniform float beard_dullness : hint_range(0.0, 1.0) = 0.9;

#include "human_skin_detail.gdshaderinc"
#include "human_skin_flaws.gdshaderinc"
#include "human_skin_cleft.gdshaderinc"
#include "human_lamp.gdshaderinc"
#include "human_skin_light.gdshaderinc"

// The dark skin comes in early along the tone: a middle tone is a brown skin, not a tanned light one.
const float TONE_CURVE = 0.6;
// What the grain's pigment (0.5 = none) and the pores' marks darken the skin by, in ln(lightness).
const float GRAIN_DARKNESS = 0.063;
const float PORE_SPAN = 0.6;
// The means of the grain's pits and of the micro relief's shade: they are uneven round the skin's own colour, not a shade over it.
const float PITS_MEAN = 0.938;
const float MICRO_MEAN = 0.5456;
// How much of the skin's fine marks (its pores, their pits, its specks) a whole foundation covers. On FFHQ's women under 35 a forehead
// is a quarter less uneven at 1.3 to 2.5 mm, in lightness as in red, where the eyes are made up; most of those wear less than a whole one.
const float FOUNDATION_COVERS = 0.45;
// How much stronger the marks are on a dark skin (twice a light one's on photos) and on the oldest (half as much again, some
// of it their wrinkles'), and how strong on a woman's.
const float MARKS_DARK_SKIN = 0.8;
const float MARKS_AGED = 0.35;
const float MARKS_FEMALE = 0.87;

varying mat3 tangent_frame;
varying vec2 micro_slope;
varying vec2 line_slope;
varying vec2 cleft_slope;
varying float melanin;
varying float spec_variance;
varying float spec_occlusion;
// How much duller than skin what the eyes wear is: a powder, or an ink. As shiny as the lid under it, a black line was a grey one.
const float EYE_PAINT_DULLNESS = 0.6;
varying vec3 surface_normal;
varying float sculpt_relief;

// A tangent-space slope (xy of a normal map, -1..1) as a view-space normal.
vec3 to_view(vec2 slope) {
	return normalize(tangent_frame * vec3(slope, 1.0));
}

// The tangent-space slope of a height (m) that varies over the surface at (view space), frame = its tangents and normal.
vec2 skin_swell(float height, vec3 at, mat3 frame) {
	vec3 across = dFdx(at);
	vec3 down = dFdy(at);
	vec3 a = cross(down, frame[2]);
	vec3 b = cross(frame[2], across);
	float area = dot(across, a);
	vec3 rise = (dFdx(height) * a + dFdy(height) * b) / (abs(area) > 1e-12 ? area : 1e-12);
	return clamp(-vec2(dot(rise, frame[0]), dot(rise, frame[1])), vec2(-0.3), vec2(0.3));
}

void fragment() {
	tangent_frame = mat3(TANGENT, BINORMAL, NORMAL);
	surface_normal = NORMAL;
	melanin = skin_look.x;
	float dark = pow(melanin, TONE_CURVE);
	vec3 albedo = mix(texture(albedo_light, UV).rgb, texture(albedo_dark, UV).rgb, dark);
	float open_to_sky = texture(occlusion_texture, UV).r;
	albedo *= skin_hue;
	float lips;
	float bearded;
	float lined;
	vec2 lids;
	float painted;
	albedo = skin_details_colour(albedo, UV, melanin, true, lips, bearded, lined, lids, painted);
	SkinFlaws flaws = skin_flaws_at(UV);
	albedo *= flaws.tint;
	vec3 lines = skin_details_lines(UV, lined);
	vec3 smile = skin_details_smile(UV);
	vec3 cleft = skin_cleft(UV);
	// How much light reaches the skin: an expression line, a smile's folds and dimples are a little in shadow.
	float reached = 1.0 - mix(line_occlusion, lid_occlusion, lids.x) * min(lines.z, 1.0);
	// The grain, read twice, as it is and wider (turned, so the two never line up and neither's repeat shows): specks, on a
	// face laid elsewhere on each person; on the body, blotches of a few centimetres too (a face's are in its complexion).
	// More of it with age and with an uneven tone; a dark skin shows its blood less.
	vec2 grain_uv = UV * grain_scale + smile_map * skin_marks.z * vec2(37.0, 91.0);
	vec4 grain = texture(grain_texture, grain_uv);
	vec4 grain_wide = texture(grain_texture, mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * grain_uv * mix(0.29, 0.61, smile_map));
	float uneven_gain = (0.7 + skin_marks.y) * (1.0 + 0.8 * skin_look.z);
	if (smile_map < 0.5) {
		float blood = ((grain.r - 0.5) * 0.8 + (grain_wide.r - 0.5) * 1.6) * grain_blood * uneven_gain * mix(1.0, 0.4, melanin);
		albedo *= 1.0 - blood * vec3(0.022, 0.15, 0.13);
	}
	float specks = grain.g - 0.5 + (grain_wide.g - 0.5) * mix(0.5, 0.8, smile_map);
	float bare = 1.0 - FOUNDATION_COVERS * skin_marks.x * smile_map * (1.0 - lips);
	float marks = (1.0 + MARKS_DARK_SKIN * melanin) * bare;
	float dark_marks = -specks * GRAIN_DARKNESS * marks * grain_pigment * uneven_gain;
	if (smile_map > 0.5) {
		marks *= mix(MARKS_FEMALE, 1.0, skin_look.w) * (1.0 + MARKS_AGED * skin_look.z) * pore_marks * flaws.pores;
		dark_marks += (texture(pore_texture, UV).r - 0.50196) * PORE_SPAN * marks * (1.0 - flaws.smooth_skin);
	}
	sculpt_relief = mix(female_relief, 1.0, skin_look.w);
	float uneven_shine = mix(female_sheen, 1.0, skin_look.w);
	float pores = skin_details_pores(lips) * (1.0 - flaws.smooth_skin);
	vec4 micro = texture(micro_detail_texture, UV * micro_scale);
	float pits = mix(1.0, grain.b / PITS_MEAN, grain_pores * pores * bare) * mix(1.0, micro.b / MICRO_MEAN, micro_ao_strength * pores * bare);
	albedo *= pow(vec3(exp(dark_marks) * pits), mark_hue);
	albedo *= pow(vec3(reached), mix(UV.y < LINE_EYES ? line_hue : mark_hue, lid_hue, lids.x))
			* pow(vec3((1.0 - smile.z) * (1.0 - cleft.z)), fold_hue);
	reached *= (1.0 - smile.z) * (1.0 - cleft.z);
	float baked_shade = mix(1.0, open_to_sky, occlusion_strength);
	float open_sky = baked_shade * reached;
	ALBEDO = albedo * SHADE_TINT;
	AO = open_sky;
	AO_LIGHT_AFFECT = mix(occlusion_on_lights, occlusion_on_lips, lips);
	// (A line's two sides stand in each other's way: they shine no more than its bottom.)
	spec_occlusion = open_sky * (1.0 - line_dullness * min(lines.z, 1.0)) * (1.0 - line_sides * smoothstep(0.06, 0.3, length(lines.xy)))
			* (1.0 - beard_dullness * bearded)
			* (1.0 - lid_dullness * lids.x) * mix(1.0, lip_paint_shine, lips * lip_paint.a) * (1.0 - EYE_PAINT_DULLNESS * painted);
	// The reliefs, summed in tangent space (their slopes add).
	vec3 base = texture(normal_texture, UV).rgb * 2.0 - 1.0;
	micro_slope = (micro.rg * 2.0 - 1.0) * micro_normal_strength * pores;
	line_slope = lines.xy + smile.xy + flaws.slope;
	cleft_slope = cleft.xy / normal_strength;
	if (smile_map > 0.5) {
		// (None on the lips: its slope, not its height, which dropped at their edge and drew a dark line round them.)
		line_slope += skin_swell(textureLod(grain_texture, grain_uv.yx * 0.33, 4.0).r * swell_height * uneven_gain * uneven_shine,
				VERTEX, tangent_frame) * (1.0 - lips);
	}
	if (smile_map < 0.5) {
		line_slope += (texture(age_normal_texture, UV).rg * 2.0 - 1.0) * skin_look.z * age_relief;
	}
	vec3 n = normalize(vec3(base.xy * sculpt_relief + line_slope + micro_slope + cleft_slope, base.z));
	vec3 n_dx = dFdx(n);
	vec3 n_dy = dFdy(n);
	spec_variance = min(spec_antialias * normal_strength * normal_strength * (dot(n_dx, n_dx) + dot(n_dy, n_dy)), 0.25);
	NORMAL_MAP = n * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = normal_strength;
	// (The lips' too: made glossier, their creases drew white streaks down the lower one. Bare lips are satin.)
	ROUGHNESS = clamp(texture(roughness_texture, UV).r * roughness_scale * mix(female_dullness, 1.0, max(skin_look.w, lips))
			+ roughness_floor + ((grain.a - 0.5) * 2.0 * grain_sheen + (grain_wide.r - 0.5) * sheen_patches * smile_map) * uneven_shine
			+ (1.0 - grain.b) * 0.3, 0.05, 1.0);
	ROUGHNESS = mix(ROUGHNESS, max(ROUGHNESS, lid_roughness), lids.x) * mix(1.0, lip_paint_roughness, lips * lip_paint.a);
	SPECULAR = specular_level * (1.0 - EYE_PAINT_DULLNESS * painted);
	// Dark skin scatters less visibly: melanin absorbs before the light spreads.
	// (nor in a hollow: bright teeth scattered an orange rim onto the lips' dark inner edge)
	// (nor under the eyes' make-up, which lies on the skin: spread like the light in it, a line along the lashes was a brown blur)
	SSS_STRENGTH = sss_strength * mix(1.0, 0.55, melanin) * smoothstep(0.05, sss_open, baked_shade) * (1.0 - painted)
			* (1.0 - lids.y * smoothstep(0.39, 0.36, min(UV.x, 1.0 - UV.x)));
	SSS_TRANSMITTANCE_COLOR = transmittance_color;
	SSS_TRANSMITTANCE_DEPTH = transmittance_depth;
	SSS_TRANSMITTANCE_BOOST = transmittance_boost;
}

void light() {
	// A ceiling panel's light too (human_lamp): unasked for, it never came here.
	vec3 light_colour = lamp_colour(LIGHT_COLOR, LIGHT_IS_AREA, LIGHT_AREA_DIFFUSE_MULTIPLIER, dot(NORMAL, LIGHT));
	// A bump's facet that faces a light the surface itself turns its back to is in the surface's own shade: neither its shine (a
	// light behind the head drew white scratches along every wrinkle of the cheek) nor its folds (one from above, a bright
	// line over each eye).
	float facing = dot(surface_normal, LIGHT);
	// Diffuse: by a blurred normal, with the pores', the lines' and the chin's own relief over it, wrapped past the terminator.
	vec2 lines = line_slope * line_scatter * smoothstep(-0.05, 0.12, facing);
	vec2 slope = (textureLod(normal_texture, UV, skin_smoothness).rg * 2.0 - 1.0) * sculpt_relief + micro_slope + lines + cleft_slope;
	vec3 wrapped = skin_scattered(vec3(dot(to_view(slope * normal_strength), LIGHT)), melanin, falloff_softness);
	// A sun's shadow edge, red a little further in.
	vec3 reach = vec3(ATTENUATION);
	if (LIGHT_IS_DIRECTIONAL) {
		reach.r = pow(ATTENUATION, 1.0 - shadow_bleed * mix(1.0, 0.35, melanin));
	}
	DIFFUSE_LIGHT += skin_lit(wrapped * reach * light_colour);

	// The shine: rougher where the relief is finer than the pixels (spec_variance: else its facets sparkle), and towards the
	// silhouette: skin seen edge-on is down and flakes, a light behind the head drew a wet white line along the cheek.
	float edge = 1.0 - max(dot(NORMAL, VIEW), 0.0);
	float alpha = clamp(ROUGHNESS * ROUGHNESS + spec_variance + edge * edge * grazing_roughness, 0.0, 1.0);
	float horizon = smoothstep(-0.02, 0.22, facing);
	SPECULAR_LIGHT += skin_shine(NORMAL, VIEW, LIGHT, alpha, specular_level) * horizon * spec_occlusion * light_colour * ATTENUATION;
	// The down on a face: lit from behind or the side, it glows softly along the silhouette.
	float fuzz_light = fuzz * edge * edge * edge * smoothstep(-0.2, 0.6, dot(NORMAL, LIGHT));
	DIFFUSE_LIGHT += fuzz_light * ATTENUATION * light_colour;
}
