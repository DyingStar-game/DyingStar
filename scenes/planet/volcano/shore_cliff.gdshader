shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
// The rock of a shore cliff (Dying Cliffs, ShoreCliffShape's fine mesh): chameleon corundum broken into big flat faces.
// - The blocks are ShoreCliffShape's own (the same two joint families, brickwork rows, big and small sizes): each big
//   block one matte hue (rose, bordeaux, green-grey, a little ochre), each small block a little lighter or darker; no
//   stripe inside a face.
// - Faces: each small block's column is cut into scales of 8 to 26 m of height, each tilted its own way: flat planes
//   meeting at sharp edges, the joints between them dark recesses.
// - The height field's wall (under the dust where the wall's own mesh draws it): big panels 4 to 32 m wide along the line, their sides leaning, staggered from one band of height to
//   the next (bands 22 to 50 m high); each panel cut into blocks by near horizontal and oblique fractures (blocks 6 to
//   26 m high, their proportions varied), a ledge's shadow under each block; a few panels set back; the hue drifting
//   slowly along the coast in groups of panels, each panel a little apart.
// - The top's rim (the first metres behind the edge, drawn by the fine mesh): the ground's own slabs carried on
//   (ground_slabs.gdshaderinc, at the terrain's texture position), so the edge reads as the plateau's.
// - Matter: a real photographed rock (dm_rock_scans.png, its unbedded scans) projected on the three axes, its light and
//   dark softened, its relief kept; a few thin pale veins; the hollows (DmMassifLook's crack and sky) darker.

uniform sampler2DArray t_rock : filter_linear_mipmap, repeat_enable;
uniform sampler3D t_noise : filter_linear_mipmap, repeat_enable;   // four independent noises, soft contrast, mean 0.5
uniform mat4 monde_vers_site = mat4(1.0);  // mesh frame -> the line's frame: x east, y up, z south
// ShoreCliffShape's joints: family 1's then family 2's unit normal in the line's plane (x east, y north).
uniform vec4 joints = vec4(1.0, 0.0, 0.0, 1.0);
// Its big blocks' sizes along family 1 and 2 (m) and the small blocks' divisor.
uniform vec3 block_size = vec3(34.0, 23.0, 2.6);
// The wall's own (shore_wall.gdshader), so a plateau crack's walls drawn here are the same stone as the cliff beside.
uniform vec3 hue_rose : source_color = vec3(0.56, 0.34, 0.34);
uniform vec3 hue_bordeaux : source_color = vec3(0.43, 0.23, 0.26);
uniform vec3 hue_green : source_color = vec3(0.37, 0.41, 0.37);
uniform vec3 hue_ochre : source_color = vec3(0.52, 0.42, 0.30);
uniform vec4 hue_shares = vec4(0.30, 0.20, 0.36, 0.14);   // rose, bordeaux, green, ochre (their sum ~1)
uniform vec3 vein_color : source_color = vec3(0.82, 0.80, 0.76);
uniform float vein_amount : hint_range(0.0, 1.0) = 0.35;
uniform float facet_tilt : hint_range(0.0, 1.0) = 0.42;      // how far each face leans from the mesh (0 = smooth)
uniform float texture_contrast : hint_range(0.0, 1.0) = 0.5;
instance uniform vec3 dm_tile_origin = vec3(0.0);
// The tile's origin in the body wrapped every 8192 m (the terrain's chunk_origin_mod): the slabs' position.
instance uniform vec3 dm_origin_mod = vec3(0.0);
// The ground's slabs inland of the line (Nova ground/slab_*: size, joints, veins, gloss; 0 size = none) and its tints.
// The lip's altitude and the body's radius (m): under the lip it is the wall, whatever the grid's triangles lean (on a
// near vertical face a 4 m height field draws teeth half way between the top and the wall).
uniform float lip_alt = 0.0;
uniform float planet_radius = 6356000.0;
global uniform vec3 shore_light_comp;
uniform vec4 slab_prm = vec4(0.0);
uniform vec3 slab_c0 = vec3(0.5);
uniform vec3 slab_c1 = vec3(0.5);
uniform vec3 slab_c2 = vec3(0.5);

#include "res://assets/_universe/environment/terrain/ground_slabs.gdshaderinc"

varying vec3 site;
varying vec3 n_site;
varying vec4 look;     // DmMassifLook: height (m), crack -1 / edge 1, the block's number, share of the sky seen
varying vec3 slab_pos; // the terrain's texture position (tri_pos)

