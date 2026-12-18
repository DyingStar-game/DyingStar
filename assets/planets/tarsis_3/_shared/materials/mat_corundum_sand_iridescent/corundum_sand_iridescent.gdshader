shader_type spatial;
// Corundum sand of Tarsis 3 (sand desert scatter: dunes, crystal carpets, sand shadows, sapphires).
// The model's own baked textures, plus, near the camera:
//  - wind ripples (the ground's ripple normal map, laid in the model's own space, so they turn with the dune),
//  - glints: a share of the grains is a tiny mirror tilted at random (real sun glints from the standard lighting),
//  - iridescence: corundum grains change colour with the angle they are seen at (pleochroism), a thin-film
//    like hue shift strongest at grazing angles, plus a cool sheen at the rim.
// Each model has its own material (.tres) with its textures; the settings below are per material.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
// R occlusion, G roughness, B metallic (glTF ORM).
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
/** Ripple normal map (OpenGL), tiled in the model's space. Empty = no ripples. */
uniform sampler2D ripple_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
/** Size of one tile of the ripple map, m (4 = ripples of about 10 cm). */
uniform float ripple_tile_m : hint_range(0.5, 20.0) = 4.0;
/** How strongly the ripples bend the light (0 = none). */
uniform float ripple_strength : hint_range(0.0, 2.0) = 0.8;
/** Ripples only on faces this flat or flatter (cosine of the slope; the slip face stays smooth). */
uniform float ripple_min_up : hint_range(0.0, 1.0) = 0.8;
/** Distance where the ripples and the glints have faded out, m. */
uniform float detail_fade_m : hint_range(5.0, 300.0) = 60.0;
/** Share of the grains that glint (0..1). */
uniform float glint_density : hint_range(0.0, 1.0) = 0.25;
/** Size of a glinting grain, m. */
uniform float glint_cell_m : hint_range(0.002, 0.1) = 0.012;
/** How strongly a glinting grain is tilted (random mirror), 0..1. */
uniform float glint_tilt : hint_range(0.0, 1.0) = 0.15;
/** Iridescence strength (0 = none): the colour shift with the viewing angle. */
uniform float irid_strength : hint_range(0.0, 1.0) = 0.35;
/** How many colour bands across the angles (higher = busier rainbow). */
uniform float irid_bands : hint_range(0.2, 4.0) = 1.3;
/** Colour the shift leans to: the chameleon corundum's blue-green, purple at grazing angles. */
uniform vec3 irid_cool : source_color = vec3(0.35, 0.85, 0.8);
uniform vec3 irid_warm : source_color = vec3(0.62, 0.42, 0.85);
/** Sheen at the rim of the forms (grazing light), 0..1. */
uniform float rim_strength : hint_range(0.0, 1.0) = 0.35;
/** Global multiplier of the baked roughness. */
uniform float roughness_mul : hint_range(0.2, 1.5) = 1.0;

/** How much the colour differs from one object to the next (0 = all alike): lighter or darker, creamier or greener. */
uniform float instance_variation : hint_range(0.0, 1.0) = 0.5;

varying vec3 local_pos;
varying vec3 local_nrm;
// Three random numbers of this object (0..1), the same on all of it.
varying vec3 inst_rnd;

void vertex() {
	local_pos = VERTEX;
	local_nrm = NORMAL;
	// Its number among the objects laid with it (stable: the scatter is deterministic).
	float seed = float(INSTANCE_ID) * 0.618 + 0.37;
	inst_rnd = fract(sin(vec3(seed, seed + 1.7, seed + 3.1) * vec3(12.9898, 78.233, 37.719)) * 43758.5453);
}

// Smooth value noise (2D), 0..1.
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = fract(sin(dot(i, vec2(127.1, 311.7))) * 43758.5453);
	float b = fract(sin(dot(i + vec2(1.0, 0.0), vec2(127.1, 311.7))) * 43758.5453);
	float c = fract(sin(dot(i + vec2(0.0, 1.0), vec2(127.1, 311.7))) * 43758.5453);
	float d = fract(sin(dot(i + vec2(1.0, 1.0), vec2(127.1, 311.7))) * 43758.5453);
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

vec3 hash33(vec3 p) {
	p = vec3(dot(p, vec3(127.1, 311.7, 74.7)), dot(p, vec3(269.5, 183.3, 246.1)), dot(p, vec3(113.5, 271.9, 124.6)));
	return fract(sin(p) * 43758.5453123);
}

