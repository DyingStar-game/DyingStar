// What the plants near (foliage.gdshader) and their postcards (foliage_card.gdshader) share: the light of the forest.
// The jungle's day, set every frame by FoliageField: the sunlight that reaches the crowns (colour x energy x height of the
// sun), of which the leaves pass some on to what stands under them.
uniform vec3 day_light = vec3(1.0);
// How much of it lives on under the canopy, bounced from leaf to leaf (the engine lights a shaded leaf by the sky alone).
uniform float under_light : hint_range(0.0, 1.0) = 0.48;
// The air under the canopy: damp, lit by what the leaves let through. How much of it hides what stands how far (m).
uniform vec3 mist_color : source_color = vec3(0.52, 0.66, 0.56);
uniform float mist_m = 95.0;
uniform float mist_most : hint_range(0.0, 1.0) = 0.52;
// The plants' own light (veins, bulbs, gills): by day, and how much more once the sun is down.
uniform float glow_day = 1.1;
uniform float glow_night = 5.0;

// A plant's whole number (foliage_cull.glsl): x its fade (under 0: coming in), y its number 0..1, z its species.
vec3 foliage_bits(float custom) {
	uint b = floatBitsToUint(custom);
	float fade = float(b & 255u) / 255.0;
	return vec3((b & 256u) != 0u ? -fade : fade, float((b >> 9u) & 255u) / 255.0, float((b >> 17u) & 15u));
}

// What of a plant is drawn: x 0 whole, 1 what fell of a broken trunk, 2 the stump, 3 a piece of the far carpet a crash went through;
// y where the trunk is broken (m, in the plant's own frame).
vec2 foliage_part(float custom) {
	uint b = floatBitsToUint(custom);
	float k = float((b >> 23u) & 63u) / 63.0;
	return vec2(float((b >> 21u) & 3u), k * k * 70.0);
}

// The crashes near the eye (NovaScars), for the far carpet: each segment's ends from the eye, in the world's axes (w: how far along
// the scar), and x, y how long ago the wreck passed them, z half its width, w the scar's number (under 0: it grows again).
uniform int scar_n = 0;
uniform vec4 scar_a[128];
uniform vec4 scar_b[128];
uniform vec4 scar_c[128];
uniform vec3 scar_up = vec3(0.0, 1.0, 0.0);

// Whether a point of the far carpet, d from the eye in the world's axes, stood where a wreck passed.
bool foliage_scarred(vec3 d) {
	for (int i = 0; i < scar_n; i++) {
		vec3 ab = scar_b[i].xyz - scar_a[i].xyz;
		vec3 ap = d - scar_a[i].xyz;
		ab -= scar_up * dot(ab, scar_up);
		ap -= scar_up * dot(ap, scar_up);
		float t = clamp(dot(ap, ab) / max(dot(ab, ab), 0.001), 0.0, 1.0);
		float along = mix(scar_a[i].w, scar_b[i].w, t);
		float wide = scar_c[i].z * (0.95 + 0.16 * sin(along * 0.21 + scar_c[i].w) + 0.10 * sin(along * 0.53 + scar_c[i].w * 1.7));
		if (mix(scar_c[i].x, scar_c[i].y, t) > 1.0 && length(ap - ab * t) < wide) {
			return true;
		}
	}
	return false;
}

uniform vec3 wind = vec3(1.0, 0.0, 0.3);   // where it blows to (m/s, the field's frame)

// A storm's wind bends a tree far past what a breeze does, and shakes it: how far a point goes downwind (x, m), and how much it sinks
// (y, m). [high] its height over the foot (m): a trunk bends more and more upwards, and the giants' are the stiffest; [own] the tree's
// number, [at] where the tree stands (foliage_ground's axes): the gusts run through the forest with the wind.
vec2 foliage_gale(float speed, float high, float own, vec2 at, vec2 to) {
	float hard = smoothstep(14.0, 60.0, speed);
	if (hard <= 0.0) {
		return vec2(0.0);
	}
	float along = dot(at, to);
	float gust = 0.74 + 0.20 * sin(along / 19.0 - TIME * 1.5) + 0.10 * sin(along / 7.0 - TIME * 2.6 + own * 6.0)
			+ 0.07 * sin(TIME * 5.1 + own * 60.0);
	float y = 30.0 * (1.0 - exp(-high / 30.0));
	float off = 0.62 * hard * gust * (0.8 + 0.4 * own) * y * y / (y + 14.0);
	return vec2(off, -0.5 * off * off / max(high, 0.5));
}

// How far a broken trunk has gone down, 0 standing .. 1 lying ([axis] the plant's own up, in the world): it comes out of the wind's
// hold and loses its leaves as it goes, not all at once.
uniform mat3 to_ground = mat3(1.0);
float foliage_down(vec3 axis) {
	return smoothstep(0.03, 0.80, 1.0 - dot(normalize(axis), vec3(to_ground[0].y, to_ground[1].y, to_ground[2].y)));
}