void vertex() {
	site = (monde_vers_site * vec4(VERTEX + dm_tile_origin, 1.0)).xyz;
	n_site = mat3(monde_vers_site) * NORMAL;
	look = CUSTOM0;
	slab_pos = dm_origin_mod + VERTEX;
}

// An integer hash of a cell (its two indices, any sign): neighbouring cells get unrelated numbers in [0, 1[.
float hash2(vec2 p) {
	uvec2 q = uvec2(ivec2(floor(p)) + ivec2(32768));
	uint h = q.x * 0x8DA6B343u ^ q.y * 0xD8163841u ^ uint(fract(p.x) * 977.0 + fract(p.y) * 613.0) * 0xCB1AB31Fu;
	h ^= h >> 16u; h *= 0x7FEB352Du; h ^= h >> 15u; h *= 0x846CA68Bu; h ^= h >> 16u;
	return float(h >> 8u) / 16777216.0;
}

// Smooth value noise of the plane (cells of 1), in [0, 1]: shore_wall.gdshader's, the same stretches of stone.
float h21(vec2 p) {
	uvec2 q = uvec2(ivec2(floor(p)) + ivec2(32768));
	uint h = q.x * 0x8DA6B343u ^ q.y * 0xD8163841u;
	h ^= h >> 16u; h *= 0x7FEB352Du; h ^= h >> 15u; h *= 0x846CA68Bu; h ^= h >> 16u;
	return float(h >> 8u) / 16777216.0;
}
float vnoise2(vec2 p) {
	vec2 i = floor(p), f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1.0, 0.0)), f.x), mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0)), f.x), f.y);
}

// The block of sizes (a, b) at plane point p (ShoreCliffShape.Block): its indices, the distance (m) to its nearest
// joint, and which family that joint belongs to (0 or 1).
vec4 block_of(vec2 p, float a, float b, float salt) {
	float v = dot(p, joints.zw) / b;
	float jj = floor(v);
	float sj = jj * 0.6180339887498949 + salt * 0.1373;
	float u = dot(p, joints.xy) / a + (sj - floor(sj));
	float ii = floor(u);
	float du = min(u - ii, ii + 1.0 - u) * a, dv = min(v - jj, jj + 1.0 - v) * b;
	return vec4(ii, jj, min(du, dv), du < dv ? 0.0 : 1.0);
}

vec2 scan(vec3 p, vec3 w, float layer, vec3 gx, vec3 gy, float tile, inout vec3 dn, float relief) {
	p /= tile; gx /= tile; gy /= tile;
	vec4 sum = vec4(0.0);
	vec3 d = vec3(0.0);
	float total = 0.0;
	if (w.x > 0.12) {
		vec4 t = textureGrad(t_rock, vec3(p.z, -p.y, layer), vec2(gx.z, -gx.y), vec2(gy.z, -gy.y));
		sum += t * w.x; total += w.x; d += vec3(0.0, t.g - 0.5, t.r - 0.5) * w.x;
	}
	if (w.y > 0.12) {
		vec4 t = textureGrad(t_rock, vec3(p.xz, layer), gx.xz, gy.xz);
		sum += t * w.y; total += w.y; d += vec3(t.r - 0.5, 0.0, t.g - 0.5) * w.y;
	}
	if (w.z > 0.12) {
		vec4 t = textureGrad(t_rock, vec3(p.x, -p.y, layer), vec2(gx.x, -gx.y), vec2(gy.x, -gy.y));
		sum += t * w.z; total += w.z; d += vec3(t.r - 0.5, t.g - 0.5, 0.0) * w.z;
	}
	sum /= max(total, 1e-3);
	dn += d * (2.0 * relief / max(total, 1e-3));
	return vec2(4.0 * sum.b * sum.b, sum.a);
}

