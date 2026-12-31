shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// The clothes of a citizen a few metres past the real people (CrowdFar's close body): the garment's own pictures, as the
// players wear them (CharacterMaterials._cloth_material, garment_dyed.gdshader), on a body moved as crowd_body.gdshader's.

#include "crowd_body.gdshaderinc"
#include "res://assets/_universe/characters/human/shaders/garment_dye.gdshaderinc"

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ao_texture : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float roughness = 0.88;
uniform bool dyeable = true;

varying flat int colours;

void vertex() {
	mat3 turn = crowd_pose(VERTEX, COLOR, INSTANCE_CUSTOM, CUSTOM0, CUSTOM1, TIME);
	NORMAL = normalize(turn * NORMAL);
	TANGENT = normalize(turn * TANGENT);
	BINORMAL = normalize(turn * BINORMAL);
	colours = int(INSTANCE_CUSTOM.w + 0.5);
}

void fragment() {
	vec4 cloth = texture(albedo_texture, UV);
	if (cloth.a < 0.5) {
		discard;
	}
	ALBEDO = dyeable ? dyed(cloth.rgb, dyes[colours & 15]) : cloth.rgb;
	NORMAL_MAP = texture(normal_texture, UV).rgb;
	AO = texture(ao_texture, UV).r;
	ROUGHNESS = roughness;
	SPECULAR = 0.3;
}
