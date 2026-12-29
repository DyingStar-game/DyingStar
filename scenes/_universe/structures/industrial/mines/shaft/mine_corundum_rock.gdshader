shader_type spatial;
// The walls and floors of a village mine: the caves' corundum (cave_corundum_rock.gdshader: same tint, same
// fluorescence under the UV torch, same daylight only near the open sky), but broken by the drill instead of polished
// by water. No wet lustre, no light spreading in the stone: a dull, facetted rock.
#include "res://scenes/_universe/structures/industrial/mines/shaft/mine_rock_surface.gdshaderinc"

// Per mine (CaveMineral.dress_surface), as the caves'.
instance uniform vec3 wall_tint = vec3(0.72, 0.66, 0.58);
instance uniform float tint_strength = 0.45;
instance uniform vec4 glow = vec4(0.0);
instance uniform float open_air_source = 0.0;

// Colour of the milky rock, and of its clearer, more coloured patches as a share of it.
uniform vec3 milk_color : source_color = vec3(0.95, 0.94, 0.91);
uniform float depth_brightness : hint_range(0.0, 1.0, 0.01) = 0.78;
// Size of those patches (repeats per metre).
uniform float cloud_scale : hint_range(0.1, 10.0, 0.05) = 1.6;
// Granular corundum, for its grain only (its colour is the mine's): repeats per metre, strength (0 none).
uniform sampler2D grain_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float grain_scale : hint_range(0.05, 4.0, 0.01) = 0.7;
uniform float grain_strength : hint_range(0.0, 2.0, 0.01) = 1.0;
// Iron stains: colour and share of the surface (0..1).
uniform vec3 stain_color : source_color = vec3(0.8, 0.62, 0.43);
uniform float stain_amount : hint_range(0.0, 0.5, 0.005) = 0.03;
// Dullness of the rock between its clean grains (1 = matt).
uniform float rock_roughness : hint_range(0.0, 1.0, 0.01) = 0.9;
// Under the UV torch: how much the milk itself glows white (0 = dark beam).
uniform float fluo_base : hint_range(0.0, 1.0, 0.005) = 0.05;
// Share of the environment's ambient light in the open air (0..1).
uniform float open_air_ambient : hint_range(0.0, 1.0, 0.01) = 0.25;

varying vec3 v_pos;
varying vec3 v_normal;
varying float v_open;
varying float v_milk_glow;
varying vec3 v_grain;
varying float v_clean;

void vertex() {
	v_pos = VERTEX;
	v_normal = NORMAL;
	v_open = open_air_source > 0.5 ? COLOR.r : 0.0;
}

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float value_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash13(i), hash13(i + vec3(1, 0, 0)), f.x),
			mix(hash13(i + vec3(0, 1, 0)), hash13(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(hash13(i + vec3(0, 0, 1)), hash13(i + vec3(1, 0, 1)), f.x),
			mix(hash13(i + vec3(0, 1, 1)), hash13(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float clouds(vec3 p) {
	return value_noise(p) * 0.57 + value_noise(p * 2.03 + 17.1) * 0.29 + value_noise(p * 4.11 + 41.7) * 0.14;
}

void fragment() {
	vec3 n = normalize(v_normal);
	float pixel_m = max(length(dFdx(v_pos)), length(dFdy(v_pos)));
	vec4 broken = mine_fracture(v_pos, n, pixel_m);
	vec4 grain = mine_grain(v_pos, broken.xyz, pixel_m);

	float peak = max(max(wall_tint.r, wall_tint.g), max(wall_tint.b, 1e-3));
	vec3 hue = wall_tint / peak;
	vec3 milk = milk_color * mix(vec3(1.0), hue, tint_strength);
	vec3 deep = milk_color * depth_brightness * mix(vec3(1.0), hue, min(tint_strength + 0.4, 1.0));
	float cloud = clouds(v_pos * cloud_scale);
	vec3 colour = mix(deep, milk, smoothstep(0.3, 0.7, cloud));
	float speckle = hash13(floor(v_pos / grain_size_m)) - 0.5;
	colour *= 1.0 + speckle * 0.22 * (1.0 - smoothstep(0.25, 0.9, pixel_m / grain_size_m));
	vec3 w = pow(abs(n), vec3(4.0));
	w /= w.x + w.y + w.z;
	vec3 q = v_pos * grain_scale;
	vec3 stone = texture(grain_tex, q.zy).rgb * w.x + texture(grain_tex, q.xz).rgb * w.y + texture(grain_tex, q.xy).rgb * w.z;
	// Its mean is 0.35: around 1, it only lightens and darkens.
	colour *= mix(vec3(1.0), clamp(mix(vec3(dot(stone, vec3(0.333))), stone, 0.3) / 0.35, 0.3, 1.5), grain_strength);
	float stain = smoothstep(1.0 - stain_amount - 0.4, 1.0 - stain_amount - 0.1, clouds(v_pos * 1.3 + 91.3) + (stone.r - 0.35) * 0.4);
	colour = mix(colour, colour * stain_color, stain * 0.5);
	colour *= 1.0 - 0.4 * broken.w;
	ALBEDO = colour;

	NORMAL = normalize(mat3(VIEW_MATRIX) * (MODEL_NORMAL_MATRIX * broken.xyz));
	v_grain = normalize(mat3(VIEW_MATRIX) * (MODEL_NORMAL_MATRIX * grain.xyz));
	v_clean = grain.w;
	v_milk_glow = glow.a > 0.0 ? fluo_base : 0.0;
	ROUGHNESS = rock_roughness;
	// The sky's reflection reaches underground: no mirror term but light()'s.
	SPECULAR = 0.0;
	AO = open_air_ambient * v_open;
	AO_LIGHT_AFFECT = 0.0;
}

// Blinn-Phong highlight of a stone reflecting [f0] head on, for a roughness.
float highlight(vec3 normal, vec3 half_vector, float ndl, float roughness, float f0) {
	float alpha = max(roughness * roughness, 0.02);
	float power = 2.0 / (alpha * alpha) - 2.0;
	return f0 * (power + 8.0) / 8.0 * pow(max(dot(normal, half_vector), 0.0), max(power, 0.01)) * ndl;
}

void light() {
	if (LIGHT_COLOR.r < 0.0) {
		// The UV torch: no visible light, the milk glows.
		float uv = dot(-LIGHT_COLOR, vec3(1.0 / 3.0)) * ATTENUATION * (0.35 + 0.65 * max(dot(NORMAL, LIGHT), 0.0));
		SPECULAR_LIGHT += ALBEDO * v_milk_glow * uv;
	}
	vec3 light_colour = max(LIGHT_COLOR, vec3(0.0)) / PI * ATTENUATION * (LIGHT_IS_DIRECTIONAL ? v_open : 1.0);
	float ndl = max(dot(NORMAL, LIGHT), 0.0);
	// The engine multiplies it by the albedo afterwards.
	DIFFUSE_LIGHT += ndl * light_colour;
	vec3 half_vector = normalize(VIEW + LIGHT);
	// Corundum reflects 7.7 % head on (index 1.77), glass 4 %.
	SPECULAR_LIGHT += highlight(NORMAL, half_vector, ndl, rock_roughness, 0.077) * light_colour;
	if (v_clean > 0.0) {
		SPECULAR_LIGHT += v_clean * highlight(v_grain, half_vector, max(dot(v_grain, LIGHT), 0.0), 0.35, 0.077) * light_colour;
	}
}
