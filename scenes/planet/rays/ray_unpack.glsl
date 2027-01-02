#[compute]
#version 460
// Copies a part of a mesh, as the engine keeps it, to where the rays read it (RayScene): its points, its corners, a plant's pictures.
layout(local_size_x = 64) in;
layout(set = 0, binding = 0, std430) readonly buffer Raw { uint raw[]; };
layout(set = 0, binding = 1, std430) writeonly buffer Points { float point[]; };   // 3 each
layout(set = 0, binding = 2, std430) writeonly buffer Corners { uint corner[]; };
layout(set = 0, binding = 3, std430) writeonly buffer Leaves { uint leaf[]; };     // 2 each: its picture's coordinates, its layer
layout(push_constant) uniform Job {
	vec4 corner_of;  // the box its points are told within, if they are packed
	vec4 size_of;
	uint what;       // RayScene.Part
	uint count;
	uint into;       // where they go: the first point, corner
	uint first;      // corners: the mesh's first point
	uint stride;     // a plant's: words from one point to the next, and where its two pairs are
	uint pair;
	uint pair2;
	uint pad;
} j;

const uint POINTS = 0u, PACKED_POINTS = 1u, CORNERS = 2u, SHORT_CORNERS = 3u, NO_CORNERS = 4u;
const uint ROOT = 24u, SMOOTH = 1u;  // the plants' layer that is another one again (foliage.gdshader)

void main() {
	uint i = gl_GlobalInvocationID.x;
	if (i >= j.count) { return; }
	if (j.what == POINTS || j.what == PACKED_POINTS) {
		vec3 p = j.what == POINTS ? vec3(uintBitsToFloat(raw[i * 3u]), uintBitsToFloat(raw[i * 3u + 1u]), uintBitsToFloat(raw[i * 3u + 2u]))
				: j.corner_of.xyz + j.size_of.xyz * vec3(unpackUnorm2x16(raw[i * 2u]), unpackUnorm2x16(raw[i * 2u + 1u]).x);
		uint at = (j.into + i) * 3u;
		point[at] = p.x;
		point[at + 1u] = p.y;
		point[at + 2u] = p.z;
	} else if (j.what == CORNERS) {
		corner[j.into + i] = j.first + raw[i];
	} else if (j.what == SHORT_CORNERS) {
		corner[j.into + i] = j.first + ((raw[i >> 1u] >> ((i & 1u) * 16u)) & 0xFFFFu);
	} else if (j.what == NO_CORNERS) {
		corner[j.into + i] = j.first + i;
	} else {
		uint at = i * j.stride, layer = uint(uintBitsToFloat(raw[at + j.pair2]) + 0.5);
		leaf[(j.into + i) * 2u] = packHalf2x16(vec2(uintBitsToFloat(raw[at + j.pair]), uintBitsToFloat(raw[at + j.pair + 1u])));
		leaf[(j.into + i) * 2u + 1u] = layer == ROOT ? SMOOTH : layer;
	}
}
