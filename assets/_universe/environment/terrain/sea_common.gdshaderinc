// What every material of the level sea shares (PlanetData.sea_surface, PlanetChunk.add_sea_surface): the optics
// of the water, the sun's glint off a sea roughened by the wind, the small ripples drawn near the camera, and
// the light the sea gives itself from afar. Included by the bench's techniques (docs/SEA.md, Optics):
// sea_surface (C, opaque), sea_refraction (A, alpha-1 transparent), sea_coverage (B, premultiplied). One
// include, so the glint, the Fresnel and the water's colour are the same near (Godot's sun, light()) and on
// the celestial layer (self-lit, EMISSION): no step in brightness from the beach to orbit.
//
// Units follow the ground's (terrain_far_light): a Godot light's LIGHT_COLOR is pi x its energy, the
// irradiance a Lambert ground divides by pi; from afar the star's irradiance is pi x star_light_energy.
//
// Per vertex (PlanetChunk.add_sea_surface): UV.x = depth (m, negative on land), UV.y = the same on the parent's
// shape (LOD morph), CUSTOM2 = the morph step, NORMAL = the radial.
#include "res://assets/_universe/environment/terrain/terrain_far_light.gdshaderinc"
// The atmosphere's own sky (scatter(), the dome's: sky.gdshader), for what the sea mirrors: its uniforms are the
// aerial pass's, handed over every frame (AtmosphereRenderer.share_aerial, PlanetSea.read_settings).
#include "res://scenes/_universe/environment/atmosphere_common.gdshaderinc"
// The waves (ocean step 3): Gerstner, baked FFT or GPU FFT, and the near displaced mesh's hand-over.
#include "res://scenes/planet/clouds/cloud_shade.gdshaderinc"
#include "res://assets/_universe/environment/terrain/sea_waves.gdshaderinc"
#include "res://assets/_universe/environment/terrain/sea_sheet.gdshaderinc"
#include "res://assets/_universe/environment/terrain/sea_wake.gdshaderinc"

// The near displaced mesh (SeaNearPatch): its tangent basis (planet frame) and where its centre stands from the
// bathymetry's (m); the bathymetry (water depth, m, over sea_bathy_span metres a side, centred) and its grid.
instance uniform vec3 sea_patch_e1 : instance_index(12);
instance uniform vec3 sea_patch_e2 : instance_index(13);
instance uniform vec3 sea_bathy_offset : instance_index(14);
uniform sampler2D sea_bathy : filter_linear, repeat_disable;
uniform float sea_bathy_span = 0.0;
// The axes it was laid along (planet frame): not the patch's, which turn with the wind.
uniform vec3 sea_bathy_e1 = vec3(1.0, 0.0, 0.0);
uniform vec3 sea_bathy_e2 = vec3(0.0, 0.0, 1.0);
uniform int sea_patch_grid = 64;
uniform float sea_patch_finest = 0.125;

// Must match `_wrap` in planet_terrain.gd: chunk_origin_mod wraps every SEA_WRAP metres.
const float SEA_WRAP = 8192.0;
const float SEA_PI = 3.14159265359;
// Water's refractive index (fresh to sea water, visible light).
const float SEA_IOR = 1.333;
// The lowest height (rad) a mirrored ray is given over the horizon (one under it would meet the next wave, which
// mirrors the sky again): 0.17 degrees, inside the horizon's bright band, and clear of the ground in float32.
const float SEA_SKY_MIN_UP = 0.003;
// The drawn ripples: three octaves of gradient noise, cell sizes dividing SEA_WRAP (so they close over the
// wrap), slope variance shared equally. Gradient noise of unit amplitude on a unit cell has a slope variance
// of 0.248 along each axis (measured, 4e5 samples).
const int SEA_OCTAVES = 3;
const float SEA_CELL[SEA_OCTAVES] = float[](4.0, 1.0, 0.25);
const float SEA_NOISE_SLOPE_VAR = 0.248;

group_uniforms water;
// How fast the water swallows each channel (1/m), red first: pure, clear ocean water (Nova body/sea_absorption_*).
uniform vec3 absorption_per_m = vec3(0.35, 0.06, 0.015);
// The water's backscattering in blue (1/m); green and red scatter less, as wavelength^-4.3 (Nova
// body/sea_backscatter_m). It gives the deep water its own colour: R = 0.33 b / (a + b) per channel.
uniform float backscatter_per_m = 0.003;
uniform float plankton : hint_range(0.0, 8.0) = 1.0;
// The sea bed where no picture of it exists (C, and every technique from afar): wet sand.
uniform vec3 bed_color : source_color = vec3(0.50, 0.46, 0.38);
// The water's edge fades over this depth (m), its reflection with it. A water film mirrors like deep water (the
// Fresnel term does not depend on the depth): 3 mm, about 1 m of a 0.28 % beach, keeps the waterline a visible
// edge (step 2's 3 cm spread it over 10 m and the shallows read as damp sand).
uniform float shore_soft_m : hint_range(0.0, 0.5) = 0.003;
group_uniforms;

group_uniforms surface;
// The wind over the sea: world direction (xyz, unit) and speed (w, m/s), set every second by PlanetTerrain
// from the weather (or Nova's body/sea_wind_mps). It sets the slope variance (Cox and Munk 1954).
uniform vec4 sea_wind = vec4(1.0, 0.0, 0.0, 7.0);
// Share of the wind's slope variance carried by the drawn ripples where they are resolved (the rest stays
// in the statistical glint): 0 = no ripples at all, a mirror smoothed by statistics only.
uniform float ripple_share : hint_range(0.0, 1.0) = 0.3;
// Speed of the ripples' drift and change (1 = their gravity-wave speed).
uniform float ripple_speed : hint_range(0.0, 4.0) = 1.0;
// The sun's glint: 0 = anisotropic Cox-Munk slopes (Gaussian, Smith masking), 1 = Godot-like GGX of the
// same variance (isotropic, heavier tail): the bench's comparison.
uniform int glint_model : hint_range(0, 1) = 0;
// The sky the sea mirrors: 1 = the atmosphere's own (scatter() along the reflected ray, as the dome draws it: the
// horizon's band right), 0 = Godot's radiance map through SPECULAR (blurred at the horizon, where its lower half,
// the ground, darkens a grazing sea: the bench's comparison).
uniform int sky_reflection : hint_range(0, 1) = 1;
// Samples along the reflected ray (the dome takes view_steps).
uniform int sky_reflection_steps : hint_range(2, 32) = 10;
group_uniforms;

// Seconds, from the game (PlanetTerrain, wrapped every 65536 s): the ripples' clock.
uniform float sea_time = 0.0;
// To look into the sea, never set by the game: what the sea shows instead of itself, unlit and unhazed by the water's
// own air. 0 = the sea; 1 = the Fresnel reflectance (grey); 2 = the sky mirrored, raw radiance; 3 = the depth
// (1 = 4 m); 4 = the elevation of the mirrored ray (1 = 10 degrees); 5 = the cosine to the eye x 10; 6, 7 (C):
// the far emission, the body x 10; 8, 9: the sky marched from the camera; 10: the air's up against the ground's.
// Ocean step 5 (A): 11 the air and the wind's dust in front of the water alone; 12 the sky's reflection alone (through
// that air); 13 the bed seen through the water alone; 14 the foam's cover; 15 the mirrored ray's spread (sigma x 2).
uniform int sea_debug : hint_range(0, 15) = 0;

group_uniforms far_water;
// The sky's radiance over the sea from afar (where no sky reflection of Godot's is right: the celestial layer,
// and the local one past a few hundred km), by day: reflected at the Fresnel, and lighting the water's body.
uniform vec3 far_sky_color : source_color = vec3(0.36, 0.55, 0.85);
uniform float far_sky_energy : hint_range(0.0, 4.0) = 0.35;
// Scale of the glint from afar (1 = the same as near).
uniform float far_glint_energy : hint_range(0.0, 8.0) = 1.0;
group_uniforms;

