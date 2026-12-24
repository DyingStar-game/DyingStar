// A beard seen from close by (HairPortrait.of_beard): human_hair_portrait.gdshader's hairs, each carried by the skin it
// grows on as the face moves.
shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha, diffuse_burley, specular_schlick_ggx;

#define HAIR_PORTRAIT
#define HAIR_ON_SKIN
#include "res://assets/_universe/characters/human/shaders/human_hair_strands.gdshaderinc"
