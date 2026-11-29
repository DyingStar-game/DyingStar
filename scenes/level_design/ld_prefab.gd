class_name LdPrefab
extends NetStaticBody
## A PREFAB of the level designers' sandbox: a set of volumes saved under a name (a corridor with its
## door, a stair landing) that any level designer can put down again, in one click, turned as they like.
##
## Networked as `ld_prefab` under the sandbox, it draws nothing: it is data — its name, its author, and
## its items, each a volume as LdActions.snapshot describes it with its position RELATIVE to the prefab's
## anchor (the middle of its footprint, on its floor). Saved, placed and deleted by LdActions.

const TYPE_NAME := "ld_prefab"
const SCENE_PATH := "scenes/level_design/ld_prefab.tscn"
const GROUP := &"ld_prefab"
## Most volumes a prefab holds, and most prefabs a sandbox keeps.
const MAX_ITEMS := 200
const MAX_PREFABS := 64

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
		label = LdRules.clean_label(data["label"])
	if data.has("owner_id"):
		owner_id = str(data["owner_id"])
	if data.has("owner_name"):
		owner_name = LdRules.clean_label(data["owner_name"])
	if data.has("items") and data["items"] is Array:
		items = clean_items(data["items"])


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
## turned by [param yaw_deg]: [{pos (block-local), fields (yaw added)}]. Pure, for the tests.
static func placed(prefab_items: Array, at: Vector3, yaw_deg: float) -> Array:
	var turn := Basis(Vector3.UP, deg_to_rad(yaw_deg))
	var out: Array = []
	for item: Dictionary in prefab_items:
		var rel: Variant = LdRules._vec(item["pos"])
		if rel == null:
			continue
		var fields: Dictionary = (item["fields"] as Dictionary).duplicate()
		fields["yaw_deg"] = fposmod(float(fields.get("yaw_deg", 0.0)) + yaw_deg, 360.0)
		out.append({"pos": at + turn * (rel as Vector3), "fields": fields})
	return out