group_uniforms near_shore;
// Ocean step 5. The ripples shorter than the finest wave drawn (W1..W3), near the camera, where a pixel holds them
// (Nova body/sea_fine_ripples): their share of the statistical slopes there. 0 = none (step 4).
uniform float fine_ripple_share : hint_range(0.0, 1.0) = 0.0;
// The sky the sea mirrors read from a table (SeaSkyLut, the atmosphere's sky from the sea under the camera, the wind's
// dust in it), blurred by the slopes no wave draws (Nova body/sea_sky_blur): 1; 0 = marched per pixel, a mirror (step 4).
uniform int sea_sky_blur = 0;
uniform sampler2D sea_sky_lut : filter_linear, repeat_disable;
// The clouds all round the eye (CloudSky): their light, how much they hide.
uniform sampler2D cloud_dome : filter_linear, repeat_enable, hint_default_black;
// Where the table was taken (camera-relative), its up and the sun's azimuth there (world, unit), and how far from it the
// table serves (m): past it, the sky is marched as before.
uniform vec3 sea_sky_lut_origin = vec3(0.0);
uniform vec3 sea_sky_lut_up = vec3(0.0, 1.0, 0.0);
uniform vec3 sea_sky_lut_sun = vec3(1.0, 0.0, 0.0);
uniform float sea_sky_lut_range = 0.0;
// 1 on the material whose sea can draw the swash (A: it reads the depth buffer): the sea's mesh is lifted over the
// beach (a shell) and each pixel finds its own water level under it.
uniform int shore_shell = 0;
group_uniforms;

// The table's blur levels: the spread (rad, one sigma) of the mirrored ray's height (SeaSkyLut.SIGMAS).
const int SEA_LUT_LEVELS = 5;
const float SEA_LUT_SIGMA[SEA_LUT_LEVELS] = float[](0.0, 0.04, 0.1, 0.25, 0.6);
// The shell over the beach: this far over the bed (m), wherever the bed is less than this under the still water.
const float SEA_SHELL_M = 0.3;
// The highest the swash may run (m over the still water): the chunks keep their sea up to sea_shore_band_m (tarsis_4:
// 1.8 m since ocean step 6, the berm of its computed beach; R2 reaches 1.4 m at 15 m/s on a 5 % face).
const float SEA_SWASH_TOP_M = 1.75;

varying float sea_depth;
// The depth's gradient along the surface (model frame, toward the sea; its length the bed's slope), and how far the
// drawn surface stands over the still water (m) and how much of that is the shell's lift.
varying vec3 sea_grad;
// The smooth bed the shore's bores travel over (the near mesh: tiles alone, smoothed; -1 on the chunks' sea).
varying float sea_shore_depth;
// Ocean step 6: the computed beach under the near mesh (its bathymetry's B, A): the signed distance to the waterline (m,
// positive inland) and the exported slope (tan); x = 1e6 where there is none (the chunks' sea).
varying vec2 sea_beach;
varying float sea_drawn_h;
varying float sea_lift;
varying vec3 sea_wrap;
varying vec3 sea_up_model;
varying float sea_cam_dist;
varying vec3 sea_radial_world;
// From fragment to light(): the glint's statistics (wind tangent in view space, unresolved slope variance
// upwind and crosswind) and what the air between the eye and the surface lets through (1 when the aerial
// pass does it).
varying vec3 sea_wind_view;
varying vec2 sea_lobe;
varying vec3 sea_air_t;
// The foam, which takes the glint away where it lies.
varying float sea_foam_v;
// How much of a crest stands here for the sun to shine through (0..1), and the colour it comes out.
varying float sea_crest_v;
uniform vec3 crest_tint : source_color = vec3(0.20, 0.60, 0.62);
uniform float crest_glow : hint_range(0.0, 2.0) = 0.30;


// The LOD morph of a sea vertex, and the depth there (Godot lets only vertex() itself write varyings:
// SEA_VERTEX below does the rest).
float sea_morph_vertex(inout vec3 vertex, vec2 uv, vec4 custom2) {
	int edges = int(custom2.w + 0.5);
	float morph = (edges & ~lod_morph_edges) == 0 ? lod_morph : 0.0;
	vertex += custom2.xyz * morph;
	return mix(uv.x, uv.y, morph);
}

// The near mesh's point at grid [param g] (m, its tangent plane) on the sphere at the sea level, model frame
// (relative to its centre), and the water depth there (the bathymetry; deep where it has none yet).
vec3 sea_patch_base(vec2 g, out float depth, out vec3 grad, out float smooth_depth, out vec2 beach) {
	vec3 up0 = normalize(chunk_center_local);
	float r = length(chunk_center_local);
	float g2 = dot(g, g);
	// normalize(C + q) R - C for q tangent, as a series in g / R (float32 cannot take sqrt(R^2 + g^2) - R).
	float s1 = g2 / (2.0 * r * r);
	vec3 p = (sea_patch_e1 * g.x + sea_patch_e2 * g.y) * (1.0 - s1) - up0 * (r * s1 * (1.0 - 0.75 * g2 / (r * r)));
	depth = 100.0;
	smooth_depth = 100.0;
	grad = vec3(0.0);
	beach = vec2(1e6, 0.0);
	if (sea_bathy_span > 0.0) {
		vec3 b = p + sea_bathy_offset;
		vec2 uv = vec2(dot(b, sea_bathy_e1), dot(b, sea_bathy_e2)) / sea_bathy_span + 0.5;
		vec4 dd = textureLod(sea_bathy, uv, 0.0);
		depth = dd.r;
		smooth_depth = dd.g;
		if (shore_v6 == 1 && shore_dean.x > 0.0 && dd.b < 1e5) {
			// Ocean step 6, over the computed beach: toward the sea down the distance to the waterline (B, smooth), the
			// bed's slope from the drawn depth over one texel each side (31 m: the beach face and the foreshore).
			beach = dd.ba;
			float du = 1.0 / float(textureSize(sea_bathy, 0).x);
			vec4 ex = textureLod(sea_bathy, uv + vec2(du, 0.0), 0.0) - textureLod(sea_bathy, uv - vec2(du, 0.0), 0.0);
			vec4 ey = textureLod(sea_bathy, uv + vec2(0.0, du), 0.0) - textureLod(sea_bathy, uv - vec2(0.0, du), 0.0);
			vec3 toward_sea = -(sea_bathy_e1 * ex.b + sea_bathy_e2 * ey.b);
			float bed = length(vec2(ex.r, ey.r)) / (2.0 * du * sea_bathy_span);
			grad = length(toward_sea) > 1e-6 ? normalize(toward_sea) * max(bed, 1e-4) : vec3(0.0);
		} else if (shore_mode > 0) {
			// The bed's slope from the bathymetry, over eight of its texels (256 m): the shore's phase is the depth's
			// phase over the slope, and a slope changing from texel to texel bends the crests.
			float du = 4.0 / float(textureSize(sea_bathy, 0).x);
			float dx = textureLod(sea_bathy, uv + vec2(du, 0.0), 0.0).g - textureLod(sea_bathy, uv - vec2(du, 0.0), 0.0).g;
			float dy = textureLod(sea_bathy, uv + vec2(0.0, du), 0.0).g - textureLod(sea_bathy, uv - vec2(0.0, du), 0.0).g;
			grad = (sea_bathy_e1 * dx + sea_bathy_e2 * dy) / (2.0 * du * sea_bathy_span);
		}
	}
	return p;
}


// The shell's lift at a point of the sea drawn [param drawn_h] m over the still water, over a bed [param depth] m under
// it: up to SEA_SHELL_M over the bed, where the swash can reach (technique A, shore_shell).
float sea_shell_lift(float depth, float drawn_h) {
	if (shore_shell == 0 || shore_swash == 0 || shore_mode == 0 || sea_waves == 0) {
		return 0.0;
	}
	return max(SEA_SHELL_M - depth - drawn_h, 0.0);
}


