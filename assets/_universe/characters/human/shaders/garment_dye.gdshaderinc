// The dye of a garment (GarmentTint, the same sums as GarmentTint.dyed_colour): what is strongly blue in the cloth takes the
// dye's hue, with the cloth's own lights and folds. by: hue, share of the saturation kept, share of the brightness kept.
vec3 dye_hsv(vec3 c) {
	vec4 k = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
	vec4 p = mix(vec4(c.bg, k.wz), vec4(c.gb, k.xy), step(c.b, c.g));
	vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
	float d = q.x - min(q.w, q.y);
	return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + 1.0e-6)), d / (q.x + 1.0e-6), q.x);
}

vec3 dye_rgb(vec3 c) {
	vec3 p = abs(fract(c.xxx + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
	return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

vec3 dyed(vec3 linear, vec3 by) {
	vec3 srgb = pow(max(linear, vec3(0.0)), vec3(1.0 / 2.2));
	vec3 hsv = dye_hsv(srgb);
	float share = step(0.5, hsv.x) * step(hsv.x, 0.72) * smoothstep(0.52, 0.64, hsv.y);
	vec3 to = dye_rgb(vec3(by.x, hsv.y * by.y, min(hsv.z * by.z, 1.0)));
	return mix(linear, pow(to, vec3(2.2)), share);
}
