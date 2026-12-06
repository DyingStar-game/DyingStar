extends Node3D

## Plays a motion capture on our character, to judge it before it goes anywhere near the library: a FlowHMR
## capture (SMPL-H .npz) or multi-camera keypoints (.npz from tools/character/mocap/triangulate.py).
##
## Run the scene (F6) after setting npz_path or keypoints_path in the Inspector, or from a shell:
##   godot --path . res://test/animation/flowhmr_preview.tscn -- --npz=/path/to/capture.npz
##   godot --path . res://test/animation/flowhmr_preview.tscn -- --keypoints=/path/to/take_kp3d.npz --show-points
## --loop-blend=0.3 eases a looping keypoints take's last 0.3 s into its first frame, --steady-hands holds
## the fingers, wrists and forearm twists at their mean.
## Add --in-place to drop the travel, --save=res://...res to keep the converted Animation,
## --finger-strength=0..1 to dose the fingers, --focus=RightHand --distance=0.6 to frame a hand, --yaw=0 to face it.
## --view-calibration=<calibration.json> --view-camera=cam2 films a keypoints take (not in place) from where that
## camera of the calibration stood, with its focal length and principal point, on a magenta background:
## tools/character/mocap/model_overlay.py lays it over that camera's (undistorted) video.
## --grip=45 (or --grip=45,30: left, right) closes the hands that much beyond rest instead of measuring them.
## --quit-at-end closes Godot once the clip has played, so a video can be recorded with Godot's Movie Maker:
##   godot --path . --write-movie /tmp/take.avi --resolution 1280x720 res://test/animation/flowhmr_preview.tscn -- \
##       --keypoints=/path/to/take_kp3d.npz --quit-at-end

const FlowHmrMotion := preload("res://test/animation/flowhmr_motion.gd")
const KeypointsMotion := preload("res://test/animation/keypoints_motion.gd")
const BODY_SCENE := preload("res://assets/_universe/characters/humanoids/man_ddurieux.glb")

## Absolute path (or res:// / user://) of the FlowHMR .npz to play. `--npz=` on the command line wins.
@export_global_file("*.npz") var npz_path: String = ""
## Absolute path of a multi-camera keypoints .npz (<take>_kp3d.npz) to play instead; `--keypoints=` wins.
@export_global_file("*.npz") var keypoints_path: String = ""
## Keypoints only: seconds (s) at the end of a looping take eased into its first frame, so the loop does not
## jump. 0 = play the frames as triangulated; higher = a softer but longer correction.
@export_range(0.0, 2.0) var loop_blend_s: float = 0.3
## Keypoints only: head pitch correction (deg); raise it if the capture looks at the floor, lower it if it
## looks at the sky.
@export_range(-30.0, 30.0) var keypoints_head_pitch_up_deg: float = 0.0
## Keypoints only: draw the triangulated points beside the character (1 m to its right, scaled to it), to
## tell a capture error from a retargeting one.
@export var show_points: bool = false
## Keypoints only: the fingers and wrists hold their mean rotation over the clip, the forearms their mean twist,
## instead of following the hands' points. Use it when the hands barely move (idles) or their points are noisy:
## still hands beat trembling ones.
@export var steady_hands: bool = false
## Drop the pelvis' travel across the floor (keeps its height and sway), as a game clip driven by the
## character controller needs. Off shows the capture as filmed.
@export var in_place: bool = false
## Where to save the converted Animation (.res / .tres); empty = do not save.
@export var save_path: String = ""
## Camera distance (m) from the character's hips: lower = closer view of hands and feet.
@export var camera_distance: float = 2.2
## Camera bearing around the character (deg): 0 = facing it, 35 = three-quarter view from its left.
@export var camera_yaw_deg: float = 35.0
## Orbit speed of the camera around the character (deg/s); 0 keeps a fixed view.
@export var orbit_deg_per_s: float = 0.0
## How much of the captured finger motion is played, 0..1: 0 = the character's own rest hand, 1 = the
## capture verbatim. Lower it if fingers close too far into the palm.
@export_range(0.0, 1.0) var finger_strength: float = 1.0
## Extra upward pitch (deg) given to the head: SMPL's zero-pose head looks up, ours looks level. Raise it
## if captures look at the floor, lower it if they look at the sky.
@export_range(-30.0, 30.0) var head_pitch_up_deg: float = FlowHmrMotion.SMPL_HEAD_PITCH_UP_DEG
## Bone the camera looks at ("Hips" = whole body; "RightHand" / "LeftHand" with a short distance to
## judge the fingers).
@export var focus_bone: StringName = &"Hips"
## Close Godot when the clip has played once (to record it with --write-movie).
@export var quit_at_end: bool = false
## Keypoints only: grip of the left (x) and right (y) hand, degrees of curl beyond the rest hand (45 holds a
## box); negative = measured on the capture (in 1080p the finger points cannot tell a hand holding something
## from a relaxed one). `--grip=45` or `--grip=45,30` on the command line.
@export var grip_deg: Vector2 = Vector2(-1.0, -1.0)
## Keypoints only: calibration.json of the take's cameras; with view_camera, the view is that camera's.
@export_global_file("*.json") var view_calibration: String = ""
## Keypoints only: name of the calibrated camera (cam1...) to film from, on a magenta background (for
## model_overlay.py); empty = the orbiting preview camera.
@export var view_camera: String = ""

