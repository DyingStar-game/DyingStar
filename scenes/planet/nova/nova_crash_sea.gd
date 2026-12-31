extends "res://scenes/planet/nova/nova_crash_plain.gd"
## A ship that comes down in the sea: it skims the water, slams, leaps from wave to wave, loses its engines when the
## water holds them back harder than their joints can, stops, fills by all it tore, and sinks or drifts, nose up.
## Nothing of it is written beforehand: FloatReel works it out on a worker while it is still far off (the game's own
## floating, the sea's own waves), from where it touches, its heading, how it lies and the clock: the same crash for
## everyone. Then it is only played.

const REEL_PATH := "res://scenes/planet/water/FloatReelNative.cs"
const REEL_METHODS: Array[String] = ["Start", "IsDone", "Breaks", "Said", "Place", "Told", "Slams", "Level", "Foam", "Box"]
const FLOAT_PATH := "res://scenes/planet/water/FloatNative.cs"
const FLOAT_METHODS: Array[String] = ["Known", "Make"]
const PLACE_KEY := "NovaCrashSea/"
const HULLS: PackedStringArray = [PLACE_KEY + "whole", PLACE_KEY + "front", PLACE_KEY + "engines"]
## The hull's cells (m), the share of an open frame that is metal (FloatHull).
const CELL_M := 1.1
const SOLID := 0.03
## How fast it comes in (m/s), how fast it falls (m/s); how high its middle is when the reel takes it (m), how long the reel is (s).
const AHEAD := 100.0
const FALLS := 20.0
const FROM_HIGH := 7.0
const REEL_S := 180.0
## Where the reel begins (m past the touch-down), when, on the crash's clock (s).
const REEL_FROM := -(FROM_HIGH - BELLY_M) / FALLS * AHEAD
const REEL_AT := (CROWNS_M + REEL_FROM) / AHEAD
## The sea bed is read every so many metres, that far.
const BED_STEP_M := 20.0
const BED_M := 1200.0
## Slower than this (m/s) it only rides the waves, and one can stand on it.
const RIDES_MS := 5.0
const SLAMS := 7
const LOOSE_SLAMS := 3
## When the engines of a ship that keeps them stop, on the crash's clock (s).
const DROWNED_S := CROWNS_M / AHEAD + 3.0

## How it lies as it comes in (rad): nose up, and on one side.
var pitch := 0.05
var roll := 0.07
## When it began, on the waves' clock (s): the same for every machine.
var start_s := 0.0
var _water: PlanetWater
var _reel: RefCounted = null
var _faces: Array = [[], []]  # of its meshes, the front's and the engines': [points, frame]
var _to_read: Array = []
var _breaks := INF  # when its engines come off, on the crash's clock
var _spray: WaterSpray
var _mist: GPUParticles3D
var _marked := false


## Starts one beside [param chunks], on the water [param water] of a planet, touching at unit [param dir], heading along [param heading].
static func begin_sea(chunks: Node3D, body: String, water: PlanetWater, dir: Vector3, heading: Vector3) -> Node3D:
	var it: Node3D = load(HERE + "nova_crash_sea.gd").new()
	it._water = water
	it.start_s = PlanetWater.now() - it._time_of(-it._start_m())
	var here := water.look(dir * water.sea_radius())
	var level := here.level if here != null else water.sea_radius()
	return _placed(it, chunks, body, level, func(_d: Vector3) -> float: return 0.0, dir, heading, 0.0, 60.0)


func _smoulders() -> float:
	return 0.0  # the sea puts them out


## The waves' clock: it rides them.
func _now() -> float:
	return PlanetWater.now() - start_s


func _start_m() -> float:
	return 2600.0


func _belly_at(s: float) -> float:
	return maxf(-s, 0.0) * FALLS / AHEAD


func _time_of(s: float) -> float:
	return (s + CROWNS_M) / AHEAD


func _way_of(t: float) -> float:
	if t <= REEL_AT or _reel == null or not _reel.call("IsDone"):
		return minf(t * AHEAD - CROWNS_M, REEL_FROM)
	return -(_reel.call("Place", t - REEL_AT, false) as Transform3D).origin.z


func _stop_m() -> float:
	return 60.0


func _half_m() -> float:
	return 0.0


