#[compute]
#version 450
// The vegetation's sorting, on the graphics card, every frame (FoliageField): which plants are in view, at which level of
// detail, nearest first. Three passes over the same buffers, picked by the push constant:
//   0  every plant of every page is judged: hidden, or drawn in one or two lists (two while a level fades into the next),
//      and counted in its list's distance bin; plus its model's shadow list when it stands near enough;
//   1  each list's bins become places (running sums) and its draw command gets its instance count;
//   2  every plant kept is written at its place.
// A list is one mesh (a model at one level, a model's shadow, every postcard together): one indirect draw each, whatever
// the number of plants. Nearest first, the leaves in front hide those behind before they are shaded: a dense forest pays
// for what is seen of it, not for what it holds.
layout(local_size_x = 128, local_size_y = 1, local_size_z = 1) in;

const uint PAGE = 128u;
const uint BINS = 64u;
const uint NONE = 0xFFFFFFFFu;

struct Page {
	vec4 at;     // xyz: where the block's frame stands, from the field's anchor (m); w: model << 16 | scarred << 15 | how much of it is not there yet (127: all) << 8 | plants in the page
	vec4 ball;   // the sphere round its plants (from the anchor), radius
};
struct Model {
	vec4 shape;  // height of the middle, radius of the sphere round it, height, half width (m, at scale 1)
	vec4 ends;   // where each level ends (m, at scale 1); after the last the postcard begins, or the plant is gone
	uvec4 lists; // its first list, how many levels | (the list of its folder's shadows on the ground + 1) << 8, its shadow list (or NONE), its layer in the postcards + 1 (0: none)
	vec4 gone;   // x: where it is drawn no more (a tree: true metres, whatever its size and the lens); y: over what share of its end a level becomes the next (0: 0.28 for a tree, 0.12);
	             // z: each plant's own end is up to this share nearer (own_end); w: it comes pixel by pixel over so far past more.y (m)
	vec4 more;   // how far it casts a shadow (m), nearer than this it is not drawn (the far carpet), 1: it has a trunk that breaks, the list of its folder's postcards
};
struct List {
	uvec4 d;     // indices of its mesh, places, first place in the output, -
};

layout(set = 0, binding = 0, std430) restrict readonly buffer Plants { vec4 rows[]; };
layout(set = 0, binding = 1, std430) restrict readonly buffer Pages { Page pages[]; };
layout(set = 0, binding = 2, std430) restrict readonly buffer Models { Model models[]; };
layout(set = 0, binding = 3, std430) restrict readonly buffer Lists { List lists[]; };
layout(set = 0, binding = 4, std430) restrict buffer Kept { uint kept[]; };      // 4 a plant: list a, list b, shadow list, stump
layout(set = 0, binding = 5, std430) restrict buffer Counts { uint counts[]; };  // lists x BINS
layout(set = 0, binding = 6, std430) restrict writeonly buffer Commands { uint commands[]; };  // 5 a list
layout(set = 0, binding = 7, std430) restrict writeonly buffer Drawn { vec4 drawn[]; };        // 4 a plant drawn
layout(set = 0, binding = 8, std430) restrict readonly buffer Frame {
	vec4 planes[6];   // the camera's, from the anchor: inside where dot(n, p) <= d
	vec4 eye;         // the camera from the anchor; w: how much farther each level goes (screen and lens)
	vec4 sun;         // x: how many segments of scars; w: every distance is judged times this (1; the workshop's measure of what jumps when one comes nearer)
	// The great cyclone (Cyclone), when it has tried the trees here:
	vec4 gale;        // which way the first ones fall; w: the strongest sustained wind so far where the eye is (m/s; 0: none)
	vec4 gale_slope;  // how that changes from place to place (m/s a metre); w: how fast it rises, or rose last (m/s a second)
	vec4 gale_last;   // which way the last ones fall; w: the strongest wind there will be (m/s)
	vec4 gale_age;    // how long ago that wind was reached, how long the trees lie, how long they take to grow again (s)
} frame;
// What a crash went through (NovaScars), cut in straight segments. The same rule on every machine: the plants under one are felled
// as the wreck passes, from their place and the time alone -- nothing about them is sent, nor kept.
struct Seg {
	vec4 a;      // one end, on the ground (from the anchor), how far along the scar it is (m)
	vec4 b;      // the other end
	vec4 up;     // away from the planet; w: half the wreck's width (m)
	vec4 when;   // how long ago the wreck passed each end (s), how high its belly was over the ground there (m)
	vec4 more;   // the scar's number, how long it stays (s; 0: for good), how long the plants take to grow again (s), -
};
layout(set = 0, binding = 9, std430) restrict readonly buffer Scars { Seg segs[]; };
layout(push_constant, std430) uniform Push { uint pass_id; uint n_lists; uint pad0; uint pad1; } push;