// The near mesh's displaced point at grid [param g]: the waves at full weight close in, faded out before the
// hand-over line, filtered by the mesh's spacing there (4 Chebyshev radius / grid, the same either side of a ring
// edge); over the beach the shell's lift (not faded: the swash is there at any distance). [param height] the drawn
// height over the still water, [param lift] the lift's part of it.
vec3 sea_patch_point(vec2 g, out float height, out float lift) {
	float depth;
	vec3 grad;
	float smooth_depth;
	vec2 beach;
	vec3 base = sea_patch_base(g, depth, grad, smooth_depth, beach);
	float spacing = max(4.0 * max(abs(g.x), abs(g.y)) / float(sea_patch_grid), sea_patch_finest);
	float fade = 1.0 - smoothstep(0.5 * sea_patch_radius, 0.85 * sea_patch_radius, length(g));
	vec3 up = normalize(chunk_center_local + base);
	height = 0.0;
	vec3 p = base;
	if (fade > 0.0 && sea_waves != 0) {
		SeaWave w = sea_wave_full(chunk_origin_mod + base, up, spacing, depth, grad, false, smooth_depth, beach);
		vec3 d = (w.disp + up * w.h) * fade;
		height = dot(d, up);
		p += d;
	}
	lift = sea_shell_lift(depth, height);
	height += lift;
	return p + up * lift;
}


// The whole of every technique's vertex(). The near mesh (sea_patch): its grid (VERTEX.xz) onto the sphere and
// displaced; an odd vertex of a ring's outer edge (UV2 = the offset to its even neighbours) at their mean, on the
// coarser ring's edge. The chunks' sea: its LOD morph. sea_wrap and sea_up_model are the UNDISPLACED point (the
// fragment evaluates the waves where the vertex came from).
#define SEA_VERTEX \
	if (sea_patch > 0.5) { \
		vec2 sea_g = VERTEX.xz; \
		float sea_d; \
		vec3 sea_gr; \
		float sea_sd; \
		vec2 sea_bx; \
		vec3 sea_base = sea_patch_base(sea_g, sea_d, sea_gr, sea_sd, sea_bx); \
		sea_depth = sea_d; \
		sea_shore_depth = sea_sd; \
		sea_beach = sea_bx; \
		sea_grad = sea_gr; \
		sea_wrap = chunk_origin_mod + sea_base; \
		sea_up_model = chunk_center_local + sea_base; \
		float sea_h0; \
		float sea_l0; \
		if (dot(UV2, UV2) > 0.0) { \
			float sea_h1; \
			float sea_l1; \
			VERTEX = 0.5 * (sea_patch_point(sea_g + UV2, sea_h0, sea_l0) + sea_patch_point(sea_g - UV2, sea_h1, sea_l1)); \
			sea_h0 = 0.5 * (sea_h0 + sea_h1); \
			sea_l0 = 0.5 * (sea_l0 + sea_l1); \
		} else { \
			VERTEX = sea_patch_point(sea_g, sea_h0, sea_l0); \
		} \
		sea_drawn_h = sea_h0; \
		sea_lift = sea_l0; \
		NORMAL = normalize(sea_up_model); \
	} else { \
		sea_depth = sea_morph_vertex(VERTEX, UV, CUSTOM2); \
		sea_grad = CUSTOM1.xyz; \
		sea_shore_depth = -1.0; \
		sea_beach = vec2(1e6, 0.0); \
		sea_wrap = chunk_origin_mod + VERTEX; \
		sea_up_model = chunk_center_local + VERTEX; \
		sea_lift = sea_shell_lift(sea_depth, 0.0); \
		sea_drawn_h = sea_lift; \
		VERTEX += normalize(sea_up_model) * sea_lift; \
	} \
	sea_radial_world = far_light_radial(MODEL_MATRIX, VERTEX); \
	sea_cam_dist = far_light_cam_dist(MODELVIEW_MATRIX, VERTEX);


// The hand-over between the near mesh and the chunks' sea: true where THIS surface must not draw (the chunks'
// sea within sea_patch_radius of the camera, horizontally; the near mesh beyond). The same test on both sides.
bool sea_handed_over(vec3 vertex_view, mat4 view_matrix) {
	if (sea_patch_radius <= 0.0) {
		return sea_patch > 0.5;
	}
	vec3 up = normalize((view_matrix * vec4(sea_radial_world, 0.0)).xyz);
	float d = length(vertex_view - up * dot(vertex_view, up));
	return sea_patch > 0.5 ? d >= sea_patch_radius : d < sea_patch_radius;
}


// Unpolarised reflectance of a flat water surface lit at [param c] (cosine of incidence, from the air).
float sea_fresnel(float c) {
	c = clamp(c, 0.0, 1.0);
	float ct = sqrt(max(1.0 - (1.0 - c * c) / (SEA_IOR * SEA_IOR), 0.0));
	float rs = (c - SEA_IOR * ct) / (c + SEA_IOR * ct);
	float rp = (SEA_IOR * c - ct) / (SEA_IOR * c + ct);
	return 0.5 * (rs * rs + rp * rp);
}


// Cosine of the refracted ray under the surface for a ray at [param c] above it (Snell).
float sea_refracted_cos(float c) {
	return sqrt(max(1.0 - (1.0 - c * c) / (SEA_IOR * SEA_IOR), 0.0));
}


// The SPECULAR at which Godot's reflection of the sky (its split-sum approximation, Karis 2014, at
// [param roughness] and [param nv]) gives [param target] of the sky: the exact Fresnel through Godot's sky
// reflection. Godot's F0 = 0.16 SPECULAR^2, and below F0 = 0.02 its grazing term scales down by 50 F0.
float sea_specular_for(float target, float roughness, float nv) {
	vec4 r = roughness * vec4(-1.0, -0.0275, -0.572, 0.022) + vec4(1.0, 0.0425, 1.04, -0.04);
	float a004 = min(r.x * r.x, exp2(-9.28 * nv)) * r.x + r.y;
	vec2 env = vec2(-1.04, 1.04) * a004 + r.zw;
	float at_002 = 0.02 * env.x + env.y;
	float f0 = target >= at_002 ? 0.02 + (target - at_002) / max(env.x, 1e-4)
			: target / max(env.x + 50.0 * env.y, 1e-4);
	return sqrt(clamp(f0, 0.0, 0.16) / 0.16);
}


// Slope variance of the sea upwind (x) and crosswind (y) at [param wind] m/s: Cox and Munk's clean-surface fit
// (total 0.003 + 5.12e-3 U), its calm-water 0.003 shared by both axes.
vec2 sea_slope_variance(float wind) {
	float u = max(wind, 0.0);
	return vec2(0.0015 + 3.16e-3 * u, 0.0015 + 1.92e-3 * u);
}


// What the water sends back of the light that enters it, very deep, per channel (two-flow, Morel):
// R = 0.33 b / (a + b), b the backscattering, wavelength^-4.3 from blue. Pure water alone would be a royal blue no sea has: what lives in it
// takes the blue and sends every colour back (plankton: 1 = a quarter of a milligram of chlorophyll in a cubic metre, the open ocean's).
vec3 sea_deep_reflectance() {
	vec3 b = backscatter_per_m * vec3(0.205, 0.422, 1.0) + 0.0008 * plankton;
	return 0.33 * b / (absorption_per_m + vec3(0.002, 0.008, 0.022) * plankton + b);
}


// The water under foam: full of bubbles, a milky turquoise ([param bubbles] 0..1).
vec3 sea_bubbled(vec3 water, float bubbles) {
	return mix(water, 0.22 * exp(-3.0 * absorption_per_m), bubbles);
}


