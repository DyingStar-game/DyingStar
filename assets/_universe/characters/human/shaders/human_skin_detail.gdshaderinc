// What makes one person's skin theirs, over the shared painted maps: their face's own complexion (complexion_maps),
// freckles, moles, a shaven beard and expression lines, an uneven tone and redness on the body -- each a per-avatar amount
// (CharacterAppearance skin details), drawn where the zone's region map allows it (tools/character/skin_detail).
// Included by human_skin.gdshader (everything) and human_skin_far.gdshader (colour only, no spots).

// Where each detail may show (skin_detail_<zone>_regions): R redness, G freckles, B the lids, A 1 where marks are allowed, 0.5
// where none are (the lids' rims, the nostrils), down to 0 on the lips.
uniform sampler2D region_texture : filter_linear_mipmap, repeat_disable;
// The face's lines, forehead to neck, in a few layouts (tools/character/skin_detail/make_face_lines.py): RG = their relief
// (tangent-space slopes, 0.5 = flat, LINE_SLOPE to either end), B = how deep in one the skin is (1 = smooth, 0 = the
// deepest). The face's only (smile_map = 1 there). Each part of a person's face has one of the layouts, one way round or the other.
uniform sampler2DArray line_maps : filter_linear_mipmap_anisotropic, repeat_disable;
const float LINE_LAYOUTS = 4.0;
const float LINE_SLOPE = 0.8;
// Which of them an expression deepens: R the forehead's, G the frown's, B those round the eyes, A those beside the mouth.
uniform sampler2D line_zone_texture : filter_linear, repeat_disable;
// How deep a person's lines are at rest where their complexion's alpha is 1 (ComplexionMaps.LINES_FULL).
const float LINES_FULL = 2.5;
// What a smile does to the skin: RG = its dimples (tangent-space slopes, 0.5 = flat), A = how much light its folds beside
// the mouth leave on it (1 = all). The face's only (smile_map = 1 there).
uniform sampler2D smile_texture : filter_linear_mipmap_anisotropic, repeat_disable;
// 1 where line_maps and smile_texture are set (the face), 0 elsewhere: an unset texture reads as steep slopes.
uniform float smile_map : hint_range(0.0, 1.0) = 0.0;
// How much of the dimples shows on a face at rest, 0..1 (all of them as it smiles).
uniform float dimple_at_rest : hint_range(0.0, 1.0) = 0.12;
// How much the dimples darken the skin in them (light reaches less into a hollow), 0..1.
uniform float dimple_occlusion : hint_range(0.0, 1.0) = 0.35;
// How much a full smile's folds do at their deepest, 0..1.
uniform float fold_occlusion : hint_range(0.0, 1.0) = 0.46;
// How much of that is left on a face lined all over, 0..1: its folds are there before it smiles.
uniform float fold_occlusion_lined : hint_range(0.0, 1.0) = 0.4;
// How much the deepest expression line darkens the skin in it, and how much of the lights' shine it keeps out, 0..1:
// a crease is a shadow before it is a relief -- its relief alone drew a thin line of light along each one.
uniform float line_occlusion : hint_range(0.0, 1.0) = 0.35;
// The same of the lids' folds, 0..1: skin lies over skin there, and what is under it hardly sees the light.
uniform float lid_occlusion : hint_range(0.0, 1.0) = 0.5;
uniform float line_dullness : hint_range(0.0, 1.0) = 0.9;
// The same of its sides: they drew a wet white stroke along every deep one, as from a corner of the mouth to the chin.
uniform float line_sides : hint_range(0.0, 1.0) = 0.8;
// Freckles across the zone's UV square: higher = smaller, more numerous (a face's square is a head).
uniform float freckle_scale = 115.0;
// Moles across the zone's UV square: higher = more, smaller.
uniform float mole_scale = 16.0;
// How much of a man's pores a woman's skin has, 0..1 (human_skin's female_relief tells how it was set).
uniform float female_pores : hint_range(0.0, 1.0) = 0.3;
// What pores as open as a man's leave of the skin's own colour: a man's skin is redder and a little darker than a woman's.
const vec3 PORES_TINT = vec3(1.0, 0.877, 0.877);
// How much a freckle darkens the skin at full strength, 0..1.
uniform float freckle_darkness : hint_range(0.0, 1.0) = 0.62;
// Redness everyone has on their hands and limbs, whatever their redness amount, 0..1 (a face's is its complexion's).
uniform float base_redness : hint_range(0.0, 1.0) = 0.25;
// The faces' complexions, a layer each (ComplexionMaps): what a person's own skin is over the painted one, which was
// everyone's, makeup and blotches with it. rgb = how much redder, greener, bluer it is there (log scale: 0.5 = as painted,
// COMPLEXION_RANGE from one end to the other); a = how deep their lines are there at rest, 0..1 of LINES_FULL.
uniform sampler2DArray complexion_maps : filter_linear_mipmap_anisotropic, repeat_disable;
// How much of a complexion shows, 0 (the painted skin) .. 1.
uniform float complexion_shown : hint_range(0.0, 1.0) = 1.0;
const float COMPLEXION_RANGE = 1.4;
// How many of the lips' fine vertical lines there are across the face's UV square. Their colour only: the sculpt has the
// creases themselves, and a second set of them over its own drew a comb, down onto the skin under the lower lip.
uniform float lip_crease_scale = 380.0;
// Where a man's beard grows (skin_detail_face_beard: how much of each zone, moustache, chin, cheeks, neck). The face's
// only.
uniform sampler2D beard_texture : hint_default_black, filter_linear_mipmap, repeat_disable;
// How thick a clean-shaven man's beard is in each of them, 0..1.
const vec4 SHAVEN_ZONES = vec4(1.0, 1.0, 0.8, 0.55);
// How much of the light a beard keeps off the skin under it where it is thickest, 0..1, under black hair and under
// white (which passes it on).
uniform float beard_shadow : hint_range(0.0, 1.0) = 0.75;
uniform float beard_shadow_fair : hint_range(0.0, 1.0) = 0.3;
// How much of the skin's own colour a beard takes off it where it is thickest, 0..1 (higher = greyer), and what grey is left: on
// photos a beard is less red than the cheeks over it (Lab a* 6.6 less at the moustache, 4 at the chin; 0.4 and 0.9 on ours without).
uniform float beard_greys : hint_range(0.0, 1.0) = 0.4;
const vec3 BEARD_GREY = vec3(0.96, 1.0, 0.84);
// How light the hairs that stand for a long beard's are, over their own colour, black ones and white ones: black hairs
// shade each other, white ones light each other.
const vec2 BEARD_DEPTH = vec2(0.35, 1.1);
// What a shaven beard multiplies the skin's colour by where it is thickest, on the man who shows it most (dark
// hair under a light skin, face_motion.y = 1): the cut hairs seen through the skin, darker and bluer.
uniform vec3 stubble_tint = vec3(0.62, 0.67, 0.73);
// The cut hairs themselves, tiling (tools/character/skin_detail/make_skin_grain.py): 1 = a hair, 0 = the skin between two.
uniform sampler2D stubble_texture : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
// How many times they repeat over the face's UV square, and how much of a shaven beard's hairs shows, 0..1.
uniform float stubble_scale = 6.0;
uniform float stubble_hairs : hint_range(0.0, 1.0) = 0.55;
// The share of the skin they cover: their mean, all there is of them from afar.
const float STUBBLE_COVER = 0.05;
// Age spots across the zone's UV square (higher = smaller, more numerous), and how much the darkest darkens the
// skin of the oldest face, 0..1: flat brown patches a face and the back of a hand gather from fifty on.
uniform float age_spot_scale = 30.0;
uniform float age_spot_darkness : hint_range(0.0, 1.0) = 0.42;

