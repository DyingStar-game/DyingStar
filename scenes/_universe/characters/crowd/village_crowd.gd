class_name VillageCrowd
extends Node3D

## CLIENT: a village's background crowd. Asks the plan where everyone is (CrowdScene, a few times a second) and hands it to
## who draws them: real people close by (CrowdNear), light bodies further (CrowdFar), capsules for those whose body is not
## made yet (CrowdCapsules). All that depends on the number of citizens is worked out on a worker (_look). Each citizen is [CrowdPlan] of
## (seed, number, hour, places);
## the seed and the size are the village's replicated `crowd_seed` and `crowd_size` (the server states them, see
## CrowdSnapshot), so every client draws the same people and the server can place a body where one stands.
##
## Child of the village (poi_villages.gd): the places are local to it.

## How many times a second the citizens are moved. Higher = smoother and dearer.
@export var update_hz: float = 4.0
## Every this many seconds the cost of the crowd is printed (drawn, update time); 0 = never.
@export var log_every_s: float = 5.0

## Planar speed (m/s) above which a citizen walks.
const MOVING_M_S := 0.3
## And above which they run.
const RUNNING_M_S := 2.2
## This far out of the village (m) the crowd is looked at four times less; past HIDDEN_M (a person is under a pixel) it is
## not drawn, nor looked at again until it comes back in sight: a client holds every village within 10 km.
const SLOW_M := 400.0
const HIDDEN_M := 2500.0

## Asked at each look: `() -> CrowdAlert`, the village's alarm (null: none); `() -> Array`, the vehicles around (CrowdAvoid.car).
var alert_now := Callable()
var cars_now := Callable()
## `() -> float`: the time the crowd's day is read at (PoiVillages.crowd_time); the shared time without it.
var time_now := Callable()

const CrowdSound := preload("res://scenes/_universe/characters/crowd/crowd_sound.gd")

var _sound := CrowdSound.new()
var _remarks: Node = preload("res://scenes/_universe/characters/crowd/crowd_remarks.gd").new()
## The players around at the last look (this frame).
var _people: Array = []
## The closest citizens at the last look, [squared distance, citizen].
var _close_by: Array = []
var _snapshot: CrowdSnapshot = null
var _places: Array = []
var _routes: CrowdRoutes = null
var _capsules := CrowdCapsules.new()
var _since_update := 0.0
var _since_asked := 0.0
## Seconds the last looks took to follow each other.
var _interval := 0.25
var _since_log := 0.0
var _last_cost_us := 0
var _last_said: String = ""
var _reach_m: float = 1000.0
## Where the citizens were at the last look: their headings come from it.
var _last: PackedVector3Array = PackedVector3Array()
## The citizens lent to a talking NPC (PoiVillages.crowd_held): not drawn.
var _held := PackedInt32Array()
var _hidden_now := PackedByteArray()
var _activity := PackedInt32Array()
## Who works at the mine (its places' scenes start so), whether they are there now or not.
const MINE_SCENES := "mine_"
const Guards := preload("res://scenes/_universe/characters/crowd/crowd_guards.gd")
var _miners := PackedInt32Array()
var _miners_known := false
var _yaw := PackedFloat32Array()
## When the last look was asked for (s, engine time): the citizens' pace is measured over it.
var _asked_at := 0.0
var _far := CrowdFar.new()
var _near := CrowdNear.new()
## The look of the plan under way on a worker (-1: none), where it leaves its answer, and the citizens it was asked for.
var _task := -1
var _result: Array = []
var _scene_cost_us := 0


## The ground's fringe on the village's walls (TerrainBlend) would dress them too: snow up to the knees, and its values
## written over the colours of skin and hair (the same instance uniform slots). Before it enters the tree.
func _init() -> void:
	add_to_group(TerrainBlend.NO_FRINGE_GROUP)


func _ready() -> void:
	_capsules.name = "Citizens"
	add_child(_capsules)
	_far.name = "Far"
	add_child(_far)
	_near.name = "Near"
	add_child(_near)
	_sound.name = "Sound"
	_sound.is_hers = func(c: int) -> bool: return CrowdLooks.citizen_look(_snapshot.village_seed(), c).is_female()
	add_child(_sound)
	_remarks.name = "Remarks"
	add_child(_remarks)
	_read_settings()
	SettingsManager.render.changed.connect(_read_settings)


