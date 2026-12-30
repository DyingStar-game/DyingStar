#[compute]
#version 450
// The grass round the camera, grown blade by blade on the graphics card every frame (GrassField): nothing is stored of it, nor
// looked at by the processor. Three passes, picked by the push constant:
//   0  each thread is a tile of ground (16 x 16 cells): in view, and as near as its level is for? Then it is kept;
//   1  for the tiles kept, each thread is one cell of the planet's own grid: does it hold a blade, where, how tall, which way does
//      it lean in this wind -- and, if it is in view, it is written in the list of its level of detail;
//   2  each list's draw command gets its count.
// Everything about a blade is a hash of its cell (face, x, y of the HEALPix grid): the same meadow for every player, for ever.
//
// How it thins out. A cell of level L holds the blade of ONE of its four cells of level L - 1, and so on down to the finest
// grid: far away one blade in four stands, then one in sixteen... each one twice as wide as before, so that a stretch of meadow
// stays as closed to the eye. Which of the four stays is the cell's own hash, and the three others sink into the ground over the
// octave before: nothing appears nor vanishes, whatever the speed.
layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

const uint LISTS = 8u;  // blades near, midway, far; ears near, far; flowers near, far; blades on the horizon (GrassField.LISTS)
const uint PATCH = 16u; // blades an instance (GrassField.PATCH)
const int WIDE = 1024;  // blades a row of the image

struct Chunk {
	vec4 at;    // its centre from the anchor (m); w: its altitude over the sea (m)
	vec4 up;    // away from the planet there; w: the planet's radius (m)
	uvec4 id;   // face, x, y of the chunk at its own level, log2 of its level
	uvec4 grid; // quads a side, first vertex, 1: something covers it in places, share of its cells that count (65536: all)
};
struct Job {
	uvec4 d;    // chunk, level, -, -
	ivec4 from; // first tile (16 cells) x, y; tiles a side of the window; tiles a side of the chunk
};
struct Species {
	vec4 size;   // height (m), how much it varies 0..1, width (m), how much it grows in tufts 0..1
	vec4 pose;   // lean at rest (rad), how much it varies, stiffness (1: grass), share of the cells that hold a blade
	vec4 kinds;  // share of ears, of flowers, of dry blades, of bare ground
	vec4 tall;   // an ear's height, a flower's (times the grass), size of the patches (m), least altitude over the sea (m)
	vec4 shore;  // least and greatest distance inland of the shoreline (m, 0: no limit), share left under the trees, ground their clumps hold
	uvec4 clear; // it grows in the clearings of clumps 2^x finest cells wide (0: everywhere), their seed, -, -
};

