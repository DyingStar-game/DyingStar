extends GutTest

## The ties between the citizens of a crowd: each way the same, and among those who can know each other.

const Ties := preload("res://scenes/_universe/characters/crowd/crowd_ties.gd")
const CitizenName := preload("res://scenes/_universe/characters/crowd/citizen_name.gd")
const SEED := 4242
const SIZE := 645


func _of(place: int, came := PackedInt32Array()) -> Array:
	return Ties.of(SEED, place, SIZE, _holder.bind(came), _is_female, func(p: int) -> bool: return came.has(p))


func _holder(place: int, came: PackedInt32Array) -> int:
	return place + (CrowdRules.PLACES if came.has(place) else 0)


func _is_female(place: int) -> bool:
	return place % 3 == 0


func test_ties_go_both_ways_and_relatives_have_one_name() -> void:
	var count := { Ties.KIN: 0, Ties.FRIEND: 0, Ties.RIVAL: 0 }
	for place in SIZE:
		for tie: Dictionary in _of(place):
			count[tie["bond"]] += 1
			var other: int = tie["place"]
			assert_ne(other, place)
			assert_between(other, 0, SIZE - 1)
			assert_true(_of(other).any(func(t: Dictionary) -> bool: return t["place"] == place and t["bond"] == tie["bond"]))
			if tie["bond"] == Ties.KIN:
				var names := [place, other].map(func(p: int) -> String: return CitizenName.of(SEED, p, _is_female(p)).get_slice(" ", 1))
				assert_eq(names[0], names[1])
			else:
				assert_eq(place / CrowdPlan.BRIGADE, other / CrowdPlan.BRIGADE, "of one brigade")
	gut.p(count)
	assert_gt(count[Ties.KIN], SIZE / 4)
	assert_gt(count[Ties.FRIEND], SIZE / 2)
	assert_between(count[Ties.RIVAL], SIZE / 10, SIZE / 2)


func test_who_has_just_come_knows_only_those_who_came_too() -> void:
	var came := PackedInt32Array([20, 21, 34])
	assert_true(_of(20, came).any(func(t: Dictionary) -> bool: return t["place"] == 21 and t["bond"] == Ties.FRIEND))
	assert_eq(_of(34, came).filter(func(t: Dictionary) -> bool: return not came.has(t["place"])), [])
	for place in SIZE:
		if not came.has(place):
			assert_false(_of(place, came).any(func(t: Dictionary) -> bool: return came.has(t["place"])))
