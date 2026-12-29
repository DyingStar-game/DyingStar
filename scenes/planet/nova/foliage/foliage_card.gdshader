shader_type spatial;
// The far trees, every species in one draw: a quad each, facing the camera, on which the tree is put back together from the
// three photographs nearest to the way it is seen (8 x 8 views of the upper half sphere, the workshop's flore.py). Each
// photograph holds its depth: the ray is moved to where it really meets the tree, so the three agree, and the tree turns
// smoothly as one flies past instead of jumping from picture to picture. Colour and cut-out in one array, normal
// (octahedral), depth and glow in the other. Custom data as the near plants' (foliage_cull.glsl).
render_mode cull_disabled, depth_draw_opaque;
#include "foliage.gdshaderinc"

uniform sampler2DArray view_color : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2DArray view_ndg : filter_linear_mipmap, repeat_disable;
uniform float grid = 8.0;
uniform float leaf_shade : hint_range(0.0, 1.0) = 1.0;  // how dark the leaves' own shadows make a crown
uniform vec4 frames[16];   // a species: radius of the sphere photographed, half width, height of its middle, height

varying flat vec3 cells_x;
varying flat vec3 cells_y;
varying flat vec3 weights;
varying flat vec3 plant;   // fade, number, species
varying flat mat3 to_view;
varying vec2 uv0;
varying vec2 uv1;
varying vec2 uv2;
varying flat vec2 par0;
varying flat vec2 par1;
varying flat vec2 par2;
varying float low;
varying float mist;
// x 1: near enough for the photographs' depth to show; y where its trunk is broken, a share of its height (0: whole); z how far it has
// gone down since (foliage_down)
varying flat vec3 deep;

vec2 enc(vec3 d) {
	d /= abs(d.x) + abs(d.y) + d.z;
	return vec2(d.x + d.y, d.x - d.y) * 0.5 + 0.5;
}

vec3 dec(vec2 uv) {
	vec2 t = uv * 2.0 - 1.0;
	vec2 p = vec2(t.x + t.y, t.x - t.y) * 0.5;
	return normalize(vec3(p, 1.0 - abs(p.x) - abs(p.y)));
}

// Godot's model axes (Y up) to the workshop's (Z up).
vec3 g2b(vec3 g) {
	return vec3(g.x, -g.z, g.y);
}

void frame_of(vec2 cell, out vec3 r, out vec3 u, out vec3 d) {
	d = dec((cell + 0.5) / grid);
	r = normalize(cross(-d, vec3(0.0, 0.0, 1.0)));
	u = cross(d, r);
}

// Where the ray eye -> p meets the photograph's plane (through the tree's middle), in the picture (-1..1), and how that
// point slides per unit of depth.
void project(vec2 cell, vec3 eye, vec3 v, out vec2 uv, out vec2 slide) {
	vec3 r, u, d;
	frame_of(cell, r, u, d);
	float vd = min(dot(v, d), -1e-3);
	vec3 x = eye + v * (dot(-eye, d) / vd);
	uv = vec2(dot(x, r), dot(x, u));
	slide = vec2(dot(v, r), dot(v, u)) / vd;
}

