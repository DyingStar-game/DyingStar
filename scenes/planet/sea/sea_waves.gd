class_name SeaWaves
extends RefCounted
## The waves of a body's level sea (ocean step 3, docs/SEA.md, Waves): ONE sea state, from the wind
## and the fetch, that every wave technique of the bench draws (Nova body/sea_waves):
##   W1 GERSTNER  a sum of Gerstner waves drawn from the directional spectrum, evaluated in the shader (displacement
##                in vertex(), normals in fragment()) and exactly on the CPU here ([method height_at]);
##   W2 BAKED     FFT cascades baked on the CPU at load (SeaFftNative.cs), looping in time, sampled by the shader;
##   W3 GPU       the same cascades simulated every frame by compute shaders (SeaGpuFft);
##   W4 SHEET     W1's displaced waves, exactly, with their slopes, their foam and all the shorter waves worked out once a
##                frame into pictures laid round the camera (SeaSheet): a pixel reads them, whatever the number of waves.
##
## The displaced waves are the same with every technique but W2 and W3: they are the sea what floats rides on (SeaSwell), and
## the shorter ones, a few centimetres high, are only shaded. A long swell from storms far away runs under the wind's own sea.
## What no technique resolves stays a slope variance in the statistical glint (sea_common's sea_lobe): the
## Cox-Munk total of the wind minus what is drawn, so the glint keeps its brightness from 2 m to orbit.
##
## Where the waves live on a sphere: every wave is a plane wave of the planet-local 3D position whose wave vector
## is 2 pi n / 8192 with n an INTEGER vector — exactly periodic in the 8192 m wrap the terrain's chunk_origin_mod
## uses, so the shader evaluates it on wrapped coordinates (float32-safe) and the CPU on doubles, the same
## numbers. n is chosen tangent to the sphere at the ANCHOR (the HEALPix nside-16 pixel centre under the camera,
## [method anchor_for]): within the ~380 km pixel the waves keep their wavelength to 0.05 %. Far from the anchor
## the waves would stretch, but there they are sub-pixel and only their statistics are drawn. The FFT cascades map
## their tile by two integer vectors m1, m2 the same way, and each mode's true wave vector (a m1 + b m2) is what
## its frequency and amplitude are computed from: the tile may be a little sheared, the waves are not.
##
## Time: every frequency is a multiple of 1 / LOOP_S Hz, so the sea is exactly periodic and the shader is handed
## fmod(time, LOOP_S) computed in double ([method time_of]): no float32 drift after hours.