uint levels_of(Model m) {
	return m.lists.y & 0xFFu;
}

bool seen(vec3 c, float r) {
	for (int i = 0; i < 6; i++) {
		if (dot(frame.planes[i].xyz, c) - frame.planes[i].w > r) {
			return false;
		}
	}
	return true;
}

float rand(uint x) {
	x = x * 747796405u + 2891336453u;
	x = ((x >> ((x >> 28u) + 4u)) ^ x) * 277803737u;
	return float((x >> 22u) ^ x) / 4294967295.0;
}

// A tree's levels change a little nearer or farther than its neighbour's: no ring of them changes together.
float lod_shift(uint i) {
	return 0.88 + 0.24 * rand(i ^ 0x5bd1e995u);
}

// Its own number, from how it was laid: the same on every machine, whatever page it lies in.
uint laid_key(float xx, float zz) {
	return uint((xx + 8.0) * 4096.0) ^ (uint((zz + 8.0) * 4096.0) << 13u);
}

// Where plant i is drawn no more: with a share in gone.z each has its own, so that a block laid in view fills one by one.
float own_end(Model m, uint i) {
	return m.gone.z > 0.0 ? m.gone.x * (1.0 - m.gone.z * rand(laid_key(rows[i * 4u].x, rows[i * 4u + 2u].z) ^ 0x7f4a7c15u)) : m.gone.x;
}

const float SHEET_MARK = 1.0e6;  // NovaScatter.SHEET_MARK, SHEET_WHOLE
const uint SHEET_WHOLE = 511u;

const uint WHOLE = 0u, TOP = 1u, STUMP = 2u, PIERCED = 3u;  // what of a plant is drawn (foliage.gdshaderinc, foliage_part)
const float LEAN_M = 5.0;   // beyond the scar's edge, the trees that only lean

struct Plant {
	vec3 x, y, z, o;  // its axes (their length: its scale) and its foot, from the anchor
	uint part;
	uint cut;         // where its trunk is broken (cut_height)
	bool gone;
};

float cut_height(uint cut) {
	float k = float(cut) / 63.0;
	return k * k * 70.0;
}

vec3 turn(vec3 v, vec3 axis, float c, float s) {
	return v * c + cross(axis, v) * s + axis * dot(axis, v) * (1.0 - c);
}

// The scar's edge is not a line: how much of its half width it has there (NovaScars.edge, the same).
float scar_edge(float along, float side, float number) {
	return 0.84 + 0.10 * sin(along * 0.21 + number) + 0.08 * sin(along * 0.53 + number * 1.7 + side * 2.0);
}

Plant plant_of(uint i, Page p) {
	vec4 r0 = rows[i * 4u], r1 = rows[i * 4u + 1u], r2 = rows[i * 4u + 2u];
	Plant q;
	q.x = vec3(r0.x, r1.x, r2.x);
	q.y = vec3(r0.y, r1.y, r2.y);
	q.z = vec3(r0.z, r1.z, r2.z);
	q.o = p.at.xyz + vec3(r0.w, r1.w, r2.w);
	q.part = WHOLE;
	q.cut = 0u;
	q.gone = false;
	return q;
}

