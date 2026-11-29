class_name LdPrefab
extends NetStaticBody
## A PREFAB of the level designers' sandbox: a set of volumes saved under a name (a corridor with its
## door, a stair landing) that any level designer can put down again, in one click, turned as they like.
##
## Networked as `ld_prefab` under the sandbox, it draws nothing: it is data — its name, its author, and
## its items, each a volume as LdActions.snapshot describes it with its position RELATIVE to the prefab's
## anchor (the middle of its footprint, on its floor). Saved, placed and deleted by LdActions.
##
## Every level designer shares them, in the library's Prefabs category, filed in FOLDERS: a prefab's label
## is its path, "Houses/Doors/Single door" (no new field for Horizon to learn). An empty folder is kept by
## a MARKER — a prefab with no items whose label is the folder's path and a final "/".

const TYPE_NAME := "ld_prefab"
const SCENE_PATH := "scenes/level_design/ld_prefab.tscn"
const GROUP := &"ld_prefab"
## Most volumes a prefab holds, and most prefabs (folders' markers included) a sandbox keeps.
const MAX_ITEMS := 200
const MAX_PREFABS := 256
## A path's separator, its deepest folder, its longest name and its longest whole.
const SEP := "/"
const MAX_DEPTH := 6
const NAME_MAX := 48
const PATH_MAX := 200

var label: String = ""
var owner_id: String = ""
var owner_name: String = ""
## [{pos: {x, y, z} relative to the anchor, fields: LdRules.volume_fields' keys}]
var items: Array = []


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	add_to_group(GROUP)
	collision_layer = 0
	collision_mask = 0


func apply_prop_data(data: Dictionary) -> void:
	if data.has("label"):
		label = clean_label(data["label"])
	if data.has("owner_id"):
		owner_id = str(data["owner_id"])
	if data.has("owner_name"):
		owner_name = LdRules.clean_label(data["owner_name"])
	if data.has("items") and data["items"] is Array:
		items = clean_items(data["items"])


## True when this is a folder's marker, not a prefab to put down.
func is_folder() -> bool:
	return is_marker(label, items.size())


## A label a client sent, made safe: a path of at most MAX_DEPTH folders and a name (see clean_path); a
## folder's marker keeps its final separator.
static func clean_label(value: Variant) -> String:
	var text: String = str(value) if value is String else ""
	var folder_only: bool = text.strip_edges().ends_with(SEP)
	var path: String = clean_path(text)
	return path + SEP if folder_only and path != "" else path


## [param value] as a path: its parts trimmed, one line each, at most NAME_MAX characters, empty ones
## dropped, MAX_DEPTH + 1 of them at most, PATH_MAX characters in all. "" when nothing is left.
static func clean_path(value: Variant) -> String:
	var parts: PackedStringArray = []
	for raw in (str(value) if value is String else "").split(SEP):
		var part: String = LdRules.clean_label(raw).substr(0, NAME_MAX).strip_edges()
		if part != "":
			parts.append(part)
	return SEP.join(parts.slice(0, MAX_DEPTH + 1)).substr(0, PATH_MAX)


## True when a label with [param item_count] items is a folder's marker.
static func is_marker(text: String, item_count: int) -> bool:
	return item_count == 0 and text.ends_with(SEP)


## The folder a label stands in: "Houses/Doors" for "Houses/Doors/Single door"; for a marker, the folder
## it keeps ("Houses/Doors" for "Houses/Doors/"); "" at the top.
static func folder_of(text: String) -> String:
	var trimmed: String = text.trim_suffix(SEP)
	if text.ends_with(SEP):
		return trimmed
	var at: int = trimmed.rfind(SEP)
	return trimmed.substr(0, at) if at >= 0 else ""


## A label's own name: "Single door" for "Houses/Doors/Single door".
static func leaf_of(text: String) -> String:
	var trimmed: String = text.trim_suffix(SEP)
	var at: int = trimmed.rfind(SEP)
	return trimmed.substr(at + 1) if at >= 0 else trimmed


## [param folder] and [param name] as one path ("" folder: the top).
static func join(folder: String, name: String) -> String:
	return name if folder == "" else folder + SEP + name