func _scar_more() -> Dictionary:
	return {}


func _stops() -> PackedFloat32Array:
	return PackedFloat32Array([0.0])


func _spans() -> Vector4:
	return Vector4.ZERO


func _pose(t: float) -> Transform3D:
	if t > REEL_AT and _reel != null and _reel.call("IsDone"):
		return _reel.call("Place", t - REEL_AT, false)
	var left := maxf(REEL_AT - t, 0.0)
	var sways := smoothstep(0.0, 4.0, left)
	var turn := Basis.from_euler(Vector3(pitch + 0.02 * sways * sin(left * 1.3), 0.0, roll + 0.05 * sways * sin(left * 0.9)))
	return Transform3D(turn, Vector3(0.0, FROM_HIGH + FALLS * left, -REEL_FROM + AHEAD * left))


## No trench, no earth: the ship's hull is read, its crash worked out, then its metal's.
func _lay_marks() -> bool:
	_steps.resize(1)  # this one, taken away once it is done
	_steps.append_array([_read_hull, _work_out, _lay_wreck])
	return true


## Its meshes, one a frame: what the water pushes on. Once for all: the next ship's are the same.
func _read_hull() -> bool:
	var script := NativeScript.load_usable(FLOAT_PATH, FLOAT_METHODS)
	if script == null:
		return true
	var maker: RefCounted = script.new()
	if maker.call("Known", HULLS[2]):
		return true
	if _to_read.is_empty() and _faces[0].is_empty():
		for root: Node3D in [_ship, _engines]:
			for node in root.find_children("*", "MeshInstance3D", true, false):
				if (node as MeshInstance3D).visible and node.name != "bulkhead":
					_to_read.append([node, root])
	var one: Array = _to_read.pop_back()
	var mi: MeshInstance3D = one[0]
	var loose: bool = one[1] == _engines
	var seat := Transform3D(Basis.IDENTITY, ENGINES_AT if loose else Vector3.ZERO)
	_faces[int(loose)].append([mi.mesh.get_faces(), seat * LocalFrame.of(mi, one[1])])
	if not _to_read.is_empty():
		return false
	for k in 3:
		var points: Array[PackedVector3Array] = []
		var to: Array[Transform3D] = []
		for part: Array in (_faces[0] + _faces[1] if k == 0 else _faces[k - 1]):
			points.append(part[0])
			to.append(part[1])
		maker.call("Make", HULLS[k], points, to, CELL_M, SOLID)
	_faces = [[], []]
	return true


## The whole crash, on a worker.
func _work_out() -> bool:
	var script := NativeScript.load_usable(REEL_PATH, REEL_METHODS)
	if script == null:
		return true
	_reel = script.new()
	var here := _water.look(position)
	var sea := here.sea if here != null else null
	if sea != null and sea.hz.is_empty():
		return false  # its waves are being made
	var bed := PackedFloat32Array()
	var s := -100.0
	while s <= BED_M:
		var there := _water.look((transform * Vector3(0.0, 0.0, -s)).normalized() * position.length())
		bed.append(-minf(there.depth, 5000.0) if there != null else 2.0)
		s += BED_STEP_M
	_reel.call("Start", HULLS, transform, sea.swell if sea != null else null, here.keep if here != null else PlanetWater.NO_WAVES,
			start_s + REEL_AT, bed,
			-100.0, BED_STEP_M, _pose(REEL_AT), Vector3(0.0, -FALLS, -AHEAD), PULL, REEL_S)
	return true


func _lay_wreck() -> bool:
	if _reel == null or not _reel.call("IsDone"):
		return _reel == null
	var off: float = _reel.call("Breaks")
	_breaks = REEL_AT + off if off >= 0.0 else INF
	return super()


func _blows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for loose: bool in [false, true]:
		if loose and _breaks == INF:
			continue
		for t: float in _reel.call("Slams", LOOSE_SLAMS if loose else SLAMS, 0.3, loose):
			out.append(_water_blow(t, loose))
	return out


func _parts_at() -> float:
	return _breaks


