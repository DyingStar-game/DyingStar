class_name RepairToolHeld
extends Node3D
## The repair wrench seen on a player, on every client: in the hand while it is out (RepairTool; the owner's
## at once, the others' from the replicated Player.REPAIR_TOOL_OUT_KEY), on the belt while it is only owned
## (Player.owns_repair_tool) -- on the hip opposite the perforator's holster (MiningTool). The wrench prop's
## own meshes, on an EquipmentMount like the perforator's, so in the hand it follows the look's pitch the same
## way.

## Where the hand is on the body (m, player frame): the perforator's (MiningTool.equipment_hand_offset).
const HAND_OFFSET := Vector3(0.4, 1.0, -0.4)
## The same on the OTHER players, as we see them: where their hand holds it (BodyRigs).
const HAND_OFFSET_OTHERS := Vector3(0.24, 1.02, -0.3)
## Where the right hand holds it, on the prop: the palm's centre on the handle's side, its -Z where the fingers point, its -Y
## where the palm faces. The handle crosses the palm, as in any fist round a tool.
const GRIP_AT := Vector3(-0.12, 0.0, 0.01)
const GRIP_FINGERS_DEG: float = 55.0
## How the wrench lies in the hand: its head (+X in the prop) pointing forward (-Z), the grip on the pivot.
const ITEM_ROTATION_DEG := Vector3(0.0, 90.0, 20.0)
const ITEM_OFFSET := Vector3(0.0, 0.0, -0.15)
## The model is life size (0.4 m); a little larger reads better from behind the player.
const ITEM_SCALE := 1.5
## On the belt: hung on the left flank, head down, flat against the hip. Where the hips are comes from the
## belt bone (Player.belt_mount: it follows the walk, the crouch); the way it hangs from the BODY's frame
## (m, player frame: -X its left), the hips bone's own axes being the rig's, not the body's.
const BELT_OFFSET := Vector3(-0.2, -0.12, 0.0)
## Life size on the belt.
const BELT_SCALE := 1.0

var _mount: EquipmentMount = null
var _item: Node3D = null
var _out := false
## On the belt though it is out, while an emote has the hands (CharacterAnimator).
var put_away := false


## Build the mount on the hand, pitched by [param camera_pivot] (after add_child).
func setup(camera_pivot: Node3D) -> void:
	_mount = EquipmentMount.new()
	_mount.name = "RepairMount"
	_mount.position = HAND_OFFSET_OTHERS if get_parent().get("remote_player") == true else HAND_OFFSET
	_mount.pitch_source = camera_pivot
	add_child(_mount)
	_item = Node3D.new()
	_item.name = "Wrench"
	var prop: Node = (load(ToolProp.scene_of(ToolProp.REPAIR)) as PackedScene).instantiate()
	for mesh in prop.find_children("*", "MeshInstance3D", false, false):
		var copy := (mesh as MeshInstance3D).duplicate() as MeshInstance3D
		copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_item.add_child(copy)
	prop.free()
	var grip := Marker3D.new()
	grip.name = "GripRight"
	# On the prop the head is towards +X, its flat faces look along Z: in the hand, +X is ahead and -Z the body's left.
	var fingers: Vector3 = Vector3.RIGHT.rotated(Vector3.BACK, -deg_to_rad(GRIP_FINGERS_DEG))
	grip.transform = Transform3D(Basis(Vector3.BACK.cross(-fingers), Vector3.BACK, -fingers), GRIP_AT)
	_item.add_child(grip)
	_mount.hold(_item)
	_item.visible = false


## The wrench while it is out in the hand, null while it is not.
func in_hand() -> Node3D:
	return _item if _out and not put_away else null


## Show the wrench in hand ([param out] true), or back on the belt when the player still owns it.
func show_held(out: bool) -> void:
	_out = out


func _process(_delta: float) -> void:
	if _item == null:
		return
	var body := get_parent()
	var owned: bool = body != null and bool(body.get("owns_repair_tool"))
	_item.visible = owned or _out
	if not _item.visible:
		return
	var belt: Node3D = body.get("belt_mount") as Node3D if body != null else null
	if in_hand() != null or belt == null:
		_item.transform = Transform3D(Basis.from_euler(ITEM_ROTATION_DEG * (PI / 180.0)).scaled(
				Vector3.ONE * ITEM_SCALE), ITEM_OFFSET)
	else:
		var body_basis: Basis = (body as Node3D).global_basis.orthonormalized()
		# Head (+X in the prop) down, flat face (+Z) turned to the side.
		var hang := Basis(Vector3.UP, PI / 2.0) * Basis(Vector3.BACK, -PI / 2.0)
		_item.global_transform = Transform3D((body_basis * hang).scaled(Vector3.ONE * BELT_SCALE),
				belt.global_position + body_basis * BELT_OFFSET)
