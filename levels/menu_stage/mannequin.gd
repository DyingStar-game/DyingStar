class_name Mannequin
extends Node3D
## A figure on the menu stage: the player's own model (human_puppet, the Puppet of player.tscn), in a
## look of its own (look_seed, or look: a chosen one), playing one animation forever — idle, talking, mining, dancing, or
## walking a small circle. Not an NPC, not a player: no network, no physics, no controller; its
## CharacterAnimator is never set up, so it costs nothing, and the animation pauses while off screen.
##
## An instance of mannequin.tscn, placed in menu_stage_world.tscn: move it, turn it (it faces its
## -Z, the arrow of the editor gizmo), pick its clip in the inspector.

## Seconds between two measures of how far the camera is (HumanAppearance.near_eye).
const NEAR_CHECK_S : float = 0.25
## The camera this near (m), a seated figure's hands are laid on its thighs, which the clips have them inside of (BodyHands).
const LAP_NEAR_M : float = 5.0
const SEATED_CLIPS : String = "Sitting"
## How fast (m/s) a figure walks, and the walk made for that speed: its feet do not slide at it.
const WALK_SPEED : float = 1.0
const WALK_CLIP : StringName = &"ds_walk_100"

## A clip of the humanoid library: ds_idle, ds_idle_2 (a look aside), ds_idle_5 (folded arms), Idle_Talking,
## Idle_TalkingPhone, Mining, GroundSit_Idle, Sitting_Idle, Dance, Celebration, Yes, Push…
@export var clip : StringName = &"ds_idle"
## > 0: walks a circle of this radius around its own origin instead of playing `clip` on the spot.
@export var walk_radius : float = 0.0
## Text the figure's random look is drawn from (CharacterAppearance.from_uuid): the same text, the same
## person. Empty = the node's name, so every figure of the stage is someone else.
@export var look_seed : String = ""
## A chosen look, as CharacterAppearance.encode() writes it: the figure is that very person, whatever becomes of the
## random draw. Empty, or text that is no look = the random one of look_seed.
@export var look : String = ""
## Give the figure a living face (blinks, glances, a temper: FaceLife). For the figures the menu's camera
## comes close to: a live head is one more bake and ~10 MB of video memory.
@export var face_life : bool = false

var _anim : AnimationPlayer
var _playing : StringName
var _angle : float = 0.0
var _hands : BodyHands = null

@onready var _puppet : Node3D = $Puppet


func _ready() -> void:
	# Off until the clip is known to play: Godot turns _process on for any script that has one, and
	# a figure left standing (unknown clip, no walk) would divide by its zero walk radius there.
	set_process(false)
	_anim = _puppet.get_node("AnimationPlayer")
	var looks := _puppet.get_node_or_null(^"HumanAppearance") as HumanAppearance
	if looks != null:
		looks.face_life = face_life
		if walk_radius <= 0.0 and String(clip).begins_with(SEATED_CLIPS):
			looks.appearance_applied.connect(_measure_hands)
		looks.set_appearance(appearance())
	_playing = WALK_CLIP if walk_radius > 0.0 else clip
	if not _anim.has_animation(_playing):
		push_warning("Mannequin %s: no clip '%s'" % [name, _playing])
		return
	_anim.play(_playing)
	# Out of step with its neighbours: a crowd breathing in unison reads as a machine.
	_anim.seek(randf() * _anim.current_animation_length, true)
	# Not the walker: its body moves at WALK_SPEED, the clip must too or the feet slide.
	_anim.speed_scale = 1.0 if walk_radius > 0.0 else randf_range(0.9, 1.1)
	# One-shot clips (a celebration, a nod) loop too — without touching the SHARED library's loop mode.
	_anim.animation_finished.connect(func(_done: StringName) -> void: _anim.play(_playing))
	_angle = randf() * TAU
	set_process(walk_radius > 0.0)
	var on_screen := VisibleOnScreenNotifier3D.new()
	on_screen.aabb = AABB(Vector3(-1.0 - walk_radius, 0.0, -1.0 - walk_radius),
		Vector3(2.0 + 2.0 * walk_radius, 2.0, 2.0 + 2.0 * walk_radius))
	on_screen.screen_exited.connect(func() -> void:
		_anim.pause()
		if _hands != null:
			_hands.pause())
	on_screen.screen_entered.connect(func() -> void:
		_lay_hands()
		_anim.play(_playing))
	add_child(on_screen)
	if looks != null:
		var near := Timer.new()
		near.wait_time = NEAR_CHECK_S
		near.autostart = true
		near.timeout.connect(func() -> void:
			var camera := get_viewport().get_camera_3d()
			if camera != null and on_screen.is_on_screen():
				looks.near_eye(camera.global_position)
			_lay_hands())
		add_child(near)


## Who the figure is: its chosen look, or the random one drawn from its seed.
func appearance() -> CharacterAppearance:
	var chosen : CharacterAppearance = CharacterAppearance.decode(look) if look != "" else null
	if look != "" and chosen == null:
		push_warning("Mannequin %s: its look is not one, a random one instead" % name)
	return chosen if chosen != null else CharacterAppearance.from_uuid(look_seed if look_seed != "" else String(name))


## The body a seated figure has now: its hands go on those thighs.
func _measure_hands() -> void:
	var found : Array[Node] = _puppet.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return
	if _hands != null:
		_hands.remeasure(found[0] as Skeleton3D)
		return
	_hands = BodyHands.attach(found[0] as Skeleton3D)
	if _hands != null:
		_hands.pause()  # nobody has seen them yet: on its thighs from the first
		_lay_hands()
		_anim.mixer_applied.connect(func() -> void: _hands.drive(get_process_delta_time()))


## A seated figure's hands lie on its thighs once the camera is near enough to tell. They are moved as its clip plays: on screen.
func _lay_hands() -> void:
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if _hands != null:
		_hands.on_lap = camera != null and camera.global_position.distance_to(global_position) < LAP_NEAR_M


func _process(delta: float) -> void:
	_angle = fposmod(_angle + WALK_SPEED / walk_radius * delta, TAU)
	_puppet.position = Vector3(cos(_angle), 0.0, sin(_angle)) * walk_radius
	# Facing the way it walks: the tangent of the circle.
	var along := Vector3(-sin(_angle), 0.0, cos(_angle))
	_puppet.rotation.y = atan2(along.x, along.z)
