shader_type particles;
// What the wind tears off the sea's breaking crests (SeaSpray): each piece looks for fresh foam round the eye in the pictures of the sea
// (sea_sheet.glsl) and starts there, or waits for its next turn. Mist that goes with the wind, and drops that fall back.
// CUSTOM: as water_spray_process.gdshader's.
#include "res://scenes/planet/water/water_spray_flight.gdshaderinc"
uniform sampler2DArray foams : filter_linear, repeat_enable;  // fresh, old, height
uniform vec4 levels[4];            // sea_sheet.gdshaderinc's sea_sheet_level
uniform vec2 from = vec2(0.0);     // this frame's middle on the pictures (m), and its X and Z axes there
uniform vec4 turn = vec4(1.0, 0.0, 0.0, 1.0);
uniform float reach = 120.0;
uniform float curve = 0.0;         // how the sea falls away: 1 / (2 its radius)
uniform vec3 wind = vec3(0.0);     // near the water (m/s)
uniform float force = 1.0;         // 0..1: a fresh breeze to a gale
uniform float gravity = 9.04;
uniform vec3 moved = vec3(0.0);    // how far the frame went since the last image
const int TRIES = 24;
const float MIST_ALPHA = 0.7;

// Fresh foam and the water's height at [param at] (m, this frame).
vec2 sea_at(vec2 at) {
	vec2 q = from + turn.xy * at.x + turn.zw * at.y;
	float far = max(abs(q.x), abs(q.y));
	for (int l = 0; l < 2; l++) {
		if (far < 0.95 * levels[l].w) {
			return textureLod(foams, vec3(q * levels[l].z + levels[l].xy, float(l)), 0.0).xz;
		}
	}
	return vec2(0.0);
}

void start() {
	uint n = NUMBER * 131u + RANDOM_SEED;
	ACTIVE = false;
	for (int i = 0; i < TRIES; i++) {
		float turned = 6.2831853 * hash(n + uint(i) * 2u);
		float away = reach * pow(hash(n + uint(i) * 2u + 1u), 0.8);
		vec2 at = away * vec2(cos(turned), sin(turned));
		vec2 sea = sea_at(at);
		if (sea.x < 0.35 + 0.4 * hash(n + 77u)) {
			continue;
		}
		ACTIVE = true;
		bool mist = hash(n + 81u) < 0.6;
		float size = mix(mist ? 0.5 : 0.25, mist ? 1.7 : 0.7, hash(n + 83u)) * mix(0.7, 1.3, force);
		TRANSFORM = mat4(1.0);
		TRANSFORM[3].xyz = vec3(at.x, sea.y - curve * away * away + 0.1, at.y);
		VELOCITY = wind * mix(0.25, 0.7, hash(n + 85u)) + vec3(0.0, mix(0.4, mist ? 1.6 : 3.4, pow(hash(n + 87u), 1.5)) * mix(0.6, 1.5, force), 0.0)
				+ (vec3(hash(n + 89u), 0.5, hash(n + 91u)) - 0.5) * 1.6;
		COLOR = vec4(vec3(0.90, 0.94, 0.96) * mix(0.55, 0.8, hash(n + 97u)), mist ? MIST_ALPHA : 0.9);
		CUSTOM = vec4(hash(n + 93u), 0.0, size, LIFETIME * mix(0.35, mist ? 1.0 : 0.7, hash(n + 95u)));
		break;
	}
}

void process() {
	CUSTOM.y += DELTA;
	TRANSFORM[3].xyz -= moved;
	vec3 at = TRANSFORM[3].xyz;
	if (CUSTOM.y >= CUSTOM.w || (VELOCITY.y < 0.0 && at.y + curve * dot(at.xz, at.xz) < sea_at(at.xz).y - 0.2)) {
		ACTIVE = false;
	}
	bool mist = COLOR.a < 0.8;
	fly(TRANSFORM, VELOCITY, CUSTOM, wind, mist ? 0.12 * gravity : gravity, mist ? 1.3 : 0.4, mist ? 3.0 : 1.6, mist ? 0.16 : 0.06, DELTA);
}
