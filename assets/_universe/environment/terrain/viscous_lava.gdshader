shader_type spatial;
render_mode cull_disabled;
#include "res://assets/_universe/environment/terrain/viscous_lava_field.gdshaderinc"
#include "res://assets/_universe/environment/terrain/viscous_lava_appearance.gdshaderinc"
varying vec2 field_uv;
void vertex() {
	field_uv = UV2;
	VERTEX.y = surface_at(UV2) + 0.015;
	float dx = surface_at(UV2 + vec2(grid_texel.x, 0.0)) - surface_at(UV2 - vec2(grid_texel.x, 0.0));
	float dz = surface_at(UV2 + vec2(0.0, grid_texel.y)) - surface_at(UV2 - vec2(0.0, grid_texel.y));
	if (polar_geometry) {
		int row = clamp(int(round(UV2.y / grid_texel.y - 0.5)), 0, radial_count - 1);
		float radial_distance = max(1.0, radial_centres[min(row + 1, radial_count - 1)] - radial_centres[max(0, row - 1)]);
		float radius = max(length(UV), radial_centres[0]);
		vec2 radial = vec2(cos(UV2.x * 6.28318530718), sin(UV2.x * 6.28318530718));
		vec2 grad = radial * (dz / radial_distance) + vec2(-radial.y, radial.x) * (dx / max(1.0, 2.0 * radius * 6.28318530718 * grid_texel.x));
		NORMAL = normalize(vec3(-grad.x, 1.0, -grad.y));
	} else { NORMAL = normalize(vec3(-dx, 2.0 * cell_m, -dz)); }
}
void fragment() {
	vec4 state = state_at(field_uv);
	// No lava, or lava the ground overlay draws (past mesh_rows): out before the phase and the fade are read.
	if (state.r < 0.003 || !mesh_draws(field_uv)) { discard; }
	vec4 phase = phase_at(field_uv);
	float cover = lava_cover(UV, phase.b);
	if (lava_dissolved(UV, cover)) { discard; }
	vec3 albedo;
	vec3 emission;
	float roughness;
	vec3 normal_map;
	vec3 detail_normal;
	float detail;
	float view_m = length(VERTEX);
	vec4 look = warped_state(UV, state, view_m);
	vec2 velocity = detail_fade(view_m) > 0.0 ? flow_velocity(field_uv) : vec2(0.0);
	lava_appearance(UV, phase.rg, look.g, look.b, view_m, velocity, TIME, albedo, emission, roughness, normal_map,
		detail_normal, detail);
	lava_weathered(UV, cover, look.g, albedo, roughness);
	ALBEDO = albedo; EMISSION = emission; ROUGHNESS = roughness;
	vec3 far_normal = godot_normal_map(normal_map, NORMAL, TANGENT, BINORMAL);
	vec3 patch_x = (VIEW_MATRIX * MODEL_MATRIX * vec4(1.0, 0.0, 0.0, 0.0)).xyz;
	NORMAL = normalize(mix(far_normal, detail_view_normal(detail_normal, NORMAL, patch_x), detail));
}
