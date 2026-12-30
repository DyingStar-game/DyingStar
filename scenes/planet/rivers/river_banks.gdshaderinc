// The banks and the beds of the rivers on the ground (RiverWater sets the uniforms): cobbles where the water runs fast, silt where it dawdles,
// a bare strip along the edge, wet at the water's reach. Read by terrain_biome.gdshaderinc, on Nova's bodies.
//
// Two square windows round the eye, fine and wide, each a map: r metres to the water's edge (under 0: in it), g the water's height (m, over
// river_bank_zero.x), b how coarse the bed is (0 silt .. 1 cobbles, 2 a marsh), a the half width (m). Two layers each, one shown (river_bank_layer: the
// fine map's, the wide one's) while the other is filled.
uniform sampler2DArray river_bank0 : filter_linear, repeat_disable;
uniform sampler2DArray river_bank1 : filter_linear, repeat_disable;
uniform vec2 river_bank_layer = vec2(0.0);
uniform vec4 river_bank_at0 = vec4(0.0);  // the window's middle as tri_pos has it (wrapped every 8192 m), its side (m, 0: off)
uniform vec4 river_bank_at1 = vec4(0.0);
uniform vec3 river_bank_mid = vec3(0.0);  // the wide one's middle, not wrapped (planet frame); both windows lie along the same axes
uniform vec3 river_bank_e1 = vec3(1.0, 0.0, 0.0);
uniform vec3 river_bank_e2 = vec3(0.0, 0.0, 1.0);
uniform vec3 river_bank_zero = vec3(0.0);  // yz: the fine one's middle from the wide one's, along the axes (m)
// Tiles of river stones and of silt: colour and height; normal (xy), roughness, shade between the stones.
uniform sampler2D river_cobble_c : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D river_cobble_n : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D river_silt_c : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D river_silt_n : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
const float RIVER_TILE_M = 2.0;  // a divisor of 8192: tri_pos comes back there
// The mountains' three rock scans (dm_rock_scans.png): normal (xy), sqrt(luminance / mean) / 2, shade.
uniform sampler2DArray river_rock : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 river_rock_color : source_color = vec3(0.45, 0.42, 0.385);


vec4 river_bank_read(vec3 at, vec3 body, out float on) {
	on = 0.0;
	vec4 m = vec4(1e4, -1e4, 0.0, 0.0);
	vec3 far_from = body - river_bank_mid;
	if (dot(far_from, far_from) > 0.5625 * river_bank_at1.w * river_bank_at1.w) {
		return m;
	}
	vec2 flat_from = vec2(dot(far_from, river_bank_e1), dot(far_from, river_bank_e2));
	if (river_bank_at1.w > 0.0) {
		vec2 q = flat_from / river_bank_at1.w;
		float k = 1.0 - smoothstep(0.42, 0.485, max(abs(q.x), abs(q.y)));
		if (k > 0.0) {
			m = textureLod(river_bank1, vec3(q + 0.5, river_bank_layer.y), 0.0);
			on = k;
		}
	}
	vec2 fine_from = abs(flat_from - river_bank_zero.yz);
	if (river_bank_at0.w > 0.0 && max(fine_from.x, fine_from.y) < 0.5 * river_bank_at0.w) {
		vec3 r = mod(at - river_bank_at0.xyz + 4096.0, 8192.0) - 4096.0;
		vec2 q = vec2(dot(r, river_bank_e1), dot(r, river_bank_e2)) / river_bank_at0.w;
		float k = 1.0 - smoothstep(0.42, 0.485, max(abs(q.x), abs(q.y)));
		if (k > 0.0) {
			m = mix(m, textureLod(river_bank0, vec3(q + 0.5, river_bank_layer.x), 0.0), k);
			on = max(on, k);
		}
	}
	return m;
}


