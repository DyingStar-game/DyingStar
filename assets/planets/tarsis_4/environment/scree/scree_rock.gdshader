shader_type spatial;
// The blocks and stones fallen from the walls of an Earth-like massif (Nova's scatter).
//
// They are the massif's own rock: the same three scans as its walls (dm_earth.gdshader) laid over each stone by position,
// and its colours, given for each block of the scatter (DmEarth.dress). Each stone is one shade of them. The models carry,
// in their vertex colours, their edges (red: 1 an edge, 0.5 a face, 0 a notch), the number of the stone (green) and
// how much of the sky it sees (blue). The fade in and the rain are nova_rock.gdshader's.

uniform sampler2DArray t_rock : filter_linear_mipmap_anisotropic, repeat_enable;   // three scans: normal xy, sqrt(luminance / mean) / 2, occlusion
uniform float tile_m = 2.6;                       // side (m) of the scan on a stone
uniform vec3 bounce = vec3(0.062, 0.071, 0.086);  // light sent back into the shade, for a sun of 1 facing the rock (dm_earth.gdshader)

// The massif's rock (linear), what grows on it and how much, its share of rust and of coloured beds.
instance uniform vec3 rock_dark = vec3(0.047, 0.047, 0.051);
instance uniform vec3 rock_grey = vec3(0.123, 0.119, 0.116);
instance uniform vec3 rock_pale = vec3(0.243, 0.233, 0.214);
instance uniform vec3 rock_rust = vec3(0.179, 0.107, 0.064);
instance uniform vec4 growth = vec4(0.0);
instance uniform vec2 rust_beds = vec2(0.3, 0.0);

global uniform vec3 nova_cam_cell;
global uniform vec4 wet_ground;  // wet_ground.gdshaderinc
global uniform vec3 nova_cam_rest;
instance uniform vec3 fade_cell;
instance uniform vec3 fade_rest;
instance uniform float fade_end_m = 0.0;
const float FADE_BAND = 0.2;

varying vec3 l_pos;
varying vec3 l_nrm;
varying vec3 axis_x;
varying vec3 axis_y;
varying vec3 axis_z;
varying vec3 stone;     // edge -1..1, sky seen, height over the model's foot (m)
varying flat vec4 draw; // four numbers of the stone, 0..1
varying float f_open;

vec4 hash4(vec3 p) {
	vec4 q = fract(vec4(p.xyz, p.x + p.y) * vec4(0.1031, 0.1030, 0.0973, 0.1099));
	q += dot(q, q.wzxy + 33.33);
	return fract((q.xxyz + q.yzzw) * q.zywx);
}

void vertex() {
	float sc = length(MODEL_MATRIX[0].xyz);
	draw = hash4(floor(INSTANCE_CUSTOM.xyz * 16.0) + 61.0 * floor(COLOR.g * 255.0 + 0.5));
	l_pos = VERTEX * sc + 40.0 * draw.xyz;      // each stone reads its own part of the scans
	stone = vec3(2.0 * COLOR.r - 1.0, COLOR.b, VERTEX.y * sc);
	if (fade_end_m > 0.0) {
		float away = length((fade_cell - nova_cam_cell) + (fade_rest - nova_cam_rest) + INSTANCE_CUSTOM.xyz);
		VERTEX *= 1.0 - smoothstep(fade_end_m * (1.0 - FADE_BAND), fade_end_m, away);
	}
	l_nrm = NORMAL;
	axis_x = normalize(MODELVIEW_MATRIX[0].xyz);
	axis_y = normalize(MODELVIEW_MATRIX[1].xyz);
	axis_z = normalize(MODELVIEW_MATRIX[2].xyz);
}

