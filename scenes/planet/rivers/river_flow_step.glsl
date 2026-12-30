#[compute]
#version 450
// The rivers' water round the eye (RiverFlow), one step: shallow water over the bed as the ground draws it, stones included.
// What is followed is what differs from the river at rest: gravity pulls on the surface's height over the river's own sloping
// level, the bed drags the water back to the river's own current. A river with nothing in it stays as it is; a stone parts it,
// piles it up in front, leaves a wake and eddies behind; a ledge breaks it into foam.
//
// The state, a cell: r the surface over the river's level (m, at its middle), g the current along x through its right side, b along
// y through its far side (m/s), a the foam (0..1). Two passes a step (Push.pass_id): 0 the currents (carried along, pulled, dragged), 1 the
// surface and the foam, from the new currents.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D state_in;
layout(set = 0, binding = 1, rgba32f) uniform restrict writeonly image2D state_out;
layout(set = 0, binding = 2) uniform sampler2D bed;       // r the bed, g the river's level (m, over a common height; -1e4: no river), ba its own current (m/s)
layout(set = 0, binding = 3) uniform sampler2D wide;      // the wider plane's state
layout(set = 0, binding = 4) uniform sampler2D wide_bed;

layout(push_constant, std430) uniform Push {
	vec2 centre;       // of this plane, on the common axes (m)
	vec2 wide_centre;
	float cell;        // m
	float dt;          // s
	float wide_span;   // m, 0: no wider plane
	float time;        // s
	ivec2 shift;       // the cells this plane has moved by since its last step
	int pass_id;
	int fresh;         // 1: nothing before
} push;

const float G = 9.81;
const float DEEP_M = 7.0;       // deeper water is given this depth's waves: the step need not follow faster ones
const float DRAG = 0.028;       // of the bed
const float LEVEL_S = 14.0;     // the surface comes back to the river's own in this time
const float FOAM_S = 4.5;
const float BORDER = 40.0;      // cells over which the plane follows the wider one
const float FAST = 9.0;         // m/s, at most
const float DRY = 0.02;
const float CALM = 0.03;        // of what piles up or empties between two cells: in deep water running along an axis it would grow to a chop of single cells

ivec2 size;

vec4 at_bed(ivec2 p) { return texelFetch(bed, clamp(p, ivec2(0), size - 1), 0); }
float depth0(ivec2 p) { vec4 b = at_bed(p); return b.g - b.r; }

float hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}
float noise(vec2 p) {
	vec2 i = floor(p), f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y) * 2.0 - 1.0;
}

// The river with nothing in it at cell p, as a state; its current a little uneven, as if stirred by what lies upstream.
vec4 at_rest(ivec2 p) {
	vec4 b = at_bed(p);
	vec2 c = (vec2(p) + 0.5 - 0.5 * vec2(size)) * push.cell + push.centre;
	vec2 u = b.ba;
	vec2 q = (c - u * push.time * 0.8) * 0.35;
	float s = length(u) * 0.16;
	return vec4(0.0, u + s * vec2(noise(q), noise(q + 57.3)), 0.0);
}

// What the wider plane knows at cell p.
vec4 from_wide(ivec2 p) {
	if (push.wide_span <= 0.0) {
		return at_rest(p);
	}
	vec2 c = (vec2(p) + 0.5 - 0.5 * vec2(size)) * push.cell + push.centre;
	vec2 uv = (c - push.wide_centre) / push.wide_span + 0.5;
	if (any(lessThan(uv, vec2(0.02))) || any(greaterThan(uv, vec2(0.98)))) {
		return at_rest(p);
	}
	return textureLod(wide, uv, 0.0);
}

bool outside(ivec2 p) { return any(lessThan(p, ivec2(0))) || any(greaterThanEqual(p, size)); }

vec4 before(ivec2 p) {
	ivec2 q = push.pass_id == 0 ? p + push.shift : p;
	if (push.fresh == 1 && push.pass_id == 0) {
		return from_wide(p);
	}
	return outside(q) ? from_wide(clamp(p, ivec2(0), size - 1)) : texelFetch(state_in, q, 0);
}

