/*
	-------------------------------------------------------------
	PLANET SURFACE — STOCHASTIC HEX-TILING (Mikkelsen's adaptation)
	-------------------------------------------------------------
	Kills the visible repetition of a seamless tile texture over a whole planet:
	the surface is covered by a virtual hexagonal grid, every hex vertex gets a
	random offset + rotation of the texture, and each fragment blends the three
	hex vertices around it.  Heitz & Neyret's "high-performance by-example noise",
	in Morten S. Mikkelsen's "Practical Real-Time Hex-Tiling" (JCGT 2022) form.

	Origin: https://godotshaders.com/shader/stochastic-hex-tiling-mikkelsens-adaptation
	(nodding_sloth's Godot port of Mikkelsen's listings 1, 2, 4, 5, 6, 8).

	What this planet version changes compared to the original:
	  - TRIPLANAR instead of the world XZ plane (the ground is a sphere).
	  - Coordinates come from tri_pos (chunk_origin_mod + local vertex), never
	    from the float32 world position: at planetary distances world_pos has
	    ~0.5 m steps and shreds any texel smaller than that.  See
	    terrain_biome.gdshader for the full story.
	  - The hex grid is made PERIODIC over the 8192 m wrap of tri_pos so the
	    wrap boundary is invisible (an ordinary hex grid is never periodic on
	    a square; see the GRID_X note below).
	  - Hex-tiled normal, roughness and height maps (same three samples /
	    weights); height drives a one-step parallax and the blend bias.
	  - Integer hash instead of sin(): stable whatever the vertex index.
	  - ONE hex grid per plane (the parallax reuses the blend's height taps),
	    no anisotropic filtering on the scalar maps, and a per-client quality
	    global (planet_hex_quality) — see the cost notes at each of them.

	MIT License

	Copyright (c) 2022 mmikk, noddingSloth

	Permission is hereby granted, free of charge, to any person obtaining a copy
	of this software and associated documentation files (the "Software"), to deal
	in the Software without restriction, including without limitation the rights
	to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
	copies of the Software, and to permit persons to whom the Software is
	furnished to do so, subject to the following conditions:

	The above copyright notice and this permission notice shall be included in all
	copies or substantial portions of the Software.

	THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
	IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
	FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
	AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
	LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
	OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
	SOFTWARE.
*/

shader_type spatial;
// cull_disabled (same reason as terrain_biome.gdshader): HEALPix chunks + skirts can
// face away from the camera; cull_back would punch black holes in the ground.
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

group_uniforms surface;
// The seamless texture.  Organic patterns (sand, dirt, gravel, regolith) hide the
// hex blend best.  Anisotropic: the ground is mostly seen at grazing angles.
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
// Matching tangent-space normal map (OpenGL +Y).  Unset = flat.  Trilinear, not anisotropic: its three
// textureGrad taps a plane cost 2.2 ms of GPU over the village from the air (RTX 3090, 1080p: 15.2 ->
// 13.0 ms) for a relief that a grazing view shows a little softer, where the albedo keeps its sharpness.
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float normal_strength : hint_range(0.0, 4.0, 0.05) = 1.0;
// Roughness map, hex-tiled with the same samples.  Unset = white (1.0), so
// `roughness` alone drives the result.  Read from `roughness_channel`: R for
// a plain *_rough map, G for an ORM (occlusion / roughness / metallic) map.
// filter_linear_mipmap, NOT anisotropic, here, on height_texture and normal_texture: every tap in
// this shader is a textureGrad, and textureGrad + anisotropic is the slow path
// of AMD samplers (a RX 5700 XT spent 30 ms of GPU per frame on this shader
// where a RTX 3080 spent 3).  The albedo keeps it — it is what is seen at grazing
// angles — the other maps do not need it.
uniform sampler2D roughness_texture : hint_roughness_r, filter_linear_mipmap, repeat_enable;
uniform int roughness_channel : hint_enum("R", "G", "B", "A") = 0;
// Multiplies the roughness map (1.0 = map as is).
uniform float roughness : hint_range(0.0, 2.0, 0.01) = 1.0;
uniform float metallic  : hint_range(0.0, 1.0, 0.01) = 0.0;
// Height map (grayscale, white = high), hex-tiled with the same samples.  Used
// twice: as a one-step parallax (height_scale, metres of relief: 0 = off) and
// as the blend bias between the three hex samples (height_blend: 1 = the
// higher tile wins the transition, 0 = Mikkelsen's luminance heuristic).
// Without a map the texture is white → no parallax shift, flat blend bias.
uniform sampler2D height_texture : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float height_scale : hint_range(0.0, 0.5, 0.005) = 0.05;
uniform float height_blend : hint_range(0.0, 1.0, 0.01) = 1.0;
// Tint the texture by the vertex colour (the biome colour on terrain chunks).
// 0 = pure texture, 1 = texture * COLOR.
uniform float vertex_color_strength : hint_range(0.0, 1.0, 0.01) = 0.0;

