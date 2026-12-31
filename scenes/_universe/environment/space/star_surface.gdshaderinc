// The system's star as it is, in visible light: the photosphere (limb darkening, granules, spots, faculae) and
// what surrounds it (chromosphere, prominences, corona). One file for the sky dome and for anything else that
// draws the star, so it is the same star everywhere.
//
// Nothing here is painted: the constants come from a StarProfile, worked out from the star's own figures
// (temperature, radius, mass, age). A colour is always a TEMPERATURE: what is cooler is dimmer and redder by
// Planck's law, never by a chosen tint.
//
// FRAME: directions only. The star sits 1e10 to 1e11 m away, so its centre is given as a unit vector and its size as the
// sine of its angular radius; the point of the surface under a pixel comes from the angle to the centre.

// Limb darkening, per channel: I(mu) / I(1) = 1 - u (1 - mu^a). The edge of the disc is seen at a slant, so
// higher and cooler in the gas: dimmer and redder.
uniform vec3 star_limb_u = vec3(0.678, 0.741, 0.819);
uniform vec3 star_limb_a = vec3(0.96, 1.03, 1.17);
// Planck's law per channel around the star's temperature: I(T) / I(T0) = exp(k (1 - T0 / T)).
uniform vec3 star_planck_k = vec3(4.717, 5.490, 6.806);
uniform float star_temperature_k = 4831.3;
// Mean width of a granule, in star radii.
uniform float star_granule = 0.00169;
// World to the star's own turning frame (its axis is Y).
uniform mat3 star_frame = mat3(1.0);
// The spots of the day: unit direction in the star's frame, radius (penumbra included) in star radii.
uniform vec4 star_spots[24];
uniform int star_spot_count = 0;
// The star's clock, seconds, wrapped by the sender: the granules live a few minutes.
uniform float star_clock = 0.0;

const float STAR_UMBRA_K = -1150.0;
const float STAR_PENUMBRA_K = -450.0;


vec3 star_hash(ivec3 c) {
	uvec3 v = uvec3(c) * 1664525u + uvec3(1013904223u);
	v.x += v.y * v.z;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	v ^= v >> uvec3(16u);
	v.x += v.y * v.z;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	return vec3(v) * (1.0 / 4294967295.0);
}


// Value noise, 0..1.
float star_noise(vec3 p) {
	ivec3 c = ivec3(floor(p));
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	vec4 a = vec4(star_hash(c).x, star_hash(c + ivec3(1, 0, 0)).x, star_hash(c + ivec3(0, 1, 0)).x, star_hash(c + ivec3(1, 1, 0)).x);
	vec4 b = vec4(star_hash(c + ivec3(0, 0, 1)).x, star_hash(c + ivec3(1, 0, 1)).x, star_hash(c + ivec3(0, 1, 1)).x, star_hash(c + ivec3(1, 1, 1)).x);
	vec4 m = mix(a, b, f.z);
	vec2 n = mix(m.xy, m.zw, f.y);
	return mix(n.x, n.y, f.x);
}


// Three value noises at once, 0..1 each: eight hashes instead of twenty-four.
vec3 star_noise3(vec3 p) {
	ivec3 c = ivec3(floor(p));
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	vec3 low = mix(mix(star_hash(c), star_hash(c + ivec3(1, 0, 0)), f.x),
			mix(star_hash(c + ivec3(0, 1, 0)), star_hash(c + ivec3(1, 1, 0)), f.x), f.y);
	vec3 high = mix(mix(star_hash(c + ivec3(0, 0, 1)), star_hash(c + ivec3(1, 0, 1)), f.x),
			mix(star_hash(c + ivec3(0, 1, 1)), star_hash(c + ivec3(1, 1, 1)), f.x), f.y);
	return mix(low, high, f.z);
}