void fragment() {
	vec4 base = texture(albedo_tex, UV);
	vec3 orm = texture(orm_tex, UV).rgb;
	vec3 nmap = texture(normal_tex, UV).rgb * 2.0 - 1.0;
	float dist = length(VERTEX);
	float near = 1.0 - smoothstep(detail_fade_m * 0.4, detail_fade_m, dist);
	float up = clamp(normalize(local_nrm).y, 0.0, 1.0);

	// Wind ripples, in the model's ground plane (x, z), on the gentle faces only.
	float rip = ripple_strength * near * smoothstep(ripple_min_up, ripple_min_up + 0.1, up);
	if (rip > 0.001) {
		// Crests across the wind (the model's X), turned a little and shifted per object, bent by a slow noise, and
		// fading in and out in patches: no two dunes carry the same ripples, and no regular grid.
		float ang = (inst_rnd.x - 0.5) * 0.9;
		vec2 q = local_pos.zx + inst_rnd.yz * 37.0;
		q = vec2(q.x * cos(ang) - q.y * sin(ang), q.x * sin(ang) + q.y * cos(ang));
		q += (vec2(vnoise(q * 0.21), vnoise(q * 0.21 + 19.0)) - 0.5) * 1.6;
		float scale = ripple_tile_m * (0.8 + 0.5 * inst_rnd.z);
		vec3 r = texture(ripple_normal, q / scale).rgb * 2.0 - 1.0;
		// A second reading, 1.7 times bigger, shifted and turned a few degrees, takes over in slow blotches: the
		// 4 m tile never shows twice the same, and the ripples change size from place to place.
		vec2 q2 = vec2(q.x * 0.985 - q.y * 0.174, q.x * 0.174 + q.y * 0.985) + vec2(13.7, 5.3);
		vec3 r2 = texture(ripple_normal, q2 / (scale * 1.7)).rgb * 2.0 - 1.0;
		float pick2 = smoothstep(0.4, 0.6, vnoise(q * 0.13 + 41.0));
		r = mix(r, r2, pick2);
		float patch = smoothstep(0.3, 0.6, vnoise(q * 0.09 + 5.0));
		nmap = normalize(vec3(nmap.xy + r.xy * rip * patch, nmap.z));
	}

	// Glints: some grains are tiny mirrors tilted at random; the sun's highlight picks them out.
	float rough = clamp(orm.g * roughness_mul, 0.04, 1.0);
	vec3 cell = floor(local_pos / glint_cell_m);
	float pick = hash13(cell);
	float glint = near * smoothstep(0.6, 2.5, dist) * step(1.0 - glint_density, pick);
	if (glint > 0.0) {
		vec3 t = hash33(cell + 17.0) * 2.0 - 1.0;
		nmap = normalize(mix(nmap, vec3(t.xy * glint_tilt * 2.0, 1.0), glint));
		rough = mix(rough, 0.06, glint);
	}

	// Iridescence: hue shift with the viewing angle, leaning cool (blue-green) face-on and warm (purple) grazing.
	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float graze = pow(1.0 - ndv, 1.5);
	float n = hash13(floor(local_pos * 3.0));
	float h = irid_bands * (1.0 - ndv) + 0.15 * n;
	vec3 rainbow = 0.55 + 0.45 * cos(6.28318 * (h + vec3(0.0, 0.33, 0.67)));
	vec3 lean = mix(irid_cool, irid_warm, smoothstep(0.2, 0.9, 1.0 - ndv));
	vec3 film = rainbow * lean * 1.6;
	float k = irid_strength * (0.25 + 0.75 * graze);
	vec3 col = mix(base.rgb, base.rgb * film, k);
	// One object to the next: a little lighter or darker, creamier or greener.
	vec3 lean_i = mix(vec3(1.06, 1.0, 0.9), vec3(0.88, 1.02, 1.0), inst_rnd.y);
	col *= mix(vec3(1.0), lean_i * (0.86 + 0.28 * inst_rnd.x), instance_variation);

	ALBEDO = col;
	NORMAL_MAP = nmap * 0.5 + 0.5;
	ROUGHNESS = rough;
	METALLIC = orm.b;
	AO = orm.r;
	RIM = rim_strength;
	RIM_TINT = 0.6;
}
