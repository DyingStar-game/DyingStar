extends GutTest

## The crowd lives by the sun of its village: noon when the star is at its highest there.

const NOW := 1798382109.0  # 27 December 2026: the villages slept through a sunny afternoon


func _sandbox() -> Planet:
	var planet := Planet.new()
	planet.rotation_period_hours = 25.0
	planet.axial_tilt_deg = 15.0
	planet.orbit_periapsis_au = 0.5335
	planet.orbit_apoapsis_au = 0.5665
	planet.orbit_inclination_deg = 1.5
	planet.orbit_ascending_node_deg = 110.0
	planet.orbit_arg_periapsis_deg = 45.0
	planet.orbit_mean_anomaly_deg = 20.0
	planet.orbit_mass_earths = 4.7059360000000005e24 / Planet.MASS_EARTH
	planet.orbit_primary_mass_kg = 1.5088184e30
	return autofree(planet)


## The NPC gateway's figures (services/npc, solar.rs), number for number.
func test_the_shift_is_the_one_the_npcs_count() -> void:
	var at := Vector3(cos(deg_to_rad(39.56)), 0.4, sin(deg_to_rad(39.56)))
	assert_almost_eq(_sandbox().solar_shift_s(at, NOW) / 3600.0 / 25.0 * 24.0, 15.37889985, 0.0001)
	assert_almost_eq(_sandbox().solar_shift_s(at, NOW + 90000.0) / 3600.0 / 25.0 * 24.0, 15.26676019, 0.0001)


func test_noon_is_when_the_star_is_highest() -> void:
	var planet := _sandbox()
	var here := Vector3(cos(0.69), 0.45, sin(0.69)).normalized()
	var best := -2.0
	var hour := -1.0
	for q in 250:
		var t := NOW + q * 360.0
		var height := (planet.spin_basis_at(t) * here).dot(-planet.orbit_offset_at(t).normalized())
		if height > best:
			best = height
			hour = CrowdPlan.hour_at(t + planet.solar_shift_s(here, t), 90000.0)
	assert_almost_eq(hour, 12.0, 0.15)


func test_a_body_that_does_not_turn_round_a_star_has_no_shift() -> void:
	var planet: Planet = autofree(Planet.new())
	assert_eq(planet.solar_shift_s(Vector3.RIGHT, NOW), 0.0)
