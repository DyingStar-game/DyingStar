shader_type spatial;
render_mode cull_disabled, depth_draw_never;
#include "res://assets/_universe/environment/terrain/viscous_lava_field.gdshaderinc"
#include "res://assets/_universe/environment/terrain/viscous_lava_appearance.gdshaderinc"
uniform mat4 patch_from_view;
uniform bool debug_field = false;
// Where the field's mesh draws the lava (the crater's lake, see mesh_rows), this overlay only paints the ground
// that rises above the lava's surface and hides the mesh. Painted under the visible lake too, it showed through
// the fade's holes a little lower: a second skin. Ground within this margin (m) under the surface still takes it,
// so the two never leave a gap. Everywhere else (the flanks) the overlay alone draws the lava.
uniform float overlay_under_surface_m = 0.1;
void vertex() {
	vec4 view = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	view.xyz += normalize(-view.xyz) * 0.02;
	POSITION = PROJECTION_MATRIX * view;
}
void fragment() {
	vec3 point = (patch_from_view * vec4(VERTEX, 1.0)).xyz;
	vec2 metres = point.xz;
	vec2 extent = (1.0 / grid_texel - vec2(1.0)) * cell_m;
	if (!debug_field) {
		if (polar_geometry) { if (length(metres) > field_radius) { discard; } }
		else if (any(lessThan(metres, vec2(0.0))) || any(greaterThan(metres, extent))) { discard; }
	}
	vec2 uv = field_coordinates(metres);
	vec4 state = state_at(uv);
	// No lava under this terrain pixel: out before the phase and the fade are read (most of a chunk's pixels).
	if (!debug_field && (abs(point.y - state.a) > 8192.0 || state.r < 0.003
			|| (mesh_draws(uv) && point.y < state.a + state.r - overlay_under_surface_m))) { discard; }
	vec4 phase = phase_at(uv);
	float cover = lava_cover(metres, phase.b);
	if (!debug_field && lava_dissolved(metres, cover)) { discard; }
	vec3 albedo;
	vec3 emission;
	float roughness;
	vec3 normal_map;
	vec3 detail_normal;
	float detail;
	float view_m = length(VERTEX);
	vec4 look = warped_state(metres, state, view_m);
	vec2 velocity = detail_fade(view_m) > 0.0 ? flow_velocity(uv) : vec2(0.0);
	lava_appearance(metres, phase.rg, look.g, look.b, view_m, velocity, TIME, albedo, emission, roughness, normal_map,
		detail_normal, detail);
	lava_weathered(metres, cover, look.g, albedo, roughness);
	ALBEDO = albedo; EMISSION = emission; ROUGHNESS = roughness;
	vec3 far_normal = godot_normal_map(normal_map, NORMAL, TANGENT, BINORMAL);
	// patch_from_view is rigid: its transpose takes the patch's +x back to view space.
	vec3 patch_x = transpose(mat3(patch_from_view)) * vec3(1.0, 0.0, 0.0);
	NORMAL = normalize(mix(far_normal, detail_view_normal(detail_normal, NORMAL, patch_x), detail));
	if (debug_field) { ALBEDO = vec3(fract(metres.x / 512.0), fract(metres.y / 1024.0), 0.2); EMISSION = ALBEDO; }
}
