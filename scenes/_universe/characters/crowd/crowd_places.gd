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
const HOME_SCENES: PackedStringArray = ["dormitory"]
## Where players live (their hab's apartments are theirs): the crowd lives there only when a village has no dormitory.
const HOME_FALLBACK_SCENES: PackedStringArray = ["spawn_building"]
const WORK_SCENES: PackedStringArray = [
	"cargo_depot", "garage", "mine_portal", "mine_site", "mine_administration", "mine_maintenance", "changing_rooms",
	"guard_post", "security_fire_station", "infirmary", "canteen", "bar", "retail_shop", "school", "municipal_services", "town_hall",
	"geology_department",
]
const LEISURE_SCENES: PackedStringArray = ["food_dispenser", "teleporter"]
## The types of networked props that say it by themselves.
const HOME_FALLBACK_TYPES: PackedStringArray = ["spawnbuilding"]
const HOME_TYPES: PackedStringArray = []
const WORK_TYPES: PackedStringArray = ["cargo_depot", "mine"]
const LEISURE_TYPES: PackedStringArray = []

## The layout reader whose spawn rules decide which items count (top_items), as LayoutFootprint reads it.
const PoiVillagesScript := preload("res://scenes/_universe/structures/urban/poi_villages.gd")

## How far (m) out of its door the front of a room is: where a citizen steps out onto the walkway or the ground.
const ROOM_FRONT_M := 1.2

## The scenes whose rooms are behind named doors: the names of the door nodes in the scene, and which way is out (in the
## scene's own frame). A dormitory is two wings with a door each at the end; the citizen is put just inside it, so they
## come out of and go back into the door, the whole wing behind it being a blockout nobody sees.
const DOOR_SCENES := { "dormitory": { "doors": ["Wing1Door", "Wing2Door"], "out": Vector3(0.0, 0.0, -1.0) } }
## How far inside (m) the room of such a door is.
const ROOM_INSIDE_M := 1.5

## How far (m) outside the wall of a building its entry is.
const ENTRY_OUT_M := 0.4

## Layout path -> its streets, read once.
static var _routes_cache: Dictionary = {}

## Layout path -> what stands above its ground, read with its places.
static var _floors_cache: Dictionary = {}

## Layout path -> its doors in a storm, read with its places.
static var _shelters_cache: Dictionary = {}

## Layout path -> its places, read once: a layout is not read again for each village that uses it.
static var _cache: Dictionary = {}


## Whether a prop is a home only for want of a dormitory (a hab: where players live).
static func is_fallback_home(type_name: String, scene_path: String = "") -> bool:
	var scene := scene_path.get_file().get_basename()
	return (scene != "" and HOME_FALLBACK_SCENES.has(scene)) or HOME_FALLBACK_TYPES.has(type_name)


## "home", "work", "leisure", or "" for a prop that is scenery: by its scene first, then by its type.
static func kind_of(type_name: String, scene_path: String = "") -> String:
	var scene := scene_path.get_file().get_basename()
	for entry: Array in [[HOME_SCENES, HOME_TYPES, CrowdPlan.KIND_HOME], [HOME_FALLBACK_SCENES, HOME_FALLBACK_TYPES, CrowdPlan.KIND_HOME],
			[WORK_SCENES, WORK_TYPES, CrowdPlan.KIND_WORK], [LEISURE_SCENES, LEISURE_TYPES, CrowdPlan.KIND_LEISURE]]:
		if (scene != "" and (entry[0] as PackedStringArray).has(scene)) or (entry[1] as PackedStringArray).has(type_name):
			return str(entry[2])
	return ""


