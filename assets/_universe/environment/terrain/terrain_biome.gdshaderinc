// The ground shader's body, compiled twice: terrain_biome.gdshader (every ground) and
// terrain_biome_nova.gdshader (a Nova body's ground: #define NOVA first). shader_type and render_mode are
// theirs.

// Terrain biome shader — uses vertex COLOR as base albedo.
// Supports:
//  - Normal mapping (UV-based)
//  - Roughness / metallic
//  - Triplanar detail texture from a Texture2DArray (layer index in UV2.x)

group_uniforms terrain;
uniform float roughness : hint_range(0.0, 1.0, 0.01) = 0.85;
uniform float metallic  : hint_range(0.0, 1.0, 0.01) = 0.0;

// How much vertex color influences the final albedo (1.0 = full, 0.0 = flat).
group_uniforms blending;
uniform float vertex_color_strength : hint_range(0.0, 1.0, 0.01) = 1.0;
// Scales the final albedo. A knob on the BIOME PALETTE, not a lighting correction.
//
// iron_tint() produces vertex colours around 0.82-0.90, which is the reflectance of fresh snow.
// Light sand sits near 0.35 and powdered corundum near 0.25, so the ground was returning about 2.4x
// the light it should. Until the cliff bug above was fixed this went unnoticed, because cliff_tint
// was darkening the entire day side by 30 % and hiding it.
//
// Measured at noon on Sandbox, ground against the sky directly above it:
//   before  ratio 7.78, 64 % of the ground's pixels clipped to white
//   at 0.40 ratio 3.53, no clipping at all   (light sand is physically 3.2)
//
// Lowering EXPOSURE instead would look similar and be wrong: it would darken the sky too, and the
// sky is correct. That is precisely what the cliff bug was doing by accident.
//
// This is a STOPGAP. The real fix belongs in iron_tint(), and the value needs a decision: the
// atmosphere profile of Sandbox declares ground_albedo = 0.15, which is what pins the planet's
// published 0.32 albedo and the calibration of mie_beta. 0.15, 0.40 and the 0.64 of KiFouine's
// corundum material cannot all be right.
uniform float albedo_multiplier : hint_range(0.05, 1.5, 0.01) = 1.0;
// A fallback base color used when vertex_color_strength < 1.0.
uniform vec4 base_color : source_color = vec4(0.45, 0.35, 0.25, 1.0);

// Detail texture array — each layer is a grayscale modifier (0.5 = neutral).
// Layer index comes from UV2.x; tiling scale comes from UV2.y.
group_uniforms detail;
// Anisotropic filtering is essential here: the ground is viewed at grazing
// angles, where plain trilinear picks the mip from the most-compressed screen
// axis and blurs the detail (and its bump) away — walls stayed sharp while
// floors went smooth.  Aniso keeps the along-view axis sharp.
uniform sampler2DArray detail_textures : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float detail_strength : hint_range(0.0, 1.0, 0.01) = 0.6;
// Triplanar blending sharpness (higher = sharper axis selection).
uniform float triplanar_sharpness : hint_range(1.0, 16.0, 0.1) = 4.0;
// How strongly the grayscale detail height perturbs the surface normal.
// This is what gives the terrain its lit "rock imperfections and bumps"
// at every LOD — the mesh geometry is smoothed away by distance-LOD, but
// this bump is a per-fragment effect that survives.  0 = flat (old look).
uniform float detail_bump_strength : hint_range(0.0, 16.0, 0.1) = 4.0;
// Coarse (macro) bump octave — a lower-frequency copy of the detail height.
// Its screen-space derivatives are much smaller, so it survives the
// grazing-angle mip blur that flattens the fine octave — this is what makes
// flat ground (e.g. the corundum plateau top) show rolling rock relief
// instead of reading as a smooth plane.
uniform float detail_macro_ratio : hint_range(0.02, 1.0, 0.01) = 0.15;   // macro tiling = ratio × fine
uniform float detail_macro_strength : hint_range(0.0, 4.0, 0.1) = 3.0;   // 0 = disable macro octave
// Fine (near) octave — close-range grain.  The per-biome detail scale tiles
// about once per KILOMETRE (one texel ≈ 2 m), so standing on the surface you
// only ever see a smooth filtered gradient — the ground looks untextured up
// close while distant terrain shows the full pattern.  This octave re-tiles
// the same texture N× finer to give metre-scale grain underfoot; mip
// filtering fades it to neutral with distance automatically (no horizon noise).
// ~16 → base×16 = 0.016 (≈62 m repeat, ~12 cm texels): the "rock grain"
// frequency — fine enough to read as texture, coarse enough to stay resolvable
// at grazing distances (128 made 1.5 cm texels that are sub-pixel past ~2 m).
uniform float detail_fine_ratio : hint_range(1.0, 1024.0, 1.0) = 16.0;   // fine tiling = ratio × base
uniform float detail_fine_strength : hint_range(0.0, 4.0, 0.1) = 1.2;    // 0 = disable fine octave

// Slope-based cliff face detection.
// Steep surfaces (dot(normal, planet_up) < threshold) get the rock detail
// texture blended in, giving cliff faces proper vertical-rock appearance.
group_uniforms cliff;
uniform float cliff_slope_threshold : hint_range(0.0, 1.0, 0.01) = 0.35;
uniform float cliff_blend_range : hint_range(0.01, 0.5, 0.01) = 0.15;
uniform float cliff_detail_layer_index : hint_range(0.0, 11.0, 1.0) = 2.0;
uniform float cliff_tiling_scale : hint_range(0.0001, 0.01, 0.0001) = 0.001;
uniform vec4  cliff_tint : source_color = vec4(0.38, 0.36, 0.34, 1.0);
uniform float cliff_tint_strength : hint_range(0.0, 1.0, 0.01) = 0.3;

// ── Nova (NovaBody sets these on the body's own copy of this material) ──
// A chunk baked for Nova carries a palette of 4 variant ids (nova_palette, one per chunk) and each vertex's
// weight on them (CUSTOM3): the weights, interpolated over the triangles, are the transition between
// variants. A mesh without them reads zero weights and keeps the look above, untouched.
group_uniforms nova;
// How much of the occlusion map darkens the ground, and the roughness setting at which the roughness map
// is taken as it is (the setting scales it from there).
const float NOVA_AO = 0.85;
const float NOVA_ROUGH_REF = 0.9;
// The fine tile of a ground (its close-up grain) shows whole up to this many of its own lengths from the
// camera, and is gone by that many: 10 m and 36 m for a 2 m tile.
const float NOVA_DETAIL_NEAR = 5.0;
const float NOVA_DETAIL_FAR = 18.0;
const float NOVA_TRIPLANAR_SHARPNESS = 32.0;
// Steep parallax: full strength up to NEAR metres from the camera, none past FAR; height steps a ray;
// how many depths the texture may slide at grazing angles.
const float NOVA_POM_NEAR = 12.0;
const float NOVA_POM_FAR = 30.0;
const int NOVA_POM_STEPS = 12;
const float NOVA_POM_MAX_SLIDE = 3.0;
// In a transition, each ground's weight is shifted by a noise of its own, in patches of this size (metres):
// two grounds meet in tongues and islands instead of along the zone's outline. Its two octaves, the least
// and most it multiplies a weight by, and where it fades out seen from afar (finer than a pixel there).
const float NOVA_EDGE_PATCH_M = 40.0;
const float NOVA_EDGE_LOW = 0.2;
const float NOVA_EDGE_HIGH = 1.8;
const float NOVA_EDGE_NEAR = 800.0;
const float NOVA_EDGE_FAR = 2500.0;
// A triplanar projection weighing less than this is not read (nova_tri_read).
const float NOVA_PLANE_MIN = 0.01;
// Nova's code is compiled in terrain_biome_nova.gdshader only (#define NOVA): a body without Nova draws
// its ground without it. Compiled in and switched off by a uniform, it cost such a ground 20 to 50 % more
// (RTX 2060, 2026-11-22: the shader's registers are reserved for its worst path, even when it never runs).
#ifdef NOVA
uniform bool nova_on = true;
#else
const bool nova_on = false;
#endif
// The micro-grain: nova_fine_pos wraps every NOVA_FINE_WRAP metres, so the grain's tile and the sparkle's
// cells are whole fractions of it. The grain shows whole up to NEAR of its tiles from the camera and is gone
// by FAR (4 m and 15 m for a 20 cm tile).
const float NOVA_FINE_WRAP = 16.0;
const float NOVA_GRAIN_NEAR = 20.0;
const float NOVA_GRAIN_FAR = 75.0;
// Sparkle: mirror grains on cells of at least NOVA_GLINT_CELL metres, never finer than NOVA_GLINT_PIXELS
// screen pixels (a cell smaller than a pixel would flicker); full up to NEAR metres, none past FAR; the
// largest tilt of a mirror grain off the ground (rad), how close to the sun's reflection its facet must
// be to glint (rad), and its roughness. A glinting grain also reflects twice the light of the ground
// (SPECULAR 1 instead of 0.5: a clean mineral face).
const float NOVA_GLINT_CELL = 16.0 / 8192.0;
const float NOVA_GLINT_PIXELS = 2.0;
const float NOVA_GLINT_NEAR = 10.0;
const float NOVA_GLINT_FAR = 30.0;
const float NOVA_GLINT_TILT = 0.45;
const float NOVA_GLINT_LOBE = 0.12;
const float NOVA_GLINT_ROUGH = 0.25;
// Soaked ground: how much its colour gains in saturation (water fills the grains' pores, Lagarde 2013).
const float NOVA_WET_SATURATION = 0.35;
// The highest the swash may run (m over the still water): sea_common's SEA_SWASH_TOP_M.
const float SEA_SWASH_TOP = 1.75;
// The sine of the star's height between which a stone's own glow comes (column 25: chromium in corundum gives back at night
// the light of the day), and how far it is seen (m): not from an orbit.
const float NOVA_GLOW_LOW = -0.1;
const float NOVA_GLOW_HIGH = 0.12;
const vec2 NOVA_GLOW_FAR = vec2(8000.0, 20000.0);
// One row per variant id, NovaBody.PARAM_COLUMNS RGBA float texels (see NovaBody.refresh_ground):
// 0 = albedo layer, normal layer, tile (m), texture strength; 1 = gain, normal strength, roughness,
// blend sharpness; 2 = macro strength, macro size (m), anti-tiling, occlusion / roughness / height layer;
// 3-4 and 5-6 = the second and third materials (4.w = close-up tile, 6.w = hex tiling); 7 = parallax depth,
// texture contrast, grain tile (m), own colour; 8 = tint, sparkle strength; 9 and 10 = the second and third
// materials' tints and roughness offsets; 11 = the slabs (size, joints, veins, gloss); 12 = sparkle density, the first
// material's roughness offset, grain strength; 13 = the slabs near a shore cliff (as 11), 14 to 16 = their three tints;
// 19 to 21 = the corundum rock's light, dark and core tints, with how much of it, its gloss and its veins; 22 = its clarity;
// 23 and 24 = the first two materials' tints when the star is low (a chameleon stone), 23.w how much of them, 24.w how
// soft the second material's edge is; 25 = the wind ripples, the overcast's modelling of the slopes and the glow at night;
// 26 = the third material's tint when the star is low;
// 27 = the wet band over the body's sea (m), soaked brightness, soaked roughness, the second material's pull to it.
uniform sampler2D nova_params : filter_nearest, repeat_disable;
// The sines of the star's height between which this body's air reddens its light (AtmosphereProfile.evening_sines, set by
// PlanetTerrain): x full evening, y still day. A chameleon stone turns between the two (columns 23 and 24).
uniform vec2 nova_evening = vec2(0.0, 0.01);
// How much of the light round the eye is the overcast's of the dust sea or of a storm (AtmosphereRenderer), 0..1.
global uniform float overcast_share;
// Dying Cliffs (ShoreSlabBand): a map round the viewer of how far inland (m) of the nearest shore cliff's lip the ground
// is, its centre (body frame, m), axes and side (m). A rock plateau's ground (column 13) is slabs within
// shore_band_full_m of the lip, fading out over shore_band_fade_m along a broken edge.
uniform bool shore_band_on = false;
uniform sampler2D shore_band_map : filter_linear, repeat_disable;
uniform vec3 shore_band_centre = vec3(0.0);
uniform vec3 shore_band_east = vec3(1.0, 0.0, 0.0);
uniform vec3 shore_band_north = vec3(0.0, 0.0, 1.0);
uniform float shore_band_span_m = 12800.0;
uniform float shore_band_full_m = 800.0;
uniform float shore_band_fade_m = 900.0;
// Their colours (slabs, wall) set under the 16 h 30 sun, drawn back toward that look under another light
// (ShoreSlabBand.LIGHT_REF; white = no change).
global uniform vec3 shore_light_comp;
uniform sampler2DArray nova_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray nova_normal : filter_linear_mipmap_anisotropic, repeat_enable;
// The grounds' normal maps are OpenGL (+Y = image top) while a projection plane's v axis runs down the
// image: their green is flipped when read, as planet_surface.gdshader does. Unflipped, the slopes along v
// were inverted and the stones read as hollows under a lamp (playtest 2026-11-29).
const vec2 NOVA_FLIP_V = vec2(1.0, -1.0);
// Occlusion (R), roughness (G) and height (B) of the same grounds.
uniform sampler2DArray nova_orh : filter_linear_mipmap_anisotropic, repeat_enable;
// The micro-grain shared by every ground (NovaBody.GRAIN_TEXTURE): normal (R, G), brightness (B), height (A).
uniform sampler2D nova_grain : filter_linear_mipmap_anisotropic, repeat_enable;
// Altitude of the body's sea over its radius (m): the wet band of each ground starts there.
uniform float nova_sea_level_m = 0.0;

// Far lighting (terrain_far_light.gdshaderinc) is included by terrain_biome.gdshader and
// terrain_biome_nova.gdshader themselves, before this body: FarGround.lights_itself looks for that
// include in the shader's own code.
// The shore of a level sea (ocean step 5): the wet sand the swash leaves, its gloss and foam lines (sea_shore,
// shore_swash). Off (0) for every body but the one SeaWaveDriver drives: nothing changes elsewhere. Its uniforms
// are declared for every ground; only Nova's code reads them (a level sea is a Nova body's).
#include "res://assets/_universe/environment/terrain/sea_shore.gdshaderinc"
#include "res://assets/_universe/environment/terrain/terrain_stand_in.gdshaderinc"
// Must match `_wrap` in planet_terrain.gd.  Tiling scales are snapped to
// integer multiples of 1/WRAP so the pattern is seamless across the wrap
// (UV differs by scale×WRAP×integer between chunks → integer = no seam).
const float WRAP = 8192.0;
// Hex tiling: how fast one of the three reads takes over from the others (1 = a wide cross-fade).
const float NOVA_HEX_SHARPNESS = 7.0;
// Hex tiling: how much a read's height adds to its weight along a seam.
const float NOVA_HEX_HEIGHT = 1.0;
// Hex tiling: a corner weighing less than this in a read's blend is not read (nova_hex_weights).
const float NOVA_HEX_SKIP_W = 0.004;

varying vec3 world_pos;
varying vec3 world_normal;
// The same normal in the MODEL frame — the frame tri_pos is in. The triplanar weights and the
// detail normal must be in that frame: the planet spins on the client, so world axes and tri_pos
// axes differ, and weights taken from world_normal gave a steep slope's weight to a plane nearly
// edge-on to it in tri_pos — the detail smeared down building taluses (planet_surface.gdshader).
varying vec3 model_normal;
varying vec3 tri_pos;
varying flat float detail_layer;
varying float dune_low;  // how much of a hollow between the dunes this is, 0..1 (DUNE_FLANK: a flank or a crest; 0: no dunes)
varying float detail_scale;
varying float cam_dist;  // camera -> fragment distance (m), for the far-distance radial normal blend
varying vec3 planet_radial_world;  // true smooth sphere normal (world space): terminator + star NdotL
// CUSTOM0.w (PlanetChunk): on a chunk that paints the crack network, the depth it keeps there; on one that carves it, the
// distance (m) to the nearest canal wall, < 0 in the canal, on the wall 0 at the rim and -0.05 at the foot.
varying float crack_w;
// x: metres under the ground, on a skirt; y: the altitude (m) over crack_body_radius, exact within a chunk
// (corundum_rock.gdshaderinc). In one, as nova_view's w: varyings are counted (32, the engine's own included).
varying vec2 crack_drop_alt;
varying vec3 body_pos;  // the surface point in the body's frame (chunk_center_local + surface): the painted cracks' lookup
varying vec4 rock;  // CUSTOM1: rocky terrain intensity × envelope, small-block size (m), level + 8 × type, altitude (m)
varying vec4 nova_w;  // CUSTOM3: Nova weight of each palette slot
// The chunk's palette of variant ids (0 = empty slot), one for the whole chunk (PlanetTerrain sets it from
// the mesh). After the indices terrain_far_light fixes for every ground shader.
instance uniform vec4 nova_palette : instance_index(7);
// The chunk centre's altitude over the body's radius (m), from doubles (PlanetTerrain): chunk_center_local
// is float32, a few decimetres off at a planet's radius, too coarse for a wet band.
// Index 9: the next free one after terrain_far_light's 0-8 (an instance uniform index goes up to 15).
instance uniform float nova_center_alt : instance_index(9);
// The level sea's optics, when the sea drawn over this chunk leaves the water's colour to the ground (technique B,
// sea_coverage.gdshader; PlanetSea.dress): xyz the absorption (1/m, per channel), w the backscattering in
// blue (1/m). 0 = off: every other body, and every other technique.
instance uniform vec4 sea_bed_optics : instance_index(10);
// xyz: fragment -> camera, model space (steep parallax); w: the fragment's altitude over the body's radius (m), good to
// a few millimetres (nova_altitude), with it because the engine takes no more than 32 varyings, its own included.
varying vec4 nova_view;
// The surface position wrapped every NOVA_FINE_WRAP metres (tri_pos wraps every 8192 m, where a float32 is
// a millimetre coarse): the micro-grain and the sparkle are read there.
varying vec3 nova_fine_pos;

