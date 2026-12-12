class_name VillageCrowd
extends Node3D

## CLIENT: draws a village's background crowd as one MultiMesh of capsules, a colour per activity (sleeping dark,
## walking yellow, working blue, at leisure green). It is a measuring body, not the final look: the cost of the
## crowd by number of citizens is what it is for. Each citizen is [CrowdPlan] of (seed, number, hour, places);
## the seed and the size are the village's replicated `crowd_seed` and `crowd_size` (the server states them, see
## CrowdSnapshot), so every client draws the same people and the server can place a body where one stands.
##
## Child of the village (poi_villages.gd): the places are local to it.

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
var _routes: CrowdRoutes = null
var _multimesh := MultiMesh.new()
var _instance := MultiMeshInstance3D.new()
var _since_update := 0.0
var _since_log := 0.0
var _last_cost_us := 0
var _last_said: String = ""
var _reach_m: float = 1000.0
## Where the citizens were at the last look: their headings come from it.
var _last: PackedVector3Array = PackedVector3Array()


func _ready() -> void:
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


## Draw [param snapshot] over [param places] of the village [param village_name] whose radius is [param radius_m]; a
## size that did not change moves nothing but the citizens. What it is made of is said once, and again when it changes.
func show_crowd(snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes = null, village_name: String = "",
		radius_m: float = 0.0) -> void:
	_snapshot = snapshot
	_places = places
	_routes = routes
	var budget := snapshot.drawn()
	var count := budget if not places.is_empty() else 0
	if _multimesh.instance_count != count:
		_multimesh.instance_count = count
	# The instances move every beat, and the renderer's own bounds of them may lag a frame behind (nothing drawn
	# until it catches up): bound the whole village once, a flat box around its centre.
	var reach := radius_m if radius_m > 0.0 else 1000.0
	_reach_m = reach
	_instance.custom_aabb = AABB(Vector3(-reach, -50.0, -reach), Vector3(2.0 * reach, 150.0, 2.0 * reach))
	_say(village_name, snapshot, budget, count)
	_update()


func _say(village_name: String, snapshot: CrowdSnapshot, budget: int, count: int) -> void:
	var kinds := { "home": 0, "work": 0, "leisure": 0 }
	for place: Dictionary in _places:
		kinds[place["kind"]] += 1
	var streets := _routes.node_count() if _routes != null else 0
	var line := "[VillageCrowd] %s: crowd %d, budget %d, %d drawn, places %s, %d street nodes" % [
			village_name, snapshot.size, budget, count, kinds, streets]
	if line == _last_said:
		return
	_last_said = line
	if _places.is_empty():
		push_warning(line + " -- NO PLACE: nobody is drawn (the village's layout was not read or lists none)")
	else:
		print(line)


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
	return CrowdPlan.hour_at(Globals.reference_time())


## The positions, in this village's frame, of the players (and characters) close enough to be walked into.
func _players_near() -> Array:
	var out: Array = []
	var reach := _reach_m + 30.0
	for node: Node in get_tree().get_nodes_in_group("player"):
		var body := node as Node3D
		if body == null:
			continue
		var local := to_local(body.global_position)
		if local.length() <= reach:
			out.append(local)
	return out


func _update() -> void:
	var started := Time.get_ticks_usec()
	var lift := Vector3(0.0, BODY_HEIGHT_M * 0.5, 0.0)
	var scene := CrowdScene.positions(_snapshot, _places, _routes, hour_now(), _players_near(), _last)
	_last = scene["pos"]
	var pos: PackedVector3Array = scene["pos"]
	var hidden: PackedByteArray = scene["hidden"]
	var activity: PackedInt32Array = scene["activity"]
	for citizen in mini(_multimesh.instance_count, pos.size()):
		# Asleep in their room (where a player may be), or at work inside: not drawn.
		var shown: Basis = Basis.IDENTITY.scaled(Vector3.ZERO) if hidden[citizen] != 0 else Basis.IDENTITY
		_multimesh.set_instance_transform(citizen, Transform3D(shown, pos[citizen] + lift))
		_multimesh.set_instance_color(citizen, ACTIVITY_COLORS[activity[citizen]])
	_last_cost_us = Time.get_ticks_usec() - started
