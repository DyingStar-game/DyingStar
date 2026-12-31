extends GutTest

## CrowdRules: transfers, curfew, inspections, convoys; and what the plan makes of them (brigades, rounds).

const VILLAGE := "scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
const SEED := 4242
const DAY_S := 90000.0


func _rules() -> CrowdRules:
	return CrowdRules.from_facts({ "transferDays": 30.0, "curfewHour": 22.0, "hourShift": -5.5, "statuses": { "refugee": 0.1, "worker": 0.05, "foreman": 0.03 },
			"events": { "inspection": [1800000000, 1800043200], "convoy": { "at": 1800050000, "number": 1488, "share": 0.04, "until": 1800400000 } }, "kept": [17, 200018] })


func test_the_rules_read_back_as_they_were_said_and_an_older_simulator_has_none() -> void:
	var said := _rules()
	assert_eq(CrowdRules.from_wire(said.to_wire()).to_wire(), said.to_wire())
	assert_eq([said.hour_shift, CrowdRules.hour_shift_of(said.to_wire()), CrowdRules.hour_shift_of("")], [-5.5, -5.5, 0.0])
	assert_eq([said.transfer_days, said.curfew_hour, said.settled_share, said.kept], [30.0, 22.0, 0.08, { 17: 17, 18: 200018 }])
	assert_eq([said.convoy_at, said.convoy_number, said.convoy_share], [1800050000.0, 1488, 0.04])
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


## The whole village on the day a convoy passes, every [param step_h]: `func(snapshot, hour, places, routes)`.
func _convoy_day(looked_at: Callable, from_h := 0.0, to_h := 24.0, step_h := 0.05) -> CrowdSnapshot:
	var places := CrowdPlaces.of_scene(VILLAGE)
	var routes := CrowdPlaces.routes_of_scene(VILLAGE)
	var s := CrowdSnapshot.new()
	s.identity_seed = "convoy"
	s.size = 1500
	s.draw_cap = 1500
	s.day_s = DAY_S
	s.rules = _rules()
	s.know_days(places, routes)
	var day := s.rules.convoy_day(0.0, DAY_S)
	var h := from_h
	while h < to_h:
		s.set_time((day + h / 24.0) * DAY_S, (day + h / 24.0) * DAY_S)
		looked_at.call(s, h, places, routes)
		h += step_h
	return s


func test_a_convoy_takes_some_away_and_brings_as_many() -> void:
	var before := {}
	var after := {}
	var out := { 9.9: 0, 10.3: 0 }
	var s := _convoy_day(func(crowd: CrowdSnapshot, h: float, places: Array, routes: CrowdRoutes) -> void:
		for c in crowd.size:
			if not crowd.is_mover(c):
				continue
			(before if h < 10.0 else after)[c] = crowd.holder(c, places, routes)
			var now := crowd.plan(c, h, places, routes)
			if h > 9.99 and h < 10.02:
				assert_true(now["hidden"], "nobody of them is in sight as they are exchanged")
			for at: float in out:
				if absf(h - at) < 0.01:
					out[at] += int(not now["hidden"]), 9.005, 11.0, 0.1)
	gut.p("%d movers, in sight %s" % [before.size(), out])
	assert_between(before.size(), 20, 80)
	for c: int in before:
		assert_eq([CrowdRules.place_of(before[c]), after[c] - before[c]], [c, CrowdRules.PLACES], "somebody else, at the same bunk")
	assert_gt(out[9.9], before.size() / 2, "they queue for it before the depot")
	assert_gt(out[10.3], before.size() / 2, "the newcomers are out")
	assert_false(s.is_mover(17), "whoever counts stays")
	var moves := 0
	for c in s.size:
		moves += int(s.is_mover(c))
		assert_true(not s.is_mover(c) or CrowdStatus.of(s.village_seed(), c, "", { "refugee": 0.09 }) == CrowdStatus.REFUGEE)
	assert_eq(moves, before.size())


func test_nobody_jumps_on_the_day_of_a_convoy() -> void:
	var last := {}
	var jumps := []
	_convoy_day(func(crowd: CrowdSnapshot, h: float, places: Array, routes: CrowdRoutes) -> void:
		for c in 600:
			if crowd.is_mover(c):
				var now := crowd.plan(c, h, places, routes)
				var moved: float = (now["pos"] as Vector3).distance_to(last[c]["pos"]) if last.has(c) else 0.0
				if last.has(c) and not now["hidden"] and not last[c]["hidden"] and moved > 6.0:
					jumps.append([c, h, moved])
				last[c] = now, 7.0, 12.0, 1.0 / 3750.0 * 3.0)
	assert_gt(last.size(), 5)
	assert_eq(jumps, [])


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
