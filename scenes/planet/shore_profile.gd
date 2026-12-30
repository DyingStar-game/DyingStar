class_name ShoreProfile
extends RefCounted
## A sandy shore computed in the game (ocean step 6, docs/SEA.md, Computed beach): a height correction of the
## exported ground that is a PURE function of the exported height z over the still water and of the exported slope g
## there — both continuous, so the correction is continuous across chunks, tiles, LODs and HEALPix faces wherever the
## exported surface is. Off unless a body opts in (PlanetData.shore_profile): no other body runs a line of it.
##
## Why: on the made-up Gaea map 97 % of the coast slopes under 0.3 % (tiles 734 m apart cannot hold a foreshore),
## 1 m of water is 357 m out, the surf zone is 490 m wide. The correction lays on that coast:
##   - seaward a Dean equilibrium profile d = A ((x + x0)^(2/3) - x0^(2/3)) (Dean 1977, A 0.10-0.12 m^(1/3) for a
##     fine to medium sand: ~1 m deep at 30 m, ~2.2 m at 100 m), x0 so that its slope at the waterline is the beach
##     face's; held under a closure depth (smooth minimum) and never shallower than the exported bed (max): it
##     rejoins the exported bed where that one is deeper than the closure depth;
##   - landward a beach face of slope m up to a berm (crest about berm_m over the still water, rounded), then a
##     back-beach going down gently (back_slope) until it meets the exported ground (max: never below it);
##   - the waterline itself does not move (the correction is 0 at z = 0) and its slope is m on both sides (C1);
##   - nothing where the exported coast is already steep (g over steep: cliffs, rocky coasts), faded in between;
##     nothing past the land / sea bands (x over land_band_m / sea_band_m, faded over their last 30 %).
## The distance to the shoreline is x = |z| / g: z and g come from the exported surface (bilinear in the tiles, g a
## central difference of it over a fixed distance: continuous wherever z is). On the bilinear 734 m tiles x is good
## to the ratio of the local slope to its mean over two texels (tens of %), which only stretches the profile a little
## along the coast; it is exact on a plane.
##
## Its C# twin is TileFrameNative.Shore.cs (the same arithmetic, in the same order: test_shore_profile.gd holds them
## equal bit for bit).

## Bumped whenever the profile's arithmetic changes: it is in the chunk cache key of the bodies that use it.
## 2 (ocean step 6b): the level sea keeps no quad behind the berm's crest above the still water (PlanetChunk.
## add_sea_surface): its geometry changed.
const ALGO_VERSION := 3

## Positions in the packed constants ([method make]).
const K_M := 0        ## beach face slope (tan)
const K_BEFF := 1     ## the back-beach line's height at x = 0 (m): berm (m + q) / m
const K_Q := 2        ## back-beach slope, going down landward (tan)
const K_KB := 3       ## berm rounding (m, smooth minimum)
const K_A := 4        ## Dean's A (m^(1/3))
const K_X0 := 5       ## Dean's shift x0 (m): its slope is m at the waterline
const K_C0 := 6       ## x0^(2/3)
const K_DC := 7       ## closure depth (m)
const K_KD := 8       ## closure rounding (m)
const K_WL := 9       ## land band (m)
const K_WS := 10      ## sea band (m)
const K_S0 := 11      ## exported slope from which the profile fades out (tan)
const K_S1 := 12      ## exported slope at which it is gone (tan)
const K_GMIN := 13    ## least slope the distance is taken over (tan)
const K_HI := 14      ## no change at or above this z (m)
const K_LO := 15      ## no change at or below this z (m)
const K_PROBE := 16   ## the gradient's probes stand this far from the point, each side (m)
const K_DUNE := 17    ## height of the coastal dunes (m), 0 = none ([method dunes])
const K_BAND := 18    ## how far inland they reach (m)
const K_TOP := 19     ## no change at all at or above this z (m): K_HI, or the dunes' landward end
const K_N := 20

## The least exported slope the distance is computed with: a flat sea bed or plain far from the shore would give an
## infinite x (then out of the bands anyway).
const G_MIN := 0.0005


