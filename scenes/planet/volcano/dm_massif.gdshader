// The rock of a Dying Mountain massif (DmMassifNative), on its fine mesh (DmFineField) and on the untextured pieces
// laid on it (NovaScatter). The chains and volcanoes keep dm_roche.gdshader.
//
// The reference is a real alpine face: mostly greys, each broken block with its own weathering, rust in patches,
// black in the cracks and corners that hardly see the sky. So the colour follows the broken blocks and the light
// they get (DmMassifLook), never a patch of noise laid on the mountain; the stone itself is photographed, three
// rocks at three scales. The noise is a 3-D one: it neither stretches on a steep face nor draws one direction.
shader_type spatial;

// Three scans (dark stratified rock, pale cliff, cracked grey face), one a layer: normal xy, sqrt(luminance / mean) / 2,
// occlusion.
uniform sampler2DArray t_rock : filter_linear_mipmap, repeat_enable;
uniform sampler3D t_noise : filter_linear_mipmap, repeat_enable;   // four independent noises, soft contrast, mean 0.5

// Broken rock, a volume of 8 x 8 x 8 blocks that repeats: how deep the rock lies (0 = proud, 1 = the bottom of a crack),
// and, read without any filter, the block's number.
uniform sampler3D t_blocks : filter_linear_mipmap, repeat_enable;
uniform sampler3D t_block_id : filter_nearest, repeat_enable;
// The player's "Ground quality": 2 = the rock is searched in depth and shades itself, 1 = its slopes and cracks only.
global uniform int planet_hex_quality;
uniform mat3 joints = mat3(1.0);           // site frame -> the massif's beds (y = across them) and joints
uniform float relief_steps = 8.0;         // steps of the search for the rock under the pixel, underfoot

uniform mat4 monde_vers_site = mat4(1.0);  // mesh frame -> site frame: x east, y up, z south
uniform vec3 massif_offset = vec3(0.0);    // where this massif reads the noise
uniform vec3 rock_dark : source_color = vec3(0.25, 0.245, 0.245);
uniform vec3 rock_grey : source_color = vec3(0.375, 0.365, 0.35);
uniform vec3 rock_pale : source_color = vec3(0.46, 0.445, 0.405);
uniform vec3 rock_rust : source_color = vec3(0.43, 0.32, 0.24);
uniform float rust_share = 0.5;            // 0.2 = a few stains (5 % of the rock), 0.8 = 30 %
uniform vec3 poussiere : source_color = vec3(0.21, 0.19, 0.17);

instance uniform vec3 dm_tile_origin = vec3(0.0);
// A piece laid on the massif (NovaScatter): the plain's colour and altitude (m) come with its block, dm_tile_origin is
// its chunk's centre. It is drawn where it stands, so the stone runs on from the wall into the piece. x < 0 = the fine
// mesh.
instance uniform vec3 teinte_instance = vec3(-1.0);
instance uniform float plaine_instance = 0.0;
uniform mat3 monde_vers_planete = mat3(1.0);   // the planet turns: a piece's world axes back to the mesh frame
uniform float planet_radius = 1.0e6;
// 1 on the tiles near a corundum plateau's crystals (DmCrystalNative): COLOR.r then says how near they are, and the plain's
// colour is theirs.
instance uniform float corundum_near = 0.0;
// The piece grows in over the end of the distance it is drawn to (nova_rock.gdshader).
global uniform vec3 nova_cam_cell;
global uniform vec3 nova_cam_rest;
instance uniform vec3 fade_cell;
instance uniform vec3 fade_rest;
instance uniform float fade_end_m = 0.0;
const float FADE_BAND = 0.2;

varying vec3 site;     // m, site frame
varying vec3 in_tile;  // the same, from its tile's origin: tens of km from the massif's centre, site alone is some mm coarse
varying vec3 n_site;
varying vec4 look;     // DmMassifLook: height (m), crack -1 / edge 1, the block's number, share of the sky seen
varying vec3 plain;    // the colour of the plain around the massif
varying float veined;  // how near the corundum is: 1 at its edge, 0 from about two kilometres

