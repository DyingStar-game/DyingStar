shader_type spatial;
// The grass (GrassField): each blade is a ribbon bent along a curve, from two texels grass_grow.glsl wrote this very frame (its last texel is the eye). An
// instance is sixteen blades; VERTEX is not a place but x the side (-1..1), y how far up the blade (0..1), z which of the
// sixteen. An ear's and a flower's parts have a place of their own (CUSTOM0, in the blade's frame at the top of its stem).
// From some metres on a blade is not alone: others stand round it, where the blades that sank with the distance were (CUSTOM0.x).
render_mode cull_disabled, depth_draw_opaque;

uniform sampler2D blades : filter_nearest, repeat_disable;
uniform int first = 0;           // the list's first blade
uniform vec3 east = vec3(1.0, 0.0, 0.0);   // the ground's frame, in the field's
uniform vec3 up = vec3(0.0, 1.0, 0.0);
uniform vec3 north = vec3(0.0, 0.0, 1.0);
uniform float far_m = 260.0;     // how far the grass goes
uniform float thick = 3.2;       // how much of the light the meadow stops from top to foot
uniform vec3 sun_way = vec3(0.0, 1.0, 0.0);  // towards the sun
uniform bool caster = false;     // drawn for its shadow alone
uniform float cell_share = 0.004; // half a cell's side, for a metre of distance
// By species (GrassField.SPECIES_MAX):
uniform vec4 root_color[16];     // a: the grass's height (m)
uniform vec4 tip_color[16];      // a: how much light a blade lets through
uniform vec4 dry_color[16];      // a: gloss
uniform vec4 head_color[16];
uniform vec4 flower_color[16];   // a: how far apart the blades that stand round one are (1: as the blades that sank; less where these sink farther away)
uniform vec4 far_color[16];      // the meadow's from afar, as grass_floor.gdshaderinc paints the ground with it

varying flat vec4 own;       // random, dry, tuft's hue, what it is (0 blade, 1 ear, 2 flower; 3 a burnt blade: its hue is how hot it is)
varying flat float sort;
varying vec3 at;             // x side, y up the blade, z how deep in the meadow (0 foot, 1 top)
varying vec3 bow;            // the normal of the rounded blade, before its side is known
varying flat float off;      // metres from the eye
varying float bloom;         // this part is an ear's or a flower's
varying vec3 field_up;
varying vec4 leaf;           // the sun left there, how much a blade lets through, how dry, gloss

