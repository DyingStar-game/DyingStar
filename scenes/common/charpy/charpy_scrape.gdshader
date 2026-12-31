// Charpy, layer 4 (look): paint scraped off a dented metal surface. A second pass (next_pass) drawn over
// the surface's own material, transparent everywhere but where the paint came off.
// - Where the metal was hit: the dent's middle loses its paint in streaks along the dent's long axis (the
//   contact's long side, or the way it scraped), ragged by a noise.
// - Where it folded: only a few flakes on the dent's edge, never a whole ring.
// Bare steel there, edged with primer, the whole of it inside a soft scuff (dulled, grimy paint) fading out
// into the untouched paint around, so the scrape melts into the body instead of being cut out. Deeper dents
// scrape more. The outline is the dent's
// own (ellipse and waves, the same formula as CharpyDents.displace), so the scrape follows the dent.
// The dents come from CharpyDents (scenes/common/charpy/charpy_dents.gd), in the frame of the dented object.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, diffuse_burley, specular_schlick_ggx;

// Per dent: centre (m, object frame) and radius across (m) in w.
uniform vec4 dent_at[16];
// Per dent: the way the metal was pushed (unit vector) and the dent's depth (m) in w.
uniform vec4 dent_push[16];
// Per dent: its long axis (unit vector across the push) and its aspect (length over width) in w.
uniform vec4 dent_axis[16];
// Per dent: the phases (rad) of its outline's waves.
uniform vec4 dent_phase[16];
uniform int dent_count = 0;
// The mesh's vertices to the object frame.
uniform mat4 mesh_to_frame;
// Bare steel where the paint is gone.
uniform vec3 bare_metal : source_color = vec3(0.47, 0.48, 0.5);
// The band at the edge of the scrape (primer, crushed paint).
uniform vec3 primer : source_color = vec3(0.26, 0.25, 0.23);
// The scuff around the scrape: rubbed, grimy paint, laid thinly over the body's own colour.
uniform vec3 scuff_colour : source_color = vec3(0.1, 0.095, 0.09);
// How strongly the scuff covers the paint at its densest (0 none, 1 hides the paint).
uniform float scuff_opacity : hint_range(0.0, 1.0) = 0.32;
// Dent depth (m) from which the scrape is whole: shallower dents scrape less.
uniform float full_depth = 0.06;
// Overall amount of scraping: 0 none, 1 as designed, 2 twice as much.
uniform float scrape_amount : hint_range(0.0, 2.0) = 1.0;
// Share of the dent's edge that flakes (0 none, 1 a whole ring).
uniform float edge_flakes : hint_range(0.0, 1.0) = 0.3;
// How far the outline's waves move it, as CharpyDents.WARP.
const float WARP = 0.22;

varying vec3 v_frame;
// A frame bent by a blow (CharpyMetalNative): how strained the metal is, how sharp its crease, how far it was pulled.
varying vec3 v_marks;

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
	v_frame = CUSTOM1.w > 0.5 ? CUSTOM1.xyz : (mesh_to_frame * vec4(VERTEX, 1.0)).xyz;
	v_marks = CUSTOM0.xyz;
}

void fragment() {
	float scrape = 0.0;
	float scuff = 0.0;
	for (int i = 0; i < 16; i++) {
		if (i >= dent_count) {
			break;
		}
		vec3 r = v_frame - dent_at[i].xyz;
		vec3 push = dent_push[i].xyz;
		float radius = max(dent_at[i].w, 0.01);
		if (abs(dot(r, push)) >= 0.8 * radius) {
			continue;
		}
		vec3 e = dent_axis[i].xyz;
		vec3 f = cross(push, e);
		float aspect = max(dent_axis[i].w, 1.0);
		float u1 = dot(r, e) / (radius * aspect);
		float u2 = dot(r, f) / radius;
		float s0 = length(vec2(u1, u2));
		if (s0 >= 1.0 + WARP) {
			continue;
		}
		vec3 ph = dent_phase[i].xyz;
		float theta = atan(u2, u1);
		float wave = WARP * (0.5 * sin(3.0 * theta + ph.x) + 0.3 * sin(5.0 * theta + ph.y)
				+ 0.2 * sin(7.0 * theta + ph.z));
		float s = s0 / (1.0 + wave);
		float severity = clamp(dent_push[i].w / full_depth, 0.0, 1.0);
		// The middle: streaks along the long axis (long along e, thin across it).
		// Every noise reads the metal's own position (v_frame), not the dent's: a dent that grows or merges
		// keeps the marks already on the paint where they were.
		float streak = value_noise(vec3(dot(v_frame, e) * 2.5, dot(v_frame, f) * 40.0, 0.0));
		float core = (1.0 - smoothstep(0.15, 0.65, s)) * (0.45 + 0.75 * streak);
		// The edge: a few flakes, where a coarse noise allows.
		float band = smoothstep(0.7, 0.85, s) * (1.0 - smoothstep(0.95, 1.05, s));
		float flake = smoothstep(1.0 - edge_flakes, 1.0 - edge_flakes + 0.08,
				value_noise(v_frame * 9.0));
		scrape = max(scrape, max(core, band * flake * 0.9) * severity);
		// The scuff: dense in the middle, gone a little past the dent's edge, broken up by a coarse noise.
		float rub = 0.55 + 0.45 * value_noise(v_frame * 4.0 + 17.0);
		scuff = max(scuff, (1.0 - smoothstep(0.35, 1.15, s)) * rub * sqrt(severity));
	}
	// Crushed metal: the paint cracks along the creases, flakes where the sheet was pulled, and is grimy all over.
	if (v_marks.x > 0.02) {
		float crack = smoothstep(0.35, 0.9, v_marks.y) * smoothstep(0.06, 0.5, v_marks.x) * 0.9;
		float pulled = smoothstep(0.35, 0.85, v_marks.z);
		scrape = max(scrape, max(crack, pulled) * (0.25 + 0.95 * value_noise(v_frame * 21.0)));
		scuff = max(scuff, smoothstep(0.04, 0.5, v_marks.x) * (0.45 + 0.55 * value_noise(v_frame * 5.0 + 9.0)));
	}
	if (scrape <= 0.0 && scuff <= 0.0) {
		discard;
	}
	// A fine grain on top: ragged, scratched edges.
	float grain = 0.6 * value_noise(v_frame * vec3(5.0, 38.0, 5.0)) + 0.4 * value_noise(v_frame * 70.0);
	float chip = scrape * scrape_amount + (grain - 0.5) * 0.6;
	float metal = smoothstep(0.4, 0.6, chip);
	float edge = smoothstep(0.22, 0.45, chip) * (1.0 - metal);
	float haze = scuff * scuff_opacity * (0.75 + 0.5 * grain);
	float alpha = max(metal, max(edge * 0.6, haze));
	if (alpha < 0.01) {
		discard;
	}
	vec3 colour = mix(scuff_colour, primer, clamp(edge * 0.6 / max(alpha, 1e-3), 0.0, 1.0));
	ALBEDO = mix(colour, bare_metal * (0.85 + 0.3 * grain), metal);
	METALLIC = 0.75 * metal;
	ROUGHNESS = mix(0.85, 0.42 + 0.3 * grain, metal);
	ALPHA = alpha;
}