layout(set = 0, binding = 0, std430) restrict readonly buffer Verts { float verts[]; };    // 3 a vertex, from the chunk's centre
layout(set = 0, binding = 1, std430) restrict readonly buffer Kinds { uint kinds[]; };     // the variant at each vertex; its high half: metres inland of the shoreline
layout(set = 0, binding = 2, std430) restrict readonly buffer Chunks { Chunk chunks[]; };
layout(set = 0, binding = 3, std430) restrict readonly buffer Jobs { Job jobs[]; };
layout(set = 0, binding = 4, std430) restrict readonly buffer Sorts { uint sort_of[256]; Species species[]; };  // variant -> species + 1
layout(set = 0, binding = 5, std430) restrict buffer Counts { uint counts[]; };          // a list each, then the tiles kept
layout(set = 0, binding = 6, std430) restrict writeonly buffer Commands { uint commands[]; };
layout(set = 0, binding = 7, std430) restrict readonly buffer Lists { uvec4 lists[]; };    // indices of its mesh, blades at most, first blade, indices of its casters' mesh
layout(set = 0, binding = 8, rgba32f) uniform restrict writeonly image2D blades;           // 2 texels a blade
layout(set = 0, binding = 9, std430) restrict readonly buffer Frame {
	vec4 planes[6];  // the camera's, from the anchor: inside where dot(n, p) <= d
	vec4 eye;        // from the anchor; w: a pixel's width at one metre (m)
	vec4 east;       // the ground's frame at the anchor; w: where the anchor stands in the wind's pattern (m)
	vec4 north;
	vec4 up;         // w: time (s)
	vec4 wind;       // east, north (m/s), how far it has carried the gusts (m, wrapped)
	vec4 lod;        // up to here (m) every blade stands, how far the grass goes (m), blades near end (m), midway end (m)
	vec4 more;       // width of a finest cell (m), log2 of the finest level, how many pushers, how many segments of scars
	vec4 last;       // from here on (m) a blade is a mere triangle; the least width of a blade on bare ground (pixels); how much sooner than
	                 // lod.x a meadow's blades thin out (a share of it), and tufts' apart
	vec4 push_at[8]; // who walks there: place from the anchor, radius (m)
} frame;
struct Seg { vec4 a; vec4 b; vec4 up; vec4 when; vec4 more; };  // NovaScars.segments
layout(set = 0, binding = 10, std430) restrict readonly buffer Scars { Seg segs[]; };
#include "res://scenes/planet/nova/crash_fire.gdshaderinc"
layout(set = 0, binding = 11, std430) restrict buffer Tiles { ivec4 tiles[]; };           // job, x, y, -
layout(set = 0, binding = 12, std430) restrict readonly buffer Cover { uint cover[]; };    // at each vertex: how bare (a byte), how far from a river (a byte)
layout(push_constant, std430) uniform Push { uint pass_id; uint n_jobs; uint pad0; uint pad1; } push;

uint mix_(uint x) {
	x ^= x >> 16u; x *= 0x7feb352du;
	x ^= x >> 15u; x *= 0x846ca68bu;
	return x ^ (x >> 16u);
}
uint key_of(uvec2 c, uint salt) {
	return mix_(c.x + mix_(c.y + mix_(salt)));
}
float unit(uint h) { return float(h >> 8u) / 16777216.0; }
vec2 unit2(uint h) { return vec2(float(h & 0xFFFFu), float(h >> 16u)) / 65536.0; }

// Smooth noise over the planet's grid, one knot every 2^bits finest cells.
float ground_noise(uvec2 c, vec2 in_cell, uint bits, uint salt) {
	uvec2 k = c >> bits;
	vec2 f = (vec2(c & uvec2((1u << bits) - 1u)) + in_cell) / float(1u << bits);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(unit(key_of(k, salt)), unit(key_of(k + uvec2(1, 0), salt)), f.x),
			mix(unit(key_of(k + uvec2(0, 1), salt)), unit(key_of(k + uvec2(1, 1), salt)), f.x), f.y);
}

// NovaScatter.clump_weight, to the last bit of its integers: the clearings are the trees' own.
uint low_bias(uint x) {
	x ^= x >> 16u; x *= 0x7feb352du;
	x ^= x >> 15u; x *= 0x2c1b3c6du;
	return x ^ (x >> 16u);
}
float clump_corner(uint h, uvec2 k) {
	return float(low_bias(low_bias(low_bias(low_bias(low_bias(h ^ k.x)) ^ k.y)))) / 4294967296.0;
}
float clump_weight(uvec2 c, vec2 in_cell, uint face, uint bits, uint seed, float share) {
	uvec2 k = c >> bits;
	vec2 f = (vec2(c & uvec2((1u << bits) - 1u)) + in_cell) / float(1u << bits);
	f = f * f * (3.0 - 2.0 * f);
	uint h = low_bias(low_bias(seed ^ 0x5BD1E995u ^ 0x9e3779b9u) ^ face);
	float n = mix(mix(clump_corner(h, k), clump_corner(h, k + uvec2(1, 0)), f.x),
			mix(clump_corner(h, k + uvec2(0, 1)), clump_corner(h, k + uvec2(1, 1)), f.x), f.y);
	return smoothstep(1.0 - share - 0.07, 1.0 - share + 0.07, clamp((n - 0.5) * 1.8 + 0.5, 0.0, 1.0));
}