enum { NONE, GERSTNER, BAKED, GPU, SHEET }
## The techniques by number (Nova body/sea_waves), for labels.
const TECHNIQUE_NAMES := ["aucune", "Gerstner", "FFT précalculée", "FFT GPU", "calculée une fois par image"]
const WRAP := 8192.0
const GRAVITY := 9.81
## The sea's period (s): every wave's frequency is a multiple of 1 / LOOP_S.
const LOOP_S := 256.0
## The anchor's HEALPix level: the waves are laid tangent to the sphere at this pixel's centre.
const ANCHOR_NSIDE := 16
## Uniform array size of sea_waves.gdshaderinc (SEA_GW_MAX).
const MAX_GERSTNER := 128
## Per quality (0 basse, 1 moyenne, 2 haute): the wind's waves displaced and shaded, and shorter ones shaded only (W1 alone).
const GERSTNER_VERTEX: Array[int] = [24, 44, 56]
const GERSTNER_DETAIL: Array[int] = [12, 24, 24]
## The longest and shortest Gerstner wave, as a multiple of the peak's frequency / in metres.
const GERSTNER_LOW_FREQ := 0.6
const GERSTNER_SPLIT_FREQ := 4.0
const GERSTNER_SHORTEST_M := 0.08
## The swell: waves of nearly one length and one way, raised by storms far off and there in any weather, so close in length
## that they come in sets. Two of them cross. Its significant height (m) on the open sea, its periods (s), how much of
## the period its waves spread over, and of the way (rad), and the open water (m) it needs to come in.
const SWELL_HS: Array[float] = [1.25, 0.6]
const SWELL_PERIOD_S: Array[float] = [12.5, 9.0]
const SWELL_WAVES: Array[int] = [4, 2]
const SWELL_SPREAD := Vector2(0.07, 0.16)
const SWELL_FETCH_M := Vector2(50000.0, 180000.0)
## Where the storms that send them are (longitude, latitude, degrees): each swell leaves its own along the great circle.
const SWELL_STORMS: Array[Vector2] = [Vector2(-160.0, 58.0), Vector2(75.0, -52.0)]
## Crests that waver: a few dozen straight, endless waves crossing each other draw a chequer, plain to see from high up
## in the sun's glint. Each wave's phase is swayed by two longer waves, WAVER_RAD radians each, whose wave vectors are
## these shares of its own, turned by these angles (rad) to one side and to the other of its way. They travel with
## the wave's groups, at half its speed. The heights and the energy stay the spectrum's.
const WAVER_RAD := 1.1
const WAVER_SHARE: Array[Vector2] = [Vector2(0.10, 0.16), Vector2(0.17, 0.25)]
const WAVER_TURN: Array[Vector2] = [Vector2(0.5, 1.4), Vector2(-1.5, -2.6)]
## Where a swaying wave starts (turns): the wave's own phase times this, so that they do not all agree anywhere.
const WAVER_PHASE: Array[float] = [17.0, 29.0]
## FFT cascades: tiles of 8192 / n metres (745, 174, 41 and 9.8 m; prime n: they repeat together only every
## 8192 m), each keeping the wavelengths from 4 of its texels up to the next coarser cascade's limit; the finest
## goes down to 2 texels (0.3 m at 64 x 64, 0.08 m at 256 x 256).
const CASCADE_DIV: Array[int] = [11, 47, 199, 839]
## FFT tile resolution per quality, baked (W2) and GPU (W3); frames of a baked loop.
const BAKED_SIZE: Array[int] = [64, 64, 128]
const BAKED_FRAMES: Array[int] = [32, 64, 64]
const GPU_SIZE: Array[int] = [64, 128, 256]
## Largest phase step between two baked frames (rad) for the shortest wave of a cascade: it sets the cascade's loop.
const BAKED_MAX_STEP := 0.6
## Breaking: a wave's height is held under this share of the water depth (Miche / McCowan, H < 0.78 d).
const BREAK_RATIO := 0.78

var technique := NONE
var quality := 1
## Wind speed (m/s, 10 m over the sea) and its unit direction (planet-local).
var wind_speed := 7.0
var wind_dir := Vector3.RIGHT
## Fetch (m): how far the wind has blown over water; a short fetch gives a younger, shorter sea (JONSWAP).
var fetch_m := 200000.0
## Choppiness: the horizontal displacement as a share of the height (Tessendorf's lambda); held under breaking loops.
var chop := 0.8
var seed := 1
## Unit radial of the anchor (planet-local) and the tangent basis there: b1 downwind, b2 = up x b1.
var anchor := Vector3.UP
var b1 := Vector3.RIGHT
var b2 := Vector3.FORWARD
## The sea state: peak angular frequency (rad/s), significant height (m), JONSWAP alpha.
var omega_peak := 1.0
var hs := 0.0
## The swell's significant height (m), beside [member hs], the wind's own sea.
var swell_hs := 0.0
## Its waves: each one's frequency (rad/s) and its share of the variance of the sea's height (m2).
var swell: Array[Vector2] = []
var alpha := 0.0081
## W1: each wave {n: Vector3 (integer), f: Hz (multiple of 1/LOOP_S), a: m, q: chop, phase: turns, k: rad/m,
## khat: unit tangent at the anchor}, longest first; the first [member vertex_count] are displaced.
var waves: Array[Dictionary] = []
var vertex_count := 0
## W2 / W3: per cascade {m1, m2 (integer Vector3), k_lo, k_hi (rad/m), size_m, loop_s}.
var cascades: Array[Dictionary] = []


