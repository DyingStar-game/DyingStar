// The dust walls as the medium pass draws them (medium.gdshader): the shape, the density and the colour of
// dust_wall_volume.gdshader, the same numbers, for wall [param k] of arrays the MediumPass fills from each wall's own
// material and instance (scenes/player/medium_pass.gd). A place of a wall is given in its box's frame (u, -0.5 to 0.5
// each way), as in dust_wall_volume.gdshader.

const int WALLS = 6;
const int WALL_SPARKS = 5;
// Rows of one wall's ground maps in the stacked textures (WallGround.SIZE, COLOUR_SIZE).
const float WALL_GROUND_ROWS = 24.0;
const float WALL_COLOUR_ROWS = 4.0;

uniform int wall_count = 0;
// From the camera's frame (metres) to each wall's box (-0.5 to 0.5).
uniform mat4 wall_from_view[6];
// xyz: the box's size (m); w: the height of its bottom over the planet's reference sphere (m).
uniform vec4 wall_size[6];
// x: the wall's own height (m); y: the share of the box's depth that is its own dust; z: how far gone it is
// (spent); w: its strength.
uniform vec4 wall_form[6];
// xyz: the sun in the wall's frame; w: the light on it.
uniform vec4 wall_sun[6];
// rgb: the dust's colour at its foot before the ground's colour map is read; a: the open air the eye is in.
uniform vec4 wall_tint[6];
// rgb: the dust's colour higher up; a: 1 once the ground's colour map is read.
uniform vec4 wall_tint_high[6];
// xy: ground_span (m); zw: ground_shift (m) (see dust_wall_volume.gdshader).
uniform vec4 wall_ground_at[6];
// rgb: the sunlight's hue on the wall (WeatherPhenomena._sunlight).
uniform vec4 wall_sun_tint[6];
// The sparks alight in each wall (DustSparks): WALL_SPARKS a wall, metres in its box's frame and brightness.
uniform vec4 wall_sparks[30];
uniform sampler3D wall_billows : repeat_enable, filter_linear;
// Each wall's ground height map (WallGround, 64 x 24) and colour map (16 x 4), stacked: wall k is the k-th band.
uniform sampler2D wall_ground : filter_linear, repeat_disable;
uniform sampler2D wall_colours : filter_linear, repeat_disable;

// dust_wall_volume.gdshader's material uniforms, with their defaults; WeatherPhenomena's own values are copied
// from the first wall's material.
uniform int wall_steps = 48;
uniform int wall_sun_steps = 3;
uniform float wall_step_m = 90.0;
uniform float wall_step_far = 0.007;
uniform float wall_thin_stride = 3.0;
uniform float wall_extinction = 0.012;
uniform float wall_billow_tile = 1.2;
uniform float wall_billow_fine = 0.27;
uniform float wall_bow = 0.12;
uniform vec2 wall_wander = vec2(0.3, 0.4);
uniform vec3 wall_wander_m = vec3(800.0, 1900.0, 4300.0);
uniform float wall_front_margin = 0.85;
uniform float wall_nose = 0.14;
uniform vec2 wall_swell_heights = vec2(3.5, 1.2);
uniform float wall_low_crest = 0.4;
uniform float wall_tail_fall = 0.9;
uniform float wall_tail_crest = 0.22;
uniform float wall_tail_dust = 0.03;
uniform float wall_tatter_heights = 5.0;
uniform float wall_edge = 0.22;
uniform float wall_erosion = 1.05;
uniform vec3 wall_roll = vec3(0.0, 5.0, -8.0);
uniform float wall_ambient = 0.35;
uniform float wall_sun_step_m = 70.0;
uniform int wall_light_every = 2;
uniform float wall_forward = 1.6;
uniform vec3 wall_spark_glow_colour : source_color = vec3(1.0, 0.93, 0.82);
uniform float wall_spark_power = 0.45;
uniform float wall_spark_reach_m = 140.0;
uniform float wall_foot_m = 300.0;
uniform float wall_foot_pale = 0.25;

const mat3 WALL_ASKEW = mat3(vec3(0.7071, 0.5657, -0.4243), vec3(-0.7071, 0.5657, -0.4243), vec3(0.0, 0.6, 0.8));
const mat3 WALL_ASKEW_FINE = mat3(vec3(0.8, 0.0, 0.6), vec3(-0.36, 0.8, 0.48), vec3(-0.48, -0.6, 0.64));

// Wall k's band of a stacked map, at the map coordinates [param uv] (clamped to the band's edge rows, as one
// wall's own map is clamped to its edge).
vec2 wall_band(vec2 uv, int k, float rows) {
	return vec2(uv.x, (float(k) + clamp(uv.y, 0.5 / rows, 1.0 - 0.5 / rows)) / float(WALLS));
}

float wall_along_front(float x_m, float wave_m, float seed) {
	float t = x_m / (wave_m * 7.0);
	return textureLod(wall_billows, vec3(t * 0.731 + seed, t * 0.317 + seed * 1.7, t * 0.183 + 0.6), 0.0).r;
}