// ── Per avatar (HumanAppearance) ────────────────────────────────────────────────────────────────────
// Which of the complexion_maps is this person's (0 = the painted face as it is). Index 2.
instance uniform float complexion : instance_index(2) = 0.0;
// What the painted skins' colour is multiplied by, all over the body: this person's own (CharacterAppearance.skin_hue). Index 5.
instance uniform vec3 skin_hue : instance_index(5) = vec3(1.0);
// x = freckles, y = moles, z = how deep their chin's dimple is (human_skin_cleft), w = redness; 0..1. Index 12 (the characters own 8..13).
instance uniform vec4 skin_detail : instance_index(12) = vec4(0.0, 0.3, 0.0, 0.3);
// x = the foundation they wear, y = uneven tone, z = this person's seed (0..1), w = dimples (0..1).
instance uniform vec4 skin_marks : instance_index(13) = vec4(0.0, 0.3, 0.0, 0.0);
// x = how deep a smile folds the cheeks now, 0..1 (HumanAppearance.folds_of), y = how dark this person's shaven
// beard shows under the skin, 0..1 (HumanAppearance.stubble_of: none on a woman), w = the make-up of their eyes, a whole number:
// five bits for each channel of the shadow's colour (its square root), three for how much of it, two for the line along
// the upper lashes and two for that under the eye (CharacterAppearance.eye_paint). Index 14.
instance uniform vec4 face_motion : instance_index(14) = vec4(0.0);
// How much deeper than at rest the lines of the forehead, of the frown, round the eyes and beside the mouth are now, by what
// the face expresses (FaceLife), 1 = as deep as drawn. Index 4.
instance uniform vec4 face_lines : instance_index(4) = vec4(0.0);
// How thick the beard worn is in each of its zones, 0..1 (BeardGroom.zone_amounts); all 0 = none. Index 0.
instance uniform vec4 beard_zones : instance_index(0) = vec4(0.0);
// x = how much its moustache joins its chin beside the mouth, y = the share of the skin its hairs hide where it is thickest,
// as they are not drawn (their colour over the skin's), z = how much of its shadow the skin is in, w = how much the first
// is in the hairs seen one by one (stubble_texture) and not spread over the skin, 0..1. Index 1.
instance uniform vec4 beard_look : instance_index(1) = vec4(0.0);
// Linear hair colour (human_hair_strands.gdshaderinc). Index 9.
instance uniform vec4 hair_colour : instance_index(9) = vec4(0.1, 0.07, 0.05, 1.0);
// What the lids' rims, wet and thin over their blood, are to the painted ones: a pink, where those are orange.
uniform vec3 lid_rim_tint = vec3(0.98, 0.98, 1.10);
uniform vec3 lid_rim_temple = vec3(0.84, 0.98, 1.10);
// The eye's inner corner: the flap of skin between it and the eyeball, painted one salmon over 7 mm. Only its first 3 mm are flesh, in
// more shade than painted and less orange; the rest is the white of the eye going under it, darker than it is by the iris (its albedo
// there). From where to where along the face's square (across), and what is between the lids (down). As FFHQ's bare eyes are, on average
// (face_survey/eye_field.py: 0.18 off in the logarithm of the light); the skin round it is painted so (tools/character/vitruvian/eye_edges.py).
uniform vec3 corner_flesh_tint = vec3(0.50, 0.53, 0.55);
uniform vec3 corner_white = vec3(0.225, 0.176, 0.155);
const vec2 CORNER_FLESH_AT = vec2(0.4123, 0.4022);
const vec4 CORNER_BETWEEN = vec4(0.3655, 0.3675, 0.3775, 0.3800);
// What people's bare lips are over the painted skins', at four skin tones: redder (ln of red over green), more golden (green over blue),
// lighter (ln). Over the cheeks beside them (FFHQ, 891 adults of seven origins), fair people's were 0.2 too red, a boy's
// looked made up, and South Asian people's 0.25 not red enough and a third too light.
const vec4 LIP_TONES = vec4(0.12, 0.32, 0.65, 0.85);
const vec3 LIP_OWN[4] = { vec3(-0.17, 0.07, 0.0), vec3(0.0, 0.0, 0.0), vec3(0.28, 0.0, -0.16), vec3(0.12, 0.0, 0.0) };
// rgb = the colour the lips wear (linear albedo: CharacterAppearance.lip_tint, a lipstick or a tint), a = how much of
// the lips it covers, 0 (bare lips) .. 1. Index 7.
instance uniform vec4 lip_paint : instance_index(7) = vec4(0.0);

