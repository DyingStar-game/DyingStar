// The grass fire a wreck starts (NovaCrashPlain), one rule for all who show it: the ground (crash_ground.gdshaderinc), the blades
// (grass_grow.glsl) and, line for line, the flames (nova_crash_plain.gd, fire_age). Plain GLSL: a compute shader includes it too.

float fire_hash(ivec2 p) {
	uvec2 q = uvec2(p + ivec2(32768));
	uint n = q.x * 1597334677u ^ q.y * 3812015801u;
	n = (n ^ (n >> 15u)) * 2246822519u;
	return float((n ^ (n >> 13u)) & 0xFFFFFFu) / 16777215.0;
}

float fire_noise(vec2 p) {
	vec2 i = floor(p), f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	ivec2 k = ivec2(i);
	return mix(mix(fire_hash(k), fire_hash(k + ivec2(1, 0)), f.x), mix(fire_hash(k + ivec2(0, 1)), fire_hash(k + ivec2(1, 1)), f.x), f.y);
}

// How long ago (s) the fire came to a point; under 0: not yet, or never. [at]: the point, metres to the right of the wreck's way
// and along it; [off]: from the nearest burning place of the way to it, the same axes; [age]: since the wreck passed that place;
// [burn]: its whole part how far the fire goes down the wind (m), the rest the wind's bearing, from ahead to the right, in turns.
float fire_age(vec2 at, vec2 off, float age, float burn) {
	float turn = fract(burn) * 6.2831853;
	float d = length(off);
	float down = d > 0.01 ? dot(off / d, vec2(sin(turn), cos(turn))) * 0.5 + 0.5 : 0.5;  // 1: straight down the wind
	float ragged = d * (0.55 + 0.50 * fire_noise(at / 11.0) + 0.45 * fire_noise(at / 37.0 + 9.0)) + 5.0 * (fire_noise(at / 3.1 + 40.0) - 0.5);
	if (ragged > floor(burn) * mix(0.30, 1.0, down)) {
		return -1000.0;
	}
	return age - 1.0 - max(ragged - 6.0, 0.0) / mix(0.22, 1.9, down * down);
}
