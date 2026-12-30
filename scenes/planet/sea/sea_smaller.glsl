#[compute]
#version 450
// Half a picture's size, each texel the mean of four (SeaSheet: its pictures are drawn again every frame, so are their smaller copies).
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0, rgba16f) uniform restrict readonly image2DArray big;
layout(set = 0, binding = 1, rgba16f) uniform restrict writeonly image2DArray small;

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id.xy, imageSize(small).xy))) {
		return;
	}
	ivec3 p = ivec3(id.xy * 2, id.z);
	imageStore(small, id, 0.25 * (imageLoad(big, p) + imageLoad(big, p + ivec3(1, 0, 0)) + imageLoad(big, p + ivec3(0, 1, 0)) + imageLoad(big, p + ivec3(1, 1, 0))));
}
