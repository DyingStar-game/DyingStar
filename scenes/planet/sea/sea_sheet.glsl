#[compute]
#version 450
// The displaced waves' slopes, and the foam they leave, laid round the camera in four pictures each four times wider than the one before
// (SeaSheet). A texel stands for ever at one place of the sea at rest: the water found there keeps its foam while the crests go by, as it does
// at sea. The twin of sea_waves.gdshaderinc's sea_gerstner (deep water).
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#include "sea_sheet_frame.glslinc"
#include "res://assets/_universe/environment/terrain/sea_depth.gdshaderinc"
layout(set = 0, binding = 1, std430) readonly buffer Waves { vec4 nf[128]; vec4 aq[128]; vec4 s1[128]; vec4 s2[128]; } w;
layout(set = 0, binding = 2) uniform sampler2DArray before;
layout(set = 0, binding = 3) uniform sampler2DArray lace;
layout(set = 0, binding = 4) uniform sampler2D depths;
layout(set = 1, binding = 0, rg16f) uniform restrict writeonly image2DArray kept;
layout(set = 1, binding = 1, rgba16f) uniform restrict writeonly image2DArray slopes;  // along e1, e2; their squares' sum; the crowding
layout(set = 1, binding = 2, rgba16f) uniform restrict writeonly image2DArray foams;   // fresh, old, height (m)
const float SWAY = 1.1;
const vec2 SWAY_PHASE = vec2(17.0, 29.0);

struct Sea { float high; vec2 rise; vec3 crowd; };

// The depth table's share at [depth] m (sea_shore.gdshaderinc's shore_table).
float breaking_leaves(float depth) {
	float at = clamp(2.0 * log2(max(depth, 1e-6) / 0.001), 0.0, 31.0);
	int i = min(int(at), 30);
	return mix(f.kept[i / 4][i % 4], f.kept[(i + 1) / 4][(i + 1) % 4], at - float(i)) * min(max(depth, 0.0) / 0.001, 1.0);
}

// The sea at the wrapped place / 8192 [q], [t] s on the clock, seen by texels [size] m wide, over a bed [depth] m under.
Sea sea_at(vec3 q, float t, float size, float depth) {
	bool feels = depth < 1e4;
	float kept = feels ? breaking_leaves(depth) : 1.0;
	Sea s = Sea(0.0, vec2(0.0), vec3(0.0));
	int count = int(f.many.x);
	for (int i = 0; i < count; i++) {
		vec4 aq = w.aq[i];
		float seen = smoothstep(3.0 * size, 6.0 * size, aq.w);
		if (seen <= 0.0) {
			break;  // longest first
		}
		vec4 nf = w.nf[i];
		if (feels) {
			seen *= shore_tma(TAU * nf.w, depth) * mix(kept, 1.0, shore_deep_share(TAU * nf.w, depth));
		}
		vec4 a = w.s1[i];
		vec4 b = w.s2[i];
		vec3 c = fract(nf.xyz * q), ca = fract(a.xyz * q), cb = fract(b.xyz * q);
		vec2 sway = TAU * fract(vec2(ca.x + ca.y + ca.z - a.w * t, cb.x + cb.y + cb.z - b.w * t) + aq.z * SWAY_PHASE);
		vec2 swing = SWAY * sin(sway), lean = SWAY * cos(sway);
		vec3 n = nf.xyz + a.xyz * lean.x + b.xyz * lean.y;
		float th = TAU * fract(c.x + c.y + c.z - nf.w * t + aq.z) + swing.x + swing.y;
		vec2 k = vec2(dot(n, f.t1.xyz), dot(n, f.t2.xyz)) * (TAU / WRAP);
		float kl = max(length(k), 1e-9);
		vec2 way = k / kl;
		float co = cos(th);
		s.high += seen * aq.x * co;
		s.rise -= k * (seen * aq.x * sin(th));
		s.crowd -= vec3(way * way, way.x * way.y) * (seen * aq.y * kl * co);
	}
	return s;
}

