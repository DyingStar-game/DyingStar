// The inside of a water (underwater.gdshader: what lies in it; sea_underside.gdshader: its surface from below): what it swallows of the
// light behind it, and what it lights itself, along a ray. The numbers are the drawn sea's own (sea_common.gdshaderinc), handed by
// UnderwaterView, but for what floats in it.

// What a metre of it swallows of each colour, and sends back of the blue (1/m).
uniform vec3 water_take = vec3(0.35, 0.06, 0.015);
uniform float water_back = 0.003;
// What it holds in suspension, scattering the light forward (1/m): how far one sees.
uniform float water_haze = 0.03;
// The light that comes in through the surface over the eye (engine units, as a white wall's), and where the sun is seen from in there (world).
uniform vec3 water_day = vec3(1.0);
uniform vec3 water_sun = vec3(0.0, 1.0, 0.0);
// How much of that light is the sun's own.
uniform float water_beam : hint_range(0.0, 1.0) = 0.7;


// How much light one metre deeper costs, per metre.
vec3 water_dims() {
	return water_take * 1.15 + water_back * 0.5 + water_haze * 0.06;
}


// Light scattered at an angle of cosine [param t] from the sun's own way: mostly on ahead, and some every way after many turns.
float water_phase(float t) {
	float ahead = 0.109 / pow(1.5625 - 1.5 * t, 1.5);
	return mix(0.21, ahead + 0.08, 0.75 * water_beam);
}


// What one sees along a ray that starts [param deep] m under the surface, climbs [param mu] m a metre and meets [param behind] after
// [param len] m; [param to_sun] the cosine between it and the way to the sun, [param shaft] the sunbeams' share on it (1: even).
vec3 water_seen(vec3 behind, float deep, float mu, float len, float to_sun, float shaft) {
	vec3 dims = water_dims();
	vec3 lost = water_take + water_back + water_haze;
	vec3 gives = (1.6 * water_back * vec3(0.205, 0.422, 1.0) + water_haze * water_phase(to_sun) * mix(1.0, shaft, water_beam)) * water_day;
	vec3 rate = max(lost - dims * mu, vec3(1e-3));
	return behind * exp(-lost * len) + gives * exp(-dims * deep) * (1.0 - exp(-rate * len)) / rate;
}


// What a surface between water and air sends back to an eye under it (exact, unpolarised); [param c] the ray's cosine to it.
float water_mirror(float c) {
	float s2 = 1.333 * 1.333 * (1.0 - c * c);
	if (s2 >= 1.0) {
		return 1.0;
	}
	float o = sqrt(1.0 - s2);
	float a = (1.333 * c - o) / (1.333 * c + o);
	float b = (c - 1.333 * o) / (c + 1.333 * o);
	return 0.5 * (a * a + b * b);
}
