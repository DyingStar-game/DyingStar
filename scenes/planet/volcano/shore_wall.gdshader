shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, cull_back;
// The wall of a shore cliff drawn by its own mesh (Dying Cliffs, ShoreCliffFineNative.BuildWallPiece): its relief is
// real geometry (panels, sub-blocks, fractures, ledges), so this shader only lays the matter on it.
// - Faces: flat, from the mesh's own derivatives (sharp edges between blocks, the sun's own shading per face).
// - Matter: photographed rock (dm_rock_scans.png: its normal, light and occlusion; two unbedded scans, mixed by broad
//   patches) projected on the three axes of each face, at two scales (a detail of ~3.5 m, a large one of ~14 m so the
//   detail does not repeat), faded out with the distance.
// - Hue: chameleon corundum, rose, bordeaux, green-grey and a little ochre, drifting slowly in stretches of a few
//   hundred metres along the coast and down the wall, each panel only leaning a little (no patchwork of cases).
// - Thin pale veins; the hollows the relief knows (CUSTOM0.z: grooves, joints, niches) darker.
// - The lid (the piece's first row, a few metres inland at the top): the ground's own slabs, as the rim draws them.
// CUSTOM0: the abscissa along the line (m), the depth under the lip (m; -1 on the lid), how hollow (0 to 1), the
// panel's number.

uniform sampler2DArray t_rock : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler3D t_noise : filter_linear_mipmap, repeat_enable;   // four independent noises, soft contrast, mean 0.5
uniform mat4 monde_vers_site = mat4(1.0);  // mesh frame -> the line's frame: x east, y up, z south
uniform vec3 hue_rose : source_color = vec3(0.56, 0.34, 0.34);
uniform vec3 hue_bordeaux : source_color = vec3(0.43, 0.23, 0.26);
uniform vec3 hue_green : source_color = vec3(0.37, 0.41, 0.37);
uniform vec3 hue_ochre : source_color = vec3(0.52, 0.42, 0.30);
uniform vec3 vein_color : source_color = vec3(0.84, 0.82, 0.78);
uniform float vein_amount : hint_range(0.0, 1.0) = 0.45;
uniform float texture_contrast : hint_range(0.0, 1.0) = 0.65;
uniform float detail_relief : hint_range(0.0, 2.0) = 0.9;
uniform vec3 sky_fill = vec3(0.10, 0.095, 0.09);
uniform float lip_alt = 0.0;
uniform float planet_radius = 6356000.0;
global uniform vec3 shore_light_comp;
uniform vec4 slab_prm = vec4(0.0);
uniform vec3 slab_c0 = vec3(0.5);
uniform vec3 slab_c1 = vec3(0.5);
uniform vec3 slab_c2 = vec3(0.5);
instance uniform vec3 dm_tile_origin = vec3(0.0);
instance uniform vec3 dm_origin_mod = vec3(0.0);

#include "res://assets/_universe/environment/terrain/ground_slabs.gdshaderinc"

varying vec3 site;
varying vec4 wl;
varying vec3 slab_pos;

void vertex() {
	site = (monde_vers_site * vec4(VERTEX + dm_tile_origin, 1.0)).xyz;
	wl = CUSTOM0;
	slab_pos = dm_origin_mod + VERTEX;
}

