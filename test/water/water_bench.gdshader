shader_type spatial;
// The bench's water: the game's own waves (sea_waves.gdshaderinc), a plain look.
render_mode cull_disabled, depth_draw_always;
#include "res://assets/_universe/environment/terrain/sea_waves.gdshaderinc"
#include "res://assets/_universe/environment/terrain/sea_wake.gdshaderinc"
uniform sampler2D screen : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depths : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 at_wrapped;
varying vec3 here;
void vertex() {
	here = VERTEX + vec3(MODEL_MATRIX[3].x, 0.0, MODEL_MATRIX[3].z);
	SeaWave w = sea_gerstner(at_wrapped + here, vec3(0.0, 1.0, 0.0), 0.0, 1e5, false);
	VERTEX += w.disp + vec3(0.0, w.h, 0.0);
}
void fragment() {
	SeaWave w = sea_gerstner(at_wrapped + here, vec3(0.0, 1.0, 0.0), 0.02, 1e5, true);
	float jacobian;
	vec3 n = sea_wave_normal(w, vec3(0.0, 1.0, 0.0), jacobian);
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	vec2 uv = SCREEN_UV + NORMAL.xy * 0.03;
	float d = texture(depths, uv).r;
	vec4 p = INV_PROJECTION_MATRIX * vec4(uv * 2.0 - 1.0, d, 1.0);
	float through = -p.z / p.w + VERTEX.z;
	if (through < 0.0) {  // what stands in front of the water is not behind it
		uv = SCREEN_UV;
		p = INV_PROJECTION_MATRIX * vec4(uv * 2.0 - 1.0, texture(depths, uv).r, 1.0);
		through = max(-p.z / p.w + VERTEX.z, 0.0);
	}
	vec3 left = exp(-through * vec3(0.55, 0.16, 0.13));
	vec3 behind = textureLod(screen, uv, 0.0).rgb * left;
	ALBEDO = vec3(0.0);
	EMISSION = behind + vec3(0.012, 0.055, 0.06) * (1.0 - left);
	ROUGHNESS = 0.06;
	SPECULAR = 0.35;
	float foam = smoothstep(0.55, 0.2, jacobian);
	foam = max(foam, sea_wake(wake_where + here, at_wrapped + here, 0.02));
	ROUGHNESS = mix(0.06, 0.9, foam);
	ALBEDO = vec3(foam * 0.7);
	EMISSION *= 1.0 - foam;
}
