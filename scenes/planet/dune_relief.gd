@tool
class_name DuneRelief
## Dune fields computed in the relief: a deterministic height ADDED inside
## PlanetData.sample_height_for_direction on the zones of a biome that asks for
## them (BiomeDefinition.dune_fields), so the mesh, the collision, the normal
## probes and the server's below-surface catch all stand on the same sand.
##
## Two halves:
##   · [method field] — the sand itself, a PURE function of the direction: the
##     recipes of the prototype validated on a flat 12 × 7 km field (sand sheet,
##     barchans, transverse, longitudinal and mega dunes), laid on the sphere;
##   · the mask — where the dunes stand and how tall (0..1): one small lattice
##     per export tile ([method build_mask]), built once from the biome zones,
##     the roads and the baked POIs, then read bilinearly ([method mask_at]).
##
## On the sphere. Dunes need plane coordinates (x downwind, y across) that stay
## continuous over tens of kilometres; a sphere has no such chart. The surface
## is cut into PATCHES — the cells of a jittered 3D lattice (Voronoi), ~100 km
## across — each with its own tangent frame turned to the prevailing wind of
## its latitude (trade winds, westerlies, polar easterlies: NovaWind's law) and
## its own random origin. Along a patch border the two fields cross-fade over a
## few kilometres. No lon/lat anywhere: no seam at the antimeridian, no pole.
## Which recipe grows where is a slow 3D noise read at the direction (the sand
## supply): sheet → barchans → transverse → mega dunes as it rises, a second
## noise laying the longitudinal dunes over it.
##
## Parity. Every operation is IEEE double arithmetic on the direction's own
## coordinates, integer-hash noise (MountainNoise.hash_i), polynomials and
## square roots — no sin, cos, atan2 or pow — written in the SAME order as
## scenes/planet/native/DuneFieldNative.cs, so the C# value equals this one bit
## for bit, on every machine (test/unit/test_dune_relief.gd).
##
## LOD: every grid reads the SAME surface, so chunks of different detail meet on
## their shared vertices; only the sand sheet's ripples (under 2 m) are left out of
## a grid too coarse for them, and the whole field is dropped from GATE_ALL_M up.
## Slopes stay under ~31-33° (the lee faces are cut at TAN).

## Bump when the relief below changes: re-keys the chunk cache of every body
## with dunes (PlanetData.dune_signature).
const ALGO_VERSION := 4
## What a profiled line meets of the dunes (PlanetData.grade_bake_key): none within ROAD_FLAT_M of its edge, whatever the
## shapes above. Bump when the mask below changes near a line: the published profiles are then baked again.
const LINE_VERSION := 3

## Tangent of the steepest face (31°, under the angle of repose).
const TAN := 0.6008606190275604
## From this vertex pitch (m) up, no dune at all.
const GATE_ALL_M := 380.0
## From this pitch up the sand sheet's ripples are replaced by their mean.
const GATE_RIPPLE_M := 42.0

## Size of a coordinate patch (m) and the width of the cross-fade along its
## borders, as a share of it.
const PATCH_M := 96000.0
const PATCH_BLEND := 0.0625
## How far a patch's site wanders in its lattice cell (0..1).
const PATCH_JITTER := 0.8
## Wavelengths (m) of the sand supply noise and of the longitudinal noise.
const SUPPLY_M := 40000.0
const LONG_M := 55000.0
## Share of the wind along the meridian where the belts turn (NovaWind.MERIDIAN_SHARE).
const MERIDIAN_SHARE := 0.35
const SEED := 9200

