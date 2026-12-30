// The sky the level sea mirrors, as a table (ocean step 5, SeaSkyLut): the atmosphere's own sky (scatter(), the dome's)
// seen from the sea under the camera, the wind's dust over it as the aerial pass lays it on the dome (dust_march from the
// eye, what technique A marched per pixel since step 4). Texel (x, y): azimuth from the sun's x / width x pi (the sky is
// symmetric about the sun's vertical), height (y + 0.5)^2 / height^2 x pi / 2 (fine at the horizon, where the sea's
// reflection lives), never under SEA_SKY_MIN_UP. One march per texel (64 x 64) instead of one per pixel of sea.
// sea_sky_lut_blur.gdshader blurs it by the sea's slopes. Constants: AtmosphereRenderer.share_aerial.
shader_type canvas_item;
render_mode unshaded, blend_disabled;

#include "res://scenes/_universe/environment/atmosphere_common.gdshaderinc"
#include "res://scenes/_universe/environment/weather_common.gdshaderinc"
#include "res://scenes/_universe/environment/dust_layer.gdshaderinc"

// The sea under the camera (camera-relative, as planet_center) and its up (world).
uniform vec3 lut_origin = vec3(0.0);
uniform vec3 lut_up = vec3(0.0, 1.0, 0.0);
uniform vec2 lut_size = vec2(64.0, 64.0);
// 1 = the wind's dust over the mirrored sky (sea_refraction's mirror_dust).
uniform int lut_dust = 1;
uniform int lut_steps = 16;
// sea_common's SEA_SKY_MIN_UP.
const float LUT_MIN_UP = 0.003;


void fragment() {
	vec2 texel = floor(UV * lut_size);
	float az = (texel.x + 0.5) / lut_size.x * PI_F;
	float v = (texel.y + 0.5) / lut_size.y;
	float el = max(v * v * 0.5 * PI_F, LUT_MIN_UP);
	vec3 sun = to_star - lut_up * dot(to_star, lut_up);
	sun = dot(sun, sun) > 1e-10 ? normalize(sun) : normalize(cross(lut_up, vec3(0.0, 0.0, 1.0)) + vec3(1e-4));
	vec3 side = normalize(cross(lut_up, sun));
	vec3 dir = normalize((sun * cos(az) + side * sin(az)) * cos(el) + lut_up * sin(el));
	vec3 t;
	vec3 sky = planet_radius > 0.0 ? scatter(lut_origin, dir, 1.0e30, lut_steps, light_steps, t) : vec3(0.0);
	if (lut_dust == 1 && (dust_density > 0.0 || dust_far_density > 0.0)) {
		float mt;
		vec3 ml = dust_march(dir, max(dust_range, dust_far_range), FRAGCOORD.xy, mt);
		sky = sky * mt + ml;
	}
	COLOR = vec4(sky, 1.0);
}