// Catmull-Rom over 16 cells, kept between the four nearest: carried water keeps its eddies.
vec4 carried(vec2 at) {
	vec2 q = at - 0.5;
	ivec2 i = ivec2(floor(q));
	vec2 f = q - vec2(i);
	vec4 wx = vec4(((-0.5 * f.x + 1.0) * f.x - 0.5) * f.x, (1.5 * f.x - 2.5) * f.x * f.x + 1.0, ((-1.5 * f.x + 2.0) * f.x + 0.5) * f.x, (0.5 * f.x - 0.5) * f.x * f.x);
	vec4 wy = vec4(((-0.5 * f.y + 1.0) * f.y - 0.5) * f.y, (1.5 * f.y - 2.5) * f.y * f.y + 1.0, ((-1.5 * f.y + 2.0) * f.y + 0.5) * f.y, (0.5 * f.y - 0.5) * f.y * f.y);
	vec4 sum = vec4(0.0), lo = vec4(1e9), hi = vec4(-1e9);
	for (int y = 0; y < 4; y++) {
		vec4 row = vec4(0.0);
		for (int x = 0; x < 4; x++) {
			vec4 v = before(i + ivec2(x - 1, y - 1));
			row += v * wx[x];
			if (x > 0 && x < 3 && y > 0 && y < 3) {
				lo = min(lo, v);
				hi = max(hi, v);
			}
		}
		sum += row * wy[y];
	}
	return clamp(sum, lo, hi);
}

// How much this cell follows the wider plane.
float border(ivec2 p) {
	vec2 e = min(vec2(p), vec2(size - 1 - p));
	return 1.0 - smoothstep(0.0, BORDER, min(e.x, e.y));
}

float water(ivec2 p, float eta) { return max(depth0(p) + eta, 0.0); }

void currents(ivec2 p) {
	vec4 s = before(p), r = before(p + ivec2(1, 0)), f = before(p + ivec2(0, 1));
	vec2 mid = vec2(p) + 0.5;
	// Through the right side: there, the current along y is the mean of its four neighbours'.
	vec4 l_ = before(p + ivec2(0, -1)), rl = before(p + ivec2(1, -1));
	vec2 ur = vec2(s.g, 0.25 * (s.b + r.b + l_.b + rl.b));
	vec4 b_ = before(p + ivec2(-1, 0)), fb = before(p + ivec2(-1, 1));
	vec2 uf = vec2(0.25 * (s.g + b_.g + f.g + fb.g), s.b);
	float u = carried(mid - ur * push.dt / push.cell).g;
	float v = carried(mid - uf * push.dt / push.cell).b;
	vec4 rest = at_rest(p), rest_r = at_rest(p + ivec2(1, 0)), rest_f = at_rest(p + ivec2(0, 1));
	float d = water(p, s.r), dr = water(p + ivec2(1, 0), r.r), df = water(p + ivec2(0, 1), f.r);
	vec4 bp = at_bed(p), br = at_bed(p + ivec2(1, 0)), bf = at_bed(p + ivec2(0, 1));
	// The pull of the surface, over the river's own level; from a dry side, only once the water stands over it.
	float hx = max(d, dr), hy = max(d, df);
	u -= push.dt * G * min(1.0, DEEP_M / max(hx, 0.1)) * (r.r - s.r) / push.cell;
	v -= push.dt * G * min(1.0, DEEP_M / max(hy, 0.1)) * (f.r - s.r) / push.cell;
	float gather = s.g - b_.g + s.b - l_.b;
	u += CALM * min(hx / 3.0, 1.0) * (r.g - s.g + r.b - rl.b - gather);
	v += CALM * min(hy / 3.0, 1.0) * (f.g - fb.g + f.b - s.b - gather);
	// The bed's drag, against the slope that drives the river: at rest they make even.
	vec2 want_x = 0.5 * (rest.gb + rest_r.gb), want_y = 0.5 * (rest.gb + rest_f.gb);
	float kx = DRAG / max(hx, 0.15), ky = DRAG / max(hy, 0.15);
	u = (u + push.dt * kx * want_x.x * length(want_x)) / (1.0 + push.dt * kx * length(ur));
	v = (v + push.dt * ky * want_y.y * length(want_y)) / (1.0 + push.dt * ky * length(uf));
	// No way through a stone or a bank.
	if (max(d, dr) < DRY || (d < DRY && br.g + r.r < bp.r) || (dr < DRY && bp.g + s.r < br.r)) {
		u = 0.0;
	}
	if (max(d, df) < DRY || (d < DRY && bf.g + f.r < bp.r) || (df < DRY && bp.g + s.r < bf.r)) {
		v = 0.0;
	}
	float k = border(p);
	if (k > 0.0) {
		vec4 w = from_wide(p);
		float t = min(k * push.dt * 6.0, 1.0);
		u = mix(u, w.g, t);
		v = mix(v, w.b, t);
	}
	imageStore(state_out, p, vec4(s.r, clamp(u, -FAST, FAST), clamp(v, -FAST, FAST), s.a));
}

