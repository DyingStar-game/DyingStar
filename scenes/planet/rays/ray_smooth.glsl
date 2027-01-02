#[compute]
#version 460
// Shares the light between neighbours that lie on the same surface. Run several times, each time twice as far.
layout(local_size_x = 8, local_size_y = 8) in;
#include "ray_frame.glslinc"
layout(set = 0, binding = 1) uniform sampler2D place_map;
layout(set = 0, binding = 2) uniform sampler2D normal_map;
layout(set = 0, binding = 3) uniform sampler2D from;
layout(set = 0, binding = 4, rgba16f) writeonly uniform image2D into;
layout(push_constant) uniform Step { int reach; int last; int pad0; int pad1; } s;

const float UNKNOWN = 1e-4;  // what a pixel that knows nothing counts for

float tone_of(vec3 light) { return dot(light, vec3(0.3, 0.6, 0.1)); }

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (outside(px)) { return; }
	vec4 mine = texelFetch(from, px, 0), place = texelFetch(place_map, px, 0);
	if (place.x > 1e8) { imageStore(into, px, mine); return; }
	vec3 n = anchor_normal(texelFetch(normal_map, px, 0));
	float flat_by = 1.0 / (0.005 + 0.003 * from_eye(place.xyz)), tone = tone_of(mine.rgb);
	// A pixel with a long memory needs its neighbours less; one just uncovered listens to all of them, whatever they say.
	float keep = mix(0.5, 4.0, clamp(place.w / MEMORY, 0.0, 1.0)) * clamp(place.w / 8.0, 0.0, 1.0);
	float weight = place.w > 0.5 ? 1.0 : UNKNOWN;
	vec3 sum = mine.rgb * weight;
	for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
		ivec2 q = px + ivec2(x, y) * s.reach;
		if ((x == 0 && y == 0) || outside(q)) { continue; }
		vec4 there = texelFetch(place_map, q, 0);
		if (there.x > 1e8) { continue; }
		vec3 light = texelFetch(from, q, 0).rgb;
		float w = (there.w > 0.5 ? 1.0 : UNKNOWN) * (x == 0 || y == 0 ? 0.5 : 0.25) * exp(-abs(dot(there.xyz - place.xyz, n)) * flat_by)
				* pow(max(dot(n, anchor_normal(texelFetch(normal_map, q, 0))), 0.0), 16.0) * exp(-abs(tone_of(light) - tone) / (0.05 + tone) * keep);
		sum += light * w;
		weight += w;
	}
	vec3 light = sum / weight;
	// What lacks to the least is added in its colour: channel by channel, a warm shade turned purple on its edge.
	float lacks = max(1.0 - tone_of(light) / max(tone_of(f.least.rgb), 1e-6), 0.0);
	imageStore(into, px, vec4(s.last > 0 ? light + f.least.rgb * lacks : light, 1.0));
}
