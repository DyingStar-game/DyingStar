// An Earth-like massif (DmMassifShape.SetEarth, DmEarth), on its fine mesh (DmFineField): what a real high mountain
// wears, each where it belongs. Bare rock on what is steep, broken as on any Dying Mountain massif (dm_massif.gdshader);
// scree under it, at the slope loose stones hold; alpine meadow and heath below the tree line; snow above its own line,
// lower on the shady side and in the couloirs, never on a wall; glaciers and river beds where the ice and the water that
// carved the relief ran.
//
// The mesh is coarse from afar (64 to 256 m a cell past 5 km): the relief's own picture (t_relief_normal, 25 m) gives
// the slopes there, the same ones DmMassifShape works out.
shader_type spatial;

uniform sampler2DArray t_rock : filter_linear_mipmap, repeat_enable;   // three scans: normal xy, sqrt(luminance / mean) / 2, occlusion
uniform sampler3D t_noise : filter_linear_mipmap, repeat_enable;       // four independent noises, mean 0.5
uniform sampler3D t_blocks : filter_linear_mipmap, repeat_enable;      // broken rock: how deep it lies
uniform sampler3D t_block_id : filter_nearest, repeat_enable;          // and the block's number
uniform sampler2D t_grass : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D t_gravel : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D t_pebbles : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D t_relief_normal : filter_linear_mipmap_anisotropic, repeat_enable;   // the carved relief: normal (east, north)
uniform sampler2D t_relief_mask : filter_linear_mipmap_anisotropic, repeat_enable;     // ice over 0.5, river bed under; sky seen

uniform sampler2D t_relief_height : filter_linear_mipmap, repeat_enable;               // its height (m), for the shadows it throws

global uniform int planet_hex_quality;     // the player's "Ground quality": 2 = the rock is searched in depth

uniform vec4 window = vec4(0.0, 0.0, 1.0, 0.0);   // where the massif reads the relief (share of its square), cos, sin
uniform float relief_side = 102400.0;             // side of the relief's square (m)
uniform float tall = 1.0;                         // the massif's heights over the relief's
uniform float planet_radius = 5875000.0;
uniform float snow_m = 3000.0;                    // altitude of the lasting snow (m), on an even slope
uniform float tree_m = 2100.0;                    // altitude of the tree line (m)
uniform float sun_south = 1.0;                    // 1 north of the equator: the sun stands south; -1 south of it
uniform mat3 joints = mat3(1.0);
uniform mat4 monde_vers_site = mat4(1.0);         // mesh frame -> site frame: x east, y up, z south
uniform vec3 massif_offset = vec3(0.0);           // where this massif reads the noise
uniform float relief_steps = 8.0;
uniform vec3 bounce = vec3(0.062, 0.071, 0.086);  // light sent back into the shade, for a sun of 1 facing the rock

uniform vec3 rock_dark : source_color = vec3(0.31, 0.31, 0.32);
uniform vec3 rock_grey : source_color = vec3(0.47, 0.465, 0.46);
uniform vec3 rock_pale : source_color = vec3(0.62, 0.61, 0.59);
uniform vec3 rock_rust : source_color = vec3(0.52, 0.42, 0.33);
uniform float rust_share = 0.3;
uniform vec3 stone : source_color = vec3(0.43, 0.42, 0.40);        // scree
uniform vec3 silt : source_color = vec3(0.45, 0.445, 0.42);         // river bed
uniform vec3 meadow : source_color = vec3(0.29, 0.345, 0.165);
uniform vec3 heath : source_color = vec3(0.225, 0.27, 0.14);
uniform vec3 tundra : source_color = vec3(0.43, 0.39, 0.24);
uniform vec3 snow : source_color = vec3(0.93, 0.945, 0.965);
uniform vec3 ice : source_color = vec3(0.60, 0.72, 0.78);
uniform vec3 water : source_color = vec3(0.20, 0.33, 0.34);
uniform float flow = 1.0;          // 0: its river beds are dry
uniform float cling = 0.0;         // 1: what grows holds on slopes twice as steep (jungle), 0 as on a high mountain
uniform vec2 layers = vec2(0.0, 60.0);     // rock laid in beds: how much their colours show, and their thickness (m)