// Where a shadow goes on the lids, on one half of the face's square (the other is its mirror), of the least of it (x, y) to the most
// (z, w). Up, from the roots of the upper lashes (LASHES: across its middle, how far down it is there, how it leans, how it bends) to
// the brow's lower edge (BROW_EDGE: how far down at its highest, where that is, how it bends): whole up to the first of SHADOW_FADE of
// the way, gone from the second on. Across, from the inner corner: none before the first of SHADOW_ACROSS, whole from the second on, and
// gone little by little past the outer corner (SHADOW_ENDS: where it is gone, where it is whole still), towards which it rises
// (SHADOW_RISES: from where, how fast). Down, it goes round the outer corner, not under the rest of the eye (SHADOW_BELOW: from where on
// it is less, and none): SHADOW_FLOOR is how far down it goes beside the eye and how that leans, how softly it ends, and how far down it
// goes under the eye.
// Fitted to how much darker the lids of FFHQ's women who wear some are than bare ones, place by place (384 women told by eye, 2026-12-28):
// 0.1 off (ln). Half as much halfway to the brow, next to none under it, gone 12 mm out of the eye, the more of it the higher and the
// nearer the nose. It was two spots over the lid, whole up to their edge: a grey disc.
const vec4 LASHES = vec4(0.375, 0.36127, -0.00207, 0.92);
const vec3 BROW_EDGE = vec3(0.2955, 0.2905, 1.76);
const vec4 SHADOW_FADE = vec4(0.288, 0.751, 0.443, 1.143);
const vec4 SHADOW_ACROSS = vec4(0.390, 0.337, 0.450, 0.350);
const vec2 SHADOW_ENDS = vec2(0.259, 0.335);
const vec2 SHADOW_RISES = vec2(0.337, 2.44);
const vec4 SHADOW_FLOOR = vec4(0.3783, 1.368, 0.0117, 0.3872);
const vec2 SHADOW_BELOW = vec2(0.345, 0.390);
// How much of the skin the most shadow covers where it is whole: 1 - exp(-this). Fewer steps of it cover less than their share.
uniform float shadow_cover : hint_range(0.0, 12.0) = 2.54;
// The albedo of a shadow whose tint is 1: CharacterAppearance.eye_paint gives a pigment's colour over SHADOW_WHITEST, and the skins it
// lies on are as dark here as 0.4 of real ones.
const float SHADOW_WHITE = 0.12;
// How many millimetres of our face its square's sides are, about the eyes.
const vec2 EYE_MM = vec2(278.0, 167.0);
// The line along the upper lashes: its colour (linear), how much of the skin it covers, how far under the lashes' roots it starts (mm of
// EYE_MM), and by kind (none, thin, full, winged) how high it is at the outer corner (these mm: 1 of them is seen as 1.9 over the lashes'
// line, 3 as 3.5, a lid being seen from below), what share of that it is at the inner one, how much of the lid it takes to come up to it,
// and what share of liner_cover it has. As high as on the lids of FFHQ's women who wear one.
uniform vec3 liner_colour = vec3(0.018, 0.015, 0.0145);
uniform float liner_cover : hint_range(0.0, 1.0) = 1.0;
const float LINER_UNDER = 0.5;
const vec4 LINER_HEIGHTS = vec4(0.0, 1.2, 2.6, 2.2);
const vec4 LINER_INNER = vec4(0.0, 0.3, 0.45, 0.35);
const vec4 LINER_RISES = vec4(1.0, 0.2, 0.3, 0.3);
const vec4 LINER_COVERS = vec4(0.0, 0.68, 0.92, 0.97);
// From the inner corner it comes in little by little, whole at this share of the lid: along FFHQ's made-up lids the lashes' line is darker
// than along bare ones by 0.3 (ln) at a fifth of the way, 0.65 at the middle, 0.8 beyond. Whole from the corner on, it was a doll's.
const vec4 LINER_FADE = vec4(0.5, 0.5, 0.4, 0.3);
// What goes with it, smudged, whoever draws it: past the outer corner and over the upper lashes. Soft spots (how much, where; one over
// their width and height, how they lean) that make our lined eyes as dark, place by place, as FFHQ's; and by kind how much of it.
const vec3 SMUDGE_SPOTS[2] = vec3[2](vec3(0.68, 0.3222, 0.3707), vec3(0.75, 0.3539, 0.3530));
const vec3 SMUDGE_SHAPES[2] = vec3[2](vec3(84.7, 115.0, 0.53), vec3(28.0, 60.0, 0.12));
const vec4 SMUDGE_BY = vec4(0.0, 0.35, 1.0, 0.1);
// The line under the eye, along the roots of the lower lashes (LOWER_LASHES: how far down at the lowest, where that is, how it bends): by
// how it is worn (none, along the outer half, all along), how much of the skin it covers, how far down half of it is gone (mm as they are
// seen, UNDER_MM of them the square's side), and across where it begins and where it is whole. Then a soft spot past the outer corner, where
// it meets what the upper lid wears (as SMUDGE_SPOTS). Fitted on FFHQ's women who wear one over those of as much shadow who do not.
const vec3 LOWER_LASHES = vec3(0.3819, 0.3723, 6.68);
const float UNDER_MM = 560.0;
const vec3 UNDER_COVERS = vec3(0.0, 0.58, 0.80);
const vec3 UNDER_DOWN = vec3(1.0, 4.4, 4.8);
const vec3 UNDER_FROM = vec3(0.40, 0.418, 0.470);
const vec3 UNDER_WHOLE = vec3(0.34, 0.354, 0.400);
const vec3 UNDER_CORNER = vec3(0.95, 0.3200, 0.3620);
const vec3 UNDER_CORNER_SHAPE = vec3(62.0, 40.0, -1.0);
// A winged line's wing, as it is seen, mm out and up of the eye's outer corner: over a straight edge (from the end of the lower lashes to
// the tip) and under a curve that goes on from the upper lid's line (how high it is at its lowest, where that is, how it bends). And how
// many millimetres seen there the square's side is.
const vec4 LINER_WING = vec4(3.0, -0.5, 8.0, 3.0);
const vec3 LINER_WING_TOP = vec3(2.55, 4.0, 0.030);
const float LINER_WING_MM = 115.0;
// Two random numbers 0..1 per point, without sin(): a GPU's sin() loses its precision on the hundreds of
// cells a zone has, and the dots then cluster or vanish ("hash without sine", Dave Hoskins, MIT).
vec2 detail_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