// The granules' temperature against the mean, K: hot gas welling up in cells, cooler gas sinking in the lanes between.
// The cells are laid on the six faces of a cube blown up into the sphere, all of about the same size. Near an edge the
// cells of both faces are looked at, each kept to its own side: no seam, no pole, no rings.
float star_granules(vec3 n, float footprint) {
	float seen = 1.0 - smoothstep(0.35, 0.95, footprint / star_granule);
	if (seen <= 0.0) {
		return 0.0;
	}
	vec3 p = n * (1.18 / star_granule);
	// The cells' sides are never straight: the point is swayed, widely then finely.
	vec3 m = normalize(p + 0.75 * (star_noise3(p * 1.1) - 0.5) + 0.22 * (star_noise3(p * 3.7 + 5.1) - 0.5));
	int face_cells = int(round(0.7854 / star_granule));  // from the middle of a face to its edge
	float width = 0.7854 / (float(face_cells) * star_granule);
	vec4 seeds[27];  // each cell from the point, in granules, then its heat
	float d1 = 99.0;
	vec3 nearest = vec3(0.0);
	int found = 0;
	for (int axis = 0; axis < 3; axis++) {
		vec3 v = axis == 0 ? m : (axis == 1 ? m.yzx : m.zxy);
		if (abs(v.x) < 0.5) {
			continue;
		}
		vec2 slope = v.yz / v.x;
		vec2 t = atan(slope) * (float(face_cells) / 0.7854);
		if (max(abs(t.x), abs(t.y)) > float(face_cells) + 2.0) {
			continue;
		}
		// One step of each of the face's two coordinates, along the surface.
		vec3 ex = (vec3(0.0, 1.0, 0.0) - v * v.y) * (v.x * width * (1.0 + slope.x * slope.x));
		vec3 ey = (vec3(0.0, 0.0, 1.0) - v * v.z) * (v.x * width * (1.0 + slope.y * slope.y));
		ex = axis == 0 ? ex : (axis == 1 ? ex.zxy : ex.yzx);
		ey = axis == 0 ? ey : (axis == 1 ? ey.zxy : ey.yzx);
		ivec2 cell = ivec2(floor(t));
		int face = axis * 2 + (v.x > 0.0 ? 1 : 0);
		for (int k = 0; k < 9; k++) {
			ivec2 o = cell + ivec2(k % 3, k / 3) - 1;
			if (min(o.x, o.y) < -face_cells || max(o.x, o.y) >= face_cells) {
				continue;  // the next face's
			}
			vec3 h = star_hash(ivec3(o, face));
			// Each cell drifts, and swells and fades over about ten minutes.
			vec2 to = vec2(o) - t + 0.5 + 0.40 * sin(star_clock * (0.007 + 0.004 * h.zx) + 6.2832 * h.xy);
			vec3 q = ex * to.x + ey * to.y;
			seeds[found] = vec4(q, h.z);
			found++;
			float d = dot(q, q);
			if (d < d1) {
				d1 = d;
				nearest = q;
			}
		}
	}
	// Distance to the side shared with each neighbour. Two cells that drifted onto the same spot are one granule, not two
	// with a wide lane between.
	float border = 0.6;
	float heat = 0.0;
	float weights = 1.0e-6;
	for (int k = 0; k < found; k++) {
		vec3 q = seeds[k].xyz;
		vec3 apart = q - nearest;
		float gap = length(apart);
		float weight = exp(-14.0 * (dot(q, q) - d1));
		heat += seeds[k].w * weight;
		weights += weight;
		if (gap > 0.02) {
			float side = dot(0.5 * (q + nearest), apart / gap);
			border = min(border, mix(0.6, side, smoothstep(0.30, 0.55, gap)));
		}
	}
	heat /= weights;
	// The lanes are soft, narrow and dark; the gas is hottest just inside them and a little cooler in the middle.
	float up = smoothstep(0.0, 0.20, border);
	float dome = smoothstep(0.10, 0.24, border) * (1.0 - 0.45 * smoothstep(0.24, 0.60, border));
	float grain = star_noise(p * 3.3) * 0.6 + star_noise(p * 7.9) * 0.4 - 0.5;
	// Set to a mean of 0 and 97 K of spread: 8.0 % of intensity contrast, what the simulations of a star of
	// 4856 K and this gravity give (Beeck et al. 2013, K0V; the Sun has 15.7 %).
	float k = mix(-190.0, 20.0, up) + 95.0 * dome + 190.0 * (heat - 0.5) * up + 120.0 * grain * (0.4 + 0.6 * up);
	// Larger, fainter swells carry the granules in groups.
	k += 80.0 * (star_noise(p * 0.19) - 0.5);
	return (0.78 * k + 6.0) * seen;
}