## Cells along a mask tile's side: MASK_N + 1 lattice points a side.
const MASK_N := 32
## Reach (m) of the rings a lattice point reads the biome on.
const MASK_REACH_M := 500.0
## The dunes start where this share of a point's surroundings is the dune biome, and are whole at 1.
const MASK_SHARE_LO := 0.5
## No dune within the first distance (m) of a road's edge; whole dunes from the second. The first is over
## a lattice cell's longest diagonal (198 m cells on tarsis_3, drawn out to 414 m where HEALPix's base faces meet): the four
## points round any point of the road are flat. At 300 m the railway round tarsis_3 took up to 10 cm of dune.
const ROAD_FLAT_M := 420.0
const ROAD_FULL_M := 870.0
## The same past a baked POI's sphere.
const POI_FLAT_M := 300.0
const POI_FULL_M := 750.0
## Ring offsets (unit circle, then half of it turned by 45°): 8 + 4 samples and the point itself.
const _RING := [1.0, 0.0, 0.7071067811865476, 0.7071067811865476, 0.0, 1.0, -0.7071067811865476, 0.7071067811865476,
	-1.0, 0.0, -0.7071067811865476, -0.7071067811865476, 0.0, -1.0, 0.7071067811865476, -0.7071067811865476,
	0.35355339059327373, 0.35355339059327373, -0.35355339059327373, 0.35355339059327373,
	-0.35355339059327373, -0.35355339059327373, 0.35355339059327373, -0.35355339059327373]

## The C# twin's registry (DuneFieldNative), loaded lazily like MountainRelief's.
static var _native_tried := false
static var _script: Script = null
## Tests flip this to exercise the GDScript path on a planet.
static var use_native := true


static func native_available() -> bool:
	if not _native_tried:
		_native_tried = true
		_script = NativeScript.load_usable("res://scenes/planet/native/DuneFieldNative.cs",
				["Configure", "Put", "Has", "Offset", "Fine", "Field", "Mask", "Count"])
	return _script != null


## A new DuneFieldNative for a body, null without the assembly or with use_native off.
static func make_native(export_nside: int, radius: float, finest_spacing_m: float) -> RefCounted:
	if not use_native or not native_available():
		return null
	var n: RefCounted = _script.new()
	n.Configure(export_nside, radius, finest_spacing_m)
	return n


# ---------------------------------------------------------------------------
# Noise (integer hash, double arithmetic)
# ---------------------------------------------------------------------------

static func sstep(a: float, b: float, x: float) -> float:
	var t := (x - a) / (b - a)
	if t < 0.0:
		t = 0.0
	elif t > 1.0:
		t = 1.0
	return t * t * (3.0 - 2.0 * t)


## 2D value noise in [0, 1] on the integer hash; [param sz] is the patch (the lattice's third coordinate).
static func vnoise2(x: float, y: float, sz: int, seed: int) -> float:
	var fx := floorf(x)
	var fy := floorf(y)
	var ix := int(fx)
	var iy := int(fy)
	var tx := x - fx
	var ty := y - fy
	tx = tx * tx * (3.0 - 2.0 * tx)
	ty = ty * ty * (3.0 - 2.0 * ty)
	var a := MountainNoise.cell(ix, iy, sz, seed)
	var b := MountainNoise.cell(ix + 1, iy, sz, seed)
	var c := MountainNoise.cell(ix, iy + 1, sz, seed)
	var d := MountainNoise.cell(ix + 1, iy + 1, sz, seed)
	return (a + (b - a) * tx) * (1.0 - ty) + (c + (d - c) * tx) * ty


## [param octaves] of [method vnoise2] from wavelength [param scale] (m) down, each half the last, in [0, 1].
static func fbm(x: float, y: float, scale: float, octaves: int, sz: int, seed: int) -> float:
	var s := 0.0
	var a := 1.0
	var n := 0.0
	var f := 1.0
	for o in octaves:
		s = s + a * vnoise2(x / scale * f, y / scale * f, sz, seed + o * 7)
		n = n + a
		a = a * 0.5
		f = f * 2.0
	return s / n