// How much of the face's thin eyelid skin this point is (x), and of their moist rims (y), 0..1 (region_texture's blue).
vec2 skin_details_lids(float blue) {
	return smile_map * clamp(vec2(blue * 2.0, blue * 2.0 - 1.0), 0.0, 1.0);
}

// Whether marks may be where region_texture's alpha is this, 0..1.
float skin_details_marks(float alpha) {
	return clamp(alpha * 2.0 - 1.0, 0.0, 1.0);
}

// How open the skin's pores are where a lip is this much of it, 0..1 of a man's: lips have none.
float skin_details_pores(float lips) {
	return mix(female_pores, 1.0, skin_look.w) * (1.0 - 0.85 * lips);
}

float detail_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = detail_hash(i).x;
	float b = detail_hash(i + vec2(1.0, 0.0)).x;
	float c = detail_hash(i + vec2(0.0, 1.0)).x;
	float d = detail_hash(i + vec2(1.0, 1.0)).x;
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// Dots scattered over cells of the UV square: how much of a dot covers this point (0..1), and its shade.
// density = share of the cells that hold one; size = its radius, in cells.
vec2 detail_spots(vec2 uv, float scale, float density, float size, float seed) {
	vec2 g = uv * scale + seed * vec2(37.0, 91.0);
	vec2 cell = floor(g);
	vec2 f = fract(g);
	vec2 best = vec2(0.0);
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 o = vec2(float(x), float(y));
			vec2 h = detail_hash(cell + o);
			vec2 r = detail_hash(cell + o + vec2(13.1, 7.7));
			if (r.x < density) {
				// Not round: a freckle is a blot, stretched a little in its own direction.
				vec2 d = f - (o + h);
				float angle = r.y * 6.2831;
				d = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle))) * d * vec2(1.0, 1.35);
				float radius = size * (0.45 + 0.9 * fract(r.y * 7.13));
				float cover = 1.0 - smoothstep(radius * 0.45, radius, length(d));
				if (cover > best.x) {
					best = vec2(cover, fract(r.x * 11.7 + r.y * 3.1));
				}
			}
		}
	}
	return best;
}