// Both tiles at once, seen from above (the planet's up, along the axes of tri_pos): [param mixed] silt to cobbles by their heights.
void river_stones(vec3 at, vec3 up, float coarse, vec3 dx, vec3 dy, out vec3 col, out vec3 bend, out float rough, out float shade) {
	vec3 w = pow(abs(up), vec3(8.0));
	w /= w.x + w.y + w.z;
	col = vec3(0.0);
	bend = vec3(0.0);
	rough = 0.0;
	shade = 0.0;
	float sum = 0.0;
	for (int a = 0; a < 3; a++) {
		if (w[a] < 0.08) {
			continue;
		}
		vec2 uv = (a == 0 ? at.zy : a == 1 ? at.xz : at.xy) / RIVER_TILE_M;
		vec2 gx = (a == 0 ? dx.zy : a == 1 ? dx.xz : dx.xy) / RIVER_TILE_M;
		vec2 gy = (a == 0 ? dy.zy : a == 1 ? dy.xz : dy.xy) / RIVER_TILE_M;
		vec4 cc = textureGrad(river_cobble_c, uv, gx, gy);
		vec4 cs = textureGrad(river_silt_c, uv, gx, gy);
		vec4 nc = textureGrad(river_cobble_n, uv, gx, gy);
		vec4 ns = textureGrad(river_silt_n, uv, gx, gy);
		// The silt fills the hollows between the stones first.
		float k = smoothstep(-0.18, 0.18, cc.a + (coarse * 2.2 - 1.6) + 0.15 * (0.5 - cs.a));
		vec4 n = mix(ns, nc, k);
		vec2 t = n.xy * 2.0 - 1.0;
		col += w[a] * mix(cs.rgb, cc.rgb, k);
		bend += w[a] * (a == 0 ? vec3(0.0, t.y, t.x) : a == 1 ? vec3(t.x, 0.0, t.y) : vec3(t.x, t.y, 0.0));
		rough += w[a] * n.z;
		shade += w[a] * n.w;
		sum += w[a];
	}
	col /= sum;
	bend /= sum;
	rough /= sum;
	shade /= sum;
}


// A scan on the three axes: how light it is (1: its mean), its shade; [param bend] gets its relief. [param n] the ground's normal (planet frame).
vec2 river_scan(vec3 at, vec3 n, float layer, float tile, vec3 dx, vec3 dy, inout vec3 bend, float relief) {
	vec3 w = pow(abs(n), vec3(6.0));
	w /= w.x + w.y + w.z;
	vec4 sum = vec4(0.0);
	vec3 d = vec3(0.0);
	float total = 0.0;
	for (int a = 0; a < 3; a++) {
		if (w[a] < 0.16) {
			continue;
		}
		vec2 uv = (a == 0 ? at.zy : a == 1 ? at.xz : at.xy) / tile;
		vec2 gx = (a == 0 ? dx.zy : a == 1 ? dx.xz : dx.xy) / tile;
		vec2 gy = (a == 0 ? dy.zy : a == 1 ? dy.xz : dy.xy) / tile;
		vec4 t = textureGrad(river_rock, vec3(uv, layer), gx, gy);
		vec2 q = t.rg - 0.5;
		sum += t * w[a];
		d += w[a] * (a == 0 ? vec3(0.0, q.y, q.x) : a == 1 ? vec3(q.x, 0.0, q.y) : vec3(q.x, q.y, 0.0));
		total += w[a];
	}
	sum /= total;
	bend += d * (2.0 * relief / total);
	return vec2(4.0 * sum.b * sum.b, sum.a);
}