// The gusts: noise over the ground's plane, that travels with the wind. Its lattice comes back every 256 knots.
float gust_noise(vec2 p) {
	ivec2 k = ivec2(floor(p));
	vec2 f = p - vec2(k);
	f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	uvec2 a = uvec2(k & 255), b = uvec2((k + 1) & 255);
	return mix(mix(unit(key_of(a, 77u)), unit(key_of(uvec2(b.x, a.y), 77u)), f.x),
			mix(unit(key_of(uvec2(a.x, b.y), 77u)), unit(key_of(b, 77u)), f.x), f.y);
}

vec3 vert(uint i) { return vec3(verts[i * 3u], verts[i * 3u + 1u], verts[i * 3u + 2u]); }

bool seen(vec3 c, float r) {
	for (int i = 0; i < 6; i++) {
		if (dot(frame.planes[i].xyz, c) - frame.planes[i].w > r) {
			return false;
		}
	}
	return true;
}

// A place of the chunk, 0..1 a side, on the very triangle drawn there (a quad is cut along its i10 - i01 diagonal).
vec3 on_ground(Chunk c, vec2 uv, out uvec3 corner, out vec3 share) {
	float n = float(c.grid.x);
	vec2 g = clamp(uv * n, vec2(0.0), vec2(n - 1e-3));
	uvec2 q = uvec2(g);
	vec2 t = g - vec2(q);
	uint i = c.grid.y + q.y * (c.grid.x + 1u) + q.x;
	uint i10 = i + 1u, i01 = i + c.grid.x + 1u;
	if (t.x + t.y <= 1.0) {
		corner = uvec3(i, i10, i01);
		share = vec3(1.0 - t.x - t.y, t.x, t.y);
	} else {
		corner = uvec3(i01 + 1u, i01, i10);
		share = vec3(t.x + t.y - 1.0, 1.0 - t.x, 1.0 - t.y);
	}
	return vert(corner.x) * share.x + vert(corner.y) * share.y + vert(corner.z) * share.z;
}

const uint MOST_TILES = 32768u;

void keep_tile() {
	Job job = jobs[gl_WorkGroupID.y];
	uint side = uint(job.from.z);
	uint i = gl_WorkGroupID.x * 256u + gl_LocalInvocationIndex;
	if (i >= side * side) {
		return;
	}
	ivec2 tile = job.from.xy + ivec2(i % side, i / side);
	if (any(lessThan(tile, ivec2(0))) || any(greaterThanEqual(tile, ivec2(job.from.w)))) {
		return;
	}
	Chunk c = chunks[job.d.x];
	uint level = job.d.y;
	uvec3 corner;
	vec3 share;
	vec3 mid = c.at.xyz + on_ground(c, (vec2(tile) + 0.5) / float(job.from.w), corner, share);
	float ball = 16.0 * frame.more.x * float(1u << level) * 0.95 + 1.5;
	float to_mid = distance(mid, frame.eye.xyz);
	float full = frame.lod.x;
	if (to_mid - ball > min(full * float(2u << level), frame.lod.y) || (level > 0u && to_mid + ball < full * float(1u << level))
			|| !seen(mid, ball)) {
		return;
	}
	uint place = atomicAdd(counts[LISTS], 1u);
	if (place < MOST_TILES) {
		tiles[place] = ivec4(int(gl_WorkGroupID.y), tile, 0);
	}
}