void vertex() {
	int i = first + INSTANCE_ID * 16 + int(VERTEX.z + 0.5);
	ivec2 px = ivec2((i & 1023) * 2, i >> 10);
	vec4 a = texelFetch(blades, px, 0);
	vec4 b = texelFetch(blades, px + ivec2(1, 0), 0);
	vec2 hw = unpackHalf2x16(floatBitsToUint(a.w));
	float high = hw.x;
	vec3 eye = texelFetch(blades, textureSize(blades, 0) - ivec2(1), 0).xyz;  // the camera, in the field's frame
	off = distance(eye, a.xyz);
	uint card = uint(b.w + 0.5);
	own = vec4(float(card & 255u) / 255.0, float((card >> 8u) & 63u) / 63.0, float((card >> 20u) & 15u) / 15.0, float((card >> 18u) & 3u));
	sort = float((card >> 14u) & 15u);
	float t = VERTEX.y;
	float side = VERTEX.x;
	float mate = CUSTOM0.w < 0.1 ? CUSTOM0.x : 0.0;
	if (mate > 0.5) {  // one of those round it: it has grown when the blade's cell is wide enough to need it
		float turn_m = own.x * 40.0 + mate * 2.4;
		float wide_m = off * cell_share * (0.55 + 0.9 * fract(own.x * 13.7 + mate * 0.37)) * flower_color[int(sort + 0.5)].a;
		float grown = smoothstep(mate * mate * 7.0, mate * mate * 14.0, off);
		a.xyz += (east * cos(turn_m) + north * sin(turn_m)) * wide_m - up * wide_m * 0.12;
		b.xy += vec2(sin(turn_m * 1.7), cos(turn_m * 2.3)) * 0.22;
		b.z += mate * 1.9;
		high *= (0.72 + 0.4 * fract(own.x * 5.3 + mate * 0.61)) * grown;
		hw.y *= mix(0.25, 1.0, grown);
		own.x = fract(own.x + mate * 0.31);
	}
	float lean = length(b.xy);
	vec3 to = lean > 1e-4 ? (east * b.x + north * b.y) / lean : east;
	// The curve: straight up from the ground, then over: a quadratic whose end leans, its middle less.
	float s1 = sin(lean * 0.42), c1 = cos(lean * 0.42);
	vec3 p1 = (up * c1 + to * s1) * high * 0.52;
	vec3 p2 = (up * cos(lean) + to * sin(lean)) * high * (0.98 - 0.06 * lean);
	p2 += p1 * 0.10 * lean;
	vec3 p = 2.0 * t * (1.0 - t) * p1 + t * t * p2;
	vec3 along = normalize((1.0 - t) * p1 + t * (p2 - p1));
	vec3 flat_way = east * cos(b.z) + north * sin(b.z);
	vec3 across = normalize(cross(along, flat_way) + vec3(1e-5));
	vec3 face = cross(across, along);
	vec3 to_eye = normalize(eye - a.xyz - p);
	// A blade seen by its edge turns a little: it never thins to nothing (Ghost of Tsushima's trick).
	float edge = abs(dot(face, to_eye));
	vec3 broad = normalize(cross(along, to_eye) + vec3(1e-5));
	broad *= dot(broad, across) < 0.0 ? -1.0 : 1.0;
	float turn = max(1.0 - smoothstep(0.0, 0.42, edge), smoothstep(6.0, 26.0, off));
	across = normalize(mix(across, broad, turn * 0.92));
	face = normalize(cross(across, along));
	// Its outline: a little narrower at the foot, a long point.
	float shape = mix(0.72, 1.0, smoothstep(0.0, 0.22, t)) * (1.0 - smoothstep(0.45, 1.0, t) * smoothstep(0.30, 1.0, t));
	bloom = 0.0;
	float w = hw.y * 0.5;
	float broadth = w * shape;
	if (own.w > 0.5 && own.w < 2.5) {
		broadth = w * (0.75 - 0.35 * t);  // a stem
		if (CUSTOM0.w < 0.1 && own.w < 1.5) {  // from afar: the ear is the stem's end, swollen
			bloom = smoothstep(0.70, 0.76, t);
			broadth = mix(broadth, max(w, 0.017 * (1.0 - smoothstep(0.78, 1.0, t) * 0.8)), bloom);
		} else if (CUSTOM0.w < 0.1) {
			bloom = smoothstep(0.90, 0.94, t);
			broadth = mix(broadth, max(w * 1.2, 0.010), bloom);
		}
	}
	vec3 at_p = p + across * side * broadth;
	if (CUSTOM0.w > 0.5) {  // an ear's grain, a flower's petal: laid round the stem, sized by the plant
		bloom = 1.0;
		float size = own.w < 1.5 ? 0.22 + 0.10 * high : 0.011 + 0.008 * own.x;
		at_p = p + (across * CUSTOM0.x + along * CUSTOM0.y + face * CUSTOM0.z) * size;
	}
	if (caster) {  // a little behind: a blade throws no shadow on itself
		at_p -= sun_way * 0.03;
	}
	VERTEX = high > 0.0 ? a.xyz + at_p : a.xyz;
	// Rounded across; far away a blade is a pixel: it is lit as the meadow, not as itself.
	NORMAL = normalize(mix(face, up * 0.8 + face * 0.55, smoothstep(5.0, 45.0, off) * 0.85));
	bow = across;
	int k = int(sort + 0.5);
	at = vec3(side, t, clamp(dot(at_p, up) / max(root_color[k].a, 0.05), 0.0, 1.25));
	field_up = up;
}

