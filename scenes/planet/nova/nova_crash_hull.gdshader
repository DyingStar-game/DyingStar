// The look of a crashed ship's metal (NovaCrashWreck), a second pass over its own materials: the paint gone where the plates folded and
// tore, the belly scraped bare along the way it slid, earth on what ploughed it, soot round the break. Transparent elsewhere.
// CUSTOM0 (CharpyMetal.Reel): how strained the metal is in the end, how sharp its crease, how far it was pulled, and at which of its
// shapes it first gave way (over their number). CUSTOM1: its place on the ship as new (m, the ship's frame).
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, diffuse_burley, specular_schlick_ggx;

// The shape shown now (over their number, as CUSTOM0.w) and how many there are.
uniform float clock = 0.0;
uniform float shapes = 1.0;
// 0..1: how much the belly is scraped, how much earth it carries, how sooty the break is.
uniform float scraped = 0.0;
uniform float earthy = 0.0;
uniform float sooty = 0.0;
// 0..1: how much the trunks and the branches it went through rubbed off on it.
uniform float brushed = 0.0;
// The earth it ploughs, dried and wet.
uniform vec3 soil : source_color = vec3(0.37, 0.28, 0.19);
// Where it breaks (m along it).
uniform float cut_z = 17.0;
uniform vec3 bare_metal : source_color = vec3(0.50, 0.50, 0.51);
uniform vec3 primer : source_color = vec3(0.23, 0.17, 0.13);

varying vec3 v_place;
varying vec4 v_marks;
varying vec3 v_out;

float hash3(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise3(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash3(i + vec3(0, 0, 0)), hash3(i + vec3(1, 0, 0)), f.x),
				mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x),
				mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void vertex() {
	VERTEX += NORMAL * 0.004;  // just above the hull
	v_place = CUSTOM1.xyz;
	v_marks = CUSTOM0;
	v_out = NORMAL;
}

void fragment() {
	vec3 p = v_place;
	vec3 out_ = normalize(v_out);
	float gave = smoothstep(0.0, 1.5 / shapes, clock - v_marks.w + 0.5 / shapes);  // what folds later is still whole
	float fine = 0.55 * noise3(p * 6.0) + 0.45 * noise3(p * 23.0);
	float broad = noise3(p * 0.9 + 31.0);

	// The paint cracks along the creases, flakes off where the plate was pulled.
	float crack = smoothstep(0.3, 0.9, v_marks.y) * smoothstep(0.05, 0.45, v_marks.x);
	float pulled = smoothstep(0.30, 0.85, v_marks.z);
	float flaked = gave * max(crack, pulled) * (0.35 + 0.95 * fine);
	float grimy = gave * smoothstep(0.03, 0.45, v_marks.x) * (0.45 + 0.55 * broad);

	// The underside rubbed along the ground: long streaks, the ground's side only.
	float under = smoothstep(0.1, 0.75, -out_.y) * smoothstep(2.2, 0.2, p.y);
	float low = 1.0 - smoothstep(-1.2, 1.4 + 1.6 * broad, p.y);  // how high up its flanks the earth rubbed
	float ahead = smoothstep(-10.0, -24.0, p.z) * smoothstep(5.0, 1.0, p.y + 1.5 * broad);  // its nose, that ploughs
	float streak = 0.6 * noise3(vec3(p.xy * 9.0, p.z * 0.35)) + 0.4 * noise3(vec3(p.xy * 31.0, p.z * 1.1));
	float rubbed = scraped * clamp(max(under, max(0.8 * low, 0.7 * ahead)), 0.0, 1.0) * smoothstep(0.28, 0.72, streak + 0.12);

	// What it brushed against: gashes along its way, bark and sap smeared between them, the more the nearer its nose.
	vec3 along = mix(p, p.xzy, smoothstep(0.6, 0.9, abs(out_.z)));  // its front is raked from the top down
	float rake = 0.55 * noise3(vec3(along.xy * 5.0, along.z * 0.22) + 3.0) + 0.45 * noise3(vec3(along.xy * 17.0, along.z * 0.5));
	float met = brushed * smoothstep(24.0, -14.0, p.z) * (0.55 + 0.45 * smoothstep(0.25, 0.7, broad));
	float gashed = met * smoothstep(0.56, 0.72, rake);
	float smeared = 0.8 * met * smoothstep(0.42, 0.72, 0.65 * noise3(vec3(along.xy * 1.6, along.z * 0.16) + 17.0) + 0.35 * rake + 0.12 * fine);

	float chip = max(max(flaked, rubbed), gashed) + (fine - 0.5) * 0.35;
	float metal = smoothstep(0.45, 0.62, chip);
	float edge = smoothstep(0.24, 0.45, chip) * (1.0 - metal);

	// Earth: caked where it ploughs, splashed higher, sitting on what faces up once it lies.
	float splash = smoothstep(0.62, 0.80, noise3(p * vec3(1.7, 1.7, 0.8)) + 0.25 * fine) * smoothstep(7.0, 0.0, p.y);
	float caked = clamp(max(low * 1.15, max(ahead, 0.75 * splash)), 0.0, 1.0);
	float mud = earthy * caked * smoothstep(0.30, 0.62, 0.55 * noise3(p * vec3(2.3, 3.1, 1.1) + 7.0) + 0.45 * fine + 0.35 * caked);

	// Soot: from the break forward, more under what overhangs.
	float near = smoothstep(11.0, 0.0, abs(p.z - cut_z) + 3.5 * (broad - 0.5));
	float soot = sooty * near * (0.55 + 0.45 * fine) * (0.75 + 0.25 * smoothstep(-0.5, 0.6, -out_.y));

	vec3 colour = vec3(0.09, 0.085, 0.08);
	float alpha = 0.42 * grimy * (0.75 + 0.5 * fine);
	colour = mix(colour, primer, edge);
	alpha = max(alpha, 0.75 * edge);
	colour = mix(colour, bare_metal * (0.75 + 0.45 * fine), metal);
	alpha = max(alpha, metal);
	float rough = mix(0.85, 0.38 + 0.35 * fine, metal);
	float shine = 0.85 * metal;
	colour = mix(colour, mix(vec3(0.135, 0.10, 0.065), vec3(0.075, 0.088, 0.04), smoothstep(0.5, 0.75, broad)) * (0.6 + 0.8 * fine),
			smeared / max(max(alpha, smeared), 1e-3));
	alpha = max(alpha, smeared);
	rough = mix(rough, 0.9, smeared);
	shine *= 1.0 - smeared;
	vec3 dirt = soil * mix(0.55, 1.75, fine * (0.6 + 0.6 * broad));
	colour = mix(colour, dirt, mud / max(max(alpha, mud), 1e-3));
	alpha = max(alpha, mud);
	rough = mix(rough, 0.95, mud);
	shine *= 1.0 - mud;
	colour = mix(colour, vec3(0.012, 0.011, 0.011), soot / max(max(alpha, soot), 1e-3));
	alpha = max(alpha, soot);
	rough = mix(rough, 0.93, soot);
	shine *= 1.0 - soot;
	if (alpha < 0.01) {
		discard;
	}
	ALBEDO = colour;
	METALLIC = shine;
	ROUGHNESS = rough;
	ALPHA = alpha;
}
