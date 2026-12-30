extends GutTest
## WindPush: ordinary weather pushes nobody; a storm slows a walker, makes them slip, carries off who leaves the ground, and pushes
## vehicles and ships by the air that moves past them.

const RHO := 1.1
const G := 9.04
const MASS := 75.0
const EAST := Vector3.RIGHT


func _hold(stance: int) -> float:
	return WindPush.hold_ms(stance, RHO, G, MASS)


func test_an_ordinary_wind_pushes_nobody_and_a_storm_does() -> void:
	assert_eq(WindPush.felt(EAST * 12.0), Vector3.ZERO)
	assert_eq(WindPush.felt(EAST * 60.0), EAST * 60.0)
	assert_eq(WindPush.on_foot(Vector3.BACK * 3.0, Vector3.ZERO, _hold(0)), Vector3.BACK * 3.0, "no wind: the walk asked for")
	assert_eq(WindPush.in_the_air(Vector3(3.0, -4.0, 0.0), Vector3.ZERO, Vector3.UP, RHO, MASS), Vector3.ZERO)


func test_lower_holds_better() -> void:
	assert_between(_hold(0), 25.0, 33.0, "standing: a strong gale")
	assert_gt(_hold(1), _hold(0) + 8.0)
	assert_gt(_hold(2), 60.0, "prone: nearly anything")
	assert_gt(WindPush.hold_ms(0, 0.02, G, MASS), 150.0, "thin air pushes little")


func test_walking_into_the_wind_costs_and_the_storm_carries_away() -> void:
	var gale := EAST * 27.0
	assert_lt(WindPush.on_foot(-EAST * 3.0, gale, _hold(0)).length(), 2.0, "into it")
	assert_almost_eq(WindPush.on_foot(EAST * 3.0, gale, _hold(0)).length(), 3.0, 1e-6, "with it in the back")
	assert_eq(WindPush.on_foot(Vector3.ZERO, gale, _hold(0)), Vector3.ZERO, "standing still, one holds")
	var wall := EAST * 65.0
	assert_gt(WindPush.on_foot(-EAST * 5.0, wall, _hold(0)).x, 0.0, "running into the storm's wall one still goes back")
	assert_lt(WindPush.on_foot(Vector3.ZERO, wall, _hold(1)).x, 0.75 * WindPush.on_foot(Vector3.ZERO, wall, _hold(0)).x,
			"crouched one slips less")
	assert_lt(WindPush.on_foot(-EAST * 0.5, wall, _hold(2)).x, -0.2, "crawling one gets on")
	assert_almost_eq(WindPush.on_foot(Vector3.ZERO, EAST * 200.0, _hold(0)).length(), WindPush.SLIP_MOST_MS, 1e-6)


func test_who_jumps_is_carried_off_but_not_shot_away() -> void:
	var push := WindPush.in_the_air(Vector3.DOWN * 5.0, EAST * 65.0, Vector3.UP, RHO, MASS)
	assert_almost_eq(push.y, 0.0, 1e-9, "the fall is left alone")
	assert_between(push.x, 5.0, WindPush.CARRY_MOST_MS2)
	assert_almost_eq(WindPush.in_the_air(EAST * 65.0, EAST * 65.0, Vector3.UP, RHO, MASS).length(), 0.0, 1e-9, "as fast as the air")


func test_the_air_past_a_vehicle_is_the_winds_less_its_own() -> void:
	var still := VehicleResistance.force(Vector3.ZERO, RHO, 1.0, 3.0, 1500.0, G, 0.01, true, EAST * 30.0)
	assert_almost_eq(still.x, VehicleResistance.aero_n(30.0, RHO, 1.0, 3.0), 1e-6, "at rest, the wind alone")
	var with_it := VehicleResistance.force(EAST * 30.0, RHO, 1.0, 3.0, 1500.0, G, 0.0, true, EAST * 30.0)
	assert_almost_eq(with_it.length(), 0.0, 1e-9, "as fast as the wind: no air past it")
	var v := Vector3(3.0, 0.0, -20.0)
	assert_eq(VehicleResistance.force(v, RHO, 1.0, 3.0, 1500.0, G, 0.01, true),
			VehicleResistance.force(v, RHO, 1.0, 3.0, 1500.0, G, 0.01, true, Vector3.ZERO))


## A ship left to itself drifts, and its pilot can hold it nose to the wind.
func test_a_ship_drifts_and_its_thrust_holds_it() -> void:
	var ship: Spaceship = load("res://scenes/_universe/vehicles/spaceship/spaceship.tscn").instantiate()
	var thrust := Vector3(ship.thrust_strafe_n, ship.thrust_lift_n, ship.thrust_forward_n)
	var ends := []
	for throttle: float in [0.0, 1.0]:
		var v := Vector3.ZERO
		for i in 1800:
			var f := Spaceship.flight_force({"throttle": throttle}, v, thrust, ship.max_speed_ms, ship.assist_decel_ms2,
					ship.assist_response, ship.empty_mass, true)
			f += VehicleResistance.force(v, RHO, ship.drag_coefficient, ship.frontal_area_m2, ship.empty_mass, G, 0.0, false,
					Vector3.BACK * 65.0 * ship.storm_wind_share)
			v += f / ship.empty_mass / 60.0
		ends.append(v.z)
	assert_between(float(ends[0]), 5.0, 30.0, "no key pressed: carried along (m/s)")
	assert_lt(float(ends[1]), -2.0, "full thrust into the wall of a great cyclone: it gets on, slowly")
	ship.free()


func test_a_vehicle_left_parked_stays_there() -> void:
	var truck: Vehicle = load("res://scenes/_universe/vehicles/ground/trucks/truck.tscn").instantiate()
	truck._wind.wind = Vector3.BACK * 65.0
	assert_eq(truck._wind_now(), Vector3.ZERO, "hand brake on, nobody aboard")
	truck._handbrake = false
	assert_eq(truck._wind_now(), Vector3.BACK * 65.0, "brake off: it is blown along")
	truck.free()
	var ship: Spaceship = load("res://scenes/_universe/vehicles/spaceship/spaceship.tscn").instantiate()
	ship._wind.wind = Vector3.BACK * 65.0
	ship._handbrake = false
	assert_eq(ship._wind_now(), Vector3.ZERO, "engine off")
	ship._engine_on = true
	assert_gt(ship._wind_now().z, 30.0, "flying")
	ship.free()
