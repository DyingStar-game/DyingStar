extends GutTest
## The citizens walk the way they face, and those who stand in a group face its middle: the bodies' front is their rest pose's
## (toes ahead of the feet), so this holds whichever way the character's scene is turned.
##
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_crowd_facing.gd

const VILLAGE := "scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
const PUPPET := preload("res://scenes/_universe/characters/humanoids/human_puppet.tscn")


## The way the bodies look, in their own frame.
func _front() -> Vector3:
	var puppet: Node3D = PUPPET.instantiate()
	add_child_autofree(puppet)
	var skeleton: Skeleton3D = puppet.find_children("*", "Skeleton3D", true, false)[0]
	var toes := skeleton.get_bone_global_rest(skeleton.find_bone("LeftToes")).origin
	var foot := skeleton.get_bone_global_rest(skeleton.find_bone("LeftFoot")).origin
	var way := puppet.global_basis.inverse() * (skeleton.global_basis * (toes - foot))
	return Vector3(way.x, 0.0, way.z).normalized()


func test_they_walk_forwards_and_their_groups_face_each_other() -> void:
	var places := CrowdPlaces.of_scene(VILLAGE)
	var routes := CrowdPlaces.routes_of_scene(VILLAGE)
	var crowd := CrowdSnapshot.new()
	crowd.identity_seed = "facing"
	crowd.size = 800
	crowd.draw_cap = 800
	crowd.day_s = 90000.0
	var hour := 19.0
	var dt := 0.5
	var one := CrowdScene.positions(crowd, places, routes, hour, [], PackedVector3Array())
	var two := CrowdScene.positions(crowd, places, routes, hour + dt * 24.0 / crowd.day_s, [], one["pos"])
	var yaw := PackedFloat32Array()
	var walks := VillageCrowd._headings(one["pos"], two["pos"], two["dir"], two["face"], dt, yaw)
	var front := _front()
	var walkers := 0
	var forwards := 0
	var standing := 0
	var facing := 0
	for c in crowd.size:
		if two["hidden"][c] != 0:
			continue
		var looks := front.rotated(Vector3.UP, yaw[c])
		if walks[c] != 0:
			var way: Vector3 = two["pos"][c] - one["pos"][c]
			walkers += 1
			forwards += 1 if looks.dot(way) > 0.0 else 0
		elif two["face"][c] != Vector3.ZERO:
			standing += 1
			facing += 1 if looks.dot(two["face"][c]) > 0.0 else 0
	print("[Facing] %d of %d walkers forwards, %d of %d standing face their group" % [forwards, walkers, facing, standing])
	assert_gt(walkers, 50)
	assert_gt(float(forwards) / walkers, 0.95)
	assert_eq(facing, standing)
