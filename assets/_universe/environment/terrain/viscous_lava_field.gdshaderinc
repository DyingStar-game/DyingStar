uniform sampler2D state_previous : filter_linear, repeat_enable;
uniform sampler2D state_current : filter_linear, repeat_enable;
uniform sampler2D phase_previous : filter_linear, repeat_enable;
uniform sampler2D phase_current : filter_linear, repeat_enable;
uniform vec2 grid_texel;
uniform float cell_m = 1.5;
uniform float interpolation_alpha = 1.0;
uniform bool thermal_view = false;
uniform bool polar_geometry = false;
uniform int radial_count = 0;
uniform float radial_centres[256];
uniform float field_radius = 0.0;
// Rings of a polar field drawn by its mesh: the crater's lake, flat over a fine grid. Past them the ground overlay
// alone draws the lava, on the real terrain: on the flanks the field's cells are tens of metres wide, the ground
// they hold is smoothed, and a mesh on it floated a metre above the dips (its edge in the air) and sank under the
// bumps. -1: the mesh draws every cell (a Cartesian field, whose ground is the terrain's own).
uniform int mesh_rows = -1;
// Seconds between phase_previous and phase_current: their difference over it is the lava's velocity (m/s).
uniform float phase_step_s = 0.1;

vec2 bounded_uv(vec2 uv) {
	uv.x = polar_geometry ? fract(uv.x) : clamp(uv.x, grid_texel.x * 0.5, 1.0 - grid_texel.x * 0.5);
	uv.y = clamp(uv.y, grid_texel.y * 0.5, 1.0 - grid_texel.y * 0.5);
	return uv;
}
vec4 state_at(vec2 uv) {
	uv = bounded_uv(uv);
	return mix(textureLod(state_previous, uv, 0.0), textureLod(state_current, uv, 0.0), interpolation_alpha);
}
vec4 phase_at(vec2 uv) {
	uv = bounded_uv(uv);
	return mix(textureLod(phase_previous, uv, 0.0), textureLod(phase_current, uv, 0.0), interpolation_alpha);
}
// Velocity of the lava (m/s, along the patch's x and z), capped: a cell that just dried resets its phase.
vec2 flow_velocity(vec2 uv) {
	uv = bounded_uv(uv);
	vec2 v = (textureLod(phase_current, uv, 0.0).rg - textureLod(phase_previous, uv, 0.0).rg) / max(phase_step_s, 0.001);
	float speed = length(v);
	return speed > 6.0 ? v * (6.0 / speed) : v;
}
// Is the lava at field coordinates [uv] drawn by the field's mesh (see mesh_rows)?
bool mesh_draws(vec2 uv) {
	return mesh_rows < 0 || int(floor(bounded_uv(uv).y / grid_texel.y)) < mesh_rows;
}
float surface_at(vec2 uv) { vec4 s = state_at(uv); return s.a + s.r; }
vec2 field_coordinates(vec2 metres) {
	if (!polar_geometry) { return (metres / cell_m + vec2(0.5)) * grid_texel; }
	float radius = length(metres);
	int lo = 0;
	int hi = radial_count - 1;
	for (int n = 0; n < 8; n++) {
		if (lo < hi) {
			int mid = (lo + hi) / 2;
			if (radial_centres[mid] < radius) { lo = mid + 1; } else { hi = mid; }
		}
	}
	int lower = max(0, lo - 1);
	float f = clamp((radius - radial_centres[lower]) / max(0.001, radial_centres[lo] - radial_centres[lower]), 0.0, 1.0);
	return vec2(fract(atan(metres.y, metres.x) / 6.28318530718 + 1.0), (float(lower) + 0.5 + f) * grid_texel.y);
}