// What the spots do to the temperature at n, K. [param quiet] comes back 1 away from them, 0 inside.
float star_spot_cooling(vec3 n, float footprint, out float quiet, out float active_near) {
	float cooling = 0.0;
	quiet = 1.0;
	active_near = 0.0;
	for (int i = 0; i < star_spot_count; i++) {
		vec4 spot = star_spots[i];
		vec3 off = n - spot.xyz;
		float d = length(off);
		float r = spot.w;
		active_near = max(active_near, 1.0 - smoothstep(1.0, 5.0 + 0.05 / r, d / r));
		if (d > r * 1.5 + footprint) {
			continue;
		}
		vec3 e1 = normalize(cross(spot.xyz, vec3(0.31, 0.9, 0.17)));
		vec3 e2 = cross(spot.xyz, e1);
		vec2 around = vec2(dot(off, e1), dot(off, e2)) / max(d, 1.0e-7);
		float seed = float(i) * 17.0;
		// The outline: lobes, then the ends of the filaments.
		float lobes = star_noise(vec3(around * 1.3, seed)) + 0.35 * star_noise(vec3(around * 3.1, seed + 5.0)) - 0.675;
		lobes += 0.55 * (star_noise(n * 1.7 / r + seed) - 0.5);
		float x = d / r * (1.0 + 0.45 * lobes);
		float blur = footprint / r;
		// The penumbra's filaments: a few hundred kilometres wide, bent by the field.
		float bend = 0.32 * (star_noise(n * 2.6 / r - seed) - 0.5) * x;
		around = vec2(around.x * cos(bend) - around.y * sin(bend), around.x * sin(bend) + around.y * cos(bend));
		const float THREAD = 0.00062;
		float threads = r / THREAD;
		float fine = 1.0 - smoothstep(0.25, 0.9, footprint / THREAD);
		float thread = mix(0.5, star_noise(vec3(around * threads * 0.45, x * 3.0 + seed)), fine);
		float thread2 = mix(0.5, star_noise(vec3(around * threads, x * 7.0 - seed)), fine);
		float hair = thread * 0.65 + thread2 * 0.35;
		float in_penumbra = 1.0 - smoothstep(0.88 - blur, 1.0 + blur, x + 0.34 * (hair - 0.5));
		float in_umbra = 1.0 - smoothstep(0.42 - blur, 0.47 + blur, x + 0.20 * (hair - 0.5));
		float dots = (star_noise(n / 0.0009 + seed) - 0.5) * (1.0 - smoothstep(0.25, 0.9, footprint / 0.0009));
		float penumbra = STAR_PENUMBRA_K + 640.0 * (hair - 0.5) + 90.0 * smoothstep(0.5, 1.0, x);
		float umbra = STAR_UMBRA_K + 220.0 * dots + 160.0 * smoothstep(0.15, 0.42, x);
		float here = mix(penumbra, umbra, in_umbra) * in_penumbra;
		cooling = min(cooling, here);
		quiet = min(quiet, 1.0 - in_penumbra);
	}
	return cooling;
}


// The point of the surface under a view ray: normal in the world, [param mu] the cosine it is seen under.
// [param sin_angle] sine of the angle between the ray and the star's centre, [param toward] the unit vector from
// the centre's direction to the ray's, square to it; [param sin_radius] sine of the disc's angular radius.
vec3 star_normal(vec3 to_centre, vec3 toward, float sin_angle, float sin_radius, out float mu) {
	float s = min(sin_angle / sin_radius, 1.0);  // sine of the angle between the normal and the ray
	mu = sqrt(max(1.0 - s * s, 0.0));
	float at_centre = asin(s) - asin(min(sin_angle, 1.0));
	return -to_centre * cos(at_centre) + toward * sin(at_centre);
}


