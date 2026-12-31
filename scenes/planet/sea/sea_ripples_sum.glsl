#[compute]
#version 450
// The short waves' tiles from their spectrum (sea_ripples.glsl): every row, then every column, one a group (inverse Fourier, by halves).
layout(local_size_x = 128, local_size_y = 1, local_size_z = 1) in;
layout(set = 0, binding = 0, rgba32f) uniform restrict image2DArray waves;
layout(push_constant, std430) uniform Push { int upright; int a; int b; int c; } push;
const int SIDE = 256;
const int HALVES = 8;
shared vec4 line[SIDE];

vec4 turned(vec4 v, vec2 w) {
	return vec4(v.x * w.x - v.y * w.y, v.x * w.y + v.y * w.x, v.z * w.x - v.w * w.y, v.z * w.y + v.w * w.x);
}

ivec3 place(int i) {
	int at = int(gl_WorkGroupID.y), layer = int(gl_WorkGroupID.z);
	return push.upright == 1 ? ivec3(at, i, layer) : ivec3(i, at, layer);
}

void main() {
	int i = int(gl_LocalInvocationID.x);
	for (int e = 0; e < 2; e++) {
		int n = i + e * SIDE / 2;
		line[bitfieldReverse(uint(n)) >> uint(32 - HALVES)] = imageLoad(waves, place(n));
	}
	barrier();
	for (int s = 1; s <= HALVES; s++) {
		int m = 1 << s, h = m >> 1, j = i % h;
		int p = (i / h) * m + j, q = p + h;
		float ang = 6.28318530718 * float(j) / float(m);
		vec4 b = turned(line[q], vec2(cos(ang), sin(ang)));
		vec4 a = line[p];
		line[q] = a - b;
		line[p] = a + b;
		barrier();
	}
	for (int e = 0; e < 2; e++) {
		int n = i + e * SIDE / 2;
		imageStore(waves, place(n), line[n]);
	}
}
