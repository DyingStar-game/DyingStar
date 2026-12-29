extends Node3D
## What the other refugees say as the player passes: a line over the head of the nearest passenger within
## HEAR_M, fading in and out, that their lips spell out (FaceLife.say): the others turn to them (PassengerGaze).
## Each line is said once: the next one never said goes to the next passenger the
## player comes near, who says it while the player stays and is silent once they have moved on; when every
## line has been said, the cabin falls quiet.
## How the player learns, without a word of the crew, what this shuttle is: refugees from the Icare system,
## taken in by ARES and sent to work at M0001. Played on this machine only, like the rest of the intro.

const CabinScript := preload("res://levels/intro_shuttle/shuttle_cabin.gd")

## The lines, said in this order, each once (text keys).
const LINES: Array[String] = [
	"%%INTRO_NPC_LINE_1", "%%INTRO_NPC_LINE_2", "%%INTRO_NPC_LINE_3", "%%INTRO_NPC_LINE_4",
	"%%INTRO_NPC_LINE_5", "%%INTRO_NPC_LINE_6", "%%INTRO_NPC_LINE_7", "%%INTRO_NPC_LINE_8",
]
## How near the eye must be to a passenger's head to hear them (m), the line's height over the floor seated
## and standing (m), its fade (per second).
const HEAR_M := 2.2
const SEATED_HEAD_M := 1.5
const STANDING_HEAD_M := 2.05
const FADE_RATE := 3.0
## The line's look: its pixel size (m per px), font size, width before it wraps (px).
const PIXEL_M := 0.0022
const FONT_PX := 34
const WIDTH_PX := 520.0
const COLOUR := Color(0.95, 0.93, 0.88)
## On a line once fully shown: a passenger only passed by keeps theirs for later.
const META_HEARD := &"heard"

## The eye the lines are heard from, and whether they may show (the player in control).
var camera: Camera3D = null
var active: Callable = func() -> bool: return false

var _bubbles: Dictionary = {}  # passenger (Node3D) -> its Label3D, while they speak
var _done: Dictionary = {}  # passengers who have said their line
var _next_line: int = 0


func _init() -> void:
	name = "PassengerLines"


func _process(delta: float) -> void:
	var group: Node = get_parent().get_node_or_null(^"Passengers")
	if group == null or camera == null:
		return
	var speaking: Node3D = _nearest(group) if bool(active.call()) else null
	if speaking != null and not _bubbles.has(speaking):
		_bubbles[speaking] = _bubble(LINES[_next_line])
		_next_line += 1
	for passenger: Node3D in _bubbles.keys():
		var bubble: Label3D = _bubbles[passenger]
		var head: float = SEATED_HEAD_M if passenger.has_meta(CabinScript.META_SEAT_Z) else STANDING_HEAD_M
		bubble.position = passenger.position + Vector3(0.0, head, 0.0)
		var face := passenger.get_node_or_null(^"Puppet/FaceLife") as FaceLife
		if passenger == speaking and bubble.modulate.a <= 0.0 and face != null:
			face.say(tr(bubble.text))  # as it shows, and again for one only passed by before
		bubble.modulate.a = move_toward(bubble.modulate.a, 1.0 if passenger == speaking else 0.0, FADE_RATE * delta)
		bubble.outline_modulate.a = bubble.modulate.a
		if bubble.modulate.a >= 1.0:
			bubble.set_meta(META_HEARD, true)  # fully shown: it counts as said
		if passenger != speaking and bubble.modulate.a <= 0.0 and bubble.has_meta(META_HEARD):
			_bubbles.erase(passenger)  # said, and the player has moved on: they will not say it again
			_done[passenger] = true
			bubble.queue_free()


## The passenger whose head is nearest the eye, within HEAR_M, who has something to say (speaking now, or not
## yet spoken while lines are left), or null.
func _nearest(group: Node) -> Node3D:
	var eye: Vector3 = get_parent().to_local(camera.global_position)
	var best: Node3D = null
	var best_d: float = HEAR_M
	for figure: Node in group.get_children():
		var passenger := figure as Node3D
		if _done.has(passenger) or (not _bubbles.has(passenger) and _next_line >= LINES.size()):
			continue
		var head: float = SEATED_HEAD_M if passenger.has_meta(CabinScript.META_SEAT_Z) else STANDING_HEAD_M
		var d: float = eye.distance_to(passenger.position + Vector3(0.0, head - 0.3, 0.0))
		if d < best_d:
			best_d = d
			best = passenger
	return best


func _bubble(key: String) -> Label3D:
	var bubble := Label3D.new()
	bubble.text = key  # translated by the label
	bubble.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	bubble.pixel_size = PIXEL_M
	bubble.font_size = FONT_PX
	bubble.outline_size = 10
	bubble.modulate = Color(COLOUR, 0.0)
	bubble.outline_modulate = Color(0.0, 0.0, 0.0, 0.0)
	bubble.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bubble.width = WIDTH_PX
	bubble.no_depth_test = true
	bubble.shaded = false
	add_child(bubble)
	return bubble
