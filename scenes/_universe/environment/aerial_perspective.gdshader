shader_type spatial;
render_mode blend_mix, depth_test_disabled, depth_draw_never, cull_disabled, unshaded;

// Aerial perspective: the air BETWEEN the camera and whatever was drawn.
//
// A shader_type sky only paints where there is no geometry, so it can give the dome and nothing
// else. From orbit the planet is drawn by the terrain and the far-LOD spheres, and the limb — the
// bright rim of air over the edge of the disc — is geometry-covered pixels. On the ground the same
// integral is what turns distant relief blue. One pass, reading depth, covers both.
//
// It shares scatter() with sky.gdshader, so the dome and the limb cannot disagree: that seam is
// exactly what the two disjoint systems this replaces could never close.
#include "res://scenes/_universe/environment/atmosphere_common.gdshaderinc"
#include "res://scenes/_universe/environment/weather_common.gdshaderinc"
#include "res://scenes/_universe/environment/dust_sea_mie.gdshaderinc"
#include "res://scenes/_universe/environment/dust_sea_pattern.gdshaderinc"
#include "res://scenes/_universe/environment/orbit_view.gdshaderinc"
#include "res://scenes/_universe/environment/dust_sea.gdshaderinc"
#include "res://scenes/_universe/environment/dust_layer.gdshaderinc"
#include "res://scenes/_universe/environment/air_between.gdshaderinc"
#include "res://scenes/planet/clouds/cloud_shade.gdshaderinc"

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear;

// The dust sea's probe (DustSeaProbe): 0 the picture; 1 which branch each pixel took (red terrain, blue sky),
// as bright as the sea lets through; 2 the sea's light alone, over black.
uniform int sea_debug = 0;

// How far from the star (cosine) the grains' forward glow is told from the rest of the air's light.
const float HALO_EDGE = 0.7071;
const int HALO_TAPS = 24;

// The rock that hides the star from the eye: how much of the star's surroundings it covers (0..1), how far it stands (m).
varying flat vec2 star_rock;


// star_rock, from the depth round the star's place on the screen ([star]: its direction, view space). Off the screen: at the
// edge nearest to it, over a wider patch. From an orbit nothing hides it: the planet's shadow is scatter()'s own.
vec2 rock_before_star(mat4 projection, mat4 inv_projection, vec3 star) {
	vec2 at = star.z < -0.01 ? (projection * vec4(star, 0.0)).xy / -star.z : normalize(star.xy + 1e-5) * 10.0;
	vec2 seen = clamp(at, vec2(-0.98), vec2(0.98));
	vec2 reach = (0.035 + 0.1 * min(distance(at, seen), 1.0)) * vec2(projection[0][0], projection[1][1]);
	float hidden = 0.0;
	float far = 0.0;
	for (int i = 0; i < HALO_TAPS; i++) {
		float turn = 2.3999632 * float(i);
		vec2 tap = clamp(seen + reach * sqrt((float(i) + 0.5) / float(HALO_TAPS)) * vec2(cos(turn), sin(turn)), -0.99, 0.99);
		float depth = textureLod(depth_tex, tap * 0.5 + 0.5, 0.0).r;
		if (depth > 0.0) {
			vec4 rock = inv_projection * vec4(tap, depth, 1.0);
			hidden += 1.0;
			far += length(rock.xyz / rock.w);
		}
	}
	far /= max(hidden, 1.0);
	return vec2(hidden / float(HALO_TAPS) * (1.0 - smoothstep(25000.0, 50000.0, far)), far);
}


// [air], what the air scatters in before a surface [distance_m] away in [dir], without the glow round a star that a rock hides
// from the eye: the air before that rock, and beside it, lies in its shadow, which scatter() knows nothing of.
vec3 air_behind_rock(vec2 screen_uv, vec3 dir, float distance_m, vec3 air) {
	float mu = dot(dir, to_star);
	if (star_rock.x <= 0.0 || mu <= HALO_EDGE) {
		return air;
	}
	float reach = min(distance_m, 4.0 * star_rock.y);
	vec3 shaded = air;
	if (reach < distance_m) {
		vec3 through;
		air_alone(screen_uv, dir, reach, shaded, through);
	}
	float altitude = atmo_altitude(dir * reach * 0.5);
	float phase = mie_phase(mu, mie_g);
	vec3 grains = mie_beta * mie_albedo * mie_density(altitude) * phase;
	vec3 share = grains / max(grains + rayleigh_beta * rayleigh_density(altitude) * rayleigh_phase(mu), vec3(1e-12));
	return air - shaded * share * max(1.0 - mie_phase(HALO_EDGE, mie_g) / phase, 0.0) * star_rock.x;
}


// The dust sea's light [sea] behind the air in front of it: what it lets through of that light, and what it scatters
// itself, as over the land. [sea_t] what the sea lets through, [reach] how far its light comes from (sea_march).
vec3 sea_behind_air(vec2 screen_uv, vec3 dir, vec3 sea, float sea_t, float reach) {
	if (sea_t > 0.999) {
		return sea;
	}
	vec3 through;
	vec3 haze;
	air_alone(screen_uv, dir, reach, haze, through);
	// The air's table is coarse where it ends (its cells an eighteenth of the screen high, read 50 km away): a line across
	// the sea there, and bands before it. The pixel's own march takes over sooner.
	float past = smoothstep(0.5, 0.8, reach / max(aerial_lut_distance, 1.0));
	if (past > 0.0 && reach < aerial_lut_distance) {
		vec3 clear;
		haze = mix(haze, scatter(vec3(0.0), dir, reach, view_steps, light_steps, clear), past);
		through = mix(through, clear, past);
	}
	return sea * through + haze * (1.0 - sea_t);
}


