class_name SeaSpray
extends Node3D
## What a strong wind tears off the breaking crests round the eye. The graphics card alone knows where they break (SeaSheet's pictures): it
## is it that starts each piece there (sea_spray_process.gdshader). In the frame of a place on the sea, X downwind, moved along with the
## eye.

const PROCESS := preload("res://scenes/planet/sea/sea_spray_process.gdshader")
## Pieces at once per quality, how long one lives, how far from the eye they are born.
const MOST: Array[int] = [4000, 9000, 16000]
const LIFE_S := 2.0
const REACH_M := 110.0
## The winds (m/s at 10 m) that tear the first drops and that tear all they can; how much of it blows between the waves.
const WINDS_MS := Vector2(9.0, 24.0)
const LOW_WIND := 0.65
## Seen from higher than this (m) they are less than a pixel.
const HIGHEST_M := 90.0
## The frame follows the eye by such steps (m).
const STEP_M := 24.0

var _spray: WaterSpray
var _process: ShaderMaterial
var _day := DayLight.new()


func _init(quality: int) -> void:
	name = "SeaSpray"
	visible = false
	var reach := Vector3(REACH_M + 60.0, 40.0, REACH_M + 60.0)
	_spray = WaterSpray.make(MOST[quality], LIFE_S, AABB(-reach, 2.0 * reach), PROCESS)
	_spray.look.set_shader_parameter(&"opacity", 0.42)
	_process = _spray.process_material
	add_child(_spray)


func _exit_tree() -> void:
	_let_go()


## Goes for good, the pictures let go of at once: they are about to be freed.
func close() -> void:
	_let_go()
	queue_free()


func _let_go() -> void:
	visible = false
	_spray.emitting = false
	_process.set_shader_parameter(&"foams", null)


## One frame: the eye [param altitude] m over the place [param at] of the sea (planet's frame), the wind [param speed] m/s along
## [param downwind], [param sheet] and what it [param told] the materials, the [param gravity] there.
func follow(at: Vector3, altitude: float, downwind: Vector3, speed: float, sheet: SeaSheet, told: Dictionary, gravity: float) -> void:
	var force := clampf(inverse_lerp(WINDS_MS.x, WINDS_MS.y, speed), 0.0, 1.0)
	var shown := force > 0.0 and altitude < HIGHEST_M and sheet.ready
	if not shown:
		visible = false
		_spray.emitting = false
		return
	var moved := Vector3.ZERO
	if not visible or position.distance_to(at) > STEP_M:
		var up := at.normalized()
		var x := (downwind - up * downwind.dot(up)).normalized()
		var was := transform
		transform = Transform3D(Basis(x, up, x.cross(up)), at)
		moved = basis.inverse() * (at - was.origin)
		if not visible or moved.length() > REACH_M:
			moved = Vector3.ZERO
			_spray.restart()
	visible = true
	_spray.emitting = true
	_spray.amount_ratio = lerpf(0.15, 1.0, force)
	var e1: Vector3 = told["sea_sheet_e1"]
	var e2: Vector3 = told["sea_sheet_e2"]
	var away := position - (told["sea_sheet_at"] as Vector3)
	for i in 3:
		away[i] = fposmod(away[i] + 0.5 * SeaWaves.WRAP, SeaWaves.WRAP) - 0.5 * SeaWaves.WRAP
	var said := {"foams": sheet.foams, "levels": told["sea_sheet_level"], "from": Vector2(away.dot(e1), away.dot(e2)),
			"turn": Vector4(basis.x.dot(e1), basis.x.dot(e2), basis.z.dot(e1), basis.z.dot(e2)), "reach": REACH_M,
			"curve": 0.5 / position.length(), "wind": basis.inverse() * downwind * speed * LOW_WIND, "force": force, "gravity": gravity,
			"moved": moved}
	for k: String in said:
		_process.set_shader_parameter(k, said[k])
	var up_there := global_basis.y.normalized()
	_day.read(self, up_there)
	_spray.light(_day, up_there)
