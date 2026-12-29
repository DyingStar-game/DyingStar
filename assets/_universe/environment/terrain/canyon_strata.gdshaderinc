
// Canyon strata: the horizontal beds of a canyon's walls coloured by ALTITUDE, the same colour at the same altitude on
// both walls, in the tributaries and in the neighbouring canyons. The colours come from the regional stack of the
// pack's canyon lines (CanyonLines, PlanetData.apply_pack_canyon_globals: canyon_pack_lut, one texel per step of
// altitude over the body's range, sub-beds included; alpha 1 on a cliff-forming layer). The vertex says how much of it
// it takes in COLOR.a, baked by the chunk's colour pass (CanyonLines.encode_pack_alpha); a = 1 off a canyon, so every
// other ground, body and mesh is drawn exactly as before. A canyon vertex carries its altitude plus CANYON_PACK_FLAG
// (CanyonLines.SHADER_FLAG) in CUSTOM1.w: no altitude of a body comes near it.
// canyon_pack_range: x, y = the LUT's altitudes (m), z = 1 while a body carves canyon lines (a uniform branch:
// nothing read otherwise), w = the mean light of its colours (canyon_rock.gdshaderinc).
// canyon_bed_color: the pale alluvium of a canyon's floor.
global uniform vec4 canyon_bed_color;
global uniform sampler2D canyon_pack_lut;
global uniform vec4 canyon_pack_range;
const float CANYON_PACK_FLAG = 100000.0;

// How flat the triangle under a pixel is (1 flat, 0 vertical) from the screen derivatives dx, dy of its position and
// the vertical up, in one frame; the vertices' own answer up_dot where the derivatives tell nothing.
float canyon_face_up(vec3 dx, vec3 dy, vec3 up, float up_dot) {
	vec3 n = cross(dx, dy);
	float l = length(n);
	return l > 1e-12 ? abs(dot(n, up)) / l : up_dot;
}

vec3 canyon_lut(float alt) {
	float pspan = max(canyon_pack_range.y - canyon_pack_range.x, 1.0);
	float pa = alt - CANYON_PACK_FLAG;
	return texture(canyon_pack_lut, vec2(clamp((pa - canyon_pack_range.x) / pspan, 0.0, 1.0), 0.5)).rgb;
}

// COLOR.a carries two SMOOTH weights (CanyonLines.encode_pack_alpha): x, 0..1, how much of it is canyon (1 from the floor to
// the top of the walls, fading past the rim); y, 0..2, how much floor. The floor's comes LINEAR across the walls' foot
// (CanyonPackSetNative.FootRamp: 1/3 at the foot, 1 where the sand is full; past it the wash's extra paleness): its edge is
// shaped per pixel. Shaped at the vertices it followed the mesh's cells, large beside small along a wall's foot, as a row
// of teeth.
vec2 canyon_weights(float a) {
	float s = a >= 0.5 ? (1.0 - a) / 0.49 : 1.0 + (0.49 - a) / 0.49;
	return vec2(clamp(s, 0.0, 1.0), 2.0 * clamp(s - 1.0, 0.0, 1.0));
}

float canyon_hash(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.71, 0.113, 0.419));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

// A value noise (trilinear) of period 1: the rubble's mottling.
float canyon_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(canyon_hash(i), canyon_hash(i + vec3(1, 0, 0)), f.x),
			mix(canyon_hash(i + vec3(0, 1, 0)), canyon_hash(i + vec3(1, 1, 0)), f.x), f.y);
	float b = mix(mix(canyon_hash(i + vec3(0, 0, 1)), canyon_hash(i + vec3(1, 0, 1)), f.x),
			mix(canyon_hash(i + vec3(0, 1, 1)), canyon_hash(i + vec3(1, 1, 1)), f.x), f.y);
	return mix(a, b, f.z);
}

