extends Node3D
## The trails a ship's engines leave behind it (Godot's Trail3D): a pale streak out of each nozzle, drawn
## additively (bright on the dark of space), thinning and fading towards its end; longer as the thrust rises,
## drawn back to nothing with the engines off. Visual only, client side: a ship's owner gives the nozzles'
## mouths (its own frame) and drives it with set_thrust, or gives thrust_source. Used by the intro's shuttle
## and the game's spaceship.
##
## Why it is not a plain Trail3D under the ship: a Trail3D keeps its points in the WORLD's coordinates (it
## reads its global transform, Godot 4.8's scene/3d/trail_3d.cpp). Ours never hold still in them: the intro
## moves the universe around a shuttle that stays at the origin (no trail at all), and in the game a ship
## rides a planet that moves (the trail would draw the planet's motion). So each Trail3D runs in a space of
## its own whose "global" is the ship's parent frame (a top-level root kept at the identity, its emitters
## placed where the nozzles are IN that frame): its points stay put on the planet, as a trail's should. The
## Trail3D itself is drawn by no camera (layers 0); its mesh (get_base) is drawn by a RenderingServer
## instance of ours, placed each frame where that emitter is in the real world.

## Under this thrust (0..1) the trails draw back to nothing; how fast they grow or draw back (m/s).
const THRUST_MIN := 0.05
const LENGTH_RATE_M_S := 60.0
## Colour at the nozzle and towards the end (additive: its brightness is its light).
const HEAD_COLOUR := Color(0.85, 0.9, 1.0, 1.0)
const TAIL_COLOUR := Color(0.35, 0.5, 0.9, 0.0)
## Runs after the rest of the frame's processing: the ship and its frame are where they will be drawn.
const LATE_PRIORITY := 1000

## The nozzles' mouths, in the ship's frame (this node's parent) (m).
var mouths: Array[Vector3] = []
## Width at the nozzle (m), and the trail's length at full thrust and at the least (m).
var width_m: float = 1.2
var length_full_m: float = 80.0
var length_least_m: float = 15.0
## Where the thrust (0..1) is read each frame, if set; else set_thrust gives it.
var thrust_source: Callable
## Drawn straight out of the nozzles, back along the ship's own axis, at the speed it goes (true), rather than
## along the way it really took (false): a ship whose nose is not held along its way (the intro's shuttle,
## pitched and rolled for the picture) then still shows its jets in line with its nozzles.
var along_axis: bool = false

var _space: Node3D = null  # the trails' own space: its global is the ship's parent frame
var _trails: Array[Trail3D] = []
var _shown: Array[RID] = []  # the instances drawing each trail's mesh in the world
var _length: float = 0.0
var _target: float = 0.0
var _travel := Transform3D.IDENTITY  # along_axis: the ship's place in the trails' space
var _last_at := Vector3.ZERO  # along_axis: where the ship was in its frame
var _has_last: bool = false


func _ready() -> void:
	if name.is_empty() or name.begins_with("@"):
		name = "EngineTrails"
	process_priority = LATE_PRIORITY
	_space = Node3D.new()
	_space.name = "TrailSpace"
	_space.top_level = true
	add_child(_space)
	_space.global_transform = Transform3D.IDENTITY
	var width := Curve.new()
	width.add_point(Vector2(0.0, 1.0))
	width.add_point(Vector2(1.0, 0.15))
	var colours := Gradient.new()
	colours.set_color(0, HEAD_COLOUR)
	colours.set_color(1, TAIL_COLOUR)
	for i in mouths.size():
		var trail := Trail3D.new()
		trail.width = width_m
		trail.width_curve = width
		trail.color_gradient = colours
		trail.mesh_alignment = Trail3D.MESH_ALIGNMENT_BILLBOARD
		trail.material_mode = Trail3D.MATERIAL_MODE_ADD
		trail.limit_mode = Trail3D.LIMIT_MODE_MAX_LENGTH
		trail.max_length = 0.0
		trail.min_section_length = maxf(width_m, 0.5)
		trail.layers = 0  # seen by no camera: the instance below draws its mesh
		trail.emitting = true  # always: their length says how much shows
		_space.add_child(trail)
		_trails.append(trail)
		var shown: RID = RenderingServer.instance_create2(trail.get_base(), get_world_3d().scenario)
		RenderingServer.instance_geometry_set_cast_shadows_setting(shown, RenderingServer.SHADOW_CASTING_SETTING_OFF)
		_shown.append(shown)
	_follow()


func _exit_tree() -> void:
	for shown: RID in _shown:
		RenderingServer.free_rid(shown)
	_shown.clear()


## The engines at [param thrust] (0..1): the trails grow with it, and draw back to nothing under THRUST_MIN.
func set_thrust(thrust: float) -> void:
	_target = lerpf(length_least_m, length_full_m, clampf(thrust, 0.0, 1.0)) if thrust > THRUST_MIN else 0.0


func _process(delta: float) -> void:
	if thrust_source.is_valid():
		set_thrust(float(thrust_source.call()))
	if not is_equal_approx(_length, _target):
		_length = move_toward(_length, _target, LENGTH_RATE_M_S * delta)
		for trail: Trail3D in _trails:
			trail.max_length = _length
	_follow()


## Each emitter where its nozzle is in the ship's parent frame, and its drawn mesh where that is in the world.
func _follow() -> void:
	var ship := get_parent() as Node3D
	var frame := ship.get_parent() as Node3D if ship != null else null
	if frame == null or _shown.is_empty():
		return
	var to_frame: Transform3D = frame.global_transform.affine_inverse() * ship.global_transform
	var in_space: Transform3D = to_frame
	if along_axis:
		# As far as it went in its frame, but straight ahead (-Z), its turns kept.
		var went: float = _last_at.distance_to(to_frame.origin) if _has_last else 0.0
		_last_at = to_frame.origin
		_has_last = true
		_travel = Transform3D(to_frame.basis, _travel.origin - to_frame.basis.z.normalized() * went)
		in_space = _travel
	# From the trails' space to the world: through the ship, which is where the nozzles are in both.
	var to_world: Transform3D = ship.global_transform * in_space.affine_inverse()
	for i in _trails.size():
		var at: Transform3D = in_space * Transform3D(Basis.IDENTITY, mouths[i])
		_trails[i].transform = at
		RenderingServer.instance_set_transform(_shown[i], to_world * at)
