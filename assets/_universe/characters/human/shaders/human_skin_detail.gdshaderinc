// What makes one person's skin theirs, over the shared painted maps: freckles, moles, an uneven tone,
// redness, shadows under the eyes and expression lines -- each a per-avatar amount (CharacterAppearance
// skin details), drawn where the zone's region map allows it (tools/character/skin_detail).
// Included by human_skin.gdshader (everything) and human_skin_far.gdshader (colour only, no spots).

// Where each detail may show (skin_detail_<zone>_regions): R redness, G freckles, B under-eye shadow,
// A marks allowed (not on the lips, the lids' rims, in the nostrils).
uniform sampler2D region_texture : filter_linear_mipmap, repeat_disable;
// Expression lines: RG = their relief (a tangent-space normal's x and y), B = how deep the crease is (1 = smooth
// skin, 0 = the deepest), A = 0 on the forehead and between the brows (brow_lines_female). The face's only
// (smile_map = 1 there).
uniform sampler2D wrinkle_texture : filter_linear_mipmap_anisotropic, repeat_disable;
// What a smile does to the skin (tangent-space slopes, 0.5 = flat): RG = its folds (nasolabial folds, the
// cheek over them, crow's feet), BA = dimples. The face's only (smile_map = 1 there).
uniform sampler2D smile_texture : filter_linear_mipmap_anisotropic, repeat_disable;
// 1 where wrinkle_texture and smile_texture are set (the face), 0 elsewhere: an unset texture reads as steep slopes.
uniform float smile_map : hint_range(0.0, 1.0) = 0.0;
// How much of the dimples shows on a face at rest, 0..1 (all of them as it smiles).
uniform float dimple_at_rest : hint_range(0.0, 1.0) = 0.12;
// How much a smile's folds and dimples darken the skin in them (light reaches less into a crease), 0..1.
uniform float smile_occlusion : hint_range(0.0, 1.0) = 0.35;
// How much the deepest expression line darkens the skin in it, and how much of the lights' shine it keeps out, 0..1:
// a crease is a shadow before it is a relief -- its relief alone drew a thin line of light along each one.
uniform float line_occlusion : hint_range(0.0, 1.0) = 0.35;
uniform float line_dullness : hint_range(0.0, 1.0) = 0.9;
// How much of the forehead's lines and of the frown's a woman's face shows, 0..1 of a man's (skin_look.w): a
// forehead as lined as his, a brow as knit, and a woman of sixty read as a man.
uniform float brow_lines_female : hint_range(0.0, 1.0) = 0.5;
// Freckles across the zone's UV square: higher = smaller, more numerous (a face's square is a head).
uniform float freckle_scale = 115.0;
// Moles across the zone's UV square: higher = more, smaller.
uniform float mole_scale = 16.0;
// How much a freckle darkens the skin at full strength, 0..1.
uniform float freckle_darkness : hint_range(0.0, 1.0) = 0.62;
// Redness everyone has (cheeks, nose, ears), whatever their redness amount, 0..1.
uniform float base_redness : hint_range(0.0, 1.0) = 0.25;
// The lips' UV box (u0, v0, u1, v1): the face's only, empty elsewhere. In it, where the region map bars marks
// and the painted skin is red, the lips are tinted.
uniform vec4 lip_box = vec4(0.0);
// The face's redness, calibrated on FFHQ (cheek's a* over the forehead's: p25 0, median 3, p90 8 -- at redness 0,
// ~0.3, 1): how much of the painted blush a redness of 0 takes off, and how fast redness adds.
const float FACE_BLUSH_PAINTED = 1.25;
const float FACE_REDNESS_GAIN = 1.6;
// The painted face blushes on its cheeks, not down its middle: what is given back there (the nose, the chin) of what
// FACE_BLUSH_PAINTED takes off: taken off the nose too, a nose was no redder than the forehead (a* +0.2 on 54 FFHQ
// faces of every origin remade from their photo, whose own noses are +4.7), and a face without it is a mask. At
// 0.8, +4.1 (the women under 35 +5.1 for +5.8, the men +3.7 for +2.9); at 1.25, all of it given back, +6.4.
uniform float nose_blush : hint_range(0.0, 3.0) = 0.8;
// Half the width of that middle, in the face's UV: all of it within .x, none of it past .y (the cheeks' blush
// starts at 0.07).
const vec2 NOSE_HALF_WIDTH = vec2(0.045, 0.075);
// What the lips' colour is multiplied by: FFHQ's unmade lips are 12 to 15 L darker than the cheek, redder and pinker
// (a +7..11, b -4); the painted ones were 1-4 L darker, a +3..4. Measured as the photo reader measures them
// (PhotoAppearance.measure), under the creator's light, on 10 women under 40 remade from their photo: 18 L darker,
// a +12.6, b -3.8, where the former (0.72, 0.55, 0.6) gave a dark brown red (22 L darker, a +8, b -2.5).
// Then the creator's studio was given the game's exposure and the photos' saturation (CreatorPreview), and the
// same lips came out 16 L darker and a +17.6 on 18 European women under 35 of FFHQ remade from their photo, whose
// own are 10 L darker, a +8.7 (the cheeks' patches against the lips', in Lab): 13 L and a +14 with this, a +8 under
// the game's day.
uniform vec3 lip_tint : source_color = vec3(0.964, 0.891, 0.945);
// Where the painted skin is read as the skin beside the lips (a cheek, in the face's UV): the painted lips' colour
// over it is what makes them lips, taken off where they are to show less.
uniform vec2 lip_skin_uv = vec2(0.3, 0.52);
// How much of their colour the lips of a man keep, and those of an old face (skin_look.w, .z), 0..1: a man's lips
// are nearer his skin's colour than the painted ones, which read as lipstick on him, and lips pale with age.
// At 0.6 a man's are 12 L darker than his cheek and a +8.4 (FFHQ's men: 15 L, a +8); at 0.45, a +5.6.
uniform float lip_male : hint_range(0.0, 1.0) = 0.6;
uniform float lip_old : hint_range(0.0, 1.0) = 0.6;
// The lips' fine vertical creases: how many across the face's UV square, and their relief (slope), 0..1.
uniform float lip_crease_scale = 380.0;
uniform float lip_crease_relief : hint_range(0.0, 1.0) = 0.45;
// Where a man's beard grows (skin_detail_face_beard: how much of each zone, moustache, chin, cheeks, neck). The face's
// only.
uniform sampler2D beard_texture : hint_default_black, filter_linear_mipmap, repeat_disable;
// How thick a clean-shaven man's beard is in each of them, 0..1.
const vec4 SHAVEN_ZONES = vec4(1.0, 1.0, 0.8, 0.55);
// How much of the light a beard keeps off the skin under it where it is thickest, 0..1, under black hair and under
// white (which passes it on).
uniform float beard_shadow : hint_range(0.0, 1.0) = 0.75;
uniform float beard_shadow_fair : hint_range(0.0, 1.0) = 0.3;
// How light the hairs that stand for a long beard's are, over their own colour, black ones and white ones: black hairs
// shade each other, white ones light each other.
const vec2 BEARD_DEPTH = vec2(0.35, 1.1);
// What a shaven beard multiplies the skin's colour by where it is thickest, on the man who shows it most (dark
// hair under a light skin, face_motion.y = 1): the cut hairs seen through the skin, darker and bluer.
uniform vec3 stubble_tint = vec3(0.62, 0.67, 0.73);
// The cut hairs' own grain, seen close: how many across the face's UV square, and how far the shadow varies
// from one to the next (+-), 0..1.
uniform float stubble_scale = 520.0;
uniform float stubble_grain : hint_range(0.0, 1.0) = 0.3;
// Age spots across the zone's UV square (higher = smaller, more numerous), and how much the darkest darkens the
// skin of the oldest face, 0..1: flat brown patches a face and the back of a hand gather from fifty on.
uniform float age_spot_scale = 30.0;
uniform float age_spot_darkness : hint_range(0.0, 1.0) = 0.3;

