// The open sea's surface as the graphics card worked it out once this frame (SeaSheet, sea_waves = 4), included by sea_common after
// sea_waves: the displaced waves' slopes and the foam their crests left, in pictures laid round the camera, and every shorter wave on four
// tiles. A pixel reads them blurred by what it covers, longer than wide where the sea is seen at a low angle; the slopes that blur loses, told by
// the mean of their squares kept beside them, go to the sun's glint and the mirrored sky.
//
// The bed changes the waves in the pictures too, as far as the near mesh's map of the depths goes (sea_sheet_bed). Past them the displaced
// waves are summed as ever (sea_gerstner).

const int SEA_SHEET_LEVELS = 4;
const int SEA_RIPPLE_TILES = 4;

group_uniforms sheet;
// Slopes along e1 and e2, the sum of their squares, how crowded the crests stand (sea_wave_normal's jacobian).
uniform sampler2DArray sea_sheet_slope : filter_linear_mipmap_anisotropic, repeat_enable, hint_default_black;
// Foam: fresh and old (0..1); the water's height (m).
uniform sampler2DArray sea_sheet_foam : filter_linear_mipmap_anisotropic, repeat_enable, hint_default_black;
// The short waves: slopes along e1 and e2, the sum of their squares, how the surface curves (1/m).
uniform sampler2DArray sea_ripple_map : filter_linear_mipmap_anisotropic, repeat_enable, hint_default_black;
// The foam seen close (sea_lace.glsl): how long it holds at a place, its bubbles, two slow clouds.
uniform sampler2DArray sea_lace : filter_linear_mipmap_anisotropic, repeat_enable, hint_default_black;
// The place the pictures are laid round (modulo 8192, planet frame) and their axes.
uniform vec3 sea_sheet_at;
uniform vec3 sea_sheet_e1 = vec3(1.0, 0.0, 0.0);
uniform vec3 sea_sheet_e2 = vec3(0.0, 0.0, 1.0);
// Per picture: uv = metres from the place x z + xy; how far it is read (m; 0: not drawn). And the slope variance of the waves it draws.
uniform vec4 sea_sheet_level[4];
uniform vec4 sea_sheet_drawn = vec4(0.0);
// Water less deep than this (m) changes its waves: the pictures know it as far as this from their place (m).
uniform float sea_sheet_deep = 1e9;
uniform float sea_sheet_bed = 0.0;
// The eye's height over the sea (m). Per picture: whether its texels are fine enough for foam.
uniform float sea_sheet_eye = 0.0;
uniform vec4 sea_sheet_foamy = vec4(0.0);
// The short waves' tiles: two lattice vectors each (then the slow clouds', and those of the far whitecaps' two turns), the slope variance and the typical frequency (rad/s) of each.
uniform vec3 sea_ripple_m1[7];
uniform vec3 sea_ripple_m2[7];
// The far whitecaps' two turns: where each is on its picture, and its age (0..1).
uniform vec3 sea_far_spots[2];
uniform vec4 sea_ripple_drawn = vec4(0.0);
uniform vec4 sea_ripple_omega = vec4(1.0);
// How much gusts and slicks change the short waves from place to place.
uniform float sea_gusts : hint_range(0.0, 1.0) = 0.55;
group_uniforms;

struct SeaSheet {
	vec2 slope;    // the displaced waves', where the pictures have them (e1, e2)
	vec2 ripple;   // the short waves'
	float drawn;   // slope variance of all the waves read
	float lost;    // what the blur took of it
	float share;   // how much of the displaced waves came from the pictures (0: sum them, 1)
	float high;    // the water's height (m), that much of it
	vec2 foam;     // fresh, old
	float foamy;   // how much of the foam came from the pictures
	float gust;    // the short waves' height here over their mean
};


// Where wrapped place [param p] is on the tile [param c], and what a step (m, planet frame) is on it.
vec2 sea_tile_uv(int c, vec3 p) {
	return vec2(dot(p, sea_ripple_m1[c]), dot(p, sea_ripple_m2[c])) / 8192.0;
}


// What water [param depth] m deep leaves of the short waves of the tile [param c].
float sea_ripple_left(int c, float depth) {
	return shore_shallow == 1 && depth < 20.0 ? shore_wave_factor(sea_ripple_omega[c], depth) * smoothstep(0.0005, 0.003, depth) : 1.0;
}


