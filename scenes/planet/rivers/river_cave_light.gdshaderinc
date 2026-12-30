// How the day comes into a cave behind a fall (river_crag, river_grotto, river_shaft): the sun by the cave's mouth alone and through the water that
// falls before it, and the glow of that water. The cave's frame: x to the left of who walks in, y up from the threshold, z into the rock.
// Needs spray_noise and spray_time (river_rock.gdshaderinc or river_spray.gdshaderinc).

// From the camera to the frame of the cave the eye is by, and half the width and the height of its mouth (m), 0 without a cave: RiverWater, every frame.
uniform mat4 to_cave = mat4(0.0);
uniform vec2 cave_mouth = vec2(0.0);
// How far out of the threshold the water falls (m).
uniform float water_out = 5.0;
// How far in its glow comes (m), and how much of the sun's light it sends in.
uniform float day_m = 32.0;
uniform float curtain_glow = 0.54;

// The threads of the falling water at [w], metres across and up, [soft] m wide at the least: 0 thick, 1 open.
float between_threads(vec2 w, float soft) {
	float lod = 1.0 + log2(1.0 + 40.0 * soft);
	float n = textureLod(spray_noise, vec2(w.x / 6.5, w.y / 26.0 + spray_time * 0.36), lod).r * 0.6 + textureLod(spray_noise, vec2(w.x / 1.9 + 0.3, w.y / 11.0 + spray_time * 0.81), lod + 1.5).r * 0.4;
	return smoothstep(0.36, 0.66, n);
}

// How much of the sun comes in to [p], its way [l] (both in the cave's frame): the water parts it into threads of light that slide down.
float comes_in(vec3 p, vec3 l) {
	if (p.z < 0.3 || cave_mouth.x <= 0.0) {
		return 1.0;
	}
	if (l.z > -0.02) {
		return 0.0;
	}
	vec3 at_mouth = p - l * (p.z / l.z);
	float blur = 0.03 + 0.010 * p.z;
	float open = 1.0 - smoothstep(1.0 - blur, 1.0 + blur, length(vec2(at_mouth.x / cave_mouth.x, max(at_mouth.y, 0.0) / cave_mouth.y)));
	open *= smoothstep(-0.6, 0.0, at_mouth.y);
	vec3 w = p - l * ((p.z + water_out) / l.z);
	return open <= 0.0 ? 0.0 : open * mix(0.22, 1.2, between_threads(w.xy, 0.012 * (p.z + water_out)));
}

// How much of the sun is on the curtain, its way [l] in the cave's frame: from the front, or what the land round sends when it stands in the shade.
float on_curtain(vec3 l) {
	return smoothstep(-0.1, 0.4, l.y) * mix(0.3, 1.0, smoothstep(-0.10, 0.35, -l.z));
}

// What the white water sends to [p] (the cave's frame) on a face turned [n] to the outside (1: right at it), [sunlit] (on_curtain): shares of the sun's light.
// The whole curtain glows when the sun is on it, and its light shivers on the rock.
float curtain_light(vec3 p, float n, float sunlit) {
	if (cave_mouth.x <= 0.0) {
		return 0.0;
	}
	float beside = exp(-max(abs(p.x) - cave_mouth.x, 0.0) / 5.0 - max(p.y - cave_mouth.y, 0.0) / 6.0);
	float day = (0.72 * exp(-max(p.z, 0.0) / day_m) + 0.28 * exp(-max(p.z, 0.0) / (4.0 * day_m))) * smoothstep(-water_out - 0.5, 1.5 - water_out, p.z) * sunlit;
	// (The rock's three ways at once, or it would lie in stripes along the gallery.)
	vec2 q = vec2(p.x + 0.55 * p.y, p.z - 0.65 * p.y) / 11.0;
	float ripple = textureLod(spray_noise, q + vec2(0.0, spray_time * 0.11), 2.0).r * textureLod(spray_noise, q * 1.7 + vec2(0.31, -spray_time * 0.17), 2.0).r;
	return curtain_glow * day * beside * (0.45 + 0.55 * max(n, 0.0)) * mix(0.80, 1.30, smoothstep(0.16, 0.42, ripple));
}

// The same water mirrored at [p] (the cave's frame) in a wet face, [n] and [v] in view space, [sunlit] (on_curtain): shares of the sun's light.
float curtain_mirror(vec3 p, vec3 n, vec3 v, float roughness, float sunlit) {
	vec3 r = mat3(to_cave) * reflect(-v, n);
	if (cave_mouth.x <= 0.0 || r.z > -0.02 || p.z < 0.6 - water_out) {
		return 0.0;
	}
	vec3 seen = p - r * (max(p.z, 0.0) / r.z);
	float blur = 0.04 + 0.9 * roughness;
	float open = 1.0 - smoothstep(1.0 - blur, 1.0 + blur, length(vec2(seen.x / cave_mouth.x, max(seen.y, 0.0) / cave_mouth.y)));
	if (open <= 0.0) {
		return 0.0;
	}
	vec3 w = p - r * ((p.z + water_out) / r.z);
	float shine = 0.04 + (max(1.0 - roughness, 0.04) - 0.04) * pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 5.0);
	return 0.70 * curtain_glow * shine * (1.0 - roughness) * (1.0 - roughness) * open * sunlit * mix(1.0, 0.25, between_threads(w.xy, 0.02 + 0.5 * roughness * roughness * length(w - p)));
}

// The sun's glint on a wet face (GGX), times how much it faces it.
float glint(vec3 n, vec3 v, vec3 l, float roughness) {
	vec3 h = normalize(v + l);
	float nl = max(dot(n, l), 0.0), nv = max(dot(n, v), 1e-3), nh = max(dot(n, h), 0.0), lh = max(dot(l, h), 0.0);
	float a = max(roughness * roughness, 0.004), a2 = a * a, d = nh * nh * (a2 - 1.0) + 1.0;
	return min(a2 / (3.14159265 * d * d) * 0.25 / mix(nl * nv, 1.0, a) * (0.04 + 0.96 * pow(1.0 - lh, 5.0)), 40.0) * nl;
}