## The anchor (unit radial) for a camera at planet-local [param local_cam]: its HEALPix nside-16 pixel's centre.
static func anchor_for(local_cam: Vector3) -> Vector3:
	if local_cam.length_squared() < 1.0:
		return Vector3.UP
	return HEALPix.pix2vec_nest(ANCHOR_NSIDE, HEALPix.vec2pix_nest(ANCHOR_NSIDE, local_cam.normalized())).normalized()


## The shader's clock: [param t] seconds (Globals.reference_time, shared by every machine) wrapped to [param period].
static func time_of(t: float, period := LOOP_S) -> float:
	return fposmod(t, period)


## Whether the technique [param t] sums the displaced waves one by one (the arrays of gerstner_uniforms), as what floats does.
static func sums_waves(t: int) -> bool:
	return t == GERSTNER or t == SHEET


## The sea state for [param wind] m/s along [param dir] (planet-local, any length), over [param anchor_dir].
func configure(p_technique: int, p_quality: int, p_wind: float, dir: Vector3, anchor_dir: Vector3,
		p_fetch_m: float = 200000.0, p_chop: float = 0.8, p_seed: int = 1) -> void:
	technique = p_technique
	quality = clampi(p_quality, 0, 2)
	wind_speed = maxf(p_wind, 0.0)
	fetch_m = maxf(p_fetch_m, 1000.0)
	chop = clampf(p_chop, 0.0, 1.5)
	seed = p_seed
	anchor = anchor_dir.normalized()
	var w := dir - anchor * dir.dot(anchor)
	if w.length_squared() < 1e-10:
		w = anchor.cross(Vector3.UP) if absf(anchor.y) < 0.9 else anchor.cross(Vector3.RIGHT)
	b1 = w.normalized()
	b2 = anchor.cross(b1).normalized()
	var peak := peak_omega(wind_speed, fetch_m)
	omega_peak = peak
	alpha = jonswap_alpha(wind_speed, fetch_m)
	_build_gerstner()
	_build_cascades()


# --- the spectrum -------------------------------------------------------------------------------------------

## JONSWAP's peak (rad/s) for [param wind] m/s over [param fetch] m, never lower than the fully developed sea's
## (Pierson-Moskowitz, 0.855 g / U).
static func peak_omega(wind: float, fetch: float) -> float:
	var u := maxf(wind, 0.5)
	var jonswap := 22.0 * pow(GRAVITY * GRAVITY / (u * fetch), 1.0 / 3.0)
	return maxf(jonswap, 0.855 * GRAVITY / u)


## JONSWAP's alpha (Hasselmann 1973) for [param wind] m/s over [param fetch] m.
static func jonswap_alpha(wind: float, fetch: float) -> float:
	var u := maxf(wind, 0.5)
	return 0.076 * pow(u * u / (fetch * GRAVITY), 0.22)


## The JONSWAP frequency spectrum S(omega) (m^2 s) at [param omega] rad/s (gamma 3.3).
static func jonswap(omega: float, omega_p: float, p_alpha: float) -> float:
	if omega <= 0.0:
		return 0.0
	var sigma := 0.07 if omega <= omega_p else 0.09
	var r := exp(-pow(omega - omega_p, 2.0) / (2.0 * sigma * sigma * omega_p * omega_p))
	return p_alpha * GRAVITY * GRAVITY / pow(omega, 5.0) * exp(-1.25 * pow(omega_p / omega, 4.0)) * pow(3.3, r)


## Donelan-Banner's spreading beta at [param omega] for a peak at [param omega_p]: D(theta) ~ sech^2(beta theta).
static func spreading_beta(omega: float, omega_p: float) -> float:
	var r := omega / omega_p
	if r < 0.95:
		return 2.61 * pow(r, 1.3)
	if r < 1.6:
		return 2.28 * pow(r, -1.3)
	return pow(10.0, -0.4 + 0.8393 * exp(-0.567 * log(r * r)))