// How thick a beard is where its zones are [param zones], 0..1 (BeardGroom.thickness).
float beard_thickness(vec4 zones, vec4 amounts, float connect) {
	float both = min(zones.x, zones.y);
	return clamp((zones.x - both) * amounts.x + (zones.y - both) * amounts.y + both * connect * max(amounts.x, amounts.y)
			+ dot(zones.zw, amounts.zw), 0.0, 1.0);
}

// How much of a pixel [param wide] (mm) a band from [param from] to [param to] covers, seen from [param at] (mm).
float paint_band(float at, float from, float to, float wide) {
	return clamp((to - at) / wide + 0.5, 0.0, 1.0) - clamp((from - at) / wide + 0.5, 0.0, 1.0);
}

// How far out (x) and up (y) of the eye's outer corner the skin at [param at] of the face's square is seen, mm: from 4 in to 9 out, up to
// 7 up. The square is folded there, a millimetre seen is one of it or five; told by our own heads drawn as where on it each pixel is.
vec2 beside_eye(vec2 at) {
	float x = (at.x - 0.333) * 100.0;
	float y = (at.y - 0.345) * 100.0;
	return vec2(1.723 - y * (0.902 - y * (0.060 - 0.050 * y)) - x * (2.359 - y * (0.024 - 0.028 * y) + x * (0.243 + 0.049 * y + 0.041 * x)),
			3.680 - y * (0.692 - y * (0.014 - 0.127 * y)) + x * (2.504 - y * (0.359 + 0.199 * y) - x * (0.020 + 0.121 * y + 0.064 * x)));
}

// How much of a soft spot is at [param at]: how much and where (spot), one over its width and its height and how it leans (shape).
float soft_spot(vec2 at, vec3 spot, vec3 shape) {
	vec2 off = at - spot.yz;
	off = vec2(off.x, off.y - shape.z * off.x) * shape.xy;
	return spot.x * exp(-dot(off, off));
}

