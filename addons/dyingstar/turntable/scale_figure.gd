@tool
extends Node3D

## A person beside the TurnTable's asset, for its scale: the game's standing man, brought to 1.80 m, standing on the floor
## next to the asset's bounding box. A building is read against him at a glance.
##
## A guide, not part of the asset: it hangs under the guides that turn with the asset, never under the asset
## itself, so the report, the view modes and the quality check do not see it. Loaded the first time it is shown.

const Stage := preload("res://addons/dyingstar/asset_library/asset_stage.gd")

## The person shown: the game's standing man (also the level design's "Character standing").
const MODEL := "res://assets/_universe/characters/humanoids/man_ddurieux.glb"
## His height once scaled, metres: a standard person (the art guide's reference).
const HEIGHT := 1.8
## Room between him and the asset's box, as a share of his height, with a floor of a few centimetres.
const GAP_SHARE := 0.15
const LABEL_SIZE := 22
const LABEL_COLOR := Color(1.0, 0.73, 0.03)

var _figure: Node3D = null
var _label: Label3D
## Whether the model was asked for and could not be loaded: not tried again every redraw.
var _failed := false


func _init() -> void:
	name = "ScaleFigure"
	_label = Label3D.new()
	_label.text = "%.2f m" % HEIGHT
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.fixed_size = true
	_label.pixel_size = 0.0012
	_label.font_size = LABEL_SIZE
	_label.outline_size = 6
	_label.no_depth_test = true
	_label.modulate = LABEL_COLOR
	add_child(_label)


## Stand the person beside an asset filling [param bounds], on the floor at [param floor_y]. Loads him the first
## time; false when the model cannot be loaded.
func place(bounds: AABB, floor_y: float) -> bool:
	if _figure == null and not _failed:
		_figure = Stage.node_of(load(MODEL)) if ResourceLoader.exists(MODEL) else null
		_failed = _figure == null
		if _figure != null:
			add_child(_figure)
	if _figure == null:
		return false
	var own := local_bounds(_figure)
	var factor := HEIGHT / own.size.y if own.size.y > 0.0 else 1.0
	_figure.scale = Vector3.ONE * factor
	var scaled := AABB(own.position * factor, own.size * factor)
	_figure.position = placement(bounds, scaled, floor_y)
	_label.position = _figure.position + Vector3(0.0, scaled.end.y + HEIGHT * 0.06, 0.0)
	return true


## Where a figure whose own box is [param figure] stands: feet on [param floor_y], beside the +X side of the
## asset's box [param bounds], centred on its depth.
static func placement(bounds: AABB, figure: AABB, floor_y: float) -> Vector3:
	var gap := maxf(HEIGHT * GAP_SHARE, 0.05)
	var x := bounds.end.x + gap - figure.position.x
	var z := bounds.get_center().z - figure.get_center().z
	return Vector3(x, floor_y - figure.position.y, z)


## The box of every mesh under [param root], in root's own space: read from the nodes' transforms, so it works
## before the node is in a tree.
static func local_bounds(root: Node3D) -> AABB:
	var found := false
	var bounds := AABB()
	var stack: Array = [[root, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var node: Node = item[0]
		var to_root: Transform3D = item[1]
		if node is VisualInstance3D and node != root:
			var box: AABB = to_root * (node as VisualInstance3D).get_aabb()
			bounds = box if not found else bounds.merge(box)
			found = true
		for child in node.get_children():
			if child is Node3D:
				stack.append([child, to_root * (child as Node3D).transform])
	return bounds if found else AABB(Vector3.ZERO, Vector3.ONE)
