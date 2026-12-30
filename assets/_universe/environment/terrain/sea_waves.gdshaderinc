// The waves of the level sea (ocean step 3, docs/SEA.md, Waves), included by sea_common: every
// technique of the bench (Nova body/sea_waves) fills the same SeaWave, so the optics, the glint and the foam
// downstream are the same for all of them. SeaWaves (scenes/planet/sea/sea_waves.gd) sets every uniform here.
//   1 = W1, Gerstner: a sum of plane waves of integer lattice vectors n (k = 2 pi n / 8192), periodic in the
//       8192 m wrap of chunk_origin_mod: evaluated on wrapped coordinates, float32-safe, the CPU's twin exact.
//   2 = W2, FFT baked on the CPU, looping: per cascade a tile mapped by two integer vectors m1, m2 and frames.
//   3 = W3, FFT simulated on the GPU every frame (SeaGpuFft): the same tiles, one frame.
//   4 = W4, W1's displaced waves, their slopes and all the shorter waves read from pictures made once a frame (sea_sheet.gdshaderinc).
// Every wave a pixel (or a vertex) cannot hold is faded out, and its slope variance is handed back to the
// statistical glint: what is drawn plus what is not stays the wind's Cox-Munk total, from 2 m to orbit.

// Ocean step 5: the shore (each wave's own depth limit, the shore waves, the swash): sea_shore.gdshaderinc.
#include "res://assets/_universe/environment/terrain/sea_shore.gdshaderinc"

const int SEA_GW_MAX = 128;
const int SEA_CASCADES = 4;

group_uniforms waves;
// 0 = none (step 2's ripples), 1 = Gerstner, 2 = baked FFT, 3 = GPU FFT, 4 = pictures made once a frame.
uniform int sea_waves = 0;
// fmod(the shared clock, 256 s): every Gerstner frequency is a multiple of 1/256 Hz.
uniform float sea_wave_time = 0.0;
// The anchor's tangent basis (planet frame): b1 downwind. The FFT tiles' outputs are along these.
uniform vec3 sea_wave_b1 = vec3(1.0, 0.0, 0.0);
uniform vec3 sea_wave_b2 = vec3(0.0, 0.0, 1.0);
// W1: per wave (n.xyz, frequency Hz) and (amplitude m, chop x amplitude m, phase turns, wavelength m), longest
// first; the first sea_gw_vertex are displaced.
uniform vec4 sea_gw_nf[128];
uniform vec4 sea_gw_aq[128];
// Per wave, the two longer ones that sway its crests (n.xyz, frequency Hz): SeaWaves.WAVER_RAD and WAVER_PHASE.
uniform vec4 sea_gw_s1[128];
uniform vec4 sea_gw_s2[128];
const float SEA_WAVER_RAD = 1.1;
const vec2 SEA_WAVER_PHASE = vec2(17.0, 29.0);
// Over the computed beach, how far from the waterline (m) the shore's bores give way to the sea's own broken waves. The
// bores follow the distance to the shore: over the bumps of a shelf kilometres wide that drew rings of foam.
const vec2 SEA_BORES_END_M = vec2(450.0, 900.0);
uniform int sea_gw_count = 0;
uniform int sea_gw_vertex = 0;
// The sum of every wave's amplitude squared (what "the share of the energy drawn" is a share of).
uniform float sea_gw_energy = 1.0;
// The sea's significant height (m), every technique: what breaking in shallow water holds under the depth.
uniform float sea_wave_hs = 1.0;
// W2 / W3: displacement (Dx, Dz, h, dDx/dz) and derivatives (dh/dx, dh/dz, dDx/dx, dDz/dz) along b1, b2; layer =
// cascade x frames + frame.
uniform sampler2DArray sea_fft_disp : filter_linear_mipmap, repeat_enable;
uniform sampler2DArray sea_fft_deriv : filter_linear_mipmap, repeat_enable;
uniform int sea_fft_frames = 1;
// Per cascade: where its loop stands (0..1, W2), its lattice vectors, and (texel m, band slope variance along b1,
// along b2, significant height m); and the share of its band's slope variance kept at mip 0, 1, 2, 3.
uniform vec4 sea_fft_phase = vec4(0.0);
uniform vec3 sea_fft_m1[4];
uniform vec3 sea_fft_m2[4];
uniform vec4 sea_fft_band[4];
uniform vec4 sea_fft_kept[4];
// Per cascade: the angular frequency (rad/s) of its typical wave (the geometric mean of its band): what its depth limit
// is taken at (ocean step 5, shore_shallow).
uniform vec4 sea_fft_omega = vec4(1.0);
// The whitecaps: where the Jacobian falls under this (fitted per wind so the drawn foam covers what Monahan's
// law says, SeaWaves), and the coverage of the foam no wave draws (orbit, the unresolved waves).
uniform float sea_foam_jacobian = -1.0;
uniform float sea_whitecap = 0.0;
// The near displaced mesh (SeaNearPatch): radius (m from the camera, horizontal) where it hands over to the
// chunks' flat sea. 0 = no patch.
uniform float sea_patch_radius = 0.0;
group_uniforms;

