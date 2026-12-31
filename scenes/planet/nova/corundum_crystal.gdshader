shader_type spatial;
// A clear corundum crystal fallen at the foot of a plateau's wall (NovaScatter, models whose material is named
// "..._crystal"): flat facets, the rock's two tints (rocks.json), planes of cleavage seen inside, a polish that takes the
// sun and a little of the day coming through.
uniform vec3 c_light = vec3(0.8);
uniform vec3 c_dark = vec3(0.3);
uniform vec3 c_core = vec3(0.2);
// As nova_rock.gdshader: it grows out of the ground over the end of the distance it is drawn to.
global uniform vec3 nova_cam_cell;
global uniform vec3 nova_cam_rest;
instance uniform vec3 fade_cell;
instance uniform vec3 fade_rest;
instance uniform float fade_end_m = 0.0;
// How far a rock laid in plain view has come up out of the ground (NovaScatter.GROW_MS), 1 = whole.
instance uniform float grown = 1.0;
// This block's ground over the rock the material was made for (NovaScatter._tint_block).
instance uniform vec3 ground_ratio = vec3(1.0);
const float FADE_BAND = 0.2;

varying vec3 l_pos;
varying vec3 l_eye;
varying flat vec3 l_nrm;
varying flat float seed;

float hash(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

// Cells of the crystal's inside: a slab of tone per cell, its edges bright.
vec2 inside(vec3 p) {
	vec3 i = floor(p), f = p - i;
	float d1 = 9.0, d2 = 9.0, id = 0.0;
	for (int a = -1; a <= 1; a++) for (int b = -1; b <= 1; b++) for (int c = -1; c <= 1; c++) {
		vec3 g = vec3(float(a), float(b), float(c));
		vec3 k = i + g + 37.0;
		vec3 r = g + vec3(hash(k), hash(k + 7.7), hash(k + 13.1)) - f;
		float d = dot(r, r);
		if (d < d1) { d2 = d1; d1 = d; id = hash(k + 3.3); } else if (d < d2) { d2 = d; }
	}
	return vec2(id, sqrt(d2) - sqrt(d1));
}

void vertex() {
	if (fade_end_m > 0.0) {
		float away = length((fade_cell - nova_cam_cell) + (fade_rest - nova_cam_rest) + INSTANCE_CUSTOM.xyz);
		VERTEX *= 1.0 - smoothstep(fade_end_m * (1.0 - FADE_BAND), fade_end_m, away);
	}
	VERTEX *= grown;
	l_pos = VERTEX;
	l_nrm = NORMAL;
	l_eye = (inverse(MODELVIEW_MATRIX) * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	seed = hash(INSTANCE_CUSTOM.xyz);
}

void fragment() {
	vec3 v = normalize(l_eye - l_pos);
	vec3 n = normalize(l_nrm);
	// The ray bent into the crystal (index 1.77), read at two depths.
	vec3 ray = refract(-v, n, 1.0 / 1.77);
	vec2 a = inside((l_pos + ray * 0.35) * 1.5 + seed * 19.0);
	vec2 b = inside((l_pos + ray * 0.12) * 3.7 + seed * 41.0);
	vec3 lit = c_light * ground_ratio, dark = c_dark * ground_ratio, core = c_core * ground_ratio;
	float t = clamp(0.18 + 0.62 * a.x * a.x + 0.22 * b.x, 0.0, 1.0);
	vec3 c = mix(mix(dark, core, 0.15), lit, t);
	float edge = max(1.0 - smoothstep(0.0, 0.05, a.y), 0.6 * (1.0 - smoothstep(0.0, 0.035, b.y)));
	c = mix(c, lit * 1.3, 0.5 * edge);
	c *= 0.75 + 0.5 * hash(floor(n * 23.0));
	// Half way to the rock around, dulled by the dust: it must not shout.
	c = mix(c, 0.6 * lit, 0.45) * 0.8;
	float rim = pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 3.0);
	ALBEDO = clamp(mix(c, lit, 0.35 * rim), vec3(0.0), vec3(1.0));
	// Dust on what looks up, and at the foot: mostly the rock's own, as on the canal's floor (corundum_rock.gdshaderinc, COR_BED).
	float dust = 0.35 * smoothstep(0.75, 1.0, n.y) + 0.55 * (1.0 - smoothstep(0.0, 0.5, l_pos.y));
	ALBEDO = mix(ALBEDO, mix(vec3(0.41, 0.315, 0.255), 0.8 * lit, 0.88), clamp(dust, 0.0, 0.8));
	ROUGHNESS = mix(0.13, 0.8, clamp(dust, 0.0, 1.0));
	SPECULAR = 0.69;
	BACKLIGHT = c * 0.55 * (1.0 - clamp(dust, 0.0, 1.0));
}
