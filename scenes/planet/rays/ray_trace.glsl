#[compute]
#version 460
#extension GL_EXT_ray_query : require
// One ray for each block of pixels: what light comes to that point from all round, the sun's and the lamps' own apart. Where a ray meets
// something, the sun and a lamp are asked for there, and another ray goes on. Under a forest, what it meets far away shines with the
// light the game gives it.
layout(local_size_x = 8, local_size_y = 8) in;
#include "ray_frame.glslinc"
layout(set = 0, binding = 1) uniform accelerationStructureEXT world;
struct Kind { uvec4 from; vec4 colour; vec4 glow; };                             // its first corner and its sheet, what it sends back, its shine
layout(set = 0, binding = 2, std430) readonly buffer Points { float point[]; };  // 3 each (RayScene.POINT)
layout(set = 0, binding = 3, std430) readonly buffer Corners { uint corner[]; };
layout(set = 0, binding = 4, std430) readonly buffer Kinds { Kind kind[]; };
layout(set = 0, binding = 5) uniform sampler2DArray sheets[4];                   // the plants' pictures, a: their cut-out (RaySurvey.SHEETS)
layout(set = 0, binding = 6) uniform sampler2D sky;                              // all round, in the world's axes
layout(set = 0, binding = 7) uniform sampler2D depth_map;
layout(set = 0, binding = 8) uniform sampler2D normal_map;
layout(set = 0, binding = 9, rgba16f) writeonly uniform image2D fresh;
layout(set = 0, binding = 10) uniform sampler2D old_light;
layout(set = 0, binding = 11) uniform sampler2D old_place;
layout(set = 0, binding = 12, std430) readonly buffer Leaves { uint leaf[]; };   // 2 each (RayScene.LEAF): its picture's coordinates, its layer
layout(set = 0, binding = 13, std430) readonly buffer Lamps { vec4 lamp[]; };    // 4 each (RayLamps)

const float PI = 3.14159265;
const uint BOUNCES = 1u, SUN = 2u;  // which rays a thing stops (RayThing)
const int FOREST_HOPS = 2;          // between walls light goes on for long; among leaves it is soon lost
const float REACH = 120.0;          // how far a ray goes (m, RayLight.REACH_M)
const float NEAR = 6.0;             // under a forest, what is hit farther than this (m) is not looked into
const float THROUGH = 0.4;          // share of the light a leaf sends on that goes through it: its picture tells the rest
const float SUN_WIDE = 0.0047;      // tangent of half the sun's width
const uint PLAIN = 255u;            // the picture of what has none (RayScene)
const float MOST = 8.0;             // the brightest one ray may bring
const float LAMP_CLOSE = 0.15;      // the lamp's own body lies within this (m)

uint seed;

float dice() {  // pcg
	seed = seed * 747796405u + 2891336453u;
	uint w = ((seed >> ((seed >> 28u) + 4u)) ^ seed) * 277803737u;
	return float((w >> 22u) ^ w) / 4294967296.0;
}

mat3 frame_of(vec3 n) {
	float s = n.z >= 0.0 ? 1.0 : -1.0, a = -1.0 / (s + n.z), b = n.x * n.y * a;
	return mat3(vec3(1.0 + s * n.x * n.x * a, s * b, -s * n.x), vec3(b, s + n.y * n.y * a, -n.y), n);
}

// Any way over a surface, more often where the light counts most.
vec3 any_way(vec3 n) {
	float r = sqrt(dice()), t = 2.0 * PI * dice();
	return normalize(frame_of(n) * vec3(r * cos(t), r * sin(t), sqrt(max(0.0, 1.0 - r * r))));
}

// Towards some point of the sun: its shadows soften with distance, as they do.
vec3 any_sun() {
	float r = sqrt(dice()) * SUN_WIDE, t = 2.0 * PI * dice();
	return normalize(frame_of(f.sun_way.xyz) * vec3(r * cos(t), r * sin(t), 1.0));
}

// What comes from that way when nothing stands there: the sky, or the ground far below.
vec3 sky_light(vec3 d) {
	if (dot(d, f.up.xyz) < f.ground.w) { return f.ground.rgb; }
	vec3 w = mat3(f.to_world) * d;
	return f.haze.rgb + f.haze.w * textureLod(sky, vec2(atan(w.x, -w.z) / (2.0 * PI), acos(clamp(w.y, -1.0, 1.0)) / PI), 0.0).rgb;
}