// 1 on the near displaced mesh, 0 on the chunks' sea (index 11: 0 to 10 are the terrain's).
instance uniform float sea_patch : instance_index(11);


struct SeaWave {
	vec3 disp;       // horizontal displacement (model frame, tangent)
	float h;         // height (m)
	vec2 grad;       // dh/dt1, dh/dt2
	vec3 jac;        // dDt1/dt1, dDt2/dt2, dDt1/dt2
	vec2 var;        // slope variance drawn, along t1 (downwind), t2
	float energy;    // share of the waves' energy drawn (0..1)
	float foam;      // the shore's own foam (breaking in shallow water, ocean step 5), 0 offshore
	float surf;      // how broken the sea is here (0 offshore .. 1 the inner surf zone)
	float stir;      // the sand the surf holds up here (0..1; ocean step 6, shore_v6; else the surf itself)
};


SeaWave sea_wave_zero() {
	SeaWave w;
	w.disp = vec3(0.0);
	w.h = 0.0;
	w.grad = vec2(0.0);
	w.jac = vec3(0.0);
	w.var = vec2(0.0);
	w.energy = 0.0;
	w.foam = 0.0;
	w.surf = 0.0;
	w.stir = 0.0;
	return w;
}


// The spectral shore (shore_mode 2): how far the sea's significant wave, shoaled, has outgrown the depth (q > 1 breaks).
float sea_shore_q(float depth) {
	float omega_p = SHORE_TAU * shore_sea.z;
	return shore_sea.x * shore_shoal(max(omega_p, 0.05), depth) / (SHORE_GAMMA * max(depth, 1e-3));
}


// The spectral shore steepens the waves toward breaking: their horizontal displacement grows (1 offshore).
float sea_shore_chop(float depth) {
	if (shore_mode != 2 || shore_shallow != 1) {
		return 1.0;
	}
	return 1.0 + 0.8 * smoothstep(0.5, 1.0, sea_shore_q(depth));
}


// The local tangent basis: t1 downwind (the anchor's b1 made tangent here), t2 = up x t1.
void sea_wave_frame(vec3 up, out vec3 t1, out vec3 t2) {
	t1 = normalize(sea_wave_b1 - up * dot(sea_wave_b1, up));
	t2 = cross(up, t1);
}


// How much of a wave of [param lambda] metres a sampling [param spacing] metres apart can hold: 0 under 3
// samples a wavelength, 1 over 6.
float sea_wave_seen(float lambda, float spacing) {
	return smoothstep(3.0 * spacing, 6.0 * spacing, lambda);
}


// The sea in water [param depth] m deep: held under breaking, its significant height under 0.78 d (every wave
// scaled alike: the sum of the waves, not each one, breaks; one wave at a time let the troughs of a 15 m/s sea dig
// through 30 cm of water).
float sea_wave_break(float depth) {
	return clamp(0.78 * depth / max(sea_wave_hs, 1e-3), 0.0, 1.0);
}


