class_name CrowdPlaces
extends RefCounted

## The places of a village the background crowd walks between (CrowdPlan: `{ "kind": home | work | leisure, "pos" }`),
## read from the village's LAYOUT scene -- the file the server and every client already hold (the village's
## `spawn_scene` property, replicated), not from what happens to be streamed in. So every machine lists the same
## places in the same order, which [CrowdPlan] needs: a citizen's home is "the n-th home", and two lists in two
## orders would send the same citizen to two houses.
##
## What counts as what is by the type of the networked prop the layout places: a spawnbuilding houses people, a
## depot, a mine or a garage is where they work, a dispenser or the teleporter is where they gather. A type that is
## none of these (a lamppost, a crate) is scenery. The positions are local to the village (its layout's frame).

## The layout reader whose spawn rules decide which items count (top_items), as LayoutFootprint reads it.
const PoiVillagesScript := preload("res://scenes/_universe/structures/urban/poi_villages.gd")

## Types of networked props (their PropSync type_name) by what the crowd does there.
const HOME_TYPES: PackedStringArray = ["spawnbuilding"]
const WORK_TYPES: PackedStringArray = ["cargo_depot", "mining_depot", "mine_portal", "mine_site", "garage"]
const LEISURE_TYPES: PackedStringArray = ["food_dispenser", "teleporter"]

## Layout path -> its places, read once: a layout is not read again for each village that uses it.
static var _cache: Dictionary = {}


## "home", "work", "leisure", or "" for a type that is scenery.
static func kind_of(type_name: String) -> String:
	if HOME_TYPES.has(type_name):
		return CrowdPlan.KIND_HOME
	if WORK_TYPES.has(type_name):
		return CrowdPlan.KIND_WORK
	if LEISURE_TYPES.has(type_name):
		return CrowdPlan.KIND_LEISURE
	return ""


## The places of [param items] (`{ "key": String, "type": String, "pos": Vector3 }`, as the layout lists them):
## scenery left out, and the rest in the order of their key, whatever order they came in. Pure.
static func from_items(items: Array) -> Array:
	var kept: Array = []
	for item: Dictionary in items:
		var kind := kind_of(str(item.get("type", "")))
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
		items.append({ "key": str(item.name), "type": PropSync.of(item).type_name, "pos": frame.origin })
	layout.free()
	_cache[path] = from_items(items)
	return _cache[path]