// Rocky terrain blocks below the mesh pitch (CUSTOM1) — rock_blocks().
#include "res://scenes/planet/rock_blocks.gdshaderinc"
#include "res://scenes/planet/clouds/wet_ground.gdshaderinc"
// Canyon strata by altitude (COLOR.a < 1 only on canyon ground): canyon_strata_albedo().
#include "res://assets/_universe/environment/terrain/canyon_strata.gdshaderinc"
#include "res://assets/_universe/environment/terrain/ground_slabs.gdshaderinc"
#ifdef NOVA
// The ground's zones blended into each other from an orbit: orbit_ground_share(), orbit_ground_colour().
#include "res://assets/_universe/environment/terrain/orbit_colours.gdshaderinc"
#endif


// ── The crack network painted where it is not carved (2026-12-06) ──
// The corundum crack network (PlanetData.crack_*, CrackCarve) is carved only into chunks whose vertex pitch is under
// half its width (ArideDesertCorundumPlateauTerrain.crack_edge_distance_m): past that ring the network stopped dead,
// a frontier that moved with the camera. On those coarser chunks the shader reads the SAME network (the same integer
// hash, value noise, meander, Voronoi and rim noise, ported from crack_noise.gd / mountain_noise.gd) and paints it:
// the crack's shaded chasm as a dark line, with the coverage of a pixel. crack_paint 0 = off. Where it runs comes
// from the chunk (CUSTOM0.w, PlanetChunk): how much of the network's depth the ground keeps there (0 off the corundum,
// under the mountains, along the canyons' walls).
instance uniform float chunk_pitch_m : instance_index(15);
group_uniforms crack_paint;
uniform float crack_paint : hint_range(0.0, 1.0, 0.05) = 0.0;
uniform float crack_body_radius = 6356000.0;
uniform float crack_spacing_m = 4000.0;
uniform float crack_width_m = 250.0;
uniform float crack_depth_m = 180.0;
uniform int crack_seed = 0;
uniform float crack_meander_amp_m = 0.0;
uniform float crack_meander_wavelength_m = 1500.0;
uniform float crack_rim_amp_m = 0.0;
uniform float crack_rim_wavelength_m = 400.0;
uniform float crack_finest_m = 0.0;
// How dark the chasm reads from above (its floor in the walls' shade) and its colour's share of the ground's.
uniform float crack_paint_shade : hint_range(0.0, 1.0, 0.01) = 0.28;
group_uniforms;


// MountainNoise.hash_i: the 32-bit products and xors are uint arithmetic, as GDScript masks them.
uint crack_hash(ivec3 i, int seed) {
	uint h = (uint(i.x) * 0x8DA6B343u) ^ (uint(i.y) * 0xD8163841u) ^ (uint(i.z) * 0xCB1AB31Fu)
			^ (uint(seed) * 0x9E3779B1u) ^ 0x27D4EB2Fu;
	h ^= h >> 16u;
	h *= 0x7FEB352Du;
	h ^= h >> 15u;
	h *= 0x846CA68Bu;
	h ^= h >> 16u;
	return h;
}


float crack_cellv(ivec3 i, int seed) {
	return float(crack_hash(i, seed) >> 8u) / 16777216.0;
}


// MountainNoise.snoise: quintic value noise, -1..1.
float crack_snoise(vec3 p, int seed) {
	vec3 fl = floor(p);
	ivec3 i = ivec3(fl);
	vec3 t = p - fl;
	vec3 w = t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
	float x00 = mix(crack_cellv(i, seed), crack_cellv(i + ivec3(1, 0, 0), seed), w.x);
	float x10 = mix(crack_cellv(i + ivec3(0, 1, 0), seed), crack_cellv(i + ivec3(1, 1, 0), seed), w.x);
	float x01 = mix(crack_cellv(i + ivec3(0, 0, 1), seed), crack_cellv(i + ivec3(1, 0, 1), seed), w.x);
	float x11 = mix(crack_cellv(i + ivec3(0, 1, 1), seed), crack_cellv(i + ivec3(1, 1, 1), seed), w.x);
	return mix(mix(x00, x10, w.y), mix(x01, x11, w.y), w.z) * 2.0 - 1.0;
}


vec3 crack_jitter(ivec3 i) {
	int s = crack_seed * 16 + 1;
	return vec3(crack_cellv(i, s), crack_cellv(i, s + 1), crack_cellv(i, s + 2));
}


// ArideDesertCorundumPlateauTerrain._edge_distance: metres from [param dir] to the nearest rim, for a pitch [param eff].
float crack_edge_m(vec3 dir, float eff, out vec3 edge_n) {
	edge_n = vec3(0.0);
	float radius = crack_body_radius;
	vec3 q = dir * radius;
	if (crack_meander_amp_m > 0.0) {
		vec3 wv = vec3(0.0);
		float lam = crack_meander_wavelength_m;
		float w = 1.0;
		float norm = 0.0;
		for (int o = 0; o < 2; o++) {
			norm += w;
			if (lam >= 2.0 * eff) {
				vec3 s = dir * (radius / lam);
				int k = crack_seed * 16 + 5 + o * 3;
				wv += w * vec3(crack_snoise(s, k), crack_snoise(s, k + 1), crack_snoise(s, k + 2));
			}
			lam *= 0.5;
			w *= 0.5;
		}
		q += wv * (crack_meander_amp_m / norm);
	}
	vec3 x = q / crack_spacing_m;
	vec3 n = floor(x);
	vec3 f = x - n;
	ivec3 ib = ivec3(n);
	vec3 mr = vec3(0.0);
	ivec3 mg = ivec3(0);
	float md = 1.0e9;
	for (int k = -1; k <= 1; k++) {
		for (int j = -1; j <= 1; j++) {
			for (int i = -1; i <= 1; i++) {
				ivec3 g = ivec3(i, j, k);
				vec3 r = vec3(g) + crack_jitter(ib + g) - f;
				float d = dot(r, r);
				if (d < md) {
					md = d;
					mr = r;
					mg = g;
				}
			}
		}
	}
	float edge = 1.0e9;
	for (int k = -1; k <= 1; k++) {
		for (int j = -1; j <= 1; j++) {
			for (int i = -1; i <= 1; i++) {
				ivec3 g = mg + ivec3(i, j, k);
				vec3 r = vec3(g) + crack_jitter(ib + g) - f;
				vec3 diff = r - mr;
				if (dot(diff, diff) > 1.0e-5) {
					vec3 nd = normalize(diff);
					float e = dot(0.5 * (mr + r), nd);
					if (e < edge) {
						edge = e;
						edge_n = nd;
					}
				}
			}
		}
	}
	float d_m = edge * crack_spacing_m;
	if (crack_rim_amp_m > 0.0) {
		float total = 0.0;
		float lam = crack_rim_wavelength_m;
		float w = 1.0;
		float norm = 0.0;
		for (int o = 0; o < 3; o++) {
			norm += w;
			if (lam >= 2.0 * eff) {
				total += w * crack_snoise(dir * (radius / lam), crack_seed * 16 + 11 + o);
			}
			lam *= 0.5;
			w *= 0.5;
		}
		d_m -= crack_rim_amp_m * total / norm;
	}
	return d_m;
}


#include "res://assets/_universe/environment/terrain/crack_view.gdshaderinc"

// The painted crack's light, on a ground without the corundum's own rock. The section is the carved one (ArideDesertCorundumPlateauTerrain.crack_offset_from_edge):
// vertical walls crack_depth_m high, a flat floor crack_width_m wide. Across the crack, u runs from the near cell's rim
// (-w/2) to the far one's (+w/2) along the edge normal n. With the star at height e over the ground and its
// horizontal share l along n, the wall on the star's side shades the floor over depth * |l| / e; the wall facing the
// star is lit at |l|, the other dark; a wall shows to the eye over depth * |v_n| / v_up, the one facing the eye. Each
// part is lit here from the real star direction, so the cracks turn with the day like the carved ones.
// Returns the albedo factor over the crack (1 = the ground as it is) and its coverage of the pixel in .y.
vec2 crack_paint_light(vec3 bp, float pixel_m, vec3 up_w, vec3 sun_w, vec3 eye_w, mat3 body_to_world, float slope) {
	if (crack_paint <= 0.0 || chunk_pitch_m < crack_width_m * CRACK_CARVE_PITCH) {
		return vec2(1.0, 0.0);  // off, or this chunk carves the network itself
	}
	vec3 dir = normalize(bp);
	// Where the network runs, by the carve's own rule, read at the chunk's vertices (CUSTOM0.w): the zone, the
	// POIs, the massifs, the canyons' walls.
	float mask = clamp(crack_w, 0.0, 1.0);
	if (mask <= 0.01) {
		return vec2(1.0, 0.0);
	}
	vec3 n_body;
	float d = crack_edge_m(dir, max(chunk_pitch_m, crack_finest_m), n_body);
	float half_w = crack_width_m * 0.5;
	float soft = max(pixel_m, 1.0);
	float cover = (1.0 - smoothstep(half_w - soft * 0.5, half_w + soft * 0.5, d)) * clamp(mask * 2.0, 0.0, 1.0);
	if (cover <= 0.0) {
		return vec2(1.0, 0.0);
	}
	// The edge normal, horizontal, in world space.
	vec3 n = body_to_world * n_body;
	n = normalize(n - up_w * dot(n, up_w));
	float u = -d;  // this pixel is on the near cell's side
	float e = max(dot(sun_w, up_w), 0.0);
	float l = dot(sun_w, n);
	float ve = max(dot(eye_w, up_w), 0.05);
	float vn = dot(eye_w, n);
	float depth = crack_depth_m;
	// The floor's shadow: cast by the wall on the star's side, reaching depth |l| / e across.
	float shadow_m = depth * abs(l) / max(e, 0.02);
	float lit_from = l > 0.0 ? half_w - shadow_m : -half_w + shadow_m;  // floor lit on the far side of the shadow
	float floor_lit = l > 0.0 ? 1.0 - smoothstep(lit_from - soft * 0.5, lit_from + soft * 0.5, u)
			: smoothstep(lit_from - soft * 0.5, lit_from + soft * 0.5, u);
	floor_lit *= step(0.0, half_w * 2.0 - shadow_m);
	// The walls the eye sees: the one facing it, over depth |v_n| / v_up from its rim.
	float wall_m = min(depth * abs(vn) / ve, crack_width_m);
	float wall_rim = vn > 0.0 ? -half_w : half_w;  // the wall facing +n sits at -w/2
	float on_wall = 1.0 - smoothstep(wall_m - soft * 0.5, wall_m + soft * 0.5, abs(u - wall_rim));
	// That wall faces +n (at -w/2) or -n (at +w/2): lit by the star's share toward its face.
	float wall_face = vn > 0.0 ? l : -l;
	float wall_light = clamp(wall_face, 0.0, 1.0) / max(e + 0.15, 0.2);
	// In the shade: the sky's light only, bluer and weak.
	float shade = crack_paint_shade;
	float floor_k = mix(shade, 1.0, floor_lit) * 0.85;  // the floor's rubble a little darker than the rim
	float k = mix(floor_k, mix(shade, 1.25, clamp(wall_light, 0.0, 1.0)), on_wall);
	// Far, where the crack is a pixel or less, its parts average: the factor is taken whole, its coverage shrinks.
	return vec2(k, clamp(cover, 0.0, 1.0) * crack_paint);
}

// Snap a tiling scale to the seamless 1/WRAP grid (minimum one repeat/WRAP).
float snap_scale(float raw) {
	return max(round(raw * WRAP), 1.0) / WRAP;
}

// Detail texture side length (px) — used for manual LOD selection.
const float DETAIL_TEX_SIZE = 512.0;

// Manual "min-axis" mip LOD for one triplanar UV.  Hardware aniso is capped at
// 16x, so ground viewed at a grazing angle (>16:1 compression) drops to a
// blurred mip and the detail — and its bump gradient — collapse to a constant.
// Selecting the LOD from the LESS-compressed screen axis (min of the two
// derivative lengths) keeps grazing surfaces sharp with no 16:1 ceiling.
// Derivatives are on the tiled UV (from tri_pos → small, float32-precise).
// It takes the UV's screen derivatives (dFdx, dFdy), not the UV: they are taken once, in uniform flow, at
// the top of fragment(), and the detail may then be skipped per pixel (under Nova's ground).
float aniso_lod(vec2 uv_dx, vec2 uv_dy) {
	vec2 dx = uv_dx * DETAIL_TEX_SIZE;
	vec2 dy = uv_dy * DETAIL_TEX_SIZE;
	return 0.5 * log2(max(min(dot(dx, dx), dot(dy, dy)), 1.0));
}

// Per-plane min-axis LODs for one octave of scale s, from the screen derivatives of the texture position
// (tri_dx = dFdx(tri_pos), tri_dy = dFdy(tri_pos)). Safe anywhere: no derivative is taken here.
vec3 detail_lods(vec3 tri_dx, vec3 tri_dy, float s) {
	return vec3(aniso_lod(tri_dx.yz * s, tri_dy.yz * s), aniso_lod(tri_dx.xz * s, tri_dy.xz * s),
			aniso_lod(tri_dx.xy * s, tri_dy.xy * s));
}

// One detail octave, triplanar-blended.
// Returns: .xyz = world-space bump-normal contribution, .w = height (0–1).
// Forward differences: for each plane, offset the base sample by an EXACT
// world-space step (stable despite float32 world_pos at planetary scale)
// and use the raw height delta (NOT per-metre slope) so the tilt scales with k.
// Fetches are explicit-LOD (textureLod) with caller-supplied min-axis LODs so
// grazing ground keeps its texture and a live bump gradient — and so no
// derivative is taken under a branch (detail_lods takes the ones fragment() took first).
vec4 detail_octave_sample(vec3 wp, float s, float layer, vec3 w, vec3 sgn, float k, vec3 lods) {
	float e = (1.0 / 256.0) / s;               // ~2-texel world step
	vec2 uyz = wp.yz * s;
	vec2 uxz = wp.xz * s;
	vec2 uxy = wp.xy * s;
	float lyz = lods.x;
	float lxz = lods.y;
	float lxy = lods.z;
	float bx = textureLod(detail_textures, vec3(uyz, layer), lyz).r;
	float by = textureLod(detail_textures, vec3(uxz, layer), lxz).r;
	float bz = textureLod(detail_textures, vec3(uxy, layer), lxy).r;
	vec2 gx = vec2(textureLod(detail_textures, vec3(uyz + vec2(e, 0.0) * s, layer), lyz).r - bx,
	               textureLod(detail_textures, vec3(uyz + vec2(0.0, e) * s, layer), lyz).r - bx);
	vec2 gy = vec2(textureLod(detail_textures, vec3(uxz + vec2(e, 0.0) * s, layer), lxz).r - by,
	               textureLod(detail_textures, vec3(uxz + vec2(0.0, e) * s, layer), lxz).r - by);
	vec2 gz = vec2(textureLod(detail_textures, vec3(uxy + vec2(e, 0.0) * s, layer), lxy).r - bz,
	               textureLod(detail_textures, vec3(uxy + vec2(0.0, e) * s, layer), lxy).r - bz);
	vec3 pnx = vec3(sgn.x, -gx * k);              // plane X (yz), base along X
	vec3 pny = vec3(-gy.x * k, sgn.y, -gy.y * k); // plane Y (xz), base along Y
	vec3 pnz = vec3(-gz * k, sgn.z);              // plane Z (xy), base along Z
	return vec4(pnx * w.x + pny * w.y + pnz * w.z,
	            bx * w.x + by * w.y + bz * w.z);
}

// ── Nova helpers ───────────────────────────────────────────────────
vec4 nova_param(int id, int col) {
	return texelFetch(nova_params, ivec2(col, id), 0);
}

#ifdef NOVA
// True where Nova's palette covers the place whole (weights [param w] of the chunk's palette [param ids])
// and every variant weighing there has its albedo and its normal map: the ground's own detail is not seen
// there (fragment() replaces it by Nova's, mix(.., st_sum = 1)). The same tests as Nova's loop in fragment().
bool nova_covers_whole(vec4 w, vec4 ids) {
	if (dot(w, vec4(1.0)) < 0.999) {
		return false;
	}
	float w_in[4] = float[](w.x, w.y, w.z, w.w);
	float id_in[4] = float[](ids.x, ids.y, ids.z, ids.w);
	for (int i = 0; i < 4; i++) {
		int id = int(id_in[i]);
		if (w_in[i] < 0.004 || id <= 0) {
			continue;
		}
		vec4 p0 = nova_param(id, 0);
		vec4 p1 = nova_param(id, 1);
		if (p0.x < 0.0 || p0.y < 0.0 || p1.y <= 0.0) {
			return false;
		}
	}
	return true;
}
#endif

// Altitude over the body's radius of the chunk-local point `surface`: the chunk centre's own altitude
// (exact, nova_center_alt) plus how much higher the point is than the centre, |c + v| - |c| written so that
// no two large numbers are subtracted: (2 u.v + v.v / r) / (sqrt(1 + x) + 1), x = (2 u.v + v.v / r) / r.
// The direction u and length r from the float32 centre are good to 1e-7: millimetres over a chunk.
float nova_altitude(vec3 surface) {
	float r = max(length(chunk_center_local), 1.0);
	float rise = 2.0 * dot(chunk_center_local / r, surface) + dot(surface, surface) / r;
	return nova_center_alt + rise / (sqrt(1.0 + rise / r) + 1.0);
}

float nova_hash(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

// Value noise of period `period` cells: tri_pos wraps every WRAP metres, so the lattice must too.
float nova_noise(vec3 x, float period) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	float n000 = nova_hash(mod(i, period));
	float n100 = nova_hash(mod(i + vec3(1, 0, 0), period));
	float n010 = nova_hash(mod(i + vec3(0, 1, 0), period));
	float n110 = nova_hash(mod(i + vec3(1, 1, 0), period));
	float n001 = nova_hash(mod(i + vec3(0, 0, 1), period));
	float n101 = nova_hash(mod(i + vec3(1, 0, 1), period));
	float n011 = nova_hash(mod(i + vec3(0, 1, 1), period));
	float n111 = nova_hash(mod(i + vec3(1, 1, 1), period));
	return mix(mix(mix(n000, n100, f.x), mix(n010, n110, f.x), f.y),
	           mix(mix(n001, n101, f.x), mix(n011, n111, f.x), f.y), f.z);
}

