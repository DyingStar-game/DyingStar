class_name DmVolcanRelief
extends RefCounted
## A volcano shaped by Dying Mountain, the reference of DmVolcanNative.cs: the
## same operations in the same order, so both give the same height bit for bit
## (test/unit/test_dm_volcan.gd). VolcanoRelief builds one for a record whose
## `relief` is "dying_mountain" (VolcanoRelief.dm_recipe resolves its numbers);
## MountainRelief then sums it like any volcano.
##
## Port of Dying Mountain's volcan.py relief(): a lobed rim, offset ramparts, a
## breach to one side, radial ravines and a scree apron, evaluated point by
## point in the volcano's local plane (x east, y north, metres from the vent).
## Same contract as MountainNoise: integer-hash noise, + − × ÷ √ and floor in
## the hot path; sine, cosine, exp and pow are the polynomials below, never the
## engine's (a one-ulp libm difference between client and server would move
## the ground). The azimuth comes from the coordinates, not from an atan2.

const _HALF_PI := 1.5707963267948966
const _LN2 := 0.6931471805599453
const _TAU := 6.283185307179586
const _NMAX := 120
## Under this height (m) the relief is left to the terrain: the fine mesh dips under it (DmFineMesh.FootM).
const FOOT_M := 15.0

static var _two: PackedFloat64Array = _powers()


static func _powers() -> PackedFloat64Array:
	var t := PackedFloat64Array()
	t.resize(63)
	t[60] = 1.0
	for i in range(59, -1, -1):
		t[i] = t[i + 1] * 0.5
	t[61] = 2.0
	t[62] = 4.0
	return t


## [sin x, cos x].
static func sincos(x: float) -> Array:
	var k := floorf(x / _HALF_PI + 0.5)
	var r := x - k * _HALF_PI
	var r2 := r * r
	var sr := r * (1 + r2 * (-1.0 / 6 + r2 * (1.0 / 120 + r2 * (-1.0 / 5040 + r2 * (1.0 / 362880 \
			+ r2 * (-1.0 / 39916800 + r2 * (1.0 / 6227020800)))))))
	var cr := 1 + r2 * (-0.5 + r2 * (1.0 / 24 + r2 * (-1.0 / 720 + r2 * (1.0 / 40320 + r2 * (-1.0 / 3628800 \
			+ r2 * (1.0 / 479001600 + r2 * (-1.0 / 87178291200)))))))
	match int(k) & 3:
		0:
			return [sr, cr]
		1:
			return [cr, -sr]
		2:
			return [-sr, -cr]
	return [-cr, sr]


## e^x for x <= 1 (0 below -40).
static func exp_d(x: float) -> float:
	if x < -40:
		return 0.0
	var k := floorf(x / _LN2 + 0.5)
	var r := x - k * _LN2
	var p := 1 + r * (1 + r * (1.0 / 2 + r * (1.0 / 6 + r * (1.0 / 24 + r * (1.0 / 120 + r * (1.0 / 720 \
			+ r * (1.0 / 5040 + r * (1.0 / 40320 + r * (1.0 / 362880 + r * (1.0 / 3628800 \
			+ r * (1.0 / 39916800 + r * (1.0 / 479001600))))))))))))
	return p * _two[int(k) + 60]


static func ln_d(x: float) -> float:
	var m := x
	var e := 0
	while m >= 2:
		m *= 0.5
		e += 1
	while m < 1:
		m *= 2
		e -= 1
	if m > 1.4142135623730951:
		m *= 0.5
		e += 1
	var s := (m - 1) / (m + 1)
	var s2 := s * s
	var series := s * (2 + s2 * (2.0 / 3 + s2 * (2.0 / 5 + s2 * (2.0 / 7 + s2 * (2.0 / 9 + s2 * (2.0 / 11 \
			+ s2 * (2.0 / 13 + s2 * (2.0 / 15 + s2 * (2.0 / 17 + s2 * (2.0 / 19))))))))))
	return float(e) * _LN2 + series


## x^e for 0 <= x <= 2, e > 0.
static func pow_d(x: float, e: float) -> float:
	if x < 1e-12:
		return 0.0
	if e == 1.0:
		return x
	return exp_d(e * ln_d(x))


static func smooth(x: float) -> float:
	var t := 0.0 if x < 0 else (1.0 if x > 1 else x)
	return t * t * (3 - 2 * t)


static func clamp01(x: float) -> float:
	return 0.0 if x < 0 else (1.0 if x > 1 else x)