// A marsh (MarshCore), [param over] metres over its water and [param edge] from its edge: pale sand under the water with dead leaves where it
// dawdles, black earth along it, the forest's own ground on its islands. Returns lay_river_banks' answer.
uniform vec3 marsh_sand : source_color = vec3(0.62, 0.53, 0.38);
uniform vec3 marsh_earth : source_color = vec3(0.115, 0.088, 0.062);
uniform vec3 lake_silt : source_color = vec3(0.30, 0.25, 0.17);  // a lake's bed: brown silt, and the grass comes down to its water
float lay_marsh(inout vec3 albedo, inout float rough, inout float spec, inout vec3 normal, vec3 at, float over, float edge, float on,
		vec3 up, mat3 m2w_, vec3 dx, vec3 dy, bool lake) {
	float uneven = nova_noise(at / 16.0 + 2.0, 512.0) - 0.5, small = nova_noise(at / 2.0 + 5.0, 4096.0) - 0.5;
	vec3 col, bend;
	float r, shade;
	river_stones(at, up, 0.10 + 0.55 * smoothstep(0.12, 0.34, uneven), dx, dy, col, bend, r, shade);
	float grain = dot(col, vec3(0.333)) / max(dot(textureLod(river_silt_c, vec2(0.5), 12.0).rgb, vec3(0.333)), 0.01);
	float sand = smoothstep(-0.02, -0.38, over + 0.16 * small + 0.10 * uneven);
	float leaves = smoothstep(0.10, 0.30, nova_noise(at / 8.0 + 7.0, 1024.0) - 0.5 + 0.5 * small) * 0.75 * smoothstep(-1.9, -0.7, over);
	// Weed on the bed in soft dark beds, dead leaves by the piece in the earth.
	float weed = smoothstep(-0.03, 0.17, uneven + 0.40 * small) * 0.9 * smoothstep(-0.45, -1.1, over);
	float piece = smoothstep(0.16, 0.30, nova_noise(at * 6.0 + 3.0, 49152.0) - 0.5) * (0.5 + small);
	vec3 earth = marsh_earth * (lake ? 1.7 : 1.0) * mix(vec3(1.0), vec3(3.4, 2.7, 1.9), piece * (lake ? 0.5 : 1.0));
	vec3 bed = mix(earth, (lake ? lake_silt : marsh_sand) * mix(vec3(1.0), vec3(0.42, 0.36, 0.25), leaves) * mix(vec3(1.0), vec3(0.36, 0.40, 0.22), weed), sand) * clamp(grain, 0.35, 1.5) * mix(0.7, 1.0, shade);
	// Bare up to a stride from the water, then the forest's floor.
	float bare = (1.0 - smoothstep(0.9, 2.6, edge + 1.4 * small + 1.2 * uneven + (lake ? 1.3 : 0.0))) * on;
	albedo = mix(albedo, bed, bare);
	rough = mix(rough, r, bare);
	spec = mix(spec, 0.35, bare);
	bend -= up * dot(bend, up);
	normal = normalize(normal + m2w_ * bend * (0.7 * bare));
	float wet = (1.0 - smoothstep(0.03, 0.20 + 0.10 * small, over)) * (1.0 - smoothstep(0.0, 2.5, edge)) * on;
	float under = 1.0 - smoothstep(-0.05, 0.0, over);
	albedo *= mix(1.0, mix(0.55, 0.82, sand), wet);
	rough = mix(rough, mix(lake ? 0.62 : 0.35, 1.0, under), wet);  // (a lake's shore is as smooth as a road: it shone white all round)
	spec = mix(spec, mix(lake ? 0.25 : 0.5, 0.19, under), wet);
	return under * wet;
}


