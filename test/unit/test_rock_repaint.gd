extends GutTest
## A rock that moves carries `can_be_breakable` with every pose (both ride channel 0): told what it knows already,
## it is neither weighed nor repainted (1 100 times a second down a mine, prod log 2026-12-22).


class CountingRock:
	extends RockMining
	var painted := 0

	func _ready() -> void:
		pass

	func _client_ready() -> void:
		painted += 1


func test_only_a_change_repaints() -> void:
	var rock := CountingRock.new()
	autofree(rock)
	rock.apply_prop_data({"can_be_breakable": true, "position": {"x": 0.0, "y": 0.0, "z": 0.0}})
	assert_true(rock.can_be_breakable)
	assert_eq(rock.painted, 1, "it became breakable: painted")
	for step in 5:
		rock.apply_prop_data({"can_be_breakable": true, "inert_density": rock.inert_density})
	assert_eq(rock.painted, 1, "the same again: left alone")
	rock.apply_prop_data({"can_be_breakable": false})
	assert_false(rock.can_be_breakable)
	assert_eq(rock.painted, 2, "a change back is painted too")
