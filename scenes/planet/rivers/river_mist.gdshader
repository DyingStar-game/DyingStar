shader_type spatial;
// The mist at the foot of a fall (RiverNetNative.Falls): puffs that rise from the pool, spread, drift down the river and with the wind, and
// go. Lit through; with the sun low behind the eye, a rainbow stands in it. Its air is taken at each puff's middle, not at every pixel.
//
// Per vertex, four a puff, all at the place it rises from: UV its corner (-1..1), UV2 (a number of its own, its size, m), CUSTOM0 (how high it rises, m,
// how long it lasts, s, the fall's height, how wide the river is), CUSTOM1 (the way the river goes, another number).
render_mode blend_mix, depth_draw_never, cull_disabled;

#include "res://scenes/_universe/environment/atmosphere_common.gdshaderinc"
#include "res://scenes/_universe/environment/weather_common.gdshaderinc"
#include "res://scenes/_universe/environment/dust_layer.gdshaderinc"
#include "res://scenes/_universe/environment/air_between.gdshaderinc"
#include "res://scenes/planet/clouds/cloud_shade.gdshaderinc"
#include "res://scenes/planet/rivers/river_spray.gdshaderinc"

// The wind over the river (planet frame, m/s).
uniform vec3 mist_wind = vec3(0.0);
uniform float mist_cover : hint_range(0.0, 1.0) = 0.11;
uniform float rainbow : hint_range(0.0, 4.0) = 0.8;

varying vec2 corner;
varying vec3 puff;     // cover, its noise's place
varying vec3 puff_air;
varying vec3 puff_t;
varying float puff_size;


void vertex() {
	float turns = max(round(SPRAY_WRAP_S / CUSTOM0.y), 1.0);
	float life = SPRAY_WRAP_S / turns;
	float phase = spray_time / life + UV2.x;
	float age = fract(phase);
	float which = mod(floor(phase), turns) + UV2.x * 57.0;
	vec3 at = VERTEX + NORMAL * (CUSTOM0.x * (0.10 + 0.90 * pow(age, 0.7)));
	at += CUSTOM1.xyz * (age * life * (0.8 + 0.05 * CUSTOM0.z)) + mist_wind * (0.35 * age * age * life);
	puff_size = UV2.y * (0.5 + 1.2 * age);
	float spin = 6.283 * fract(which * 0.3819);
	corner = UV;
	vec2 turned = mat2(vec2(cos(spin), sin(spin)), vec2(-sin(spin), cos(spin))) * UV;
	vec3 middle = (MODELVIEW_MATRIX * vec4(at, 1.0)).xyz;
	float dist = length(middle);
	VERTEX = at;
	vec3 view = middle + vec3(turned * puff_size, 0.0);
	POSITION = PROJECTION_MATRIX * vec4(spray_forward(view), 1.0);
	puff = vec3(smoothstep(0.0, 0.18, age) * (1.0 - smoothstep(0.40, 1.0, age)) * smoothstep(0.35 * puff_size, 1.6 * puff_size + 2.0, dist)
			* min(1.0, 0.45 + CUSTOM0.z / 45.0), fract(which * 0.618), fract(which * 0.227));
	vec3 world_dir = normalize((INV_VIEW_MATRIX * vec4(middle, 0.0)).xyz);
	vec4 clip = PROJECTION_MATRIX * vec4(middle, 1.0);
	vec2 screen = clamp(clip.xy / max(clip.w, 0.01) * 0.5 + 0.5, vec2(0.0), vec2(1.0));
	vec3 air;
	vec3 t;
	air_between(screen, screen * VIEWPORT_SIZE, world_dir, dist, air, t);
	if (clouds_on) {
		t *= cloud_shade(world_dir * dist);
		air *= cloud_air;
	}
	puff_air = air;
	puff_t = t;
}


void fragment() {
	float r = length(corner);
	if (r > 1.0 || puff.x < 0.004) {
		discard;
	}
	float n = texture(spray_noise, corner * 0.13 + puff.yz).r * 0.65 + texture(spray_noise, corner * 0.37 + puff.zy).r * 0.35;
	float body = smoothstep(0.0, 0.9, (1.0 - r) * (0.55 + 1.5 * (n - 0.28)));
	// The quad's own depth: VERTEX is the puff's middle.
	float soft = clamp((spray_behind(SCREEN_UV, INV_PROJECTION_MATRIX) - length(VERTEX)) / (0.6 * puff_size) + 0.35, 0.0, 1.0);
	ALPHA = clamp(puff.x * body * soft * mist_cover, 0.0, 1.0);
	if (ALPHA < 0.002) {
		discard;
	}
	ALBEDO = spray_albedo * puff_t;
	EMISSION = puff_air;
	NORMAL = VIEW;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
}


void light() {
	vec3 sun = LIGHT_COLOR * ATTENUATION;
	DIFFUSE_LIGHT += spray_lit(NORMAL, VIEW, LIGHT, sun, 0.9);
	DIFFUSE_LIGHT += LIGHT_COLOR * (LIGHT_IS_DIRECTIONAL ? 0.7 * spray_bounce / PI : 0.0);
	// The primary bow, 40.6 (violet) to 42.4 degrees (red) from the point opposite the sun, a little spread by the drops' sizes.
	float x = (degrees(acos(clamp(dot(VIEW, LIGHT), -1.0, 1.0))) - 40.3) / 2.6;
	vec3 bow = exp(-pow((vec3(x) - vec3(0.86, 0.50, 0.14)) / 0.26, vec3(2.0)));
	DIFFUSE_LIGHT += sun * bow * rainbow / 3.14159265;
}
