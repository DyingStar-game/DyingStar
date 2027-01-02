#[compute]
#version 460
// One ray at a time is a storm of dots: each pixel adds this frame's answer to those it had, found back where it was in the last
// picture. One the eye has just uncovered borrows from its neighbours of the same surface.
layout(local_size_x = 8, local_size_y = 8) in;
#include "ray_frame.glslinc"
layout(set = 0, binding = 1) uniform sampler2D depth_map;
layout(set = 0, binding = 2) uniform sampler2D normal_map;
layout(set = 0, binding = 3) uniform sampler2D fresh;
layout(set = 0, binding = 4) uniform sampler2D old_light;
layout(set = 0, binding = 5) uniform sampler2D old_place;  // xyz: where the pixel was, w: for how many frames it had been seen
layout(set = 0, binding = 6, rgba16f) writeonly uniform image2D light_map;
layout(set = 0, binding = 7, rgba32f) writeonly uniform image2D place_map;

// This frame's answers round a pixel, on its own surface; a: how many were found.
vec4 borrowed(ivec2 block, vec3 p, vec3 n, float near) {
	vec4 sum = vec4(0.0);
	for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
		ivec2 b = block + ivec2(x, y);
		if (outside(b * f.how.x)) { continue; }
		ivec2 q = thrower(b);
		float depth = texelFetch(depth_map, q, 0).r;
		vec3 there = anchor_point(q, depth);
		if (depth <= 0.0 || abs(dot(there - p, n)) > near || distance(there, p) > near * 20.0) { continue; }
		sum += vec4(texelFetch(fresh, b, 0).rgb, 1.0);
	}
	return vec4(sum.rgb / max(sum.a, 1.0), sum.a);
}

// The light a pixel had where it was in the last picture, and its memory. [param was]: that place, from the last anchor.
bool remembered(vec3 was, float near, out vec4 past) {
	vec4 c = f.old_clip * vec4(was, 1.0);
	vec2 at = (c.xy / c.w * 0.5 + 0.5) * vec2(f.size.xy) - 0.5;
	ivec2 base = ivec2(floor(at));
	vec2 part = at - vec2(base);
	float weight = 0.0;
	past = vec4(0.0);
	for (int i = 0; i < 4 && c.w > 0.0; i++) {
		ivec2 o = ivec2(i & 1, i >> 1), q = base + o;
		if (outside(q)) { continue; }
		vec4 place = texelFetch(old_place, q, 0);
		if (distance(place.xyz, was) > near * 2.0) { continue; }
		float w = (o.x == 1 ? part.x : 1.0 - part.x) * (o.y == 1 ? part.y : 1.0 - part.y) + 1e-4;
		past += vec4(texelFetch(old_light, q, 0).rgb, place.w) * w;
		weight += w;
	}
	past /= max(weight, 1e-6);
	return weight > 0.01;
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (outside(px)) { return; }
	float depth = texelFetch(depth_map, px, 0).r;
	if (depth <= 0.0) { imageStore(light_map, px, vec4(0.0)); imageStore(place_map, px, vec4(1e9, 0.0, 0.0, 0.0)); return; }
	ivec2 block = px / f.how.x, from = thrower(block);
	vec3 p = anchor_point(px, depth), now = texelFetch(fresh, block, 0).rgb;
	float near = 0.01 + 0.01 * from_eye(p);
	vec4 past;  // a: its memory
	bool known = remembered(p + f.moved.xyz, near, past) || (f.moved.w > 0.5 && remembered((f.carried * vec4(p, 1.0)).xyz, near, past));
	bool own = from == px || distance(anchor_point(from, texelFetch(depth_map, from, 0).r), p) < near * 3.0;  // its ray left from this surface
	float memory = 1.0;
	if (known) {
		memory = min(past.a + 1.0, MEMORY);
		now = own ? now : past.rgb;
	} else {
		vec4 round_it = borrowed(block, p, anchor_normal(texelFetch(normal_map, px, 0)), near);
		now = round_it.a > 0.0 ? round_it.rgb : now;
		memory = round_it.a > 0.0 || own ? 1.0 : 0.0;  // 0, nothing known: ray_smooth listens to its neighbours alone
		past = vec4(now, 0.0);
	}
	imageStore(light_map, px, vec4(mix(past.rgb, now, 1.0 / max(memory, 1.0)), 1.0));
	imageStore(place_map, px, vec4(p, memory));
}
