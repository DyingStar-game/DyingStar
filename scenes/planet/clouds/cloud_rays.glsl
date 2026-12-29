#[compute]
#version 450
// The sun's shafts: the damp air under broken clouds, lit where they let the light through (CloudSky.damp_air says when there is some,
// and how much). A small volume before the eye, by direction and distance: each place holds what the damp air between it and the eye
// sends and lets through, so cloud_composite.gdshader reads it at any pixel's own distance, with no halo round what stands near.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#include "cloud_frame.glslinc"
#include "cloud_air.glslinc"
#include "cloud_shape.glslinc"
layout(set = 1, binding = 0, rgba16f) uniform restrict writeonly image3D made;
layout(push_constant, std430) uniform Push { int steps; float far; int a; int b; } push;  // steps to a slice, where the last one ends (m)

void main() {
	ivec2 at = ivec2(gl_GlobalInvocationID.xy);
	ivec3 size = imageSize(made);
	if (any(greaterThanEqual(at, size.xy))) {
		return;
	}
	vec2 uv = (vec2(at) + 0.5) / vec2(size.xy) * 2.0 - 1.0;
	vec3 dir = normalize(f.right.xyz * (uv.x * f.right.w) - f.up.xyz * (uv.y * f.up.w) - f.back.xyz);
	float mu = dot(dir, normalize(f.cam.xyz));
	float c = dot(dir, f.key.xyz);
	float ahead = PI * (0.60 * phase_hg(c, 0.70) + 0.40 * phase_hg(c, 0.20));  // droplets send it on ahead: bright towards the sun
	vec3 around = 0.22 * (probe.cloudy.rgb + probe.clear.rgb * probe.cloudy.w);
	vec3 sent = vec3(0.0);
	float left = 1.0;
	float t0 = 0.0;
	float n_steps = float(size.z * push.steps);
	for (int z = 0; z < size.z; z++) {
		for (int s = 0; s < push.steps; s++) {
			float k = float(z * push.steps + s + 1) / n_steps;
			float t1 = push.far * k * k;
			float t = 0.5 * (t0 + t1);
			float h = height_along(t, mu);
			float sigma = f.damp.x * exp(-max(h, 0.0) / f.damp.y);
			if (h > -400.0 && sigma > 1.0e-7) {
				vec3 pos = dir * t;
				vec3 n = normalize(f.cam.xyz + pos);
				float mu_l = dot(n, f.key.xyz);
				vec3 key = f.key_light.rgb * (f.key.w > 0.5 ? air_light(max(h, 0.0), mu_l) : vec3(smoothstep(-0.05, 0.02, mu_l)));
				float x = exp(-sigma * (t1 - t0));
				sent += left * (1.0 - x) * (key * (shade_at(pos, max(h, 0.0), n) * ahead) + around);
				left *= x;
			}
			t0 = t1;
		}
		imageStore(made, ivec3(at, z), vec4(sent, left));
	}
}