## Draw [param snapshot] over [param places] of the village [param village_name] whose radius is [param radius_m]; a
## size that did not change moves nothing but the citizens. What it is made of is said once, and again when it changes.
func show_crowd(snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes = null, village_name: String = "",
		radius_m: float = 0.0) -> void:
	CrowdSeparation.warm()
	_drop_look()
	snapshot.adopt(_snapshot)
	_snapshot = snapshot
	_places = places
	_routes = routes
	var budget := snapshot.drawn()
	var count := budget if not places.is_empty() else 0
	var reach := radius_m if radius_m > 0.0 else 1000.0
	_reach_m = reach
	_capsules.setup(count, reach)
	_far.configure(snapshot.village_seed(), count, reach)
	_miners_known = false
	_say(village_name, snapshot, budget, count)
	_look()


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
	# Said again by the replicated property after a borrow this client showed at once: nothing to draw anew.
	if held == _held:
		return
	_held = held
	if _snapshot != null:
		_drop_look()
		_look()


## The citizen a player looks at (a ray in the world's frame), or -1: citizens have no collision on the client, so they are
## picked by the plan's positions (CrowdPick).
func pick(world_from: Vector3, world_dir: Vector3, max_m: float) -> int:
	if _last.is_empty():
		return -1
	# Among those close by alone: asked at each frame.
	var pos := PackedVector3Array()
	var hidden := PackedByteArray()
	for entry: Array in _close_by:
		pos.append(_last[entry[1]])
		hidden.append(_hidden_now[entry[1]])
	var found := CrowdPick.along(to_local(world_from), (global_basis.inverse() * world_dir).normalized(), max_m, pos, hidden)
	return _close_by[found][1] if found >= 0 else -1


## The number of who holds the place [param citizen] now (CrowdRules.PLACES).
func holder_of(citizen: int) -> int:
	return _far.holders[citizen] if citizen >= 0 and citizen < _far.holders.size() else citizen


## Who is at work inside the mine now: the village does not show them, the mine does (MineCrowd).
func miners() -> PackedInt32Array:
	var out := PackedInt32Array()
	for c in _miners:
		if c < _activity.size() and _activity[c] == CrowdPlan.Activity.WORKING and _hidden_now[c] != 0 and not _held.has(c):
			out.append(c)
	return out


## Whether [param at] (world) is on the village's ground.
func reaches(at: Vector3) -> bool:
	return is_inside_tree() and to_local(at).length() <= _reach_m


func crowd_seed() -> int:
	return _snapshot.village_seed() if _snapshot != null else 0


## How many people the graphics settings give this crowd (full characters).
func people_shown() -> int:
	return _near.pool_size


## Which way [param citizen] faces as drawn here (rad, village frame, 0 = +Z): the server does not work it out.
func yaw_of(citizen: int) -> float:
	return _yaw[citizen] if citizen < _yaw.size() else 0.0


## A body stands for [param citizen] from now on: gone at once, without waiting for the next look nor for the village to say they
## are held. Returns the pose they were in: [clip, at (s)], [] when not drawn close up.
func give_way(citizen: int) -> Array:
	var pose := _near.pose_of(citizen)
	_near.let_go(citizen)
	if not _held.has(citizen):
		var held := _held.duplicate()
		held.append(citizen)
		set_held(held)
	return pose


## How many citizens are drawn now.
func drawn() -> int:
	return _capsules.count()


## The player's graphics settings (Settings > Graphics): how many are drawn, how many of them as full characters.
func _read_settings(_keys: Array = []) -> void:
	_far.most = int(SettingsManager.render.effective("crowd_max"))
	_near.pool_size = int(SettingsManager.render.effective("crowd_people"))


func _exit_tree() -> void:
	_drop_look()


func _process(delta: float) -> void:
	if _snapshot == null or drawn() == 0:
		return
	var away := _away()
	_far.visible = away < HIDDEN_M
	_since_update += delta
	_far.poll_bakes()
	_since_asked += delta
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_take_look()
		# They walk to this look for as long as it took to come: a big crowd is looked at less often, not by jerks.
		_interval = clampf(lerpf(_interval, _since_update, 0.5), 0.1, 2.0)
		_since_update = 0.0
	elif _task < 0 and _since_asked >= _pause(away):
		_look()
	if not _far.visible:
		return
	var progress := _progress()
	_far.slide(progress)
	_near.slide(progress, delta, _people)
	_capsules.slide(progress)
	if log_every_s > 0.0:
		_since_log += delta
		if _since_log >= log_every_s:
			_since_log = 0.0
			print(("[VillageCrowd] %s: %d drawn of %d, planned in %d us off the main thread, "
					+ "moved in %d us (%d/%d looks made), %d puppets (%d shown)") % [
					get_parent().name, drawn(), _snapshot.size, _scene_cost_us, _last_cost_us, _far.ready_count(),
					CrowdLooks.VARIANTS, _near.active_count(), _near.shown_count()])


