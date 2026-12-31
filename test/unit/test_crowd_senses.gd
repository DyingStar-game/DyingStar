extends GutTest
## What a citizen close by does about someone (CrowdGlance), and what is heard of the crowd (CrowdSound).
##
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_crowd_senses.gd

const Glance := preload("res://scenes/_universe/characters/crowd/crowd_glance.gd")
const CrowdSound := preload("res://scenes/_universe/characters/crowd/crowd_sound.gd")
const PUPPET := preload("res://scenes/_universe/characters/humanoids/human_puppet.tscn")


func _crowd(at: Array) -> Dictionary:
	var hidden := PackedByteArray()
	hidden.resize(at.size())
	var walks := hidden.duplicate()
	walks.fill(1)
	return CrowdSound.hear(Vector3.ZERO, PackedVector3Array(at), hidden, walks)


func test_only_what_is_in_front_and_close_is_looked_at() -> void:
	assert_almost_eq(Glance.angles(Vector3(0.0, 0.0, 2.0)), Vector2.ZERO, Vector2.ONE * 0.001)
	assert_gt(Glance.angles(Vector3(1.0, 0.0, 2.0)).x, 0.0, "someone on their left")
	assert_eq(Glance.angles(Vector3(0.0, 0.0, -2.0)), Vector2.INF, "behind them")
	assert_eq(Glance.angles(Vector3(0.0, 0.0, Glance.REACH_M + 1.0)), Vector2.INF)


func test_the_head_really_turns_to_the_one_they_look_at() -> void:
	var puppet: Node3D = PUPPET.instantiate()
	add_child_autofree(puppet)
	await wait_process_frames(2)
	var skeleton: Skeleton3D = puppet.find_children("*", "Skeleton3D", true, false)[0]
	var glance := Glance.on(skeleton)
	assert_gte(glance._head, 0)
	glance._turn = Vector2(0.6, 0.0)
	glance.active = true
	var before := skeleton.get_bone_global_pose(glance._head).basis
	glance._process_modification_with_delta(0.0)
	var turned := skeleton.get_bone_global_pose(glance._head).basis * before.inverse()
	# The face, that looked along the puppet's +Z, now looks to its left (+X).
	var into := puppet.global_basis.inverse() * skeleton.global_basis.orthonormalized()
	var face := into * (turned.orthonormalized() * Vector3.BACK)
	assert_almost_eq(face.normalized(), Vector3(sin(0.6), 0.0, cos(0.6)), Vector3.ONE * 0.02)


func test_some_look_some_greet_once_and_the_shy_never_do() -> void:
	var skeleton := Skeleton3D.new()
	skeleton.add_bone("Head")
	add_child_autofree(skeleton)
	var looked := 0
	var nodded := 0
	for c in 200:
		var glance := Glance.on(skeleton)
		glance.become(5, c)
		var did := false
		var nods := 0
		var down := false
		for step in 260:
			did = glance.look(Vector3(0.3, 0.0, 2.0), 0.05) or did
			if glance._nod > 0.0 and not down:
				nods += 1
			down = glance._nod > 0.0
		looked += 1 if did else 0
		nodded += 1 if nods > 0 else 0
		assert_lt(nods, 2)
		glance.free()
	assert_between(looked, 110, 170)
	assert_between(nodded, 30, 90)


func test_the_murmur_grows_with_the_people_and_comes_from_them() -> void:
	assert_eq(CrowdSound.loudness(0.0), CrowdSound.SILENT_DB)
	assert_lt(CrowdSound.loudness(1.0), CrowdSound.loudness(5.0))
	assert_lte(CrowdSound.loudness(5000.0), CrowdSound.MOST_DB)
	var heard := _crowd([Vector3(5.0, 0.0, 5.0), Vector3(6.0, 0.0, 4.0), Vector3(90.0, 0.0, 0.0)])
	assert_gt(heard["many"][3], 0.5)
	assert_eq(heard["many"][0], 0.0)
	assert_almost_eq(heard["from"][3], Vector3(5.5, 0.0, 4.5), Vector3.ONE * 0.1)


func test_only_the_closest_walkers_are_heard_stepping() -> void:
	var at: Array = []
	for i in 30:
		at.append(Vector3(1.0 + i, 0.0, 0.0))
	var walkers: Array = _crowd(at)["walkers"]
	assert_eq(walkers.size(), CrowdSound.WALKERS)
	assert_eq(walkers[0][1], 0)
