extends Node
## Probe: where the first-person camera sits against the body's real eyes (the midpoint of its pupils), for
## short, average and tall bodies, standing, crouched, prone and seated (driver / passenger). Prints "PROBE"
## lines, in cm, in the Player's frame (+Y up, -Z forward); "old" is the placement before the camera was
## taken from the eyes (the scene's pivot shifted by the head's rest), "new" is CharacterAnimator.eye_point
## on a collapsed head and neck, as our own avatar has them.
## Run: godot --headless --path . res://test/perf/eye_height_probe.tscn

const PUPPET := preload("res://scenes/_universe/characters/humanoids/human_puppet.tscn")
const OLD_PIVOT := Vector3(0.0, 1.6171072927820462, -0.08563378561503883)  # player.tscn CameraPivot
const OLD_FORWARD := 0.12
const OLD_SEAT_EYE := 0.02  # player.tscn's seat_eye_height
const OLD_PASSENGER := 0.05  # player.tscn's passenger_eye_offset
const HIDE_SCALE := Vector3(0.001, 0.001, 0.001)


func _ready() -> void:
	var holder := Node3D.new()  # stands for the Player: the puppet is rotated in it as in player.tscn
	add_child(holder)
	var bodies: Array = [["template", -1.0, null]]
	for gender: String in ["default_male", "default_female"]:
		for h: float in [0.0, 0.5, 1.0]:
			var look := CharacterAppearance.preset(gender)
			look.macros["height"] = h
			look.canonicalise()
			bodies.append([gender, h, look])
	var worst_old: float = 0.0
	var worst_new: float = 0.0
	for entry: Array in bodies:
		var puppet: Node3D = PUPPET.instantiate()
		puppet.transform = Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO)
		holder.add_child(puppet)
		var worst: Vector2 = _measure(holder, puppet, entry[0], entry[1], entry[2])
		worst_old = maxf(worst_old, worst.x)
		worst_new = maxf(worst_new, worst.y)
		holder.remove_child(puppet)
		puppet.free()
	print("PROBE worst height gap, standing / crouched / prone / seated: old %.1f cm, new %.1f cm" % [
			worst_old * 100.0, worst_new * 100.0])
	get_tree().quit()