// Any number for a cell, without a pattern.
float foliage_any(vec2 cell) {
	return fract(sin(dot(cell, vec2(127.1, 311.7))) * 43758.5453);
}

float foliage_noise(vec2 px) {
	return fract(52.9829189 * fract(dot(px, vec2(0.06711056, 0.00583715))));
}

uniform vec2 fade_turn = vec2(0.0);  // moves the fades' grain from one frame to the next (px), when the picture is averaged over time

// A plant fading from one level to the next (custom data x): the level that goes keeps the pixels under its share, the
// one that comes the others -- together they always make one whole plant.
bool foliage_faded(float fade, vec2 px) {
	float n = foliage_noise(px);
	return fade >= 0.0 ? n > fade : n <= 1.0 + fade;
}

// The light under the leaves on a surface of colour col, that sees so much sky (0..1), ao its own hollows. It has a shape: more
// from above, some from where the sun stands, a little back from the ground, and what a leaf lets through (thru) when it is
// seen from beneath. n, up and sun: in view space.
uniform vec3 sun_to = vec3(0.3, 0.9, 0.3);  // towards the sun, in the world

vec3 foliage_under(vec3 col, float sky, float ao, vec3 n, vec3 up, vec3 to_sun, float thru) {
	float h = dot(n, up) * 0.5 + 0.5;
	float s = dot(n, to_sun) * 0.5 + 0.5;
	vec3 light = vec3(0.84, 1.0, 0.70) * h * h * 1.35 + vec3(1.0, 0.95, 0.70) * s * s * 0.65 + vec3(0.62, 0.55, 0.38) * (1.0 - h) * 0.28;
	light += thru * vec3(0.80, 1.0, 0.22) * (1.0 - h) * 1.0;
	return col * day_light * under_light * (0.40 + 0.60 * sky) * ao * light;
}

// The share of the undergrowth's mist before a point: so many metres away, at that height over its plant's foot (m).
float foliage_mist(float metres, float height) {
	return mist_most * (1.0 - exp(-max(metres - 6.0, 0.0) / mist_m)) * (1.0 - smoothstep(5.0, 34.0, height));
}

// Lit by the sun: golden when one looks its way, cool with it in the back. to_eye and to_sun: in one space.
vec3 foliage_mist_light(vec3 to_eye, vec3 to_sun) {
	float c = max(0.5 - 0.5 * dot(to_eye, to_sun), 0.0);
	return day_light * (mist_color * 0.10 + vec3(1.0, 0.76, 0.40) * (0.03 * c + 0.24 * pow(c, 9.0)));
}

// The openings of the canopy (foliage_gaps.png, r: what they let through, g: noise), laid flat at the crowns' height; the sun
// throws them down along its rays. All in the ground's own frame, that FoliageField keeps: east, up from the ground, north, the
// eye's place in it, the ground's slope there.
uniform sampler2D gaps : filter_linear_mipmap, repeat_enable;
uniform vec3 eye_ground = vec3(0.0, 1000.0, 0.0);
uniform vec2 ground_slope = vec2(0.0);
// From there to the openings' own pattern, metres east and north on the planet: where the frame's x goes (xy), where its z goes (zw).
uniform vec4 gaps_axes = vec4(1.0, 0.0, 0.0, 1.0);
uniform vec2 gaps_shift = vec2(0.0);
uniform vec3 sun_ground = vec3(0.3, 0.9, 0.3);
uniform float canopy_m = 30.0;

// A place given from the eye, in to_ground's axes: y is its height over the ground.
vec3 foliage_ground(vec3 d) {
	return vec3(eye_ground.x + d.x, eye_ground.y + d.y - dot(ground_slope, d.xz), eye_ground.z + d.z);
}

float foliage_gap(vec3 p, float soft) {
	vec2 q = p.xz + sun_ground.xz / max(sun_ground.y, 0.12) * (canopy_m - p.y);
	q = gaps_axes.xy * q.x + gaps_axes.zw * q.y + gaps_shift;
	// The leaves move: the openings breathe a little. And some parts of the forest are more closed than others.
	q += vec2(sin(TIME * 0.55 + q.y * 0.21), cos(TIME * 0.43 + q.x * 0.19)) * 0.10;
	float open_ = smoothstep(0.34, 0.62, textureLod(gaps, q / 210.0, 2.0).g);
	return textureLod(gaps, q / 48.0, soft).r * open_ * (1.0 - smoothstep(0.55 * canopy_m, 0.95 * canopy_m, p.y));
}