// Dying Cliffs: the band map's two numbers at body point [param p] (ShoreCliffNative.BandMap): how far inland (m) of
// the nearest lip, with a free end's fade, then without it; past the map, far.
vec2 shore_band_inland(vec3 p) {
	if (!shore_band_on) {
		return vec2(1e9);
	}
	vec3 d = p - shore_band_centre;
	vec2 uv = vec2(dot(d, shore_band_east), dot(d, shore_band_north)) / shore_band_span_m + 0.5;
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		return vec2(1e9);
	}
	return texture(shore_band_map, uv).rg;
}

// The band's broken edge: 1 within shore_band_full_m of the lip ([param inland], m), 0 past it and shore_band_fade_m,
// the limit moved by a noise of a few hundred metres (tri_pos [param tp] for the noise's lattice).
float shore_band_edge(float inland, vec3 tp) {
	float sn = snap_scale(1.0 / 420.0);
	float n = nova_noise(tp * sn + vec3(7.0, 3.0, 11.0), WRAP * sn) * 0.65
			+ nova_noise(tp * sn * 3.1 + vec3(2.0, 9.0, 5.0), WRAP * sn * 3.1) * 0.35;
	float edge = shore_band_full_m + (n - 0.5) * 0.8 * shore_band_fade_m;
	return 1.0 - smoothstep(edge, edge + shore_band_fade_m, inland);
}

// Dying Cliffs: the shore cliff wall's stone on the terrain's own walls near a lip (a plateau crack's walls where the
// crack meets the cliff, the terrain's edge at a line's end, a return of the coast): the hues of shore_wall.gdshader
// (rose, bordeaux, green-grey, ochre, times the plateau rock's pull [param mod], NovaBody.shore_look) drifting in broad
// stretches, the photographed rock (slab_rock: dm_rock_scans.png) on the face's three axes at two scales, its relief
// bent into [param n] (model frame, the face's own). Before the biome tint, as the slabs.
const vec3 SHORE_WALL_ROSE = vec3(0.56, 0.34, 0.34);
const vec3 SHORE_WALL_BORDEAUX = vec3(0.43, 0.23, 0.26);
const vec3 SHORE_WALL_GREEN = vec3(0.37, 0.41, 0.37);
const vec3 SHORE_WALL_OCHRE = vec3(0.52, 0.42, 0.30);

vec2 shore_wall_scan(vec3 p, vec3 w, float layer, vec3 dx, vec3 dy, float tile, inout vec3 dn, float relief) {
	float s = slab_snap(1.0 / tile);
	vec3 q = p * s, gx = dx * s, gy = dy * s;
	vec4 sum = vec4(0.0);
	vec3 d = vec3(0.0);
	float total = 0.0;
	if (w.x > 0.1) {
		vec4 t = textureGrad(slab_rock, vec3(fract(vec2(q.z, -q.y)), layer), vec2(gx.z, -gx.y), vec2(gy.z, -gy.y));
		sum += t * w.x; total += w.x; d += vec3(0.0, t.g - 0.5, t.r - 0.5) * w.x;
	}
	if (w.y > 0.1) {
		vec4 t = textureGrad(slab_rock, vec3(fract(q.xz), layer), gx.xz, gy.xz);
		sum += t * w.y; total += w.y; d += vec3(t.r - 0.5, 0.0, t.g - 0.5) * w.y;
	}
	if (w.z > 0.1) {
		vec4 t = textureGrad(slab_rock, vec3(fract(vec2(q.x, -q.y)), layer), vec2(gx.x, -gx.y), vec2(gy.x, -gy.y));
		sum += t * w.z; total += w.z; d += vec3(t.r - 0.5, t.g - 0.5, 0.0) * w.z;
	}
	sum /= max(total, 1e-3);
	dn += d * (2.0 * relief / max(total, 1e-3));
	return vec2(4.0 * sum.b * sum.b, sum.a);
}

vec3 shore_wall_rock(vec3 p, vec3 dx, vec3 dy, vec3 n, vec3 mod, vec4 tint, float dist, out vec3 bend, out float ao) {
	float sn = snap_scale(1.0 / 420.0), sm = snap_scale(1.0 / 90.0);
	float q0 = clamp((nova_noise(p * sn + vec3(3.0, 17.0, 5.0), WRAP * sn) - 0.5) * 1.3 + 0.5
			+ (nova_noise(p * sm + vec3(13.0, 1.0, 7.0), WRAP * sm) - 0.5) * 0.2, 0.0, 1.0);
	vec3 hue = mix(mix(mix(SHORE_WALL_GREEN, SHORE_WALL_ROSE, smoothstep(0.1, 0.45, q0)), SHORE_WALL_BORDEAUX,
			smoothstep(0.5, 0.8, q0)), SHORE_WALL_OCHRE, smoothstep(0.8, 1.0, q0)) * mod;
	// The rock's own colour at the stone's lightness (NovaBody.rock_wall_tint, DmFineMeshNode.wall_hue).
	hue = mix(hue, vec3(dot(hue, vec3(0.2126, 0.7152, 0.0722))) * tint.rgb, tint.a);
	hue = mix(vec3(dot(hue, vec3(0.333))), hue, 0.9);
	// Soft weights: a terrain wall is a zigzag of facets (its rim snapped vertex by vertex), and sharp ones flipped the
	// projection from facet to facet (chevrons).
	vec3 w = abs(n) * abs(n);
	w /= w.x + w.y + w.z;
	vec3 dn = vec3(0.0);
	float layer = nova_noise(p * snap_scale(1.0 / 160.0) + vec3(5.0), WRAP * snap_scale(1.0 / 160.0)) < 0.5 ? 0.0 : 2.0;
	float near = 1.0 - smoothstep(90.0, 450.0, dist), mid = 1.0 - smoothstep(1500.0, 4500.0, dist);
	float lum = 1.0;
	ao = 1.0;
	if (mid > 0.0) {
		vec2 r = shore_wall_scan(p + vec3(17.0, 0.0, 5.0), w, layer, dx, dy, 14.0, dn, 0.54 * mid);
		lum = mix(1.0, r.x, 0.52 * mid);
		ao = mix(1.0, r.y, 0.6 * mid);
	}
	if (near > 0.0) {
		vec2 r = shore_wall_scan(p, w, 2.0 - layer, dx, dy, 3.6, dn, 0.9 * near);
		lum *= mix(1.0, r.x, 0.65 * near);
		ao *= mix(1.0, r.y, 0.7 * near);
	}
	bend = dn;
	return hue * clamp(lum, 0.4, 1.8);
}

// The corundum plateaus' rock (Nova "ground/corundum*"): corundum_rock().
#include "res://assets/_universe/environment/terrain/corundum_rock.gdshaderinc"
#ifdef NOVA
// The rock laid bare by a canyon, the ground's own: canyon_rock().
#include "res://assets/_universe/environment/terrain/canyon_rock.gdshaderinc"
#endif

// Where the second (k = 0) or third (k = 1) material of a ground lies at p, 0..1 (it covers what exceeds
// 1 - its share): its own slow noise at tiling sp, a whole number of lattice cells apart for each material
// so each has its own patches and the noise still wraps. A blend of noises gathers around 0.5: stretched
// so the share is about the part it covers.
float nova_patch_where(vec3 p, float sp, int k) {
	vec3 off = vec3(17.0, 31.0, 5.0) * float(k);
	float where = nova_noise(p * sp + off, WRAP * sp) * 0.65
			+ nova_noise(p * sp * 2.0 + off, WRAP * sp * 2.0) * 0.35;
	return clamp((where - 0.5) * 1.8 + 0.5, 0.0, 1.0);
}

// The same place pulled by `bias` toward the wet ground: soaked (wet 1) comes first, the noise only breaks
// the rim of the band.
float nova_wet_where(float where, float wet, float bias) {
	return mix(where, wet + (where - 0.5) * 0.6, bias);
}

// Triplanar read of a Nova texture array at tiling s (planes: X → zy, Y → xz, Z → xy), each projection at
// its own position (the columns of pm: steep parallax), over the projections weighing more than
// NOVA_PLANE_MIN only (re-weighted over them): on the ground nearly all the weight is on one, and the two
// others were read for nothing (RTX 2060, 2026-11-22). Read with the screen derivatives of the texture
// position (dx, dy: tri_dx, tri_dy, taken in uniform flow), as nova_hex_tri does: a projection read in one
// pixel and skipped in the next leaves the implicit derivatives undefined.
vec3 nova_tri_read(sampler2DArray tex, float layer, mat3 pm, float s, vec3 w, vec3 dx, vec3 dy) {
	vec3 sum = vec3(0.0);
	float seen = 0.0;
	if (w.x > NOVA_PLANE_MIN) {
		sum += textureGrad(tex, vec3(pm[0].zy * s, layer), dx.zy * s, dy.zy * s).rgb * w.x;
		seen += w.x;
	}
	if (w.y > NOVA_PLANE_MIN) {
		sum += textureGrad(tex, vec3(pm[1].xz * s, layer), dx.xz * s, dy.xz * s).rgb * w.y;
		seen += w.y;
	}
	if (w.z > NOVA_PLANE_MIN) {
		sum += textureGrad(tex, vec3(pm[2].xy * s, layer), dx.xy * s, dy.xy * s).rgb * w.z;
		seen += w.z;
	}
	return sum / max(seen, 0.001);
}

// `tex` of albedo layer `layer` moved away from (contrast > 1) or toward (< 1) the layer's mean colour, read on
// its smallest mipmap: the stones and their gaps part without the ground turning lighter or darker on the whole.
vec3 nova_contrast(vec3 tex, float layer, float contrast) {
	if (abs(contrast - 1.0) < 0.001) {
		return tex;
	}
	vec3 mean = textureLod(nova_albedo, vec3(0.5, 0.5, layer), 16.0).rgb;
	return max(mean + (tex - mean) * contrast, vec3(0.0));
}

// Triplanar albedo of `layer` (nova_tri_read).
vec3 nova_tri_albedo(float layer, mat3 pm, float s, vec3 w, vec3 dx, vec3 dy) {
	return nova_tri_read(nova_albedo, layer, pm, s, w, dx, dy);
}

// The same at one position for the three projections.
vec3 nova_tri_albedo(float layer, vec3 p, float s, vec3 w, vec3 dx, vec3 dy) {
	return nova_tri_albedo(layer, mat3(p, p, p), s, w, dx, dy);
}

vec3 nova_tri_orh(float layer, mat3 pm, float s, vec3 w, vec3 dx, vec3 dy) {
	return nova_tri_read(nova_orh, layer, pm, s, w, dx, dy);
}

