shader_type sky;

// Physical sky dome. Replaces local_sky.gdshader, whose gradient was marked TEMPORARY in its own
// comments, and the extremely_fast_atmosphere addon that drew the halo from hand-painted gradient
// LUTs. Both are gone: ground and orbit are now one model with one set of constants.
//
// Nothing here decides what the sky looks like — atmosphere_common.gdshaderinc integrates it from
// the body's AtmosphereProfile. This file only says where the ray starts, adds the star's own disc,
// and lets the stars through.
#include "res://scenes/_universe/environment/atmosphere_common.gdshaderinc"

// The same starfield the system chart (F2) draws, so a constellation learnt on the chart is the one
// overhead. It is a pure function of a direction, which is why one file serves a quad and a dome.
#include "res://assets/shaders/starfield.gdshaderinc"
// The star itself: its surface, its spots, its corona.
#include "res://scenes/_universe/environment/space/star_surface.gdshaderinc"

// Angular DIAMETER of the star's disc, degrees, as seen from this body.
uniform float star_angular_diameter = 0.5;
// The local vertical, world, and the share of its height the disc keeps: low on the horizon the air bends its lower
// edge up more than the upper one (StarView.squash_at). 1 in space.
uniform vec3 star_up = vec3(0.0, 1.0, 0.0);
uniform float star_squash : hint_range(0.5, 1.0) = 1.0;
// How dim the disc is stored (StarView.FILTER_STORE): behind the solar filter it would pass what a half float holds.
uniform float star_store = 1.0;
// What the dust sea over the eye leaves of the disc (AtmosphereRenderer.star_disc_dust; 1 without the sea).
// The aerial pass dims the whole sky by the sea afterwards, but the disc is ~1e4 times brighter than the
// sky: what its blend leaves of 1e-8 was a bright dot under 12 optical depths of sea (2026-11-26).
uniform float star_disc_dust : hint_range(0.0, 1.0) = 1.0;

// Brightness of the starfield, driven by AtmosphereRenderer.
//
// This is the one value in the whole model that CANNOT be derived, and the reason is worth
// stating: a star is a point source far below one pixel, so what a shader draws for it has no
// physical radiance to match. Worse, dark adaptation NORMALISES the frame — at night the stars are
// most of what is in it, so scaling them physically does not dim them, it just moves the exposure
// until they come back. Setting this from the physics was tried and put the sky below the point
// where the eye stops opening, which erased the stars entirely. It is calibrated by eye instead.
uniform float star_brightness : hint_range(0.0, 4.0) = 0.05;
// How strongly a lit sky drowns the stars. This is eye adaptation, not radiometry: the stars really
// are still there at noon, which is why they are attenuated by the physical transmittance FIRST and
// only then washed out by the sky's own brightness.
uniform float star_wash : hint_range(0.0, 2000.0) = 200.0;

// The radiance cubemap that feeds ambient light and reflections is rendered over six faces every
// time the sky changes, so it gets a cheaper integration. Its job is an average, not a horizon.
uniform int cubemap_view_steps = 12;
uniform int cubemap_light_steps = 4;
// The clouds all round the eye by direction, for the light the sky sends (CloudSky); the eye's own are drawn over the frame.
uniform bool clouds_on = false;
uniform sampler2D cloud_dome : filter_linear, repeat_enable;


