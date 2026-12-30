class_name PlanetWater
extends RefCounted
## The water of a planet, asked by what may be in it (WaterFloat, a swimmer): its sea and its rivers, where they are drawn, their waves,
## their current. One per planet (of), the same answers on the server as on every client.
##
## Named simplification: the ripples a river makes round its stones are for the eye only (RiverFlow, on the graphics card); what floats
## feels its level and its current.

const SWELL_PATH := "res://scenes/planet/water/SeaSwellNative.cs"
const SWELL_METHODS: Array[String] = ["Set", "Frequencies", "Dies", "At"]
const NO_WAVES: PackedFloat32Array = []
const SeaStateFade := preload("res://scenes/planet/sea/sea_state_fade.gd")
## A river counts from this presence on (RiverNetNative.At): under it, it is still a wet line on the ground.
const RIVER_FROM := 0.1
## A river's mouth: it gives way to the sea once it stands no more than this over it (m).
const MOUTH_M := 0.05
## No river's bed is as far under the sea (m): no use looking for one there.
const DEEPEST_M := 60.0


## The water at a place. [member level]: its mean surface, from the planet's middle (m); [member depth] (m) under it; [member current]
## (m/s) and [member fall] (m a metre, along the ground): planet frame. [member keep]: the share of each wave the depth leaves, empty
## where the sea's waves do not come. [member river]: a river's, not the sea's.
class Place:
	var level := 0.0
	var depth := 0.0
	var current := Vector3.ZERO
	var fall := Vector3.ZERO
	var keep := PlanetWater.NO_WAVES
	var river := false
	var sea: Sea = null


## A stretch of sea as it is now: [member swell] (SeaSwellNative) and [member shore] are what a body asks.
class Sea:
	var swell: RefCounted
	var shore: SeaShore
	var hz := PlanetWater.NO_WAVES
	## What each depth leaves of its waves, as drawn (sea_shore's shore_depth_table).
	var depths := PackedVector4Array()
	## How its waves' motion dies out with the depth (1/m).
	var dies := 0.0
	var drawn: Dictionary = {}
	## Where no client draws it (the server): its state and the one being made (SeaState), the change from one to the other, the moment
	## they are for, and the last tick it was brought up to date.
	var state: SeaState
	var next: SeaState
	var fade: RefCounted
	var slot := -1
	var task := -1
	var tick := -1

	func _init(script: Script) -> void:
		swell = script.new()

	## The waves of the shader's arrays [param u] (SeaWaves.gerstner_uniforms, SeaStateFade.at).
	func show(u: Dictionary) -> void:
		if u.is_empty() or is_same(u, drawn):
			return
		drawn = u
		depths = u.get("shore_depth_table", depths)
		swell.call("Set", u["sea_gw_nf"], u["sea_gw_aq"], u["sea_gw_s1"], u["sea_gw_s2"], int(u["sea_gw_vertex"]))
		hz = swell.call("Frequencies")
		dies = swell.call("Dies")

	## The state asked for is there, at [param now] s: it takes the place of the one before, little by little. The same sea again was
	## not worked out (_tend): the one before stays.
	func turn(now: float) -> void:
		if state == null:
			show(PlanetWater._uniforms(next))
		elif next.same_as(state):
			return
		else:
			fade = SeaStateFade.new(PlanetWater._uniforms(state), PlanetWater._uniforms(next), maxf(now, SeaState.begins(slot)))
		state = next
		shore = state.shore

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE and task >= 0:
			PerfTasks.wait(task, "planet_water")


## What the benches and the tests float things on, where there is no planet (null in the game).
static var bench: PlanetWater = null

## The planet's node: the frame of every place here.
var frame: Node3D
var data: PlanetData
## The sea this machine draws (SeaWaveDriver, a bench), null where none is drawn: each stretch is then kept here (_tend).
var drawn: Sea = null

var _script: Script
var _seas: Dictionary[int, Sea] = {}  # by stretch (SeaState.cell_of)


func _init(at: Node3D, planet_data: PlanetData) -> void:
	frame = at
	data = planet_data
	_script = NativeScript.load_usable(SWELL_PATH, SWELL_METHODS)


## The water of the planet [param node] is on, null where there is none.
static func of(node: Node) -> PlanetWater:
	var planet := Planet.of(node)
	if planet == null:
		return bench
	if not planet.has_meta(&"water"):
		if planet.planet_data == null or not (planet.planet_data.sea_surface or planet.planet_data.has_rivers()):
			return null
		planet.set_meta(&"water", PlanetWater.new(planet, planet.planet_data))
	return planet.get_meta(&"water")


## How far from the planet's middle its sea's mean level is (m).
func sea_radius() -> float:
	return data.radius + data.sea_level() if data != null else float(frame.get_meta(&"sea_m", 0.0))


## The planet's pull at its surface (m/s2).
func weight() -> float:
	return data.surface_gravity if data != null else 9.8