// The scan of `layer` at position p (m) on the three axes of normal weights w, at `tile` metres: (light, occlusion),
// its normal's bend added to dn (site frame).
vec2 scan(vec3 p, vec3 w, float layer, vec3 gx, vec3 gy, float tile, inout vec3 dn, float relief) {
	p /= tile; gx /= tile; gy /= tile;
	vec4 sum = vec4(0.0);
	vec3 d = vec3(0.0);
	float total = 0.0;
	if (w.x > 0.1) {
		vec4 t = textureGrad(t_rock, vec3(p.z, -p.y, layer), vec2(gx.z, -gx.y), vec2(gy.z, -gy.y));
		sum += t * w.x; total += w.x; d += vec3(0.0, t.g - 0.5, t.r - 0.5) * w.x;
	}
	if (w.y > 0.1) {
		vec4 t = textureGrad(t_rock, vec3(p.xz, layer), gx.xz, gy.xz);
		sum += t * w.y; total += w.y; d += vec3(t.r - 0.5, 0.0, t.g - 0.5) * w.y;
	}
	if (w.z > 0.1) {
		vec4 t = textureGrad(t_rock, vec3(p.x, -p.y, layer), vec2(gx.x, -gx.y), vec2(gy.x, -gy.y));
		sum += t * w.z; total += w.z; d += vec3(t.r - 0.5, t.g - 0.5, 0.0) * w.z;
	}
	sum /= max(total, 1e-3);
	dn += d * (2.0 * relief / max(total, 1e-3));
	return vec2(4.0 * sum.b * sum.b, sum.a);
}

// Smooth value noise of the plane (cells of 1), in [0, 1].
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