## How far the camera is out of the village (m, negative inside).
func _away() -> float:
	var camera := get_viewport().get_camera_3d()
	return camera.global_position.distance_to(global_position) - _reach_m if camera != null else 0.0


## Seconds between two looks of a village the camera is [param away] from: longer from afar, where nobody sees a step.
func _pause(away: float) -> float:
	if away >= HIDDEN_M:
		return INF if not _last.is_empty() else 2.0
	return (1.0 if away < SLOW_M else 4.0) / maxf(update_hz, 0.1)


## How far (0..1) the crowd is between the last look of the plan and the next.
func _progress() -> float:
	return clampf(_since_update / _interval, 0.0, 1.0)


func _time() -> float:
	return time_now.call() if time_now.is_valid() else Globals.reference_time()


## The hour of the village's day (0..24): the sun's.
func hour_now() -> float:
	return CrowdPlan.hour_at(_time(), _snapshot.day_s if _snapshot != null else CrowdPlan.DAY_LENGTH_S)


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


## Ask for where everyone is now: worked out on a worker (CrowdScene is pure), taken by _take_look when it is done.
## The main thread only reads the clock and the players.
func _look() -> void:
	var snapshot := _snapshot
	var places := _places
	var routes := _routes
	var hour := hour_now()
	var players := _players_near()
	_people = players
	snapshot.alert = alert_now.call() if alert_now.is_valid() else null
	var cars: Array = cars_now.call() if cars_now.is_valid() else []
	var last := _last
	var held := _held.duplicate()
	var camera := get_viewport().get_camera_3d()
	var viewer := to_local(camera.global_position) if camera != null else Vector3(1e9, 0.0, 1e9)
	snapshot.set_time(_time(), Globals.reference_time())
	var wardrobe := _far.wardrobe()
	var now := Time.get_ticks_usec() / 1e6
	var dt := clampf(now - _asked_at, 0.05, 2.0)
	_asked_at = now
	_since_asked = 0.0
	var yaw := _yaw.duplicate()
	var near_m := _near.keep_radius_m
	var most := maxi(_near.pool_size * 2, 16)
	var miners_known := _miners_known
	var result: Array = []
	_result = result
	_task = PerfTasks.add_task("crowd:look", func() -> void:
		var started := Time.get_ticks_usec()
		var scene := CrowdScene.positions(snapshot, places, routes, hour, players, last, held, [viewer], CrowdScene.APART_M, cars)
		scene["holders"] = snapshot.holders(places, routes)
		if not miners_known:
			scene["miners"] = CrowdStatus.staff_of(snapshot.village_seed(), snapshot.drawn(), places, MINE_SCENES)
			scene["guards"] = Guards.of(snapshot.village_seed(), snapshot.drawn(), places)
		var pos: PackedVector3Array = scene["pos"]
		var hidden: PackedByteArray = scene["hidden"]
		var before := last if last.size() == pos.size() else pos
		scene["before"] = before
		scene["walks"] = _headings(before, pos, scene["dir"], scene["face"], dt, yaw, snapshot.alert != null and not snapshot.alert.out,
				scene["activity"], scene["aim"])
		scene["yaw"] = yaw
		scene["gust"] = snapshot.alert.gust if snapshot.alert != null else 0.0
		var share := dt / CrowdBody.Gestures.FALL_S
		var once: Dictionary = {}
		for c: int in scene["beat"]:
			once[c] = [maxf(scene["beat"][c] - share, 0.0), share]
		scene["once"] = once
		scene["composed"] = CrowdFar.compose(wardrobe, viewer, before, pos, hidden, yaw, scene["walks"], scene["activity"], scene["gust"], once)
		scene["heard"] = CrowdSound.hear(viewer, pos, hidden, scene["walks"], scene["activity"])
		scene["near"] = CrowdNear.candidates(viewer, pos, hidden, near_m, most)
		result.append(scene)
		result.append(Time.get_ticks_usec() - started), false, "CrowdScene")