void vertex() {
	plant = foliage_bits(INSTANCE_CUSTOM.x);
	vec4 f = frames[int(plant.z + 0.5)];
	// The eye in the tree's frame, the sphere photographed = 1.
	vec3 eye = g2b(INSTANCE_CUSTOM.yzw - vec3(0.0, f.z, 0.0)) / f.x;
	vec3 to = normalize(eye);
	vec3 top = normalize(vec3(to.xy, max(to.z, 0.02)));
	// The quad faces the eye, upright; seen from the side it is only as wide as the tree.
	vec3 r = normalize(cross(-to, vec3(0.0, 0.0, 1.0) + vec3(1e-4, 0.0, 0.0)));
	vec3 u = cross(to, r);
	vec2 q = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y * 2.0);
	float wide = mix(f.y / f.x, 1.0, smoothstep(0.55, 0.95, to.z));
	vec3 p = r * q.x * wide + u * q.y;
	vec3 v = normalize(p - eye);
	// The three cells round the direction of view: a triangle of the grid.
	vec2 g = clamp(enc(top) * grid - 0.5, vec2(0.0), vec2(grid - 1.0));
	vec2 b = min(floor(g), vec2(grid - 2.0));
	vec2 t = g - b;
	vec2 mid = t.x > t.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
	weights = vec3(1.0 - max(t.x, t.y), abs(t.x - t.y), min(t.x, t.y));
	vec2 c0 = b, c1 = b + mid, c2 = b + 1.0;
	cells_x = vec3(c0.x, c1.x, c2.x);
	cells_y = vec3(c0.y, c1.y, c2.y);
	vec3 vc = -to;
	vec2 at0, at1, at2, sl0, sl1, sl2, unused;
	project(c0, eye, v, at0, unused);
	project(c1, eye, v, at1, unused);
	project(c2, eye, v, at2, unused);
	project(c0, eye, vc, unused, sl0);
	project(c1, eye, vc, unused, sl1);
	project(c2, eye, vc, unused, sl2);
	uv0 = at0;
	uv1 = at1;
	uv2 = at2;
	par0 = sl0;
	par1 = sl1;
	par2 = sl2;
	vec3 pg = vec3(p.x, p.z, -p.y) * f.x + vec3(0.0, f.z, 0.0);
	low = clamp(pg.y / f.w, 0.0, 1.0);
	vec2 part = foliage_part(INSTANCE_CUSTOM.x);
	deep = vec3(length(eye) < 26.0 ? 1.0 : 0.0, part.x == 1.0 ? part.y / f.w : 0.0, part.x == 1.0 ? foliage_down(MODEL_MATRIX[1].xyz) : 0.0);
	mist = foliage_mist(length(INSTANCE_CUSTOM.yzw), max(pg.y, 0.0));
	if (part.x < 1.5) {  // as the plants near (foliage.gdshader)
		vec2 gone = foliage_gale(length(wind), max(pg.y, 0.0), plant.y,
				foliage_ground(to_ground * (mat3(MODEL_MATRIX) * -INSTANCE_CUSTOM.yzw)).xz, normalize((to_ground * wind).xz + vec2(1e-4)));
		pg += (normalize((vec4(wind, 0.0) * MODEL_MATRIX).xyz + vec3(1e-4)) * gone.x + vec3(0.0, gone.y, 0.0)) * (1.0 - deep.z);
	}
	VERTEX = pg;
	NORMAL = vec3(to.x, to.z, -to.y);
	to_view = mat3(VIEW_MATRIX) * mat3(MODEL_MATRIX);
}

vec2 cell_uv(vec2 cell, vec2 p) {
	vec2 q = clamp(p, -0.985, 0.985);
	return (cell + vec2(q.x * 0.5 + 0.5, 0.5 - q.y * 0.5)) / grid;
}

void one(vec2 cell, vec2 p, vec2 slide, float species, vec2 gx, vec2 gy, out vec4 c, out vec4 n) {
	vec2 at = p;
	if (deep.x > 0.5) {
		at += slide * (textureGrad(view_ndg, vec3(cell_uv(cell, p), species), gx, gy).b * 2.0 - 1.0);
	}
	vec3 uv = vec3(cell_uv(cell, at), species);
	c = textureGrad(view_color, uv, gx, gy);
	n = textureGrad(view_ndg, uv, gx, gy);
}

vec3 oct_dec(vec2 e) {
	vec2 f = e * 2.0 - 1.0;
	vec3 n = vec3(f.x, 1.0 - abs(f.x) - abs(f.y), f.y);
	float t = clamp(-n.y, 0.0, 1.0);
	n.x += n.x >= 0.0 ? -t : t;
	n.z += n.z >= 0.0 ? -t : t;
	return normalize(n);
}