## A slam at [param t] (the reel's): the water does not give way, it presses; the more, the faster it is met.
func _water_blow(t: float, loose: bool) -> Dictionary:
	var place := func(when: float) -> Transform3D:
		var at: Transform3D = _reel.call("Place", when - REEL_AT, loose)
		return at * Transform3D(Basis.IDENTITY, ENGINES_AT) if loose else at
	var told: PackedFloat32Array = _reel.call("Told", t, loose)
	var at: Transform3D = place.call(t + REEL_AT)
	var heights := {}
	var depth := func(u: float, f: float) -> float:
		var p := Vector2(at.origin.x + u, -f + at.origin.z)
		var key := (p / 4.0).round()
		if not heights.has(key):
			heights[key] = (_reel.call("Level", t, PackedVector2Array([key * 4.0])) as PackedFloat32Array)[0]
		return at.origin.y - float(heights[key])
	var blow := _blow(t + REEL_AT, place, Vector3.DOWN, INF, clampf(told[9] * 0.4, 1.5e5, 1.5e6), Vector2(6.0, 9.0 if loose else 30.0), depth)
	blow.loose = loose
	return blow


func _lay_clouds() -> bool:
	_dust = _puffs(500, 9.0, 0.5, 0.9, 2.6, {"opacity": 0.34})
	_smoke = _puffs(3000, 30.0, -1.5, 0.40, 6.0, {"opacity": 0.85, "dawn": 0.008})
	_fire = _puffs(700, 2.2, -3.0, 1.2, 3.2, {"opacity": 0.95, "fire": 2.4, "young": 0.5})
	_flames = _puffs(200, 1.1, -3.0, 1.5, 1.7, {"opacity": 0.7, "fire": 1.9, "young": 0.85, "tongue": 1.0})
	_haze = _puffs(600, 14.0, -1.1, 0.5, 5.0, {"opacity": 0.45})  # the steam of what was hot
	_mist = _puffs(2600, 9.0, 0.35, 0.8, 3.0, {"opacity": 0.13})
	var wind := _world.inverse() * CloudSky.wind
	for p: GPUParticles3D in [_dust, _smoke, _haze, _mist]:
		(p.process_material as ShaderMaterial).set_shader_parameter("wind", wind * 0.8)
	_spray = WaterSpray.make(20000, 4.5, _dust.visibility_aabb)
	_spray.fly_in(wind * 0.8, _water.weight())
	add_child(_spray)
	_air.append(_spray.look)
	for p: GPUParticles3D in [_dust, _smoke, _fire, _flames, _haze, _mist]:
		p.sorting_offset = WaterSpray.OVER_SEA
	return true


func _lay_bank(_side: float) -> bool:
	return true


func _exit_tree() -> void:
	super()
	if _marked:
		_water.mark({&"wake_on": 0})


func _play(t: float) -> void:
	var before := _s
	_s = _way_of(t)
	var known: bool = _reel != null and _reel.call("IsDone")
	_ship.visible = known or t < REEL_AT
	_engines.visible = _ship.visible
	if not _ship.visible:
		return
	_ship.transform = _pose(t)
	_wreck.show(t)
	_ship.position.y -= _wreck.lifted(t)  # its underside is pushed in: it sinks deeper for as much water moved
	var off := t - _breaks
	var mount: Transform3D = _ship.transform if off <= 0.0 else _reel.call("Place", t - REEL_AT, true)
	_engines.transform = mount * Transform3D(Basis.IDENTITY, ENGINES_AT)
	_wreck.tell({"soil": Color(0.10, 0.12, 0.12), "scraped": smoothstep(0.0, 200.0, _s) * 0.5, "earthy": 0.0,
			"sooty": 0.6 * smoothstep(0.0, 6.0, off), "brushed": 0.0})
	var dark := t - minf(_breaks, DROWNED_S)  # its power goes with its engines, or once they have drunk
	_glows[0].visible = dark <= 0.0
	_glows[1].visible = dark <= 0.0 or (dark < 14.0 and noise(Vector2(t * 9.0, 1.0)) > 0.35 + 0.045 * dark)
	if known:
		_mark(t)
		_carry(t)
	var late := _t == -INF or t - _t > 1.0
	_t = t
	if late:
		return
	_light()
	var ran := _s - before
	if t < REEL_AT + 0.2 and ran > 0.0:
		_fly_in(ran, 100.0)
	if not known or t < REEL_AT:
		return
	for loose: bool in [false, true]:
		if loose and off <= 0.0:
			continue
		var step := get_process_delta_time()
		var told: PackedFloat32Array = _reel.call("Told", t - REEL_AT, loose)
		for k in range(1, ceili(step * 60.0)):  # the ticks between two pictures count too
			var more: PackedFloat32Array = _reel.call("Told", t - REEL_AT - k / 60.0, loose)
			if more[5] > told[5]:
				told = more
		_throw_water(told, loose, step)
	_smoulder(t, dark)


