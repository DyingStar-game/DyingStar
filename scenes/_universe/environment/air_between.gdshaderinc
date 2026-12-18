// The air and the wind's dust between the eye and a point: what they scatter in, what they let through.
//
// The aerial pass (aerial_perspective.gdshader) lays them over everything opaque, by its depth. A
// transparent effect is drawn after that pass and writes no depth (the volcano's smoke, the dust walls and
// devils, hair): the pass saw the ground behind it, so it showed crisp and bright through a storm that hid
// the volcano itself. Such an effect calls air_between() at its own distance and composites like the pass:
//     colour_premultiplied * transmittance + alpha * light.
// The uniforms are the aerial pass's own, copied by AtmosphereRenderer.share_air (one set, one truth).
// The dust sea is not in here: its uniforms clash with dust_sea_light.gdshaderinc, which every effect drawn
// in the sea already uses (sea_fog) step by step.
//
// Needs, before it: atmosphere_common.gdshaderinc, weather_common.gdshaderinc, dust_layer.gdshaderinc.

// The march of the air, precomputed for the frame in a grid on the camera (aerial_perspective_lut.gdshader,
// filled by AtmosphereRenderer): out to aerial_lut_distance a pixel reads it, past it the pixel marches as
// before. 0 = no table, every pixel marches (debug_no_aerial_lut). The grid's shape is the table's.
uniform sampler2D aerial_lut : filter_linear, repeat_disable;
uniform float aerial_lut_distance = 0.0;
uniform ivec2 lut_tiles = ivec2(32, 18);
uniform int lut_slices = 32;
// VR (AtmosphereRenderer in XRMode): the table is laid on the HEAD's frustum, wide enough for both eyes,
// and each eye reads it by its pixel's direction, not by its screen position, which is the eye's own.
// lut_tan and lut_view_basis are the table's (aerial_perspective_lut.gdshader). Off on a flat screen.
uniform bool lut_by_direction = false;
uniform vec2 lut_tan = vec2(1.0);
uniform mat3 lut_view_basis = mat3(1.0);
// Share of the sky over the camera (AtmosphereRenderer.set_underground): 1 in the open, 0 down a mine. The light
// the air scatters in (and the wind's dust) is the sun's and the sky's: none reaches the bottom of a shaft, where it
// would light the far end of the shaft like daylight. The air still dims what lies behind it.
uniform float open_sky : hint_range(0.0, 1.0) = 1.0;
// Off: air_between lays nothing (client.ini debug_air_haze_ab, which turns it on and off to measure its cost).
uniform bool air_between_on = true;


// One band of the table (0 in-scattered light, 1 transmittance) at [slice], where the pixel is. The cell
// is clamped inside its slice: the filter must not reach into the next one, a whole other distance.
vec3 aerial_lut_read(vec2 screen_uv, int slice, int band) {
	vec2 grid = vec2(float(lut_tiles.x * lut_slices), float(lut_tiles.y * 4));
	vec2 cell = clamp(screen_uv * vec2(lut_tiles), vec2(0.5), vec2(lut_tiles) - 0.5);
	vec2 at = vec2(float(slice * lut_tiles.x), float(band * lut_tiles.y)) + cell;
	return textureLod(aerial_lut, at / grid, 0.0).rgb;
}


// The table at [distance] along the pixel's ray: the two slices around it (slice s ends at
// aerial_lut_distance * ((s + 1) / lut_slices)^2), the eye before the first. [band] 0: the air alone (its light
// in band 0, its transmittance in 1); 2: the air with the wind's dust over it (bands 2 and 3).
void aerial_lut_bands(vec2 screen_uv, float distance, int band, out vec3 air, out vec3 transmittance) {
	float f = sqrt(distance / aerial_lut_distance) * float(lut_slices) - 1.0;
	int s0 = int(floor(f));
	float w = f - float(s0);
	vec3 air0 = vec3(0.0);
	vec3 t0 = vec3(1.0);
	if (s0 >= 0) {
		air0 = aerial_lut_read(screen_uv, s0, band);
		t0 = aerial_lut_read(screen_uv, s0, band + 1);
	}
	int s1 = min(s0 + 1, lut_slices - 1);
	air = mix(air0, aerial_lut_read(screen_uv, s1, band), w);
	transmittance = mix(t0, aerial_lut_read(screen_uv, s1, band + 1), w);
}


// The air alone, from the table (the aerial pass's: it marches the wind's dust per pixel itself).
void aerial_lut_at(vec2 screen_uv, float distance, out vec3 air, out vec3 transmittance) {
	aerial_lut_bands(screen_uv, distance, 0, air, transmittance);
}


// The table's cell for a ray in [world_dir] at the pixel [screen_uv]: the pixel's own on a flat screen, by
// direction in VR (the table is the head's, wider than either eye).
vec2 aerial_lut_uv(vec2 screen_uv, vec3 world_dir) {
	if (!lut_by_direction) {
		return screen_uv;
	}
	vec3 head = transpose(lut_view_basis) * world_dir;
	vec2 slope = head.xy / max(-head.z, 1e-4);
	return vec2(slope.x / lut_tan.x * 0.5 + 0.5, 0.5 - slope.y / lut_tan.y * 0.5);
}


// The air alone along a ray of [distance] m in [world_dir] (camera relative): the table where it reaches,
// the full march past it. [screen_uv] is the pixel's, the table's grid being the camera's.
void air_alone(vec2 screen_uv, vec3 world_dir, float distance, out vec3 air, out vec3 transmittance) {
	if (distance < aerial_lut_distance) {
		aerial_lut_at(aerial_lut_uv(screen_uv, world_dir), distance, air, transmittance);
	} else {
		air = scatter(vec3(0.0), world_dir, distance, view_steps, light_steps, transmittance);
	}
}


// The air and the wind's dust between the eye and a point [distance] m away in [world_dir]: [scattered] what
// they scatter toward the eye, [transmittance] what they let through of the point. A transparent effect at that
// distance becomes  premultiplied_colour * transmittance + alpha * light  (see the top of this file).
void air_between(vec2 screen_uv, vec2 frag_coord, vec3 world_dir, float distance, out vec3 scattered,
		out vec3 transmittance) {
	scattered = vec3(0.0);
	transmittance = vec3(1.0);
	if (!air_between_on) {
		return;
	}
	if (distance < aerial_lut_distance) {
		// Air and dust together, one cell of the table (bands 2 and 3): no march here. No lamps in the table
		// (AtmosphereRenderer.set_dust_param), as none in the march below (dust_march_lamps).
		aerial_lut_bands(aerial_lut_uv(screen_uv, world_dir), distance, 2, scattered, transmittance);
		scattered *= open_sky;
		return;
	}
	vec3 air;
	vec3 air_t;
	air_alone(screen_uv, world_dir, distance, air, air_t);
	float dust_t;
	vec3 dust = dust_march_lamps(world_dir, distance, frag_coord, false, dust_t);
	scattered = (air * dust_t + dust) * open_sky;
	transmittance = air_t * dust_t;
}
