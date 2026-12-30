shader_type particles;
// What flies off a crash (NovaCrash): splinters, clods, leaves. Each comes from emit_particle() with its place, its speed, its
// colour, and in CUSTOM: x how high the ground is there (the emitter's frame), y its age (s), z -, w how long it lives (s).
// It falls, turns, and lies where it lands.

uniform float gravity = 9.0;
uniform float drag = 0.15;      // braking by the air (1/s)
uniform float sway = 0.0;       // how far a leaf slides from side to side on its way down (m/s)
uniform float spin = 7.0;       // rad/s
uniform float thick = 0.05;     // how far from the ground it lies (m)

float hash(uint n) {
	n = (n << 13u) ^ n;
	n = n * (n * n * 15731u + 789221u) + 1376312589u;
	return float(n & 0x7fffffffu) / float(0x7fffffff);
}

void start() {
	// All of it is given by emit_particle().
}

void process() {
	CUSTOM.y += DELTA;
	if (CUSTOM.y >= CUSTOM.w) {
		ACTIVE = false;
	}
	float floor_y = CUSTOM.x + thick;
	if (TRANSFORM[3].y > floor_y) {
		uint n = NUMBER * 5u + RANDOM_SEED;
		vec3 axis = normalize(vec3(hash(n), hash(n + 1u), hash(n + 2u)) * 2.0 - 1.0 + vec3(0.001));
		float ph = hash(n + 3u) * 6.283;
		VELOCITY.y -= gravity * DELTA;
		VELOCITY *= exp(-drag * DELTA);
		vec3 side = vec3(sin(CUSTOM.y * 2.3 + ph), 0.0, cos(CUSTOM.y * 1.9 + ph)) * sway;
		TRANSFORM[3].xyz += (VELOCITY + side) * DELTA;
		float a = spin * (0.4 + hash(n + 4u)) * DELTA;
		float c = cos(a), s = sin(a);
		for (int i = 0; i < 3; i++) {
			vec3 v = TRANSFORM[i].xyz;
			TRANSFORM[i].xyz = v * c + cross(axis, v) * s + axis * dot(axis, v) * (1.0 - c);
		}
		if (TRANSFORM[3].y <= floor_y) {
			TRANSFORM[3].y = floor_y;
			VELOCITY = vec3(0.0);
		}
	}
}