// What comes out of water [param depth] m deep over a bed of [param bed] albedo, lit at the refracted
// cosines [param mu_sun] and seen at [param mu_view]: the bed through the water down and back up
// (Beer-Lambert), and the water's own colour for what it took. As an albedo, lit like the ground.
vec3 sea_water_column(vec3 bed, float depth, float mu_sun, float mu_view, out vec3 through) {
	vec3 b = backscatter_per_m * vec3(0.205, 0.422, 1.0);
	float path = max(depth, 0.0) * (1.0 / max(mu_sun, 0.2) + 1.0 / max(mu_view, 0.2));
	through = exp(-(absorption_per_m + b) * path);
	return bed * through + sea_deep_reflectance() * (1.0 - through);
}


// --- the ripples: gradient noise, periodic, with its derivative ----------------------------------------------

uint sea_hash(uint h) {
	h = h * 747796405u + 2891336453u;
	h = ((h >> ((h >> 28u) + 4u)) ^ h) * 277803737u;
	return (h >> 22u) ^ h;
}


vec3 sea_gradient(ivec3 c, int period, uint salt) {
	ivec3 p = ivec3(mod(vec3(c), float(period)));  // float mod: GLSL's % is undefined on negatives
	uint h = sea_hash(uint(p.x) ^ sea_hash(uint(p.y) ^ sea_hash(uint(p.z) ^ salt)));
	vec3 g = vec3(float(h & 1023u), float((h >> 10u) & 1023u), float((h >> 20u) & 1023u)) / 511.5 - 1.0;
	return normalize(g + 1e-4);
}


// Gradient noise of period [param period] cells at [param x] (in cells): its derivative, in cells^-1.
vec3 sea_noise_slope(vec3 x, int period, uint salt) {
	vec3 i = floor(x);
	vec3 f = x - i;
	ivec3 c = ivec3(i);
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	vec3 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
	vec3 d = vec3(0.0);
	for (int k = 0; k < 8; k++) {
		vec3 o = vec3(float(k & 1), float((k >> 1) & 1), float((k >> 2) & 1));
		vec3 g = sea_gradient(c + ivec3(o), period, salt);
		float v = dot(g, f - o);
		vec3 w = mix(1.0 - u, u, o);
		vec3 dw = mix(-du, du, o);
		d += g * (w.x * w.y * w.z) + vec3(dw.x * w.y * w.z, w.x * dw.y * w.z, w.x * w.y * dw.z) * v;
	}
	return d;
}


// The drawn ripples' slope (model frame, along the surface) at [param pos] (wrapped metres), seen with pixels
// [param footprint] m wide; [param resolved] the slope variance they carry there. [param up] the radial,
// [param wind_t] the wind's unit direction along the surface. An octave a pixel cannot hold (< 4 pixels a cell)
// is not drawn: its variance stays in the glint's statistics.
// One octave of drawn ripples of cell [param cell] m (a divisor of SEA_WRAP) at [param pos]: its slope (model frame,
// along the surface), carrying [param share] of slope variance where a pixel [param footprint] m wide holds it (4
// pixels a cell), times [param amp_k] (its depth limit). [param resolved] gets the variance it drew. [param k] the
// upwind / crosswind stretch, [param speed] its drift (m/s), [param salt] its noise.
vec3 sea_ripple_octave(vec3 pos, float cell, float footprint, vec3 up, vec3 wind_t, vec2 k, float share, float amp_k,
		float speed, uint salt, int o, out float resolved) {
	resolved = 0.0;
	float seen = clamp(cell / max(footprint * 4.0, 1e-4) - 1.0, 0.0, 1.0);
	if (seen <= 0.0 || share <= 0.0 || amp_k <= 0.0) {
		return vec3(0.0);
	}
	// Height amplitude giving this octave its share of the slope variance (two axes along the surface).
	float amp = cell * sqrt(share / (2.0 * SEA_NOISE_SLOPE_VAR));
	int period = int(SEA_WRAP / cell + 0.5);
	// Two layers drifting downwind, each faded in and out over the time it takes to drift a cell, their weights'
	// squares summing to one: the ripples change without sliding as a whole and without pulsing.
	float phase = sea_time * speed / cell;
	vec3 g = vec3(0.0);
	for (int layer = 0; layer < 2; layer++) {
		float t = fract(phase + 0.5 * float(layer));
		float w = layer == 0 ? sin(SEA_PI * t) : abs(cos(SEA_PI * fract(phase)));
		vec3 drift = wind_t * (t * cell);
		vec3 x = (pos - drift) / cell + vec3(float(layer) * 17.31, float(o) * 5.17, 0.0);
		g += w * sea_noise_slope(x, period, salt + uint(layer) * 2654435761u);
	}
	g *= amp / cell * seen * amp_k;
	g -= up * dot(g, up);
	vec3 cross_t = cross(up, wind_t);
	resolved = share * seen * amp_k * amp_k;
	return wind_t * (dot(g, wind_t) * k.x) + cross_t * (dot(g, cross_t) * k.y);
}


// The upwind / crosswind stretch of drawn ripples for a slope variance [param variance] (Cox-Munk's ratio).
vec2 sea_ripple_stretch(vec2 variance) {
	return sqrt(variance / max(0.5 * (variance.x + variance.y), 1e-9));
}


vec3 sea_ripples(vec3 pos, float footprint, vec3 up, vec3 wind_t, vec2 variance, float depth, out float resolved) {
	resolved = 0.0;
	vec3 slope = vec3(0.0);
	float share = ripple_share * (variance.x + variance.y) / float(SEA_OCTAVES);
	if (share <= 0.0) {
		return slope;
	}
	// Longer slopes along the wind (Cox-Munk's upwind / crosswind ratio), the variance kept.
	vec2 k = sea_ripple_stretch(variance);
	for (int o = 0; o < SEA_OCTAVES; o++) {
		float cell = SEA_CELL[o];
		// Its gravity-wave speed; in shallow water (ocean step 5, shore_shallow) its own depth limit: a 4 m ripple does
		// not live on 5 cm of water, a 25 cm one barely.
		float speed = sqrt(9.81 * cell / (2.0 * SEA_PI)) * ripple_speed;
		float amp_k = shore_shallow == 1 ? shore_wave_factor(2.0 * SEA_PI * speed / cell, depth) : 1.0;
		float r;
		slope += sea_ripple_octave(pos, cell, footprint, up, wind_t, k, share, amp_k, speed,
				uint(o * 2) * 2654435761u, o, r);
		resolved += r;
	}
	return slope;
}


// Ocean step 5: the ripples shorter than the shortest wave drawn (capillary-gravity, 12.5 and 3 cm cells), near the
// camera: [param share] of the slope variance no wave draws ([param lobe]), each at its capillary-gravity speed and its
// depth limit (they live on a centimetre of water). [param resolved] the variance they drew.
vec3 sea_fine_ripples(vec3 pos, float footprint, vec3 up, vec3 wind_t, vec2 lobe, float depth, float share,
		out float resolved) {
	resolved = 0.0;
	vec3 slope = vec3(0.0);
	if (share <= 0.0) {
		return slope;
	}
	vec2 k = sea_ripple_stretch(lobe);
	for (int o = 0; o < 2; o++) {
		float cell = o == 0 ? 0.125 : 0.03125;
		float kw = 2.0 * SEA_PI / cell;
		float c = sqrt(9.81 / kw + 7.3e-5 * kw);
		float amp_k = shore_shallow == 1 ? shore_wave_factor(kw * c, depth) : 1.0;
		// A film under 3 mm holds no ripple (viscosity).
		amp_k *= smoothstep(0.0005, 0.003, depth);
		float r;
		slope += sea_ripple_octave(pos, cell, footprint, up, wind_t, k, share * 0.25 * (lobe.x + lobe.y), amp_k,
				c * ripple_speed, uint(o * 2 + 9) * 2654435761u, o + 3, r);
		resolved += r;
	}
	return slope;
}