var _camera: Camera3D
var _focus: int = -1
var _skeleton: Skeleton3D
var _orbit: float = 0.0
var _player: AnimationPlayer
var _points: MultiMeshInstance3D
var _points_capture: RefCounted
var _points_result: RefCounted
var _last_position: float = 0.0
var _fixed_view: bool = false


func _ready() -> void:
	_read_command_line()
	var body: Node3D = BODY_SCENE.instantiate()
	body.name = "Body"
	add_child(body)
	_skeleton = body.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	_focus = maxi(0, _skeleton.find_bone(focus_bone))
	_orbit = camera_yaw_deg
	_build_stage()

	var prefix: String = String(body.get_path_to(_skeleton))
	var result = _convert_keypoints(prefix) if keypoints_path != "" else _convert_flowhmr(prefix)
	if result == null:
		return
	if save_path != "":
		var status: int = ResourceSaver.save(result.animation, save_path)
		print("FLOWHMR saved %s (%s)" % [save_path, error_string(status)])

	var library: AnimationLibrary = AnimationLibrary.new()
	library.add_animation(&"capture", result.animation)
	var player: AnimationPlayer = AnimationPlayer.new()
	add_child(player)
	player.root_node = player.get_path_to(body)
	player.add_animation_library(&"flowhmr", library)
	player.play(&"flowhmr/capture")
	_player = player


func _convert_flowhmr(prefix: String) -> RefCounted:
	var capture = FlowHmrMotion.load_capture(npz_path)
	if capture.error != "":
		push_error("[FlowHMR] %s" % capture.error)
		print("FLOWHMR error: %s" % capture.error)
		return null
	var result = FlowHmrMotion.convert(capture, _skeleton, prefix, in_place, finger_strength, head_pitch_up_deg)
	if result.error != "":
		push_error("[FlowHMR] %s" % result.error)
		print("FLOWHMR error: %s" % result.error)
		return null
	print("FLOWHMR %d frames @ %.0f fps (%.2f s), %d bones mapped (fingers %.2f), height scale %.3f, travel %.2f m, prefix '%s'"
			% [result.frames, result.fps, result.animation.length, result.mapped_bones, finger_strength, result.height_scale,
			result.travel_m, prefix])
	return result


func _convert_keypoints(prefix: String) -> RefCounted:
	var capture = KeypointsMotion.load_capture(keypoints_path)
	if capture.error != "":
		push_error("[Mocap] %s" % capture.error)
		print("MOCAP error: %s" % capture.error)
		return null
	var result = KeypointsMotion.convert(capture, _skeleton, prefix, in_place, finger_strength,
			keypoints_head_pitch_up_deg, loop_blend_s, steady_hands, grip_deg)
	if result.error != "":
		push_error("[Mocap] %s" % result.error)
		print("MOCAP error: %s" % result.error)
		return null
	var missing: String = ", ".join(result.missing) if not result.missing.is_empty() else "none"
	print("MOCAP %d frames @ %.0f fps (%.2f s), loop %s (gap %.1f deg on %s), %d bones, height scale %.3f, travel %.2f m, never seen: %s"
			% [result.frames, result.fps, result.animation.length, capture.loop, result.loop_gap_deg, result.loop_gap_bone, result.mapped_bones,
			result.height_scale, result.travel_m, missing])
	var limited: Array = result.limited.keys()
	limited.sort_custom(func(x, y): return result.limited[x][0] > result.limited[y][0])
	for bone_name in limited.slice(0, 12):
		var entry: Array = result.limited[bone_name]
		print("MOCAP limited %-22s %4d frames (%3.0f %%), up to %.0f deg past the joint (flexion %d, side %d, twist %d)"
				% [bone_name, entry[0], 100.0 * entry[0] / result.frames, entry[1], entry[2][0], entry[2][1], entry[2][2]])
	if show_points:
		_build_points(capture, result)
	if view_camera != "":
		_place_calibrated_camera(result)
	return result


