extends Node3D
## The other refugees look at the player who comes near: each passenger's head (a LookAtModifier3D on its
## skeleton, over its animation) turns towards the eye while it is within LOOK_M, within a neck's reach, and
## goes back to its pose once the player has moved on. Played on this machine only, like the rest of the intro.

const CabinScript := preload("res://levels/intro_shuttle/shuttle_cabin.gd")

## How near the eye must be to a passenger's head for them to look (m), and how fast the look comes and goes
## (influence per second).
const LOOK_M := 2.5
const TURN_RATE := 1.5
## The bone turned, and how far it turns: sideways and up or down (deg, each way).
const HEAD_BONE := &"Head"
const TURN_DEG := 70.0
const NOD_DEG := 30.0
## Seconds the head takes to follow the eye when it moves past the neck's reach.
const FOLLOW_S := 0.4
## A passenger's head height over the floor, seated and standing (m).
const SEATED_HEAD_M := 1.3
const STANDING_HEAD_M := 1.65

## The eye they look at.
var camera: Camera3D = null

var _eye: Node3D = null
var _looks: Dictionary = {}  # passenger (Node3D) -> its LookAtModifier3D


func _init() -> void:
	name = "PassengerGaze"


func _ready() -> void:
	_eye = Node3D.new()
	_eye.name = "Eye"
	add_child(_eye)


func _process(delta: float) -> void:
	var group: Node = get_parent().get_node_or_null(^"Passengers")
	if group == null or camera == null:
		return
	_eye.global_position = camera.global_position
	var eye: Vector3 = get_parent().to_local(camera.global_position)
	for figure: Node in group.get_children():
		var passenger := figure as Node3D
		var look: LookAtModifier3D = _looks.get(passenger) if _looks.has(passenger) else _add_look(passenger)
		if look == null:
			continue
		var head: float = SEATED_HEAD_M if passenger.has_meta(CabinScript.META_SEAT_Z) else STANDING_HEAD_M
		var near: bool = eye.distance_to(passenger.position + Vector3(0.0, head, 0.0)) < LOOK_M
		look.influence = move_toward(look.influence, 1.0 if near else 0.0, TURN_RATE * delta)
		look.active = look.influence > 0.0


## [param passenger]'s head made to look at the eye (at rest until the player comes near), or null with no
## skeleton or head.
func _add_look(passenger: Node3D) -> LookAtModifier3D:
	_looks[passenger] = null
	var found: Array[Node] = passenger.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return null
	var skeleton := found[0] as Skeleton3D
	if skeleton.find_bone(HEAD_BONE) < 0:
		return null
	var look := LookAtModifier3D.new()
	look.name = "Gaze"
	look.bone_name = HEAD_BONE
	look.forward_axis = SkeletonModifier3D.BONE_AXIS_PLUS_Z
	look.primary_rotation_axis = Vector3.AXIS_Y
	look.use_secondary_rotation = true
	look.use_angle_limitation = true
	look.symmetry_limitation = true
	look.primary_limit_angle = deg_to_rad(TURN_DEG * 2.0)
	look.secondary_limit_angle = deg_to_rad(NOD_DEG * 2.0)
	look.duration = FOLLOW_S
	look.transition_type = Tween.TRANS_SINE
	look.ease_type = Tween.EASE_IN_OUT
	look.influence = 0.0
	look.active = false
	skeleton.add_child(look)
	look.target_node = look.get_path_to(_eye)
	_looks[passenger] = look
	return look
