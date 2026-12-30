shader_type spatial;
// A splinter, a clod or a leaf thrown by a crash (crash_bits_process.gdshader), in its own colour; a leaf or a bough is cut out
// of the jungle's own sheet (the colour's alpha: its layer, over 32). It shrinks away at the end of its life.
render_mode cull_disabled;

uniform bool leaf = false;
uniform vec3 day_light = vec3(0.5);
uniform sampler2DArray sheet : source_color, filter_linear_mipmap, repeat_disable;

varying vec3 at;

float hash_of(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 437.585);
}

float grain_of(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash_of(i), hash_of(i + vec2(1.0, 0.0)), f.x), mix(hash_of(i + vec2(0.0, 1.0)), hash_of(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	at = VERTEX;
	if (!leaf) {  // a splinter: torn thin at both ends, no two alike
		float k = clamp(VERTEX.y / 0.9 + 0.5, 0.0, 1.0);
		float turn = float(INSTANCE_ID % 97) * 1.7;
		VERTEX.xz *= mix(0.12, 1.0, smoothstep(0.0, 0.35, k) * (1.0 - smoothstep(0.55, 1.0, k))) * (0.8 + 0.5 * fract(turn));
		VERTEX.x += 0.02 * sin(k * 5.0 + turn);
		VERTEX.z += 0.015 * sin(k * 4.0 + turn * 2.0);
	}
	VERTEX *= 1.0 - smoothstep(0.85, 1.0, INSTANCE_CUSTOM.y / max(INSTANCE_CUSTOM.w, 0.01));
	if (!leaf) {  // one that flies right by the eye would fill the view
		VERTEX *= smoothstep(1.0, 4.0, length((MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz));
	}
}

void fragment() {
	vec3 col = COLOR.rgb;
	if (leaf) {
		vec4 c = texture(sheet, vec3(UV, floor(COLOR.a * 32.0 + 0.5)));
		if (c.a < 0.5) {
			discard;
		}
		col = c.rgb * COLOR.rgb;
		BACKLIGHT = col * 0.6;
	} else {
		// Its fibres, lengthwise, in two sizes.
		float across = at.x * 1.0 + at.z * 1.7;
		col *= 0.55 + 0.55 * grain_of(vec2(across * 90.0, at.y * 5.0)) + 0.40 * grain_of(vec2(across * 260.0 + 9.0, at.y * 11.0));
	}
	ALBEDO = col;
	EMISSION = col * day_light * (leaf ? 0.9 : 0.35);  // what the sky and the leaves round it send back
	ROUGHNESS = 0.9;
	SPECULAR = 0.1;
}
