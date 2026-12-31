extends GutTest
## The sea kept to the size of its basin, and the change from one sea state to the next (2026-12-24). What this file checks:
##   1. a change of wind or of open water moves no crest at once: the height at a point goes from one state to the other
##      without a step larger than the waves' own movement, starts as the first state and ends as the second one;
##   2. the bores' zone is shut when their frequency changes;
##   3. never more waves than the shader's array holds, displaced ones first;
##   4. the driver goes that way when the wind turns or grows (the foam's threshold worked out on a worker first), and at once
##      for new settings or another place;
##   5. the open water: an ocean is open, an arm of the sea counts for little more than its width, a beach sees the water
##      in front of it, no water near is told apart;
##   6. the crests waver: the shader's arrays give the height the CPU computes, it comes back in the 8192 m wrap and with the
##      loop, the sea's height stays the spectrum's, and the sea does not repeat itself a few waves further.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_sea_state_fade.gd -gexit

const Fade := preload("res://scenes/planet/sea/sea_state_fade.gd")
const R := 5000000.0

var _up := Vector3(0.3, 0.5, 0.81).normalized()


func _state(wind: float, turn: float, fetch: float, quality := 1) -> Dictionary:
	var anchor := SeaWaves.anchor_for(_up * R)
	var dir := anchor.cross(Vector3.UP).normalized().rotated(anchor, turn)
	var w := SeaWaves.new()
	w.configure(SeaWaves.GERSTNER, quality, wind, dir, anchor, fetch, 0.8, 1)
	var shore := SeaShore.new()
	shore.configure(w, 1)
	var u := {"sea_waves": SeaWaves.GERSTNER, "sea_wave_b1": w.b1, "sea_wave_b2": w.b2, "sea_wave_hs": w.hs,
			"sea_whitecap": SeaWaves.foam_coverage(wind), "sea_foam_jacobian": 0.3}
	u.merge(shore.uniforms())
	u.merge(w.gerstner_uniforms())
	return u


## The height the shader draws at [param p] from the uniforms [param u], at [param t].
func _height(u: Dictionary, p: Vector3, t: float) -> float:
	var nf: PackedVector4Array = u["sea_gw_nf"]
	var aq: PackedVector4Array = u["sea_gw_aq"]
	var h := 0.0
	for i in int(u["sea_gw_vertex"]):
		var turns := (nf[i].x * p.x + nf[i].y * p.y + nf[i].z * p.z) / SeaWaves.WRAP - nf[i].w * t + aq[i].z
		for side in 2:
			var s: Vector4 = (u["sea_gw_s%d" % (side + 1)] as PackedVector4Array)[i]
			var es := (s.x * p.x + s.y * p.y + s.z * p.z) / SeaWaves.WRAP - s.w * t + aq[i].z * SeaWaves.WAVER_PHASE[side]
			turns += SeaWaves.WAVER_RAD / TAU * sin(TAU * es)
		h += aq[i].x * cos(TAU * turns)
	return h


func test_no_crest_jumps() -> void:
	var p := Vector3(120.0, 45.0, -310.0)
	for pair: Array in [[_state(15.0, 0.0, 200000.0), _state(15.0, 0.0, 6000.0)], [_state(9.0, 0.0, 200000.0), _state(9.6, 0.2, 200000.0)],
			[_state(12.0, 0.0, 200000.0, 2), _state(7.0, 0.5, 30000.0, 2)]]:
		var a: Dictionary = pair[0]
		var b: Dictionary = pair[1]
		var fade := Fade.new(a, b, 100.0)
		assert_almost_eq(_height(fade.at(100.0), p, 100.0), _height(a, p, 100.0), 1e-3, "it starts as the first state")
		var last := _height(a, p, 100.0)
		var worst := 0.0
		var t := 100.0
		while not fade.done:
			t += 1.0 / 60.0
			var h := _height(fade.at(t), p, t)
			worst = maxf(worst, absf(h - last))
			last = h
		assert_almost_eq(last, _height(b, p, t), 1e-3, "it ends as the second one")
		assert_almost_eq(t, 100.0 + Fade.FADE_S, 0.05)
		# A crest of the larger sea rises by omega x amplitude a second: 0.8 rad/s x Hs is far above it.
		assert_lt(worst, 0.8 * maxf(a["sea_wave_hs"], b["sea_wave_hs"]) / 60.0 * 2.0, "no step from one image to the next")


