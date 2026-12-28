extends GutTest
## What is a voice's own: its speaker, its mouth, the way it faces (VoiceAcoustics, VoiceSpeaker).

var _world: Node3D


func before_each() -> void:
	_world = Node3D.new()
	add_child_autofree(_world)


func test_the_back_of_a_head() -> void:
	assert_eq(VoiceAcoustics.facing_db(1.0), 0.0)
	assert_almost_eq(VoiceAcoustics.facing_db(-1.0), VoiceAcoustics.BACK_DB, 0.01)


func test_a_speaker_takes_its_bus_away() -> void:
	var before: int = AudioServer.bus_count
	var speaker := VoiceSpeaker.new()
	_world.add_child(speaker)
	assert_eq(AudioServer.bus_count, before + 1)
	VoiceMeter.level(speaker)
	speaker.free()
	assert_eq(AudioServer.bus_count, before, "and its meter's")


func test_a_speaker_outlives_a_change_of_parent() -> void:
	var speaker := VoiceSpeaker.new()
	var body := Node3D.new()
	body.add_child(speaker)
	_world.add_child(body)
	await wait_process_frames(2)
	var vehicle := Node3D.new()
	_world.add_child(vehicle)
	body.reparent(vehicle)
	await wait_process_frames(2)
	assert_ne(AudioServer.get_bus_index(speaker.bus), -1, "boarding keeps the bus")
	assert_true(speaker.playing, "and the voice")


func test_a_crate_in_ones_arms_is_no_wall() -> void:
	var speaker := Node3D.new()
	speaker.position = Vector3(5, 0, 0)
	_world.add_child(speaker)
	var crate := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = Vector3(0.6, 6, 6)
	crate.add_child(shape)
	crate.position.x = -0.8
	speaker.add_child(crate)
	for _i in 3:
		await get_tree().physics_frame
	var space := _world.get_world_3d().direct_space_state
	var mouth := speaker.position + Vector3.UP * 1.6
	assert_gt(AcousticProbe.obstacle(space, Vector3.UP * 1.6, mouth, Vector3.UP, []), 0.0, "a crate by itself")
	assert_eq(AcousticProbe.obstacle(space, Vector3.UP * 1.6, mouth, Vector3.UP,
			VoiceAcoustics.carried_bodies(speaker)), 0.0)


func test_the_mouth_follows_the_stance() -> void:
	var player := Player.new()
	assert_almost_eq(VoiceAcoustics.mouth_height(player), VoiceSpeaker.MOUTH_HEIGHT_M, 0.15)
	player.stance = 1
	assert_lt(VoiceAcoustics.mouth_height(player), 1.3, "crouched")
	player.free()