// The light that comes from that way under a canopy, as the game draws it (foliage.gdshaderinc, foliage_under: the same three colours).
// Its crowns are far more closed than real ones: hardly any ray finds its way out, so what hangs far over a point shines with this.
const float OPEN = 0.7;  // the crowns' mean share of the sky
vec3 forest_light(vec3 d) {
	float h = dot(d, f.up.xyz) * 0.5 + 0.5, s = dot(d, f.sun_way.xyz) * 0.5 + 0.5;
	return f.forest.rgb * OPEN * (vec3(0.84, 1.0, 0.70) * h * h * 1.35 + vec3(1.0, 0.95, 0.70) * s * s * 0.65 + vec3(0.62, 0.55, 0.38) * (1.0 - h) * 0.28);
}

vec4 picture(uint sheet, vec3 at, float lod) {  // a sampler is not chosen by a number that differs from one ray to the next
	return sheet == 0u ? textureLod(sheets[0], at, lod) : sheet == 1u ? textureLod(sheets[1], at, lod)
			: sheet == 2u ? textureLod(sheets[2], at, lod) : textureLod(sheets[3], at, lod);
}

// The three points of a triangle.
uvec3 corners(uint first, int triangle) {
	uint t = first + uint(triangle) * 3u;
	return uvec3(corner[t], corner[t + 1u], corner[t + 2u]);
}

vec3 point_of(uint i) { return vec3(point[i * 3u], point[i * 3u + 1u], point[i * 3u + 2u]); }

vec3 picture_at(uvec3 c, vec3 share, uint layer) {
	return vec3(unpackHalf2x16(leaf[c.x * 2u]) * share.x + unpackHalf2x16(leaf[c.y * 2u]) * share.y + unpackHalf2x16(leaf[c.z * 2u]) * share.z, float(layer));
}

// Barks and pieces of ground are whole, leaves are cut out of their picture (foliage.gdshader, kind_of).
bool cut_out(uint layer) { return layer > 3u && layer != 16u && layer != 17u && layer < 23u; }

// Runs a ray: only what is hollow (RayThing) lets it out from inside, and a leaf only stops it where its picture is not cut out.
#define RUN(q) while (rayQueryProceedEXT(q)) { \
	uvec2 k = kind[rayQueryGetIntersectionInstanceCustomIndexEXT(q, false)].from.xy; \
	uvec3 c = corners(k.x, rayQueryGetIntersectionPrimitiveIndexEXT(q, false)); \
	uint layer = leaf[c.x * 2u + 1u]; \
	vec2 b = rayQueryGetIntersectionBarycentricsEXT(q, false); \
	if (!cut_out(layer) || picture(k.y, picture_at(c, vec3(1.0 - b.x - b.y, b), layer), 2.0).a >= 0.5) { rayQueryConfirmIntersectionEXT(q); } }

// Whether nothing stands before what shines over there.
bool seen(vec3 o, vec3 d, float far) {
	rayQueryEXT q;
	rayQueryInitializeEXT(q, world, gl_RayFlagsTerminateOnFirstHitEXT | gl_RayFlagsCullBackFacingTrianglesEXT, SUN, o, 0.01, d, far);
	RUN(q)
	return rayQueryGetIntersectionTypeEXT(q, true) == gl_RayQueryCommittedIntersectionNoneEXT;
}

// What the lamps send to a point, through one of them: drawn more often the more it sends, it stands for them all. They light and fall
// as the engine's do.
vec3 lamp_light(vec3 o, vec3 n) {
	vec3 light = vec3(0.0), way = vec3(0.0);
	float all = 0.0, own = 1.0, far = 0.0;
	for (int i = 0; i < f.size.w * 4; i += 4) {
		vec3 to = lamp[i].xyz - o;
		float d = length(to), near = d / lamp[i].w, facing = dot(n, to) / d;
		if (near >= 1.0 || facing <= 0.0) { continue; }
		near = 1.0 - near * near * near * near;
		float got = near * near * pow(max(d, LAMP_CLOSE), -lamp[i + 1].w) * facing, cone = lamp[i + 2].w;
		if (cone > 1.5) { got *= max(dot(-to / d, lamp[i + 2].xyz), 0.0) * d * d / (d * d + lamp[i + 3].z / 3.0); }  // a panel
		else if (cone > -1.5) { got *= 1.0 - pow(max(1e-4, (1.0 - max(dot(-to / d, lamp[i + 2].xyz), cone)) / (1.0 - cone)), lamp[i + 3].x); }
		vec3 one = lamp[i + 1].rgb * got;
		float counts = max(one.r, max(one.g, one.b));
		all += counts;
		if (counts > 0.0 && dice() * all < counts) { light = one; own = counts; way = to / d; far = d - max(LAMP_CLOSE, lamp[i + 3].y); }
	}
	return all > 0.0 && (far <= 0.01 || seen(o, way, far)) ? light * all / own : vec3(0.0);
}

