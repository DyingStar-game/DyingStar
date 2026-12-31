class_name SeaShore
extends RefCounted
## The shore of the level sea (ocean step 5, docs/SEA.md, Shore): the CPU twin of
## sea_shore.gdshaderinc, in double precision, the same numbers. A wave's own depth limit (TMA and breaking, or
## shoaling and breaking on the spectral shore), the swash (the infragravity level and the incident bores running up
## the beach), the wet sand behind it, the analytic shore waves. One deterministic function of (position, time, sea
## state, depth, slope): what a server would evaluate for the waterline and a body wading in it.
##
## The depth table ([method depth_table]) is computed here from the sea state and handed to the shader (uniform
## shore_depth_table): per depth, the share a bottom-feeling wave keeps so that the sea's significant height stays
## under 0.78 d, and the sea's slope variance there over the deep sea's.

const G := 9.81
const GAMMA := 0.78
const TABLE_N := 32
const TABLE_D0 := 0.001
## The shore's loop (s): every frequency is a multiple of 1 / LOOP_S (SeaWaves.LOOP_S).
const LOOP_S := 256.0
## The highest 2 % run-up over the still water (m): the sea's sheet ends 1.75 m up the beach.
const RUNUP_MOST := 1.2
## The bores' frequency goes by steps of this ratio, not with every breath of wind: the bores of two frequencies cannot be
## mixed (SeaStateFade sinks them to the waterline between the two), so the beach lost its breakers for two seconds each time.
const BORE_STEP := 1.25
## The infragravity level's three frequencies (multiples of 1 / LOOP_S): 85, 51 and 37 s.
const IG_STEPS: Array[int] = [3, 5, 7]
## sea_shore.gdshaderinc SHORE_PHASE: F(U) = integral of du / sqrt(tanh u), at sqrt(U) = 0, 0.25 .. 6.
const PHASE_TABLE: Array[float] = [0.0, 0.5001, 1.0021, 1.5154, 2.0618, 2.6723, 3.3764, 4.1934, 5.1318, 6.1945,
		7.3820, 8.6945, 10.1320, 11.6945, 13.3820, 15.1945, 17.1320, 19.1945, 21.3820, 23.6945, 26.1320, 28.6945,
		31.3820, 34.1945, 37.1320]

## Shore of the moment: 0 none, 1 analytic shore waves, 2 the spectral waves shoaled and broken (Nova body/sea_shore).
var mode := 1
## The sea state the shore sees: significant height (m), deep wavelength at the peak (m), the bores' frequency (Hz,
## a multiple of 1 / LOOP_S), the significant wave's breaking depth (m).
var hs := 0.0
var l0 := 0.0
var f_bore := 0.0
var break_depth := 0.0
## The depth table (TABLE_N rows): Vector4(kept TMA, slope ratio TMA, kept shoaling, slope ratio shoaling).
var table: Array[Vector4] = []
## Ocean step 6 (docs/SEA.md, Computed beach): the irregular surf (Nova body/sea_surf_irregular), the computed beach
## under the sea (ShoreProfile constants, PlanetData.shore_constants; empty = none) and, for the bores' frequency, where
## Dean's curve reaches the closure depth (m) and the bores' phase from the waterline out to there (DEAN_N values at
## x_c (i / (DEAN_N - 1))^2): sea_shore's shore_dean_xc, shore_dean_phase.
const DEAN_N := 24
var irregular := false
var beach_k := PackedFloat64Array()
var dean_xc := 0.0
var dean_phase := PackedFloat32Array()


