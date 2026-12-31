class_name ParkedPoses
extends RefCounted

## Where a village's parked trucks stand, worked out on a worker and kept up to date: asked again when the ground under the
## village is known anew. One for who draws them (VillageParking) and one for who gives them their bodies (ParkedBodies):
## the same question on every machine, so the same answer.

## The ground is looked at again this long (s) after the trucks were placed: a little after CrowdGround reads it again (it is
## levelled under the buildings as they come).
const AGAIN_S: Array[float] = [6.0, 31.0]

## The trucks' frames in the village's, a truck's number its index.
var poses: Array[Transform3D] = []
var village_seed := 0
var _scene_path := ""
var _ground: CrowdGround = null
var _places: Array = []
var _routes: CrowdRoutes = null
var _task := -1
var _result: Array = []
var _since := 0.0
var _again := 0


## The trucks' frames in the village of seed [param seed_of] laid out by [param scene_path], on [param ground] (null: flat).
## Any thread, once the layout is read (TrafficLayout.read_now) and BackgroundTruck.data() loaded.
static func of(seed_of: int, scene_path: String, ground: CrowdGround, places: Array, routes: CrowdRoutes) -> Array[Transform3D]:
	var truck := BackgroundTruck.data()
	var under := TrafficGround.over(ground)
	var out: Array[Transform3D] = []
	for spot: Dictionary in TrafficParking.parked(seed_of, TrafficLayout.of(scene_path), truck, places, routes):
		var rear: Vector2 = spot["rear"]
		var way: Vector2 = spot["way"]
		out.append(truck.stand(Vector3(rear.x, 0.0, rear.y), Vector3(way.x, 0.0, way.y), under.height_at))
	return out


## Ask for them (main thread). True when it is a new question; the same one again costs nothing. [param places] and
## [param routes]: the crowd's, from the same layout.
func ask(seed_of: int, scene_path: String, ground: CrowdGround, places: Array, routes: CrowdRoutes) -> bool:
	if village_seed == seed_of and _scene_path == scene_path and _ground == ground:
		return false
	village_seed = seed_of
	_scene_path = scene_path
	_ground = ground
	_places = places
	_routes = routes
	_again = 0
	TrafficLayout.read_now(scene_path)
	BackgroundTruck.data()
	_start()
	return true


## Call each frame while [method is_settled] is false. True when [member poses] was just written.
func poll(delta: float) -> bool:
	_since += delta
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return false
		drop()
		poses = _result[0]
		return true
	if not is_settled() and _since >= AGAIN_S[_again]:
		_again += 1
		_start()
	return false


## Nothing more will move them.
func is_settled() -> bool:
	return _task < 0 and (_ground == null or _again >= AGAIN_S.size())


## Wait for the work under way, if any (its village leaves).
func drop() -> void:
	if _task >= 0:
		PerfTasks.wait(_task, "parked_poses")
		_task = -1


func _start() -> void:
	drop()
	_since = 0.0
	var seed_of := village_seed
	var path := _scene_path
	var ground := _ground
	var places := _places
	var routes := _routes
	var result: Array = []
	_result = result
	_task = PerfTasks.add_task("traffic:parked", func() -> void: result.append(of(seed_of, path, ground, places, routes)),
			false, "ParkedPoses")