## Two states may hold a wave as long and going the same way, but whose crests stand elsewhere: it is not the same wave.
func test_the_same_length_elsewhere_is_another_wave() -> void:
	var p := Vector3(120.0, 45.0, -310.0)
	var a := _state(14.0, 0.0, 200000.0)
	var b := a.duplicate(true)
	var aq: PackedVector4Array = b["sea_gw_aq"].duplicate()
	for i in int(b["sea_gw_count"]):
		aq[i].z = fposmod(aq[i].z + 0.37, 1.0)
	b["sea_gw_aq"] = aq
	var fade := Fade.new(a, b, 100.0)
	assert_almost_eq(_height(fade.at(100.0), p, 100.0), _height(a, p, 100.0), 1e-3, "it starts as the first state")
	var last := 100.0 + Fade.FADE_S
	assert_almost_eq(_height(fade.at(last), p, last), _height(b, p, last), 1e-3, "it ends as the second one")


func test_energy_is_held() -> void:
	var a := _state(10.0, 0.0, 200000.0)
	var b := _state(10.0, 0.4, 200000.0)
	var fade := Fade.new(a, b, 0.0)
	var before: float = fade.blend(0.0)["sea_gw_energy"]
	assert_almost_eq(float(fade.blend(0.5)["sea_gw_energy"]) / before, 1.0, 0.02)


func test_bores_change_unseen() -> void:
	var a := _state(15.0, 0.0, 200000.0)
	var b := _state(15.0, 0.0, 6000.0)
	assert_ne((a["shore_sea"] as Vector4).z, (b["shore_sea"] as Vector4).z)
	var fade := Fade.new(a, b, 0.0)
	assert_lt((fade.blend(0.4999)["shore_sea"] as Vector4).w, 0.01, "no zone left when the bores change")
	assert_eq((fade.blend(0.4)["shore_sea"] as Vector4).z, (a["shore_sea"] as Vector4).z)
	assert_eq((fade.blend(0.6)["shore_sea"] as Vector4).z, (b["shore_sea"] as Vector4).z)
	assert_almost_eq((fade.blend(1.0)["shore_sea"] as Vector4).w, (b["shore_sea"] as Vector4).w, 1e-4)


func test_never_more_waves_than_the_shader_holds() -> void:
	var from := _state(12.0, 0.0, 200000.0, 2)
	var to := _state(7.0, 0.5, 30000.0, 2)
	var u := Fade.new(from, to, 0.0).blend(0.5)
	assert_lte(int(u["sea_gw_count"]), SeaWaves.MAX_GERSTNER)
	assert_eq((u["sea_gw_nf"] as PackedVector4Array).size(), SeaWaves.MAX_GERSTNER)
	assert_eq((u["sea_gw_aq"] as PackedVector4Array).size(), SeaWaves.MAX_GERSTNER)
	assert_eq((u["sea_gw_s1"] as PackedVector4Array).size(), SeaWaves.MAX_GERSTNER)
	assert_eq(int(u["sea_gw_vertex"]), int(from["sea_gw_vertex"]) + int(to["sea_gw_vertex"]), "every displaced wave of both")


func test_the_driver_changes_little_by_little() -> void:
	var pd := PlanetData.new()
	pd.radius = R
	pd.sea_surface = true
	var ground := Node3D.new()
	add_child_autofree(ground)
	var driver := SeaWaveDriver.new(ground, pd)
	driver.technique = SeaWaves.GERSTNER
	driver.near_mesh = false
	driver.sky_blur = false
	var near := pd.sea_surface_material(false) as ShaderMaterial
	var cam := _up * (R + 50.0)
	var wind := _up.cross(Vector3.UP).normalized()
	driver.update(cam, 8.0, wind, near, near, 1, null)
	assert_null(driver._fade, "the first state is drawn at once")
	var before: Vector4 = near.get_shader_parameter(&"shore_sea")
	assert_gt(before.x, 0.5)
	driver.update(cam, 8.0, wind, near, near, 1, null)
	assert_true(driver._fade == null and driver._next_task < 0, "the same wind: the same sea")
	driver.update(cam, 14.0, wind, near, near, 1, null)
	assert_true(driver._fade != null or driver._next_task >= 0, "a stronger wind: another sea is on its way")
	for i in 500:
		if driver._fade != null:
			break
		OS.delay_msec(2)
		driver.update(cam, 14.0, wind, near, near, 1, null)
	assert_not_null(driver._fade, "its foam worked out on a worker, the seas are mixed")
	assert_almost_eq(float(driver._shown["sea_foam_jacobian"]), driver.waves.foam_jacobian(), 1e-6, "the same foam as at once")
	assert_almost_eq((near.get_shader_parameter(&"shore_sea") as Vector4).x, before.x, 0.02, "starting from the one drawn")
	driver._fade._t0 -= Fade.FADE_S + SeaState.AHEAD_S  # it waits for the moment every machine changes at
	driver.update(cam, 14.0, wind, near, near, 1, null)
	assert_null(driver._fade, "then the second one is alone")
	assert_almost_eq((near.get_shader_parameter(&"shore_sea") as Vector4).x, driver.waves.hs, 1e-3)
	assert_eq(int(near.get_shader_parameter(&"sea_gw_count")), mini(driver.waves.waves.size(), SeaWaves.MAX_GERSTNER))
	driver.update(-cam, 9.0, wind, near, near, 1, null)
	assert_null(driver._fade, "the other side of the planet: at once")
	driver.shutdown()


