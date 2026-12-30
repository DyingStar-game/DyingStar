shader_type spatial;
// The rock a river falls from and what has come down of it (RiverNetNative.Crags). The massifs' own scans, laid level along the cliff at three
// sizes, in a colour a bed; black and glossy where the water runs and where its spray drifts, with moss round it, on the ledges first. Rain wets the
// rest as it does the ground.
//
// Per vertex: UV.x metres over the pool, CUSTOM0 (how wet, how hollow, the number of the bed or of the block).
// Both sides are drawn: from inside a cave one looks at the back of the cliff wherever its mouth is ragged.
render_mode cull_disabled;

#include "res://scenes/planet/clouds/wet_ground.gdshaderinc"
#include "res://scenes/planet/rivers/river_rock.gdshaderinc"
#include "res://scenes/planet/rivers/river_cave_light.gdshaderinc"

// The cliff's own axes (the planet's frame): along it, and up. How green the land is there.
instance uniform vec3 crag_along = vec3(1.0, 0.0, 0.0);
instance uniform vec3 crag_up = vec3(0.0, 1.0, 0.0);
instance uniform float crag_green = 0.0;

varying vec3 at;   // along, up, out (m)
varying vec3 turned;
varying vec4 kind;
varying flat mat3 to_view;
varying vec3 place;        // in the frame of the cave behind the water
varying flat vec3 inward;  // that frame's z, in view space

void vertex() {
	vec3 side = cross(crag_along, crag_up);
	at = vec3(dot(VERTEX, crag_along), dot(VERTEX, crag_up), dot(VERTEX, side));
	turned = vec3(dot(NORMAL, crag_along), dot(NORMAL, crag_up), dot(NORMAL, side));
	kind = vec4(CUSTOM0.xyz, UV.x);
	to_view = mat3(MODELVIEW_MATRIX);
	place = (to_cave * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0))).xyz;
	mat3 back = transpose(mat3(to_cave));
	inward = back[2];
}