void fragment() {
	vec3 n = normalize(n_site);
	float dist = length(VERTEX);
	vec2 p = vec2(site.x, -site.z);
	vec3 gx = dFdx(site), gy = dFdy(site);
	float pix = max(length(gx), length(gy));
	float wall = 1.0 - smoothstep(0.55, 0.8, n.y);
	float alt = site.y + dot(site.xz, site.xz) / (2.0 * planet_radius);
	if (lip_alt > 0.0) {
		wall = max(wall, smoothstep(lip_alt - 0.6, lip_alt - 1.4, alt));
	}
	vec4 big = block_of(p, block_size.x, block_size.y, 0.0);
	vec4 small = block_of(p, block_size.x / block_size.z, block_size.y / block_size.z, 7.0);
	// On the wall the mesh's grid zigzags (a height field across a near vertical face): the wall is drawn from the
	// line's own frame instead (look.x: the abscissa along the line, m; look.z: its normal's angle).
	float along = look.x;
	float y = site.y;
	// Tall bands (40 to 90 m, their limits leaning a little along the coast): the panels are staggered from one to the
	// next, as broken rock is.
	float yl = y + 0.05 * along;
	float bk = floor(yl / 65.0);
	float b_lo0 = 65.0 * bk + 24.0 * (hash2(vec2(bk, 51.0)) - 0.5);
	bk = yl < b_lo0 ? bk - 1.0 : bk;
	float band_lo = 65.0 * bk + 24.0 * (hash2(vec2(bk, 51.0)) - 0.5);
	float band_hi = 65.0 * (bk + 1.0) + 24.0 * (hash2(vec2(bk + 1.0, 51.0)) - 0.5);
	float v = yl - 0.5 * (band_lo + band_hi);
	float band_edge = min(yl - band_lo, band_hi - yl);
	// Panels 5 to 31 m wide, their sides nearly vertical (+-6 deg).
	float pk = floor(along / 18.0);
	float pb[4];
	for (int t = 0; t < 4; t++) {
		float kk = pk - 1.0 + float(t);
		pb[t] = 18.0 * kk + 13.0 * (hash2(vec2(kk, bk * 7.0 + 1.0)) - 0.5)
				- v * 0.2 * (hash2(vec2(kk, bk * 7.0 + 2.0)) - 0.5);
	}
	float col_k = pk - 1.0, p_lo = pb[0], p_hi = pb[1];
	if (along >= pb[1]) { col_k = pk; p_lo = pb[1]; p_hi = pb[2]; }
	if (along >= pb[2]) { col_k = pk + 1.0; p_lo = pb[2]; p_hi = pb[3]; }
	// About a third of the panel sides stay closed (not drawn): wider panels, up to ~45 m, beside narrow ones.
	float k_lo = col_k, k_hi = col_k + 1.0;
	float open_lo = step(0.35, hash2(vec2(k_lo, bk * 7.0 + 4.0))), open_hi = step(0.35, hash2(vec2(k_hi, bk * 7.0 + 4.0)));
	float col_edge = min(along - p_lo + 1e3 * (1.0 - open_lo), p_hi - along + 1e3 * (1.0 - open_hi));
	vec2 pid = vec2(col_k, bk);
	float hp = hash2(pid * 1.37 + 3.0);
	// In each panel a few fractures, near horizontal or oblique (+-0.3), 10 to 35 m apart: its blocks, their
	// proportions varied. Only some of them open (drawn).
	float rh = mix(10.0, 35.0, hash2(pid + 21.0));
	float yr = (v + along * 0.6 * (hash2(pid + 23.0) - 0.5) + 40.0 * hp) / rh;
	float row = floor(yr);
	float row_f = yr - row;
	float row_edge = min(row_f, 1.0 - row_f) * rh;
	vec2 bid = pid * 3.1 + vec2(row, 0.0);
	float row_open = step(0.45, hash2(bid + 7.0));
	float recess = step(0.88, hash2(pid + 61.0));
	float face_edge = min(col_edge, band_edge + 1e3 * step(0.6, hash2(vec2(bk, col_k * 0.37 + 9.0))));
	vec2 cid = mix(big.xy, pid, wall);
	vec2 sid = mix(small.xy, bid, wall);
	float hb = hash2(cid + 17.0), hs = hash2(sid * 1.37 + 3.0);

	// 1. The hue: on the wall one per panel, drifting slowly along the coast (groups of panels of one stone, with
	// transitions); on the top each big block its own.
	vec3 ht = hb < hue_shares.x ? hue_rose : (hb < hue_shares.x + hue_shares.y ? hue_bordeaux
			: (hb < hue_shares.x + hue_shares.y + hue_shares.z ? hue_green : hue_ochre));
	vec3 hue = ht;
	if (wall > 0.0) {
		float pc = 0.5 * (p_lo + p_hi);
		// The wall's own field (shore_wall.gdshader, the abscissa along the line and the depth under the lip), so
		// where a plateau crack's walls (drawn here) meet the cliff's own mesh the stone carries on (with stretches
		// of its own this shader switched hue on a straight vertical line there).
		float depth = max(lip_alt - alt, 0.0);
		float q0 = clamp((vnoise2(vec2(along / 420.0, depth / 480.0)) - 0.5) * 1.3 + 0.5
				+ (vnoise2(vec2(along / 90.0 + 13.0, depth / 140.0)) - 0.5) * 0.2, 0.0, 1.0);
		float qp = clamp(q0 + (fract(hp * 7.31) - 0.5) * 0.5, 0.0, 1.0);
		vec3 hpn = mix(mix(mix(hue_green, hue_rose, smoothstep(0.26, 0.32, qp)), hue_bordeaux, smoothstep(0.6, 0.68, qp)),
				hue_ochre, smoothstep(0.86, 0.92, qp));
		vec3 hf = mix(mix(mix(hue_green, hue_rose, smoothstep(0.1, 0.45, q0)), hue_bordeaux, smoothstep(0.5, 0.8, q0)),
				hue_ochre, smoothstep(0.8, 1.0, q0));
		vec3 hw = mix(hpn, hf, 0.25);
		// a slow light and dark down each panel
		hw *= 0.94 + 0.12 * texture(t_noise, vec3(pc / 37.0, y / 90.0, 0.53)).g;
		hue = mix(ht, hw, wall);
	}
	hue *= 0.94 + 0.12 * hs;
	hue *= 1.0 - 0.2 * recess * wall;
	// Muted: a matte stone, its hue only leaning (cible_1), not paint.
	hue = mix(vec3(dot(hue, vec3(0.333))), hue, mix(0.62, 0.9, wall));

	// 2. Faces: the wall's own normal (the line's, leaning back 4 deg), each panel and block tilted its own way; a
	// ledge under the open fractures.
	float ang = look.z;
	vec3 n_wall = normalize(vec3(-cos(ang), 0.07, sin(ang)));
	n = normalize(mix(n, n_wall, wall));
	vec2 tilt = vec2(hash2(sid + 1.0), hash2(sid + 2.0)) - 0.5;
	vec2 tp = vec2(hash2(pid + 11.0), hash2(pid + 12.0)) - 0.5;
	vec3 up = vec3(0.0, 1.0, 0.0);
	vec3 tx = normalize(abs(n.y) < 0.95 ? cross(up, n) : vec3(1.0, 0.0, 0.0));
	vec3 ty = normalize(cross(n, tx));
	float ledge = (1.0 - smoothstep(0.0, 0.12, row_f)) * wall * row_open;
	vec3 nf = normalize(n + (tx * (tp.x * 0.9 + tilt.x * 0.4) + ty * (tilt.y * 0.4 - 1.2 * ledge)) * facet_tilt * wall
			* (1.0 - smoothstep(1500.0, 4000.0, dist)));
	vec2 tb = vec2(hash2(cid + 41.0), hash2(cid + 43.0)) - 0.5;
	nf = normalize(nf + tx * tb.x * 0.15 * wall);

	// 3. Matter: the photographed rock, softened, on the three axes of the face.
	vec3 w = pow(abs(nf), vec3(6.0));
	w /= w.x + w.y + w.z;
	vec3 dn = vec3(0.0);
	float layer = hs < 0.5 ? 2.0 : 1.0;
	// On the wall the scans' beds stretched up (they read as strata across the columns otherwise).
	vec3 q = (site + vec3(31.0, 0.0, 17.0) * hb) * vec3(1.0, mix(1.0, 0.4, wall), 1.0);
	float near = 1.0 - smoothstep(80.0, 400.0, dist), mid = 1.0 - smoothstep(900.0, 3000.0, dist);
	float lum = 1.0, ao = 1.0;
	if (mid > 0.0) {
		vec2 r = scan(q, w, layer, gx, gy, 23.0, dn, 0.7 * mid);
		lum = mix(1.0, r.x, texture_contrast * 0.7 * mid);
		ao = mix(1.0, r.y, 0.5 * mid);
	}
	if (near > 0.0) {
		vec2 r = scan(q, w, layer, gx, gy, 6.5, dn, 1.0 * near);
		lum *= mix(1.0, r.x, texture_contrast * near);
		ao *= mix(1.0, r.y, 0.6 * near);
	}
	vec3 col = hue * clamp(lum, 0.45, 1.7);

	// 4. Joints: the panels' and the bands' as dark recesses, fading with the distance (a far coast in stripes
	// otherwise); the open fractures as thin dark lines, a shadow under their ledge; on the top the big and small blocks'.
	float far_k = 1.0 - 0.75 * smoothstep(500.0, 2200.0, dist) * wall;
	float jb = (1.0 - smoothstep(0.3 + pix, 0.8 + 1.2 * pix, mix(big.z, face_edge, wall))) * far_k;
	float js = (1.0 - smoothstep(0.12 + pix, 0.3 + 1.5 * pix, mix(small.z, row_edge, wall)))
			* (1.0 - smoothstep(500.0, 1300.0, dist)) * mix(1.0, row_open, wall);
	float jh = (1.0 - smoothstep(0.0, 0.1, 1.0 - row_f)) * wall * row_open * (1.0 - smoothstep(400.0, 1200.0, dist));
	float joint = max(jb * mix(0.6, 0.8, wall), max(mix(0.5, 0.35, wall) * js, 0.3 * jh));
	joint = max(joint, 0.35 * recess * wall * (1.0 - smoothstep(0.5, 3.0, col_edge)) * far_k);
	// The hollows the relief knows (DmMassifLook): cracks and corners that see little sky.
	// (On the walls DmMassifLook's 4 m grid draws them as diagonal streaks: the top only.)
	float crack = smoothstep(0.05, 0.8, -look.y) * (1.0 - wall), edge = smoothstep(0.10, 0.8, look.y) * (1.0 - wall);
	float sky = mix(look.w, 1.0, 0.6 * wall);
	col *= (1.0 - 0.72 * joint) * (1.0 - 0.45 * crack) * (1.0 + 0.10 * edge) * mix(0.55, 1.0, smoothstep(0.15, 0.7, sky));
	ao *= (1.0 - 0.5 * joint) * mix(0.45, 1.0, smoothstep(0.15, 0.75, sky));

	// 5. A few thin pale veins, crossing several faces.
	if (dist < 700.0) {
		float v1 = abs(texture(t_noise, site.yxz * vec3(1.0, 0.6, 1.0) / 31.0 + 0.11).g - 0.5);
		float v2 = abs(texture(t_noise, site.zyx / 9.0 + 0.37).b - 0.5);
		float sparse = smoothstep(0.55, 0.62, texture(t_noise, site / 90.0 + 0.71).r);
		float vw = 0.007 + 0.25 * pix / 31.0;
		float vein = max((1.0 - smoothstep(0.0, vw, v1)) * smoothstep(0.45, 0.55, texture(t_noise, site / 140.0 + 0.23).g),
				0.5 * (1.0 - smoothstep(0.0, 0.8 * vw, v2)) * sparse);
		vein *= (1.0 - smoothstep(250.0, 700.0, dist)) * (1.0 - joint);
		col = mix(col, vein_color * clamp(lum, 0.8, 1.2), vein_amount * vein);
	}

	// 6. The top's rim: the ground's own slabs, carried on from the terrain beside it.
	float top = 1.0 - smoothstep(0.35, 0.6, wall);
	float slab_joint = 0.0;
	float slab_pix = max(length(fwidth(slab_pos)), 0.002);   // in uniform flow, before the branch
	vec3 slab_dx = dFdx(slab_pos), slab_dy = dFdy(slab_pos);
	// The ground's up in the mesh's (model) frame: the line's frame's y brought back.
	vec3 slab_up = transpose(mat3(monde_vers_site)) * vec3(0.0, 1.0, 0.0);
	if (slab_prm.x > 0.0 && top > 0.0) {
		vec3 sb;
		vec3 sc = ground_slab(slab_pos, slab_up, slab_dx, slab_dy, slab_prm, slab_c0, slab_c1, slab_c2, dist, slab_pix, slab_joint, sb);
		col = mix(col, sc, top);
		ao = mix(ao, 1.0, top);
		// The rim's slabs lie as the plateau's: its up (not the worn edge's lean, which faced the low sun and drew the
		// near rim cream white), bent by the slabs' own relief (model frame -> the line's frame).
		vec3 up_site = vec3(0.0, 1.0, 0.0);
		nf = normalize(mix(nf, normalize(up_site + mat3(monde_vers_site) * sb), top));
	}

	// Set under the 16 h 30 sun, drawn back toward that look under another light (ShoreSlabBand.LIGHT_REF).
	ALBEDO = col * shore_light_comp;
	ROUGHNESS = mix(0.9, clamp(0.9 - 0.35 * slab_prm.w * (1.0 - slab_joint), 0.25, 1.0), top * step(0.001, slab_prm.x));
	SPECULAR = 0.3;
	METALLIC = 0.0;
	AO = ao;
	AO_LIGHT_AFFECT = 0.4;
	vec3 bent = normalize(nf + dn * 0.6 * (1.0 - joint) * (1.0 - top * step(0.001, slab_prm.x)));
	bent = transpose(mat3(monde_vers_site)) * bent;
	bent = mat3(MODEL_MATRIX) * bent;
	NORMAL = normalize(mat3(VIEW_MATRIX) * bent);
}