void surface(ivec2 p) {
	vec4 s = before(p), l_ = before(p + ivec2(-1, 0)), n = before(p + ivec2(0, -1)), r = before(p + ivec2(1, 0)), f = before(p + ivec2(0, 1));
	float d = water(p, s.r), dl = water(p + ivec2(-1, 0), l_.r), dr = water(p + ivec2(1, 0), r.r), dn = water(p + ivec2(0, -1), n.r), df = water(p + ivec2(0, 1), f.r);
	// What goes through each side: the depth it comes from.
	float out_x = s.g * (s.g > 0.0 ? d : dr), in_x = l_.g * (l_.g > 0.0 ? dl : d);
	float out_y = s.b * (s.b > 0.0 ? d : df), in_y = n.b * (n.b > 0.0 ? dn : d);
	vec4 rest = at_bed(p);
	bool river = rest.g > -9000.0;
	float eta = s.r - push.dt * (out_x - in_x + out_y - in_y) / push.cell;
	eta -= eta * push.dt / LEVEL_S;
	eta = river ? clamp(eta, -max(depth0(p), 0.0), 3.0) : 0.0;
	vec2 u = 0.5 * vec2(s.g + l_.g, s.b + n.b);
	// Foam: where the water closes on itself, shears, or stands steep.
	float close_ = max(-(s.g - l_.g + s.b - n.b) / push.cell, 0.0);
	float turn = abs((r.b - l_.b) - (f.g - n.g)) / (2.0 * push.cell);
	float steep = length(vec2(r.r - l_.r, f.r - n.r)) / (2.0 * push.cell);
	float fast = length(u), froude = fast / sqrt(G * max(d, 0.05));
	float white = smoothstep(0.5, 2.2, close_) * smoothstep(0.7, 1.6, fast) + 0.6 * smoothstep(1.2, 3.2, turn) * smoothstep(0.8, 2.0, fast)
			+ smoothstep(0.18, 0.5, steep) * smoothstep(0.6, 1.4, fast) + smoothstep(1.0, 1.9, froude) * smoothstep(1.0, 2.2, fast);
	float foam = carried(vec2(p) + 0.5 - u * push.dt / push.cell).a;
	foam += push.dt * (min(white, 1.0) * 2.6 * (1.0 - foam) - foam / FOAM_S);
	foam = d > DRY ? clamp(foam, 0.0, 1.0) : 0.0;
	float k = border(p);
	if (k > 0.0) {
		vec4 w = from_wide(p);
		float t = min(k * push.dt * 6.0, 1.0);
		eta = mix(eta, w.r, t);
		foam = mix(foam, w.a, t);
	}
	imageStore(state_out, p, vec4(eta, s.g, s.b, foam));
}

void main() {
	size = textureSize(bed, 0);
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	if (outside(p)) {
		return;
	}
	if (push.pass_id == 0) {
		currents(p);
	} else {
		surface(p);
	}
}