## Donelan-Banner's normalised spreading D(theta) (1/rad) at [param theta] from the wind.
static func spreading(theta: float, omega: float, omega_p: float) -> float:
	var beta := spreading_beta(omega, omega_p)
	var c := cosh(beta * theta)
	return beta / (2.0 * tanh(beta * PI)) / (c * c)


## Deep-water dispersion: omega (rad/s) of a wave of [param k] rad/m.
static func dispersion(k: float) -> float:
	return sqrt(GRAVITY * k)


## Cox and Munk's clean-surface slope variance (upwind, crosswind) at [param wind] m/s: sea_common's twin.
static func cox_munk(wind: float) -> Vector2:
	var u := maxf(wind, 0.0)
	return Vector2(0.0015 + 3.16e-3 * u, 0.0015 + 1.92e-3 * u)


## Monahan and O'Muircheartaigh's whitecap coverage (share of the surface) at [param wind] m/s, under 1.
static func whitecap_coverage(wind: float) -> float:
	return minf(3.84e-6 * pow(maxf(wind, 0.0), 3.41), 1.0)


## Koepke (1984): over Monahan's coverage, whitecaps reflect 0.22 on average (fresh foam 0.55 to 0.7, fading as it
## thins). The sea draws its foam at the fresh foam's albedo (sea_common's foam_albedo, 0.7), so the share of the
## surface it covers is the one that gives that mean: Monahan x 0.22 / 0.7. (Step 3 covered Monahan's whole share
## at 0.7: three times the whitecaps' light, seen most from afar and from orbit.) 0.09 % of the sea at 7 m/s,
## 1.2 % at 15 m/s.
const FOAM_EFFECTIVE_REFLECTANCE := 0.22
const FOAM_FRESH_ALBEDO := 0.7


## The share of the surface the sea draws as fresh foam at [param wind] m/s (drawn and statistical alike).
static func foam_coverage(wind: float) -> float:
	return whitecap_coverage(wind) * FOAM_EFFECTIVE_REFLECTANCE / FOAM_FRESH_ALBEDO


## The Jacobian of the displacement under which the share foam_coverage of this sea is the foam's (the near foam then covers what
## the far statistics say). The Jacobian is the shader's sea_wave_normal's, det of I + dD: one less the sum of what each displaced
## wave's crest piles up there, so many waves out of step that it follows a normal law round 1.
func foam_jacobian() -> float:
	var spread := 0.0
	for w in waves:
		if w.vertex:
			spread += 0.5 * pow(float(w.q) * float(w.a) * float(w.k), 2.0)
	var cover := foam_coverage(wind_speed)
	return 1.0 - sqrt(spread) * rare(cover) if cover > 1e-5 and spread > 0.0 else -1.0


## How many standard deviations from its mean a normal law is past, a share [param p] of the time (under a half; Abramowitz and
## Stegun 26.2.23, to 5e-4).
static func rare(p: float) -> float:
	var t := sqrt(-2.0 * log(clampf(p, 1e-9, 0.5)))
	return t - (2.515517 + t * (0.802853 + t * 0.010328)) / (1.0 + t * (1.432788 + t * (0.189269 + t * 0.001308)))


# --- W1: the Gerstner waves -----------------------------------------------------------------------------------

## A uniform value in [0, 1) from [param i] and [param salt], the same on every machine.
func _hash01(i: int, salt: int) -> float:
	var h: int = (i * 747796405 + salt * 2891336453 + seed * 277803737) & 0xFFFFFFFF
	h = ((h >> ((h >> 28) + 4)) ^ h) * 277803737 & 0xFFFFFFFF
	h = (h >> 22) ^ h
	return float(h & 0xFFFFFF) / 16777216.0


