shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_disabled, shadows_disabled, fog_disabled;
// Look of one puff of rock dust (RockSpray): a soft, ragged cloud facing the camera, moved by
// ground_dust_process.gdshader. Dust scatters every way, so what lights it is how much light reaches it, not where it
// faces (as in mine_dust.gdshader): dark in the dark, pale in a torch's beam, never a flat bright card.
//
// The billboard keeps MODELVIEW_MATRIX's own translation (see ground_dust.gdshader).
//
// INSTANCE_CUSTOM: x = spin angle, y = age (s), w = lifetime (s).

// Overall opacity at full density.
uniform float opacity : hint_range(0.0, 1.0, 0.01) = 1.0;
// How much of the light the dust scatters back.
uniform float light_gain : hint_range(0.0, 4.0, 0.01) = 1.1;
// Distance (m) over which the dust thins out where it meets the rock, and in front of the eye: a puff on the lens
// would be a white wall in the player's own torch.
uniform float meets_rock_m : hint_range(0.0, 2.0, 0.01) = 0.1;
uniform float near_eye_m : hint_range(0.0, 4.0, 0.01) = 1.1;
// How dark the folds of the dust are, 0 (black) to 1 (none): what shows it before a wall as pale as it is.
uniform float fold_light : hint_range(0.0, 1.0, 0.01) = 0.5;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;

varying float age;
varying float seed;

float hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	age = clamp(INSTANCE_CUSTOM.y / max(INSTANCE_CUSTOM.w, 0.001), 0.0, 1.0);
	seed = INSTANCE_CUSTOM.x;
	float size = length(MODEL_MATRIX[0].xyz);
	float c = cos(seed);
	float s = sin(seed);
	MODELVIEW_MATRIX[0] = vec4(c * size, s * size, 0.0, 0.0);
	MODELVIEW_MATRIX[1] = vec4(-s * size, c * size, 0.0, 0.0);
	MODELVIEW_MATRIX[2] = vec4(0.0, 0.0, size, 0.0);
	MODELVIEW_NORMAL_MATRIX = mat3(1.0);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	// Billows: the disc itself is bent by a slow noise, then eaten away by a finer one as it ages.
	vec2 drift = vec2(seed * 17.3, age * 0.8);
	vec2 bent = p + (vec2(noise(p * 1.7 + drift), noise(p * 1.7 + drift.yx + 5.2)) - 0.5) * 0.9;
	float body = clamp(1.0 - dot(bent, bent), 0.0, 1.0);
	float grain = noise(bent * 3.1 + drift * 1.3) * 0.65 + noise(bent * 7.3 - drift) * 0.35;
	float thick = body * smoothstep(0.1 + age * 0.35, 0.8, grain + body * 0.45);
	// The quad's own edge never shows, however the noise bent it.
	thick *= smoothstep(1.0, 0.75, max(abs(p.x), abs(p.y)));
	thick *= smoothstep(0.0, 0.06, age) * (1.0 - age) * (1.0 - age);
	float depth = texture(depth_tex, SCREEN_UV).r;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	float room = depth <= 0.0 ? 1e6 : VERTEX.z - behind.z / behind.w;
	thick *= clamp(room / meets_rock_m, 0.0, 1.0) * smoothstep(0.15, near_eye_m, -VERTEX.z);
	// The billows' tops catch the light, their folds and undersides do not. The puff turns, the light does not.
	float upper = (bent.x * sin(seed) - bent.y * cos(seed)) * 0.5 + 0.5;
	ALBEDO = COLOR.rgb * mix(fold_light, 1.0, smoothstep(0.25, 0.75, grain * 0.75 + upper * 0.35));
	ALPHA = clamp(thick * COLOR.a * opacity, 0.0, 1.0);
}

void light() {
	DIFFUSE_LIGHT += ALBEDO * max(LIGHT_COLOR, vec3(0.0)) * ATTENUATION * light_gain / PI;
}