// A trunk that goes down towards [to] (its hinge: [axis]), broken [want] m up (0.01: torn out whole), so many seconds ago; the wreck
// threw it so far, and out of its way ([thrown], [shoved], m). How far it leans now (rad).
float topple(inout Plant q, Model m, vec3 up, vec3 to, vec3 axis, float want, float age, float thrown, vec3 shoved, float r1, float r2) {
	float sc = length(q.y);
	vec3 own = q.y / sc;
	float high = m.shape.z * sc;
	q.cut = uint(clamp(ceil(sqrt(max(want / sc, 0.0) / 70.0) * 63.0), 1.0, 63.0));  // 1: torn out whole
	float at_m = cut_height(q.cut) * sc;
	q.part = TOP;
	float fall = sqrt(2.0 * (at_m + 0.30 * max(high - at_m, 1.0)) / 9.0) * mix(0.85, 1.25, r1);
	float x = age / fall;
	float y = min(x, 1.0);
	float ease = x < 1.0 ? x * x * (1.6 - 0.6 * x) : 1.0 - 0.04 * exp(-4.0 * (x - 1.0)) * abs(sin(7.0 * (x - 1.0)));
	float lean = radians(mix(80.0, 88.0, r2)) * ease;
	vec3 butt = q.o + own * at_m * (1.0 - y * y) + to * thrown * (q.cut == 1u ? 0.4 : 1.0) * y + up * 0.35 * y + shoved * y;
	q.o = butt - turn(own * at_m, axis, cos(lean), sin(lean));
	return lean;
}

void lay(inout Plant q, vec3 axis, float lean) {
	float c = cos(lean), s = sin(lean);
	q.x = turn(q.x, axis, c, s);
	q.y = turn(q.y, axis, c, s);
	q.z = turn(q.z, axis, c, s);
}

// It grows again, [age] s after it should.
void sprout(inout Plant q, float age, float takes, float r1) {
	float back = smoothstep(0.0, 1.0, age / max(takes, 0.1) * 1.4 - 0.4 * r1);
	q.gone = back < 0.02;
	q.x *= back;
	q.y *= back;
	q.z *= back;
}

const float HOLD_LEAST = 27.0, HOLD_MORE = 56.0;  // Cyclone.hold

// What the great cyclone made of it: each tree stands up to a wind of its own, and is down once the place has had a stronger one.
void blown(inout Plant q, Model m) {
	if (frame.gale.w <= HOLD_LEAST || m.more.z < 0.5) {
		return;
	}
	uint key = laid_key(q.x.x, q.z.z);
	float hold = HOLD_LEAST + HOLD_MORE * rand(key ^ 0x51ED270Bu);
	float top = frame.gale.w + dot(frame.gale_slope.xyz, q.o - frame.eye.xyz);
	if (top <= hold) {
		return;
	}
	float r1 = rand(key), r2 = rand(key ^ 0x2545F491u), r3 = rand(key ^ 0x9E3779B9u);
	if (frame.gale_age.x > frame.gale_age.y) {
		sprout(q, frame.gale_age.x - frame.gale_age.y, frame.gale_age.z, r1);
		return;
	}
	float age = frame.gale_age.x + (top - hold) / max(frame.gale_slope.w, 1e-4);
	vec3 up = normalize(q.y);
	vec3 to = mix(frame.gale.xyz, frame.gale_last.xyz, clamp((hold - HOLD_LEAST) / max(frame.gale_last.w - HOLD_LEAST, 1.0), 0.0, 1.0));
	to = normalize(to + cross(up, to) * ((r3 - 0.5) * 0.9));
	vec3 axis = normalize(cross(up, to));
	float high = m.shape.z * length(q.y);
	// Half are torn out with their roots, half break.
	float want = r2 < 0.5 ? 0.01 : high * mix(0.10, 0.42, r1);
	lay(q, axis, topple(q, m, up, to, axis, want, age, 0.12 * high * r3, vec3(0.0), r1, r2));
}

