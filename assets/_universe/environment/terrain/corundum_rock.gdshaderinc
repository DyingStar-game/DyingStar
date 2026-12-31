// The rock of a corundum plateau (Nova "ground/corundum*"): the great blocks standing on it (PlateauBlocks), the walls of
// its canals (CanalWalls), the dusty ground between and below, drawn from a position fixed to the planet. Included by
// terrain_biome.gdshaderinc after ground_slabs.gdshaderinc (its noises, cells and photographed rock) and shore_wall_scan.
// Its colours are the ground's own (the vertex colour the rock's impurities give it): only its matter is made here.
// - A block's back: clouds of light and dark, planes of cleavage seen under the polish (read deeper along the eye's ray,
//   so they slide under it), a fine net of pale veins, cracks healed with pale dust.
// - Walls: pillars over the whole height (cells of the horizontal plane), pale at the brow, deep below, dusty at the foot.
// - Ground: dust and grit.

// Value noise of the plane with its slope: (value, d/dx, d/dy per metre), at about `size` metres.
vec3 cor_n(vec2 q, float size) {
	float s = slab_snap(1.0 / size);
	float period = SLAB_WRAP * s;
	vec2 x = q * s;
	vec2 i = floor(x);
	vec2 f = x - i;
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	vec2 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
	float a = slab_hash(mod(i, period));
	float b = slab_hash(mod(i + vec2(1.0, 0.0), period));
	float c = slab_hash(mod(i + vec2(0.0, 1.0), period));
	float d = slab_hash(mod(i + vec2(1.0, 1.0), period));
	float k = a - b - c + d;
	return vec3(a + (b - a) * u.x + (c - a) * u.y + k * u.x * u.y,
			du * vec2(b - a + k * u.y, c - a + k * u.x) * s);
}

// How much of the day comes through a wall of this rock (of the sun's light on it).
const float COR_GLOW = 0.16;

// What CUSTOM0.w tells of a point (PlanetChunk, CanalWalls, PlateauBlocks): metres to the nearest canal wall on the terrain
// (over 0 between the blocks, 190 at most, under 0 in the canal; on the flat wall 0 at the rim and -0.05 at the foot); from here on:
const float COR_BARE = 1500.0;    // the plateau where no block stands (a town's ground, a massif's foot)
const float COR_PAINT = 3900.0;   // a chunk too coarse for the blocks: they are painted
const float COR_BLOCK = 4900.0;   // a block: 5000 + metres to its edge on the back, 7000 + share of the height above, wall
// (7010 + it above a canal, whose wall it goes on)
// and on a canal's wall with its relief, -2 at the rim to -3 at the foot;
const float COR_HEAP = -900.0;  // the heap at the foot of a canal's wall: -1000 - metres to the wall
const float COR_CRYSTAL = 10900.0;  // the side of a mountain's crystal (DmCrystalNative): 11000 + share of the height above, 12000 + it
// for a lesser one, whose pillars are finer; its end is a block's back. 13000 + how steep: the broken ground they stand in.

// Of the whole cliff over a canal's floor, the share the great blocks make above the rim.
const float COR_ABOVE = 0.16;

const vec3 COR_DUST = vec3(0.41, 0.335, 0.275);
// In a canal nearly all of the dust is the walls' own rock, ground down: its floor has their colour.
const float COR_BED = 0.88;

// A line `hw` metres wide on each side at distance d (m), never flickering: thinner than a pixel, it fades.
float cor_line(float d, float hw, float pix) {
	return (1.0 - smoothstep(hw - 0.5 * pix, hw + 0.75 * pix, d)) * clamp(2.0 * hw / pix, 0.0, 1.0);
}

// The blocks of the plateau (PlateauBlocksNative: the same cells, the same bend, the same fissures): metres inside the
// block's edge (under 0 in the fissure), its number, and the way to that edge.
vec2 cor_block(vec2 q, out vec2 e) {
	vec2 w = (vec2(cor_n(q, 310.0).x, cor_n(q + 77.0, 310.0).x) - 0.5) * 72.0
			+ (vec2(cor_n(q, 47.0).x, cor_n(q + 77.0, 47.0).x) - 0.5) * 8.0;
	vec2 c = slab_cells(q + w, 182.0, true, e);
	return vec2(c.x - 0.12 - 0.55 * smoothstep(0.35, 0.70, cor_n(q + 31.0, 90.0).x), c.y);
}

