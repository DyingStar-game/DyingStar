extends GutTest
## The light the leaves pass on: as ever in the sun and at night, more under a closed ceiling of cloud (FoliageField.leaf_light).

const Field := preload("res://scenes/planet/nova/foliage/foliage_field.gd")


func test_the_sun_keeps_its_light() -> void:
	assert_almost_eq(Field.leaf_light(Color(3.0, 2.8, 2.4), Color.BLACK), Field.UNDER_LIGHT, 1e-5, "clear sky")
	assert_almost_eq(Field.leaf_light(Color.BLACK, Color(0.0002, 0.0002, 0.0002)), Field.UNDER_LIGHT * Field.UNDER_CLOUDS, 1e-5,
			"night: all of it from the sky, next to nothing")
	assert_almost_eq(Field.leaf_light(Color.BLACK, Color.BLACK), Field.UNDER_LIGHT, 1e-5, "no light at all")


func test_a_closed_ceiling_lights_the_leaves_from_all_round() -> void:
	var soft := Color(0.34, 0.30, 0.24)
	assert_almost_eq(Field.leaf_light(Color.BLACK, soft), Field.UNDER_LIGHT * Field.UNDER_CLOUDS, 1e-4)
	assert_between(Field.leaf_light(soft, soft), Field.UNDER_LIGHT, Field.UNDER_LIGHT * Field.UNDER_CLOUDS, "half sun, half cloud")
