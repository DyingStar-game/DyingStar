// The shore of the level sea (ocean step 5, docs/SEA.md, Shore): what the water does where it feels the
// bottom. Included by sea_waves (the sea's materials) and by terrain_biome (the wet sand), each once.
//   - the depth limit of each wave by its own wavelength (TMA, Bouws 1985: a wave feels the bottom under about half its
//     wavelength; and breaking holds what feels it under 0.78 d), so the short waves and the wind's ripples live on a
//     few centimetres of water while the swell is held — step 4 held every wave alike;
//   - the swash: the waterline runs up and down the beach, an infragravity level (Stockdon 2006's setup and swash) and
//     the incident bores over it (ballistic fronts on the beach's slope), the wet sand it leaves (glossy for a few
//     seconds, then damp up to the high-water mark), the thin foam lines at the top of each run;
//   - two shore waves to compare (Nova body/sea_shore): 1 ANALYTIC, bores whose crests follow the depth contours
//     (fully refracted), slowing (shallow-water dispersion) and growing (shoaling) to their breaking depth, then
//     saturated bores with their foam; 2 SPECTRAL, the waves of the sea themselves, shoaled instead of held by TMA,
//     sharpened and broken where they outgrow the depth (no turning, no slowing).
// One deterministic function of (position, time, wind, depth, slope): its GDScript twin is SeaShore
// (scenes/planet/sea/sea_shore.gd), the same numbers on the CPU (a server could evaluate it). Time is fmod(shared
// clock, 256 s): every frequency here is a multiple of 1/256 Hz, the whole shore repeats exactly every 256 s.
// Everything is off by default (shore_mode = 0, shore_shallow = 0): another body draws exactly what it drew.

#ifndef SEA_SHORE_INC
#define SEA_SHORE_INC

#include "res://assets/_universe/environment/terrain/sea_depth.gdshaderinc"

const float SHORE_TAU = 6.28318530718;
const float SHORE_GAMMA = 0.78;
// The depth table: entry i at SHORE_TABLE_D0 x 2^(i / 2) metres (1 mm .. 46 m).
const int SHORE_TABLE_N = 32;
const float SHORE_TABLE_D0 = 0.001;
// F(U) = integral from 0 to U of du / sqrt(tanh u) at sqrt(U) = 0, 0.25 .. 6: the shallow-water phase of a wave from
// the shoreline to depth d is F(omega^2 d / g) (U + 1.132 past the table).
const float SHORE_PHASE[25] = float[](0.0, 0.5001, 1.0021, 1.5154, 2.0618, 2.6723, 3.3764, 4.1934, 5.1318, 6.1945,
		7.3820, 8.6945, 10.1320, 11.6945, 13.3820, 15.1945, 17.1320, 19.1945, 21.3820, 23.6945, 26.1320, 28.6945, 31.3820,
		34.1945, 37.1320);