## The camera where the calibration's camera stood, seeing what it saw: same pose, focal length and principal
## point (no lens distortion: model_overlay.py undistorts the video instead).
func _place_calibrated_camera(result: RefCounted) -> void:
	var data = JSON.parse_string(FileAccess.get_file_as_string(view_calibration))
	if not (data is Dictionary):
		push_error("[Mocap] cannot read %s" % view_calibration)
		return
	var chosen: Dictionary = {}
	for camera in data["cameras"]:
		if camera["name"] == view_camera:
			chosen = camera
	if chosen.is_empty():
		push_error("[Mocap] no camera %s in %s" % [view_camera, view_calibration])
		return
	var r: Array = chosen["rvec"]
	var t: Array = chosen["tvec"]
	var k: Array = chosen["K"]
	var rvec: Vector3 = Vector3(r[0], r[1], r[2])
	# OpenCV world -> camera rotation (x right, y down, z forward); its transpose turns camera axes into world ones.
	var world_to_camera: Basis = Basis() if rvec.length() < 1e-12 else Basis(rvec.normalized(), rvec.length())
	var camera_to_world: Basis = world_to_camera.transposed()
	var centre: Vector3 = -(camera_to_world * Vector3(t[0], t[1], t[2]))
	var axes: Basis = Basis(camera_to_world * Vector3.RIGHT, camera_to_world * Vector3.UP * -1.0,
			camera_to_world * Vector3.BACK * -1.0)
	var to_skeleton: Transform3D = result.capture_to_skeleton
	var skeleton_global: Transform3D = _skeleton.global_transform
	var basis: Basis = (skeleton_global.basis.orthonormalized() * result.capture_to_rig * axes).orthonormalized()
	_camera.global_transform = Transform3D(basis, skeleton_global * (to_skeleton * centre))
	var width: float = float(chosen["width"])
	var height: float = float(chosen["height"])
	var fx: float = float(k[0][0])
	var fy: float = float(k[1][1])
	var near: float = 0.05
	var offset: Vector2 = Vector2((width * 0.5 - float(k[0][2])) / fx, -(height * 0.5 - float(k[1][2])) / fy) * near
	_camera.keep_aspect = Camera3D.KEEP_HEIGHT
	_camera.set_frustum(height / fy * near, offset, near, 100.0)
	_fixed_view = true
	for child in get_children():
		if child is MeshInstance3D:
			(child as MeshInstance3D).visible = false
		elif child is WorldEnvironment:
			(child as WorldEnvironment).environment.background_color = Color(1.0, 0.0, 1.0)
	print("MOCAP view from %s at %s (window %dx%d)" % [view_camera, _camera.global_position, width, height])


## Spheres on the triangulated points, scaled like the character and set 1 m to its right.
func _build_points(capture: RefCounted, result: RefCounted) -> void:
	_points_capture = capture
	_points_result = result
	var sphere: SphereMesh = SphereMesh.new()
	sphere.radius = 0.012
	sphere.height = 0.024
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = Color(1.0, 0.55, 0.1)
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sphere.material = material
	var multimesh: MultiMesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = sphere
	multimesh.instance_count = KeypointsMotion.POINT_COUNT
	_points = MultiMeshInstance3D.new()
	_points.multimesh = multimesh
	add_child(_points)


