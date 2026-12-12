class_name VillageCrowd
extends Node3D

## CLIENT: draws a village's background crowd as one MultiMesh of capsules, a colour per activity (sleeping dark,
## walking yellow, working blue, at leisure green). It is a measuring body, not the final look: the cost of the
## crowd by number of citizens is what it is for. Each citizen is [CrowdPlan] of (seed, number, hour, places);
## the seed and the size are the village's replicated `crowd_seed` and `crowd_size` (the server states them, see
## CrowdSnapshot), so every client draws the same people and the server can place a body where one stands.
##
## Child of the village (poi_villages.gd): the places are local to it.

## How many citizens are drawn at most, whatever the village's crowd: the number to move to measure the cost.
@export var max_drawn: int = 300
## Length of a day of the crowd's life (s). The hour of the day comes from the shared reference clock, the same on
## every machine; shorter = the crowd lives faster (a test sees a whole day in a few minutes).
@export var day_length_s: float = 1440.0
## How many times a second the citizens are moved. Higher = smoother and dearer.
@export var update_hz: float = 4.0
## Every this many seconds the cost of the crowd is printed (drawn, update time); 0 = never.
@export var log_every_s: float = 5.0

const ACTIVITY_COLORS: Array[Color] = [
	Color(0.25, 0.25, 0.35),
	Color(0.95, 0.8, 0.2),
	Color(0.25, 0.5, 0.95),
	Color(0.3, 0.85, 0.4),
]
## A citizen's body: a capsule this tall and wide (m), its centre this high above the ground it stands on.
const BODY_HEIGHT_M := 1.7
const BODY_RADIUS_M := 0.25

var _snapshot: CrowdSnapshot = null
var _places: Array = []
var _multimesh := MultiMesh.new()
var _instance := MultiMeshInstance3D.new()
var _since_update := 0.0
var _since_log := 0.0
var _last_cost_us := 0


func _ready() -> void:
	# A test tier from the command line's environment, without touching the scene: DS_CROWD_MAX_DRAWN=2000.
	var from_env := OS.get_environment("DS_CROWD_MAX_DRAWN")
	if from_env.is_valid_int() and int(from_env) >= 0:
		max_drawn = int(from_env)
	var mesh := CapsuleMesh.new()
	mesh.height = BODY_HEIGHT_M
	mesh.radius = BODY_RADIUS_M
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	mesh.material = material
	_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_multimesh.use_colors = true
	_multimesh.mesh = mesh
	_instance.multimesh = _multimesh
	_instance.name = "Citizens"
	_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_instance)


## Draw [param snapshot] over [param places]; a size that did not change moves nothing but the citizens.
func show_crowd(snapshot: CrowdSnapshot, places: Array) -> void:
	_snapshot = snapshot
	_places = places
	var count := mini(snapshot.size, max_drawn) if not places.is_empty() else 0
	if _multimesh.instance_count != count:
		_multimesh.instance_count = count
	_update()


## How many citizens are drawn now.
func drawn() -> int:
	return _multimesh.instance_count


func _process(delta: float) -> void:
	if _snapshot == null or _multimesh.instance_count == 0:
		return
	_since_update += delta
	if _since_update >= 1.0 / maxf(update_hz, 0.1):
		_since_update = 0.0
		_update()
	if log_every_s > 0.0:
		_since_log += delta
		if _since_log >= log_every_s:
			_since_log = 0.0
			print("[VillageCrowd] %s: %d drawn of %d, moved in %d us" % [get_parent().name, drawn(), _snapshot.size, _last_cost_us])


## The hour of the village's day (0..24) at the shared reference time.
func hour_now() -> float:
	return fposmod(Globals.reference_time() / maxf(day_length_s, 1.0), 1.0) * 24.0


func _update() -> void:
	var started := Time.get_ticks_usec()
	var hour := hour_now()
	var lift := Vector3(0.0, BODY_HEIGHT_M * 0.5, 0.0)
	for citizen in _multimesh.instance_count:
		var plan := _snapshot.plan(citizen, hour, _places)
		_multimesh.set_instance_transform(citizen, Transform3D(Basis.IDENTITY, (plan["pos"] as Vector3) + lift))
		_multimesh.set_instance_color(citizen, ACTIVITY_COLORS[int(plan["activity"])])
	_last_cost_us = Time.get_ticks_usec() - started