## The integer lattice vector nearest the tangent wave vector [param k_vec] (rad/m): n with k = 2 pi n / WRAP.
static func lattice(k_vec: Vector3) -> Vector3:
	var n := k_vec * (WRAP / TAU)
	return Vector3(roundf(n.x), roundf(n.y), roundf(n.z))


## The tangent part at the anchor of the wave vector of lattice [param n] (rad/m).
func tangent_k(n: Vector3) -> Vector3:
	var k := n * (TAU / WRAP)
	return k - anchor * k.dot(anchor)


## A frequency (Hz) made a multiple of 1 / [param period], at least one step.
static func quantised_hz(omega: float, period := LOOP_S) -> float:
	return maxf(roundf(omega / TAU * period), 1.0) / period


func _build_gerstner() -> void:
	waves.clear()
	vertex_count = 0
	hs = 0.0
	_add_wind_waves()
	_add_swell()
	waves.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return x.lambda > y.lambda)
	# The displaced waves first, longest first (a detail wave is always shorter than a displaced one). Their crests lean as
	# much as [member chop] asks, held where they would fold back over a crest four times steeper than the mean one.
	var steep := 0.0
	for w: Dictionary in waves:
		if w.vertex:
			vertex_count += 1
			steep += 0.5 * pow(w.k * w.a, 2.0)
	var q := minf(chop, 0.9 / maxf(4.0 * sqrt(steep), 1e-6))
	for w: Dictionary in waves:
		w.q = q if w.vertex else 0.0


## One more wave: of angular frequency [param omega], going [param theta] rad to the left of [param along] (unit, tangent), [param amp] m
## high; the [param i]th drawn, its phase from [param i] and [param salt].
func _add_wave(omega: float, along: Vector3, theta: float, amp: float, i: int, salt: int, displaced: bool) -> void:
	var k := omega * omega / GRAVITY
	var n := lattice((along * cos(theta) + anchor.cross(along) * sin(theta)) * k)
	var kt := tangent_k(n)
	var kl := kt.length()
	if kl <= 0.0:
		return
	waves.append({"n": n, "f": quantised_hz(dispersion(kl)), "a": amp, "q": 0.0,
			"phase": _hash01(i, salt), "k": kl, "khat": kt / kl, "lambda": TAU / kl, "vertex": displaced,
			"sway": [_waver(n, 0), _waver(n, 1)]})


## The way a storm's swell goes at the anchor: along the great circle that leaves it.
func swell_way(storm: int) -> Vector3:
	var from := HEALPix.lonlat2vec(SWELL_STORMS[storm].x, SWELL_STORMS[storm].y).normalized()
	var way := anchor * from.dot(anchor) - from
	return way.normalized() if way.length_squared() > 1e-6 else b1


func _add_swell() -> void:
	var comes := smoothstep(SWELL_FETCH_M.x, SWELL_FETCH_M.y, fetch_m)
	swell_hs = 0.0
	swell = []
	if comes <= 0.0:
		return
	var m0 := 0.0
	for s in SWELL_HS.size():
		var count: int = SWELL_WAVES[s]
		var amp := SWELL_HS[s] * comes / 4.0 * sqrt(2.0 / count)
		var way := swell_way(s)
		for j in count:
			var at := (j + 0.5) / count * 2.0 - 1.0
			var i := 200 + s * 16 + j
			var omega := TAU / SWELL_PERIOD_S[s] * (1.0 + SWELL_SPREAD.x * (at + 0.3 * (_hash01(i, 11) - 0.5)))
			_add_wave(omega, way, SWELL_SPREAD.y * (2.0 * _hash01(i, 23) - 1.0), amp, i, 37, true)
			swell.append(Vector2(omega, 0.5 * amp * amp))
			m0 += 0.5 * amp * amp
	swell_hs = 4.0 * sqrt(m0)