// The broken rock under this pixel, kept for light(): where it is, how deep, its slope frame.
varying vec3 f_at;
varying vec3 f_n;
varying vec3 f_amp;
varying vec3 f_lod;
varying float f_depth;
varying float f_shade;

void vertex() {
	veined = 0.0;
	if (teinte_instance.x < 0.0) {
		site = (monde_vers_site * vec4(VERTEX + dm_tile_origin, 1.0)).xyz;
		in_tile = mat3(monde_vers_site) * VERTEX;
		n_site = mat3(monde_vers_site) * NORMAL;
		look = CUSTOM0;
		plain = COLOR.gba;
		veined = COLOR.r * corundum_near;
	} else {
		mat3 turn = mat3(monde_vers_site) * monde_vers_planete * mat3(MODEL_MATRIX);
		site = mat3(monde_vers_site) * (dm_tile_origin + INSTANCE_CUSTOM.xyz) + turn * VERTEX;
		in_tile = mat3(monde_vers_site) * INSTANCE_CUSTOM.xyz + turn * VERTEX;
		n_site = normalize(turn * NORMAL);
		float h = site.y + dot(site.xz, site.xz) / (2.0 * planet_radius) - plaine_instance;
		// A cliff piece carries its own look (crack to edge, block, sky); a model without vertex colours reads white.
		look = COLOR.r + COLOR.g + COLOR.b > 2.99 ? vec4(h, 0.0, 0.5, 0.8) : vec4(h, 2.0 * COLOR.r - 1.0, COLOR.g, 0.22 + 0.85 * COLOR.b);
		plain = teinte_instance;
		if (fade_end_m > 0.0) {
			float away = length((fade_cell - nova_cam_cell) + (fade_rest - nova_cam_rest) + INSTANCE_CUSTOM.xyz);
			VERTEX *= 1.0 - smoothstep(fade_end_m * (1.0 - FADE_BAND), fade_end_m, away);
		}
	}
}

vec4 noise(vec3 p, float period) {
	return texture(t_noise, p / period + massif_offset);
}

// One of the scans on the three axes of the block's own frame: relative luminance and occlusion; dn gets its relief.
// p is counted from the tile's origin, from is that origin: added whole, their sum would lose the stone's fine grain.
// No tiling to hide here: every block reads its own piece, and its limits are the rock's own cracks.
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

// Three sizes of blocks (about 30, 9 and 2.7 m), flat along the beds: the side (m) of their volume.
const vec3 SIDE = vec3(236.0, 71.0, 21.7);
const vec3 FLAT = vec3(0.80, 1.55, 1.0);

// A point (or, with place = 0, a direction) of the joints' frame in the volume of each size.
vec3 in_large(vec3 j) { return j / SIDE.x; }
vec3 in_mid(vec3 j, float place) { return j.zyx / SIDE.y + 0.37 * place; }
vec3 in_small(vec3 j, float place) { return vec3(0.8 * j.x - 0.6 * j.z, j.y, 0.6 * j.x + 0.8 * j.z) / SIDE.z + 0.61 * place; }

// How deep (m) the rock lies at a point of the joints' frame: a function of the point in space, so it has no seam and
// no stretch. coarse leaves the smallest blocks out.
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

// Site frame -> the joints', the blocks made flat along the beds.
mat3 in_flat() {
	return mat3(vec3(FLAT.x, 0.0, 0.0), vec3(0.0, FLAT.y, 0.0), vec3(0.0, 0.0, FLAT.z)) * joints;
}

mat3 view_to_site(mat4 inv_view, mat4 model) {
	mat3 turn = teinte_instance.x < 0.0 ? transpose(mat3(model)) : monde_vers_planete;
	return mat3(monde_vers_site) * turn * mat3(inv_view);
}

