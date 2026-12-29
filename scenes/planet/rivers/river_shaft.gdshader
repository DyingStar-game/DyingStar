shader_type spatial;
// The sun in the spray behind a fall (RiverWater): beams that come in by the cave's mouth between the threads of the falling water, down to the floor.
// The node stands in the cave's frame (river_cave_light.gdshaderinc). Per vertex: VERTEX.xy where the beam crosses the mouth (shares of it), UV
// (across the beam -1..1, along it 0..1), UV2 (a number of its own, how wide it is, m).
render_mode blend_add, depth_draw_never, cull_disabled, ambient_light_disabled;

uniform float spray_time = 0.0;
uniform sampler2D spray_noise : repeat_enable, filter_linear_mipmap;
uniform sampler2D spray_depth : hint_depth_texture, filter_nearest, repeat_disable;
#include "res://scenes/planet/rivers/river_cave_light.gdshaderinc"

// The way to the sun, in the cave's frame.
uniform vec3 sun_way = vec3(0.0, 1.0, 0.0);
uniform float haze : hint_range(0.0, 0.2) = 0.085;

varying float shine;
varying float gone;   // m along the beam from the water
varying vec2 rides;

void vertex() {
	vec3 l = normalize(sun_way);
	shine = 0.0;
	if (l.z > -0.12 || l.y < 0.05 || cave_mouth.x <= 0.0) {
		POSITION = vec4(0.0, 0.0, 2.0, 1.0);
	} else {
		vec3 by = vec3(VERTEX.xy * cave_mouth, 0.0);
		float first = water_out / l.z, last = min(by.y / l.y, 30.0);   // back to the water, on to the floor
		gone = (last - first) * UV.y;
		vec3 at = by - l * (first + gone);
		vec3 eye = (inverse(MODELVIEW_MATRIX) * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
		vec3 side = cross(l, eye - at);
		// Looked at along its own way a beam is no more than its own width.
		at += side / max(length(side), 1e-3) * (UV2.y * UV.x * (1.0 + 0.02 * gone));
		vec3 w = by - l * first;
		shine = between_threads(w.xy, 0.15) * mix(0.5, 1.0, UV2.x);
		shine *= smoothstep(0.12, 0.35, -l.z) * (1.0 - smoothstep(0.90, 1.0, length(VERTEX.xy)));
		rides = vec2(UV2.x * 7.0, UV2.x * 3.0);
		VERTEX = at;
		POSITION = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(at, 1.0);
	}
}

void fragment() {
	float dist = length(VERTEX);
	vec4 p = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, max(texture(spray_depth, SCREEN_UV).r, 1e-7), 1.0);
	float soft = clamp((length(p.xyz / p.w) - dist) / 0.8, 0.0, 1.0);
	float body = exp(-4.5 * UV.x * UV.x) - 0.011;
	// The spray drifts through it.
	float drift = 0.55 + 0.9 * texture(spray_noise, vec2(rides.x + UV.x * 0.05 + spray_time * 0.010, rides.y + gone / 34.0 - spray_time * 0.016)).r;
	float a = shine * body * soft * drift * exp(-gone / 13.0) * smoothstep(0.0, 4.0, gone) * smoothstep(0.4, 3.0, dist);
	ALBEDO = vec3(max(a, 0.0) * haze);
	ALPHA = 1.0;
	NORMAL = VIEW;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}

void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		// Water in the air throws the light forward: brightest towards the sun.
		float to = max(dot(-VIEW, LIGHT), 0.0);
		DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * (0.55 + 1.9 * pow(to, 5.0));
	}
}