## Parameter draws: the mountains' 32-bit hash on a counter.
class Draw:
	var seed: int
	var n := 0

	func _init(s: int) -> void:
		seed = s & 0x7FFFFFFF

	func next() -> int:
		var h := MountainNoise.hash_i(n, 7, 11, seed)
		n += 1
		return h

	func uniform(a: float, b: float) -> float:
		return a + (b - a) * (float(next() >> 8) / 16777216.0)


## Value noise of one period (m), centred; faded out where the grid is too coarse for it.
class PeriodNoise:
	const GAIN := 4.4
	var seed: int
	var inv: float
	var period: float

	func _init(d: Draw, p: float) -> void:
		seed = d.next() & 0x7FFFFFFF
		period = p
		inv = 1.0 / p

	func at(x: float, y: float, spacing: float) -> float:
		var w := 1 - DmVolcanRelief.smooth((spacing - 0.25 * period) / (0.25 * period))
		if w <= 0:
			return 0.0
		return w * GAIN * (MountainNoise.vnoise(Vector3(x * inv, y * inv, 0.5), seed) - 0.5)


## Harmonics k..2k-1 of the azimuth, read from the point's cos(n t), sin(n t) tables.
class Ring:
	var k: int
	var ca := PackedFloat64Array()
	var sa := PackedFloat64Array()
	var norm: float

	func _init(d: Draw, kk: int) -> void:
		k = kk
		ca.resize(k)
		sa.resize(k)
		norm = 1.0 / sqrt(float(k))
		for i in k:
			var amp := d.uniform(.55, 1)
			var phi := d.uniform(-3.14, 3.14)
			var sc: Array = DmVolcanRelief.sincos(phi)
			ca[i] = amp * float(sc[1])
			sa[i] = amp * float(sc[0])

	func top() -> int:
		return 2 * k - 1

	func at(cn: PackedFloat64Array, sn: PackedFloat64Array, circ: float, spacing: float) -> float:
		var sum := 0.0
		for i in ca.size():
			var n := k + i
			var lambda := circ / n
			var w := 1 - DmVolcanRelief.smooth((spacing - 0.25 * lambda) / (0.25 * lambda))
			if w <= 0:
				break
			sum += w * (sn[n] * ca[i] + cn[n] * sa[i])
		return sum * norm


var base_r: float
var crater_r: float
var reach: float
var impurity: float
var _h: float
var _fond: float
var _def: float
var _dent: float
var _ff: float
var _eff: float
var _rough: float
var _gul: float
var _irr: float
var _breche: float
var _largeur: float
var _fe: float
var _cr125: float
var _sr125: float
var _cx: float
var _cy: float
var _cz: float
var _ex: float
var _ey: float
var _ez: float
var _nx: float
var _ny: float
var _nz: float
var _b90: PeriodNoise
var _b36: PeriodNoise
var _b13: PeriodNoise
var _b65: PeriodNoise
var _b24: PeriodNoise
var _b225: PeriodNoise
var _b54: PeriodNoise
var _b19: PeriodNoise
var _b7: PeriodNoise
var _b3: PeriodNoise
var _levre3: Ring
var _levre9: Ring
var _bord3: Ring
var _bord7: Ring
var _an3: Ring
var _an10: Ring
var _an30: Ring
var _si12: Ring
var _si25: Ring
var _si57: Ring
var _ra6: Ring
var _ra18: Ring
var _de38: Ring


