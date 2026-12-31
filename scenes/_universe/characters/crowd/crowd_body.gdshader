shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// A citizen of the background crowd seen from afar (CrowdFar): one light body per look, all of a look's citizens in one
// MultiMesh. The colours are in the vertices, the walk and the ways of standing in a texture (CrowdBody._poses), so
// everyone moves with nothing done on the CPU between two looks of the plan.
//
// Per instance: COLOR = the way from the previous look's place to this one's (its own frame, m), and 1 when walking;
// INSTANCE_CUSTOM = the offset of its animation (0..1), the way of standing, how fast its clip runs, its colours.
// Per vertex: CUSTOM0 = 4 bones, CUSTOM1 = their weights, CUSTOM2 = the colour (sRGB; the light skin's) and what it is
// (0.2 skin, 0.5 cloth, 0.8 hair, whose colour is a shade of the hair's), CUSTOM3 = the dark skin's colour and how much hair
// covers it (brows, a beard).

#include "crowd_body.gdshaderinc"
#include "res://assets/_universe/characters/human/shaders/garment_dye.gdshaderinc"

varying vec3 tint;
varying float rough;

void vertex() {
	NORMAL = normalize(crowd_pose(VERTEX, COLOR, INSTANCE_CUSTOM, CUSTOM0, CUSTOM1, TIME) * NORMAL);
	int colours = int(INSTANCE_CUSTOM.w + 0.5);
	vec3 own = pow(CUSTOM2.rgb, vec3(2.2));
	vec3 hair = hairs[(colours >> 4) & 15];
	if (CUSTOM2.a < 0.35) {
		tint = mix(mix(own, pow(CUSTOM3.rgb, vec3(2.2)), pow(tones[colours >> 8], 0.6)), hair, CUSTOM3.a);
		rough = 0.62;
	} else if (CUSTOM2.a < 0.65) {
		tint = dyed(own, dyes[colours & 15]);
		rough = 0.88;
	} else {
		tint = hair * own;
		rough = 0.7;
	}
}

void fragment() {
	ALBEDO = tint;
	ROUGHNESS = rough;
	SPECULAR = 0.3;
}
