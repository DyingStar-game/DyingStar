@tool
extends RefCounted

## Which parts of the asset on the TurnTable's stage are drawn: every level of detail as the game picks them
## (by distance), or one level forced (the art guide's meshes named _LOD0 … _LOD3); the asset's decals, on
## or off; and its collision meshes (Col_cabin, crate-colonly…: boxes a scene hides or turns into shapes), hidden
## as in the game unless asked for.
##
## Like the view modes, it only touches the copy on the stage, on node properties (visible, the visibility
## ranges) and on the stage's own mesh LOD threshold: what each node had is kept when the asset is taken in
## (take()) and put back for "as in the game".

## The level picker's "as in the game" entry.
const AUTO := -1

var _stage: Viewport
var _level := AUTO
var _decals_on := true
var _collisions_on := false
## The stage's own threshold for the engine's automatic mesh LODs, as it was built.
var _lod_threshold := 1.0
## GeometryInstance3D -> {level, visible, begin, end, parent} as it was taken in; level is AUTO for a node that
## belongs to no named level.
var _kept: Dictionary = {}
## Decal -> visible, as it was taken in.
var _decals: Dictionary = {}
var _levels: Array[int] = []
var _collision_count := 0


func _init(stage: Viewport) -> void:
	_stage = stage
	_lod_threshold = stage.mesh_lod_threshold


## Take in the asset under [param root] (just put on the stage; null when it empties, as it does between two
## assets). The forced level stays if this asset has it too, the decals switch stays as it was.
func take(root: Node3D) -> void:
	_kept.clear()
	_decals.clear()
	_levels.clear()
	_collision_count = 0
	if root != null:
		var pending: Array[Node] = [root]
		while not pending.is_empty():
			var node: Node = pending.pop_back()
			pending.append_array(node.get_children())
			if node is Decal:
				_decals[node] = (node as Decal).visible
			var geometry := node as GeometryInstance3D
			if geometry == null:
				continue
			var level := level_of(root, geometry)
			if level != AUTO and not _levels.has(level):
				_levels.append(level)
			var collision := is_collision(root, geometry)
			_collision_count += 1 if collision else 0
			_kept[geometry] = {"level": level, "visible": geometry.visible, "collision": collision,
					"begin": geometry.visibility_range_begin, "end": geometry.visibility_range_end,
					"parent": geometry.visibility_parent}
		_levels.sort()
		if not _levels.has(_level):
			_level = AUTO
	_apply()


## The named levels of detail the asset has (0 for _LOD0…), in order.
func levels() -> Array[int]:
	return _levels.duplicate()


## The level forced on the stage, or [constant AUTO] (the asset on show has no level of that number).
func level() -> int:
	return _level if _levels.has(_level) else AUTO


## Force the level [param value] (one of levels()), or [constant AUTO] for the game's own choice by distance.
func set_level(value: int) -> void:
	_level = value if _levels.has(value) else AUTO
	_apply()


func has_decals() -> bool:
	return not _decals.is_empty()


func decals_shown() -> bool:
	return _decals_on


func set_decals(on: bool) -> void:
	_decals_on = on
	_apply()


func has_collisions() -> bool:
	return _collision_count > 0


func collisions_shown() -> bool:
	return _collisions_on


func set_collisions(on: bool) -> void:
	_collisions_on = on
	_apply()


## Whether [param node] is a collision mesh: its name or a parent's under [param root] starts with Col_ (as the
## mini truck's Col_cabin), or ends with Godot's import hints -col, -colonly, -convcol, -convcolonly (or _ for -).
static func is_collision(root: Node, node: Node) -> bool:
	var pattern := RegEx.new()
	pattern.compile("(?i)(^col_|[-_](conv)?col(only)?$)")
	var current := node
	while current != null and current != root:
		if pattern.search(String(current.name)) != null:
			return true
		current = current.get_parent()
	return false


## The named level [param node] belongs to: the first _LODn in its name or a parent's name under [param root]
## (the asset report counts levels the same way), [constant AUTO] for none.
static func level_of(root: Node, node: Node) -> int:
	var pattern := RegEx.new()
	pattern.compile("(?i)_lod(\\d+)")
	var current := node
	while current != null and current != root:
		var hit := pattern.search(String(current.name))
		if hit != null:
			return int(hit.get_string(1))
		current = current.get_parent()
	return AUTO


func _apply() -> void:
	var forced := _levels.has(_level)
	# A forced level is shown as its own mesh, not cut down further by the engine's automatic LODs.
	_stage.mesh_lod_threshold = 0.0 if forced else _lod_threshold
	for geometry: GeometryInstance3D in _kept.keys():
		if not is_instance_valid(geometry):
			continue
		var kept: Dictionary = _kept[geometry]
		var named: bool = kept["level"] != AUTO
		var level_shown: bool = not forced or not named or kept["level"] == _level
		geometry.visible = kept["visible"] and level_shown and (_collisions_on or not kept["collision"])
		# The game swaps named levels by distance (visibility ranges): forced, the level stays at any distance.
		var free_of_distance := forced and named
		geometry.visibility_range_begin = 0.0 if free_of_distance else kept["begin"]
		geometry.visibility_range_end = 0.0 if free_of_distance else kept["end"]
		geometry.visibility_parent = NodePath() if free_of_distance else kept["parent"]
	for decal: Decal in _decals.keys():
		if is_instance_valid(decal):
			decal.visible = _decals[decal] and _decals_on
