shader_type spatial;
// Charpy, layer 8: a puff of a damaged vehicle's smoke (VehicleSmoke). A particle billboard, lit like a
// cloud: its normal is the sky's vertical (sky_up), never the camera's way, so its shade follows the day
// and the night but not where the player looks from (a billboard's own normal faces the camera: from above
// the sun lit it, from the side it stood against the light).
// Each puff faces the camera as the lava's edge smoke does (lava_edge_smoke.gdshader): the engine's own
// view-space origin of the puff is kept (exact, however far out the planet is) and only its turn is replaced.
// Rebuilding the billboard from MODEL_MATRIX's world origin works in float: kilometres off out there.
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_lambert_wrap, specular_disabled;

// Smoke colour and opacity (grey while damaged, black for a wreck).
uniform vec4 albedo : source_color = vec4(0.55, 0.55, 0.55, 0.45);
// The puff's soft round shape (white, alpha fading to the edge).
uniform sampler2D puff : source_color, filter_linear;
// The sky's vertical, world frame (unit): the light falls on the smoke as on a cloud's top.
uniform vec3 sky_up = vec3(0.0, 1.0, 0.0);

void vertex() {
	vec3 size = vec3(length(MODELVIEW_MATRIX[0].xyz), length(MODELVIEW_MATRIX[1].xyz),
			length(MODELVIEW_MATRIX[2].xyz));
	MODELVIEW_MATRIX = mat4(vec4(size.x, 0.0, 0.0, 0.0), vec4(0.0, size.y, 0.0, 0.0),
			vec4(0.0, 0.0, size.z, 0.0), MODELVIEW_MATRIX[3]);
	MODELVIEW_NORMAL_MATRIX = mat3(1.0);
}

void fragment() {
	vec4 shape = texture(puff, UV);
	ALBEDO = albedo.rgb * COLOR.rgb;
	ALPHA = albedo.a * COLOR.a * shape.a;
	NORMAL = normalize(mat3(VIEW_MATRIX) * sky_up);
	ROUGHNESS = 1.0;
}
