extends CharacterBody3D
## A passenger on foot in the shuttle, played on this machine only (the intro prototype has no server):
## walks with the game's move actions, looks with the mouse (a click takes it, ui_cancel gives it back),
## falls towards the cabin's floor. The shuttle stands still in the physics world (the universe moves
## around it), so its floor is always under -Y.
##
## It has the player's own body (human_puppet, in the look kept on this machine: CharacterStore), seen in
## first person with its head hidden as in the game, walking and running with the game's clips; and the
## game's footsteps on the cabin's metal floor. The body and the eye are drawn between two physics steps
## (the body moves 60 times a second, the picture more often: without it the view stuttered while walking).
##
## Also the observer of the client's sky (ClientSky): it stands under the planet, exposes `camera`, and
## its up_direction is the cabin's.
##
## It can sit (sit): the body in a seated clip fitted to the seat by its bones (ShuttleCabin's fitting), the
## eye in its head, the mouse turning the head only (the body stays on the seat); standing up (stand) puts
## it in the aisle. The scene decides when either may happen.

const CabinScript := preload("res://levels/intro_shuttle/shuttle_cabin.gd")

## Walking and running speeds (m/s).
const WALK_SPEED := 2.2
const RUN_SPEED := 4.5
const JUMP_SPEED := 3.6
## The cabin's artificial gravity (m/s²).
const GRAVITY := 9.81
## Eye height above the feet (m), and how far ahead of the body's axis (the game's HeadCam: the eye is not
## inside the neck); the capsule's size.
const EYE_HEIGHT := 1.62
const EYE_FORWARD := 0.12
const HEIGHT := 1.75
const RADIUS := 0.3
## Mouse sensitivity (radians per pixel).
const LOOK_SPEED := 0.0025
## The player's body and its clips (CharacterAnimationSet's names).
const PUPPET_SCENE := "res://scenes/_universe/characters/humanoids/human_puppet.tscn"
const CLIP_IDLE := &"ds_idle"
const CLIP_WALK := &"ds_walk_200"
const CLIP_WALK_BACK := &"Walk_Bwd"
const CLIP_WALK_LEFT := &"Walk_L"
const CLIP_WALK_RIGHT := &"Walk_R"
const CLIP_RUN := &"Sprint"
const CLIP_BLEND_S := 0.15
## The speed (m/s) the feet of each match, played at its own pace: the walk ahead, the ones back and sideways
## (CharacterAnimator.WALK_REF_SPEED), the run (the player's sprint).
const WALK_CLIP_SPEED := 2.0
const WALK_ASIDE_CLIP_SPEED := 1.0
const RUN_CLIP_SPEED := 5.0
## The head and the neck are shrunk to nothing in first person (CharacterAnimator.HEAD_HIDE_SCALE).
const HEAD_HIDE_SCALE := Vector3(0.001, 0.001, 0.001)
## The game's footsteps (SurfaceSounds), the family of the cabin's floor, and the player's own knobs.
const FOOTSTEPS := "res://scenes/common/footsteps.tres"
const JUMP_SOUND := "res://assets/_universe/audio/sfx/characters/male-jump.wav"
const FLOOR_FAMILY := &"metal"
const STEP_EVERY_M := 1.9
const STEP_DB := -10.0
const STEP_FALLOFF_M := 3.0
const STEP_DISTANCE_M := 25.0
const JUMP_DB := -8.0
## Seated: the clip, how far the head turns each way (degrees), the eye from the head's bone (m, the body's
## frame: up and ahead, the head is shrunk to nothing), the eye before the body is posed, and how many
## posed frames the body is fitted to the seat (the clip's first frames, and a body dressed late).
const CLIP_SEATED := &"Sitting_Idle"
const SEATED_YAW_DEG := 110.0
const SEATED_EYE_FROM_HEAD := Vector3(0.0, 0.06, -0.1)
const SEATED_EYE_DEFAULT := Vector3(0.0, 1.25, -0.05)
const SEATED_FIT_FRAMES := 12

