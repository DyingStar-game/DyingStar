shader_type spatial;
// Every plant of the jungle near the camera, all species: one shader, three texture arrays (the workshop's sheet, one layer a
// bark, a leaf, a branch, or a page of small leaves). UV2.x is the layer; the vertex colour holds what the workshop worked
// out: r how much sky the point sees, g how far the wind moves it, b how much it flutters (on a bark or the ground: how much
// moss grows there), a its leaf's hue (on the ground: 1, down to 0 at the rim of its piece). Custom data (foliage_cull.glsl):
// x the plant's whole number, yzw the eye in its frame.
render_mode cull_disabled, depth_draw_opaque;
#include "foliage.gdshaderinc"
#include "res://scenes/planet/rays/ray_light.gdshaderinc"

uniform sampler2DArray sheet_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;  // a: the cut-out, as a distance
uniform sampler2DArray sheet_nte : filter_linear_mipmap_anisotropic, repeat_enable;  // normal xy, light through (barks: height), glow
uniform sampler2DArray sheet_ro : filter_linear_mipmap_anisotropic, repeat_enable;   // roughness, hollows
uniform sampler2D crowns_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;  // the far carpet: our trees seen from above; a: the sky seen
uniform sampler2D crowns_normal : filter_linear_mipmap_anisotropic, repeat_enable;  // octahedral, the piece's frame
uniform sampler2D low_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;  // the same without the giants, which stand there themselves
uniform sampler2D low_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 carpet = vec4(1500.0, 4500.0, 5200.0, 1.0);  // where the canopy's trees, the giants and the carpet end (m); w: distances judged times this
uniform float carpet_tone = 0.80;  // its trees shade one another
uniform float carpet_sunk_m = 27.0;  // how deep it lies under the trees' crowns once they are all there; past its own height, no clearing shows it
uniform float pool_light = 1.1;
global uniform vec4 wet_ground;  // x: how wet the rain has left everything (CloudSky)

// The water round the eye (RiverWater: rivers and sea), for the far carpet: metres to its edge (under 0: in it); where the eye stands
// on the map (m, from its middle), its side (m, 0: none), and its axes in the world.
uniform sampler2DArray river_open : filter_linear, repeat_disable;
uniform float river_open_layer = 0.0;
uniform vec3 river_open_at = vec3(0.0);
uniform vec3 river_open_e1 = vec3(1.0, 0.0, 0.0);
uniform vec3 river_open_e2 = vec3(0.0, 0.0, 1.0);

const float MOSS = 16.0;
const float LITTER = 17.0;
const float ROOT = 24.0;  // the smooth bark again (its sheet is SMOOTH), washed by the water: roots of the marshes
const float SMOOTH = 1.0;
const vec3 ROOT_TONE = vec3(1.08, 0.80, 0.66);
const float GIANT_M = 80.0;  // vertex colour g, on the carpet: how much of its height is the giants'
const float CLOSED = 32.0;  // added to a layer: the far carpet, a closed canopy (crowns_color)

varying flat float layer;
varying flat float bent;
varying flat float afloat;  // on still water: it drifts there (UV2.x - 0.25), each piece in its own time (vertex colour g)
varying flat vec3 plant;  // fade, number, distance
varying flat float species;
varying flat vec3 up_view;
varying flat vec3 sun_view;
varying float mist;
varying float off;  // the far carpet: metres from the eye
varying flat float horizon;
varying flat mat3 to_view;
varying flat vec3 part;   // foliage_part; z how far what fell has gone down (foliage_down)
varying vec3 own;         // the point in the plant's frame, still
varying flat int cover;   // the far carpet: which of a piece's nine points lie in its forest (NovaScatter.sheet_cover)

vec3 oct_dec(vec2 e) {
	vec2 f = e * 2.0 - 1.0;
	vec3 n = vec3(f.x, 1.0 - abs(f.x) - abs(f.y), f.y);
	float t = clamp(-n.y, 0.0, 1.0);
	n.x += n.x >= 0.0 ? -t : t;
	n.z += n.z >= 0.0 ? -t : t;
	return normalize(n);
}