float wall_front_m(float x_m, int k) {
	vec3 size = wall_size[k].xyz;
	float along = x_m / (size.x * 0.5);
	float deep = wall_form[k].y * size.z;
	return size.z * 0.5 - deep * wall_front_margin - wall_bow * size.x * 0.5 * along * along
			+ deep * (wall_wander.x * (0.6 * sin(x_m / wall_wander_m.x + 1.3) + 0.4 * sin(x_m / wall_wander_m.y + 4.1))
			+ wall_wander.y * sin(x_m / wall_wander_m.z + 0.7));
}

vec2 wall_ground_uv(vec3 u, int k) {
	return (u.xz * wall_size[k].xz + wall_ground_at[k].zw) / wall_ground_at[k].xy + 0.5;
}

float wall_ground_m(vec3 u, int k) {
	return textureLod(wall_ground, wall_band(wall_ground_uv(u, k), k, WALL_GROUND_ROWS), 0.0).r;
}

vec2 wall_shape(vec3 u, int k) {
	vec3 size = wall_size[k].xyz;
	float tall = wall_form[k].x;
	float along = u.x * 2.0;
	vec3 m = u * size;
	float h = ((u.y + 0.5) * size.y + wall_size[k].w - wall_ground_m(u, k)) / tall;
	float deep = wall_form[k].y * size.z;
	float swell = wall_along_front(m.x, tall * wall_swell_heights.x, 0.11) * 0.6
			+ wall_along_front(m.x, tall * wall_swell_heights.y, 0.53) * 0.4;
	float behind = wall_front_m(m.x, k) - m.z;
	float left = exp(-max(behind, 0.0) / (deep * wall_tail_fall));
	float tatter = textureLod(wall_billows, WALL_ASKEW_FINE * m / (tall * wall_tatter_heights) + 0.37, 0.0).r;
	float crest = (1.0 - along * along * along * along) * mix(wall_low_crest, 1.0, smoothstep(0.15, 0.65, swell))
			* mix(wall_tail_crest, 1.0, left) * mix(0.72, 1.0, tatter);
	float lead = 1.0 - clamp(abs(h / max(crest, 0.05) - 0.35) * 1.6, 0.0, 1.0);
	float soft = wall_edge * tall * mix(1.0, 2.5, wall_form[k].z);
	float inside = smoothstep(0.0, soft, behind + deep * wall_nose * lead * lead) * smoothstep(0.0, soft, (crest - h) * tall)
			* smoothstep(0.0, soft * 2.0, (0.5 - abs(u.x)) * size.x) * smoothstep(-0.5, -0.2, u.z - (tatter - 0.5) * 0.3);
	return vec2(inside, max(left, wall_tail_dust * smoothstep(0.2, 0.55, tatter)));
}

float wall_swells(vec3 m, int k) {
	vec3 at = (m - wall_roll * TIME) / (wall_form[k].x * wall_billow_tile);
	float a = textureLod(wall_billows, WALL_ASKEW * at, 0.0).r;
	float b = textureLod(wall_billows, WALL_ASKEW_FINE * at * 0.618 + vec3(0.29, 0.61, 0.17), 0.0).r;
	return 1.0 - (a * 0.62 + b * 0.38);
}

float wall_eaten(float base, float puff, int k) {
	float bite = wall_erosion * mix(1.0, 1.5, wall_form[k].z);
	return clamp((base - (1.0 - puff) * mix(bite, bite * 0.2, base)) * 2.5, 0.0, 1.0);
}

vec3 wall_colour_at(vec3 u, int k) {
	vec3 size = wall_size[k].xyz;
	float high = smoothstep(0.5 * wall_foot_m, 1.5 * wall_foot_m, (u.y + 0.5) * size.y + wall_size[k].w - wall_ground_m(u, k));
	if (wall_tint_high[k].a < 0.5) {
		return mix(wall_tint[k].rgb, wall_tint_high[k].rgb, high);
	}
	vec3 g = textureLod(wall_colours, wall_band(wall_ground_uv(u, k), k, WALL_COLOUR_ROWS), 0.0).rgb;
	float alt = (u.y + 0.5) * size.y + wall_size[k].w;
	float over_sea = sea_beta > 0.0 ? smoothstep(sea_top - 150.0, sea_top + 150.0, alt) : 1.0;
	float share = mix(sea_rock_tint, body_ground_share, over_sea);
	return mix(mix(g, sea_white, wall_foot_pale), mix(sea_white, g, share), high);
}

float wall_density(vec3 u, int k) {
	vec2 base = wall_shape(u, k);
	if (base.x <= 0.001) {
		return 0.0;
	}
	vec3 m = u * wall_size[k].xyz;
	float tall = wall_form[k].x;
	float fine = 1.0 - textureLod(wall_billows,
			WALL_ASKEW_FINE * (m - wall_roll * TIME * 1.6) / (tall * wall_billow_tile * wall_billow_fine), 0.0).r;
	return wall_eaten(base.x, wall_swells(m, k) * 0.65 + fine * 0.35, k) * base.y;
}

float wall_density_coarse(vec3 u, int k) {
	vec2 base = wall_shape(u, k);
	return base.x <= 0.001 ? 0.0 : wall_eaten(base.x, wall_swells(u * wall_size[k].xyz, k), k) * base.y;
}