group_uniforms shore;
// 0 = no shore layer (step 4), 1 = analytic shore waves, 2 = the spectral waves shoaled and broken (Nova body/sea_shore).
uniform int shore_mode = 0;
// 1 = the swash, the wet sand behind it and its foam lines (Nova body/sea_swash), with any shore_mode > 0.
uniform int shore_swash = 0;
// 1 = each wave held by its own wavelength in shallow water (Nova body/sea_shallow_waves); 0 = step 4's one cap.
uniform int shore_shallow = 0;
// x the deep sea's significant height (m), y the deep wavelength at the peak (m), z the bores' frequency (Hz, a
// multiple of 1/256), w the breaking depth of the significant wave (m). SeaWaveDriver, from SeaWaves.
uniform vec4 shore_sea = vec4(0.0);
// The bed's slope the analytic shore waves take their phase over, the same for the whole shore near the camera (the
// near mesh's shallow band, SeaNearPatch.shore_slope): the phase F(omega^2 d / g) / slope is hundreds of radians, a
// slope varying from place to place bent the crests into loops. 0 = the local slope.
uniform float shore_ref_slope = 0.0;
// The infragravity level's three frequencies (Hz, multiples of 1/256).
uniform vec3 shore_ig_f = vec3(0.01171875, 0.01953125, 0.02734375);
// fmod(the shared clock, 256 s) (Globals.reference_time, the waves' own sea_wave_time).
uniform float shore_time = 0.0;
// Per depth (SHORE_TABLE_D0 x 2^(i/2)): x the share a bottom-feeling wave keeps under breaking (TMA), y the sea's slope
// variance there over the deep sea's (TMA); z, w the same with shoaling instead of TMA (shore_mode 2). SeaShore.
uniform vec4 shore_depth_table[32];
// Ocean step 6 (docs/SEA.md, Computed beach; Nova body/sea_surf_irregular): 1 = an irregular surf (each bore its own
// height and spacing, crests broken along their length, sand stirred in patches behind the fronts), 0 = step 5's.
uniform int shore_v6 = 0;
// The beach computed under the sea (PlanetData.shore_profile, ShoreProfile): x Dean's A (m^(1/3)), y x0 (m), z x0^(2/3),
// w the closure depth (m); x = 0: none (the bores' phase is then step 5's, over the smooth bed and one slope).
uniform vec4 shore_dean = vec4(0.0);
// The beach face's slope (tan): the swash runs up it (both the sea's lens and the wet sand, the same front).
uniform float shore_face = 0.0;
// Where Dean's curve reaches the closure depth (m from the waterline), and the bores' phase (rad, at the bores'
// frequency) from the waterline out to x_c (i / 23)^2 over it: SeaShore.dean_phase_table.
uniform float shore_dean_xc = 0.0;
uniform float shore_dean_phase[24];
// Ocean step 6b: how far inland the berm's crest stands (m, ShoreProfile.crest_x): behind it, no swash.
uniform float shore_crest_x = 1e9;
group_uniforms;


float shore_table(float depth, int col) {
	if (depth <= SHORE_TABLE_D0) {
		return shore_depth_table[0][col] * max(depth, 0.0) / SHORE_TABLE_D0;
	}
	float f = clamp(2.0 * log2(depth / SHORE_TABLE_D0), 0.0, float(SHORE_TABLE_N - 1));
	int i = min(int(f), SHORE_TABLE_N - 2);
	return mix(shore_depth_table[i][col], shore_depth_table[i + 1][col], f - float(i));
}


// The wavenumber (rad/m) of a wave of [param omega] rad/s in water [param depth] m deep (Eckart's approximation of
// omega^2 = g k tanh(k d), within 5 %).
float shore_k(float omega, float depth) {
	float k0 = omega * omega / SHORE_G;
	return k0 / sqrt(max(tanh(k0 * max(depth, 1e-4)), 1e-6));
}


// Shoaling (Green's law, linear theory): how much higher a wave of [param omega] rad/s is in water [param depth] m deep
// than in deep water, sqrt(deep group speed / group speed); capped at 3 (it breaks before).
float shore_shoal(float omega, float depth) {
	float k = shore_k(omega, depth);
	float kd = k * max(depth, 1e-4);
	float n = kd > 10.0 ? 0.5 : 0.5 * (1.0 + 2.0 * kd / sinh(2.0 * kd));
	float cg = n * omega / k;
	return min(sqrt(0.5 * SHORE_G / omega / max(cg, 1e-4)), 3.0);
}


// The share of its amplitude a wave of [param omega] rad/s keeps in water [param depth] m deep (shore_shallow on):
// TMA (or shoaling, shore_mode 2), and for what feels the bottom the breaking share of the depth table.
float shore_wave_factor_b(float omega, float depth, float kept) {
	float amp = shore_mode == 2 ? shore_shoal(omega, depth) : shore_tma(omega, depth);
	return amp * mix(kept, 1.0, shore_deep_share(omega, depth));
}


// The breaking share of the depth table at [param depth] for the shore of the moment ([param kept] above).
float shore_break_kept(float depth) {
	return shore_table(depth, shore_mode == 2 ? 2 : 0);
}


float shore_wave_factor(float omega, float depth) {
	return shore_wave_factor_b(omega, depth, shore_break_kept(depth));
}


