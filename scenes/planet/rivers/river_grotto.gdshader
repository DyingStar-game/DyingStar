shader_type spatial;
// The rock of a cave behind a waterfall (cave_rock_river.tres): the cliff's own (river_crag.gdshader), wet everywhere, black and dripping by the
// mouth, with moss as far in as the day comes, water lying in the hollows of its floor. The day comes through the falling water: it moves.
// The cave's frame: x to the left of who walks in, y up from the threshold, z into the rock.

#include "res://scenes/planet/rivers/river_rock.gdshaderinc"
#include "res://scenes/planet/rivers/river_cave_light.gdshaderinc"
#include "res://scenes/planet/clouds/wet_ground.gdshaderinc"

// 0 the walls, 1 what stands on the floor (its own small frame).
uniform float loose_stone = 0.0;

varying vec3 at;
varying vec3 turned;
varying vec3 inward;  // into the rock, in view space
varying flat mat3 to_view;
varying vec3 place;   // from the threshold: the galleries and the loose stones have frames of their own

void vertex() {
	at = VERTEX;
	to_view = mat3(MODELVIEW_MATRIX);
	place = (to_cave * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0))).xyz;
	turned = NORMAL;
	inward = normalize((MODELVIEW_MATRIX * vec4(0.0, 0.0, 1.0, 0.0)).xyz);
}

void fragment() {
	vec3 n = normalize(turned), w = pow(abs(n), vec3(5.0)), bend = vec3(0.0);
	w /= w.x + w.y + w.z;
	vec3 dx = dFdx(at), dy = dFdy(at);
	float away = length(VERTEX), near = 1.0 - smoothstep(16.0, 45.0, away), drips = 1.0 - smoothstep(4.0, 15.0, away);
	vec2 wide = scan(at, w, dx, dy, 2.0, 21.0, 0.9, bend), own = scan(at.zyx + 11.0, w.zyx, dx.zyx, dy.zyx, 1.0, 5.1, 1.0, bend), grain = vec2(1.0);
	if (near > 0.0) {
		grain = mix(grain, scan(at.zxy, w.zxy, dx.zxy, dy.zxy, 0.0, 1.5, 0.8 * near, bend), near);
	}
	float loose = wet_noise(at / 4.7 + 3.0) - 0.5, small = wet_noise(at / 1.2 + 9.0) - 0.5;
	float beds = wet_noise(vec3(at.x / 60.0, at.y / 1.4 + 0.8 * loose, at.z / 60.0));
	float light_ = mix(1.0, wide.x, 0.55) * mix(1.0, own.x, 0.75) * mix(1.0, grain.x, 0.6);
	float shade = wide.y * own.y * mix(1.0, grain.y, 0.7);
	vec3 rock = rock_color * mix(vec3(0.78, 0.78, 0.82), vec3(1.10, 1.02, 0.90), beds) * clamp(light_, 0.25, 2.2) * mix(0.62, 1.0, shade);
	// What seeps through leaves pale stone behind it.
	float run = wet_noise(vec3(at.x / 0.7, at.y / 9.0, at.z / 0.7));
	float steep = 1.0 - smoothstep(0.40, 0.80, abs(n.y));
	rock = mix(rock, vec3(0.62, 0.57, 0.47) * mix(0.6, 1.15, own.x * 0.5), 0.6 * steep * smoothstep(0.62, 0.80, run + 0.3 * loose) * (1.0 - loose_stone));
	float inside = place.z;
	float day = exp(-max(inside, 0.0) / day_m);
	float wet = clamp(0.35 + 0.9 * day + 1.1 * loose + 0.5 * (run - 0.5), 0.0, 1.0);
	// Water lies where the floor is low.
	float level = smoothstep(0.90, 0.985, n.y);
	float pool = level * smoothstep(0.50, 0.60, wet_noise(at / 3.1 + 40.0) * 0.7 + wet_noise(at / 0.9) * 0.3 + 0.10 * day) * (1.0 - loose_stone);
	float moss = smoothstep(0.38, 0.70, day * (0.75 + 0.35 * n.y) + 0.65 * loose + 0.35 * small + 0.20 * (1.0 - own.y)) * (1.0 - pool);
	vec3 green = moss_color * mix(vec3(0.62, 0.72, 0.7), vec3(1.35, 1.22, 0.9), clamp(0.5 + small + loose, 0.0, 1.0)) * mix(0.55, 1.25, clamp(0.5 * (own.x + grain.x) - 0.3, 0.0, 1.0));
	vec3 albedo = mix(rock, green, 0.9 * moss) * mix(1.0, mix(0.58, 0.72, moss), wet);
	float rough = mix(mix(0.88, 0.34, wet), mix(1.0, 0.68, wet), moss);
	bend *= (1.0 - 0.7 * moss) * (1.0 - 0.93 * pool);
	if (drips > 0.0 && wet > 0.05) {
		bool sideways = abs(n.x) > abs(n.z);
		bend += (sideways ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)) * film(vec2(sideways ? at.z : at.x, at.y)) * 0.6 * wet * drips * steep * (1.0 - moss);
	}
	albedo *= mix(1.0, 0.55, pool);
	rough = mix(rough, 0.05, pool);
	bend -= n * dot(bend, n);
	NORMAL = normalize(NORMAL + to_view * bend);
	ALBEDO = albedo;
	ROUGHNESS = rough;
	SPECULAR = mix(0.3, 0.55, max(wet * (1.0 - 0.7 * moss), pool));
	METALLIC = 0.0;
	// The deeper, the less of the sky.
	AO = shade * mix(0.10, 1.0, exp(-max(inside, 0.0) / 9.0));
	AO_LIGHT_AFFECT = 0.0;
}

void light() {
	vec3 sun = ATTENUATION * LIGHT_COLOR;
	if (LIGHT_IS_DIRECTIONAL) {
		sun *= comes_in(place, normalize(mat3(to_cave) * LIGHT + vec3(0.0, 1e-6, 0.0)));
		float in_ = curtain_light(place, dot(NORMAL, -inward), on_curtain(mat3(to_cave) * LIGHT));
		vec3 glow = LIGHT_COLOR * vec3(0.90, 0.98, 1.0) * in_;
		DIFFUSE_LIGHT += glow / PI;
		SPECULAR_LIGHT += LIGHT_COLOR * vec3(0.90, 0.98, 1.0) * curtain_mirror(place, NORMAL, VIEW, ROUGHNESS, on_curtain(mat3(to_cave) * LIGHT));
	}
	DIFFUSE_LIGHT += max(dot(NORMAL, LIGHT), 0.0) * sun / PI;
	SPECULAR_LIGHT += glint(NORMAL, VIEW, LIGHT, ROUGHNESS) * sun * SPECULAR_AMOUNT;
}
