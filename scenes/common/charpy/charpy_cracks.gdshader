// Charpy, layer 5 (light failures): a cracked window. A second pass (next_pass) over a glass surface,
// transparent but on the cracks: jagged lines radiating from the dent's centre and a few broken rings
// around it, reaching past the dent (glass cracks further than metal bends). Deeper dents crack more.
// Same dents, same outline as the scrape (CharpyDents, scenes/common/charpy/charpy_dents.gd).
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Per dent: centre (m, object frame) and radius across (m) in w.
uniform vec4 dent_at[16];
// Per dent: the way the metal was pushed (unit vector) and the dent's depth (m) in w.
uniform vec4 dent_push[16];
// Per dent: its long axis (unit vector across the push) and its aspect (length over width) in w.
uniform vec4 dent_axis[16];
// Per dent: the phases (rad) of its outline's waves (here: where its cracks run).
uniform vec4 dent_phase[16];
uniform int dent_count = 0;
// The mesh's vertices to the object frame.
uniform mat4 mesh_to_frame;
// Colour of the cracks (light catching the broken edges).
uniform vec3 crack_colour : source_color = vec3(0.86, 0.88, 0.9);
// Dent depth (m) under which the glass holds, and from which the cracks are whole.
uniform float crack_from_depth = 0.01;
uniform float full_depth = 0.05;
// How far the cracks reach, in dent radii.
uniform float reach = 1.6;
// Width of a crack line (m).
uniform float line_width = 0.0025;

varying vec3 v_frame;

float hash1(float n) {
	return fract(sin(n) * 43758.5453);
}

float value_noise1(float x) {
	float i = floor(x);
	float f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(hash1(i), hash1(i + 1.0), f);
}

void vertex() {
	VERTEX += NORMAL * 0.0008; // just above the glass
	v_frame = CUSTOM1.w > 0.5 ? CUSTOM1.xyz : (mesh_to_frame * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float crack = 0.0;
	for (int i = 0; i < 16; i++) {
		if (i >= dent_count) {
			break;
		}
		float depth = dent_push[i].w;
		if (depth < crack_from_depth) {
			continue;
		}
		vec3 r = v_frame - dent_at[i].xyz;
		vec3 push = dent_push[i].xyz;
		float radius = max(dent_at[i].w, 0.01);
		if (abs(dot(r, push)) >= 0.8 * radius) {
			continue;
		}
		vec3 e = dent_axis[i].xyz;
		vec3 f = cross(push, e);
		vec2 p = vec2(dot(r, e), dot(r, f));
		float dist = length(p);
		float far = radius * reach;
		if (dist >= far) {
			continue;
		}
		float severity = smoothstep(crack_from_depth, full_depth, depth);
		vec3 ph = dent_phase[i].xyz;
		float theta = atan(p.y, p.x);
		// Radial cracks: 9 rays at jittered angles, each wandering a little as it runs out, each its own
		// length.
		float lines = 0.0;
		for (int k = 0; k < 9; k++) {
			float fk = float(k);
			float angle = (fk + 0.6 * hash1(fk + ph.x)) / 9.0 * TAU
					+ 0.25 * (value_noise1(dist * 9.0 + fk * 7.1 + ph.y) - 0.5);
			float run = far * (0.45 + 0.55 * hash1(fk * 3.7 + ph.z)) * (0.5 + 0.5 * severity);
			float off = abs(sin(theta - angle)) * dist; // distance to the ray (m)
			float on_ray = cos(theta - angle) > 0.0 ? 1.0 : 0.0;
			float line = (1.0 - smoothstep(line_width * 0.5, line_width, off)) * on_ray
					* (1.0 - smoothstep(run * 0.8, run, dist));
			lines = max(lines, line);
		}
		// Broken rings: three, each drawn only over part of its turn.
		for (int k = 1; k <= 3; k++) {
			float ring = radius * 0.3 * float(k) * (1.0 + 0.15 * (value_noise1(theta * 3.0 + float(k) + ph.x) - 0.5));
			float arc = step(0.45, value_noise1(theta * 2.5 + float(k) * 5.3 + ph.y));
			float line = (1.0 - smoothstep(line_width * 0.5, line_width, abs(dist - ring))) * arc
					* step(ring, far * (0.4 + 0.6 * severity));
			lines = max(lines, line);
		}
		crack = max(crack, lines * severity);
	}
	if (crack < 0.01) {
		discard;
	}
	ALBEDO = crack_colour;
	ROUGHNESS = 0.25;
	SPECULAR = 0.8;
	ALPHA = crack * 0.85;
}