// The deep sea's slope variance kept in water [param depth] m deep (the statistical glint's share of it).
float shore_slope_ratio(float depth) {
	return shore_table(depth, shore_mode == 2 ? 3 : 1);
}


// --- noise of the shore: value noise, periodic in the 8192 m wrap ---------------------------------------------

uint shore_hash(uint h) {
	h = h * 747796405u + 2891336453u;
	h = ((h >> ((h >> 28u) + 4u)) ^ h) * 277803737u;
	return (h >> 22u) ^ h;
}


float shore_hash01(int i, int salt) {
	return float(shore_hash(uint(i) * 2654435761u ^ shore_hash(uint(salt))) & 16777215u) / 16777216.0;
}


// Value noise (0..1) at [param x] (in cells), period [param period] cells.
float shore_vnoise(vec3 x, int period) {
	vec3 i = floor(x);
	vec3 f = x - i;
	f = f * f * (3.0 - 2.0 * f);
	float v = 0.0;
	for (int k = 0; k < 8; k++) {
		vec3 o = vec3(float(k & 1), float((k >> 1) & 1), float((k >> 2) & 1));
		ivec3 c = ivec3(mod(i + o, float(period)));
		uint h = shore_hash(uint(c.x) ^ shore_hash(uint(c.y) ^ shore_hash(uint(c.z) ^ 40503u)));
		float w = mix(1.0 - f.x, f.x, o.x) * mix(1.0 - f.y, f.y, o.y) * mix(1.0 - f.z, f.z, o.z);
		v += w * float(h & 65535u) / 65535.0;
	}
	return v;
}


// --- the swash --------------------------------------------------------------------------------------------------

// What a place of the shore keeps from one time to another: the noise of its position (wrapped metres [param p]).
struct ShoreSite {
	float jitter;     // the bores' arrival here (turns): long-crested bores, a little curved
	float ig_phase;   // the infragravity level's phase here (turns), varying slowly along the shore
	float size;       // a slow along-shore change of the run-ups (0..1)
	float beta;       // the beach's slope (tan), held in [0.002, 0.25]
};


ShoreSite shore_site(vec3 p, float beta) {
	ShoreSite s;
	s.jitter = 1.5 * shore_vnoise(p / 64.0, 128);
	s.ig_phase = shore_vnoise(p / 256.0 + vec3(11.0, 3.0, 7.0), 32);
	s.size = shore_vnoise(p / 128.0 + vec3(5.0, 17.0, 2.0), 64);
	if (shore_v6 == 1) {
		// Step 6b: on a steep face the run-ups vary over metres along the shore (beach cusps, the bores' own breaks): a
		// 16 m octave in the arrival and the reach, so the waterline is a row of lobes and not a ruled line.
		s.jitter += 0.6 * shore_vnoise(p * (512.0 / 8192.0) + vec3(9.0, 4.0, 1.0), 512);
		s.size = mix(s.size, shore_vnoise(p * (512.0 / 8192.0) + vec3(2.0, 7.0, 3.0), 512), 0.6);
	}
	s.beta = clamp(beta, 0.002, 0.25);
	return s;
}


// Stockdon et al. (2006) for the deep sea of shore_sea and the slope [param beta]: x the setup, y the incident
// swash, z the infragravity swash (significant, m, vertical), w the 2 % run-up.
// Under a great storm it stops at SHORE_RUNUP_MOST: the sea is only drawn up to SEA_SWASH_TOP_M (sea_common), which the front, half as
// high again at its highest, would pass and show the sheet's own edge. The twin of SeaShore.runup_stats.
const float SHORE_RUNUP_MOST = 1.2;

vec4 shore_runup_stats(float beta) {
	float sq = sqrt(max(shore_sea.x * shore_sea.y, 0.0));
	float setup = 0.35 * beta * sq;
	float s_inc = 0.75 * beta * sq;
	float s_ig = 0.06 * sq;
	vec4 st = vec4(setup, s_inc, s_ig, 1.1 * (setup + 0.5 * sqrt(s_inc * s_inc + s_ig * s_ig)));
	return st * min(1.0, SHORE_RUNUP_MOST / max(st.w, 1e-3));
}