func test_crests_waver() -> void:
	var anchor := SeaWaves.anchor_for(_up * R)
	var w := SeaWaves.new()
	w.configure(SeaWaves.GERSTNER, 1, 15.0, anchor.cross(Vector3.UP), anchor, 11000.0, 0.8, 1)
	var u := w.gerstner_uniforms()
	u["sea_gw_vertex"] = w.vertex_count
	var m2 := 0.0
	var same := 0.0
	var count := 0
	for i in 40:
		for j in 40:
			var p := (anchor * R + w.b1 * (i * 9.7) + w.b2 * (j * 8.3)).normalized() * R
			var h := w.gerstner_displacement(p, 40.0).w
			m2 += h * h
			count += 1
			if i < 3 and j < 3:
				var pw := Vector3(fposmod(p.x, SeaWaves.WRAP), fposmod(p.y, SeaWaves.WRAP), fposmod(p.z, SeaWaves.WRAP))
				same = maxf(same, absf(h - _height(u, pw, 40.0)))
				var far := w.gerstner_displacement(p + Vector3(0.0, SeaWaves.WRAP, 0.0), 40.0 + SeaWaves.LOOP_S).w
				assert_almost_eq(far, h, 0.02, "it comes back in the wrap and with the loop")
	assert_lt(same, 0.005, "the shader's arrays and the CPU draw the same sea")
	assert_almost_eq(4.0 * sqrt(m2 / count) / w.hs, 1.0, 0.15, "its height stays the spectrum's")
	for wave: Dictionary in w.waves:
		var k: float = wave.k
		for e: Vector4 in wave.sway:
			var ke := w.tangent_k(Vector3(e.x, e.y, e.z)).length()
			assert_between(ke / k, 0.08, 0.27, "swayed by longer waves")
			assert_almost_eq(e.w * SeaWaves.LOOP_S, roundf(e.w * SeaWaves.LOOP_S), 1e-4)
			assert_lt(absf(e.w), 0.2 * float(wave.f) + 1.0 / SeaWaves.LOOP_S, "at the groups' speed")


func test_open_water() -> void:
	var center := _up * R
	var e1 := _up.cross(Vector3.UP).normalized()
	var e2 := _up.cross(e1)
	var ocean := func(_d: Vector3, _r: float) -> bool: return true
	var land := func(_d: Vector3, _r: float) -> bool: return false
	# An arm of the sea 4 km wide, without an end, the camera in its middle; then on a beach 500 m inland of an ocean.
	var arm := func(d: Vector3, _r: float) -> bool: return absf(d.dot(e2)) * R < 2000.0
	var beach := func(d: Vector3, _r: float) -> bool: return d.dot(e2) * R > 500.0
	assert_almost_eq(SeaNearPatch.open_water(center, ocean), SeaNearPatch.OPEN_FAR_M, 1.0)
	assert_eq(SeaNearPatch.open_water(center, land), -1.0)
	assert_gt(SeaNearPatch.open_water(center, beach), 0.9 * SeaNearPatch.OPEN_FAR_M)
	assert_between(SeaNearPatch.open_water(center, arm), 3000.0, 12000.0)


func test_breakers_keep_their_rhythm() -> void:
	# From a breeze to a gale, step by step: the bores' frequency takes no more values than the rungs of BORE_STEP between
	# the slowest and the fastest peak, and stays within half a rung of the sea's peak (and half a step of the loop).
	var seen := {}
	var peaks: Array[float] = []
	var wind := 6.0
	while wind <= 18.0:
		var w := SeaWaves.new()
		w.configure(SeaWaves.GERSTNER, 1, wind, Vector3.RIGHT, Vector3.UP, 200000.0, 1.0, 1)
		var s := SeaShore.new()
		s.configure(w, 1)
		seen[s.f_bore] = true
		peaks.append(w.omega_peak)
		var half := sqrt(SeaShore.BORE_STEP)
		var loop := 0.5 / SeaShore.LOOP_S
		var hz: float = w.omega_peak / TAU
		assert_between(s.f_bore, hz / half - loop, hz * half + loop, "wind %.1f" % wind)
		wind += 1.0
	var rungs := ceili(log(peaks.max() / peaks.min()) / log(SeaShore.BORE_STEP)) + 1
	assert_lte(seen.size(), rungs, "%d frequencies over %d winds" % [seen.size(), peaks.size()])
	assert_lt(rungs, peaks.size() / 2.0, "fewer changes than winds")
