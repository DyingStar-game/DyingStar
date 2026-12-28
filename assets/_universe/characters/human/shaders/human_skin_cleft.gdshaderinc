// The dimple of a chin: a groove down its middle that widens to its bottom, a notch between two swellings lower down, or a mere pit. As
// deep as the person's own (skin_detail.z: their slider Chin_ChinCleft), of the shape and at the height their seed gives. In the skin's
// shading: the head has a point every 3 to 4 mm there, too few to fold.
// Shapes, places and shares are those of 207 chins of FFHQ told by eye (tools/character/face_survey/cleft_measure.py): laid on their
// middles and averaged, by kind, they are half as dark 2 mm aside of a groove's middle, 3 mm of a pit's and 4 mm of a notch's.
// Included by human_skin.gdshader, after human_skin_detail.gdshaderinc. Lengths are in millimetres of skin.

// The deepest of each: x how deep, y how wide at its top and z at its bottom (deviations), w how far up from its middle it goes.
const vec4 CLEFT_GROOVE = vec4(1.1, 2.1, 3.2, 4.0);
const vec4 CLEFT_NOTCH = vec4(1.1, 2.4, 4.2, 2.5);
const vec4 CLEFT_PIT = vec4(1.1, 2.7, 2.7, 2.4);
// How many of those who have one have a groove, and up to where a notch (the rest: pits). ComplexionNative.Nearest has them too.
const vec2 CLEFT_KINDS = vec2(0.3, 0.72);
// Where the middle of each kind is, down the face's square, and how far up or down one is from the next (mm).
const vec3 CLEFT_AT = vec3(0.7725, 0.7808, 0.770);
const float CLEFT_SPREAD = 3.0;
// Millimetres of skin across and down the square, there.
const vec2 CLEFT_MM = vec2(182.8, 370.4);
// The crease at the bottom of a groove: how wide (its deviation, mm) and how much of its depth it is.
const float CLEFT_CREASE = 0.9;
const float CLEFT_CREASED = 0.16;
// How many grooves are forked at their top (a Y).
const float CLEFT_FORKED = 0.35;
// How much of the light the deepest keeps out, 0..1: whatever the light, the middle of a dimple is dark.
uniform float cleft_shade : hint_range(0.0, 1.0) = 0.24;

float cleft_from(vec2 p, vec2 a, vec2 b) {
	vec2 way = b - a;
	return length(p - a - way * clamp(dot(p - a, way) / max(dot(way, way), 1e-6), 0.0, 1.0));
}

// x = the chin's height (mm) over what it is without its dimple, y = how far into it, 0..1. p: mm from its middle, y down; kind: a CLEFT_
// above; round: 1 for a pit; forked: 0..1.
vec2 cleft_height(vec2 p, vec4 kind, float round_, float forked) {
	float along = smoothstep(-kind.w - 4.0, -kind.w + 4.0, p.y) * (1.0 - smoothstep(3.0, 11.0, p.y));
	along = mix(along, exp(-0.5 * p.y * p.y / (kind.w * kind.w)), round_);
	float wide = mix(kind.y, kind.z, smoothstep(-kind.w, 6.0, p.y));
	float hollow = exp(-0.5 * p.x * p.x / (wide * wide)) * along;
	float crease = exp(-0.5 * p.x * p.x / (CLEFT_CREASE * CLEFT_CREASE)) * along;
	float arm = cleft_from(vec2(abs(p.x), p.y), vec2(0.0, 2.0 - kind.w), vec2(3.0, -1.5 - kind.w)) / 1.9;
	hollow = max(hollow, 0.6 * forked * exp(-0.5 * arm * arm));
	float aside = abs(p.x) - 2.6 * wide;
	float swelling = exp(-0.5 * aside * aside / (wide * wide)) * along;
	float deep = mix(hollow, crease, CLEFT_CREASED);
	return vec2(kind.x * (0.2 * swelling - deep), deep);
}

// The dimple here: xy = its slope (tangent space), z = how much of the light it keeps out, 0..1.
vec3 skin_cleft(vec2 uv) {
	float deep = skin_detail.z;
	vec2 p = (uv - vec2(0.5, CLEFT_AT.x)) * CLEFT_MM;
	if (smile_map < 0.5 || deep <= 0.0 || abs(p.x) > 22.0 || abs(p.y) > 20.0) {
		return vec3(0.0);
	}
	float pick = fract(skin_marks.z * 29.31);
	float notch = step(CLEFT_KINDS.x, pick);
	float pit = step(CLEFT_KINDS.y, pick);
	vec4 kind = mix(mix(CLEFT_GROOVE, CLEFT_NOTCH, notch), CLEFT_PIT, pit);
	p.y = (uv.y - mix(mix(CLEFT_AT.x, CLEFT_AT.y, notch), CLEFT_AT.z, pit)) * CLEFT_MM.y - (fract(skin_marks.z * 17.93) * 2.0 - 1.0) * CLEFT_SPREAD;
	p.x -= (fract(skin_marks.z * 7.77) * 2.0 - 1.0) * 0.6;
	float forked = (1.0 - notch) * smoothstep(CLEFT_FORKED + 0.05, CLEFT_FORKED - 0.05, fract(skin_marks.z * 43.7));
	const vec2 STEP = vec2(0.35, 0.0);
	float across = cleft_height(p + STEP, kind, pit, forked).x - cleft_height(p - STEP, kind, pit, forked).x;
	float down = cleft_height(p + STEP.yx, kind, pit, forked).x - cleft_height(p - STEP.yx, kind, pit, forked).x;
	return vec3(vec2(-across, down) * deep / (2.0 * STEP.x), cleft_shade * deep * cleft_height(p, kind, pit, forked).y);
}