// Radiance of the photosphere against the mean of the whole disc, per channel (multiply by the star's colour and
// its mean radiance). [param footprint] what a pixel covers on the surface, in star radii, seen face on.
vec3 star_photosphere(vec3 normal, float mu, float footprint) {
	vec3 limb = 1.0 - star_limb_u * (1.0 - pow(vec3(max(mu, 1.0e-3)), star_limb_a));
	limb /= 1.0 - star_limb_u * star_limb_a / (star_limb_a + 2.0);
	vec3 n = star_frame * normal;
	float slant = footprint / max(mu, 0.08);
	float quiet;
	float active_near;
	float warmth = star_spot_cooling(n, footprint, quiet, active_near);
	warmth += star_granules(n, slant) * mix(0.08, 1.0, quiet) * smoothstep(0.0, 0.5, mu + 0.15);
	// Faculae: the bright net round the active regions, seen where the gas is looked at from the side.
	if (active_near > 0.0 && mu < 0.85) {
		float net = abs(star_noise(n * 70.0) - 0.5) + abs(star_noise(n * 160.0 + 9.0) - 0.5);
		// Strings of small bright points between the granules, broken here and there, not lines.
		net += 0.9 * smoothstep(0.55, 0.30, star_noise(n * 230.0)) + 0.25 * (star_noise(n * 390.0 + 3.0) - 0.5);
		float points = mix(smoothstep(0.42, 0.80, star_noise(n * 620.0)), 0.3, smoothstep(0.0006, 0.0016, slant));
		warmth += 420.0 * active_near * quiet * (1.0 - mu) * smoothstep(0.34, 0.02, net) * points;
	}
	float t = star_temperature_k + warmth;
	return limb * exp(star_planck_k * (1.0 - star_temperature_k / t));
}


// What glows round the disc, against the mean radiance of the disc: the corona (starlight scattered by its
// electrons: the star's own colour) and [param line] the hydrogen's red (chromosphere, prominences), a light of its own.
// About a millionth of the disc: seen only when something hides it. [param x] distance to the centre in star radii.
float star_corona(float x, vec3 toward, out vec3 line) {
	line = vec3(0.0);
	vec3 t = star_frame * toward;
	float latitude = abs(t.y);
	// Baumbach's measured fall-off (Allen, Astrophysical Quantities).
	float glow = 1.0e-6 * (2.565 * pow(x, -17.0) + 1.425 * pow(x, -7.0) + 0.0532 * pow(x, -2.5));
	float rays = star_noise(t * 3.1 + 4.0) * 0.6 + star_noise(t * 9.0 + vec3(0.0, 0.0, log(x))) * 0.3 + star_noise(t * 31.0) * 0.1;
	glow *= mix(1.0, 0.25 + 2.6 * rays * rays * mix(1.5, 0.7, latitude), smoothstep(1.0, 1.5, x));
	float h = x - 1.0;
	if (h < 0.16) {
		const vec3 HYDROGEN = vec3(1.0, 0.16, 0.30);
		float spicules = 0.0035 * (0.6 + 0.8 * star_noise(t * 160.0));
		line += HYDROGEN * 1.0e-4 * exp(-h / spicules);
		// Prominences: gas held over the active latitudes, in arches and curtains.
		float where = smoothstep(0.62, 0.80, star_noise(t * 5.0 + 11.0)) * (1.0 - smoothstep(0.6, 0.85, latitude));
		if (where > 0.0) {
			float tall = 0.03 + 0.10 * star_noise(t * 7.0 + 3.0);
			vec3 q = t * 26.0 + vec3(0.0, 0.0, h * 34.0);
			q += 1.8 * vec3(star_noise(q * 0.6), star_noise(q * 0.6 + 8.0), star_noise(q * 0.6 + 21.0));
			float strands = 1.0 - smoothstep(0.02, 0.20, abs(star_noise(q) - 0.5));
			strands *= 0.6 + 0.8 * star_noise(q * 3.0);
			line += HYDROGEN * 2.5e-5 * where * strands * (1.0 - smoothstep(tall * 0.5, tall, h));
		}
	}
	return glow;
}