## The ground-floor rooms of a spawn building described by [param data] (`rows`, `cols`, `x_spacing`, `y_spacing`,
## `z_spacing`, `spawn_point`, as SpawnBuilding has them): `{ "room": Vector3, "front": Vector3 }` local to the building,
## the first row then the second, each by column. `room` is the point a player spawns at in that apartment (the same
## formula Horizon uses, so a citizen's room is a real one), `front` the ground in front of its door. Upper storeys
## are left out: their doors open on walkways and stairs the crowd does not climb. Pure.
static func rooms_of(data: Dictionary) -> Array:
	var out: Array = []
	var xs: float = float(data.get("x_spacing", -6.1))
	var zs: float = float(data.get("z_spacing", 2.6))
	var spawn: Vector3 = data.get("spawn_point", Vector3(-4.75, 0.15, 0.85))
	for row in clampi(int(data.get("rows", 1)), 1, 2):
		var turned := row == 1
		for col in maxi(int(data.get("cols", 1)), 1):
			var x := (xs - spawn.x) if turned else spawn.x
			var z := (zs - spawn.z) if turned else spawn.z
			var door_x := xs * 2.0 if turned else 0.0
			var front_x := door_x - ROOM_FRONT_M if turned else door_x + ROOM_FRONT_M
			out.append({
				"room": Vector3(x + row * xs, spawn.y, z + col * zs),
				"front": Vector3(front_x, spawn.y, col * zs + zs * 0.5),
			})
	return out


## Where a citizen goes in or out of a building whose ground is [param bounds] (x, z, in the layout's frame) when they come
## from the street at [param toward]: the nearest point of its edge, [constant ENTRY_OUT_M] outside, at height [param y].
## So the last metres of a trip end at a wall instead of crossing the building to its origin. Pure.
static func entry_toward(bounds: Rect2, toward: Vector3, y: float) -> Vector3:
	var p := Vector2(toward.x, toward.z)
	var q := Vector2(clampf(p.x, bounds.position.x, bounds.end.x), clampf(p.y, bounds.position.y, bounds.end.y))
	var out: Vector2
	if q.is_equal_approx(p):
		# Inside the ground: out through the nearest edge.
		var to_left := p.x - bounds.position.x
		var to_right := bounds.end.x - p.x
		var to_top := p.y - bounds.position.y
		var to_bottom := bounds.end.y - p.y
		var least := minf(minf(to_left, to_right), minf(to_top, to_bottom))
		if least == to_left:
			q.x = bounds.position.x
			out = Vector2.LEFT
		elif least == to_right:
			q.x = bounds.end.x
			out = Vector2.RIGHT
		elif least == to_top:
			q.y = bounds.position.y
			out = Vector2.UP
		else:
			q.y = bounds.end.y
			out = Vector2.DOWN
	else:
		out = (p - q).normalized()
	q += out * ENTRY_OUT_M
	return Vector3(q.x, y, q.y)


## The rooms behind the named doors of [param item] (a layout item of a scene listed in [constant DOOR_SCENES]), in the
## layout's frame ([param frame]: the item's own): one `{ room, front }` per door found.
static func door_rooms_of(item: Node, frame: Transform3D) -> Array:
	var spec: Dictionary = DOOR_SCENES.get(item.scene_file_path.get_file().get_basename(), {})
	var out: Array = []
	for door_name: String in spec.get("doors", []):
		var door := item.find_child(door_name, true, false) as Node3D
		if door == null:
			continue
		var at: Vector3 = frame * (LayoutLine.frame_in(door, item) as Transform3D).origin
		var outward: Vector3 = (frame.basis * (spec["out"] as Vector3)).normalized()
		var ground := Vector3(at.x, frame.origin.y + 0.15, at.z)
		out.append({ "room": ground - outward * ROOM_INSIDE_M, "front": ground + outward * ROOM_FRONT_M })
	return out