// Cost dial, set once per client from client.ini (`debug_hex_quality`, see
// client_perf.gd) through the shader global declared in project.godot:
//   2  hex-tiled albedo, height, normal and roughness (the look)
//   1  hex-tiled albedo + height; normal and roughness from one plain tap
//   0  no hex tiling at all: plain triplanar texture() taps, visible repetition
// 0 is the measurement mode: it is the same shader with the sampler's fast path
// (implicit derivatives, no textureGrad), so a client whose rgpu collapses at 0
// has named its cost.
global uniform int planet_hex_quality;

group_uniforms hex_tiling;
// Texture repeats per metre (0.25 = one tile every 4 m).  Snapped to 1/4096 so
// the pattern is periodic over the 8192 m wrap (see snap_scale).
uniform float tile_scale : hint_range(0.001, 8.0, 0.001) = 0.25;
// Random rotation of the texture in each hex tile.
// 0.0 = none (textures with parallel lines, bricks), 1.0 = full ±180° (organic).
uniform float rot_strength : hint_range(0.0, 1.0, 0.01) = 0.5;
// Restores the contrast lost by blending three samples.
// 0.50 = raw blend (blurry), 0.75 = Mikkelsen's default, 0.99 = grid becomes visible.
uniform float contrast_adjust : hint_range(0.01, 0.99, 0.01) = 0.75;
// Triplanar axis selection sharpness (higher = narrower blend at plane changes).
uniform float triplanar_sharpness : hint_range(1.0, 16.0, 0.1) = 4.0;

// The per-chunk instance uniforms — chunk_origin_mod among them: tri_pos = chunk_origin_mod + VERTEX
// stays below ~8300 m, sub-millimetre float32 precision at every tiling scale — and the far lighting,
// shared with every ground material: without it this ground was black from afar.
#include "res://assets/_universe/environment/terrain/terrain_far_light.gdshaderinc"
#include "res://assets/_universe/environment/terrain/terrain_stand_in.gdshaderinc"
// Must match `_wrap` in planet_terrain.gd.
const float WRAP = 8192.0;

/*
	Periodicity of the hex grid over the wrap.
	Every component of tri_pos jumps by WRAP at the wrap boundary, so a plane's
	UV jumps by D = WRAP * s along both of its axes.  The blend must be identical
	on both sides, which means the hex LATTICE must be D-periodic in x AND in y.
	A regular triangular lattice never is (its x period is 1/(2√3), its y period
	is 1/2 — irrational ratio), so the grid is squeezed along x by GRID_X so that
	its x period becomes 2/7 (GRID_X = (7/2) / (2√3) ≈ 1.0104: a 1 % anisotropy
	of the blend hexagons, invisible).  With D a multiple of 2 both periods
	divide D: 2 = 7 × (2/7) = 4 × (1/2).  The TEXTURE is untouched (only the
	grid coordinate is squeezed) and only needs D integer.
	Hence the snap: s = k / 4096  →  D = 2k, and in hex-vertex indices one
	period of D is (7k, 0) along x and (-4k, 8k) along y (see canon_id()).
*/
const float TWO_SQRT3 = 3.46410162;          // 2√3
const float GRID_X = 3.5 / TWO_SQRT3;        // 1.01036297
const float SNAP = 4096.0;
// A hex tile weighing less than this in a fragment's blend is not read (hex_plane).
const float SKIP_W = 0.004;

