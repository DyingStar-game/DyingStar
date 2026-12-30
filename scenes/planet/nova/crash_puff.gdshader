shader_type spatial;
// A puff of a crash's earth, smoke or fire (NovaCrash), moved by ground_dust_process.gdshader: a ball of cloud, not a disc -- it
// has a lit side and a dark one, holes that open as it ages, and a fire's heart glows until it turns to smoke.
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

uniform float opacity = 0.7;
uniform float fire = 0.0;       // how bright its heart burns
uniform float young = 0.4;      // the share of its life it burns for
uniform float tongue = 0.0;     // 1: not a ball, a tongue of flame: tall, thin at its top
uniform vec3 sun_to = vec3(0.3, 0.9, 0.3);  // towards the sun, in the world
uniform vec3 day_light = vec3(1.0);
uniform sampler2D depth_texture : hint_depth_texture, filter_linear_mipmap;

uniform float dawn = 0.04;  // the share of its life it takes to show
varying float age;
varying float spin;
varying vec3 sun_view;
varying vec3 up_view;

float hash(vec2 p) {
	// Whole numbers: a sine gives two neighbouring cells different answers for the corner they share, and the cloud shows squares.
	uvec2 q = uvec2(ivec2(p) + 32768);
	uint n = q.x * 1597334677u ^ q.y * 3812015801u;
	n = (n ^ (n >> 15u)) * 2246822519u;
	return float((n ^ (n >> 13u)) & 0xFFFFFFu) / 16777215.0;
}

float noise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

float cloud(vec2 p) {
	float v = 0.0, a = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 4; i++) {
		v += a * noise(p);
		p = rot * p * 2.1;
		a *= 0.5;
	}
	return v;
}

void vertex() {
	age = clamp(INSTANCE_CUSTOM.y / max(INSTANCE_CUSTOM.w, 0.001), 0.0, 1.0);
	spin = INSTANCE_CUSTOM.x;
	float size = length(MODEL_MATRIX[0].xyz);
	MODELVIEW_MATRIX[0] = vec4(size, 0.0, 0.0, 0.0);
	MODELVIEW_MATRIX[1] = vec4(0.0, size * (1.0 + 1.1 * tongue), 0.0, 0.0);
	MODELVIEW_MATRIX[2] = vec4(0.0, 0.0, size, 0.0);
	up_view = normalize(mat3(VIEW_MATRIX) * normalize(MODEL_MATRIX[1].xyz));
	sun_view = normalize(mat3(VIEW_MATRIX) * sun_to);
}

void fragment() {
	vec2 at = UV * 2.0 - 1.0;
	at.y = -at.y;
	at.x *= 1.0 + tongue * (0.5 + 1.3 * smoothstep(-0.6, 1.0, at.y));
	at.x += tongue * 0.55 * (noise(vec2(at.y * 1.6 - age * 5.0, spin * 9.1)) - 0.5) * (at.y + 1.0);
	vec2 q = at * 1.7 + vec2(spin * 7.3, spin * 3.1);
	float n = cloud(q + vec2(0.0, -age * 0.7));
	float m = cloud(q + vec2(0.13, 0.17) + sun_view.xy * 0.22 + vec2(0.0, -age * 0.7));
	float r = length(at) + (n - 0.5) * 0.95;
	float body = 1.0 - smoothstep(0.35, 0.88, r);
	body *= 1.0 - smoothstep(0.72, 0.98, length(at));  // never the square it is drawn on
	body *= smoothstep(0.02 + age * 0.45, 0.40 + age * 0.45, n + 0.12);
	vec3 round_ = normalize(vec3(at, sqrt(max(1.0 - dot(at, at), 0.05))));
	float lit = clamp(dot(round_, sun_view) * 0.5 + 0.5 + (n - m) * 2.4, 0.0, 1.2);
	float sky = 0.35 + 0.65 * clamp(dot(round_, up_view) * 0.5 + 0.5, 0.0, 1.0);
	vec3 col = COLOR.rgb * (day_light * lit * 0.85 + vec3(0.30, 0.36, 0.42) * sky * length(day_light) * 0.45);
	float heat = fire * (1.0 - smoothstep(0.0, young, age + (0.5 - n) * 0.3 * young));
	col += mix(vec3(1.0, 0.16, 0.02), vec3(1.0, 0.62, 0.22), smoothstep(0.45, 0.8, n + (1.0 - length(at)) * 0.3)) * heat;
	ALBEDO = col;
	ALPHA = body * smoothstep(0.0, dawn, age) * (1.0 - smoothstep(0.35, 1.0, age)) * COLOR.a * opacity;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, max(textureLod(depth_texture, SCREEN_UV, 0.0).r, 1e-7), 1.0);
	ALPHA *= smoothstep(0.0, 3.0, VERTEX.z - behind.z / behind.w);
}