#define GRASS_OWN_NOISE
#include "res://scenes/planet/nova/grass/grass_floor.gdshaderinc"
uniform vec3 star_dir_world = vec3(0.0, 1.0, 0.0);  // the sun's, for the grass of the country around (GrassKeeper)
instance uniform vec4 country_ids = vec4(0.0);      // the Nova variants at the tile's corners: south-west, south-east, north-west, north-east
instance uniform float country_m = 256.0;           // its side (m)
instance uniform vec3 country_at = vec3(0.0);       // where it stands in the ground's pattern (the terrain's chunk_origin_mod)
instance uniform vec3 dm_tile_origin = vec3(0.0);
// Its shape: 0 its own, 1 the one it has in the coarser tile that holds it (dm_fine_swap.gd): CUSTOM1, how much higher each vertex
// is there (m) and its normal; CUSTOM2, its look.
instance uniform float dm_coarser = 0.0;

varying vec3 site;
varying vec3 in_tile;
varying vec3 n_site;
varying vec4 look;      // DmMassifLook: height (m), crack -1 / edge 1, the block's number, share of the sky seen
varying vec3 plain;     // the colour of the plain around the massif
varying float rise;     // 0 at the massif's rim, 1 in its heart

varying vec3 f_at;
varying vec3 f_n;
varying vec3 f_amp;
varying vec3 f_lod;
varying float f_depth;
varying float f_shade;
varying float f_open;   // how much of what is around the pixel sees (its occlusion)
varying vec3 f_relief;  // where the pixel reads the carved relief, and its height there over the relief's

void vertex() {
	look = CUSTOM0;
	if (dm_coarser > 0.0) {
		vec3 up = normalize((monde_vers_site * vec4(VERTEX + dm_tile_origin, 1.0)).xyz + vec3(0.0, planet_radius, 0.0));
		VERTEX += transpose(mat3(monde_vers_site)) * up * (CUSTOM1.x * dm_coarser);
		NORMAL = normalize(mix(NORMAL, CUSTOM1.yzw, dm_coarser));
		look = mix(look, CUSTOM2, dm_coarser);
	}
	site = (monde_vers_site * vec4(VERTEX + dm_tile_origin, 1.0)).xyz;
	in_tile = mat3(monde_vers_site) * VERTEX;
	n_site = mat3(monde_vers_site) * NORMAL;
	rise = COLOR.r;
	plain = COLOR.gba;
}

vec4 noise(vec3 p, float period) {
	return texture(t_noise, p / period + massif_offset);
}

// One of the scans on the three axes (dm_massif.gdshader): relative luminance and occlusion; dn gets its relief.
vec2 scan(vec3 p, vec3 from, vec3 w, float layer, vec3 gx, vec3 gy, float tile, inout vec3 dn, float relief) {
	p = p / tile + fract(from / tile);
	gx /= tile;
	gy /= tile;
	vec4 sum = vec4(0.0);
	vec3 d = vec3(0.0);
	float total = 0.0;
	if (w.x > 0.12) {
		vec4 t = textureGrad(t_rock, vec3(p.z, -p.y, layer), vec2(gx.z, -gx.y), vec2(gy.z, -gy.y));
		sum += t * w.x; total += w.x;
		d += vec3(0.0, t.g - 0.5, t.r - 0.5) * w.x;
	}
	if (w.y > 0.12) {
		vec4 t = textureGrad(t_rock, vec3(p.xz, layer), gx.xz, gy.xz);
		sum += t * w.y; total += w.y;
		d += vec3(t.r - 0.5, 0.0, t.g - 0.5) * w.y;
	}
	if (w.z > 0.12) {
		vec4 t = textureGrad(t_rock, vec3(p.x, -p.y, layer), vec2(gx.x, -gx.y), vec2(gy.x, -gy.y));
		sum += t * w.z; total += w.z;
		d += vec3(t.r - 0.5, t.g - 0.5, 0.0) * w.z;
	}
	sum /= total;
	dn += d * (2.0 * relief / total);
	return vec2(4.0 * sum.b * sum.b, sum.a);
}

const vec3 SIDE = vec3(236.0, 71.0, 21.7);
const vec3 FLAT = vec3(0.80, 1.55, 1.0);