// The unit wind direction along the surface at the radial [param up] (model frame), from sea_wind.
vec3 sea_wind_tangent(vec3 up, mat4 model) {
	vec3 w = transpose(mat3(model)) * sea_wind.xyz;
	w -= up * dot(w, up);
	if (dot(w, w) < 1e-8) {
		w = abs(up.y) < 0.9 ? cross(up, vec3(0.0, 1.0, 0.0)) : cross(up, vec3(1.0, 0.0, 0.0));
	}
	return normalize(w);
}


// Ocean step 6b: the Laplacian (1/m) of the fine ripples (sea_fine_ripples, the capillary 12.5 and 3 cm ones) at
// [param p], by central differences 8 mm apart along the wind and across: what focuses the sun on a bed a few
// decimetres down (the caustics of ankle-deep water). [param lobe] the slopes no wave draws (their share is the
// ripples'). Four ripple evaluations: the caller keeps it near the eye.
float sea_fine_laplacian(vec3 p, vec3 up, mat4 model, vec2 lobe, float depth) {
	vec3 t1 = sea_wind_tangent(up, model);
	vec3 t2 = normalize(cross(up, t1));
	float e = 0.008;
	float r;
	vec3 a1 = sea_fine_ripples(p + t1 * e, 0.001, up, t1, lobe, depth, fine_ripple_share, r);
	vec3 b1 = sea_fine_ripples(p - t1 * e, 0.001, up, t1, lobe, depth, fine_ripple_share, r);
	vec3 a2 = sea_fine_ripples(p + t2 * e, 0.001, up, t1, lobe, depth, fine_ripple_share, r);
	vec3 b2 = sea_fine_ripples(p - t2 * e, 0.001, up, t1, lobe, depth, fine_ripple_share, r);
	return (dot(a1 - b1, t1) + dot(a2 - b2, t2)) / (2.0 * e);
}


// --- the glint ---------------------------------------------------------------------------------------------

// Smith's masking for Gaussian slopes of variance [param s2] seen at [param c] (cosine to the mean normal),
// Beckmann's rational fit.
float sea_smith(float c, float s2) {
	float t = sqrt(max(1.0 - c * c, 0.0)) / max(c, 1e-4);
	float a = 1.0 / max(sqrt(s2) * t, 1e-4);
	if (a >= 1.6) {
		return 1.0;
	}
	float lambda = (1.0 - 1.259 * a + 0.396 * a * a) / (3.535 * a + 2.181 * a * a);
	return 1.0 / (1.0 + lambda);
}


// The sun's glint off the roughened sea, as a share of the sun's irradiance (radiance = this x irradiance):
// F D G / (4 n.v). [param n] the mean normal, [param v] toward the eye, [param l] toward the sun,
// [param wind_t] the wind's unit direction along the surface (all one frame), [param s2] the slope variance
// upwind and crosswind. Grazing views are clamped (Cox-Munk diverges there).
float sea_glint(vec3 n, vec3 v, vec3 l, vec3 wind_t, vec2 s2) {
	float nl = dot(n, l);
	float nv = dot(n, v);
	if (nl <= 0.0 || nv <= 0.0) {
		return 0.0;
	}
	nv = max(nv, 0.03);
	vec3 h = normalize(v + l);
	float nh = max(dot(n, h), 1e-3);
	float f = sea_fresnel(dot(v, h));
	if (glint_model == 1) {
		// GGX of the same total variance: alpha = sqrt(sigma^2), isotropic.
		float a2 = s2.x + s2.y;
		float q = nh * nh * (a2 - 1.0) + 1.0;
		float d_ggx = a2 / (SEA_PI * q * q);
		float gv = 2.0 * nv / (nv + sqrt(a2 + (1.0 - a2) * nv * nv));
		float gl = 2.0 * nl / (nl + sqrt(a2 + (1.0 - a2) * nl * nl));
		return f * d_ggx * gv * gl / (4.0 * nv);
	}
	vec3 b = cross(n, wind_t);
	float zx = dot(h, wind_t) / nh;
	float zy = dot(h, b) / nh;
	float p = exp(-0.5 * (zx * zx / s2.x + zy * zy / s2.y)) / (2.0 * SEA_PI * sqrt(s2.x * s2.y));
	float d = p / (nh * nh * nh * nh);
	// Masking on the variance along each direction's own azimuth.
	vec2 av = vec2(dot(v, wind_t), dot(v, b));
	vec2 al = vec2(dot(l, wind_t), dot(l, b));
	float sv = dot(av * av, s2) / max(dot(av, av), 1e-6);
	float sl = dot(al * al, s2) / max(dot(al, al), 1e-6);
	float g = sea_smith(nv, sv) * sea_smith(nl, sl);
	return f * d * g / (4.0 * nv);
}


// For light(): the water lit by one Godot light — its body (Lambert on the mean normal; Godot multiplies by
// ALBEDO) and the glint, both through the air in front (sea_air_t, from fragment()).
void sea_light(vec3 normal, vec3 view, vec3 light, vec3 light_color, float attenuation, inout vec3 diffuse,
		inout vec3 specular) {
	float nl = max(dot(normal, light), 0.0);
	diffuse += light_color * (attenuation * nl / SEA_PI);
	// Held under what a half-size number carries: past it the pixel turned black.
	specular += min(light_color * (attenuation * sea_glint(normal, view, light, sea_wind_view, sea_lobe) * (1.0 - sea_foam_v)), vec3(3e3))
			* sea_air_t;
	// A crest is thin: with the sun behind it, its light comes through the water to the side that faces the eye.
	if (sea_crest_v > 0.0) {
		float behind = clamp(0.5 - 0.5 * dot(view, light), 0.0, 1.0);
		float turned = 0.5 - 0.5 * dot(light, normal);
		specular += light_color * crest_tint * (attenuation * crest_glow * sea_crest_v * behind * behind * behind * turned) * sea_air_t;
	}
}


// --- one fragment of sea -----------------------------------------------------------------------------------

struct SeaSurface {
	vec3 n_view;        // shading normal (the ripples), view space
	vec3 radial_view;   // the smooth radial, view space
	vec3 wind_view;     // the wind along the surface, view space
	vec2 lobe;          // slope variance the ripples do not draw, upwind and crosswind
	vec2 fine_lobe;     // the slopes the fine ripples were given (step 6b: their caustics), before they drew them
	float nv;           // cosine between the shading normal and the eye
	float fresnel;      // exact reflectance there, faded out over the last shore_soft_m of depth
	float mu_view;      // refracted cosines under the surface: toward the eye, toward the sun
	float mu_sun;
	float roughness;    // Godot's roughness for the sky's reflection: alpha = sqrt(variance), roughness = sqrt(alpha)
	float foam;         // whitecap cover (0..1): drawn where the waves fold, statistical where they are not drawn
	float sky_sigma;    // spread (rad) of the mirrored ray's height from the slopes no wave draws (ocean step 5)
	float surf;         // how broken the sea is here (0..1, the shore's surf zone)
	float stir;         // the sand the surf holds up (0..1; step 5: the surf itself)
	float laplacian;    // the drawn surface's Laplacian (1/m) for the caustics; 0 when not asked
	float crest;        // how high in a crest this is (0..1)
	float bubbles;      // how full of bubbles the water is under the whitecaps (0..1)
};

// The whitecaps' albedo: fresh sea foam, 0.55 to 0.8. Koepke (1984): averaged over its life, foam reflects 0.22 over
// Monahan's coverage; the foam drawn here covers Monahan x 0.22 / 0.7 of the sea (SeaWaves.foam_coverage).
// A source_color is written in sRGB and Godot decodes it to linear: until 2026-11-29 the default (0.7, 0.72, 0.72)
// drew the foam at a LINEAR 0.45-0.48, darker than the beach next to it, and its line vanished at the ankle under the
// team's AgX look (#577). (0.855, 0.866, 0.866) is the linear 0.70-0.72 this comment and SeaWaves assume.
uniform vec3 foam_albedo : source_color = vec3(0.855, 0.866, 0.866);


