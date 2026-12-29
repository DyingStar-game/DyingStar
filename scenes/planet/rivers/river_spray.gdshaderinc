// What the falling water and its mist share (river_fall.gdshader, river_mist.gdshader).

// Their clock (s): RiverWater keeps it under this and every pattern makes whole turns in it.
const float SPRAY_WRAP_S = 600.0;
uniform float spray_time = 0.0;
uniform sampler2D spray_noise : repeat_enable, filter_linear_mipmap;
uniform sampler2D spray_depth : hint_depth_texture, filter_nearest, repeat_disable;
// Fresh foam (sea_common: foam_albedo).
uniform vec3 spray_albedo : source_color = vec3(0.87, 0.89, 0.90);
// What the sunlit land round it sends to water in the shade: a share of the sun's light (RiverWater: none at night).
uniform float spray_bounce = 0.0;


// How far (m) the ground stands behind this pixel.
float spray_behind(vec2 uv, mat4 inv_projection) {
	float raw = texture(spray_depth, uv).r;
	if (raw <= 0.0) {
		return 1e9;
	}
	vec4 p = inv_projection * vec4(uv * 2.0 - 1.0, raw, 1.0);
	return length(p.xyz / p.w);
}


// Seen from afar the cliff is drawn by a coarser ground, that may stand metres before the water: forward along the eye's ray, so that nothing
// moves on the screen.
vec3 spray_forward(vec3 view) {
	float dist = length(view);
	float over = 0.0004 * dist + smoothstep(300.0, 1100.0, dist) * (3.0 + 0.012 * dist);
	return view * (1.0 - min(over, 0.10 * dist) / max(dist, 1.0));
}


// Drops scatter the light every way, and forward most: white with the sun behind the eye, glowing against it. [wrap] 1: no side at all.
vec3 spray_lit(vec3 normal, vec3 view, vec3 light, vec3 sun, float wrap) {
	float side = mix(max(dot(normal, light), 0.0), 0.5, wrap);
	float through = pow(max(dot(-view, light), 0.0), 6.0);
	return sun * ((side + 0.9 * through) / 3.14159265);
}
