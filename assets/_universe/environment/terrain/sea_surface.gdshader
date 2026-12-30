shader_type spatial;
// The level sea of a body (PlanetData.sea_surface, PlanetChunk.add_sea_surface), technique C of the ocean bench:
// OPAQUE (docs/SEA.md, Optics). The baseline near, and the sea of every technique from afar
// (PlanetData.sea_surface_material(true)): the far chunks, past body/sea_far_distance_m, and the celestial layer.
//
// Opaque on purpose: the aerial perspective (aerial_perspective.gdshader) reads the opaque depth, so an opaque sea
// gets the air in front of it like the ground, past the aerial table's 50 km too, and Godot gives it shadows. The
// sea bed is not seen through it: the bed is bed_color, through the water depth baked on every vertex (UV.x; UV.y
// on the parent's shape, for the LOD morph), absorbed and scattered per channel (sea_common.gdshaderinc).
//
// The shore: on a 0.28 % beach the sea and the sand are millimetres apart over metres, and the depth test alone
// would flicker there. The sea cuts itself where its own depth falls under shore_cut_m: the line is the
// attribute's (it eases with the LOD morph like the ground).
//
// Lit as one water from the beach to orbit (sea_common): near, Godot's sun through light() (the glint of a sea
// roughened by the wind, Cox-Munk); from afar, where no Godot light reaches the celestial layer, the same glint
// and body self-lit (sea_far_emission), cross-faded with the distance. The sky it mirrors is the atmosphere's own
// at the exact Fresnel, near and far (sea_sky; or Godot's radiance map, sky_reflection = 0): Godot's sky
// reflection is the one of the camera's place — in space from orbit, whence the orange patch of step 1.
render_mode cull_back;

#include "res://assets/_universe/environment/terrain/sea_common.gdshaderinc"
#include "res://scenes/planet/rivers/river_plume.gdshaderinc"

group_uniforms water;
// The sea is not drawn where it is shallower than this (m): the shore, from the depth attribute. 0 = the depth
// test alone draws the waterline.
uniform float shore_cut_m : hint_range(0.0, 0.5) = 0.01;
group_uniforms;


void vertex() {
	SEA_VERTEX
}


void fragment() {
	// Metres a pixel spans, before the discard: derivatives want every pixel.
	vec3 sea_dx = dFdx(sea_wrap);
	vec3 sea_dy = dFdy(sea_wrap);
	// The near mesh's depth is a 32 m bathymetry: its waterline is the depth test's (it is cut only well inland).
	vec3 from_eye = (INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz;
	if (sea_depth < (sea_patch > 0.5 ? -0.5 : shore_cut_m) || sea_handed_over(VERTEX, VIEW_MATRIX) || river_stands(from_eye)) {
		discard;
	}
	SeaSurface s = sea_surface(VIEW, MODEL_MATRIX, VIEW_MATRIX, sea_dx, sea_dy);
	vec3 through;
	float silt;
	float fresh = river_plume(from_eye, sea_wrap, silt);
	vec3 body = river_sea_column(bed_color, max(sea_depth, 0.0), s.mu_sun, s.mu_view, fresh, silt, through) * (1.0 - s.fresnel);
	body = sea_bubbled(body, s.bubbles);
	// The whitecaps: drawn where the waves fold, their statistical cover from afar (orbit: Monahan's law).
	body = mix(body, foam_albedo, s.foam);
	sea_foam_v = s.foam;
	sea_crest_v = s.crest * (1.0 - s.fresnel) * (1.0 - s.foam);
	// Godot's lighting near, the sea's own from afar.
	float near = 1.0 - far_light_blend(sea_cam_dist);
	ALBEDO = body * near;
	METALLIC = 0.0;
	ROUGHNESS = s.roughness;
	SPECULAR = sky_reflection == 0 ? sea_specular_for(s.fresnel, s.roughness, s.nv) * near : 0.0;
	NORMAL = s.n_view;
	sea_wind_view = s.wind_view;
	sea_lobe = s.lobe;
	sea_air_t = vec3(near);
	EMISSION = sea_far_emission(body, s.n_view, s.radial_view, VIEW, s.wind_view, s.lobe, VIEW_MATRIX, VERTEX, s.foam);
	float from_table;
	vec3 sky = sky_reflection == 1 || sea_debug == 2 ? sea_sky(s, VIEW, VERTEX, INV_VIEW_MATRIX, from_table) : vec3(0.0);
	if (sky_reflection == 1) {
		EMISSION += sky * (s.fresnel * (1.0 - s.foam));  // the aerial pass hazes it
	}
	if (sea_debug > 0) {
		// 6 = what the sea emits from afar (sea_far_emission), 7 = its body's albedo x 10.
		EMISSION = sea_debug == 6 ? EMISSION : (sea_debug == 7 ? body * 10.0 : sea_debug_color(s, VIEW, sky));
		ALBEDO = vec3(0.0);
		SPECULAR = 0.0;
	}
}


void light() {
	if (sea_debug == 0) {
		sea_light(NORMAL, VIEW, LIGHT, LIGHT_COLOR, ATTENUATION, DIFFUSE_LIGHT, SPECULAR_LIGHT);
	}
}