// What this point received last frame, if it was in the picture: all the bounces before, for nothing.
vec3 known_light(vec3 p) {
	p += f.moved.xyz;
	vec4 c = f.old_clip * vec4(p, 1.0);
	ivec2 q = ivec2(floor((c.xy / c.w * 0.5 + 0.5) * vec2(f.size.xy)));
	if (c.w <= 0.0 || outside(q)) { return vec3(0.0); }
	return distance(texelFetch(old_place, q, 0).xyz, p) < 0.03 + 0.01 * c.w ? texelFetch(old_light, q, 0).rgb : vec3(0.0);
}

vec3 light_from_everywhere(vec3 o, vec3 n) {
	vec3 sum = vec3(0.0), left = vec3(1.0);
	int hops = f.forest.w > 0.5 ? min(FOREST_HOPS, f.how.y) : f.how.y;
	for (int hop = 0; hop < hops; hop++) {
		vec3 d = any_way(n);
		rayQueryEXT q;
		rayQueryInitializeEXT(q, world, gl_RayFlagsCullBackFacingTrianglesEXT, BOUNCES, o, 0.01, d, REACH);
		RUN(q)
		if (rayQueryGetIntersectionTypeEXT(q, true) == gl_RayQueryCommittedIntersectionNoneEXT) { return sum + left * sky_light(d); }
		Kind k = kind[rayQueryGetIntersectionInstanceCustomIndexEXT(q, true)];
		uvec3 c = corners(k.from.x, rayQueryGetIntersectionPrimitiveIndexEXT(q, true));
		vec2 b = rayQueryGetIntersectionBarycentricsEXT(q, true);
		vec3 share = vec3(1.0 - b.x - b.y, b);
		float away = rayQueryGetIntersectionTEXT(q, true);
		mat3 turn = mat3(rayQueryGetIntersectionObjectToWorldEXT(q, true));
		vec3 a = point_of(c.x), there = normalize(cross(turn * (point_of(c.y) - a), turn * (point_of(c.z) - a)));
		if (dot(there, d) > 0.0) { there = -there; }
		bool plant = k.from.y != PLAIN;
		if (plant && dice() < THROUGH) { there = -there; }
		vec3 colour = plant ? picture(k.from.y, picture_at(c, share, leaf[c.x * 2u + 1u]), 4.0).rgb : k.colour.rgb;
		sum += left * k.glow.rgb;
		if (away > mix(REACH, NEAR, f.forest.w)) { return sum + left * (plant ? forest_light(d) : colour * forest_light(there)); }
		left *= plant ? colour / (1.0 - THROUGH) : colour;
		o += d * away + there * 0.005;
		n = there;
		vec3 s = any_sun();
		float facing = dot(there, s);
		if (facing > 0.0 && f.sun_light.g > 0.0 && seen(o, s, REACH)) { sum += left * f.sun_light.rgb * facing; }
		sum += left * lamp_light(o, there);
	}
	return sum + left * known_light(o);
}

void main() {
	ivec2 block = ivec2(gl_GlobalInvocationID.xy);
	if (outside(block * f.how.x)) { return; }
	ivec2 px = thrower(block);
	float depth = texelFetch(depth_map, px, 0).r;
	if (depth <= 0.0) { imageStore(fresh, block, vec4(0.0)); return; }
	seed = uint(px.x) * 1973u + uint(px.y) * 9277u + uint(f.size.z) * 26699u;
	dice();
	vec3 p = anchor_point(px, depth), n = anchor_normal(texelFetch(normal_map, px, 0));
	vec3 light = light_from_everywhere(p + n * (0.004 + 0.0005 * from_eye(p)), n);
	imageStore(fresh, block, vec4(min(light, vec3(MOST)), 1.0));
}
