// The rock a canyon lays bare: the one of the ground it is cut in (its light and its dark are that ground's own), jointed
// into blocks. Near, the blocks stand in the mesh (CanyonBlocksNative, CUSTOM0.w = 20000 + the block's number); on the
// terrain's own wall and from afar they are drawn. Included by terrain_biome.gdshaderinc after corundum_rock.gdshaderinc
// (its noises, lines and floor) and canyon_strata.gdshaderinc (the beds, read here as a light and a dark only).

const float CANYON_BLOCK = 19000.0;
const vec3 CANYON_RUST = vec3(0.36, 0.165, 0.075);
// The rock's largest blocks, drawn: along the wall, and a bed's height (m).
const vec2 CANYON_CELL = vec2(42.0, 28.0);
// How many times smaller than on a plateau's canal floor the stones drawn on the scree are: the large ones are there.
const float CANYON_SCREE = 4.0;

// The blocks drawn on a bare wall at horizontal place h and height a (m): metres to the nearest joint, the block's number, how
// high in its bed (0 its foot, 1 its top).
vec3 canyon_blocks_drawn(vec2 h, float a) {
	float b = a / CANYON_CELL.y;
	float row = floor(b);
	float lo = row + 0.4 * (slab_hash(vec2(row, 3.1)) - 0.5);
	float hi = row + 1.0 + 0.4 * (slab_hash(vec2(row + 1.0, 3.1)) - 0.5);
	if (b < lo) {
		hi = lo;
		row -= 1.0;
		lo = row + 0.4 * (slab_hash(vec2(row, 3.1)) - 0.5);
	} else if (b > hi) {
		lo = hi;
		row += 1.0;
		hi = row + 1.0 + 0.4 * (slab_hash(vec2(row + 1.0, 3.1)) - 0.5);
	}
	vec2 e;
	vec2 c = slab_cells(h + vec2(slab_hash(vec2(row, 7.3)), slab_hash(vec2(row, 9.7))) * 900.0, CANYON_CELL.x, true, e);
	return vec3(min(c.x, min(b - lo, hi - b) * CANYON_CELL.y), fract(c.y * 7.7 + row * 0.37), (b - lo) / max(hi - lo, 0.05));
}

// How flat the terrain is there: stands and face_up, the up in its normal and in its triangle's.
float canyon_flat(float stands, float face_up) {
	return smoothstep(0.62, 0.80, 0.5 * (stands + face_up));
}

