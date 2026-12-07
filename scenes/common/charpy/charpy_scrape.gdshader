// Charpy, layer 4 (look): paint scraped off a dented metal surface. A second pass (next_pass) drawn over
// the surface's own material, transparent everywhere but where the paint came off: at the centre of a dent
// (the metal that was hit) and at its rim (where it stretched and the paint cracked). Bare steel there,
// ringed by a dark band of primer, with ragged edges and streaks from a noise.
// The dents come from CharpyDents (scenes/common/charpy/charpy_dents.gd), in the frame of the dented object.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, diffuse_burley, specular_schlick_ggx;

// Per dent: centre (m, object frame) and radius (m) in w.
uniform vec4 dent_at[16];
// Per dent: the way the metal was pushed (unit vector) and the dent's depth (m) in w.
uniform vec4 dent_push[16];
uniform int dent_count = 0;
// The mesh's vertices to the object frame.
uniform mat4 mesh_to_frame;
// Bare steel where the paint is gone.
uniform vec3 bare_metal : source_color = vec3(0.58, 0.59, 0.61);
// The band at the edge of the scrape (primer, crushed paint).
uniform vec3 primer : source_color = vec3(0.16, 0.16, 0.15);
// Dent depth (m) from which the scrape is whole: shallower dents scrape less.
uniform float full_depth = 0.06;
// Overall amount of scraping: 0 none, 1 as designed, 2 twice as much.
uniform float scrape_amount : hint_range(0.0, 2.0) = 1.0;

varying vec3 v_frame;

float hash3(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float value_noise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash3(i + vec3(0, 0, 0)), hash3(i + vec3(1, 0, 0)), f.x),
				mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x),
				mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void vertex() {
	VERTEX += NORMAL * 0.0008; // just above the surface: no fight with the base pass
	v_frame = (mesh_to_frame * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float scrape = 0.0;
	for (int i = 0; i < 16; i++) {
		if (i >= dent_count) {
			break;
		}
		vec3 r = v_frame - dent_at[i].xyz;
		vec3 push = dent_push[i].xyz;
		float radius = max(dent_at[i].w, 0.01);
		float along = dot(r, push);
		float s = length(r - push * along) / radius;
		if (s >= 1.15 || abs(along) >= 0.8 * radius) {
			continue;
		}
		float severity = clamp(dent_push[i].w / full_depth, 0.0, 1.0);
		float core = 1.0 - smoothstep(0.0, 0.5, s);
		float rim = smoothstep(0.6, 0.85, s) * (1.0 - smoothstep(0.95, 1.12, s));
		scrape = max(scrape, (core * 0.9 + rim * 0.75) * severity);
	}
	// Streaks (long across, thin up the object) over a fine grain: ragged, scratched edges.
	float grain = 0.6 * value_noise(v_frame * vec3(5.0, 38.0, 5.0)) + 0.4 * value_noise(v_frame * 70.0);
	float chip = scrape * scrape_amount + (grain - 0.5) * 0.7;
	float metal = smoothstep(0.42, 0.5, chip);
	float edge = smoothstep(0.3, 0.42, chip) * (1.0 - metal);
	float alpha = max(metal, edge * 0.85);
	if (alpha < 0.01) {
		discard;
	}
	ALBEDO = mix(primer, bare_metal * (0.85 + 0.3 * grain), metal);
	METALLIC = 0.9 * metal;
	ROUGHNESS = mix(0.75, 0.3 + 0.3 * grain, metal);
	ALPHA = alpha;
}