void grow() {
	if (gl_WorkGroupID.x >= MOST_TILES) {
		return;
	}
	ivec4 kept = tiles[gl_WorkGroupID.x];
	Job job = jobs[kept.x];
	Chunk c = chunks[job.d.x];
	uint level = job.d.y;
	ivec2 tile = kept.yz;
	uvec3 corner;
	vec3 share;
	float full = frame.lod.x;
	// The blade this cell stands for: down the levels, one of four each time.
	uint finest = uint(frame.more.y);
	uvec2 cell = (c.id.yz << (finest - level - c.id.w)) + uvec2(tile) * 16u + gl_LocalInvocationID.xy;
	uint face = c.id.x;
	bool stays = (key_of(cell >> 1u, face * 32u + level + 1u) & 3u) == ((cell.x & 1u) | ((cell.y & 1u) << 1u));
	uvec2 coarser = cell >> 1u;
	bool stays_on = stays && (key_of(coarser >> 1u, face * 32u + level + 2u) & 3u) == ((coarser.x & 1u) | ((coarser.y & 1u) << 1u));
	for (uint l = level; l > 0u; l--) {
		uint pick = key_of(cell, face * 32u + l) & 3u;
		cell = cell * 2u + uvec2(pick & 1u, pick >> 1u);
	}
	uint h0 = key_of(cell, face * 32u);
	uint h1 = mix_(h0 ^ 0x9E3779B9u), h2 = mix_(h0 ^ 0x2545F491u), h3 = mix_(h0 ^ 0x5bd1e995u);
	vec2 in_cell = unit2(h1);
	uvec2 origin = c.id.yz << (finest - c.id.w);
	vec2 uv = (vec2(cell - origin) + in_cell) / float(1u << (finest - c.id.w));
	vec3 rel = on_ground(c, uv, corner, share);
	vec3 p = c.at.xyz + rel;
	float d = distance(p, frame.eye.xyz);
	float octave = max(log2(max(d, 0.01) / full), 0.0);
	if (uint(octave) != level || d >= frame.lod.y) {
		return;  // another level's
	}
	// What grows there: the variant of one of the triangle's corners, the nearest the likeliest -- a border is a mingling.
	float r = unit(h2);
	uint kind = kinds[r < share.x ? corner.x : (r < share.x + share.y ? corner.y : corner.z)] & 0xFFFFu;
	uint which = kind < 256u ? sort_of[kind] : 0u;
	if (which == 0u) {
		return;
	}
	Species s = species[which - 1u];
	vec3 up = c.up.xyz;
	float along = dot(rel, up);
	float altitude = c.at.w + along + (dot(rel, rel) - along * along) / (2.0 * c.up.w);
	vec3 a = vert(corner.y) - vert(corner.x), b = vert(corner.z) - vert(corner.x);
	vec3 slope = normalize(cross(a, b));
	float flat_ = abs(dot(slope, up));
	float apart = smoothstep(0.90, 1.0, s.size.w);  // tufts apart from one another (a steppe, a dune)
	float most = s.pose.w * float(c.grid.w) / 65536.0;
	if (unit(h0) >= most) {
		return;
	}
	// Its tuft: the nearest of the points strewn one every sixteen cells.
	uvec2 t0 = cell >> 4u;
	vec2 at = (vec2(cell & 15u) + in_cell) / 16.0;
	float best = 9.0;
	vec2 from_tuft = vec2(0.0);
	uint tuft = 0u;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			uint k = key_of(t0 + uvec2(ivec2(i, j)), face + 900u);
			vec2 v = at - (vec2(i, j) + 0.15 + 0.7 * unit2(k));
			if (dot(v, v) < best) {
				best = dot(v, v);
				from_tuft = v;
				tuft = k;
			}
		}
	}
	// The meadow's own unevenness, tens of metres and metres wide: lusher here, thin or bare there.
	uint patch_bits = uint(clamp(log2(s.tall.z / frame.more.x), 2.0, 20.0));
	float lush = ground_noise(cell, in_cell, patch_bits, 11u) * 0.6 + ground_noise(cell, in_cell, max(patch_bits, 4u) - 2u, 12u) * 0.4;
	// Tufts apart stand whole or not at all: a lone blade shows on bare ground.
	float close = smoothstep(s.kinds.w - 0.12, s.kinds.w + 0.12, lush * 0.86 + 0.14 * (apart > 0.5 ? unit(mix_(tuft ^ 5u)) : unit(h3)));
	float holds = close * smoothstep(0.66, 0.78, flat_) * smoothstep(s.tall.w, s.tall.w + 0.8, altitude);
	if (c.grid.z > 0u) {
		uvec3 over = uvec3(cover[corner.x], cover[corner.y], cover[corner.z]);
		holds *= 1.0 - dot(share, vec3(over & 0xFFu)) / 255.0;  // up a mountain, or under it
		float bank = dot(share, vec3((over >> 8u) & 0xFFu)) * 0.5 - 16.0;  // metres from a river's water
		if (bank < 0.4 + 0.9 * unit(h3)) {
			return;
		}
	}
	if (s.shore.x + s.shore.y > 0.0) {  // a dune's grass: it begins and ends raggedly, some way from the water
		float inland = dot(share, vec3(kinds[corner.x] >> 16u, kinds[corner.y] >> 16u, kinds[corner.z] >> 16u));
		inland *= 0.80 + 0.40 * lush;
		holds *= smoothstep(s.shore.x, s.shore.x * 1.25 + 4.0, inland);
		holds *= s.shore.y > 0.0 ? 1.0 - smoothstep(s.shore.y * 0.7, s.shore.y, inland) : 1.0;
	}
	if (s.clear.x > 0u) {
		holds *= mix(1.0, s.shore.z, clump_weight(cell, in_cell, face, s.clear.x, s.clear.y, s.shore.w));
	}
	if ((apart > 0.5 ? unit(mix_(tuft ^ 6u)) : unit(h0) / most) >= holds) {
		return;
	}
	// Nothing grows between tufts apart.
	if (apart > 0.0 && unit(mix_(h0 ^ 9u)) < apart * smoothstep(0.16, 0.34, sqrt(best) - 0.12 * unit(mix_(tuft ^ 4u)))) {
		return;
	}
	float tuft_h = unit(mix_(tuft ^ 1u)), tuft_a = unit(mix_(tuft ^ 2u)) * 6.2831853, tuft_dry = unit(mix_(tuft ^ 3u));
	float r1 = unit(mix_(h1 ^ 5u)), r2 = unit(mix_(h2 ^ 6u)), r3 = unit(mix_(h3 ^ 7u)), r4 = unit(mix_(h0 ^ 8u));

	uint what = r4 < s.kinds.x ? 1u : (r4 < s.kinds.x + s.kinds.y * smoothstep(0.45, 0.75, tuft_dry) * 2.0 ? 2u : 0u);
	float high = s.size.x * (1.0 - s.size.y * r1) * mix(1.0, mix(0.55, 1.18, tuft_h) * (1.12 - 0.5 * sqrt(best)), s.size.w)
			* mix(0.55, 1.12, smoothstep(0.15, 0.85, lush));
	high *= what == 1u ? s.tall.x * (0.8 + 0.35 * r2) : (what == 2u ? s.tall.y * (0.75 + 0.5 * r2) : 1.0);

	// Out of its level: three in four sink among the others before the next. A species may thin out sooner than the grid does.
	float t = max(log2(max(d, 0.01) / (full * (apart > 0.5 ? frame.last.w : frame.last.z))), 0.0) - float(level);
	float stand = stays ? 1.0 : 1.0 - smoothstep(0.35, 0.98, t);
	if (t >= 1.0 && stays && !stays_on) {
		stand = 1.0 - smoothstep(1.35, 1.98, t);
	}
	float last = 1.0 - smoothstep(0.62, 0.98, d / frame.lod.y + 0.08 * (r3 - 0.5));  // the last ones sink into the ground
	high *= last * stand;
	float wide = s.size.z * (0.7 + 0.6 * r2) * (what == 0u ? 1.0 : 0.45);
	// A pixel wide at least; less over bare ground, where each blade is seen by itself. A sinking one thins as it goes.
	wide = max(wide, d * frame.eye.w * mix(1.15, frame.last.y, apart)) * mix(0.25, 1.0, smoothstep(0.0, 0.6, last * stand));
	if (high < 0.02 || !seen(p + up * high * 0.5, high * 0.75 + wide)) {
		return;
	}

	// Which way it leans: at rest its own way and its tuft's, outwards.
	vec2 way = vec2(cos(r3 * 6.2831853), sin(r3 * 6.2831853));
	vec2 of_tuft = vec2(cos(tuft_a), sin(tuft_a)) * 0.55 + from_tuft * 2.2;
	way = normalize(mix(way, of_tuft, 0.55 * s.size.w) + vec2(1e-4));
	float face_a = atan(way.y, way.x) + (r2 - 0.5) * 1.6;
	float rest = s.pose.x * (1.0 + s.pose.y * (r2 * 2.0 - 1.0)) * (what == 0u ? 1.0 : 0.45);
	vec2 lean = way * rest;
	// The wind: long waves that run over the meadow, short ones on their back, and each blade's own shiver.
	vec2 plane = vec2(dot(p, frame.east.xyz) + frame.east.w, dot(p, frame.north.xyz) + frame.north.w);
	float speed = length(frame.wind.xy);
	vec2 blow = frame.wind.xy / max(speed, 0.01);
	vec2 q = plane - frame.wind.zw;
	vec2 qa = vec2(dot(q, blow), dot(q, vec2(-blow.y, blow.x)));
	float wave = gust_noise(q / 23.0) * 0.62 + gust_noise(q / 7.0 + 31.0) * 0.38;
	wave = smoothstep(0.28, 0.80, wave);
	float force = 1.0 - exp(-speed / 7.5);
	float bend = force * (0.22 + 1.05 * wave) / (s.pose.z * (what == 0u ? 1.0 : 1.35));
	float beat = frame.up.w * (3.2 + 2.6 * r1) + r3 * 6.2831853;
	bend *= 1.0 + 0.16 * sin(beat) * (1.0 - smoothstep(18.0, 60.0, d));
	lean += blow * bend + vec2(-blow.y, blow.x) * bend * 0.18 * sin(beat * 0.73 + 2.0);
	// Who walks there parts it.
	for (int i = 0; i < int(frame.more.z); i++) {
		vec3 off = p - frame.push_at[i].xyz;
		float side_ = length(off - up * dot(off, up));
		float k = 1.0 - smoothstep(0.35, 1.0, side_ / max(frame.push_at[i].w, 0.01));
		if (k > 0.0 && abs(dot(off, up)) < 1.2) {
			vec2 out_ = normalize(vec2(dot(off, frame.east.xyz), dot(off, frame.north.xyz)) + vec2(1e-4));
			lean = mix(lean, out_ * 1.45, k);
			high *= 1.0 - 0.35 * k;
		}
	}
	// A wreck's furrow (NovaScars): nothing stands in it, its edge lies down.
	float burnt = -1.0;
	float worst = 1e9;
	for (int i = 0; i < int(frame.more.w); i++) {
		vec3 ab = segs[i].b.xyz - segs[i].a.xyz, ap = p - segs[i].a.xyz;
		ab -= segs[i].up.xyz * dot(ab, segs[i].up.xyz);
		ap -= segs[i].up.xyz * dot(ap, segs[i].up.xyz);
		float u = clamp(dot(ap, ab) / max(dot(ab, ab), 1e-3), 0.0, 1.0);
		float age = mix(segs[i].when.x, segs[i].when.y, u);
		if (segs[i].more.w > 0.0) {  // the fire it starts; NovaCrash.CROWNS_M is where its way is counted from
			float len = max(length(ab), 1e-3);
			vec3 fore = ab / len;
			float s = dot(ap, fore);
			float right = dot(ap, cross(fore, up));
			burnt = max(burnt, fire_age(vec2(right, segs[i].a.w + s * (segs[i].b.w - segs[i].a.w) / len - 340.0),
					vec2(right, s - u * len), age, segs[i].more.w));
		}
		if (age <= 0.0 || mix(segs[i].when.z, segs[i].when.w, u) > 3.0 || (segs[i].more.y > 0.0 && age > segs[i].more.y + segs[i].more.z * r1)) {
			continue;
		}
		float o = length(ap - ab * u) - segs[i].up.w * (0.88 + 0.18 * r2);
		if (o < worst) {
			worst = o;
			vec2 ahead = normalize(vec2(dot(ab, frame.east.xyz), dot(ab, frame.north.xyz)) + vec2(1e-4));
			lean = mix(lean, ahead * 1.5, 1.0 - smoothstep(0.0, 3.0, o));
		}
	}
	if (worst < 0.0) {
		return;
	}
	if (burnt > 0.0) {  // half of the blades go, the rest are black stubs
		if (r3 < 0.55 * smoothstep(1.0, 5.0, burnt + 2.0 * r1)) {
			return;
		}
		high *= mix(1.0, 0.10 + 0.22 * r1 * r1, smoothstep(0.0, 5.0, burnt + 1.5 * r2));
		lean *= 1.0 + 0.6 * r2;
		tuft_h = 1.0 - smoothstep(0.0, 3.5, burnt + 2.0 * r1);  // how hot it still is, for its shader
		what = 0u;
	}
	float tilt = length(lean);
	lean *= min(tilt, 1.65) / max(tilt, 1e-4);

	float cut = d * (0.92 + 0.16 * r1);
	uint list = what == 0u ? (cut < frame.lod.z ? 0u : (cut < frame.lod.w ? 1u : (cut < frame.last.x ? 2u : 7u))) : (what == 1u ? (cut < frame.lod.w * 0.7 ? 3u : 4u) : (cut < frame.lod.w * 0.7 ? 5u : 6u));
	uint place = atomicAdd(counts[list], 1u);
	if (place >= lists[list].y) {
		return;
	}
	int o = int(lists[list].z + place);
	ivec2 px = ivec2((o % WIDE) * 2, o / WIDE);
	// How dry: by tufts and by blades; and the thin spots first.
	float dry = clamp((s.kinds.z * 1.5 - 0.25) + (tuft_dry - 0.5) * 0.7 + (r3 - 0.5) * 0.5 - (lush - 0.5) * 0.8, 0.0, 1.0);
	float card = float(uint(r1 * 255.0) | (uint(dry * 63.0) << 8u) | (which - 1u) << 14u | ((burnt > 0.0 ? 3u : what) << 18u) | (uint(clamp(tuft_h, 0.0, 1.0) * 15.0) << 20u));
	imageStore(blades, px, vec4(p, uintBitsToFloat(packHalf2x16(vec2(high, wide)))));
	imageStore(blades, px + ivec2(1, 0), vec4(lean, face_a, card));
}

