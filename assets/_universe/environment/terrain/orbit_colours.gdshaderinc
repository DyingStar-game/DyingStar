// A Nova body's ground colours seen from an orbit (OrbitView): the map's zones drawn with ragged borders and blended into
// each other, read from a map of the whole body (longitude x latitude, square root of the albedo). The zones' own borders
// are a few straight lines hundreds of kilometres long, that show from up there as right angles. orbit_colours is 0 under
// 20 km of altitude (OrbitView.GROUND_FROM_M) and the colour comes in with the distance: the ground near the eye keeps its
// own. The cracks are painted over it.
group_uniforms orbit_colours;
uniform float orbit_colours : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D orbit_ground_map : filter_linear_mipmap, repeat_enable;
uniform float orbit_colours_from_m = 45000.0;
uniform float orbit_colours_full_m = 440000.0;
// The angle one pixel spans (rad), for the map's mip level.
uniform float orbit_pixel_rad = 0.00137;
group_uniforms;


// How much of the map a ground [param dist] metres from the eye takes: 0 near it.
float orbit_ground_share(float dist) {
	return orbit_colours > 0.0 ? orbit_colours * smoothstep(orbit_colours_from_m, orbit_colours_full_m, dist) : 0.0;
}


// The ground's colour [param albedo] at [param body] (the body's frame), [param dist] metres from the eye, with
// [param share] of the map's.
vec3 orbit_ground_colour(vec3 albedo, vec3 body, float dist, float share) {
	vec3 n = normalize(body);
	vec2 uv = vec2(0.5 + atan(-n.z, n.x) / 6.28318531, 0.5 - asin(clamp(n.y, -1.0, 1.0)) / 3.14159265);
	float texel_m = 6.28318531 * length(body) / float(textureSize(orbit_ground_map, 0).x);
	vec3 root = textureLod(orbit_ground_map, uv, max(log2(dist * orbit_pixel_rad / texel_m), 0.0)).rgb;
	return mix(albedo, root * root, share);
}