// What the scars made of it.
void fell(inout Plant q, Model m) {
	uint n = uint(frame.sun.x + 0.5);
	float best = 1e9, t = 0.0;
	uint at = 0u;
	for (uint k = 0u; k < n; k++) {
		vec3 ab = segs[k].b.xyz - segs[k].a.xyz;
		vec3 ap = q.o - segs[k].a.xyz;
		vec3 up = segs[k].up.xyz;
		ab -= up * dot(ab, up);
		ap -= up * dot(ap, up);
		float u = clamp(dot(ap, ab) / max(dot(ab, ab), 1e-3), 0.0, 1.0);
		float d = distance(ap, ab * u) / segs[k].up.w;
		if (d < best && mix(segs[k].when.x, segs[k].when.y, u) > 0.0) {
			best = d;
			t = u;
			at = k;
		}
	}
	if (best > 1e8) {
		return;
	}
	Seg g = segs[at];
	float sc = length(q.y);
	if (m.more.y > 0.0) {  // the far carpet: the wreck's way is cut out of it, pixel by pixel
		q.part = best * g.up.w < g.up.w + m.shape.y * sc ? PIERCED : WHOLE;
		return;
	}
	vec3 up = g.up.xyz;
	vec3 ahead = g.b.xyz - g.a.xyz;
	ahead -= up * dot(ahead, up);
	float len = max(length(ahead), 0.01);
	ahead /= len;
	vec3 out_ = cross(ahead, up);
	float side = dot(q.o - mix(g.a.xyz, g.b.xyz, t), out_);
	float along = mix(g.a.w, g.b.w, t);
	float wide = g.up.w * scar_edge(along, sign(side), g.more.x);
	float off = best * g.up.w;
	if (off > wide + LEAN_M) {
		return;
	}
	float age = mix(g.when.x, g.when.y, t) - off / 45.0;
	if (age <= 0.0) {
		return;
	}
	uint key = laid_key(q.x.x, q.z.z);
	float r1 = rand(key), r2 = rand(key ^ 0x2545F491u), r3 = rand(key ^ 0x9E3779B9u);
	if (g.more.y > 0.0 && age > g.more.y) {
		sprout(q, age - g.more.y, g.more.z, r1);
		return;
	}
	float belly = mix(g.when.z, g.when.w, t);
	float high = m.shape.z * sc;
	vec3 own = q.y / sc;
	bool tree = m.more.z > 0.5;
	if (belly > (tree ? 0.93 * high : 3.0)) {
		return;
	}
	float share = clamp(side / max(wide, 0.1), -1.0, 1.0);
	float hull = min(g.up.w / 9.5, 1.0);  // a narrow hull clears less on each side than a wreck does
	vec3 to = normalize(ahead * (1.0 - 0.35 * abs(share)) + out_ * (share * 0.9 + (r3 - 0.5) * 0.7));
	vec3 axis = normalize(cross(own, to));
	float lean;
	if (off > wide) {  // shoved, still standing
		float ease = 1.0 - exp(-age * 2.2) * cos(age * 4.0);
		lean = radians(mix(4.0, 17.0, r1)) * (1.0 - (off - wide) / LEAN_M) * ease;
		if (!tree) {
			lean *= 2.5;
		}
	} else if (!tree && off > 9.0 * hull && high < 0.5 * m.shape.y) {
		return;  // a carpet of moss or an old log: turned on its edge, it showed its black underside
	} else if (!tree) {
		if (off < 9.0 * hull || (off < 0.9 * wide && r2 < 0.55)) {
			q.gone = true;
			return;
		}
		lean = radians(68.0) * min(age * 3.0, 1.0);
	} else {
		float speed = len / max(g.when.x - g.when.y, 0.01);
		bool low = belly < 2.0;
		// In the trench itself no stump is left: it would stand over the hole.
		float want = low ? (r2 < 0.28 || off < 7.5 * hull ? 0.01 : 0.5 + 2.8 * r1 * r1) : belly + (r1 - 0.5) * 2.4;
		float thrown = min(speed * 0.11, 13.0) * (0.35 + 0.9 * r3) * (1.0 - 0.5 * abs(share));
		vec3 shoved = out_ * (low ? (side < 0.0 ? -1.0 : 1.0) * max((14.0 + 6.0 * r3) * hull - off, 0.0) : 0.0);  // out of the furrow
		lean = topple(q, m, up, to, axis, want, age, thrown, shoved, r1, r2);
	}
	lay(q, axis, lean);
}

