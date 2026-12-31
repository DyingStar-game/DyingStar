extends GutTest

## MineLiftRiders: the miners who take the mine's lift, the players first.

var rules: MineLiftRiders
var rider: MineLiftRiders.Rider


func before_each() -> void:
	rules = MineLiftRiders.new()
	rider = rules.wait_at(0, 2)


func _run(seconds: float, stop: int, vehicle := false, players := PackedVector2Array()) -> void:
	for i in int(seconds * 20.0):
		rules.step(0.05, stop < 0, stop, vehicle, players)


func test_they_get_on_after_the_players_and_off_at_the_next_level() -> void:
	_run(20.0, -1)
	assert_false(rider.on_deck(), "nobody boards a lift that runs")
	_run(MineLiftRiders.ON_AFTER_S - 1.0, 2)
	assert_false(rider.walks(), "players off first")
	_run(15.0, 2)
	assert_eq(rider.at, MineLiftRiders.ABOARD[0])
	_run(30.0, -1)
	assert_eq(rider.at, MineLiftRiders.ABOARD[0])
	_run(15.0, 3)
	assert_eq(rider.at, MineLiftRiders.WAITING[0])
	assert_eq(rider.level, 3)
	_run(30.0, 3)
	assert_false(rider.on_deck(), "this is where they were going")
	_run(10.0, -1)
	_run(20.0, 3)
	assert_true(rider.on_deck(), "at the lift's next halt they may take it again")


func test_another_level_s_halt_is_not_theirs() -> void:
	_run(30.0, 1)
	assert_eq(rider.at, MineLiftRiders.WAITING[0])


func test_a_lift_that_leaves_does_not_wait_for_them() -> void:
	_run(MineLiftRiders.ON_AFTER_S + 1.0, 2)
	assert_true(rider.walks())
	assert_false(rider.on_deck())
	_run(5.0, -1)
	assert_eq(rider.at, MineLiftRiders.WAITING[0], "still in the station: back to their place")


func test_a_vehicle_has_the_deck() -> void:
	_run(30.0, 2, true)
	assert_false(rider.on_deck())
	_run(30.0, 2)
	assert_true(rider.on_deck())
	_run(15.0, 2, true)
	assert_false(rider.on_deck(), "they leave it the room")


func test_a_player_on_their_place_keeps_it() -> void:
	_run(30.0, 2, false, PackedVector2Array([MineLiftRiders.ABOARD[0]]))
	assert_false(rider.on_deck())


func test_the_level_where_the_platform_stands() -> void:
	var levels := PackedFloat32Array([40.0, 110.0, 180.0])
	assert_eq(MineLiftRiders.level_at(levels, 0.0), -1, "the surface")
	assert_eq(MineLiftRiders.level_at(levels, 110.2), 1)
	assert_eq(MineLiftRiders.level_at(levels, 75.0), -1)