// The back of a block. h: q read on the bare sphere, where the blocks are laid (the mesh's joints). light, deep: the rock's two shades.
// edge_m: metres to the block's edge.
void cor_back(vec2 q, vec2 h, vec2 qdx, vec2 qdy, vec2 ray, float edge_m, vec3 light, vec3 deep, vec3 prm, float dist, float pix,
		out vec3 alb, out vec2 dn, out float rough) {
	vec3 w1 = cor_n(q, 29.0), w2 = cor_n(q + 41.0, 29.0);
	vec2 qw = q + (vec2(w1.x, w2.x) - 0.5) * 6.0;
	vec3 b1 = cor_n(qw, 58.0), b2 = cor_n(qw + 23.0, 15.0), b3 = cor_n(q + 5.0, 170.0);
	float t = 0.56 + (b1.x - 0.5) * 0.60 + (b2.x - 0.5) * 0.30 + (b3.x - 0.5) * 0.55;
	dn = -(b1.yz * 4.0 + b2.yz * 2.0 + w1.yz * 1.6);
	float lum = 1.0, ao = 1.0, net = 0.0, seam = 0.0, fleck = 0.0, shine = 0.5;
	if (dist < 2600.0) {
		float mid = 1.0 - smoothstep(1500.0, 2600.0, dist);
		// Broken crystal: at each size the rock parts into straight-edged pieces, each cut into facets (one per edge: the
		// way to it is the facet's lean), dark in the depth of a piece, light where its fractures let the day in.
		vec2 e1, e2, e3;
		vec2 c1 = slab_cells(qw - ray * 1.6, 17.0, dist < 1200.0, e1);
		float k1 = mid * (1.0 - smoothstep(800.0, 1200.0, dist));
		float f1 = fract(dot(e1, vec2(3.17, 5.71)) + c1.y * 11.3);
		t += ((f1 - 0.5) * 0.36 + (c1.y - 0.5) * 0.30) * mid * prm.z;
		t += (0.12 - 0.26 * smoothstep(0.0, 6.0, c1.x)) * k1 * prm.z;
		dn += e1 * (0.40 * f1 - 0.12) * k1 + (vec2(fract(c1.y * 17.3), fract(c1.y * 41.9)) - 0.5) * 0.16 * mid;
		seam = 0.8 * cor_line(c1.x, 0.10, pix) * k1 * smoothstep(0.25, 0.75, fract(c1.y * 5.3 + f1));
		if (dist < 700.0) {
			float k = 1.0 - smoothstep(380.0, 700.0, dist);
			// The small pieces are long, each great one its own way: shards, not cobbles.
			float a = 6.2832 * c1.y;
			vec2 along = vec2(cos(a), sin(a));
			vec2 q2 = q - ray * 0.6;
			q2 = vec2(dot(q2, along), 1.4 * dot(q2, vec2(-along.y, along.x)));
			vec2 c2 = slab_cells(q2, 6.4, true, e2);
			e2 = along * e2.x + vec2(-along.y, along.x) * e2.y;
			float f2 = fract(dot(e2, vec2(3.17, 5.71)) + c2.y * 11.3);
			t += ((f2 - 0.5) * 0.34 + (c2.y - 0.5) * 0.22 + 0.10 - 0.22 * smoothstep(0.0, 2.0, c2.x)) * k * prm.z;
			dn += e2 * (0.42 * f2 - 0.12) * k;
			shine = mix(shine, f2, k);
			seam = max(seam, 0.75 * cor_line(c2.x, 0.045, pix) * k * smoothstep(0.35, 0.8, fract(c2.y * 7.7 + f2)));
			if (dist < 230.0) {
				float n = 1.0 - smoothstep(120.0, 230.0, dist);
				vec2 c3 = slab_cells(q2 * 1.3 - ray * 0.2 + 37.0, 1.9, true, e3);
				e3 = along * e3.x + vec2(-along.y, along.x) * e3.y;
				float f3 = fract(dot(e3, vec2(3.17, 5.71)) + c3.y * 11.3);
				t += ((f3 - 0.5) * 0.24 + (c3.y - 0.5) * 0.14) * n * prm.z;
				dn += e3 * (0.34 * f3 - 0.10) * n;
				shine = mix(shine, f3, 0.6 * n);
				seam = max(seam, 0.55 * cor_line(c3.x, 0.014, pix) * n * smoothstep(0.4, 0.8, fract(c3.y * 3.1 + f3)));
			}
			// A few pale veins, and flecks of clear crystal.
			vec3 v1 = cor_n(q + 47.0, 11.0);
			net = 0.8 * cor_line(abs(v1.x - 0.5) / max(length(v1.yz), 1e-3), 0.05, pix) * k * smoothstep(0.45, 0.65, w2.x);
			fleck = smoothstep(0.74, 0.86, cor_n(q + 19.0, 0.9).x) * k * (1.0 - smoothstep(0.25, 0.6, pix));
		}
		// The photographed rock, each great piece from its own place in it and turned its own way: no fibre, no repeat.
		vec2 r = slab_scan(q, qdx, qdy, 9.0, 2.0, vec2(fract(c1.y * 23.1), fract(c1.y * 57.7)), fract(c1.y * 91.3) > 0.5, 0.40 * mid, dn);
		lum = mix(1.0, r.x, 0.55 * mid);
		ao = mix(1.0, r.y, 0.55 * mid);
		float close = 1.0 - smoothstep(60.0, 200.0, dist);
		if (close > 0.0) {
			vec2 r2 = slab_scan(q, qdx, qdy, 2.7, 2.0, vec2(fract(c1.y * 37.1), fract(c1.y * 71.7)), false, 0.30 * close, dn);
			lum *= mix(1.0, r2.x, 0.45 * close);
			ao *= mix(1.0, r2.y, 0.45 * close);
		}
	}
	t = clamp(t, 0.0, 1.0);
	alb = mix(deep, light, t * t * (3.0 - 2.0 * t));
	alb = mix(alb, light * 1.35, (0.45 * seam + 0.16 * fleck) * prm.z);
	alb = mix(alb, mix(light * 1.4, COR_DUST * 1.4, 0.35), 0.45 * prm.y * net);
	alb *= clamp(lum, 0.55, 1.5) * ao;
	// The cracks between the swellings of the back (PlateauBlocksNative.Top): open, pale dust along them.
	float dust = 0.0;
	if (dist < 2500.0) {
		vec2 e;
		vec2 jq = h + (vec2(cor_n(h + 13.0, 26.0).x, cor_n(h + 57.0, 26.0).x) - 0.5) * 17.0;
		vec3 k3 = cor_n(q + 7.0, 2.1);
		float j = slab_cells(jq, 64.0, true, e).x + (k3.x - 0.5) * 0.9 + (cor_n(q + 3.0, 0.6).x - 0.5) * 0.25;
		float far_k = 1.0 - smoothstep(1500.0, 2500.0, dist);
		float gap = cor_line(max(j, 0.0), 0.05 + 0.30 * k3.x * k3.x, pix) * far_k;
		float open = mix(0.25, 1.0, smoothstep(0.34, 0.58, cor_n(q + 71.0, 43.0).x));
		gap *= open;
		dust = cor_line(max(j, 0.0), 0.10 + 0.34 * k3.x * k3.x, pix) * far_k * open;
		alb = mix(alb, mix(COR_DUST * 1.15, light, 0.35), 0.5 * prm.y * dust);
		alb *= 1.0 - 0.72 * gap;
		dn += e * 0.35 * (1.0 - smoothstep(0.0, 1.6, j)) * step(dist, 900.0);
	}
	// Worn pale towards the edge.
	alb = mix(alb, light * 1.18, 0.45 * (1.0 - smoothstep(0.0, 9.0, edge_m + (b2.x - 0.5) * 8.0)));
	float veil = smoothstep(0.62, 0.34, b1.x * 0.6 + w2.x * 0.4);
	alb = mix(alb, COR_DUST, 0.08 * veil);
	alb = max(mix(vec3(dot(alb, vec3(0.2126, 0.7152, 0.0722))), alb, 1.12), vec3(0.0));  // clear, not chalky
	// Raw rock: dull as a whole, a facet here and there still clean enough to catch the sun.
	rough = 0.65 - 0.16 * prm.x - 0.34 * prm.x * smoothstep(0.66, 0.95, shine) - 0.12 * fleck + 0.10 * veil + 0.10 * (1.0 - ao);
	// From afar the relief is finer than a pixel: its glints spread instead of sparkling.
	rough += 0.12 * smoothstep(250.0, 2000.0, dist);
	rough = clamp(mix(rough, 0.85, 0.8 * max(dust, 0.6 * net)), 0.30, 0.95);
}