void fragment() {
	vec3 n = normalize(n_site);
	vec3 w = pow(abs(n), vec3(6.0));
	w /= w.x + w.y + w.z;
	float dist = length(VERTEX);
	vec3 gx = dFdx(site), gy = dFdy(site);
	float h = look.x, edge = smoothstep(0.10, 0.8, look.y), crack = smoothstep(0.05, 0.8, -look.y), block = look.z, sky = look.w;
	vec4 wide = noise(site, 1900.0);
	vec4 mid = noise(site.zxy, 240.0);
	vec4 fine = noise(site.yzx, 37.0);

	// 0. The broken rock: the ray goes on into the stone until it meets a block, a ledge or the bottom of a crack.
	float walls = mix(0.12, 1.0, 1.0 - smoothstep(0.62, 0.86, n.y)) * mix(0.55, 1.15, smoothstep(0.3, 0.7, mid.a));
	walls *= smoothstep(8.0, 70.0, h);
	vec3 amp = vec3(6.5, 2.6, 0.75) * walls * (1.0 - smoothstep(vec3(3000.0, 1200.0, 250.0), vec3(9000.0, 3000.0, 700.0), vec3(dist)));
	amp.x *= mix(1.0, 0.35, smoothstep(700.0, 2400.0, dist)) * mix(0.7, 1.15, smoothstep(0.38, 0.62, wide.b));
	float reach = amp.x + amp.y + amp.z, march = 0.0, shade = 0.0, under = 0.0, hollow = 0.0, num = 0.5;
	vec3 ground = site, stone = in_tile, n_rock = n;
	if (reach > 0.03) {
		mat3 to_joints = in_flat();
		vec3 lod = max(log2(vec3(max(length(gx), length(gy)) * 1.2 * 128.0) / SIDE), vec3(0.0));
		vec3 start = to_joints * site, at_rock = start;
		shade = planet_hex_quality >= 2 ? (1.0 - smoothstep(700.0, 1100.0, dist)) * smoothstep(0.3, 0.8, reach) : 0.0;
		// Not within a few times its depth: rock drawn metres under the feet slides along the mesh as one walks, and the
		// ground looks molten. There the stone stays on the mesh, its slopes, cracks and shadows with it.
		march = shade * smoothstep(8.0, 32.0, dist / reach);
		if (march > 0.0) {
			vec3 ray = view_to_site(INV_VIEW_MATRIX, MODEL_MATRIX) * (-VIEW);
			// Few steps where it is far, and where the eye looks straight into the rock.
			float facing = max(dot(ray, -n), 0.28);
			float count = ceil(mix(relief_steps, 4.0, max(smoothstep(80.0, 600.0, dist), smoothstep(0.45, 1.0, facing) * 0.5)));
			vec3 go = ray * (march / facing), dir = to_joints * go;
			float big = amp.x + amp.y, part = big / count, at = 0.0, before = 0.0;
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
			stone = in_tile + go * at;
			at_rock = start + dir * at;
		}
		under = deep(at_rock, amp, lod);
		// Its slope: the faces of the blocks, sharp edges and cracks included.
		float e = clamp(dist * 0.0022, 0.10, 8.0);
		vec3 tx = normalize(cross(n, abs(n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0))), ty = cross(n, tx);
		n_rock = normalize(n + (tx * (deep(at_rock + to_joints * tx * e, amp, lod) - under)
				+ ty * (deep(at_rock + to_joints * ty * e, amp, lod) - under)) / e);
		// How far under the rock around it: dark there, worn pale where it stands proud.
		hollow = (under - amp.z * 0.41 - coarse(at_rock, amp, lod + 3.5)) / max(0.30 * reach, 0.05);
		if (dist < 2600.0) {
			// The number is read a little off, or its limits show the volume's own cubes.
			vec3 off = 1.6 * (noise(ground, 5.0).rgb - 0.5) * 1.6;
			num = textureLod(t_block_id, in_mid(at_rock + off, 1.0), 0.0).r;
		}
		f_lod = lod;
		f_at = at_rock;
		block = mix(block, num, 0.18 * smoothstep(0.1, 0.6, walls));
	}
	f_n = n; f_amp = amp; f_depth = under; f_shade = shade;

	// 1. Which rock: each broken block has its own (blackened, grey, freshly broken), its limits nibbled by the noise.
	// Only where the rock is bare: on the gentle slopes the blocks are buried, small patches there made a leopard skin.
	float bare = 1.0 - smoothstep(0.55, 0.85, n.y);
	float t = 0.5 + (block - 0.5) * mix(0.3, 1.0, bare) + 0.22 * (wide.g - 0.5)
			+ bare * (0.30 * (mid.r - 0.5) + 0.14 * (fine.r - 0.5) * (1.0 - smoothstep(500.0, 2500.0, dist)));
	float dark = 1.0 - smoothstep(0.34, 0.46, t), pale = smoothstep(0.54, 0.68, t);
	float rust = smoothstep(0.0, 0.16, wide.r + 0.28 * (block - 0.5) + 0.22 * (mid.b - 0.5) + 0.10 * (fine.g - 0.5)
			- mix(0.88, 0.50, rust_share));
	vec3 hue = mix(mix(rock_grey, rock_dark, dark), rock_pale, pale);
	hue = mix(hue, rock_rust * (0.75 + 0.5 * block), 0.65 * rust * (1.0 - 0.6 * dark) * mix(0.4, 1.0, bare));
	// The plain's own hue, strong at the foot and gone near the summits.
	float lum_plain = max(dot(plain, vec3(0.299, 0.587, 0.114)), 0.04);
	float share = mix(0.45, 0.05, smoothstep(60.0, 1200.0, h + 400.0 * (mid.b - 0.5)));
	hue *= mix(vec3(1.0), clamp(plain / lum_plain, vec3(0.4), vec3(1.9)), share);

	// Near a corundum plateau this rock turns into its own, block after block, and its cracks are filled with it; the loose
	// ground takes its colour.
	float corundum = 0.0;
	if (veined > 0.01) {
		// Its limits: the blocks', worn by the noise (the blocks alone drew scales).
		float held = 0.45 * block + 0.15 * num + 0.4 * clamp(0.5 + 1.6 * (mid.g - 0.5) + 1.0 * (fine.g - 0.5), 0.0, 1.0);
		float turned = smoothstep(-0.07, 0.11, 1.12 * veined - held);
		float filled = 0.9 * smoothstep(0.15, 0.7, hollow) * smoothstep(0.02, 0.25, veined);
		float dusted = smoothstep(0.15, 0.85, veined + 0.8 * (mid.g - 0.5) + 0.5 * (fine.g - 0.5));
		corundum = mix(dusted, max(turned, filled), bare);
		hue = mix(hue, plain * mix(0.75, 0.95, block), 0.92 * corundum);
	}

	// 2. Matter: the photographed rock as the fractures of a whole face, of a block, then as the stone underfoot.
	// The stratified scan only where the beds show, the two others everywhere else.
	float beds = smoothstep(0.56, 0.66, wide.a + 0.25 * (mid.g - 0.5)) * bare;
	// One scan a block: the change falls in a crack.
	float pick = 0.3 + 0.4 * num, kind = t < 0.5 ? (dark * beds > pick ? 0.0 : 2.0) : (pale > pick ? 1.0 : 2.0);
	// Each block shows another piece of the scans, turned its own way: no pattern runs on from one to the next.
	float spin = (num - 0.5) * 2.2;
	mat3 own = mat3(vec3(cos(spin), sin(spin), 0.0), vec3(-sin(spin), cos(spin), 0.0), vec3(0.0, 0.0, 1.0))
			* mat3(vec3(1.0, 0.0, 0.0), vec3(0.0, cos(spin), sin(spin)), vec3(0.0, -sin(spin), cos(spin)));
	// The stone faces the way of the surface it is laid on: the mesh's where the rock is not searched in depth.
	w = pow(abs(own * normalize(mix(n, n_rock, march))), vec3(6.0));
	w /= w.x + w.y + w.z;
	float size = mix(0.8, 1.35, fract(num * 7.3));
	vec3 q = own * stone * size, from = own * (mat3(monde_vers_site) * dm_tile_origin) * size + 40.0 * num;
	gx = 1.4 * (own * gx); gy = 1.4 * (own * gy);
	// The whole face's grain from afar only: nearer, the blocks are the face.
	float near = 1.0 - smoothstep(60.0, 320.0, dist), middle = 1.0 - smoothstep(700.0, 2600.0, dist),
			far = smoothstep(250.0, 900.0, dist) * (1.0 - smoothstep(2500.0, 9000.0, dist));
	vec3 dn = vec3(0.0);
	float lum = 1.0, ao = 1.0;
	if (far > 0.0) {
		vec2 r = scan(q, from, w, kind, gx, gy, 57.0, dn, 0.7 * far);
		lum = mix(1.0, r.x, 0.40 * far);
		ao = mix(1.0, r.y, 0.4 * far);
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
	vec3 col = hue * clamp(lum, 0.12, 2.4);
	float shut = smoothstep(0.0, 1.0, hollow) * smoothstep(0.03, 0.3, walls) * (1.0 - 0.7 * corundum);
	col *= (1.0 - 0.55 * shut) * (1.0 + 0.22 * smoothstep(0.1, 0.9, -hollow) * walls) * (1.0 + 0.3 * (num - 0.5) * min(walls, 1.0));
	ao *= 1.0 - 0.6 * shut;

	// 3. Weathering: a pale patina on what faces the sky, black in the cracks and where the sky is hidden, streaks
	// running straight down the steep faces.
	float open = smoothstep(0.45, 0.85, sky) * smoothstep(0.15, 0.6, n.y);
	col = mix(col, rock_pale * vec3(0.98, 1.0, 0.94) * clamp(lum, 0.3, 1.6),
			0.35 * open * smoothstep(0.42, 0.62, fine.a + 0.3 * (mid.g - 0.5)));
	col *= (1.0 + 0.28 * edge) * (1.0 - 0.5 * crack) * mix(0.42, 1.06, smoothstep(0.15, 0.75, sky));
	float steep = 1.0 - smoothstep(0.35, 0.70, n.y);
	if (steep > 0.0) {
		float streak = textureGrad(t_noise, vec3(site.x / 70.0, site.y / 900.0, site.z / 70.0) + massif_offset + 0.5,
				dFdx(site) / vec3(70.0, 900.0, 70.0), dFdy(site) / vec3(70.0, 900.0, 70.0)).a;
		col *= mix(1.0, mix(0.62, 1.05, smoothstep(0.40, 0.56, streak)), 0.6 * steep);
	}

	// 4. Loose ground: scree on the lower slopes, dust on the true ledges only.
	float low = 1.0 - smoothstep(120.0, 560.0, h + 320.0 * (wide.b - 0.5));
	float scree = low * smoothstep(0.55, 0.78, n.y + 0.12 * (fine.a - 0.5)) * (1.0 - 0.6 * edge);
	float ledge = smoothstep(0.80, 0.93, n.y + 0.14 * (fine.b - 0.5)) * (1.0 - 0.7 * edge);
	float loose = max(0.75 * scree, 0.6 * ledge);
	col = mix(col, mix(hue, poussiere, 0.5 * (1.0 - corundum)) * clamp(lum, 0.6, 1.4) * 0.9, loose);

	// 5. The foot fades into the plain's colour.
	float foot = 1.0 - smoothstep(5.0, 55.0, h + 12.0 * (fine.g - 0.5));
	ALBEDO = mix(col, plain * (0.9 + 0.2 * fine.r), foot);
	ROUGHNESS = mix(0.86, 0.95, loose);
	SPECULAR = 0.35;
	METALLIC = 0.0;
	AO = mix(ao * mix(0.35, 1.0, smoothstep(0.1, 0.8, sky)), 1.0, foot);
	AO_LIGHT_AFFECT = 0.35;
	vec3 bent = normalize(mix(n_rock, n, max(foot, 0.6 * loose)) + dn * (1.0 - 0.8 * loose) * (1.0 - foot));
	bent = transpose(mat3(monde_vers_site)) * bent;
	bent = teinte_instance.x < 0.0 ? mat3(MODEL_MATRIX) * bent : transpose(monde_vers_planete) * bent;
	NORMAL = normalize(mat3(VIEW_MATRIX) * bent);
}

// The sun on the broken rock: a block throws its shadow on the next one, a crack stays black.
void light() {
	float sun = max(dot(NORMAL, LIGHT), 0.0);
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
}