var camera: Camera3D
## False while the scene drives the view (screenshots): no input is read.
var input_enabled: bool = true
## Added to the eye each frame, in the eye's own frame: the scene's shake (radians, x = pitch, z = roll).
var view_shake: Vector3 = Vector3.ZERO
## The head and the neck shrunk to nothing, as in first person. Off while another camera looks at the
## passenger (the intro's opening shot comes up behind them): a body without a head.
var head_hidden: bool = true
var _pitch: float = 0.0
var _visual: Node3D = null
var _anim: AnimationPlayer = null
var _skeleton: Skeleton3D = null
var _hands: BodyHands = null
var _head_bone: int = -1
var _neck_bone: int = -1
var _clip: StringName = &""
var _steps: SurfaceSounds = null
var _last_step: AudioStream = null
var _walked_m: float = 0.0
var _was_on_floor: bool = true
var _previous_position: Vector3 = Vector3.ZERO
var _current_position: Vector3 = Vector3.ZERO
var _wish: Vector2 = Vector2.ZERO
var _running: bool = false
var _shape: CollisionShape3D = null
var _puppet: Node3D = null
var _seated: bool = false
var _seat_row_z: float = 0.0
var _head_yaw: float = 0.0
var _seated_eye: Vector3 = SEATED_EYE_DEFAULT
var _fit_left: int = 0


func _init() -> void:
	name = "IntroWalker"
	collision_layer = 1 << (Globals.LAYER_PLAYER - 1)
	collision_mask = 1 << (Globals.LAYER_WORLD - 1)
	up_direction = Vector3.UP
	floor_snap_length = 0.3
	_shape = CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = RADIUS
	capsule.height = HEIGHT
	_shape.shape = capsule
	_shape.position = Vector3(0.0, HEIGHT * 0.5, 0.0)
	add_child(_shape)
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)
	camera = Camera3D.new()
	camera.near = 0.05
	camera.far = 1e13  # the player camera's: the planet and the star stay in view
	camera.position = Vector3(0.0, EYE_HEIGHT, -EYE_FORWARD)
	_visual.add_child(camera)


func _ready() -> void:
	camera.fov = SettingsManager.get_fov()
	camera.make_current()
	_steps = load(FOOTSTEPS) as SurfaceSounds
	_build_body()


## Stand at [param feet] (parent-local) looking at [param target] (parent-local), at once.
func place(feet: Vector3, target: Vector3) -> void:
	stand(feet)  # off the seat first, if on it
	var eye: Vector3 = feet + Vector3(0.0, EYE_HEIGHT, 0.0)
	var to: Vector3 = target - eye
	var flat := Vector3(to.x, 0.0, to.z)
	transform = Transform3D(Basis.looking_at(flat if flat.length_squared() > 1e-6 else Vector3.FORWARD, Vector3.UP), feet)
	_pitch = atan2(to.y, flat.length())
	velocity = Vector3.ZERO
	_previous_position = position
	_current_position = position
	_visual.position = Vector3.ZERO
	_aim_camera()


## Seated at [param seat] (parent-local: the seat's centre on the floor, facing its -Z), at once. The body
## is fitted to the seat over its next posed frames; [param row_z] is the seat row's z (ShuttleCabin).
func sit(seat: Transform3D, row_z: float) -> void:
	_seated = true
	_seat_row_z = row_z
	transform = seat
	_head_yaw = 0.0
	_pitch = 0.0
	velocity = Vector3.ZERO
	_shape.disabled = true
	_previous_position = position
	_current_position = position
	_visual.position = Vector3.ZERO
	if _puppet != null:
		_puppet.position = Vector3.ZERO
	_fit_left = SEATED_FIT_FRAMES
	_wish = Vector2.ZERO
	_show_clip(CLIP_SEATED, 1.0, 0.0)
	_aim_camera()