## MountainNoise.vnoise on scalars (MountainNoiseCore.Vnoise): 3D value noise in [0, 1].
static func vnoise3(x: float, y: float, z: float, seed: int) -> float:
	var fx := floorf(x)
	var fy := floorf(y)
	var fz := floorf(z)
	var ix := int(fx)
	var iy := int(fy)
	var iz := int(fz)
	var tx := x - fx
	var ty := y - fy
	var tz := z - fz
	var wx := tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0)
	var wy := ty * ty * ty * (ty * (ty * 6.0 - 15.0) + 10.0)
	var wz := tz * tz * tz * (tz * (tz * 6.0 - 15.0) + 10.0)
	var c000 := MountainNoise.cell(ix, iy, iz, seed)
	var c100 := MountainNoise.cell(ix + 1, iy, iz, seed)
	var c010 := MountainNoise.cell(ix, iy + 1, iz, seed)
	var c110 := MountainNoise.cell(ix + 1, iy + 1, iz, seed)
	var c001 := MountainNoise.cell(ix, iy, iz + 1, seed)
	var c101 := MountainNoise.cell(ix + 1, iy, iz + 1, seed)
	var c011 := MountainNoise.cell(ix, iy + 1, iz + 1, seed)
	var c111 := MountainNoise.cell(ix + 1, iy + 1, iz + 1, seed)
	var x00 := c000 + (c100 - c000) * wx
	var x10 := c010 + (c110 - c010) * wx
	var x01 := c001 + (c101 - c001) * wx
	var x11 := c011 + (c111 - c011) * wx
	var y0 := x00 + (x10 - x00) * wy
	var y1 := x01 + (x11 - x01) * wy
	return y0 + (y1 - y0) * wz


# ---------------------------------------------------------------------------
# Recipes — heights (m) at the plane point (x downwind, y across) of patch sz
# ---------------------------------------------------------------------------

## The sand sheet: a low swell and wind ripples.
static func sheet(x: float, y: float, sz: int, eff: float) -> float:
	var z := 3.5 * fbm(x, y, 500.0, 3, sz, SEED + 6)
	if eff >= GATE_RIPPLE_M:
		return z + 0.344
	var ph := x / 85.0 + 2.0 * (fbm(x, y, 600.0, 2, sz, SEED + 9) - 0.5)
	var t := ph - floorf(ph)
	var prof: float
	if t < 0.7:
		var a := t / 0.7
		prof = a * sqrt(a)
	else:
		prof = 1.0 - (t - 0.7) / 0.3
	return z + 1.6 * fbm(x, y, 300.0, 2, sz, SEED + 10) * prof


static func _transverse_phase(x: float, y: float, lam: float, sz: int, seed: int) -> float:
	return x / lam + 2.6 * (fbm(x, y, 1500.0, 3, sz, seed) - 0.5) + 1.1 * (fbm(x, y, 520.0, 2, sz, seed + 3) - 0.5)


## Transverse dunes: crests across the wind every [param lam] metres, [param h0] high, a long back and a
## short avalanche face whose width follows the height (never steeper than TAN).
static func transverse(x: float, y: float, lam: float, h0: float, seed: int, sz: int) -> float:
	var p0 := _transverse_phase(x, y, lam, sz, seed)
	var gx := (_transverse_phase(x + 2.0, y, lam, sz, seed) - p0) / 2.0
	var gy := (_transverse_phase(x, y + 2.0, lam, sz, seed) - p0) / 2.0
	var g := sqrt(gx * gx + gy * gy) * lam
	if g < 0.35:
		g = 0.35
	var ph := p0 + 0.15 * (fbm(x, y, 190.0, 2, sz, seed + 8) - 0.5)
	var kf := floorf(ph)
	var t := ph - kf
	var amp := 0.25 + 1.25 * sstep(0.28, 0.72, fbm(y + kf * 533.0, kf * 91.0 + x * 0.15, 420.0, 3, sz, seed + 5))
	var h := h0 * amp
	var lw := h * g / (TAN * lam) * 1.25
	if lw < 0.08:
		lw = 0.08
	elif lw > 0.6:
		lw = 0.6
	var tw := 1.0 - lw
	var prof: float
	if t < tw:
		var a := t / tw
		prof = 0.6 * a * sqrt(a) + 0.4 * a * a
	else:
		prof = 1.0 - (t - tw) / lw
	var cap := 0.75 * TAN * lam / g * tw / 1.7
	if h > cap:
		h = cap
	return h * prof