// [param albedo] under the make-up of the eyes (face_motion.w), at [param uv] of the face's square; [param pixel]: how much of it a
// pixel is; [param painted]: how much of the skin the make-up hides here.
vec3 skin_details_eye_paint(vec3 albedo, vec2 uv, float pixel, out float painted) {
	painted = 0.0;
	vec2 at = vec2(min(uv.x, 1.0 - uv.x), uv.y);
	if (at.x < 0.25 || abs(at.y - 0.35) > 0.075) {
		return albedo;  // (nowhere near an eye)
	}
	uint paint = uint(face_motion.w + 0.5);
	vec3 tint = vec3(float(paint & 31u), float((paint >> 5u) & 31u), float((paint >> 10u) & 31u)) / 31.0;
	// The roots of the upper lashes, from the inner corner to the outer one, and how far up from there to the brow.
	float x = at.x - LASHES.x;
	float roots = LASHES.y + x * (LASHES.w * x + LASHES.z);
	float brow = BROW_EDGE.x + BROW_EDGE.z * (at.x - BROW_EDGE.y) * (at.x - BROW_EDGE.y);
	float up = (roots - at.y) / (roots - brow) - SHADOW_RISES.y * max(SHADOW_RISES.x - at.x, 0.0);
	float much = float((paint >> 15u) & 7u) / 7.0;
	vec2 across = mix(SHADOW_ACROSS.xy, SHADOW_ACROSS.zw, much);
	vec2 fade = mix(SHADOW_FADE.xy, SHADOW_FADE.zw, much);
	float ground = min(SHADOW_FLOOR.w, SHADOW_FLOOR.x + SHADOW_FLOOR.y * (at.x - 0.315));
	painted = (1.0 - exp(-shadow_cover * much)) * (1.0 - smoothstep(fade.x, fade.y, up))
			* clamp((across.x - at.x) / (across.x - across.y), 0.0, 1.0)
			* smoothstep(SHADOW_ENDS.x, SHADOW_ENDS.y, at.x)
			* smoothstep(-SHADOW_FLOOR.z, SHADOW_FLOOR.z, ground - at.y)
			* (1.0 - smoothstep(0.0, 0.012, at.y - roots) * smoothstep(SHADOW_BELOW.x, SHADOW_BELOW.y, at.x));
	albedo = mix(albedo, tint * tint * SHADOW_WHITE, painted);
	int kind = int((paint >> 18u) & 3u);
	int under = min(int((paint >> 20u) & 3u), 2);
	float wide = max(pixel * EYE_MM.y, 0.3);
	float line = 0.0;
	if (kind > 0) {
		float outwards = clamp((0.413 - at.x) / 0.082, 0.0, 1.0);
		float high = LINER_HEIGHTS[kind] * mix(LINER_INNER[kind], 1.0, kind == 1 ? outwards * outwards : outwards)
				* smoothstep(0.0, LINER_RISES[kind], outwards) * smoothstep(0.321, 0.333, at.x);
		line = paint_band((roots - at.y) * EYE_MM.y, -LINER_UNDER, high, wide) * smoothstep(0.0, LINER_FADE[kind], outwards)
				* smoothstep(0.321, 0.329, at.x);
		if (kind == 3 && abs(at.x - 0.327) < 0.025 && abs(at.y - 0.341) < 0.025) {
			vec2 seen = beside_eye(at);
			vec2 edge = normalize(LINER_WING.zw - LINER_WING.xy);
			float over = dot(seen - LINER_WING.xy, vec2(-edge.y, edge.x));
			float bend = seen.x - LINER_WING_TOP.y;
			float beneath = LINER_WING_TOP.x + LINER_WING_TOP.z * bend * bend - seen.y;
			line = max(line, clamp(min(min(over, beneath), LINER_WING.z - seen.x) / max(pixel * LINER_WING_MM, 0.3) + 0.5, 0.0, 1.0));
		}
		float smudge = soft_spot(at, SMUDGE_SPOTS[0], SMUDGE_SHAPES[0]) + soft_spot(at, SMUDGE_SPOTS[1], SMUDGE_SHAPES[1]);
		line = 1.0 - (1.0 - line * liner_cover * LINER_COVERS[kind]) * exp(-SMUDGE_BY[kind] * smudge);
	}
	if (under > 0) {
		float side = LOWER_LASHES.z * (at.x - LOWER_LASHES.y);
		float down = (at.y - LOWER_LASHES.x + side * side * side * side) * UNDER_MM;
		float gone = max(down, 0.0) / UNDER_DOWN[under];
		float ends = clamp((UNDER_FROM[under] - at.x) / (UNDER_FROM[under] - UNDER_WHOLE[under]), 0.0, 1.0);
		float smudge = UNDER_COVERS[under] * ends * exp(-0.69 * gone * gone) * smoothstep(-1.0, 0.0, down) * smoothstep(0.366, 0.372, at.y);
		line = 1.0 - (1.0 - line) * (1.0 - smudge) * exp(-soft_spot(at, UNDER_CORNER, UNDER_CORNER_SHAPE));
	}
	painted = max(painted, line);
	return mix(albedo, liner_colour, line);
}

