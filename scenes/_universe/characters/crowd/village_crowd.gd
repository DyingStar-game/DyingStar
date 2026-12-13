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
## How many times a second the far bodies (CrowdFar) are slid between two looks of the plan: they are moved by the CPU.
@export var far_hz: float = 15.0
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
## A citizen who moved farther than this between two looks (m) did not walk it (a new hour, a reset): shown there at once.
const JUMP_M := 4.0

## Smoothing, on the graphics card: each instance is drawn at where it was at the previous look and its custom data
## holds the way to where it is now; `progress` (0..1, set once per frame) slides it along. The crowd is therefore
## shown one beat late (0.25 s at 4 Hz) but moves every frame with no CPU cost per citizen.
const SHADER_CODE := """
shader_type spatial;
render_mode cull_back;
uniform float progress = 1.0;
void vertex() {
	VERTEX += INSTANCE_CUSTOM.xyz * progress;
}
void fragment() {
	ALBEDO = COLOR.rgb;
}
"""

var _snapshot: CrowdSnapshot = null
var _places: Array = []
var _routes: CrowdRoutes = null
var _multimesh := MultiMesh.new()
var _instance := MultiMeshInstance3D.new()
var _material := ShaderMaterial.new()
var _since_update := 0.0
var _since_log := 0.0
var _last_cost_us := 0
var _last_said: String = ""
var _reach_m: float = 1000.0
## Where the citizens were at the last look: their headings come from it.
var _last: PackedVector3Array = PackedVector3Array()
## The citizens lent to a talking NPC (PoiVillages.crowd_held): not drawn.
var _held := PackedInt32Array()
var _hidden_now := PackedByteArray()
var _before: PackedVector3Array = PackedVector3Array()
var _yaw := PackedFloat32Array()
var _far := CrowdFar.new()
var _near := CrowdNear.new()
var _since_far := 0.0
var _since_look_s := 1.0
var _far_cost_us := 0


func _ready() -> void:
	var mesh := CapsuleMesh.new()
	mesh.height = BODY_HEIGHT_M
	mesh.radius = BODY_RADIUS_M
	var shader := Shader.new()
	shader.code = SHADER_CODE
	_material.shader = shader
	mesh.material = _material
	_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_multimesh.use_colors = true
	_multimesh.use_custom_data = true
	_multimesh.mesh = mesh
	_instance.multimesh = _multimesh
	_instance.name = "Citizens"
	_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_instance)
	_far.name = "Far"
	add_child(_far)
	_near.name = "Near"
	add_child(_near)


## Draw [param snapshot] over [param places] of the village [param village_name] whose radius is [param radius_m]; a
## size that did not change moves nothing but the citizens. What it is made of is said once, and again when it changes.
func show_crowd(snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes = null, village_name: String = "",
		radius_m: float = 0.0) -> void:
	_snapshot = snapshot
	var village := get_parent()
	if village != null and village.has_method(&"crowd_day_length_s"):
		_snapshot.day_s = float(village.call(&"crowd_day_length_s"))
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
	_far.configure(snapshot.village_seed(), count, reach)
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


## The citizens lent to a talking NPC: they are not drawn while it is them (CrowdBorrows).
func set_held(held: PackedInt32Array) -> void:
	_held = held
	if _snapshot != null:
		_update()


## The citizen a player looks at (a ray in the world's frame), or -1: citizens have no collision on the client, so they are
## picked by the plan's positions (CrowdPick).
func pick(world_from: Vector3, world_dir: Vector3, max_m: float) -> int:
	if _last.is_empty():
		return -1
	return CrowdPick.along(to_local(world_from), (global_basis.inverse() * world_dir).normalized(), max_m, _last, _hidden_now)


## How many citizens are drawn now.
func drawn() -> int:
	return _multimesh.instance_count


