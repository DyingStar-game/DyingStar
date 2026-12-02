// A volcano's smoke as the medium pass draws it (medium.gdshader): the puffs, their carving and their light probe of
// plume.gdshader, the same numbers, read from uniforms the MediumPass copies from the plume's own material
// (scenes/player/medium_pass.gd). A place of the smoke is in the plume's local frame, the vent at the origin.

const int PLUME_COUNT = 220;
const int PLUME_BILLOW_TEXELS = 96;

uniform bool plume_on = false;
// From the camera's frame (metres) to the plume's (metres, the vent at the origin): a turn and a shift.
uniform mat4 plume_from_view;
uniform vec4 plume_puff_a[220];
uniform vec4 plume_puff_b[220];
uniform vec4 plume_puff_c[220];
uniform int plume_puff_count = 0;
uniform float plume_vent_alt_m = 0.0;
uniform vec3 plume_sun_dir = vec3(0.0, 1.0, 0.0);
uniform vec3 plume_sun_color = vec3(1.9, 1.8, 1.65);
uniform vec3 plume_sky_color = vec3(0.6, 0.66, 0.75);
uniform vec3 plume_ground_color = vec3(0.3);
uniform float plume_sigma = 0.018;
uniform float plume_sim_time = 0.0;
uniform float plume_glow = 1.0;
uniform float plume_multi_scatter = 0.45;
uniform float plume_lava_fill = 0.8;
uniform float plume_vent_y = 150.0;
uniform float plume_lava_reach = 600.0;
uniform float plume_flash_inner = 0.0;
uniform vec3 plume_flash_tint = vec3(1.0, 0.3, 0.06);
uniform float plume_flash_reach = 4000.0;
uniform bool plume_vent_probe = false;
uniform int plume_max_steps = 140;
uniform float plume_erosion = 1.05;
uniform float plume_noise_freq = 0.42;
uniform vec3 plume_ash_dark = vec3(0.075, 0.075, 0.08);
uniform vec3 plume_ash_light = vec3(0.31, 0.30, 0.295);
uniform vec3 plume_ash_warm = vec3(0.30, 0.22, 0.16);
uniform vec3 plume_cloud_tint = vec3(0.55, 0.55, 0.57);
uniform sampler3D plume_billow_tex : repeat_enable, filter_linear;

float plume_phase_hg(float mu, float g) {
	float gg = g * g;
	return (1.0 - gg) / (12.566 * pow(1.0 + gg - 2.0 * g * mu, 1.5));
}

vec3 plume_puff_q(vec3 rel, vec4 pb, vec4 pc) {
	vec3 q = vec3(rel.x * pc.z - rel.z * pc.w, rel.y, rel.x * pc.w + rel.z * pc.z);
	return q * plume_noise_freq + vec3(pb.z, pb.z * 1.7 + plume_sim_time * 0.02, pb.z * 2.3);
}

float plume_carve(float shape, float billow, vec4 pb, float soft) {
	float r = shape * 1.9 - (1.0 - billow) * plume_erosion * (1.0 - smoothstep(0.3, 0.75, shape));
	return smoothstep(0.0, max(mix(0.05, 0.4, pb.w), soft), r) * pb.x;
}

float plume_resolve(float pix, float texel) {
	return 1.0 - smoothstep(0.7, 2.0, pix / texel);
}

float plume_texel_m(float radius) {
	return radius / (float(PLUME_BILLOW_TEXELS) * plume_noise_freq);
}

float plume_soft_of(float pix, float radius) {
	return min(3.8 * pix / radius, 0.8);
}

vec3 plume_puff_relative(vec3 p, vec4 sphere, float cloudiness) {
	vec3 rel = (p - sphere.xyz) / sphere.w;
	rel.y *= 1.0 + 1.5 * cloudiness;
	return rel;
}

int plume_first_bit(uint bits) {
	return int(log2(float(bits & (~bits + 1u))) + 0.5);
}

float plume_field_light(vec3 p, in uint near[7], float pix) {
	float rho = 0.0;
	for (int word = 0; word < 7; word++) {
		uint bits = near[word];
		while (bits != 0u) {
			int i = word * 32 + plume_first_bit(bits);
			bits &= bits - 1u;
			vec4 s = plume_puff_a[i];
			vec3 rel = plume_puff_relative(p, s, plume_puff_b[i].w);
			float d2 = dot(rel, rel);
			if (d2 >= 1.0) {
				continue;
			}
			vec4 pb = plume_puff_b[i];
			float k = plume_resolve(pix, plume_texel_m(s.w));
			float n = k > 0.0 ? textureLod(plume_billow_tex, plume_puff_q(rel, pb, plume_puff_c[i]), 0.0).r : 0.5;
			n = mix(0.5, n, k);
			rho += plume_carve(1.0 - sqrt(d2), smoothstep(0.18, 0.82, n), pb, plume_soft_of(pix, s.w));
		}
	}
	return rho;
}
