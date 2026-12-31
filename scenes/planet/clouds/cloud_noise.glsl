#[compute]
#version 450
// The clouds' two noises, made once on the graphics card (nothing to ship): the puffs (128^3) and the wisps that eat their edges
// (32^3), both repeating seamlessly. Pass 0 fills the first level, pass 1 makes each smaller one from the last.
layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
layout(set = 0, binding = 0, rgba8) uniform restrict writeonly image3D made;
layout(set = 0, binding = 1) uniform sampler3D bigger;
layout(push_constant, std430) uniform Push { int size; int kind; int level; int pad; } push;

uvec3 pcg(uvec3 v) {
	v = v * 1664525u + 1013904223u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	v ^= v >> 16u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	return v;
}
vec3 hash(ivec3 p, int f) { return vec3(pcg(uvec3((p % f + f) % f) + uvec3(f * 7919))) / 4294967295.0; }

// 1 at a cell's heart, 0 far from any: a cauliflower's bumps.
float bumps(vec3 x, int f) {
	vec3 p = x * float(f);
	ivec3 i = ivec3(floor(p));
	vec3 r = p - vec3(i);
	float near = 9.0;
	for (int a = -1; a <= 1; a++) for (int b = -1; b <= 1; b++) for (int c = -1; c <= 1; c++) {
		vec3 q = vec3(a, b, c) + hash(i + ivec3(a, b, c), f) - r;
		near = min(near, dot(q, q));
	}
	return clamp(1.0 - near, 0.0, 1.0);
}
float soft(vec3 x, int f) {
	vec3 p = x * float(f);
	ivec3 i = ivec3(floor(p));
	vec3 r = p - vec3(i);
	vec3 u = r * r * r * (r * (r * 6.0 - 15.0) + 10.0);
	float s = 0.0;
	for (int k = 0; k < 8; k++) {
		ivec3 o = ivec3(k & 1, (k >> 1) & 1, k >> 2);
		vec3 g = hash(i + o, f) * 2.0 - 1.0;
		vec3 w = mix(1.0 - u, u, vec3(o));
		s += dot(g, r - vec3(o)) * w.x * w.y * w.z;
	}
	return s;
}
float bumps3(vec3 x, int f) { return bumps(x, f) * 0.625 + bumps(x, f * 2) * 0.25 + bumps(x, f * 4) * 0.125; }

void main() {
	vec3 x = (vec3(gl_GlobalInvocationID) + 0.5) / float(push.size);
	vec4 v;
	if (push.level > 0) {
		v = textureLod(bigger, x, 0.0);
	} else if (push.kind == 0) {
		float s = 0.0;
		float a = 1.0;
		for (int o = 0, fr = 4; o < 5; o++, fr *= 2) { s += a * soft(x, fr); a *= 0.55; }
		s = clamp(s * 0.85 + 0.5, 0.0, 1.0);
		float w = bumps3(x, 6);
		// soft masses with bumpy tops
		float puffs = clamp(1.0 - (1.0 - s) / max(w * 0.55 + 0.55, 1e-3) * 0.92, 0.0, 1.0);
		v = vec4(puffs, bumps3(x, 14), bumps3(x, 28), s);
	} else {
		float b = bumps3(x, 3);
		float c = bumps3(x, 6);
		float wisp = clamp(abs(soft(x, 4)) * 2.2 + abs(soft(x, 8)) * 1.1, 0.0, 1.0);
		v = vec4(b, c, wisp, 1.0);
	}
	imageStore(made, ivec3(gl_GlobalInvocationID), v);
}
