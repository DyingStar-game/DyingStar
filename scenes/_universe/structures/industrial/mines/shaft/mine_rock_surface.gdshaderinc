// Freshly broken corundum, shared by a mine's walls (mine_corundum_rock.gdshader) and its fallen blocks
// (mine_rock_vein.gdshader). Corundum has no cleavage: it breaks uneven to conchoidal, in flat facets meeting at sharp
// edges. A massive, granular one is dull as a whole, each grain facing its own way; here and there a grain's clean
// face catches the lamp. Everything is in the mesh's own frame, in metres: no seam, no stretching on steep faces.

// Relief of the fracture: size (m) of its large facets, how far they tilt off the face, and how much smaller facets
// add to it. Higher tilt = rougher rock.
uniform float facet_size_m : hint_range(0.05, 4.0, 0.01) = 0.55;
uniform float facet_tilt : hint_range(0.0, 2.0, 0.01) = 0.42;
uniform float chip_tilt : hint_range(0.0, 2.0, 0.01) = 0.22;
// Broken stone between those facets (normal map): repeats per metre, strength (0 flat).
uniform sampler2D break_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float break_scale : hint_range(0.05, 4.0, 0.01) = 0.45;
uniform float break_strength : hint_range(0.0, 3.0, 0.01) = 1.1;
// Clean grain faces catching the light: their size (m), the share of grains that do (0..1).
uniform float grain_size_m : hint_range(0.001, 0.05, 0.001) = 0.009;
uniform float glint_share : hint_range(0.0, 0.3, 0.001) = 0.06;

vec3 mine_hash33(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}

// The facet [p] (in facets) lies on: how it tilts (-1..1 on each axis), and how far its nearest edge is (0 on it).
vec4 mine_facet(vec3 p) {
	vec3 base = floor(p - 0.5);
	float nearest = 1e3;
	float second = 1e3;
	vec3 owner = vec3(0.0);
	for (int i = 0; i < 8; i++) {
		vec3 cell = base + vec3(float(i & 1), float((i >> 1) & 1), float((i >> 2) & 1));
		vec3 away = cell + 0.5 + (mine_hash33(cell) - 0.5) * 0.9 - p;
		float distance_sq = dot(away, away);
		if (distance_sq < nearest) {
			second = nearest;
			nearest = distance_sq;
			owner = cell;
		} else if (distance_sq < second) {
			second = distance_sq;
		}
	}
	return vec4(mine_hash33(owner + 71.7) * 2.0 - 1.0, sqrt(second) - sqrt(nearest));
}

// The rock's relief at [p] (m) on a face looking to [n]: its normal, and in w how deep in a hollow the point is
// (0..1). [pixel_m]: size of a pixel there, under which facets fade out rather than sparkle.
vec4 mine_fracture(vec3 p, vec3 n, float pixel_m) {
	// Bent by a slow wave, so the edges are not ruler-straight.
	vec3 bent = p + 0.06 * sin(p.yzx * 7.3 + sin(p.zxy * 3.1) * 1.7) * facet_size_m;
	vec4 large = mine_facet(bent / facet_size_m);
	vec4 small = mine_facet(bent / (facet_size_m * 0.27) + 13.7);
	vec4 chips = mine_facet(bent / (facet_size_m * 0.08) + 41.3);
	float small_seen = 1.0 - smoothstep(0.1, 0.4, pixel_m / (facet_size_m * 0.27));
	float chips_seen = 1.0 - smoothstep(0.1, 0.4, pixel_m / (facet_size_m * 0.08));
	vec3 tilt = large.xyz * facet_tilt + (small.xyz * small_seen + chips.xyz * 0.55 * chips_seen) * chip_tilt;
	vec3 w = pow(abs(n), vec3(4.0));
	w /= w.x + w.y + w.z;
	vec3 q = p * break_scale;
	vec2 tx = texture(break_normal_tex, q.zy).xy * 2.0 - 1.0;
	vec2 ty = texture(break_normal_tex, q.xz + 0.37).xy * 2.0 - 1.0;
	vec2 tz = texture(break_normal_tex, q.xy + 0.71).xy * 2.0 - 1.0;
	tilt += (vec3(0.0, tx.y, tx.x) * w.x + vec3(ty.x, 0.0, ty.y) * w.y + vec3(tz.x, tz.y, 0.0) * w.z) * break_strength;
	tilt -= n * dot(tilt, n);
	// Few edges gape: outlined all round, the facets read as cobbles.
	float open = smoothstep(0.15, 0.75, sin(p.x * 2.3 + sin(p.y * 1.7) * 2.1) * sin(p.y * 2.9 + sin(p.z * 1.3) * 1.9) + large.x * 0.4);
	float hollow = (1.0 - smoothstep(0.0, 0.07, large.w)) * open + (1.0 - smoothstep(0.0, 0.10, small.w)) * 0.5 * open * small_seen;
	return vec4(normalize(n + tilt), clamp(hollow, 0.0, 1.0));
}

// The grain at [p] (m): the way its clean face looks (in xyz), and in w 1 on one that has such a face. None once
// grains get under a pixel, where they would only flicker.
vec4 mine_grain(vec3 p, vec3 n, float pixel_m) {
	vec3 cell = floor(p / grain_size_m);
	vec3 way = mine_hash33(cell);
	float seen = 1.0 - smoothstep(0.4, 1.0, pixel_m / grain_size_m);
	float clean = step(1.0 - glint_share, fract(way.x * 7.13 + way.y * 3.71 + way.z * 5.19)) * seen;
	return vec4(normalize(n + (way * 2.0 - 1.0) * 0.35), clean);
}
