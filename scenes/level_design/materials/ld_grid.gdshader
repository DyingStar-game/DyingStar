shader_type spatial;
// The level designers' whitebox: the station's metre grid, triplanar on the volume's OWN coordinates
// (never world ones: the sandbox stands at 1.5e11 m, far past float32), shifted by `grid_offset` so that
// the lines of neighbouring volumes meet, and tinted per volume (`tint`). One material per palette colour:
// the grid offset differs per mesh (an instance uniform), the colour per material (LdGeometry keeps one
// material per palette colour: an instance uniform for the colour came back the same on every volume).
//
// Each projection is mirrored by the side of its face, so the "1×1m" printed in the cells reads the right
// way on all six faces, as on the floor (StandardMaterial3D's triplanar does the same).

uniform sampler2D grid_texture : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
// How shiny the whitebox is: matte, like the floor — in open space there is nothing for a metal to mirror,
// and a metallic face only went black.
uniform float roughness_value : hint_range(0.0, 1.0) = 0.8;
// How much the grid's dark cells take the volume's colour (0 = only the lines, 1 = flat colour).
uniform float tint_body : hint_range(0.0, 1.0) = 0.62;
// How sharply the three projections hand over at a bevel (higher = crisper seams).
uniform float blend_sharpness : hint_range(1.0, 16.0) = 6.0;
// The mesh's position on the plan's grid, modulo one metre (set per mesh by LdGeometry).
instance uniform vec3 grid_offset = vec3(0.0);
// The volume's colour (LdPalette), one material per colour (LdGeometry.grid_material).
uniform vec4 tint : source_color = vec4(1.0);
// The bare grid (palette index 0): the texture as it is, the floor's own look, instead of a colour.
uniform bool bare = false;

varying vec3 grid_pos;
varying vec3 grid_normal;

void vertex() {
	grid_pos = VERTEX + grid_offset;
	grid_normal = NORMAL;
}

void fragment() {
	vec3 n = normalize(grid_normal);
	vec3 w = pow(abs(n), vec3(blend_sharpness));
	w /= max(w.x + w.y + w.z, 1e-5);
	// u along the face, read from the outside; v downwards (a texture's rows go down).
	vec2 uv_x = vec2(-grid_pos.z * sign(n.x), -grid_pos.y);
	vec2 uv_y = vec2(grid_pos.x, grid_pos.z * sign(n.y));
	vec2 uv_z = vec2(grid_pos.x * sign(n.z), -grid_pos.y);
	vec3 grid = texture(grid_texture, uv_x).rgb * w.x + texture(grid_texture, uv_y).rgb * w.y
			+ texture(grid_texture, uv_z).rgb * w.z;
	// The cells take the colour, the lines stay brighter: a tinted volume reads as its colour, grid and all.
	float lines = clamp(dot(grid, vec3(0.3333)) * 1.6, 0.0, 1.0);
	ALBEDO = bare ? grid : tint.rgb * mix(tint_body, 1.0, lines);
	ROUGHNESS = roughness_value;
	METALLIC = 0.0;
}
