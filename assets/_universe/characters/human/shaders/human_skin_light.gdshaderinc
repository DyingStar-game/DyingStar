// How skin takes a light: human_skin.gdshader's (close up) and human_skin_far.gdshader's, so that swapping them does not
// change a person's look. Needs human_lamp.gdshaderinc for the light's colour.

// Skin in the shade, over its own colour. The picture deepens the colours of what is dark (its tone curve, then its
// saturation) where a camera washes them out: a face's shade was orange. Against the lit cheek, where the skin is a third as
// light: ln(red over green) 0.46 in the creator and 0.39 under a low sun, 0.15 on 300 FFHQ faces; 0.17 and 0.18 with this.
// ALBEDO is this much of the skin's, and skin_lit() gives it back where a light falls.
const vec3 SHADE_TINT = vec3(0.84, 1.04, 1.1);
// The light (as a lamp of this energy sends it, square on) from which skin has all of its own colour.
const float SHADE_LIGHT = 1.2;

// The share of a light that comes out of the skin where it faces the lamp by facing (a cosine per channel: each may have its
// own normal): wrapped past the terminator, the red a little further. Melanin takes the scattered light: a dark skin's
// channels fall off together. softness: 1, more = softer shadow edges.
vec3 skin_scattered(vec3 facing, float melanin, float softness) {
	float spread = mix(0.35, 0.12, melanin);
	vec3 from = vec3(0.44) - vec3(0.04, 0.015, 0.0) * spread;
	return smoothstep(from / softness, vec3(1.2 * softness), facing * 0.5 + 0.5);
}

// The light that comes out of the skin (sent), in the skin's own colour where there is enough of it (SHADE_TINT).
vec3 skin_lit(vec3 sent) {
	return sent * mix(vec3(1.0), 1.0 / SHADE_TINT, smoothstep(0.0, SHADE_LIGHT, dot(sent, vec3(0.2126, 0.7152, 0.0722))));
}

// How much of a lamp the skin throws back when it is grazed, 0..1: a polished thing throws all of it, and a lamp behind the head drew a line
// one pixel wide and white along the ears and the cheek, and a white veil on the temple.
const float SKIN_EDGE = 0.3;

float skin_distribution(float n_dot_h, float alpha) {
	float a2 = alpha * alpha;
	float d = 1.0 + (a2 - 1.0) * n_dot_h * n_dot_h;
	return a2 / (PI * d * d);
}

float skin_geometry(float n_dot_l, float n_dot_v, float alpha) {
	return 0.5 / max(mix(2.0 * n_dot_l * n_dot_v, n_dot_l + n_dot_v, alpha), 1e-4);
}

// The skin's shine under a light: two GGX lobes, a sharp one over a broad one, as oily skin shows. n = the normal, v = to the
// eye, l = to the lamp, alpha = the roughness squared, level = SPECULAR.
float skin_shine(vec3 n, vec3 v, vec3 l, float alpha, float level) {
	vec3 h = normalize(v + l);
	float n_dot_l = max(dot(n, l), 0.0);
	float n_dot_v = max(dot(n, v), 0.0);
	float n_dot_h = max(dot(n, h), 0.0);
	float f0 = 0.04 * level * level * 4.0;
	float m = 1.0 - max(dot(l, h), 0.0);
	float fresnel = f0 + (clamp(50.0 * f0, 0.0, 1.0) * SKIN_EDGE - f0) * m * m * m * m * m;
	float sharp = skin_distribution(n_dot_h, alpha) * skin_geometry(n_dot_l, n_dot_v, alpha);
	float broad = skin_distribution(n_dot_h, alpha + 0.3) * skin_geometry(n_dot_l, n_dot_v, alpha + 0.3);
	return max(n_dot_l * mix(broad, sharp, 0.6) * 2.0 * fresnel, 0.0) * PI;
}
