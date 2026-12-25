extends Node3D
## The other refugees look at the player who comes near, and at the one of them who speaks (BodyGaze on each passenger's
## skeleton, over its animation: the eyes, then the head, then the chest), and look away again. Played on this machine only,
## like the rest of the intro.

## How near the eye must be to a passenger for their gaze to be worked out at all (m): who they look at is BodyGaze's.
const NEAR_M := 7.0
## Seconds a passenger's gaze takes to come and go.
const EASE_S := 0.7

## The eye they look at.
var camera: Camera3D = null

var _gazes: Dictionary = {}  # passenger (Node3D) -> its BodyGaze, or null
var _weights: Dictionary = {}  # passenger -> how far its gaze has come, 0..1


func _init() -> void:
	name = "PassengerGaze"


func _process(delta: float) -> void:
	var group: Node = get_parent().get_node_or_null(^"Passengers")
	if group == null or camera == null:
		return
	var eye: Vector3 = get_parent().to_local(camera.global_position)
	for figure: Node in group.get_children():
		var passenger := figure as Node3D
		if not _gazes.has(passenger):
			_gazes[passenger] = _add_gaze(passenger)
		var gaze: BodyGaze = _gazes[passenger]
		if gaze == null:
			continue
		var near: bool = eye.distance_to(passenger.position) < NEAR_M
		_weights[passenger] = move_toward(float(_weights.get(passenger, 0.0)), 1.0 if near else 0.0, delta / EASE_S)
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
		gaze.face = passenger.get_node_or_null(^"FaceLife") as FaceLife
	return gaze