## Barchans: crescents with their horns downwind, one at most per cell of 330 m, [param dens] of the cells.
static func barchans(x: float, y: float, dens: float, sz: int) -> float:
	var cell_m := 330.0
	var cx := int(floorf(x / cell_m))
	var cy := int(floorf(y / cell_m))
	var h := 0.0
	for ox in 3:
		for oy in 3:
			var i := cx + ox - 1
			var j := cy + oy - 1
			if MountainNoise.cell(i, j, sz, SEED + 23) >= dens:
				continue
			var r1 := MountainNoise.cell(i, j, sz, SEED + 20)
			var r2 := MountainNoise.cell(i, j, sz, SEED + 21)
			var r3 := MountainNoise.cell(i, j, sz, SEED + 22)
			var r5 := MountainNoise.cell(i, j, sz, SEED + 24)
			var px := (float(i) + 0.15 + 0.7 * r1) * cell_m
			var py := (float(j) + 0.15 + 0.7 * r2) * cell_m
			var hd := 7.0 + 26.0 * r3 * sqrt(r3)
			var w := (4.5 + 2.5 * r5) * hd + 20.0
			var asym := 0.35 * (MountainNoise.cell(i, j, sz, SEED + 25) - 0.5)
			var u := x - px
			var vn := (y - py) / w
			var e := 1.0 - vn * vn
			if e <= 0.0:
				continue
			var hc := hd * e * (0.9 + 0.1 * e)
			var side := 1.0 if vn > 0.0 else (-1.0 if vn < 0.0 else 0.0)
			var uc := 0.85 * w * vn * vn * (1.0 + asym * side) - 0.25 * w
			var v: float
			if u < uc:
				var s := (uc - u) / (5.2 * hc + 12.0)
				if s >= 1.0:
					continue
				v = hc * (1.0 - s) * (1.0 - s) * (1.0 + 2.0 * s)
			else:
				v = hc - (u - uc) * TAN
			if v > h:
				h = v
	return h


static func _longitudinal_phase(x: float, y: float, lam: float, sz: int) -> float:
	return y / lam + 1.5 * (fbm(x, y, 3000.0, 2, sz, SEED + 30) - 0.5)


## How far (in spacings) the crest of dune [param kf] stands off the middle of its strip at x: each has its own bends.
static func _meander(x: float, kf: float, sz: int) -> float:
	return 0.36 * (fbm(x + kf * 977.0, kf * 1300.0, 600.0, 2, sz, SEED + 32) - 0.5)


## Longitudinal dunes: long sinuous ridges along the wind every 620 m, both flanks under TAN, the one inside a bend the
## steeper: from one side of the crest to the other along the dune.
static func longitudinal(x: float, y: float, sz: int) -> float:
	var lam := 620.0
	var h0 := 55.0
	var p0 := _longitudinal_phase(x, y, lam, sz)
	var kf := floorf(p0)
	var turn := (_meander(x + 40.0, kf, sz) - _meander(x - 40.0, kf, sz)) / 80.0
	var gx := (_longitudinal_phase(x + 2.0, y, lam, sz) - p0) / 2.0 - turn
	var gy := (_longitudinal_phase(x, y + 2.0, lam, sz) - p0) / 2.0
	var g := sqrt(gx * gx + gy * gy) * lam
	if g < 0.35:
		g = 0.35
	var off := p0 - kf - 0.5 - _meander(x, kf, sz)
	var amp := 0.35 + 1.0 * sstep(0.25, 0.75, fbm(x + kf * 977.0, kf * 1300.0 + y * 0.1, 1100.0, 3, sz, SEED + 34))
	var h := h0 * amp
	var half := 1.75 * h / TAN
	# The strip's room on the side the crest leans to, and the wide flank's share of it.
	var half_max := 0.32 * lam / g / 1.25
	if half > half_max:
		half = half_max
	var h_max := half * TAN / 1.75
	if h > h_max:
		h = h_max
	var bend := 4.0 * lam * turn
	bend = bend / sqrt(1.0 + bend * bend)
	var side := 1.0 + 0.25 * bend if off > 0.0 else 1.0 - 0.25 * bend
	var q := 1.0 - absf(off) * lam / g / (half * side)
	if q <= 0.0:
		return 0.0
	return h * q * q * (2.0 - q)


static func _mega_phase(x: float, y: float, sz: int) -> float:
	return x / 1700.0 + 0.9 * (fbm(x, y, 4000.0, 2, sz, SEED + 40) - 0.5) + 0.16 * (fbm(x, y, 900.0, 2, sz, SEED + 44) - 0.5)


