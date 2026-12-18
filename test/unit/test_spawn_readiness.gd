extends GutTest
## The spawn splash's steps (SpawnReadiness): shown in order, lifted once none holds after the minimum, or at
## the maximum whatever holds; the log says which held and until when.


func _steps(holding: Dictionary) -> SpawnReadiness:
	var steps := SpawnReadiness.new()
	for step_name: StringName in [&"zone", &"terrain", &"textures"]:
		steps.add(step_name, "%%LOADING_" + String(step_name).to_upper(), func() -> bool: return holding[step_name])
	return steps


func test_the_first_step_still_holding_is_shown() -> void:
	var holding := {&"zone": false, &"terrain": true, &"textures": true}
	var steps := _steps(holding)
	steps.poll(0.1)
	assert_eq(steps.pending(), [&"terrain", &"textures"] as Array[StringName])
	assert_eq(steps.current_text(), "%%LOADING_TERRAIN")
	assert_almost_eq(steps.fraction(), 1.0 / 3.0, 1.0e-6)
	holding[&"terrain"] = false
	steps.poll(0.1)
	assert_eq(steps.current_text(), "%%LOADING_TEXTURES")


func test_it_lifts_after_the_minimum_once_nothing_holds() -> void:
	var holding := {&"zone": false, &"terrain": false, &"textures": false}
	var steps := _steps(holding)
	steps.poll(1.0)
	assert_false(steps.ready_to_lift(), "the minimum first: the world draws behind the splash")
	steps.poll(SpawnReadiness.MIN_S)
	assert_true(steps.ready_to_lift())
	assert_eq(steps.current_text(), "")
	assert_eq(steps.held_report(), "the minimum")


func test_a_step_that_stops_holding_is_no_longer_pending_even_without_time_passing() -> void:
	var holding := {&"zone": true, &"terrain": false, &"textures": false}
	var steps := _steps(holding)
	steps.poll(SpawnReadiness.MIN_S)
	assert_false(steps.ready_to_lift())
	holding[&"zone"] = false
	steps.poll(0.0)
	assert_true(steps.ready_to_lift())


func test_it_lifts_at_the_maximum_whatever_holds() -> void:
	var holding := {&"zone": false, &"terrain": true, &"textures": false}
	var steps := _steps(holding)
	steps.poll(SpawnReadiness.MAX_S - 1.0)
	assert_false(steps.ready_to_lift(), "the ground is still coming")
	assert_false(steps.timed_out())
	steps.poll(1.0)
	assert_true(steps.ready_to_lift())
	assert_true(steps.timed_out())
	assert_eq(steps.pending(), [&"terrain"] as Array[StringName])


func test_the_report_says_which_step_held_and_until_when() -> void:
	var holding := {&"zone": true, &"terrain": true, &"textures": false}
	var steps := _steps(holding)
	steps.poll(1.0)
	holding[&"zone"] = false
	steps.poll(2.0)
	assert_eq(steps.held_report(), "zone 1.0 s, terrain 3.0 s")


func test_the_step_shown_gives_its_figures() -> void:
	var left := [37]
	var steps := SpawnReadiness.new()
	steps.add(&"zone", "%%LOADING_NETWORK", func() -> bool: return left[0] > 0, func() -> String: return str(left[0]))
	steps.add(&"sun", "%%LOADING_LIGHTS", func() -> bool: return true)
	steps.poll(0.1)
	assert_eq(steps.current_detail(), "37")
	left[0] = 0
	steps.poll(0.1)
	assert_eq(steps.current_text(), "%%LOADING_LIGHTS")
	assert_eq(steps.current_detail(), "", "a step without figures")


## Woken up lying in bed, the body is placed by the bed and never aligns with the vertical: the splash
## waited its whole timeout on it (60 s at every spawn, 2026-12-02). Held, only the day/night must settle.
func test_a_body_held_by_a_bed_waits_for_the_day_and_night_only() -> void:
	assert_true(SpawnReadiness.light_settled(false, true, true), "lying down: the up is steady, that is enough")
	assert_false(SpawnReadiness.light_settled(false, false, true), "lying down, the up still swinging")
	assert_false(SpawnReadiness.light_settled(false, true, false), "standing: the body must align too")
	assert_true(SpawnReadiness.light_settled(true, true, false))
