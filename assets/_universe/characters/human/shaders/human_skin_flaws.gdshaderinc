// What a skin lives through, on a face seen from near: spots and the marks they leave, thread veins, scars and enlarged
// pores, each by an amount of its own (CharacterAppearance), laid out by the person's seed. A face with none of them costs
// nothing: the whole is behind one test. Included by human_skin.gdshader, after human_skin_detail.gdshaderinc.
// Lengths are in millimetres of skin. (skin_look.x is the skin tone: human_skin.gdshader.)

// x = blemishes, y = thread veins, z = scars, w = enlarged pores; 0..1. Index 3.
instance uniform vec4 skin_flaws : instance_index(3) = vec4(0.0);
// How much of each shows at most, 0..1.
uniform float blemish_strength : hint_range(0.0, 1.0) = 0.85;
uniform float vein_strength : hint_range(0.0, 1.0) = 0.9;
uniform float scar_strength : hint_range(0.0, 1.0) = 0.8;
// How much stronger the pores' marks are on the nose and beside it, at their largest.
uniform float large_pores : hint_range(0.0, 4.0) = 1.0;

// The face's UV square across.
const float FACE_MM = 350.0;
// The spots' cells, and the share of them that hold one on the worst skin.
const float BLEMISH_CELL = 9.0;
const float BLEMISH_DENSITY = 0.5;
// Of the spots: up to the first number inflamed (raised, red), up to the second flat marks, then pits.
const vec2 BLEMISH_KINDS = vec2(0.3, 0.84);
// Half the width of a thread vein, and how far apart they run.
const float VEIN_HALF_WIDTH = 0.15;
const float VEIN_SPACING = 5.0;
// Where a scar may be, on the face's left half: from (xy) to (zw), UV. Through the brow, on the cheekbone, from the cheek
// to the mouth, on the chin, the forehead, the nose's bridge, the upper lip, the jaw and the temple.
const int SCAR_PLACES = 9;
const vec4 SCARS[9] = vec4[9](vec4(0.372, 0.268, 0.352, 0.348), vec4(0.272, 0.425, 0.338, 0.468),
		vec4(0.298, 0.528, 0.352, 0.606), vec4(0.452, 0.742, 0.505, 0.768), vec4(0.418, 0.196, 0.474, 0.262),
		vec4(0.468, 0.398, 0.528, 0.418), vec4(0.440, 0.540, 0.452, 0.592), vec4(0.282, 0.652, 0.330, 0.742),
		vec4(0.262, 0.292, 0.296, 0.372));

struct SkinFlaws {
	vec3 tint;  // what the skin's colour is multiplied by
	vec2 slope;  // their relief (tangent-space slope)
	float smooth_skin;  // how much of the skin's own pores is gone, 0..1
	float pores;  // how much stronger its pores show
};

