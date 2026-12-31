extends GutTest


func test_a_dye_takes_on_blue_cloth_and_leaves_the_rest() -> void:
	var blue := Color(0.1, 0.35, 0.75)
	for tint in range(1, GarmentTint.DYES.size() + 1):
		assert_ne(GarmentTint.dyed_colour(blue, tint), blue)
		for other: Color in [Color.WHITE, Color(1.0, 0.6, 0.1), Color(0.3, 0.3, 0.3)]:
			assert_eq(GarmentTint.dyed_colour(other, tint), other, "a trim, a sleeve, a logo")
	assert_eq(GarmentTint.dyed_colour(blue, 0), blue, "0 is its own colours")


func test_a_citizen_has_colours_of_their_own_over_the_body_of_their_look() -> void:
	var seen := {}
	for citizen in 300:
		var look := CrowdLooks.citizen_look(99, citizen)
		var plain := CrowdLooks.appearance(99, CrowdLooks.variant_of(99, citizen))
		assert_eq(look.shape_hash(), plain.shape_hash(), "no new body to bake")
		seen[[look.look_hash(), CrowdLooks.dye_of(99, citizen)]] = true
	assert_gt(seen.size(), 250, "hardly two alike")