// ── Per avatar (HumanAppearance) ────────────────────────────────────────────────────────────────────
// x = freckles, y = moles, z = expression lines, w = redness; 0..1. Index 12 (the characters own 8..13).
instance uniform vec4 skin_detail : instance_index(12) = vec4(0.0, 0.3, 0.2, 0.3);
// x = shadows under the eyes, y = uneven tone, z = this person's seed (0..1), w = dimples (0..1).
instance uniform vec4 skin_marks : instance_index(13) = vec4(0.3, 0.3, 0.0, 0.0);
// x = how much the face smiles now, 0..1 (FaceLife's smile and happy shapes), y = how dark this person's shaven
// beard shows under the skin, 0..1 (HumanAppearance.stubble_of: none on a woman). Index 14.
instance uniform vec4 face_motion : instance_index(14) = vec4(0.0);
// How thick the beard worn is in each of its zones, 0..1 (BeardGroom.zone_amounts); all 0 = none. Index 0.
instance uniform vec4 beard_zones : instance_index(0) = vec4(0.0);
// x = how much its moustache joins its chin beside the mouth, y = the share of the skin its hairs hide where it is thickest,
// as they are not drawn (their colour over the skin's), z = how much of its shadow the skin is in, w = how much the first
// varies from a hair to the next (the grain of a stubble), 0..1. Index 1.
instance uniform vec4 beard_look : instance_index(1) = vec4(0.0);
// Linear hair colour (human_hair_strands.gdshaderinc). Index 9.
instance uniform vec4 hair_colour : instance_index(9) = vec4(0.1, 0.07, 0.05, 1.0);
// rgb = the colour the lips wear (linear albedo: CharacterAppearance.lip_tint, a lipstick or a tint), a = how much of
// the lips it covers, 0 (bare lips) .. 1. Index 7.
instance uniform vec4 lip_paint : instance_index(7) = vec4(0.0);