vec3 in_large(vec3 j) { return j / SIDE.x; }
vec3 in_mid(vec3 j, float place) { return j.zyx / SIDE.y + 0.37 * place; }
vec3 in_small(vec3 j, float place) { return vec3(0.8 * j.x - 0.6 * j.z, j.y, 0.6 * j.x + 0.8 * j.z) / SIDE.z + 0.61 * place; }

float coarse(vec3 j, vec3 amp, vec3 lod) {
	float d = amp.x * textureLod(t_blocks, in_large(j), lod.x).r;
	if (amp.y > 0.02) d += amp.y * textureLod(t_blocks, in_mid(j, 1.0), lod.y).r;
	return d;
}

float deep(vec3 j, vec3 amp, vec3 lod) {
	float d = coarse(j, amp, lod);
	if (amp.z > 0.02) d += amp.z * textureLod(t_blocks, in_small(j, 1.0), lod.z).r;
	return d;
}

mat3 in_flat() {
	return mat3(vec3(FLAT.x, 0.0, 0.0), vec3(0.0, FLAT.y, 0.0), vec3(0.0, 0.0, FLAT.z)) * joints;
}

mat3 view_to_site(mat4 inv_view, mat4 model) {
	return mat3(monde_vers_site) * transpose(mat3(model)) * mat3(inv_view);
}

// A ground photograph seen from above, as relative luminance: near and wide, so its square never shows.
float grain(sampler2D t, vec3 origin, float size, float mean, float dist) {
	const vec3 lum = vec3(0.299, 0.587, 0.114);
	vec2 at = in_tile.xz / size + fract(origin.xz / size);
	float near = dot(texture(t, at).rgb, lum) / mean, wide = dot(texture(t, mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * at * 0.13).rgb, lum) / mean;
	// By patches, the same photograph turned and larger.
	float other = dot(texture(t, mat2(vec2(0.45, 0.6), vec2(-0.6, 0.45)) * at + 0.37).rgb, lum) / mean;
	near = mix(near, other, smoothstep(0.44, 0.56, noise(vec3(in_tile.x, 0.0, in_tile.z) + fract(origin / 420.0) * 420.0, 14.0).g));
	return mix(near, 1.0, smoothstep(30.0, 260.0, dist)) * mix(wide, 1.0, 0.45 + 0.55 * smoothstep(900.0, 5000.0, dist));
}

