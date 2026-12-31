#[compute]
#version 450
// The air's table: what is left of the starlight at a height, for an angle (the twin of atmosphere_transmittance_lut.gdshader).
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#include "cloud_frame.glslinc"
layout(set = 1, binding = 0, rgba16f) uniform restrict writeonly image2D made;

void main() {
	vec2 n = vec2(gl_GlobalInvocationID.xy) / vec2(255.0, 63.0);
	float top = f.planet.x + f.planet.y;
	float h = sqrt(top * top - f.planet.x * f.planet.x);
	float rho = h * n.y;
	float r = sqrt(rho * rho + f.planet.x * f.planet.x);
	float d = top - r + n.x * (rho + h - (top - r));
	float mu = d == 0.0 ? 1.0 : clamp((h * h - rho * rho - d * d) / (2.0 * r * d), -1.0, 1.0);
	vec3 sum = vec3(0.0);
	float a = 0.0;
	for (int i = 0; i < 48; i++) {
		float k = float(i + 1) / 48.0;
		float b = d * k * k;
		float t = 0.5 * (a + b);
		float z = max(sqrt(r * r + t * t + 2.0 * r * t * mu) - f.planet.x, 0.0);
		sum += (f.rayleigh.rgb * exp(-z / f.planet.z) + f.mie.rgb * exp(-z / f.planet.w)) * (b - a);
		a = b;
	}
	imageStore(made, ivec2(gl_GlobalInvocationID.xy), vec4(exp(-sum), 1.0));
}