// The surf's foam pattern where a pixel spans [param footprint] m: its grain (1.5 m and 50 cm), then from high up, where
// that grain was salt and pepper, strands of 10 m and 4 m, torn by what is left of the grain.
float sea_foam_lace(vec3 p, vec3 shoreward, float footprint) {
	float far = smoothstep(0.1, 0.5, footprint);
	float fine = far < 1.0 ? shore_foam_pattern(p, shoreward, 0.6, shore_time) : 0.5;
	if (far <= 0.0) {
		return fine;
	}
	float a = 1.0 - abs(2.0 * shore_vnoise(p * (819.0 / 8192.0) + vec3(4.0, 1.0, 9.0), 819) - 1.0);
	float b = 1.0 - abs(2.0 * shore_vnoise(p * (2048.0 / 8192.0) + vec3(1.0, 6.0, 2.0), 2048) - 1.0);
	return mix(fine, 0.45 + 1.3 * (0.55 * a + 0.45 * b - 0.75) + (fine - 0.5) * (1.0 - far), min(2.0 * far, 1.0));
}


// The surface at wrapped position [param wrap] over water [param depth] m deep (technique A's shell finds the water's
// own surface along the pixel's ray, metres from the drawn one: ocean step 5). [param dx], [param dy]: what a pixel covers of it (m, dFdx and dFdy
// of sea_wrap).
SeaSurface sea_surface_at(vec3 view, mat4 model, mat4 view_matrix, vec3 dx, vec3 dy, vec3 wrap, float depth) {
	float footprint = length(abs(dx) + abs(dy));
	SeaSurface s;
	vec3 up = normalize(sea_up_model);
	vec3 wind_t = sea_wind_tangent(up, model);
	vec2 variance = sea_slope_variance(sea_wind.w);
	// In shallow water the sea keeps the slopes of the waves that live there (ocean step 5): the swell's go.
	if (shore_shallow == 1) {
		vec2 deep_variance = variance;
		variance = max(variance * shore_slope_ratio(depth), vec2(2e-4));
		// Step 6b: the wind raises its own capillary and gravity-capillary ripples (under 2 cm, outside the depth table's
		// spectrum) on any water over a few millimetres: a quarter of Cox-Munk's slopes stays, which the fine ripples
		// draw near the eye. Without it, ankle-deep water under a 7 m/s wind was a sheet of glass over the sand.
		if (shore_v6 == 1) {
			variance = max(variance, deep_variance * 0.25 * smoothstep(0.003, 0.02, depth));
		}
	}
	vec3 n_model;
	s.foam = 0.0;
	s.surf = 0.0;
	s.stir = 0.0;
	s.laplacian = 0.0;
	s.crest = 0.0;
	s.bubbles = 0.0;
	s.fine_lobe = variance;
	if (sea_waves > 0) {
		// The waves: their normal where a pixel holds them, the rest of the wind's slopes in the glint's lobe.
		// The bores' phase on the smooth bed alone (never the drawn ground's relief: 190 rad per metre of depth on the
		// 0.23 % beach, a centimetre of it is a crest bent back on itself).
		float pd = sea_shore_depth >= 0.0 ? max(sea_shore_depth, 0.0) : -1.0;
		SeaSheet sheet;
		SeaWave w = sea_wave_zero();
		if (sea_waves == 4) {
			sheet = sea_sheet(wrap, dx, dy, depth, sea_cam_dist);
			// Summed wave by wave where no picture has them, and no finer than the pictures would.
			if (sheet.share < 1.0) {
				w = sea_wave_at(wrap, up, footprint * mix(1.0, 2.5, smoothstep(300.0, 1500.0, sea_sheet_eye)), depth, true);
				float rest = 1.0 - sheet.share;
				w.h *= rest;
				w.grad *= rest;
				w.jac *= rest;
				w.var *= rest;
			}
			vec3 t1;
			vec3 t2;
			sea_wave_frame(up, t1, t2);
			vec3 slope = sea_sheet_vector(sheet.slope, up);
			w.h += sheet.high;
			w.grad += vec2(dot(slope, t1), dot(slope, t2));
			variance *= sheet.gust * sheet.gust;
			w.var += variance * ((sheet.drawn - sheet.lost) / max(variance.x + variance.y, 1e-6));
		} else {
			w = sea_wave_at(wrap, up, footprint, depth, true);
		}
		w = sea_wave_shore(w, wrap, up, footprint, depth, sea_grad, pd, sea_beach);
		float jacobian;
		n_model = sea_wave_normal(w, up, jacobian);
		s.lobe = max(variance - w.var, vec2(2e-4));
		if (sea_waves == 4) {
			n_model = normalize(n_model / max(dot(n_model, up), 0.05) - sea_sheet_vector(sheet.ripple, up));
			s.lobe = max(s.lobe, variance * 0.02 + 2e-4);
			float cover = sea_whitecap * (depth < sea_sheet_deep && shore_shallow == 1 ? shore_slope_ratio(depth) : 1.0);
			s.foam = sheet.foamy < 1.0 ? sea_far_white(wrap, dx, dy, cover, sheet.gust) : 0.0;
			if (sheet.foamy > 0.0) {
				s.foam = mix(s.foam, sea_sheet_white(wrap, dx, dy, sheet.foam), sheet.foamy);
			}
			s.crest = smoothstep(0.15, 0.9, w.h / sea_wave_hs);
			// A gale beats air into the whole sea: it pales and greys.
			s.bubbles = clamp((0.5 * sheet.foam.x + 0.4 * sheet.foam.y) * sheet.foamy + 0.16 * smoothstep(12.0, 30.0, sea_wind.w), 0.0, 0.7);
		} else {
			s.foam = sea_foam(w, jacobian);
		}
		s.fine_lobe = s.lobe;
		// 2026-12-23: a whitecap is torn water, not a disc: the fold's soft edge eaten by the drifting pattern where a pixel
		// holds it (plain white ovals were seen from 60 m up).
		if (sea_waves != 4 && sea_foam_jacobian > -0.5 && w.energy > 0.0) {
			float fold = 1.0 - smoothstep(sea_foam_jacobian - 0.08, sea_foam_jacobian + 0.16, jacobian);
			if (fold > 0.0) {
				float tear = mix(shore_foam_pattern(wrap, wind_t, 0.6, shore_time), 0.5, smoothstep(0.6, 2.5, footprint));
				float torn = smoothstep(0.55, 0.90, fold + 1.4 * (tear - 0.5)) * w.energy;
				s.foam = clamp(max(torn, sea_whitecap * (1.0 - w.energy)), 0.0, 1.0);
			} else {
				s.foam = clamp(sea_whitecap * (1.0 - w.energy), 0.0, 1.0);
			}
		}
		float foam_wc = s.foam;  // the whitecaps alone (step 6b's statistics at the near mesh's edge)
		s.surf = w.surf;
		s.stir = w.stir;
		// The ripples shorter than the shortest wave, where a pixel holds them: from the lobe to the normal.
		if (fine_ripple_share > 0.0) {
			float resolved;
			vec3 slope = sea_fine_ripples(wrap, footprint, up, wind_t, s.lobe, depth, fine_ripple_share,
					resolved);
			n_model = normalize(n_model - slope);
			s.lobe = max(s.lobe * (1.0 - resolved / max(s.lobe.x + s.lobe.y, 1e-9)), vec2(2e-4));
		}
		// The shore's foam (ocean step 5): the bores' own, torn by a pattern drifting toward the shore, and what the surf
		// leaves floating between them, sparser.
		if (s.surf > 0.0 || w.foam > 0.0) {
			vec3 shoreward = length(sea_grad) > 1e-6 ? -normalize(sea_grad) : wind_t;
			float pattern = sea_foam_lace(wrap, shoreward, footprint);
			s.foam = max(s.foam, w.foam * smoothstep(0.3, 0.6, pattern));
			// Step 6: the foam left floating follows the stirred water (patchy behind the fronts), sparser.
			s.foam = max(s.foam, (shore_v6 == 1 ? 0.22 * s.stir : 0.3 * s.surf) * smoothstep(0.62, 0.85, pattern));
		}
		// Step 6b: toward the near mesh's edge, and on the chunks' sea past it (no bores drawn there), the bores give way
		// to their statistics — the mean breaking of the sea state at this depth, its white water torn by the drifting
		// pattern, the sand it holds — so that the edge of the near mesh does not show from high up.
		if (shore_v6 == 1 && shore_mode == 1) {
			float stat = sea_patch > 0.5 ? smoothstep(0.55 * sea_patch_radius, 0.85 * sea_patch_radius, sea_cam_dist) : 1.0;
			float db = max(shore_sea.w, 0.2);
			float zone = 1.0 - smoothstep(1.5 * db, 3.0 * db, depth);
			if (stat > 0.0 && zone > 0.0) {
				vec3 shoreward = length(sea_grad) > 1e-6 ? -normalize(sea_grad) : wind_t;
				float pattern = sea_foam_lace(wrap, shoreward, footprint);
				float b_mean = smoothstep(0.8, 1.2, sea_shore_q(depth)) * zone;
				float foam_stat = b_mean * (0.1 + 0.5 * smoothstep(0.55, 0.85, pattern));
				s.foam = mix(s.foam, max(foam_wc, foam_stat), stat);
				s.stir = mix(s.stir, 0.45 * smoothstep(0.55, 1.15, sea_shore_q(depth)) * zone, stat);
			}
		}
	} else {
		float resolved;
		vec3 slope = sea_ripples(wrap, footprint, up, wind_t, variance, depth, resolved);
		n_model = normalize(up - slope);
		s.lobe = max(variance * (1.0 - resolved / (variance.x + variance.y)), vec2(2e-4));
	}
	s.foam = max(s.foam, sea_wake(up * length(wake_where), wrap, footprint));
	s.n_view = normalize((view_matrix * (model * vec4(n_model, 0.0))).xyz);
	if (sea_waves == 4) {
		// What the eye sees faces it: a slope that would turn its back, at the edge of a crest, was a black line in the glitter.
		s.n_view = normalize(s.n_view + view * max(0.03 - dot(s.n_view, view), 0.0));
	}
	s.radial_view = normalize((view_matrix * vec4(sea_radial_world, 0.0)).xyz);
	s.wind_view = normalize((view_matrix * (model * vec4(wind_t, 0.0))).xyz);
	s.nv = clamp(dot(s.n_view, view), 0.0, 1.0);
	float edge = shore_soft_m > 0.0 ? smoothstep(0.0, shore_soft_m, depth) : 1.0;
	s.fresnel = sea_fresnel(s.nv) * edge;
	s.mu_view = sea_refracted_cos(clamp(dot(s.radial_view, view), 0.0, 1.0));
	vec3 l_view = (view_matrix * vec4(star_dir_world, 0.0)).xyz;
	s.mu_sun = sea_refracted_cos(clamp(dot(s.radial_view, l_view), 0.0, 1.0));
	// Godot's sky reflection blurs a lobe of alpha ~ the slope deviation, and at grazing angles half of that lobe
	// points under the horizon, where its radiance map holds the ground: a dark, brown sea. On a real sea those
	// rays meet the next wave and see the sky again (masking); so the lobe is kept above the horizon: alpha no
	// wider than half the reflected ray's height.
	float alpha = min(sqrt(s.lobe.x + s.lobe.y), 0.5 * asin(max(s.nv, 0.02)) + 0.02);
	s.roughness = sqrt(alpha);
	// The mirrored ray's height spreads by twice the slopes along the eye's azimuth that no wave draws (ocean step 5).
	vec3 view_model = normalize(transpose(mat3(model)) * (transpose(mat3(view_matrix)) * view));
	vec3 vt = view_model - up * dot(view_model, up);
	float c = dot(vt, wind_t) / max(length(vt), 1e-6);
	s.sky_sigma = 2.0 * sqrt(s.lobe.x * c * c + s.lobe.y * (1.0 - c * c));
	if (sea_waves == 4) {
		// Over the slopes a pixel does not show, a grazing sea mirrors less than a flat one (Bruneton, Neyret and Holzschuch 2010).
		float spread = 0.5 * s.sky_sigma;
		s.fresnel = edge * (0.02 + 0.98 * pow(1.0 - s.nv, 5.0 * exp(-2.69 * spread)) / (1.0 + 22.7 * pow(spread, 1.5)));
	}
	return s;
}


