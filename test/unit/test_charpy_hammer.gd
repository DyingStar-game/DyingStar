extends GutTest
## Charpy's admin hammer (CharpyHammer): a blow made up from a shape and a speed, handed to the vehicle as
## CharpyWatch would have measured it.

const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"


func _truck() -> Vehicle:
	var truck := (load(TRUCK) as PackedScene).instantiate() as Vehicle
	add_child_autofree(truck)
	return truck


func test_the_energy_is_the_run_into_an_obstacle_that_does_not_give() -> void:
	assert_almost_eq(CharpyHammer.energy_j("wall", 36.0, 1000.0), 50000.0, 1e-3, "1 t at 10 m/s: 50 kJ")
	assert_almost_eq(CharpyHammer.energy_j("pole", 72.0, 1000.0), 200000.0, 1e-3, "twice as fast: four times")
	var slide := CharpyHammer.energy_j("slide", 36.0, 1000.0)
	assert_lt(slide, 0.25 * 50000.0, "a glancing blow spends far less on the metal")
	assert_gt(slide, 0.0)


func test_the_wheel_steps_the_speed_and_cycles_the_shapes() -> void:
	assert_eq(CharpyHammer.next_kmh(50, 1), 55)
	assert_eq(CharpyHammer.next_kmh(CharpyHammer.MIN_KMH, -3), CharpyHammer.MIN_KMH, "never below")
	assert_eq(CharpyHammer.next_kmh(CharpyHammer.MAX_KMH, 1), CharpyHammer.MAX_KMH, "never above")
	var seen := {}
	var shape := "pole"
	for i in CharpyHammer.SHAPES.size():
		seen[shape] = true
		shape = CharpyHammer.next_shape(shape, 1)
	assert_eq(shape, "pole", "round and back")
	assert_eq(seen.size(), CharpyHammer.SHAPES.size(), "every shape once")
	assert_eq(CharpyHammer.next_shape("pole", -1), CharpyHammer.SHAPES.keys().back())


func test_the_readout_under_the_crosshair_shows_the_blow() -> void:
	var readout := CharpyHammerReadout.new()
	add_child_autofree(readout)
	for shape: String in CharpyHammer.SHAPES:
		readout.show_blow(shape, 50, 137, true)
		await wait_process_frames(1)  # each icon drawn once
	assert_string_contains(readout._speed.text, "50")
	assert_string_contains(readout._line.text, "137")
	assert_eq(readout.modulate.a, 1.0, "on a vehicle: bright")
	readout.show_blow("pole", 20, 10, false)
	assert_lt(readout.modulate.a, 1.0, "on nothing: faded")
	assert_eq(CharpyHammerReadout.heat_colour(20), Color.WHITE)
	assert_ne(CharpyHammerReadout.heat_colour(60), CharpyHammerReadout.heat_colour(120), "yellow, then red")


func test_a_blow_has_what_the_vehicle_reads() -> void:
	var truck := _truck()
	var impact := CharpyHammer.impact_of(truck, "bumper", 50.0, Vector3(0, 1, -2), Vector3(0, 0, -1),
			Vector3(0, 0, 1))
	assert_almost_eq((impact.normal as Vector3).dot(Vector3(0, 0, 1)), 1.0, 1e-6, "pushed into the body")
	assert_almost_eq(float(impact.energy_j), 0.5 * truck.mass * pow(50.0 / 3.6, 2), 1e-3)
	assert_eq(int(impact.shape), -1, "the zone nearest the point")
	assert_almost_eq(float(impact.patch.major), 1.8, 1e-6)
	assert_almost_eq(absf((impact.patch.axis as Vector3).dot(Vector3.UP)), 0.0, 1e-6, "a bumper lies level")
	var glance := CharpyHammer.impact_of(truck, "slide", 50.0, Vector3(1, 1, 0), Vector3(1, 0, 0),
			Vector3(-0.3, 0, -1).normalized())
	var slide := glance.slide as Vector3
	assert_gt(slide.length(), 2.0 * float(glance.closing_ms), "it slides more than it closes")
	assert_almost_eq(slide.normalized().dot(Vector3(0, 0, -1)), 1.0, 1e-6, "along the look, on the surface")


func test_the_hammer_dents_the_truck_where_it_struck() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	var point := truck.to_global(Vector3(0.0, 1.2, -2.0))
	truck.charpy_impact(CharpyHammer.impact_of(truck, "pole", 30.0, point, -truck.global_transform.basis.z,
			truck.global_transform.basis.z))
	assert_true(truck.damage.is_damaged(), "a dent")
	var dent: Dictionary = truck.damage.dents()[0]
	assert_lt((dent.position as Vector3).distance_to(Vector3(0.0, 1.2, -2.0)), 0.05, "where it struck")
	var pole_depth := float(dent.depth)
	var other := _truck()
	await wait_physics_frames(2)
	other.charpy_impact(CharpyHammer.impact_of(other, "wall", 30.0, other.to_global(Vector3(0.0, 1.2, -2.0)),
			-other.global_transform.basis.z, other.global_transform.basis.z))
	assert_gt(pole_depth, float(other.damage.dents()[0].depth), "a pole punches deeper than a wall")
