extends RefCounted
## SERVER: a trunk the great cyclone has thrown down stops nobody any more (Cyclone). The forest draws it down by the same number, the
## wind its tree stands up to (foliage_cull.glsl, blown): nothing about it is sent, nor kept.
##
## A chunk's trunks are put down as they are laid ([method lay_down], on the worker that lays them); then every so often each body is
## held against the strongest wind its place has had ([method pump]): which trunks fell is worked out on a worker, and one piece of a
## body is changed a physics step. Loaded by path: no class_name.

const Rocks := preload("res://scenes/planet/nova/nova_rock_collision.gd")
const Scars := preload("res://scenes/planet/nova/nova_scars.gd")

## How often the bodies are looked at again (ms), and by how much the wind must have risen there since (m/s).
const EVERY_MS := 10000
const RISE_M_S := 0.02
## The strongest wind a body's trunks have been held against, as its meta (m/s).
const HELD := &"blown_top"

var _next_ms := 0
var _bodies: Array = []  # still to look at this time round
var _change: Array = []  # [a piece, which of its trunks are down, where its frame stands]


## Puts down the trunks of [param body] (NovaRockCollision.make_body's, not in the tree) that have fallen already at [param now], the shared
## clock's time (ClimateWeather.now, which only the main thread can read). Any thread.
static func lay_down(body: StaticBody3D, planet: Planet, now: float) -> void:
	var trial := _trial(body, planet, now)
	if trial.is_empty():
		return
	for piece: Array in Rocks.pieces_of(body):
		_put(piece[0], down(piece[0].get_meta(&"holds"), piece[2], trial), piece[1])


## Which trunks are down, 1 each: [param holds] the wind each stands up to (m/s), [param feet] where they stand in their body's frame.
## [param trial]: WaterWeather.trial_at, asked where that frame stands. Pure, any thread.
static func down(holds: PackedFloat32Array, feet: PackedVector3Array, trial: Dictionary) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(holds.size())
	var top: float = trial.get("top", 0.0)
	var slope: Vector3 = trial.get("slope", Vector3.ZERO)
	for i in holds.size():
		out[i] = int(top + slope.dot(feet[i]) > holds[i])
	return out


## A little of the work, once a physics step, on the bodies under [param root]. Main thread.
func pump(planet: Planet, root: Node) -> void:
	if not _change.is_empty():
		var one: Array = _change.pop_front()
		if is_instance_valid(one[0]):
			_put(one[0], one[1], one[2])
		return
	if not _bodies.is_empty():
		var body: Variant = _bodies.pop_back()
		if is_instance_valid(body) and (body as Node).is_in_group(Rocks.GROUP):
			_look(body, planet)
		return
	if Time.get_ticks_msec() < _next_ms or planet == null or not planet.current_weather_source() is WaterWeather:
		return
	_next_ms = Time.get_ticks_msec() + EVERY_MS
	_bodies = root.get_children().filter(func(n: Node) -> bool: return n.is_in_group(Rocks.GROUP))


func _look(body: StaticBody3D, planet: Planet) -> void:
	var before: float = body.get_meta(HELD, 0.0)
	var trial := _trial(body, planet, ClimateWeather.now())
	if absf(float(trial.get("top", 0.0)) - before) < RISE_M_S:
		body.set_meta(HELD, before)
		return
	var pieces := Rocks.pieces_of(body).map(func(p: Array) -> Array: return [p[0], p[1], p[2], p[0].get_meta(&"holds")])
	var out := _change
	WorkerThreadPool.add_task(func() -> void:
		for piece: Array in pieces:
			out.append.call_deferred([piece[0], down(piece[3], piece[2], trial), piece[1]]))


static func _trial(body: StaticBody3D, planet: Planet, now: float) -> Dictionary:
	var weather := planet.current_weather_source() as WaterWeather if planet != null else null
	if body == null or weather == null:
		return {}
	var trial := weather.trial_at(planet, body.position.normalized(), now)
	body.set_meta(HELD, float(trial.get("top", 0.0)))
	return trial


static func _put(piece: StaticBody3D, fallen: PackedByteArray, origin: Vector3) -> void:
	if fallen == piece.get_meta(Rocks.BLOWN, PackedByteArray()) or (not fallen.has(1) and not piece.has_meta(Rocks.BLOWN)):
		return
	piece.set_meta(Rocks.BLOWN, fallen)
	Rocks.set_felled(piece, Rocks.felled(piece.get_meta(&"feet"), origin, Scars.near("", origin, Rocks.FELL_M)))