// How much a crest breaks here (0..1): where the water is pinched the most one way (a crest is a line, not a disc), torn by [grain].
float breaks(vec3 j, float edge, float grain) {
	if (edge < 0.0) {
		return 0.0;
	}
	float pinch = 1.0 + 0.5 * (j.x + j.y) - sqrt(0.25 * (j.x - j.y) * (j.x - j.y) + j.z * j.z);
	float soft = 0.12 * (1.0 - edge);
	return 1.0 - smoothstep(-soft, soft, pinch - edge - 1.6 * soft * (grain - 0.5));
}

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	int side = int(f.many.z);
	if (id.x >= side || id.y >= side) {
		return;
	}
	vec4 level = f.level[id.z];
	vec4 row = f.row[id.z];
	vec2 k = mod(vec2(id.xy) - row.xy, float(side));  // the texel's place in the window
	vec2 d = level.xy + k * level.z;
	// On the sphere: how far it falls under the anchor's plane, told without taking two great numbers from each other.
	vec2 here = vec2(f.e1.w, f.e2.w);
	float sum = 2.0 * dot(here, d) + dot(d, d);
	float high = f.up.w;
	float fall = -sum / (high + sqrt(max(high * high - sum, 0.0)));
	vec3 q = (f.at.xyz + f.e1.xyz * d.x + f.e2.xyz * d.y + f.up.xyz * fall) / WRAP;
	float t = f.t1.w;
	float depth = f.bed.z > 0.5 ? textureLod(depths, f.bed.xy + d.x * f.bed_step.xy + d.y * f.bed_step.zw, 0.0).r : 1e5;
	Sea s = sea_at(q, t, level.z, depth);
	vec4 net = textureLod(lace, vec3(dot(q, f.net1.xyz), dot(q, f.net2.xyz), 0.0), log2(max(level.z * 512.0 / f.net1.w, 1.0)));
	float now = breaks(s.crowd, level.w, net.r);
	vec2 was;
	vec2 k0 = k + row.zw;
	if (f.many.w > 0.5 || any(lessThan(k0, vec2(0.0))) || any(greaterThanEqual(k0, vec2(float(side))))) {
		// A place just come into the window: what the crests of the last seconds left there.
		was = vec2(0.0);
		for (int i = 6; i > 0; i--) {
			float ago = 0.7 * float(i);
			float then = breaks(sea_at(q, t - ago, level.z, depth).crowd, level.w, net.r);
			was = max(was, then * exp(-ago / f.foam.xy));
		}
	} else {
		vec2 at = (vec2(id.xy) + 0.5) / float(side);
		was = textureLod(before, vec3(at, float(id.z)), 0.0).rg;
		// The wind draws the old foam out in streaks.
		vec2 step_uv = f.streak.xy * max(f.streak.z, 0.75 * level.z) / (level.z * float(side));
		float drawn = 0.5 * (textureLod(before, vec3(at + step_uv, float(id.z)), 0.0).g + textureLod(before, vec3(at - step_uv, float(id.z)), 0.0).g);
		was.y = mix(was.y, drawn, 1.0 - exp(-f.t2.w * f.streak.w * min(f.streak.z / level.z, 1.0)));
		was *= exp(-f.t2.w / f.foam.xy);
	}
	vec2 foam = vec2(max(was.x, now), max(was.y, now * (0.35 + 0.65 * net.r)));
	imageStore(kept, id, vec4(foam, 0.0, 0.0));
	// The slope of the displaced surface: its normal is (1 + Dx, Dxz, hx) x (Dxz, 1 + Dz, hz).
	float crowd = (1.0 + s.crowd.x) * (1.0 + s.crowd.y) - s.crowd.z * s.crowd.z;
	float jx = 1.0 + s.crowd.x, jy = 1.0 + s.crowd.y, jxy = s.crowd.z;
	vec2 slope = vec2(s.rise.x * jy - s.rise.y * jxy, s.rise.y * jx - s.rise.x * jxy) / max(crowd, 0.2);
	slope *= min(1.0, 1.4 / max(length(slope), 1e-6));
	imageStore(slopes, id, vec4(slope, dot(slope, slope), crowd));
	imageStore(foams, id, vec4(foam, s.high, 0.0));
}