varying vec3 world_normal;
// The same normal in the MODEL frame — the frame tri_pos is in. The triplanar weights, the planes'
// view direction and their normal perturbation must all be in that frame: the planet spins on the
// client, so world axes and tri_pos axes differ, and weights taken from world_normal gave a steep
// slope's weight to a plane nearly edge-on to it in tri_pos — the ground texture smeared down
// building taluses, depending on their heading and the time of day.
varying vec3 model_normal;
varying vec3 tri_pos;    // chunk_origin_mod + chunk-local vertex (wrapped, precise)
varying vec3 local_pos;  // chunk-local vertex only — for derivatives (smallest = most precise)
varying vec3 far_radial;  // true smooth sphere normal, world space (terrain_far_light)
varying float far_cam_dist;  // camera -> point distance, for the far lighting's fade
varying vec4 rock;       // CUSTOM1: rock intensity × envelope, small-block size (m), level + 8 × type, altitude (m)
varying vec3 planet_up_w;  // the planet's up at the vertex (world) — the rock's flint bands

// Tiling scale snapped so WRAP * s is an even integer (see above).
float snap_scale(float raw) {
	return max(round(raw * SNAP), 1.0) / SNAP;
}

/*
	-------------------------------------------------------------
	TRANSLATED FROM MIKKELSEN'S PAPER (Appendix Listings 1, 2, 4, 5, 6, 8)
	-------------------------------------------------------------
*/

// st is the grid-space coordinate of the fragment INSIDE its 2×2 period cell
// (0 ≤ st < 2, already squeezed by GRID_X).  Vertex indices are relative to
// the cell; the caller adds the cell's lattice offset.
void TriangleGrid(out float w1, out float w2, out float w3,
		out ivec2 vertex1, out ivec2 vertex2, out ivec2 vertex3,
		vec2 st) {
	// Scaling of the input
	st *= TWO_SQRT3;

	// Skew input space into simplex triangle grid.
	// GLSL mat2 is column-major, so this is transposed from HLSL.
	mat2 gridToSkewedGrid = mat2(vec2(1.0, 0.0), vec2(-0.57735027, 1.15470054));
	vec2 skewedCoord = gridToSkewedGrid * st;

	ivec2 baseId = ivec2(floor(skewedCoord));
	vec3 temp = vec3(fract(skewedCoord), 0.0);
	temp.z = 1.0 - temp.x - temp.y;

	float s = step(0.0, -temp.z);
	float s2 = 2.0 * s - 1.0;

	w1 = -temp.z * s2;
	w2 = s - temp.y * s2;
	w3 = s - temp.x * s2;

	vertex1 = baseId + ivec2(int(s), int(s));
	vertex2 = baseId + ivec2(int(s), int(1.0 - s));
	vertex3 = baseId + ivec2(int(1.0 - s), int(s));
}

// Hex-vertex centre in st space (un-squeezed).
vec2 MakeCenST(ivec2 Vertex) {
	mat2 invSkewMat = mat2(vec2(1.0, 0.0), vec2(0.5, 1.0 / 1.15470054));
	return (invSkewMat * vec2(Vertex)) / TWO_SQRT3 / vec2(GRID_X, 1.0);
}

// Floor division for ints (GLSL `/` truncates toward zero).
int floor_div(int a, int b) {
	int q = a / b;
	if ((a % b != 0) && ((a < 0) != (b < 0))) q -= 1;
	return q;
}

// Fold a global hex-vertex index onto the wrap period: the lattice generated
// by (7k, 0) and (-4k, 8k).  Two vertices that differ by one wrap get the
// same hash → same offset, same rotation → seamless across the wrap.
ivec2 canon_id(ivec2 v, int k) {
	int py = 8 * k;
	int b = floor_div(v.y, py);
	v -= b * ivec2(-4 * k, py);
	int px = 7 * k;
	v.x -= floor_div(v.x, px) * px;
	return v;
}