## Mega dunes (up to ~200 m, every 1 700 m): a long back with smaller transverse dunes riding it, a bare crest, a slip face
## near the angle of repose down a third of the lee, then a foot that flattens out.
static func mega(x: float, y: float, sz: int) -> float:
	var p0 := _mega_phase(x, y, sz)
	var gx := (_mega_phase(x + 4.0, y, sz) - p0) / 4.0
	var gy := (_mega_phase(x, y + 4.0, sz) - p0) / 4.0
	var g := sqrt(gx * gx + gy * gy) * 1700.0
	if g < 0.35:
		g = 0.35
	var t := p0 - floorf(p0)
	var hm := 150.0 * (0.6 + 0.7 * fbm(x, y, 2500.0, 2, sz, SEED + 42))
	var lw := 1.5 * hm * g / (0.92 * TAN * 1700.0)
	if lw < 0.1:
		lw = 0.1
	elif lw > 0.42:
		lw = 0.42
	var tw := 1.0 - lw
	var prof := 0.0
	var small := 0.0  # how much of the smaller dunes it carries here
	if t < tw:
		var a := t / tw
		prof = a * a * (2.0 - a)
		small = 1.0 - sstep(0.78, 0.97, a)
	else:
		var b := (t - tw) / lw
		prof = 1.0 - 1.5 * b if b < 1.0 / 3.0 else 1.125 * (1.0 - b) * (1.0 - b)
		small = sstep(0.6, 1.0, b)
	var h := hm * prof
	if small > 0.0:
		h = h + small * transverse(x, y, 260.0, 14.0, SEED + 50, sz) * (0.35 + 0.65 * prof)
	return h


# ---------------------------------------------------------------------------
# The field on the sphere
# ---------------------------------------------------------------------------

## What grows at a direction: [sheet, barchans, transverse, mega, longitudinal weights, barchan density],
## from the two regional noises. Pure in the direction (no patch): the same on both sides of a patch border.
static func recipe_weights(dx: float, dy: float, dz: float, radius: float) -> PackedFloat64Array:
	var ks := radius / SUPPLY_M
	# V3 (12/12) : apport plus large, le voile plat ne couvre plus qu'environ 1 sable sur 10 (avant : 1 sur 3).
	var s := sstep(0.15, 0.75, vnoise3(dx * ks, dy * ks, dz * ks, SEED + 1))
	var kl := radius / LONG_M
	var l := vnoise3(dx * kl, dy * kl, dz * kl, SEED + 2)
	var a := sstep(0.02, 0.08, s)
	var b := sstep(0.45, 0.57, s)
	var c := sstep(0.72, 0.84, s)
	var dens := 0.25 + 0.75 * sstep(0.2, 0.5, s)
	return PackedFloat64Array([1.0 - a, a * (1.0 - b), b * (1.0 - c), c,
			sstep(0.62, 0.72, l) * sstep(0.20, 0.35, s), dens])


