shader_type spatial;
// What an eye in the water sees (UnderwaterView, only while it is in it or about to be): the scene behind the water between the two, its light
// come down through the water over it, focused by the waves (caustics, sunbeams). Per pixel, so that a lens half in the water is half blue.
// Drawn after the air and the clouds (they are over the surface), before every other transparent thing.
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_disabled, shadows_disabled;

#include "res://assets/_universe/environment/terrain/water_inside.gdshaderinc"

uniform sampler2D screen_texture : hint_screen_texture, filter_linear;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest;
// How high the eye is over the surface at its place (m, under 0 in the water), that surface's normal there and the planet's up (world).
uniform float eye_over = 10.0;
uniform vec3 surface_up = vec3(0.0, 1.0, 0.0);
uniform vec3 up_world = vec3(0.0, 1.0, 0.0);
// Two ways along the ground (world), and where the eye stands along them (m, modulo LIGHT_WRAP).
uniform vec3 east_world = vec3(1.0, 0.0, 0.0);
uniform vec3 north_world = vec3(0.0, 0.0, 1.0);
uniform vec2 eye_at = vec2(0.0);
uniform float time_s = 0.0;
// How much an eye in there has got used to the dark (1: not at all).
uniform float used_to = 1.0;
// A surface with no mesh to see from below (a river's): drawn here, flat.
uniform bool bare_top = false;

const float LIGHT_WRAP = 256.0;  // as UnderwaterView.WRAP_M
const int BEAM_STEPS = 9;
const float BEAMS_TO_M = 22.0;


float hash(ivec2 p, int wrap) {
	uvec2 q = uvec2(((p % wrap) + wrap) % wrap);
	uint n = q.x * 1597334677u ^ q.y * 3812015801u;
	n = (n ^ (n >> 15u)) * 2246822519u;
	return float((n ^ (n >> 13u)) & 0xFFFFFFu) / 16777215.0;
}


// The nearest and second nearest of points wandering in cells of 1, the pattern coming back every [param wrap] cells.
float net(vec2 p, int wrap, float t) {
	ivec2 i = ivec2(floor(p));
	vec2 f = p - floor(p);
	float a = 8.0, b = 8.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 c = i + ivec2(x, y);
			float h = hash(c, wrap);
			vec2 o = vec2(ivec2(x, y)) + 0.5 + 0.42 * vec2(sin(t * (0.7 + h) + 40.0 * h), cos(t * (0.6 + 0.8 * h) + 71.0 * h)) - f;
			float d = dot(o, o);
			b = min(b, max(a, d));
			a = min(a, d);
		}
	}
	return sqrt(b) - sqrt(a);
}


// The sunlight the waves let through at a place [param at] along the ground (m), [param deep] m down: 1 on the whole; bright threads near the
// surface, blurred and wider deeper.
float focus(vec2 at, float deep) {
	float e = net(at / 1.0, int(LIGHT_WRAP), time_s * 1.3);
	float g = net(at / 2.0 + 3.7, int(LIGHT_WRAP / 2.0), time_s * 0.9);
	float thin = exp(-e * 9.0) * 1.1 + exp(-g * 7.0) * 1.0;
	float strong = smoothstep(0.0, 1.0, deep) * exp(-deep * 0.06);
	return mix(1.0, 0.55 + 1.6 * thin, strong);
}


// The same light as the sunbeams carry it, wide and soft: one step along a ray stands for metres of water.
float beam(vec2 at, float deep) {
	float g = net(at / 4.0, int(LIGHT_WRAP / 4.0), time_s * 0.7);
	return mix(1.0, 0.62 + 1.15 * exp(-g * 4.5), smoothstep(0.0, 1.0, deep) * exp(-deep * 0.04));
}


void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}


void fragment() {
	vec2 ndc = SCREEN_UV * 2.0 - 1.0;
	vec4 lens = INV_PROJECTION_MATRIX * vec4(ndc, 1.0, 1.0);
	vec3 from = lens.xyz / lens.w;
	vec3 top = normalize(mat3(VIEW_MATRIX) * surface_up);
	float over = eye_over + dot(from, top);
	if (over > 0.0) {
		discard;
	}
	vec3 dir = normalize(from);
	vec3 dir_world = normalize(mat3(INV_VIEW_MATRIX) * dir);
	float raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	float len = 1e5;
	if (raw > 0.0) {
		vec4 p = INV_PROJECTION_MATRIX * vec4(ndc, raw, 1.0);
		len = length(p.xyz / p.w);
	}
	float mu = dot(dir_world, up_world);
	float deep = max(-eye_over, 0.0);
	vec3 behind = textureLod(screen_texture, SCREEN_UV, 0.0).rgb;
	float to_sun = dot(dir_world, water_sun);
	float climbs = dot(dir, top);
	vec2 step_at = vec2(dot(dir_world, east_world), dot(dir_world, north_world));
	vec2 slant = vec2(dot(water_sun, east_world), dot(water_sun, north_world)) / max(dot(water_sun, up_world), 0.3);
	if (bare_top && climbs > 1e-4 && len * climbs > -eye_over + 0.02) {
		// Past a surface with no mesh from below.
		len = -eye_over / climbs;
		vec3 n = normalize(top + 0.10 * (net(eye_at + step_at * len, int(LIGHT_WRAP), time_s) - 0.3) * vec3(1.0, 0.6, 0.0));
		float back = water_mirror(clamp(dot(dir, n), 0.0, 1.0));
		vec3 down = reflect(dir_world, up_world);
		behind = mix(behind, water_seen(vec3(0.0), 0.0, dot(down, up_world), 1e4, dot(down, water_sun), 1.0), back);
	} else if (raw > 0.0) {
		// Lit through the water over it, by what the waves made of the sun.
		float low = max(deep - mu * len, 0.0);
		float pixel = len * 0.002;
		float light = mix(1.0, focus(eye_at + step_at * len + slant * low, low), water_beam * (1.0 - smoothstep(0.15, 0.6, pixel)) * mix(1.0, smoothstep(2.0, 6.0, low), smoothstep(-0.25, -0.08, mu)));  // looking level or up: undersides, and the waves' own
		behind *= exp(-water_dims() * low) * light;
	}
	// The sunbeams: the same light, where it goes by in front of the eye.
	float shaft = 1.0;
	float reach = min(len, BEAMS_TO_M);
	if (water_beam > 0.05 && deep - mu * reach > -0.5) {
		float jitter = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))) + 5.588238 * fract(TIME * 7.13));
		float sum = 0.0, all = 0.0;
		for (int i = 0; i < BEAM_STEPS; i++) {
			float s = reach * (float(i) + jitter) / float(BEAM_STEPS);
			float low = max(deep - mu * s, 0.0);
			float w = exp(-(water_haze + water_take.g) * s);
			sum += w * beam(eye_at + step_at * s + slant * low, low);
			all += w;
		}
		shaft = sum / max(all, 1e-3);
	}
	ALBEDO = water_seen(behind, deep, mu, len, to_sun, shaft) * used_to;
	ALPHA = 1.0;
}