## The shore for sea state [param waves] (SeaWaves, configured): the bores at its peak, the depth table from its
## spectrum, and over a computed beach ([member beach_k]) the bores' phase over it.
func configure(waves: SeaWaves, p_mode: int) -> void:
	mode = p_mode
	hs = waves.hs
	var peak := pow(BORE_STEP, roundf(log(maxf(waves.omega_peak, 1e-3)) / log(BORE_STEP)))
	f_bore = SeaWaves.quantised_hz(peak, LOOP_S) if waves.hs > 0.0 else 0.0
	var tp := 1.0 / f_bore if f_bore > 0.0 else 1.0
	l0 = G * tp * tp / TAU
	table = depth_table(waves.omega_peak, waves.alpha, hs, waves.swell)
	break_depth = breaking_depth(hs, TAU * f_bore) if f_bore > 0.0 else 0.0
	dean_xc = 0.0
	dean_phase = PackedFloat32Array()
	if beach_k.size() >= ShoreProfile.K_N and f_bore > 0.0:
		var t := dean_phase_table(TAU * f_bore, beach_k)
		dean_xc = t[0]
		dean_phase = t[1]


## Where Dean's curve of [param k] (ShoreProfile.make) reaches its closure depth (m from the waterline), and the phase
## (rad) of a wave of [param omega] rad/s from the waterline out to x_c (i / (DEAN_N - 1))^2 over it: the integral of
## Eckart's wavenumber along the curve (no closure rounding), with x = s^2 (the wavenumber grows as 1 / sqrt(x) at the
## waterline: s takes it smoothly). [x_c, PackedFloat32Array].
static func dean_phase_table(omega: float, k: PackedFloat64Array) -> Array:
	var a := k[ShoreProfile.K_A]
	var x0 := k[ShoreProfile.K_X0]
	var c0 := k[ShoreProfile.K_C0]
	var dc := k[ShoreProfile.K_DC]
	var xc := maxf(pow(dc / a + c0, 1.5) - x0, 1.0)
	var out := PackedFloat32Array()
	out.resize(DEAN_N)
	var acc := 0.0
	var s_prev := 0.0
	for i in DEAN_N:
		var s_i := sqrt(xc) * float(i) / float(DEAN_N - 1)
		var steps := 64
		for j in steps:
			var s := s_prev + (s_i - s_prev) * (j + 0.5) / steps
			var x := s * s
			var depth := a * (ShoreProfile.pow23(x + x0) - c0)
			acc += wavenumber(omega, depth) * 2.0 * s * (s_i - s_prev) / steps
		out[i] = acc
		s_prev = s_i
	return [xc, out]


## sea_shore's shore_phase_beach: the bores' phase at [param x] m seaward over the computed beach, exported slope
## [param g] (tan).
func phase_beach(omega: float, x: float, g: float) -> float:
	var xc := maxf(dean_xc, 1.0)
	if dean_phase.size() < DEAN_N:
		return 0.0
	if x <= xc:
		var f := sqrt(maxf(x, 0.0) / xc) * (DEAN_N - 1)
		var i := mini(int(f), DEAN_N - 2)
		return lerpf(dean_phase[i], dean_phase[i + 1], f - i)
	var ph: float = dean_phase[DEAN_N - 1]
	var dc := beach_k[ShoreProfile.K_DC]
	var gs := maxf(g, 2e-4)
	var xr := maxf(dc / gs, xc)
	ph += wavenumber(omega, dc) * (minf(x, xr) - xc)
	if x > xr:
		ph += phase(omega, gs * x, gs) - phase(omega, dc, gs)
	return ph


## The depth of entry [param i] of the table (m).
static func table_depth(i: int) -> float:
	return TABLE_D0 * pow(2.0, i * 0.5)