void fragment() {
	float dist = length(VERTEX);
	vec3 gx = dFdx(site), gy = dFdy(site);
	// The face's own normal (flat), in the line's frame, turned towards the eye.
	// (Both frames are rotations of each other: the side facing the eye is told in the view's frame.)
	vec3 ns = normalize(cross(gy, gx));
	if (dot(cross(dFdy(VERTEX), dFdx(VERTEX)), -VERTEX) < 0.0) ns = -ns;
	float depth = max(wl.y, 0.0);
	float top = 1.0 - smoothstep(-0.25, -0.02, wl.y);

	// 1. The hue: broad stretches along the coast and down the wall. Where one stone gives way to the next, the panels
	// mix: each panel takes the stretch's hue at a place shifted by its own draw, so over a hundred metres or two rose
	// and green panels stand side by side, more of one, then more of the other (a narrow threshold moved by a panel's
	// draw flipped whole bands at one panel side).
	float along = wl.x;
	float q0 = clamp((vnoise2(vec2(along / 420.0, depth / 480.0)) - 0.5) * 1.3 + 0.5
			+ (vnoise2(vec2(along / 90.0 + 13.0, depth / 140.0)) - 0.5) * 0.2, 0.0, 1.0);
	// Each panel one stone (rose, bordeaux, green-grey or ochre), picked at q0 shifted by its own draw: where the field
	// turns, panels of both stones interleave over a hundred metres or more, no muddy half-and-half panel.
	float qp = clamp(q0 + (fract(wl.w * 7.31) - 0.5) * 0.5, 0.0, 1.0);
	vec3 hp = mix(mix(mix(hue_green, hue_rose, smoothstep(0.26, 0.32, qp)), hue_bordeaux, smoothstep(0.6, 0.68, qp)),
			hue_ochre, smoothstep(0.86, 0.92, qp));
	// A little of the field's own smooth hue over every panel: the stones of one stretch stay kin.
	vec3 hf = mix(mix(mix(hue_green, hue_rose, smoothstep(0.1, 0.45, q0)), hue_bordeaux, smoothstep(0.5, 0.8, q0)),
			hue_ochre, smoothstep(0.8, 1.0, q0));
	vec3 hue = mix(hp, hf, 0.25);
	hue *= 0.93 + 0.14 * wl.w;
	hue = mix(vec3(dot(hue, vec3(0.333))), hue, 0.9);

	// 2. Matter: the scans on the face's three axes, two scales; the two scans mixed by broad patches.
	vec3 w = pow(abs(ns), vec3(4.0));
	w /= w.x + w.y + w.z;
	vec3 dn = vec3(0.0);
	float pick = smoothstep(0.42, 0.58, texture(t_noise, site / 160.0 + 0.19).b);
	float layer = pick < 0.5 ? 0.0 : 2.0;
	float near = 1.0 - smoothstep(90.0, 450.0, dist), mid = 1.0 - smoothstep(1500.0, 4500.0, dist);
	float lum = 1.0, ao = 1.0;
	if (mid > 0.0) {
		vec2 r = scan(site + vec3(17.0, 0.0, 5.0), w, layer, gx, gy, 14.0, dn, 0.6 * detail_relief * mid);
		lum = mix(1.0, r.x, texture_contrast * 0.8 * mid);
		ao = mix(1.0, r.y, 0.6 * mid);
	}
	if (near > 0.0) {
		vec2 r = scan(site, w, 2.0 - layer, gx, gy, 3.6, dn, detail_relief * near);
		lum *= mix(1.0, r.x, texture_contrast * near);
		ao *= mix(1.0, r.y, 0.7 * near);
	}
	vec3 col = hue * clamp(lum, 0.4, 1.8);

	// 3. The hollows: grooves, joints and niches dark, as is the underside of every overhang.
	float cav = wl.z;
	float under = smoothstep(-0.2, -0.7, ns.y);
	col *= (1.0 - 0.35 * cav) * (1.0 - 0.3 * under);
	ao *= (1.0 - 0.6 * cav) * (1.0 - 0.3 * under);

	// 4. Thin pale veins crossing several blocks.
	if (dist < 650.0) {
		float v1 = abs(texture(t_noise, site.yxz * vec3(0.8, 0.5, 0.8) / 27.0 + 0.11).g - 0.5);
		float v2 = abs(texture(t_noise, site.zyx / 8.0 + 0.37).b - 0.5);
		float sparse = smoothstep(0.52, 0.6, texture(t_noise, site / 80.0 + 0.71).r);
		float pix = max(length(gx), length(gy));
		float vw = 0.006 + 0.25 * pix / 27.0;
		float vein = max((1.0 - smoothstep(0.0, vw, v1)) * smoothstep(0.45, 0.55, texture(t_noise, site / 130.0 + 0.23).g),
				0.6 * (1.0 - smoothstep(0.0, 0.8 * vw, v2)) * sparse);
		vein *= (1.0 - smoothstep(300.0, 650.0, dist)) * (1.0 - cav);
		col = mix(col, vein_color * clamp(lum, 0.8, 1.2), vein_amount * vein);
	}

	// 5. The lid: the ground's slabs.
	float slab_joint = 0.0;
	float slab_pix = max(length(fwidth(slab_pos)), 0.002);
	vec3 slab_dx = dFdx(slab_pos), slab_dy = dFdy(slab_pos);
	// The ground's up in the mesh's (model) frame: the line's frame's y brought back.
	vec3 slab_up = transpose(mat3(monde_vers_site)) * vec3(0.0, 1.0, 0.0);
	if (slab_prm.x > 0.0 && top > 0.0) {
		vec3 sb;
		vec3 sc = ground_slab(slab_pos, slab_up, slab_dx, slab_dy, slab_prm, slab_c0, slab_c1, slab_c2, dist, slab_pix, slab_joint, sb);
		col = mix(col, sc, top);
		ao = mix(ao, 1.0, top);
		ns = normalize(mix(ns, normalize(vec3(0.0, 1.0, 0.0) + mat3(monde_vers_site) * sb), top));
	}

	// Set under the 16 h 30 sun, drawn back toward that look under another light (ShoreSlabBand.LIGHT_REF).
	ALBEDO = col * shore_light_comp;
	// The sky and the dust sea's glow in the shade (the scene's ambient leaves a wall out of the sun near black).
	EMISSION = col * sky_fill * mix(1.0, 0.5, cav);
	ROUGHNESS = mix(0.84, 0.7, top);
	SPECULAR = 0.35;
	METALLIC = 0.0;
	AO = ao;
	AO_LIGHT_AFFECT = 0.35;
	vec3 bent = normalize(ns + dn * (1.0 - cav) * (1.0 - top));
	bent = transpose(mat3(monde_vers_site)) * bent;
	bent = mat3(MODEL_MATRIX) * bent;
	NORMAL = normalize(mat3(VIEW_MATRIX) * bent);
}