// The infragravity level over the still water (m) at [param t]: the setup and a sum of three slow waves whose
// significant height is the infragravity swash.
float shore_level(ShoreSite s, float t, vec4 st) {
	float sum = 0.0;
	for (int j = 0; j < 3; j++) {
		sum += sin(SHORE_TAU * (shore_ig_f[j] * t + s.ig_phase * (1.0 + 0.6 * float(j)) + 0.37 * float(j)));
	}
	return st.x + 0.25 * st.z * 0.8165 * sum;
}


// A bore's front over the level (m) [param tau] s after it reached it, running up [param r] m on the slope [param beta]:
// a ballistic rise (deceleration g beta), a slower backwash.
float shore_ballistic(float tau, float r, float beta) {
	if (r <= 0.0 || tau <= 0.0) {
		return 0.0;
	}
	float rise = sqrt(2.0 * r / SHORE_G) / beta;
	if (tau < rise) {
		float x = 1.0 - tau / rise;
		return r * (1.0 - x * x);
	}
	float x = (tau - rise) / (1.4 * rise);
	return x < 1.0 ? r * (1.0 - x * x) : 0.0;
}


// The swash front's height over the still water (m) at [param t]: the level and the highest of the last four bores.
// [param level] gets the level alone.
float shore_front(ShoreSite s, float t, vec4 st, out float level) {
	t = mod(t, 256.0);
	level = shore_level(s, t, st);
	float fb = shore_sea.z;
	if (fb <= 0.0) {
		return level;
	}
	int nb = max(int(round(256.0 * fb)), 1);
	float u = t * fb + s.jitter;
	float n = floor(u);
	float fr = u - n;
	float best = 0.0;
	for (int k = 0; k < 4; k++) {
		int idx = int(mod(n - float(k), float(nb)));
		float r = 0.5 * st.y * (0.4 + 1.4 * mix(shore_hash01(idx, 71), s.size, 0.35));
		// The oldest one fades out over its last slot rather than vanishing.
		float age = fr + float(k);
		best = max(best, shore_ballistic(age / fb, r, s.beta) * (1.0 - smoothstep(2.5, 3.8, age)));
	}
	return level + best;
}


// The water on a bed [param z] m over the still water under a swash at [param level] / [param front]: its thickness
// (m; negative = dry, by how much). Under the level the inner surf; over it the thin lens of the run-up.
float shore_film(float z, float level, float front) {
	float lens = min(0.04, 0.5 * max(front - level, 0.0));
	if (z < level) {
		return level - z + lens;
	}
	return z < front ? min(0.04, 0.5 * (front - z)) : front - z;
}


// The damp sand at [param z] over the still water (0..1): soaked near the water, drying upward to the high-water mark,
// which the largest runs leave in lobes along the shore. (One height and a fringe of 15 cm drew a ruled dark ribbon.)
float shore_damp(ShoreSite s, float z, vec4 st) {
	float top = st.w * (0.9 + 0.5 * s.size);
	return 1.0 - smoothstep(0.7 * top, 1.1 * top + 0.35, z);
}


// The wet sand at [param z] over the still water, [param t]: x soaked now (under the swash), y glossy (covered within the
// last dozen seconds: the film drains), z damp (under the high-water mark of this sea, with a capillary fringe), w the
// foam lines left at the top of the last runs.
vec4 shore_wetness(ShoreSite s, float z, float t, vec4 st) {
	float level;
	float front0 = shore_front(s, t, st, level);
	float now = front0 > z ? 1.0 : 0.0;
	float gloss = now;
	float lines = 0.0;
	float prev = front0;
	float prev2 = front0;
	// Looking back every 2 s over 16 s: when the front last covered z (the gloss), and its local highs (the lines).
	for (int j = 1; j <= 8; j++) {
		float lv;
		float f = shore_front(s, t - 2.0 * float(j), st, lv);
		if (f > z) {
			gloss = max(gloss, exp(-2.0 * float(j) / 8.0));
		}
		// prev was a local high of the front: a line of foam where it stopped, ageing since.
		if (j >= 2 && prev > f && prev >= prev2) {
			float w = 0.08 * s.beta + 0.002;
			lines = max(lines, exp(-abs(z - prev) / w) * exp(-2.0 * float(j - 1) / 14.0));
		}
		prev2 = prev;
		prev = f;
	}
	lines *= 1.0 - now;
	// Step 6b: a run that stopped under the still water (the infragravity level's troughs) left no line on the sand:
	// such lines lay on the bed and were seen through the water as bright speckled bands.
	if (shore_v6 == 1) {
		lines *= smoothstep(0.0, 0.03, z);
	}
	return vec4(now, gloss, max(shore_damp(s, z, st), gloss), lines);
}