func _update_points() -> void:
	if _points == null or _player == null or not _player.is_playing():
		return
	var capture = _points_capture
	var count: int = KeypointsMotion.POINT_COUNT
	var frame: int = clampi(int(round(_player.current_animation_position * capture.fps)), 0, capture.frames - 1)
	var base: int = frame * count
	var hips_frame: int = base if in_place else 0
	var hips: Vector3 = (capture.points[hips_frame + KeypointsMotion.L_HIP] + capture.points[hips_frame + KeypointsMotion.R_HIP]) * 0.5
	hips.y = 0.0
	var to_rig: Basis = _points_result.capture_to_rig
	var scale: float = _points_result.height_scale
	for k in count:
		var p: Vector3 = Vector3(0.0, -100.0, 0.0)
		if capture.valid[base + k] == 1 and _fixed_view:
			# Filmed from a calibrated camera: the points where they were triangulated, over the person.
			p = _points_result.capture_to_skeleton * capture.points[base + k]
		elif capture.valid[base + k] == 1:
			p = to_rig * (capture.points[base + k] - hips) * scale + Vector3(-1.0, 0.0, 0.0)
		_points.multimesh.set_instance_transform(k, Transform3D(Basis(), _skeleton.to_global(p)))


func _process(delta: float) -> void:
	_update_points()
	if quit_at_end and _player != null:
		var position: float = _player.current_animation_position
		if position < _last_position or not _player.is_playing():
			get_tree().quit()
			return
		_last_position = position
	if _camera == null or _skeleton == null:
		return
	if _fixed_view:
		return
	_orbit += orbit_deg_per_s * delta
	var target: Vector3 = _skeleton.to_global(_skeleton.get_bone_global_pose(_focus).origin)
	var offset: Vector3 = Vector3(sin(deg_to_rad(_orbit)), 0.25, cos(deg_to_rad(_orbit))).normalized()
	_camera.look_at_from_position(target + offset * camera_distance, target)


func _read_command_line() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--npz="):
			npz_path = arg.trim_prefix("--npz=")
		elif arg.begins_with("--keypoints="):
			keypoints_path = arg.trim_prefix("--keypoints=")
		elif arg.begins_with("--loop-blend="):
			loop_blend_s = float(arg.trim_prefix("--loop-blend="))
		elif arg == "--show-points":
			show_points = true
		elif arg == "--steady-hands":
			steady_hands = true
		elif arg == "--in-place":
			in_place = true
		elif arg.begins_with("--grip="):
			var values: PackedStringArray = arg.trim_prefix("--grip=").split(",")
			grip_deg = Vector2(float(values[0]), float(values[values.size() - 1]))
		elif arg == "--quit-at-end":
			quit_at_end = true
		elif arg.begins_with("--view-calibration="):
			view_calibration = arg.trim_prefix("--view-calibration=")
		elif arg.begins_with("--view-camera="):
			view_camera = arg.trim_prefix("--view-camera=")
		elif arg.begins_with("--save="):
			save_path = arg.trim_prefix("--save=")
		elif arg.begins_with("--finger-strength="):
			finger_strength = float(arg.trim_prefix("--finger-strength="))
		elif arg.begins_with("--focus="):
			focus_bone = StringName(arg.trim_prefix("--focus="))
		elif arg.begins_with("--head-pitch="):
			head_pitch_up_deg = float(arg.trim_prefix("--head-pitch="))
			keypoints_head_pitch_up_deg = head_pitch_up_deg
		elif arg.begins_with("--yaw="):
			camera_yaw_deg = float(arg.trim_prefix("--yaw="))
		elif arg.begins_with("--distance="):
			camera_distance = float(arg.trim_prefix("--distance="))


func _build_stage() -> void:
	var env: WorldEnvironment = WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.32, 0.36, 0.42)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.6, 0.6, 0.65)
	add_child(env)
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, 30.0, 0.0)
	sun.shadow_enabled = true
	add_child(sun)
	var floor_mesh: MeshInstance3D = MeshInstance3D.new()
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(12.0, 12.0)
	var floor_material: StandardMaterial3D = StandardMaterial3D.new()
	floor_material.albedo_color = Color(0.55, 0.55, 0.5)
	plane.material = floor_material
	floor_mesh.mesh = plane
	add_child(floor_mesh)
	_camera = Camera3D.new()
	add_child(_camera)
	_camera.make_current()