// list | bin << 12 | fade << 24
uint word(uint list, uint bin, float fade) {
	return list | (bin << 12u) | (uint(clamp(fade, 0.0, 1.0) * 255.0) << 24u);
}

void judge() {
	uint page = gl_WorkGroupID.x;
	uint k = gl_LocalInvocationID.x;
	uint i = page * PAGE + k;
	uint a = NONE, b = NONE, s = NONE, stump = NONE;
	Page p = pages[page];
	uint mc = floatBitsToUint(p.at.w);
	float there = 1.0 - float((mc >> 8u) & 0x7Fu) / 127.0;  // a block laid in view comes pixel by pixel (FoliageField.FADE_MS)
	if (k < (mc & 0xFFu) && there > 0.0) {
		Model m = models[mc >> 16u];
		float lens = frame.eye.w;
		float near_page = (distance(p.ball.xyz, frame.eye.xyz) - p.ball.w) * frame.sun.w;
		bool page_seen = seen(p.ball.xyz, p.ball.w) && near_page < (m.lists.w != 0u ? m.gone.x : m.gone.x * lens * 1.4);
		bool page_shade = m.lists.z != NONE && near_page < m.more.x;
		if (page_seen || page_shade) {
			Plant q = plant_of(i, p);
			vec3 stood = q.o;
			if ((mc & 0x8000u) != 0u) {
				fell(q, m);
			}
			if (q.part == WHOLE && !q.gone) {
				blown(q, m);
			}
			vec3 up = q.y;
			float sc = length(up);
			up /= max(sc, 1e-6);
			vec3 foot = q.o;
			vec3 to = frame.eye.xyz - foot;
			float h = clamp(dot(to, up), 0.0, m.shape.z * sc);
			// from the plant's axis, less half its width: a crown overhead is near even when its trunk is not
			float d = max(distance(to, up * h) - 0.5 * m.shape.w * sc, 0.0) * frame.sun.w;
			float dl = d / (sc * lens);
			bool tree = m.lists.w != 0u;
			float far = (tree ? d : dl) / own_end(m, i);
			float shown = there * (m.gone.w > 0.0 ? clamp((d - m.more.y) / m.gone.w, 0.0, 1.0) : 1.0);
			if (tree) {
				dl *= lod_shift(i);
			}
			if (page_seen && !q.gone && far < 1.0 && d >= m.more.y && seen(foot + up * m.shape.x * sc, m.shape.y * sc * (frame.gale.w > 0.0 ? 1.2 : 1.0))) {
				uint levels = levels_of(m);
				uint lod = dl < m.ends.x ? 0u : (dl < m.ends.y ? 1u : (dl < m.ends.z ? 2u : 3u));
				lod = min(lod, levels - 1u);
				float edge = m.ends[lod];
				bool card = tree && lod + 1u == levels && dl >= edge;
				uint bin = min(uint(float(BINS) * sqrt(far)), BINS - 1u);
				if (card) {
					a = word(uint(m.more.w), bin, min((1.0 - far) / (m.gone.z > 0.0 ? 0.25 : 0.06), 1.0) * shown);
				} else {
					if (!tree && m.gone.z > 0.0) {  // no postcard to go by: it goes itself
						shown *= min((1.0 - far) / 0.25, 1.0);
					}
					a = word(m.lists.x + lod, bin, shown);
					// The last part of a level: the next one comes in, pixel by pixel.
					float t = (edge - dl) / ((m.gone.y > 0.0 ? m.gone.y : (tree ? 0.28 : 0.12)) * edge);
					if (t < 1.0 && (lod + 1u < levels || tree) && edge < m.gone.x) {
						a = word(m.lists.x + lod, bin, (t * 0.98 + 0.01) * shown);
						b = word(lod + 1u < levels ? m.lists.x + lod + 1u : uint(m.more.w), bin, ((1.0 - t) * 0.98 + 0.01) * shown);
					}
				}
			}
			if (page_shade && !q.gone && d < m.more.x && d >= m.more.y) {
				// Its shadow comes pixel by pixel too, over the last third of its range: alone in a savanna it leapt out of the ground.
				s = word(m.lists.z, 0u, min((m.more.x - d) / (0.33 * m.more.x), 1.0) * shown);
			}
			// Past the range of the sun's shadow map, the shadow it throws on the ground (foliage_shade.gdshader) takes over from the real one.
			uint ground = m.lists.y >> 8u;
			if (ground != 0u && page_seen && far < 1.0 && q.part == WHOLE && !q.gone) {
				float laid = (m.more.x > 0.0 ? 1.0 - clamp((m.more.x - d) / (0.33 * m.more.x), 0.0, 1.0) : 1.0) * min((1.0 - far) / 0.2, 1.0) * shown;
				if (laid > 0.02 && seen(foot, m.shape.y * sc * 2.6)) {
					stump = word(ground - 1u, 0u, laid);
				}
			}
			// What is left standing of a broken trunk.
			if (page_seen && q.part == TOP && q.cut > 1u) {
				float ds = distance(stood, frame.eye.xyz) * frame.sun.w / (sc * lens);
				if (ds < m.ends[levels_of(m) - 1u] && seen(stood, cut_height(q.cut) * sc + 6.0)) {
					uint lod = ds < m.ends.x ? 0u : (ds < m.ends.y ? 1u : (ds < m.ends.z ? 2u : 3u));
					stump = word(m.lists.x + min(lod, levels_of(m) - 1u), min(uint(float(BINS) * sqrt(ds / m.gone.x)), BINS - 1u), 1.0);
				}
			}
		}
	}
	kept[i * 4u] = a;
	kept[i * 4u + 1u] = b;
	kept[i * 4u + 2u] = s;
	kept[i * 4u + 3u] = stump;
	uint w[4] = uint[4](a, b, s, stump);
	for (int j = 0; j < 4; j++) {
		if (w[j] != NONE) {
			atomicAdd(counts[(w[j] & 0xFFFu) * BINS + ((w[j] >> 12u) & 0xFFFu)], 1u);
		}
	}
}

