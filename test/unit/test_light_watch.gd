extends GutTest
## The lighting recorder (LightWatch, Alt+J): one press starts it, the next stops it, and a light is named
## with its owner so a log of a hundred "OmniLight3D" still says which one.


func test_one_press_starts_the_next_stops() -> void:
	var watch: LightWatch = add_child_autofree(LightWatch.new())
	assert_false(watch.is_recording())
	watch.toggle()
	assert_true(watch.is_recording())
	watch.toggle()
	assert_false(watch.is_recording())


func test_a_light_is_named_with_its_owner() -> void:
	var lamp_post := Node3D.new()
	lamp_post.name = "LampPost"
	var light := OmniLight3D.new()
	light.name = "Bulb"
	lamp_post.add_child(light)
	assert_eq(LightWatch._name_of(light), "LampPost/Bulb")
	lamp_post.free()