// --- the analytic shore waves (shore_mode 1) ----------------------------------------------------------------------

// The phase (rad) from the shoreline to depth [param depth] of a wave of [param omega] rad/s on a slope [param slope].
float shore_phase(float omega, float depth, float slope) {
	float v = sqrt(max(omega * omega * depth / SHORE_G, 0.0));
	float f;
	if (v >= 6.0) {
		f = v * v + 1.132;
	} else {
		float x = v * 4.0;
		int i = min(int(x), 23);
		f = mix(SHORE_PHASE[i], SHORE_PHASE[i + 1], x - float(i));
	}
	return f / max(slope, 2e-4);
}


struct ShoreWave {
	float h;        // height over the level (m)
	float slope;    // dh along the shoreward direction (per m)
	float weight;   // how much of the sea is these waves here (0..1), the rest the spectral sea
	float breaking; // 0 before breaking .. 1 a saturated bore
	float foam;     // the bore's own foam here (0..1): its front, its roller, what it leaves behind
	float stir;     // the sand stirred up here (0..1; step 5: the breaking state itself)
};


// The bore's profile over one wave, -0.5 .. 0.5, at [param tau] (0..1, the front at 1, toward the shore): a cosine
// leaning forward before breaking ([param lean]), a sawtooth with a steep front once broken ([param b]).
float shore_profile(float tau, float lean, float b) {
	float c = 0.5 * cos(SHORE_TAU * (tau + 0.5 + 0.08 * lean * sin(SHORE_TAU * tau)));
	float front = 0.06;
	float saw = tau < 1.0 - front ? tau / (1.0 - front) - 0.5 : 0.5 - (tau - (1.0 - front)) / front;
	return mix(c, saw, b);
}