func _process(delta: float) -> void:
	if _snapshot == null or _multimesh.instance_count == 0:
		return
	_since_update += delta
	_since_look_s += delta
	_far.poll_bakes()
	_near.glide(delta)
	_since_far += delta
	if _since_far >= 1.0 / maxf(far_hz, 1.0):
		_since_far = 0.0
		var started := Time.get_ticks_usec()
		_far.place(clampf(_since_update * maxf(update_hz, 0.1), 0.0, 1.0))
		_far_cost_us = Time.get_ticks_usec() - started
	if _since_update >= 1.0 / maxf(update_hz, 0.1):
		_since_update = 0.0
		_update()
	_material.set_shader_parameter("progress", clampf(_since_update * maxf(update_hz, 0.1), 0.0, 1.0))
	if log_every_s > 0.0:
		_since_log += delta
		if _since_log >= log_every_s:
			_since_log = 0.0
			print("[VillageCrowd] %s: %d drawn of %d, moved in %d us, far %d us (%d/%d looks baked), %d puppets (%d shown)" % [
					get_parent().name, drawn(), _snapshot.size, _last_cost_us, _far_cost_us, _far.ready_count(),
					CrowdLooks.VARIANTS, _near.active_count(), _near.shown_count()])


## The hour of the village's day (0..24) at the shared reference time.
func hour_now() -> float:
	return CrowdPlan.hour_at(Globals.reference_time(), _snapshot.day_s if _snapshot != null else CrowdPlan.DAY_LENGTH_S)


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


## The real bodies: heading and speed of each citizen, the puppets of the nearest, the far copies of the others.
func _tiers(before: PackedVector3Array, pos: PackedVector3Array, hidden: PackedByteArray) -> void:
	var n := pos.size()
	var dt := maxf(_since_look_s, 0.05)
	_since_look_s = 0.0
	if _yaw.size() != n:
		_yaw.resize(n)
		_yaw.fill(0.0)
	var speed := PackedFloat32Array()
	speed.resize(n)
	for c in n:
		if c < before.size():
			var way := Vector3(pos[c].x - before[c].x, 0.0, pos[c].z - before[c].z)
			var length := way.length()
			if length > CrowdScene.STILL_M and length < JUMP_M:
				_yaw[c] = atan2(-way.x, -way.z)
				speed[c] = length / dt
	var camera := get_viewport().get_camera_3d()
	var viewer := to_local(camera.global_position) if camera != null else Vector3(1e9, 0.0, 1e9)
	_near.update(_snapshot.village_seed(), viewer, pos, hidden, speed, _yaw, _far.variant_of, _far.height_of)
	_far.retarget(before if before.size() == n else pos, pos, hidden, _near.covered(), _yaw)
	_since_far = 1.0  # place at once


func _update() -> void:
	var started := Time.get_ticks_usec()
	var lift := Vector3(0.0, BODY_HEIGHT_M * 0.5, 0.0)
	var scene := CrowdScene.positions(_snapshot, _places, _routes, hour_now(), _players_near(), _last, _held)
	var before: PackedVector3Array = _last
	_last = scene["pos"]
	var pos: PackedVector3Array = scene["pos"]
	var hidden: PackedByteArray = scene["hidden"]
	var activity: PackedInt32Array = scene["activity"]
	_hidden_now = hidden
	_tiers(before, pos, hidden)
	for citizen in mini(_multimesh.instance_count, pos.size()):
		# Asleep in their room (where a player may be), or at work inside: not drawn.
		# Not drawn as a capsule when asleep or inside, nor once a real body stands for them (far or near).
		var by_body: bool = _far.is_ready(_far.variant_of(citizen))
		var shown: Basis = Basis.IDENTITY.scaled(Vector3.ZERO) if (hidden[citizen] != 0 or by_body) else Basis.IDENTITY
		# Drawn at the previous look, slid to this one by the shader; no slide from nowhere, nor over a jump.
		var from: Vector3 = before[citizen] if citizen < before.size() else pos[citizen]
		var way := pos[citizen] - from
		if hidden[citizen] != 0 or way.length() > JUMP_M:
			from = pos[citizen]
			way = Vector3.ZERO
		_multimesh.set_instance_transform(citizen, Transform3D(shown, from + lift))
		_multimesh.set_instance_custom_data(citizen, Color(way.x, way.y, way.z, 0.0))
		_multimesh.set_instance_color(citizen, ACTIVITY_COLORS[activity[citizen]])
	_last_cost_us = Time.get_ticks_usec() - started