// A wall. h: the horizontal place of its point, the same all the way down; alt: the altitude (m); down: 0 at the brow, 1 at
// the foot; size: the pillars' (1 a canal's); shaped: the mesh carries them; joint: how deep in one the mesh says, or how far
// closed the ones drawn here are (0: open).
void cor_wall(vec3 p, vec2 h, float alt, float down, float size, bool shaped, float joint, vec3 n, vec3 up, vec3 ta, vec3 tb,
		vec3 dx, vec3 dy, vec3 light, vec3 deep, vec3 prm, float dist, float pix, out vec3 alb, out vec3 bend,
		out float rough) {
	bend = vec3(0.0);
	h *= size;
	float a = alt * size;
	float px = pix * size;
	h += (vec2(cor_n(vec2(a, h.x * 0.2), 41.0).x, cor_n(vec2(a + 91.0, h.y * 0.2), 41.0).x) - 0.5) * 1.6;
	vec2 dir_b, dir_s = vec2(0.0);
	vec2 big = slab_cells(h, 38.0, dist < 6000.0, dir_b);
	float turn = fract(big.y * 57.3) - 0.5;
	float cut_m = 38.0 + 46.0 * big.y;
	float cv = a / cut_m + 7.0 * big.y + dot(h, vec2(0.030, 0.022)) * turn + 0.12 * cor_n(h, 9.0).x;
	float piece = slab_hash(vec2(floor(cv), floor(big.y * 977.0)));
	float near_s = 1.0 - smoothstep(900.0, 1800.0, dist * size);
	vec2 small = vec2(1e9, 0.5);
	if (near_s > 0.0) {
		small = slab_cells(h + 13.0 + 31.0 * piece + a * vec2(turn, fract(piece * 7.7) - 0.5) * 0.24, 10.5, true, dir_s);
	}
	float groove = 0.0;
	if (!shaped) {
		bend += (ta * (fract(big.y * 17.3) - 0.5) + tb * (fract(big.y * 41.9) - 0.5)) * 0.42;
		bend += up * 0.55 * (1.0 - smoothstep(0.0, 0.045, down));
		bend += (ta * dir_b.x + tb * dir_b.y) * 0.95 * (1.0 - smoothstep(0.0, 2.6, big.x));
		bend += (ta * (fract(small.y * 17.3) - 0.5) + tb * (fract(small.y * 41.9) - 0.5)) * 0.26 * near_s;
		bend += (ta * dir_s.x + tb * dir_s.y) * 0.5 * near_s * (1.0 - smoothstep(0.0, 0.9, small.x));
		bend += up * (piece - 0.5) * 0.22;
		groove = max(cor_line(big.x, 0.34, px), 0.55 * near_s * cor_line(small.x, 0.10, px));
		groove = max(groove, 0.5 * cor_line(min(fract(cv), 1.0 - fract(cv)) * cut_m, 0.16, px)) * (1.0 - joint);
	} else {
		groove = 0.75 * joint;  // the mesh has it all
	}
	// Clouds of light and dark run down the wall across the pillars, planes of cleavage inside.
	float streak = cor_n(h + a * (vec2(0.05, 0.03) + 0.5 * turn), 26.0).x * 0.55 + cor_n(h + a * vec2(0.22, 0.16), 9.0).x * 0.45;
	float t = 0.40 + (streak - 0.5) * 1.0 + (big.y - 0.5) * 0.35 + (small.y - 0.5) * 0.25 + (piece - 0.5) * 0.36
			+ (cor_n(vec2(a * 1.3, h.x + h.y), 58.0).x - 0.5) * 0.45;  // stretches of the cliff, so its stripes do not run on
	float glow = 0.0, shine = 0.5;
	if (dist < 700.0) {
		float k = 1.0 - smoothstep(350.0, 700.0, dist);
		vec2 e;
		vec2 f = slab_cells(vec2(h.x + 0.7 * h.y, a * 0.8 + 0.25 * h.y) + (streak - 0.5) * 14.0, 9.0, true, e);
		t += (f.y - 0.5) * 0.10 * k * prm.z;
		glow = cor_line(f.x, 0.09, px) * k * smoothstep(0.3, 0.8, fract(f.y * 5.3));
		// Facets, as on the backs.
		float ff = fract(dot(e, vec2(3.17, 5.71)) + f.y * 11.3);
		float far_in = smoothstep(20.0, 120.0, dist);  // close to it, a big flat facet would read as a pane of glass
		t += (ff - 0.5) * mix(0.10, 0.26, far_in) * k * prm.z;
		bend += (normalize(cross(up, n) + vec3(1e-4)) * e.x + up * e.y) * (0.40 * ff - 0.12) * mix(0.22, 1.0, far_in) * k;
		shine = mix(0.5, ff, k);
		if (dist < 160.0) {
			float c = 1.0 - smoothstep(80.0, 160.0, dist);
			vec2 e4;
			vec2 g = slab_cells(vec2(h.x + 0.7 * h.y, a * 0.7 + 0.3 * h.y) + 53.0 + 17.0 * f.y, 2.9, true, e4);
			float fg = fract(dot(e4, vec2(3.17, 5.71)) + g.y * 11.3);
			t += ((fg - 0.5) * 0.11 + (g.y - 0.5) * 0.08 + 0.05 - 0.12 * smoothstep(0.0, 0.9, g.x)) * c * prm.z;
			bend += (normalize(cross(up, n) + vec3(1e-4)) * e4.x + up * e4.y) * (0.15 * fg - 0.04) * c;
			shine = mix(shine, 0.6 * fg + 0.2, c);
			glow = max(glow, 0.7 * cor_line(g.x, 0.03, px) * c * smoothstep(0.4, 0.8, fract(g.y * 3.1 + fg)));
		}
	}
	t = mix(t, 0.9, 0.6 * (1.0 - smoothstep(0.0, 0.10 + 0.10 * small.y, down)));
	t = clamp(t * (1.0 - 0.25 * down), 0.0, 1.0);
	alb = mix(deep, light, t * t * (3.0 - 2.0 * t));
	alb = mix(alb, light * 1.4, 0.13 * glow * prm.z);
	vec3 w = abs(n) * abs(n);
	w /= w.x + w.y + w.z;
	vec3 dn = vec3(0.0);
	float mid = 1.0 - smoothstep(900.0, 3000.0, dist), near = 1.0 - smoothstep(60.0, 260.0, dist);
	float lum = 1.0, ao = 1.0;
	if (mid > 0.0) {
		vec2 r = shore_wall_scan(p, w, 1.0, dx, dy, 23.0 / sqrt(size), dn, 0.22 * mid);
		lum = mix(1.0, r.x, 0.28 * mid);
		ao = mix(1.0, r.y, 0.25 * mid);
	}
	if (near > 0.0) {
		vec2 r = shore_wall_scan(p, w, 2.0, dx, dy, 3.4, dn, 0.34 * near);
		lum *= mix(1.0, r.x, 0.36 * near);
		ao *= mix(1.0, r.y, 0.4 * near);
	}
	bend += dn;
	alb *= clamp(lum, 0.55, 1.6) * ao;
	alb *= (1.0 - 0.6 * groove) * (1.0 - 0.30 * (shaped ? 1.0 : 1.0 - joint) * (1.0 - smoothstep(0.0, 3.6, big.x)));
	// The foot: dust blown against it, little over the heap of a canal's.
	float dusty = smoothstep(size > 1.5 ? 0.72 : 0.90, 1.0, down + 0.10 * (streak - 0.5)) * (size == 1.0 ? 0.35 : 1.0);
	alb = mix(alb, size == 1.0 ? mix(COR_DUST, light, COR_BED) : COR_DUST, 0.6 * dusty);
	rough = mix(0.70 - 0.16 * prm.x - 0.28 * prm.x * smoothstep(0.80, 0.97, shine) + 0.06 * (1.0 - t), 0.92, max(0.85 * dusty, groove));
}

