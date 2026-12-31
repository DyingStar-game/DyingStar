// The sky table of the level sea blurred by its slopes (ocean step 5, SeaSkyLut): SEA_LUT_LEVELS bands stacked, band l
// the raw table (sea_sky_lut_raw) seen through a mirror whose ray's height spreads by sigma_l (one sigma, rad), and its
// azimuth by sigma_l / cos(height). A ray sent under the horizon meets the next facet and leaves as far over it
// (folded); one over the zenith comes down the other side. 7 x 3 taps of the raw table per texel.
shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D raw_lut : filter_linear, repeat_disable;
uniform vec2 lut_size = vec2(64.0, 64.0);
// sea_common's SEA_LUT_SIGMA.
const int LEVELS = 5;
const float SIGMA[LEVELS] = float[](0.0, 0.04, 0.1, 0.25, 0.6);
const float PI_B = 3.14159265359;
const float LUT_MIN_UP = 0.003;


vec3 raw_at(float az, float el) {
	el = abs(el);
	if (el > 0.5 * PI_B) {
		el = PI_B - el;
		az = PI_B - az;
	}
	az = abs(az);
	if (az > PI_B) {
		az = 2.0 * PI_B - az;
	}
	el = max(el, LUT_MIN_UP);
	float u = clamp(az / PI_B, 0.5 / lut_size.x, 1.0 - 0.5 / lut_size.x);
	float v = clamp(sqrt(el / (0.5 * PI_B)), 0.5 / lut_size.y, 1.0 - 0.5 / lut_size.y);
	return textureLod(raw_lut, vec2(u, v), 0.0).rgb;
}


void fragment() {
	vec2 texel = floor(UV * vec2(lut_size.x, lut_size.y * float(LEVELS)));
	int level = min(int(texel.y / lut_size.y), LEVELS - 1);
	float row = texel.y - float(level) * lut_size.y;
	float az = (texel.x + 0.5) / lut_size.x * PI_B;
	float v = (row + 0.5) / lut_size.y;
	float el = max(v * v * 0.5 * PI_B, LUT_MIN_UP);
	float sigma = SIGMA[level];
	if (sigma <= 0.0) {
		COLOR = vec4(raw_at(az, el), 1.0);
	} else {
		float s_az = sigma / max(cos(el), 0.3);
		vec3 sum = vec3(0.0);
		float wsum = 0.0;
		for (int i = -3; i <= 3; i++) {
			float x = float(i) * 0.75;
			float we = exp(-0.5 * x * x);
			for (int j = -1; j <= 1; j++) {
				float wa = j == 0 ? 1.0 : 0.6;
				sum += raw_at(az + float(j) * s_az, el + x * sigma) * we * wa;
				wsum += we * wa;
			}
		}
		COLOR = vec4(sum / wsum, 1.0);
	}
}
