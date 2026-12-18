class_name ShadowRangeLimit
extends Node
## Put in a prop's scene: when the prop enters the tree, the shadows of its parent's meshes stop at
## [member end_m] (ShadowRange). For the small and many things of a village -- bollards, lamp posts -- whose
## shadows nobody makes out from afar and which the sun's cascades drew all the same out to 235 m.
## Runs after CsgBake.swap (called right after instantiate), so a baked blockout is limited too.

## Distance (m) up to which the prop's meshes cast their shadow: higher = shadows seen from farther (more
## shadow draws), lower = fewer. Past it the prop is still drawn, without its shadow.
@export var end_m: float = 50.0


## Frames left to wait for the CSG roots' meshes (they are worked out at the frame's flush).
var _csg_tries := 4


func _ready() -> void:
	var root := get_parent()
	if root == null:
		return
	ShadowRange.limit(root, end_m)
	if not _csg_roots(root).is_empty():
		_limit_csg.call_deferred()


## The CSG roots under [param root] that may cast (a TerrainPad's footprint box is not drawn).
func _csg_roots(root: Node) -> Array:
	return root.find_children("*", "CSGShape3D", true, false).filter(func(c: Node) -> bool:
		return not (c.get_parent() is CSGShape3D) and not (c.get_parent() is TerrainPad) \
				and (c as CSGShape3D).is_visible_in_tree() \
				and (c as CSGShape3D).cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)


func _limit_csg() -> void:
	var root := get_parent()
	if root == null or not is_inside_tree():
		return
	var waiting := false
	for csg: CSGShape3D in _csg_roots(root):
		if not ShadowRange.limit_csg(csg, end_m):
			waiting = true
	_csg_tries -= 1
	if waiting and _csg_tries > 0:
		get_tree().process_frame.connect(_limit_csg, CONNECT_ONE_SHOT)