// How much a painted stone this large (m) shows from dist (m): from near it is a flat patch, and real ones lie there.
float cor_far(float size, float dist) {
	return smoothstep(38.0 * size, 95.0 * size, dist);
}

// How far up the heap at the foot of a canal's wall a point is, `into` metres from the wall at the horizontal place h: 0 at
// its toe, 1 at the wall, under 0 past it. CanalTalusNative.Reach: the same noises, so its colours stop where its mesh does.
float cor_reach(vec2 h, float into) {
	float wander = 5.0 * (cor_n(h + 53.0, 9.0).x - 0.5);
	float s = 0.75 * cor_n(h + 137.0, 90.0).x + 0.25 * cor_n(h + 311.0, 45.0).x;
	return 1.0 - (into + wander) / (13.0 + 35.0 * smoothstep(0.10, 0.90, s));
}

// The heap: broken stones of the wall's own rock, lying on one another in their grit, the great ones rolled to its toe. up_k:
// cor_reach's. The scattered stones lie over it (outcrop-plateau.tres); from afar, where they are not drawn, it has great ones too.
void cor_heap(vec2 q, float up_k, vec3 light, vec3 deep, float dist, float pix, out vec3 alb, out vec2 dn) {
	vec3 a = cor_n(q + 17.0, 23.0), b = cor_n(q + 5.0, 6.0), c1 = cor_n(q + 29.0, 1.3);
	float shade = 0.36 + 0.50 * (a.x - 0.5) + 0.32 * (b.x - 0.5);
	float near = 1.0 - smoothstep(25.0, 110.0, dist);
	vec3 grit = near > 0.0 ? cor_n(q + 43.0, 0.17) : vec3(0.5, 0.0, 0.0);
	alb = mix(deep, light, clamp(shade - 0.10 + 0.30 * (c1.x - 0.5) + 0.55 * (grit.x - 0.5) * near, 0.0, 1.0)) * 0.86;
	dn = -(b.yz * 1.2 + c1.yz * 0.30 + grit.yz * 0.05 * near);
	// From the small to the great: each lies over those before it.
	for (int k = 0; k < 5; k++) {
		float size = k == 0 ? 0.17 : k == 1 ? 0.45 : k == 2 ? 1.1 : k == 3 ? 2.4 : 4.8;
		float seen = (1.0 - smoothstep(0.20, 0.55, pix / size)) * (k < 2 ? 1.0 : cor_far(size, dist));
		if (seen <= 0.0) {
			continue;
		}
		vec2 e;
		vec2 c = slab_cells(q + (b.yz * 6.0) * 0.35 * size + 71.0 * float(k), size, true, e);
		float many = k < 2 ? 0.86 : k == 2 ? 0.52 : k == 3 ? 0.55 - 0.25 * up_k : 0.40 - 0.34 * up_k;
		float there = step(fract(c.y * 7.3), many) * seen;
		// Smaller than its cell, its outline broken.
		float ragged = cor_n(q + 13.0 * float(k), 0.31 * size).x - 0.5;
		float edge = c.x - size * (0.05 + 0.15 * fract(c.y * 3.7) + 0.16 * ragged);
		float body = there * smoothstep(-0.5 * pix, max(0.5 * pix, 0.05 * size), edge);
		// Faces broken flat, each its own way, falling off towards their edge; a few fresh ones pale.
		float f = fract(dot(e, vec2(3.17, 5.71)) + c.y * 11.3), own = fract(c.y * 5.9);
		vec3 stone = mix(deep, light, clamp(shade - 0.20 + 0.42 * own + 0.26 * (f - 0.3) + 0.35 * (grit.x - 0.5) * near, 0.0, 1.0)) * (1.0 + 0.22 * step(0.92, own));
		// Its shade on what it lies on.
		alb *= 1.0 - 0.50 * there * (1.0 - smoothstep(0.0, 0.14 * size, abs(min(edge, 0.0)))) * (1.0 - body);
		alb = mix(alb, stone, body);
		vec2 lean = e * (0.45 * f + 0.85 * (1.0 - smoothstep(0.0, 0.20 * size, edge))) + (vec2(own, fract(c.y * 41.9)) - 0.5) * 0.8;
		dn = mix(dn, lean - grit.yz * 0.03 * near, body);
	}
}

