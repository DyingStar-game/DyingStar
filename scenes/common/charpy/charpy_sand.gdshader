// Charpy, layer 10 (look): what the wind's sand did to a surface left out in a storm. An overlay pass
// (material_overlay) drawn over every surface of a mesh: a pale matte haze where the sand dulled the paint
// and frosted the glass, and pits where it bit through to the metal. Strongest on the side the sand came
// from (sand_from), a little everywhere (the sand swirls), and only past a few percent of wear.
// The amount and the side come from CharpySandView (scenes/common/charpy/charpy_sand_view.gd), in the frame
// of the worn object.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, diffuse_burley, specular_schlick_ggx;

// How far the sand wore the object, 0..1.
uniform float sand_amount : hint_range(0.0, 1.0) = 0.0;
// The side the sand came from (unit vector, object frame).
uniform vec3 sand_from = vec3(0.0, 0.0, -1.0);
// The mesh's vertices to the object frame.
uniform mat4 mesh_to_frame;
// The dulled, dusty finish the sand leaves.
uniform vec3 haze_colour : source_color = vec3(0.72, 0.66, 0.58);
// How much the haze covers at full wear on the windward side (0 none, 1 hides the surface).
uniform float haze_opacity : hint_range(0.0, 1.0) = 0.55;
// The metal under the paint, where the sand pitted through.
uniform vec3 bare_metal : source_color = vec3(0.5, 0.5, 0.52);
// Share of the sand that reaches the sides facing away from it (swirl).
uniform float leeward_share : hint_range(0.0, 1.0) = 0.2;

varying vec3 v_frame;
varying vec3 v_normal;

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
	VERTEX += NORMAL * 0.0006; // just above the surface (and under a scrape pass)
	v_frame = (mesh_to_frame * vec4(VERTEX, 1.0)).xyz;
	v_normal = normalize(mat3(mesh_to_frame) * NORMAL);
}

void fragment() {
	float facing = clamp(dot(normalize(v_normal), normalize(sand_from)), 0.0, 1.0);
	float exposure = sand_amount * mix(leeward_share, 1.0, facing);
	if (exposure < 0.01) {
		discard;
	}
	// The haze: patchy, a coarse noise breaking it up so it reads as wear, not paint.
	float blotch = 0.65 + 0.35 * value_noise(v_frame * 3.0);
	// Seen from the first percents: a matte veil that is clear at 10 %, full at 40 %.
	float haze = smoothstep(0.0, 0.4, sqrt(exposure) * 0.63) * haze_opacity * blotch;
	// The pits: a fine speckle that grows with the wear, bare metal where it bit through.
	float speck = value_noise(v_frame * 140.0) * 0.7 + value_noise(v_frame * 37.0) * 0.3;
	float pit = smoothstep(1.0 - 0.45 * exposure, 1.02 - 0.45 * exposure, speck) * step(0.05, exposure);
	float alpha = max(haze, pit);
	if (alpha < 0.01) {
		discard;
	}
	ALBEDO = mix(haze_colour, bare_metal, pit / max(alpha, 1e-3));
	METALLIC = 0.6 * pit;
	ROUGHNESS = mix(0.95, 0.5, pit);
	ALPHA = alpha;
}
