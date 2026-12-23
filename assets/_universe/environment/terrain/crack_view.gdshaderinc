// The canals of a corundum plateau as the eye sees them down their walls, on the chunks too coarse to carve them: the eye's
// ray followed into the network's own section (a box crack_width_m wide, crack_depth_m deep) down to the wall or the floor
// it meets, so the rock drawn there is the one the carved chunk shows from the same place when it comes. Included by
// terrain_biome.gdshaderinc after crack_edge_m. Everything is in the body's frame, in metres.

// The share of the canals' width from which a chunk's pitch is too coarse to carve them (ArideDesertCorundumPlateauTerrain.CARVE_PITCH).
const float CRACK_CARVE_PITCH = 0.35;
// What stands on the canals' brow (the plateau's blocks) and shades them too.
const float CRACK_BROW_M = 25.0;

// Metres past the canals' wall at p (under 0 in a canal).
float crack_past(vec3 p) {
	vec3 n;
	return crack_edge_m(normalize(p), crack_finest_m, n) - crack_width_m * 0.5;
}

// How much of the sun comes to a point of a canal, fall metres under its brow, p being right above it on the plateau.
float crack_sunlit(vec3 p, vec3 up, vec3 sun, float fall, float soft) {
	float e = dot(sun, up);
	if (e <= 0.0) {
		return 1.0;  // night: there is no sun to take off
	}
	vec3 way = (sun - up * e) * ((fall + CRACK_BROW_M) / max(e, 0.02));
	float reach = length(way);
	way *= min(1.0, 500.0 / max(reach, 1.0));
	float past = crack_past(p + way);
	if (reach > 160.0) {
		past = max(past, crack_past(p + way * 0.5));
	}
	return 1.0 - smoothstep(-soft, soft, past);
}

// Does a wall of normal n look at the sun: one that turns its back is in its own shade, however little the sun is behind it.
float crack_faces(vec3 n, vec3 sun) {
	return smoothstep(-0.06, 0.04, dot(n, sun));
}

// What the eye's ray (unit, away from it) meets past p, a point of the plateau's ground, drop metres under it on a skirt.
// dx, dy: p's screen derivatives. Returns how much of the pixel is a canal; past: metres past its wall; hit: the way from p
// to the place met; fall: its depth under the brow; into: metres from the wall on the floor, 0 on a wall; wall_n: the wall's normal.
float crack_view(vec3 p, vec3 up, vec3 ray, float drop, vec3 dx, vec3 dy, out float past, out vec3 hit, out float fall,
		out float into, out vec3 wall_n) {
	float half_w = crack_width_m * 0.5;
	vec3 n;
	float d = crack_edge_m(normalize(p), crack_finest_m, n);
	n = normalize(n - up * dot(n, up) + vec3(1e-6));
	past = d - half_w;
	hit = vec3(0.0);
	fall = 0.0;
	into = 0.0;
	wall_n = n;
	float soft = max(abs(dot(dx, n)) + abs(dot(dy, n)), 1.0);
	float cover = 1.0 - smoothstep(-0.5 * soft, 0.5 * soft, past);
	if (cover <= 0.0) {
		return 0.0;
	}
	float down = -dot(ray, up);
	vec3 way = (ray + up * down) / max(down, 0.03);
	float deep = max(crack_depth_m - drop, 1.0);
	// The canal straight from here on.
	float rate = dot(way, n);
	float t = max((half_w + (rate > 0.0 ? d : -d)) / max(abs(rate), 1e-4), 0.0);
	bool on_wall = t < deep;
	wall_n = rate > 0.0 ? -n : n;
	t = min(t, deep);
	into = on_wall ? 0.0 : max(half_w - abs(rate * deep - d), 0.0);
	if (soft < 16.0 && past < 0.0) {
		// Wide enough on screen to see it turn: along the network itself.
		float reach = length(way) * deep;
		float a = 0.0, fa = past, b = min(deep, 700.0 / max(length(way), 1e-3)), fb = crack_past(p + way * b);
		if (reach > 110.0) {
			float fm = crack_past(p + way * b * 0.5);
			if (fm > 0.0) {
				b *= 0.5;
				fb = fm;
			} else if (fb > 0.0) {
				a = b * 0.5;
				fa = fm;
			}
		}
		on_wall = fb > 0.0;
		if (on_wall) {
			for (int k = 0; k < 2; k++) {
				float c = mix(a, b, clamp(-fa / max(fb - fa, 1e-3), 0.05, 0.95));
				float fc = crack_past(p + way * c);
				if (fc > 0.0) {
					b = c;
					fb = fc;
				} else {
					a = c;
					fa = fc;
				}
			}
			t = mix(a, b, clamp(-fa / max(fb - fa, 1e-3), 0.0, 1.0));
			into = 0.0;
			// The way the wall faces there, its bays and spurs included.
			vec3 at = p + way * t, side = cross(up, n);
			const float STEP_M = 16.0;
			float f0 = crack_past(at);
			vec3 g = n * (crack_past(at + n * STEP_M) - f0) + side * (crack_past(at + side * STEP_M) - f0);
			if (dot(g, g) > 9.0) {
				wall_n = -normalize(g);
			}
		} else {
			t = deep;
			into = max(-fb, 0.0);
		}
	}
	fall = t + drop;
	hit = way * t - up * fall;
	return cover;
}

// How far the colour of the rock is on the way to its dark tint in a canal (RockImpurity: richer along the walls, where the
// fluids ran, and with the depth). down: 0 at the brow, 1 at the floor. The carved chunks' vertices say the same.
float crack_richness(float down) {
	return mix(0.55, 0.88, down);
}