void fragment() {
	int k = int(sort + 0.5);
	float t = at.y;
	float deep = clamp(mix(at.z, 0.35 + 0.65 * t, smoothstep(18.0, 90.0, off)), 0.0, 1.0);  // far away its own height is all one sees
	float near = 1.0 - smoothstep(5.0, 30.0, off);
	vec3 col = mix(root_color[k].rgb, tip_color[k].rgb, smoothstep(0.0, 0.85, t));
	// Dry blades, and dry tips on the green ones.
	float dry = clamp(own.y * 1.5 - 0.25 + smoothstep(0.80 - 0.45 * own.y, 1.05, t) * 0.6, 0.0, 1.0);
	col = mix(col, dry_color[k].rgb * mix(0.72, 1.0, t), dry);
	// Each blade its hue, each tuft its own.
	float hue = (own.x - 0.5) * 0.7 * mix(0.45, 1.0, near) + (own.z - 0.5) * 0.8;
	col *= (1.0 + vec3(0.20, 0.03, -0.18) * hue) * (0.88 + 0.24 * fract(own.x * 7.31));
	// The vein and the fibres, close by.
	float fibre = 0.5 + 0.5 * cos(at.x * 15.0);
	col *= mix(1.0, 0.90 + 0.14 * fibre, near);
	col *= mix(1.0, 1.16 - 0.30 * smoothstep(0.0, 0.30, abs(at.x)), near * (1.0 - bloom));
	vec3 head = own.w < 1.5 ? head_color[k].rgb * (0.82 + 0.36 * own.x) : flower_color[k].rgb * (0.85 + 0.3 * own.x);
	col = mix(col, head, bloom);

	vec3 n = normalize(NORMAL);
	vec3 side = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(bow, 0.0)).xyz);
	n = normalize((dot(n, VIEW) < 0.0 ? -n : n) + side * at.x * 0.55 * near);
	vec3 above = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(field_up, 0.0)).xyz);
	n = normalize(n + above * 0.35);
	// Far away a blade is a few pixels: it takes the meadow's own colour and light, those of the ground beyond, and only its foot
	// is darker. The last blades then melt into it.
	float melt = smoothstep(22.0, 110.0, off);
	col = mix(col, far_color[k].rgb * (0.62 + 0.62 * t) * (0.80 + 0.40 * fract(own.x * 7.31)) * (1.0 + vec3(0.20, 0.0, -0.18) * (own.z - 0.5)), melt);
	n = normalize(mix(n, above, melt));
	if (own.w > 2.5) {  // burnt by a wreck's fire (crash_fire.gdshaderinc)
		col = mix(vec3(0.022, 0.019, 0.017), vec3(0.13, 0.12, 0.11), own.x * own.x * 0.6);
		EMISSION = mix(vec3(1.0, 0.16, 0.02), vec3(1.0, 0.55, 0.16), t) * own.z * own.z * (0.5 + t) * 1.5;
	}
	NORMAL = n;
	ALBEDO = col;
	ROUGHNESS = mix(0.62, 0.50, near) + 0.12 * own.x;
	SPECULAR = dry_color[k].a * mix(0.45, 1.0, near) * (1.0 - 0.6 * dry) * (1.0 - bloom);
	// What the meadow keeps for itself: the sky is seen less and less towards the foot, the sun comes through a longer and longer way.
	AO = mix(mix(0.30, 1.0, smoothstep(0.0, 0.95, deep)), 0.95, melt);
	AO_LIGHT_AFFECT = 0.0;
	leaf = vec4(exp(-thick * (1.0 - deep) * (0.35 + 0.65 * (1.0 - deep)) / max(dot(field_up, sun_way) * 2.0, 0.6) * 0.42), tip_color[k].a * mix(0.55, 1.0, t) * (1.0 - 0.35 * bloom), dry, SPECULAR);
	leaf.x = mix(leaf.x, 0.84, melt);
	leaf.y = mix(leaf.y, tip_color[k].a * 0.8, melt);
	BACKLIGHT = vec3(0.0);
}

void light() {
	float nl = dot(NORMAL, LIGHT);
	float sunny = LIGHT_IS_DIRECTIONAL ? leaf.x : mix(1.0, leaf.x, 0.5);
	vec3 come = LIGHT_COLOR * ATTENUATION * sunny;
	// Wrapped a little: the blades light one another.
	float front = max((nl + 0.25) / 1.25, 0.0);
	DIFFUSE_LIGHT += come * front * 0.85 / PI;
	// Through the blade: yellower than what it sends back, and most of all when one looks into the sun.
	float ahead = pow(clamp(-dot(VIEW, normalize(LIGHT + NORMAL * 0.25)), 0.0, 1.0), 4.0);
	vec3 through = mix(vec3(1.25, 1.12, 0.32), vec3(1.15, 1.0, 0.70), leaf.z);
	DIFFUSE_LIGHT += come * through * leaf.y * (max(-nl, 0.0) * 0.9 + 0.30 + 2.2 * ahead) / PI;
	if (leaf.w > 0.0) {
		vec3 h = normalize(LIGHT + VIEW);
		float nh = max(dot(NORMAL, h), 0.0);
		float a = ROUGHNESS * ROUGHNESS;
		float d = nh * nh * (a * a - 1.0) + 1.0;
		float f0 = 0.16 * leaf.w * leaf.w;
		float f = f0 + (1.0 - f0) * pow(1.0 - max(dot(h, LIGHT), 0.0), 5.0);
		SPECULAR_LIGHT += come * max(nl, 0.0) * f * a * a / (PI * d * d) * 0.6;
	}
}