## The packed constants of a profile. Slopes are tan (0.05 = 5 %), lengths and heights metres.
static func make(face_slope: float, berm_m: float, back_slope: float, dean_a: float,  # gdlint: ignore=function-arguments-number
		closure_m: float, land_band_m: float, sea_band_m: float, steep_slope: float, probe_m: float, dune_m := 0.0,
		dune_band_m := 700.0) -> PackedFloat64Array:
	var k := PackedFloat64Array()
	k.resize(K_N)
	var m := maxf(face_slope, 0.005)
	var q := maxf(back_slope, 0.0)
	var a := maxf(dean_a, 0.01)
	var r := 2.0 * a / (3.0 * m)
	var x0 := r * r * r
	k[K_M] = m
	k[K_BEFF] = maxf(berm_m, 0.05) * (m + q) / m
	k[K_Q] = q
	k[K_KB] = 0.3 * maxf(berm_m, 0.05)
	k[K_A] = a
	k[K_X0] = x0
	k[K_C0] = pow23(x0)
	k[K_DC] = maxf(closure_m, 0.1)
	k[K_KD] = 0.35 * maxf(closure_m, 0.1)
	k[K_WL] = maxf(land_band_m, 1.0)
	k[K_WS] = maxf(sea_band_m, 1.0)
	k[K_S0] = 0.7 * maxf(steep_slope, 1e-4)
	k[K_S1] = 1.3 * maxf(steep_slope, 1e-4)
	k[K_GMIN] = G_MIN
	k[K_HI] = k[K_BEFF]
	k[K_LO] = -k[K_DC]
	k[K_PROBE] = maxf(probe_m, 1.0)
	k[K_DUNE] = maxf(dune_m, 0.0)
	k[K_BAND] = maxf(dune_band_m, 300.0)
	k[K_TOP] = maxf(k[K_HI], k[K_BAND] * k[K_S1]) if k[K_DUNE] > 0.0 else k[K_HI]
	return k


## The correction (m, added to the exported height) at exported height [param z] over the still water, exported slope
## [param g] (tan), profile [param k]. 0 wherever the profile does not reach.
static func offset(z: float, g: float, k: PackedFloat64Array) -> float:
	if z <= k[K_LO] or z >= k[K_HI]:
		return 0.0
	var w := 1.0 - _step(k[K_S0], k[K_S1], g)
	if w <= 0.0:
		return 0.0
	var gg := maxf(g, k[K_GMIN])
	if z >= 0.0:
		var xl := z / gg
		var p := _smin(k[K_M] * xl, k[K_BEFF] - k[K_Q] * xl, k[K_KB])
		var up := p - z
		if up <= 0.0:
			return 0.0
		return up * w * (1.0 - _step(0.7 * k[K_WL], k[K_WL], xl))
	var xs := -z / gg
	var dean := k[K_A] * (pow23(xs + k[K_X0]) - k[K_C0])
	var down := _smin(dean, k[K_DC], k[K_KD]) + z
	if down <= 0.0:
		return 0.0
	return -down * w * (1.0 - _step(0.7 * k[K_WS], k[K_WS], xs))


## The coastal dunes (m, added over the beach) at the point ([param px], [param py], [param pz]) m from the planet's
## centre, exported height [param z] and slope [param g]: a foredune along the back-beach, cut by blowouts, then
## sinuous ridges and hummocks fading out at K_BAND. The distance inland x = z / g is the ridges' phase, so they follow
## the shore; everything else is integer-hash noise at the point. None on a flat marsh or a steep coast. The same
## arithmetic, in the same order, as TileFrameNative.ShoreDunes.
static func dunes(px: float, py: float, pz: float, z: float, g: float, k: PackedFloat64Array) -> float:
	if k[K_DUNE] <= 0.0 or z <= 0.0 or z >= k[K_TOP]:
		return 0.0
	var band := k[K_BAND]
	var x := z / maxf(g, k[K_GMIN])
	if x <= 50.0 or x >= band:
		return 0.0
	var w := (1.0 - _step(k[K_S0], k[K_S1], g)) * _step(0.0010, 0.0025, g)
	if w <= 0.0:
		return 0.0
	var a := 0.55 + 0.45 * _step(0.30, 0.62, _n(px, py, pz, 4200.0, 701))
	var x2 := x + 110.0 * (_n(px, py, pz, 640.0, 702) - 0.5) + 34.0 * (_n(px, py, pz, 170.0, 703) - 0.5)
	var u := x2 - 122.0
	var t := 1.0 + u / 54.0 if u < 0.0 else 1.0 - u / 30.0
	var fore := 0.0
	if t > 0.0:
		fore = t * t * (3.0 - 2.0 * t) * (0.30 + 0.45 * _n(px, py, pz, 260.0, 704)) \
				* (0.10 + 0.90 * _step(0.20, 0.44, _n(px, py, pz, 230.0, 705)))
	var out := 1.0 - _step(0.6 * band, band, x)
	var env := _step(170.0, 270.0, x) * out
	var ridge := 0.0
	if env > 0.0:
		var ph := x2 / 138.0 + 3.0 * (_n(px, py, pz, 360.0, 706) - 0.5)
		var s := ph - floorf(ph)
		var q := s / 0.72 if s < 0.72 else 1.0 - (s - 0.72) / 0.28
		ridge = q * q * (3.0 - 2.0 * q) * (0.10 + 1.10 * _n(px, py, pz, 230.0, 707)) \
				* (0.40 + 0.60 * _step(0.26, 0.60, _n(px, py, pz, 190.0, 708))) * env
	var low := (0.16 * _n(px, py, pz, 88.0, 709) + 0.05 * _n(px, py, pz, 41.0, 710)) * _step(70.0, 150.0, x) * out
	return k[K_DUNE] * a * w * (fore + ridge + low) * _step(50.0, 70.0, x)


