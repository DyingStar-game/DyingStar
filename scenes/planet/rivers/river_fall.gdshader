shader_type spatial;
// The water that falls (RiverNetNative.Falls): sheets that leave the lip at the river's speed. Every drop keeps the look it had when it
// left: the pattern is read at the time each place's water went over the lip, so it falls as water does, faster and faster, and its
// threads draw out by themselves. Clear at the lip, white as it breaks up, in tatters further down. A second, looser layer hangs before it.
//
// Per vertex: UV (metres across, seconds since the lip), UV2 (metres fallen, the fall's height), CUSTOM0 (0 the middle .. 1 the edge, layer,
// how thick the water is, a number of its own), CUSTOM1 (its speed at the lip, half the river's width, how much a stone of the lip parts it there,
// how hard it has just struck the rock). Layer 0 the sheet, 1 the looser water before it, 2 a trickle down the rock beside it.
render_mode blend_mix, depth_draw_never, cull_disabled;

#include "res://scenes/_universe/environment/atmosphere_common.gdshaderinc"
#include "res://scenes/_universe/environment/weather_common.gdshaderinc"
#include "res://scenes/_universe/environment/dust_layer.gdshaderinc"
#include "res://scenes/_universe/environment/air_between.gdshaderinc"
#include "res://scenes/planet/clouds/cloud_shade.gdshaderinc"
#include "res://scenes/planet/rivers/river_spray.gdshaderinc"

// The clear water at the lip.
uniform vec3 lip_color : source_color = vec3(0.30, 0.42, 0.40);
// How much of it breaks into threads.
uniform float tatters : hint_range(0.0, 1.0) = 0.5;

varying vec4 kind;
varying vec4 way;
varying vec3 fall_air;  // the air before it, taken at each vertex: the sheet covers the screen for who stands at its foot
varying vec3 fall_t;


void vertex() {
	kind = CUSTOM0;
	way = CUSTOM1;
	vec3 view = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	POSITION = PROJECTION_MATRIX * vec4(spray_forward(view), 1.0);
	float dist = length(view);
	vec3 world_dir = normalize((INV_VIEW_MATRIX * vec4(view, 0.0)).xyz);
	vec2 screen = clamp(POSITION.xy / max(POSITION.w, 0.01) * 0.5 + 0.5, vec2(0.0), vec2(1.0));
	vec3 air;
	vec3 t;
	air_between(screen, screen * VIEWPORT_SIZE, world_dir, dist, air, t);
	if (clouds_on) {
		t *= cloud_shade(world_dir * dist);
		air *= cloud_air;
	}
	fall_air = air;
	fall_t = t;
}