## The wind's own sea: waves drawn from the spectrum, the shorter ones only for the technique that shades them one by one.
func _add_wind_waves() -> void:
	if wind_speed < 0.2:
		return
	var nv: int = GERSTNER_VERTEX[quality]
	var nd: int = GERSTNER_DETAIL[quality] if technique != SHEET else 0
	var lo := GERSTNER_LOW_FREQ * omega_peak
	var mid := GERSTNER_SPLIT_FREQ * omega_peak
	var hi := maxf(dispersion(TAU / GERSTNER_SHORTEST_M), mid * 1.5)
	var m0 := 0.0
	for i in nv + nd:
		# Log-spaced bins: nv over [lo, mid], nd over [mid, hi].
		var a_lo := lo if i < nv else mid
		var a_hi := mid if i < nv else hi
		var j := i if i < nv else i - nv
		var count := nv if i < nv else nd
		var w0 := a_lo * pow(a_hi / a_lo, float(j) / count)
		var w1 := a_lo * pow(a_hi / a_lo, float(j + 1) / count)
		var omega := w0 * pow(w1 / w0, 0.25 + 0.5 * _hash01(i, 11))
		var energy := jonswap(omega, omega_peak, alpha) * (w1 - w0)
		# A direction from the spreading at this frequency (inverse of its CDF, stratified by the golden ratio).
		var beta := spreading_beta(omega, omega_peak)
		var u := 2.0 * fposmod(0.5 + i * 0.6180339887 + 0.15 * _hash01(i, 23), 1.0) - 1.0
		var theta := atanh(clampf(u * tanh(beta * PI), -0.999999, 0.999999)) / beta
		var amp := sqrt(2.0 * energy)
		_add_wave(omega, b1, theta, amp, i, 37, i < nv)
		m0 += 0.5 * amp * amp
	hs = 4.0 * sqrt(m0)


## The wave [param side] (0, 1) that sways the crests of the wave of lattice [param n]: its own lattice vector and
## its frequency (Hz, a multiple of 1 / LOOP_S; it may be negative or 0). From [param n] alone: a wave found in two sea
## states sways the same in both.
func _waver(n: Vector3, side: int) -> Vector4:
	var id := int(n.x) * 73856093 ^ int(n.y) * 19349663 ^ int(n.z) * 83492791
	var turn := lerpf(WAVER_TURN[side].x, WAVER_TURN[side].y, _hash01(id, 41 + side))
	var share := lerpf(WAVER_SHARE[side].x, WAVER_SHARE[side].y, _hash01(id, 47 + side))
	var kt := tangent_k(n)
	var e := lattice(kt.rotated(anchor, turn) * share)
	# The groups' speed is half the crests': omega_e = k_e . khat x omega / (2 k).
	var hz := dispersion(kt.length()) / TAU * 0.5 * tangent_k(e).dot(kt) / kt.length_squared()
	return Vector4(e.x, e.y, e.z, roundf(hz * LOOP_S) / LOOP_S)


## The significant height (m) of the wind's sea and the swell together.
func total_hs() -> float:
	return sqrt(hs * hs + swell_hs * swell_hs)


## The Gerstner waves' slope variance (along b1, along b2) of the waves longer than [param shortest_m].
func gerstner_slope_variance(shortest_m := 0.0) -> Vector2:
	var v := Vector2.ZERO
	for w: Dictionary in waves:
		if w.lambda < shortest_m:
			continue
		var ka2: float = 0.5 * pow(w.k * w.a, 2.0)
		var kh: Vector3 = w.khat
		v += Vector2(ka2 * pow(kh.dot(b1), 2.0), ka2 * pow(kh.dot(b2), 2.0))
	return v


