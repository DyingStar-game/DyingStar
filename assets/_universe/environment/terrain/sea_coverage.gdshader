shader_type spatial;
// Technique B of the ocean bench (docs/SEA.md, Optics): "premultiplied coverage". No screen read. The GROUND
// under the water darkens and tints itself by the water's depth (terrain_biome.gdshader, instance uniform
// sea_bed_optics, set by PlanetSea.dress when this material is the near sea): it is opaque, so the aerial
// pass hazes it like any ground. This surface only adds what the water's top sends back — the sky's reflection
// and the glint — over it, with premultiplied alpha = the Fresnel reflectance: what it reflects it takes away
// from the bed behind. Over an already hazed bed (bed T + S) that is exact when this layer brings its own air:
// src = R T + F S, alpha = F (R the reflected light, T and S the aerial table's for the surface's distance).
// The bed is not moved by the ripples (no refraction), the dust in front of the water's reflection is left out
// (F times the dust: small but at grazing angles).
render_mode blend_premul_alpha, depth_draw_always, cull_back;

#include "res://assets/_universe/environment/terrain/sea_common.gdshaderinc"
#include "res://scenes/_universe/environment/aerial_lut.gdshaderinc"

// PlanetTerrain reads this name in the shader's code: the ground under this sea gets the water's optics.
const bool SEA_GROUND_ABSORBS = true;
// Share of the sky over the camera (AtmosphereRenderer, as the aerial pass's).
uniform float open_sky : hint_range(0.0, 1.0) = 1.0;


void vertex() {
	SEA_VERTEX
}


void fragment() {
	vec3 sea_dx = dFdx(sea_wrap);
	vec3 sea_dy = dFdy(sea_wrap);
	if (sea_depth <= (sea_patch > 0.5 ? -0.5 : 0.0) || sea_handed_over(VERTEX, VIEW_MATRIX)) {
		discard;
	}
	SeaSurface s = sea_surface(VIEW, MODEL_MATRIX, VIEW_MATRIX, sea_dx, sea_dy);
	float surface_dist = length(VERTEX);
	vec3 air = vec3(0.0);
	vec3 air_t = vec3(1.0);
	if (surface_dist < aerial_lut_distance) {
		aerial_lut_at(SCREEN_UV, surface_dist, air, air_t);
	} else {
		vec3 world_dir = normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz);
		air = scatter(vec3(0.0), world_dir, surface_dist, view_steps, light_steps, air_t);
	}
	// The whitecaps cover the bed like the reflection does: alpha is what this layer takes from behind.
	float cover = s.fresnel * (1.0 - s.foam) + s.foam;
	ALBEDO = foam_albedo * s.foam * air_t;
	METALLIC = 0.0;
	ROUGHNESS = s.roughness;
	SPECULAR = sky_reflection == 0
			? sea_specular_for(s.fresnel * dot(air_t, vec3(0.2126, 0.7152, 0.0722)), s.roughness, s.nv) : 0.0;
	NORMAL = s.n_view;
	sea_wind_view = s.wind_view;
	sea_lobe = s.lobe;
	sea_air_t = air_t;
	sea_foam_v = s.foam;
	sea_crest_v = s.crest * (1.0 - s.fresnel) * (1.0 - s.foam);
	EMISSION = air * (open_sky * cover);
	if (sky_reflection == 1) {
		float from_table;
		EMISSION += sea_sky(s, VIEW, VERTEX, INV_VIEW_MATRIX, from_table) * (s.fresnel * (1.0 - s.foam)) * air_t;
	}
	ALPHA = cover;
}


void light() {
	sea_light(NORMAL, VIEW, LIGHT, LIGHT_COLOR, ATTENUATION, DIFFUSE_LIGHT, SPECULAR_LIGHT);
}
