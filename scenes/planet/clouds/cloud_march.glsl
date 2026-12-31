#[compute]
#version 450
// The clouds as the eye sees them, a quarter of the screen's width and height: each frame marches one pixel in four of the picture
// kept (cloud_resolve.glsl), which is itself half the screen's. Nothing here knows the ground's shape: the picture is the sky's, and
// cloud_composite.gdshader puts what stands nearer than the clouds in front of them.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#include "cloud_frame.glslinc"
#include "cloud_air.glslinc"
#include "cloud_shape.glslinc"
layout(set = 1, binding = 0, rgba16f) uniform restrict writeonly image2D seen_light;  // light sent, what is let through
layout(set = 1, binding = 1, rg16f) uniform restrict writeonly image2D seen_far;      // where they begin, where most is (km)
layout(set = 1, binding = 2, rgba16f) uniform restrict image2D rough_light;           // the same, one ray for a group of 8 x 8
layout(set = 1, binding = 3, rg16f) uniform restrict image2D rough_far;
layout(set = 1, binding = 4) uniform sampler2D cover;                                 // how far the eye sees in a group (km, cloud_cover.glsl)
layout(push_constant, std430) uniform Push { int rough; int a; int b; int c; } p;     // 1: the rough picture, 0: the picture

float grain(vec2 p) { return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715)))); }

// Does something stand before the clouds all over this group, and those round it? As far as the rough picture says; under the rain,
// which begins at the eye, so little of them comes before it that the rough picture will do.
bool hidden(ivec2 group) {
	ivec2 last = imageSize(rough_far) - 1;
	float least = 1.0e5;
	float seen = 0.0;
	for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
		ivec2 g = clamp(group + ivec2(x, y), ivec2(0), last);
		vec2 far = imageLoad(rough_far, g).rg;
		least = min(least, 0.8 * far.r + 0.1 * max(far.g - far.r, 0.0));
		seen = max(seen, texelFetch(cover, g, 0).r);
	}
	return seen < least;
}

void main() {
	ivec2 at = ivec2(gl_GlobalInvocationID.xy);
	bool rough = p.rough == 1;
	if (any(greaterThanEqual(vec2(at) * (rough ? 8.0 : 1.0), f.size.xy))) {
		return;
	}
	if (!rough && hidden(ivec2(gl_WorkGroupID.xy))) {
		// nobody sees it: the rough picture, for the frame where what hid it moves away
		ivec2 last = imageSize(rough_far) - 1;
		vec2 q = max((vec2(at) + 0.5) / 8.0 - 0.5, vec2(0.0));
		ivec2 c = min(ivec2(q), last), d = min(c + 1, last);
		vec2 k = q - vec2(c);
		imageStore(seen_light, at, mix(mix(imageLoad(rough_light, c), imageLoad(rough_light, ivec2(d.x, c.y)), k.x),
				mix(imageLoad(rough_light, ivec2(c.x, d.y)), imageLoad(rough_light, d), k.x), k.y));
		imageStore(seen_far, at, mix(mix(imageLoad(rough_far, c), imageLoad(rough_far, ivec2(d.x, c.y)), k.x),
				mix(imageLoad(rough_far, ivec2(c.x, d.y)), imageLoad(rough_far, d), k.x), k.y));
		return;
	}
	int sub = int(f.count.z);
	// a different place in the pixel each time: the edges are smoothed as the frames add up
	vec2 px = vec2(at * 2 + ivec2(sub & 1, sub >> 1)) + fract(vec2(0.7548777, 0.5698403) * floor(f.back.w * 0.25) + 0.5);
	if (rough) {
		px = (vec2(at) + 0.5) * 16.0;
	}
	vec2 uv = px / f.size.zw * 2.0 - 1.0;
	vec3 dir = normalize(f.right.xyz * (uv.x * f.right.w) - f.up.xyz * (uv.y * f.up.w) - f.back.xyz);
	// where the steps start: spread over the pixels, then by the golden ratio over the frames (a pixel's turn comes one in four)
	float own = fract(grain(vec2(at)) + 0.61803399 * floor(f.back.w * 0.25));
	Seen o = walk(dir, own, int(f.clock.z), f.count.w, true);
	if (o.left < 1.0) {
		// the air in front of them, in the light they leave it
		vec3 up = normalize(f.cam.xyz);
		vec3 through;
		float sun = 1.0;
		if (f.key.w > 0.5) {
			sun = 0.0;
			for (int i = 0; i < 4; i++) {
				vec3 mid = dir * min(o.mean, 30000.0) * (float(i) + own) * 0.25;
				float h = height_along(length(mid), dot(dir, up));
				sun += 0.25 * (h < 1500.0 ? shade_at(mid, max(h, 0.0), normalize(f.cam.xyz + mid)) : 1.0);
			}
		}
		float from = max(shell(dot(dir, up)).x - 60000.0, 0.0);
		vec3 air = air_between(dir, dot(dir, up), from, o.mean, 10, sun, through);
		// where they hide the star, that air has the grey light they send down, from all round: without it the far ones went brown
		air += (1.0 - through) * (1.0 - sun) * (0.5 / SENT_DOWN) * (probe.cloudy.rgb + probe.clear.rgb * probe.cloudy.w);
		o.light = o.light * through + air * (1.0 - o.left);
	}
	if (rough) {
		imageStore(rough_light, at, vec4(o.light, o.left));
		imageStore(rough_far, at, vec4(o.first * 0.001, o.mean * 0.001, 0.0, 0.0));
		return;
	}
	imageStore(seen_light, at, vec4(o.light, o.left));
	imageStore(seen_far, at, vec4(o.first * 0.001, o.mean * 0.001, 0.0, 0.0));
}