## The shader's arrays for W1: [n.xyz, f], [a, q a, phase, lambda] and the two waves that sway it ([n.xyz, f] each) per
## wave (sea_waves.gdshaderinc).
func gerstner_uniforms() -> Dictionary:
	var nf := PackedVector4Array()
	var aq := PackedVector4Array()
	nf.resize(MAX_GERSTNER)
	aq.resize(MAX_GERSTNER)
	var count := mini(waves.size(), MAX_GERSTNER)
	var sway: Array[PackedVector4Array] = [PackedVector4Array(), PackedVector4Array()]
	for side in 2:
		sway[side].resize(MAX_GERSTNER)
		for i in mini(waves.size(), MAX_GERSTNER):
			sway[side][i] = waves[i].sway[side]
	for i in count:
		var w: Dictionary = waves[i]
		var n: Vector3 = w.n
		nf[i] = Vector4(n.x, n.y, n.z, w.f)
		aq[i] = Vector4(w.a, w.q * w.a, w.phase, w.lambda)
	return {"sea_gw_nf": nf, "sea_gw_aq": aq, "sea_gw_s1": sway[0], "sea_gw_s2": sway[1], "sea_gw_count": count,
			"sea_gw_vertex": mini(vertex_count, count)}


## W1's displacement at planet-local [param p] (any radius: its direction is the radial) at [param t] s:
## Vector4(horizontal displacement xyz, planet frame; height). [param depth] (m) holds each wave under breaking,
## like the shader. Only the displaced waves (the shader's vertex()), at full weight.
func gerstner_displacement(p: Vector3, t: float, depth := INF, shore: SeaShore = null) -> Vector4:
	var up := p.normalized()
	var d := Vector3.ZERO
	var h := 0.0
	var pw := Vector3(fposmod(p.x, WRAP), fposmod(p.y, WRAP), fposmod(p.z, WRAP))
	var tt := time_of(t)
	# Breaking: the whole sea's significant height under BREAK_RATIO x depth (sea_wave_break); with [param shore]
	# (ocean step 5, the shader's shore_shallow) each wave by its own wavelength instead, and on the spectral shore
	# the crests sharpened toward breaking (sea_shore_chop).
	var shallow := clampf(BREAK_RATIO * depth / maxf(total_hs(), 1e-3), 0.0, 1.0)
	var kept := 1.0
	var chop_k := 1.0
	if shore != null and is_finite(depth):
		kept = shore.table_at(depth, 2 if shore.mode == 2 else 0)
		if shore.mode == 2:
			var q := shore.hs * SeaShore.shoal(maxf(TAU * shore.f_bore, 0.05), depth) / (SeaShore.GAMMA * maxf(depth, 1e-3))
			chop_k = 1.0 + 0.8 * smoothstep(0.5, 1.0, q)
	for w: Dictionary in waves:
		if not w.vertex:
			continue
		var n: Vector3 = w.n
		var turns: float = n.dot(pw) / WRAP - float(w.f) * tt + float(w.phase)
		for side in 2:
			var e: Vector4 = w.sway[side]
			var ne := Vector3(e.x, e.y, e.z)
			var es := TAU * fposmod(ne.dot(pw) / WRAP - e.w * tt + float(w.phase) * WAVER_PHASE[side], 1.0)
			turns += WAVER_RAD / TAU * sin(es)
			n += ne * (WAVER_RAD * cos(es))  # the crest's own direction here
		var th := TAU * (turns - floorf(turns))
		var f := shallow
		if shore != null and is_finite(depth):
			f = SeaShore.wave_factor(TAU * float(w.f), depth, kept, shore.mode)
		elif shore != null:
			f = 1.0
		var a: float = w.a * f
		var kh := n - up * n.dot(up)
		kh = kh.normalized()
		h += a * cos(th)
		d -= kh * (float(w.q) * a * chop_k * sin(th))
	return Vector4(d.x, d.y, d.z, h)


## The water's height (m over the sea level) at the planet-local point [param p] at [param t] s, the
## horizontal displacement undone (fixed point): what a buoy at p rides on. W1 only (the waves the GPU
## displaces); for W2 see SeaFftNative.HeightAt.
func height_at(p: Vector3, t: float, depth := INF, iterations := 4, shore: SeaShore = null) -> float:
	var r := p.length()
	var up := p / r
	var x := p
	var disp := gerstner_displacement(x, t, depth, shore)
	for _i in iterations:
		var dh := Vector3(disp.x, disp.y, disp.z)
		dh -= up * dh.dot(up)
		x = (p - dh).normalized() * r
		disp = gerstner_displacement(x, t, depth, shore)
	return disp.w