## The finished look, handed to who draws the citizens.
func _take_look() -> void:
	PerfTasks.wait(_task, "village_crowd")
	_task = -1
	if _result.is_empty():
		return
	var started := Time.get_ticks_usec()
	var scene: Dictionary = _result[0]
	_scene_cost_us = _result[1]
	if scene["holders"] != _far.holders:
		_far.holders = scene["holders"]
		_near.holders = scene["holders"]
	_last = scene["pos"]
	_close_by = scene["near"]
	_sound.listen(scene["heard"])
	_hidden_now = scene["hidden"]
	_activity = scene["activity"]
	if scene.has("miners"):
		_miners = scene["miners"]
		_miners_known = true
		_far.guards = scene["guards"]
		_near.guards = scene["guards"]
	_yaw = scene["yaw"]
	var me := PlayerLocation.local_player()
	var player := to_local(me.global_position) if me != null and is_inside_tree() else Vector3.INF
	var calm: bool = _snapshot.alert == null or _snapshot.alert.out
	var dealing := Guards.checks(_far.guards, scene["near"], _last, scene["walks"], player) if calm else {}
	Guards.face(dealing, _last, _yaw, _activity, scene["walks"], player)
	if _far.all_ready() and _far.visible:  # real people are for whoever may walk up to them
		_near.prepare(_snapshot.village_seed())
	_near.wig_of = _far.wig_of
	_near.update(_snapshot.village_seed(), scene["near"], _last, scene["walks"], _activity, _yaw, _far.variant_of,
			_far.height_of, scene["gust"], scene["once"])
	_far.show_composed(scene["composed"], _near.covered())
	_let_them_remark(scene["near"], dealing)
	_capsules.visible = not _far.all_ready()
	if _capsules.visible:
		_capsules.draw(scene["before"], _last, _hidden_now, scene["activity"],
				func(citizen: int) -> bool: return _far.is_ready(_far.variant_of(citizen)))
	_last_cost_us = Time.get_ticks_usec() - started


## Those close to the player may have a word for them.
func _let_them_remark(near: Array, dealing: Dictionary) -> void:
	var me := PlayerLocation.local_player()
	var village := PropSync.of(get_parent())
	if me == null or village == null:
		return
	var close: Array = []
	for entry: Array in near:
		var body: Node3D = _near.body_of(entry[1])
		if body != null:
			close.append([holder_of(entry[1]), body])
	var number := func(c: int) -> int: return holder_of(c) if c >= 0 else c
	var body_of := func(c: int) -> Node3D: return _near.body_of(c) if c >= 0 else null
	_remarks.orders(dealing, number, body_of, Guards.is_curfew(hour_now(), _snapshot.rules.curfew_hour), str(village.uuid),
			_snapshot.village_seed())
	var siren: bool = _snapshot.alert != null and not _snapshot.alert.out
	_remarks.look(to_local(me.global_position), close, siren, hour_now(), str(village.uuid), _snapshot.village_seed())


## Forget the look under way (what it was asked about has changed, or the village leaves).
func _drop_look() -> void:
	if _task >= 0:
		PerfTasks.wait(_task, "village_crowd")
		_task = -1
	_result = []


## Who walked (1) or ran (2, only when they [param may_run]: jostled in a dense street, one steps aside as fast) since the last
## look ([param dt] s ago), and where each one faces now (written in [param yaw]). The character's
## body looks along its own +Z (player.tscn turns it round; nothing does here).
static func _headings(before: PackedVector3Array, pos: PackedVector3Array, dir: PackedVector3Array,
		face: PackedVector3Array, dt: float, yaw: PackedFloat32Array, may_run := false,
		activity := PackedInt32Array(), aim := PackedVector3Array()) -> PackedByteArray:
	var n := pos.size()
	if yaw.size() != n:
		yaw.resize(n)
		yaw.fill(0.0)
	var walks := PackedByteArray()
	walks.resize(n)
	for c in n:
		if face[c] != Vector3.ZERO:
			yaw[c] = atan2(face[c].x, face[c].z)
			continue
		# On their way: along it, however they are jostled (their displacement made them spin).
		if aim.size() == n and aim[c] != Vector3.ZERO:
			walks[c] = 2 if aim[c].length_squared() > 2.0 else 1
			yaw[c] = atan2(aim[c].x, aim[c].z)
			continue
		if dir[c] == Vector3.ZERO or (may_run and activity.size() == n and activity[c] >= CrowdPlan.Activity.ALARMED):
			continue
		var length := Vector2(pos[c].x - before[c].x, pos[c].z - before[c].z).length()
		if length > MOVING_M_S * dt and length < CrowdScene.JUMP_M:
			walks[c] = 2 if may_run and length > RUNNING_M_S * dt else 1
			yaw[c] = atan2(dir[c].x, dir[c].z)
	return walks