// 1 bark, 2 ground, 3 leaf (cut out), 5 closed cover
int kind_of(float l) {
	return l > CLOSED - 0.5 ? 5 : (l < 3.5 || l > 22.5 ? 1 : (l > 15.5 && l < 17.5 ? 2 : 3));
}

void vertex() {
	layer = floor(UV2.x + 0.5);
	bent = UV2.x - layer > 0.1 ? 1.0 : 0.0;
	afloat = UV2.x - layer < -0.1 ? 1.0 : 0.0;
	vec3 told_plant = foliage_bits(INSTANCE_CUSTOM.x);
	plant = vec3(told_plant.xy, length(INSTANCE_CUSTOM.yzw));
	species = told_plant.z;
	up_view = normalize((MODELVIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	sun_view = normalize((VIEW_MATRIX * vec4(sun_to, 0.0)).xyz);
	part = vec3(foliage_part(INSTANCE_CUSTOM.x), 0.0);
	part.z = part.x > 0.5 && part.x < 1.5 ? foliage_down(MODEL_MATRIX[1].xyz) : 0.0;
	own = VERTEX;
	int kind = kind_of(layer);
	uint told = floatBitsToUint(INSTANCE_CUSTOM.x);
	cover = kind == 5 && (told & (1u << 28u)) != 0u ? int((told >> 9u) & 511u) : 511;
	to_view = mat3(VIEW_MATRIX) * mat3(MODEL_MATRIX);
	mist = kind == 5 ? 0.0 : foliage_mist(distance(INSTANCE_CUSTOM.yzw, VERTEX), VERTEX.y);
	off = 0.0;
	horizon = COLOR.b;
	if (kind == 5) {
		// It sinks as one comes nearer, and the real crowns come out of it; so do the giants, farther away.
		off = distance(INSTANCE_CUSTOM.yzw, VERTEX) * length(MODEL_MATRIX[1].xyz) * carpet.w;
		VERTEX.y -= carpet_sunk_m * (1.0 - smoothstep(0.42 * carpet.x, 0.90 * carpet.x, off))
				+ COLOR.g * GIANT_M * (1.0 - smoothstep(0.70 * carpet.y, 0.95 * carpet.y, off));
	} else if (afloat > 0.5) {
		float ph = COLOR.g * 6.28 + plant.y * 40.0;
		VERTEX += vec3(0.09 * sin(TIME * 0.21 + ph), 0.004 * sin(TIME * 1.1 + ph * 3.0), 0.09 * cos(TIME * 0.17 + ph * 1.7));
	} else if (kind != 2 && part.x < 1.5) {
		float speed = length(wind);
		vec3 blows = normalize((vec4(wind, 0.0) * MODEL_MATRIX).xyz + vec3(1e-4));
		vec2 gone = foliage_gale(speed, max(VERTEX.y, 0.0), plant.y,
				foliage_ground(to_ground * (mat3(MODEL_MATRIX) * -INSTANCE_CUSTOM.yzw)).xz, normalize((to_ground * wind).xz + vec2(1e-4)));
		VERTEX += (blows * gone.x + vec3(0.0, gone.y, 0.0)) * (1.0 - part.z);
	}
	if (plant.z < 160.0 && kind != 2 && kind != 5 && part.x < 1.5 && afloat < 0.5) {
		// The trunk leans and comes back, the branches sway on it, the leaves shiver: three speeds, each on its own share.
		float force = 0.25 + 0.75 * clamp(length(wind) / 14.0, 0.0, 1.0)
				+ 1.4 * smoothstep(14.0, 60.0, length(wind)) * (1.0 - smoothstep(90.0, 155.0, plant.z));  // a storm tears at the boughs
		force *= 1.0 - part.z;
		float ph = plant.y * 40.0 + dot(VERTEX.xz, vec2(0.13, 0.17));
		vec3 dir = normalize((vec4(wind, 0.0) * MODEL_MATRIX).xyz + vec3(1e-4));
		float slow = sin(TIME * 0.7 + plant.y * 25.0) * 0.6 + sin(TIME * 1.31 + ph) * 0.4;
		float h = COLOR.g * COLOR.g;
		VERTEX += dir * (slow + 0.5) * h * force * min(0.05 * VERTEX.y + 0.05, 1.3);
		VERTEX.y += sin(TIME * 1.9 + ph * 3.0) * COLOR.g * force * 0.06;
		if (kind == 3) {
			VERTEX += NORMAL * sin(TIME * 6.3 + ph * 11.0 + UV.y * 3.0) * COLOR.b * force * 0.02;
		}
	}
}

// How much of the far carpet's forest there is at a point of a piece, 0..1, between its nine points.
float covered(vec2 at, float half_side) {
	vec2 g = clamp(at / half_side + 1.0, 0.0, 1.999);
	ivec2 c = ivec2(g);
	int first = c.y * 3 + c.x;
	vec4 there = vec4((ivec4(cover) >> ivec4(first, first + 1, first + 3, first + 4)) & ivec4(1));
	vec2 t = fract(g);
	return mix(mix(there.x, there.y, t.x), mix(there.z, there.w, t.x), t.y);
}

void fragment() {
	int kind = kind_of(layer);
	if (kind == 5) {
		// The forest's edge goes round its crowns, not along the piece's sides.
		if (cover != 511 && covered(own.xz, horizon > 0.5 ? 265.0 : 66.0) < 0.35 + 0.30 * texture(low_color, UV).a) {
			discard;
		}
		// The far carpet, lit as the postcards it takes over from (foliage_card.gdshader). Its share of the pixels: it comes in
		// under the trees, and hands over to the horizon's larger pieces.
		if (part.x > 2.5 && foliage_scarred(mat3(INV_VIEW_MATRIX) * VERTEX)) {
			discard;
		}
		if (river_open_at.z > 0.0) {
			// Its crowns lean over the water by a few metres, unevenly (read before the test: its mipmap needs every pixel).
			float ragged = texture(low_color, UV).a;
			vec3 from_eye = mat3(INV_VIEW_MATRIX) * VERTEX;
			vec2 q = (river_open_at.xy + vec2(dot(from_eye, river_open_e1), dot(from_eye, river_open_e2))) / river_open_at.z;
			if (max(abs(q.x), abs(q.y)) < 0.495 && textureLod(river_open, vec3(q + 0.5, river_open_layer), 0.0).r < 3.0 + 6.0 * ragged) {
				discard;
			}
		}
		float last = smoothstep(0.80 * carpet.z, 0.97 * carpet.z, off);
		float n = foliage_noise(FRAGCOORD.xy + (IN_SHADOW_PASS ? vec2(0.0) : fade_turn));
		if (horizon > 0.5 ? n > last : (n <= last || n > smoothstep(0.21 * carpet.x, 0.32 * carpet.x, off))) {
			discard;
		}
		float giants = smoothstep(0.70 * carpet.y, 0.95 * carpet.y, off);
		vec4 crown = mix(texture(low_color, UV), texture(crowns_color, UV), giants) * vec4(vec3(carpet_tone), 1.0);
		crown.rgb = foliage_grade(crown.rgb);
		vec3 up_there = mix(oct_dec(texture(low_normal, UV).rg), oct_dec(texture(crowns_normal, UV).rg), giants);
		up_there = foliage_sound(normalize(to_view * up_there), up_view);
		ALBEDO = crown.rgb * (0.60 + 0.40 * crown.a);
		NORMAL = up_there;
		ROUGHNESS = 0.8;
		SPECULAR = 0.0;  // a million leaves turned every way do not shine like water
		AO = 0.45 + 0.55 * crown.a;
		AO_LIGHT_AFFECT = 0.6;
		BACKLIGHT = foliage_through(crown.rgb, 0.50) * crown.a;
		leaf = vec3(foliage_lit(crown.a, up_view, sun_view) * foliage_side(up_there, sun_view), 2.0, 0.0);
		float bank = foliage_bank(to_ground * (mat3(INV_VIEW_MATRIX) * VERTEX), off, crown.a);
		float hollow = max(0.30 * (1.0 - crown.a), bank);  // the mist lies between the crowns
		ALBEDO *= 1.0 - hollow;
		EMISSION = mix(foliage_under(crown.rgb, crown.a, 1.0, up_there, up_view, sun_view, 0.4), mix(foliage_mist_light(VIEW, sun_view), foliage_bank_light(VIEW, sun_view), clamp(bank / max(hollow, 0.01), 0.0, 1.0)), hollow);
	} else {
		float l = layer == ROOT ? SMOOTH : layer;
		vec4 c = texture(sheet_color, vec3(UV, l));
		if ((kind == 3 && c.a < 0.5) || foliage_faded(plant.x, FRAGCOORD.xy + (IN_SHADOW_PASS ? vec2(0.0) : fade_turn))) {
			discard;
		}
		// A broken trunk: one part above the break, the other under it, along the same splinters.
		float torn = 9.0;
		if (part.x > 0.5) {
			float jag = (sin(own.x * 9.0 + plant.y * 40.0) + sin(own.z * 11.0 + own.x * 4.0)) * 0.16 + abs(fract(own.x * 3.1 + own.z * 2.3) - 0.5) * 0.5;
			torn = (own.y - part.y - jag * min(0.35 + part.y * 0.4, 1.3)) * (part.x < 1.5 ? 1.0 : -1.0);
			// Under a low break only wood is left: no creeper hangs from nothing.
			// What fell loses most of its leaves on its way down, by whole boughs, and all of its creepers.
			if (torn < 0.0 || (part.x > 1.5 && part.y < 8.0 && kind != 1)
					|| (part.x < 1.5 && kind == 3 && foliage_any(floor(own.xz * 0.9) + floor(own.y * 0.9) * 17.0 + floor(plant.y * 90.0)) < 0.84 * part.z)) {
				discard;
			}
		}
		vec4 n = texture(sheet_nte, vec3(UV, l));
		vec2 ro = texture(sheet_ro, vec3(UV, l)).rg;
		// A piece of ground ends between its dead leaves, not on a line.
		if (kind == 2 && n.b * 0.75 + 0.12 > COLOR.a * 1.3) {
			discard;
		}
		if (kind <= 2 && COLOR.b > 0.02) {
			// Moss: in the hollows of a bark first, then over it.
			vec2 at = kind == 1 ? UV * vec2(1.7, 3.4) : UV * 1.7;
			float k = smoothstep(0.42, 0.62, COLOR.b + (0.5 - n.b) * 0.55);
			if (k > 0.0) {
				vec4 mc = texture(sheet_color, vec3(at, MOSS));
				vec4 mn = texture(sheet_nte, vec3(at, MOSS));
				vec2 mr = texture(sheet_ro, vec3(at, MOSS)).rg;
				k = clamp(k * 1.6 + (mn.b - 0.5) * 0.9 * (1.0 - abs(k * 2.0 - 1.0)), 0.0, 1.0);
				c.rgb = mix(c.rgb, mc.rgb * 1.15, k);
				n = mix(n, vec4(mix(n.rg, mn.rg, 0.8), 0.35, 0.0), k);
				ro = mix(ro, mr, k);
			}
		}
		// The normal of the sheet, on the surface: worked out here, the shade under the leaves needs it too.
		vec2 nt = (n.rg * 2.0 - 1.0) * (kind == 3 ? 1.0 : 1.15);
		// A card of leaves is lit as the crown it belongs to, the same from both sides (UV2.x + 0.25); a leaf in volume has two.
		vec3 face = !FRONT_FACING && bent > 0.5 ? -NORMAL : NORMAL;
		vec3 nv = normalize(TANGENT * nt.x + BINORMAL * nt.y + face * sqrt(max(1.0 - dot(nt, nt), 0.05)));
		nv = foliage_sound(nv, up_view);
		float sky = part.x > 0.5 ? max(COLOR.r, 0.55 * (part.x < 1.5 ? part.z : 1.0)) : COLOR.r;  // the forest is open over a felled tree
		vec3 col = kind == 2 ? c.rgb : foliage_hue(c.rgb, plant.y, COLOR.a);
		if (kind == 3 && l < 15.5) {  // its boughs; the creepers on it stay green
			col = foliage_turned(col, c.rgb, plant.y, species, COLOR.a);
		}
		if (kind == 1) {
			col *= 1.5;  // a bark photographed in the sun, that stands in the shade
			col *= layer == ROOT ? mix(vec3(1.0), ROOT_TONE, clamp((COLOR.a - 0.5) / 0.3, 0.0, 1.0)) : vec3(1.0);  // washed at its foot only
		}
		if (torn < 2.5 && kind == 1) {
			// The wood shows: all of it inside the trunk, and where the bark was torn off with the splinters.
			float grain = foliage_noise(floor(vec2(own.x * 34.0 + own.z * 21.0, own.y * 1.5)));
			float raw = max(FRONT_FACING ? 0.0 : 1.0, 1.0 - smoothstep(0.05, 0.45, torn + (n.b - 0.5) * 0.4));
			col = mix(col, mix(vec3(0.40, 0.23, 0.10), vec3(0.66, 0.46, 0.25), grain) * (FRONT_FACING ? 1.0 : 0.75), raw);
			n.a *= 1.0 - raw;
		}
		float thru = kind == 3 ? n.b : 0.0;
		// Far off, a pixel holds many leaves turned every way: together they shine less than one does.
		float rough = mix(ro.r, max(ro.r, 0.72), smoothstep(8.0, 32.0, plant.z));
		if (kind == 3 && l != 7.0 && l != 8.0 && l != 12.0 && l < 18.5) {
			rough = max(rough, 0.60);  // small leaves: only the large ones are waxy
		}
		float wet = wet_ground.x * (1.0 - smoothstep(25.0, 90.0, plant.z)) * (0.45 + 0.55 * sky);
		rough = mix(rough, min(rough, 0.30), wet);  // a film of rain
		col *= 1.0 - 0.22 * wet;
		ALBEDO = col * (1.0 - mist);
		NORMAL = nv;
		ROUGHNESS = rough;
		SPECULAR = kind == 3 ? mix(0.34, 0.08, max(smoothstep(6.0, 26.0, plant.z), rough > 0.59 ? 0.75 : 0.0)) : 0.22;
		AO = (0.25 + 0.75 * sky) * ro.g;
		AO_LIGHT_AFFECT = 0.45;
		BACKLIGHT = foliage_through(col, thru) * (1.0 - mist);
		leaf = vec3(1.35, 2.2, SPECULAR);
		vec3 shade = foliage_under(col, sky, ro.g, nv, up_view, sun_view, thru);
		float rays = ray_share(FRAGCOORD, VIEWPORT_SIZE);
		vec3 found = ray_found(FRAGCOORD, rays);
		RAY_LIGHT(rays, found)
		if (rays > 0.0) {  // as much comes to a leaf's other side; under a forest, instead of it, but for what comes through a leaf seen from beneath
			shade += rays * (col * found * ro.g * (1.0 + thru) - ray_forest() * foliage_under(col, sky, ro.g, nv, up_view, sun_view, 0.0));
		}
		// The openings of the canopy, mirrored on what is waxy or wet.
		float gloss = clamp(1.0 - rough, 0.0, 1.0);
		float open_ = max(dot(reflect(-VIEW, nv), up_view), 0.0);
		float fres = 0.04 + 0.5 * pow(1.0 - clamp(dot(nv, VIEW), 0.0, 1.0), 4.0);
		shade += day_light * under_light * sky * ro.g * gloss * fres * pow(open_, mix(2.0, 9.0, gloss)) * 1.6;
		// The pools of light under the canopy's openings, where the shafts end (foliage_beams.gdshader).
		if (plant.z < 90.0 && eye_ground.y < 60.0) {
			float s = dot(nv, sun_view);
			float pool = foliage_gap(foliage_ground(to_ground * (mat3(INV_VIEW_MATRIX) * VERTEX)), 0.0);
			shade += col * day_light * pool * (max(s, 0.0) + thru * vec3(0.9, 1.0, 0.3) * max(-s, 0.0)) * pool_light * (1.0 - smoothstep(55.0, 90.0, plant.z));
		}
		EMISSION = mix(shade + foliage_glow(c.rgb, n.a), foliage_mist_light(VIEW, sun_view), mist);
	}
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