// The ground between the blocks and on the canals' floor: dust, grit towards the walls (foot, 0 to 1).
// into: metres from a canal's wall on its floor (0: not in a canal): scree along the walls, bare rock swept out of the dust,
// drifts, all large enough to be seen from the plateau.
void cor_floor(vec2 q, vec2 qdx, vec2 qdy, float foot, float into, vec3 light, vec3 deep, vec3 dust, float dist, float pix,
		out vec3 alb, out vec2 dn) {
	vec3 a = cor_n(q, 46.0), b = cor_n(q + 17.0, 7.0);
	vec3 soil = mix(dust, mix(light, deep, 0.4), 0.38) * 0.88;
	alb = soil * (0.78 + 0.28 * a.x + 0.18 * b.x);
	dn = -(a.yz * 1.2 + b.yz * 0.30);
	if (into > 0.0) {
		float mid = 1.0 - smoothstep(2500.0, 6000.0, dist);
		vec3 w = cor_n(q + 61.0, 120.0), m = cor_n(q + 83.0, 27.0);
		// Drifts: long low ridges of paler dust, their lee darker.
		vec3 r = cor_n(vec2(q.x * 0.35 + q.y * 0.2, q.y) + (w.x - 0.5) * 60.0, 19.0);
		alb *= 0.80 + 0.44 * r.x;
		dn -= r.yz * 2.2 * mid;
		// Bare rock: where the wind keeps the floor clean, its tones run in long bands, dust in the hollows.
		float bare = smoothstep(0.50, 0.68, w.x * 0.55 + m.x * 0.30 + b.x * 0.15);
		vec3 band = cor_n(vec2(q.x * 0.9 + q.y * 0.5, q.y * 0.35 - q.x * 0.2) + (m.yz * 27.0) * 0.5, 13.0);
		vec3 rocky = mix(deep, light, clamp(0.15 + 0.8 * band.x + 0.3 * (b.x - 0.5), 0.0, 1.0));
		alb = mix(alb, mix(rocky, soil, 0.30), 0.62 * bare);
		dn -= band.yz * 2.4 * bare * mid;
		// The scree under the walls: broken stones of two sizes, closer together towards the wall, dust between them. Near, real ones.
		float scree = 1.0 - smoothstep(4.0, 16.0 + 50.0 * w.x, into + (m.x - 0.5) * 30.0);
		alb = mix(alb, mix(deep, soil, 0.45), 0.55 * scree);
		for (int k = 0; k < 2; k++) {
			float size = k == 0 ? 6.5 : 2.6;
			float seen = (1.0 - smoothstep(0.25, 0.7, pix / size)) * cor_far(size, dist);
			if (seen <= 0.0 || scree + 0.25 * bare < 0.02) {
				continue;
			}
			vec2 e;
			vec2 c = slab_cells(q + (b.yz * 7.0) * 0.9 + (m.yz * 27.0) * 0.4 + 71.0 * float(k), size, true, e);
			// Each cell holds a stone or not, smaller than its cell and not two alike.
			float there = step(fract(c.y * 7.3), 0.75 * scree + 0.10 * bare);
			float edge = c.x - size * (0.05 + 0.16 * fract(c.y * 3.7));
			float body = there * smoothstep(-0.5 * pix, max(0.5 * pix, 0.12 * size), edge) * seen;
			float f = fract(dot(e, vec2(3.17, 5.71)) + c.y * 11.3);
			vec3 stone = mix(deep, light, clamp(0.10 + 0.6 * fract(c.y * 5.9) + 0.4 * f, 0.0, 1.0));
			// Its shade on the dust, then the stone.
			alb *= 1.0 - 0.35 * there * seen * (1.0 - smoothstep(0.0, 0.15 * size, abs(edge)));
			alb = mix(alb, stone, body);
			dn += e * (0.7 * f + 0.1) * body * mid;
		}
	}
	float near = 1.0 - smoothstep(50.0, 220.0, dist);
	if (near > 0.0) {
		// The photographed stone turned and mixed at two sizes: a tile of it must not show.
		vec2 bend = (vec2(b.x, a.x) - 0.5) * 3.0;
		vec2 r = slab_scan(q + bend, qdx, qdy, 2.7, 2.0, vec2(0.0), false, 0.20 * near, dn);
		vec2 r2 = slab_scan(q.yx * vec2(1.0, -1.0) + bend * 1.7, qdx.yx * vec2(1.0, -1.0), qdy.yx * vec2(1.0, -1.0), 6.1, 0.0, vec2(0.3), false,
				0.0, dn);
		alb *= mix(1.0, mix(r.x * r.y, r2.x * r2.y, 0.5), 0.55 * near);
		vec3 g = cor_n(q + 5.0, 1.3), grit = cor_n(q + 29.0, 0.6), fine = cor_n(q + 43.0, 0.21);
		float grains = smoothstep(0.66 - 0.2 * foot, 0.82 - 0.2 * foot, grit.x * 0.55 + fine.x * 0.45) * near;
		alb = mix(alb, mix(deep, light, fine.x) * 0.9, (0.10 + 0.16 * foot) * grains);
		dn -= (g.yz * 0.10 + grit.yz * 0.12 + fine.yz * 0.05) * near;
	}
}

