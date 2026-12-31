extends RefCounted
## One sea state giving way to the next without a jump (Gerstner waves, SeaWaves.GERSTNER), used by SeaWaveDriver. A new
## wind or a new stretch of open water draws other waves, of other lengths and directions: swapped in one frame, every
## crest and every strip of foam on the sea moved at once. Here both states are drawn together for FADE_S seconds, the
## first one's waves sinking while the second one's rise, the sea's energy held.
##
## The shore's bores have one frequency for the whole shore, so they cannot be mixed: the zone they are drawn in shrinks
## to the waterline by the middle of the change, their frequency changes there, and the zone grows back.

## Seconds of the shared clock (Globals.reference_time) one change takes.
const FADE_S := 5.0
## What the two states share by halves: the first one's until the middle of the change, the second one's after.
const BY_HALVES: Array[String] = ["sea_wave_b1", "sea_wave_b2", "shore_dean_xc", "shore_dean_phase"]

var done := false

var _a: Dictionary
var _b: Dictionary
var _t0 := 0.0
## The waves drawn meanwhile, the displaced ones first, each group longest first: the shader's order.
var _nf := PackedVector4Array()
## The two waves that sway each one's crests (SeaWaves._waver).
var _s1 := PackedVector4Array()
var _s2 := PackedVector4Array()
## Per wave: its amplitude and chop in the first state and in the second (0 where it is not), phase, wavelength.
var _in_a := PackedVector2Array()
var _in_b := PackedVector2Array()
var _rest := PackedVector2Array()
var _count := 0
var _vertex := 0


## From the uniforms [param a] to the uniforms [param b] (SeaWaveDriver._rebuild's), starting at [param now].
func _init(a: Dictionary, b: Dictionary, now: float) -> void:
	_a = a
	_b = b
	_t0 = now
	var shown: Array = []
	var detail: Array = []
	var known := {}
	for side in 2:
		var u: Dictionary = b if side == 0 else a  # the state to come first: it keeps its places when there are too many
		var nf: PackedVector4Array = u["sea_gw_nf"]
		var aq: PackedVector4Array = u["sea_gw_aq"]
		var s1: PackedVector4Array = u["sea_gw_s1"]
		var s2: PackedVector4Array = u["sea_gw_s2"]
		for i in int(u["sea_gw_count"]):
			var amp := Vector2(aq[i].x, aq[i].y)
			var same := [nf[i], aq[i].z, s1[i], s2[i]]  # its phase and its sway too: as long but elsewhere, it is another wave
			if side == 1 and known.has(same):
				known[same].a = amp  # the same wave in both: it goes from one height to the other
				continue
			var w := {"nf": nf[i], "a": Vector2.ZERO if side == 0 else amp, "b": amp if side == 0 else Vector2.ZERO,
					"rest": Vector2(aq[i].z, aq[i].w), "s1": s1[i], "s2": s2[i]}
			known[same] = w
			(shown if i < int(u["sea_gw_vertex"]) else detail).append(w)
	var longest := func(x: Dictionary, y: Dictionary) -> bool: return x.rest.y > y.rest.y
	shown.sort_custom(longest)
	detail.resize(mini(detail.size(), maxi(SeaWaves.MAX_GERSTNER - shown.size(), 0)))
	detail.sort_custom(longest)
	_vertex = mini(shown.size(), SeaWaves.MAX_GERSTNER)
	_nf.resize(SeaWaves.MAX_GERSTNER)
	_s1.resize(SeaWaves.MAX_GERSTNER)
	_s2.resize(SeaWaves.MAX_GERSTNER)
	for w: Dictionary in shown + detail:
		if _count >= SeaWaves.MAX_GERSTNER:
			break
		_nf[_count] = w.nf
		_s1[_count] = w.s1
		_s2[_count] = w.s2
		_in_a.append(w.a)
		_in_b.append(w.b)
		_rest.append(w.rest)
		_count += 1


## The uniforms that change, at [param now] seconds: a change may be made a little before it begins (SeaState.AHEAD_S). [member done] once
## the second state is alone.
func at(now: float) -> Dictionary:
	var f := clampf((now - _t0) / FADE_S, 0.0, 1.0) if now >= _t0 - SeaState.AHEAD_S else 1.0
	done = f >= 1.0
	return blend(smoothstep(0.0, 1.0, f))


## The uniforms at [param f] of the way (0 the first state, 1 the second).
func blend(f: float) -> Dictionary:
	var u := {}
	var aq := PackedVector4Array()
	aq.resize(SeaWaves.MAX_GERSTNER)
	var sinking := sqrt(1.0 - f)
	var rising := sqrt(f)
	var energy := 0.0
	for i in _count:
		var amp: Vector2
		if _in_a[i].x > 0.0 and _in_b[i].x > 0.0:
			amp = _in_a[i].lerp(_in_b[i], f)
		else:
			amp = _in_a[i] * sinking + _in_b[i] * rising
		aq[i] = Vector4(amp.x, amp.y, _rest[i].x, _rest[i].y)
		energy += amp.x * amp.x
	u["sea_gw_nf"] = _nf
	u["sea_gw_s1"] = _s1
	u["sea_gw_s2"] = _s2
	u["sea_gw_aq"] = aq
	u["sea_gw_count"] = _count
	u["sea_gw_vertex"] = _vertex
	u["sea_gw_energy"] = maxf(energy, 1e-12)
	for k: String in ["sea_wave_hs", "sea_whitecap"]:
		u[k] = lerpf(_a[k], _b[k], f)
	var ja: float = _a["sea_foam_jacobian"]
	var jb: float = _b["sea_foam_jacobian"]
	u["sea_foam_jacobian"] = lerpf(ja, jb, f) if ja > -0.5 and jb > -0.5 else (ja if f < 0.5 else jb)
	for k: String in BY_HALVES:
		if _a.has(k) and _b.has(k):
			u[k] = _a[k] if f < 0.5 else _b[k]
	var sa: Vector4 = _a["shore_sea"]
	var sb: Vector4 = _b["shore_sea"]
	var half := sa if f < 0.5 else sb
	var zone := 1.0 if is_equal_approx(sa.z, sb.z) else absf(2.0 * f - 1.0)
	u["shore_sea"] = Vector4(lerpf(sa.x, sb.x, f), half.y, half.z, lerpf(sa.w, sb.w, f) * zone)
	var ta: PackedVector4Array = _a["shore_depth_table"]
	var tb: PackedVector4Array = _b["shore_depth_table"]
	if ta.size() == tb.size():
		var t := PackedVector4Array()
		t.resize(ta.size())
		for i in ta.size():
			t[i] = ta[i].lerp(tb[i], f)
		u["shore_depth_table"] = t
	return u