// One of the scans on the three axes of the stone (dm_earth.gdshader): relative luminance and occlusion; dn gets its relief.
vec2 scan(vec3 p, vec3 w, float layer, inout vec3 dn, float relief) {
	vec4 x = texture(t_rock, vec3(p.z, -p.y, layer)), y = texture(t_rock, vec3(p.xz, layer)), z = texture(t_rock, vec3(p.x, -p.y, layer));
	vec4 sum = x * w.x + y * w.y + z * w.z;
	dn += 2.0 * relief * (vec3(0.0, x.g - 0.5, x.r - 0.5) * w.x + vec3(y.r - 0.5, 0.0, y.g - 0.5) * w.y + vec3(z.r - 0.5, z.g - 0.5, 0.0) * w.z);
	return vec2(4.0 * sum.b * sum.b, sum.a);
}

void fragment() {
	vec3 n = normalize(l_nrm), w = pow(abs(n), vec3(6.0)), dn = vec3(0.0);
	w /= w.x + w.y + w.z;
	float away = length(VERTEX), near = 1.0 - smoothstep(25.0, 120.0, away);
	float layer = floor(draw.w * 2.999);
	vec2 wide = scan(l_pos / (3.7 * tile_m), w, layer, dn, 0.7), grain = vec2(1.0);
	if (near > 0.0) {
		grain = mix(grain, scan(l_pos / tile_m, w, layer, dn, 1.2 * near), near);
	}
	// They all come from one wall: close shades of its grey, a few freshly broken ones paler, a few darker; the rust is a
	// stain on some of their old faces, and only beds of several colours give stones of several colours.
	vec3 rock = rock_grey * (0.86 + 0.32 * draw.x);
	rock = mix(rock, rock_pale, 0.50 * smoothstep(0.66, 0.98, draw.y));
	rock = mix(rock, rock_dark, 0.50 * smoothstep(0.80, 0.99, draw.z));
	rock = mix(rock, mix(rock_rust, rock_grey, 0.35), 0.75 * smoothstep(1.02 - 0.6 * rust_beds.x, 1.30 - 0.4 * rust_beds.x, draw.z + 0.9 * (wide.x - 0.8)));
	rock = mix(rock, mix(rock_rust, rock_pale, 0.10 + 0.55 * draw.y * draw.y) * (0.82 + 0.36 * draw.x), 0.8 * rust_beds.y);
	float lum = mix(1.0, wide.x, 0.6) * mix(1.0, grain.x, 0.85);
	rock *= clamp(lum, 0.12, 2.4) * (1.0 + 0.30 * smoothstep(0.1, 0.9, stone.x)) * (1.0 - 0.5 * smoothstep(0.1, 0.9, -stone.x));
	// Where the slopes are green, moss and small plants take the tops, and the foot is dark with earth.
	float moss = growth.a * smoothstep(0.30, 0.75, n.y + 0.55 * (1.0 - lum) + 0.4 * (draw.z - 0.5));
	ALBEDO = mix(rock, growth.rgb * (0.6 + 0.7 * lum), 0.85 * moss) * mix(0.62, 1.0, smoothstep(0.0, 0.35, stone.z));
	f_open = stone.y * mix(1.0, wide.y * grain.y, 0.8);
	AO = f_open;
	AO_LIGHT_AFFECT = 0.25;
	ROUGHNESS = 0.90;
	// soaked by the rain (CloudSky)
	ALBEDO *= mix(vec3(1.0), 0.60 + 0.28 * ALBEDO, wet_ground.x);
	ROUGHNESS = mix(ROUGHNESS, 0.40, wet_ground.x * 0.85);
	METALLIC = 0.0;
	SPECULAR = 0.35;
	NORMAL = normalize(NORMAL + (axis_x * dn.x + axis_y * dn.y + axis_z * dn.z) * (1.0 - 0.6 * moss));
}

// The walls' light (dm_earth.gdshader): the sun, and what the lit rock and the sky around send back into the shade.
void light() {
	DIFFUSE_LIGHT += max(dot(NORMAL, LIGHT), 0.0) * ATTENUATION * LIGHT_COLOR / PI;
	if (LIGHT_IS_DIRECTIONAL) {
		DIFFUSE_LIGHT += bounce * f_open * smoothstep(-0.05, 0.30, dot(axis_y, LIGHT)) * (0.65 + 0.35 * dot(axis_y, NORMAL)) * LIGHT_COLOR / PI;
	}
}