// p: the texture position (model frame, wrapped); alt: the altitude (m); up: the smooth up; n: the triangle's normal; view:
// towards the eye (unit); where_w: CUSTOM0.w (above); uv: x how deep in a joint a mesh with its own relief says, or, on a
// crystal, how far its axis goes sideways a metre up; tone: the ground's own colour. core: the rock's dark tint. prm: gloss, veins, clarity.
// glow: how much of a wall it is (the day comes through walls).
void corundum_rock(vec3 p, float alt, vec3 up, vec3 n, vec3 dx, vec3 dy, vec3 view, float where_w, vec2 uv, vec3 tone,
		vec3 core, vec3 prm, float dist, float pix, out vec3 alb, out vec3 bend, out float rough, out float spec, out float glow) {
	vec3 ta, tb;
	slab_plane(up, ta, tb);
	spec = 0.69;   // corundum: index 1.77
	bend = vec3(0.0);
	glow = 0.0;
	vec3 light = tone * 0.72;
	// The depth of the crystal goes towards the rock's own dark (rocks.json), the one its walls and canals show.
	vec3 deep = mix(pow(max(tone, vec3(0.0)), vec3(1.40)) * 0.50, core * 0.95, 0.22);
	vec2 q = vec2(dot(p, ta), dot(p, tb));
	vec2 qdx = vec2(dot(dx, ta), dot(dx, tb)), qdy = vec2(dot(dy, ta), dot(dy, tb));
	// Seen at a grazing angle a pixel is long, not wide: lines keep their fineness.
	pix = min(pix, max(1.6 * sqrt(length(dx) * length(dy)), 0.002));
	vec2 ray = vec2(dot(view, ta), dot(view, tb)) / max(dot(view, up), 0.22);
	vec3 pc = p - up * alt;
	vec2 h = vec2(dot(pc, ta), dot(pc, tb));
	// The plane leans on the ground (up to 55 degrees): what is read there would be drawn out one way, like fibres.
	vec2 lean = vec2(dot(up, ta), dot(up, tb));
	float l2 = dot(lean, lean);
	vec2 back = lean * (1.0 / sqrt(max(1.0 - l2, 0.2)) - 1.0) / max(l2, 1e-5);
	q += back * dot(q, lean);
	qdx += back * dot(qdx, lean);
	qdy += back * dot(qdy, lean);
	ray += back * dot(ray, lean);
	vec2 dn;

	if (where_w > COR_CRYSTAL) {
		// Its pillars run along its axis: read where that axis meets the bare sphere.
		if (where_w > 12900.0) {
			// Rubble and drifts, bare rock where it is steep.
			cor_floor(q, qdx, qdy, 0.8, 14.0, light, deep, COR_DUST, dist, pix, alb, dn);
			float bare_k = clamp((where_w - 13000.0) / 100.0, 0.0, 1.0);
			alb = mix(alb, mix(light, deep, 0.55), max(0.75 * bare_k, smoothstep(300.0, 1500.0, dist)));
			bend = ta * dn.x + tb * dn.y;
			rough = 0.9;
			spec = 0.45;
			return;
		}
		bool small = where_w > 11500.0;
		vec2 hc = h - uv * alt;
		float closed = 0.8 * smoothstep(250.0, 1400.0, dist);  // from afar a crack is a shade, not a drawn line
		// Its shades stay nearer the plateau's sunlit backs than a canal's walls: a mountain wears its plateau's colour.
		cor_wall(p, hc, alt, (small ? 0.74 : 0.90) * clamp(where_w - (small ? 12000.0 : 11000.0), 0.0, 1.0), small ? 1.7 : 0.7, false,
				closed, n, up, ta, tb, dx, dy, light, mix(deep, light, 0.45), prm, dist, pix, alb, bend, rough);
		float broken = smoothstep(300.0, 900.0, dist) * (1.0 - smoothstep(6000.0, 11000.0, dist));
		if (broken > 0.0) {
			// Broken crystal, as close to: shards long along the axis, each one's faces leaning their own way.
			float grow = small ? 1.0 : 1.7;
			vec2 e, e2;
			vec2 s1 = vec2(hc.x + 0.7 * hc.y, alt * 0.42 + 0.3 * hc.y) / grow;
			vec2 c1 = slab_cells(s1 + (cor_n(s1, 31.0).x - 0.5) * 12.0, 19.0, true, e);
			float f1 = fract(dot(e, vec2(3.17, 5.71)) + c1.y * 11.3);
			float shade = (f1 - 0.5) * 0.42 + (c1.y - 0.5) * 0.30;
			vec3 side = normalize(cross(up, n) + vec3(1e-4));
			bend += (side * e.x + up * e.y) * (0.55 * f1 - 0.12) * broken;
			float fine = 1.0 - smoothstep(1800.0, 3500.0, dist);
			if (fine > 0.0) {
				vec2 c2 = slab_cells(s1 * vec2(1.0, 1.3) + 61.0 + 9.0 * c1.y, 6.8, true, e2);
				float f2 = fract(dot(e2, vec2(3.17, 5.71)) + c2.y * 11.3);
				shade += ((f2 - 0.5) * 0.30 + (c2.y - 0.5) * 0.18) * fine;
				bend += (side * e2.x + up * e2.y) * (0.45 * f2 - 0.10) * broken * fine;
			}
			alb = max(alb * (1.0 + shade * broken * prm.z), vec3(0.0));
		}
		glow = 1.0;
		return;
	}
	if (where_w > COR_BLOCK) {
		float on_wall = smoothstep(5400.0, 6800.0, where_w);
		if (on_wall < 1.0) {
			cor_back(q, h, qdx, qdy, ray, on_wall > 0.0 ? 0.0 : where_w - 5000.0, light, deep, prm, dist, pix, alb, dn, rough);
			bend = ta * dn.x + tb * dn.y;
		}
		if (on_wall > 0.0) {
			vec3 aw, bw;
			float rw;
			bool over = where_w > 7005.0;
			cor_wall(p, h, alt, over ? COR_ABOVE * clamp(where_w - 7010.0, 0.0, 1.0) : clamp(where_w - 7000.0, 0.0, 1.0),
					over ? 1.0 : 2.7, true, uv.x, n, up, ta, tb, dx, dy, light, deep, prm, dist, pix,
					aw, bw, rw);
			alb = on_wall < 1.0 ? mix(alb, aw, on_wall) : aw;
			bend = mix(bend, bw, on_wall);
			rough = on_wall < 1.0 ? mix(rough, rw, on_wall) : rw;
			glow = on_wall;
		}
		return;
	}
	if (dot(n, up) < 0.5 && where_w > COR_HEAP) {
		bool shaped = where_w < -1.5;
		float down = shaped ? clamp(-where_w - 2.0, 0.0, 1.0) : clamp(where_w / -0.05, 0.0, 1.0);
		cor_wall(p, h, alt, mix(COR_ABOVE, 1.0, down), 1.0, shaped, 0.0, n, up,
				ta, tb, dx, dy, light, deep, prm, dist, pix, alb, bend, rough);
		glow = 1.0;
		return;
	}
	if (where_w > COR_PAINT) {
		// From afar: the blocks flat, their edges falling into the shade of the fissures.
		vec2 e;
		vec2 b = cor_block(h, e);
		cor_back(q, h, qdx, qdy, ray, b.x, light, deep, prm, dist, pix, alb, dn, rough);
		float far_k = 1.0 - smoothstep(20000.0, 60000.0, dist);
		// Each back leans its own way, a little, as the blocks do.
		dn += (vec2(fract(b.y * 37.7), fract(b.y * 91.3)) - 0.5) * 0.10 * far_k;
		dn += e * 0.35 * (1.0 - smoothstep(0.0, 5.0, b.x)) * far_k;
		float gap = (1.0 - smoothstep(-0.5 * pix, 0.5 * pix, b.x - 1.0)) * clamp(4.0 / pix, 0.0, 1.0) * far_k;
		alb = mix(alb, deep * 0.30, 0.9 * gap);
		alb *= 0.92 + 0.16 * b.y;
		bend = ta * dn.x + tb * dn.y;
		return;
	}
	// Bare rock: its limit runs along the grid's cells, so the dust eats into it over their whole width.
	float bare = where_w > 200.0 ? smoothstep(0.35, 0.65, (where_w - 200.0) / (2.0 * COR_BARE - 400.0)
			+ (cor_n(q + 3.0, 14.0).x - 0.5) * 0.7 + (cor_n(q + 9.0, 3.0).x - 0.5) * 0.3) : 0.0;
	if (bare > 0.0) {
		cor_back(q, h, qdx, qdy, ray, 100.0, light, deep, vec3(prm.x, prm.y, 0.5 * prm.z), dist, pix, alb, dn, rough);
		// Flat ground, walked and dusty: calmer than a block's back.
		alb = mix(alb, mix(COR_DUST, light, 0.6), 0.30);
		dn *= 0.35;
		rough = max(rough, 0.46);
		if (bare < 1.0) {
			vec3 dusty;
			vec2 dd;
			cor_floor(q, qdx, qdy, 0.7, 0.0, light, deep, COR_DUST, dist, pix, dusty, dd);
			alb = mix(dusty, alb, bare);
			dn = mix(dd, dn, bare);
			rough = mix(0.93, rough, bare);
		}
		bend = ta * dn.x + tb * dn.y;
		return;
	}
	float into = where_w < COR_HEAP ? -1000.0 - where_w : max(-where_w, 0.0);
	vec3 dust = into > 0.0 ? mix(COR_DUST, light, COR_BED) : COR_DUST;
	float foot = where_w < 0.0 ? smoothstep(52.0, 6.0, into) : 0.7;
	// At the foot of a canal's wall, the heap; past its toe its last stones, then the floor.
	float up_k = into > 0.0 && into < 75.0 ? cor_reach(h, into) : -1.0;
	float heap = smoothstep(-0.10, 0.02, up_k);
	if (heap < 1.0) {
		cor_floor(q, qdx, qdy, foot, into, light, deep, dust, dist, pix, alb, dn);
	}
	if (heap > 0.0) {
		vec3 ha;
		vec2 hn;
		cor_heap(q, clamp(up_k, 0.0, 1.0), light, deep, dist, pix, ha, hn);
		ha = mix(ha, dust, 0.18 * (1.0 - smoothstep(0.0, 0.25, up_k)));
		alb = heap < 1.0 ? mix(alb, ha, heap) : ha;
		dn = heap < 1.0 ? mix(dn, hn, heap) : hn;
	}
	if (where_w >= 0.0) {
		// Under the blocks, seen between them: from afar the rock's, or grey flakes show while they rise.
		alb = mix(alb, mix(light, deep, 0.35), smoothstep(250.0, 900.0, dist));
	}
	bend = ta * dn.x + tb * dn.y;
	rough = mix(0.93, 0.74 - 0.12 * prm.x, heap);
	spec = mix(0.45, 0.69, heap);
	glow = 0.35;  // the walls around send it some of the day
}