// Banks of mist over the forest, kilometres long, that drift: how much of a point they hide, so many metres away; more in the
// hollows between the crowns (sky: how much of it the point sees).
uniform float bank_most : hint_range(0.0, 1.0) = 0.42;
vec3 foliage_bank_light(vec3 to_eye, vec3 to_sun) {
	float c = max(0.5 - 0.5 * dot(to_eye, to_sun), 0.0);
	vec3 day = mix(day_light, vec3(dot(day_light, vec3(0.35, 0.55, 0.10))), 0.8);  // white mist: the sky lights it too
	return day * (vec3(0.235, 0.255, 0.26) + vec3(1.0, 0.72, 0.38) * (0.08 * c + 0.40 * pow(c, 9.0)));
}

float foliage_bank(vec3 d, float metres, float sky) {
	vec2 q = eye_ground.xz + d.xz;
	float b = textureLod(gaps, q / 2900.0 + TIME * vec2(0.0011, 0.0004), 0.0).g * 0.72 + textureLod(gaps, q / 610.0 + TIME * vec2(0.0031, 0.0012), 1.0).g * 0.28;
	return bank_most * smoothstep(0.47, 0.78, b) * (1.0 - exp(-metres / 750.0)) * (1.0 - 0.80 * sky * sky);
}

// What a leaf of colour col lets through: yellower than what it sends back. As the engine's BACKLIGHT, that it multiplies by col.
vec3 foliage_through(vec3 col, float thru) {
	float l = dot(col, vec3(0.35, 0.55, 0.10));
	return thru * min(mix(col, l * vec3(1.55, 1.25, 0.16), 0.65) / max(col, vec3(0.004)), vec3(6.0));
}

// The light of the leaves, for the plants and their postcards: a soft lamp-lit surface, the light that comes through a leaf (from
// all round, and most of all straight on when the sun stands behind it), and a gloss. leaf: the share of the sun that reaches the
// point (beyond the shadow map's end), how much a leaf seen against the sun shines, its gloss (the engine does not tell light() of SPECULAR).
varying vec3 leaf;

vec3 foliage_glow(vec3 tint, float mask) {
	float day = clamp(dot(day_light, vec3(0.333)), 0.0, 1.0);
	return tint * mask * mix(glow_night, glow_day, day);
}

// The leaves as the eye sees a tropical forest: a deep olive green, not the flat bright one of the photographs.
uniform float green_kept : hint_range(0.0, 1.0) = 0.84;
uniform vec3 green_tone = vec3(0.92, 0.78, 0.72);
vec3 foliage_grade(vec3 c) {
	return max(mix(vec3(dot(c, vec3(0.30, 0.59, 0.11))), c, green_kept), vec3(0.0)) * green_tone;
}

// Seen from afar, where no shadow map reaches, a crown shades its own side away from the sun: how much of the sun is left there.
float foliage_side(vec3 n, vec3 to_sun) {
	return mix(0.30, 1.12, smoothstep(-0.05, 0.62, dot(n, to_sun)));
}

// Every plant its own hue: rnd from its place, t from the leaf (vertex colour a).
vec3 foliage_hue(vec3 c, float rnd, float t) {
	float w = (rnd - 0.5) * 1.15 + (t - 0.5) * 0.6;
	return foliage_grade(c) * (1.0 + vec3(0.30, 0.06, -0.22) * w) * (0.88 + 0.24 * fract(rnd * 7.31));
}

// The trees' season (teintes.png, for a folder that has one): a row a species, a column a tree by its own number, the colour its
// leaves have turned to, and how far (a). So one oak is green, the next one gold; and each leaf a little ahead or behind (t).
uniform sampler2D season : source_color, filter_linear, repeat_disable, hint_default_transparent;
const float SEASON = 10.0;  // teintes.png holds the colour over SEASON times the leaves' own light (the workshop's teintes.py)

// col: the colour foliage_hue gave the leaf, raw: the one it is painted in. Only what is green turns: no bark, no lichen.
vec3 foliage_turned(vec3 col, vec3 raw, float rnd, float species, float t) {
	vec4 s = textureLod(season, vec2(clamp(rnd + (t - 0.5) * 0.07, 0.004, 0.996), (species + 0.5) / 16.0), 0.0);
	float green = smoothstep(1.04, 1.26, raw.g / max(raw.r, 1e-3));
	return mix(col, s.rgb * dot(col, vec3(0.30, 0.59, 0.11)) * SEASON, s.a * green);
}

// A sliver of a triangle can have no normal at all: the one pixel it makes would be no number, and the glow would spread it into
// a white ball. It takes another then.
vec3 foliage_sound(vec3 n, vec3 other) {
	return any(isnan(n)) || any(isinf(n)) || dot(n, n) < 0.25 ? other : n;
}

// The sun on a crown seen from afar, where no shadow map reaches: the lower it stands, the higher the point must be.
float foliage_lit(float sky, vec3 up, vec3 to_sun) {
	float low = 1.0 - clamp(dot(up, to_sun) * 1.5, 0.0, 1.0);
	return 1.35 * mix(1.0, smoothstep(0.15, 0.95, sky), 0.35 + 0.60 * low);
}