// The final albedo with the zone's tint (vcol.rgb, which the material multiplied its texture by) replaced by the
// layer's colour at the column's altitude alt (m), weighed by 1 - vcol.a. up_dot: the geometric normal against the
// vertical (1 flat, 0 vertical): a CLIFF shows its layer, banded bed by bed; a gentle face (talus, bench, cone) is
// RUBBLE — its own layer with some of what fell from above, a little darker and duller, mottled — and rougher
// ([param rough] += the difference). The texture's own light and dark (albedo over the tint's luminance) is kept but
// softened: the zone's pale flagstones read as decals on a canyon wall. face_up: the same of the TRIANGLE's own plane
// (canyon_face_up): what tells a flat pixel of the floor — the vertices' normals lean with the wall for a whole 25 m
// cell from its foot, where a refined cell's do for 6 m, and the sand drew the refined cells as a row of teeth. p: the precise position (tri_pos) for the
// bedding's small undulation and the mottling, dist (m from the eye) to fade the mottling. Applied last, after Nova's palette (which divides the tint out of its
// own coloured textures).
vec3 canyon_strata_albedo(vec3 albedo, vec4 vcol, float alt, vec3 p, float up_dot, float face_up, float dist, inout float rough) {
	if (canyon_pack_range.z < 0.5) {
		return albedo;
	}
	float a = vcol.a;
	if (a >= 0.999 || alt <= 0.5 * CANYON_PACK_FLAG) {
		return albedo;
	}
	const vec3 LUM = vec3(0.2126, 0.7152, 0.0722);
	float grain = dot(albedo, LUM) / max(dot(vcol.rgb, LUM), 0.03);
	// What a pixel shows is decided HERE, from its own slope: the beds on the steep pixels, the sand on the flat pixels of
	// the floor, the plateau's rubble on the flat pixels of benches and platforms — the colour's edges follow the relief
	// pixel by pixel, not the triangles.
	vec2 w = canyon_weights(a);
	float flat_floor = smoothstep(0.80, 0.95, face_up);
	float pack_fl = (0.22 * smoothstep(0.47, 1.0, w.y) + 0.73 * clamp(w.y - 1.0, 0.0, 1.0)) * flat_floor;
	float m = w.x * (1.0 - smoothstep(0.0, 0.15, pack_fl));
	// Bedding is never ruled: a small undulation (the dip and the slow warp are in alt already).
	float warp = 0.7 * sin(p.x * 0.0131 + p.z * 0.0097) + 0.35 * sin(p.x * 0.067 - p.y * 0.049 + p.z * 0.031);
	float steep = 1.0 - smoothstep(0.42, 0.72, up_dot);
	// A pack canyon's flat faces keep their layer's rubble (stage 6): the plateau's pale ground there painted every flat
	// step of a wall's foot, which zigzags across the mesh's cells, as a row of pale teeth.
	// Break long, ruler-straight beds with broad folds and narrow weathered joints.
	// Use planet coordinates, so a change of tile or camera never moves the seams.
	float fold = canyon_noise(p * 0.0037) - 0.5;
	float weather = canyon_noise(p * 0.028 + vec3(fold * 1.7)) - 0.5;
	float joint = (1.0 - smoothstep(0.012, 0.070, abs(weather))) * (1.0 - smoothstep(750.0, 3300.0, dist));
	warp += 8.0 * fold + 1.7 * weather;
	// The cliff: its layer, bed by bed.
	vec3 cliff = canyon_lut(alt + warp);
	// The rubble: its own layer mostly, with what fell from the cliffs above; a little duller and darker, mottled
	// stone by stone.
	vec3 fall = canyon_lut(alt + 1.0) * 0.6 + canyon_lut(alt + 8.0) * 0.25 + canyon_lut(alt + 20.0) * 0.15;
	float fl = dot(fall, LUM);
	fall = mix(vec3(fl), fall, 0.9) * 0.9;
	// Faded out with the distance (dist, m) before it is smaller than a pixel: no shimmer.
	float near_k = 1.0 - smoothstep(150.0, 600.0, dist);
	if (near_k > 0.0) {
		float fine_k = 1.0 - smoothstep(25.0, 90.0, dist);
		float mott = canyon_noise(p * 0.45) * mix(1.0, 0.6, fine_k) + (fine_k > 0.0 ? canyon_noise(p * 1.7) * 0.4 * fine_k : 0.0);
		fall *= mix(1.0, 0.78 + 0.44 * mott, near_k);
	}
	cliff *= (1.0 - 0.26 * joint) * (1.0 + 0.24 * fold + 0.12 * weather);
	fall *= 1.0 + 0.31 * weather;
	vec3 s = mix(fall, cliff, steep);
	// The texture's grain, softened (more on the rubble, whose stones the mottling draws): a power, so its pale
	// flagstones fade without the mean brightness moving much.
	float g = pow(clamp(grain, 0.05, 4.0), mix(0.3, 0.45, steep));
	rough += m * mix(0.12, -0.04, steep);
	vec3 out_c = mix(albedo, clamp(s * g, vec3(0.0), vec3(1.0)), m);
	if (pack_fl > 0.0) {
		// The floor's alluvium on its flat pixels.
		rough += 0.05 * pack_fl;
		float wash = smoothstep(-0.2, 0.24, fold + 0.48 * weather);
		vec3 sediment = canyon_bed_color.rgb * mix(vec3(0.76, 0.73, 0.69), vec3(1.10, 1.07, 1.02), wash);
		out_c = mix(out_c, clamp(sediment * pow(clamp(grain, 0.05, 4.0), 0.42), vec3(0.0), vec3(1.0)), pack_fl);
	}
	return out_c;
}