// What a wave of [param omega] rad/s keeps in water [param depth] m deep: its own depth limit (ocean step 5,
// shore_shallow: TMA, or shoaling on the spectral shore, and breaking for what feels the bottom), else step 4's one
// cap for the whole sea ([param cap], sea_wave_break).
float sea_wave_depth(float omega, float depth, float cap) {
	return shore_shallow == 1 ? shore_wave_factor(omega, depth) : cap;
}


// Wave [param i] of W1 at wrapped position / 8192 [param q]: its phase (rad), and [param n] its wave vector there (in
// 1 / 8192 m). Its crests waver (SeaWaves._waver): straight endless waves crossing each other drew a chequer.
float sea_gw_phase(int i, vec3 q, out vec3 n) {
	vec4 nf = sea_gw_nf[i];
	vec4 s1 = sea_gw_s1[i];
	vec4 s2 = sea_gw_s2[i];
	float start = sea_gw_aq[i].z;
	vec3 c = fract(nf.xyz * q);
	vec3 c1 = fract(s1.xyz * q);
	vec3 c2 = fract(s2.xyz * q);
	vec2 sway = 6.28318530718 * fract(vec2(c1.x + c1.y + c1.z - s1.w * sea_wave_time, c2.x + c2.y + c2.z - s2.w * sea_wave_time)
			+ start * SEA_WAVER_PHASE);
	vec2 swing = SEA_WAVER_RAD * sin(sway);
	vec2 lean = SEA_WAVER_RAD * cos(sway);
	n = nf.xyz + s1.xyz * lean.x + s2.xyz * lean.y;
	return 6.28318530718 * fract(c.x + c.y + c.z - nf.w * sea_wave_time + start) + swing.x + swing.y;
}


// W1 at wrapped position [param p] (model frame), radial [param up]. [param spacing] the sampling's metres,
// [param shaded] true in fragment() (all waves, the derivatives), false in vertex() (displaced waves, no
// derivatives).
SeaWave sea_gerstner(vec3 p, vec3 up, float spacing, float depth, bool shaded) {
	SeaWave w = sea_wave_zero();
	vec3 t1;
	vec3 t2;
	sea_wave_frame(up, t1, t2);
	vec3 q = p / 8192.0;
	float shallow = sea_wave_break(depth);
	float kept = shore_shallow == 1 ? shore_break_kept(depth) : shallow;
	float chop = sea_shore_chop(depth);
	int count = shaded ? sea_gw_count : sea_gw_vertex;
	for (int i = 0; i < count; i++) {
		vec4 nf = sea_gw_nf[i];
		vec4 aq = sea_gw_aq[i];
		float wt = sea_wave_seen(aq.w, spacing);
		if (wt <= 0.0) {
			break;  // longest first: every later one is shorter still
		}
		vec3 kt;
		float th = sea_gw_phase(i, q, kt);
		float s = sin(th);
		float co = cos(th);
		float b = wt * (shore_shallow == 1 ? shore_wave_factor_b(6.28318530718 * nf.w, depth, kept) : shallow);
		float a = aq.x * b;
		float qa = aq.y * b * chop;
		vec2 kh = vec2(dot(kt, t1), dot(kt, t2));
		float kl = max(length(kh), 1e-6);
		kh /= kl;
		float k = kl * (6.28318530718 / 8192.0);
		w.h += a * co;
		w.disp -= (t1 * kh.x + t2 * kh.y) * (qa * s);
		w.energy += wt * aq.x * aq.x;
		if (shaded) {
			w.grad -= kh * (a * k * s);
			w.jac -= vec3(kh.x * kh.x, kh.y * kh.y, kh.x * kh.y) * (qa * k * co);
			w.var += 0.5 * (a * k) * (a * k) * kh * kh;
		}
	}
	w.energy /= max(sea_gw_energy, 1e-12);
	return w;
}