void fragment() {
	if (foliage_faded(plant.x, FRAGCOORD.xy + (IN_SHADOW_PASS ? vec2(0.0) : fade_turn)) || low < deep.y
			// what fell loses most of its leaves on its way down
			|| (deep.z > 0.0 && foliage_any(floor(uv0 * 34.0) + floor(plant.y * 90.0)) < 0.74 * deep.z)) {
		discard;
	}
	vec2 gx = dFdx(uv0) * 0.5 / grid, gy = dFdy(uv0) * vec2(0.5, -0.5) / grid;
	gx.y = -gx.y;
	vec4 c0, c1, c2, n0, n1, n2;
	one(vec2(cells_x.x, cells_y.x), uv0, par0, plant.z, gx, gy, c0, n0);
	one(vec2(cells_x.y, cells_y.y), uv1, par1, plant.z, gx, gy, c1, n1);
	one(vec2(cells_x.z, cells_y.z), uv2, par2, plant.z, gx, gy, c2, n2);
	float a = dot(vec3(c0.a, c1.a, c2.a), weights);
	if (a < 0.5) {
		discard;
	}
	vec3 w = weights * clamp(vec3(c0.a, c1.a, c2.a) * 4.0 - 1.4, 0.02, 1.0);
	w /= w.x + w.y + w.z;
	vec3 col = c0.rgb * w.x + c1.rgb * w.y + c2.rgb * w.z;
	vec4 nn = n0 * w.x + n1 * w.y + n2 * w.z;
	vec3 n = oct_dec(n0.rg) * w.x + oct_dec(n1.rg) * w.y + oct_dec(n2.rg) * w.z;
	col = foliage_turned(foliage_hue(col, plant.y, 0.5), col, plant.y, plant.z, 0.5);
	// A photograph averages its leaves: their colours turn grey and lose the shade they throw on one another.
	float grey = dot(col, vec3(0.30, 0.59, 0.11));
	col = max(mix(vec3(grey), col, 1.12), vec3(0.0)) * leaf_shade;
	// In a closed forest the foot of a tree sees no sky: its neighbours stand round it.
	float sky = mix(smoothstep(0.30, 0.85, low), 0.75, deep.z);
	float bank = foliage_bank(to_ground * (mat3(INV_VIEW_MATRIX) * VERTEX), length(VERTEX), sky);
	float veil = max(mist, bank);
	ALBEDO = col * (0.60 + 0.40 * sky) * (1.0 - veil);
	NORMAL = foliage_sound(normalize(to_view * n), to_view[1]);
	ROUGHNESS = 0.8;
	SPECULAR = 0.0;
	AO = 0.45 + 0.55 * sky;
	AO_LIGHT_AFFECT = 0.6;
	vec3 up = normalize(to_view[1]);
	vec3 to_sun = normalize((VIEW_MATRIX * vec4(sun_to, 0.0)).xyz);
	BACKLIGHT = foliage_through(col, 0.50) * sky * (1.0 - veil);
	leaf = vec3(foliage_lit(sky, up, to_sun) * foliage_side(NORMAL, to_sun), 2.0, 0.0);
	EMISSION = mix(foliage_under(col, sky, 1.0, NORMAL, up, to_sun, 0.4) + foliage_glow(col, nn.a), mix(foliage_mist_light(VIEW, to_sun), foliage_bank_light(VIEW, to_sun), clamp(bank / max(veil, 0.01), 0.0, 1.0)), veil);
}

void light() {
	float nl = dot(NORMAL, LIGHT);
	vec3 come = LIGHT_COLOR * ATTENUATION * (LIGHT_IS_DIRECTIONAL ? leaf.x : 1.0);
	float ahead = pow(clamp(-dot(VIEW, normalize(LIGHT + NORMAL * 0.30)), 0.0, 1.0), 3.0);
	DIFFUSE_LIGHT += come * (max(nl, 0.0) + BACKLIGHT * (max(-nl, 0.0) * 0.75 + 0.10 + ahead * leaf.y)) / PI;
	if (nl > 0.0 && leaf.z > 0.0) {
		vec3 h = normalize(LIGHT + VIEW);
		float nh = max(dot(NORMAL, h), 0.0), nv = max(dot(NORMAL, VIEW), 0.05);
		float a = ROUGHNESS * ROUGHNESS;
		float d = nh * nh * (a * a - 1.0) + 1.0;
		float f0 = 0.16 * leaf.z * leaf.z;
		float f = f0 + (1.0 - f0) * pow(1.0 - max(dot(h, LIGHT), 0.0), 5.0) * smoothstep(0.0, 0.5, leaf.z);
		SPECULAR_LIGHT += come * nl * f * a * a / (PI * d * d * 2.0 * mix(2.0 * nl * nv, nl + nv, a));
	}
}