## The dunes of ONE patch at a direction: the patch's site (sx, sy, sz, in PATCH_M units from the centre)
## gives the tangent frame, turned to the prevailing wind there, and lattice cell (ix, iy, iz) its origin.
static func patch_height(dx: float, dy: float, dz: float, radius: float, eff: float,  # gdlint: ignore=function-arguments-number
		sx: float, sy: float, sz: float, ix: int, iy: int, iz: int, w: PackedFloat64Array) -> float:
	var sl := sqrt(sx * sx + sy * sy + sz * sz)
	var ux := sx / sl
	var uy := sy / sl
	var uz := sz / sl
	# NovaWind.prevailing on scalars: the unit vector the wind blows towards, tangent at the site.
	var s := uy
	if s < -1.0:
		s = -1.0
	elif s > 1.0:
		s = 1.0
	var c2 := 1.0 - s * s
	var wx := 1.0
	var wy := 0.0
	var wz := 0.0
	if c2 >= 1e-9:
		var c := sqrt(c2)
		var cos4 := 1.0 - 8.0 * s * s * c2
		var sin4 := 4.0 * s * c * (1.0 - 2.0 * s * s)
		var m := MERIDIAN_SHARE * sin4
		wx = (uz / c) * -cos4 - (-ux * s / c) * m
		wy = -(c2 / c) * m
		wz = (-ux / c) * -cos4 - (-uz * s / c) * m
		var wl := sqrt(wx * wx + wy * wy + wz * wz)
		wx = wx / wl
		wy = wy / wl
		wz = wz / wl
	# Across the wind: up × wind.
	var yx := uy * wz - uz * wy
	var yy := uz * wx - ux * wz
	var yz := ux * wy - uy * wx
	var qx := (dx - ux) * radius
	var qy := (dy - uy) * radius
	var qz := (dz - uz) * radius
	var x := qx * wx + qy * wy + qz * wz + 20000.0 * MountainNoise.cell(ix, iy, iz, SEED + 13)
	var y := qx * yx + qy * yy + qz * yz + 20000.0 * MountainNoise.cell(ix, iy, iz, SEED + 14)
	var ps := MountainNoise.hash_i(ix, iy, iz, SEED + 15) & 0xFFFF
	var hs := 0.0
	if w[0] > 0.0 or w[1] > 0.0 or w[4] > 0.0:
		hs = sheet(x, y, ps, eff)
	var h := 0.0
	if w[0] > 0.0:
		h = h + w[0] * hs
	if w[1] > 0.0:
		h = h + w[1] * (barchans(x, y, w[5], ps) + 0.6 * hs)
	if w[2] > 0.0:
		h = h + w[2] * transverse(x, y, 230.0, 22.0, SEED + 60, ps)
	if w[3] > 0.0:
		h = h + w[3] * mega(x, y, ps)
	if w[4] > 0.0:
		h = h * (1.0 - w[4]) + w[4] * (longitudinal(x, y, ps) + 0.5 * hs)
	return h


## Sand thickness (m, ≥ 0) at unit direction (dx, dy, dz) on a sphere of [param radius], on a grid of
## vertex pitch [param eff] — before the mask.
static func field(dx: float, dy: float, dz: float, radius: float, eff: float) -> float:
	if eff >= GATE_ALL_M:
		return 0.0
	var w := recipe_weights(dx, dy, dz, radius)
	var k := radius / PATCH_M
	var px := dx * k
	var py := dy * k
	var pz := dz * k
	var cx := int(floorf(px))
	var cy := int(floorf(py))
	var cz := int(floorf(pz))
	var sxs := PackedFloat64Array()
	var sys := PackedFloat64Array()
	var szs := PackedFloat64Array()
	var ds := PackedFloat64Array()
	sxs.resize(27)
	sys.resize(27)
	szs.resize(27)
	ds.resize(27)
	var dmin := INF
	var n := 0
	for oz in 3:
		for oy in 3:
			for ox in 3:
				var ix := cx + ox - 1
				var iy := cy + oy - 1
				var iz := cz + oz - 1
				var jx := float(ix) + 0.1 + PATCH_JITTER * MountainNoise.cell(ix, iy, iz, SEED + 10)
				var jy := float(iy) + 0.1 + PATCH_JITTER * MountainNoise.cell(ix, iy, iz, SEED + 11)
				var jz := float(iz) + 0.1 + PATCH_JITTER * MountainNoise.cell(ix, iy, iz, SEED + 12)
				var ex := px - jx
				var ey := py - jy
				var ez := pz - jz
				var d := sqrt(ex * ex + ey * ey + ez * ez)
				sxs[n] = jx
				sys[n] = jy
				szs[n] = jz
				ds[n] = d
				if d < dmin:
					dmin = d
				n += 1
	var total := 0.0
	var wsum := 0.0
	n = 0
	for oz in 3:
		for oy in 3:
			for ox in 3:
				var u := 1.0 - (ds[n] - dmin) / PATCH_BLEND
				if u > 0.0:
					var pw := u * u * (3.0 - 2.0 * u)
					total = total + pw * patch_height(dx, dy, dz, radius, eff, sxs[n], sys[n], szs[n],
							cx + ox - 1, cy + oy - 1, cz + oz - 1, w)
					wsum = wsum + pw
				n += 1
	return total / wsum