void fragment() {
	float down = UV.y;
	float born = spray_time - down;
	float trickle = step(1.5, kind.y), loose = step(0.5, kind.y) * (1.0 - trickle);
	float dist = length(VERTEX);
	float close = 1.0 - smoothstep(14.0, 60.0, dist);
	float across = UV.x + kind.w * 97.0 + 3.7 * loose;
	// Pushed about by the air, more and more, a whole armful at a time: slowly from one place to the next, or its threads would curl up on themselves.
	across += (textureLod(spray_noise, vec2(across / 90.0, born * 0.07 + down * 0.03), 4.5).r - 0.5) * 0.55 * clamp(down, 0.0, 4.0);
	// Its masses, its strands, its threads: ever narrower, and all long, drawn out by the fall.
	float n1 = texture(spray_noise, vec2(across / 14.0, born * 0.42)).r;
	float n2 = texture(spray_noise, vec2(across / 3.3 + 0.37, born * 0.80)).r;
	vec2 at3 = vec2(across / 0.93 + 0.71, born * 0.95);
	float n3 = texture(spray_noise, at3).r;
	float n4 = mix(0.5, texture(spray_noise, vec2(across / 0.31 + 0.13, born * 1.30)).r, close);
	float broken = smoothstep(0.15, 1.7, down);
	float mass = clamp((0.42 * n1 + 0.58 * n2 - 0.5) * 2.1 + 0.5, 0.0, 1.0);
	float thread = clamp((0.62 * n3 + 0.38 * n4 - 0.5) * 2.2 + 0.5, 0.0, 1.0);
	float d = mix(0.60 * mass + 0.40 * thread, 0.66 * mass + 0.34 * thread, loose);
	float cut = mix(-0.30, 0.10 + 0.30 * tatters, broken) - 0.55 * (kind.z - 0.55) + 0.24 * loose;
	// A stone of the lip parts it: the gap closes little by little further down. Where it strikes the rock it bursts.
	cut += way.z * mix(1.0, 0.18, smoothstep(0.2, 2.4, down)) - 0.30 * way.w * (1.0 - loose);
	float soft_edge = mix(0.34, mix(0.13, 0.20, loose), close * broken);
	float cover = smoothstep(cut, cut + soft_edge, d);
	cover *= 1.0 - smoothstep(0.72, 1.0, kind.x + 0.55 * (0.5 - n2) * (0.4 + broken));
	// What has come away from it: drops, seen from near only.
	float drops = close * broken * smoothstep(0.70, 0.78, texture(spray_noise, vec2(across / 0.47 + 0.5, born * 5.0 + 0.2)).r) * smoothstep(cut - 0.45, cut, d);
	cover = max(cover, 0.75 * drops * (1.0 - smoothstep(0.8, 1.0, kind.x)));
	// A trickle: thin, whole at the top, beads lower, and it wanders.
	float mid = kind.x + 0.8 * (n2 - 0.5);
	float beads = smoothstep(0.30, 0.55, 0.5 * n3 + 0.5 * n1 + 0.25 * kind.z - 0.10 * smoothstep(0.5, 3.0, down));
	cover = mix(cover, (1.0 - smoothstep(0.10, 0.80, mid)) * beads * mix(0.25, 0.85, smoothstep(0.40, 0.62, 0.6 * n3 + 0.4 * n4)), trickle);
	float left = UV2.y - UV2.x;
	cover *= smoothstep(-0.35, -0.02, down + 0.15 * (n2 - 0.5));
	// It does not reach the pool as a curtain: it goes to pieces in the splash it raises there, the loose layer before.
	float splash = 0.8 + 0.045 * UV2.y;
	cover *= smoothstep(0.0, splash, left + 1.6 * splash * (0.6 * n3 + 0.4 * n2 - 0.5) - 1.5 * loose);
	float soft = clamp((spray_behind(SCREEN_UV, INV_PROJECTION_MATRIX) - dist) / mix(0.35, 2.0, loose), 0.0, 1.0);
	ALPHA = cover * mix(0.95, 0.46, loose) * mix(1.0, soft, smoothstep(0.1, 0.5, down) * (1.0 - trickle)) * smoothstep(0.3, 1.5, dist);
	if (ALPHA < 0.004) {
		discard;
	}
	float white = clamp(smoothstep(0.02, 0.55, down + 0.45 * (d - 0.55)) + way.w, loose, 1.0);
	white = mix(white, 0.35 + 0.4 * way.w, trickle);
	// The threads stand out, the furrows between them are in their shade.
	vec3 colour = mix(lip_color, spray_albedo * mix(mix(0.46, 0.60, loose), 1.0, clamp(0.35 * d + 0.75 * thread, 0.0, 1.0)), white);
	if (close > 0.0) {
		vec3 aside = dFdx(VERTEX) * dFdy(UV.y) - dFdy(VERTEX) * dFdx(UV.y);
		float size = length(aside);
		if (size > 1e-9) {
			aside *= (dFdx(UV.x) * dFdy(UV.y) - dFdy(UV.x) * dFdx(UV.y) < 0.0 ? -1.0 : 1.0) / size;
			NORMAL = normalize(NORMAL + aside * ((n3 - texture(spray_noise, at3 + vec2(0.03, 0.0)).r) * 7.0 * close * white));
		}
	}
	ALBEDO = colour * fall_t;
	EMISSION = fall_air;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
}


void light() {
	DIFFUSE_LIGHT += spray_lit(NORMAL, VIEW, LIGHT, LIGHT_COLOR * ATTENUATION, 0.45);
	DIFFUSE_LIGHT += LIGHT_COLOR * (LIGHT_IS_DIRECTIONAL ? spray_bounce / PI : 0.0);
}
