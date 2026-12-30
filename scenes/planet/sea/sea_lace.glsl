#[compute]
#version 450
// Foam seen close, made once (SeaSheet), squares that repeat. Red: how long the foam holds at a place while it thins out (its cells' walls last,
// their middles open first), spread evenly from 0 to 1. Green: its bubbles. Blue and alpha: two slow clouds, for gusts and patches.
// The second layer, red: where the whitecaps of a sea seen from afar lie, spread evenly from 0 to 1 too: over 1 - c, the share c of it.
// They lie along the crests: longer across the wind (the square's second side) than along it.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0, rgba16f) uniform restrict writeonly image2DArray made;
const float SIDE = 512.0;

uint mix_up(uint h) {
	h = h * 747796405u + 2891336453u;
	h = ((h >> ((h >> 28u) + 4u)) ^ h) * 277803737u;
	return (h >> 22u) ^ h;
}

vec2 spot(ivec2 c, ivec2 round_at, uint salt) {
	ivec2 p = ((c % round_at) + round_at) % round_at;
	uint h = mix_up(uint(p.x) + mix_up(uint(p.y) + mix_up(salt)));
	return vec2(float(h & 0xFFFFu), float(h >> 16u)) / 65535.0;
}

float cloud(vec2 u, ivec2 cells, uint salt) {
	vec2 x = u * vec2(cells), i = floor(x), t = x - i;
	t = t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
	ivec2 c = ivec2(i);
	return mix(mix(spot(c, cells, salt).x, spot(c + ivec2(1, 0), cells, salt).x, t.x),
			mix(spot(c + ivec2(0, 1), cells, salt).x, spot(c + ivec2(1, 1), cells, salt).x, t.x), t.y);
}

float clouds(vec2 u, int cells, uint salt) {
	float v = 0.0, a = 0.5;
	for (int o = 0; o < 5; o++) {
		v += a * cloud(u, ivec2(cells << o), salt + uint(o));
		a *= 0.5;
	}
	return v / 0.96875;
}

// How near a wall between two cells: 1 on it, 0 in their middles.
float wall(vec2 u, int cells, uint salt) {
	vec2 x = u * float(cells);
	ivec2 c = ivec2(floor(x));
	float a = 9.0, b = 9.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			ivec2 g = c + ivec2(i, j);
			float d = distance(x, vec2(g) + spot(g, ivec2(cells), salt));
			b = d < a ? a : min(b, d);
			a = min(a, d);
		}
	}
	return 1.0 - clamp((b - a) / 0.75, 0.0, 1.0);
}

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	vec2 u = (vec2(id.xy) + 0.5) / SIDE;
	if (id.z == 1) {
		float torn = 0.42 * cloud(u, ivec2(60, 18), 81u) + 0.27 * cloud(u, ivec2(110, 44), 82u) + 0.18 * cloud(u, ivec2(190, 100), 83u)
				+ 0.13 * cloud(u, ivec2(330, 210), 84u);
		float x = (torn - 0.5) / 0.1235;
		imageStore(made, id, vec4(1.0 / (1.0 + exp(-1.6 * x - 0.12 * x * x * x)), 0.0, 0.0, 0.0));
		return;
	}
	vec2 bent = u + 0.05 * (vec2(clouds(u, 6, 3u), clouds(u, 6, 11u)) - 0.5) + 0.012 * (vec2(clouds(u, 24, 23u), clouds(u, 24, 31u)) - 0.5);
	float net = max(0.95 * wall(bent, 9, 5u), max(0.8 * wall(bent, 21, 7u), 0.62 * wall(bent, 47, 9u)));
	float body = clouds(u, 5, 41u);
	float hold = 0.62 * net + 0.75 * (body - 0.5) + 0.2 * (clouds(u, 40, 43u) - 0.5);
	hold = smoothstep(0.0, 1.0, clamp((hold + 0.02) / 0.78, 0.0, 1.0));
	float bubbles = 0.5 * wall(u, 64, 51u) + 0.5 * wall(u, 113, 53u);
	imageStore(made, id, vec4(hold, bubbles, clouds(u, 4, 61u), clouds(u, 7, 71u)));
}
