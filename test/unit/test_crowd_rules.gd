extends GutTest

## CrowdRules: transfers, curfew, inspections; and what the plan makes of them (brigades, rounds).

const VILLAGE := "scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
const SEED := 4242
const DAY_S := 90000.0


func _rules() -> CrowdRules:
	return CrowdRules.from_facts({ "transferDays": 30.0, "curfewHour": 22.0, "hourShift": -5.5, "statuses": { "refugee": 0.1, "worker": 0.05, "foreman": 0.03 },
			"events": { "inspection": [1800000000, 1800043200], "convoy": true }, "kept": [17, 200018] })


func test_the_rules_read_back_as_they_were_said_and_an_older_simulator_has_none() -> void:
	var said := _rules()
	assert_eq(CrowdRules.from_wire(said.to_wire()).to_wire(), said.to_wire())
	assert_eq([said.hour_shift, CrowdRules.hour_shift_of(said.to_wire()), CrowdRules.hour_shift_of("")], [-5.5, -5.5, 0.0])
	assert_eq([said.transfer_days, said.curfew_hour, said.settled_share, said.kept], [30.0, 22.0, 0.08, { 17: 17, 18: 200018 }])
	var none := CrowdRules.from_facts({})
	assert_eq([none.transfer_days, none.curfew_hour, none.is_strict(1800000000.0)], [0.0, 0.0, false])
	assert_eq(none.holder(SEED, 5, true, 900, DAY_S), 5, "nobody is moved")
	assert_eq(CrowdRules.from_wire("").to_wire(), CrowdRules.new().to_wire())


func test_transfers_are_spread_over_the_stay_and_spare_those_who_count() -> void:
	var rules := _rules()
	var day := CrowdRules.day_of(1800000000.0, DAY_S, 0.0)
	var stay := roundi(30.0 * 86400.0 / DAY_S)
	var moved := 0
	for place in 2000:
		var before := rules.holder(SEED, place, true, day, DAY_S)
		var after := rules.holder(SEED, place, true, day + 1, DAY_S)
		moved += int(before != after)
		assert_eq(CrowdRules.place_of(after), place)
		assert_ne(rules.holder(SEED, place, true, day + stay, DAY_S), before if not rules.kept.has(place) else -1, "gone after their stay")
		assert_eq(rules.holder(SEED, place, false, day + stay, DAY_S), rules.kept.get(place, place), "a post is kept")
	assert_between(moved, 2000 / stay / 2, 2000 / stay * 2, "one in so many each night")
	assert_eq(rules.holder(SEED, 18, true, day + 500, DAY_S), 200018)


func test_a_day_starts_at_ones_own_midnight() -> void:
	for lag: float in [0.0, 12.0]:
		var day := CrowdRules.day_of(1800000000.0, DAY_S, lag)
		var start := CrowdRules.start_of(day, DAY_S, lag)
		assert_between(1800000000.0 - start, 0.0, DAY_S)
		assert_almost_eq(fposmod(CrowdPlan.hour_at(start + 0.001, DAY_S) + lag, 24.0), 0.0, 0.01)


func test_the_itinerants_are_in_by_the_curfew_and_earlier_under_inspection() -> void:
	var places := CrowdPlaces.of_scene(VILLAGE)
	var routes := CrowdPlaces.routes_of_scene(VILLAGE)
	var rules := _rules()
	var out_late := 0
	var guards_out := 0
	for c in 400:
		var usual := CrowdPlan.profile(SEED, c, places, routes, DAY_S, rules)
		var strict := CrowdPlan.profile(SEED, c, places, routes, DAY_S, rules, true)
		if usual.moves_on and usual.lag == 0.0:
			out_late += int(not CrowdPlan.at(usual, 22.05)["hidden"])
			assert_lte(strict.sleep, usual.sleep)
			assert_lt(strict.sleep, 20.6)
		if strict.rounds != null:
			guards_out += 1
	assert_eq(out_late, 0)
	assert_gt(guards_out, 0, "the guards are out on their rounds")


func test_a_brigade_lives_and_walks_together() -> void:
	var places := CrowdPlaces.of_scene(VILLAGE)
	var routes := CrowdPlaces.routes_of_scene(VILLAGE)
	var files := 0
	for brigade in 40:
		var mates: Array = range(brigade * 10, brigade * 10 + 10).map(func(c: int) -> CrowdPlan.Profile:
			return CrowdPlan.profile(SEED, c, places, routes, DAY_S)).filter(func(p: CrowdPlan.Profile) -> bool: return p.moves_on)
		for p: CrowdPlan.Profile in mates:
			assert_eq([p.home, p.work, p.lag], [mates[0].home, mates[0].work, mates[0].lag])
			assert_lt(absf(p.leave - mates[0].leave) * CrowdPlan.hour_s(DAY_S), 10 * CrowdPlan.RANK_S + 0.1)
		files += int(mates.size() >= 7)
	assert_gt(files, 20, "most of them are of the production")


func test_the_guards_of_a_beat_walk_it_together() -> void:
	var places := CrowdPlaces.of_scene(VILLAGE)
	var routes := CrowdPlaces.routes_of_scene(VILLAGE)
	var beats := {}
	for c in 3000:
		var p := CrowdPlan.profile(SEED, c, places, routes, DAY_S)
		if p.rounds == null:
			continue
		var now := CrowdPlan.at(p, 13.0 - p.lag)
		assert_eq(now["activity"], CrowdPlan.Activity.WORKING)
		(beats.get_or_add([p.rounds.a, p.rounds.b, p.lag], []) as Array).append(now["pos"])
	assert_gt(beats.size(), 1)
	for beat: Array in beats.values():
		for at: Vector3 in beat:
			assert_lt(at.distance_to(beat[0]), 25.0)
