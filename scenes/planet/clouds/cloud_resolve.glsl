#[compute]
#version 450
// The picture kept from one frame to the next: this frame's quarter of it, and the rest where it was seen before, moved with the eye.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#include "cloud_frame.glslinc"
layout(set = 1, binding = 0) uniform sampler2D new_light;
layout(set = 1, binding = 1) uniform sampler2D new_far;
layout(set = 1, binding = 2) uniform sampler2D old_light;
layout(set = 1, binding = 3) uniform sampler2D old_far;
layout(set = 1, binding = 4, rgba16f) uniform restrict writeonly image2D out_light;
layout(set = 1, binding = 5, rg16f) uniform restrict writeonly image2D out_far;

// The picture kept, read between its pixels with a filter that does not blur it a little more each frame (Catmull-Rom, five reads).
vec4 kept_at(vec2 q) {
	vec2 p = q * f.size.zw;
	vec2 c = floor(p - 0.5) + 0.5;
	vec2 k = p - c;
	vec2 a = k * (-0.5 + k * (1.0 - 0.5 * k));
	vec2 b = 1.0 + k * k * (-2.5 + 1.5 * k);
	vec2 d = k * (0.5 + k * (2.0 - 1.5 * k));
	vec2 e = k * k * (-0.5 + 0.5 * k);
	vec2 mid = b + d;
	vec2 low = (c - 1.0) / f.size.zw;
	vec2 at = (c + d / mid) / f.size.zw;
	vec2 high = (c + 2.0) / f.size.zw;
	vec4 sum = textureLod(old_light, at, 0.0) * (mid.x * mid.y) + textureLod(old_light, vec2(at.x, low.y), 0.0) * (mid.x * a.y)
			+ textureLod(old_light, vec2(low.x, at.y), 0.0) * (a.x * mid.y) + textureLod(old_light, vec2(high.x, at.y), 0.0) * (e.x * mid.y)
			+ textureLod(old_light, vec2(at.x, high.y), 0.0) * (mid.x * e.y);
	return max(sum / (mid.x * mid.y + mid.x * (a.y + e.y) + mid.y * (a.x + e.x)), vec4(0.0));
}

void main() {
	ivec2 at = ivec2(gl_GlobalInvocationID.xy);
	if (at.x >= int(f.size.z) || at.y >= int(f.size.w)) {
		return;
	}
	vec2 uv = (vec2(at) + 0.5) / f.size.zw;
	int sub = int(f.count.z);
	ivec2 off = ivec2(sub & 1, sub >> 1);
	ivec2 cell = at / 2;
	bool fresh = all(equal(at - cell * 2, off));
	// this frame's samples are off the cells' middles
	vec2 new_uv = (vec2(at) + 0.5 - vec2(off) + 0.5) / (2.0 * f.size.xy);
	vec4 now = fresh ? texelFetch(new_light, cell, 0) : textureLod(new_light, new_uv, 0.0);
	vec2 far = fresh ? texelFetch(new_far, cell, 0).rg : textureLod(new_far, new_uv, 0.0).rg;
	vec4 sum = vec4(0.0);
	vec4 sq = vec4(0.0);
	for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
		vec4 v = texelFetch(new_light, clamp(cell + ivec2(x, y), ivec2(0), ivec2(f.size.xy) - 1), 0);
		sum += v;
		sq += v * v;
	}
	sum /= 9.0;
	vec4 off_mean = sqrt(max(sq / 9.0 - sum * sum, vec4(0.0)));
	vec4 spread = off_mean * 1.6 + 0.004 * abs(sum) + 0.0005;
	// where they all but agree there is no edge to keep, only the grain of the samples: their mean has none
	now = mix(sum, now, smoothstep(0.05, 0.18, max(off_mean.g / max(sum.g, 1e-6), off_mean.a * 4.0)));
	vec2 p = uv * 2.0 - 1.0;
	vec3 dir = normalize(f.right.xyz * (p.x * f.right.w) - f.up.xyz * (p.y * f.up.w) - f.back.xyz);
	vec3 was = dir * (far.y * 1000.0) + f.moved.xyz;
	float z = -dot(was, f.old_back.xyz);
	vec2 q = vec2(dot(was, f.old_right.xyz) / f.old_right.w, -dot(was, f.old_up.xyz) / f.old_up.w) / z * 0.5 + 0.5;
	if (f.old_back.w > 0.5 && z > 0.0 && all(greaterThan(q, vec2(0.0))) && all(lessThan(q, vec2(1.0)))) {
		vec4 old = kept_at(q);
		// how far they were, less the way gone since: a ship comes down faster than the kept distances fade
		vec2 old_d = max(textureLod(old_far, q, 0.0).rg - dot(f.moved.xyz, dir) * 0.001, vec2(0.0));
		old = clamp(old, min(sum - spread, now), max(sum + spread, now));
		float k = fresh ? 0.22 : 0.03;
		now = mix(old, now, k);
		far = mix(old_d, far, k);
	}
	imageStore(out_light, at, now);
	imageStore(out_far, at, vec4(far, 0.0, 0.0));
}