// W2 / W3 at wrapped position [param p]: every cascade's tile, its loop's two frames blended (W2).
// [param spacing] the sampling's metres (vertex: the mesh's; fragment: the pixel's).
SeaWave sea_fft(vec3 p, vec3 up, float spacing, float depth, bool shaded) {
	SeaWave w = sea_wave_zero();
	vec3 t1;
	vec3 t2;
	sea_wave_frame(up, t1, t2);
	float total = 0.0;
	float frames = float(max(sea_fft_frames, 1));
	float chop = sea_shore_chop(depth);
	for (int c = 0; c < SEA_CASCADES; c++) {
		vec4 band = sea_fft_band[c];
		total += band.w * band.w;
		float texel = band.x;
		if (texel <= 0.0) {
			continue;
		}
		vec2 uv = vec2(dot(p, sea_fft_m1[c]), dot(p, sea_fft_m2[c])) / 8192.0;
		float mip = max(log2(max(spacing, 1e-4) / texel), 0.0);
		float f = sea_fft_phase[c] * frames;
		float f0 = floor(f);
		float blend = f - f0;
		float l0 = float(c) * frames + mod(f0, frames);
		float l1 = float(c) * frames + mod(f0 + 1.0, frames);
		float br = sea_wave_depth(sea_fft_omega[c], depth, sea_wave_break(depth));
		vec4 d = mix(textureLod(sea_fft_disp, vec3(uv, l0), mip), textureLod(sea_fft_disp, vec3(uv, l1), mip), blend);
		d *= br;
		d.xyw *= chop;
		w.h += d.z;
		w.disp += t1 * d.x + t2 * d.y;
		// What the mip keeps of the band: mip 0..3 from the table, beyond nothing.
		float m = clamp(mip, 0.0, 3.999);
		vec4 kept4 = sea_fft_kept[c];
		float kept = mip >= 4.0 ? 0.0 : mix(kept4[int(m)], int(m) < 3 ? kept4[int(m) + 1] : 0.0, fract(m));
		w.energy += band.w * band.w * kept;
		if (shaded) {
			vec4 g = mix(textureLod(sea_fft_deriv, vec3(uv, l0), mip), textureLod(sea_fft_deriv, vec3(uv, l1), mip), blend);
			g *= br;
			g.zw *= chop;
			w.grad += g.xy;
			w.jac += vec3(g.z, g.w, d.w);
			w.var += band.yz * (kept * br * br);
		}
	}
	w.energy /= max(total, 1e-12);
	return w;
}


// The waves at [param p] by the technique of the moment (none: zero).
SeaWave sea_wave_at(vec3 p, vec3 up, float spacing, float depth, bool shaded) {
	if (sea_waves == 1 || sea_waves == 4) {
		return sea_gerstner(p, up, spacing, depth, shaded);
	}
	if (sea_waves >= 2) {
		return sea_fft(p, up, spacing, depth, shaded);
	}
	return sea_wave_zero();
}