// The draw commands; an instance is PATCH blades, the last one's empty places are blades of no height.
void close_lists() {
	uint l = gl_WorkGroupID.x;
	if (gl_LocalInvocationIndex != 0u || l >= LISTS) {
		return;
	}
	uint n = min(counts[l], lists[l].y);
	uint whole = (n + PATCH - 1u) / PATCH;
	// Twice: for what is drawn, then for what throws its shadow, a plainer mesh of the same blades.
	for (uint k = 0u; k < 2u; k++) {
		uint c = (l + k * LISTS) * 5u;
		commands[c] = k == 0u ? lists[l].x : lists[l].w;
		commands[c + 1u] = whole;
		commands[c + 2u] = 0u;
		commands[c + 3u] = 0u;
		commands[c + 4u] = 0u;
	}
	if (l == 0u) {  // the last texel: the eye, for the blades' shader
		imageStore(blades, imageSize(blades) - ivec2(1), vec4(frame.eye.xyz, 0.0));
	}
	for (uint i = n; i < whole * PATCH; i++) {
		int o = int(lists[l].z + i);
		ivec2 px = ivec2((o % WIDE) * 2, o / WIDE);
		imageStore(blades, px, vec4(0.0));
		imageStore(blades, px + ivec2(1, 0), vec4(0.0));
	}
}

void main() {
	if (push.pass_id == 0u) {
		keep_tile();
	} else if (push.pass_id == 1u) {
		grow();
	} else {
		close_lists();
	}
}
