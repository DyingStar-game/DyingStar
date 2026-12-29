extends Node

## Our own animations: where they are and what sets them apart from the bought library's (Quaternius' UAL). Each is a file of
## FOLDER named with PREFIX (ds_walk.res): what the game plays without that prefix is still to be made by us.
## test/animation/mocap_edit_build.gd writes them from motion-capture takes.

const FOLDER := "res://assets/_universe/characters/humanoids/animations"
const PREFIX := "ds_"
## The bones every animation of the whole body has to move or hold: one it has no track for keeps whatever the animation before
## it did there. The fingers are not among them: a hand left half closed does not show.
const BODY_BONES: Array[StringName] = [
	&"Hips", &"Spine", &"Chest", &"UpperChest", &"Neck", &"Head",
	&"LeftShoulder", &"LeftUpperArm", &"LeftLowerArm", &"LeftHand", &"RightShoulder", &"RightUpperArm", &"RightLowerArm", &"RightHand",
	&"LeftUpperLeg", &"LeftLowerLeg", &"LeftFoot", &"LeftToes", &"RightUpperLeg", &"RightLowerLeg", &"RightFoot", &"RightToes",
]


## Holds at rest the BODY_BONES the animation says nothing about. `prefix`: the skeleton's path in its tracks. Returns those bones.
static func complete(animation: Animation, skeleton: Skeleton3D, prefix: String) -> PackedStringArray:
	var held: PackedStringArray = []
	for bone_name in BODY_BONES:
		var path: NodePath = NodePath("%s:%s" % [prefix, bone_name])
		var bone: int = skeleton.find_bone(bone_name)
		if bone == -1 or animation.find_track(path, Animation.TYPE_ROTATION_3D) != -1:
			continue
		var track: int = animation.add_track(Animation.TYPE_ROTATION_3D)
		animation.track_set_path(track, path)
		animation.rotation_track_insert_key(track, 0.0, skeleton.get_bone_rest(bone).basis.get_rotation_quaternion())
		held.append(bone_name)
	return held