// How the short waves curve the surface (1/m) at [param p]: what gathers the sun on the bed (sea_wave_laplacian for the displaced ones).
float sea_ripple_curve(vec3 p, vec3 dx, vec3 dy, float depth) {
	float curve = 0.0;
	for (int c = 1; c < SEA_RIPPLE_TILES; c++) {
		curve += textureGrad(sea_ripple_map, vec3(sea_tile_uv(c, p), float(c)), sea_tile_uv(c, dx), sea_tile_uv(c, dy)).w * sea_ripple_left(c, depth);
	}
	return curve;
}


// The short waves at [param p], a pixel covering [param dx] by [param dy] (m, planet frame), in water [param depth] m deep.
void sea_ripples_read(inout SeaSheet s, vec3 p, vec3 dx, vec3 dy, float depth) {
	float wide = min(length(dx), length(dy));
	vec4 slow = textureGrad(sea_lace, vec3(sea_tile_uv(4, p), 0.0), sea_tile_uv(4, dx), sea_tile_uv(4, dy));
	// From too high the clouds' tile would be seen again and again.
	s.gust = 1.0 + sea_gusts * (1.0 - smoothstep(6.0, 30.0, wide)) * 2.2 * (0.6 * slow.b + 0.4 * slow.a - 0.5);
	for (int c = 0; c < SEA_RIPPLE_TILES; c++) {
		float high = s.gust * sea_ripple_left(c, depth);
		float square = high * high;
		s.drawn += sea_ripple_drawn[c] * square;
		if (wide * length(sea_ripple_m1[c]) > 2400.0) {
			s.lost += sea_ripple_drawn[c] * square;  // a pixel holds a third of the tile: its waves are lost in it
			continue;
		}
		vec4 r = textureGrad(sea_ripple_map, vec3(sea_tile_uv(c, p), float(c)), sea_tile_uv(c, dx), sea_tile_uv(c, dy));
		s.ripple += r.xy * high;
		s.lost += max(r.z - dot(r.xy, r.xy), 0.0) * square;
	}
}


// The displaced waves and the foam at [param p] from the finest picture that holds it, fading into the next at its edge.
void sea_sheet_read(inout SeaSheet s, vec3 p, vec3 dx, vec3 dy, float depth, float from_eye) {
	// A place is known modulo 8192 m: the ones past half of that would read the pictures again. And none is worked out from too high.
	float known = 1.0 - smoothstep(3000.0, 4000.0, sqrt(max(from_eye * from_eye - sea_sheet_eye * sea_sheet_eye, 0.0)));
	known *= 1.0 - smoothstep(4000.0, 5900.0, sea_sheet_eye);
	if (known <= 0.0) {
		return;
	}
	vec3 d = mod(p - sea_sheet_at + 4096.0, 8192.0) - 4096.0;
	vec2 q = vec2(dot(d, sea_sheet_e1), dot(d, sea_sheet_e2));
	vec2 qx = vec2(dot(dx, sea_sheet_e1), dot(dx, sea_sheet_e2));
	vec2 qy = vec2(dot(dy, sea_sheet_e1), dot(dy, sea_sheet_e2));
	float far = max(abs(q.x), abs(q.y));
	bool feels = depth < sea_sheet_deep;
	float left = !feels ? 1.0 : (sea_sheet_bed > 0.0 ? 1.0 - smoothstep(0.8 * sea_sheet_bed, sea_sheet_bed, length(q)) : 0.0);
	left *= known;
	float missing = 1.0 - left;
	float bed = feels && shore_shallow == 1 ? shore_slope_ratio(depth) : 1.0;
	for (int l = 0; l < SEA_SHEET_LEVELS && left > 0.001; l++) {
		vec4 level = sea_sheet_level[l];
		float w = left * (1.0 - smoothstep(0.75 * level.w, level.w, far));
		if (level.w <= 0.0 || w <= 0.0) {
			continue;
		}
		left -= w;
		vec3 uv = vec3(q * level.z + level.xy, float(l));
		vec4 a = textureGrad(sea_sheet_slope, uv, qx * level.z, qy * level.z);
		vec4 b = textureGrad(sea_sheet_foam, uv, qx * level.z, qy * level.z);
		s.slope += w * a.xy;
		s.lost += w * max(a.z - dot(a.xy, a.xy), 0.0);
		s.drawn += w * sea_sheet_drawn[l] * bed;
		s.foam += w * sea_sheet_foamy[l] * b.xy;
		s.foamy += w * sea_sheet_foamy[l];
		s.high += w * b.z;
	}
	s.share = 1.0 - left - missing;
	s.foam /= max(s.foamy, 1e-3);
}