// The person's own skin over the painted one. melanin = skin tone (0 light .. 1 dark). lips = how much of a lip
// this point is, 0..1; bearded = how much a beard keeps the light off it, 0..1; lined = how
// deep this person's lines are here at rest (skin_details_lines); lids = skin_details_lids; painted = how much of it the eyes' make-up hides.
vec3 skin_details_colour(vec3 albedo, vec2 uv, float melanin, bool spots, out float lips, out float bearded, out float lined,
		out vec2 lids, out float painted) {
	vec4 region = texture(region_texture, uv);
	float seed = skin_marks.z;
	lips = 0.0;
	bearded = 0.0;
	lined = 0.0;
	painted = 0.0;
	lids = skin_details_lids(region.b);
	if (smile_map > 0.5) {
		// The face: its own complexion (redness, shadows under the eyes and an uneven tone are in it).
		vec4 own = texture(complexion_maps, vec3(uv, complexion));
		albedo *= exp((own.rgb - 0.50196) * COMPLEXION_RANGE * complexion_shown);
		lined = own.a * LINES_FULL;
		float across = min(uv.x, 1.0 - uv.x);
		albedo *= mix(vec3(1.0), mix(lid_rim_temple, lid_rim_tint, smoothstep(0.36, 0.39, across)), lids.y);
		if (lids.y > 0.0) {
			float between = smoothstep(CORNER_BETWEEN.x, CORNER_BETWEEN.y, uv.y) * smoothstep(CORNER_BETWEEN.w, CORNER_BETWEEN.z, uv.y)
					* step(0.38, across) * lids.y;
			albedo *= mix(vec3(1.0), corner_flesh_tint * mix(vec3(0.88, 1.0, 1.0), vec3(1.3, 0.97, 0.97), smoothstep(0.409, 0.419, across)), between);
			albedo = mix(albedo, corner_white, between * 0.9 * smoothstep(CORNER_FLESH_AT.x, CORNER_FLESH_AT.y, across));
		}
	} else {
		// The body. Uneven tone: broad blotches of slightly darker, redder or yellower skin.
		float blotch = detail_noise(uv * 9.0 + seed * 17.0) * 0.65 + detail_noise(uv * 31.0 + seed * 5.0) * 0.35;
		float uneven = skin_marks.y * (blotch - 0.5) * 2.0;
		albedo *= 1.0 - 0.09 * uneven;
		albedo *= mix(vec3(1.0), vec3(1.03, 0.97, 0.94), clamp(uneven, 0.0, 1.0) * 0.6);
		// Redness, where skin is thin and blood shows: shows less through a dark skin.
		float red = region.r * clamp(base_redness + skin_detail.w * 0.85, 0.0, 1.0) * mix(1.0, 0.35, melanin);
		red *= 0.8 + 0.4 * detail_noise(uv * 60.0 + seed * 3.0);
		albedo = mix(albedo, albedo * vec3(1.06, 0.8, 0.8), red);
	}
	float marks = skin_details_marks(region.a);
	lips = clamp(1.0 - region.a * 2.0, 0.0, 1.0);
	albedo *= mix(vec3(1.0), PORES_TINT, skin_details_pores(lips));
	if (lips > 0.0) {
		vec3 tone = clamp((vec3(melanin) - LIP_TONES.xyz) / (LIP_TONES.yzw - LIP_TONES.xyz), 0.0, 1.0);
		vec3 own_lips = mix(mix(mix(LIP_OWN[0], LIP_OWN[1], tone.x), LIP_OWN[2], tone.y), LIP_OWN[3], tone.z);
		albedo *= exp(lips * (own_lips.x * vec3(0.73, -0.27, -0.27) - own_lips.y * vec3(0.0, 0.0, 1.0) + own_lips.z));
		// A colour worn over them, whoever wears it.
		albedo = mix(albedo, lip_paint.rgb, lips * lip_paint.a);
		// Their lines, a little darker in the hollow of each.
		float crease = detail_noise(vec2(uv.x * lip_crease_scale, uv.y * 28.0 + seed * 7.0));
		albedo *= 1.0 - lips * 0.14 * (crease - 0.5);
	}
	if (smile_map > 0.5 && face_motion.w > 0.5) {
		albedo = skin_details_eye_paint(albedo, uv, length(vec2(dFdx(uv.y), dFdy(uv.y))), painted);
	}
	// A beard: shaven, its hairs, cut at the skin, still darken it; worn, they hide the skin and keep the light off it.
	if (smile_map > 0.5 && face_motion.y + beard_look.y + beard_look.z > 0.0) {
		vec4 zones = texture(beard_texture, uv);
		float hair = spots ? texture(stubble_texture, uv * stubble_scale + seed * vec2(11.0, 5.0)).r : STUBBLE_COVER;
		float stubble = clamp(beard_thickness(zones, SHAVEN_ZONES, 1.0) * face_motion.y, 0.0, 1.0);
		albedo *= mix(vec3(1.0), stubble_tint, stubble);
		albedo = mix(albedo, hair_colour.rgb * 0.6, hair * stubble * stubble_hairs);
		float worn = beard_thickness(zones, beard_zones, beard_look.x);
		float fair = smoothstep(0.02, 0.35, dot(hair_colour.rgb, vec3(0.2126, 0.7152, 0.0722)));
		bearded = worn * beard_look.z;
		albedo *= 1.0 - bearded * mix(beard_shadow, beard_shadow_fair, fair);
		albedo = mix(albedo, BEARD_GREY * dot(albedo, vec3(0.2126, 0.7152, 0.0722)), bearded * beard_greys);
		vec3 hairs = hair_colour.rgb * mix(1.0, mix(BEARD_DEPTH.x, BEARD_DEPTH.y, fair), beard_look.z);
		albedo = mix(albedo, hairs, clamp(worn * beard_look.y * mix(1.0, hair / STUBBLE_COVER * 0.6, beard_look.w), 0.0, 1.0));
	}
	if (spots) {
		// Freckles: melanin dots, denser where the sun reaches; not on a dark skin, which they would not show on.
		if (skin_detail.x > 0.0) {  // (most people have none)
			// Freckles come in clusters: denser here, sparser there.
			float cluster = smoothstep(0.25, 0.75, detail_noise(uv * 14.0 + seed * 9.0));
			float freckle_density = clamp(skin_detail.x * region.g * (0.6 + 0.9 * cluster), 0.0, 0.95) * marks;
			vec2 freckle = detail_spots(uv, freckle_scale, freckle_density, 0.42, seed);
			// Darkest in red: the skin's light scattering under it smears the red channel, which kept freckles orange
			// (centre over ring 0.97 / 0.86 / 0.76) where a photo's are a neutral brown (0.92 / 0.89 / 0.87); now 0.89 /
			// 0.88 / 0.87.
			vec3 melanin_dot = albedo * vec3(0.3, 0.6, 0.65);
			albedo = mix(albedo, melanin_dot, freckle.x * freckle_darkness * (0.55 + 0.45 * freckle.y) * mix(1.0, 0.3, melanin));
		}
		// Moles: few, larger, darker, anywhere marks are allowed.
		vec2 mole = detail_spots(uv, mole_scale, skin_detail.y * 0.22 * marks, 0.11, seed + 0.37);
		albedo = mix(albedo, albedo * vec3(0.42, 0.3, 0.24), mole.x * (0.7 + 0.3 * mole.y));
		// Age spots: where the sun reaches (the freckles' places), from fifty on, more on an uneven skin; hardly
		// seen on a dark one.
		float aged = smoothstep(0.35, 1.0, skin_look.z);
		if (aged > 0.0) {
			float spot_density = aged * (0.09 + 0.18 * skin_marks.y) * (0.4 + 0.6 * region.g) * marks;
			vec2 spot = detail_spots(uv, age_spot_scale * freckle_scale / 115.0, spot_density, 0.34, seed + 0.71);
			albedo = mix(albedo, albedo * vec3(0.74, 0.62, 0.52), spot.x * age_spot_darkness * (0.5 + 0.5 * spot.y) * aged
					* mix(1.0, 0.3, melanin));
		}
	}
	return albedo;
}

