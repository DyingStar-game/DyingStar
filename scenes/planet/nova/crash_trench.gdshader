shader_type spatial;
// The trench a wreck ploughs, its banks and the clods on them (NovaCrashPlain). What the wreck has not reached yet stays under the
// ground. UV: metres to the right of the way and along it. COLOR: r how high on the bank, g how deep in the trench, b the shade of
// its hollows. A clod (MultiMesh) has its place along the way in INSTANCE_CUSTOM.x.
render_mode cull_back;

#include "res://scenes/planet/nova/crash_fire.gdshaderinc"

uniform sampler2D grain : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grain_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 soil : source_color = vec3(0.37, 0.28, 0.19);
uniform float front = -1000.0;  // how far along the wreck is (m)
uniform bool clod = false;

const vec3 GRAIN_MEAN = vec3(0.150, 0.104, 0.059);  // the scan's own colour

varying vec2 at;
varying float own;

void vertex() {
	float s = clod ? INSTANCE_CUSTOM.x : UV.y;
	own = clod ? INSTANCE_CUSTOM.y : 0.5;
	float there = smoothstep(0.0, 5.0, front - s);
	if (clod) {
		VERTEX *= there;
		at = UV * 1.5 + INSTANCE_CUSTOM.zw * 9.0;
	} else {
		VERTEX.y -= 5.0 * (1.0 - there);
		at = UV;
	}
}

void fragment() {
	// The scan of stony earth twice, turned and larger the second time: it never shows its pattern.
	vec2 big = vec2(at.x * 0.8 - at.y * 0.6, at.x * 0.6 + at.y * 0.8) * 0.083 + 0.37;
	vec3 g = texture(grain, at * 0.29).rgb / GRAIN_MEAN * mix(vec3(1.0), texture(grain, big).rgb / GRAIN_MEAN, 0.6);
	float fine = fire_noise(at * 1.3) * 0.6 + fire_noise(at * 4.1) * 0.4;
	float scraped = clod ? 0.0 : COLOR.g * (0.5 + 0.5 * fire_noise(vec2(at.x * 5.0, at.y * 0.22)));  // the hull has smeared the bottom, lengthwise
	vec3 c = soil * mix(vec3(dot(g, vec3(0.333))), g, 0.35) * (0.62 + 0.70 * fine) * mix(0.80, 1.20, own);
	c = mix(c, soil * vec3(0.52, 0.48, 0.46), 0.65 * COLOR.g * (clod ? 0.0 : 1.0));  // deeper earth is damp
	c *= 1.0 - 0.25 * scraped;
	ALBEDO = c;
	ROUGHNESS = mix(0.96, 0.70, scraped * 0.7);
	SPECULAR = mix(0.12, 0.35, scraped);
	NORMAL_MAP = texture(grain_normal, at * 0.29).rgb;
	NORMAL_MAP_DEPTH = 1.4;
	AO = clod ? 1.0 : COLOR.b;
	AO_LIGHT_AFFECT = 0.3;
}