## Value noise of wavelength [param m] (m) at a point given in metres from the centre, in [0, 1].
static func _n(px: float, py: float, pz: float, m: float, seed: int) -> float:
	return DuneRelief.vnoise3(px / m, py / m, pz / m, seed)


## How far inland of the waterline the berm's crest ends (m): where the face and the back-beach lines meet, plus the
## half-width of the rounding (the smooth minimum rounds |face - back| < kb, the top lies within). Behind it the ground
## goes down: no run-up reaches there unless it tops the crest.
static func crest_x(k: PackedFloat64Array) -> float:
	return (k[K_BEFF] + k[K_KB]) / (k[K_M] + k[K_Q])


## The signed distance to the shoreline (m, positive inland) at exported height [param z], exported slope [param g].
static func distance(z: float, g: float, k: PackedFloat64Array) -> float:
	return z / maxf(g, k[K_GMIN])


## The four probes of the gradient at unit [param d], [param t] radians away: east, west, north, south (an empty
## array within 1e-6 of the poles, where east is undefined: no shore is drawn there).
static func probes(d: Vector3, t: float) -> PackedVector3Array:
	var n := sqrt(d.x * d.x + d.z * d.z)
	if n < 1e-6:
		return PackedVector3Array()
	var ex := d.z / n
	var ez := -d.x / n
	var nx := -d.x * d.y / n
	var nz := -d.y * d.z / n
	return PackedVector3Array([_unit(d.x + ex * t, d.y, d.z + ez * t), _unit(d.x - ex * t, d.y, d.z - ez * t),
			_unit(d.x + nx * t, d.y + n * t, d.z + nz * t), _unit(d.x - nx * t, d.y - n * t, d.z - nz * t)])


## The slope (tan) from the four probe heights (east, west, north, south), [param probe_m] m from the point.
static func slope_of(h_e: float, h_w: float, h_n: float, h_s: float, probe_m: float) -> float:
	var gx := (h_e - h_w) / (2.0 * probe_m)
	var gy := (h_n - h_s) / (2.0 * probe_m)
	return sqrt(gx * gx + gy * gy)


## [param v]^(2/3) for v >= 1 (Dean's x + x0, with x0 of a few metres), with + - x / and sqrt only: the engine's pow
## and .NET's may differ in their last bit, and the C# twin must not. Newton's cube root from v^(1/4) (within a factor
## 2.2 of it for v up to 10^4), eight steps: converged to the last bit.
static func pow23(v: float) -> float:
	var y := sqrt(sqrt(v))
	for _i in 8:
		y = (2.0 * y + v / (y * y)) / 3.0
	return y * y


static func _unit(x: float, y: float, z: float) -> Vector3:
	var l := sqrt(x * x + y * y + z * z)
	return Vector3(x / l, y / l, z / l)


## Smoothstep without the built-in's equal-bounds branch (the C# twin is written the same way).
static func _step(a: float, b: float, x: float) -> float:
	var s := clampf((x - a) / (b - a), 0.0, 1.0)
	return s * s * (3.0 - 2.0 * s)


## Polynomial smooth minimum (C1): min(a, b) outside |a - b| < kk, rounded within.
static func _smin(a: float, b: float, kk: float) -> float:
	var h := maxf(kk - absf(a - b), 0.0) / kk
	return minf(a, b) - h * h * kk * 0.25
