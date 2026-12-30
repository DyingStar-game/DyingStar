shader_type spatial;
// Water in the air (water_spray_process.gdshader): a torn sheet, streaked along the way it flies, or a handful of drops; white with the light
// that comes through it, brighter still against the sun.
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

uniform float opacity = 0.9;
uniform vec3 sun_to = vec3(0.3, 0.9, 0.3);  // towards the sun, in the world
uniform vec3 day_light = vec3(1.0);  // half the light, as the dust's (nova_crash.gd)
uniform sampler2D depth_texture : hint_depth_texture, filter_linear_mipmap;

varying float age;
varying float own;
varying vec3 sun_view;

float hash(vec2 p) {
	uvec2 q = uvec2(ivec2(p) + 32768);
	uint n = q.x * 1597334677u ^ q.y * 3812015801u;
	n = (n ^ (n >> 15u)) * 2246822519u;
	return float((n ^ (n >> 13u)) & 0xFFFFFFu) / 16777215.0;
}

float noise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	age = clamp(INSTANCE_CUSTOM.y / max(INSTANCE_CUSTOM.w, 0.001), 0.0, 1.0);
	own = INSTANCE_CUSTOM.x;
	// Facing the eye, along its flight: as long as that flight is seen.
	vec3 y = mat3(VIEW_MATRIX) * MODEL_MATRIX[1].xyz;
	float size = length(MODEL_MATRIX[0].xyz);
	float tall = max(length(y.xy), size);
	vec2 up = length(y.xy) > 1e-3 ? normalize(y.xy) : vec2(0.0, 1.0);
	MODELVIEW_MATRIX[0] = vec4(up.y * size, -up.x * size, 0.0, 0.0);
	MODELVIEW_MATRIX[1] = vec4(up * tall, 0.0, 0.0);
	MODELVIEW_MATRIX[2] = vec4(0.0, 0.0, size, 0.0);
	sun_view = normalize(mat3(VIEW_MATRIX) * sun_to);
}

// A handful of drops, one a cell and none across two: how much of the pixel they cover, and the way out of the one there (xy, -1..1).
vec3 handful(vec2 at, float pixel) {
	const float CELLS = 3.2;
	vec2 p = at * CELLS + own * vec2(71.0, 37.0);
	vec2 c = floor(p);
	float wide = mix(0.05, 0.24, pow(hash(c), 2.0));
	vec2 out_ = (p - c - 0.5 - 0.5 * (vec2(hash(c + 31.0), hash(c + 57.0)) - 0.5)) / wide;
	float soft = clamp(pixel * CELLS / wide, 0.12, 0.8);
	float there = step(hash(c + 91.0), 0.75) * (1.0 - smoothstep(1.0 - soft, 1.0 + 0.5 * soft, length(out_)));
	return vec3(out_, there * (1.0 - smoothstep(0.5, 0.95, length(at))));
}

void fragment() {
	vec2 at = UV * 2.0 - 1.0;
	float pixel = length(fwidth(at));
	vec2 q = at + own * vec2(71.0, 37.0);
	// Strings of water, drawn out along its flight; what is left between them is drops.
	float n = 0.40 * noise(q * vec2(2.3, 1.1)) + 0.32 * noise(q * vec2(7.0, 1.7) + 5.0) + 0.28 * noise(q * vec2(19.0, 3.7) + 11.0);
	float drops = 0.6 * noise(q * vec2(37.0, 9.0) + 3.0) + 0.4 * noise(q * vec2(67.0, 21.0) + 9.0);
	drops = mix(drops, 0.5, smoothstep(0.012, 0.04, pixel));  // finer than the pixels: a mist
	// Its outline is torn too, never the round of the card it is drawn on.
	float r = length(at) + (n - 0.5) * 1.5 + 0.18;
	float body = 1.0 - smoothstep(0.0, 1.0, r);
	body *= 1.0 - smoothstep(0.6, 0.97, length(at));
	float open = mix(0.20, 0.60, age);
	body *= smoothstep(open, open + mix(0.30, 0.55, age), n + mix(0.34, 0.8, age) * (drops - 0.5));
	float through = pow(clamp(dot(normalize(VERTEX), sun_view) * 0.5 + 0.5, 0.0, 1.0), 6.0);
	vec3 sky = vec3(0.30, 0.36, 0.42) * length(day_light) * 0.62;
	// Round as a puff is: lit on the sun's side, and where it is thickest.
	vec3 bulge = normalize(vec3(at.x, -at.y, 0.8) + vec3(n - 0.5) * vec3(1.6, 1.6, 0.0));
	if (COLOR.a > 0.8) {
		// From afar, where a drop is less than a pixel, what they veil together: a shred of mist.
		vec3 drop = handful(at, pixel);
		float far = smoothstep(0.015, 0.05, pixel);
		body = mix(drop.z, body * 0.5, far);
		bulge = normalize(mix(vec3(drop.x, -drop.y, 0.6), bulge, far));
		n = mix(0.45, n, far);
	}
	float lit = 0.62 + 0.62 * dot(bulge, sun_view);
	ALBEDO = COLOR.rgb * (day_light * (lit * (0.35 + 1.5 * n) + 0.40 + 1.3 * through) + sky);
	ALPHA = clamp(body * 1.5, 0.0, 1.0) * smoothstep(0.0, 0.03, age) * (1.0 - smoothstep(0.35, 1.0, age)) * COLOR.a * opacity;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, max(textureLod(depth_texture, SCREEN_UV, 0.0).r, 1e-7), 1.0);
	ALPHA *= smoothstep(0.0, 1.2, VERTEX.z - behind.z / behind.w);
}