## Once it only rides the waves it is solid, and takes along who stands on it or in it: its pose is the same on the server and on a screen.
func _carry(t: float) -> void:
	const LATER := 1.0 / 60.0
	for loose: bool in [false, true]:
		if t < REEL_AT + 1.0 or (loose and t <= _breaks):
			continue
		var solid := _engines_solid if loose else _solid
		var here: Transform3D = _reel.call("Place", t - REEL_AT, loose)
		var next: Transform3D = _reel.call("Place", t - REEL_AT + LATER, loose)
		if loose:
			here.origin = here * ENGINES_AT
			next.origin = next * ENGINES_AT
		var speed := (next.origin - here.origin) / LATER
		if solid.collision_layer == 0:
			if speed.length() > RIDES_MS:
				continue
			if loose:
				solid.set_collision_layer_value(GlobalsDefs.LAYER_WORLD, true)
			else:
				_land()
		take_along(solid, global_basis, here, next, LATER)


## Tells the physics how [param solid] moves, from [param here] to [param next] in [param seconds] (in a frame turned as [param frame]):
## what stands on it goes with it.
static func take_along(solid: StaticBody3D, frame: Basis, here: Transform3D, next: Transform3D, seconds: float) -> void:
	var turn := (next.basis * here.basis.inverse()).get_rotation_quaternion()
	var spin := frame * Vector3(turn.x, turn.y, turn.z) * (2.0 * signf(turn.w) / seconds)  # so little a turn has no get_axis
	# The physics counts both from its centre of mass, not from where its place is told.
	var middle := PhysicsServer3D.body_get_direct_state(solid.get_rid()).center_of_mass
	solid.constant_linear_velocity = frame * (next.origin - here.origin) / seconds + spin.cross(middle)
	solid.constant_angular_velocity = spin


## The foam it leaves, on the sea's own surface.
func _mark(t: float) -> void:
	if not _marked:
		_marked = true
		var box: Rect2 = _reel.call("Box")
		_water.mark({&"wake_map": ImageTexture.create_from_image(_reel.call("Foam")), &"wake_on": 1, &"wake_where": position,
				&"wake_fine": position.posmod(8192.0), &"wake_axes": basis.inverse(),
				&"wake_box": Vector4(box.position.x, box.position.y, box.size.x, box.size.y)})
	_water.mark({&"wake_time": t - REEL_AT})


