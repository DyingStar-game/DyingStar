class_name TrafficLayout
extends RefCounted

## What the background vehicles need of a village, read from its layout's file (the one the server and every client hold):
## its roads, the walls a truck would touch, and the garages trucks are parked by. The nodes are read when the layout is
## instantiated for the terrain (LayoutData, which calls keep), so it is not instantiated once more; the rest is worked
## out by of(), which any thread may call.

## The scenes (file name without extension) trucks are parked beside.
const GARAGE_SCENES: PackedStringArray = ["garage"]

const PoiVillagesScript := preload("res://scenes/_universe/structures/urban/poi_villages.gd")

var roads: Array = []
var walls := TrafficWalls.new()
## `{ "key": String, "frame": Transform3D, "box": Rect2 }` in the order of their key: the frame of the garage in the layout
## (its doors look along +X) and what its walls take up in it.
var garages: Array = []

static var _read: Dictionary = {}  # path -> [roads, shapes, garages], what the nodes said
static var _made: Dictionary = {}  # path -> TrafficLayout
static var _lock := Mutex.new()


static func _path_of(scene_path: String) -> String:
	return scene_path if scene_path.begins_with("res://") else "res://" + scene_path


## Main thread: remember what [param layout], instantiated from [param scene_path], says. Its nodes are not kept.
static func keep(scene_path: String, layout: Node, its_roads: Array) -> void:
	var items: Array = PoiVillagesScript.top_items(layout)
	var found: Array = []
	for item: Node in items:
		if GARAGE_SCENES.has(item.scene_file_path.get_file().get_basename()):
			found.append({ "key": str(item.name), "frame": LayoutLine.frame_in(item, layout), "box": _box_of(item) })
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["key"] < b["key"])
	_lock.lock()
	_read[_path_of(scene_path)] = [its_roads, TrafficWalls.shapes_of(items, layout), found]
	_lock.unlock()


## Whether [method of] can answer without instantiating the layout: then it may be called from any thread.
static func is_read(scene_path: String) -> bool:
	_lock.lock()
	var known := _read.has(_path_of(scene_path)) or _made.has(_path_of(scene_path))
	_lock.unlock()
	return known


## Main thread: make sure [method of] can answer. Nothing to do for a village whose ground is known, which LayoutData read.
static func read_now(scene_path: String) -> void:
	var path := _path_of(scene_path)
	if is_read(path):
		return
	var its_roads := LayoutRoads.of(path)
	if is_read(path):
		return
	# LayoutData did not keep it: the switch is off (a test, a bench).
	var packed := load(path) as PackedScene if ResourceLoader.exists(path) else null
	if packed != null:
		var layout := packed.instantiate()
		keep(path, layout, its_roads)
		layout.free()


## What the layout at [param scene_path] gives, made once: nothing for one that was not read ([method read_now]). Any thread.
static func of(scene_path: String) -> TrafficLayout:
	var path := _path_of(scene_path)
	_lock.lock()
	var made: TrafficLayout = _made.get(path)
	var read: Array = _read.get(path, [])
	_lock.unlock()
	if made != null or read.is_empty():
		return made if made != null else TrafficLayout.new()
	# Out of the lock: the walls of a village take a while, and the main thread may ask is_read meanwhile.
	made = TrafficLayout.new()
	made.roads = read[0]
	made.walls = TrafficWalls.of_shapes(read[1])
	made.garages = read[2]
	_lock.lock()
	made = _made.get_or_add(path, made)
	_lock.unlock()
	return made


## What the walls of [param item] take up (x, z) in its own frame.
static func _box_of(item: Node) -> Rect2:
	var out := Rect2()
	var first := true
	for entry: Array in TrafficWalls.shapes_of([item], item):
		if entry[0] is ConcavePolygonShape3D:
			continue
		for p: Vector3 in (entry[1] as Transform3D) * TrafficWalls.points_of(entry[0]):
			if first:
				out = Rect2(p.x, p.z, 0.0, 0.0)
				first = false
			else:
				out = out.expand(Vector2(p.x, p.z))
	return out
