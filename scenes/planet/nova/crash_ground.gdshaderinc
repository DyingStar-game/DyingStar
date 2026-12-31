// What a wreck does to the ground it ploughs (NovaCrashPlain sets the uniforms, nothing shows without it): the trench is cut out of
// the terrain, a mesh of its own shows it (crash_trench.gdshader); the earth thrown out and the grass fire's black are painted.
#include "res://scenes/planet/nova/crash_fire.gdshaderinc"

uniform vec3 crash_where = vec3(0.0);      // where it first touched, in the planet's frame (m)
uniform vec3 crash_fine = vec3(0.0);       // the same, wrapped like tri_pos every CRASH_WRAP: to the millimetre, for the ground and for its shadow
uniform mat3 crash_axes = mat3(1.0);       // from the planet's axes to the wreck's: right, up, and back along its way
uniform vec4 crash_spans = vec4(0.0);      // where it digs, along its way (m): the first touch, and where the last one begins and ends (w 0: no wreck)
uniform vec4 crash_brake = vec4(0.0);      // its last slide: when it begins (s), at how many m/s, how hard it brakes (m/s2), how far along it is (m)
uniform vec4 crash_burn = vec4(0.0);       // since the wreck's first moment (s), burn (crash_fire.gdshaderinc), where the fire begins and ends along the way (m)
uniform vec3 crash_soil : source_color = vec3(0.37, 0.28, 0.19);
const float CRASH_WRAP = 8192.0;           // PlanetTerrain's, for chunk_origin_mod

// How deep the trench is there, 0..1 (nova_crash_plain.gd, dig, the same).
float crash_dig(float s) {
	float a = smoothstep(crash_spans.x, crash_spans.x + 10.0, s) * (1.0 - smoothstep(crash_spans.y - 14.0, crash_spans.y + 4.0, s)) * 0.7;
	float b = smoothstep(crash_spans.z - 2.0, crash_spans.z + 12.0, s) * (1.0 - smoothstep(crash_spans.w - 9.0, crash_spans.w + 2.0, s));
	return max(a, b);
}

// A fragment's place, from tri_pos: right of the way, up, along it (m).
vec3 crash_place(vec3 fine) {
	vec3 d = fine - crash_fine;
	vec3 p = crash_axes * (d - CRASH_WRAP * round(d / CRASH_WRAP));
	return vec3(p.x, p.y, -p.z);
}

bool crash_near(vec3 p, vec3 body) {
	return distance(body, crash_where) < 1500.0 && abs(p.x) < 160.0 && p.z > -60.0 && p.z < crash_spans.w + 160.0 && abs(p.y) < 80.0;
}

// Cut out of the terrain: the trench's mesh is there.
bool crash_cut(vec3 p) {
	return abs(p.x) < 4.9 * crash_dig(p.z) && p.z < crash_brake.w - 2.0;
}

// The thrown earth and the burnt grass, on the ground's own colour.
void crash_paint(vec3 p, float grass, inout vec3 albedo, inout float rough, inout float gloss, inout vec3 glow) {
	vec2 at = vec2(p.x, p.z);
	float fine = fire_noise(at * 1.7) * 0.5 + fire_noise(at * 5.3) * 0.3 + fire_noise(at * 17.0) * 0.2;
	float from_s = clamp(p.z, crash_burn.z, crash_burn.w);
	float since = crash_brake.x + (crash_brake.y - sqrt(max(crash_brake.y * crash_brake.y - 2.0 * crash_brake.z * (from_s - crash_spans.z), 0.0))) / crash_brake.z;
	float burnt = crash_burn.y > 0.0 ? fire_age(at, vec2(p.x, p.z - from_s), crash_burn.x - since, crash_burn.y) : -1.0;
	if (burnt > 0.0) {
		float black = smoothstep(0.0, 3.0, burnt) * mix(0.55, 1.0, grass);
		vec3 ash = mix(vec3(0.018, 0.016, 0.015), vec3(0.16, 0.15, 0.14), smoothstep(0.62, 0.85, fine) * 0.6);
		albedo = mix(albedo, ash, black * (0.86 + 0.14 * fine));
		gloss *= 1.0 - 0.7 * black;
		rough = mix(rough, 0.97, black);
		float ember = (1.0 - smoothstep(1.0, 9.0, burnt)) * smoothstep(0.70, 0.84, fire_noise(at * 9.0 + 7.0));
		glow += vec3(1.0, 0.22, 0.03) * ember * 0.5;
	}
	// The earth: thick by the trench, then in streaks thrown out and ahead.
	float dug = max(crash_dig(p.z), max(crash_dig(p.z - 9.0), crash_dig(p.z + 5.0)) * 0.7) * step(p.z, crash_brake.w);
	float r = abs(p.x);
	float streak = fire_noise(vec2((p.z - r * 0.9) * 0.55, r * 0.10 + sign(p.x) * 30.0));
	float reach = mix(9.0, 25.0, streak * streak) * (0.6 + 0.4 * dug);
	float soil = dug * (1.0 - smoothstep(reach * 0.45, reach, r + (fine - 0.5) * 5.0));
	albedo = mix(albedo, crash_soil * (0.55 + 0.75 * fine), soil);
	rough = mix(rough, 0.96, soil);
	gloss *= 1.0 - 0.8 * soil;
}