// The analytic shore waves at wrapped position [param p], in water [param depth] m deep on a slope [param slope], at
// [param t]. One train at the bores' frequency: crests on the depth contours, speed and wavelength from the depth,
// height shoaled to breaking (0.78 d), then a bore that decays toward the shore; its foam drifts with it. Seen by a
// sampling [param spacing] m apart (the mesh's, the pixel's): a bore's steep front (6 % of its wavelength) is drawn only
// where two samples fall on it, and the whole wave only where it holds 3 samples (step 3's rule), its foam always.
ShoreWave shore_wave(vec3 p, float depth, float slope, float t, float spacing) {
	ShoreWave w;
	w.h = 0.0;
	w.slope = 0.0;
	w.breaking = 0.0;
	w.foam = 0.0;
	float db = max(shore_sea.w, 0.2);
	w.weight = 1.0 - smoothstep(1.5 * db, 3.0 * db, depth);
	if (w.weight <= 0.0 || depth <= 0.0 || shore_sea.z <= 0.0) {
		w.weight = max(w.weight, 0.0);
		return w;
	}
	float omega = SHORE_TAU * shore_sea.z;
	float groups = 0.7 + 0.6 * shore_vnoise(p * (40.0 / 8192.0) + vec3(3.0, 9.0, 1.0), 40);
	float h_deep = 0.75 * shore_sea.x * groups;
	float h_shoal = h_deep * shore_shoal(omega, depth);
	float q = h_shoal / (SHORE_GAMMA * max(depth, 1e-3));
	w.breaking = smoothstep(0.85, 1.15, q);
	float height = min(h_shoal, SHORE_GAMMA * depth) * mix(1.0, 0.7, w.breaking);
	// Shoreward the phase grows: the crests travel toward the shore. The along-shore noise bends them a little.
	float theta = -shore_phase(omega, depth, slope) - omega * mod(t, 256.0)
			+ SHORE_TAU * 0.15 * shore_vnoise(p * (85.0 / 8192.0) + vec3(7.0, 1.0, 13.0), 85);
	float tau = fract(theta / SHORE_TAU);
	float lean = smoothstep(0.4, 1.0, q);
	float lambda = SHORE_TAU / shore_k(omega, depth);
	float seen = smoothstep(3.0 * spacing, 6.0 * spacing, lambda);
	float sharp = w.breaking * (1.0 - smoothstep(0.02, 0.06, spacing / lambda));
	float e = 0.004;
	float p0 = shore_profile(tau, lean, sharp);
	// The profile is periodic and continuous (the front ends where the next trough starts): a central difference.
	float dp = (shore_profile(fract(tau + e), lean, sharp) - shore_profile(fract(tau - e + 1.0), lean, sharp)) / (2.0 * e);
	w.h = height * p0 * seen;
	// d tau / dx along the shoreward direction: the local wavenumber over 2 pi.
	w.slope = height * dp * seen / lambda;
	// Foam: the white front and roller of a broken bore, and a little of what it leaves, fading behind it; a bore of a
	// few centimetres rolls little foam.
	float behind = max(0.94 - tau, 0.0);
	float roller = smoothstep(0.86, 0.94, tau) * (1.0 - smoothstep(0.985, 1.0, tau));
	w.foam = w.breaking * max(0.9 * roller, 0.3 * exp(-behind / 0.12)) * smoothstep(0.02, 0.2, height);
	w.stir = w.breaking;
	return w;
}


// --- the surf over the computed beach (ocean step 6: shore_v6, shore_dean) --------------------------------------

// The bores' phase (rad) at [param x] m seaward of the waterline over the computed beach (ShoreProfile): Dean's part
// from the table (SeaShore.dean_phase_table, finite depth), then the closure depth's flat where the exported bed is
// shallower than it, then the exported bed of slope [param g] (tan). A function of the distance, not of the depth: the
// distance (z / g of the exported surface, the bathymetry's B channel) is smooth where the depth is not.
float shore_phase_beach(float omega, float x, float g) {
	float xc = max(shore_dean_xc, 1.0);
	if (x <= xc) {
		float f = sqrt(max(x, 0.0) / xc) * 23.0;
		int i = min(int(f), 22);
		return mix(shore_dean_phase[i], shore_dean_phase[i + 1], f - float(i));
	}
	float ph = shore_dean_phase[23];
	float dc = shore_dean.w;
	float gs = max(g, 2e-4);
	float xr = max(dc / gs, xc);
	ph += shore_k(omega, dc) * (min(x, xr) - xc);
	if (x > xr) {
		ph += shore_phase(omega, gs * x, gs) - shore_phase(omega, dc, gs);
	}
	return ph;
}


// One bore's crest along its length (0..1) at [param p]: value noise of 32 m cells, a pattern of its own per bore
// [param n] of the [param nb] of the loop (whole cells of offset: periodic in the 8192 m wrap and over the loop).
float shore_crest(vec3 p, float n, int nb) {
	uint h = shore_hash(uint(int(mod(n, float(nb)))) + 77u);
	vec3 off = vec3(float(h & 255u), float((h >> 8u) & 255u), float((h >> 16u) & 255u));
	return shore_vnoise(p * (256.0 / 8192.0) + off, 256);
}


