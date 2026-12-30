shader_type spatial;
// The shadow the far trees throw on the ground, past the range of the sun's own shadow map (FoliageField.SHADOW_M): a tree of the open
// without one seems to float. A quad each, laid along the shadow; every pixel of it asks the point of the ground the screen shows there
// whether the crown stands between it and the sun: it follows the relief, the grass and the banks. Only for the folders that ask for it
// (jungle_vues.json, "ombre_au_sol"): under a closed canopy nobody sees it. Custom data as the plants' (foliage_cull.glsl).
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "foliage.gdshaderinc"

uniform sampler2D ground_depth : hint_depth_texture, filter_nearest;
uniform vec4 frames[16];   // as the postcards' (foliage_card.gdshader): radius of the sphere, half width, height of its middle, height
uniform float dark : hint_range(0.0, 1.0) = 0.6;  // how much of the light the shadow takes: the sun's share of it (FoliageField)

uniform vec3 litter : source_color = vec3(0.29, 0.25, 0.15);  // the ground under them, seen from afar

varying flat vec3 foot;     // of the tree, view space
varying flat vec3 up_v;
varying flat vec3 sun_v;
varying flat vec3 across_v;
varying flat vec4 crown;    // half width, half height, height of its middle (m), how much of it is there
varying flat float own;

void vertex() {
	vec3 bits = foliage_bits(INSTANCE_CUSTOM.x);
	vec4 f = frames[int(bits.z + 0.5)];
	mat3 m = mat3(MODEL_MATRIX);
	float sc = length(m[1]);
	vec3 up = m[1] / sc;
	float high = dot(sun_to, up);
	vec3 level = up * high - sun_to;
	float l = length(level);
	vec3 along = l > 0.001 ? level / l : m[0] / sc;
	vec3 across = cross(up, along);
	float run = min(l / max(high, 0.12), 3.2);  // m of shadow a metre of height
	float wide = 0.95 * f.y;
	float far = length(INSTANCE_CUSTOM.yzw) * sc;
	vec3 p = along * mix(-1.2 * wide, run * f.w + 0.6 * wide, UV.x) + across * ((UV.y * 2.0 - 1.0) * 1.25 * wide) + up * ((0.5 + 0.004 * far) / sc);
	VERTEX = (p * m) / sc;
	foot = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	mat3 v = mat3(VIEW_MATRIX);
	up_v = v * up;
	sun_v = v * normalize(sun_to + up * max(0.12 - high, 0.0));
	across_v = v * across;
	crown = vec4(wide * sc, 0.38 * f.w * sc, 0.62 * f.w * sc, abs(bits.x) * smoothstep(0.02, 0.12, high) * exp(-far / 6000.0));
	own = bits.y * 60.0;
}

void fragment() {
	vec4 q = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, textureLod(ground_depth, SCREEN_UV, 0.0).r, 1.0);
	vec3 rel = q.xyz / q.w - foot;
	float over = dot(rel, up_v), side = dot(rel, across_v), px = length(q.xyz / q.w) * 0.0013;
	// The line to the sun, against the crown: an egg made round.
	float k = crown.x / crown.y - 1.0;
	vec3 c = rel - up_v * crown.z;
	c += up_v * (dot(c, up_v) * k);
	vec3 s = normalize(sun_v + up_v * (dot(sun_v, up_v) * k));
	float ahead = -dot(c, s);
	float off = length(c + s * ahead) / crown.x;
	float lobes = 0.10 * sin(side * 1.3 + own) * sin(ahead * 1.1 + own * 1.7) + 0.06 * sin(side * 3.1 + own * 2.3) * sin(ahead * 2.7 + own);
	float shade = ahead > 0.0 ? 0.92 * (1.0 - smoothstep(0.70, 1.06, off + lobes)) : 0.0;
	float trunk = 0.022 * (crown.y + crown.z);
	shade = max(shade, dot(rel, sun_v) < 0.0 ? 0.85 * (1.0 - smoothstep(trunk, trunk + px, abs(side))) * min(2.0 * trunk / px, 1.0) * (1.0 - smoothstep(0.55, 0.75, off)) : 0.0);
	// Under its crown it sees less of the sky.
	shade = max(shade, 0.45 * (1.0 - smoothstep(0.2, 1.1, length(rel - up_v * over) / crown.x)));
	// Its dead leaves round its foot, the forest's floor as it is seen from far away.
	float on = crown.w * (1.0 - smoothstep(4.0, 9.0, abs(over)));
	float leaves = 0.70 * on * (1.0 - smoothstep(0.45, 1.25, length(rel - up_v * over) / crown.x + 2.0 * lobes));
	float kept = 1.0 - shade * dark * on;
	ALPHA = 1.0 - (1.0 - leaves) * kept;
	ALBEDO = litter * day_light * (0.45 * leaves * kept / max(ALPHA, 1e-3));
}
