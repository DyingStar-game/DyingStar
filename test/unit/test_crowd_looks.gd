extends GutTest

func test_variants_in_range_and_stable() -> void:
	for c in 500:
		var v := CrowdLooks.variant_of(1234, c)
		assert_between(v, 0, CrowdLooks.VARIANTS - 1)
		assert_eq(v, CrowdLooks.variant_of(1234, c))


func test_variants_are_spread() -> void:
	var counts := {}
	for c in 2400:
		var v := CrowdLooks.variant_of(99, c)
		counts[v] = int(counts.get(v, 0)) + 1
	assert_eq(counts.size(), CrowdLooks.VARIANTS)
	for v in counts:
		assert_between(int(counts[v]), 50, 160, "variant %d" % v)


func test_villages_differ() -> void:
	assert_ne(CrowdLooks.look_seed(1, 0), CrowdLooks.look_seed(2, 0))
	assert_ne(CrowdLooks.look_seed(1, 0), CrowdLooks.look_seed(1, 1))


func test_height_within_spread() -> void:
	for c in 300:
		var h := CrowdLooks.height_of(7, c)
		assert_between(h, 1.0 - CrowdLooks.HEIGHT_SPREAD - 0.001, 1.0 + CrowdLooks.HEIGHT_SPREAD + 0.001)


func test_those_who_meet_do_not_all_wear_the_same_look() -> void:
	var by_corner := {}
	for c in 6000:
		var corner := int(CrowdPlan.unit(5, c, 40) * CrowdPlan.CORNERS)
		(by_corner.get_or_add(corner, {}) as Dictionary)[CrowdLooks.variant_of(5, c)] = true
	for corner: int in by_corner:
		assert_gt((by_corner[corner] as Dictionary).size(), 12)