// Spots: over cells, each its own size, shape and kind.
void flaw_blemishes(vec2 mm, float amount, float seed, inout SkinFlaws flaws) {
	vec2 g = mm / BLEMISH_CELL + seed * vec2(51.0, 17.0);
	vec2 cell = floor(g);
	float share = BLEMISH_DENSITY * pow(amount, 1.4);
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 at = cell + vec2(float(x), float(y));
			vec2 r = detail_hash(at + vec2(29.7, 5.1));
			// They come in patches.
			if (r.x > share * (0.15 + 1.7 * smoothstep(0.3, 0.8, detail_noise(at * 0.31 + seed * 23.0)))) {
				continue;
			}
			vec2 d = (g - at - 0.15 - 0.7 * detail_hash(at + vec2(3.3, 41.0))) * BLEMISH_CELL;
			float far = length(d);
			float kind = fract(r.x * 973.7 + r.y * 11.3);
			float shade = fract(r.y * 57.3);
			// (Not a disc: its edge wavers.)
			float radius = mix(0.9, 2.3, r.y * r.y) * (0.72 + 0.56 * detail_noise(d * 0.7 + at * 7.0));
			if (kind < BLEMISH_KINDS.x) {
				float halo = exp(-far * far / (radius * radius * 3.2));
				float core = 1.0 - smoothstep(radius * 0.35, radius, far);
				vec3 red = mix(vec3(0.95, 0.58, 0.63), vec3(0.66, 0.55, 0.55), skin_look.x);
				flaws.tint *= mix(vec3(1.0), mix(vec3(1.0), red, 0.45), halo * blemish_strength) * mix(vec3(1.0), red, core * blemish_strength);
				// Some have come to a head.
				float head = step(shade, 0.3) * (1.0 - smoothstep(radius * 0.14, radius * 0.3, far));
				flaws.tint = mix(flaws.tint, vec3(1.06, 0.98, 0.82), head * 0.6 * blemish_strength);
				float x01 = min(far / (radius * 1.25), 1.0);
				flaws.slope += d / max(far, 1e-3) * x01 * (1.0 - x01) * 1.5;
				flaws.smooth_skin = max(flaws.smooth_skin, core * 0.7);
			} else if (kind < BLEMISH_KINDS.y) {
				float cover = 1.0 - smoothstep(radius * 0.4, radius * 1.15, far);
				vec3 left_behind = mix(mix(vec3(0.95, 0.71, 0.74), vec3(0.78, 0.66, 0.60), shade), vec3(0.56, 0.48, 0.46), skin_look.x);
				flaws.tint *= mix(vec3(1.0), left_behind, cover * (0.45 + 0.55 * shade) * blemish_strength);
			} else {
				float x01 = min(far / (radius * 0.85), 1.0);
				flaws.slope -= d / max(far, 1e-3) * x01 * (1.0 - x01) * 1.9;
				flaws.tint *= mix(1.0, 0.86, (1.0 - x01) * blemish_strength);
			}
		}
	}
}

// How much of a pixel the contour of a noise covers: a line VEIN_HALF_WIDTH wide each side, whatever the pixel's size.
float flaw_thread(float value, float pixel) {
	float across = max(length(vec2(dFdx(value), dFdy(value))) / pixel, 0.12);
	float away = abs(value - 0.5) / across;
	float half_width = max(VEIN_HALF_WIDTH, 0.5 * pixel);
	return (1.0 - smoothstep(half_width * 0.4, half_width * 1.6, away)) * VEIN_HALF_WIDTH / half_width;
}

// Thread veins: contours of two noises, bent, and broken where a third is low.
void flaw_veins(vec2 mm, float amount, float seed, float where, inout SkinFlaws flaws) {
	float pixel = max(0.7 * length(fwidth(mm)), 1e-3);
	vec2 bend = vec2(detail_noise(mm / 1.9 + seed * 31.0), detail_noise(mm / 1.9 + 57.0 + seed * 13.0)) - 0.5;
	vec2 p = (mm + bend * 2.6) / VEIN_SPACING + seed * vec2(7.0, 29.0);
	float gate = mix(0.72, 0.38, amount);
	float here = smoothstep(gate, gate + 0.16, detail_noise(mm / 8.5 + seed * 43.0));
	float finer = smoothstep(gate + 0.05, gate + 0.2, detail_noise(mm / 6.0 + 91.0 + seed * 19.0));
	float threads = max(flaw_thread(detail_noise(p), pixel) * here, 0.7 * flaw_thread(detail_noise(p * 1.9 + 11.0), pixel) * finer);
	float shown = vein_strength * where * mix(1.0, 0.3, skin_look.x);
	flaws.tint *= mix(vec3(1.0), vec3(0.70, 0.18, 0.28), threads * shown);
	// The blood under them.
	flaws.tint *= mix(vec3(1.0), vec3(1.0, 0.80, 0.83), max(here, finer) * amount * 0.9 * shown);
}