## The angular frequency (rad/s) of cascade [param c]'s typical wave (the geometric mean of its band): what its depth
## limit is taken at (sea_waves.gdshaderinc sea_fft_omega).
func cascade_omega(c: int) -> float:
	var cas: Dictionary = cascades[c]
	var k := sqrt(maxf(float(cas.k_lo), TAU / float(cas.size_m)) * float(cas.k_hi))
	return dispersion(k)


# --- W2 / W3: the FFT cascades --------------------------------------------------------------------------------

## The integer pair (m1, m2) for a tile of WRAP / [param div] metres: the lattice vectors nearest div [param b1] and
## div [param b2] (tangent axes at [param anchor]), chosen among their neighbours for the most square, most tangent tile.
@warning_ignore("shadowed_variable")
static func cascade_lattice(div: int, b1: Vector3, b2: Vector3, anchor: Vector3) -> Array[Vector3]:
	var t1 := b1 * div
	var t2 := b2 * div
	var c1 := Vector3(roundf(t1.x), roundf(t1.y), roundf(t1.z))
	var c2 := Vector3(roundf(t2.x), roundf(t2.y), roundf(t2.z))
	var best: Array[Vector3] = [c1, c2]
	var best_err := INF
	var steps: Array[Vector3] = []
	for x in [-1, 0, 1]:
		for y in [-1, 0, 1]:
			for z in [-1, 0, 1]:
				steps.append(Vector3(x, y, z))
	for s1: Vector3 in steps:
		var m1 := c1 + s1
		for s2: Vector3 in steps:
			var m2 := c2 + s2
			var l1 := m1.length()
			var l2 := m2.length()
			if l1 < 1.0 or l2 < 1.0:
				continue
			var err := pow(m1.dot(anchor) / l1, 2.0) + pow(m2.dot(anchor) / l2, 2.0) \
					+ pow(m1.dot(m2) / (l1 * l2), 2.0) + pow((l1 - div) / div, 2.0) + pow((l2 - div) / div, 2.0) \
					+ 0.25 * (pow((m1 / l1).dot(b2), 2.0))
			if err < best_err:
				best_err = err
				best = [m1, m2]
	return best


func _build_cascades() -> void:
	cascades.clear()
	var sizes: Array[int] = BAKED_SIZE if technique == BAKED else GPU_SIZE
	var size: int = sizes[quality]
	for c in CASCADE_DIV.size():
		var lat := cascade_lattice(CASCADE_DIV[c], b1, b2, anchor)
		var tile := WRAP / CASCADE_DIV[c]
		# Each keeps the wavelengths down to 4 texels; the finest down to 2 (its Nyquist).
		var k_hi := TAU / (tile * (2.0 if c == CASCADE_DIV.size() - 1 else 4.0) / size)
		var k_lo := 0.0 if c == 0 else float(cascades[c - 1].k_hi)
		var omega_max := dispersion(k_hi)
		var frames: int = BAKED_FRAMES[quality]
		var loop := maxf(roundf(frames * BAKED_MAX_STEP / omega_max * 100.0) / 100.0, 1.0)
		cascades.append({"m1": lat[0], "m2": lat[1], "k_lo": k_lo, "k_hi": k_hi, "size_m": tile, "loop_s": loop})


## The cascades as flat arrays for SeaFftNative (m1, m2 per cascade, then k_lo, k_hi, loop): one call.
func cascade_arrays() -> Dictionary:
	var m := PackedFloat64Array()
	var bands := PackedFloat64Array()
	for c: Dictionary in cascades:
		for v: Vector3 in [c.m1, c.m2]:
			m.append_array([v.x, v.y, v.z])
		bands.append_array([c.k_lo, c.k_hi, c.loop_s])
	return {"m": m, "bands": bands}