// Two random numbers 0..1 per point, without sin(): a GPU's sin() loses its precision on the hundreds of
// cells a zone has, and the dots then cluster or vanish ("hash without sine", Dave Hoskins, MIT).
vec2 detail_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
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

// The person's own skin over the painted one. melanin = skin tone (0 light .. 1 dark). lips = how much of a lip
// this point is, 0..1; bearded = how much a beard keeps the light off it, 0..1.
vec3 skin_details_colour(vec3 albedo, vec2 uv, float melanin, bool spots, out float lips, out float bearded) {
	vec4 region = texture(region_texture, uv);
	float seed = skin_marks.z;
	lips = 0.0;
	bearded = 0.0;
	// Uneven tone: broad blotches of slightly darker, redder or yellower skin.
	float blotch = detail_noise(uv * 9.0 + seed * 17.0) * 0.65 + detail_noise(uv * 31.0 + seed * 5.0) * 0.35;
	float uneven = skin_marks.y * (blotch - 0.5) * 2.0;
	albedo *= 1.0 - 0.09 * uneven;
	albedo *= mix(vec3(1.0), vec3(1.03, 0.97, 0.94), clamp(uneven, 0.0, 1.0) * 0.6);
	// Redness, where skin is thin and blood shows: shows less through a dark skin. The painted face already has a
	// blush (its cheeks 5 a* over its forehead, FFHQ's median is 3): there the amount is centred on it, a low redness
	// taking some off (at the same luminance), a high one adding (FACE_BLUSH_PAINTED, FACE_REDNESS_GAIN).
	float amount = base_redness + skin_detail.w * mix(0.85, FACE_REDNESS_GAIN, smile_map) - smile_map * FACE_BLUSH_PAINTED;
	amount += smile_map * nose_blush * smoothstep(NOSE_HALF_WIDTH.y, NOSE_HALF_WIDTH.x, abs(uv.x - 0.5));
	float red = region.r * clamp(amount, -1.0, 1.0) * mix(1.0, 0.35, melanin);
	red *= 0.8 + 0.4 * detail_noise(uv * 60.0 + seed * 3.0);
	albedo = red >= 0.0 ? mix(albedo, albedo * vec3(1.06, 0.8, 0.8), red) : mix(albedo, albedo * vec3(0.794, 1.056, 1.056), -red);
	// The lips, darker and redder than the painted ones (less so on a dark skin, whose lips are near its tone).
	if (uv.x > lip_box.x && uv.x < lip_box.z && uv.y > lip_box.y && uv.y < lip_box.w) {
		vec3 painted = texture(albedo_light, uv).rgb;
		float lip_red = (painted.r - painted.g) / (painted.r + painted.g + painted.b + 1e-4);
		float lip = (1.0 - region.a) * smoothstep(0.29, 0.34, lip_red) * smoothstep(lip_box.y, lip_box.y + 0.012, uv.y);
		// The lips as skin (the painted lips' own red taken off), then as much of their colour as this face shows.
		vec3 beside = texture(albedo_light, lip_skin_uv).rgb;
		vec3 as_skin = albedo * clamp(beside / max(painted, vec3(1e-3)), vec3(0.5), vec3(2.0));
		float kept = mix(1.0, lip_male, skin_look.w) * mix(1.0, lip_old, skin_look.z);
		vec3 as_lips = mix(albedo, albedo * lip_tint, mix(1.0, 0.5, melanin));
		albedo = mix(albedo, mix(as_skin, as_lips, kept), lip);
		// A colour worn over them, whoever wears it.
		albedo = mix(albedo, lip_paint.rgb, lip * lip_paint.a);
		// Their creases, a little darker in the hollow of each.
		float crease = detail_noise(vec2(uv.x * lip_crease_scale, uv.y * 28.0 + seed * 7.0));
		albedo *= 1.0 - lip * 0.14 * (crease - 0.5);
		lips = lip;
	}
	// A beard: shaven, its hairs, cut at the skin, still darken it; worn, they hide the skin and keep the light off it.
	if (smile_map > 0.5 && face_motion.y + beard_look.y + beard_look.z > 0.0) {
		vec4 zones = texture(beard_texture, uv);
		float grain = spots ? detail_noise(uv * stubble_scale + seed * 11.0) * 2.0 - 1.0 : 0.0;
		float stubble = beard_thickness(zones, SHAVEN_ZONES, 1.0) * face_motion.y * (1.0 + stubble_grain * grain);
		albedo *= mix(vec3(1.0), stubble_tint, clamp(stubble, 0.0, 1.0));
		float worn = beard_thickness(zones, beard_zones, beard_look.x);
		float fair = smoothstep(0.02, 0.35, dot(hair_colour.rgb, vec3(0.2126, 0.7152, 0.0722)));
		bearded = worn * beard_look.z;
		albedo *= 1.0 - bearded * mix(beard_shadow, beard_shadow_fair, fair);
		vec3 hairs = hair_colour.rgb * mix(1.0, mix(BEARD_DEPTH.x, BEARD_DEPTH.y, fair), beard_look.z);
		albedo = mix(albedo, hairs, clamp(worn * beard_look.y * (1.0 + beard_look.w * grain), 0.0, 1.0));
	}
	// Shadows under the eyes: darker, a little violet.
	albedo = mix(albedo, albedo * vec3(0.8, 0.74, 0.8), region.b * skin_marks.x * 0.85);
	if (spots) {
		// Freckles: melanin dots, denser where the sun reaches; not on a dark skin, which they would not show on.
		// Freckles come in clusters: denser here, sparser there.
		float cluster = smoothstep(0.25, 0.75, detail_noise(uv * 14.0 + seed * 9.0));
		float freckle_density = clamp(skin_detail.x * region.g * (0.6 + 0.9 * cluster), 0.0, 0.95) * region.a;
		vec2 freckle = detail_spots(uv, freckle_scale, freckle_density, 0.42, seed);
		// Darkest in red: the skin's light scattering under it smears the red channel, which kept freckles orange
		// (centre over ring 0.97 / 0.86 / 0.76) where a photo's are a neutral brown (0.92 / 0.89 / 0.87); now 0.89 /
		// 0.88 / 0.87.
		vec3 melanin_dot = albedo * vec3(0.3, 0.6, 0.65);
		albedo = mix(albedo, melanin_dot, freckle.x * freckle_darkness * (0.55 + 0.45 * freckle.y) * mix(1.0, 0.3, melanin));
		// Moles: few, larger, darker, anywhere marks are allowed.
		vec2 mole = detail_spots(uv, mole_scale, skin_detail.y * 0.22 * region.a, 0.11, seed + 0.37);
		albedo = mix(albedo, albedo * vec3(0.42, 0.3, 0.24), mole.x * (0.7 + 0.3 * mole.y));
		// Age spots: where the sun reaches (the freckles' places), from fifty on, more on an uneven skin; hardly
		// seen on a dark one.
		float aged = smoothstep(0.35, 1.0, skin_look.z);
		if (aged > 0.0) {
			float spot_density = aged * (0.05 + 0.12 * skin_marks.y) * (0.4 + 0.6 * region.g) * region.a;
			vec2 spot = detail_spots(uv, age_spot_scale * freckle_scale / 115.0, spot_density, 0.34, seed + 0.71);
			albedo = mix(albedo, albedo * vec3(0.74, 0.62, 0.52), spot.x * age_spot_darkness * (0.5 + 0.5 * spot.y) * aged
					* mix(1.0, 0.3, melanin));
		}
	}
	return albedo;
}