// Scars: one, two or three thin bent lines, paler than the skin and a little sunk in it.
void flaw_scars(vec2 uv, float amount, float seed, inout SkinFlaws flaws) {
	int count = int(ceil(amount * 3.0));
	int first = int(seed * 7919.0) % SCAR_PLACES;
	for (int i = 0; i < count; i++) {
		float shown = scar_strength * min(amount * 3.0 - float(i), 1.0);  // (the last one still coming up)
		vec2 own = detail_hash(vec2(seed * 613.0, float(i) * 17.0 + 3.0));
		vec2 more = detail_hash(vec2(float(i) * 5.0 + 1.0, seed * 401.0));
		// (Every fourth place on from the first: no two scars in one place, 9 and 4 having no common divisor.)
		vec4 line = SCARS[(first + i * 4) % SCAR_PLACES];
		vec2 at = vec2(own.x < 0.5 ? uv.x : 1.0 - uv.x, uv.y);
		vec2 from = (line.xy + (more - 0.5) * 0.02) * FACE_MM;
		vec2 along = (line.zw - line.xy) * FACE_MM * (0.65 + 0.35 * own.y);
		float span = length(along);
		vec2 dir = along / span;
		vec2 to = at * FACE_MM - from;
		float t = dot(to, dir) / span;
		if (t < -0.05 || t > 1.05) {
			continue;
		}
		vec2 side = vec2(-dir.y, dir.x);
		float bow = (more.x - 0.5) * 5.0 * sin(PI * clamp(t, 0.0, 1.0)) + (detail_noise(vec2(t * span * 0.35, seed * 91.0)) - 0.5) * 1.1;
		float off = dot(to, side) - bow;
		float half_width = (0.8 + 0.7 * more.y) * (0.75 + 0.6 * detail_noise(vec2(t * span * 0.5, seed * 37.0 + 5.0)));
		float ends = smoothstep(-0.02, 0.14, t) * (1.0 - smoothstep(0.82, 1.02, t));
		float inside = exp(-off * off / (half_width * half_width)) * ends;
		float beside = exp(-off * off / (half_width * half_width * 7.0)) * ends;
		vec3 pale = mix(vec3(1.26, 1.24, 1.27), vec3(1.5, 1.62, 1.72), skin_look.x);
		flaws.tint *= mix(vec3(1.0), mix(vec3(0.95, 0.78, 0.79), vec3(0.74, 0.7, 0.7), skin_look.x), beside * 0.9 * shown) * mix(vec3(1.0), pale, inside * shown);
		vec2 out_of_it = own.x < 0.5 ? side : vec2(-side.x, side.y);
		flaws.slope += out_of_it * clamp(off / half_width, -1.5, 1.5) * inside * -0.9 * shown;
		flaws.smooth_skin = max(flaws.smooth_skin, inside * shown);
	}
}

// Everything at uv.
SkinFlaws skin_flaws_at(vec2 uv) {
	SkinFlaws flaws = SkinFlaws(vec3(1.0), vec2(0.0), 0.0, 1.0);
	if (smile_map < 0.5 || max(max(skin_flaws.x, skin_flaws.y), max(skin_flaws.z, skin_flaws.w)) <= 0.0) {
		return flaws;
	}
	float seed = skin_marks.z;
	vec2 mm = uv * FACE_MM;
	vec4 region = texture(region_texture, uv);  // R: where blood shows, A: where marks may be
	if (skin_flaws.x > 0.0) {
		flaw_blemishes(mm, skin_flaws.x, seed, flaws);
	}
	if (skin_flaws.y > 0.0) {
		flaw_veins(mm, skin_flaws.y, seed, region.r, flaws);
	}
	float allowed = skin_details_marks(region.a) * (1.0 - skin_details_lids(region.b).x);
	flaws.tint = mix(vec3(1.0), flaws.tint, allowed);
	flaws.slope *= allowed;
	flaws.smooth_skin *= allowed;
	if (skin_flaws.z > 0.0) {  // (these may cross a lip)
		flaw_scars(uv, skin_flaws.z, seed, flaws);
	}
	flaws.pores = 1.0 + skin_flaws.w * large_pores * smoothstep(0.1, 0.6, region.r);
	flaws.slope.y = -flaws.slope.y;  // (v runs down the map, the relief's y up)
	return flaws;
}
