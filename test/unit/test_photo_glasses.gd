extends GutTest

## A photo of somebody with glasses (PhotoLines' "glasses"): what they hide is not read as if it were not there.
##
## Was (2026-12-29): nobody with a pair on had been tried. People of 50 to 60 had the smooth face of someone of 30, Black and Indian people
## blue eyes one time in three, and made-up eyes came out bare.

const FACE := "res://test/data/face/npc_face.png"
## The cheeks of a fair face, the white of its eyes and a brown iris with a window or a lamp on the lens before it (linear).
const FAIR := Vector3(0.44, 0.27, 0.19)
const EYE_WHITE := Vector3(0.3, 0.25, 0.2)
const IRIS_BEHIND_A_GLARE := Vector3(0.07, 0.09, 0.13)


## The lines' network's outputs for a face whose lines are [param lines] deep (PhotoLines.ZONES, logarithms), of which it doubts by
## [param doubt] (the same), read alike in the mirror.
func _outputs(lines: Array[float], doubt: Array[float]) -> Dictionary:
	var once: Array[float] = lines + doubt
	var chin := PackedFloat32Array()
	chin.resize(PhotoLines.CHIN_TOLD * 2)
	return {"lines": PackedFloat32Array(once + once), "chin_told": chin}


func _someone(female: bool, years: float) -> CharacterAppearance:
	return PhotoTraits.blank({"male": 0.0 if female else 1.0, "years": years, "groups": _of(0)})


