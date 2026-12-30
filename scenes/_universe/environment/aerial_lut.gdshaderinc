// Reading the aerial pass's table (aerial_perspective_lut.gdshader, filled by AtmosphereRenderer): the air between
// the eye and a distance along a pixel's ray. Shared by the aerial pass (aerial_perspective.gdshader) and by what
// is drawn after it and must add the same air itself (the level sea's transparent techniques, sea_refraction and
// sea_coverage: AtmosphereRenderer.share_aerial hands them these uniforms every frame), so the two cannot disagree.

// The march of the air, precomputed for the frame in a grid on the camera: out to aerial_lut_distance a pixel reads
// it, past it the pixel marches as before. 0 = no table, every pixel marches (debug_no_aerial_lut). The grid's
// shape is the table's.
uniform sampler2D aerial_lut : filter_linear, repeat_disable;
uniform float aerial_lut_distance = 0.0;
uniform ivec2 lut_tiles = ivec2(32, 18);
uniform int lut_slices = 32;


// One band of the table (0 in-scattered light, 1 transmittance) at [slice], where the pixel is. The cell
// is clamped inside its slice: the filter must not reach into the next one, a whole other distance.
vec3 aerial_lut_read(vec2 screen_uv, int slice, int band) {
	vec2 cell = clamp(screen_uv * vec2(lut_tiles), vec2(0.5), vec2(lut_tiles) - 0.5);
	vec2 size = vec2(float(lut_tiles.x * lut_slices), float(lut_tiles.y * 2));
	vec2 at = vec2(float(slice * lut_tiles.x), float(band * lut_tiles.y)) + cell;
	return textureLod(aerial_lut, at / size, 0.0).rgb;
}


// The air between the eye and [distance] along the pixel's ray, from the table: between the two slices
// around it (slice s ends at aerial_lut_distance * ((s + 1) / lut_slices)^2), the eye before the first.
void aerial_lut_at(vec2 screen_uv, float distance, out vec3 air, out vec3 transmittance) {
	float f = sqrt(distance / aerial_lut_distance) * float(lut_slices) - 1.0;
	int s0 = int(floor(f));
	float w = f - floor(f);
	vec3 air0 = vec3(0.0);
	vec3 t0 = vec3(1.0);
	if (s0 >= 0) {
		air0 = aerial_lut_read(screen_uv, s0, 0);
		t0 = aerial_lut_read(screen_uv, s0, 1);
	}
	int s1 = min(s0 + 1, lut_slices - 1);
	air = mix(air0, aerial_lut_read(screen_uv, s1, 0), w);
	transmittance = mix(t0, aerial_lut_read(screen_uv, s1, 1), w);
}
