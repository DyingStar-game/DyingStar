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
	truck.server_toggle_door(truck.door_ids()[0], true)
	assert_false(AcousticProbe.is_closed_cab(truck), "a door open lets the voice out")
	assert_false(AcousticProbe.is_closed_cab(null), "on foot")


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