// The sea's own waves [param w] at [param p], changed by the shore.
// The waves with the shore (ocean step 5) at [param p] in water [param depth] m deep, [param grad] the depth's gradient
// along the surface (model frame, toward the sea, its length the bed's slope; zero where unknown). Analytic shore
// (shore_mode 1): the sea's own waves cross-faded into the shore's bores by depth. Spectral shore (2): the sea's waves
// (shoaled and sharpened in sea_gerstner / sea_fft) break where a crest outgrows the depth. [param phase_depth] the
// smooth bed the shore's bores travel over (the near mesh's bathymetry, tiles alone, smoothed); negative where there is
// none (the chunks' sea): there only the surf's state and its foam, no bores drawn. [param beach] (ocean step 6, the
// computed beach: shore_dean) the signed distance to the waterline (m, positive inland) and the exported slope there,
// from the near mesh's bathymetry; x over 1e5 where there is none.
SeaWave sea_wave_shore(SeaWave w, vec3 p, vec3 up, float spacing, float depth, vec3 grad, float phase_depth, vec2 beach) {
	if (shore_mode == 0 || sea_waves == 0 || depth <= 0.0) {
		return w;
	}
	float slope = length(grad);
	if (shore_mode == 1) {
		// Over the computed beach the bores follow its own distance, not the smoothed bed: that one, a kilometre wide, is
		// over the water near a shore with dunes or hills behind it, and left 70 m of dead water along the sand.
		bool on_beach = shore_v6 == 1 && shore_dean.x > 0.0 && beach.x < 1e5;
		if ((phase_depth < 0.0 && !on_beach) || slope < 1e-5) {
			float b = smoothstep(0.85, 1.15, sea_shore_q(depth));
			float db = max(shore_sea.w, 0.2);
			w.surf = b * (1.0 - smoothstep(1.5 * db, 3.0 * db, depth));
			// Step 6: the stirred sand past the near mesh fades in further out, the broken sea's own (no bores drawn).
			w.stir = shore_v6 == 1 ? 0.45 * smoothstep(0.55, 1.15, sea_shore_q(depth))
					* (1.0 - smoothstep(1.5 * db, 3.0 * db, depth)) : w.surf;
			return w;
		}
		// The phase over one slope for the whole shore near the camera (shore_ref_slope): a local slope bends it. Over the
		// computed beach (step 6) the phase over the beach's own distance instead, and the irregular surf.
		ShoreWave s;
		if (shore_v6 == 1 && shore_dean.x > 0.0 && beach.x < 1e5) {
			s = shore_wave_v6(p, depth, max(-beach.x, 0.0), beach.y, shore_time, spacing);
		} else {
			s = shore_wave(p, phase_depth, shore_ref_slope > 0.0 ? shore_ref_slope : slope, shore_time, spacing);
		}
		// Far from the shore, on a shallow shelf: the sea's own waves, held under breaking, their high crests spilling.
		float shelf = on_beach ? smoothstep(SEA_BORES_END_M.x, SEA_BORES_END_M.y, -beach.x) : 0.0;
		if (shelf > 0.0) {
			float db = max(shore_sea.w, 0.2);
			shelf *= smoothstep(0.7, 1.1, sea_shore_q(depth)) * (1.0 - smoothstep(1.5 * db, 3.0 * db, depth));
			w.foam = shelf * smoothstep(0.18, 0.34, w.h / max(depth, 1e-3));
			w.surf = shelf;
			w.stir = 0.45 * shelf;
			s.weight *= 1.0 - smoothstep(SEA_BORES_END_M.x, SEA_BORES_END_M.y, -beach.x);
		}
		if (s.weight <= 0.0) {
			return w;
		}
		float keep = 1.0 - s.weight;
		vec3 t1;
		vec3 t2;
		sea_wave_frame(up, t1, t2);
		vec3 n = -grad / slope;  // toward the shore
		vec2 nh = vec2(dot(n, t1), dot(n, t2));
		w.h = w.h * keep + s.h * s.weight;
		w.disp *= keep;
		w.grad = w.grad * keep + nh * (s.slope * s.weight);
		w.jac *= keep;
		w.var *= keep * keep;
		w.energy *= keep;
		w.foam = max(w.foam, s.foam * s.weight);
		w.surf = max(w.surf, s.breaking * s.weight);
		w.stir = max(w.stir, s.stir * s.weight);
	} else if (shore_shallow == 1) {
		float b = smoothstep(0.7, 1.1, sea_shore_q(depth));
		// A crest standing higher than about 0.3 of the depth spills.
		w.foam = max(w.foam, b * smoothstep(0.2, 0.4, w.h / max(depth, 1e-3)));
		w.surf = b;
		w.stir = shore_v6 == 1 ? smoothstep(0.5, 1.1, sea_shore_q(depth)) * mix(0.3, 1.0, w.foam) : b;
	}
	return w;
}


// The waves at [param p] by the technique of the moment, the shore's changes made.
SeaWave sea_wave_full(vec3 p, vec3 up, float spacing, float depth, vec3 grad, bool shaded, float phase_depth,
		vec2 beach) {
	return sea_wave_shore(sea_wave_at(p, up, spacing, depth, shaded), p, up, spacing, depth, grad, phase_depth, beach);
}