// p: the texture position (model frame, wrapped); alt: the altitude (m); up: the smooth up; n: the normal there; mark:
// CUSTOM0.w; worn_at: UV and UV2.y, on a block (0 in a joint of its beds or a crack, 1 where a face starts, on its top 1 at the
// edge and 3 in the middle; its number: read from mark, a float too coarse for it, it wavered from one pixel to the next; metres
// round it, its faces unrolled); floor_k: how much of the canyon's floor it is; flat_k: how much of its flat ground, floor, scree
// and benches, and has_floor: whether that is drawn here (corundum: another biome's keeps its own). light, deep: the ground's
// rock. wall: how much of a wall it is.
void canyon_rock(vec3 p, float alt, vec3 up, vec3 n, vec3 dx, vec3 dy, float mark, vec3 worn_at, float floor_k, float flat_k,
		bool has_floor, vec3 light, vec3 deep, float dist, float pix, out vec3 alb, out vec3 bend, out float rough, out float wall) {
	vec3 ta, tb;
	slab_plane(up, ta, tb);
	pix = min(pix, max(1.6 * sqrt(length(dx) * length(dy)), 0.002));
	bool block = mark > CANYON_BLOCK;
	float stands = dot(n, up);
	wall = 1.0 - (block ? smoothstep(0.80, 0.92, stands) : flat_k);
	vec3 dust = mix(COR_DUST, light, 0.72);
	alb = vec3(0.0);
	bend = vec3(0.0);
	rough = 0.93;
	vec2 g = vec2(dot(p, ta), dot(p, tb));
	if (wall < 1.0 && !block && has_floor) {
		// Benches, scree at the walls' foot, the dry bed. Near, the stones it draws sink into the dust: real ones lie there.
		vec2 dn;
		float paint = mix(0.60, 0.0, smoothstep(20.0, 90.0, dist));
		vec3 soil = mix(dust, mix(light, deep, 0.4), 0.38) * 0.88;
		cor_floor(CANYON_SCREE * g, CANYON_SCREE * vec2(dot(dx, ta), dot(dx, tb)), CANYON_SCREE * vec2(dot(dy, ta), dot(dy, tb)),
				1.0 - 0.7 * floor_k, mix(30.0, 95.0, floor_k), mix(light, soil, paint), mix(deep, soil, paint), dust, dist,
				CANYON_SCREE * pix, alb, dn);
		bend = ta * dn.x + tb * dn.y;
		if (wall <= 0.0) {
			return;
		}
	}
	vec3 pc = p - up * alt;
	vec2 h = vec2(dot(pc, ta), dot(pc, tb));
	// A face is read in its own plane: along it (one of eight ways) and up, or from above for a block's top.
	// (As the face lies, not its normal: that turns before it at a worn edge, whose rock was drawn out in lines.)
	bool top = block && abs(dot(normalize(cross(dx, dy)), up)) > 0.72;
	float turn = round(atan(dot(n, tb), dot(n, ta)) / 0.7853982) * 0.7853982;
	vec3 ax = top ? ta : tb * cos(turn) - ta * sin(turn);
	vec3 ay = top ? tb : up;
	if (block && !top) {
		// Round a block's worn corners nothing turns at once.
		ax = normalize(cross(up, n));
	}
	vec2 q = top ? g : vec2(block ? worn_at.z : dot(p, ax), alt);
	vec2 qdx = vec2(dot(dx, ax), dot(dx, ay)), qdy = vec2(dot(dy, ax), dot(dy, ay));
	// The beds dip and swell; what each one is, light or dark, is the stack's.
	float a = alt + (cor_n(h, 900.0).x - 0.5) * 34.0 + (cor_n(h + 31.0, 170.0).x - 0.5) * 7.0;
	float bed = dot(canyon_lut(a + CANYON_PACK_FLAG), vec3(0.2126, 0.7152, 0.0722)) / max(canyon_pack_range.w, 0.02);
	float number = worn_at.y, joint = 0.0, lit = 1.0;
	float near = 1.0 - smoothstep(320.0, 700.0, dist), close = 1.0 - smoothstep(50.0, 170.0, dist);
	float mid = 1.0 - smoothstep(900.0, 2600.0, dist);
	vec3 c2 = cor_n(q + 23.0, 5.2);
	vec2 dn = vec2(0.0);
	float vein = 1.0;
	if (!block) {
		float k = 1.0 - smoothstep(0.10, 0.45, pix / CANYON_CELL.y);
		vec3 b = canyon_blocks_drawn(h, a);
		number = mix(0.5, b.y, k);
		// Near, where the blocks stand in front of it, a crack; from afar the gap between them.
		joint = 0.85 * cor_line(b.x + (c2.x - 0.5) * 1.2 * near, mix(0.55, 0.05 + 0.10 * c2.x, near), pix) * k;
		dn += (vec2(fract(b.y * 17.3), fract(b.y * 41.9)) - 0.5) * vec2(0.55, 0.30) * k;
		lit = mix(1.0, 0.78 + 0.40 * smoothstep(0.0, 1.0, b.z), k);
	}
	// Its bands run slantwise, each block's at its own angle, as it settled; they fold and swell.
	vec3 c1 = cor_n(q + 40.0 * number, 19.0);
	float lay = 0.45 + 2.2 * (number - 0.5);
	vec2 along = vec2(cos(lay), sin(lay)), athwart = vec2(-along.y, along.x);
	vec2 band = vec2(0.11 * dot(q, along), dot(q, athwart) + (c1.x - 0.5) * 8.0 + (c2.x - 0.5) * 1.8);
	float t = 0.54 + (number - 0.5) * 0.50 + (c1.x - 0.5) * 0.30 + (cor_n(q + 11.0, 67.0).x - 0.5) * 0.30
			+ (cor_n(band, 6.5).x - 0.5) * mix(0.24, 0.46, near)
			+ (cor_n(band + 57.0, 1.7).x - 0.5) * 0.30 * (1.0 - smoothstep(0.25, 0.8, pix / 1.7))
			+ clamp(bed - 1.0, -0.6, 0.6) * 0.5;
	// Two sets of cracks, along the bands and across: far apart, none straight, none from end to end, thinner where they die.
	float crack = 1e9;
	if (pix < 2.0) {
		// Near, a hair's crack that jumps from grain to grain: as wide and as smooth as from afar, it was a painted ribbon.
		vein = mix(1.0, 0.30, close);
		float ragged = close > 0.0 ? ((cor_n(q + 7.0, 0.55).x - 0.5) * 0.30 + (cor_n(q + 3.0, 0.17).x - 0.5) * 0.10) * close : 0.0;
		for (int k = 0; k < 2; k++) {
			float turned = lay + (k == 0 ? 0.12 : 1.1 + 0.6 * fract(number * 9.1)), apart = k == 0 ? 8.0 : 13.0;
			vec2 u = vec2(cos(turned), sin(turned));
			float d = (dot(q, vec2(-u.y, u.x)) + (cor_n(q + 71.0 * float(k + 1), 11.0).x - 0.5) * 6.0 + (c2.x - 0.5) * 1.5 + ragged) / apart
					+ 37.0 * number;
			float row = floor(d);
			float whole = smoothstep(0.46, 0.64, cor_n(vec2(dot(q, u), 57.0 * row), 16.0).x);
			crack = min(crack, abs(d - row - 0.25 - 0.5 * slab_hash(vec2(mod(row, 512.0), 5.0 + float(k)))) * apart + 2.5 * (1.0 - whole));
		}
		joint = max(joint, 0.80 * cor_line(crack, (0.02 + 0.12 * c2.x * c2.x) * vein, pix));
	}
	// Planes of cleavage at two sizes, each turned its own way.
	float shine = 0.5, seam = 0.0;
	vec2 part[2] = vec2[](vec2(0.0), vec2(0.0));
	vec2 bent = q + (vec2(c2.x, cor_n(q + 131.0, 3.1).x) - 0.5) * 1.5;
	for (int k = 0; k < 2; k++) {
		float seen = k == 0 ? near : close, size = k == 0 ? 4.6 : 1.5;
		if (seen <= 0.0) {
			break;
		}
		float lean = lay + 0.5 * float(k);
		vec2 l = vec2(cos(lean), sin(lean));
		vec2 e;
		vec2 c = slab_cells(vec2(0.7 * dot(bent, l), 1.4 * dot(bent, vec2(-l.y, l.x))) + 31.0 * number, size, true, e);
		float f = fract(dot(e, vec2(3.17, 5.71)) + c.y * 11.3);
		part[k] = vec2(f, fract(c.y * 37.3));
		t += ((f - 0.5) * 0.26 + (c.y - 0.5) * 0.12) * seen * (k == 0 ? 1.0 : 0.6);
		dn += (l * e.x + vec2(-l.y, l.x) * e.y) * (0.28 * f - 0.09) * seen * (k == 0 ? 1.0 : 0.6);
		shine = mix(shine, f, seen * (k == 0 ? 1.0 : 0.6));
		seam = max(seam, 0.7 * cor_line(c.x, k == 0 ? 0.04 : 0.012, pix) * seen * smoothstep(0.40, 0.80, fract(c.y * 7.7 + f)));
	}
	t = clamp(t, 0.0, 1.0);
	vec3 rock_c = mix(deep, light, t * t * (3.0 - 2.0 * t));
	float lum = 1.0, ao = 1.0;
	// Each face of cleavage has its own piece of the photographed rock: laid whole on a block, it came back in rows.
	vec2 piece = vec2(fract(number * 23.1), fract(number * 57.7));
	// The photographed rock lies along the block's own bands: level on every face, its beds drew rows of small bricks.
	vec2 sq = vec2(dot(q, along), dot(q, athwart)), sdx = vec2(dot(qdx, along), dot(qdx, athwart));
	vec2 sdy = vec2(dot(qdy, along), dot(qdy, athwart)), sn = vec2(0.0);
	if (near > 0.0) {
		vec2 r = slab_scan(sq, sdx, sdy, 9.0, 2.0, piece + part[0], fract(number * 91.3) > 0.5, 0.34 * near, sn);
		lum = mix(1.0, r.x, 0.38 * near);
		ao = mix(1.0, r.y, 0.45 * near);
	}
	if (close > 0.0) {
		vec2 r = slab_scan(sq, sdx, sdy, 2.3, 1.0, piece.yx + part[1], false, 0.30 * close, sn);
		lum *= mix(1.0, r.x, 0.34 * close);
		ao *= mix(1.0, r.y, 0.40 * close);
	}
	dn += along * sn.x + athwart * sn.y;
	rock_c *= clamp(lum, 0.5, 1.6) * ao * lit;
	rock_c = mix(rock_c, light * 1.25, 0.20 * seam);
	// Rust: along the cracks, in stains round them, in the darkest beds.
	float where = smoothstep(0.50, 0.68, cor_n(q + 113.0, 31.0).x);
	float rust = where * (0.60 * cor_line(crack, (0.05 + 0.18 * c2.x) * vein, pix) + 0.26 * (1.0 - smoothstep(0.0, 0.4 + 1.8 * c1.x, crack))
			+ 0.30 * seam) + 0.20 * smoothstep(0.92, 0.70, bed);
	rock_c = mix(rock_c, CANYON_RUST * (0.7 + 0.6 * t), min(rust, 0.8));
	if (!top) {
		// What the rare rains and the dust drew down the face.
		float run = cor_n(vec2(q.x, q.y * 0.06) + 17.0, 2.4).x * 0.6 + cor_n(vec2(q.x, q.y * 0.03) + 5.0, 8.5).x * 0.4;
		rock_c *= 1.0 - 0.15 * smoothstep(0.54, 0.74, run) * mid;
		rock_c = mix(rock_c, dust, 0.14 * smoothstep(0.50, 0.28, run) * mid);
	}
	rock_c *= 1.0 - 0.78 * clamp(joint, 0.0, 1.0);
	if (block) {
		// The joints worn between its beds are dark, their edges pale.
		float open = worn_at.x;
		float worn = smoothstep(0.45, 0.75, open + (c2.x - 0.5) * 0.3) * (1.0 - smoothstep(0.80, 1.0, open));
		rock_c = mix(rock_c, light * 1.18, 0.30 * worn * (1.0 - smoothstep(150.0, 420.0, dist)));
		rock_c *= 1.0 - 0.45 * (1.0 - smoothstep(0.0, 0.60, open));
	}
	float lies = smoothstep(0.50, 0.88, stands);
	if (lies > 0.0) {
		// In drifts drawn out along the block's bands, frayed: one noise alone, cut off, lay in squares.
		vec2 drift = vec2(0.55 * sq.x, sq.y) + (vec2(c1.x, c2.x) - 0.5) * vec2(11.0, 3.6);
		float heap = 0.55 * cor_n(drift + 3.0, 6.3).x + 0.30 * cor_n(0.8 * drift.yx - 0.6 * vec2(-drift.x, drift.y) + 19.0, 2.6).x
				+ 0.15 * cor_n(q + 3.0, 0.9).x;
		lies *= mix(0.55, 0.25 + 0.75 * smoothstep(0.34, 0.62, heap), mid);
		if (top && worn_at.x > 0.99) {
			// The wind keeps none at the edge of a block's top: the rock shows there, or it passed for the ground.
			lies *= smoothstep(1.05, 1.50, worn_at.x + (c1.x - 0.5) * 0.7 + (c2.x - 0.5) * 0.4);
		}
	}
	rock_c = mix(rock_c, dust * (0.85 + 0.3 * c2.x), 0.75 * lies);
	float r_rock = clamp(0.70 - 0.26 * smoothstep(0.72, 0.97, shine) * near + 0.12 * (1.0 - ao), 0.35, 0.95);
	vec3 b_rock = (ax * dn.x + ay * dn.y) * (1.0 - 0.75 * lies);  // the dust fills what is broken under it
	if (block || wall >= 1.0 || !has_floor) {
		alb = rock_c;
		bend = b_rock;
		rough = mix(r_rock, 0.93, lies);
	} else {
		alb = mix(alb, rock_c, wall);
		bend = mix(bend, b_rock, wall);
		rough = mix(rough, r_rock, wall);
	}
}
