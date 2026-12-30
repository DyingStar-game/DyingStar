#[compute]
#version 450
// The short waves as the sea's shader reads them: a layer a tile, slope along e1, along e2, their squares' sum (what a blurred picture loses of
// them goes to the sun's glint) and how the surface curves (1/m: what gathers the sun on the bed).
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#include "sea_sheet_frame.glslinc"
layout(set = 1, binding = 0, rgba32f) uniform restrict readonly image2DArray waves;
layout(set = 1, binding = 1, rgba16f) uniform restrict writeonly image2DArray made;
const int SIDE = 256;

vec2 slope(ivec2 p, int tile) {
	vec4 v = imageLoad(waves, ivec3((p + SIDE) % SIDE, tile / 2));
	return (tile & 1) == 0 ? v.xy : v.zw;
}

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	vec2 z = slope(id.xy, id.z);
	float texel = TAU / (length(f.tile[id.z].xy) * float(SIDE));
	float curve = (slope(id.xy + ivec2(1, 0), id.z).x - slope(id.xy - ivec2(1, 0), id.z).x
			+ slope(id.xy + ivec2(0, 1), id.z).y - slope(id.xy - ivec2(0, 1), id.z).y) / (2.0 * texel);
	imageStore(made, id, vec4(z, dot(z, z), curve));
}