// The surface at this fragment. [param dx], [param dy] what a pixel covers (dFdx and dFdy of sea_wrap, taken before any discard).
SeaSurface sea_surface(vec3 view, mat4 model, mat4 view_matrix, vec3 dx, vec3 dy) {
	return sea_surface_at(view, model, view_matrix, dx, dy, sea_wrap, sea_depth);
}


// The direction (world, unit) of the sky the sea mirrors at this fragment: the ripples' reflected ray, kept
// SEA_SKY_MIN_UP over the horizon (a ray under it would meet the next wave, which mirrors the sky again). Kept that
// low, not more: a flat sea seen at grazing angles mirrors the sky at the same height (step 2 kept 0.02 rad = 1.15
// degrees: from the waterline the sea showed the sky over the horizon's band, not the band itself). Technique A
// marches the wind's dust along it too (sea_refraction).
vec3 sea_mirror_dir(SeaSurface s, vec3 view, mat4 inv_view_matrix) {
	vec3 r = reflect(-view, s.n_view);
	float up = dot(r, s.radial_view);
	// Ocean step 5 (sea_sky_blur): a ray mirrored under the horizon meets the next facet, whose slope is as likely
	// one way as the other: on average it leaves as far over the horizon as it went under (folded), not along the
	// horizon's band itself (step 4's clamp lit every ripple tilted away with the band's brightest light).
	if (sea_sky_blur == 1 && up < 0.0) {
		r -= s.radial_view * (2.0 * up);
		up = -up;
	}
	if (up < SEA_SKY_MIN_UP) {
		r = normalize(r + s.radial_view * (SEA_SKY_MIN_UP - up));
	}
	return normalize((inv_view_matrix * vec4(r, 0.0)).xyz);
}


// The sky table (SeaSkyLut) along [param dir] (world) seen from a sea whose up is [param up] (world), its mirrored ray's
// height spread by [param sigma] rad: azimuth from the sun's (0..pi: the sky is symmetric about the sun's vertical),
// height folded over the horizon, sqrt-spaced; SEA_LUT_LEVELS bands of blur stacked, interpolated.
vec3 sea_sky_lut_read(vec3 dir, vec3 up, float sigma) {
	float e = dot(dir, up);
	vec3 h = dir - up * e;
	vec3 sun = to_star - up * dot(to_star, up);
	float hl = length(h);
	float sl = length(sun);
	float az = hl > 1e-5 && sl > 1e-5 ? acos(clamp(dot(h / hl, sun / sl), -1.0, 1.0)) : 0.0;
	float el = max(asin(clamp(abs(e), 0.0, 1.0)), SEA_SKY_MIN_UP);
	vec2 size = vec2(textureSize(sea_sky_lut, 0));
	float rows = size.y / float(SEA_LUT_LEVELS);
	float u = clamp(az / SEA_PI, 0.5 / size.x, 1.0 - 0.5 / size.x);
	float v = clamp(sqrt(el / (0.5 * SEA_PI)), 0.5 / rows, 1.0 - 0.5 / rows);
	float fi = float(SEA_LUT_LEVELS - 1);
	for (int i = 1; i < SEA_LUT_LEVELS; i++) {
		if (sigma <= SEA_LUT_SIGMA[i]) {
			fi = float(i - 1) + (sigma - SEA_LUT_SIGMA[i - 1]) / (SEA_LUT_SIGMA[i] - SEA_LUT_SIGMA[i - 1]);
			break;
		}
	}
	int l0 = int(floor(fi));
	int l1 = min(l0 + 1, SEA_LUT_LEVELS - 1);
	vec3 a = textureLod(sea_sky_lut, vec2(u, (float(l0) + v) / float(SEA_LUT_LEVELS)), 0.0).rgb;
	vec3 b = textureLod(sea_sky_lut, vec2(u, (float(l1) + v) / float(SEA_LUT_LEVELS)), 0.0).rgb;
	return mix(a, b, fi - float(l0));
}