// PCG hash (Jarzynski & Olano) — exact for any index, unlike fract(sin()).
uint pcg(uint v) {
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return (word >> 22u) ^ word;
}

// Three independent [0, 1) values per hex vertex: xy = UV offset, z = rotation.
vec3 hash3(ivec2 p) {
	uint h1 = pcg(uint(p.x) + pcg(uint(p.y)));
	uint h2 = pcg(h1);
	uint h3 = pcg(h2);
	return vec3(uvec3(h1, h2, h3) >> 8u) * (1.0 / 16777216.0);
}

// Random rotation of the tile; hash-driven instead of Mikkelsen's
// abs(x*y)+abs(x+y) formula, whose float32 product breaks on large indices.
mat2 LoadRot2x2(float h, float rotStrength) {
	float angle = (h * 2.0 - 1.0) * PI * rotStrength;   // ±π × strength
	float cs = cos(angle);
	float si = sin(angle);
	return mat2(vec2(cs, si), vec2(-si, cs));
}

vec3 Gain3(vec3 x, float r) {
	// Increase contrast when r > 0.5 and reduce contrast if less.
	float k = log(1.0 - r) / log(0.5);
	vec3 s = 2.0 * step(vec3(0.5), x);
	vec3 m = 2.0 * (1.0 - s);

	vec3 res = 0.5 * s + 0.25 * m * pow(max(vec3(0.0), s + x * m), vec3(k));
	return res / (res.x + res.y + res.z);
}

// Split one wrapped coordinate p (metres) into its 2-unit hex period cell and
// the in-cell st offset, in integer arithmetic so the split is exact whatever
// the tiling scale (st = p * k / 4096; one cell = 8192 / k metres).
void split_axis(float p, int k, out int cell, out float st) {
	float pf = floor(p);
	int num = int(pf) * k;                 // st * 4096, exact
	int c = floor_div(num, 8192);
	float f = float(num - c * 8192) * (1.0 / SNAP)
			+ (p - pf) * (float(k) * (1.0 / SNAP));   // [0, 2 + s)
	if (f >= 2.0) {
		f -= 2.0;
		c += 1;
	}
	cell = c;
	st = f;
}

/*
	Hex grid for one plane: the three tile UVs around the fragment, their
	rotations and the raw triangle weights.
	  p        plane coordinate of the fragment (two components of tri_pos, metres)
	  s, k     snapped tiling scale and its integer numerator (s = k / 4096)
*/
void hex_grid(vec2 p, float s, int k, float rotStrength,
		out vec2 st1, out vec2 st2, out vec2 st3,
		out mat2 rot1, out mat2 rot2, out mat2 rot3, out vec3 w) {
	// Fragment → period cell + precise in-cell coordinate.
	ivec2 cell;
	vec2 st;
	split_axis(p.x, k, cell.x, st.x);
	split_axis(p.y, k, cell.y, st.y);

	// Get triangle info on the squeezed grid coordinate.
	ivec2 vertex1, vertex2, vertex3;
	TriangleGrid(w.x, w.y, w.z, vertex1, vertex2, vertex3, st * vec2(GRID_X, 1.0));

	// Cell-relative → global vertex index (one cell = (7,0) along x, (-4,8) along y),
	// then folded onto the wrap period.
	ivec2 cell_off = cell.x * ivec2(7, 0) + cell.y * ivec2(-4, 8);
	vec3 h1 = hash3(canon_id(vertex1 + cell_off, k));
	vec3 h2 = hash3(canon_id(vertex2 + cell_off, k));
	vec3 h3 = hash3(canon_id(vertex3 + cell_off, k));

	rot1 = LoadRot2x2(h1.z, rotStrength);
	rot2 = LoadRot2x2(h2.z, rotStrength);
	rot3 = LoadRot2x2(h3.z, rotStrength);

	// Centres stay cell-relative: the cell origin is an even integer in st,
	// i.e. a whole number of texture repeats, so it can be dropped — that is
	// what keeps the sampled UV small and float32-precise.
	vec2 cen1 = MakeCenST(vertex1);
	vec2 cen2 = MakeCenST(vertex2);
	vec2 cen3 = MakeCenST(vertex3);

	st1 = (rot1 * (st - cen1)) + cen1 + h1.xy;
	st2 = (rot2 * (st - cen2)) + cen2 + h2.xy;
	st3 = (rot3 * (st - cen3)) + cen3 + h3.xy;
}