## The shader's uniforms of the shore (sea and ground materials alike).
func uniforms() -> Dictionary:
	var arr := PackedVector4Array()
	for v: Vector4 in table:
		arr.append(v)
	var ig := Vector3(IG_STEPS[0], IG_STEPS[1], IG_STEPS[2]) / LOOP_S
	var u := {"shore_sea": Vector4(hs, l0, f_bore, break_depth), "shore_ig_f": ig, "shore_depth_table": arr}
	# Ocean step 6: the irregular surf, and over a computed beach its profile and the bores' phase over it.
	u["shore_v6"] = 1 if irregular else 0
	var beach := beach_k.size() >= ShoreProfile.K_N and dean_phase.size() == DEAN_N
	u["shore_dean"] = Vector4(beach_k[ShoreProfile.K_A], beach_k[ShoreProfile.K_X0], beach_k[ShoreProfile.K_C0],
			beach_k[ShoreProfile.K_DC]) if beach else Vector4.ZERO
	u["shore_face"] = beach_k[ShoreProfile.K_M] if beach else 0.0
	u["shore_dean_xc"] = dean_xc
	# Step 6b: the berm's crest (m inland of the waterline): no swash behind it (sea_refraction).
	u["shore_crest_x"] = ShoreProfile.crest_x(beach_k) if beach else 1e9
	var ph := PackedFloat32Array()
	ph.resize(DEAN_N)
	for i in dean_phase.size():
		ph[i] = dean_phase[i]
	u["shore_dean_phase"] = ph
	return u


# --- one wave in shallow water ------------------------------------------------------------------------------------

## TMA's depth function, as an amplitude: sqrt(phi(omega sqrt(d / g))).
static func tma(omega: float, depth: float) -> float:
	var wh := omega * sqrt(maxf(depth, 0.0) / G)
	var phi := 0.5 * wh * wh if wh <= 1.0 else (1.0 - 0.5 * pow(2.0 - wh, 2.0) if wh < 2.0 else 1.0)
	return sqrt(phi)


## 1 where a wave of [param omega] rad/s does not feel a bottom [param depth] m down, 0 where it does.
static func deep_share(omega: float, depth: float) -> float:
	return smoothstep(1.5, 2.5, omega * sqrt(maxf(depth, 0.0) / G))


## Eckart's wavenumber (rad/m) of a wave of [param omega] rad/s in water [param depth] m deep.
static func wavenumber(omega: float, depth: float) -> float:
	var k0 := omega * omega / G
	return k0 / sqrt(maxf(tanh(k0 * maxf(depth, 1e-4)), 1e-6))


## Shoaling (Green's law): sqrt(deep group speed / group speed), at most 3.
static func shoal(omega: float, depth: float) -> float:
	var k := wavenumber(omega, depth)
	var kd := k * maxf(depth, 1e-4)
	var n := 0.5 if kd > 10.0 else 0.5 * (1.0 + 2.0 * kd / sinh(2.0 * kd))
	var cg := n * omega / k
	return minf(sqrt(0.5 * G / omega / maxf(cg, 1e-4)), 3.0)


## The amplitude a wave of [param omega] rad/s keeps in water [param depth] m deep given the table's breaking share
## [param kept] there; [param p_mode] 2 = shoaling instead of TMA (sea_shore's shore_wave_factor_b).
static func wave_factor(omega: float, depth: float, kept: float, p_mode: int) -> float:
	var amp := shoal(omega, depth) if p_mode == 2 else tma(omega, depth)
	return amp * lerpf(kept, 1.0, deep_share(omega, depth))


## The table's column [param col] at [param depth] (sea_shore's shore_table).
func table_at(depth: float, col: int) -> float:
	return read_table(table, depth, col)


## The same in the rows [param rows] (Vector4) of any shore: the ones drawn, while a sea gives way to another (SeaStateFade).
static func read_table(rows: Variant, depth: float, col: int) -> float:
	if rows.is_empty():
		return 1.0
	if depth <= TABLE_D0:
		return rows[0][col] * maxf(depth, 0.0) / TABLE_D0
	var f := clampf(2.0 * log(depth / TABLE_D0) / log(2.0), 0.0, TABLE_N - 1.0)
	var i := mini(int(f), TABLE_N - 2)
	return lerpf(rows[i][col], rows[i + 1][col], f - i)


## What a wave of [param omega] rad/s keeps in water [param depth] m deep on this shore.
func factor(omega: float, depth: float) -> float:
	return wave_factor(omega, depth, table_at(depth, 2 if mode == 2 else 0), mode)