// Returns how far under a river's water this ground lies: 0 dry .. 1 (the rain leaves no puddle there).
float lay_river_banks(inout vec3 albedo, inout float rough, inout float spec, inout vec3 normal, vec3 body, vec3 at, float alt, float dist,
		vec3 up_world, mat3 w2m_, mat3 m2w_, float level, float face_up) {
	vec3 dx = dFdx(at), dy = dFdy(at);
	if (river_bank_at1.w <= 0.0) {
		return 0.0;
	}
	float on;
	vec4 m = river_bank_read(at, body, on);
	// ([param level], [param face_up]: how level the ground is by its corners' normals, and the face drawn. A small cliff is one face high: its
	// corners' normals are half the level ground's. The level faces that touch it have some of its rock too, or their edges would show.)
	float upright = min(level, mix(level, face_up, 0.75));
	float touch = (face_up - level) * (1.0 - smoothstep(250.0, 450.0, dist));
	float crag = 0.0;
	if (on > 0.0 && (upright < 0.80 || touch > 0.04) && m.r < 110.0) {
		// The cliffs a river falls from: nothing grows there, bare rock in rough beds, black with spray by the water.
		float loose = nova_noise(at / 16.0 + 3.0, 512.0) - 0.5;
		float broken = nova_noise(at / 4.0 + 5.0, 2048.0) - 0.5;
		crag = max(smoothstep(0.73, 0.62, upright + 0.16 * loose), smoothstep(0.07, 0.17, touch + 0.12 * loose + 0.10 * broken));
		crag *= on * (1.0 - smoothstep(70.0, 110.0, m.r));
		if (crag > 0.003) {
			vec3 n = w2m_ * normal, bend = vec3(0.0);
			vec2 far_scan = river_scan(at, n, 2.0, 32.0, dx, dy, bend, 1.1);
			// Seen close its grain; from afar the great shapes of another scan, or the tiles would show.
			bool away = dist > 160.0;
			float own = away ? smoothstep(160.0, 260.0, dist) : 1.0 - smoothstep(60.0, 160.0, dist);
			vec2 near_scan = vec2(1.0);
			if (own > 0.02) {
				near_scan = mix(near_scan, river_scan(at, n, away ? 0.0 : 1.0, away ? 117.0 : 8.0, dx, dy, bend, 0.9 * own), own);
			}
			far_scan = mix(far_scan, vec2(1.0), away ? 0.6 * own : 0.0);
			float beds = nova_noise(vec3(alt / 4.0 + 1.5 * loose, 7.0, 11.0), 4096.0);
			vec3 col = river_rock_color * mix(far_scan.x, near_scan.x, 0.55) * mix(0.72, 1.18, beds) * mix(0.55, 1.0, far_scan.y * near_scan.y);
			float spray = 1.0 - smoothstep(2.0, 6.0 + 0.5 * m.a, m.r + 5.0 * loose);
			albedo = mix(albedo, min(col, vec3(0.8)) * mix(1.0, 0.45, spray), crag);
			rough = mix(rough, mix(0.92, 0.38, spray), crag);
			spec = mix(spec, mix(0.25, 0.5, spray), crag);
			bend -= n * dot(bend, n);
			normal = normalize(normal + m2w_ * bend * crag);
		}
	}
	float reach = clamp(0.30 * m.a, 1.2, 16.0);
	if (on <= 0.0 || m.r > reach * 2.8 + 3.0) {
		return 0.0;
	}
	float over = alt - river_bank_zero.x - m.g;  // over the water (m)
	if (m.b > 1.5) {
		return lay_marsh(albedo, rough, spec, normal, at, over, m.r, on, w2m_ * up_world, m2w_, dx, dy, m.b > 2.5);
	}
	if (over < -4.0 && on > 0.99 && m.r < 0.0) {
		// Nothing of a bed as deep is seen through a river's water: its colour is enough.
		albedo = textureLod(river_silt_c, vec2(0.5), 12.0).rgb * 0.5;
		rough = 1.0;
		spec = 0.19;
		return 1.0;
	}
	float uneven = nova_noise(at / 32.0, 256.0) - 0.5, small = nova_noise(at / 4.0 + 5.0, 2048.0) - 0.5;
	// Here a wide bar, there the grass comes down to the water.
	float bar = smoothstep(0.30, 0.72, nova_noise(at / 128.0 + 9.0, 64.0) + 0.45 * uneven);
	float strip = reach * (0.22 + 2.1 * bar) * (1.0 + 0.9 * uneven) + 1.2 * small;
	// Bare: in the water, along its edge, and as high as its floods come.
	float bare = (1.0 - smoothstep(strip * 0.55, strip, m.r + 0.8 * small)) * (1.0 - smoothstep(0.5, 1.1, over / (0.5 + 0.05 * m.a) + 0.5 * small));
	// (Lower than the water but well out of it: beside a fall. No bed there, and none on bare rock.)
	bare = max(bare, (1.0 - smoothstep(-0.10, 0.12, over)) * (1.0 - smoothstep(0.5, 3.0, m.r))) * on * (1.0 - crag);
	if (bare > 0.003) {
		vec3 up = w2m_ * up_world;
		float steep = 1.0 - clamp(dot(normal, up_world), 0.0, 1.0);
		float coarse = clamp(m.b + 0.5 * uneven + 0.35 * small + 0.6 * smoothstep(0.02, 0.15, steep), 0.0, 1.0);
		vec3 col, bend;
		float r, shade;
		river_stones(at, up, coarse, dx, dy, col, bend, r, shade);
		// A touch of the land the river runs through.
		col = mix(col, col * albedo / max(dot(albedo, vec3(0.333)), 0.02), 0.25);
		albedo = mix(albedo, col * mix(0.55, 1.0, shade), bare);
		rough = mix(rough, r, bare);
		spec = mix(spec, 0.4, bare);
		bend -= up * dot(bend, up);
		normal = normalize(normal + m2w_ * bend * (0.9 * bare));
	}
	// Wet: under the water and a hand over it, soaked up a little farther.
	float wet = (1.0 - smoothstep(0.04, 0.22 + 0.10 * small, over)) * (1.0 - smoothstep(0.0, 2.5, m.r)) * on;
	albedo *= mix(1.0, 0.52, wet);
	float under = 1.0 - smoothstep(-0.05, 0.0, over);
	rough = mix(rough, mix(0.32, 1.0, under), wet);
	spec = mix(spec, mix(0.5, 0.19, under), wet);
	return under * wet;
}
