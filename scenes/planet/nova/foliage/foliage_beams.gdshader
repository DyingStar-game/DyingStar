shader_type spatial;
// The sun's shafts under the canopy: the damp air there, lit through the openings of the leaves (foliage_gap, the same openings
// that throw the pools of light on the plants). A few steps along the pixel's ray, added over the picture; FoliageField draws it
// only while the camera stands under the crowns.
render_mode blend_add, depth_test_disabled, depth_draw_never, cull_disabled, unshaded, shadows_disabled;
#include "foliage.gdshaderinc"

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform float strength = 1.0;   // 0 above the crowns
uniform float jitter = 0.0;     // moves the steps from one frame to the next, when the picture is averaged over time
uniform float beam = 0.09;     // how much of the sun a metre of shaft sends to the eye
uniform int steps = 18;
uniform float reach_m = 75.0;

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

void fragment() {
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, max(texture(depth_tex, SCREEN_UV).r, 1e-7), 1.0);
	v.xyz /= v.w;
	float far = min(length(v.xyz), reach_m);
	vec3 dir = to_ground * normalize(mat3(INV_VIEW_MATRIX) * v.xyz);
	float dt = 1.0 / float(steps);
	float at = fract(foliage_noise(FRAGCOORD.xy) + jitter);
	float sum = 0.0;
	for (int i = 0; i < steps; i++) {
		float k = (float(i) + at) * dt;
		float t = far * k * (0.35 + 0.65 * k);  // closer together near the eye
		vec3 p = foliage_ground(dir * t);
		float air = 0.55 + 0.9 * textureLod(gaps, (gaps_axes.xy * p.x + gaps_axes.zw * p.z + gaps_shift) / 61.0 + vec2(TIME * 0.004, p.y * 0.03), 1.0).g;
		sum += foliage_gap(p, 0.6) * air * exp(-t / 38.0) * smoothstep(0.4, 3.0, t) * (0.35 + 1.30 * k);
	}
	// Water drops send the light on ahead: a shaft is bright towards the sun, still there with it in the back.
	float c = dot(dir, sun_ground);
	float ahead = 0.28 + 0.9 * pow(max(c * 0.5 + 0.5, 0.0), 5.0);
	ALBEDO = day_light * vec3(1.0, 0.86, 0.56) * sum * far * dt * beam * ahead * strength;
}