## On the feet at [param feet] (parent-local), looking where the head looked.
func stand(feet: Vector3) -> void:
	if not _seated:
		return
	_seated = false
	var facing: Basis = transform.basis * Basis(Vector3.UP, _head_yaw)
	_head_yaw = 0.0
	transform = Transform3D(facing, feet)
	_shape.disabled = false
	_previous_position = position
	_current_position = position
	_visual.position = Vector3.ZERO
	if _puppet != null:
		_puppet.position = Vector3.ZERO
	camera.position = Vector3(0.0, EYE_HEIGHT, -EYE_FORWARD)
	_show_clip(CLIP_IDLE, 1.0)
	_aim_camera()


func is_seated() -> bool:
	return _seated


func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed("ui_cancel") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		get_viewport().set_input_as_handled()  # the first Esc gives the mouse back, the next one skips
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var motion := event as InputEventMouseMotion
		if _seated:
			var reach: float = deg_to_rad(SEATED_YAW_DEG)
			_head_yaw = clampf(_head_yaw - motion.relative.x * LOOK_SPEED, -reach, reach)
		else:
			rotate_y(-motion.relative.x * LOOK_SPEED)
		_pitch = clampf(_pitch - motion.relative.y * LOOK_SPEED, deg_to_rad(-85.0), deg_to_rad(85.0))


func _physics_process(delta: float) -> void:
	if _seated:
		_wish = Vector2.ZERO
		_running = false
		return
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	_wish = Vector2.ZERO
	_running = false
	if input_enabled:
		_wish = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
		_running = Input.is_action_pressed("sprint") and _wish.y < -0.1
		if Input.is_action_just_pressed("jump") and is_on_floor():
			velocity.y = JUMP_SPEED
			_play(load(JUMP_SOUND) as AudioStream, JUMP_DB, 1.0)
	var move: Vector3 = (transform.basis * Vector3(_wish.x, 0.0, _wish.y)) * (RUN_SPEED if _running else WALK_SPEED)
	velocity.x = move.x
	velocity.z = move.z
	var before: Vector3 = position
	move_and_slide()
	_previous_position = _current_position
	_current_position = position
	_update_steps(Vector2(position.x - before.x, position.z - before.z).length())


## The body and the eye between the last two physics steps, the clip the keys ask for, the eye's aim.
func _process(_delta: float) -> void:
	if _seated:
		camera.position = _seated_eye
		_aim_camera()
		return
	var shown: Vector3 = _previous_position.lerp(_current_position, Engine.get_physics_interpolation_fraction())
	_visual.position = transform.basis.inverse() * (shown - position)
	_aim_camera()
	_update_clip()


func _aim_camera() -> void:
	camera.rotation = Vector3(_pitch + view_shake.x, _head_yaw + view_shake.y, view_shake.z)


## One footstep per STEP_EVERY_M walked on the floor, and one on landing (the game's PlayerClient rule).
func _update_steps(walked_m: float) -> void:
	var on_floor: bool = is_on_floor()
	if on_floor and not _was_on_floor:
		_step()
	_was_on_floor = on_floor
	if not on_floor:
		return
	_walked_m += walked_m
	if _walked_m >= STEP_EVERY_M:
		_walked_m = 0.0
		_step()


func _step() -> void:
	if _steps == null or not input_enabled:
		return
	var sample: AudioStream = _steps.pick(FLOOR_FAMILY, _last_step)
	_last_step = sample
	_play(sample, STEP_DB, _steps.random_pitch())


func _play(sample: AudioStream, db: float, pitch: float) -> void:
	Sfx3D.play_pitched(self, sample, db, STEP_FALLOFF_M, STEP_DISTANCE_M, Sfx3D.Attenuation.VERY_SHORT, pitch)