## [method field] at a Vector3 direction.
static func field_at(dir: Vector3, radius: float, eff: float) -> float:
	return field(dir.x, dir.y, dir.z, radius, eff)


# ---------------------------------------------------------------------------
# The mask
# ---------------------------------------------------------------------------

## The mask of a tile read at (u, v) in [0, 1]² of the tile (PlanetData._direction_to_pixel_uv): bilinear
## over its (MASK_N + 1)² lattice points; a one-value array is that value everywhere.
static func mask_at(mask: PackedFloat32Array, u: float, v: float) -> float:
	if mask.size() == 1:
		return mask[0]
	var n := MASK_N + 1
	var fx := u * float(MASK_N)
	var fy := v * float(MASK_N)
	var x0 := int(floorf(fx))
	var y0 := int(floorf(fy))
	if x0 < 0:
		x0 = 0
	elif x0 > MASK_N - 1:
		x0 = MASK_N - 1
	if y0 < 0:
		y0 = 0
	elif y0 > MASK_N - 1:
		y0 = MASK_N - 1
	var tx := fx - float(x0)
	var ty := fy - float(y0)
	var a: float = mask[y0 * n + x0]
	var b: float = mask[y0 * n + x0 + 1]
	var c: float = mask[(y0 + 1) * n + x0]
	var d: float = mask[(y0 + 1) * n + x0 + 1]
	return (a + (b - a) * tx) * (1.0 - ty) + (c + (d - c) * tx) * ty


## Is [param zone] a zone of a biome with dune fields?
static func zone_has_dunes(data: PlanetData, zone: Dictionary) -> bool:
	var bd: BiomeDefinition = data.biome_of_zone(zone)
	return bd != null and bd.dune_fields


## The zones of a tile in first-match order, each reduced to [has dunes, zone]; a zone covering the whole
## tile ends the list (nothing after it is ever reached).
static func _entries(data: PlanetData, zones: Array) -> Array:
	var out: Array = []
	for z: Dictionary in zones:
		var coverage := str(z.get("coverage", ""))
		if coverage == "point":
			continue
		out.append([zone_has_dunes(data, z), z])
		if coverage == "full":
			break
	return out


## 1 when every point of the tile is in the dune biome, 0 when none can be, -1 otherwise.
static func _uniform(entries: Array) -> int:
	var any := false
	for e: Array in entries:
		if e[0]:
			any = true
	if not any:
		return 0
	var first: Array = entries[0]
	if first[0] and str((first[1] as Dictionary).get("coverage", "")) == "full":
		return 1
	return -1


static func _in_dunes(entries: Array, dir: Vector3) -> bool:
	for e: Array in entries:
		if PlanetChunk._dir_in_populate_zone(dir, e[1]):
			return e[0]
	return false