## Returns the worst |height gap| (m) of the old and of the new placement over the poses.
func _measure(holder: Node3D, puppet: Node3D, label: String, h: float, look: CharacterAppearance) -> Vector2:
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	var anim: AnimationPlayer = puppet.get_node("AnimationPlayer")
	var animator: Node = puppet.get_node("CharacterAnimator")
	var skeleton: Skeleton3D = _skeleton_of(puppet)
	var head: int = skeleton.find_bone("Head")
	var neck: int = skeleton.find_bone("Neck")
	var template_head: Vector3 = skeleton.get_bone_global_rest(head).origin
	var pupil_in_head: Vector3 = animator.TEMPLATE_EYE_IN_HEAD
	if look != null:
		looks.set_appearance_now(look)
		pupil_in_head = skeleton.get_meta(&"eye_in_head")
	# The animator's own measuring code, on this puppet (what setup() would have wired).
	animator._player = holder
	animator._skeleton = skeleton
	animator._head_bone = head
	animator._puppet = puppet
	animator._puppet_base_position = Vector3.ZERO
	animator._puppet_base_basis = puppet.basis
	animator._read_eye()
	var head_rest: Transform3D = skeleton.get_bone_global_rest(head)
	var moved: Vector3 = head_rest.origin - template_head
	var old_base: Vector3 = OLD_PIVOT + Vector3(0.0, (holder.global_basis.inverse() * (skeleton.global_basis * moved)).y, 0.0)
	print("PROBE ---- %s height %.1f | hips %.3f m | eye_in_head %s cm | rest eye %s" % [label, h,
			skeleton.motion_scale, _cm(pupil_in_head), _cm(animator._rest_eye())])
	var clips: CharacterAnimationSet = animator.anim_set
	var stand_new := Vector3.ZERO
	var stand_head := Vector3.ZERO
	var worst := Vector2.ZERO
	for pose: Array in [["stand", clips.idle], ["walk", clips.walk_fwd], ["run", clips.run_fwd],
			["crouch", clips.crouch_idle], ["prone", clips.prone_idle],
			["driver", clips.sit_driving], ["passenger", clips.sit_passenger]]:
		var seated: bool = pose[0] == "driver" or pose[0] == "passenger"
		puppet.position = animator.seated_puppet_offset if seated else Vector3.ZERO
		anim.play(pose[1])
		anim.seek(0.0, true)
		skeleton.set_bone_pose_scale(head, Vector3.ONE)
		skeleton.set_bone_pose_scale(neck, Vector3.ONE)
		var to_player: Transform3D = holder.global_transform.affine_inverse() * skeleton.global_transform
		var head_pose: Transform3D = skeleton.get_bone_global_pose(head)
		var pupil: Vector3 = to_player * (head_pose * pupil_in_head)  # the true eyes, head uncollapsed
		var head_now: Vector3 = to_player * head_pose.origin
		# Now as our own avatar: head and neck collapsed, the look added on top of the clip's head.
		animator._head_animated = skeleton.get_bone_pose_rotation(head)
		skeleton.set_bone_pose_rotation(head, animator._head_animated * Quaternion(Vector3.RIGHT, 0.4))
		skeleton.set_bone_pose_scale(head, HIDE_SCALE)
		skeleton.set_bone_pose_scale(neck, HIDE_SCALE)
		var cam_old: Vector3
		var cam_new: Vector3
		var forward := Vector3(0.0, 0.0, -animator.head_cam_forward)
		if seated:
			var lift: float = OLD_SEAT_EYE + (OLD_PASSENGER if pose[0] == "passenger" else 0.0)
			cam_old = old_base + Vector3(0.0, lift, 0.0)
			cam_new = animator.eye_point(true) * Vector3(0.0, 1.0, 1.0)
		elif pose[0] == "stand":
			stand_head = head_now
			cam_old = old_base + Vector3(0.0, 0.0, -OLD_FORWARD)
			stand_new = animator.eye_point() * Vector3(0.0, 1.0, 1.0)
			cam_new = stand_new + forward
		else:
			var gait: bool = pose[0] == "walk" or pose[0] == "run"  # moving: the standing height, the lean only
			var off: Vector3 = head_now - stand_head
			cam_old = old_base + Vector3(0.0, 0.0 if gait else off.y, off.z - OLD_FORWARD)
			var eye: Vector3 = animator.eye_point()
			cam_new = Vector3(0.0, stand_new.y if gait else eye.y, eye.z) + forward
		var neck_at: Vector3 = to_player * skeleton.get_bone_global_pose(neck).origin
		var chest_at: Vector3 = to_player * skeleton.get_bone_global_pose(skeleton.get_bone_parent(neck)).origin
		print("PROBE  %-9s neck base %s chest %s | old cam - neck %s | new cam - neck %s" % [pose[0], _cm(neck_at),
				_cm(chest_at), _cm(cam_old - neck_at), _cm(cam_new - neck_at)])
		print("PROBE  %-9s pupils %s | old cam %s  gap %s | new cam %s  gap %s" % [pose[0], _cm(pupil),
				_cm(cam_old), _cm(cam_old - pupil), _cm(cam_new), _cm(cam_new - pupil)])
		worst.x = maxf(worst.x, absf(cam_old.y - pupil.y))
		worst.y = maxf(worst.y, absf(cam_new.y - pupil.y))
	return worst


static func _cm(v: Vector3) -> String:
	return "(%5.1f %6.1f %6.1f)" % [v.x * 100.0, v.y * 100.0, v.z * 100.0]


static func _skeleton_of(puppet: Node) -> Skeleton3D:
	for n in puppet.find_children("*", "Skeleton3D", true, false):
		return n as Skeleton3D
	return null
