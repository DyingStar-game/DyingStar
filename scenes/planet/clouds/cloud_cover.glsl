#[compute]
#version 450
// How far the eye sees, at most, in each group of pixels the clouds' walk works on (cloud_march.glsl), from the frame just drawn:
// where the ground, the trees or a wall stand before the clouds all over a group, the next walk passes over it (CloudCover).
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0) uniform sampler2D depth;                             // 0 the sky, 1 against the eye
layout(set = 0, binding = 1, r16f) uniform restrict writeonly image2D cover;      // km
layout(push_constant, std430) uniform Push {
	vec2 group;   // a group's share of the picture
	vec2 wide;    // tangents of half the view
	vec2 ends;    // how near and how far the camera draws (m)
	ivec2 size;   // how many groups
} p;

void main() {
	ivec2 at = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(at, p.size))) {
		return;
	}
	float least = 1.0;
	for (int y = 0; y < 10; y++) for (int x = 0; x < 10; x++) {  // eight a side, and one more all round
		vec4 d = textureGather(depth, (vec2(at) + (vec2(x, y) - 0.5) / 8.0) * p.group);
		least = min(least, min(min(d.x, d.y), min(d.z, d.w)));
	}
	float z = p.ends.x * p.ends.y / (least * (p.ends.y - p.ends.x) + p.ends.x);
	vec2 corner = abs((vec2(at) + 0.5) * p.group * 2.0 - 1.0) + p.group;
	float km = least > 0.0 ? min(z * length(vec3(corner * p.wide, 1.0)) * 0.001, 6.0e4) : 6.0e4;  // from orbit, the clouds are thousands of km off
	imageStore(cover, at, vec4(km, 0.0, 0.0, 0.0));
}
