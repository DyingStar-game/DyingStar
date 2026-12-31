// The foam something great has left on the sea (NovaCrashSea, FloatReelNative.Foam): a picture laid on the water, of when each place turned
// white and how thick; the water's own shader draws it, so it rides the waves. Lace that opens as it ages.
uniform sampler2D wake_map : filter_linear, repeat_disable;
uniform int wake_on = 0;
uniform vec3 wake_where;      // the picture's frame in the planet's: where (m), the same modulo 8192, its axes (rows)
uniform vec3 wake_fine;
uniform mat3 wake_axes;
uniform vec4 wake_box;        // its corner (x, z) and its size (m)
uniform float wake_time = 0.0;  // the clock its births are told on (s)
const float WAKE_LASTS = 38.0;

float wake_hash(vec2 p) {
	uvec2 q = uvec2(ivec2(p) + 32768);
	uint n = q.x * 1597334677u ^ q.y * 3812015801u;
	n = (n ^ (n >> 15u)) * 2246822519u;
	return float((n ^ (n >> 13u)) & 0xFFFFFFu) / 16777215.0;
}

float wake_noise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(wake_hash(i), wake_hash(i + vec2(1.0, 0.0)), f.x), mix(wake_hash(i + vec2(0.0, 1.0)), wake_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// The foam's cover (0..1) at a place told twice: roughly [param p] (planet, m), finely [param wrapped] (modulo 8192). [param footprint]: how
// wide a pixel is there (m).
float sea_wake(vec3 p, vec3 wrapped, float footprint) {
	if (wake_on == 0 || distance(p, wake_where) > 3000.0) {
		return 0.0;
	}
	vec3 d = mod(wrapped - wake_fine + 4096.0, 8192.0) - 4096.0;
	vec2 at = (wake_axes * d).xz;
	vec2 uv = (at - wake_box.xy) / wake_box.zw;
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		return 0.0;
	}
	// The rounds it is made of wander: no circle is seen. Its cells wander less, or they would be drawn out into hair.
	vec2 still = at;
	at += 5.0 * (vec2(wake_noise(at * 0.13), wake_noise(at * 0.13 + 40.0)) - 0.5) + 1.6 * (vec2(wake_noise(at * 0.6), wake_noise(at * 0.6 + 40.0)) - 0.5);
	vec2 told = textureLod(wake_map, (at - wake_box.xy) / wake_box.zw, 0.0).rg;
	float age = wake_time - told.x;
	if (age < 0.0 || told.y <= 0.0) {
		return 0.0;
	}
	float left = told.y * exp(-age / WAKE_LASTS) * smoothstep(0.0, 0.5, age);
	// Cells of foam, whose walls thin out: Voronoi's edges at two sizes, that fade into their mean from afar.
	float lace = 0.0;
	vec2 q = mix(still, at, 0.22) + 0.25 * age * vec2(wake_noise(at * 0.09 + 7.0) - 0.5, wake_noise(at * 0.09 + 19.0) - 0.5);
	for (int k = 0; k < 2; k++) {
		vec2 s = q * (k == 0 ? 1.3 : 3.9) + 0.6 * vec2(wake_noise(q * 2.1), wake_noise(q * 2.1 + 31.0));
		vec2 c = floor(s);
		float a = 9.0, b = 9.0;
		for (int j = -1; j <= 1; j++) {
			for (int i = -1; i <= 1; i++) {
				vec2 g = c + vec2(float(i), float(j));
				float e = distance(s, g + vec2(wake_hash(g), wake_hash(g + 77.0)));
				if (e < a) {
					b = a;
					a = e;
				} else {
					b = min(b, e);
				}
			}
		}
		lace = max(lace, (1.0 - smoothstep(0.0, 0.5, b - a)) * (k == 0 ? 0.9 : 0.8));
	}
	lace = mix(lace, 0.45, smoothstep(0.12, 0.6, footprint));
	// Churned, never one white sheet: patches as wide as the blows were, torn finer and finer.
	float torn = 0.5 * wake_noise(q * 0.14 + 3.0) + 0.3 * wake_noise(q * 0.42) + 0.2 * wake_noise(q * 1.3 + 11.0);
	float thick = left * (0.15 + 1.45 * torn);
	return (0.62 + 0.38 * smoothstep(0.35, 0.75, wake_noise(q * 2.6 + 5.0) * 0.6 + torn * 0.5)) * clamp(smoothstep(0.95 - thick, 1.65 - thick, lace + 0.55 * thick) * smoothstep(0.03, 0.2, thick), 0.0, 1.0);
}