void place() {
	uint l = gl_GlobalInvocationID.x;
	if (l >= push.n_lists) {
		return;
	}
	uint sum = 0u;
	for (uint b = 0u; b < BINS; b++) {
		uint n = counts[l * BINS + b];
		counts[l * BINS + b] = sum;
		sum += n;
	}
	commands[l * 5u] = lists[l].d.x;
	commands[l * 5u + 1u] = min(sum, lists[l].d.y);
	commands[l * 5u + 2u] = 0u;
	commands[l * 5u + 3u] = 0u;
	commands[l * 5u + 4u] = 0u;
}

void write_out() {
	uint page = gl_WorkGroupID.x;
	uint k = gl_LocalInvocationID.x;
	uint i = page * PAGE + k;
	uint w[4] = uint[4](kept[i * 4u], kept[i * 4u + 1u], kept[i * 4u + 2u], kept[i * 4u + 3u]);
	if (w[0] == NONE && w[1] == NONE && w[2] == NONE && w[3] == NONE) {
		return;
	}
	Page p = pages[page];
	uint mc = floatBitsToUint(p.at.w);
	Model m = models[mc >> 16u];
	Plant stood = plant_of(i, p);
	Plant q = stood;
	if ((mc & 0x8000u) != 0u) {
		fell(q, m);
	}
	if (q.part == WHOLE && !q.gone) {
		blown(q, m);
	}
	stood.part = STUMP;
	uint species = m.lists.w != 0u ? m.lists.w - 1u : 15u;  // 15: not a tree, it has no season (teintes.png)
	stood.cut = q.cut;
	float rnd = rand(laid_key(stood.x.x, stood.z.z) ^ 0x632BE59Bu);  // its own number, the same on every machine: its colour comes from it
	vec3 up = q.y;
	float sc = length(up);
	vec3 to = frame.eye.xyz - q.o;
	float d = max(distance(to, up / sc * clamp(dot(to, up) / sc, 0.0, m.shape.z * sc)) - 0.5 * m.shape.w * sc, 0.0) * frame.sun.w;
	float dl = d / (sc * frame.eye.w);
	float grow = 1.0;
	if (m.lists.w != 0u) {
		// The farthest trees stand under the far carpet, small; they grow up through it as one comes nearer, each at its own
		// distance: nothing appears, the crowns rise out of the crowns painted there.
		float far = d / own_end(m, i) + 0.05 * rand(i);
		grow = mix(0.5, 1.0, 1.0 - smoothstep(0.80, 1.0, far));
	} else {
		// A small plant sinks into the ground over the last fifth of its range instead of vanishing.
		grow = m.more.y > 0.0 ? 1.0 : 1.0 - smoothstep(own_end(m, i) * 0.78, own_end(m, i), dl);
	}
	for (int j = 0; j < 4; j++) {
		if (w[j] == NONE) {
			continue;
		}
		uint l = w[j] & 0xFFFu;
		uint at = atomicAdd(counts[l * BINS + ((w[j] >> 12u) & 0xFFFu)], 1u);
		if (at >= lists[l].d.y) {
			continue;
		}
		uint o = (lists[l].d.z + at) * 4u;
		float g = j >= 2 ? 1.0 : grow;
		Plant v = q;
		bool broken = j == 3 && q.part == TOP;  // else its shadow on the ground
		if (broken) {
			v = stood;
		}
		to = frame.eye.xyz - v.o;
		float fade = float(w[j] >> 24u) / 255.0;
		drawn[o] = vec4(vec3(v.x.x, v.y.x, v.z.x) * g, v.o.x);
		drawn[o + 1u] = vec4(vec3(v.x.y, v.y.y, v.z.y) * g, v.o.y);
		drawn[o + 2u] = vec4(vec3(v.x.z, v.y.z, v.z.z) * g, v.o.z);
		// Custom data: the bits of one float (fade 8, coming or going 1, the plant's number 8, its species 4, what of it is drawn 2,
		// where its trunk is broken 6; then 0 and 1, so that they are always those of an ordinary number), and the eye in
		// the plant's own frame -- worked out here from the anchor: on a planet, world positions are too coarse in floats.
		uint part = broken ? STUMP : q.part;
		uint bits = uint(fade * 255.0) | (j == 1 ? 256u : 0u) | (uint(rnd * 255.0) << 9u) | (species << 17u)
				| (part << 21u) | (q.cut << 23u) | (1u << 30u);
		// A piece of the far carpet that lies only partly in its forest: which of its nine points do, in place of its number.
		float mark = rows[i * 4u + 3u].x - SHEET_MARK;
		if (mark >= 0.0 && uint(mark) < SHEET_WHOLE) {
			bits = (bits & 0x406001FFu) | (uint(mark) << 9u) | (1u << 28u);
		}
		vec3 e = vec3(dot(to, v.x), dot(to, v.y), dot(to, v.z)) / (sc * sc * g);
		drawn[o + 3u] = vec4(uintBitsToFloat(bits), e);
	}
}

void main() {
	if (push.pass_id == 0u) {
		judge();
	} else if (push.pass_id == 1u) {
		place();
	} else {
		write_out();
	}
}
