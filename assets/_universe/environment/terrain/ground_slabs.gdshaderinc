// The ground's slabs (Nova "ground/slab_*"): the top of a rock plateau in flat slabs fixed to the planet, drawn from a
// position of the planet's model frame wrapped every SLAB_WRAP metres (the terrain's tri_pos; a fine mesh lying on that
// ground passes the same position, so its slabs carry on the terrain's: ShoreCliffShape's rim, shore_cliff.gdshader,
// and the lid of the shore wall, shore_wall.gdshader).
// The slabs are photographed rock, the same matter as the shore cliff's wall.
// - Drawn in a plane: the model frame's axis closest to the ground's up picks it (a cube face), so a slab, its joints
//   and its rock are flat images laid from above (no blend of three projections). Cells and noises are worked out in
//   that plane (2D: a third of the 3D lattice's work). Where the up turns from one axis to the next (lines of the cube's
//   edges on the globe) the slabs restart: a seam, rare, left as it is.
// - Matter: dm_rock_scans.png (its normal, light and occlusion) from above at two scales, ~2.7 m (the smooth scan,
//   cracks and grain underfoot) and ~16 m (the fractured scan, broad light and dark), each slab reading its own piece
//   of the scan (no repetition from one slab to the next).
// - Hues: the profile's tints are the rock's (rose, its second material green, its third ochre, and a bordeaux drawn
//   from the rose), at SLAB_ALBEDO: one dominant hue per slab, close to its neighbours' (broad stretches of 100 to
//   500 m lean the whole field one way), marbled inside towards another hue.
// - Crisp white veins (1 to 3 cm, a branching network near the eye, a coarser sparse one further), dark narrow joints
//   with chipped rims, each slab tilted a little and bevelled into its joints.
// - Levels of detail: the fine scan within 300 m, the broad one within 2 000 m; past 900 m no joints, past 2 500 m no
//   cells (the stretches' hue only).
// Everything is a function of the position alone: the same slab, the same hue on the terrain and on the fine mesh.

const float SLAB_WRAP = 8192.0;
// The rock's own albedo under the profile's tint.
const float SLAB_ALBEDO = 1.0;

uniform sampler2DArray slab_rock : filter_linear_mipmap_anisotropic, repeat_enable;

float slab_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// A tiling scale snapped to the seamless 1/SLAB_WRAP grid.
float slab_snap(float raw) {
	return max(round(raw * SLAB_WRAP), 1.0) / SLAB_WRAP;
}

// Value noise of the plane, of period `period` cells.
float slab_noise(vec2 x, float period) {
	vec2 i = floor(x);
	vec2 f = x - i;
	f = f * f * (3.0 - 2.0 * f);
	float n00 = slab_hash(mod(i, period));
	float n10 = slab_hash(mod(i + vec2(1.0, 0.0), period));
	float n01 = slab_hash(mod(i + vec2(0.0, 1.0), period));
	float n11 = slab_hash(mod(i + vec2(1.0, 1.0), period));
	return mix(mix(n00, n10, f.x), mix(n01, n11, f.x), f.y);
}

// The noise of the plane position at about `size` metres (snapped to the wrap), in [0, 1].
float slab_n(vec2 q, float size) {
	float s = slab_snap(1.0 / size);
	return slab_noise(q * s, SLAB_WRAP * s);
}

// The plane the slabs are drawn in: the model axis closest to `up` (a cube face); ta, tb its two others (m per m).
void slab_plane(vec3 up, out vec3 ta, out vec3 tb) {
	vec3 u = abs(up);
	if (u.x >= u.y && u.x >= u.z) {
		ta = vec3(0.0, 0.0, 1.0); tb = vec3(0.0, 1.0, 0.0);
	} else if (u.y >= u.z) {
		ta = vec3(1.0, 0.0, 0.0); tb = vec3(0.0, 0.0, 1.0);
	} else {
		ta = vec3(1.0, 0.0, 0.0); tb = vec3(0.0, 1.0, 0.0);
	}
	// Right-handed seen from above: the scans' relief lit from the side it was shot.
	if (dot(cross(ta, tb), up) < 0.0) tb = -tb;
}