## The depth table for a JONSWAP sea of peak [param omega_p] rad/s, [param alpha], significant height [param p_hs], over a
## [param swell] (SeaWaves.swell): per
## depth, the share of their amplitude the bottom-feeling waves keep so that the whole sea's Hs is 0.78 d at most, and
## the sea's slope variance there over the deep sea's, for TMA (x, y) and for shoaling (z, w).
static func depth_table(omega_p: float, alpha: float, p_hs: float, swell: Array[Vector2] = []) -> Array[Vector4]:
	var out: Array[Vector4] = []
	var n := 160
	var w_lo := 0.5 * maxf(omega_p, 0.05)
	var w_hi := sqrt(G * TAU / 0.02)
	var omegas := PackedFloat64Array()
	var energy := PackedFloat64Array()
	var slope0 := 0.0
	for i in n:
		var w0 := w_lo * pow(w_hi / w_lo, float(i) / n)
		var w1 := w_lo * pow(w_hi / w_lo, float(i + 1) / n)
		var w := sqrt(w0 * w1)
		var e := SeaWaves.jonswap(w, omega_p, alpha) * (w1 - w0)
		omegas.append(w)
		energy.append(e)
		slope0 += e * pow(w * w / G, 2.0)
	for one in swell:
		omegas.append(one.x)
		energy.append(one.y)
		slope0 += one.y * pow(one.x * one.x / G, 2.0)
	n += swell.size()
	for i in TABLE_N:
		var d := table_depth(i)
		var row := Vector4.ONE
		for m in [0, 2]:
			# Hs^2 / 16 = sum E amp^2 (s + (1 - s) B)^2 = a + 2 b B + c B^2: solved for B.
			var a := 0.0
			var b := 0.0
			var c := 0.0
			var slope := 0.0
			var amps := PackedFloat64Array()
			for j in n:
				var w := omegas[j]
				var amp := shoal(w, d) if m == 2 else tma(w, d)
				var s := deep_share(w, d)
				var e2 := energy[j] * amp * amp
				a += e2 * s * s
				b += e2 * s * (1.0 - s)
				c += e2 * (1.0 - s) * (1.0 - s)
				amps.append(amp)
			var target := pow(GAMMA * d / 4.0, 2.0)
			var kept := 1.0
			if a + 2.0 * b + c > target and c > 0.0:
				var disc := b * b - c * (a - target)
				kept = clampf((-b + sqrt(maxf(disc, 0.0))) / c, 0.0, 1.0) if disc >= 0.0 else 0.0
			for j in n:
				var w := omegas[j]
				var f: float = amps[j] * lerpf(kept, 1.0, deep_share(w, d))
				slope += energy[j] * f * f * pow(wavenumber(w, d), 2.0)
			var ratio := clampf(slope / maxf(slope0, 1e-12), 0.0, 1.5) if p_hs > 0.0 else 1.0
			if m == 0:
				row.x = kept
				row.y = ratio
			else:
				row.z = kept
				row.w = ratio
		out.append(row)
	return out


## The depth (m) at which the significant wave of [param p_hs] m (taken as 0.75 Hs), of [param omega] rad/s, shoaled,
## reaches 0.78 d: where the surf begins.
static func breaking_depth(p_hs: float, omega: float) -> float:
	if p_hs <= 0.0:
		return 0.0
	var lo := 0.005
	var hi := 100.0
	for _i in 60:
		var mid := sqrt(lo * hi)
		if 0.75 * p_hs * shoal(omega, mid) > GAMMA * mid:
			lo = mid
		else:
			hi = mid
	return sqrt(lo * hi)


# --- noise (sea_shore.gdshaderinc's, bit for bit) -----------------------------------------------------------------

static func hash_u32(h: int) -> int:
	h = (h * 747796405 + 2891336453) & 0xFFFFFFFF
	h = (((h >> ((h >> 28) + 4)) ^ h) * 277803737) & 0xFFFFFFFF
	return ((h >> 22) ^ h) & 0xFFFFFFFF


