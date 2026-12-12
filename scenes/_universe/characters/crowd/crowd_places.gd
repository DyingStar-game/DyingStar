class_name CrowdPlaces
extends RefCounted

## The places of a village the background crowd walks between (CrowdPlan: `{ "kind": home | work | leisure, "pos" }`),
## read from the village's LAYOUT scene -- the file the server and every client already hold (the village's
## `spawn_scene` property, replicated), not from what happens to be streamed in. So every machine lists the same
## places in the same order, which [CrowdPlan] needs: a citizen's home is "the n-th home", and two lists in two
## orders would send the same citizen to two houses.
##
## What counts as what is by the scene of the prop the layout places (its file's name), and for the few props that
## have a type of their own, by that type. Not by type alone: a garage, a mine's portal and the teleporter are all
## a `simple_building` there, and a dispenser inherits its type. A scene that is none of these (a lamppost, a crate)
## is scenery. The positions are local to the village (its layout's frame).

## The scenes (file name without extension) by what the crowd does there.
const HOME_SCENES: PackedStringArray = ["spawn_building"]
const WORK_SCENES: PackedStringArray = [
	"cargo_depot", "garage", "mine_portal", "mine_site", "mine_administration", "mine_maintenance", "changing_rooms",
]
const LEISURE_SCENES: PackedStringArray = ["food_dispenser", "teleporter"]
## The types of networked props that say it by themselves.
const HOME_TYPES: PackedStringArray = ["spawnbuilding"]
const WORK_TYPES: PackedStringArray = ["cargo_depot", "mine"]
const LEISURE_TYPES: PackedStringArray = []

## The layout reader whose spawn rules decide which items count (top_items), as LayoutFootprint reads it.
const PoiVillagesScript := preload("res://scenes/_universe/structures/urban/poi_villages.gd")

## Layout path -> its streets, read once.
static var _routes_cache: Dictionary = {}

## Layout path -> its places, read once: a layout is not read again for each village that uses it.
static var _cache: Dictionary = {}


## "home", "work", "leisure", or "" for a prop that is scenery: by its scene first, then by its type.
static func kind_of(type_name: String, scene_path: String = "") -> String:
	var scene := scene_path.get_file().get_basename()
	for entry: Array in [[HOME_SCENES, HOME_TYPES, CrowdPlan.KIND_HOME], [WORK_SCENES, WORK_TYPES, CrowdPlan.KIND_WORK],
			[LEISURE_SCENES, LEISURE_TYPES, CrowdPlan.KIND_LEISURE]]:
		if (scene != "" and (entry[0] as PackedStringArray).has(scene)) or (entry[1] as PackedStringArray).has(type_name):
			return str(entry[2])
	return ""


## The places of [param items] (`{ "key": String, "type": String, "pos": Vector3 }`, as the layout lists them):
## scenery left out, and the rest in the order of their key, whatever order they came in. Pure.
static func from_items(items: Array) -> Array:
	var kept: Array = []
	for item: Dictionary in items:
		var kind := kind_of(str(item.get("type", "")), str(item.get("scene", "")))
		if kind != "":
			kept.append({ "key": str(item.get("key", "")), "kind": kind, "pos": item.get("pos", Vector3.ZERO) })
	kept.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["key"]) < str(b["key"]))
	return kept.map(func(p: Dictionary) -> Dictionary: return { "kind": p["kind"], "pos": p["pos"] })


## The places of the layout at [param scene_path] (a village's `spawn_scene`, the `res://` prefix optional); an
## empty list when it cannot be loaded. Read once per path.
static func of_scene(scene_path: String) -> Array:
	var path := scene_path if scene_path.begins_with("res://") else "res://" + scene_path
	if _cache.has(path):
		return _cache[path]
	var packed := load(path) as PackedScene if ResourceLoader.exists(path) else null
	if packed == null:
		return []
	var layout: Node = packed.instantiate()
	var items: Array = []
	for item: Node in PoiVillagesScript.top_items(layout):
		var frame: Transform3D = LayoutLine.frame_in(item, layout)
		items.append({ "key": str(item.name), "type": PropSync.of(item).type_name, "scene": item.scene_file_path, "pos": frame.origin })
	layout.free()
	_cache[path] = from_items(items)
	return _cache[path]


## The streets of the layout at [param scene_path] (its roads, LayoutRoads), for the crowd to walk along; read once per
## path. Without roads (or a layout that cannot be read) it has none, and the crowd walks straight.
static func routes_of_scene(scene_path: String) -> CrowdRoutes:
	var path := scene_path if scene_path.begins_with("res://") else "res://" + scene_path
	if not _routes_cache.has(path):
		_routes_cache[path] = CrowdRoutes.from_roads(LayoutRoads.of(path))
	return _routes_cache[path]