// A Voronoi of cells about `cell` metres wide in the plane (the wrap holds a whole number of them): the distance (m) to
// the nearest joint (along the line between the two nearest seeds) in .x, the cell's own number in [0, 1[ in .y, and in
// edge_dir the direction (unit, plane) towards that joint. edges false: the cell's number only (.x = 1e9).
vec2 slab_cells(vec2 q, float cell, bool edges, out vec2 edge_dir) {
	float n = max(round(SLAB_WRAP / cell), 1.0);
	cell = SLAB_WRAP / n;
	vec2 x = q / cell, i = floor(x), f = x - i;
	vec2 best_r = vec2(0.0), best_g = vec2(0.0);
	float d1 = 1e9;
	vec2 seeds[9];
	for (int a = -1; a <= 1; a++) {
		for (int b = -1; b <= 1; b++) {
			vec2 g = vec2(float(a), float(b));
			vec2 k = mod(i + g, n);
			vec2 r = g + vec2(slab_hash(k), slab_hash(k + 71.3)) * 0.85 + 0.075 - f;
			seeds[a * 3 + b + 4] = r;
			float d = dot(r, r);
			if (d < d1) { d1 = d; best_r = r; best_g = k; }
		}
	}
	edge_dir = vec2(0.0);
	float edge = 1e9;
	if (edges) {
		for (int j = 0; j < 9; j++) {
			vec2 dr = seeds[j] - best_r;
			if (dot(dr, dr) > 1e-6) {
				vec2 nd = normalize(dr);
				float e = dot(0.5 * (best_r + seeds[j]), nd);
				if (e < edge) { edge = e; edge_dir = nd; }
			}
		}
		// A seed at |r| puts its joint at (|r| - |best_r|) / 2 at the nearest: the cells two away, 1.075 at least from the
		// cell's rim, are worked out only where one of them could still come closer (one point in ten or so).
		vec2 rim = min(f, 1.0 - f);
		float lb = sqrt(d1);
		if (2.0 * edge + lb > 1.075 + min(rim.x, rim.y)) {
			for (int a = -2; a <= 2; a++) {
				for (int b = -2; b <= 2; b++) {
					if (max(abs(a), abs(b)) < 2 || abs(a) + abs(b) > 3) continue;
					vec2 g = vec2(float(a), float(b));
					vec2 k = mod(i + g, n);
					vec2 r = g + vec2(slab_hash(k), slab_hash(k + 71.3)) * 0.85 + 0.075 - f;
					vec2 nd = normalize(r - best_r);
					float e = dot(0.5 * (best_r + r), nd);
					if (e < edge) { edge = e; edge_dir = nd; }
				}
			}
		}
		edge *= cell;
	}
	return vec2(edge, slab_hash(best_g + 5.1));
}

vec3 slab_grey(vec3 c, float keep) {
	return mix(vec3(dot(c, vec3(0.333))), c, keep);
}

// The photographed rock at plane position q (m), `tile` metres a repeat, shifted by `shift` (a slab's own piece) and
// turned a quarter if `turn`: (light, occlusion); its relief's bend (plane) added to dn.
vec2 slab_scan(vec2 q, vec2 qdx, vec2 qdy, float tile, float layer, vec2 shift, bool turn, float relief, inout vec2 dn) {
	float s = slab_snap(1.0 / tile);
	vec2 uv = q * s, gx = qdx * s, gy = qdy * s;
	if (turn) { uv = vec2(uv.y, -uv.x); gx = vec2(gx.y, -gx.x); gy = vec2(gy.y, -gy.x); }
	// fract keeps the coordinates small (float precision); the gradients are given, so no seam in the mipmaps.
	vec4 t = textureGrad(slab_rock, vec3(fract(uv + shift), layer), gx, gy);
	vec2 b = (t.rg - 0.5) * 2.0 * relief;
	dn += turn ? vec2(-b.y, b.x) : b;
	return vec2(4.0 * t.b * t.b, t.a);
}

// A vein: the contour line `level` of the noise at about `size` metres, `hw` metres wide on each side (its slope
// measured by finite differences); thinner than a pixel it fades rather than flickers.
float slab_vein(vec2 qv, float size, float level, float hw, float pix) {
	float n = slab_n(qv, size);
	vec2 g = vec2(slab_n(qv + vec2(0.04, 0.0), size) - n, slab_n(qv + vec2(0.0, 0.04), size) - n) / 0.04;
	float d = abs(n - level) / max(length(g), 1e-4);
	return (1.0 - smoothstep(hw - pix, hw + pix, d)) * clamp(2.0 * hw / pix, 0.0, 1.0);
}