## [param p]: VolcanoRelief.dm_recipe; [param centre]: the record's unit centre.
func _init(p: Dictionary, centre: Vector3, impurity_intensity: float) -> void:
	base_r = float(p.base_diameter_m) / 2
	crater_r = float(p.crater_diameter_m) / 2
	_h = float(p.height_m)
	_fond = _h - float(p.crater_depth_m)
	_def = float(p.deformation)
	_dent = float(p.dentelure)
	_ff = float(p.floor_frac)
	_eff = float(p.effondrement)
	_rough = float(p.roughness)
	_gul = float(p.gullies)
	_irr = float(p.irregularity)
	_breche = float(p.breche)
	_largeur = float(p.largeur)
	_fe = float(p.flank_exponent)
	reach = minf(base_r * (1 + 1.75 * _irr + .14) + 60, float(p.reach_max_m))
	impurity = impurity_intensity
	var sc: Array = sincos(1.25)
	_sr125 = sc[0]
	_cr125 = sc[1]
	var d := Draw.new(int(float(p.seed)))
	_b90 = PeriodNoise.new(d, 90)
	_b36 = PeriodNoise.new(d, 36)
	_b13 = PeriodNoise.new(d, 13)
	_b65 = PeriodNoise.new(d, 65)
	_b24 = PeriodNoise.new(d, 24)
	_levre3 = Ring.new(d, 3)
	_levre9 = Ring.new(d, 9)
	_bord3 = Ring.new(d, 3)
	_bord7 = Ring.new(d, 7)
	_an3 = Ring.new(d, 3)
	_an10 = Ring.new(d, 10)
	_an30 = Ring.new(d, 30)
	_b225 = PeriodNoise.new(d, 225)
	_si12 = Ring.new(d, 12)
	_si25 = Ring.new(d, 25)
	_si57 = Ring.new(d, 57)
	_ra6 = Ring.new(d, 6)
	_ra18 = Ring.new(d, 18)
	_de38 = Ring.new(d, 38)
	_b54 = PeriodNoise.new(d, 54)
	_b19 = PeriodNoise.new(d, 19)
	_b7 = PeriodNoise.new(d, 7)
	_b3 = PeriodNoise.new(d, 3)
	_cx = centre.x
	_cy = centre.y
	_cz = centre.z
	var l := sqrt(_cz * _cz + _cx * _cx)  # east = normalise(Y × c)
	if l < 1e-12:
		_ex = 1.0
		_ey = 0.0
		_ez = 0.0
	else:
		_ex = _cz / l
		_ey = 0.0
		_ez = -_cx / l
	_nx = _cy * _ez - _cz * _ey  # north = c × east
	_ny = _cz * _ex - _cx * _ez
	_nz = _cx * _ey - _cy * _ex


## Height (m) the volcano adds at the unit direction [param dir], for a grid of
## pitch [param eff_spacing_m]. The whole cone goes when the pitch reaches half
## its base radius, like VolcanoRelief's.
func offset(dir: Vector3, radius: float, eff_spacing_m: float) -> float:
	if eff_spacing_m >= 0.5 * base_r:
		return 0.0
	var dx := dir.x - _cx
	var dy := dir.y - _cy
	var dz := dir.z - _cz
	if (dx * dx + dy * dy + dz * dz) * radius * radius >= reach * reach:
		return 0.0
	var px := (dx * _ex + dy * _ey + dz * _ez) * radius
	var py := (dx * _nx + dy * _ny + dz * _nz) * radius
	# The terrain is only the base under the fine mesh (DmFineField), which is the surface drawn and walked on:
	# it lies sink() metres under the relief, back to the ground over the outer tenth of the reach.
	# Where the relief is but a few metres high (its apron) the terrain stays the ground, with its own look,
	# and the fine mesh dips under it instead (FOOT_M).
	var h := height(px, py, eff_spacing_m)
	return h - sink() * smooth((h - FOOT_M) / 40.0)


## How deep under the relief the terrain layer lies (m): past the deepest ravine a coarse grid misses.
func sink() -> float:
	return 0.12 * _h + 20.0


## Rock impurity depth (VolcanoRelief.core's contract): the impurity at the foot fading out, more in the crater.
func core(dir: Vector3, radius: float) -> float:
	if impurity <= 0.0:
		return 0.0
	var dx := dir.x - _cx
	var dy := dir.y - _cy
	var dz := dir.z - _cz
	var r := sqrt(dx * dx + dy * dy + dz * dz) * radius
	if r >= reach:
		return 0.0
	if r < crater_r:
		return impurity * 1.4
	return impurity * (1.0 - r / reach)


## How much [param dir] belongs to the volcano, in [0, 1] (VolcanoRelief.mask's contract).
func mask(dir: Vector3, radius: float, fade_m: float) -> float:
	var dx := dir.x - _cx
	var dy := dir.y - _cy
	var dz := dir.z - _cz
	var r := sqrt(dx * dx + dy * dy + dz * dz) * radius
	# The ramp lies OUTSIDE the foot (reach .. reach + fade_m): no crack of the plateau cuts the volcano's edge. The
	# export files the volcano in every tile within reach + CRACK_MARGIN_M (export/planet/volcanoes.py).
	if r >= reach + fade_m:
		return 0.0
	return smoothstep(0.0, fade_m, reach + fade_m - r)


