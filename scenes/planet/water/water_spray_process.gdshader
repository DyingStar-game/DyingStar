shader_type particles;
// Water thrown up (NovaCrashSea): each one comes from emit_particle, flies as a ball does, is torn by the air, and is gone as it falls back in
// the sea.
// CUSTOM: x = its own number (0..1), y = age (s), z = its size at birth (m), w = its life (s), as ground_dust_process.gdshader's.
#include "res://scenes/planet/water/water_spray_flight.gdshaderinc"
uniform float gravity = 9.04;
uniform float drag = 0.35;
uniform float growth = 2.2;
uniform vec3 wind = vec3(0.0);
uniform float level = -0.5;  // the sea there (m, the emitter's frame)

void start() {
	CUSTOM = vec4(hash(NUMBER * 3u + RANDOM_SEED), 0.0, length(TRANSFORM[0].xyz), LIFETIME * (0.55 + 0.45 * hash(NUMBER * 7u + RANDOM_SEED + 11u)));
}

void process() {
	CUSTOM.y += DELTA;
	if (CUSTOM.y >= CUSTOM.w || (TRANSFORM[3].y < level && VELOCITY.y < 0.0)) {
		ACTIVE = false;
	}
	fly(TRANSFORM, VELOCITY, CUSTOM, wind, gravity, drag, growth, 0.045, DELTA);
}