static func hash01(i: int, salt: int) -> float:
	return float(hash_u32(((i * 2654435761) & 0xFFFFFFFF) ^ hash_u32(salt)) & 16777215) / 16777216.0


## Value noise (0..1) at [param x] (cells), period [param period] cells.
static func vnoise(x: Vector3, period: int) -> float:
	var i := x.floor()
	var f := x - i
	f = f * f * (Vector3(3.0, 3.0, 3.0) - 2.0 * f)
	var v := 0.0
	for k in 8:
		var o := Vector3(k & 1, (k >> 1) & 1, (k >> 2) & 1)
		var cx := int(fposmod(i.x + o.x, period))
		var cy := int(fposmod(i.y + o.y, period))
		var cz := int(fposmod(i.z + o.z, period))
		var h := hash_u32(cx ^ hash_u32(cy ^ hash_u32(cz ^ 40503)))
		var w := lerpf(1.0 - f.x, f.x, o.x) * lerpf(1.0 - f.y, f.y, o.y) * lerpf(1.0 - f.z, f.z, o.z)
		v += w * float(h & 65535) / 65535.0
	return v


# --- the swash ----------------------------------------------------------------------------------------------------

## A place of the shore at wrapped position [param p] (metres, the 8192 m wrap), on a slope [param beta]:
## {jitter, ig_phase, size, beta} (sea_shore's ShoreSite). [param p_irregular] (step 6b, shore_v6): the 16 m octave of
## the run-ups' arrival and reach along the shore.
static func site(p: Vector3, beta: float, p_irregular := false) -> Dictionary:
	var s := {"jitter": 1.5 * vnoise(p / 64.0, 128), "ig_phase": vnoise(p / 256.0 + Vector3(11, 3, 7), 32),
			"size": vnoise(p / 128.0 + Vector3(5, 17, 2), 64), "beta": clampf(beta, 0.002, 0.25)}
	if p_irregular:
		s.jitter = float(s.jitter) + 0.6 * vnoise(p * (512.0 / 8192.0) + Vector3(9, 4, 1), 512)
		s.size = lerpf(float(s.size), vnoise(p * (512.0 / 8192.0) + Vector3(2, 7, 3), 512), 0.6)
	return s


## Stockdon et al. (2006): Vector4(setup, incident swash, infragravity swash, 2 % run-up), m, on slope [param beta]. No more than
## RUNUP_MOST under a great storm (sea_shore.gdshaderinc, SHORE_RUNUP_MOST).
func runup_stats(beta: float) -> Vector4:
	var sq := sqrt(maxf(hs * l0, 0.0))
	var setup := 0.35 * beta * sq
	var s_inc := 0.75 * beta * sq
	var s_ig := 0.06 * sq
	var st := Vector4(setup, s_inc, s_ig, 1.1 * (setup + 0.5 * sqrt(s_inc * s_inc + s_ig * s_ig)))
	return st * minf(1.0, RUNUP_MOST / maxf(st.w, 1e-3))


## The infragravity level over the still water (m) at [param t].
func level(s: Dictionary, t: float, st: Vector4) -> float:
	var sum := 0.0
	for j in 3:
		sum += sin(TAU * (IG_STEPS[j] / LOOP_S * t + float(s.ig_phase) * (1.0 + 0.6 * j) + 0.37 * j))
	return st.x + 0.25 * st.z * 0.8165 * sum


## A bore's front over the level [param tau] s after it reached it, running up [param r] m on slope [param beta].
static func ballistic(tau: float, r: float, beta: float) -> float:
	if r <= 0.0 or tau <= 0.0:
		return 0.0
	var rise := sqrt(2.0 * r / G) / beta
	if tau < rise:
		var x := 1.0 - tau / rise
		return r * (1.0 - x * x)
	var y := (tau - rise) / (1.4 * rise)
	return r * (1.0 - y * y) if y < 1.0 else 0.0


