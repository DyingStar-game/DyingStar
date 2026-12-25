extends Node3D
## The other refugees look at the player who comes near, and at the one of them who speaks (BodyGaze on each passenger's
## skeleton, over its animation: the eyes, then the head, then the chest), and look away again. Played on this machine only,
## like the rest of the intro.

## How near the eye must be to a passenger for their gaze to be worked out at all (m): who they look at is BodyGaze's.
const NEAR_M := 7.0
## Nearer than the first (m) a passenger's face is alive (FaceLife): its eyes go before its head, its lips say its line
## (PassengerLines). Past the second it is still again: such a face takes some 10 MB of video memory.
const ALIVE_M := Vector2(3.5, 4.5)
## Seconds a passenger's gaze takes to come and go.
const EASE_S := 0.7

## The eye they look at.
var camera: Camera3D = null

var _gazes: Dictionary = {}  # passenger (Node3D) -> its BodyGaze, or null
var _weights: Dictionary = {}  # passenger -> how far its gaze has come, 0..1


func _init() -> void:
	name = "PassengerGaze"


## The faces that were alive are not kept for later: the game that comes needs their memory.
func _exit_tree() -> void:
	HumanMeshCache.forget_live()


func _process(delta: float) -> void:
	var group: Node = get_parent().get_node_or_null(^"Passengers")
	if group == null or camera == null:
		return
	var eye: Vector3 = get_parent().to_local(camera.global_position)
	for figure: Node in group.get_children():
		var passenger := figure as Node3D
		if not _gazes.has(passenger):
			_gazes[passenger] = _add_gaze(passenger)
		var far: float = eye.distance_to(passenger.position)
		var looks := passenger.get_node_or_null(^"Puppet/HumanAppearance") as HumanAppearance
		if looks != null:
			looks.set_life(far < (ALIVE_M.y if looks.face_life else ALIVE_M.x))
		var gaze: BodyGaze = _gazes[passenger]
		if gaze == null:
			continue
		_weights[passenger] = move_toward(float(_weights.get(passenger, 0.0)), 1.0 if far < NEAR_M else 0.0, delta / EASE_S)
		gaze.drive(_weights[passenger], camera.global_position, delta)


## [param passenger] made to look at people, or null with no skeleton or head.
func _add_gaze(passenger: Node3D) -> BodyGaze:
	var found: Array[Node] = passenger.find_children("*", "Skeleton3D", true, false)
	var gaze: BodyGaze = BodyGaze.attach(found[0] as Skeleton3D) if not found.is_empty() else null
	if gaze != null:
		var hands: Node = found[0].get_node_or_null(^"BodyHands")
		if hands != null:  # they reach from where the gaze leaves the chest
			found[0].move_child(gaze, hands.get_index())
		gaze.looks_around = true
		gaze.face = passenger.get_node_or_null(^"Puppet/FaceLife") as FaceLife
	return gaze
