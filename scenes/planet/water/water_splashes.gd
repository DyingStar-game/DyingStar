class_name WaterSplashes
extends Node3D
## What bodies throw up as they go in the water, out of it, or fast along it: one spray for all those near the eye, on the planet, moved
## along with it when nothing is in the air. Only where someone looks (of: null on a server).

const MOST := 6000
const LIFE_S := 1.8
const REACH_M := 150.0
## Seconds of rest after which it is not even asked for.
const REST_S := LIFE_S + 0.5

var _spray: WaterSpray
var _day := DayLight.new()
var _rng := RandomNumberGenerator.new()
var _left_s := 0.0
var _weight := 9.8


## That of the planet [param node] is on, null where none is drawn.
static func of(node: Node3D) -> WaterSplashes:
	var water := PlanetWater.of(node)
	if water == null or DisplayServer.get_name() == "headless":
		return null
	if not water.frame.has_meta(&"splashes"):
		var it := WaterSplashes.new()
		it.name = "WaterSplashes"
		it._weight = water.weight()
		it._spray = WaterSpray.make(MOST, LIFE_S, AABB(Vector3.ONE * -REACH_M, Vector3.ONE * 2.0 * REACH_M))
		it._spray.look.set_shader_parameter(&"opacity", 0.7)  # thinner than what a ship throws up
		it.add_child(it._spray)
		it.visible = false
		water.frame.add_child(it)
		water.frame.set_meta(&"splashes", it)
	return water.frame.get_meta(&"splashes")


func _process(delta: float) -> void:
	_left_s -= delta
	if _left_s <= 0.0:
		visible = false
		set_process(false)
		return
	_light()


func _light() -> void:
	var up := global_basis.y.normalized()
	_day.read(self, up)
	_spray.light(_day, up)


## [param n] drops and sheets from the waterline of something [param wide] by [param long] m whose middle is at [param at], that meets the
## water at [param speed] (both in the planet's frame) and heads along [param ahead]; [param up] the planet's there.
func strike(at: Vector3, speed: Vector3, ahead: Vector3, wide: float, long: float, up: Vector3, n: int) -> void:
	if not visible or (_left_s < 0.4 and position.distance_to(at) > REACH_M * 0.4):
		var east: Vector3 = Planet.local_axes(up)[0]
		transform = Transform3D(Basis(east, up, east.cross(up)), at)
		_spray.fly_in(basis.inverse() * (get_parent() as Node3D).global_basis.inverse() * CloudSky.wind * 0.5, _weight)
		visible = true
		set_process(true)
		_light()
	_left_s = REST_S
	var to := transform.affine_inverse()
	var from := to * at
	if from.length() > REACH_M:
		return
	var moves := to.basis * speed
	var on := (to.basis * ahead * Vector3.ONE)
	on.y = 0.0
	on = on.normalized() if on.length() > 1e-3 else Vector3.FORWARD
	var right := on.cross(Vector3.UP)
	var falls := maxf(-moves.y, 0.0)
	var level := Vector3(moves.x, 0.0, moves.z)
	var fast := level.length()
	var size := clampf(0.06 + 0.22 * wide, 0.1, 0.9)
	for i in n:
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		var whole := _rng.randf() < 0.3
		var place := from + right * side * wide * 0.5 * _rng.randf_range(0.6, 1.05) + on * long * _rng.randf_range(-0.5, 0.5)
		var k := pow(_rng.randf(), 1.4)
		var thrown := (0.55 * falls + 0.32 * fast) * lerpf(0.3, 1.0 if whole else 1.4, k)
		var way := right * side * _rng.randf_range(0.15, 0.9) + on * _rng.randf_range(-0.35, 0.35) + Vector3.UP * _rng.randf_range(0.4, 1.2)
		_spray.throw(place, way * thrown + level * _rng.randf_range(0.0, 0.45),
				size * (_rng.randf_range(0.7, 1.3) if whole else _rng.randf_range(0.6, 1.5)), whole,
				_rng.randf_range(0.9, 1.05))