// Full-screen triangle-of-a-quad: the mesh's own transform is ignored and the vertices are written
// straight in clip space, so this cannot be pushed off-screen or scaled wrong by its parent.
void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
	star_rock = rock_before_star(PROJECTION_MATRIX, INV_PROJECTION_MATRIX, (VIEW_MATRIX * vec4(to_star, 0.0)).xyz);
}


void fragment() {
	float depth = texture(depth_tex, SCREEN_UV).r;
	// Reverse-Z: 0 means nothing was drawn here, so this pixel is pure sky and sky.gdshader has
	// already integrated it. Adding the air a second time would double the horizon.
	// (Godot forbids an early `return` in a processor function, hence the branch.)
	if (depth <= 0.0) {
		// The sky behind is already drawn; the dust sea in front of it (its far reaches past the drawn
		// terrain, the whole overcast from inside it: the star's disc goes with it) and the wind's dust
		// nearest the eye (near and far: the horizon sinks into the dust like the far plains).
		vec3 sky_dir = normalize((INV_VIEW_MATRIX * vec4((INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, 0.0, 1.0)).xyz, 0.0)).xyz);
		float sea_t;
		float sea_reach;
		vec3 sea = sea_march(sky_dir, 1e12, FRAGCOORD.xy, sea_t, sea_reach);
		sea = sea_behind_air(SCREEN_UV, sky_dir, sea, sea_t, sea_reach);
		float dust_t;
		vec3 dust = dust_march(sky_dir, max(dust_range, dust_far_range), FRAGCOORD.xy, dust_t);
		vec3 front = dust + dust_t * sea;
		ALPHA = 1.0 - dust_t * sea_t;
		ALBEDO = ALPHA > 1e-4 ? front / ALPHA : vec3(0.0);
		if (sea_debug == 1) {
			ALBEDO = vec3(0.0, 0.0, 0.2 + 0.8 * sea_t);
			ALPHA = 1.0;
		} else if (sea_debug == 2) {
			ALBEDO = sea;
			ALPHA = 1.0;
		}
		ALPHA *= open_sky;
	} else {
		// View-space position of the drawn surface, then its distance and its world direction. The
		// camera is the origin of the atmosphere frame, so this direction and distance are all
		// scatter() needs — no world position, and therefore no ~3e10 coordinate, enters the shader.
		vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
		view.xyz /= view.w;
		float distance_to_surface = length(view.xyz);
		vec3 world_dir = normalize((INV_VIEW_MATRIX * vec4(view.xyz, 0.0)).xyz);

		vec3 transmittance;
		vec3 air;
		air_alone(SCREEN_UV, world_dir, distance_to_surface, air, transmittance);  // air_between.gdshaderinc
		air = air_behind_rock(SCREEN_UV, world_dir, distance_to_surface, air);

		// What the surface sent us, dimmed by the air it crossed, plus what that air scattered in; the
		// dust sea between the eye and the surface over that (dust_sea.gdshaderinc, DustSea); the wind's
		// dust, nearest the eye, over all (dust_layer.gdshaderinc, WeatherSky).
		float sea_t;
		float sea_reach;
		vec3 sea = sea_march(world_dir, distance_to_surface, FRAGCOORD.xy, sea_t, sea_reach);
		sea = sea_behind_air(SCREEN_UV, world_dir, sea, sea_t, sea_reach);
		float dust_t;
		vec3 dust = dust_march(world_dir, distance_to_surface, FRAGCOORD.xy, dust_t);
		vec3 ground = texture(screen_tex, SCREEN_UV).rgb;
		// A dusty body from an orbit (OrbitView): the dust's veil over its plateaus.
		float pixel_m = distance_to_surface * sea_pixel_rad;
		float from_orbit = orbit_on > 0.0 ? orbit_on * sea_far_share(pixel_m) : 0.0;
		if (from_orbit > 0.0) {
			vec3 dir_q = sea_frame * world_dir;
			vec3 up_there = normalize(sea_cam + sea_up * sea_radius + dir_q * distance_to_surface);
			ground = orbit_ground(ground, up_there, dir_q, sea_frame * to_star, sea_sun * sea_ms_gain, pixel_m, from_orbit);
		}
		if (clouds_on) {  // a planet with clouds: their shadow, and the haze lit by what they let through
			ground *= cloud_shade(world_dir * distance_to_surface);
			air *= cloud_air;
		}
		vec3 behind = (ground * transmittance + air * open_sky) * sea_t + sea * open_sky;
		ALBEDO = behind * dust_t + dust * open_sky;
		ALPHA = 1.0;
		if (sea_debug == 1) {
			ALBEDO = vec3(0.2 + 0.8 * sea_t, 0.0, 0.0);
		} else if (sea_debug == 2) {
			ALBEDO = sea;
		}
	}
}