void fragment() {
	float dist = length(VERTEX);
	vec3 gx = dFdx(site), gy = dFdy(site), origin = mat3(monde_vers_site) * dm_tile_origin;

	// The carved relief under this pixel.
	vec2 p = vec2(site.x, -site.z) * (planet_radius / (planet_radius + site.y));
	vec2 uv = window.xy + vec2(window.z * p.x - window.w * p.y, window.w * p.x + window.z * p.y) / relief_side;
	f_relief = vec3(uv, tall * rise);
	vec2 e = texture(t_relief_normal, uv).rg * 2.0 - 1.0;
	e *= -tall * rise / sqrt(max(1.0 - dot(e, e), 0.03));
	vec3 n_far = normalize(vec3(-(window.z * e.x + window.w * e.y), 1.0, window.z * e.y - window.w * e.x));
	vec4 wide = noise(site, 1900.0);
	vec4 mid = noise(site.zxy, 240.0);
	vec4 fine = noise(site.yzx, 37.0);
	// The rivers wander between the points of the picture.
	vec2 mask = texture(t_relief_mask, uv + ((mid.ba - 0.5) * 170.0 + (fine.ba - 0.5) * 30.0) / relief_side).rg;
	float far = smoothstep(1800.0, 6500.0, dist);
	vec3 n = normalize(mix(normalize(n_site), n_far, far));
	float sky = mix(look.w, min(look.w, mask.g + 0.12), far);

	float h = look.x, edge = smoothstep(0.10, 0.8, look.y), crack = smoothstep(0.05, 0.8, -look.y), block = look.z;
	float alt = site.y + dot(site.xz, site.xz) / (2.0 * planet_radius);
	vec3 w = pow(abs(n), vec3(6.0));
	w /= w.x + w.y + w.z;

	// 0. The broken rock (dm_massif.gdshader): the ray goes on into the stone until it meets a block or a crack.
	float bare = 1.0 - smoothstep(0.60 - 0.34 * cling, 0.80 - 0.30 * cling, n.y + 0.10 * (mid.r - 0.5) - 0.10 * edge
			+ cling * (0.30 * (fine.b - 0.5) + 0.25 * (mid.a - 0.5)));
	float walls = mix(0.10, 1.0, bare) * mix(0.55, 1.15, smoothstep(0.3, 0.7, mid.a)) * smoothstep(8.0, 70.0, h);
	vec3 amp = vec3(6.5, 2.6, 0.75) * walls * (1.0 - smoothstep(vec3(3000.0, 1200.0, 250.0), vec3(9000.0, 3000.0, 700.0), vec3(dist)));
	amp.x *= mix(1.0, 0.35, smoothstep(700.0, 2400.0, dist)) * mix(0.7, 1.15, smoothstep(0.38, 0.62, wide.b));
	float reach = amp.x + amp.y + amp.z, march = 0.0, shade = 0.0, under = 0.0, hollow = 0.0, num = 0.5;
	vec3 ground = site, at_tile = in_tile, n_rock = n;
	if (reach > 0.03) {
		mat3 to_joints = in_flat();
		vec3 lod = max(log2(vec3(max(length(gx), length(gy)) * 1.2 * 128.0) / SIDE), vec3(0.0));
		vec3 start = to_joints * site, at_rock = start;
		shade = planet_hex_quality >= 2 ? (1.0 - smoothstep(700.0, 1100.0, dist)) * smoothstep(0.3, 0.8, reach) : 0.0;
		march = shade * smoothstep(8.0, 32.0, dist / reach);
		if (march > 0.0) {
			vec3 ray = view_to_site(INV_VIEW_MATRIX, MODEL_MATRIX) * (-VIEW);
			float facing = max(dot(ray, -n), 0.28);
			float count = ceil(mix(relief_steps, 4.0, max(smoothstep(80.0, 600.0, dist), smoothstep(0.45, 1.0, facing) * 0.5)));
			vec3 go = ray * (march / facing), dir = to_joints * go;
			float part = (amp.x + amp.y) / count, at = 0.0, before = 0.0;
			for (float i = 0.0; i < count; i += 1.0) {
				at += part;
				float now = coarse(start + dir * at, amp, lod);
				if (at >= now) {
					float over = at - now, left = max(before - (at - part), 0.0);
					at -= part * over / max(over + left, 1e-3);
					break;
				}
				before = now;
			}
			ground = site + go * at;
			at_tile = in_tile + go * at;
			at_rock = start + dir * at;
		}
		under = deep(at_rock, amp, lod);
		float s = clamp(dist * 0.0022, 0.10, 8.0);
		vec3 tx = normalize(cross(n, abs(n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0))), ty = cross(n, tx);
		n_rock = normalize(n + (tx * (deep(at_rock + to_joints * tx * s, amp, lod) - under)
				+ ty * (deep(at_rock + to_joints * ty * s, amp, lod) - under)) / s);
		hollow = (under - amp.z * 0.41 - coarse(at_rock, amp, lod + 3.5)) / max(0.30 * reach, 0.05);
		if (dist < 2600.0) {
			vec3 off = 1.6 * (noise(ground, 5.0).rgb - 0.5) * 1.6;
			num = textureLod(t_block_id, in_mid(at_rock + off, 1.0), 0.0).r;
		}
		f_lod = lod;
		f_at = at_rock;
		block = mix(block, num, 0.18 * smoothstep(0.1, 0.6, walls));
	}
	f_n = n; f_amp = amp; f_depth = under; f_shade = shade;

	// 1. Rock: each block its own grey, rust in patches, black where water runs and the sky is hidden.
	float t = 0.5 + (block - 0.5) * mix(0.3, 1.0, bare) + 0.30 * (wide.g - 0.5)
			+ bare * (0.34 * (mid.r - 0.5) + 0.14 * (fine.r - 0.5) * (1.0 - smoothstep(500.0, 2500.0, dist)));
	float dark = 1.0 - smoothstep(0.30, 0.46, t), pale = smoothstep(0.54, 0.70, t);
	float rust = smoothstep(0.0, 0.16, wide.r + 0.28 * (block - 0.5) + 0.22 * (mid.b - 0.5) + 0.10 * (fine.g - 0.5)
			- mix(0.88, 0.50, rust_share));
	vec3 rock = mix(mix(rock_grey, rock_dark, dark), rock_pale, pale);
	rock = mix(rock, rock_rust * (0.75 + 0.5 * block), 0.55 * rust * (1.0 - 0.6 * dark));
	if (layers.x > 0.0) {
		// Beds of rock, each its own colour, one over the other: the same from one wall to the next.
		float at = site.y + 60.0 * (wide.a - 0.5) + 9.0 * (mid.g - 0.5);
		vec3 bed = vec3(0.31, at / (layers.y * 11.0), 0.63), bx = vec3(0.0, dFdx(site.y) / (layers.y * 11.0), 0.0), by = vec3(0.0, dFdy(site.y) / (layers.y * 11.0), 0.0);
		vec2 tone = textureGrad(t_noise, bed + massif_offset.yzx, bx, by).rg;
		vec3 beds = mix(rock_rust, rock_pale, smoothstep(0.40, 0.60, tone.x)) * (0.72 + 0.56 * smoothstep(0.36, 0.64, tone.y));
		rock = mix(rock, beds * (0.85 + 0.3 * block), layers.x);
	}
	float pick = 0.3 + 0.4 * num, kind = t < 0.5 ? (dark > pick ? 0.0 : 2.0) : (pale > pick ? 1.0 : 2.0);
	float spin = (num - 0.5) * 2.2;
	mat3 own = mat3(vec3(cos(spin), sin(spin), 0.0), vec3(-sin(spin), cos(spin), 0.0), vec3(0.0, 0.0, 1.0))
			* mat3(vec3(1.0, 0.0, 0.0), vec3(0.0, cos(spin), sin(spin)), vec3(0.0, -sin(spin), cos(spin)));
	w = pow(abs(own * normalize(mix(n, n_rock, march))), vec3(6.0));
	w /= w.x + w.y + w.z;
	float size = mix(0.8, 1.35, fract(num * 7.3));
	vec3 q = own * at_tile * size, from = own * origin * size + 40.0 * num;
	gx = 1.4 * (own * gx); gy = 1.4 * (own * gy);
	float near = 1.0 - smoothstep(60.0, 320.0, dist), middle = 1.0 - smoothstep(700.0, 2600.0, dist),
			away = smoothstep(250.0, 900.0, dist) * (1.0 - smoothstep(3500.0, 12000.0, dist));
	vec3 dn = vec3(0.0);
	float lum = 1.0, ao = 1.0;
	if (away > 0.0) {
		vec2 r = scan(q, from, w, kind, gx, gy, 57.0, dn, 0.7 * away);
		lum = mix(1.0, r.x, 0.45 * away);
		ao = mix(1.0, r.y, 0.4 * away);
	}
	if (middle > 0.0) {
		vec2 r = scan(q, from, w, kind, gx, gy, 17.0, dn, 1.1 * middle);
		lum *= mix(1.0, r.x, 0.55 * middle);
		ao *= mix(1.0, r.y, 0.8 * middle);
	}
	if (near > 0.0) {
		vec2 r = scan(q, from, w, kind, gx, gy, 4.3, dn, 1.3 * near);
		lum *= mix(1.0, r.x, 0.9 * near);
		ao *= mix(1.0, r.y, 0.9 * near);
	}
	dn = transpose(own) * dn;
	rock *= clamp(lum, 0.12, 2.4);
	float shut = smoothstep(0.0, 1.0, hollow) * smoothstep(0.03, 0.3, walls);
	rock *= (1.0 - 0.55 * shut) * (1.0 + 0.22 * smoothstep(0.1, 0.9, -hollow) * walls) * (1.0 + 0.3 * (num - 0.5) * min(walls, 1.0));
	ao *= 1.0 - 0.6 * shut;
	rock *= (1.0 + 0.25 * edge) * (1.0 - 0.5 * crack) * mix(0.55, 1.05, smoothstep(0.15, 0.7, sky));
	float steep = 1.0 - smoothstep(0.35, 0.70, n.y);
	if (steep > 0.0) {
		float streak = textureGrad(t_noise, vec3(site.x / 70.0, site.y / 900.0, site.z / 70.0) + massif_offset + 0.5,
				dFdx(site) / vec3(70.0, 900.0, 70.0), dFdy(site) / vec3(70.0, 900.0, 70.0)).a;
		rock *= mix(1.0, mix(0.55, 1.08, smoothstep(0.40, 0.56, streak)), 0.7 * steep);
	}

	// 2. What lies on the gentler slopes, from the valley up: meadow, heath, dry alpine turf, bare stones.
	float ragged = 0.55 * (wide.b - 0.5) + 0.30 * (mid.b - 0.5) + 0.15 * (fine.b - 0.5);     // about -0.3 to 0.3
	float shady = -n.z * sun_south;                                                          // 1 = turned away from the sun
	float up = alt - tree_m + 900.0 * ragged + 250.0 * shady;                                // over the tree line (m)
	float turf = 1.0 - smoothstep(500.0, 900.0, up), dry = smoothstep(-150.0, 550.0, up);
	vec3 green = mix(meadow, heath, smoothstep(-0.08, 0.20, 0.45 * (mid.g - 0.5) + 0.5 * (wide.a - 0.5) + 0.35 * (fine.b - 0.5) + 0.10 * shady) * (1.0 - 0.7 * dry));
	green = mix(green, tundra, dry * (0.55 + 0.9 * (fine.a - 0.5))) * (0.85 + 0.6 * (fine.r - 0.5));
	float grass_lum = grain(t_grass, origin, 3.1, 0.235, dist);
	green *= mix(1.0, grass_lum, 0.85);
	float loose_lum = grain(t_gravel, origin, 4.7, 0.245, dist);
	vec3 loose = stone * (0.85 + 0.5 * (mid.a - 0.5) + 0.3 * (fine.g - 0.5)) * mix(1.0, loose_lum, 0.9);
	float scree = max(1.0 - turf, smoothstep(0.90, 0.82, n.y + 0.16 * (fine.a - 0.5) + 0.12 * (mid.g - 0.5)) * smoothstep(-900.0, 100.0, up));
	// Fallen rock at the foot of the walls, by the rule that lays the blocks there (DmMassifShape.Talus): bare stones, all sizes.
	float talus = 0.0, climb = length(e);
	if (climb > 0.12 && climb < 0.95 && bare < 0.99 && dist < 14000.0) {
		vec2 way = e / climb / relief_side;
		float before = textureLod(t_relief_height, uv, 0.0).r, wall = 0.0, from = 0.0;
		for (float to = 60.0; to < 310.0; to += to < 100.0 ? 90.0 : 150.0) {
			float there = textureLod(t_relief_height, uv + way * to, 0.0).r;
			wall = max(wall, (there - before) / (to - from));
			before = there;
			from = to;
		}
		talus = smoothstep(0.12, 0.30, climb) * (1.0 - smoothstep(0.74, 0.95, climb)) * smoothstep(0.80, 1.15, wall * f_relief.z);
		talus = smoothstep(0.25, 0.55, talus + 0.5 * (mid.a - 0.5) + 0.5 * (fine.b - 0.5)) * (1.0 - 0.75 * cling);
	}
	vec3 soil = mix(green, loose, scree);
	// Towards its edge the massif wears the ground of the country around it, more and more, over kilometres.
	vec3 country = plain * (0.9 + 0.2 * fine.r) * mix(1.0, plain.g > plain.r ? grass_lum : loose_lum, 0.6);
	// Where the country wears grass, the colour the terrain has there (grass_floor.gdshaderinc).
	vec2 in_country = clamp(vec2(in_tile.x, -in_tile.z) / country_m, 0.0, 1.0);
	vec3 looks = normalize(mat3(INV_VIEW_MATRIX) * VERTEX), up_world = normalize(mat3(MODEL_MATRIX) * (vec3(0.0, 1.0, 0.0) * mat3(monde_vers_site)));
	vec4 grass = grass_seen(plain, vec4((1.0 - in_country.x) * (1.0 - in_country.y), in_country.x * (1.0 - in_country.y),
			(1.0 - in_country.x) * in_country.y, in_country.x * in_country.y), country_ids, dist, n.y, alt,
			country_at + in_tile * mat3(monde_vers_site), dot(up_world, star_dir_world),
			pow(clamp(dot(looks, star_dir_world), 0.0, 1.0), 4.0), max(-dot(looks, up_world), 0.0));
	country = mix(country, grass.rgb, grass.a);
	soil = mix(country, soil, smoothstep(0.10, 0.80, rise + 0.9 * ragged));
	if (talus > 0.0) {
		// Gravel, and from afar the stones half a metre wide that are only laid near the viewer.
		float stones = mix(loose_lum, grain(t_pebbles, origin, 19.0, 0.205, 0.25 * dist), 0.70 * smoothstep(60.0, 220.0, dist));
		soil = mix(soil, mix(stone, rock_grey, 0.5) * (0.80 + 0.5 * (mid.a - 0.5) + 0.5 * (fine.g - 0.5)) * mix(1.0, stones, 0.9), talus);
	}
	float rocky = bare;
	vec3 col = mix(soil, rock, rocky);
	float rough = mix(0.95, 0.86, rocky), soft = 1.0 - rocky, spec = 0.35;

	// 3. River bed: washed stones, and the milky water of the glaciers where the river is large.
	float bed = (0.5 - mask.r) * 2.0 * rise;
	if (bed > 0.02) {
		float gravel = smoothstep(0.12, 0.42, bed + 0.5 * (fine.r - 0.5) + 0.5 * (mid.r - 0.5)) * smoothstep(0.90, 0.96, n.y);
		col = mix(col, silt * mix(1.0, grain(t_pebbles, origin, 3.7, 0.205, dist), 0.9), gravel);
		float wet = smoothstep(0.52, 0.62, bed + 0.35 * (mid.r - 0.5) + 0.2 * (fine.g - 0.5)) * gravel * flow;
		col = mix(col, water, wet);
		rough = mix(rough, 0.12, wet);
		spec = mix(spec, 0.5, wet);
		soft = max(soft, gravel);
	}

	// 4. Ice: blue-grey and dirty low down, cut by crevasses, under the snow higher up.
	float glacier = smoothstep(0.52, 0.62, mask.r + 0.05 * (fine.g - 0.5)) * smoothstep(0.5, 0.9, rise);
	float cold = alt - snow_m + 700.0 * ragged + 420.0 * shady + 350.0 * (0.62 - sky);       // over the snow line (m)
	vec3 n_top = mix(n_rock, n, soft);
	if (glacier > 0.0) {
		float split = abs(noise(site.xzy * vec3(1.0, 1.0, 2.2), 95.0).g - 0.5);
		float open = (1.0 - smoothstep(0.012, 0.045, split)) * (1.0 - smoothstep(2500.0, 7000.0, dist));
		vec3 body = ice * (0.80 + 0.5 * (mid.g - 0.5) + 0.3 * (fine.b - 0.5));
		body = mix(body, stone * 0.8, smoothstep(0.52, 0.62, wide.a + 0.4 * (mid.b - 0.5)) * 0.6 * (1.0 - smoothstep(-400.0, 100.0, cold)));
		body = mix(body, vec3(0.03, 0.12, 0.20), 0.8 * open);
		col = mix(col, body, glacier);
		rough = mix(rough, 0.45, glacier);
		soft = max(soft, glacier);
		rocky *= 1.0 - glacier;
		cold += 450.0 * glacier;
	}

	// 5. Snow: it holds up to a slope, more of it the higher; it slides off the walls and stays in the couloirs.
	vec3 lie = normalize(mix(n, n_rock, 0.45 * rocky));
	float hold = mix(0.74, 0.50, smoothstep(0.0, 1100.0, cold)) - 0.10 * crack + 0.06 * edge;
	float white = smoothstep(-160.0, 320.0, cold + 260.0 * (fine.r - 0.5))
			* smoothstep(hold - 0.05, hold + 0.06, lie.y + 0.07 * (fine.r - 0.5) + 0.05 * (mid.a - 0.5));
	// A dusting on the ledges of the walls higher up.
	white = max(white, 0.65 * smoothstep(300.0, 1300.0, cold) * smoothstep(0.42, 0.75, n_rock.y + 0.3 * (fine.g - 0.5)) * rocky
			* smoothstep(0.42, 0.60, mid.r + 0.5 * (wide.b - 0.5) + 0.35 * (n.y - 0.35)));
	col = mix(col, snow * (0.96 + 0.08 * (fine.a - 0.5)), white);
	rough = mix(rough, 0.72, white);
	soft = max(soft, white);
	ao = mix(ao, 1.0, 0.8 * white);

	// 6. The foot fades into the plain's colour.
	float foot = 1.0 - smoothstep(4.0, 26.0, h + 12.0 * (fine.g - 0.5));
	ALBEDO = mix(col, plain * (0.9 + 0.2 * fine.r), foot * (1.0 - white));
	ALBEDO = mix(ALBEDO, grass.rgb, grass.a * foot * (1.0 - white));
	ROUGHNESS = rough;
	SPECULAR = spec;
	METALLIC = 0.0;
	f_open = mix(ao * mix(0.30, 1.0, smoothstep(0.1, 0.8, sky)), 1.0, foot);
	AO = f_open;
	AO_LIGHT_AFFECT = 0.25;
	vec3 bent = normalize(mix(n_rock, n, max(foot, 0.85 * soft)) + dn * (1.0 - 0.85 * soft) * (1.0 - foot));
	NORMAL = normalize(mat3(VIEW_MATRIX) * mat3(MODEL_MATRIX) * (transpose(mat3(monde_vers_site)) * bent));
}