## The swash front's height over the still water (m) at [param t]: Vector2(front, level).
func front(s: Dictionary, t: float, st: Vector4) -> Vector2:
	t = fposmod(t, LOOP_S)
	var lv := level(s, t, st)
	if f_bore <= 0.0:
		return Vector2(lv, lv)
	var nb := maxi(roundi(LOOP_S * f_bore), 1)
	var u := t * f_bore + float(s.jitter)
	var n := floorf(u)
	var fr := u - n
	var best := 0.0
	for k in 4:
		var idx := int(fposmod(n - k, nb))
		var r := 0.5 * st.y * (0.4 + 1.4 * lerpf(hash01(idx, 71), float(s.size), 0.35))
		var age := fr + k
		best = maxf(best, ballistic(age / f_bore, r, float(s.beta)) * (1.0 - smoothstep(2.5, 3.8, age)))
	return Vector2(lv + best, lv)


## The water's thickness (m; negative = dry) on a bed [param z] m over the still water.
static func film(z: float, p_level: float, p_front: float) -> float:
	var lens := minf(0.04, 0.5 * maxf(p_front - p_level, 0.0))
	if z < p_level:
		return p_level - z + lens
	return minf(0.04, 0.5 * (p_front - z)) if z < p_front else p_front - z


## The water over a bed [param z] m above the still water at wrapped position [param p] on slope [param beta], time
## [param t]: its thickness (m, negative = dry). What a body wading at the waterline stands in.
func water_on(p: Vector3, z: float, beta: float, t: float) -> float:
	var s := site(p, beta, irregular)
	var st := runup_stats(float(s.beta))
	var fl := front(s, t, st)
	var lv := fl.y * (1.0 - smoothstep(0.0, 2.0 * maxf(st.z, 0.05), -z))
	return film(z, lv, maxf(fl.x, lv))


# --- the analytic shore waves -------------------------------------------------------------------------------------

static func phase(omega: float, depth: float, slope: float) -> float:
	var v := sqrt(maxf(omega * omega * depth / G, 0.0))
	var f := 0.0
	if v >= 6.0:
		f = v * v + 1.132
	else:
		var x := v * 4.0
		var i := mini(int(x), 23)
		f = lerpf(PHASE_TABLE[i], PHASE_TABLE[i + 1], x - i)
	return f / maxf(slope, 2e-4)


static func profile(tau: float, lean: float, b: float) -> float:
	var c := 0.5 * cos(TAU * (tau + 0.5 + 0.08 * lean * sin(TAU * tau)))
	var fr := 0.06
	var saw := tau / (1.0 - fr) - 0.5 if tau < 1.0 - fr else 0.5 - (tau - (1.0 - fr)) / fr
	return lerpf(c, saw, b)


## The analytic shore waves' height over the level (m) at wrapped [param p], depth [param depth], bed slope
## [param slope], time [param t]: Vector3(height, weight in the sea, breaking state) (sea_shore's shore_wave).
func shore_wave(p: Vector3, depth: float, slope: float, t: float) -> Vector3:
	var db := maxf(break_depth, 0.2)
	var weight := 1.0 - smoothstep(1.5 * db, 3.0 * db, depth)
	if weight <= 0.0 or depth <= 0.0 or f_bore <= 0.0:
		return Vector3(0.0, maxf(weight, 0.0), 0.0)
	var omega := TAU * f_bore
	var groups := 0.7 + 0.6 * vnoise(p * (40.0 / 8192.0) + Vector3(3, 9, 1), 40)
	var h_shoal := 0.75 * hs * groups * shoal(omega, depth)
	var q := h_shoal / (GAMMA * maxf(depth, 1e-3))
	var b := smoothstep(0.85, 1.15, q)
	var height := minf(h_shoal, GAMMA * depth) * lerpf(1.0, 0.7, b)
	var theta := -phase(omega, depth, slope) - omega * fposmod(t, LOOP_S) \
			+ TAU * 0.15 * vnoise(p * (85.0 / 8192.0) + Vector3(7, 1, 13), 85)
	var tau := theta / TAU - floorf(theta / TAU)
	return Vector3(height * profile(tau, smoothstep(0.4, 1.0, q), b), weight, b)