// The colour of the slabs at position sl_p (model frame, wrapped); sl_up: the ground's smooth up (model frame);
// sl_dx, sl_dy: sl_p's screen derivatives (taken in uniform flow). prm: the slab size (m), the joints' width (m), the
// veins' amount, the gloss; c0: the ground's tint (rose), c1 and c2: its second and third materials' tints (green,
// ochre); sl_dist: the distance to the eye (m); sl_pix: the size of a pixel there (m). sl_joint: how much of a joint is
// there (0 to 1); sl_bump: the normal's bend (model frame) to add to the ground's.
vec3 ground_slab(vec3 sl_p, vec3 sl_up, vec3 sl_dx, vec3 sl_dy, vec4 sl_prm, vec3 c0, vec3 c1, vec3 c2, float sl_dist,
		float sl_pix, out float sl_joint, out vec3 sl_bump) {
	sl_joint = 0.0;
	sl_bump = vec3(0.0);
	vec3 ta, tb;
	slab_plane(sl_up, ta, tb);
	vec2 q = vec2(dot(sl_p, ta), dot(sl_p, tb));
	vec2 qdx = vec2(dot(sl_dx, ta), dot(sl_dx, tb)), qdy = vec2(dot(sl_dy, ta), dot(sl_dy, tb));
	c0 *= SLAB_ALBEDO; c1 *= SLAB_ALBEDO; c2 *= SLAB_ALBEDO;
	vec3 c3 = c0 * vec3(0.80, 0.62, 0.68);   // bordeaux
	// Broad stretches (100 to 500 m): the ground leans green, bordeaux or ochre over whole fields of slabs.
	float st1 = slab_n(q, 330.0) * 0.7 + slab_n(q + 17.0, 140.0) * 0.3;
	float st2 = slab_n(q + vec2(19.0, 7.0), 210.0);
	vec3 stretch = mix(c0, c1, smoothstep(0.47, 0.37, st1));
	stretch = mix(stretch, c3, smoothstep(0.60, 0.70, st1));
	stretch = mix(stretch, c2, smoothstep(0.60, 0.70, st2) * 0.9);
	if (sl_dist > 2500.0) {
		return stretch * (0.92 + 0.16 * slab_n(q + 3.0, 47.0));
	}
	vec2 w = vec2(0.0), pw = q;
	if (sl_dist < 1500.0) {
		// Outlines warped: a few metres over ~9 m, a few decimetres over ~2 m near the eye.
		w = vec2(slab_n(q, 9.0), slab_n(q + vec2(37.0, 11.0), 9.0)) - 0.5;
		pw += w * 0.8;
		if (sl_dist < 200.0) {
			pw += (vec2(slab_n(q, 1.9), slab_n(q + vec2(7.0, 3.0), 1.9)) - 0.5) * 0.25;
		}
	}
	bool edges = sl_dist < 900.0;
	float big_m = sl_prm.x * 1.3;
	vec2 big_dir;
	vec2 big = slab_cells(pw, big_m, edges, big_dir);
	float hb = big.y;
	// Most large cells broken again: ~50 % into pieces of a third of their size, ~20 % into pieces of a seventh.
	float cut = fract(hb * 13.7);
	float d_sub = 1e9, h_sub = 0.5;
	vec2 sub_dir = vec2(0.0);
	if (cut > 0.3 && edges) {
		vec2 sub = slab_cells(pw + vec2(11.0, 3.0), big_m * (cut > 0.8 ? 0.17 : 0.38), true, sub_dir);
		d_sub = sub.x;
		h_sub = sub.y;
	}

	// The hue: each slab one dominant hue drawn from the four, pulled towards the stretch's (neighbours stay close).
	float pick = fract(hb * 3.71 + 0.13);
	vec3 own = pick < 0.34 ? c0 : (pick < 0.56 ? c3 : (pick < 0.86 ? c1 : c2));
	// Near, each slab shows its own hue; from afar the stretches lead (no speckle of single slabs seen from the air).
	vec3 hue = mix(stretch, own, mix(0.7, 0.18, smoothstep(60.0, 600.0, sl_dist)));
	hue *= 0.92 + 0.16 * fract(hb * 7.31);
	// Each piece of a broken slab a little lighter or darker, a little warmer or cooler.
	hue *= (0.9 + 0.2 * h_sub) * mix(vec3(1.0), vec3(1.04, 0.98, 0.95), fract(h_sub * 5.7) - 0.5);
	// Each slab tilted a little its own way: lit or shaded as a whole.
	float hs2 = fract(hb * 31.7 + h_sub * 5.1);
	sl_bump += (vec3(fract(hs2 * 17.3), fract(hs2 * 41.9), fract(hs2 * 73.1)) - 0.5) * 0.12;
	// Marbled inside: veils of another hue in soft, warped bands.
	if (sl_dist < 1500.0) {
		float mk = 1.0 - smoothstep(900.0, 1500.0, sl_dist);
		float m1 = slab_n(pw * vec2(1.0, 1.7) + 7.0 * w + 13.0 * hb, 5.0);
		vec3 other = (pick < 0.56) ? c1 : c0;
		hue = mix(hue, mix(hue, other, 0.75), 0.6 * smoothstep(0.48, 0.8, m1) * mk);
	}
	// The photographed rock: the broad fractured scan, then the smooth one underfoot; each slab its own piece of it.
	vec2 dn = vec2(0.0);
	float lum = 1.0, ao = 1.0;
	float far_k = 1.0 - smoothstep(1000.0, 2000.0, sl_dist);
	vec2 shift = vec2(fract(hb * 5.3), fract(hb * 9.7));
	if (far_k > 0.0) {
		vec2 r = slab_scan(q, qdx, qdy, 16.0, 0.0, shift, hb > 0.5, 0.55 * far_k, dn);
		lum = mix(1.0, r.x, 0.6 * far_k);
		ao = mix(1.0, r.y, 0.3 * far_k);
	}
	float near_k = 1.0 - smoothstep(150.0, 300.0, sl_dist);
	if (near_k > 0.0) {
		vec2 r = slab_scan(q, qdx, qdy, 2.7, 2.0, shift + vec2(fract(h_sub * 3.3), fract(h_sub * 7.1)), fract(hb * 3.1) > 0.5,
				0.6 * near_k, dn);
		lum *= mix(1.0, r.x, 0.9 * near_k);
		ao *= mix(1.0, r.y, 0.45 * near_k);
	}
	hue *= clamp(lum, 0.7, 1.6) * max(ao, 0.75);
	sl_bump += ta * dn.x + tb * dn.y;

	// Crisp white veins crossing slabs: the contour lines of three noises, their width in metres (the noise's own slope
	// measured, so a vein keeps its 1 to 3 cm whatever the noise does), a coarse sparse network, a finer one near the eye
	// and hair veins at arm's length.
	if (sl_prm.z > 0.0 && sl_dist < 900.0) {
		vec2 qv = q + w * 2.0;
		float sparse = smoothstep(0.3, 0.55, slab_n(q + vec2(1.0, 5.0), 40.0));
		float vein = slab_vein(qv * vec2(1.0, 0.7) + vec2(3.0, 7.0), 11.0, 0.5, 0.014, sl_pix) * mix(0.4, 1.0, sparse);
		if (sl_dist < 150.0) {
			float k3 = (1.0 - smoothstep(75.0, 150.0, sl_dist)) * smoothstep(0.1, 0.3, slab_n(q + vec2(6.0, 2.0), 23.0));
			vein = max(vein, k3 * slab_vein(qv * vec2(0.8, 1.2) + vec2(5.0, 1.0), 5.0, 0.5, 0.009, sl_pix));
		}
		if (sl_dist < 40.0) {
			float k2 = (1.0 - smoothstep(20.0, 40.0, sl_dist)) * smoothstep(0.35, 0.6, slab_n(q + vec2(4.0, 8.0), 7.0));
			vein = max(vein, 0.8 * k2 * slab_vein(qv + vec2(9.0, 2.0), 2.3, 0.5, 0.005, sl_pix));
		}
		vein *= 1.0 - smoothstep(400.0, 900.0, sl_dist);
		hue = mix(hue, vec3(1.0, 0.98, 0.96) * clamp(lum, 0.92, 1.08), min(1.0, 1.6 * sl_prm.z) * vein);
	}
	if (!edges) {
		return hue;
	}
	// The joints: narrow, their width wandering, wider where a small chip broke off; the pieces' joints finer.
	float jw = 0.5 * sl_prm.y * (0.55 + 0.9 * slab_n(q, 1.7));
	float chip = sl_dist < 300.0 ? smoothstep(0.64, 0.72, slab_n(q + vec2(3.0, 1.0), 0.8)) : 0.0;
	float jwc = jw * (1.0 + 2.2 * chip);
	float j_big = 1.0 - smoothstep(jwc - sl_pix, jwc + sl_pix, big.x);
	float jws = 0.5 * jw;
	float j_sub = (1.0 - smoothstep(jws - sl_pix, jws + sl_pix, d_sub)) * clamp(2.0 * jws / sl_pix, 0.3, 1.0);
	// A joint narrower than a pixel fades into a thin dark line rather than a flicker.
	j_big *= clamp(2.0 * jw / sl_pix, 0.3, 1.0);
	// The chipped rim of a joint: paler, broken rock just beside it.
	float spall = chip * (1.0 - smoothstep(jwc, jwc + 0.18, big.x)) * (1.0 - j_big);
	hue = mix(hue, slab_grey(hue, 0.6) * 1.25, 0.6 * spall);
	// Each slab's edge bevelled down into its joint (the normal leans towards it), lit or shaded by the sun's side.
	if (sl_dist < 300.0) {
		float bk = 1.0 - smoothstep(200.0, 300.0, sl_dist);
		float bev = (1.0 - smoothstep(jwc, jwc + 0.12 + 0.2 * chip, big.x)) * (1.0 - j_big);
		float bes = (1.0 - smoothstep(jws, jws + 0.08, d_sub)) * (1.0 - j_sub);
		vec2 bd = big_dir * 0.6 * bev + sub_dir * 0.25 * bes;
		sl_bump += (ta * bd.x + tb * bd.y) * bk;
	}
	sl_joint = max(j_big, 0.7 * j_sub);
	return hue * mix(1.0, 0.16, sl_joint);
}