## The player's body under the eye: the look kept on this machine, else the default one.
func _build_body() -> void:
	var packed := load(PUPPET_SCENE) as PackedScene
	if packed == null:
		return
	var puppet: Node3D = packed.instantiate()
	puppet.name = "Puppet"
	puppet.rotation.y = PI  # the model faces +Z, the body -Z (player.tscn)
	_visual.add_child(puppet)
	_puppet = puppet
	var looks := puppet.get_node_or_null(^"HumanAppearance") as HumanAppearance
	if looks != null:
		var look: CharacterAppearance = CharacterStore.saved()
		looks.set_appearance(look if look != null else CharacterAppearance.preset("default_male"))
		looks.appearance_applied.connect(_find_bones)
	_anim = puppet.get_node_or_null(^"AnimationPlayer") as AnimationPlayer
	if _anim == null:
		return
	_find_bones()
	# After the clip has posed the skeleton, each frame: a clip that keys the head's scale would bring it back.
	_anim.mixer_applied.connect(_hide_head)
	_anim.mixer_applied.connect(_follow_seated_pose)
	_anim.mixer_applied.connect(_drive_hands)
	_show_clip(CLIP_SEATED if _seated else CLIP_IDLE, 1.0, 0.0)


## Seated, after each pose: the body fitted to the seat (its first posed frames), the eye in the head.
func _follow_seated_pose() -> void:
	if not _seated or _skeleton == null or _puppet == null:
		return
	var to_walker: Transform3D = global_transform.affine_inverse()
	if _fit_left > 0:
		_fit_left -= 1
		# The fitting reads the bones in the seat's frame: the walker's own, its -Z the seat's front.
		var move: Vector3 = CabinScript.seat_move(_skeleton, to_walker, _seat_row_z - position.z)
		_puppet.position += move
	if _head_bone != -1:
		var head: Vector3 = to_walker * (_skeleton.global_transform * _skeleton.get_bone_global_pose(_head_bone).origin)
		_seated_eye = head + SEATED_EYE_FROM_HEAD


## Seated, the hands on the thighs, which the clip has them inside of.
func _drive_hands() -> void:
	if _hands != null:
		_hands.on_lap = _seated
		_hands.drive(get_process_delta_time())


func _find_bones() -> void:
	_fit_left = SEATED_FIT_FRAMES if _seated else 0
	_skeleton = null
	var posed: Node = _anim.get_node_or_null(_anim.root_node)
	if posed == null:
		return
	var found: Array[Node] = posed.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return
	_skeleton = found[0] as Skeleton3D
	if _hands == null:
		_hands = BodyHands.attach(_skeleton)
	else:
		_hands.remeasure(_skeleton)
	_head_bone = _bone([&"Head", &"head"])
	_neck_bone = _bone([&"Neck", &"neck"])


func _bone(names: Array[StringName]) -> int:
	for bone_name: StringName in names:
		var index: int = _skeleton.find_bone(bone_name)
		if index != -1:
			return index
	return -1


func _hide_head() -> void:
	if _skeleton == null:
		return
	# The clips do not key these scales: what is set here stays until set again, both ways.
	var head_scale: Vector3 = HEAD_HIDE_SCALE if head_hidden else Vector3.ONE
	if _head_bone != -1:
		_skeleton.set_bone_pose_scale(_head_bone, head_scale)
	if _neck_bone != -1:
		_skeleton.set_bone_pose_scale(_neck_bone, head_scale)


## Idle, walking (ahead, back or sideways) or running, each clip played at the speed of the feet.
func _update_clip() -> void:
	if _anim == null:
		return
	if _wish.length_squared() < 0.04 or not is_on_floor():
		_show_clip(CLIP_IDLE, 1.0)
	elif _running:
		_show_clip(CLIP_RUN, RUN_SPEED / RUN_CLIP_SPEED)
	elif absf(_wish.x) > absf(_wish.y):
		_show_clip(CLIP_WALK_RIGHT if _wish.x > 0.0 else CLIP_WALK_LEFT, WALK_SPEED / WALK_ASIDE_CLIP_SPEED)
	elif _wish.y > 0.0:
		_show_clip(CLIP_WALK_BACK, WALK_SPEED / WALK_ASIDE_CLIP_SPEED)
	else:
		_show_clip(CLIP_WALK, WALK_SPEED / WALK_CLIP_SPEED)


func _show_clip(clip: StringName, speed: float, blend_s: float = CLIP_BLEND_S) -> void:
	if _anim == null:
		return
	_anim.speed_scale = speed
	if clip == _clip or not _anim.has_animation(clip):
		return
	_anim.play(clip, blend_s)
	_clip = clip