## The mask of export tile [param ipix] of [param data]: (MASK_N + 1)² weights in [0, 1] at the tile's
## lattice points (HEALPix.get_pixel_grid), or ONE value when the whole tile has it. A lattice point is a
## pure function of its direction, so the tiles sharing a border give its points the same weights.
## Weight = how much of the point's surroundings is the dune biome (rings of MASK_REACH_M, from the zones
## of the tile each sample falls in) × away from the roads × away from the baked POIs.
## Any thread. Reads the zones and roads of the tile and of the eight around it.
static func build_mask(data: PlanetData, ipix: int) -> PackedFloat32Array:
	var ns: int = data.export_nside
	var tiles := PackedInt64Array([ipix])
	for nb: Variant in HEALPix.get_neighbors_nest(ns, ipix).values():
		if int(nb) >= 0:
			tiles.append(int(nb))
	var entries := {}
	var all_one := true
	var all_zero := true
	for t: int in tiles:
		var e := _entries(data, data.dune_zones_at(t))
		entries[t] = e
		var u := _uniform(e)
		if u != 1:
			all_one = false
		if u != 0:
			all_zero = false
	if all_zero:
		return PackedFloat32Array([0.0])
	# Roads of the nine tiles: [centerline, half width, lon/lat box].
	var roads: Array = []
	var seen := {}
	for t: int in tiles:
		for r: Dictionary in data.get_chunk_roads(ns, t):
			var cl: PackedVector2Array = r.get("centerline", PackedVector2Array())
			if cl.size() < 2:
				continue
			var cum: PackedFloat64Array = r.get("_cum_lengths", PackedFloat64Array())
			var key := "%d_%.3f" % [int(r.get("feature_id", -1)), cum[0] if not cum.is_empty() else 0.0]
			if seen.has(key):
				continue
			seen[key] = true
			var lo := cl[0]
			var hi := cl[0]
			for pt: Vector2 in cl:
				lo = lo.min(pt)
				hi = hi.max(pt)
			roads.append([cl, RoadTerrain.get_half_width_m(r), lo, hi])
	# Baked POIs within reach of the tile.
	var centre := HEALPix.pix2vec_nest(ns, ipix)
	var tile_reach := HEALPix.pixel_side_length(ns, data.radius)
	var pois: Array = []
	for p: Dictionary in data.dune_pois():
		var d_m: float = (centre - (p["dir"] as Vector3)).length() * data.radius
		if d_m < tile_reach + float(p["radius"]) + POI_FULL_M:
			pois.append(p)
	if all_one and roads.is_empty() and pois.is_empty():
		return PackedFloat32Array([1.0])
	var n := MASK_N + 1
	var out := PackedFloat32Array()
	out.resize(n * n)
	var grid := HEALPix.get_pixel_grid(ns, ipix, MASK_N)
	var reach := MASK_REACH_M / data.radius
	var m_per_deg := data.radius * PI / 180.0
	var road_reach_deg := ROAD_FULL_M / m_per_deg
	for yi in n:
		for xi in n:
			var d: Vector3 = grid[yi][xi]
			var w := 1.0
			if not all_one:
				var t1 := d.cross(Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT).normalized()
				var t2 := d.cross(t1)
				var hits := 1.0 if _in_dunes(_tile_entries(data, entries, ns, d), d) else 0.0
				@warning_ignore("integer_division")
				for k in _RING.size() / 2:
					var s := (d + (t1 * float(_RING[2 * k]) + t2 * float(_RING[2 * k + 1])) * reach).normalized()
					if _in_dunes(_tile_entries(data, entries, ns, s), s):
						hits += 1.0
				@warning_ignore("integer_division")
				w = sstep(MASK_SHARE_LO, 1.0, hits / float(_RING.size() / 2 + 1))
			if w > 0.0 and not roads.is_empty():
				var ll := HEALPix.vec2lonlat(d)
				# cos(latitude) from the direction itself (no libm call): 0.0087 = cos 89.5°, the floor near a pole.
				var lat_scale := maxf(sqrt(d.x * d.x + d.z * d.z), 0.0087)
				for road: Array in roads:
					var half: float = road[1]
					var full_deg := road_reach_deg + half / m_per_deg
					var lo: Vector2 = road[2]
					var hi: Vector2 = road[3]
					var gap_x := maxf(maxf(lo.x - ll.x, ll.x - hi.x), 0.0) * lat_scale
					var gap_y := maxf(maxf(lo.y - ll.y, ll.y - hi.y), 0.0)
					if gap_x * gap_x + gap_y * gap_y > full_deg * full_deg:
						continue
					var cl: PackedVector2Array = road[0]
					var best_sq := INF
					for i in cl.size() - 1:
						best_sq = minf(best_sq, RoadTerrain._dist_sq_to_segment(ll, cl[i], cl[i + 1], lat_scale))
					w = minf(w, smoothstep(ROAD_FLAT_M, ROAD_FULL_M, sqrt(best_sq) * m_per_deg - half))
			if w > 0.0:
				for p: Dictionary in pois:
					var d_m: float = (d - (p["dir"] as Vector3)).length() * data.radius - float(p["radius"])
					w = minf(w, smoothstep(POI_FLAT_M, POI_FULL_M, d_m))
			out[yi * n + xi] = w
	return out


static func _tile_entries(data: PlanetData, entries: Dictionary, ns: int, dir: Vector3) -> Array:
	var t := HEALPix.vec2pix_nest(ns, dir)
	var e: Variant = entries.get(t)
	if e == null:
		e = _entries(data, data.dune_zones_at(t))
		entries[t] = e
	return e