## The places of [param items] (`{ "key": String, "type": String, "pos": Vector3 }`, as the layout lists them):
## scenery left out, and the rest in the order of their key, whatever order they came in. Pure.
static func from_items(items: Array) -> Array:
	var kept: Array = []
	for item: Dictionary in items:
		var kind := kind_of(str(item.get("type", "")), str(item.get("scene", "")))
		if kind != "":
			var place := { "key": str(item.get("key", "")), "kind": kind, "pos": item.get("pos", Vector3.ZERO),
					"scene": str(item.get("scene", "")).get_file().get_basename(),
					"fallback": is_fallback_home(str(item.get("type", "")), str(item.get("scene", ""))) }
			if item.has("rooms"):
				place["rooms"] = item["rooms"]
			if item.has("bounds"):
				place["bounds"] = item["bounds"]
			kept.append(place)
	# A village with a dormitory houses its crowd there: the habs are the players'.
	if kept.any(func(p: Dictionary) -> bool: return p["kind"] == CrowdPlan.KIND_HOME and not p["fallback"]):
		kept = kept.filter(func(p: Dictionary) -> bool: return not (p["kind"] == CrowdPlan.KIND_HOME and p["fallback"]))
	kept.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["key"]) < str(b["key"]))
	return kept.map(func(p: Dictionary) -> Dictionary:
		var out := { "kind": p["kind"], "pos": p["pos"], "scene": p["scene"] }
		if p.has("rooms"):
			out["rooms"] = p["rooms"]
		if p.has("bounds"):
			out["bounds"] = p["bounds"]
		return out)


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
	var floors := CrowdFloors.new()
	for item: Node in PoiVillagesScript.top_items(layout):
		floors.add_item(item, layout)
		var frame: Transform3D = LayoutLine.frame_in(item, layout)
		var entry := { "key": str(item.name), "type": PropSync.of(item).type_name, "scene": item.scene_file_path, "pos": frame.origin }
		var door_rooms := door_rooms_of(item, frame)
		if not door_rooms.is_empty():
			entry["rooms"] = door_rooms
			entry["pos"] = (door_rooms[0]["front"] as Vector3).lerp(door_rooms[door_rooms.size() - 1]["front"], 0.5)
		elif kind_of(entry["type"], entry["scene"]) == CrowdPlan.KIND_HOME:
			var rooms: Array = []
			var data := { "rows": item.get("rows"), "cols": item.get("cols"), "x_spacing": item.get("x_spacing"),
					"z_spacing": item.get("z_spacing"), "spawn_point": item.get("spawn_point") }
			for k: String in data.keys():
				if data[k] == null:
					data.erase(k)
			for r: Dictionary in rooms_of(data):
				rooms.append({ "room": frame * (r["room"] as Vector3), "front": frame * (r["front"] as Vector3) })
			if not rooms.is_empty():
				entry["rooms"] = rooms
				# The place itself is its facade, in front of the middle of the first row.
				entry["pos"] = rooms[mini(int(int(data.get("cols", 1)) * 0.5), rooms.size() - 1)]["front"]
		if kind_of(entry["type"], entry["scene"]) == CrowdPlan.KIND_WORK:
			var corners: Array[Vector3] = LayoutFootprint.ground_of(item, layout)
			if not corners.is_empty():
				var lo := Vector2(INF, INF)
				var hi := Vector2(-INF, -INF)
				for c: Vector3 in corners:
					lo = Vector2(minf(lo.x, c.x), minf(lo.y, c.z))
					hi = Vector2(maxf(hi.x, c.x), maxf(hi.y, c.z))
				entry["bounds"] = Rect2(lo, hi - lo)
		items.append(entry)
	_shelters_cache[path] = CrowdRoutes.Shelters.of_layout(layout, PoiVillagesScript.top_items(layout), LayoutRoads.of(path))
	layout.free()
	_cache[path] = from_items(items)
	_floors_cache[path] = floors
	return _cache[path]


## The streets of the layout at [param scene_path] (its roads, LayoutRoads), for the crowd to walk along; read once per
## path. Without roads (or a layout that cannot be read) it has none, and the crowd walks straight.
static func routes_of_scene(scene_path: String) -> CrowdRoutes:
	var path := scene_path if scene_path.begins_with("res://") else "res://" + scene_path
	if not _routes_cache.has(path):
		of_scene(path)
		_routes_cache[path] = CrowdRoutes.from_roads(LayoutRoads.of(path))
		(_routes_cache[path] as CrowdRoutes).floors = _floors_cache.get(path)
		(_routes_cache[path] as CrowdRoutes).shelters = _shelters_cache.get(path)
	return _routes_cache[path]