SeaSheet sea_sheet(vec3 p, vec3 dx, vec3 dy, float depth, float from_eye) {
	SeaSheet s = SeaSheet(vec2(0.0), vec2(0.0), 0.0, 0.0, 0.0, 0.0, vec2(0.0), 0.0, 1.0);
	sea_sheet_read(s, p, dx, dy, depth, from_eye);
	sea_ripples_read(s, p, dx, dy, depth);
	return s;
}


// A slope told along the pictures' axes as a vector of the planet's frame, laid on the sea at the radial [param up].
vec3 sea_sheet_vector(vec2 slope, vec3 up) {
	vec3 v = sea_sheet_e1 * slope.x + sea_sheet_e2 * slope.y;
	return v - up * dot(v, up);
}


// The white water at [param p]: the crests' fresh foam, thick and full of bubbles, and what they left, that thins out cell by cell into a lace.
// [param foam] fresh and old, as the pictures have them.
float sea_sheet_white(vec3 p, vec3 dx, vec3 dy, vec2 foam) {
	if (foam.x + foam.y < 0.004) {
		return 0.0;
	}
	vec4 wide = textureGrad(sea_lace, vec3(sea_tile_uv(1, p), 0.0), sea_tile_uv(1, dx), sea_tile_uv(1, dy));
	vec4 close = textureGrad(sea_lace, vec3(sea_tile_uv(2, p), 0.0), sea_tile_uv(2, dx), sea_tile_uv(2, dy));
	vec4 near = textureGrad(sea_lace, vec3(sea_tile_uv(3, p), 0.0), sea_tile_uv(3, dx), sea_tile_uv(3, dy));
	float hold = 0.45 * wide.r + 0.35 * close.r + 0.2 * near.r;
	hold = smoothstep(0.12, 0.88, hold);
	// So much of the foam is left: it lies where it holds longer than that. Its edges are thin, the water shows through them.
	float left = clamp(max(foam.x, 0.8 * foam.y), 0.0, 1.0);
	float blur = smoothstep(0.05, 0.8, min(length(dx), length(dy)));
	float soft = mix(0.07, 0.5, blur);
	float lies = smoothstep(1.0 - left - soft, 1.0 - left + soft, hold) * smoothstep(0.0, 0.1, left);
	float thick = clamp((hold - 1.0 + left) * 1.3 + 0.35 * foam.x, 0.0, 1.0);
	float grain = mix(mix(0.62, 1.0, close.r) * mix(0.72, 1.0, near.g), 0.70, blur);
	return lies * mix(0.28, 1.0, thick) * mix(grain, 1.0, 0.5 * foam.x);
}


// The white water of a sea too far for the pictures' foam, [param cover] of it: spots that come and go every few seconds, more of them where
// the gusts are ([param gust]), then their mean once a pixel holds them.
float sea_far_white(vec3 p, vec3 dx, vec3 dy, float cover, float gust) {
	float blur = smoothstep(1.5, 9.0, min(length(dx), length(dy)));
	if (blur >= 1.0 || cover < 1e-5) {
		return cover;
	}
	float white = 0.0;
	for (int i = 0; i < 2; i++) {
		float age = sea_far_spots[i].z;
		float rank = textureGrad(sea_lace, vec3(sea_tile_uv(5 + i, p) + sea_far_spots[i].xy, 1.0), sea_tile_uv(5 + i, dx), sea_tile_uv(5 + i, dy)).r;
		float left = cover * 1.5 * gust * gust * smoothstep(0.0, 0.06, age) * (1.0 - age);
		white += smoothstep(0.0, 0.6, (rank - 1.0 + left) / max(left, 1e-4)) * mix(1.0, 0.3, age);
		white += 0.22 * smoothstep(1.0 - 6.0 * left, 1.0, rank) * smoothstep(0.1, 0.4, age);  // what they leave round them
	}
	return mix(min(white, 1.0), cover, blur);
}
