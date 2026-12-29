#[compute]
#version 450
// The rule laid on a map: one of those round the eye (push.up.w: its place in the pile), or the whole planet's (push.up.w under 0).
// A few rows a frame, into a map nobody reads yet: the weather moves slowly.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#include "cloud_frame.glslinc"
#include "cloud_cyclone.glslinc"
#include "cloud_rule.glslinc"
layout(set = 1, binding = 0, rgba16f) uniform restrict writeonly image2DArray near_maps;
layout(set = 1, binding = 1, rgba16f) uniform restrict writeonly image2D world_map;
layout(push_constant, std430) uniform Push { ivec4 what; vec4 east; vec4 north; vec4 up; } push;  // width, height, first row; east.w: half its width, north.w: its grain (m)

void main() {
	ivec2 at = ivec2(gl_GlobalInvocationID.xy) + ivec2(0, push.what.z);
	vec2 uv = (vec2(at) + 0.5) / vec2(push.what.xy);
	if (push.up.w >= 0.0) {
		vec2 q = (uv * 2.0 - 1.0) * (push.east.w / f.planet.x);
		float r = dot(q, q) * 0.25;
		vec3 d = (push.up.xyz * (1.0 - r) + push.east.xyz * q.x + push.north.xyz * q.y) / (1.0 + r);
		imageStore(near_maps, ivec3(at, int(push.up.w)), weather_rule(d, push.north.w));
	} else {
		float lon = (uv.x - 0.5) * 2.0 * PI;
		float lat = (0.5 - uv.y) * PI;
		imageStore(world_map, at, weather_rule(vec3(cos(lat) * cos(lon), sin(lat), -cos(lat) * sin(lon)), push.north.w));
	}
}
