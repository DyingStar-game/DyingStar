// Dave Hoskins' sin-free hash: fract(sin(x) * 43758) decorrelates badly on the GPU once x is large (tens of
// thousands here), and the noise built on it showed straight streaks across the lava.
float hash21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1, 0)), u.x),
		mix(hash21(i + vec2(0, 1)), hash21(i + vec2(1, 1)), u.x), u.y);
}

float grain(vec2 p) {
	return noise2(p) * 0.58 + noise2(p * 2.1) * 0.28 + noise2(p * 4.3) * 0.14;
}

#include "res://assets/_universe/environment/terrain/viscous_lava_detail.gdshaderinc"

// view_m: distance from the eye; velocity: the lava's (m/s, flow_velocity); time: TIME. normal_map is the
// procedural NORMAL_MAP value (far look); detail_normal the tangent-space normal of the textures, weighted by
// detail (0 = procedural only).
void lava_appearance(vec2 metres, vec2 phase, float heat, float crust, float view_m, vec2 velocity, float time,
		out vec3 albedo, out vec3 emission, out float roughness, out vec3 normal_map, out vec3 detail_normal,
		out float detail) {
	vec2 p = metres - phase * 0.18;
	float plates = grain(p * 0.78);
	float folds = sin(p.y * 8.0 + noise2(p * 1.4) * 7.0) * 0.5 + 0.5;
	float threshold = mix(0.72, 0.24, crust);
	float rock = smoothstep(threshold - 0.04, threshold + 0.04, plates);
	rock = mix(rock, 1.0, 1.0 - smoothstep(0.0, 0.13, heat));
	float fleck = grain(metres * 7.0);
	vec3 basalt = vec3(0.035, 0.032, 0.031) * (0.6 + fleck * 1.2 + folds * 0.2);
	vec3 melt = mix(vec3(0.48, 0.008, 0.001), vec3(1.0, 0.12, 0.002), heat);
	melt = mix(melt, vec3(1.0, 0.48, 0.025), smoothstep(0.80, 1.0, heat) * fleck * 0.35);
	albedo = mix(melt * 0.22, basalt, rock);
	roughness = mix(0.42, 0.94, rock);
	emission = melt * (1.0 - rock) * heat * 1.5;
	normal_map = normalize(vec3(dFdx(plates + folds * 0.08) * -2.0,
		dFdy(plates + folds * 0.08) * -2.0, 1.0)) * 0.5 + 0.5;
	detail_normal = vec3(0.0, 0.0, 1.0);
	detail = detail_fade(view_m);
	if (detail > 0.0) {
		vec3 close_albedo;
		vec3 close_emission;
		float close_roughness;
		lava_detail(flow_phases(metres, velocity, time), heat, crust, threshold, melt, close_albedo, close_emission,
			close_roughness, detail_normal);
		albedo = mix(albedo, close_albedo, detail);
		emission = mix(emission, close_emission, detail);
		roughness = mix(roughness, close_roughness, detail);
	}
	if (thermal_view) {
		albedo = mix(vec3(0.01, 0.05, 0.2), vec3(1.0, 0.08, 0.01), heat);
		emission = albedo * 0.65;
		detail = 0.0;
	}
}
