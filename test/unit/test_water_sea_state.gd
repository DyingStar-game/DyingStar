extends GutTest
## SeaState: the same sea on every machine, whoever draws it or only floats things on it.

const R := 5875000.0

var _up := Vector3(0.3, 0.2, 0.9).normalized()


func test_a_wind_is_rounded_to_the_same_for_all() -> void:
	var axes := Planet.local_axes(_up)
	var a := SeaState.rounded((axes[0] as Vector3) * 8.02 + (axes[1] as Vector3) * 0.3, _up)
	var b := SeaState.rounded((axes[0] as Vector3) * 7.98 + (axes[1] as Vector3) * 0.1 + _up * 2.0, _up)
	assert_eq(a, b)
	assert_almost_eq(a.length(), 8.0, 1e-9)
	assert_almost_eq(a.dot(_up), 0.0, 1e-9, "along the ground")
	assert_gt(SeaState.rounded(Vector3.ZERO, _up).length(), 0.0, "no wind: a sea all the same")


func test_a_dry_planet_has_no_water() -> void:
	var planet: Planet = autofree(Planet.new())
	planet.planet_data = PlanetData.new()
	assert_null(PlanetWater.of(planet))
	assert_null(PlanetWater.of(planet), "asked again")
	planet.planet_data.sea_surface = true
	assert_not_null(PlanetWater.of(planet))


func test_a_moment_is_asked_before_it_begins() -> void:
	var slot := SeaState.slot_of(1000.0)
	assert_eq(SeaState.slot_of(SeaState.begins(slot + 1) - SeaState.AHEAD_S), slot + 1)
	assert_gt(SeaState.begins(slot + 1), 1000.0)


func test_a_stretch_holds_its_middle() -> void:
	var cell := SeaState.cell_of(_up * R)
	assert_eq(SeaState.cell_of(SeaState.middle_of(cell)), cell)
	assert_lt(SeaState.middle_of(cell).distance_to(_up) * R, 3000.0)
	assert_eq(SeaWaves.anchor_for(SeaState.middle_of(cell)), SeaWaves.anchor_for(_up), "its waves are those of the wide region round it")


func test_what_floats_rides_the_waves_drawn() -> void:
	var pd := PlanetData.new()
	pd.radius = R
	pd.sea_surface = true
	var ground := Node3D.new()
	add_child_autofree(ground)
	var wind := SeaState.rounded(_up.cross(Vector3.UP).normalized() * 11.3, _up)
	var driver := SeaWaveDriver.new(ground, pd)
	driver.read_settings(null)
	driver.near_mesh = false
	driver.sky_blur = false
	var near := pd.sea_surface_material(false) as ShaderMaterial
	driver.update(_up * (R + 5.0), wind.length(), wind.normalized(), near, near, 1, null)
	var state := SeaState.new()
	state.wind = wind.length()
	state.dir = wind.normalized()
	state.anchor = SeaWaves.anchor_for(_up)
	var how := SeaWaveDriver.settings_of(null)
	state.fetch = how.fetch
	state.make(pd, how)
	var water := PlanetWater.new(ground, pd)
	water.show(driver._shown, driver.shore)
	var other := PlanetWater.new(ground, pd)
	other.show(PlanetWater._uniforms(state), state.shore)
	for k in 6:
		var at := (_up + Vector3(k, -k, 0.5) * 1e-5).normalized() * R
		var none := PackedFloat32Array()
		var a: Vector4 = water.drawn.swell.call("At", at, 500.0 + 3.0 * k, none)
		var b: Vector4 = other.drawn.swell.call("At", at, 500.0 + 3.0 * k, none)
		assert_eq(a, b, "the server's sea is the one drawn")
		var there := state.waves.gerstner_displacement(at, 500.0 + 3.0 * k)
		assert_lt(absf(a.x), 2.0 * state.waves.hs)
		assert_lt(absf(there.w), 2.0 * state.waves.hs)
	assert_eq(PlanetWater._kept(water.drawn, 1.5), PlanetWater._kept(other.drawn, 1.5), "over a shoal too")
	driver.shutdown()


