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
#include "res://scenes/_universe/environment/dust_sea.gdshaderinc"
#include "res://scenes/_universe/environment/dust_layer.gdshaderinc"
#include "res://scenes/_universe/environment/air_between.gdshaderinc"

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear;

// The dust sea's probe (DustSeaProbe): 0 the picture; 1 which branch each pixel took (red terrain, blue sky),
// as bright as the sea lets through; 2 the sea's light alone, over black.
uniform int sea_debug = 0;


// Full-screen triangle-of-a-quad: the mesh's own transform is ignored and the vertices are written
// straight in clip space, so this cannot be pushed off-screen or scaled wrong by its parent.
void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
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
		vec3 sea = sea_march(sky_dir, 1e12, FRAGCOORD.xy, sea_t);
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

		// What the surface sent us, dimmed by the air it crossed, plus what that air scattered in; the
		// dust sea between the eye and the surface over that (dust_sea.gdshaderinc, DustSea); the wind's
		// dust, nearest the eye, over all (dust_layer.gdshaderinc, WeatherSky).
		float sea_t;
		vec3 sea = sea_march(world_dir, distance_to_surface, FRAGCOORD.xy, sea_t);
		float dust_t;
		vec3 dust = dust_march(world_dir, distance_to_surface, FRAGCOORD.xy, dust_t);
		vec3 behind = (texture(screen_tex, SCREEN_UV).rgb * transmittance + air * open_sky) * sea_t + sea * open_sky;
		ALBEDO = behind * dust_t + dust * open_sky;
		ALPHA = 1.0;
		if (sea_debug == 1) {
			ALBEDO = vec3(0.2 + 0.8 * sea_t, 0.0, 0.0);
		} else if (sea_debug == 2) {
			ALBEDO = sea;
		}
	}
}