// Which layout each part of the face has, by the person's seed: brow and frown, eyes, the rest (on a face one zone's lines tell nothing of
// another's). And where the parts meet, between their lines: under the brows, beside the nose's root, below its bridge, under the eyes.
const vec3 LINE_PICKS = vec3(1.0, 5.23, 13.71);
const float LINE_BROWS = 0.285;
const float LINE_ROOT = 0.065;
const float LINE_BRIDGE = 0.41;
const float LINE_EYES = 0.455;

// The face's lines here: xy = their slope (tangent space), z = how deep in one the skin is, 0..1. lined = how deep they are at
// rest (skin_details_colour); what the face expresses deepens them.
vec3 skin_details_lines(vec2 uv, float lined) {
	if (smile_map < 0.5) {
		return vec3(0.0);
	}
	float deep = lined + dot(texture(line_zone_texture, uv), face_lines);
	int part = uv.y < LINE_BROWS || (abs(uv.x - 0.5) < LINE_ROOT && uv.y < LINE_BRIDGE) ? 0 : (uv.y < LINE_EYES ? 1 : 2);
	float pick = fract(skin_marks.z * LINE_PICKS[part]) * LINE_LAYOUTS * 2.0;
	vec2 way = vec2(pick < LINE_LAYOUTS ? 1.0 : -1.0, 1.0);
	vec3 at = vec3((uv - 0.5) * way + 0.5, mod(floor(pick), LINE_LAYOUTS));
	// (With the steps of the face's own square: where two parts meet, the place read jumps.)
	vec3 line = textureGrad(line_maps, at, dFdx(uv) * way, dFdy(uv) * way).rgb;
	return vec3((line.rg * 2.0 - 1.00392) * LINE_SLOPE * way, 1.0 - line.b) * deep;
}

// What a smile does to the skin here: xy = the slope of its dimples, z = how much of the light its folds and dimples keep out, 0..1.
vec3 skin_details_smile(vec2 uv) {
	if (smile_map < 0.5) {
		return vec3(0.0);
	}
	vec4 s = texture(smile_texture, uv);
	float smiling = clamp(face_motion.x, 0.0, 1.0);
	// (All there from a small smile on.)
	vec2 dimple = (s.rg * 2.0 - 1.00392) * skin_marks.w * mix(dimple_at_rest, 1.0, smoothstep(0.0, 0.3, smiling));
	float fold = fold_occlusion * mix(1.0, fold_occlusion_lined, skin_look.z) * (1.0 - s.a) * smiling;
	return vec3(dimple, 1.0 - (1.0 - fold) * (1.0 - dimple_occlusion * min(length(dimple), 1.0)));
}
