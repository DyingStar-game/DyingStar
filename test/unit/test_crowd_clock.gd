extends GutTest

const PLACES := [
	{ "kind": "home", "pos": Vector3(0, 0, 0) },
	{ "kind": "work", "pos": Vector3(60, 0, 0) },
	{ "kind": "leisure", "pos": Vector3(30, 0, 40) },
]
const PLANET_DAY_S := 11.74 * 3600.0


func test_hour_follows_the_given_day() -> void:
	assert_almost_eq(CrowdPlan.hour_at(PLANET_DAY_S * 0.5, PLANET_DAY_S), 12.0, 0.0001)
	assert_almost_eq(CrowdPlan.hour_at(PLANET_DAY_S * 2.25, PLANET_DAY_S), 6.0, 0.0001)


func test_a_trip_lasts_the_same_seconds_whatever_the_day() -> void:
	var there := Vector3(70, 0, 0)
	var short := CrowdPlan.leg_hours(0, Vector3.ZERO, 1, there, null, CrowdPlan.DAY_LENGTH_S) * CrowdPlan.hour_s(CrowdPlan.DAY_LENGTH_S)
	var long := CrowdPlan.leg_hours(0, Vector3.ZERO, 1, there, null, PLANET_DAY_S) * CrowdPlan.hour_s(PLANET_DAY_S)
	assert_almost_eq(short, long, 0.001)
	assert_almost_eq(long, 70.0 / CrowdPlan.WALK_SPEED_M_S, 0.001)


func test_citizens_walk_at_a_human_pace_on_a_real_day() -> void:
	# Two looks 1 s apart in the morning commute: nobody moves faster than a run.
	var seed_value := 4242
	var hour_per_s := 1.0 / CrowdPlan.hour_s(PLANET_DAY_S)
	var walkers := 0
	for c in 60:
		for h in range(60, 100):
			var at := h * 0.1
			var a := CrowdPlan.plan(seed_value, c, at, PLACES, null, PLANET_DAY_S)
			var b := CrowdPlan.plan(seed_value, c, at + hour_per_s, PLACES, null, PLANET_DAY_S)
			var step: float = (a["pos"] as Vector3).distance_to(b["pos"])
			if a["hidden"] or b["hidden"]:
				continue  # out of bed at the other end of the room: nobody sees it
			assert_lt(step, 4.0, "citizen %d at %.1f" % [c, at])
			if int(a["activity"]) == CrowdPlan.Activity.COMMUTING:
				walkers += 1
	assert_gt(walkers, 0)
