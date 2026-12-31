#[compute]
#version 450
// The clouds all round the eye, a small picture by direction (world axes: longitude across, height down): the sky's shader lays it
// over the light it sends on everything, so an overcast day is grey and the wet ground mirrors clouds.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#include "cloud_frame.glslinc"
#include "cloud_air.glslinc"
#include "cloud_shape.glslinc"
layout(set = 1, binding = 0, rgba16f) uniform restrict image2D made;
layout(push_constant, std430) uniform Push { int size_x; int size_y; int part; int parts; } push;

float grain(vec2 p) { return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715)))); }

void main() {
	ivec2 at = ivec2(gl_GlobalInvocationID.x, gl_GlobalInvocationID.y * push.parts + push.part);
	if (at.y >= push.size_y) {
		return;
	}
	vec2 uv = (vec2(at) + 0.5) / vec2(push.size_x, push.size_y);
	float a = (uv.x - 0.5) * 2.0 * PI;
	float b = uv.y * PI;
	vec3 e = vec3(sin(b) * cos(a), cos(b), sin(b) * sin(a));
	vec3 dir = vec3(dot(f.world[0].xyz, e), dot(f.world[1].xyz, e), dot(f.world[2].xyz, e));
	Seen o = walk(dir, fract(grain(vec2(at)) + f.back.w * 0.61803399), 34, 0.045, false);
	vec4 v = vec4(o.light * SENT_DOWN, 1.0 - o.left);
	vec4 old = imageLoad(made, at);
	imageStore(made, at, f.old_back.w > 0.5 ? mix(old, v, 0.35) : v);
}