// Final blend weights: triangle weights sharpened, biased by D (the height or
// luminance of each sample, so the "higher" tile wins the transition), then
// contrast-restored.
vec3 hex_weights(vec3 D, vec3 w, float r) {
	float g_fallOffContrast = 0.6; // Mikkelsen's defaults
	float g_exp = 7.0;

	D = mix(vec3(1.0), D, g_fallOffContrast);
	vec3 W = D * pow(w, vec3(g_exp));
	W /= (W.x + W.y + W.z);

	// Apply contrast curve
	if (r != 0.5) {
		W = Gain3(W, r);
	}
	return W;
}

// An isotropic footprint as wide as the longer of [a] and [b], along u: with its partner (the same,
// along v) it asks the sampler for no anisotropy.
vec2 iso_grad(vec2 a, vec2 b) {
	return vec2(max(length(a), length(b)), 0.0);
}

/*
	One hex-tiled plane, all maps.
	  p        plane coordinate of the fragment (two components of tri_pos, metres)
	  dpdx/y   screen derivatives of the same two components (from local_pos)
	  view_t   view direction (fragment → camera, world) projected on the plane
	Returns the blended albedo; nxy gets the blended tangent-space normal xy,
	rough the blended roughness.

	ONE hex grid per plane.  The original ran a full second grid (three hashes,
	three rotations, three height taps) for the parallax pre-pass, then
	re-sampled the height for the blend bias: 15 taps per plane.  The height is
	now sampled once at the unshifted tile UVs and serves both — the parallax
	shift (a few centimetres against tiles of metres) is applied in tile-UV
	space to the three sample coordinates, and the blend bias reads the
	unshifted heights, whose difference is below what a blend weight can show.
	12 taps per plane, one grid.
*/
vec3 hex_plane(vec2 p, vec2 dpdx, vec2 dpdy, vec2 view_t, float s, int k,
		float rotStrength, float r, out vec2 nxy, out float rough) {
	// Texture-space derivatives for mipmapping (before manipulating UVs).
	vec2 dSTdx = dpdx * s;
	vec2 dSTdy = dpdy * s;

	vec2 st1, st2, st3;
	mat2 rot1, rot2, rot3;
	vec3 w;
	hex_grid(p, s, k, rotStrength, st1, st2, st3, rot1, rot2, rot3, w);

	// Fetch input textures using explicit derivatives to prevent seam artifacts.
	vec2 g1x = rot1 * dSTdx, g1y = rot1 * dSTdy;
	vec2 g2x = rot2 * dSTdx, g2y = rot2 * dSTdy;
	vec2 g3x = rot3 * dSTdx, g3y = rot3 * dSTdy;

	// Height: one set of taps for the parallax AND the blend bias. Quality 1 skips both (three taps
	// fewer): the blend then leans on the albedo's luminance, the relief sits flat.
	vec3 H = vec3(1.0);
	if (planet_hex_quality >= 2 && (height_scale > 0.0 || height_blend > 0.0)) {
		H = vec3(textureGrad(height_texture, st1, g1x, g1y).r,
		         textureGrad(height_texture, st2, g2x, g2y).r,
		         textureGrad(height_texture, st3, g3x, g3y).r);
	}

	// Parallax (offset-limited, one step): the point actually seen sits where the
	// relief meets the view ray, shifted toward the camera by the height.  The
	// shift is metres on the plane, i.e. view_t * s in tile UV, rotated into
	// each tile's frame.  1/(V.N) is dropped on purpose (no swimming at grazing
	// angles).
	// Blended on the height alone (height_blend 1, the default), the weights are known before any other
	// tap: the parallax below uses them, and a tile that weighs under SKIP_W here is not read at all (its
	// albedo, normal and roughness), the others sharing its weight. Inside a hex one tile weighs nearly
	// everything: up to six taps fewer a plane.
	bool by_height = planet_hex_quality >= 2 && height_blend >= 1.0;
	vec3 W = by_height ? hex_weights(H, w, r) : vec3(1.0);
	if (planet_hex_quality >= 2 && height_scale > 0.0) {
		vec3 W0 = by_height ? W : hex_weights(mix(vec3(1.0), H, height_blend), w, r);
		vec2 shift = view_t * ((dot(W0, H) - 0.5) * height_scale * s);
		st1 += rot1 * shift;
		st2 += rot2 * shift;
		st3 += rot3 * shift;
	}

	// The albedo's anisotropy for the tile that dominates here only: the other two get isotropic
	// gradients (as long as the longest), which the anisotropic sampler serves with ONE trilinear probe.
	// 1.6 ms of GPU over the village from the air (RTX 3090, 1080p: 12.1 -> 10.4 ms); the blend between
	// tiles is a little softer, 0.3 / 255 on average.
	bvec3 read = greaterThan(W, vec3(SKIP_W));
	if (by_height) {
		W *= vec3(read);
		W /= (W.x + W.y + W.z);
	}
	vec4 c1 = vec4(0.0);
	vec4 c2 = vec4(0.0);
	vec4 c3 = vec4(0.0);
	if (read.x) {
		c1 = w.x >= w.y && w.x >= w.z ? textureGrad(albedo_texture, st1, g1x, g1y)
				: textureGrad(albedo_texture, st1, iso_grad(g1x, g1y), iso_grad(g1y, g1x).yx);
	}
	if (read.y) {
		c2 = w.y > w.x && w.y >= w.z ? textureGrad(albedo_texture, st2, g2x, g2y)
				: textureGrad(albedo_texture, st2, iso_grad(g2x, g2y), iso_grad(g2y, g2x).yx);
	}
	if (read.z) {
		c3 = w.z > w.x && w.z > w.y ? textureGrad(albedo_texture, st3, g3x, g3y)
				: textureGrad(albedo_texture, st3, iso_grad(g3x, g3y), iso_grad(g3y, g3x).yx);
	}

	if (!by_height) {
		// Blend bias: luminance (Mikkelsen) or real height, per height_blend.
		vec3 Lw = vec3(0.299, 0.587, 0.114);
		vec3 D = vec3(dot(c1.rgb, Lw), dot(c2.rgb, Lw), dot(c3.rgb, Lw));
		D = mix(D, H, height_blend);
		W = hex_weights(D, w, r);
	}

	// Normal map: same samples, same weights, at every hex quality — the relief (cracks, bumps) is
	// what gives the repetition away first when it is left untiled.  Godot normal maps are OpenGL
	// (+Y = image top) while the plane's v axis runs down the image, so y is flipped; then the tile
	// was rotated by rot in UV space, so its gradient rotates back by rotᵀ.
	const vec2 FLIP_V = vec2(1.0, -1.0);
	nxy = vec2(0.0);
	if (read.x) {
		nxy += W.x * (transpose(rot1) * ((textureGrad(normal_texture, st1, g1x, g1y).xy * 2.0 - 1.0) * FLIP_V));
	}
	if (read.y) {
		nxy += W.y * (transpose(rot2) * ((textureGrad(normal_texture, st2, g2x, g2y).xy * 2.0 - 1.0) * FLIP_V));
	}
	if (read.z) {
		nxy += W.z * (transpose(rot3) * ((textureGrad(normal_texture, st3, g3x, g3y).xy * 2.0 - 1.0) * FLIP_V));
	}

	if (planet_hex_quality >= 2) {
		// Roughness: same samples, same weights, one channel.
		rough = 0.0;
		if (read.x) {
			rough += W.x * textureGrad(roughness_texture, st1, g1x, g1y)[roughness_channel];
		}
		if (read.y) {
			rough += W.y * textureGrad(roughness_texture, st2, g2x, g2y)[roughness_channel];
		}
		if (read.z) {
			rough += W.z * textureGrad(roughness_texture, st3, g3x, g3y)[roughness_channel];
		}
	} else {
		// Quality 1: roughness from one untiled tap — its repetition does not show.
		rough = textureGrad(roughness_texture, p * s, dSTdx, dSTdy)[roughness_channel];
	}

	// Blend the 3 samples together using calculated weights
	return W.x * c1.rgb + W.y * c2.rgb + W.z * c3.rgb;
}