// The share of the sun the mountains let through: the shadow maps stop a few hundred metres away, a summit's shadow
// goes on for kilometres. A walk towards the sun over the carved relief, its steps longer and its heights smoother
// the further it goes.
float over_the_ridges(vec3 to) {
	float flat_way = max(length(to.xz), 1e-3), climb = to.y / flat_way, lit = 1.0;
	vec2 way = vec2(to.x, -to.z) / flat_way;
	way = vec2(window.z * way.x - window.w * way.y, window.w * way.x + window.z * way.y) / relief_side;
	float from = textureLod(t_relief_height, f_relief.xy, 0.0).r;
	for (float r = 130.0; r < 15000.0; r *= 1.24) {
		float ridge = (textureLod(t_relief_height, f_relief.xy + way * r, log2(max(r / 420.0, 1.0))).r - from) * f_relief.z;
		lit = min(lit, 1.0 + (r * climb - ridge) / (14.0 + 0.035 * r));
		if (lit <= 0.0) return 0.0;
	}
	return smoothstep(0.0, 1.0, lit);
}

// The sun on the broken rock: a block throws its shadow on the next one, a crack stays black (dm_massif.gdshader).
void light() {
	float sun = max(dot(NORMAL, LIGHT), 0.0);
	if (sun * ATTENUATION > 0.004 && LIGHT_IS_DIRECTIONAL && f_relief.z > 0.02) {
		sun *= over_the_ridges(view_to_site(INV_VIEW_MATRIX, MODEL_MATRIX) * LIGHT);
	}
	if (sun * ATTENUATION > 0.004 && LIGHT_IS_DIRECTIONAL && f_shade > 0.01 && f_depth > 0.5) {
		vec3 to = view_to_site(INV_VIEW_MATRIX, MODEL_MATRIX) * LIGHT;
		float hid = 0.0;
		to = in_flat() * to * (f_depth / max(dot(to, f_n), 0.16));
		for (float i = 1.0; i < 4.5; i += 1.0) {
			float share = i * i / 18.0, d = f_depth * (1.0 - share);
			hid = max(hid, (d - coarse(f_at + to * share, f_amp, f_lod)) / (0.10 + 0.35 * d));
		}
		sun *= 1.0 - f_shade * smoothstep(0.0, 1.0, hid);
	}
	DIFFUSE_LIGHT += sun * ATTENUATION * LIGHT_COLOR / PI;
	// What the lit faces, the snow and the bright sky around send back into the shade: it comes and goes with the sun.
	if (LIGHT_IS_DIRECTIONAL) {
		mat3 to_site = view_to_site(INV_VIEW_MATRIX, MODEL_MATRIX);
		DIFFUSE_LIGHT += bounce * f_open * smoothstep(-0.05, 0.30, (to_site * LIGHT).y) * (0.65 + 0.35 * (to_site * NORMAL).y) * LIGHT_COLOR / PI;
	}
}