static func _harmonics(c1: float, s1: float, cn: PackedFloat64Array, sn: PackedFloat64Array, nmax: int) -> void:
	cn[0] = 1.0
	sn[0] = 0.0
	for n in range(1, nmax + 1):
		cn[n] = cn[n - 1] * c1 - sn[n - 1] * s1
		sn[n] = sn[n - 1] * c1 + cn[n - 1] * s1


## Height (m) at (x east, y north) metres from the vent, in the volcano's plane.
func height(x: float, y: float, spacing: float) -> float:
	var r0 := sqrt(x * x + y * y)
	if r0 >= reach:
		return 0.0
	var grain := _b90.at(x, y, spacing) * 8 + _b36.at(x, y, spacing) * 4 + _b13.at(x, y, spacing) * 1.8
	var u := x + grain * _def
	var v := y + (_b65.at(x, y, spacing) * 9 + _b24.at(x, y, spacing) * 4) * _def
	var rr := sqrt(u * u + v * v)
	var c1 := u / rr if rr > 1e-9 else 1.0
	var s1 := v / rr if rr > 1e-9 else 0.0
	var cn := PackedFloat64Array()
	cn.resize(_NMAX)
	var sn := PackedFloat64Array()
	sn.resize(_NMAX)
	_harmonics(c1, s1, cn, sn, _an30.top())
	var circ := _TAU * maxf(rr, 1)
	var lev := crater_r * (1 + .105 * _levre3.at(cn, sn, circ, spacing) + .055 * _levre9.at(cn, sn, circ, spacing))
	var bord := base_r * (1 + _irr * _bord3.at(cn, sn, circ, spacing) + .05 * _bord7.at(cn, sn, circ, spacing))
	var f := clamp01((rr - lev) / maxf(bord - lev, 120))
	var gg := rr / lev
	var q := ((c1 * _cr125 - s1 * _sr125) - 1) / _largeur
	var rupture := exp_d(-q * q)
	var anneau := _an3.at(cn, sn, circ, spacing) * .093 + _an10.at(cn, sn, circ, spacing) * .049 \
			+ _an30.at(cn, sn, circ, spacing) * .024
	var bord_h := _h * (1 + anneau * _dent) - _breche * rupture
	var profil := pow_d(1 - f, _fe)
	var delta := .17 * f + .08 * _b225.at(x, y, spacing) * f
	var sd: Array = sincos(delta)
	var sdv: float = sd[0]
	var cdv: float = sd[1]
	_harmonics(c1 * cdv - s1 * sdv, s1 * cdv + c1 * sdv, cn, sn, _si57.top())
	var sillons := absf(_si12.at(cn, sn, circ, spacing) + .42 * _si25.at(cn, sn, circ, spacing) \
			+ .17 * _si57.at(cn, sn, circ, spacing))
	var flanc := bord_h * profil
	var sfp: Array = sincos(f * PI)
	flanc += _h * _gul * pow_d(maxf(sfp[0], 0), .86) * (.19 * _ra6.at(cn, sn, circ, spacing) \
			+ .087 * _ra18.at(cn, sn, circ, spacing) - .23 * exp_d(-sillons * 3.8))
	flanc += smooth(f * 7) * smooth((1 - f) * 3) * _h * .022 * _dent * _de38.at(cn, sn, circ, spacing)
	var talus := _h * .26 * pow_d(maxf(0, 1 - f), .85)
	if talus > flanc:
		flanc = talus
	var j := clamp01((gg - _ff) / (1 - _ff))
	var sjc: Array = sincos(PI * j)
	var sj: float = sjc[0]
	var cj: float = sjc[1]
	var s2 := 2 * sj * cj
	var s6j := 3 * s2 - 4 * s2 * s2 * s2  # sin(6 pi j) from sin(2 pi j)
	var paroi := .45 * j + .55 * smooth(j) + .035 * s6j * sj
	var h := _fond + paroi * (bord_h - _fond) if gg < 1 else flanc
	if _eff > 0:
		var versant := smooth((gg - .3) / .7) * rupture
		h -= _eff * versant * maxf(0, h - _fond * pow_d(1 - f, 1.6))
	h += smooth(h / 90) * smooth(j * 2) * _rough * (_b54.at(x, y, spacing) * 15 + _b19.at(x, y, spacing) * 8 \
			+ _b7.at(x, y, spacing) * 4 + _b3.at(x, y, spacing) * 1.6)
	return h * smooth((reach - r0) / (.08 * base_r))