// The analytic shore waves over the computed beach, irregular (shore_v6): one train at the bores' frequency whose
// phase runs over the beach's distance ([param x] m seaward, [param g] the exported slope), and on it
//   - each bore its own spacing (the phase warped by a smooth noise of the bore count: never folding back) and its own
//     height (wave groups: a smooth noise of the bore count, and the old slow along-shore groups);
//   - each bore its own crest: a pattern along its length that sets its height and whether it breaks there — gaps where
//     it does not, the wave going on as an unbroken swell — blended from one bore to the next over the trough;
//   - crests bent by two octaves of along-shore noise;
//   - the sand it stirs (stir): strongest just behind a breaking front, settling over the wave's period, patchy along
//     the crest.
// [param depth] the water's own depth (the shoaling, the breaking); [param spacing] as shore_wave.
ShoreWave shore_wave_v6(vec3 p, float depth, float x, float g, float t, float spacing) {
	ShoreWave w;
	w.h = 0.0;
	w.slope = 0.0;
	w.breaking = 0.0;
	w.foam = 0.0;
	w.stir = 0.0;
	float db = max(shore_sea.w, 0.2);
	w.weight = 1.0 - smoothstep(1.5 * db, 3.0 * db, depth);
	if (w.weight <= 0.0 || depth <= 0.0 || shore_sea.z <= 0.0) {
		w.weight = max(w.weight, 0.0);
		return w;
	}
	float omega = SHORE_TAU * shore_sea.z;
	int nb = max(int(round(256.0 * shore_sea.z)), 1);
	float bend = 0.5 * shore_vnoise(p * (85.0 / 8192.0) + vec3(7.0, 1.0, 13.0), 85)
			+ 0.18 * shore_vnoise(p * (256.0 / 8192.0) + vec3(2.0, 11.0, 5.0), 256)
			// Step 6b: a 16 m octave swept to and fro over the loop (back where it started at 256 s: seamless; 3 m/s at most):
			// no crest piece stays straight.
			+ 0.14 * shore_vnoise(p * (512.0 / 8192.0) + vec3(0.0, 0.0, 8.0 * sin(SHORE_TAU * mod(t, 256.0) / 256.0)), 512);
	float v = (-shore_phase_beach(omega, x, g) - omega * mod(t, 256.0)) / SHORE_TAU + bend;
	// Irregular spacing: a smooth warp of the bore count (slope under 0.4: the order of the bores is kept).
	v += 0.25 * (shore_vnoise(vec3(v, 0.37, 0.71), nb) - 0.5);
	float n = floor(v);
	float tau = v - n;
	float crest = mix(shore_crest(p, n - 1.0, nb), shore_crest(p, n, nb), smoothstep(0.0, 0.2, tau));
	// Value noise sits near 0.5: its middle stretched, so about a third of a crest's length does not break.
	float along = smoothstep(0.38, 0.62, crest);
	float bore_h = 0.55 + 0.9 * shore_vnoise(vec3(v - 0.5, 0.13, 0.29), nb);
	float groups = 0.7 + 0.6 * shore_vnoise(p * (40.0 / 8192.0) + vec3(3.0, 9.0, 1.0), 40);
	float h_deep = 0.75 * shore_sea.x * groups * bore_h * mix(0.4, 1.15, along);
	float h_shoal = h_deep * shore_shoal(omega, depth);
	float q = h_shoal / (SHORE_GAMMA * max(depth, 1e-3));
	// Well inside the breaking depth no crest is left whole: white all along.
	along = max(along, smoothstep(1.6, 2.6, q));
	// A wider onset than step 5's: along a crest the height (and so q) changes over metres.
	w.breaking = smoothstep(0.75, 1.25, q);
	float height = min(h_shoal, SHORE_GAMMA * depth) * mix(1.0, 0.7, w.breaking);
	// Where the crest does not break its face stays a swell's (a broken bore's cliff without its foam was a pale ribbon).
	float lean = smoothstep(0.4, 1.0, q) * mix(0.3, 1.0, along);
	float lambda = SHORE_TAU / shore_k(omega, depth);
	float seen = smoothstep(3.0 * spacing, 6.0 * spacing, lambda);
	float sharp = w.breaking * along * (1.0 - smoothstep(0.02, 0.06, spacing / lambda));
	float e = 0.004;
	float p0 = shore_profile(tau, lean, sharp);
	float dp = (shore_profile(fract(tau + e), lean, sharp) - shore_profile(fract(tau - e + 1.0), lean, sharp)) / (2.0 * e);
	w.h = height * p0 * seen;
	w.slope = height * dp * seen / lambda;
	float behind = max(0.94 - tau, 0.0);
	float roller = smoothstep(0.86, 0.94, tau) * (1.0 - smoothstep(0.985, 1.0, tau));
	// White water where the crest breaks along its length; a bore of a few centimetres rolls little foam.
	// Step 6b: and the white water a broken bore drags behind it, over a third of its wavelength.
	w.foam = w.breaking * max(max(0.9 * roller, 0.3 * exp(-behind / 0.12)), 0.32 * exp(-behind / 0.4))
			* smoothstep(0.02, 0.2, height) * along;
	// The sand stirred by the breaking of the crest's smooth pattern (not the stretched one that sets the foam's gaps):
	// no hard side edge where a crest stops breaking.
	float q_soft = 0.75 * shore_sea.x * groups * bore_h * mix(0.4, 1.15, crest) * shore_shoal(omega, depth)
			/ (SHORE_GAMMA * max(depth, 1e-3));
	w.stir = smoothstep(0.7, 1.3, q_soft) * (0.35 + 0.65 * exp(-behind / 0.35)) * (0.5 + 0.5 * crest);
	// Over a few metres of broken water the sand hangs everywhere: the mean wave's breaking, not each bore's.
	float q_mean = 0.75 * shore_sea.x * groups * shore_shoal(omega, depth) / (SHORE_GAMMA * max(depth, 1e-3));
	w.stir = mix(w.stir, 0.6 * smoothstep(0.6, 1.2, q_mean), smoothstep(0.8, 2.5, depth));
	return w;
}


