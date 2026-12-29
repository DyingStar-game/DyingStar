#[compute]
#version 450
// What the clouds do to the light where the eye is, for the game: the star's share left, the clear sky's and the clouds' light.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
#include "cloud_frame.glslinc"
#include "cloud_air.glslinc"
#include "cloud_shape.glslinc"
shared vec4 blue[64];
shared vec4 grey[64];

void main() {
	int i = int(gl_LocalInvocationIndex);
	vec3 up = normalize(f.cam.xyz);
	vec3 side = normalize(abs(up.y) < 0.9 ? cross(up, vec3(0.0, 1.0, 0.0)) : cross(up, vec3(1.0, 0.0, 0.0)));
	vec3 other = cross(side, up);
	// as many rays high as low, weighed as the ground sees them
	float r = sqrt((float(i) + 0.5) / 64.0);
	float a = float(i) * 2.39996323 + f.back.w * 0.7;
	vec3 dir = side * (r * cos(a)) + other * (r * sin(a)) + up * sqrt(1.0 - r * r);
	float mu = dot(dir, up);
	vec3 through;
	float r0 = f.planet.x + f.cam.w;
	float top = f.planet.x + f.planet.y;
	float far = -r0 * mu + sqrt(max(r0 * r0 * (mu * mu - 1.0) + top * top, 0.0));
	blue[i] = vec4(f.cam.w < f.planet.y ? air_between(dir, mu, 0.0, far, 12, 1.0, through) : vec3(0.0), 1.0);
	Seen o = walk(dir, fract(float(i) * 0.754877 + f.back.w * 0.618034), 30, 0.05, false);
	grey[i] = vec4(o.light * SENT_DOWN, o.left);
	memoryBarrierShared();
	barrier();
	if (i == 0) {
		vec4 b = vec4(0.0);
		vec4 g = vec4(0.0);
		for (int k = 0; k < 64; k++) {
			b += blue[k] / 64.0;
			g += grey[k] / 64.0;
		}
		b.rgb = max(b.rgb, vec3(f.star_light.w));
		float keep = f.old_back.w > 0.5 ? 0.12 : 1.0;
		probe.clear = mix(probe.clear, b, keep);
		probe.cloudy = mix(probe.cloudy, g, keep);
		vec4 w = weather_at(up, 0.5);
		probe.eye = vec4(f.cam.w < TOP_M ? shade_at(vec3(0.0), max(f.cam.w, 0.0), up) : 1.0, sat(w.r), w.g, w.b);
	}
}
