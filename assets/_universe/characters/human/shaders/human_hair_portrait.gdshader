// A head of hair seen from close by (HairPortrait): several times more hairs than the shared mesh of its style
// (HairStrands) has, and thinner. The mesh holds nothing but the order of its triangles: vertex() finds which hair and
// which point of it a vertex is, and places it between the style's guide strands from two small tables. The rest is
// human_hair_strands.gdshader's.
shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha, diffuse_burley, specular_schlick_ggx;

#define HAIR_PORTRAIT
#include "res://assets/_universe/characters/human/shaders/human_hair_strands.gdshaderinc"
