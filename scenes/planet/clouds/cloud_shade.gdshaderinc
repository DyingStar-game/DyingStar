#ifndef CLOUD_SHADE_INC
#define CLOUD_SHADE_INC
// The clouds' shadow on what the aerial pass draws over (aerial_perspective.gdshader), and the haze's light under them. CloudSky
// fills the maps and the uniforms; off, nothing here costs more than a test. Needs atmosphere_common.gdshaderinc before it.
uniform bool clouds_on = false;
uniform sampler2DArray cloud_shades : filter_linear, repeat_disable; // the share of the sun left on the ground, three sizes
uniform vec4 cloud_shade_east[3];   // the maps' axes in the world's; w: half their width (m)
uniform vec4 cloud_shade_north[3];
uniform vec4 cloud_shade_up[3];
uniform vec3 cloud_key = vec3(0.0, 1.0, 0.0);    // towards the sun
uniform vec3 cloud_direct = vec3(0.0, 1.0, 1.0); // the sky's light, the sun's (without clouds), the share of it left at the eye
uniform vec3 cloud_air = vec3(1.0);              // what the clouds leave of the light in the air

// How much brighter or darker than where the eye is the light is at a point (camera relative): the frame's sun is the eye's.
float cloud_shade(vec3 at) {
	vec3 from = at - planet_center;
	float r = length(from);
	vec3 n = from / r;
	float mu = max(dot(n, cloud_key), 0.07);
	float h = max(r - planet_radius, 0.0);
	if (h > 9000.0) {
		return 1.0;
	}
	vec3 d = normalize(from - cloud_key * (h / mu));
	float left = 1.0;
	for (int i = 0; i < 3; i++) {
		float w = dot(d, cloud_shade_up[i].xyz);
		vec2 q = vec2(dot(d, cloud_shade_east[i].xyz), dot(d, cloud_shade_north[i].xyz)) * (planet_radius / (max(w, 0.1) * cloud_shade_east[i].w));
		float m = max(abs(q.x), abs(q.y));
		if (w > 0.2 && m < 0.97) {
			// four places half a texel off: their mean rounds the texels' corners
			vec2 p = q * 0.5 + 0.5;
			vec2 o = 0.5 / vec2(textureSize(cloud_shades, 0).xy);
			left = 0.25 * (textureLod(cloud_shades, vec3(p + o, float(i)), 0.0).r + textureLod(cloud_shades, vec3(p - o, float(i)), 0.0).r
					+ textureLod(cloud_shades, vec3(p + vec2(o.x, -o.y), float(i)), 0.0).r + textureLod(cloud_shades, vec3(p + vec2(-o.x, o.y), float(i)), 0.0).r);
			if (i == 2) {
				left = mix(left, 1.0, smoothstep(0.8, 0.97, m));
			}
			break;
		}
	}
	return min((cloud_direct.x + cloud_direct.y * left) / max(cloud_direct.x + cloud_direct.y * cloud_direct.z, 1e-5), 4.0);
}
#endif
