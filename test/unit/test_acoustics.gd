extends GutTest
## The way a sound reaches us: walls, rooms, caves, air (AcousticProbe, AcousticRules), on a real physics space.

const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"

var _world: Node3D


func before_each() -> void:
	_world = Node3D.new()
	add_child_autofree(_world)


func _wall(at: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = size
	body.add_child(shape)
	body.position = at
	_world.add_child(body)


func _hear(x: float) -> SoundPath:
	var speaker := Node3D.new()
	speaker.position = Vector3(x, 0.0, 0.0)
	_world.add_child(speaker)
	for _i in 3:
		await get_tree().physics_frame
	return AcousticProbe.probe(speaker, speaker.position + Vector3.UP * 1.6, null, Vector3.UP * 1.6)


func test_nothing_between_us() -> void:
	var heard: SoundPath = await _hear(5.0)
	assert_eq(heard.muffle, 0.0)
	assert_eq(heard.wet, 0.0, "open air does not ring")


func _between(size: Vector3) -> float:
	_wall(Vector3(5, 0, 0), size)
	for _i in 3:
		await get_tree().physics_frame
	return AcousticProbe.obstacle(_world.get_world_3d().direct_space_state, Vector3.UP * 1.6,
			Vector3(10, 1.6, 0), Vector3.UP, [])


func test_a_wall_muffles() -> void:
	assert_eq(await _between(Vector3(0.2, 60, 60)), 1.0)


func test_a_voice_comes_around_a_pillar() -> void:
	assert_between(await _between(Vector3(0.2, 60, 1.0)), 0.2, 0.7)


func test_a_hall_rings_more_than_a_room() -> void:
	var wets: Array[float] = []
	for half: float in [2.0, 14.0]:
		for axis: Vector3 in [Vector3.RIGHT, Vector3.UP, Vector3.BACK]:
			for side: float in [-1.0, 1.0]:
				var size := Vector3.ONE * (half * 2.0 + 1.0)
				size[axis.max_axis_index()] = 0.2
				_wall(axis * side * half, size)
		var heard: SoundPath = await _hear(1.0)
		wets.append(heard.wet)
		assert_true(heard.carried, "a closed room holds its air")
		for child: Node in _world.get_children():
			child.free()
	assert_gt(wets[0], 0.02)
	assert_gt(wets[1], wets[0] * 1.5)


func test_caves() -> void:
	assert_eq(AcousticRules.rock_muffle(1.0, 1.0, 5.0), 0.0, "side by side in a cave")
	assert_gt(AcousticRules.rock_muffle(1.0, 1.0, 50.0), 0.3, "round its bends")
	assert_gt(AcousticRules.rock_muffle(0.0, 1.0, 10.0), 0.6, "from outside")


func test_the_air_carries_the_voice() -> void:
	assert_almost_eq(AcousticRules.air_db(AcousticRules.NORMAL_AIR), 0.0, 0.01)
	assert_lt(AcousticRules.air_db(0.1), -10.0, "thin")
	assert_eq(AcousticRules.air_db(60.0), AcousticRules.DENSE_AIR_DB, "crushing, and no louder than that")
	assert_eq(AcousticRules.air_db(0.0), AcousticRules.THIN_AIR_DB)


func test_in_space_the_radio_speaks() -> void:
	var heard: SoundPath = await _hear(20.0)
	assert_false(heard.carried, "no planet, no walls: no air")


func test_a_wall_closes_the_highs_in_octaves() -> void:
	assert_almost_eq(AcousticRules.cutoff_hz(0.0), AcousticRules.OPEN_CUTOFF_HZ, 1.0)
	assert_almost_eq(AcousticRules.cutoff_hz(1.0), AcousticRules.WALL_CUTOFF_HZ, 1.0)


func test_a_truck_with_its_doors_shut_muffles() -> void:
	var truck := (load(TRUCK) as PackedScene).instantiate() as Vehicle
	_world.add_child(truck)
	assert_true(AcousticProbe.is_closed_cab(truck))
	truck.server_toggle_door("hatch_fl", true)
	assert_true(AcousticProbe.is_closed_cab(truck), "a locker of the body opens on no cab")
	truck.server_toggle_door("front_l_door", true)
	assert_false(AcousticProbe.is_closed_cab(truck), "a door open lets the voice out")
	assert_false(AcousticProbe.is_closed_cab(null), "on foot")
	var ship := (load("res://scenes/_universe/vehicles/spaceship/spaceship.tscn") as PackedScene).instantiate() as Vehicle
	_world.add_child(ship)
	assert_true(AcousticProbe.is_closed_cab(ship), "its ramp up")
	ship.server_toggle_door("ramp", true)
	assert_false(AcousticProbe.is_closed_cab(ship), "its ramp down")


func test_someone_standing_in_a_ship_is_in_it() -> void:
	var truck := (load(TRUCK) as PackedScene).instantiate() as Vehicle
	_world.add_child(truck)
	var rider := Node3D.new()
	truck.add_child(rider)
	assert_same(AcousticProbe.vehicle_of(rider), truck, "on foot, a child of the ship")
	assert_null(AcousticProbe.vehicle_of(_world))


func test_a_street_of_a_dead_moon_holds_no_air() -> void:
	for side: float in [-1.0, 1.0]:
		_wall(Vector3(0, 0, side * 4.0), Vector3(200, 60, 0.2))
	var heard: SoundPath = await _hear(3.0)
	assert_false(heard.carried, "two walls and the sky")
	_wall(Vector3(0, 30, 0), Vector3(200, 0.2, 20))
	heard = await _hear(3.0)
	assert_false(heard.carried, "a covered street is still open at its ends")
	for side: float in [-1.0, 1.0]:
		_wall(Vector3(side * 90.0, 0, 0), Vector3(0.2, 80, 20))
	heard = await _hear(3.0)
	assert_true(heard.carried, "a hall closed at both ends, 90 m away: a station")


func test_materials_count() -> void:
	assert_lt(AcousticRules.wall_of(&"metal"), AcousticRules.wall_of(&"concrete"), "a sheet lets more through")
	assert_lt(AcousticRules.wall_of(&"fabric"), AcousticRules.wall_of(&"glass"))
	assert_eq(AcousticRules.wall_of(&""), 1.0, "unknown: a wall as before")
	assert_eq(AcousticRules.cab_of(&""), AcousticRules.CAB_MUFFLE)
	assert_lt(AcousticRules.cab_of(&"glass"), AcousticRules.cab_of(&"metal"))
	assert_gt(AcousticRules.colour_of([&"metal", &"metal", &"metal", &"concrete"]).z, 0.7, "a hangar rings")
	assert_eq(AcousticRules.colour_of([&"concrete"]).z, 0.0)
	assert_lt(AcousticRules.colour_of([&"vegetation"]).y, 0.0, "wood is dull")
	assert_eq(AcousticRules.colour_of([&"", &"nonsense"]), AcousticRules.PLAIN_ROOM, "unknown: as before")
	assert_gt(AcousticBus.damping_of(-1.0), AcousticBus.damping_of(0.0))
	assert_almost_eq(AcousticBus.damping_of(0.8), 0.2, 0.001, "rock as before")


func test_a_wall_says_what_it_is_made_of() -> void:
	for family: String in ["metal", "concrete"]:
		_wall(Vector3(5, 0, 0), Vector3(0.2, 60, 60))
		var body: Node = _world.get_child(-1)
		var mesh := MeshInstance3D.new()
		mesh.mesh = BoxMesh.new()
		(mesh.mesh as BoxMesh).size = Vector3(0.2, 60, 60)
		mesh.material_override = StandardMaterial3D.new()
		mesh.material_override.resource_name = "mat_%s_test" % family
		body.add_child(mesh)
		for _i in 3:
			await get_tree().physics_frame
		assert_almost_eq(AcousticProbe.obstacle(_world.get_world_3d().direct_space_state, Vector3.UP * 1.6,
				Vector3(10, 1.6, 0), Vector3.UP, []), AcousticRules.wall_of(StringName(family)), 0.001, family)
		body.free()


## A step made by a new body at [param at], heard from the origin: its player, once started.
func _step(at: Vector3) -> AudioStreamPlayer3D:
	if get_viewport().get_camera_3d() == null:
		var camera := Camera3D.new()
		camera.position = Vector3.UP * 1.6
		_world.add_child(camera)
		camera.make_current()
	var body := StaticBody3D.new()
	body.position = at
	_world.add_child(body)
	for _i in 3:
		await get_tree().physics_frame
	var tone := AudioStreamGenerator.new()
	Sfx3D.play(body, tone, 0.0, 2.0, 100.0, Sfx3D.Attenuation.REALISTIC, true)
	for _i in 3:
		await get_tree().physics_frame
	return body.get_child(0) as AudioStreamPlayer3D


func _bus(step: AudioStreamPlayer3D) -> int:
	return AudioServer.get_bus_index(step.bus)


func test_steps_ring_in_the_place_they_are_made_in() -> void:
	for side: Vector3 in [Vector3.UP, Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
		_wall(side * 12.0, Vector3(0.3, 0.3, 0.3) + (Vector3.ONE - side.abs()) * 30.0)
	var step: AudioStreamPlayer3D = await _step(Vector3(3, 0, 0))
	assert_true(step.playing)
	assert_eq(AudioServer.get_bus_send(_bus(step)), Sfx3D.SFX_BUS, "the slider still holds them")
	assert_true(AudioServer.is_bus_effect_enabled(_bus(step), AcousticBus.REVERB), "a hall")
	assert_false(AudioServer.is_bus_effect_enabled(_bus(step), AcousticBus.LOW_PASS), "in plain view")


func test_someone_behind_a_wall_is_muffled_from_the_first_step() -> void:
	_wall(Vector3(5, 0, 0), Vector3(0.2, 60, 60))
	var step: AudioStreamPlayer3D = await _step(Vector3(10, 0, 0))
	assert_true(AudioServer.is_bus_effect_enabled(_bus(step), AcousticBus.LOW_PASS))
	assert_lt(AudioServer.get_bus_volume_db(_bus(step)), -5.0)


func test_a_crowd_shares_a_few_buses() -> void:
	var before: int = AudioServer.bus_count
	var last: AudioStreamPlayer3D = null
	for i in WorldSounds.SLOTS + 3:
		last = await _step(Vector3(2.0 + i, 0, 0))
	assert_true(last.playing, "heard all the same")
	assert_eq(last.bus, Sfx3D.SFX_BUS, "as recorded")
	assert_true(AudioServer.bus_count <= before + WorldSounds.SLOTS)


## A person who listens, eyes 1.6 m up, in a hall.
func _listener_in_a_hall() -> CharacterBody3D:
	for side: Vector3 in [Vector3.UP, Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
		_wall(side * 12.0, Vector3(0.3, 0.3, 0.3) + (Vector3.ONE - side.abs()) * 30.0)
	var me := CharacterBody3D.new()
	var camera := Camera3D.new()
	camera.position = Vector3.UP * 1.6
	me.add_child(camera)
	_world.add_child(me)
	camera.make_current()
	for _i in 3:
		await get_tree().physics_frame
	return me


func _own_step(me: Node3D) -> AudioStreamPlayer3D:
	Sfx3D.play(me, AudioStreamGenerator.new(), 0.0, 2.0, 100.0, Sfx3D.Attenuation.REALISTIC, true)
	for _i in 2:
		await get_tree().physics_frame
	return me.get_child(-1) as AudioStreamPlayer3D


func test_our_own_steps_ring_whatever_the_noise_around() -> void:
	var me: CharacterBody3D = await _listener_in_a_hall()
	for i in WorldSounds.SLOTS:
		assert_ne((await _step(Vector3(2.0 + i, 0, 3))).bus, Sfx3D.SFX_BUS)
	var ours: AudioStreamPlayer3D = await _own_step(me)
	assert_true(ours.playing)
	assert_ne(ours.bus, Sfx3D.SFX_BUS, "ours is lent to nobody")
	assert_true(AudioServer.is_bus_effect_enabled(_bus(ours), AcousticBus.REVERB), "a hall")
	var one_more: AudioStreamPlayer3D = await _step(Vector3(-3, 0, 3))
	assert_eq(one_more.bus, Sfx3D.SFX_BUS, "not even when all the others are taken")


func test_one_look_a_step() -> void:
	for i in 4:
		await _step(Vector3(2.0 + i, 0, 0))
	var sounds: WorldSounds = get_tree().root.get_node("WorldSounds")
	for slot: WorldSounds.Slot in sounds._slots:
		slot.age_s = 1.0
	sounds._physics_process(0.0)
	var asked: Array = sounds._slots.filter(func(slot: WorldSounds.Slot) -> bool: return slot.age_s == 0.0)
	assert_eq(asked.size(), 1, "the others wait their turn")


func test_our_own_steps_lose_nothing() -> void:
	var me: CharacterBody3D = await _listener_in_a_hall()
	var foot := Node3D.new()
	me.add_child(foot)
	_wall(Vector3(0, 0.9, 0), Vector3(3, 0.1, 3))  # a table we stand in: nothing between us and ourselves
	for _i in 3:
		await get_tree().physics_frame
	var skip: Array[RID] = [me.get_rid()]
	var place: SoundPath = AcousticProbe.place(me, Vector3.UP * WorldSounds.PERSON_M, skip)
	var ours: SoundPath = WorldSounds.path_of(foot, me, Vector3.UP * 1.6)
	assert_eq([ours.muffle, ours.gain_db, ours.carried], [0.0, 0.0, true])
	assert_eq([ours.wet, ours.room, ours.bright, ours.ring], [place.wet, place.room, place.bright, place.ring])


func test_a_loop_stopped_at_once_stays_stopped() -> void:
	var loop := AudioStreamPlayer3D.new()
	loop.stream = AudioStreamGenerator.new()
	_world.add_child(loop)
	loop.play()
	WorldSounds.follow(loop)
	loop.stop()
	for _i in 3:
		await get_tree().physics_frame
	assert_false(loop.playing)


func test_a_truck_door_is_no_sound_from_inside_its_cab() -> void:
	var truck := (load("res://scenes/_universe/vehicles/ground/trucks/truck.tscn") as PackedScene).instantiate() as Vehicle
	_world.add_child(truck)
	truck.freeze = true
	var door := Node3D.new()
	truck.add_child(door)
	for _i in 3:
		await get_tree().physics_frame
	var ear := door.global_position + Vector3(0, 1.6, 12)
	var outside := Node3D.new()
	_world.add_child(outside)
	assert_eq(WorldSounds.path_of(door, outside, ear).muffle, 0.0, "shut, and heard from the yard")
	var seated := Node3D.new()
	truck.add_child(seated)
	assert_eq(WorldSounds.path_of(door, seated, ear).muffle, 0.0, "and by who sits in it")


func test_the_garage_has_a_roof_to_ring_under() -> void:
	var garage := (load("res://scenes/_universe/structures/industrial/garage.tscn") as PackedScene).instantiate() as Node3D
	_world.add_child(garage)
	for _i in 3:
		await get_tree().physics_frame
	assert_gt(AcousticProbe.place(garage, Vector3(-8, 1.6, -14)).wet, 0.05)


func test_a_bend_underground() -> void:
	assert_eq(AcousticRules.bend_muffle(0.0), 0.0, "straight down the gallery")
	assert_between(AcousticRules.bend_muffle(0.2), 0.3, 0.5, "round the bend: heard, dulled")
	assert_eq(AcousticRules.guided_db(1.0, 3.0), 0.0, "side by side")
	assert_almost_eq(AcousticRules.guided_db(1.0, 16.0), 6.0, 0.1, "half the loss of the open air")
	assert_eq(AcousticRules.guided_db(0.0, 50.0), 0.0, "one of them outside")
	assert_eq(AcousticRules.guided_db(1.0, 9000.0), AcousticRules.GUIDED_DB)
	assert_lt(AcousticRules.bend_muffle(1.0), 1.0, "the galleries lead round")


func test_a_cab_rings_a_little_for_those_who_sit_in_it() -> void:
	var truck := (load(TRUCK) as PackedScene).instantiate() as Vehicle
	_world.add_child(truck)
	var driver := Node3D.new()
	var rider := Node3D.new()
	truck.add_child(driver)
	truck.add_child(rider)
	for _i in 3:
		await get_tree().physics_frame
	var at: Vector3 = truck.global_position + Vector3.UP
	var heard: SoundPath = AcousticProbe.probe(driver, at, rider, at + Vector3.RIGHT, [], true, true)
	assert_between(heard.wet, 0.05, 0.2)
	assert_eq(heard.muffle, 0.0, "nothing between them")
	assert_true(heard.carried)


## A machine running at [param at], heard from the origin.
func _machine(at: Vector3, db: float = 0.0) -> AudioStreamPlayer3D:
	var body := StaticBody3D.new()
	body.position = at
	_world.add_child(body)
	var player := AudioStreamPlayer3D.new()
	Sfx3D.configure(player, AudioStreamGenerator.new(), db, 2.0, 50.0, Sfx3D.Attenuation.REALISTIC)
	body.add_child(player)
	player.play()
	WorldSounds.stay(player)
	return player


func _wait_for_a_share() -> void:
	for _i in int(WorldSounds.PLACES_INTERVAL_S * 60.0) + WorldSounds.PLACES + 4:
		await get_tree().physics_frame


func _through_the_world(player: AudioStreamPlayer3D) -> bool:
	return String(player.bus).begins_with(WorldSounds.BUS_PREFIX)


func test_the_loudest_machines_are_heard_through_the_world() -> void:
	await _step(Vector3(3, 0, 0))  # makes the camera
	var machines: Array[AudioStreamPlayer3D] = []
	for i in WorldSounds.PLACES + 2:
		machines.append(_machine(Vector3(0, 0, 4.0 * (i + 1))))
	var far: AudioStreamPlayer3D = _machine(Vector3(80, 0, 0))
	await _wait_for_a_share()
	for i in machines.size():
		assert_eq(_through_the_world(machines[i]), i < WorldSounds.PLACES, "machine %d" % i)
	assert_false(_through_the_world(far), "out of its reach")
	far.get_parent().position = Vector3(2, 0, 0)
	await _wait_for_a_share()
	assert_true(_through_the_world(far), "it runs still, and we are by it now")
	assert_false(_through_the_world(machines[WorldSounds.PLACES - 1]), "which leaves the faintest without")
	var step: AudioStreamPlayer3D = await _step(Vector3(5, 0, 0))
	assert_true(_through_the_world(step), "the machines took nothing from the steps")


func test_machines_left_behind_give_their_buses_back() -> void:
	# From one village to the next every bus stayed with a machine that ran on out of reach, and new ones were
	# made for ever (seen in game on 2026-12-28: eleven of them, each asking its way).
	await _step(Vector3(3, 0, 0))  # makes the camera
	var machines: Array[AudioStreamPlayer3D] = []
	for i in WorldSounds.PLACES:
		machines.append(_machine(Vector3(0, 0, 4.0 * (i + 1))))
	await _wait_for_a_share()
	var next: Array[AudioStreamPlayer3D] = []
	for i in WorldSounds.PLACES:
		machines[i].get_parent().position = Vector3(500, 0, 0)
		next.append(_machine(Vector3(0, 0, -4.0 * (i + 1))))
	await _wait_for_a_share()
	for machine: AudioStreamPlayer3D in next:
		assert_true(_through_the_world(machine))
	assert_eq((get_tree().root.get_node("WorldSounds") as WorldSounds)._places.size(), WorldSounds.PLACES)


func test_a_machine_stopped_and_started_again_is_still_followed() -> void:
	await _step(Vector3(3, 0, 0))
	var machine: AudioStreamPlayer3D = _machine(Vector3(0, 0, 4))
	await _wait_for_a_share()
	machine.stop()
	machine.bus = Sfx3D.SFX_BUS
	await _wait_for_a_share()
	machine.play()
	await _wait_for_a_share()
	assert_true(_through_the_world(machine))


func test_the_engine_of_our_own_truck_stays_as_recorded() -> void:
	var truck := (load(TRUCK) as PackedScene).instantiate() as Vehicle
	truck.freeze = true
	_world.add_child(truck)
	var driver := StaticBody3D.new()
	truck.add_child(driver)
	var camera := Camera3D.new()
	driver.add_child(camera)
	camera.make_current()
	var engine := AudioStreamPlayer3D.new()
	Sfx3D.configure(engine, AudioStreamGenerator.new(), 0.0, 2.0, 50.0, Sfx3D.Attenuation.REALISTIC)
	truck.add_child(engine)
	engine.play()
	WorldSounds.stay(engine)
	await _wait_for_a_share()
	assert_eq(engine.bus, Sfx3D.SFX_BUS)
	driver.reparent(_world)
	camera.make_current()
	await _wait_for_a_share()
	assert_true(_through_the_world(engine), "once out of it")


func test_a_machine_keeps_its_bus_against_one_about_as_loud() -> void:
	assert_eq_deep(WorldSounds.loudest({"a": -10.0, "b": -9.0}, {"a": true}, 1), {"a": true})
	assert_eq_deep(WorldSounds.loudest({"a": -10.0, "b": -5.0}, {"a": true}, 1), {"b": true})
