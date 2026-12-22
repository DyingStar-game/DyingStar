// A dusty body seen from an orbit (OrbitView): what the eye makes of a world of dust there. Read by the dust sea's march
// for the sea (dust_sea.gdshaderinc) and by the aerial pass for the ground. All of it fades in with how much of the ground
// one pixel spans, like the sea's own far look (sea_far_from_m to sea_far_full_m): from the ground, from a flight and at
// the end of a descent nothing changes. orbit_on 0 = off.
//
// Needs, before it: atmosphere_common.gdshaderinc.
uniform float orbit_on : hint_range(0.0, 1.0) = 0.0;
// The dust's currents, longitude x latitude: r the sea's tone, g the veil the wind lays on the plateaus, b the sea's swell.
uniform sampler2D orbit_currents : filter_linear_mipmap, repeat_enable;
// The sea: its light, the colours of its dark and bright dust, how much of the currents' contrast shows.
uniform float orbit_sea_gain = 1.0;
uniform vec3 orbit_dark = vec3(0.52, 0.40, 0.29);
uniform vec3 orbit_bright = vec3(0.92, 0.85, 0.74);
uniform float orbit_contrast = 1.0;
// How much its swell takes the sun, and the share of the air's own colour the eye discounts on it from there.
uniform float orbit_swell = 0.0;
uniform float orbit_neutral = 0.2;
// The coasts frayed by the currents (m of height).
uniform float orbit_coast_m = 0.0;
// The plateaus: their light, and the optical depth of the dust veil over them.
uniform float orbit_ground_gain = 1.0;
uniform float orbit_veil = 0.0;


vec2 orbit_uv(vec3 n) {  // PlanetData.direction_to_uv
	return vec2(0.5 + atan(-n.z, n.x) / 6.28318531, 0.5 - asin(clamp(n.y, -1.0, 1.0)) / 3.14159265);
}


// The mip level at which a texel of the currents is as wide as a pixel spanning [param pixel_m] metres.
float orbit_lod(float pixel_m) {
	return max(log2(pixel_m * float(textureSize(orbit_currents, 0).x) / (6.28318531 * planet_radius)), 0.0);
}


vec3 orbit_currents_at(vec3 n, float pixel_m) {
	return textureLod(orbit_currents, orbit_uv(n), orbit_lod(pixel_m)).rgb;
}


vec3 orbit_dust(float tone) {
	return mix(orbit_dark, orbit_bright, clamp(0.5 + (tone - 0.5) * orbit_contrast, 0.0, 1.0));
}


// How the sun lights the sea's swell at [param n] (up there) against a flat top.
float orbit_swell_light(vec3 n, vec3 sun, float pixel_m) {
	vec2 uv = orbit_uv(n);
	float lod = orbit_lod(pixel_m);
	vec2 e = exp2(lod) / vec2(textureSize(orbit_currents, 0));
	float parallel = max(cos((0.5 - uv.y) * 3.14159265), 0.1);
	float along = textureLod(orbit_currents, uv + vec2(e.x, 0.0), lod).b - textureLod(orbit_currents, uv - vec2(e.x, 0.0), lod).b;
	float across = textureLod(orbit_currents, uv - vec2(0.0, e.y), lod).b - textureLod(orbit_currents, uv + vec2(0.0, e.y), lod).b;
	vec2 slope = vec2(along / parallel, across) * orbit_swell;
	vec3 east = normalize(vec3(n.z, 0.0, -n.x) + vec3(1e-6, 0.0, 0.0));
	vec3 north = cross(n, east);
	vec3 tilted = normalize(n - east * slope.x - north * slope.y);
	return clamp(max(dot(tilted, sun), 0.0) / max(dot(n, sun), 0.05), 0.0, 2.5);
}


// The ground [param ground] at [param n] (up there) as seen from far ([param far] 0..1, a pixel spanning [param pixel_m]
// metres) along [param dir]: dimmer, the wind's dust over it in the sea's own light ([param light]: a lit top's radiance).
vec3 orbit_ground(vec3 ground, vec3 n, vec3 dir, vec3 sun, vec3 light, float pixel_m, float far) {
	float mu = max(dot(n, sun), 0.0);
	vec3 seen = ground * orbit_ground_gain;
	if (orbit_veil > 0.0) {
		float dust = orbit_currents_at(n, pixel_m).g;
		float cover = 1.0 - exp(-orbit_veil * dust / max(dot(n, -dir), 0.15));
		vec3 air = use_transmittance_lut ? texture(transmittance_lut, transmittance_lut_uv(planet_radius, mu)).rgb : vec3(1.0);
		air = mix(air, vec3(dot(air, vec3(0.2126, 0.7152, 0.0722))), orbit_neutral);
		seen = mix(seen, orbit_dust(0.35 + 0.5 * dust) * light * air * (mu * orbit_sea_gain), cover);
	}
	return mix(ground, seen, far);
}