// Quality 0: plain triplanar, no hex grid, implicit-derivative texture() taps —
// the sampler's fast path.  Repetition shows; this is the measurement floor.
vec3 plain_plane(vec2 p, float s, out vec2 nxy, out float rough) {
	vec2 st = p * s;
	nxy = (texture(normal_texture, st).xy * 2.0 - 1.0) * vec2(1.0, -1.0);
	rough = texture(roughness_texture, st)[roughness_channel];
	return texture(albedo_texture, st).rgb;
}

// Rocky terrain blocks below the mesh pitch (CUSTOM1) — rock_blocks().
#include "res://scenes/planet/rock_blocks.gdshaderinc"
// Canyon strata by altitude (COLOR.a < 1 only on canyon ground) — canyon_strata().
#include "res://assets/_universe/environment/terrain/canyon_strata.gdshaderinc"

/*
	-------------------------------------------------------------
	PLANET SPATIAL IMPLEMENTATION
	-------------------------------------------------------------
*/

void vertex() {
	VERTEX += lod_morph_step(CUSTOM2);  // LOD morph, see terrain_far_light
#ifdef GROUND_STAND_IN
	ground_up_view = (MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
#endif
	// CUSTOM0 is zero on terrain vertices and holds the inverse skirt drop on
	// skirt vertices, so the texture stays continuous down the skirts.
	vec3 surface = VERTEX + CUSTOM0.xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	model_normal = NORMAL;
	tri_pos      = chunk_origin_mod + surface;
	local_pos    = surface;
	far_radial   = far_light_radial(MODEL_MATRIX, surface);
	far_cam_dist = far_light_cam_dist(MODELVIEW_MATRIX, surface);
	rock         = CUSTOM1;
	planet_up_w  = normalize((MODEL_MATRIX * vec4(chunk_center_local + surface, 0.0)).xyz);
}

void fragment() {
#ifdef GROUND_STAND_IN
	if (stand_in_underside(VERTEX)) {
		discard;
	}
#endif
	// Model frame (tri_pos's) <-> world. The chunk's basis is the planet's rotation, no scale.
	mat3 m2w = mat3(MODEL_MATRIX);
	mat3 w2m = transpose(m2w);
	// Triplanar weights from the geometric normal, in tri_pos's frame.
	vec3 n = pow(abs(normalize(model_normal)), vec3(triplanar_sharpness));
	n /= (n.x + n.y + n.z);

	float s = snap_scale(tile_scale);
	int k = int(round(s * SNAP));

	// Derivatives once, in uniform control flow, from the chunk-local vertex:
	// chunk_origin_mod is constant per instance so d(tri_pos) == d(local_pos),
	// and local_pos is the smallest (most precise) quantity available.  Every
	// texture fetch below is textureGrad, so the per-plane branches are safe.
	vec3 dpx = dFdx(local_pos);
	vec3 dpy = dFdy(local_pos);

	// View direction fragment → camera, world space, from the view-space VERTEX
	// (camera-relative, so float32-precise at astronomic world positions).
	vec3 view_w = normalize(mat3(INV_VIEW_MATRIX) * (-VERTEX));
	vec3 view_m = w2m * view_w;  // projected on the planes below, which are tri_pos's

	vec3 albedo = vec3(0.0);
	vec3 delta = vec3(0.0);   // world-space normal perturbation
	float rough = 0.0;
	vec2 nt;
	float rt;
	// Planes with a negligible weight are skipped: a fragment usually needs one
	// plane, two near an edge, three only in the corners.
	if (planet_hex_quality <= 0) {
		// Uniform control flow (a global), so the implicit derivatives inside are safe.
		albedo += plain_plane(tri_pos.yz, s, nt, rt) * n.x;
		delta  += vec3(0.0, nt.x, nt.y) * n.x;
		rough  += rt * n.x;
		albedo += plain_plane(tri_pos.xz, s, nt, rt) * n.y;
		delta  += vec3(nt.x, 0.0, nt.y) * n.y;
		rough  += rt * n.y;
		albedo += plain_plane(tri_pos.xy, s, nt, rt) * n.z;
		delta  += vec3(nt.x, nt.y, 0.0) * n.z;
		rough  += rt * n.z;
	} else {
		if (n.x > 0.002) {
			albedo += hex_plane(tri_pos.yz, dpx.yz, dpy.yz, view_m.yz, s, k, rot_strength, contrast_adjust, nt, rt) * n.x;
			delta  += vec3(0.0, nt.x, nt.y) * n.x;
			rough  += rt * n.x;
		}
		if (n.y > 0.002) {
			albedo += hex_plane(tri_pos.xz, dpx.xz, dpy.xz, view_m.xz, s, k, rot_strength, contrast_adjust, nt, rt) * n.y;
			delta  += vec3(nt.x, 0.0, nt.y) * n.y;
			rough  += rt * n.y;
		}
		if (n.z > 0.002) {
			albedo += hex_plane(tri_pos.xy, dpx.xy, dpy.xy, view_m.xy, s, k, rot_strength, contrast_adjust, nt, rt) * n.z;
			delta  += vec3(nt.x, nt.y, 0.0) * n.z;
			rough  += rt * n.z;
		}
	}

	// Perturb the TRUE geometric normal with each plane's tangent gradient mapped
	// onto its two axes — tri_pos's, hence brought to world space (never rebuild
	// the normal from the planes: that warps it toward the dominant axis — see
	// terrain_biome.gdshader).
	vec3 shaded_normal = normalize(world_normal + m2w * delta * normal_strength);

	// Rock blocks of a rocky_terrain field (CUSTOM1), faded with the distance.
	// Not at quality 0: that is the measurement floor.
	float rock_mul = 1.0;
	if (planet_hex_quality >= 1) {
		// In tri_pos's frame, like the planes; its shading normal comes back to world space.
		vec3 sn_m = w2m * shaded_normal;
		rock_mul = rock_blocks(rock, tri_pos, normalize(model_normal), w2m * normalize(planet_up_w),
				length(VERTEX), sn_m);
		shaded_normal = normalize(m2w * sn_m);
	}

	ALBEDO    = albedo * rock_mul * mix(vec3(1.0), COLOR.rgb, vertex_color_strength);
	// Canyon strata (canyon_strata.gdshaderinc): the layer's colour in place of the zone's tint, on canyon ground only.
	float cy_rough = 0.0;
	float cy_up = dot(normalize(world_normal), normalize(planet_up_w));
	ALBEDO    = canyon_strata_albedo(ALBEDO, COLOR, rock.w, tri_pos, cy_up,
			canyon_face_up(dpx, dpy, w2m * normalize(planet_up_w), cy_up), length(VERTEX), cy_rough);
	ROUGHNESS = clamp(rough * roughness + cy_rough, 0.0, 1.0);
	METALLIC  = metallic;
	NORMAL    = normalize((VIEW_MATRIX * vec4(shaded_normal, 0.0)).xyz);
	EMISSION += far_light_emission(ALBEDO, far_radial, far_cam_dist, VIEW_MATRIX, VERTEX);
	ALBEDO *= far_light_sun_share(far_cam_dist);
}