# --- the irregular surf over the computed beach (ocean step 6) -----------------------------------------------------

## sea_shore's shore_crest: bore [param n] (of [param nb] a loop)'s crest along its length at wrapped [param p] (0..1).
static func crest(p: Vector3, n: float, nb: int) -> float:
	var h := hash_u32((int(fposmod(n, float(nb))) + 77) & 0xFFFFFFFF)
	var off := Vector3(h & 255, (h >> 8) & 255, (h >> 16) & 255)
	return vnoise(p * (256.0 / 8192.0) + off, 256)


## sea_shore's shore_wave_v6 (without the sampling's filter: every wave drawn): the irregular bores at wrapped [param p]
## over water [param depth] m deep, [param x] m seaward of the waterline over the computed beach of exported slope
## [param g], at [param t]. Vector4(height over the level (m), weight in the sea, breaking state, stirred sand).
func shore_wave_v6(p: Vector3, depth: float, x: float, g: float, t: float) -> Vector4:
	var db := maxf(break_depth, 0.2)
	var weight := 1.0 - smoothstep(1.5 * db, 3.0 * db, depth)
	if weight <= 0.0 or depth <= 0.0 or f_bore <= 0.0:
		return Vector4(0.0, maxf(weight, 0.0), 0.0, 0.0)
	var omega := TAU * f_bore
	var nb := maxi(roundi(LOOP_S * f_bore), 1)
	var bend := 0.5 * vnoise(p * (85.0 / 8192.0) + Vector3(7, 1, 13), 85) \
			+ 0.18 * vnoise(p * (256.0 / 8192.0) + Vector3(2, 11, 5), 256) \
			+ 0.14 * vnoise(p * (512.0 / 8192.0) + Vector3(0, 0, 8.0 * sin(TAU * fposmod(t, LOOP_S) / LOOP_S)), 512)
	var v := (-phase_beach(omega, x, g) - omega * fposmod(t, LOOP_S)) / TAU + bend
	v += 0.25 * (vnoise(Vector3(v, 0.37, 0.71), nb) - 0.5)
	var n := floorf(v)
	var tau := v - n
	var cr := lerpf(crest(p, n - 1.0, nb), crest(p, n, nb), smoothstep(0.0, 0.2, tau))
	var along := smoothstep(0.38, 0.62, cr)
	var bore_h := 0.55 + 0.9 * vnoise(Vector3(v - 0.5, 0.13, 0.29), nb)
	var groups := 0.7 + 0.6 * vnoise(p * (40.0 / 8192.0) + Vector3(3, 9, 1), 40)
	var h_shoal := 0.75 * hs * groups * bore_h * lerpf(0.4, 1.15, along) * shoal(omega, depth)
	var q := h_shoal / (GAMMA * maxf(depth, 1e-3))
	along = maxf(along, smoothstep(1.6, 2.6, q))
	var b := smoothstep(0.75, 1.25, q)
	var height := minf(h_shoal, GAMMA * depth) * lerpf(1.0, 0.7, b)
	var behind := maxf(0.94 - tau, 0.0)
	var q_soft := 0.75 * hs * groups * bore_h * lerpf(0.4, 1.15, cr) * shoal(omega, depth) / (GAMMA * maxf(depth, 1e-3))
	var stir := smoothstep(0.7, 1.3, q_soft) * (0.35 + 0.65 * exp(-behind / 0.35)) * (0.5 + 0.5 * cr)
	var q_mean := 0.75 * hs * groups * shoal(omega, depth) / (GAMMA * maxf(depth, 1e-3))
	stir = lerpf(stir, 0.6 * smoothstep(0.6, 1.2, q_mean), smoothstep(0.8, 2.5, depth))
	return Vector4(height * profile(tau, smoothstep(0.4, 1.0, q) * lerpf(0.3, 1.0, along), b * along), weight, b, stir)