// The clouds over [param sky], the clear sky's radiance along [param dir] (world) seen from a sea whose up is [param up], its mirrored ray's
// height spread by [param sigma] rad: the picture of them all the eye's sky has (cloud_dome.glsl).
vec3 sea_clouded(vec3 sky, vec3 dir, vec3 up, float sigma) {
	if (!clouds_on) {
		return sky;
	}
	vec4 seen = vec4(0.0);
	for (int i = -1; i <= 1; i++) {
		vec3 d = normalize(dir + up * (0.9 * sigma * float(i)));
		d -= up * min(2.0 * dot(d, up), 0.0);
		vec2 uv = vec2(atan(d.z, d.x) / (2.0 * SEA_PI) + 0.5, clamp(acos(clamp(d.y, -1.0, 1.0)) / SEA_PI, 0.008, 0.992));
		seen += (i == 0 ? 0.4 : 0.3) * textureLod(cloud_dome, uv, 0.0);
	}
	return sky * (1.0 - seen.a) + seen.rgb;
}


// The sky's radiance along [param r_world] from this fragment (engine units, as the dome's): marched
// from the surface ([param vertex_view]) through the air, without the wind's dust. Without air in the shared uniforms
// (none handed over yet, an airless body): far_sky_color. Ocean step 5 (sea_sky_blur): near the table's place, the
// table instead, blurred by the slopes no wave draws, the wind's dust already in it; [param from_table] its share.
vec3 sea_sky_along(vec3 r_world, SeaSurface s, vec3 vertex_view, mat4 inv_view_matrix, out float from_table) {
	from_table = 0.0;
	float mu_star = dot(sea_radial_world, star_dir_world);
	vec3 fallback = far_sky_color * (far_sky_energy * smoothstep(-0.08, 0.25, mu_star));
	if (planet_radius <= 0.0) {
		return fallback;
	}
	vec3 origin = (inv_view_matrix * vec4(vertex_view, 0.0)).xyz;  // camera-relative, as planet_center
	vec3 table = vec3(0.0);
	if (sea_sky_blur == 1 && sea_sky_lut_range > 0.0) {
		float d = length(origin - sea_sky_lut_origin);
		from_table = 1.0 - smoothstep(0.65 * sea_sky_lut_range, sea_sky_lut_range, d);
		if (from_table > 0.0) {
			table = sea_sky_lut_read(r_world, normalize(sea_radial_world), s.sky_sigma);
		}
	}
	vec3 up = normalize(sea_radial_world);
	if (from_table >= 1.0) {
		return sea_clouded(table, r_world, up, s.sky_sigma);
	}
	vec3 t;
	vec3 marched = scatter(origin, r_world, 1.0e30, sky_reflection_steps, light_steps, t);
	return sea_clouded(mix(marched, table, from_table), r_world, up, s.sky_sigma);
}


// The sky the sea mirrors at this fragment.
vec3 sea_sky(SeaSurface s, vec3 view, vec3 vertex_view, mat4 inv_view_matrix, out float from_table) {
	return sea_sky_along(sea_mirror_dir(s, view, inv_view_matrix), s, vertex_view, inv_view_matrix, from_table);
}


// Debug 8: the same mirrored ray marched from the CAMERA instead of the surface; 9: the flat mirror image of the
// view ray from the camera with the dome's own steps (what the sky dome draws there).
vec3 sea_sky_debug(SeaSurface s, vec3 view, vec3 vertex_view, mat4 inv_view_matrix) {
	vec3 r = sea_debug == 8 ? reflect(-view, s.n_view) : reflect(-view, s.radial_view);
	float up = dot(r, s.radial_view);
	if (up < 0.02) {
		r = normalize(r + s.radial_view * (0.02 - up));
	}
	vec3 r_world = normalize((inv_view_matrix * vec4(r, 0.0)).xyz);
	vec3 t;
	return scatter(vec3(0.0), r_world, 1.0e30, sea_debug == 8 ? sky_reflection_steps : view_steps, light_steps, t);
}


// The bench's debug picture (sea_debug), [param sky] the sky mirrored.
vec3 sea_debug_color(SeaSurface s, vec3 view, vec3 sky) {
	vec3 r = reflect(-view, s.n_view);
	switch (sea_debug) {
		case 1: return vec3(s.fresnel);
		case 2: return sky;
		case 3: return vec3(sea_depth / 4.0);
		case 4: return vec3(degrees(asin(clamp(dot(r, s.radial_view), -1.0, 1.0))) / 10.0);
		case 5: return vec3(s.nv * 10.0);
		// 10: the angle (degrees / 10) between the sea's radial and the air's up (-planet_center, the atmosphere's
		// up at the camera): 0 when the air and the ground agree.
		case 10: return vec3(degrees(acos(clamp(dot(sea_radial_world, normalize(-planet_center)), -1.0, 1.0))) / 10.0);
	}
	return sky;
}


// --- from afar ---------------------------------------------------------------------------------------------

// The light the sea gives itself from afar (the celestial layer, where no Godot light reaches): its body
// ([param body], an albedo) lit by the star and by the sky, the sky reflected at the Fresnel, the glint, faded
// in with the distance like the ground's (far_light_blend). [param n_view] the shading normal, [param
// radial_view] the smooth radial, [param wind_view] the wind along the surface, [param lobe] the slope
// variance, all in view space; [param view] toward the eye.
vec3 sea_far_emission(vec3 body, vec3 n_view, vec3 radial_view, vec3 view, vec3 wind_view, vec2 lobe,
		mat4 view_matrix, vec3 vertex_view, float foam) {
	float blend = far_light_blend(sea_cam_dist);
	if (blend <= 0.0) {
		return vec3(0.0);
	}
	float mu_star = dot(sea_radial_world, star_dir_world);
	float day = smoothstep(-0.08, 0.25, mu_star);
	float mu_view = clamp(dot(radial_view, view), 0.0, 1.0);
	float f_view = sea_fresnel(dot(n_view, view));
	vec3 sky = far_sky_color * (far_sky_energy * day);
	vec3 e = far_light_emission(body, sea_radial_world, sea_cam_dist, view_matrix, vertex_view);
	e += body * sky * blend;
	vec3 l_view = normalize((view_matrix * vec4(star_dir_world, 0.0)).xyz);
	float glint = sea_glint(n_view, view, l_view, wind_view, lobe);
	vec3 air = vec3(1.0);
	if (far_air_scattering.w > 0.0) {
		air = exp(-far_air_absorption * (1.0 / max(mu_star, 0.05) + 1.0 / max(mu_view, 0.05)));
	}
	e += star_light_color * (SEA_PI * star_light_energy * far_glint_energy * glint * (1.0 - foam)) * air * blend;
	if (sky_reflection == 0) {
		e += sky * (f_view * blend) * air;  // else the caller mirrors the atmosphere's sky, near and far alike
	}
	return e;
}
