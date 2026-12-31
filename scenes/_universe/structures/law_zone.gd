class_name LawZone
extends Area3D

## A place the laws can name (service law): "no parking in the zone `depot`". Its box is only measured
## ([method contains]) by the server's LawWatch: no body is monitored, so it costs the physics nothing.

const GROUP := &"law_zones"

## Name the laws know this zone by, the same for every place of its kind (e.g. "depot"). Lower case, no spaces.
@export var code: String = ""


func _ready() -> void:
	add_to_group(GROUP)


## Whether [param world_pos] is in one of the zone's boxes (its CollisionShape3D children).
func contains(world_pos: Vector3) -> bool:
	for child: Node in get_children():
		var box := child as CollisionShape3D
		if box == null or not box.shape is BoxShape3D:
			continue
		var at := (box.global_transform.affine_inverse() * world_pos).abs()
		var half := (box.shape as BoxShape3D).size * 0.5
		if at.x <= half.x and at.y <= half.y and at.z <= half.z:
			return true
	return false