// How much of its expression lines this person's face shows at a texel of their map, 0..1.
float skin_details_lines(vec4 lines) {
	return skin_detail.z * mix(mix(brow_lines_female, 1.0, skin_look.w), 1.0, lines.a);
}

// The expression lines' slope (tangent space, -1..1), at this person's amount.
vec2 skin_details_slope(vec2 uv) {
	vec2 slope = vec2(0.0);
	if (smile_map > 0.5) {
		vec4 lines = texture(wrinkle_texture, uv);
		slope = (lines.rg * 2.0 - 1.0) * skin_details_lines(lines);
	}
	if (uv.x > lip_box.x && uv.x < lip_box.z && uv.y > lip_box.y && uv.y < lip_box.w) {
		// The lips' creases run across them: the same noise as their colour's, its slope along the mouth.
		float lips = (1.0 - texture(region_texture, uv).a) * smoothstep(lip_box.y, lip_box.y + 0.012, uv.y);
		float at = skin_marks.z * 7.0;
		float step_u = 0.35 / lip_crease_scale;
		slope.x += (detail_noise(vec2((uv.x + step_u) * lip_crease_scale, uv.y * 28.0 + at))
				- detail_noise(vec2((uv.x - step_u) * lip_crease_scale, uv.y * 28.0 + at))) * 2.0 * lip_crease_relief * lips;
	}
	if (smile_map > 0.5) {
		vec4 s = texture(smile_texture, uv) * 2.0 - 1.0;
		float smiling = clamp(face_motion.x, 0.0, 1.0);
		slope += s.rg * smiling + s.ba * skin_marks.w * mix(dimple_at_rest, 1.0, smiling);
	}
	return slope;
}

// How deep in an expression line the skin is, 0..1, at this person's amount (the face's only).
float skin_details_crease(vec2 uv) {
	if (smile_map < 0.5) {
		return 0.0;
	}
	vec4 lines = texture(wrinkle_texture, uv);
	return (1.0 - lines.b) * skin_details_lines(lines);
}

// How much light reaches the skin, 0..1: the expression lines, a smile's folds and dimples are a little in shadow.
float skin_details_occlusion(vec2 uv) {
	if (smile_map < 0.5) {
		return 1.0;
	}
	vec4 s = texture(smile_texture, uv) * 2.0 - 1.0;
	float smiling = clamp(face_motion.x, 0.0, 1.0);
	float crease = length(s.rg) * smiling + length(s.ba) * skin_marks.w * mix(dimple_at_rest, 1.0, smiling);
	return (1.0 - line_occlusion * skin_details_crease(uv)) * (1.0 - smile_occlusion * clamp(crease, 0.0, 1.0));
}
