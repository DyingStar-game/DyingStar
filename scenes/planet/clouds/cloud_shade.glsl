#[compute]
#version 450
// The clouds' shadow on the ground, seen from above round the eye: how much of the key light they leave, at sea level. A point
// higher up reads it where its own ray of light would land.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#include "cloud_frame.glslinc"
#include "cloud_air.glslinc"
#define CLOUD_SHADE_PASS
#include "cloud_shape.glslinc"
layout(set = 1, binding = 0, r16f) uniform restrict writeonly image2DArray made;
layout(push_constant, std430) uniform Push { int layer; int size; int steps; int pad; } push;

void main() {
	int i = push.layer;
	vec2 q = ((vec2(gl_GlobalInvocationID.xy) + 0.5) / float(push.size) * 2.0 - 1.0) * (f.shade_east[i].w / f.planet.x);
	vec3 n = normalize(f.shade_up[i].xyz + f.shade_east[i].xyz * q.x + f.shade_north[i].xyz * q.y);
	vec3 pos = n * f.planet.x - f.cam.xyz;
	float mu = max(dot(n, f.key.xyz), 0.07);
	float a = 600.0 / mu;
	float b = min(TOP_M / mu, 90000.0);
	float tau = 0.0;
	float lod = clamp(log2(f.shade_east[i].w * 2.0 / float(push.size) * f.puff_at.w * 128.0), 0.0, 5.0);
	afar = smoothstep(1.8, 3.4, lod);
	float t0 = a;
	for (int s = 0; s < push.steps; s++) {
		float k = float(s + 1) / float(push.steps);
		float t1 = mix(a, b, k * k);
		float t = 0.5 * (t0 + t1);
		vec3 p = pos + f.key.xyz * t;
		float h = t * mu + t * t * (1.0 - mu * mu) / (2.0 * f.planet.x);
		if (h > TOP_M) {
			break;
		}
		vec4 m = broad(p, lod);
		vec4 w = weather_bent(p, m, 0.5);
		tau += extinction(cloud(p, h, w, m, lod, 0.0, 0.5), w, m) * (t1 - t0);
		t0 = t1;
	}
	// what is scattered ahead still comes from the light's side
	imageStore(made, ivec3(gl_GlobalInvocationID.xy, i), vec4(max(exp(-tau), 0.35 * exp(-tau * 0.25)), 0.0, 0.0, 0.0));
}
