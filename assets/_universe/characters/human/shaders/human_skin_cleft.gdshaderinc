// The dimple of a chin: a wide soft hollow between two swellings, and a finer groove down its middle -- forked at the top (a Y), plain
// and low, or a mere pit. As deep as the person's own (skin_detail.z: their slider Chin_ChinCleft), of the shape and at the height
// their seed gives. In the skin's shading: the head has a point every 3 to 4 mm there, too few to fold.
// Included by human_skin.gdshader, after human_skin_detail.gdshaderinc. Lengths are in millimetres of skin.

// The deepest hollow (mm) of each shape, x its groove's own depth, y the hollow's, z how wide the hollow is (its deviation), w how long
// its groove is to either side of the middle.
const vec4 CLEFT_FORKED = vec4(1.3, 1.8, 4.5, 4.5);
const vec4 CLEFT_LOW = vec4(0.8, 1.1, 4.0, 4.0);
const vec4 CLEFT_PIT = vec4(0.9, 0.8, 3.4, 1.0);
// How many of those who have one have it forked, and up to where low (the rest: pits).
const vec2 CLEFT_KINDS = vec2(0.45, 0.75);
// Where it is on the face's square: a forked one's or a pit's middle, a low one's, and how far up or down one is from the next (mm).
const vec2 CLEFT_AT = vec2(0.757, 0.767);
const float CLEFT_SPREAD = 1.5;
// Millimetres of skin across and down the square, there.
const vec2 CLEFT_MM = vec2(182.8, 370.4);
// The groove's width (its deviation, mm).
const float CLEFT_FINE = 1.45;
// How much of the light the deepest groove keeps out, 0..1.
uniform float cleft_shade : hint_range(0.0, 1.0) = 0.1;

float cleft_from(vec2 p, vec2 a, vec2 b) {
	vec2 way = b - a;
	return length(p - a - way * clamp(dot(p - a, way) / max(dot(way, way), 1e-6), 0.0, 1.0));
}

// x = the chin's height (mm) over what it is without its dimple, y = how deep in the groove, 0..1. p: mm from its middle, y down; kind: a
// CLEFT_ above; forked 0..1.
vec2 cleft_height(vec2 p, vec4 kind, float forked) {
	float reach = kind.w;
	float around = smoothstep(-reach - 6.0, -reach + 1.0, p.y) * (1.0 - smoothstep(reach - 1.0, reach + 7.0, p.y));
	float hollow = exp(-0.5 * p.x * p.x / (kind.z * kind.z)) * around;
	float aside = abs(p.x) - 2.3 * kind.z;
	float swelling = exp(-0.5 * aside * aside / (kind.z * kind.z)) * around;
	vec2 fork = vec2(0.0, -0.25 * reach);
	float stem = cleft_from(p, vec2(0.0, reach), fork) / CLEFT_FINE;
	float arm = cleft_from(vec2(abs(p.x), p.y), fork, vec2(0.62 * reach * forked, -reach)) / CLEFT_FINE;
	float groove = max(exp(-0.5 * stem * stem), 0.8 * forked * exp(-0.3 * arm * arm));
	groove *= 1.0 - 0.75 * smoothstep(0.0, reach, abs(p.y + 0.1 * reach)) * smoothstep(1.5, 4.0, reach);
	return vec2(-hollow * kind.y - groove * kind.x + 0.3 * kind.y * swelling, min(groove + 0.35 * hollow, 1.0));
}

// The dimple here: xy = its slope (tangent space), z = how much of the light it keeps out, 0..1.
vec3 skin_cleft(vec2 uv) {
	float deep = skin_detail.z;
	vec2 p = (uv - vec2(0.5, CLEFT_AT.x)) * CLEFT_MM;
	if (smile_map < 0.5 || deep <= 0.0 || abs(p.x) > 22.0 || abs(p.y) > 18.0) {
		return vec3(0.0);
	}
	float pick = fract(skin_marks.z * 29.31);
	float forked = pick < CLEFT_KINDS.x ? 1.0 : 0.0;
	vec4 kind = pick < CLEFT_KINDS.x ? CLEFT_FORKED : (pick < CLEFT_KINDS.y ? CLEFT_LOW : CLEFT_PIT);
	float low = pick >= CLEFT_KINDS.x && pick < CLEFT_KINDS.y ? CLEFT_AT.y : CLEFT_AT.x;
	p.y = (uv.y - low) * CLEFT_MM.y - (fract(skin_marks.z * 17.93) * 2.0 - 1.0) * CLEFT_SPREAD;
	p.x -= (fract(skin_marks.z * 7.77) * 2.0 - 1.0) * 0.6;
	const vec2 STEP = vec2(0.35, 0.0);
	float across = cleft_height(p + STEP, kind, forked).x - cleft_height(p - STEP, kind, forked).x;
	float down = cleft_height(p + STEP.yx, kind, forked).x - cleft_height(p - STEP.yx, kind, forked).x;
	return vec3(vec2(-across, down) * deep / (2.0 * STEP.x), cleft_shade * deep * cleft_height(p, kind, forked).y);
}