## While a sea gives way to another, a shoal leaves of its waves what it leaves of the ones drawn: at first, of the first sea's.
func test_a_change_begins_over_a_shoal_as_the_first_sea() -> void:
	var states: Array[Dictionary] = []
	var shores: Array[SeaShore] = []
	for wind: float in [14.0, 8.0]:
		var state := SeaState.new()
		state.wind = wind
		state.anchor = SeaWaves.anchor_for(_up)
		state.dir = state.anchor.cross(Vector3.UP).normalized()
		state.fetch = 200000.0
		state.waves.configure(SeaWaves.GERSTNER, 1, state.wind, state.dir, state.anchor, state.fetch, 0.8, 1)
		state.shore.configure(state.waves, 1)
		states.append(PlanetWater._uniforms(state))
		shores.append(state.shore)
	var ground := Node3D.new()
	add_child_autofree(ground)
	var pd := PlanetData.new()
	pd.radius = R
	var one := PlanetWater.new(ground, pd)
	one.show(states[0], shores[0])
	var both := PlanetWater.new(ground, pd)
	both.show(PlanetWater.SeaStateFade.new(states[0], states[1], 100.0).at(100.0), shores[1])
	for depth: float in [2.0, 6.0]:
		for k in 5:
			var at := (_up + Vector3(k, -k, 0.5) * 1e-5).normalized() * R
			var a: Vector4 = one.drawn.swell.call("At", at, 100.0, PlanetWater._kept(one.drawn, depth))
			var b: Vector4 = both.drawn.swell.call("At", at, 100.0, PlanetWater._kept(both.drawn, depth))
			assert_almost_eq(b.x, a.x, 1e-3, "%.0f m of water" % depth)


func test_after_a_quiet_moment_the_next_sea_rises_from_the_one_before() -> void:
	var ground := Node3D.new()
	add_child_autofree(ground)
	var pd := PlanetData.new()
	pd.radius = R
	var how := SeaWaveDriver.settings_of(null)
	var sea := PlanetWater.Sea.new(PlanetWater.new(ground, pd)._script)
	var asked: Array[SeaState] = []
	for wind: float in [14.0, 14.0, 12.0]:
		var state := SeaState.new()
		state.wind = wind
		state.anchor = SeaWaves.anchor_for(_up)
		state.dir = state.anchor.cross(Vector3.UP).normalized()
		state.fetch = how.fetch
		if asked.is_empty() or not state.same_as(asked[-1]):
			state.make(pd, how)  # as the worker does: the same sea again is not worked out
		asked.append(state)
		sea.next = state
		sea.slot += 1
		sea.turn(100.0)
	assert_eq(sea.state, asked[2])
	sea.show(sea.fade.at(100.0))
	var first := PlanetWater.Sea.new(PlanetWater.new(ground, pd)._script)
	first.show(PlanetWater._uniforms(asked[0]))
	for k in 5:
		var at := (_up + Vector3(k, -k, 0.5) * 1e-5).normalized() * R
		var a: Vector4 = first.swell.call("At", at, 100.0, PackedFloat32Array())
		var b: Vector4 = sea.swell.call("At", at, 100.0, PackedFloat32Array())
		assert_almost_eq(b.x, a.x, 1e-3)


## A bed 1.2 m under the sea, all of it in a river that stands [member over] m over that sea.
class LowRiver extends RefCounted:
	var over := 0.35

	func At(_dir: Vector3) -> PackedFloat64Array:  # gdlint: ignore=function-name
		return PackedFloat64Array([3.0, 20.0, over, 1.2 + over, 0.0002, 1.0, 0.6, 0.0, 0.0])


class LowGround extends PlanetData:
	func sample_height_for_direction(_dir: Vector3, _ipix: int = -1, _face: int = -1, _xy: Vector2i = Vector2i(-1, -1), _near = null,
			_nside: int = -1, _frame: TileFrame = null, _vtx_m: float = 0.0, _cracks: int = CrackCarve.AUTO) -> float:
		return -1.2


func test_a_river_near_its_mouth_holds_what_floats_until_it_is_down_to_the_sea() -> void:
	var pd := LowGround.new()
	pd.radius = R
	pd.sea_surface = true
	var river := LowRiver.new()
	pd._river_native = river
	var ground := Node3D.new()
	add_child_autofree(ground)
	var water := PlanetWater.new(ground, pd)
	var here := water.look(_up * R)
	assert_true(here.river, "its bed is under the sea, its water is not")
	assert_almost_eq(here.level - R, 0.35, 1e-6)
	assert_gt(here.current.length(), 0.5)
	river.over = 0.0
	assert_false(water.look(_up * R).river, "the sea's from there on")