## Tells the sea's surface [param u] (uniform -> value): the foam something left on it (sea_wake.gdshaderinc).
func mark(u: Dictionary) -> void:
	for m: ShaderMaterial in ([data.sea_surface_material(false), data.sea_surface_material(true)] if data != null \
			else [frame.get_meta(&"sea_look")]):
		if m != null:
			for k: StringName in u:
				m.set_shader_parameter(k, u[k])


## The water at the planet-frame point [param at], null where the ground is dry.
func look(at: Vector3) -> Place:
	var dir := at.normalized()
	if data == null:
		return _open_sea(sea_radius(), INF, drawn)
	var sea: Place = null
	if data.sea_surface:
		var under := data.sea_level() - data.sample_height_for_direction(dir)
		if under > 0.0:
			sea = _open_sea(sea_radius(), under, _sea_at(at))
	if not data.has_rivers() or (sea != null and sea.depth > DEEPEST_M):
		return sea
	var r: PackedFloat64Array = data._river_native.At(dir)
	if r.is_empty() or r[5] <= RIVER_FROM or r[0] > r[1] or (sea != null and data.radius + r[2] < sea.level + MOUTH_M):
		return sea
	var place := Place.new()
	place.river = true
	place.level = data.radius + r[2]
	place.depth = r[3]
	place.current = Vector3(r[6], r[7], r[8])
	place.fall = place.current.normalized() * r[4]
	return place


## The waves' clock (s), shared by every machine.
static func now() -> float:
	return Globals.reference_time()


## The waves drawn, as they are now: [param u] (SeaWaves.gerstner_uniforms, SeaStateFade.at), and their [param shore].
func show(u: Dictionary, shore: SeaShore = null) -> void:
	if _script == null:
		return
	if drawn == null:
		drawn = Sea.new(_script)
	drawn.shore = shore
	drawn.show(u)


## Brings [param sea] to this tick, while it goes from one state to another.
static func bring(sea: Sea) -> void:
	var tick := Engine.get_physics_frames()
	if sea == null or sea.fade == null or sea.tick == tick:
		return
	sea.tick = tick
	sea.show(sea.fade.at(now()))
	if sea.fade.done:
		sea.fade = null
		sea.show(_uniforms(sea.state))  # a change keeps only so many waves of the two


func _sea_at(at: Vector3) -> Sea:
	if drawn != null or _script == null:
		return drawn
	var cell := SeaState.cell_of(at)
	if not _seas.has(cell):
		_seas[cell] = Sea.new(_script)
	_tend(_seas[cell], cell)
	return _seas[cell]


## Keeps a stretch no one draws here in the state every client gives it (SeaState, SeaWaveDriver).
func _tend(sea: Sea, cell: int) -> void:
	if sea.task >= 0 and WorkerThreadPool.is_task_completed(sea.task):
		PerfTasks.wait(sea.task, "planet_water")
		sea.task = -1
		sea.turn(now())
	bring(sea)
	var slot := SeaState.slot_of(now())
	var planet := frame as Planet
	if slot == sea.slot or sea.task >= 0 or sea.fade != null or planet == null:
		return
	sea.slot = slot
	var how := SeaWaveDriver.settings_of(data.nova_relief)
	var wind := SeaState.wind_of(planet, cell)
	var before := sea.state
	var next := SeaState.new()
	sea.next = next
	next.wind = wind.length()
	next.dir = wind.normalized()
	next.anchor = SeaWaves.anchor_for(SeaState.middle_of(cell))
	var of := data
	sea.task = PerfTasks.add_task("planet_water", func() -> void:
		next.fetch = SeaState.fetch_of(of, cell, how.fetch)
		if not next.same_as(before):
			next.make(of, how), false, "the sea's waves")


static func _uniforms(state: SeaState) -> Dictionary:
	var u := state.waves.gerstner_uniforms()
	u.merge(state.shore.uniforms())
	u.merge({"sea_wave_hs": state.waves.hs, "sea_whitecap": 0.0, "sea_foam_jacobian": -1.0})
	return u


func _open_sea(level: float, depth: float, sea: Sea) -> Place:
	var place := Place.new()
	place.level = level
	place.depth = depth
	place.sea = sea
	place.keep = _kept(sea, depth)
	return place


## What water [param depth] m deep leaves of each wave of [param sea].
static func _kept(sea: Sea, depth: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if sea == null:
		return out
	out.resize(sea.hz.size())
	out.fill(1.0)
	if sea.shore != null and is_finite(depth):
		var mode := sea.shore.mode
		var broken := SeaShore.read_table(sea.depths, depth, 2 if mode == 2 else 0)
		for i in out.size():
			out[i] = SeaShore.wave_factor(TAU * sea.hz[i], depth, broken, mode)
	return out


## The waves' height over [param place]'s level at the planet-frame point [param at] now (m), and how they move the water there (m/s, planet
## frame): Vector4(height, x, y, z).
func wave_at(place: Place, at: Vector3) -> Vector4:
	if place.sea == null or place.keep.is_empty():
		return Vector4.ZERO
	bring(place.sea)
	return place.sea.swell.call("At", at, now(), place.keep)