// Where the sea stirs the sand (shore_v6): plumes of 256 m cells (rip-like, the scale of a surf zone's cells) and 64 m
// ones that drift and change over the loop (periodic in the wrap and in the 256 s of the shore), 0.55 .. 1: soft.
float shore_plume(vec3 p, float t) {
	float drift = 4.0 * sin(SHORE_TAU * mod(t, 256.0) / 256.0);  // to and fro over the loop: back at 256 s, seamless
	float n = shore_vnoise(p * (32.0 / 8192.0) + vec3(0.25 * drift, 0.0, 0.0), 32);
	n = 0.7 * n + 0.3 * shore_vnoise(p * (128.0 / 8192.0) + vec3(drift, 0.0, 0.5 * drift), 128);
	return 0.55 + 0.45 * smoothstep(0.25, 0.75, n);
}


// The surf's foam pattern at wrapped position [param p] (model frame), drifting shoreward along [param shoreward] at
// [param speed] m/s: two layers fading in and out as they drift a cell (no slide, no pulse), torn by two octaves.
float shore_foam_pattern(vec3 p, vec3 shoreward, float speed, float t) {
	float cell = 6.0;
	float phase = mod(t, 256.0) * speed / cell;
	float v = 0.0;
	for (int layer = 0; layer < 2; layer++) {
		float tl = fract(phase + 0.5 * float(layer));
		float wl = layer == 0 ? sin(3.14159265 * tl) : abs(cos(3.14159265 * fract(phase)));
		vec3 q = p - shoreward * (tl * cell) + vec3(float(layer) * 31.7, 0.0, 0.0);
		float n = 0.6 * shore_vnoise(q * (5461.0 / 8192.0), 5461) + 0.4 * shore_vnoise(q * 2.0, 16384);
		v += wl * wl * n;
	}
	return v;
}


// --- caustics -----------------------------------------------------------------------------------------------------

// The sun's light focused on a bed [param depth] m under a surface of Laplacian [param laplacian] (1/m): 1 / (1 + d
// (1 - 1/n) lap), held in [0.25, 4], its contrast faded in over the first centimetres and out past a few metres (the
// sun's width blurs it).
float shore_caustic(float depth, float laplacian) {
	float det = 1.0 + depth * 0.25 * laplacian;
	float c = clamp(1.0 / max(abs(det), 0.25), 0.25, 4.0);
	float k = smoothstep(0.01, 0.06, depth) * (1.0 - smoothstep(2.0, 6.0, depth));
	return mix(1.0, c, k);
}

#endif