void fragment() {
	vec3 n = normalize(FRONT_FACING ? turned : -turned), w = pow(abs(n), vec3(5.0)), bend = vec3(0.0);
	w /= w.x + w.y + w.z;
	vec3 dx = dFdx(at), dy = dFdy(at);
	float away = length(VERTEX), near = 1.0 - smoothstep(22.0, 60.0, away), mid = 1.0 - smoothstep(180.0, 420.0, away);
	vec3 p = at + 23.0 * fract(kind.z * vec3(7.0, 13.0, 29.0)) * step(0.0, kind.w);
	vec2 wide = scan(at, w, dx, dy, 2.0, 27.0, 0.9, bend), own = vec2(1.0), grain = vec2(1.0);
	if (mid > 0.0) {
		own = mix(own, scan(p, w, dx, dy, 1.0, 6.3, 1.1 * mid, bend), mid);
	}
	if (near > 0.0) {
		grain = mix(grain, scan(p.zxy, w.zxy, dx.zxy, dy.zxy, 0.0, 1.7, 0.8 * near, bend), near);
	}
	float loose = wet_noise(at / 5.3) - 0.5, small = wet_noise(at / 1.3 + 9.0) - 0.5;
	// Black stains the rain leaves down the steep faces, and pale lichen.
	float steep = 1.0 - smoothstep(0.35, 0.75, abs(n.y));
	float run = wet_noise(vec3(at.x / 0.85, at.y / 17.0, at.z / 0.85)) * 0.6 + wet_noise(vec3(at.x / 2.7, at.y / 31.0, at.z / 2.7) + 5.0) * 0.4;
	float stain = steep * smoothstep(0.50, 0.72, run);
	float light_ = mix(1.0, wide.x, 0.55) * mix(1.0, own.x, 0.75) * mix(1.0, grain.x, 0.6);
	float shade = wide.y * own.y * mix(1.0, grain.y, 0.7) * (1.0 - 0.75 * kind.y);
	vec3 rock = rock_color * mix(vec3(0.80, 0.80, 0.83), vec3(1.10, 1.03, 0.93), smoothstep(0.1, 0.9, kind.z + 0.35 * loose));
	rock = mix(rock, vec3(0.47, 0.46, 0.41), 0.55 * smoothstep(0.18, 0.34, loose + 0.4 * small) * (1.0 - stain));
	rock *= clamp(light_, 0.22, 2.2) * mix(1.0, 0.55, 0.85 * stain) * mix(0.60, 1.0, shade);
	// Wet by the water that falls and by its spray.
	float wet = smoothstep(0.30, 0.62, kind.x + 0.45 * loose + 0.25 * (run - 0.5));
	wet = max(wet, 1.0 - smoothstep(0.05, 0.45, kind.w + 0.3 * small));
	float damp = smoothstep(0.02, 0.35, kind.x + 0.5 * loose);
	// Moss, on what faces the sky and wherever it stays damp; none where the water beats.
	float moist = max(damp * (1.0 - 0.75 * smoothstep(0.75, 1.0, kind.x)), 0.45 * crag_green);
	float moss = crag_green * smoothstep(0.42, 0.78, moist * (0.62 + 0.55 * n.y) + 0.55 * loose + 0.30 * small + 0.35 * (1.0 - own.y) + 0.28 * stain);
	moss = max(moss, crag_green * smoothstep(0.45, 0.80, n.y + 0.35 * loose + 0.2 * small) * (1.0 - 0.6 * wet));
	moss *= smoothstep(-0.1, 0.5, kind.w);
	vec3 green = moss_color * mix(vec3(0.62, 0.72, 0.7), vec3(1.35, 1.22, 0.9), clamp(0.5 + small + loose, 0.0, 1.0)) * mix(0.55, 1.25, clamp(0.5 * (own.x + grain.x) - 0.3, 0.0, 1.0));
	vec3 albedo = mix(rock, green, 0.92 * moss);
	albedo *= mix(1.0, mix(0.50, 0.70, moss), wet) * mix(1.0, 0.86, damp);
	float rough = mix(mix(0.92, 0.24, wet), mix(1.0, 0.62, wet), moss);
	float soaked = wet_ground.x * (1.0 - wet);
	albedo *= mix(vec3(1.0), 0.60 + 0.28 * albedo, soaked);
	rough = mix(rough, min(rough, 0.42), soaked * 0.85);
	bend *= 1.0 - 0.7 * moss;
	if (moss > 0.0 && near > 0.0) {
		vec3 q = at * 14.0;
		bend += 0.55 * near * moss * vec3(wet_noise(q) - 0.5, wet_noise(q + 31.0) - 0.5, wet_noise(q + 67.0) - 0.5);
	}
	// A film of water runs down the wet faces.
	if (wet > 0.05 && near > 0.0 && moss < 0.8) {
		bool sideways = abs(n.x) > abs(n.z);
		bend += (sideways ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)) * film(vec2(sideways ? at.z : at.x, at.y)) * wet * near * steep * (1.0 - moss);
	}
	bend -= n * dot(bend, n);
	vec3 planet = crag_along * bend.x + crag_up * bend.y + cross(crag_along, crag_up) * bend.z;
	NORMAL = normalize(NORMAL + to_view * planet);
	ALBEDO = albedo;
	ROUGHNESS = rough;
	SPECULAR = mix(0.28, 0.55, wet * (1.0 - 0.7 * moss));
	METALLIC = 0.0;
	AO = shade;
	AO_LIGHT_AFFECT = 0.2;
}

void light() {
	vec3 sun = ATTENUATION * LIGHT_COLOR;
	if (LIGHT_IS_DIRECTIONAL) {
		vec3 glow = LIGHT_COLOR * vec3(0.90, 0.98, 1.0) * curtain_light(place, dot(NORMAL, -inward), on_curtain(mat3(to_cave) * LIGHT));
		DIFFUSE_LIGHT += glow / PI;
		SPECULAR_LIGHT += LIGHT_COLOR * vec3(0.90, 0.98, 1.0) * curtain_mirror(place, NORMAL, VIEW, ROUGHNESS, on_curtain(mat3(to_cave) * LIGHT));
	}
	DIFFUSE_LIGHT += max(dot(NORMAL, LIGHT), 0.0) * sun / PI;
	SPECULAR_LIGHT += glint(NORMAL, VIEW, LIGHT, ROUGHNESS) * sun * SPECULAR_AMOUNT;
}