// The drawn waves' Laplacian (1/m) at [param p] in water [param depth] m deep (ocean step 5, the caustics): W1 exactly,
// over the waves a sampling [param spacing] m apart holds; W2 / W3 by differences of the slope tiles of the two finest
// cascades (the short waves focus the sun: the long ones barely curve the surface).
float sea_wave_laplacian(vec3 p, vec3 up, float spacing, float depth) {
	float lap = 0.0;
	if (sea_waves == 1 || sea_waves == 4) {
		vec3 q = p / 8192.0;
		float cap = sea_wave_break(depth);
		float kept = shore_shallow == 1 ? shore_break_kept(depth) : cap;
		for (int i = 0; i < sea_gw_count; i++) {
			vec4 nf = sea_gw_nf[i];
			vec4 aq = sea_gw_aq[i];
			float wt = sea_wave_seen(aq.w, spacing);
			if (wt <= 0.0) {
				break;
			}
			vec3 kt;
			float th = sea_gw_phase(i, q, kt);
			float k = length(kt) * (6.28318530718 / 8192.0);
			float b = wt * (shore_shallow == 1 ? shore_wave_factor_b(6.28318530718 * nf.w, depth, kept) : cap);
			lap -= aq.x * b * k * k * cos(th);
		}
	} else if (sea_waves >= 2) {
		float frames = float(max(sea_fft_frames, 1));
		float n = float(textureSize(sea_fft_deriv, 0).x);
		for (int c = 2; c < SEA_CASCADES; c++) {
			float texel = sea_fft_band[c].x;
			if (texel <= 0.0) {
				continue;
			}
			vec2 uv = vec2(dot(p, sea_fft_m1[c]), dot(p, sea_fft_m2[c])) / 8192.0;
			float mip = max(log2(max(spacing, 1e-4) / texel), 0.0);
			float l0 = float(c) * frames + mod(floor(sea_fft_phase[c] * frames), frames);
			float du = exp2(mip) / n;
			float gx = textureLod(sea_fft_deriv, vec3(uv + vec2(du, 0.0), l0), mip).x
					- textureLod(sea_fft_deriv, vec3(uv - vec2(du, 0.0), l0), mip).x;
			float gz = textureLod(sea_fft_deriv, vec3(uv + vec2(0.0, du), l0), mip).y
					- textureLod(sea_fft_deriv, vec3(uv - vec2(0.0, du), l0), mip).y;
			float br = sea_wave_depth(sea_fft_omega[c], depth, sea_wave_break(depth));
			lap += (gx + gz) * br / (2.0 * texel * exp2(mip));
		}
	}
	return lap;
}


// The displaced surface's normal (model frame) from [param w]'s derivatives, and its Jacobian (det of
// I + dD: under 1 where the crests bunch, under 0 where they fold).
vec3 sea_wave_normal(SeaWave w, vec3 up, out float jacobian) {
	vec3 t1;
	vec3 t2;
	sea_wave_frame(up, t1, t2);
	float jx = 1.0 + w.jac.x;
	float jz = 1.0 + w.jac.y;
	float jxz = w.jac.z;
	jacobian = jx * jz - jxz * jxz;
	// T1 = (jx, jxz, hx), T2 = (jxz, jz, hz) in (t1, t2, up); N = T1 x T2.
	vec3 n = vec3(jxz * w.grad.y - w.grad.x * jz, w.grad.x * jxz - jx * w.grad.y, jacobian);
	return normalize(t1 * n.x + t2 * n.y + up * max(n.z, 0.05));
}


// The whitecaps at a fragment: where the drawn Jacobian folds under sea_foam_jacobian, and the coverage of
// those no wave draws there (the statistical share, Monahan's law).
float sea_foam(SeaWave w, float jacobian) {
	float drawn = sea_foam_jacobian > -0.5
			? 1.0 - smoothstep(sea_foam_jacobian - 0.04, sea_foam_jacobian + 0.04, jacobian) : 0.0;
	return clamp(max(drawn * w.energy, sea_whitecap * (1.0 - w.energy)), 0.0, 1.0);
}