## The odds of the seven origins of somebody of the [param group]th.
func _of(group: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(PhotoTraits.ORIGINS_OF.size())
	out[group] = 1.0
	return out


## Most people's lines at [param wrinkles] as the network tells them: whole, or through glasses, which leave hardly any about the eyes.
func _lined(look: CharacterAppearance, wrinkles: float, through_glasses: bool) -> Dictionary:
	var lines := PackedFloat32Array()
	for zone in PhotoLines.ZONES:
		lines.append(log(ComplexionMaps.usual_lines(zone, wrinkles, 1.0 if look.is_female() else -1.0, look.kin())))
	if through_glasses:
		lines[0] -= PhotoLines.GLASSES_FOREHEAD
		lines[1] -= 1.8
		lines[2] -= 3.1
		lines[3] -= 6.5
	return {"lines": lines, "dimple": 0.02, "kind": 0, "height": 0.5, "deep": 0.0, "glasses": 1.0 if through_glasses else 0.0}


func test_glasses_are_told_by_what_they_hide() -> void:
	# (The mean of what the network gives of FFHQ's people of 40 to 50, without and with a pair.)
	var bare: Dictionary = PhotoLines.of_outputs(_outputs([-0.4, -0.9, -0.6, -0.2, 0.0, -1.1, -0.3, -0.2],
			[-0.3, 0.0, -0.3, -0.7, -0.9, 0.0, -0.4, -1.0]))
	var worn: Dictionary = PhotoLines.of_outputs(_outputs([-1.2, -2.3, -3.8, -6.8, 0.0, -1.4, -0.5, -0.1],
			[0.0, 0.3, 0.6, 1.0, -0.9, 0.0, -0.4, -1.0]))
	assert_false(PhotoLines.wears_glasses(bare))
	assert_true(PhotoLines.wears_glasses(worn))
	assert_false(PhotoLines.wears_glasses({}), "without the network nobody does")


func test_whoever_wears_glasses_keeps_the_wrinkles_of_their_age() -> void:
	for female: bool in [true, false]:
		var look: CharacterAppearance = _someone(female, 55.0)
		PhotoLines.wear(look, _lined(look, 0.6, false), false)
		var without: float = look.wrinkles
		assert_almost_eq(without, 0.6, 0.011)
		var left: Dictionary = PhotoLines.wear(look, _lined(look, 0.6, true), false)
		assert_almost_eq(look.wrinkles, without, 0.03, "the lines that show tell them")
		for place in PhotoLines.GLASSES_HIDE:
			assert_eq(left["lines"][PhotoLines.ZONES[place]], 0.0, "those that do not are most people's")
		var blind: Dictionary = _lined(look, 0.6, true).merged({"glasses": 0.0}, true)
		PhotoLines.wear(look, blind, false)
		assert_lt(look.wrinkles, 0.35, "read as if they wore none, they would be young")


func test_a_glare_on_a_lens_is_no_blue_eye() -> void:
	var seen: Dictionary = {"skin": FAIR, "iris": IRIS_BEHIND_A_GLARE, "sclera": EYE_WHITE, "iris_radius": 12.0}
	var of := func(group: int, glasses: float) -> int:
		return PhotoAppearance.estimate(seen, 0.35, {"groups": _of(group), "glasses": glasses})["eye_colour"]
	for group in [1, 3, 4, 5]:
		for glasses: float in [0.0, 1.0]:
			assert_has(PhotoAppearance.EYE_FAMILIES[0], of.call(group, glasses), "origin %d's eyes are brown, however blue it is" % group)
	assert_has(PhotoAppearance.EYE_FAMILIES[2], of.call(0, 0.0), "on a European face it may be their eyes'")


func test_the_eyes_make_up_is_told_behind_glasses() -> void:
	var mascara: int = CharacterAppearance.slot_of("eyelashes", CharacterAppearance.MASCARA)
	var told := PackedFloat32Array()
	told.resize(PhotoMakeup.TOLD)
	told.fill(-4.0)
	told[0] = -0.7  # (a third: what is left of the odds of a line behind a pair of lenses)
	told[PhotoMakeup.LINE_TOLD] = -0.4
	var before: PackedFloat32Array = told.duplicate()
	var bare: Dictionary = PhotoMakeup.of(told, {}, {"eyes": 0.5, "groups": _of(0)})
	var worn: Dictionary = PhotoMakeup.of(told, {}, {"eyes": 0.5, "groups": _of(0), "glasses": 1.0})
	assert_eq([bare["eye_liner"], bare["eyelashes"]], [0, 0], "too little for eyes that nothing hides")
	assert_eq([worn["eye_liner"], worn["eyelashes"], worn["eye_shadow"]], [1, mascara, 0], "enough through glasses")
	assert_eq(told, before, "what was read is left as it was")


func test_glasses_do_not_darken_a_skin() -> void:
	var told: Dictionary = {}
	for colour in PhotoLook.COLOURS:
		told[colour] = 0.4
	var bare: float = PhotoLook.colours_of({"colours": told}, 0.0, _of(0))[&"skin_tone"]
	var worn: float = PhotoLook.colours_of({"colours": told}, 0.0, _of(0), 40.0, true)[&"skin_tone"]
	assert_almost_eq(bare - worn, PhotoLook.TONE_LAW.y * PhotoLook.TONE_BEHIND_GLASSES, 1e-5)


func test_the_player_is_asked_to_take_them_off() -> void:
	var measures: Dictionary = {"found": true, "faces": 1, "height": 400.0, "turn": 0.0, "glasses": 0.97}
	var glasses: Array[FacePhotoCheck.Problem] = [FacePhotoCheck.Problem.GLASSES]
	assert_eq(FacePhotoCheck.problems(measures, FacePhotoCheck.Role.FRONT), glasses)
	assert_does_not_have(FacePhotoCheck.problems(measures, FacePhotoCheck.Role.SIDE), FacePhotoCheck.Problem.GLASSES,
			"only of the front photo")
	measures["glasses"] = 0.1
	assert_eq(FacePhotoCheck.problems(measures, FacePhotoCheck.Role.FRONT), [] as Array[FacePhotoCheck.Problem])
	if not FaceFromPhoto.available():
		fail_test("the native classes must load (rebuild the C#)")
		return
	var read: Dictionary = FaceFromPhoto.read((load(FACE) as Texture2D).get_image(), FacePhotoCheck.Role.FRONT)
	assert_true(read["check"].has("glasses"), "a front photo is looked at for them")
	assert_does_not_have(read["problems"], FacePhotoCheck.Problem.GLASSES, "the drawn face wears none")