void sky() {
	vec3 transmittance;
	int steps_v = AT_CUBEMAP_PASS ? cubemap_view_steps : view_steps;
	int steps_l = AT_CUBEMAP_PASS ? cubemap_light_steps : light_steps;
	// The camera is the origin of the frame: AtmosphereRenderer already subtracted its world position
	// in double precision, so planet_center carries the offset and no ~3e10 coordinate reaches here.
	vec3 air = scatter(vec3(0.0), EYEDIR, 1.0e30, steps_v, steps_l, transmittance);

	// The star's disc, seen through whatever air lies in front of it. Its radiance is its irradiance
	// spread over its solid angle, so a distant dim star and a close bright one both come out right.
	// What one pixel spans, as an angle: the edge of the disc fades over it, and what is finer is not drawn.
	float pixel = max(length(dFdx(EYEDIR)), length(dFdy(EYEDIR)));
	float radius = radians(star_angular_diameter) * 0.5;
	float sin_radius = sin(radius);
	float along = dot(EYEDIR, to_star);
	vec3 off_star = EYEDIR - to_star * along;
	vec3 star_rise = star_up - to_star * dot(star_up, to_star);
	star_rise /= max(length(star_rise), 1.0e-4);
	off_star += star_rise * dot(off_star, star_rise) * (1.0 / star_squash - 1.0);
	float sin_angle = length(off_star);
	// Never in the ambient cubemap, for two independent reasons.
	//
	// DOUBLE COUNTING: the disc's radiance is star_irradiance / solid_angle, so integrating it over
	// the sky gives back the star's FULL irradiance -- which PlayerSunLight's DirectionalLight
	// already delivers. Letting both through lights everything twice.
	//
	// AND THE CUBEMAP HAS NO TERRAIN: it is rendered over six faces including the one pointing
	// down, and nothing there knows the planet is in the way. At night the star sits in that face,
	// attenuated only by the short path to the ground, so the world ends up lit from below by a
	// star that has set. That is the light that survived turning the moons off.
	if (along > 0.0 && sin_angle < sin_radius * 14.0 + pixel && star_irradiance > 0.0 && !AT_CUBEMAP_PASS) {
		float half_sin = sin(radius * 0.5);
		float mean = star_irradiance * sky_exposure / max(4.0 * PI_F * half_sin * half_sin, 1.0e-12);
		vec3 toward = off_star / max(sin_angle, 1.0e-9);
		float disc = clamp((sin_radius - sin_angle) / pixel + 0.5, 0.0, 1.0);
		vec3 star = vec3(0.0);
		if (disc > 0.0) {
			float mu;
			vec3 normal = star_normal(to_star, toward, sin_angle, sin_radius, mu);
			// How far the surface is along this ray, in star radii: near it, far less than its centre.
			float reach = (along - sqrt(max(sin_radius * sin_radius - sin_angle * sin_angle, 0.0))) / sin_radius;
			star = star_color * star_photosphere(normal, mu, pixel * reach) * disc;
		}
		if (disc < 1.0) {
			vec3 line;
			float corona = star_corona(max(sin_angle / sin_radius, 1.0), toward, line);
			star += (star_color * corona + line) * (1.0 - disc);
		}
		star *= mean * star_store * transmittance * star_disc_dust;
		// A half float ends at 65504: past it the frame would hold an infinity.
		air += star * min(1.0, 6.0e4 / max(max(star.r, max(star.g, star.b)), 1.0));
	}

	// Stars sit outside the atmosphere, so the same transmittance dims them — that is why they fade
	// out through dusk instead of snapping on at sunset, and why they burn at full strength in space
	// where the integral returns nothing and the transmittance is 1.
	float sky_luminance = dot(air, vec3(0.2126, 0.7152, 0.0722));
	vec3 stars = sf_starfield(EYEDIR) * star_brightness * transmittance;
	if (along > 0.0) {
		stars *= clamp((sin_angle - sin_radius) / pixel + 0.5, 0.0, 1.0);  // none shows through the disc
	}

	// The stars are drawn for the EYE, never for the light. This same function also renders the
	// radiance cubemap that feeds ambient light and reflections, and star_brightness is explicitly
	// NOT radiometric -- it is calibrated against eye adaptation, as the uniform above says. Letting
	// it through made the whole night sky an ambient source: at night `air` is nearly zero, so the
	// wash-out term vanishes and the starfield arrives at full strength, lighting the terrain and
	// the buildings from every direction at once. That is what read as everything being backlit.
	//
	// Real starlight is around 1e-4 lux against 0.25 for a full moon: it lights nothing. The moons
	// do the lighting, through MoonLights, where it can be reasoned about.
	if (AT_CUBEMAP_PASS) {
		stars = vec3(0.0);
	}

	COLOR = air + stars / (1.0 + sky_luminance * star_wash);
	if (AT_CUBEMAP_PASS && clouds_on) {
		vec4 clouds = textureLod(cloud_dome, vec2(atan(EYEDIR.z, EYEDIR.x) / TAU + 0.5, clamp(acos(clamp(EYEDIR.y, -1.0, 1.0)) / PI, 0.008, 0.992)), 0.0);
		COLOR = COLOR * (1.0 - clouds.a) + clouds.rgb;
	}
}
