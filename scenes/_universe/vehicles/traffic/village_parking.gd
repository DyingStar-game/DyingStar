class_name VillageParking
extends Node3D

## CLIENT: draws a village's parked background trucks (ParkedPoses). Child of the village (poi_villages.gd). Each is the
## players' truck in one mesh (BackgroundTruck), its paint one of the game's shared materials. Loaded by the loader's
## threads, placed on a worker, then put in one truck a frame; nothing of them changes afterwards but their height, when the
## ground is levelled under the buildings. Past their draw distance they cost nothing.

## The longest one of its frames took so far (us), for the bench.
var worst_us := 0
var _plan := ParkedPoses.new()
var _trucks: Array[Node3D] = []
var _scene: PackedScene = null
var _paints: Array = []


## No fringe of ground on them (TerrainBlend), as the players' trucks have none.
func _init() -> void:
	add_to_group(TerrainBlend.NO_FRINGE_GROUP)


## Every resource the trucks need, the scene last ("": the model's own paint).
static func _wanted() -> PackedStringArray:
	var out := PackedStringArray()
	for entry in TrafficLooks.PAINTS:
		out.append(entry[0])
	out.append(BackgroundTruck.SCENE_PATH)
	return out


## Park the trucks: see ParkedPoses.ask.
func show_trucks(village_seed: int, scene_path: String, ground: CrowdGround, places: Array, routes: CrowdRoutes) -> void:
	if not _plan.ask(village_seed, scene_path, ground, places, routes):
		return
	if _scene == null:
		for path in _wanted():
			if path != "":
				ResourceLoader.load_threaded_request(path)
	set_process(true)


## The trucks drawn.
func trucks() -> Array[Node3D]:
	return _trucks


func _process(delta: float) -> void:
	var started := Time.get_ticks_usec()
	_step(delta)
	worst_us = maxi(worst_us, Time.get_ticks_usec() - started)


func _step(delta: float) -> void:
	if _plan.poll(delta):
		for i in mini(_trucks.size(), _plan.poses.size()):
			_trucks[i].transform = _plan.poses[i]
	if _scene == null:
		_take_resources()
	elif _trucks.size() > _plan.poses.size():
		_trucks.pop_back().queue_free()
	elif _trucks.size() < _plan.poses.size():
		_add(_trucks.size())
	elif _plan.is_settled():
		set_process(false)


func _take_resources() -> void:
	for path in _wanted():
		if path != "" and ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return
	_paints = Array(_wanted()).map(func(path: String) -> Resource: return ResourceLoader.load_threaded_get(path) if path != "" else null)
	_scene = _paints.pop_back()
	if _scene == null:
		push_error("[VillageParking] %s: not loaded, no truck is parked" % BackgroundTruck.SCENE_PATH)
		set_process(false)


func _add(i: int) -> void:
	var truck := _scene.instantiate() as Node3D
	var body := truck.get_node("Body") as MeshInstance3D
	var paint := _paints[TrafficLooks.paint_of(_plan.village_seed, i)] as Material
	if paint != null:
		body.set_surface_override_material(int(body.get_meta(&"paint_surface")), paint)
	PropSerial.fill(truck, TrafficLooks.serial_of(_plan.village_seed, i))
	truck.transform = _plan.poses[i]
	add_child(truck)
	_trucks.append(truck)


func _exit_tree() -> void:
	_plan.drop()
