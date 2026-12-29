extends GutTest
## The creator's overall shape (FaceAxes): every axis names real sliders, reads back where a look lies on
## it, and moving it moves its sliders by their shares -- nothing of an axis is stored; on a face drawn whole
## (FacePopulation), in its own sliders, among the people it is of.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_face_axes.gd -gexit


func test_every_axis_names_creator_sliders() -> void:
	var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FaceAxes.AXES_PATH))
	var labels: Dictionary = {}
	for axis: Dictionary in raw["axes"]:
		for key: String in axis["shares"]:
			assert_ne(CharacterAppearance.modifier_id(key), -1, "%s: %s is a creator slider" % [axis["id"], key])
		for key: String in axis["among_people"]:
			assert_true(FacePopulation.keys().has(key), "%s: %s is a slider of real heads" % [axis["id"], key])
		assert_false(labels.has(axis["label"]), "one label per axis")
		labels[axis["label"]] = true
	assert_eq(FaceAxes.axes().size(), (raw["axes"] as Array).size())
	assert_gt(FaceAxes.axes().size(), 5)


func test_moving_an_axis_reads_back() -> void:
	for axis: Array in FaceAxes.axes():
		var look := CharacterAppearance.new()
		assert_almost_eq(FaceAxes.value_of(look, axis), 0.0, 1e-6, "%s: the neutral face is at 0" % axis[0])
		FaceAxes.move(look, axis, 0.5)
		assert_almost_eq(FaceAxes.value_of(look, axis), 0.5, 0.02, "%s: moved to 0.5, read at 0.5" % axis[0])
		FaceAxes.move(look, axis, -0.5)
		assert_almost_eq(FaceAxes.value_of(look, axis), 0.0, 0.02, "%s: and back" % axis[0])


# Was (2026-12-25): on a face drawn whole the eight lines read 0 whoever it was, so that their dice drew nothing and their
# locks kept nothing.
func test_a_face_drawn_whole_has_its_place_on_every_axis() -> void:
	const PEOPLE: int = 150
	var looks: Array[CharacterAppearance] = []
	for i in PEOPLE:
		looks.append(CharacterAppearance.random(9000 + i))
	for axis: Array in FaceAxes.axes():
		var sum: float = 0.0
		var squares: float = 0.0
		for look: CharacterAppearance in looks:
			var at: float = FaceAxes.value_of(look, axis)
			sum += at
			squares += at * at
		assert_almost_eq(sum / PEOPLE, 0.0, 0.12, "%s: people stand on both sides of their mean" % axis[0])
		assert_between(sqrt(squares / PEOPLE), 0.3, 0.5, "%s: spread as real heads are, full travel being 2.5 deviations" % axis[0])
	var man: CharacterAppearance = looks[0]
	for axis: Array in FaceAxes.axes():
		var before: float = FaceAxes.value_of(man, axis)
		FaceAxes.move(man, axis, 0.3 if before < 0.0 else -0.3)
		assert_almost_eq(FaceAxes.value_of(man, axis), before + (0.3 if before < 0.0 else -0.3), 0.01, "%s: moved by 0.3" % axis[0])
		var flame: Array = man.modifiers.keys().filter(func(id: int) -> bool:
			return String(CharacterAppearance.catalogue()["modifiers"][id]["key"]).begins_with("FLAME_"))
		assert_true(flame.is_empty(), "%s: in the sliders its face is made of" % axis[0])
		assert_false(FacePopulation.own(man).is_empty(), "still one of the population's faces")


func test_a_move_keeps_sliders_in_range() -> void:
	for look: CharacterAppearance in [CharacterAppearance.new(), CharacterAppearance.random(3)] as Array[CharacterAppearance]:
		for axis: Array in FaceAxes.axes():
			FaceAxes.move(look, axis, 5.0)
		var sliders: Array = CharacterAppearance.catalogue()["modifiers"]
		for id: int in look.modifiers:
			assert_between(float(look.modifiers[id]), 0.0 if sliders[id]["unipolar"] else -1.0, 1.0)
		var copy: CharacterAppearance = CharacterAppearance.decode(look.encode())
		assert_not_null(copy, "an axis-made look is a valid look")
