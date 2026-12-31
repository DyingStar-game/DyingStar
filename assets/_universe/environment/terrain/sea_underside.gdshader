shader_type spatial;
// The sea's surface seen from below (SeaNearPatch.underside, only while the eye is in the water or about to be): the same mesh and the same
// waves as the sea seen from above (sea_common.gdshaderinc). Over the head the sky, all of it gathered in a circle by the refraction, torn by
// the waves; past the circle's edge a mirror of the deep. The water between it and the eye: underwater.gdshader, which finds it in the depth.
render_mode cull_front, unshaded, shadows_disabled;

#include "res://assets/_universe/environment/terrain/sea_common.gdshaderinc"
#include "res://assets/_universe/environment/terrain/water_inside.gdshaderinc"


void vertex() {
	SEA_VERTEX
}


void fragment() {
	vec3 sea_dx = dFdx(sea_wrap);
	vec3 sea_dy = dFdy(sea_wrap);
	if (sea_depth < -0.5 || sea_handed_over(VERTEX, VIEW_MATRIX)) {
		discard;
	}
	SeaSurface s = sea_surface(VIEW, MODEL_MATRIX, VIEW_MATRIX, sea_dx, sea_dy);
	vec3 ray = -VIEW;
	vec3 n = dot(ray, s.n_view) > 0.02 ? s.n_view : normalize(s.n_view + ray * (0.02 - dot(ray, s.n_view)));
	float back = water_mirror(clamp(dot(ray, n), 0.0, 1.0));
	vec3 sun_view = normalize(mat3(VIEW_MATRIX) * water_sun);
	vec3 down = reflect(ray, n);
	vec3 seen = water_seen(vec3(0.0), 0.0, min(dot(down, s.radial_view), 0.0), 1e4, dot(down, sun_view), 1.0) * back;
	if (back < 1.0) {
		vec3 out_ray = refract(ray, -n, 1.333);
		float up = dot(out_ray, s.radial_view);
		if (up < SEA_SKY_MIN_UP) {
			out_ray = normalize(out_ray + s.radial_view * (SEA_SKY_MIN_UP - up));
		}
		vec3 out_world = normalize((INV_VIEW_MATRIX * vec4(out_ray, 0.0)).xyz);
		float from_table;
		vec3 sky = sea_sky_along(out_world, s, VERTEX, INV_VIEW_MATRIX, from_table);
		// The sun itself, spread by the ripples no pixel holds.
		float off = 1.0 - dot(out_world, star_dir_world);
		float wide = 0.0004 + 0.5 * (s.lobe.x + s.lobe.y);
		sky += water_day * water_beam * (0.55 / wide) * 0.02 * exp(-off / wide);
		seen += sky * (1.0 - back);
	}
	// The foam over it: a white cloud lit through.
	ALBEDO = mix(seen, water_day * 0.32, 0.6 * smoothstep(0.0, 1.0, s.foam));
}
