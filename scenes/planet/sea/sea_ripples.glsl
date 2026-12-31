#[compute]
#version 450
// The waves shorter than the displaced ones, down to 2 cm, as they stand now: their spectrum on four tiles (SeaSheet), two a layer, each the
// slopes along e1 and e2 as one complex number. The spectrum: JONSWAP's tail, then the short waves the wind itself holds up (Elfouhaily et al.
// 1997). A wave's own chance is drawn from its place on the tile: when the wind turns or grows it only changes height.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#include "sea_sheet_frame.glslinc"
layout(set = 1, binding = 0, rgba32f) uniform restrict writeonly image2DArray waves;
const int SIDE = 256;
const float G = 9.81;
const float SKIN = 7.3e-5;  // the water's skin over its density (m3/s2)
const float K_M = 370.0;    // the slowest wave (rad/m)

uint mix_up(uint h) {
	h = h * 747796405u + 2891336453u;
	h = ((h >> ((h >> 28u) + 4u)) ^ h) * 277803737u;
	return (h >> 22u) ^ h;
}

// Two numbers of a normal law for wave [a] of tile [c].
vec2 chance(int c, ivec2 a) {
	uint h = mix_up(uint(a.x + 512) + 1024u * uint(a.y + 512) + 1048576u * uint(c));
	uint h2 = mix_up(h ^ 0x9E3779B9u);
	float r = sqrt(-2.0 * log((float(h >> 8u) + 1.0) / 16777217.0));
	float t = TAU * float(h2 >> 8u) / 16777216.0;
	return r * vec2(cos(t), sin(t));
}

// The energy per area of k-space of the wave [k] (rad/m).
float energy(vec2 k, float kl) {
	float w = sqrt(G * kl);
	float r = w / f.wind.w;
	float low = 0.5 * f.rise.x * exp(-1.25 / (r * r * r * r));
	float c = sqrt(G / kl + SKIN * kl);
	float high = f.rise.y / c * exp(-0.25 * pow(kl / K_M - 1.0, 2.0));
	float b = mix(low, high, smoothstep(log(6.0), log(60.0), log(kl)));
	// Donelan and Banner's spreading; few waves run against the wind that raises them.
	float beta = pow(10.0, -0.4 + 0.8393 * exp(-0.567 * log(r * r)));
	float turn = acos(clamp(dot(k, f.wind.xy) / kl, -1.0, 1.0));
	float ch = cosh(beta * turn);
	float d = beta / (2.0 * tanh(beta * 0.5 * TAU)) / (ch * ch);
	return b / (kl * kl * kl * kl) * d * mix(0.2, 1.0, smoothstep(-0.3, 0.4, dot(k, f.wind.xy) / kl));
}

vec2 wave(int c, ivec2 a) {
	vec4 tile = f.tile[c];
	vec4 band = f.band[c];
	vec2 k = tile.xy * float(a.x) + tile.zw * float(a.y);
	float kl = length(k);
	if (kl < band.x || kl >= band.y || a.x == -SIDE / 2 || a.y == -SIDE / 2) {
		return vec2(0.0);
	}
	float half_h = 0.5 * sqrt(band.z);
	float turns = round(sqrt(G * kl + SKIN * kl * kl * kl) * LOOP_S / TAU);  // whole turns in the clock's loop
	float w = TAU * fract(turns * (f.t1.w / LOOP_S));
	vec2 h0 = chance(c, a) * (half_h * sqrt(energy(k, kl)));
	vec2 h1 = chance(c, -a) * (half_h * sqrt(energy(-k, kl)));
	float co = cos(w), si = sin(w);
	vec2 h = vec2(h0.x * co + h0.y * si, h0.y * co - h0.x * si) + vec2(h1.x * co + h1.y * si, h1.x * si - h1.y * co);
	// i kx h + i (i ky h)
	return vec2(-k.x * h.y - k.y * h.x, k.x * h.x - k.y * h.y);
}

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	ivec2 a = id.xy - ivec2(greaterThanEqual(id.xy, ivec2(SIDE / 2))) * SIDE;
	imageStore(waves, id, vec4(wave(id.z * 2, a), wave(id.z * 2 + 1, a)));
}
