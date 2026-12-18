extends GutTest
## Charpy's measure (CharpyImpact): the energy of a collision from the closing speed, the masses and the
## impulse, against hand-computed values (Batista, arXiv physics/0601168, eq. 10-17).

const TRUCK_KG := 1425.0
const V0 := CharpyImpact.V0_DEFAULT_MS


func test_restitution_follows_the_vehicle_rule() -> void:
	assert_eq(CharpyImpact.restitution(0.5), 1.0, "under v0 everything springs back")
	assert_eq(CharpyImpact.restitution(V0), 1.0, "at v0 too")
	assert_almost_eq(CharpyImpact.restitution(2.0 * V0), 0.5, 1e-6, "e = v0 / v")
	assert_almost_eq(CharpyImpact.restitution(5.0 * V0), 0.2, 1e-6)


func test_nothing_is_dissipated_under_v0() -> void:
	assert_eq(CharpyImpact.energy_from_speed(TRUCK_KG, 3.0 / 3.6), 0.0, "a 3 km/h touch leaves nothing")
	assert_eq(CharpyImpact.energy_from_speed(TRUCK_KG, -10.0), 0.0, "two points moving apart are no blow")
	assert_eq(CharpyImpact.energy_from_speed(0.0, 10.0), 0.0, "nothing can move: nothing to dissipate")


func test_the_truck_into_a_wall_matches_the_report() -> void:
	# The R&D report's figures: ~2.6 kJ at 8 km/h, ~137 kJ at 50 km/h, for the empty truck.
	assert_almost_eq(CharpyImpact.energy_from_speed(TRUCK_KG, 8.0 / 3.6), 2639.0, 1.0)
	assert_almost_eq(CharpyImpact.energy_from_speed(TRUCK_KG, 50.0 / 3.6), 136562.5, 1.0)


func test_the_share_dissipated_rises_fast_past_v0() -> void:
	var kinetic := func(v: float) -> float: return 0.5 * TRUCK_KG * v * v
	assert_almost_eq(CharpyImpact.energy_from_speed(TRUCK_KG, 2.0 * V0) / kinetic.call(2.0 * V0), 0.75, 1e-6)
	assert_almost_eq(CharpyImpact.energy_from_speed(TRUCK_KG, 5.0 * V0) / kinetic.call(5.0 * V0), 0.96, 1e-6)


func test_the_impulse_cross_check_agrees_with_the_speed() -> void:
	# Against a wall the wall gives back the impulse J = m * v * (1 + e): both formulas then agree.
	var v := 30.0 / 3.6
	var e := CharpyImpact.restitution(v)
	var j := TRUCK_KG * v * (1.0 + e)
	assert_almost_eq(CharpyImpact.energy_from_impulse(j, v), CharpyImpact.energy_from_speed(TRUCK_KG, v), 0.5)
	assert_eq(CharpyImpact.energy_from_impulse(j, 0.5), 0.0, "under v0, no energy either way")


func test_pair_mass_is_the_reduced_mass() -> void:
	assert_almost_eq(CharpyImpact.pair_mass(1.0 / TRUCK_KG, 0.0), TRUCK_KG, 1e-3, "an immovable wall: all the mass")
	assert_almost_eq(CharpyImpact.pair_mass(1.0 / TRUCK_KG, 1.0 / TRUCK_KG), TRUCK_KG * 0.5, 1e-3,
			"two trucks: half of one")
	assert_eq(CharpyImpact.pair_mass(0.0, 0.0), 0.0, "two immovable bodies")


func test_a_blow_off_the_centre_meets_less_mass() -> void:
	var inv_i := Basis.from_scale(Vector3.ONE / 1000.0)  # I = 1000 kg.m^2 about every axis
	var n := Vector3.BACK
	var central := CharpyImpact.effective_mass(1.0 / TRUCK_KG, inv_i, Vector3.ZERO, n)
	assert_almost_eq(central, TRUCK_KG, 1e-3, "through the centre of mass: the whole mass")
	var lever := CharpyImpact.effective_mass(1.0 / TRUCK_KG, inv_i, Vector3(1.0, 0.0, 0.0), n)
	# 1 / (1/1425 + 1^2 / 1000) = 587.6 kg
	assert_almost_eq(lever, 587.63, 0.01, "1 m off the centre, the body turns away")
	var along := CharpyImpact.effective_mass(1.0 / TRUCK_KG, inv_i, Vector3(0.0, 0.0, 2.0), n)
	assert_almost_eq(along, TRUCK_KG, 1e-3, "an arm along the normal turns nothing")
	assert_eq(CharpyImpact.effective_mass(0.0, inv_i, Vector3.ONE, n), INF, "immovable")


func test_closing_speed_follows_godots_normal() -> void:
	# The normal points from the other body towards this one: driving into a wall ahead (-Z) gives +Z.
	assert_almost_eq(CharpyImpact.closing_speed(Vector3(0, 0, -5), Vector3.ZERO, Vector3.BACK), 5.0, 1e-6)
	assert_almost_eq(CharpyImpact.closing_speed(Vector3(0, 0, 5), Vector3.ZERO, Vector3.BACK), -5.0, 1e-6,
			"backing away")
	assert_almost_eq(CharpyImpact.closing_speed(Vector3(3, 0, 0), Vector3.ZERO, Vector3.BACK), 0.0, 1e-6,
			"sliding along the wall closes nothing")