// A random texture offset for corner c of the tiling lattice. The lattice is a sheared square grid; in
// the coordinates (2x + y, y) it wraps where the texture does (period cells), so chunks agree.
vec2 nova_hex_offset(vec2 c, float period) {
	vec2 q = vec2(mod(2.0 * c.x + c.y, 4.0 * period), mod(c.y, 2.0 * period));
	vec3 p3 = fract(vec3(q.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

// The triangle of the hex-tiling lattice uv lies in: the texture coordinates of its three corners' reads (each
// corner shifts the texture by its own random offset) and their sharpened weights.
void nova_hex_corners(vec2 uv, float period, out vec2 u0, out vec2 u1, out vec2 u2, out vec3 g) {
	vec2 sk = vec2(uv.x - 0.5 * uv.y, uv.y) * 2.0;
	vec2 base = floor(sk);
	vec2 f = sk - base;
	vec2 c1 = base + vec2(1.0, 0.0);
	vec2 c2 = base + vec2(0.0, 1.0);
	vec2 c0 = base;
	vec3 w = vec3(1.0 - f.x - f.y, f.x, f.y);
	if (f.x + f.y > 1.0) {
		c0 = base + vec2(1.0, 1.0);
		w = vec3(f.x + f.y - 1.0, 1.0 - f.y, 1.0 - f.x);
	}
	u0 = uv + nova_hex_offset(c0, period);
	u1 = uv + nova_hex_offset(c1, period);
	u2 = uv + nova_hex_offset(c2, period);
	g = pow(w, vec3(NOVA_HEX_SHARPNESS));
}

// One projection of a ground's images with hex tiling, first half: the plane is paved with triangles, each
// corner shifts the texture by its own random offset, and the three reads are blended by their distance to the
// corners and by the texture's height, so one of them wins almost everywhere and the seams follow the grain.
// Returns the three reads' weights (0: not read) and gives the blended ORH image (orh_layer; -1 = none).
// gx, gy: screen derivatives of uv (the offsets would break the automatic ones along the triangles' edges).
// Inside a hex one corner weighs nearly everything: a corner that cannot reach NOVA_HEX_SKIP_W is not read
// at all, as planet_surface.gdshader does. 9 reads a plane before, 3 inside a hex. The reads that remain
// keep their anisotropy: seen at 1.7 m, isotropic normal and ORH reads cost 5 to 15 % of the ground's local
// contrast for 0.1 to 0.3 ms.
vec3 nova_hex_weights(vec2 uv, vec2 gx, vec2 gy, float period, float orh_layer, out vec3 orh) {
	vec2 u0;
	vec2 u1;
	vec2 u2;
	vec3 g;
	nova_hex_corners(uv, period, u0, u1, u2, g);
	// A corner that stays under NOVA_HEX_SKIP_W at the top of its height while the others sit at the bottom of
	// theirs: not even its height is read. The corner nearest the pixel always passes (g >= the sum / 3).
	bvec3 near = greaterThanEqual(g * (1.0 + NOVA_HEX_HEIGHT), NOVA_HEX_SKIP_W * (g.x + g.y + g.z + g * NOVA_HEX_HEIGHT));
	vec3 o0 = vec3(1.0, 1.0, 0.5);
	vec3 o1 = o0;
	vec3 o2 = o0;
	if (orh_layer >= 0.0) {
		if (near.x) {
			o0 = textureGrad(nova_orh, vec3(u0, orh_layer), gx, gy).rgb;
		}
		if (near.y) {
			o1 = textureGrad(nova_orh, vec3(u1, orh_layer), gx, gy).rgb;
		}
		if (near.z) {
			o2 = textureGrad(nova_orh, vec3(u2, orh_layer), gx, gy).rgb;
		}
	}
	// The height only settles the seam between two reads: weighted more, the highest of the three would
	// win everywhere and the texture's hollows (its dark cracks) would vanish.
	vec3 ws = g * (vec3(o0.b, o1.b, o2.b) * NOVA_HEX_HEIGHT + 1.0) * vec3(near);
	ws /= ws.x + ws.y + ws.z;
	ws *= vec3(greaterThan(ws, vec3(NOVA_HEX_SKIP_W)));
	ws /= ws.x + ws.y + ws.z;
	orh = o0 * ws.x + o1 * ws.y + o2 * ws.z;
	return ws;
}

// Second half: the albedo and the normal (layers; normal -1 = none) of the reads nova_hex_weights kept (ws).
void nova_hex_surface(vec2 uv, vec2 gx, vec2 gy, float period, vec2 layers, vec3 ws, out vec3 alb, out vec2 nrm) {
	vec2 u0;
	vec2 u1;
	vec2 u2;
	vec3 g;
	nova_hex_corners(uv, period, u0, u1, u2, g);
	alb = vec3(0.0);
	if (ws.x > 0.0) {
		alb += textureGrad(nova_albedo, vec3(u0, layers.x), gx, gy).rgb * ws.x;
	}
	if (ws.y > 0.0) {
		alb += textureGrad(nova_albedo, vec3(u1, layers.x), gx, gy).rgb * ws.y;
	}
	if (ws.z > 0.0) {
		alb += textureGrad(nova_albedo, vec3(u2, layers.x), gx, gy).rgb * ws.z;
	}
	nrm = vec2(0.0);
	if (layers.y >= 0.0) {
		vec2 n = vec2(0.0);
		if (ws.x > 0.0) {
			n += textureGrad(nova_normal, vec3(u0, layers.y), gx, gy).rg * ws.x;
		}
		if (ws.y > 0.0) {
			n += textureGrad(nova_normal, vec3(u1, layers.y), gx, gy).rg * ws.y;
		}
		if (ws.z > 0.0) {
			n += textureGrad(nova_normal, vec3(u2, layers.y), gx, gy).rg * ws.z;
		}
		nrm = (n * 2.0 - 1.0) * NOVA_FLIP_V;
	}
}

// The texture offset of the hex-tiling corner that weighs most at uv (see nova_hex_corners).
vec2 nova_hex_top_offset(vec2 uv, float period) {
	vec2 sk = vec2(uv.x - 0.5 * uv.y, uv.y) * 2.0;
	vec2 base = floor(sk);
	vec2 f = sk - base;
	vec2 c0 = base;
	vec3 w = vec3(1.0 - f.x - f.y, f.x, f.y);
	if (f.x + f.y > 1.0) {
		c0 = base + vec2(1.0, 1.0);
		w = vec3(f.x + f.y - 1.0, 1.0 - f.y, 1.0 - f.x);
	}
	vec2 c = c0;
	if (w.y >= w.x && w.y >= w.z) {
		c = base + vec2(1.0, 0.0);
	} else if (w.z >= w.x && w.z >= w.y) {
		c = base + vec2(0.0, 1.0);
	}
	return nova_hex_offset(c, period);
}

// q on the projection plane of `axis` (a unit axis), as the triplanar reads take it.
vec2 nova_plane(vec3 q, vec3 axis) {
	return axis.x > 0.5 ? q.zy : (axis.y > 0.5 ? q.xz : q.xy);
}

// Steep parallax occlusion mapping on the projection of `axis`: p slid along the view ray (v: towards the
// camera, model space, unit) down to the height field of image `layer` (blue of nova_orh, 1 = top) at
// tiling s, depth_m metres deep under the ground (n: its geometric normal). The slide lies in the ground's
// own plane, never in the projection's (up to 55 degrees off the ground on a planet, where it would slide
// a depth or more even looking straight down, in streaks): looking straight down, nothing slides. With hex
// tiling the heights are those of the read that weighs most at p.
vec3 nova_parallax_axis(vec3 p, vec3 dx, vec3 dy, vec3 v, vec3 n, vec3 axis, float layer, float s, bool hex,
		float depth_m) {
	float vn = dot(v, n);
	// At grazing angles the slide is held to NOVA_POM_MAX_SLIDE depths: beyond, the steps show.
	vec3 slide = -(v - n * vn) / max(abs(vn), 1.0 / NOVA_POM_MAX_SLIDE) * depth_m;
	vec2 gx = nova_plane(dx, axis) * s;
	vec2 gy = nova_plane(dy, axis) * s;
	vec2 off = hex ? nova_hex_top_offset(nova_plane(p, axis) * s, WRAP * s) : vec2(0.0);
	float step_t = 1.0 / float(NOVA_POM_STEPS);
	float t = 0.0;
	float ray = 1.0;
	float h = textureGrad(nova_orh, vec3(nova_plane(p, axis) * s + off, layer), gx, gy).b;
	float last_ray = ray;
	float last_h = h;
	for (int i = 0; i < NOVA_POM_STEPS; i++) {
		if (ray <= h) {
			break;
		}
		last_ray = ray;
		last_h = h;
		ray -= step_t;
		t += step_t;
		h = textureGrad(nova_orh, vec3(nova_plane(p + slide * t, axis) * s + off, layer), gx, gy).b;
	}
	// Between the last step above the surface and the first below it.
	float above = last_ray - last_h;
	float below = h - ray;
	t -= step_t * clamp(below / max(above + below, 0.0001), 0.0, 1.0);
	return p + slide * max(t, 0.0);
}

// The position each of the three projections is read at (columns: the X, Y and Z planes), each slid in
// its own plane. The planet's ground faces no axis over most of its surface, so the projections that
// share it each get their parallax; one that does not count (w) keeps p.
mat3 nova_parallax(vec3 p, vec3 dx, vec3 dy, vec3 view_m, vec3 w, vec3 n, float layer, float s, bool hex,
		float depth_m) {
	vec3 v = normalize(view_m);
	mat3 pm = mat3(p, p, p);
	if (w.x > 0.01) {
		pm[0] = nova_parallax_axis(p, dx, dy, v, n, vec3(1.0, 0.0, 0.0), layer, s, hex, depth_m);
	}
	if (w.y > 0.01) {
		pm[1] = nova_parallax_axis(p, dx, dy, v, n, vec3(0.0, 1.0, 0.0), layer, s, hex, depth_m);
	}
	if (w.z > 0.01) {
		pm[2] = nova_parallax_axis(p, dx, dy, v, n, vec3(0.0, 0.0, 1.0), layer, s, hex, depth_m);
	}
	return pm;
}

// The whiteout blend of three projected normal-map reads (tx, ty, tz) around the geometric normal n.
vec3 nova_whiteout(vec2 tx, vec2 ty, vec2 tz, vec3 w, vec3 n) {
	vec3 nx = vec3(tx + n.zy, abs(n.x));
	vec3 ny = vec3(ty + n.xz, abs(n.y));
	vec3 nz = vec3(tz + n.xy, abs(n.z));
	nx.z *= sign(n.x);
	ny.z *= sign(n.y);
	nz.z *= sign(n.z);
	return normalize(nx.zyx * w.x + ny.xzy * w.y + nz.xyz * w.z);
}

// The micro-grain at p (nova_fine_pos, screen derivatives dx, dy), tiling s, triplanar weights w, around the shading normal n: its
// brightness (0.5 = none) and the normal it bends n to (strength k). A second, coarser read with swapped
// axes hides the repetition of the small tile.
void nova_grain_read(vec3 p, vec3 dx, vec3 dy, float s, vec3 w, vec3 n, float k, out float tone, out vec3 nrm) {
	float s2 = max(round(s * 0.613 * NOVA_FINE_WRAP), 1.0) / NOVA_FINE_WRAP;
	// A projection weighing less than NOVA_PLANE_MIN is not read (neutral: no tone, no bend).
	vec4 ax = vec4(1.0);
	vec4 ay = vec4(1.0);
	vec4 az = vec4(1.0);
	if (w.x > NOVA_PLANE_MIN) {
		ax = textureGrad(nova_grain, p.zy * s, dx.zy * s, dy.zy * s)
				+ textureGrad(nova_grain, p.yz * s2, dx.yz * s2, dy.yz * s2);
	}
	if (w.y > NOVA_PLANE_MIN) {
		ay = textureGrad(nova_grain, p.xz * s, dx.xz * s, dy.xz * s)
				+ textureGrad(nova_grain, p.zx * s2, dx.zx * s2, dy.zx * s2);
	}
	if (w.z > NOVA_PLANE_MIN) {
		az = textureGrad(nova_grain, p.xy * s, dx.xy * s, dy.xy * s)
				+ textureGrad(nova_grain, p.yx * s2, dx.yx * s2, dy.yx * s2);
	}
	tone = (ax.b * w.x + ay.b * w.y + az.b * w.z) * 0.5;
	nrm = nova_whiteout((ax.rg - 1.0) * k, (ay.rg - 1.0) * k, (az.rg - 1.0) * k, w, n);
}

// A mirror grain at p (nova_fine_pos) on the projection of the strongest weight of w, 0..1: how well it
// reflects the sun into the eye, h being the half vector of the sun and the eye (model space). A cell is a
// mirror grain at `density`, its facet tilted at random up to NOVA_GLINT_TILT off the shading normal n; it
// glints when that facet is within NOVA_GLINT_LOBE of h, and only then does it bend the normal (to h, in
// the caller): the other grains keep their light, no checker of tilted cells. The cells are as small as the
// pixel allows (foot: a pixel's size on the ground, metres), two sizes apart by a factor 2, each cell of
// the larger choosing one size once: no blend that would dull a glint. Fixed on the ground: they do not
// swim when the camera moves, only light up and go out as the eye and the sun line up with them.
float nova_glint(vec3 p, vec3 w, vec3 n, vec3 h, float foot, float density) {
	vec2 q = w.x >= w.y && w.x >= w.z ? p.zy : (w.y >= w.z ? p.xz : p.xy);
	float lvl = max(log2(foot * NOVA_GLINT_PIXELS / NOVA_GLINT_CELL), 0.0);
	float big = NOVA_GLINT_CELL * exp2(floor(lvl) + 1.0);
	float cell = nova_hash(vec3(floor(q / big), floor(lvl) + 41.0)) < fract(lvl) ? big : big * 0.5;
	vec2 c = floor(q / cell);
	float salt = log2(cell / NOVA_GLINT_CELL);
	if (nova_hash(vec3(c, salt + 3.0)) >= density) {
		return 0.0;
	}
	float tilt = NOVA_GLINT_TILT * sqrt(nova_hash(vec3(c.yx, salt + 17.0)));
	float turn = 6.2831853 * nova_hash(vec3(c + 0.37, salt + 29.0));
	vec3 t = normalize(cross(n, abs(n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 b = cross(n, t);
	vec3 facet = n * cos(tilt) + (t * cos(turn) + b * sin(turn)) * sin(tilt);
	return smoothstep(cos(NOVA_GLINT_LOBE), cos(NOVA_GLINT_LOBE * 0.4), dot(facet, h));
}

// A ground material's images at p (derivatives dx, dy), tiling s, with hex tiling on the projections that count
// (w: the triplanar weights), first half: its occlusion / roughness / height (orh_layer; -1 = none), and each
// projection's read weights (hw's columns: the X, Y and Z planes) for nova_hex_tri_surface. The height is all
// the overlays' cover needs: a ground one of them hides whole stops here.
void nova_hex_tri_orh(mat3 pm, vec3 dx, vec3 dy, float s, vec3 w, float orh_layer, out vec3 orh, out mat3 hw) {
	float period = WRAP * s;
	orh = vec3(0.0);
	hw = mat3(vec3(0.0), vec3(0.0), vec3(0.0));
	vec3 o;
	float seen = 0.0;
	if (w.x > 0.01) {
		hw[0] = nova_hex_weights(pm[0].zy * s, dx.zy * s, dy.zy * s, period, orh_layer, o);
		orh += o * w.x;
		seen += w.x;
	}
	if (w.y > 0.01) {
		hw[1] = nova_hex_weights(pm[1].xz * s, dx.xz * s, dy.xz * s, period, orh_layer, o);
		orh += o * w.y;
		seen += w.y;
	}
	if (w.z > 0.01) {
		hw[2] = nova_hex_weights(pm[2].xy * s, dx.xy * s, dy.xy * s, period, orh_layer, o);
		orh += o * w.z;
		seen += w.z;
	}
	orh /= max(seen, 0.001);
}

// Second half: its colour and its normal around n (strength k); layers: albedo, normal (-1 = none).
void nova_hex_tri_surface(mat3 pm, vec3 dx, vec3 dy, float s, vec3 w, vec2 layers, float k, vec3 n, mat3 hw,
		out vec3 alb, out vec3 nrm) {
	float period = WRAP * s;
	alb = vec3(0.0);
	vec3 a;
	vec2 nx2 = vec2(0.0);
	vec2 ny2 = vec2(0.0);
	vec2 nz2 = vec2(0.0);
	float seen = 0.0;
	if (w.x > 0.01) {
		nova_hex_surface(pm[0].zy * s, dx.zy * s, dy.zy * s, period, layers, hw[0], a, nx2);
		alb += a * w.x;
		seen += w.x;
	}
	if (w.y > 0.01) {
		nova_hex_surface(pm[1].xz * s, dx.xz * s, dy.xz * s, period, layers, hw[1], a, ny2);
		alb += a * w.y;
		seen += w.y;
	}
	if (w.z > 0.01) {
		nova_hex_surface(pm[2].xy * s, dx.xy * s, dy.xy * s, period, layers, hw[2], a, nz2);
		alb += a * w.z;
		seen += w.z;
	}
	alb /= max(seen, 0.001);
	nrm = nova_whiteout(nx2 * k, ny2 * k, nz2 * k, w, n);
}

// Both halves: a material's colour, occlusion / roughness / height and normal (layers: albedo, normal, orh).
void nova_hex_tri(mat3 pm, vec3 dx, vec3 dy, float s, vec3 w, vec3 layers, float k, vec3 n,
		out vec3 alb, out vec3 orh, out vec3 nrm) {
	mat3 hw;
	nova_hex_tri_orh(pm, dx, dy, s, w, layers.z, orh, hw);
	nova_hex_tri_surface(pm, dx, dy, s, w, layers.xy, k, n, hw, alb, nrm);
}

// ── Wind ripples ("ground/ripples", column 25) ──
// A ground of sand reads its first material flat on the ground, turned to the prevailing wind of its latitude (NovaWind:
// the images' wind blows towards +V), at three sizes at once: the ripples underfoot (the close-up tile), the great ripples
// (the large tile) and the small dunes seen from a crest (RIPPLE_BROAD large tiles). The three projections drew each its own
// ripples, crossed where two of them meet.
// The ground is cut in cubes of RIPPLE_CELL_M (a whole number of them in WRAP), each with its own origin, its own place in the
// images and its own small turn (rad, at most); two lattices half a cube apart, the second seen only near the first one's faces.
const float RIPPLE_CELL_M = 512.0;
const float RIPPLE_SEAM_M = 14.0;
const float RIPPLE_TURN = 0.22;
const float RIPPLE_BROAD = 8.3;
// How much the star's side of the overcast is brighter than the zenith's (0 = none): what models the dunes under the dust sea,
// where nothing casts a shadow.
const float OVERCAST_LEAN = 0.75;
// The lean grows no more once the star is lower than 50 degrees (its cosine): the evening is dark enough.
const float OVERCAST_SIDE = 0.65;

// NovaWind.prevailing: the unit vector the wind blows towards at up (body frame), tangent to the ground.
vec3 ripple_wind(vec3 up) {
	float s = clamp(up.y, -1.0, 1.0);
	float c2 = 1.0 - s * s;
	if (c2 < 1e-6) {
		return vec3(1.0, 0.0, 0.0);
	}
	float c = sqrt(c2);
	vec3 east = vec3(up.z, 0.0, -up.x) / c;
	vec3 north = vec3(-up.x * s, c2, -up.z * s) / c;
	float cos4 = 1.0 - 8.0 * s * s * c2;
	float sin4 = 4.0 * s * c * (1.0 - 2.0 * s * s);
	return normalize(east * -cos4 - north * (0.35 * sin4));
}

// The rippled ground at p (screen derivatives dx, dy) round the normal n: layers = albedo, normal, orh; tiles = the close-up
// one and the large one (m); k = the normal's strength, amount = how much of the ripples is left (0..1). Gives the colour, the
// occlusion / roughness / height, the normal, and in broad the normal without the close-up ripples (for what lies over them).
void nova_ripples(vec3 p, vec3 dx, vec3 dy, vec3 up, vec3 n, vec3 layers, vec2 tiles, float k, float amount,
		out vec3 tex, out vec3 orh, out vec3 nrm, out vec3 broad) {
	vec3 wind = ripple_wind(up);
	vec3 across = cross(up, wind);
	// The crests wander, and fade in places.
	float s1 = snap_scale(1.0 / 27.0);
	float s2 = snap_scale(1.0 / 130.0);
	float n1 = nova_noise(p * s1, WRAP * s1);
	float n2 = nova_noise(p * s2 + vec3(5.0, 9.0, 2.0), WRAP * s2);
	float warp = (n1 - 0.5) * 5.0 + (n2 - 0.5) * 34.0;
	amount *= mix(0.45, 1.0, smoothstep(0.25, 0.6, n1 * 0.5 + n2 * 0.5));
	float size[3] = float[](tiles.x, tiles.y, tiles.y * RIPPLE_BROAD);
	float share[3] = float[](
			tiles.x > 0.0 ? 1.0 - smoothstep(tiles.x * 4.0, tiles.x * 11.0, cam_dist) : 0.0,
			mix(0.42, 0.7, smoothstep(tiles.y * 0.15, tiles.y * 0.8, cam_dist)) * (1.0 - smoothstep(tiles.y * 14.0, tiles.y * 40.0, cam_dist)),
			0.8 * smoothstep(tiles.y * 1.5, tiles.y * 9.0, cam_dist) * (1.0 - smoothstep(tiles.y * 110.0, tiles.y * 220.0, cam_dist)));
	vec3 mean = max(textureLod(nova_albedo, vec3(0.5, 0.5, layers.x), 16.0).rgb, vec3(0.02));
	tex = vec3(0.0);
	orh = vec3(0.0);
	vec3 bend = vec3(0.0);
	vec3 bend_broad = vec3(0.0);
	float left = 1.0;
	for (int l = 0; l < 2 && left > 0.004; l++) {
		vec3 q = p / RIPPLE_CELL_M + 0.5 * float(l);
		vec3 c = floor(q);
		vec3 f = q - c;
		vec3 e = min(f, 1.0 - f) * RIPPLE_CELL_M;
		float w = l == 0 ? smoothstep(0.0, RIPPLE_SEAM_M, min(min(e.x, e.y), e.z) + (n1 - 0.5) * 8.0) : 1.0;
		w *= left;
		left -= w;
		if (w <= 0.004) {
			continue;
		}
		vec3 key = mod(c, WRAP / RIPPLE_CELL_M) + float(l) * 37.0;
		float turn = (nova_hash(key + 3.0) - 0.5) * 2.0 * RIPPLE_TURN;
		vec3 v = normalize(wind + across * turn);
		vec3 u = cross(up, v);
		vec3 at = (f - 0.5) * RIPPLE_CELL_M;
		vec2 uv = vec2(dot(at, u), dot(at, v) + warp);
		vec2 gx = vec2(dot(dx, u), dot(dx, v));
		vec2 gy = vec2(dot(dy, u), dot(dy, v));
		vec3 t = vec3(1.0);
		vec3 o = vec3(1.0, 0.0, 0.5);
		vec2 b = vec2(0.0);
		vec2 bb = vec2(0.0);
		float rough_w = 0.0;
		for (int i = 0; i < 3; i++) {
			float a = share[i] * amount;
			if (a <= 0.004) {
				continue;
			}
			float s = 1.0 / size[i];
			vec2 at_i = uv * s + vec2(nova_hash(key + float(i) * 5.0 + 11.0), nova_hash(key.zxy + float(i) * 7.0 + 23.0));
			t *= mix(vec3(1.0), textureGrad(nova_albedo, vec3(at_i, layers.x), gx * s, gy * s).rgb / mean, a);
			vec3 r = textureGrad(nova_orh, vec3(at_i, layers.z), gx * s, gy * s).rgb;
			o.r *= mix(1.0, r.r, a);
			o.g += r.g * a;
			rough_w += a;
			o.b += (r.b - 0.5) * a * (i == 1 ? 0.8 : 0.4);
			if (layers.y >= 0.0) {
				vec2 slope_i = (textureGrad(nova_normal, vec3(at_i, layers.y), gx * s, gy * s).rg * 2.0 - 1.0) * NOVA_FLIP_V * a;
				b += slope_i;
				if (i > 0) {
					bb += slope_i;
				}
			}
		}
		o.g = rough_w > 0.0 ? o.g / rough_w : NOVA_ROUGH_REF;
		o.b = clamp(o.b, 0.0, 1.0);
		tex += t * mean * w;
		orh += o * w;
		bend += (u * b.x + v * b.y) * w;
		bend_broad += (u * bb.x + v * bb.y) * w;
	}
	nrm = normalize(n + bend * k);
	broad = normalize(n + bend_broad * k);
}

// dune_low on a dune's flank or crest (DuneMeshNative.LowFloor).
const float DUNE_FLANK = 0.04;
// The slip face of a dune, where the sand avalanches: from about 23 degrees, whole at 28 (cosines). Its grains are the coarse
// ones, darker and without ripples, and neither the dust nor the crystals of the hollows stay on it.
const vec2 DUNE_SLIP = vec2(0.92, 0.883);
const vec3 DUNE_SLIP_TINT = vec3(0.78, 0.75, 0.73);

// Where a ground's second material lies (0..1, the most likely at 1) among dunes (low: dune_low): in their hollows, where the
// patches (where, as without dunes) leave tongues of the first one; never on a flank.
float nova_dune_where(float where, float low) {
	return mix(where, where * 0.75 + low * 0.5, min(low / DUNE_FLANK, 1.0));
}

// Among dunes the other materials gather in the troughs of the first one's ripples (x: how much its height decides) over a
// wide rim; from afar, where the ripples are averaged away, the rim is as wide without them (y: its half width).
vec2 nova_dune_rim(float low) {
	float dune = min(low / DUNE_FLANK, 1.0);
	return vec2(mix(0.35, 1.0, dune), mix(0.0, mix(0.09, 0.22, smoothstep(20.0, 150.0, cam_dist)), dune));
}

// How much of ground id its second (x) and third (y) materials cover at p, 0..1, where the first material's
// height is h: a slow noise of its own says where each lies, and it takes the hollows of the first material
// first, so the rim of a patch follows the rock's own grain instead of a flat cross-fade. kept: a patch noise
// already read (-1: not read). shore: how wet the ground is, and how much the second material follows it. low: dune_low
// (nova_dune_where).
vec2 nova_overlay_cover(int id, vec3 p, float h, vec2 kept, vec2 shore, float low) {
	vec2 cover = vec2(0.0);
	for (int k = 0; k < 2; k++) {
		vec4 pa = nova_param(id, 3 + k * 2);
		if (pa.w <= 0.0 || pa.x < 0.0) {
			continue;
		}
		float sp = snap_scale(1.0 / max(nova_param(id, 4 + k * 2).x, 1.0));
		float was = k == 0 ? kept.x : kept.y;
		// Its patches (nova_patch_where, stretched already), pulled toward the first material's hollows.
		float where = was >= 0.0 ? was : nova_patch_where(p, sp, k);
		vec2 rim = nova_dune_rim(low);
		if (k == 0 || pa.x == nova_param(id, 3).x) {
			where = nova_dune_where(where, low);
		}
		where += (0.5 - h) * rim.x;
		// The second material can follow the wet band instead (a damp sand along the sea).
		if (k == 0 && shore.y > 0.0) {
			where = nova_wet_where(where, shore.x, shore.y);
		}
		float soft = max(k == 0 ? nova_param(id, 24).w : 0.07, rim.y);
		float c = smoothstep(1.0 - pa.w - soft, 1.0 - pa.w + soft, where);
		if (k == 0) {
			cover.x = c;
		} else {
			cover.y = c;
		}
	}
	return cover;
}

// Triplanar normal map (whiteout blend around the geometric normal n), model space: the projections
// weighing more than NOVA_PLANE_MIN only, read as nova_tri_read does.
vec3 nova_tri_normal(float layer, mat3 pm, float s, vec3 w, vec3 n, float k, vec3 dx, vec3 dy) {
	vec3 wk = w * step(vec3(NOVA_PLANE_MIN), w);
	vec2 tx = vec2(0.0);
	vec2 ty = vec2(0.0);
	vec2 tz = vec2(0.0);
	if (wk.x > 0.0) {
		tx = (textureGrad(nova_normal, vec3(pm[0].zy * s, layer), dx.zy * s, dy.zy * s).rg * 2.0 - 1.0) * NOVA_FLIP_V * k;
	}
	if (wk.y > 0.0) {
		ty = (textureGrad(nova_normal, vec3(pm[1].xz * s, layer), dx.xz * s, dy.xz * s).rg * 2.0 - 1.0) * NOVA_FLIP_V * k;
	}
	if (wk.z > 0.0) {
		tz = (textureGrad(nova_normal, vec3(pm[2].xy * s, layer), dx.xy * s, dy.xy * s).rg * 2.0 - 1.0) * NOVA_FLIP_V * k;
	}
	return nova_whiteout(tx, ty, tz, wk, n);
}

void vertex() {
	VERTEX += lod_morph_step(CUSTOM2);  // LOD morph, see terrain_far_light
#ifdef GROUND_STAND_IN
	ground_up_view = (MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
#endif
	// Recover the surface position for triplanar UV.
	// For terrain vertices CUSTOM0 is zero so VERTEX + CUSTOM0 == VERTEX.
	// For skirt vertices VERTEX is at the dropped position and CUSTOM0
	// holds the inverse offset back to the surface — keeping triplanar
	// texture continuous across the terrain-to-skirt boundary.
	world_pos    = (MODEL_MATRIX * vec4(VERTEX + CUSTOM0.xyz, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	model_normal = NORMAL;
	// High-precision triplanar position: chunk-local vertex + wrapped chunk
	// origin.  Both terms are small (≤ ~8300 m), so float32 keeps
	// sub-millimetre precision — unlike world_pos (~4.5e6 m → 0.5 m steps).
	tri_pos      = chunk_origin_mod + VERTEX + CUSTOM0.xyz;
	rock         = CUSTOM1;
	// Camera->fragment distance for the far-distance radial normal blend (view space is camera-relative,
	// so this stays float32-precise regardless of the astronomic world position).
	cam_dist     = far_light_cam_dist(MODELVIEW_MATRIX, VERTEX + CUSTOM0.xyz);
#ifdef NOVA
	nova_view.xyz = (inverse(MODELVIEW_MATRIX) * vec4(0.0, 0.0, 0.0, 1.0)).xyz - VERTEX;
#endif
	// TRUE radial 'up' as a world-space direction: the planet-local vertex (chunk_center_local + VERTEX,
	// precise) rotated by the model's linear part (the planet's world rotation; w=0 drops the ~3e10
	// translation, so no float32 blow-up). Smooth sphere normal for the far terminator + star lighting.
	planet_radial_world = far_light_radial(MODEL_MATRIX, VERTEX + CUSTOM0.xyz);
	body_pos = chunk_center_local + VERTEX + CUSTOM0.xyz;
	crack_w = CUSTOM0.w;
	crack_drop_alt.x = max(dot(CUSTOM0.xyz, normalize(body_pos)), 0.0);
	{
		vec3 v = VERTEX + CUSTOM0.xyz;
		float l = length(chunk_center_local);
		float r = dot(v, normalize(body_pos));
		crack_drop_alt.y = r - max(dot(v, v) - r * r, 0.0) / (2.0 * l) + (l - crack_body_radius);
	}
	detail_layer = floor(UV2.x + 0.001);    // integer layer index (0 = blank)
	dune_low = clamp((UV2.x - detail_layer) * 2.0, 0.0, 1.0);  // the fraction, up to a half (DuneMeshNative.LowShare)
	detail_scale = UV2.y;    // per-biome tiling scale (world-space)
	nova_w     = CUSTOM3;
#ifdef NOVA
	nova_view.w = nova_altitude(VERTEX + CUSTOM0.xyz);
	nova_fine_pos = mod(chunk_origin_mod, NOVA_FINE_WRAP) + VERTEX + CUSTOM0.xyz;
#endif
	// VERTEX already stores the final geometry position (dropped for
	// skirt vertices, surface for terrain) — no displacement needed.
}

// The view whose depth pass is being drawn (GroundPassFlag): its camera's back axis, its projection's vertical scale. Zero, the
// default: none is.
uniform sampler2D depth_pass_view : filter_nearest, repeat_disable, hint_default_transparent;


// Whether this is that pass of that view: a mirror or a reflection probe never recognises itself in it.
bool in_depth_pass(mat4 inv_view, mat4 projection) {
	vec4 view = texelFetch(depth_pass_view, ivec2(0), 0);
	return view.w > 0.0 && distance(view.xyz, inv_view[2].xyz) < 1e-4 && abs(abs(projection[1][1]) - view.w) < 1e-3;
}


#ifdef NOVA
#include "res://scenes/planet/rivers/river_banks.gdshaderinc"
#include "res://scenes/planet/nova/grass/grass_floor.gdshaderinc"
#include "res://scenes/planet/nova/crash_ground.gdshaderinc"
#endif
void fragment() {
	float crack_drop = crack_drop_alt.x;
	float cor_alt = crack_drop_alt.y;
	float nova_alt = nova_view.w;
#ifdef GROUND_STAND_IN
	if (stand_in_underside(VERTEX)) {
		discard;
	}
#endif
#ifdef NOVA
	// Where a wreck lies (NovaCrashPlain).
	vec3 crash_at = crash_place(tri_pos);
	bool crashed = crash_spans.w > 0.0 && crash_near(crash_at, body_pos);
#ifdef GROUND_CUT
	if (crashed && crash_cut(crash_at)) {
		discard;
	}
#endif
#endif
	// ── Base biome colour from vertex color ─────────────────────────
	vec3 biome_color = mix(base_color.rgb, COLOR.rgb, vertex_color_strength);

	// ── Triplanar detail texture ────────────────────────────────────
	// Sample the detail texture array using world-space triplanar UVs.
	// Each detail layer is a grayscale modifier centred on 0.5.
	// ── Cliff factor (computed early) ───────────────────────────────
	// From the GEOMETRIC normal — never the bump-perturbed one, whose tilt
	// swings by tens of degrees and would flip surfaces in/out of the cliff
	// path per-fragment.  Computed here (before any texturing) so its VALUE —
	// not a per-fragment branch — blends the cliff result (the detail's LODs come from
	// tri_dx / tri_dy, taken in uniform flow before any branch).
	// The radial computed in vertex(), NOT normalize(world_pos). The comment on planet_radial_world
	// above already spells out why: w = 0 drops the model matrix's translation. world_pos keeps it,
	// and on the CLIENT that translation is the planet's Kepler position -- tarsis_4 orbits at
	// 0.63-0.67 AU, i.e. ~1e11 m from the universe root, against a 6.36e6 m radius. normalize() of
	// that returns the star-to-planet direction, which varies by 0.004 degrees across the whole
	// globe: `slope` was therefore not the local slope at all, but the dot of the surface normal
	// with a planet-wide constant. Every face on the star-facing hemisphere fell under
	// cliff_slope_threshold and rendered as cliff -- albedo pulled 30 % toward cliff_tint and
	// ROUGHNESS forced up -- while genuinely vertical faces elsewhere were missed.
	//
	// It only shows on the client: planet_body.gd returns early from _place_at_time() under
	// Engine.is_editor_hint() or dedicated_server, so in the editor and on the server the planet
	// sits at the origin and normalize(world_pos) happens to be right. That is why it survived.
	vec3 planet_up = planet_radial_world;
	float slope = dot(world_normal, planet_up);  // 1.0 = flat, 0.0 = vertical
	float dune_slip = min(dune_low / DUNE_FLANK, 1.0) * smoothstep(-DUNE_SLIP.x, -DUNE_SLIP.y, -slope);
	float cliff_lo = cliff_slope_threshold - cliff_blend_range;
	float cliff_hi = cliff_slope_threshold + cliff_blend_range;
	float cliff_factor = 1.0 - smoothstep(cliff_lo, cliff_hi, slope);

	float detail = 0.5;  // neutral (no modification)
	// Surface normal used for shading — starts as the geometric normal and is
	// perturbed by the detail height below so the rock micro-relief is lit.
	vec3 shaded_normal = world_normal;
	// Model frame (tri_pos's) <-> world. The chunk's basis is the planet's rotation, no scale.
	mat3 m2w = mat3(MODEL_MATRIX);
	mat3 w2m = transpose(m2w);
	vec3 nrm_m = normalize(model_normal);

	// Screen derivatives of the texture position, taken here in uniform flow: the detail's LODs and Nova's
	// hex tiling read with them under branches that differ from pixel to pixel.
	vec3 tri_dx = dFdx(tri_pos);
	vec3 tri_dy = dFdy(tri_pos);
	// The same for the micro-grain and the sparkle (nova_fine_pos), Nova only.
	vec3 fine_dx = vec3(0.0);
	vec3 fine_dy = vec3(0.0);
#ifdef NOVA
	fine_dx = dFdx(nova_fine_pos);
	fine_dy = dFdy(nova_fine_pos);
#endif
	// Under Nova's ground the detail octaves are not read where Nova's look is the whole look (27 to 45
	// texture reads a pixel, all thrown away by the mix with st_sum = 1).
	bool nova_owns = false;
#ifdef NOVA
	nova_owns = nova_on && nova_covers_whole(nova_w, nova_palette);
#endif

	if (detail_scale > 0.0 && !nova_owns) {
		vec3 n = abs(nrm_m);
		n = pow(n, vec3(triplanar_sharpness));
		n /= (n.x + n.y + n.z);

		// Snap all octave scales to the seamless 1/WRAP grid (see tri_pos).
		float s = snap_scale(detail_scale);
		float layer = detail_layer;
		vec3 sgn = sign(nrm_m);

		// ── Three detail octaves ─────────────────────────────────────
		// Each octave contributes to BOTH the albedo modifier (height) and
		// the lit bump normal.  The mesh geometry is smoothed by distance-
		// LOD, but these per-fragment octaves are not:
		//   base  — the per-biome scale (~1 repeat/km for rock): the broad
		//           pattern you see on distant terrain.
		//   fine  — base × detail_fine_ratio: cm-scale grain underfoot.
		//   macro — base × detail_macro_ratio: broad swells.
		float sf = snap_scale(s * detail_fine_ratio);
		float sm = snap_scale(s * detail_macro_ratio);

		vec4 base_o = detail_octave_sample(tri_pos, s, layer, n, sgn,
				detail_bump_strength, detail_lods(tri_dx, tri_dy, s));
		detail = base_o.w;
		vec3 bn = base_o.xyz;
		// Count the base terms accumulated in bn: every octave carries one
		// sgn*n (the triplanar reconstruction of world_normal).  They are
		// subtracted below so only the gradient perturbation survives.
		float oct = 1.0;

		if (detail_fine_strength > 0.0) {
			vec4 fine_o = detail_octave_sample(tri_pos, sf, layer, n, sgn,
					detail_bump_strength * detail_fine_strength, detail_lods(tri_dx, tri_dy, sf));
			// Add the fine grain to the albedo modifier around neutral 0.5.
			detail = clamp(detail + (fine_o.w - 0.5) * detail_fine_strength, 0.0, 1.0);
			bn += fine_o.xyz;
			oct += 1.0;
		}

		if (detail_macro_strength > 0.0) {
			bn += detail_octave_sample(tri_pos, sm, layer, n, sgn,
					detail_bump_strength * detail_macro_strength, detail_lods(tri_dx, tri_dy, sm)).xyz;
			oct += 1.0;
		}

		// ── Cliff detail swap ────────────────────────────────────────
		// Steep faces blend in the cliff detail LAYER (e.g. rock on a sand
		// biome).  Skipped when the cliff layer+scale already equal the base
		// (true for whole-rock biomes like corundum) — a UNIFORM condition
		// (all inputs are per-draw constants).
		float cs = snap_scale(cliff_tiling_scale);
		float cl = cliff_detail_layer_index;
		if (abs(cl - layer) > 0.5 || abs(cs - s) > 1e-9) {
			float csf = snap_scale(cs * detail_fine_ratio);
			vec4 cbase = detail_octave_sample(tri_pos, cs, cl, n, sgn,
					detail_bump_strength, detail_lods(tri_dx, tri_dy, cs));
			float cliff_detail = cbase.w;
			vec3 cbn = cbase.xyz;
			float coct = 1.0;  // the cliff path has no macro octave
			if (detail_fine_strength > 0.0) {
				vec4 cfine = detail_octave_sample(tri_pos, csf, cl, n, sgn,
						detail_bump_strength * detail_fine_strength, detail_lods(tri_dx, tri_dy, csf));
				cliff_detail = clamp(cliff_detail + (cfine.w - 0.5) * detail_fine_strength, 0.0, 1.0);
				cbn += cfine.xyz;
				coct += 1.0;
			}
			detail = mix(detail, cliff_detail, cliff_factor);
			bn = mix(bn, cbn, cliff_factor);
			oct = mix(oct, coct, cliff_factor);  // bn's base count follows the same blend
		}

		if (detail_bump_strength > 0.0) {
			// Perturb the TRUE geometric normal — never replace it with bn.
			// Each octave's base term in bn is sgn*n, the triplanar reconstruction
			// of world_normal, which sharpness-warps it toward the dominant
			// coordinate axis (~23 deg of tilt on ground whose radial has no
			// dominant axis).  A fixed world-space tilt is invisible under the
			// high sun but flips N.L sign under a grazing local light (the torch
			// lighting the ground from one azimuth and not from the opposite one).
			// Subtracting one base per contributing octave (oct, counted above
			// and cliff-blended with bn) leaves the pure gradient perturbation,
			// which then rides on world_normal — brought from tri_pos's frame, which
			// bn is in, to world space.
			shaded_normal = normalize(world_normal + m2w * (bn - sgn * n * oct));
		}
	}

	// Cliff face tint (applied regardless of layer swap — greys/roughens steep rock).
	vec3 own_color = biome_color;
	biome_color = mix(biome_color, cliff_tint.rgb, cliff_factor * cliff_tint_strength);

	// Blend: detail 0.5 = no change, <0.5 darkens, >0.5 brightens.
	// Using overlay-style blending for natural look.
	float mod = mix(1.0, detail * 2.0, detail_strength);
	vec3 sn_m = w2m * shaded_normal;

	// ── Nova: each palette variant's texture, relief and roughness, blended by the vertex
	// weights sharpened against the texture's own brightness (a height blend: the transition follows
	// the grain of the ground instead of the triangles).
	// A variant with no texture keeps this shader's own detail (mod, sn_m) under its other settings.
	// In the depth pass of the game's view, the mesh's normal is enough: its rock is worked out once, with the colours.
	float st_sum = nova_on && !in_depth_pass(INV_VIEW_MATRIX, PROJECTION_MATRIX) ? dot(nova_w, vec4(1.0)) : 0.0;
	vec3 st_col = vec3(1.0);
	float st_rough = roughness;
	float night_glow = 0.0;  // the light the ground gives at night, as a share of its colour
	// How much of the fragment is a glinting grain (sparkle, below).
	float glint_on = 0.0;
	// The corundum rock's share of the fragment and its specular.
	float cor_w = 0.0;
	float cor_spec = 0.0;
	vec3 cor_col = vec3(0.0);
	float cor_glow = 0.0;
	float crack_day = 1.0;  // how much of the sun comes down to a point of a canal
	float mod_detail = mod;
	vec3 sn_detail = sn_m;
	// A canyon's rock (canyon_rock.gdshaderinc): how much of the fragment it is, then what it is worked out from and gives.
	float cy_w = canyon_pack_range.z > 0.5 && (rock.w > 0.5 * CANYON_PACK_FLAG || crack_w > 15000.0) ? canyon_weights(COLOR.a).x : 0.0;
	float cy_sum = 0.0;
	float cy_cor = 0.0;
	float cy_night = 0.0;
	vec3 cy_light = vec3(0.0);
	vec3 cy_deep = vec3(0.0);
	float cy_rough = 0.0;
	float cy_bed = 0.0;
	float cy_flat = 0.0;  // how much of the canyon's flat ground it is: floor, scree, benches
	float cy_steep = 0.0;
	if (st_sum > 0.004) {
		// A sharp choice between the three projections: the planet's ground faces no axis over most of its
		// surface, and a wide blend lays two stretched copies of every stone over each other.
		vec3 tw = pow(abs(nrm_m), vec3(max(triplanar_sharpness, NOVA_TRIPLANAR_SHARPNESS)));
		tw /= (tw.x + tw.y + tw.z);
		vec3 cols[4];
		vec3 nrms[4];
		float wts[4];
		float rgh[4];
		float wsum = 0.0;
		// Plain arrays: indexing a vector with a loop variable is not portable to every backend.
		// What each variant asks of the micro-grain (strength, tile) and the sparkle (strength, density),
		// blended after the loop.
		float grain_s[4];
		float grain_t[4];
		float glint_s[4];
		float glint_d[4];
		float w_in[4] = float[](nova_w.x, nova_w.y, nova_w.z, nova_w.w);
		// The swash over this ground (ocean step 5): soaked now, glossy, damp (the band of the sea of the moment instead
		// of the fixed wet band), the foam lines; near the camera and near the still water only.
		vec4 beach_w = vec4(-1.0);
		float shore_z = nova_alt - nova_sea_level_m;
		if (shore_swash == 1 && shore_mode > 0 && shore_z > -0.5 && shore_z < SEA_SWASH_TOP + 0.3) {
			float beta = clamp(sqrt(max(1.0 - slope * slope, 0.0)) / max(slope, 0.05), 0.002, 0.25);
			// Over the computed beach (ocean step 6) its face, as the sea's swash lens: one front for both.
			beta = shore_v6 == 1 && shore_face > 0.0 ? shore_face : beta;
			vec4 st = shore_runup_stats(beta);
			if (cam_dist < 4000.0) {
				beach_w = shore_wetness(shore_site(tri_pos, beta), shore_z, shore_time, st);
			} else {
				// Far: only the damp band of this sea (its high-water mark), no moving swash.
				beach_w = vec4(0.0, 0.0, shore_damp(shore_site(tri_pos, beta), shore_z, st), 0.0);
			}
		}
		float id_in[4] = float[](nova_palette.x, nova_palette.y, nova_palette.z, nova_palette.w);
		// The slabs' plane is picked by the ground's smooth up (the planet-local position, model frame).
		vec3 slab_up = normalize(body_pos);
		float slab_pix_m = max(max(length(tri_dx), length(tri_dy)), 0.002);
		// Near a shore cliff (Dying Cliffs): how much the plateau's ground is slabs here.
		vec2 shore_in = cam_dist < 6000.0 ? shore_band_inland(body_pos) : vec2(1e9);
		float shore_w = shore_in.x < 1e8 ? shore_band_edge(shore_in.x, tri_pos) : 0.0;
		// Only on the plateau's top: its walls (a crack's, the terrain's own beside the cliff, a 4 m grid zigzagging
		// across a near vertical face) keep the ground's rock, or their teeth drew pale slabs.
		// ... and their walls are the cliff wall's stone (Dying Cliffs): the face's own normal (flat, the triangle's), not
		// the vertex normals (a crack's rim and foot vertices take the ground's), turned towards the eye.
		vec3 geo_n = normalize(cross(tri_dx, tri_dy));
		if (dot(geo_n, nova_view.xyz) < 0.0) {
			geo_n = -geo_n;
		}
		float shore_wall_w = shore_in.y < 1e8
				? shore_band_edge(shore_in.y, tri_pos) * (1.0 - smoothstep(0.55, 0.75, dot(geo_n, slab_up))) : 0.0;
		shore_w *= smoothstep(0.82, 0.93, dot(nrm_m, slab_up));
		// A chunk that paints the canals instead of carving them (crack_view).
		bool crack_painted = chunk_pitch_m >= crack_width_m * CRACK_CARVE_PITCH;
		float crack_cover = 0.0;
		float crack_past_m = 1000.0;
		vec3 crack_hit;
		float crack_fall;
		float crack_into;
		vec3 crack_wall_n;
		vec3 crack_dx = tri_dx;
		vec3 crack_dy = tri_dy;
		if (crack_paint > 0.0) {
			vec3 sun_m = w2m * star_dir_world;
			if (crack_painted) {
				if (crack_w > 0.01) {
					vec3 ray = -normalize(nova_view.xyz);
					crack_cover = crack_view(body_pos, slab_up, ray, crack_drop, tri_dx, tri_dy, crack_past_m, crack_hit, crack_fall,
							crack_into, crack_wall_n) * clamp(crack_w * 2.0, 0.0, 1.0) * crack_paint;
					if (crack_cover > 0.0) {
						if (crack_into <= 0.0) {
							// On the wall a pixel is as long as the ray makes it.
							float facing = min(dot(ray, crack_wall_n), -0.12);
							crack_dx -= ray * (dot(tri_dx, crack_wall_n) / facing);
							crack_dy -= ray * (dot(tri_dy, crack_wall_n) / facing);
						}
						float lit = crack_sunlit(body_pos + crack_hit, slab_up, sun_m, crack_fall,
								max(min(slab_pix_m, sqrt(length(crack_dx) * length(crack_dy))), 2.0));
						if (crack_into <= 0.0) {
							lit *= crack_faces(crack_wall_n, sun_m);
						}
						crack_day = mix(1.0, lit, crack_cover);
						// Past radial_blend_far the light is the smooth ground's: what the wall takes of it is said here.
						if (crack_into <= 0.0) {
							crack_day *= mix(1.0, clamp(dot(sun_m, crack_wall_n) / max(dot(sun_m, slab_up), 0.15), 0.0, 1.4),
									far_light_blend(cam_dist) * crack_cover);
						}
					}
				}
			} else if (crack_w <= 0.0 && cam_dist > 380.0) {
				// Carved, past the reach of the cast shadows: the same shade.
				float fall = crack_depth_m * (crack_w < -1.5 && crack_w > -3.5 && dot(geo_n, slab_up) < 0.7 ? clamp(-crack_w - 2.0, 0.0, 1.0)
						: dot(geo_n, slab_up) < 0.5 ? clamp(crack_w / -0.05, 0.0, 1.0) : 1.0);
				float lit = crack_sunlit(body_pos, slab_up, sun_m, fall, max(slab_pix_m, 2.0));
				if (dot(geo_n, slab_up) < 0.5) {
					lit *= crack_faces(geo_n, sun_m);
				}
				crack_day = mix(1.0, lit, smoothstep(380.0, 490.0, cam_dist));
			}
		}
#ifdef NOVA
		if (cy_w > 0.003 && crack_w < 15000.0) {
			float stands = dot(nrm_m, slab_up);
			float face_up = canyon_face_up(tri_dx, tri_dy, slab_up, stands);
			cy_bed = smoothstep(0.47, 1.0, canyon_weights(COLOR.a).y) * smoothstep(0.80, 0.95, face_up);
			cy_steep = 1.0 - canyon_flat(stands, face_up);
			cy_flat = max(1.0 - cy_steep, cy_bed);
		}
#endif
		// How far the evening is here, 0 by day and 1 from the full evening to the end of the night.
		float night = 1.0 - smoothstep(nova_evening.x, nova_evening.y, dot(star_dir_world, planet_radial_world));
		for (int i = 0; i < 4; i++) {
			cols[i] = vec3(1.0);
			nrms[i] = sn_detail;
			rgh[i] = roughness;
			wts[i] = 0.0;
			grain_s[i] = 0.0;
			grain_t[i] = 0.2;
			glint_s[i] = 0.0;
			glint_d[i] = 0.0;
			float wi = w_in[i];
			int id = int(id_in[i]);
			if (wi < 0.004 || id <= 0) {
				continue;
			}
			vec4 p0 = nova_param(id, 0);
			vec4 p1 = nova_param(id, 1);
			vec4 p2 = nova_param(id, 2);
			vec4 p7 = nova_param(id, 7);
			vec4 p8 = nova_param(id, 8);
			vec4 p12 = nova_param(id, 12);
			// Slabs near enough to be the whole look (ground_slabs.gdshaderinc): the ground's own textures, its overlays
			// and its relief are not read at all (they would only be thrown away under the slabs).
			vec4 p11 = nova_param(id, 11);
			vec4 p19 = nova_param(id, 19);
			if (cy_w > 0.003) {
				// The mean of this ground as it is drawn, which its rock is: its image's, its gain, its tint.
				vec3 tone = own_color;
				vec3 dark = pow(max(tone, vec3(0.0)), vec3(1.40)) * 0.50;
				if (p19.a > 0.0) {
					dark = mix(dark, nova_param(id, 20).rgb * 0.95, 0.22);
				} else {
					vec4 dusk = night > 0.0 ? nova_param(id, 23) : vec4(0.0);
					vec3 mean = p0.x >= 0.0 ? textureLod(nova_albedo, vec3(0.5, 0.5, p0.x), 16.0).rgb * p1.x : vec3(1.0);
					tone = mix(vec3(1.0), mean, p0.w) * mix(p8.rgb, dusk.rgb, dusk.w * night) * mix(own_color, vec3(1.0), p7.w) / 0.72;
					// Its dark is a deeper hue of it: greyer, a pale ground's walls were a grey rock from elsewhere.
					float lum = dot(tone, vec3(0.2126, 0.7152, 0.0722));
					dark = max(mix(vec3(lum), tone, 2.0), vec3(0.0)) * pow(lum, 0.40) * 0.50;
				}
				cy_sum += wi;
				cy_light += wi * tone * 0.72;
				cy_deep += wi * dark;
				cy_cor += p19.a > 0.0 ? wi : 0.0;
				cy_night += wi * nova_param(id, 25).z;
				if (cy_w > 0.99 && (cy_flat <= 0.0 || p19.a > 0.0)) {
					continue;  // nothing of the ground itself shows
				}
			}
			// The shore cliff's slabs (column 13, their tints in 14 to 16, the colour itself: own colour 1), where the
			// variant has none of its own.
			bool shore_slab = p11.x <= 0.0 && shore_w > 0.0 && nova_param(id, 13).x > 0.0;
			if (shore_wall_w > 0.5 && nova_param(id, 13).x > 0.0) {
				vec3 wb;
				float wao;
				vec3 rk = shore_wall_rock(tri_pos, tri_dx, tri_dy, geo_n, nova_param(id, 17).rgb,
						nova_param(id, 18), cam_dist, wb, wao);
				cols[i] = rk * wao * shore_light_comp / max(biome_color, vec3(0.02));
				nrms[i] = normalize(geo_n + wb);
				rgh[i] = 0.84;
				wts[i] = pow(max(wi, 1e-4), p1.w);
				wsum += wts[i];
				continue;
			}
			// A corundum plateau's rock (corundum_rock.gdshaderinc) is the whole look: none of the ground's textures is read.
			if (p19.a > 0.0 && !(shore_slab && shore_w > 0.999)) {
				vec4 p20 = nova_param(id, 20);
				vec4 p21 = nova_param(id, 21);
				vec3 cb;
				vec3 ca;
				float cr;
				float cs;
				float cg;
				// A chunk that paints the canals instead of carving them paints the plateau's blocks too.
				float rim_d = !crack_painted ? crack_w : crack_w > 0.95 ? 4000.0 : 3000.0;
				vec3 rock_prm = vec3(p20.a, p21.a, nova_param(id, 22).x);
				vec3 rock_n = nrm_m;
				vec3 rich = pow(p20.rgb, vec3(1.0 / 2.2));  // the rock's dark tint as the vertices' colours are written
				if (crack_cover < 1.0) {
					// Along a canal the rock is richer (RockImpurity), as the carved chunk's vertices say.
					vec3 tone = crack_painted ? mix(own_color, rich, crack_richness(0.0) * (1.0 - clamp(crack_past_m / 22.0, 0.0, 1.0))) : own_color;
					corundum_rock(tri_pos, cor_alt, slab_up, rim_d > COR_BLOCK ? nrm_m : geo_n, tri_dx, tri_dy, normalize(nova_view.xyz), rim_d,
							UV, tone, p20.rgb, rock_prm, cam_dist, slab_pix_m, ca, cb, cr, cs, cg);
				}
				if (crack_cover > 0.0) {
					vec3 cna = crack_into > 0.0 ? slab_up : crack_wall_n;
					float down = clamp(crack_fall / crack_depth_m, 0.0, 1.0);
					vec3 cna_a;
					vec3 cna_b;
					float cna_r;
					float cna_s;
					float cna_g;
					corundum_rock(tri_pos + crack_hit, cor_alt - crack_fall, slab_up, cna, crack_dx, crack_dy, normalize(nova_view.xyz),
							crack_into > 0.0 ? -max(crack_into, 0.06) : -0.05 * down, vec2(0.0),
							mix(own_color, rich, crack_richness(down)), p20.rgb, rock_prm, cam_dist, slab_pix_m,
							cna_a, cna_b, cna_r, cna_s, cna_g);
					ca = crack_cover < 1.0 ? mix(ca, cna_a, crack_cover) : cna_a;
					cb = crack_cover < 1.0 ? mix(cb, cna_b, crack_cover) : cna_b;
					cr = crack_cover < 1.0 ? mix(cr, cna_r, crack_cover) : cna_r;
					cs = crack_cover < 1.0 ? mix(cs, cna_s, crack_cover) : cna_s;
					cg = crack_cover < 1.0 ? mix(cg, cna_g, crack_cover) : cna_g;
					rock_n = normalize(mix(nrm_m, cna, crack_cover));
				}
				cor_glow += pow(max(wi, 1e-4), p1.w) * cg;
				if (shore_slab) {
					float sj;
					vec3 sb;
					vec3 slab = ground_slab(tri_pos, slab_up, tri_dx, tri_dy, nova_param(id, 13), nova_param(id, 14).rgb,
							nova_param(id, 15).rgb, nova_param(id, 16).rgb, cam_dist, slab_pix_m, sj, sb);
					ca = mix(ca, slab * shore_light_comp, shore_w);
					cb = mix(cb, sb, shore_w);
				}
				cor_col += pow(max(wi, 1e-4), p1.w) * ca;  // whole at the end: a tint without blue cannot be divided out
				cols[i] = ca / max(biome_color, vec3(0.02));
				nrms[i] = normalize((dot(geo_n, slab_up) < 0.5 && rim_d > -1.5 && rim_d < COR_PAINT ? geo_n : rock_n) + cb);
				rgh[i] = cr;
				grain_s[i] = 0.0;
				grain_t[i] = 0.2;
				glint_s[i] = p8.a;
				glint_d[i] = p12.x;
				wts[i] = pow(max(wi, 1e-4), p1.w);
				wsum += wts[i];
				cor_w += wts[i];
				cor_spec += wts[i] * cs;
				continue;
			}
			if ((p11.x > 0.0 || (shore_slab && shore_w > 0.999)) && cam_dist < 4500.0) {
				float sj;
				vec3 sb;
				vec4 sp = shore_slab ? nova_param(id, 13) : p11;
				vec3 slab = shore_slab
						? ground_slab(tri_pos, slab_up, tri_dx, tri_dy, sp, nova_param(id, 14).rgb, nova_param(id, 15).rgb,
								nova_param(id, 16).rgb, cam_dist, slab_pix_m, sj, sb)
						: ground_slab(tri_pos, slab_up, tri_dx, tri_dy, sp, p8.rgb, nova_param(id, 9).rgb,
								nova_param(id, 10).rgb, cam_dist, slab_pix_m, sj, sb);
				cols[i] = slab * (shore_slab ? shore_light_comp / max(biome_color, vec3(0.02))
						: mix(vec3(1.0), 1.0 / max(biome_color, vec3(0.02)), p7.w));
				nrms[i] = normalize(nrm_m + sb);
				float r0 = clamp(p1.z + p12.y, 0.04, 1.0);
				rgh[i] = mix(r0, clamp(r0 - 0.35, 0.25, 1.0), sp.w * (1.0 - sj));
				grain_s[i] = p12.z * 0.1;
				grain_t[i] = p7.z;
				glint_s[i] = p8.a;
				glint_d[i] = p12.x;
				float edge_s = 1.0;
				if (wi < 0.996 && cam_dist < NOVA_EDGE_FAR) {
					float se = snap_scale(1.0 / NOVA_EDGE_PATCH_M);
					vec3 oe = vec3(41.0, 13.0, 29.0) * float(id);
					float ne = nova_noise(tri_pos * se + oe, WRAP * se) * 0.65
							+ nova_noise(tri_pos * se * 3.0 + oe, WRAP * se * 3.0) * 0.35;
					edge_s = mix(mix(NOVA_EDGE_LOW, NOVA_EDGE_HIGH, ne), 1.0, smoothstep(NOVA_EDGE_NEAR, NOVA_EDGE_FAR, cam_dist));
				}
				wts[i] = pow(max(wi * edge_s, 1e-4), p1.w);
				wsum += wts[i];
				continue;
			}
			vec4 p27 = nova_param(id, 27);
			// Wetness over the body's sea: soaked at the sea's altitude, dry from the top of the band up.
			float wet = p27.x > 0.0 ? 1.0 - smoothstep(0.0, p27.x, nova_alt - nova_sea_level_m) : 0.0;
			if (p27.x > 0.0 && beach_w.x >= 0.0) {
				wet = beach_w.z;
			}
			float s = snap_scale(1.0 / max(p0.z, 0.01));
			// Close to the camera the same textures are read again at a finer tile: the large tile, which
			// does not repeat seen from afar, is a few dozen texels a metre underfoot.
			float fine_tile = nova_param(id, 4).w;
			float sd = snap_scale(1.0 / max(fine_tile, 0.05));
			float fine = fine_tile > 0.0
					? 1.0 - smoothstep(fine_tile * NOVA_DETAIL_NEAR, fine_tile * NOVA_DETAIL_FAR, cam_dist) : 0.0;
			// Steep parallax, close to the camera: the position every texture is read at slides along the
			// view ray to where it meets the height of the material lying there (its own image's blue),
			// so stones and cracks hide and uncover each other as the camera moves.
			vec3 pp = tri_pos;
			mat3 pm = mat3(tri_pos, tri_pos, tri_pos);
			// The overlays' patch noise, read here for the parallax and kept for the overlays below (-1: not read).
			float where_kept[2] = float[](-1.0, -1.0);
			float pom_m = p7.x;
			// Sand rippled by the wind (nova_ripples): the first material is read there, and slides under no parallax.
			vec4 p25 = nova_param(id, 25);
			bool rippled = p25.x > 0.0 && p0.x >= 0.0 && p2.w >= 0.0;
			float pom_k = pom_m > 0.0 && !rippled ? 1.0 - smoothstep(NOVA_POM_NEAR, NOVA_POM_FAR, cam_dist) : 0.0;
			if (pom_k > 0.0) {
				float pom_layer = p2.w;
				float pom_s = fine > 0.5 ? sd : s;
				for (int k = 0; k < 2; k++) {
					vec4 pa = nova_param(id, 3 + k * 2);
					if (pa.w <= 0.0 || pa.x < 0.0) {
						continue;
					}
					vec4 pb = nova_param(id, 4 + k * 2);
					float sp = snap_scale(1.0 / max(pb.x, 1.0));
					// Stretched already (nova_patch_where), kept for the overlays below before the wet pull.
					float where = nova_patch_where(tri_pos, sp, k);
					where_kept[k] = where;
					if (k == 0) {
						where = nova_dune_where(where, dune_low);
						if (p27.w > 0.0) {
							where = nova_wet_where(where, wet, p27.w);
						}
					}
					if (where > 1.0 - pa.w) {
						pom_layer = pb.z;
						pom_s = snap_scale(1.0 / max(pa.z, 0.01));
					}
				}
				if (pom_layer >= 0.0) {
					pm = nova_parallax(tri_pos, tri_dx, tri_dy, nova_view.xyz, tw, nrm_m, pom_layer, pom_s,
							nova_param(id, 6).w > 0.5, pom_m * pom_k);
				}
			}
			vec3 tex = vec3(0.5);
			// Hex tiling of the ground's materials: no repetition, so no anti-tiling read. The first
			// material keeps its close-up tile, hex-tiled too.
			bool hex = p0.x >= 0.0 && nova_param(id, 6).w > 0.5;
			vec3 hex_orh = vec3(1.0, 1.0, 0.5);
			vec3 hex_nrm = nrm_m;
			vec3 under_n = nrm_m;  // the ground's normal under the overlays
			vec3 rip_tex = vec3(0.5);
			if (rippled) {
				nova_ripples(tri_pos, tri_dx, tri_dy, slab_up, nrm_m, vec3(p0.x, p0.y, p2.w), vec2(fine_tile, p0.z), p1.y,
						p25.x * (1.0 - 0.85 * dune_slip), rip_tex, hex_orh, hex_nrm, under_n);
			}
			// A hex-tiled ground with a height image reads that image first (hw, hw_f: its reads' weights). The
			// overlays' cover needs nothing else: where one of them hides the ground whole, the ground's own colour
			// and normal are not read. Slabs fade the overlays out: nothing is hidden under them.
			bool late = (hex || rippled) && p2.w >= 0.0;
			bool plain = p11.x <= 0.0 && !shore_slab;
			mat3 hw = mat3(vec3(0.0), vec3(0.0), vec3(0.0));
			mat3 hw_f = hw;
			if (hex && !rippled) {
				nova_hex_tri_orh(pm, tri_dx, tri_dy, s, tw, p2.w, hex_orh, hw);
				if (fine > 0.0) {
					vec3 orh_f;
					nova_hex_tri_orh(pm, tri_dx, tri_dy, sd, tw, p2.w, orh_f, hw_f);
					hex_orh = mix(hex_orh, orh_f, fine);
				}
			}
			// The second and third materials (sand, gravel, dust…), in patches, one over the other (nova_overlay_cover).
			// Columns 3-4 of the parameters hold the second, 5-6 the third, laid out alike.
			vec4 over_a[2] = vec4[](nova_param(id, 3), nova_param(id, 5));
			// The first material again (same images, same tile) is only another tint: no texture is read for it.
			bool again[2] = bool[](p0.x >= 0.0 && over_a[0].xyz == p0.xyz, p0.x >= 0.0 && over_a[1].xyz == p0.xyz);
			vec2 cover = vec2(-1.0);
			if (late) {
				cover = nova_overlay_cover(id, pp, hex_orh.b, vec2(where_kept[0], where_kept[1]), vec2(wet, p27.w), dune_low);
			}
			cover *= 1.0 - dune_slip;
			// An overlay at full cover that has its own normal (or no relief asked at all) leaves nothing of what
			// lies under it.
			bool hid0 = plain && !again[0] && cover.x >= 1.0 && (over_a[0].y >= 0.0 || p1.y <= 0.0);
			bool hid1 = plain && !again[0] && !again[1] && cover.y >= 1.0 && (over_a[1].y >= 0.0 || p1.y <= 0.0);
			bool shown = !(hid0 || hid1);
			if (rippled) {
				tex = rip_tex;
			} else if (hex) {
				if (shown) {
					nova_hex_tri_surface(pm, tri_dx, tri_dy, s, tw, vec2(p0.x, p0.y), p1.y, nrm_m, hw, tex, hex_nrm);
					if (fine > 0.0) {
						vec3 tex_f;
						vec3 nrm_f;
						nova_hex_tri_surface(pm, tri_dx, tri_dy, sd, tw, vec2(p0.x, p0.y), p1.y, nrm_m, hw_f, tex_f, nrm_f);
						tex = mix(tex, tex_f, fine);
						hex_nrm = normalize(mix(hex_nrm, nrm_f, fine));
					}
				}
			} else if (p0.x >= 0.0) {
				tex = nova_tri_albedo(p0.x, pm, s, tw, tri_dx, tri_dy);
				if (p2.z > 0.0) {
					// Anti-tiling: a second, coarser read with swapped axes, mixed by a slow noise.
					float s2 = snap_scale(s * 0.43);
					vec3 tex2 = nova_tri_albedo(p0.x, pp.yzx, s2, tw.yzx, tri_dx.yzx, tri_dy.yzx);
					float sa = snap_scale(s * 0.11);
					float k = nova_noise(pp * sa, WRAP * sa);
					tex = mix(tex, tex2, smoothstep(0.3, 0.7, k) * p2.z);
				}
				if (fine > 0.0) {
					vec3 tex_f = nova_tri_albedo(p0.x, pm, sd, tw, tri_dx, tri_dy);
					if (p2.z > 0.0) {
						// The same anti-tiling as the large tile: a small tile repeats within sight.
						float sf2 = snap_scale(sd * 0.57);
						float sfa = snap_scale(sd * 0.17);
						float kf = nova_noise(pp * sfa, WRAP * sfa);
						tex_f = mix(tex_f, nova_tri_albedo(p0.x, pp.yzx, sf2, tw.yzx, tri_dx.yzx, tri_dy.yzx),
								smoothstep(0.35, 0.65, kf) * p2.z);
					}
					tex = mix(tex, tex_f, fine);
				}
			}
			float contrast = nova_param(id, 7).y;
			if (p0.x >= 0.0 && shown) {
				tex = nova_contrast(tex, p0.x, contrast);
			}
			cols[i] = p0.x >= 0.0 ? mix(vec3(1.0), tex * p1.x, p0.w) : vec3(mod_detail);
			vec4 p23 = night > 0.0 ? nova_param(id, 23) : vec4(0.0);
			cols[i] *= mix(p8.rgb, p23.rgb, p23.w * night);
			// Occlusion, roughness and height of the ground, when it has the image for them: the hollows
			// darken, the surface shines or not point by point, and "low" is a real height instead of a
			// dark texel. Without the image: no occlusion, the one roughness, the texel's brightness.
			vec3 orh = vec3(1.0, 1.0, dot(tex, vec3(0.333)));
			float rough_i = p1.z;
			if (p2.w >= 0.0) {
				orh = hex || rippled ? hex_orh : nova_tri_orh(p2.w, pm, s, tw, tri_dx, tri_dy);
				if (fine > 0.0 && !hex && !rippled) {
					orh = mix(orh, nova_tri_orh(p2.w, pm, sd, tw, tri_dx, tri_dy), fine);
				}
				cols[i] *= mix(1.0, orh.r, NOVA_AO);
				rough_i = clamp(orh.g * p1.z / NOVA_ROUGH_REF + p12.y, 0.04, 1.0);
			} else if (p12.y != 0.0) {
				rough_i = clamp(p1.z + p12.y, 0.04, 1.0);
			}
			if (!late) {
				cover = nova_overlay_cover(id, pp, orh.b, vec2(where_kept[0], where_kept[1]), vec2(wet, p27.w), dune_low)
						* (1.0 - dune_slip);
				hid1 = plain && !again[0] && !again[1] && cover.y >= 1.0 && (over_a[1].y >= 0.0 || p1.y <= 0.0);
			}
			float over[2] = float[](cover.x, cover.y);
			// The second material whole under the third, which sets the roughness too: not read either.
			if (hid1 && (nova_param(id, 6).z >= 0.0 || nova_param(id, 10).a != 0.0)) {
				over[0] = 0.0;
			}
			vec3 over_n[2];
			// The third material made of the second's image at its tile: another tint of it, read once.
			bool twin = over_a[0].x >= 0.0 && over_a[1].x == over_a[0].x && over_a[1].z == over_a[0].z;
			vec3 kept_tex;
			vec3 kept_orh;
			// Over sand the other materials wear its ripples: their crests' light and their troughs' shade.
			float rip_light = rippled ? dot(rip_tex, vec3(0.3333)) / max(dot(textureLod(nova_albedo, vec3(0.5, 0.5, p0.x), 16.0).rgb,
					vec3(0.3333)), 0.02) * mix(1.0, hex_orh.r, NOVA_AO) : 1.0;
			for (int k = 0; k < 2; k++) {
				if (over[k] > 0.0) {
					vec4 pa = over_a[k];
					vec4 pb = nova_param(id, 4 + k * 2);
					float sb = snap_scale(1.0 / max(pa.z, 0.01));
					vec3 tex_b;
					vec3 orh_b = vec3(1.0, 1.0, 0.5);
					bool kept = k == 1 && twin && over[0] > 0.0;
					if (again[k]) {
						tex_b = tex;
						orh_b = orh;
					} else if (kept) {
						tex_b = kept_tex;
						orh_b = kept_orh;
						over_n[1] = over_n[0];
					} else if (hex) {
						nova_hex_tri(pm, tri_dx, tri_dy, sb, tw, vec3(pa.x, pa.y, pb.z), p1.y, under_n,
								tex_b, orh_b, over_n[k]);
					} else {
						tex_b = nova_tri_albedo(pa.x, pm, sb, tw, tri_dx, tri_dy);
						if (pb.z >= 0.0) {
							orh_b = nova_tri_orh(pb.z, pm, sb, tw, tri_dx, tri_dy);
						}
					}
					if (!again[k] && !kept) {
						tex_b = nova_contrast(tex_b, pa.x, contrast);
						kept_tex = tex_b;
						kept_orh = orh_b;
					}
					// Its tint and roughness offset (column 9 for the second, 10 for the third).
					vec4 pt = nova_param(id, 9 + k);
					if (p23.w > 0.0) {
						pt.rgb = mix(pt.rgb, nova_param(id, k == 0 ? 24 : 26).rgb, p23.w * night);
					}
					vec3 col_b = mix(vec3(1.0), tex_b * pb.y, p0.w) * pt.rgb * rip_light;
					if (pb.z >= 0.0) {
						col_b *= mix(1.0, orh_b.r, NOVA_AO);
						rough_i = mix(rough_i, clamp(orh_b.g * p1.z / NOVA_ROUGH_REF + pt.a, 0.04, 1.0), over[k]);
					} else if (pt.a != 0.0) {
						rough_i = mix(rough_i, clamp(p1.z + pt.a, 0.04, 1.0), over[k]);
					}
					cols[i] = mix(cols[i], col_b, over[k]);
				}
			}
			if (p2.x > 0.0) {
				float sm = snap_scale(1.0 / max(p2.y, 1.0));
				float m = nova_noise(pp * sm, WRAP * sm) * 0.65
						+ nova_noise(pp * sm * 2.0, WRAP * sm * 2.0) * 0.35;
				cols[i] *= 1.0 + (m - 0.5) * 2.0 * p2.x;
			}
			cols[i] *= mix(vec3(1.0), DUNE_SLIP_TINT, dune_slip);
			// Its own colour: the rock's hue (biome_color, which multiplies everything below) divided out by
			// that share, so the tints are the colour.
			if (p7.w > 0.0) {
				cols[i] *= mix(vec3(1.0), 1.0 / max(biome_color, vec3(0.02)), p7.w);
			}
			// Slabs (ground_slabs.gdshaderinc): the top of a rock plateau in flat slabs of close, muted hues, marbled,
			// with narrow dark joints and pale veins; their own smooth grain instead of the ground's textures.
			float slab_on = 0.0;
			vec3 slab_bump = vec3(0.0);
			if (p11.x > 0.0 && cam_dist < 6000.0) {
				float sj;
				// The pixel's size from tri_dx / tri_dy (taken in uniform flow: fwidth in this loop is undefined).
				vec3 slab = ground_slab(pp, slab_up, tri_dx, tri_dy, p11, p8.rgb, nova_param(id, 9).rgb,
						nova_param(id, 10).rgb, cam_dist, slab_pix_m, sj, slab_bump);
				slab_on = 1.0 - smoothstep(4500.0, 6000.0, cam_dist);
				cols[i] = mix(cols[i], slab * mix(vec3(1.0), 1.0 / max(biome_color, vec3(0.02)), p7.w), slab_on);
				over[0] *= 1.0 - slab_on;
				over[1] *= 1.0 - slab_on;
				rough_i = mix(rough_i, clamp(rough_i - 0.35, 0.25, 1.0), p11.w * (1.0 - sj) * slab_on);
			} else if (shore_slab) {
				// The shore cliff's band, fading out inland: drawn at tri_pos (not the parallax's), as the full band above.
				float sj;
				vec4 sp = nova_param(id, 13);
				vec3 slab = ground_slab(tri_pos, slab_up, tri_dx, tri_dy, sp, nova_param(id, 14).rgb, nova_param(id, 15).rgb,
						nova_param(id, 16).rgb, cam_dist, slab_pix_m, sj, slab_bump);
				slab_on = shore_w * (1.0 - smoothstep(4500.0, 6000.0, cam_dist));
				cols[i] = mix(cols[i], slab * shore_light_comp / max(biome_color, vec3(0.02)), slab_on);
				over[0] *= 1.0 - slab_on;
				over[1] *= 1.0 - slab_on;
				rough_i = mix(rough_i, clamp(rough_i - 0.35, 0.25, 1.0), sp.w * (1.0 - sj) * slab_on);
			}
			// Wet: darker and more saturated (the colour as it is seen, rock hue included), smoother.
			if (wet > 0.0) {
				vec3 seen = biome_color * cols[i];
				float lum = dot(seen, vec3(0.2126, 0.7152, 0.0722));
				seen = max(mix(vec3(lum), seen, 1.0 + NOVA_WET_SATURATION * wet), vec3(0.0)) * mix(1.0, p27.y, wet);
				cols[i] = seen / max(biome_color, vec3(0.02));
				rough_i = mix(rough_i, p27.z, wet);
			}
			// Behind the swash: a film of water draining for a few seconds (glossy), the foam lines left on the sand.
			if (p27.x > 0.0 && beach_w.x >= 0.0) {
				// Step 6 (shore_v6): the draining film less of a mirror (each run left a bright ruled band on a 5 % face).
				rough_i = mix(rough_i, shore_v6 == 1 ? 0.18 : 0.07, beach_w.y * (1.0 - beach_w.x));
				float torn = smoothstep(0.35, 0.65, shore_vnoise(tri_pos * (20480.0 / 8192.0), 20480));
				// Ocean step 6 (shore_v6): the lines broken along the shore too (16 m patches), fainter: on a 5 % face the
				// runs stop a few decimetres apart and every line drawn whole made parallel stripes.
				float lines_k = 0.85;
				if (shore_v6 == 1) {
					torn *= smoothstep(0.45, 0.75, shore_vnoise(tri_pos * (512.0 / 8192.0), 512));
					lines_k = 0.55;
				}
				cols[i] = mix(cols[i], vec3(0.82) / max(biome_color, vec3(0.02)), lines_k * beach_w.w * torn);
			}
			if (p0.y >= 0.0 && p1.y > 0.0) {
				nrms[i] = hex || rippled ? hex_nrm : nova_tri_normal(p0.y, pm, s, tw, nrm_m, p1.y, tri_dx, tri_dy);
				if (fine > 0.0 && !hex && !rippled) {
					nrms[i] = normalize(mix(nrms[i], nova_tri_normal(p0.y, pm, sd, tw, nrm_m, p1.y, tri_dx, tri_dy), fine));
				}
			}
			for (int k = 0; k < 2; k++) {
				if (over[k] > 0.0 && !again[k] && over_a[k].y >= 0.0 && p1.y > 0.0) {
					float sb = snap_scale(1.0 / max(over_a[k].z, 0.01));
					nrms[i] = normalize(mix(nrms[i], hex ? over_n[k]
							: nova_tri_normal(over_a[k].y, pm, sb, tw, under_n, p1.y, tri_dx, tri_dy), over[k]));
				}
			}
			// Slabs are smooth rock: the ground's relief and micro-grain nearly left out (they hid the slabs' own marbling).
			nrms[i] = normalize(mix(nrms[i], nrm_m, max(0.95 * slab_on, 0.8 * dune_slip)) + slab_bump * slab_on);
			// Under the overcast the engine's ambient light is the same from everywhere: the slopes are modelled here, by a
			// sky brighter on the star's side.
			float modelled = p25.y * overcast_share;
			if (modelled > 0.0) {
				vec3 star_m = w2m * star_dir_world;
				vec3 side = star_m - slab_up * dot(star_m, slab_up);
				side *= min(1.0, OVERCAST_SIDE / max(length(side), 1e-3));
				vec3 lean = normalize(slab_up + side * OVERCAST_LEAN);
				cols[i] *= mix(1.0, clamp(dot(nrms[i], lean) / max(dot(slab_up, lean), 0.2), 0.25, 1.7), modelled);
			}
			rgh[i] = rough_i;
			grain_s[i] = p12.z * (1.0 - 0.9 * slab_on);
			grain_t[i] = p7.z;
			// A film of water holds the grains: no mirror grain where the ground is soaked.
			glint_s[i] = p8.a * (1.0 - wet);
			glint_d[i] = p12.x;
			float h = orh.b;
			float edge = 1.0;
			if (wi < 0.996 && cam_dist < NOVA_EDGE_FAR) {
				float se = snap_scale(1.0 / NOVA_EDGE_PATCH_M);
				vec3 oe = vec3(41.0, 13.0, 29.0) * float(id);
				float ne = nova_noise(tri_pos * se + oe, WRAP * se) * 0.65
						+ nova_noise(tri_pos * se * 3.0 + oe, WRAP * se * 3.0) * 0.35;
				edge = mix(mix(NOVA_EDGE_LOW, NOVA_EDGE_HIGH, ne), 1.0,
						smoothstep(NOVA_EDGE_NEAR, NOVA_EDGE_FAR, cam_dist));
			}
			wts[i] = pow(max(wi * edge * (0.5 + h), 1e-4), p1.w);
			wsum += wts[i];
			night_glow += wts[i] * p25.z;
		}
		if (wsum > 0.0) {
			vec3 c = vec3(0.0);
			vec3 nn = vec3(0.0);
			float r = 0.0;
			float gs = 0.0;
			float gt = 0.2;
			float ks = 0.0;
			float kd = 0.0;
			float top = -1.0;
			for (int i = 0; i < 4; i++) {
				float k = wts[i] / wsum;
				c += cols[i] * k;
				nn += nrms[i] * k;
				r += rgh[i] * k;
				gs += grain_s[i] * k;
				ks += glint_s[i] * k;
				kd += glint_d[i] * k;
				if (k > top) {
					top = k;
					gt = grain_t[i];
				}
			}
			night_glow *= st_sum / wsum;
			cor_spec /= max(cor_w, 1e-6);
			cor_col /= max(cor_w, 1e-6);
			cor_glow /= max(cor_w, 1e-6);
			cor_w = cor_w / wsum * clamp(st_sum, 0.0, 1.0);
			st_sum = clamp(st_sum, 0.0, 1.0);
			st_col = mix(vec3(1.0), c, st_sum);
			st_rough = r;
			mod = mix(mod_detail, 1.0, st_sum);
			sn_m = normalize(mix(sn_detail, normalize(nn), st_sum));
			// The micro-grain close to the camera (the tile of the ground that weighs most): its light and
			// dark grains and its relief.
			float grain_k = gs > 0.0
					? gs * st_sum * (1.0 - smoothstep(gt * NOVA_GRAIN_NEAR, gt * NOVA_GRAIN_FAR, cam_dist)) : 0.0;
			if (grain_k > 0.0) {
				float sg = max(round(NOVA_FINE_WRAP / max(gt, 0.01)), 1.0) / NOVA_FINE_WRAP;
				float tone;
				vec3 gn;
				nova_grain_read(nova_fine_pos, fine_dx, fine_dy, sg, tw, sn_m, grain_k, tone, gn);
				st_col *= max(1.0 + (tone - 0.5) * 2.0 * grain_k, 0.0);
				sn_m = gn;
			}
			// Mirror grains: the sun's own light, through the lighting (its shadows too), glints off them.
			float glint_k = ks > 0.0
					? ks * st_sum * (1.0 - smoothstep(NOVA_GLINT_NEAR, NOVA_GLINT_FAR, cam_dist)) : 0.0;
			if (glint_k > 0.0) {
				// The half vector of the star (star_dir_world: the sun of the player's body) and the eye.
				vec3 h = normalize(w2m * star_dir_world + normalize(nova_view.xyz));
				float foot = max(length(fine_dx), length(fine_dy));
				glint_on = nova_glint(nova_fine_pos, tw, sn_m, h, foot, kd) * glint_k;
				sn_m = normalize(mix(sn_m, h, glint_on));
				st_rough = mix(st_rough, NOVA_GLINT_ROUGH, glint_on);
			}
		} else {
			st_sum = 0.0;
		}
#ifdef NOVA
		if (cy_sum > 0.0) {
			cy_light /= cy_sum;
			cy_deep /= cy_sum;
			cy_cor /= cy_sum;
			night_glow = mix(night_glow, cy_night / cy_sum, cy_w);
			if (cy_w < 0.99) {
				// Past the rim the ground takes over in tongues, not along the line; what is steep is rock as long as it climbs.
				cy_w = max(smoothstep(0.30, 0.70, cy_w + (cor_n(tri_pos.xz + tri_pos.yy, 9.0).x - 0.5) * 0.7
						+ (cor_n(tri_pos.zx + tri_pos.yy, 2.3).x - 0.5) * 0.4), cy_steep * smoothstep(0.004, 0.03, cy_w));
			}
			vec3 cy_bend;
			float cy_wall;
			canyon_rock(tri_pos, cor_alt, slab_up, nrm_m, tri_dx, tri_dy, crack_w, vec3(UV, detail_scale), cy_bed, cy_flat,
					cy_cor > 0.01, cy_light, cy_deep, cam_dist, slab_pix_m, cy_light, cy_bend, cy_rough, cy_wall);
			// The flat ground of a canyon is its biome's own; only a corundum plateau's is drawn with the rock.
			cy_w *= 1.0 - cy_flat * (1.0 - cy_cor);
			sn_m = normalize(mix(sn_m, normalize(nrm_m + cy_bend), cy_w));
			cor_glow = cor_w * (1.0 - cy_w) * cor_glow + cy_w * cy_cor * mix(0.35, 1.0, cy_wall);
			cor_w *= 1.0 - cy_w;
		} else {
			cor_glow *= cor_w;
		}
#endif
	} else {
		st_sum = 0.0;
	}

	// Rock blocks of a rocky_terrain field (CUSTOM1), faded with the distance.
	// In tri_pos's frame, like the planes; its shading normal comes back to world space.
	mod *= rock_blocks(rock, tri_pos, nrm_m, w2m * planet_up, cam_dist, sn_m);
	shaded_normal = normalize(m2w * sn_m);
	ALBEDO = clamp(biome_color * st_col * mod * albedo_multiplier, vec3(0.0), vec3(1.0));
	if (cor_w > 0.0) {
		ALBEDO = mix(ALBEDO, clamp(cor_col, vec3(0.0), vec3(1.0)), cor_w);
	}
	// From an orbit, the zones' blended colours (orbit_colours.gdshaderinc); the canals' shade over them is then the painted
	// network's, whose cracks thinner than a pixel average (crack_view takes one of its points a pixel: grain).
	float from_orbit = 0.0;
#ifdef NOVA
	from_orbit = orbit_ground_share(cam_dist) * COLOR.a;
	if (from_orbit > 0.0) {
		ALBEDO = orbit_ground_colour(ALBEDO, body_pos, cam_dist, from_orbit);
	}
#endif
	// A canyon's rock in place of the ground's; on a body without Nova, its beds' colours (canyon_strata.gdshaderinc) at the
	// vertex's altitude (CUSTOM1.w), its rubble rougher than its cliffs.
	float strata_rough = 0.0;
	if (cy_sum > 0.0) {
		ALBEDO = mix(ALBEDO, clamp(cy_light, vec3(0.0), vec3(1.0)), cy_w * (1.0 - from_orbit));
	} else {
		cy_w = 0.0;
	}
	if (night_glow > 0.0) {
		EMISSION += ALBEDO * night_glow * (1.0 - smoothstep(NOVA_GLOW_LOW, NOVA_GLOW_HIGH, dot(star_dir_world, planet_radial_world)))
				* (1.0 - smoothstep(NOVA_GLOW_FAR.x, NOVA_GLOW_FAR.y, cam_dist));
	}
	if (cor_w > 0.0) {
		// In a canal's shade: the sky's light only, a little bluer.
		ALBEDO *= mix(vec3(1.0), mix(crack_paint_shade * vec3(0.87, 0.91, 1.0), vec3(1.0), min(crack_day, 1.0)) * max(crack_day, 1.0), cor_w * (1.0 - from_orbit));
	}
	if (cor_glow > 0.0) {
		// The walls are translucent: a little of the day comes through the rock, into their shade too.
		EMISSION += ALBEDO * star_light_color * star_light_energy * COR_GLOW * cor_glow * (1.0 - from_orbit)
				* smoothstep(-0.02, 0.3, dot(star_dir_world, planet_radial_world));
	}
	if (cy_sum <= 0.0) {
		ALBEDO = canyon_strata_albedo(ALBEDO, COLOR, rock.w, tri_pos, slope,
				canyon_face_up(tri_dx, tri_dy, w2m * planet_up, slope), cam_dist, strata_rough);
	}
	// The crack network painted where this chunk is too coarse to carve it, lit by the star (crack_paint_light).
	if (crack_paint > 0.0 && (cor_w < 1.0 || from_orbit > 0.0)) {
		float pixel_m = length(fwidth(body_pos));
		vec3 eye_w = normalize((INV_VIEW_MATRIX * vec4(-VERTEX, 0.0)).xyz);
		vec2 ck = crack_paint_light(body_pos, pixel_m, planet_radial_world, star_dir_world, eye_w,
				mat3(MODEL_MATRIX), dot(normalize(world_normal), planet_radial_world));
		// The shade is the sky's: a little bluer than the ground's own colour.
		vec3 tint = mix(vec3(0.82, 0.88, 1.0), vec3(1.0), clamp(ck.x, 0.0, 1.0));
		ALBEDO = mix(ALBEDO, clamp(ALBEDO * ck.x * tint, vec3(0.0), vec3(1.0)), ck.y * max(1.0 - max(cor_w, cy_w), from_orbit));
	}

	// Increase roughness on steep cliff faces for a more matte rock look.
	ROUGHNESS = mix(mix(roughness, st_rough, st_sum), min(roughness + 0.1, 1.0), cliff_factor);
	ROUGHNESS = clamp(ROUGHNESS + strata_rough, 0.0, 1.0);
	METALLIC  = metallic;
	ROUGHNESS = mix(ROUGHNESS, st_rough, cor_w);  // its walls are polished too
	SPECULAR  = mix(0.5 + 0.5 * glint_on, cor_spec, cor_w);
	ROUGHNESS = mix(ROUGHNESS, cy_rough, cy_w);
	SPECULAR  = mix(SPECULAR, mix(0.45, 0.6, cy_cor), cy_w);
#ifdef NOVA
	// Under the grass and beyond it (GrassKeeper).
	lay_grass_floor(ALBEDO, ROUGHNESS, SPECULAR, nova_w, nova_palette, cam_dist, slope, nova_alt - nova_sea_level_m, tri_pos,
			dot(planet_up, star_dir_world), pow(clamp(dot(normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz), star_dir_world), 0.0, 1.0), 4.0),
			max(dot(normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz), -planet_up), 0.0));
#endif
#ifdef NOVA
	if (crashed) {
		crash_paint(crash_at, 1.0, ALBEDO, ROUGHNESS, SPECULAR, EMISSION);
	}
#endif
#ifdef NOVA
	// The banks and the beds of the rivers (RiverWater).
	float river_under = lay_river_banks(ALBEDO, ROUGHNESS, SPECULAR, shaded_normal, body_pos, tri_pos, nova_alt, cam_dist, planet_up, w2m, m2w,
			slope, abs(dot(normalize(cross(dFdx(VERTEX), dFdy(VERTEX))), mat3(VIEW_MATRIX) * planet_up)));
#endif
	// The rain (WaterWeather): soaked ground, puddles on the flats.
	bool rained = wet_ground.x > 0.002 && cam_dist < 20000.0;
#ifdef NOVA
	rained = rained && (sea_bed_optics.w == 0.0 || nova_alt > nova_sea_level_m);  // not the bed of the sea
	rained = rained && river_under < 0.5;  // nor that of a river
#endif
	if (rained) {
		lay_rain(ALBEDO, ROUGHNESS, SPECULAR, shaded_normal, planet_up, tri_pos, w2m * planet_up, m2w, slope, cam_dist);
	}
#ifdef NOVA
	// Under the level sea of technique B (sea_bed_optics on): the water's colour on the bed itself, the light down
	// to it and back up through the water (refracted paths, Beer-Lambert per channel) and the water's own colour
	// for what it took (R = 0.33 b / (a + b)); no air-side gloss under water. sea_coverage adds the reflection.
	// Under technique A's sea (sea_bed_optics.w < 0, sea_refraction draws the water over this picture): only the
	// gloss goes. Under water a grain's face meets water, not air (quartz: F0 0.006 against 0.045 in air), and the sun
	// and the sky it would mirror are the water surface's own (which A adds): Godot SPECULAR 0.19, matte.
	if (sea_bed_optics.w < 0.0 && nova_palette != vec4(0.0)) {
		float under = smoothstep(0.0, 0.05, nova_sea_level_m - nova_alt);
		// Under the swash's lens too (ocean step 5): technique A draws its water over this picture.
		if (shore_swash == 1 && shore_mode > 0 && cam_dist < 4000.0 && abs(nova_alt - nova_sea_level_m) < SEA_SWASH_TOP) {
			float beta = sqrt(max(1.0 - slope * slope, 0.0)) / max(slope, 0.05);
			beta = shore_v6 == 1 && shore_face > 0.0 ? shore_face : beta;
			ShoreSite site = shore_site(tri_pos, beta);
			float level;
			float front = shore_front(site, shore_time, shore_runup_stats(site.beta), level);
			under = max(under, front > nova_alt - nova_sea_level_m ? 1.0 : 0.0);
		}
		SPECULAR = mix(SPECULAR, 0.19, under);
		ROUGHNESS = mix(ROUGHNESS, 1.0, under);
	}
	if (sea_bed_optics.w > 0.0 && nova_palette != vec4(0.0)) {
		float sea_d = nova_sea_level_m - nova_alt;
		if (sea_d > 0.0) {
			vec3 up_v = normalize((VIEW_MATRIX * vec4(planet_radial_world, 0.0)).xyz);
			float mu_v = clamp(dot(up_v, VIEW), 0.0, 1.0);
			float mu_s = clamp(dot(planet_radial_world, star_dir_world), 0.0, 1.0);
			mu_v = sqrt(max(1.0 - (1.0 - mu_v * mu_v) / 1.777, 0.0));
			mu_s = sqrt(max(1.0 - (1.0 - mu_s * mu_s) / 1.777, 0.0));
			vec3 sea_b = sea_bed_optics.w * vec3(0.205, 0.422, 1.0);
			vec3 sea_k = sea_bed_optics.xyz + sea_b;
			vec3 sea_t = exp(-sea_k * sea_d * (1.0 / max(mu_s, 0.2) + 1.0 / max(mu_v, 0.2)));
			ALBEDO = ALBEDO * sea_t + 0.33 * sea_b / sea_k * (1.0 - sea_t);
			float dry = smoothstep(0.0, 0.05, sea_d);
			SPECULAR = mix(SPECULAR, 0.5 * SPECULAR * sea_t.g, dry);
			ROUGHNESS = mix(ROUGHNESS, 1.0, dry);
		}
	}
#endif

	// Far terrain: shade on the TRUE smooth planet radial (world space) so distant coarse chunks light on
	// a clean sphere normal (crisp great-circle terminator) instead of their wandering vertex normals (the
	// 'yin-yang'). Near terrain (blend 0) keeps its full detail relief.
	float radial_blend = far_light_blend(cam_dist);
	shaded_normal = normalize(mix(shaded_normal, planet_radial_world, radial_blend));
	// Distant chunks live on the celestial layer where NO Godot light reaches them: they emit the star's
	// light themselves (terrain_far_light), faded in so near terrain keeps the per-player sun.
	EMISSION += far_light_emission(ALBEDO, planet_radial_world, cam_dist, VIEW_MATRIX, VERTEX);
	ALBEDO *= far_light_sun_share(cam_dist);

	// Output the detail-derived surface normal (converted to view space).
	// Replaces the old equirectangular normal_map lookup, which spanned the
	// whole planet and so resolved to ~1 texel per chunk — effectively flat.
	NORMAL = normalize((VIEW_MATRIX * vec4(shaded_normal, 0.0)).xyz);
}
