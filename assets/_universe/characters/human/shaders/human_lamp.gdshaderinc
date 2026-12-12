// What a lamp sends a surface, for a light() that scatters it its own way (skin, hair).
//
// A lamp with a surface (AreaLight3D: the ceilings' LED panels and bars) is not a direction: the engine sums it
// over its face, for a matt surface of the fragment's normal, and hands it to a shader's light() only if that
// function asks for it (LIGHT_IS_AREA). Unasked, the engine lights the material as a plain one: under a panel,
// skin lost its scattering and showed every wrinkle at full relief in the light itself (an old forehead read as
// corrugated), hair lost its highlights, white eyebrows turned grey.
//
// Here such a lamp is taken as one at its centre (LIGHT) that sends as much: what the engine summed
// (LIGHT_AREA_DIFFUSE_MULTIPLIER), over what that lamp sends a surface of this normal.

// The least a surface is taken to face a lamp with a surface: under it the normal all but turns its back to the
// lamp, and what the engine summed says little of what the lamp sends.
const float AREA_LAMP_FLOOR = 0.1;

// The light's colour to scatter, the engine's LIGHT_COLOR / PI of a lamp without a surface. colour = LIGHT_COLOR,
// is_area = LIGHT_IS_AREA, area_sum = LIGHT_AREA_DIFFUSE_MULTIPLIER, facing = dot(NORMAL, LIGHT).
vec3 lamp_colour(vec3 colour, bool is_area, vec3 area_sum, float facing) {
	return is_area ? colour * area_sum / max(facing, AREA_LAMP_FLOOR) : colour / PI;
}