## What a blow of the water throws up: two sheets, one each side, a plume behind, and the mist they leave.
func _throw_water(told: PackedFloat32Array, loose: bool, step: float) -> void:
	var newton := told[5]
	var speed := Vector3(told[0], told[1], told[2])
	var fast := speed.length()
	if newton < 2.0e5 or fast < 2.5:
		return
	var at := Vector3(told[6], 0.0, told[8])
	at.y = (_reel.call("Level", _t - REEL_AT, PackedVector2Array([Vector2(at.x, at.z)])) as PackedFloat32Array)[0]
	var body: Transform3D = _engines.transform if loose else _ship.transform
	var ahead := Vector3(speed.x, 0.0, speed.z).normalized()
	var right := ahead.cross(Vector3.UP)
	var hard := clampf(sqrt(newton / 1.4e7), 0.0, 1.35)
	var thrown := clampf(0.33 * fast, 3.0, 30.0) * (0.35 + 0.65 * hard)
	var wide := 3.0 if loose else 4.6
	var spread := lerpf(4.0, 13.0, minf(hard, 1.0)) if not loose else 3.5
	var level := at.y
	for i in _owed("spray%d" % int(loose), minf((300.0 + 7000.0 * hard) * step, 150.0)):
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		var drop := _rng.randf() < 0.6  # drops fly farther than the sheets they come from
		var k := pow(_rng.randf(), 2.0)  # few go far
		var from := at + right * side * wide * _rng.randf_range(0.6, 1.05) - ahead * _rng.randf_range(-spread, spread)
		var way := right * side * _rng.randf_range(0.30, 1.0) + Vector3.UP * _rng.randf_range(0.2, 1.1)
		_spray.throw(from, way * thrown * lerpf(0.25, 1.35 if drop else 0.95, k) + ahead * fast * _rng.randf_range(0.05, 0.75)
				* minf(hard + 0.2, 1.0),
				(_rng.randf_range(0.5, 1.6) if drop else _rng.randf_range(2.4, 5.4)) * (0.65 + 0.5 * hard), not drop, _rng.randf_range(0.88, 1.06))
	# The plume its tail draws up behind it.
	if fast > 14.0:
		for i in _owed("plume%d" % int(loose), minf(1600.0 * hard * step, 40.0)):
			var from := Vector3(body.origin.x, level + 0.4, body.origin.z) + right * _rng.randf_range(-3.5, 3.5) \
					- ahead * _rng.randf_range(8.0, 20.0)
			var drop := _rng.randf() < 0.5
			_spray.throw(from, ahead * fast * _rng.randf_range(0.25, 0.65) + Vector3.UP * thrown * _rng.randf_range(0.2, 1.1)
					+ right * _rng.randf_range(-4.0, 4.0),
					_rng.randf_range(0.5, 1.4) if drop else _rng.randf_range(1.8, 3.8), not drop)
	for i in _owed("mist%d" % int(loose), minf(300.0 * hard * step * (1.0 if fast > 8.0 else 0.3), 12.0)):
		var side := _rng.randf_range(-1.0, 1.0)
		_puff(_mist, at + right * side * (wide + 9.0 * hard) + Vector3.UP * _rng.randf_range(1.0, 9.0 * hard + 1.0),
				ahead * fast * _rng.randf_range(0.05, 0.35) + Vector3.UP * _rng.randf_range(0.0, 7.0) * hard, Color(WaterSpray.COLOR, 0.8),
				_rng.randf_range(3.0, 7.5))


## What burned goes out in the water: smoke that thins, and the steam of the engines as long as they are hot and not yet under.
func _smoulder(t: float, off: float) -> void:
	if off <= 0.0:
		return
	var step := get_process_delta_time()
	var told: PackedFloat32Array = _reel.call("Told", t - REEL_AT, t > _breaks)
	var hot := (1.0 - smoothstep(8.0, 55.0, off)) * (1.0 if told[3] < 0.95 else 0.0)
	var over := _engines.position * Vector3(1.0, 0.0, 1.0)
	for i in _owed("steam", 24.0 * hot * step):
		_puff(_haze, over + Vector3(_rng.randf_range(-5.0, 5.0), _rng.randf_range(0.0, 2.0), _rng.randf_range(-5.0, 5.0)),
				Vector3(0.0, _rng.randf_range(2.0, 6.0), 0.0), Color(0.86, 0.88, 0.90, 0.7), _rng.randf_range(1.6, 3.2))
	var torn := _ship.transform * Vector3(0.0, 6.5, 11.0)  # where its roof is open: the waves wash over the deck lower down
	if torn.y > 0.0 and off < 70.0:
		for i in _owed("wreck smoke", 20.0 * (1.0 - off / 70.0) * step):
			_puff(_smoke, torn + Vector3(_rng.randf_range(-3.0, 3.0), 0.0, _rng.randf_range(-4.0, 4.0)),
					Vector3(_rng.randf_range(-0.8, 0.8), _rng.randf_range(3.5, 6.0), _rng.randf_range(-0.8, 0.8)),
					Color(0.10, 0.10, 0.105, lerpf(0.55, 0.2, off / 70.0)), _rng.randf_range(1.8, 3.2))
	if off < 5.0:
		for i in _owed("last fire", 26.0 * (1.0 - off / 5.0) * step):
			_puff(_fire, torn + Vector3(_rng.randf_range(-3.0, 3.0), 0.0, _rng.randf_range(-2.0, 2.0)),
					Vector3(_ship.transform.basis.y * 3.0), Color(0.08, 0.07, 0.06, 0.8), _rng.randf_range(1.2, 2.6))
