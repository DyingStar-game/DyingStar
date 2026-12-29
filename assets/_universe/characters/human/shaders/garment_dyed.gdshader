shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// A garment in a dye: CharacterMaterials._cloth_material's look, with the cloth's blue dyed (GarmentTint).

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ao_texture : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float roughness = 0.88;
// Under 0: the dye is the person's (garment_dye), so that changing it changes no material (GarmentTint.WORN_BY_EACH).
uniform vec3 dye = vec3(0.6, 1.0, 1.0);
// (The slot of the eyes' colour: all 16 are taken, and no mesh has both eyes and garments.)
instance uniform vec3 garment_dye : instance_index(10) = vec3(0.6, 1.0, 1.0);

#include "garment_dye.gdshaderinc"

void fragment() {
	vec4 cloth = texture(albedo_texture, UV);
	if (cloth.a < 0.5) {
		discard;
	}
	ALBEDO = dyed(cloth.rgb, dye.x < 0.0 ? garment_dye : dye);
	NORMAL_MAP = texture(normal_texture, UV).rgb;
	AO = texture(ao_texture, UV).r;
	ROUGHNESS = roughness;
	SPECULAR = 0.3;
}