## True when [param text] stands in [param folder] or below it.
static func is_under(text: String, folder: String) -> bool:
	return folder == "" or text.begins_with(folder + SEP)


## [param text] once folder [param from] is renamed (or moved) to [param to]; unchanged when outside it.
static func renamed(text: String, from: String, to: String) -> String:
	if not text.begins_with(from + SEP):
		return text
	return to + text.substr(from.length())


## What a folder of the library shows: its sub-folders (names, sorted) and the prefabs right in it.
## [param labels] are [{label, items}] (items: how many); [param folder] the one opened ("" the top).
## Pure, for the tests. {folders: [name], prefabs: [index in labels]}.
static func listing(labels: Array, folder: String) -> Dictionary:
	var folders: Dictionary = {}
	var here: Array = []
	for i in labels.size():
		var text: String = str(labels[i]["label"])
		if not is_under(text, folder):
			continue
		var rest: String = text.substr(folder.length() + (1 if folder != "" else 0))
		var cut: int = rest.find(SEP)
		if cut >= 0:
			folders[rest.substr(0, cut)] = true
		elif not is_marker(text, int(labels[i]["items"])):
			here.append(i)
	var names: Array = folders.keys()
	names.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	here.sort_custom(func(a: int, b: int) -> bool:
		return leaf_of(str(labels[a]["label"])).naturalnocasecmp_to(leaf_of(str(labels[b]["label"]))) < 0)
	return {"folders": names, "prefabs": here}


## What a prefab holds, made safe: each item a relative position and volume fields, at most MAX_ITEMS.
static func clean_items(raw: Array) -> Array:
	var out: Array = []
	for item in raw.slice(0, MAX_ITEMS):
		if not (item is Dictionary):
			continue
		var pos: Variant = LdRules._vec(item.get("pos"))
		var fields: Variant = item.get("fields")
		if pos == null or not (fields is Dictionary):
			continue
		var clean: Dictionary = LdRules.volume_fields(fields)
		clean["shape"] = LdShapes.valid_shape((fields as Dictionary).get("shape", LdShapes.BOX))
		out.append({"pos": pos, "fields": clean})
	return out


## The items of a prefab made from [param snaps] (LdActions.snapshot of each volume): positions relative
## to the anchor — the middle of their footprint, at the lowest of their floors — and the anchor itself
## (block-local). Pure, for the tests. [param boxes] are their block-local boxes, for the footprint.
static func items_from(snaps: Array, boxes: Array) -> Dictionary:
	if snaps.is_empty():
		return {"anchor": Vector3.ZERO, "items": []}
	var all: AABB = boxes[0]
	for box: AABB in boxes:
		all = all.merge(box)
	var anchor := Vector3(all.get_center().x, all.position.y, all.get_center().z)
	var out: Array = []
	for snap: Dictionary in snaps:
		var rel: Vector3 = (snap["pos"] as Vector3) - anchor
		out.append({"pos": {"x": rel.x, "y": rel.y, "z": rel.z}, "fields": snap["fields"]})
	return {"anchor": anchor, "items": out}


## Where each item of [param prefab_items] goes when the prefab is put down at block-local [param at],
## turned by [param yaw_deg]: [{pos (block-local), fields (turn added)}]. Pure, for the tests.
static func placed(prefab_items: Array, at: Vector3, yaw_deg: float) -> Array:
	var turn := Basis(Vector3.UP, deg_to_rad(yaw_deg))
	var out: Array = []
	for item: Dictionary in prefab_items:
		var rel: Variant = LdRules._vec(item["pos"])
		if rel == null:
			continue
		var fields: Dictionary = (item["fields"] as Dictionary).duplicate()
		if fields.has("rot_deg") and LdRules._vec(fields["rot_deg"]) != null:
			var r: Vector3 = LdRules._vec(fields["rot_deg"]) * (PI / 180.0)
			var e: Vector3 = (turn * Basis.from_euler(r)).get_euler() * (180.0 / PI)
			fields["rot_deg"] = {"x": e.x, "y": e.y, "z": e.z}
		else:
			fields["yaw_deg"] = fposmod(float(fields.get("yaw_deg", 0.0)) + yaw_deg, 360.0)
		out.append({"pos": at + turn * (rel as Vector3), "fields": fields})
	return out
