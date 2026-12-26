shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// The skin of a citizen a few metres past the real people (CrowdFar's close body): the players' skin pictures and tone
// (human_skin_far.gdshader), without what shows only close up. CUSTOM2 = the hair that covers it there (brows, lashes, a
// beard): its colour when it is not the head's, and how much; CUSTOM3.a = 1 when it is of the head's colour.

#include "crowd_body.gdshaderinc"

uniform sampler2D albedo_light : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D albedo_dark : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D roughness_texture : hint_roughness_r, filter_linear_mipmap, repeat_disable;
uniform float warmth = 0.5;

varying flat int colours;
varying vec4 cover;

void vertex() {
	mat3 turn = crowd_pose(VERTEX, COLOR, INSTANCE_CUSTOM, CUSTOM0, CUSTOM1, TIME);
	NORMAL = normalize(turn * NORMAL);
	TANGENT = normalize(turn * TANGENT);
	BINORMAL = normalize(turn * BINORMAL);
	colours = int(INSTANCE_CUSTOM.w + 0.5);
	cover = vec4(mix(pow(CUSTOM2.rgb, vec3(2.2)), hairs[(colours >> 4) & 15], CUSTOM3.a), CUSTOM2.a);
}

void fragment() {
	vec3 skin = mix(texture(albedo_light, UV).rgb, texture(albedo_dark, UV).rgb, pow(tones[colours >> 8], 0.6));
	float w = warmth - 0.5;
	ALBEDO = mix(skin * vec3(1.0 + w * 0.1, 1.0 + w * 0.02, 1.0 - w * 0.3), cover.rgb, cover.a);
	NORMAL_MAP = texture(normal_texture, UV).rgb;
	ROUGHNESS = clamp(texture(roughness_texture, UV).r + 0.22, 0.05, 1.0);
	SPECULAR = 0.35;
}
