extends GutTest

## A character from photos, in the game: MediaPipe's models run with ONNX Runtime (FaceDetectNative.cs) and the
## face's shape fitted to the landmarks (FaceFit, FaceFitNative.cs).

const FACE := "res://test/data/face/npc_face.png"
const FACE_LANDMARKS := "res://test/data/face/npc_face_landmarks.json"
## What a photo shows of a fair cheek, of the white of an eye and of three irises (linear), and what a lamp makes of them.
const FAIR := Vector3(0.45, 0.25, 0.19)
const EYE_WHITE := Vector3(0.45, 0.34, 0.27)
const BLUE_IRIS := Vector3(0.045, 0.05, 0.052)
const HAZEL_IRIS := Vector3(0.05, 0.036, 0.022)
const BROWN_IRIS := Vector3(0.022, 0.013, 0.0085)
const WARM := Vector3(1.2, 1.0, 0.85)


func test_the_landmark_correspondences_are_packed() -> void:
	var data: FaceFitData = FaceFitData.load_shared()
	assert_not_null(data, "face_fit.res (tools/character/face_survey/pack_face_fit.tscn)")
	assert_eq(data.vertices.size(), FaceFitData.LANDMARKS * 3)
	assert_gt(data.valid.count(1), 470, "nearly every landmark lies on our head")
	for reading: FaceFitData.Reading in FaceFitData.Reading.values():
		assert_eq(data.usual_of(reading).size(), FaceFitData.LANDMARKS, "how it is read as a rule")
		assert_eq(data.ways_of(reading).size(), FaceFitData.WAYS * FaceFitData.LANDMARKS * 3, "and the ways it errs from there")
	assert_eq(data.usual_of(FaceFitData.Reading.ASIDE, true)[33].x, -data.usual_of(FaceFitData.Reading.ASIDE)[263].x,
			"a head turned the other way is read as in a mirror")
	assert_eq(FaceFit.landmark_weights().size(), FaceFitData.LANDMARKS)
	# How far off each is read from one photo to the next, all told (m).
	var ways: PackedFloat32Array = data.ways_of(FaceFitData.Reading.PHOTO)
	var off := func(i: int) -> float:
		var sum: float = data.unsure[i] ** 2
		for w in FaceFitData.WAYS:
			var at: int = (w * FaceFitData.LANDMARKS + i) * 3
			sum += ways[at] ** 2 + ways[at + 1] ** 2
		return sqrt(sum)
	for sure: int in [159, 145, 0, 17]:  # the lids' and the lips' middles, always seen at the same place
		for loose: int in [172, 10, 152]:  # the jaw, the forehead's top, the chin
			assert_lt(1.2 * off.call(sure), off.call(loose), "landmark %d is read surer than %d" % [sure, loose])
	assert_eq(FaceFit.landmark_weights()[234], 0.0, "the cheek's edge, beside the ear, hides from the front: told by no photo of a face")


func test_a_phones_photo_is_turned_the_right_way_up() -> void:
	# A sensor lying on its side: what is up on the scene (green) is on the right of its picture.
	var lying := Image.create(48, 32, false, Image.FORMAT_RGB8)
	lying.fill(Color.RED)
	lying.fill_rect(Rect2i(32, 0, 16, 32), Color.GREEN)
	var plain: PackedByteArray = lying.save_jpg_to_buffer(0.95)
	assert_eq(PhotoFile.of_bytes(plain).get_size(), Vector2i(48, 32), "a picture that says nothing stays as it is")
	for big: bool in [false, true]:
		# EXIF's segment: the byte order, one tag, "turn me a quarter to the left" (8).
		var tiff: PackedByteArray = [0x4D, 0x4D, 0, 42, 0, 0, 0, 8, 0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, 8, 0, 0, 0, 0, 0, 0] if big \
				else [0x49, 0x49, 42, 0, 8, 0, 0, 0, 1, 0, 0x12, 0x01, 3, 0, 1, 0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0]
		var segment := PackedByteArray([0xFF, PhotoFile.APP1, 0, 2 + PhotoFile.EXIF.size() + tiff.size()]) + PhotoFile.EXIF + tiff
		var phones: PackedByteArray = plain.slice(0, 2) + segment + plain.slice(2)
		assert_eq(PhotoFile.orientation_of(phones), 8)
		var up: Image = PhotoFile.of_bytes(phones)
		assert_eq(up.get_size(), Vector2i(32, 48), "stood up")
		assert_gt(up.get_pixel(16, 4).g, 0.8, "the scene's top is at the top")
		assert_gt(up.get_pixel(16, 40).r, 0.8)
	assert_not_null(PhotoFile.of_bytes(lying.save_webp_to_buffer()), "a file is what its bytes are, whatever its name")
	assert_null(PhotoFile.of_bytes("not a picture".to_utf8_buffer()))


func test_the_detector_finds_mediapipes_landmarks() -> void:
	var script: Script = NativeScript.load_usable("res://scenes/_universe/characters/human/native/FaceDetectNative.cs", ["Detect"])
	assert_true(script != null, "FaceDetectNative.cs must load, or this tests nothing (rebuild the C#)")
	if script == null:
		return
	var detector: Object = script.new()
	assert_true(detector.call("Load", "res://assets/_universe/characters/human/face_models"), "the ONNX models load")
	var result: Dictionary = detector.call("Detect", load(FACE).get_image(), true)
	assert_true(result["found"], "a face on the render")
	var points: PackedVector3Array = result["points"]
	var want: Array = JSON.parse_string(FileAccess.get_file_as_string(FACE_LANDMARKS))["points"]
	var total := 0.0
	for i in want.size():
		total += Vector2(points[i].x, points[i].y).distance_to(Vector2(want[i][0], want[i][1]))
	var mean: float = total / want.size()
	assert_lt(mean, 1.0, "within a pixel of MediaPipe's own (Python) landmarks on average (%.2f px)" % mean)
	var mask: Image = result["mask"]
	assert_eq(mask.get_size(), Vector2i(384, 384), "a class per pixel of the photo")
	var nose: Vector3 = points[1]
	assert_eq(mask.get_pixel(int(nose.x), int(nose.y)).r8, 3, "the nose's tip is face skin")


func test_a_photo_is_checked_before_it_is_used() -> void:
	var script: Script = NativeScript.load_usable("res://scenes/_universe/characters/human/native/FaceDetectNative.cs", ["Detect"])
	if script == null:
		fail_test("FaceDetectNative.cs must load (rebuild the C#)")
		return
	var detector: Object = script.new()
	detector.call("Load", "res://assets/_universe/characters/human/face_models")
	var image: Image = load(FACE).get_image()
	var measures: Dictionary = FacePhotoCheck.measure(image, detector.call("Detect", image, false))
	gut.p("measures %s" % measures)
	assert_eq(int(measures["faces"]), 1, "one face on the render")
	assert_eq(FacePhotoCheck.problems(measures, FacePhotoCheck.Role.FRONT), [] as Array[FacePhotoCheck.Problem],
			"a good front photo")
	assert_has(FacePhotoCheck.problems(measures, FacePhotoCheck.Role.SIDE), FacePhotoCheck.Problem.NOT_TURNED,
			"a front photo in a side's slot")
	var blurred: Image = image.duplicate()
	blurred.resize(image.get_width() / 6, image.get_height() / 6, Image.INTERPOLATE_BILINEAR)
	blurred.resize(image.get_width(), image.get_height(), Image.INTERPOLATE_BILINEAR)
	var blurred_measures: Dictionary = FacePhotoCheck.measure(blurred, detector.call("Detect", blurred, false))
	assert_has(FacePhotoCheck.problems(blurred_measures, FacePhotoCheck.Role.FRONT), FacePhotoCheck.Problem.BLURRY, "a blurred photo")
	var nothing: Array[FacePhotoCheck.Problem] = FacePhotoCheck.problems({"found": false}, FacePhotoCheck.Role.FRONT)
	assert_eq(nothing, [FacePhotoCheck.Problem.NO_FACE] as Array[FacePhotoCheck.Problem], "no face")
	var smiling: Array[FacePhotoCheck.Problem] = FacePhotoCheck.problems(measures, FacePhotoCheck.Role.FRONT, {FaceFit.SMILE: 0.6})
	assert_eq(smiling, [FacePhotoCheck.Problem.NOT_NEUTRAL] as Array[FacePhotoCheck.Problem], "a smile on the front photo")
	for problem: int in FacePhotoCheck.Problem.values():
		assert_true(FacePhotoCheck.TEXT.has(problem), "every problem has its text")


func test_a_photos_colours_are_read_back_on_the_creators_scales() -> void:
	var tints: int = CharacterAppearance.EYE_TINTS.size()
	assert_eq(PhotoAppearance.EYES_DRAWN.size(), tints, "each eye colour as our own faces show it")
	var told: Array[int] = []
	for family: Array in PhotoAppearance.EYE_FAMILIES:
		for k: int in family:
			told.append(k)
			assert_eq(PhotoAppearance.eye_colour_for(PhotoAppearance.EYES_DRAWN[k], family), k, "eye colour %d found again" % k)
	told.sort()
	assert_eq(told, range(tints) as Array[int], "every eye colour is of one family")
	# A dark eye in a shaded socket: its near-black iris has the noise's hue, the white beside it the lid's.
	var black := Vector3(0.004, 0.005, 0.008)
	assert_eq(PhotoAppearance.eye_family(black, Vector3(0.2, 0.15, 0.1), FAIR), 0, "an iris too dark for a hue is brown")
	assert_eq(PhotoAppearance.eye_family(BROWN_IRIS, Vector3(0.9, 0.5, 0.2), FAIR), 0, "a brown iris beside a yellowed white stays brown")
	assert_eq(PhotoAppearance.eye_family(BROWN_IRIS * WARM, EYE_WHITE * WARM, FAIR * WARM), 0, "and under a warm light")
	assert_eq(PhotoAppearance.eye_family(BLUE_IRIS, EYE_WHITE, FAIR), 2, "a blue iris is blue")
	assert_eq(PhotoAppearance.eye_family(BLUE_IRIS * WARM, EYE_WHITE * WARM, FAIR * WARM), 2, "under a warm light too")
	assert_eq(PhotoAppearance.eye_family(HAZEL_IRIS, EYE_WHITE, FAIR), 1, "a hazel one is neither")
	assert_eq(PhotoAppearance.eye_family(HAZEL_IRIS * WARM, EYE_WHITE * WARM, FAIR * WARM), 1, "under a warm light too")
	var script: Script = NativeScript.load_usable("res://scenes/_universe/characters/human/native/FaceDetectNative.cs", ["Detect"])
	if script == null:
		fail_test("FaceDetectNative.cs must load (rebuild the C#)")
		return
	var detector: Object = script.new()
	detector.call("Load", "res://assets/_universe/characters/human/face_models")
	var image: Image = load(FACE).get_image()
	var seen: Dictionary = PhotoAppearance.measure(image, detector.call("Detect", image, true))
	var estimate: Dictionary = PhotoAppearance.estimate(seen, 0.2)
	gut.p("estimate on our render: %s" % estimate)
	for key in ["skin_rose", "skin_warmth", "redness", "eye_colour"]:
		assert_true(estimate.has(key), "the render tells " + key)
	for key in ["hair", "lips"]:
		assert_true(seen.get(key, Vector3.ZERO) != Vector3.ZERO, "and the colour of its " + key)


# Was (2026-12-28): under a warm lamp and a cold one a same person's skin went from golden to pink, further than two people are apart.
func test_a_lamp_moves_a_skins_hue_little() -> void:
	var who: Dictionary = {"groups": PackedFloat32Array([1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]), "years": 30.0, "male": 0.0}
	var own := func(skin: Vector3, lamp: Vector3) -> Vector2:
		return PhotoAppearance.own_hue(_colours(skin * lamp, BROWN_IRIS * lamp, EYE_WHITE * lamp), who)
	var plain: Vector2 = own.call(FAIR, Vector3.ONE)
	var warm: Vector2 = own.call(FAIR, Vector3(1.25, 1.0, 0.7))
	var cold: Vector2 = own.call(FAIR, Vector3(0.85, 1.0, 1.3))
	gut.p("own hue: %s, warm lamp %s, cold lamp %s" % [plain, warm, cold])
	assert_lt(absf(warm.y - cold.y), 0.12, "the lamps are 0.6 apart in gold, their skin is not")
	assert_lt(absf(warm.x - cold.x), 0.08, "0.4 apart in red")
	var pinker: Vector2 = own.call(FAIR * Vector3(1.15, 1.0, 1.0), Vector3.ONE)
	assert_gt(pinker.x, plain.x + 0.02, "a pinker skin beside the same white is one")
	var golden: Vector2 = own.call(FAIR * Vector3(1.0, 1.0, 0.85), Vector3.ONE)
	assert_gt(golden.y, plain.y + 0.04, "and a more golden one")
	for lamp: Vector3 in [Vector3(4.0, 1.0, 0.1), Vector3(0.3, 1.0, 4.0)]:
		var odd: Vector2 = own.call(FAIR * lamp, Vector3.ONE).abs()
		assert_true(odd.x <= PhotoAppearance.SKIN_FURTHEST.x + 1e-6 and odd.y <= PhotoAppearance.SKIN_FURTHEST.y + 1e-6, "no skin of nobody's")


# The network reads everybody's skin too dark, and Indian people's more so: 228 people of a known tone.
func test_a_skins_tone_leans_on_its_origins() -> void:
	var tone := func(read: float, origin: int) -> float:
		var odds := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
		if origin >= 0:
			odds[origin] = 1.0
		var told: Dictionary = {}
		for field: StringName in PhotoLook.COLOURS:
			told[field] = read
		return PhotoLook.colours_of({"colours": told}, 1.0, odds)[&"skin_tone"]
	assert_almost_eq(tone.call(0.3, -1), 0.3 - PhotoLook.TONE_OVER, 1e-4, "nobody told: what is read, less what it reads too much")
	assert_lt(tone.call(0.3, 0), tone.call(0.3, 1), "the same reading, on a white face and on a black one")
	assert_gt(tone.call(0.6, 0), tone.call(0.3, 0) + 0.15, "but what is read counts the most")
	assert_eq(tone.call(0.0, 0) >= 0.0 and tone.call(1.0, 1) <= 1.0, true)


# Was (2026-12-13, 184 FFHQ photos remade): the tone came from the cheeks' lightness, the camera's exposure as much as
# the skin: 16 of 31 African-origin faces came out light-skinned, underexposed East Asian ones brown.
func test_the_colours_do_not_follow_the_photos_exposure() -> void:
	if not FaceFromPhoto.available():
		fail_test("FaceFromPhoto needs the C# detector (rebuild the C#)")
		return
	var image: Image = load(FACE).get_image()
	image.convert(Image.FORMAT_RGB8)
	var told: Array[Dictionary] = []
	for gain: float in [0.5, 1.0, 1.5]:
		var shot: Image = image.duplicate()
		shot.adjust_bcs(gain, 1.0, 1.0)
		var read: Dictionary = FaceFromPhoto.read(shot, FacePhotoCheck.Role.FRONT)
		assert_true(read["traits"].has("look"), "read at %.1f times its light" % gain)
		told.append(PhotoLook.colours_of(read["traits"]["look"]))
		gut.p("at %.1f times its light: %s" % [gain, told[-1]])
	assert_lt(float(told[1][&"skin_tone"]), 0.45, "our fair render is told a light skin")
	for shot: Dictionary in told:
		assert_almost_eq(float(shot[&"skin_tone"]), float(told[1][&"skin_tone"]), 0.12, "whatever its light")
		assert_almost_eq(float(shot[&"hair_eumelanin"]), float(told[1][&"hair_eumelanin"]), 0.12, "and its hair as dark")


## What measure() reads of one colour each: a skin, an iris and the white beside it.
func _colours(skin: Vector3, iris: Vector3, sclera: Vector3) -> Dictionary:
	return {"skin": skin, "forehead": skin * 1.05, "iris": iris, "sclera": sclera}


# Was (2026-12-26): a photo in black and white gave blue eyes (grey is what a blue iris is) and a skin warm or cold by chance.
func test_a_black_and_white_photo_tells_no_hue() -> void:
	var grey := func(light: float) -> Vector3: return Vector3.ONE * light
	var brown_eyed: Dictionary = _colours(grey.call(0.4), grey.call(0.03), grey.call(0.5))
	assert_true(PhotoAppearance.is_colourless(brown_eyed), "no colour at all")
	var told: Dictionary = PhotoAppearance.estimate(brown_eyed, 0.2)
	assert_false(told.has("skin_warmth") or told.has("skin_rose") or told.has("redness"), "the skin's hue is left as it was")
	assert_has(PhotoAppearance.EYE_FAMILIES[0], told["eye_colour"], "a dark iris is a brown one")
	var light_eyed: Dictionary = PhotoAppearance.estimate(_colours(grey.call(0.4), grey.call(0.1), grey.call(0.5)), 0.2)
	assert_does_not_have(PhotoAppearance.EYE_FAMILIES[0], light_eyed["eye_colour"], "a light one is not")
	assert_false(PhotoAppearance.is_colourless(_colours(Vector3(0.45, 0.25, 0.19), Vector3(0.05, 0.03, 0.02), grey.call(0.5))))
	assert_false(PhotoAppearance.is_colourless({}), "nothing read, nothing told")


# Was (2026-12-26): with no cheek to compare it to (a mask, a scarf), an iris was always the lightest of its family.
func test_an_iris_is_told_without_a_cheek() -> void:
	var cheek: Vector3 = EYE_WHITE * PhotoAppearance.EYE_SKIN_USUAL
	for iris: Vector3 in [BROWN_IRIS, HAZEL_IRIS, BLUE_IRIS]:
		var hidden: Dictionary = PhotoAppearance.estimate({"iris": iris, "sclera": EYE_WHITE}, 0.2)
		var shown: Dictionary = PhotoAppearance.estimate(_colours(cheek, iris, EYE_WHITE), 0.2)
		assert_eq(hidden["eye_colour"], shown["eye_colour"], "over the skin the white goes with as a rule")


# Was (2026-12-27, a young woman's photo of 340 px): her green and brown eyes were made a flat brown. Hazel was no colour of the
# catalogue, and hazel or green eyes were taken to be half as common as they are.
func test_hazel_eyes_are_told() -> void:
	var white := Vector3(0.390, 0.321, 0.254)
	var skin := Vector3(0.579, 0.285, 0.166)
	var seen: Dictionary = _colours(skin, Vector3(0.0595, 0.0313, 0.0162), white)
	seen["iris_radius"] = 4.7
	var colours: Array = CharacterAppearance.catalogue()["eye_colours"]
	var groups := PackedFloat32Array([0.95, 0.0, 0.05, 0.0, 0.0, 0.0, 0.0])
	assert_eq(colours[PhotoAppearance.estimate(seen, 0.19, {"groups": groups})["eye_colour"]], "hazel", "as that photo has them")


# Was: on a small photo every eye was brown or grey, its iris a few pixels its lids and its skin are mixed in.
func test_a_small_irises_hue_is_as_far_from_the_skins_as_a_large_ones() -> void:
	var near: Vector3 = PhotoAppearance._iris_over(FAIR.lerp(BLUE_IRIS, 0.6), FAIR, 4.0, false)
	var full: Vector3 = PhotoAppearance._iris_over(FAIR.lerp(BLUE_IRIS, 0.6), FAIR, 40.0, false)
	assert_lt(near.y, full.y, "bluer than it reads")
	assert_almost_eq(near.x, full.x, 1e-6, "and as light")
	assert_true(is_nan(PhotoAppearance._iris_over(BLUE_IRIS, FAIR, 40.0, true).y), "a photo without colours tells no hue")


func test_a_dark_skins_eyes_are_brown() -> void:
	var blue: Dictionary = _colours(FAIR, BLUE_IRIS, EYE_WHITE)
	assert_has(PhotoAppearance.EYE_FAMILIES[2], int(PhotoAppearance.estimate(blue, 0.2)["eye_colour"]), "a blue iris is a blue eye")
	assert_has(PhotoAppearance.EYE_FAMILIES[0], int(PhotoAppearance.estimate(blue, 0.8)["eye_colour"]),
			"but a brown one on a dark skin, whatever a shaded iris shows")


# Was (2026-12-25, 49 photos remade): two of the seven brown-eyed East Asian faces were given blue eyes, a brown iris in the lid's shade
# beside a reddish white reading blue as easily as not.
func test_an_iris_that_may_be_either_is_what_is_usual_among_its_people() -> void:
	var iris := Vector3(0.05, 0.05, 0.05)
	var white := Vector3(0.6, 0.55, 0.48)
	var of := func(group: int) -> int:
		var groups := PackedFloat32Array()
		groups.resize(PhotoTraits.ORIGINS_OF.size())
		groups[group] = 1.0
		return PhotoAppearance.eye_family(iris, white, FAIR, PhotoAppearance.eye_odds(groups))
	assert_eq(of.call(0), 2, "a doubtful light iris is blue on a European face")
	assert_eq(of.call(3), 0, "and brown on an East Asian one")
	var alike: Vector3 = PhotoAppearance.eye_odds(PackedFloat32Array())
	assert_almost_eq(alike.x, alike.z, 1e-6, "no origin read: each as likely")


# Was (2026-12-13, a portrait whose face is 88 px high): an iris 3 px in radius was read on the photo's own pixels,
# each part pupil, rim or lid: light blue eyes came out brown.
func test_a_small_eye_is_read_enlarged() -> void:
	var white := Vector3(0.6, 0.58, 0.55)
	var blue := Vector3(0.09, 0.11, 0.13)
	assert_eq(PhotoAppearance.eye_family(blue, white, FAIR), 2, "the iris painted is a light one")
	for radius: float in [12.0, 4.0, 2.6]:
		var eye: Dictionary = _painted_eye(radius, blue, white)
		var sclera: Array[Vector3] = []
		var iris: Array[Vector3] = []
		PhotoAppearance._eye(eye["image"], eye["points"], eye["eye"], sclera, iris)
		assert_gt(iris.size(), 20, "an iris %.1f px in radius gives enough pixels" % radius)
		var seen: Vector3 = PhotoAppearance._band_mean(iris, 0.1, 0.7)
		gut.p("iris %.1f px: %d pixels, %s over %s" % [radius, iris.size(), seen, PhotoAppearance._band_mean(sclera, 0.8, 0.98)])
		assert_eq(PhotoAppearance.eye_family(seen, PhotoAppearance._band_mean(sclera, 0.8, 0.98), FAIR), 2,
				"and is told light at %.1f px" % radius)


## An eye as a camera sees it, its iris [param radius] px: a black pupil, a dark rim, lashes over the opening, each
## pixel the mean of what it covers. {image, points, eye} for PhotoAppearance._eye.
func _painted_eye(radius: float, iris: Vector3, white: Vector3) -> Dictionary:
	const OVER: int = 6
	var size := Vector2i(ceili(radius * 8.0), ceili(radius * 5.0))
	var centre := Vector2(size) * 0.5
	var open := Vector2(2.6, 0.95) * radius
	var skin := Vector3(0.45, 0.25, 0.19)
	var paint := func(p: Vector2) -> Vector3:
		var o: Vector2 = (p - centre) / open
		if o.length() > 1.0:
			return Vector3(0.02, 0.015, 0.012) if o.length() < 1.12 and o.y < 0.0 else skin
		var d: float = p.distance_to(centre) / radius
		if d < 0.4:
			return Vector3(0.004, 0.004, 0.004)
		if d < 0.9:
			return iris
		return Vector3(0.015, 0.017, 0.02) if d < 1.05 else white
	var image := Image.create(size.x, size.y, false, Image.FORMAT_RGB8)
	for y in size.y:
		for x in size.x:
			var sum := Vector3.ZERO
			for j in OVER:
				for i in OVER:
					sum += paint.call(Vector2(x + (i + 0.5) / OVER, y + (j + 0.5) / OVER))
			sum /= float(OVER * OVER)
			image.set_pixel(x, y, Color(sum.x, sum.y, sum.z).linear_to_srgb())
	var points := PackedVector3Array()
	var outline: Array[int] = []
	for k in 16:
		var a: float = TAU * k / 16.0
		outline.append(points.size())
		points.append(Vector3(centre.x + cos(a) * open.x, centre.y + sin(a) * open.y, 0.0))
	points.append(Vector3(centre.x, centre.y, 0.0))
	var rim: Array[int] = []
	for k in 4:
		rim.append(points.size())
		points.append(Vector3(centre.x + cos(TAU * k / 4.0) * radius, centre.y + sin(TAU * k / 4.0) * radius, 0.0))
	return {"image": image, "points": points, "eye": [outline, 16, rim]}


func test_a_look_is_made_from_nothing_but_a_photo() -> void:
	if not FaceFromPhoto.available():
		fail_test("FaceFromPhoto needs the C# detector and solver (rebuild the C#)")
		return
	var photos: Array[Image] = [load(FACE).get_image()]
	var t0: int = Time.get_ticks_msec()
	var result: Dictionary = FaceFromPhoto.make(photos)
	gut.p("made in %d ms, problems %s" % [Time.get_ticks_msec() - t0, result["problems"]])
	var made: CharacterAppearance = result["look"]
	assert_true(made != null, "a look from a front photo")
	if made == null:
		return
	assert_false(made.modifiers.is_empty(), "the face's sliders fitted")
	var traits: Dictionary = result["traits"]
	gut.p("read: a %s of %.0f, origins %s" % ["woman" if PhotoTraits.is_female(traits) else "man", traits["years"], made.origins])
	assert_true(made.is_female(), "the photo's woman is a woman")
	assert_almost_eq(made.years(), PhotoTraits.years(traits), 0.6, "as old as she looks")
	assert_true(made.body_modifiers().is_empty(), "a plain body: a photo of a face tells nothing of it")
	assert_false(made.garments.is_empty(), "dressed")
	assert_almost_eq(made.moles, 0.0, 1e-5, "no mole the photo does not show")
	for flaw: StringName in [&"blemishes", &"scars"]:
		assert_eq(made.get(flaw), 0.0, "no %s the photo does not tell of" % flaw)
	var detection: Dictionary = FaceFromPhoto.detector().call("Detect", photos[0], true)
	var brows: Dictionary = PhotoBrows.look_for(PhotoBrows.measure(photos[0], detection), true, made.hair_eumelanin)
	assert_eq(made.eyebrows, brows["style"], "the eyebrows are the photo's")
	assert_eq(made.brow_shade, brows["shade"], "and their shade")
	assert_eq(made.lip_colour, PhotoAppearance.lip_colour_for(PhotoAppearance.measure(photos[0], detection), traits["lips"], made.skin_tone),
			"the lips' colour too")
	var placed: PackedVector2Array = FaceFit.placed(made, result["landmarks"], result["weights"])
	assert_eq(placed.size(), (result["landmarks"] as PackedVector3Array).size(), "the made head's landmarks, set on the photo")
	var seen: PackedVector3Array = result["landmarks"]
	var pupils: float = Vector2(seen[468].x, seen[468].y).distance_to(Vector2(seen[473].x, seen[473].y))
	var weights: PackedFloat32Array = FaceFit.landmark_weights()
	var gap: float = 0.0
	var count: int = 0
	for i in weights.size():
		if weights[i] > 0.0 and not FaceFit.FACE_OVAL.has(i):  # the landmarks our head has, inside the face's outline
			gap += placed[i].distance_to(Vector2(seen[i].x, seen[i].y))
			count += 1
	gap /= maxi(count, 1)
	gut.p("the made head's landmarks are %.3f of the distance between the pupils from the photo's" % (gap / pupils))
	assert_lt(gap / pupils, 0.04, "the head made lands on its photo's landmarks")
	assert_lt(CreatorLimits.load_of(made), CreatorLimits.budget() + 0.01, "within the creator's limits: shown as fitted")
	# As the mirror has it built again (PhotoMirror), read on its drawing as a face is on a photo. (Was, 2026-12-26: what our renders show as a
	# rule was taken off the first time only, and a character that showed as its photo came back with smaller eyes, a wider mouth and a
	# narrower nose.) Its brows' hairs show where the photo has them: they add to its face what they must.
	var usual: PackedVector3Array = FaceFitData.load_shared().usual_of(FaceFitData.Reading.PHOTO)
	var line: PackedFloat32Array = PhotoBrows.added(made)
	var again: CharacterAppearance = FaceFromPhoto.build(result["seen"], {"drawn": usual, "line": line})["look"]
	var moved: float = _furthest_moved(made, again, [])
	gut.p("shown as its photo, its sliders move by %.3f at most (%s)" % [moved, again.modifiers.keys().filter(func(id: int) -> bool:
			return absf(float(again.modifiers[id]) - float(made.modifiers.get(id, 0.0))) > 0.02).map(func(id: int) -> String:
			return String(CharacterAppearance.catalogue()["modifiers"][id]["key"]))])
	assert_lt(moved, 0.06, "a character that shows what its photo does stays as it is")  # (its brows' marks tell no more how it stands)
	assert_eq(again.eyebrows, made.eyebrows)
	# Its brows show 2 mm under the photo's: they go up, and nothing else of the face is touched. (Was: the whole face was fitted
	# again to what it showed, and went further from the photo's at each round.)
	for k in line.size():
		line[k] += 0.032
	var raised: CharacterAppearance = FaceFromPhoto.build(result["seen"], {"drawn": usual, "line": line})["look"]
	var brows_height: int = CharacterAppearance.modifier_id("Eyes_EyebrowsHeight")
	assert_gt(float(raised.modifiers.get(brows_height, 0.0)), float(made.modifiers.get(brows_height, 0.0)) + 0.05,
			"brows that show too low go up")
	assert_almost_eq(_furthest_moved(made, raised, FaceFit.REST_KEYS.keys()), 0.0, 1e-6, "and the rest of the face stays")
	var plain: CharacterAppearance = PhotoTraits.blank(traits)
	for mark: StringName in [&"wrinkles", &"eye_bags", &"pores"]:
		assert_almost_eq(made.get(mark), plain.get(mark), 0.02, "its %s are the age's" % mark)
	assert_eq(CharacterAppearance.decode(made.encode()).encode(), made.encode(), "a canonical look")
	assert_eq((FaceFromPhoto.make(photos)["look"] as CharacterAppearance).encode(), made.encode(), "the same photo makes the same character")
	var nothing: Dictionary = FaceFromPhoto.make([Image.create(64, 64, false, Image.FORMAT_RGB8)] as Array[Image])
	assert_true(nothing["look"] == null, "no look without a face")


# Was (2026-12-25): a character made from a photo kept the sex, the origins, the age, the lips and the moles of the one that was open.
func test_what_the_player_says_of_themselves_goes_over_the_photo() -> void:
	if not FaceFromPhoto.available():
		fail_test("FaceFromPhoto needs the C# detector and solver (rebuild the C#)")
		return
	var photos: Array[Image] = [load(FACE).get_image()]
	var made: CharacterAppearance = FaceFromPhoto.make(photos, null, {"female": false, "years": 62.0})["look"]
	assert_false(made.is_female(), "a man, says the player")
	assert_almost_eq(made.years(), 62.0, 0.6, "of 62")
	assert_almost_eq(made.wrinkles, CharacterAppearance.wrinkles_at(62.0), 0.02, "with the lines of that age")
	var groups := PackedFloat32Array([0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.05])
	var plain: CharacterAppearance = PhotoTraits.blank({"male": 0.1, "years": 30.0, "groups": groups})
	assert_true(plain.is_female(), "a woman")
	var african: int = (CharacterAppearance.catalogue()["origins"] as Array).find("Race_African")
	assert_almost_eq(plain.origins[african], PhotoTraits.ORIGINS_WEIGHT, 0.02, "of one origin: a doubt is left out")
	assert_eq(plain.hair, 0, "with nothing of the photo's yet")
	assert_eq(CharacterAppearance.decode(plain.encode()).encode(), plain.encode(), "a canonical look")


# Was (2026-12-26): people of 45 to 60 made from their photo looked years younger, their skin smoother than on it.
func test_years_mark_the_skin() -> void:
	var fair := PackedFloat32Array([1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
	var young: CharacterAppearance = PhotoTraits.blank({"male": 0.0, "years": 28.0, "groups": fair})
	assert_almost_eq(young.wrinkles, CharacterAppearance.wrinkles_at(28.0), 0.01, "at 28, the lines of 28")
	assert_eq([young.pores, young.vessels], [0.0, 0.0], "and a plain skin")
	var old: CharacterAppearance = PhotoTraits.blank({"male": 0.0, "years": 55.0, "groups": fair})
	assert_almost_eq(old.wrinkles, CharacterAppearance.wrinkles_at(55.0), 0.01, "at 55, the lines of 55")
	assert_almost_eq(old.eye_bags, CharacterAppearance.eye_bags_at(55.0), 0.01, "and the shadows under the eyes")
	assert_almost_eq(old.years(), 55.0, 0.6, "still of 55 to the creator")
	assert_eq([old.pores, old.vessels, old.unevenness], [0.0, 0.0, young.unevenness], "her skin no rougher than her photo's")
	var man: CharacterAppearance = PhotoTraits.blank({"male": 1.0, "years": 55.0, "groups": fair})
	assert_almost_eq(man.wrinkles, CharacterAppearance.wrinkles_at(55.0), 0.01, "at 55, the lines of 55")
	assert_almost_eq(man.pores, PhotoTraits.MAN_PORES, 0.01, "pores")
	assert_gt(man.vessels, 0.1, "the vessels of a fair skin")
	man.skin_tone = 0.6
	assert_eq(PhotoTraits.vessels_of(man), 0.0, "of his own: once the photo shows him darker than his origins, none")
	assert_almost_eq(man.unevenness, PhotoTraits.MAN_UNEVENNESS, 0.01, "and an uneven tone")
	var dark := PackedFloat32Array([0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0])
	assert_eq(PhotoTraits.blank({"male": 1.0, "years": 55.0, "groups": dark}).vessels, 0.0, "which a dark one does not show")


## How far the slider that differs the most is from one look to the other, but for those of [param but].
func _furthest_moved(a: CharacterAppearance, b: CharacterAppearance, but: Array) -> float:
	var out: float = 0.0
	for id: int in a.modifiers.keys() + b.modifiers.keys():
		if not but.has(String(CharacterAppearance.catalogue()["modifiers"][id]["key"])):
			out = maxf(out, absf(float(a.modifiers.get(id, 0.0)) - float(b.modifiers.get(id, 0.0))))
	return out


func _outline_detection(size: int, half: Vector2, beside: int = 0, oval_scale: float = 1.0) -> Dictionary:
	var mask: Image = Image.create(size, size, false, Image.FORMAT_L8)
	mask.fill(Color8(beside, beside, beside))
	var centre := Vector2(size * 0.5, size * 0.5)
	for y in size:
		for x in size:
			var d: Vector2 = (Vector2(x, y) - centre) / half
			if d.length_squared() <= 1.0:
				mask.set_pixel(x, y, Color8(PhotoOutline.CLASS_FACE_SKIN, 0, 0))
	var points := PackedVector3Array()
	points.resize(FaceFitData.LANDMARKS)
	points.fill(Vector3(centre.x, centre.y, 0.0))
	points[PhotoOutline.EYE_L] = Vector3(centre.x - 50.0, centre.y - 60.0, 0.0)
	points[PhotoOutline.EYE_R] = Vector3(centre.x + 50.0, centre.y - 60.0, 0.0)
	for i in FaceFit.FACE_OVAL.size():
		var angle: float = TAU * i / FaceFit.FACE_OVAL.size()
		points[FaceFit.FACE_OVAL[i]] = Vector3(centre.x + cos(angle) * half.x * oval_scale, centre.y + sin(angle) * half.y * oval_scale, 0.0)
	return {"found": true, "points": points, "mask": mask}


func test_a_faces_outline_is_read_along_rays() -> void:
	var half := Vector2(80.0, 110.0)
	var free: Dictionary = PhotoOutline.measure(_outline_detection(320, half))
	var ways: PackedVector2Array = PhotoOutline.ways(Vector2.RIGHT)
	assert_eq(ways.size(), 2 * PhotoOutline.RAYS.size() + 1, "each side's rays, and straight down")
	for w in ways.size():
		assert_almost_eq(float(free["edges"][w]), 1.0 / (ways[w] / half).length(), 2.0, "the ellipse's edge along ray %d" % w)
		assert_eq(int(free["beside"][w]), 0, "the background beside it")
		assert_false(bool(free["covered"][w]), "nothing over it")
	var side: Vector2 = PhotoOutline.ray_of(2)
	assert_eq(side, Vector2(0.0, -1.0), "the third ray: level with the mouth, on the photo's left")
	assert_almost_eq(ways[2], Vector2(-1.0, 0.0), Vector2(1e-5, 1e-5), "its way")
	var tilted: PackedVector2Array = PhotoOutline.ways(Vector2(1.0, 0.0).rotated(0.3))
	assert_almost_eq(tilted[2].angle_to(ways[2]), -0.3, 1e-4, "a head leaning takes its rays with it")
	var haired: Dictionary = PhotoOutline.measure(_outline_detection(320, half, PhotoHair.CLASS_HAIR))
	assert_eq(int(haired["beside"][2]), PhotoHair.CLASS_HAIR, "hair hanging beside it")
	var hidden: Dictionary = PhotoOutline.measure(_outline_detection(320, half, 0, 1.25))
	assert_true(bool(hidden["covered"][2]), "an edge well inside the landmarks' oval: a covered cheek")
	var other: Dictionary = PhotoOutline.measure(_outline_detection(320, half, 0, 0.7))
	assert_eq(float(other["edges"][2]), -1.0, "an edge far outside the oval is not the face's")
	assert_true(PhotoOutline.measure({"found": true, "points": _outline_detection(64, half)["points"]}).is_empty(), "no mask, no outline")


## How a head stands before a photo of 1000 px a metre, turned by [param yaw] degrees (to the photo's right).
func _standing(yaw: float) -> Dictionary:
	return {"scale": 1000.0, "basis": Basis(Vector3.UP, deg_to_rad(yaw)), "origin": Vector3.ZERO}


## What an outline read [param reach] px from the mouth all around is, [param beside] it.
func _read_outline(reach: float, beside: int = 0, covered: bool = false) -> Dictionary:
	var edges := PackedFloat32Array()
	var classes := PackedInt32Array()
	var under: Array[bool] = []
	for w in 2 * PhotoOutline.RAYS.size() + 1:
		edges.append(reach)
		classes.append(beside)
		under.append(covered)
	return {"edges": edges, "beside": classes, "covered": under, "along": Vector2.RIGHT}


func test_what_an_outline_asks_of_our_head() -> void:
	var ours := PackedFloat32Array()
	ours.resize(2 * PhotoOutline.RAYS.size() + 1)
	ours.fill(0.07)
	var left: int = PhotoOutline.RAYS.find(0.0)
	var right: int = left + PhotoOutline.RAYS.size()
	var jaw: int = PhotoOutline.RAYS.find(60.0)
	# Facing the camera: each side from the mouth's level to the jaw's corner; the ears' place and the jaw's underside tell nothing.
	var asked: Array[PackedFloat32Array] = PhotoOutline.gaps(_read_outline(75.0), ours, _standing(0.0))
	assert_almost_eq(asked[0][left], 0.005, 1e-5, "wider by the gap")
	assert_eq([asked[1][left], asked[1][right]], [1.0, 1.0], "both sides count")
	var smiling: PackedFloat32Array = PhotoOutline.gaps(_read_outline(75.0), ours, _standing(0.0), 1.0)[0]
	assert_almost_eq(smiling[left], asked[0][left] - PhotoOutline.CHEEKS_SMILING[left], 1e-5, "less what a smile adds to the cheeks")
	assert_eq([asked[1][0], asked[1][jaw]], [0.0, 0.0], "not the ears' place, nor the jaw's underside: the skin goes on to the neck")
	# Turned to the photo's right, its right side is the far one: the cheek's own profile, up to the cheekbone.
	asked = PhotoOutline.gaps(_read_outline(75.0), ours, _standing(20.0))
	assert_eq([asked[1][left], asked[1][right], asked[1][PhotoOutline.RAYS.size()]], [0.0, 1.0, 1.0], "the far side alone, its cheekbone too")
	# Covered, or beside a collar: only a face that goes further than ours tells something.
	asked = PhotoOutline.gaps(_read_outline(60.0, 0, true), ours, _standing(0.0))
	assert_eq(asked[1][left], 0.0, "a covered face no wider than ours tells nothing")
	assert_eq(PhotoOutline.gaps(_read_outline(60.0, 4), ours, _standing(0.0))[1][left], 0.0, "nor one that ends on a collar")
	assert_almost_eq(PhotoOutline.gaps(_read_outline(75.0, 4), ours, _standing(0.0))[1][left], PhotoOutline.HIDDEN, 1e-6,
			"it is at least that wide: it counts, for less")
	asked = PhotoOutline.gaps(_read_outline(60.0), ours, _standing(0.0))
	assert_lt(asked[0][left], 0.0, "a free one that is narrower does")
	assert_eq(asked[1][left], 1.0, "and counts")
	assert_almost_eq(PhotoOutline.gaps(_read_outline(200.0), ours, _standing(0.0))[0][left], PhotoOutline.MAX_GAP, 1e-6, "a gap is bounded")
	var bearded: Dictionary = _read_outline(75.0)
	bearded["bearded"] = true
	assert_eq(PhotoOutline.gaps(bearded, ours, _standing(0.0))[1][left], 0.0, "a beard's edge is not the cheek's")
	assert_eq(PhotoOutline.gaps(bearded, ours, _standing(20.0))[1][PhotoOutline.RAYS.size()], 1.0, "and a cheekbone has none")


func test_the_outlines_gap_is_closed_by_the_likeliest_move() -> void:
	if FaceFit.native() == null:
		fail_test("FaceFitNative.cs must load (rebuild the C#)")
		return
	# Two directions widen the face alike, on both its rays, the second one well known from the landmarks; a third moves no edge.
	var sure := PackedFloat32Array([1.0, 0.0, 0.0, 0.0, 16.0, 0.0, 0.0, 0.0, 1.0])
	var moves := PackedFloat32Array([0.002, 0.002, 0.002, 0.002, 0.0, 0.0])
	var solve := func(gap: Array, counts: Array) -> PackedFloat32Array:
		for r in counts.size():
			counts[r] = float(counts[r]) / 0.0015 ** 2
		return FaceFit.native().call("Outlined", sure, moves, PackedFloat32Array(gap), PackedFloat32Array(counts))
	var steps: PackedFloat32Array = solve.call([0.004, 0.004], [1.0, 1.0])
	assert_gt(steps[0], 5.0 * steps[1], "the direction the landmarks say nothing against moves the more")
	assert_almost_eq(steps[2], 0.0, 1e-5, "one that moves no edge stays")
	assert_between(0.002 * (steps[0] + steps[1]), 0.003, 0.004, "most of a gap both rays share is closed")
	assert_almost_eq((solve.call([0.004, -0.004], [1.0, 1.0]) as PackedFloat32Array)[0], 0.0, 1e-5,
			"a gap the rays disagree on, which no direction tells apart, moves nothing")
	var alone: PackedFloat32Array = solve.call([-0.014, 0.004], [0.0, 1.0])
	assert_between(0.002 * (alone[0] + alone[1]), 0.0025, 0.004, "a ray that tells nothing is left out, the other followed")
	assert_lt((solve.call([0.004, 0.004], [0.1, 0.1]) as PackedFloat32Array)[0], steps[0], "a ray that counts less is followed less")
	assert_eq((solve.call([0.004, 0.004], [0.0, 0.0]) as PackedFloat32Array)[0], 0.0, "none, nothing moves")


func test_a_head_is_made_as_full_as_its_photos_outline() -> void:
	if FaceFitData.load_shared() == null or FaceFit.native() == null:
		pending("the landmark correspondences are not packed")
		return
	var look: CharacterAppearance = FaceFit.faceless(CharacterAppearance.preset("default_female"))
	for yaw: float in [0.0, 25.0]:
		var photo: PackedVector3Array = _photo_of(look, yaw)
		var before: PackedFloat32Array = _outline(look, photo)
		# Its own outline, 5 mm further out on every ray, or as much further in.
		var stood: Dictionary = FaceFit.pose_on(look, photo)
		var face: Dictionary = FaceFit.fit(look, [photo] as Array[PackedVector3Array])
		face["near"] = stood["near"]
		for further: float in [0.005, -0.005]:
			var seen: Dictionary = _read_outline(0.0)
			for w in before.size():
				seen["edges"][w] = (before[w] + further) * float(stood["scale"])
			var fuller: CharacterAppearance = PhotoOutline.fit(look, seen, photo, face)
			var after: PackedFloat32Array = _outline(fuller, photo)
			var asked: PackedFloat32Array = PhotoOutline.gaps(seen, before, stood)[1]
			var grown: float = 0.0
			var told: int = 0
			for w in after.size():
				if asked[w] > 0.0:
					grown += (after[w] - before[w]) / further
					told += 1
			assert_gt(told, 2, "several rays tell at %.0f degrees" % yaw)
			gut.p("at %.0f degrees, %d rays: %.1f of the %.1f mm asked" % [yaw, told, grown / told * further * 1000.0, further * 1000.0])
			assert_between(grown / told, 0.15, 1.05, "as much of the gap is closed as the landmarks and people's faces allow, at %.0f degrees" % yaw)
			assert_eq(fuller.body_modifiers(), look.body_modifiers(), "the body's sliders are not what widens a face")
			assert_eq(CharacterAppearance.decode(fuller.encode()).encode(), fuller.encode(), "a canonical look")
		assert_eq(PhotoOutline.fit(look, {}, photo, face).encode(), look.encode(), "nothing read: as it was fitted")
		var covered: Dictionary = _read_outline(1.0, 0, true)
		assert_eq(PhotoOutline.fit(look, covered, photo, face).encode(), look.encode(), "a covered face that reads narrower too")


## The outline of [param look]'s head stood as on a photo whose landmarks are [param photo] (m).
func _outline(look: CharacterAppearance, photo: PackedVector3Array) -> PackedFloat32Array:
	var stood: Dictionary = FaceFit.pose_on(look, photo)
	var marks: PackedVector3Array = FaceFitData.load_shared().landmarks(stood["body"])
	var tris: PackedInt32Array = PhotoOutline.triangles(HumanBuilder.prepare().bank, stood["body"], marks)
	return PhotoOutline.reach(stood["body"], marks[PhotoOutline.MOUTH], tris, stood, Vector2.RIGHT)


## The landmarks of a photo of [param look]'s head, turned by [param yaw] degrees to the photo's right.
func _photo_of(look: CharacterAppearance, yaw: float) -> PackedVector3Array:
	var order: HumanBuilder.Order = HumanBuilder.order_for(look, false)
	var points: PackedVector3Array = HumanBuilder.prepare().morph(order.targets, order.weights)
	var turn := Basis(Vector3.UP, deg_to_rad(yaw))
	var head := PackedVector3Array()
	for p in _read(FaceFitData.load_shared().landmarks(points)):
		head.append(turn * p)
	return _photo(head)


## Where a reader has the landmarks [param head] (m) of a head on a photo of it, as a rule.
func _read(head: PackedVector3Array, reading: FaceFitData.Reading = FaceFitData.Reading.PHOTO,
		mirrored: bool = false) -> PackedVector3Array:
	var out: PackedVector3Array = FaceFitData.load_shared().usual_of(reading, mirrored)
	for i in out.size():
		out[i] += head[i]
	return out


func test_the_eyebrows_are_matched_to_a_style() -> void:
	var styles: int = CharacterAppearance.choice_count("eyebrows")
	assert_eq(PhotoBrows.STYLE_MASS_FEMALE.size(), styles, "a woman's measure per eyebrow style (PhotoBrows.STYLE_MASS_FEMALE)")
	assert_eq(PhotoBrows.STYLE_MASS_MALE.size(), styles, "a man's measure per eyebrow style")
	for female in [true, false]:
		var table: Array[Vector3] = PhotoBrows.STYLE_MASS_FEMALE if female else PhotoBrows.STYLE_MASS_MALE
		for k in table.size():
			assert_eq(PhotoBrows.style_for({"head": table[k].x, "body": table[k].y, "tail": table[k].z}, female), k,
					"style %d found again from its own measure" % k)
	assert_eq(PhotoBrows.style_for({"head": -1.0, "body": -1.0, "tail": 0.05}, true), -1, "no style from brows that were not read")
	assert_eq(PhotoBrows.style_for({}, false), -1)
	# A heavy brow and a faint one do not take the same style, and a woman's is not the heaviest by default.
	var heavy: int = PhotoBrows.style_for({"head": 0.12, "body": 0.1}, true)
	var faint: int = PhotoBrows.style_for({"head": 0.03, "body": 0.03}, true)
	assert_ne(heavy, faint)
	assert_gt(PhotoBrows.STYLE_MASS_FEMALE[heavy].x + PhotoBrows.STYLE_MASS_FEMALE[heavy].y,
			PhotoBrows.STYLE_MASS_FEMALE[faint].x + PhotoBrows.STYLE_MASS_FEMALE[faint].y + 0.04)
	var script: Script = NativeScript.load_usable("res://scenes/_universe/characters/human/native/FaceDetectNative.cs", ["Detect"])
	if script == null:
		fail_test("FaceDetectNative.cs must load (rebuild the C#)")
		return
	var detector: Object = script.new()
	detector.call("Load", "res://assets/_universe/characters/human/face_models")
	var image: Image = load(FACE).get_image()
	var read: Dictionary = PhotoBrows.measure(image, detector.call("Detect", image, false))
	gut.p("brows of our render: %s" % read)
	for station in ["head", "body", "tail"]:
		assert_between(float(read.get(station, -1.0)), 0.01, 0.2, "the %s of the brows read on our render" % station)
	assert_true(PhotoBrows.measure(image, {"found": false}).is_empty(), "nothing without a face")
	# Was (2026-12-13): under 40 px between the pupils no brow was read, and a small portrait kept the heaviest style.
	var found: Dictionary = detector.call("Detect", image, false)
	var points: PackedVector3Array = found["points"]
	var pupils: float = Vector2(points[468].x, points[468].y).distance_to(Vector2(points[473].x, points[473].y))
	var small: Image = image.duplicate()
	small.resize(roundi(image.get_width() * 26.0 / pupils), roundi(image.get_height() * 26.0 / pupils), Image.INTERPOLATE_LANCZOS)
	var read_small: Dictionary = PhotoBrows.measure(small, detector.call("Detect", small, false))
	gut.p("brows of our render, 26 px between its pupils: %s" % read_small)
	for station in ["head", "body"]:
		assert_almost_eq(float(read_small.get(station, -1.0)), float(read[station]), 0.03, "a small face's brows read as heavy at the " + station)
	var points_only: Dictionary = {"found": true, "points": points * Transform3D(Basis.from_scale(Vector3.ONE * 10.0 / pupils), Vector3.ZERO)}
	assert_true(PhotoBrows.measure(image, points_only).is_empty(), "and none on a face too small to show them")


# Was (2026-12-14, the ten photos of the series): every face made from a photo wore brows of its hair's colour -- a
# blonde's brown brows came out white, grey hair's dark ones grey.
# Was (2026-12-26): under a fringe or a hat, a photo's brows were the catalogue's first, heavier than nine women in ten.
func test_brows_a_photo_does_not_show_are_the_usual_ones() -> void:
	for female: bool in [true, false]:
		var median: Dictionary = PhotoBrows.MEDIAN_FEMALE if female else PhotoBrows.MEDIAN_MALE
		var drawn: Dictionary = PhotoBrows.expected(PhotoBrows.USUAL, female, 0.9)
		assert_lt(PhotoBrows.gap_of(median, drawn), 0.4, "the median brow's, a woman's and a man's")
	for tone: float in [0.2, 0.8]:
		var look := CharacterAppearance.new()
		look.skin_tone = tone
		FaceFromPhoto.wear_brows(look, FaceFromPhoto._brows_for(look, {"head": -1.0, "body": -1.0, "tail": -1.0, "depth": -1.0}))
		assert_eq(look.eyebrows, PhotoBrows.USUAL["style"], "none read, on a skin of %.1f" % tone)
		FaceFromPhoto.wear_brows(look, FaceFromPhoto._brows_for(look, {}))
		assert_eq(look.eyebrows, PhotoBrows.USUAL["style"], "no face large enough to read them on")


func test_the_eyebrows_shade_is_read_with_their_style() -> void:
	var styles: int = CharacterAppearance.choice_count("eyebrows")
	assert_eq(PhotoBrows.STYLE_DEPTH_FEMALE.size(), styles, "a woman's depth per eyebrow style")
	assert_eq(PhotoBrows.STYLE_DEPTH_MALE.size(), styles, "a man's")
	assert_eq(PhotoBrows.SHADE_DEPTH.size(), CharacterAppearance.BROW_SHADES, "what each shade keeps of a dark brow's depth")
	assert_eq(PhotoBrows.SHADE_MASS.size(), CharacterAppearance.BROW_SHADES, "and of its mass")
	for female in [true, false]:
		var mass: Vector3 = (PhotoBrows.STYLE_MASS_FEMALE if female else PhotoBrows.STYLE_MASS_MALE)[0]
		var depth: float = (PhotoBrows.STYLE_DEPTH_FEMALE if female else PhotoBrows.STYLE_DEPTH_MALE)[0]
		var dark: Dictionary = {"head": mass.x, "body": mass.y, "tail": mass.z, "depth": depth}
		assert_eq(PhotoBrows.look_for(dark, female, 0.9), {"style": 0, "shade": 0, "density": 1.0, "thickness": 0.5},
				"dark brows under dark hair are the hair's colour, and whole")
		var thin: Dictionary = {"head": 0.024, "body": 0.02, "tail": 0.012, "depth": 0.34}
		assert_lt(float(PhotoBrows.look_for(thin, female, 0.9)["density"]), 1.0, "thinner than any style: some of its hairs are missing")
		var blonde: Dictionary = PhotoBrows.look_for(dark, female, 0.15)
		assert_eq(blonde["style"], 0, "the same brows under blond hair keep their style")
		assert_gte(blonde["shade"], 12, "and take a dark shade of their own")
		# The palest brows read, under black hair: few hairs, never a blonde's.
		var k: int = PhotoBrows.FIRST_SHADE - 1
		for hair: float in [0.95, 0.75]:
			var pale: Dictionary = PhotoBrows.look_for({"head": mass.x * PhotoBrows.SHADE_MASS[k], "body": mass.y * PhotoBrows.SHADE_MASS[k],
					"depth": depth * PhotoBrows.SHADE_DEPTH[k]}, female, hair)
			assert_lte(float(pale["density"]), 0.5, "pale brows under dark hair: %s" % pale)
			var palest: float = minf(hair - PhotoBrows.PALER_MOST, PhotoBrows.PALEST_UNDER_DARK) - 1e-3
			assert_true(int(pale["shade"]) == 0 or (int(pale["shade"]) - 1.0) / (CharacterAppearance.BROW_SHADES - 1) >= palest,
					"a blonde's brows under dark hair: %s" % pale)
		assert_eq(PhotoBrows.look_for({"head": mass.x, "body": mass.y}, female, 0.15),
				{"style": PhotoBrows.style_for({"head": mass.x, "body": mass.y}, female), "shade": 0, "density": 1.0, "thickness": 0.5},
				"no depth read: the style alone")
	assert_eq(PhotoBrows.look_for({}, true, 0.5), {"style": -1, "shade": 0, "density": 1.0, "thickness": 0.5},
			"nothing from brows that were not read")


## A face of one colour, 160 px between its pupils, whose two brows are dark bars [param thick] px high, their middle [param lower] px
## under their landmarks': { "image", "detection" }.
func _bars_for_brows(thick: int, lower: int) -> Dictionary:
	var image := Image.create_empty(600, 400, false, Image.FORMAT_RGB8)
	image.fill(Color(0.8, 0.6, 0.5))
	var points := PackedVector3Array()
	points.resize(478)
	points.fill(Vector3(300.0, 320.0, 0.0))
	points[468] = Vector3(220.0, 200.0, 0.0)
	points[473] = Vector3(380.0, 200.0, 0.0)
	for side in 2:
		for corner in 2:
			points[PhotoBrows.EYES[side][corner]] = Vector3(300.0 + (120.0 - 80.0 * corner) * (2 * side - 1), 200.0, 0.0)
		for k in 5:
			var x: float = 170.0 + 20.0 * k if side == 0 else 430.0 - 20.0 * k
			for edge in 2:
				points[PhotoBrows.BROWS[side][edge][k]] = Vector3(x, 145.0 + 10.0 * edge, 0.0)
		image.fill_rect(Rect2i(160 if side == 0 else 340, 150 + lower - (thick >> 1), 100, thick), Color(0.55, 0.42, 0.36))
	return {"image": image, "detection": {"found": true, "points": points}}


# Was (2026-12-26): thick or thin, a brow was drawn as thick as its style: a photo's thin dark ones came out thin and pale.
func test_how_thick_the_eyebrows_are_is_read_apart() -> void:
	for female: bool in [true, false]:
		var table: Array[float] = PhotoBrows.THICK_FEMALE if female else PhotoBrows.THICK_MALE
		assert_eq(table.size(), PhotoBrows.THICKNESSES.size())
		assert_eq(PhotoBrows.THICK_MASS.size(), table.size())
		for k in table.size():
			assert_almost_eq(PhotoBrows.thickness_for({"thick": table[k]}, female), PhotoBrows.THICKNESSES[k], 1e-4)
		assert_eq(PhotoBrows.thickness_for({"thick": 0.001}, female), 0.0, "none thinner than the thinnest")
		assert_eq(PhotoBrows.thickness_for({"thick": 0.3}, female), 1.0)
		assert_eq(PhotoBrows.thickness_for({}, female), 0.5, "as usual where it was not read")
	for thick: int in [8, 12, 20]:
		var drawn: Dictionary = _bars_for_brows(thick, 0)
		assert_almost_eq(float(PhotoBrows.measure(drawn["image"], drawn["detection"])["thick"]), thick / 160.0, 0.01, "%d px" % thick)
	# The same style, thinner, is the same style.
	var mass: Vector3 = PhotoBrows.STYLE_MASS_FEMALE[6] * PhotoBrows.THICK_MASS[1]
	var thin: Dictionary = PhotoBrows.look_for({"head": mass.x, "body": mass.y, "tail": mass.z, "depth": PhotoBrows.STYLE_DEPTH_FEMALE[6],
			"thick": PhotoBrows.THICK_FEMALE[1]}, true, 0.9)
	assert_eq([thin["style"], thin["density"]], [6, 1.0])
	assert_almost_eq(float(thin["thickness"]), PhotoBrows.THICKNESSES[1], 1e-4)


# The landmarks follow a brow's curve by half: its hairs are found by themselves.
func test_where_the_hairs_of_the_brows_are() -> void:
	for lower: int in [-6, 0, 6]:
		var drawn: Dictionary = _bars_for_brows(12, lower)
		var line: PackedFloat32Array = PhotoBrows.line(drawn["image"], drawn["detection"])
		assert_eq(line.size(), PhotoBrows.LINE_AT.size())
		for height: float in line:
			assert_almost_eq(height, (50.0 - lower) / 160.0, 0.006, "%d px lower, over the eyes" % lower)
	var bare: Dictionary = _bars_for_brows(0, 0)
	for height: float in PhotoBrows.line(bare["image"], bare["detection"]):
		assert_true(is_nan(height), "no hair, nowhere")
	assert_true(is_nan(PhotoBrows.line(bare["image"], {})[0]), "nor without a face")
	# A smile lowers them, alike from the tail to the head, by half a millimetre (62 mm between the pupils).
	var smiling := PackedFloat32Array([0.20, 0.25, NAN, 0.27, 0.24])
	var still: PackedFloat32Array = PhotoBrows.at_rest(smiling, 0.0)
	var rested: PackedFloat32Array = PhotoBrows.at_rest(smiling, 1.0)
	for k in [0, 1, 3, 4]:
		assert_eq(still[k], smiling[k])
		assert_between((rested[k] - smiling[k]) * 62.0, 0.4, 0.6, "place %d" % k)
	assert_true(is_nan(rested[2]), "not read, still not known")


# Was (2026-12-27): the head of a brow is paler than its body on many photos, and was read against that: 2 mm too low where it fades.
func test_the_faded_head_of_a_brow_is_where_its_own_hairs_are() -> void:
	var drawn: Dictionary = _bars_for_brows(14, 0)
	for faded: Color in [Color(0.55, 0.42, 0.36), Color(0.69, 0.52, 0.44)]:
		# The head as dark as the body, then paler; the shade of the socket right under it.
		for side in 2:
			var from: int = 236 if side == 0 else 340
			(drawn["image"] as Image).fill_rect(Rect2i(from, 143, 24, 14), faded)
			(drawn["image"] as Image).fill_rect(Rect2i(from, 157, 24, 20), Color(0.7, 0.525, 0.44))
		assert_almost_eq(PhotoBrows.line(drawn["image"], drawn["detection"])[4], 50.0 / 160.0, 0.012, "%s" % faded)


# Was (2026-12-27): the brows' sliders were set by their landmarks, moved by how far the hairs were from them in another style: some
# women's brows came out tilted, 2 mm too low by the nose, and angry.
func test_the_brows_sliders_lay_their_hairs_on_the_photos() -> void:
	assert_eq(PhotoBrows.STYLE_LINES.size(), CharacterAppearance.choice_count("eyebrows"), "a line per style")
	for row: Array in PhotoBrows.STYLE_LINES + PhotoBrows.SLIDER_MOVES:
		assert_eq(row.size(), PhotoBrows.LINE_AT.size())
	for key in PhotoBrows.SLIDERS:
		assert_true(FaceFit.REST_KEYS.has(key), "a slider of a face at rest: %s" % key)
	var look := CharacterAppearance.new()
	look.eyebrows = 4
	var worn: Dictionary = {"Eyes_EyebrowsHeight": 0.3, "Eyes_EyebrowsAngle": -0.4, "Eyes_EyebrowsDroop": 0.6, "Eyes_EyebrowsTail": -0.5}
	FaceFromPhoto.wear_brows(look, {"style": 4, "shade": 0, "density": 1.0, "thickness": 0.5, "sliders": worn})
	var lacks: PackedFloat32Array = PhotoBrows.added(look)
	var right: Dictionary = PhotoBrows.laid(lacks, 4, worn)
	assert_almost_eq(float(right["off"]), 0.0, 1e-3)
	for key: String in worn:
		assert_almost_eq(float(right["sliders"][key]), float(worn[key]), 0.01, "what they add asks for them: %s" % key)
	# Told otherwise by the landmarks, the hairs are believed.
	var found: Dictionary = PhotoBrows.laid(lacks, 4, {})
	look.modifiers.clear()
	FaceFromPhoto.wear_brows(look, {"style": 4, "shade": 0, "density": 1.0, "thickness": 0.5, "sliders": found["sliders"]})
	var shown: PackedFloat32Array = PhotoBrows.added(look)
	for k in shown.size():
		assert_almost_eq(shown[k], lacks[k], 0.01, "0.6 mm at most from the photo's hairs")
	# A style whose own line is the photo's needs no slider, and is the one chosen.
	var off: PackedFloat32Array = PhotoBrows.misfits(PackedFloat32Array(PhotoBrows.STYLE_LINES[9]), {})
	assert_eq(Array(off).find(Array(off).min()), 9)
	# Where nothing is known, the landmarks' word stays; and no slider goes past its reach.
	var unread := PackedFloat32Array([NAN, NAN, NAN, NAN, NAN])
	assert_eq(PhotoBrows.laid(unread, 4, worn), {"sliders": worn, "off": 0.0})
	for key: String in PhotoBrows.SLIDERS:
		assert_between(float(PhotoBrows.laid(PackedFloat32Array([1.0, 1.0, -1.0, 1.0, -1.0]), 4, {})["sliders"][key]),
				-CharacterAppearance.slider_range(key), CharacterAppearance.slider_range(key))


# Was (2026-12-14): a photo's vivid red lipstick came out our pale pink lips. And (2026-12-26): a woman of 58 with bare lips under a
# lamp's light wore plum, and one of dark skin in deep red wore nothing. And (2026-12-27): a discreet lipstick was not seen, the odds that
# one is worn being shared out among all of ours.
func test_a_lipstick_is_read_by_its_colour_and_its_odds() -> void:
	assert_eq(PhotoAppearance.LIPS_DRAWN.size(), CharacterAppearance.LIP_TINTS.size() + 1,
			"our renders' measure of bare lips and of each colour")
	var red: int = CharacterAppearance.LIP_NAMES.find("red") + 1
	var plum: int = CharacterAppearance.LIP_NAMES.find("plum") + 1
	var wine: int = CharacterAppearance.LIP_NAMES.find("wine") + 1
	for tone: Vector4 in PhotoAppearance.LIPS_BARE:
		var bare := Vector3(tone.y, tone.z, tone.w)
		assert_eq(PhotoAppearance.lip_colour_of(bare, 0.3, tone.x), 0, "the photos' usual bare lips are bare at tone %.2f" % tone.x)
		var dark: float = inverse_lerp(PhotoAppearance.LIPS_TONES.x, PhotoAppearance.LIPS_TONES.y, tone.x)
		var worn: Vector3 = PhotoAppearance.LIPS_DRAWN[red] + PhotoAppearance.LIPS_ON_DARK * dark + PhotoAppearance.LIPS_GLOSS
		assert_eq(PhotoAppearance.lip_colour_of(worn, 0.95, tone.x), red, "and a red lipstick is red")
	# Was (2026-12-27): the odds of a lipstick shared out among fifteen, one painted woman in four had bare lips.
	var usual := Vector3(PhotoAppearance.LIPS_BARE[0].y, PhotoAppearance.LIPS_BARE[0].z, PhotoAppearance.LIPS_BARE[0].w)
	assert_ne(PhotoAppearance.lip_colour_of(usual, 0.8, PhotoAppearance.LIPS_BARE[0].x), 0, "one of the lips' colour is worn where it is seen")
	var seen_plum := Vector3(-34.0, 11.0, -16.0)
	assert_eq(PhotoAppearance.lip_colour_of(seen_plum, 0.1, 0.4), 0, "lips seen bare stay so in a lamp's light")
	assert_has([plum, wine], PhotoAppearance.lip_colour_of(seen_plum, 0.95, 0.2),
			"and where one is seen they wear plum, or wine, worn more often")
	# Was (2026-12-27): dark reds and corals came out the usual rose, whose every share counted.
	for named: String in ["deep_red", "coral", "nude"]:
		var colour: int = CharacterAppearance.LIP_NAMES.find(named) + 1
		assert_eq(PhotoAppearance.lip_colour_of(PhotoAppearance.LIPS_DRAWN[colour] + PhotoAppearance.LIPS_GLOSS, 0.95, 0.2), colour, named)
	# On colours: the same lips whatever the photo's exposure, and none where the lips or the cheeks were not read.
	var skin := Vector3(0.45, 0.25, 0.18)
	var natural := Vector3(0.78, 0.62, 0.72) * skin
	var painted := Vector3(0.7, 0.12, 0.15) * skin
	for light: float in [0.4, 1.0, 2.0]:
		assert_eq(PhotoAppearance.lip_colour_for({"skin": skin * light, "lips": natural * light}, 0.3, 0.3), 0, "bare, light x%.1f" % light)
		assert_eq(PhotoAppearance.lip_colour_for({"skin": skin * light, "lips": painted * light}, 0.95, 0.3), red, "red, light x%.1f" % light)
	assert_eq(PhotoAppearance.lip_colour_for({"skin": skin}, 0.95, 0.3), 0)
	assert_eq(PhotoAppearance.lip_colour_for({}, 0.95, 0.3), 0)


# What lids()' places show on bare lids of a usual skin, and with so much of what made-up ones are darker by there.
func _lids(much: float, light: float = 1.0, darker := Vector3.ONE) -> Dictionary:
	var over: Array[Vector3] = []
	var place: float = 0.0
	for w in PhotoMakeup.WEIGHTS:
		place += w * w
	for i in PhotoMakeup.WEIGHTS.size():
		# (Along the weights, whose own product is 1: so much shadow, whatever the lids it lies on.)
		over.append(Vector3.ONE * exp(PhotoMakeup.BARE[i].x + much * PhotoMakeup.WEIGHTS[i] / place) * darker)
	return {"over": over, "skin": Vector3.ONE * exp(PhotoMakeup.USUAL_LIGHT) * light}


# Was (2026-12-26): nothing of it was read, and a woman of 20 made up on her photo came out bare, tired and older.
func test_the_eyes_make_up_is_read_by_its_odds_and_the_lids() -> void:
	var groups := PackedFloat32Array([1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
	assert_eq(PhotoMakeup.WEIGHTS.size(), PhotoMakeup.ROWS.size() * PhotoMakeup.COLUMNS.size())
	assert_eq(PhotoMakeup.BARE.size(), PhotoMakeup.WEIGHTS.size())
	for list: Array in [PhotoMakeup.HUES_DRAWN, PhotoMakeup.OFTEN, PhotoMakeup.STRENGTH]:
		assert_eq(list.size(), CharacterAppearance.SHADOW_TINTS.size())
	var none: Dictionary = {"eye_shadow": 0, "shadow_colour": 0, "eye_liner": 0, "eyelashes": 0}
	assert_eq(PhotoMakeup.of(_lids(2.0), {"eyes": 0.2, "groups": groups}), none, "eyes the network sees bare are bare, dark as their lids are")
	var before: float = -1.0
	for much: float in [0.0, 1.0, 2.0, 3.0]:
		assert_almost_eq(PhotoMakeup.amount_of(_lids(much), groups), 1.0 + PhotoMakeup.BELIEVED.y * (much - 1.0), 0.02)
		var worn: Dictionary = PhotoMakeup.of(_lids(much), {"eyes": 0.95, "groups": groups})
		# (Fewer steps of a darker colour make as much.)
		var shown: float = worn["eye_shadow"] * PhotoMakeup.STRENGTH[worn["shadow_colour"]]
		assert_gt(shown, before, "the darker the lids, the more shadow")
		assert_eq(worn["eyelashes"], CharacterAppearance.slot_of("eyelashes", CharacterAppearance.MASCARA), "with a mascara")
		before = shown
	# Was (2026-12-27): a full line and a dark shadow on eyes that were but in the shade, which the network was not sure of.
	var unsure: Dictionary = PhotoMakeup.of(_lids(1.6), {"eyes": 0.6, "groups": groups})
	var sure: Dictionary = PhotoMakeup.of(_lids(1.6), {"eyes": 0.99, "groups": groups})
	assert_lt(unsure["eye_shadow"], sure["eye_shadow"], "less where the network hesitates")
	assert_lt(unsure["eye_liner"], sure["eye_liner"])
	assert_almost_eq(PhotoMakeup.usual_at(0.5), 0.0, 0.001)
	assert_eq(PhotoMakeup.usual_at(0.999), 1.0)
	var darkest: Dictionary = PhotoMakeup.of(_lids(3.0), {"eyes": 0.99, "groups": groups})
	assert_eq(darkest["shadow_colour"], PhotoMakeup.DARK, "the darkest greys are a charcoal")
	assert_eq(PhotoMakeup.of({}, {"eyes": 0.99, "groups": groups})["eye_shadow"], PhotoMakeup.lined_and_shaded(1.0, 0).y,
			"the usual one where no lid was read")
	assert_eq(PhotoMakeup.lined_and_shaded(0.3, 0).x, 0, "a mascara alone")
	assert_eq(PhotoMakeup.lined_and_shaded(1.0, 0).x, 1, "the usual line is a thin one")
	assert_eq(PhotoMakeup.lined_and_shaded(1.5, 0).x, 2, "eyes made up more have a full one")
	# Its colour: the first one where nothing tells, a blue where it is plainly blue.
	assert_eq(PhotoMakeup.colour_of(_lids(1.0), groups, 1.0), 0)
	var blue: Vector2 = PhotoMakeup.HUES_DRAWN[6] * 2.5
	var bare := Vector2(PhotoMakeup.BARE_HUE[0].x, PhotoMakeup.BARE_HUE[1].x) + blue
	var lit: Dictionary = _lids(1.0, 1.0, Vector3(exp(bare.x), 1.0, exp(-bare.y)))
	assert_eq(PhotoMakeup.colour_of(lit, groups, 2.5), 6, "a blue shadow")
	# Was (2026-12-27): the sky on the eyes of somebody with a fringe, a blue shadow worn at its fullest.
	var by: Array[Vector2] = PhotoMakeup.BY_EYE_WHITE
	var sky: Vector2 = Transform2D(Vector2(by[0].x, by[1].x), Vector2(by[0].y, by[1].y), Vector2.ZERO).affine_inverse() * blue
	for light: Vector2 in [sky, Vector2.ZERO]:
		light += PhotoMakeup.EYE_WHITE
		lit["white"] = (lit["skin"] as Vector3) * Vector3(exp(light.x), 1.0, exp(-light.y))
		assert_eq(PhotoMakeup.colour_of(lit, groups, 2.5), PhotoMakeup.DARK if light.y < -1.0 else 6, "whites %s over the skin" % light)


func test_the_skin_s_make_up_is_told_by_the_rest_of_it() -> void:
	assert_eq(PhotoMakeup.skin_with(false, false, 20.0), Vector2.ZERO, "a bare face wears none")
	var young: Vector2 = PhotoMakeup.skin_with(true, true, 20.0)
	assert_eq(young, PhotoMakeup.SKIN_WITH_BOTH[0])
	assert_lt(PhotoMakeup.skin_with(true, true, 35.0).x, young.x, "less foundation from there on")
	assert_true(PhotoMakeup.skin_with(true, true, 60.0).is_equal_approx(PhotoMakeup.SKIN_WITH_BOTH[1]))
	for alone: Vector2 in [PhotoMakeup.skin_with(true, false, 20.0), PhotoMakeup.skin_with(false, true, 20.0)]:
		assert_between(alone.x, 0.1, 0.6 * young.x, "with one alone, some foundation")
		assert_lt(alone.y, 0.5 * young.y, "and next to no blusher")


# lids() on a drawing: a skin of one colour, then darker over one eye's lid; whatever the exposure.
func test_lids_are_read_against_the_skin() -> void:
	var image := Image.create_empty(400, 400, false, Image.FORMAT_RGB8)
	image.fill(Color(0.8, 0.6, 0.5))
	var points := PackedVector3Array()
	points.resize(478)
	points.fill(Vector3(200.0, 320.0, 0.0))
	for eye in 2:
		for line in PhotoMakeup.LINES.size():
			for k in 7:
				# (From the outer corner to the inner one; the lashes, the fold and the brow going up, what is under the eye down.)
				var y: float = [150.0, 140.0, 125.0, 160.0, 166.0][line]
				points[PhotoMakeup.LINES[line][eye][k]] = Vector3(120.0 + 6.0 * k if eye == 0 else 280.0 - 6.0 * k, y, 0.0)
	points[33] = Vector3(118.0, 152.0, 0.0)
	points[133] = Vector3(158.0, 152.0, 0.0)
	points[263] = Vector3(282.0, 152.0, 0.0)
	points[362] = Vector3(242.0, 152.0, 0.0)
	var read: Dictionary = PhotoMakeup.lids(image, points)
	assert_eq((read["over"] as Array).size(), PhotoMakeup.WEIGHTS.size())
	for over: Vector3 in read["over"]:
		assert_almost_eq(over.x, 1.0, 0.01, "lids of the skin's colour")
	image.fill_rect(Rect2i(110, 138, 180, 12), Color(0.4, 0.3, 0.25))
	read = PhotoMakeup.lids(image, points)
	assert_lt((read["over"][1] as Vector3).y, 0.5, "darker over the lashes")
	assert_almost_eq((read["over"][13] as Vector3).y, 1.0, 0.03, "and not under the eye")
	assert_eq(PhotoMakeup.lids(image, PackedVector3Array()), {}, "nothing without a face")


# Was (2026-12-26): a line drawn on past the eye came out as one that stops at its corner.
func test_a_winged_line_is_seen_past_both_eyes() -> void:
	var image := Image.create_empty(600, 400, false, Image.FORMAT_RGB8)
	image.fill(Color(0.8, 0.6, 0.5))
	var points := PackedVector3Array()
	points.resize(478)
	points.fill(Vector3(300.0, 320.0, 0.0))
	var corners: Array[Vector2] = [Vector2(180.0, 200.0), Vector2(420.0, 200.0)]
	for eye in 2:
		var out: float = -1.0 if eye == 0 else 1.0
		var marks: Array = PhotoMakeup.EYES[eye]
		for k in 4:
			var at: Vector2 = corners[eye] - Vector2(out, 0.0) * [0.0, 76.8, 38.4, 38.4][k] + Vector2(0.0, [0.0, 0.0, -14.0, 12.0][k])
			points[marks[k]] = Vector3(at.x, at.y, 0.0)
	assert_false(PhotoMakeup.winged(PhotoMakeup.lids(image, points)), "none beside bare eyes")
	assert_false(PhotoMakeup.winged({}), "none where nothing was read")
	for eye in 2:
		# (3 px a mm; the wing goes 8 mm out and up by a half of it.)
		for x in 24:
			var at := Vector2i(corners[eye] + Vector2(-x if eye == 0 else x, -0.5 * x))
			image.fill_rect(Rect2i(at - Vector2i(1, 2), Vector2i(3, 5)), Color(0.1, 0.08, 0.08))
		var read: Dictionary = PhotoMakeup.lids(image, points)
		assert_lt((read["wings"] as Vector2)[eye], PhotoMakeup.WINGED_FROM.x, "eye %d's is seen" % eye)
		assert_eq(PhotoMakeup.winged(read), eye == 1, "one alone is a shadow, or a lash")
	assert_eq(PhotoMakeup.lined_and_shaded(1.0, 0, true).x, 3, "the line there is goes on past the eye")
	assert_eq(PhotoMakeup.lined_and_shaded(0.2, 0, true).x, 0, "a mascara alone has none")
	for marks: Array in PhotoMakeup.EYES:
		points[marks[2]].y = 196.0
		points[marks[3]].y = 204.0
	assert_eq(PhotoMakeup.lids(image, points)["wings"], Vector2.ZERO, "an eye a laugh narrows is folded there")


func test_a_beard_is_read_from_a_photo() -> void:
	if not FaceFromPhoto.available():
		fail_test("the photo-to-character needs the C# detector (rebuild the C#)")
		return
	# Our renders of one man shaven, with a full beard, with a moustache alone (test/data/face/beard_*.jpg).
	var styles: Array = CharacterAppearance.catalogue()["assets"]["beard"]
	for id: String in ["none", "full", "moustache"]:
		var image: Image = (load("res://test/data/face/beard_%s.jpg" % id) as Texture2D).get_image()
		var beard: Dictionary = FaceFromPhoto.see([image] as Array[Image])["beard"]
		assert_eq(String(styles[beard["slot"]]["id"]), id, "the beard read from the photo of a %s beard" % id)
		var cut: BeardCut = beard["cut"]
		if id == "none":
			assert_null(cut, "a shaven man has none")
			continue
		gut.p("%s: %s" % [id, cut.to_bytes().hex_encode()])
		assert_gt(cut.moustache, 0.5, "hair over the lip")
		if id == "full":
			assert_gt(cut.chin, 0.5, "a full beard covers the chin")
			assert_gt(cut.cheeks, 0.5, "and the cheeks")


func test_a_cut_is_matched_from_its_measures() -> void:
	var library: Dictionary = PhotoHair.library()
	assert_false(library.is_empty(), "hair_library.json (tools/character/face_survey/pack_hair_library.py)")
	if library.is_empty():
		return
	var cuts: Array = library["cuts"]
	assert_gt(cuts.size(), 50, "a library of renders")
	var close := 0
	for k in 10:
		var entry: Dictionary = cuts[k * 7 % cuts.size()]
		var views: Array[Dictionary] = []
		for yaw: String in entry["views"]:
			views.append(entry["views"][yaw])
		var found: HairCut = PhotoHair.match_cut(views)
		var truth: HairCut = HairCut.from_bytes(String(entry["cut"]).hex_decode())
		if absf(found.length - truth.length) < 0.15:
			close += 1
	assert_gt(close, 7, "a render's own measures give back about its length")
	var profile: Array[Dictionary] = [{"turn": 1.8, "amount": 30.0}]
	assert_true(PhotoHair.match_cut(profile) == null, "a true profile alone tells the library nothing")


# Was (2026-12-13, 184 FFHQ photos remade): the cut was the mean of the five nearest renders', its sides and volume a
# plain cut's -- 48 men of 96 wore hair below the jaw (7 on the photos), a fringe grew on 30 % of the women with none.
func test_the_cut_is_a_whole_one_the_most_like_its_neighbours() -> void:
	var kept: Dictionary = PhotoHair._library
	var seen: Dictionary = {"turn": 0.0, "amount": 1.0, "crown": 1.0, "forehead": 0.7, "fringe": 0.2, "temples": -0.3,
			"below_chin": -1.0, "width": 2.0}
	var entry := func(cut: HairCut, amount: float, below: float = -1.0) -> Dictionary:
		var view: Dictionary = seen.duplicate()
		view["amount"] = amount
		view["below_chin"] = below
		return {"cut": cut.to_bytes().hex_encode(), "views": {"0": view, "45": view}}
	var cuts: Array = []
	var receding := HairCut.new()
	receding.length = 0.2
	receding.recession = 0.8
	receding.crown_bald = 0.8
	cuts.append(entry.call(receding, 1.0))  # the nearest of all
	for k in 4:
		var full := HairCut.new()
		full.length = 0.14 + 0.02 * k
		full.sides = 0.3 + 0.03 * k
		full.volume = 0.2 + 0.05 * k
		cuts.append(entry.call(full, 1.02 + 0.01 * k))
	var bun := HairCut.new()
	bun.length = 0.6
	bun.tie = HairCut.Tie.BUN
	cuts.append(entry.call(bun, 1.0))  # tied back, as near as the nearest
	var long := HairCut.new()
	long.length = 0.8
	cuts.append(entry.call(long, 4.0, 2.0))
	var spread: Dictionary = {}
	for key: String in PhotoHair.FEATURES:
		spread[key] = 1.0
	PhotoHair._library = {"turn_45": "45", "spread": spread, "cuts": cuts}
	var found: HairCut = PhotoHair.match_cut([seen] as Array[Dictionary])
	assert_lt(found.recession, 0.1, "one receding render among full hairlines does not make the head bald")
	assert_eq(found.tie, HairCut.Tie.LOOSE, "from the front alone no hair is tied")
	assert_lt(found.length, 0.3, "nor is a bun's front a short cut's: its long hair is not taken")
	var whole := false
	for k in range(1, 5):
		whole = whole or found.to_bytes() == HairCut.from_bytes(String(cuts[k]["cut"]).hex_decode()).to_bytes()
	assert_true(whole, "the cut is one of the renders', its sides and volume with its length")
	# With a side photo a tie can be told: the bun's renders are matched too.
	var side: Dictionary = seen.duplicate()
	side["turn"] = 0.6
	PhotoHair._library = {"turn_45": "45", "spread": spread, "cuts": [cuts[5], cuts[6]]}
	assert_eq(PhotoHair.match_cut([seen, side] as Array[Dictionary]).tie, HairCut.Tie.BUN, "a side photo lets the tied renders in")
	assert_eq(PhotoHair.match_cut([seen] as Array[Dictionary]).tie, HairCut.Tie.LOOSE, "which the front alone leaves out")
	# A hairline goes back only where nearly all the nearest renders' does: a high forehead measures the same.
	var balding: Array = []
	for k in 5:
		var cut := HairCut.new()
		cut.length = 0.15
		cut.recession = 0.6 if k < 3 else 0.0
		balding.append(entry.call(cut, 1.0 + 0.01 * k))
	PhotoHair._library = {"turn_45": "45", "spread": spread, "cuts": balding}
	assert_lt(PhotoHair.match_cut([seen] as Array[Dictionary]).recession, 0.1, "three receding renders of five: the hairline stays")
	for k in 5:
		var cut := HairCut.new()
		cut.length = 0.15
		cut.recession = 0.5 + 0.05 * k
		balding[k] = entry.call(cut, 1.0 + 0.01 * k)
	PhotoHair._library = {"turn_45": "45", "spread": spread, "cuts": balding}
	assert_gt(PhotoHair.match_cut([seen] as Array[Dictionary]).recession, 0.45, "all five: it recedes")
	# A bald crown is not seen from the front until it comes to the forehead: less than that is nobody's.
	for bald: float in [0.25, 0.7]:
		for k in 5:
			var cut := HairCut.new()
			cut.length = 0.15
			cut.crown_bald = bald + 0.01 * k
			balding[k] = entry.call(cut, 1.0 + 0.01 * k)
		PhotoHair._library = {"turn_45": "45", "spread": spread, "cuts": balding}
		var told: float = PhotoHair.match_cut([seen] as Array[Dictionary]).crown_bald
		if bald < HairGroom.BALD_FORWARD.x:
			assert_eq(told, 0.0, "a tonsure of %.2f in all the renders: nothing in the photo says so" % bald)
		else:
			assert_gt(told, 0.6, "a dome bare to the forehead shows")
	# Hair the frame cuts is at least that long: the long render is as near as the photo can tell.
	PhotoHair._library = {"turn_45": "45", "spread": spread, "cuts": [cuts[1], cuts[6]]}
	var cropped: Dictionary = seen.duplicate()
	cropped["amount"] = 2.8
	cropped["below_chin"] = 0.0
	assert_lt(PhotoHair.match_cut([cropped] as Array[Dictionary]).length, 0.3, "hair seen to end at the chin is not the long cut's")
	cropped["cropped"] = 1.0
	assert_almost_eq(PhotoHair.match_cut([cropped] as Array[Dictionary]).length, 0.8, 0.01, "cut by the frame there, it may be")
	# A buzz cut stays one: the nearest renders' length is not brought up to a crop's.
	var buzz: Array = []
	for k in 5:
		var cut := HairCut.new()
		cut.length = 0.03 + 0.005 * k
		buzz.append(entry.call(cut, 1.0 + 0.01 * k))
	PhotoHair._library = {"turn_45": "45", "spread": spread, "cuts": buzz}
	var shorn: HairCut = PhotoHair.match_cut([seen] as Array[Dictionary])
	assert_lt(shorn.length, 0.06, "a head that measures as our buzz cuts wears one")
	assert_true(shorn.shell_only(), "its hair the stubble's, with no strands")
	# What the front hides behind the head: a short cut's nape and sideburns show down to the ear lobes on a photo,
	# our short renders stop at the ears' top, and the render nearest there was long hair combed back (FFHQ's men,
	# 2026-12-13: 6 % read so, most of them short-haired or balding). A man's is taken to be short.
	var crop := HairCut.new()
	crop.length = 0.2
	var combed := HairCut.new()
	combed.length = 0.5
	combed.part = HairCut.Part.BACK
	PhotoHair._library = {"turn_45": "45", "spread": spread, "cuts": [entry.call(crop, 1.0, -1.2), entry.call(combed, 1.1, -0.6)]}
	var nape: Dictionary = seen.duplicate()
	nape["below_chin"] = -0.6
	assert_almost_eq(PhotoHair.match_cut([nape] as Array[Dictionary]).length, 0.5, 0.01, "as it measures, long hair combed back")
	assert_almost_eq(PhotoHair.match_cut([nape] as Array[Dictionary], true).length, 0.2, 0.01, "hidden hair taken short: the crop")
	var bob: Dictionary = seen.duplicate()
	bob["below_chin"] = -0.2
	bob["amount"] = 1.1
	PhotoHair._library["cuts"][1] = entry.call(combed, 1.1, -0.2)
	assert_almost_eq(PhotoHair.match_cut([bob] as Array[Dictionary], true).length, 0.5, 0.01, "hair seen down to the jaw is not hidden")
	var beside: Dictionary = nape.duplicate()
	beside["turn"] = 0.6
	PhotoHair._library["cuts"][1] = entry.call(combed, 1.1, -0.6)
	assert_almost_eq(PhotoHair.match_cut([nape, beside] as Array[Dictionary], true).length, 0.5, 0.01, "a side photo shows it")
	PhotoHair._library = kept


## A head of hair as FaceDetectNative.HairFlow reads it, 200 px to half a face's height and 401 columns centred on
## x = 1000: per column the strands' lean and how far they lie across, by [param strands] (half face heights from the
## middle -> Vector2(lean, across)), [param rows] hair pixels each, all of them coherent.
func _flow(strands: Callable, rows: float = 60.0) -> Dictionary:
	var count := PackedFloat32Array()
	var weight := PackedFloat32Array()
	var across := PackedFloat32Array()
	var lean := PackedFloat32Array()
	for i in 401:
		var pair: Vector2 = strands.call((i - 200) / 200.0)
		count.append(rows)
		weight.append(rows)
		lean.append(rows * pair.x)
		across.append(rows * pair.y)
	return {"coherence": 0.7, "count": count, "weight": weight, "across": across, "lean": lean}


# Was (2026-12-14): the parting was that of the render whose outline measured the nearest, and the outline does not
# show it -- of 85 women wearing one on the photos noted, 22 came out with it on the right side of the head.
func test_the_strands_above_the_forehead_tell_the_parting() -> void:
	var read := func(strands: Callable, rows: float = 60.0) -> Vector2:
		return PhotoHair.parting(_flow(strands, rows), 800, 200.0, 1000.0)
	# Hair falls away from its parting: slanting like a slash on its left, like a backslash on its right.
	var falls := func(at: float) -> Callable:
		return func(x: float) -> Vector2: return Vector2(-0.7 if x < at else 0.7, 0.5)
	var middle: Vector2 = read.call(falls.call(0.0))
	assert_eq(middle.x, 1.0, "strands leaning away from each other: a parting")
	assert_almost_eq(middle.y, 0.0, 0.02, "where they change sides")
	assert_almost_eq((read.call(falls.call(-0.4)) as Vector2).y, -0.4, 0.02, "on the image's left")
	assert_almost_eq((read.call(falls.call(0.3)) as Vector2).y, 0.3, 0.02, "or on its right")
	# Near its parting hair rises from the roots before it falls, and leans the wrong way: the scalp's line, upright
	# between strands lying across, places it.
	var lifted := func(x: float) -> Vector2:
		if absf(x - 0.1) < 0.02:
			return Vector2(0.0, -0.6)  # the line
		var away: float = -1.0 if x < 0.1 else 1.0
		return Vector2(-0.5 * away if absf(x - 0.1) < 0.12 else 0.8 * away, 0.9)
	assert_almost_eq((read.call(lifted) as Vector2).y, 0.1, 0.02, "the scalp's line, not where the lean turns beside it")
	assert_eq((read.call(lifted) as Vector2).x, 1.0)
	# Hair combed back stands upright above the forehead, curls lean every way: no parting.
	assert_eq((read.call(func(x: float) -> Vector2: return Vector2(0.2 * signf(x), -0.8)) as Vector2).x, 0.0, "combed back")
	assert_eq((read.call(func(x: float) -> Vector2: return Vector2(0.6 * sin(40.0 * x), 0.0)) as Vector2).x, 0.0, "curls")
	assert_eq((read.call(func(_x: float) -> Vector2: return Vector2(0.8, 0.3)) as Vector2).x, 0.0,
			"strands all leaning one way: none to be seen")
	# Too little hair to tell (the frame cuts the head at the forehead), or none coherent.
	assert_eq((read.call(falls.call(0.0), 5.0) as Vector2).x, -1.0, "a strip of hair is not read")
	var tangled: Dictionary = _flow(falls.call(0.0))
	for i in 401:
		tangled["weight"][i] *= 0.2
		tangled["lean"][i] *= 0.2
		tangled["across"][i] *= 0.2
	assert_eq(PhotoHair.parting(tangled, 800, 200.0, 1000.0).x, -1.0, "nor are tangled strands")
	# The front photo's reading names the cut's parting: the head's own left is the image's right.
	var view := func(parted: float, where: float, turn: float = 0.0) -> Dictionary:
		return {"turn": turn, "parted": parted, "parting": where}
	assert_eq(PhotoHair.part_read([view.call(1.0, 0.05)] as Array[Dictionary]), HairCut.Part.CENTRE)
	assert_eq(PhotoHair.part_read([view.call(1.0, 0.3)] as Array[Dictionary]), HairCut.Part.LEFT, "on the image's right")
	assert_eq(PhotoHair.part_read([view.call(1.0, -0.3)] as Array[Dictionary]), HairCut.Part.RIGHT)
	assert_eq(PhotoHair.part_read([view.call(0.0, 0.3)] as Array[Dictionary]), PhotoHair.NO_PARTING)
	assert_eq(PhotoHair.part_read([view.call(-1.0, 0.3)] as Array[Dictionary]), PhotoHair.PARTING_UNREAD)
	assert_eq(PhotoHair.part_read([{"turn": 0.0}] as Array[Dictionary]), PhotoHair.PARTING_UNREAD, "a measure from before the reading")
	assert_eq(PhotoHair.part_read([view.call(1.0, 0.3, 0.6)] as Array[Dictionary]), PhotoHair.PARTING_UNREAD,
			"a turned head's strands are not read")
	assert_eq(PhotoHair.part_read([view.call(-1.0, 0.0), view.call(1.0, 0.3, 0.6), view.call(1.0, -0.3, 0.1)] as Array[Dictionary]),
			HairCut.Part.RIGHT, "the first photo from the front that tells")


func test_the_cut_wears_the_parting_read() -> void:
	var kept: Dictionary = PhotoHair._library
	var seen: Dictionary = {"turn": 0.0, "amount": 3.0, "crown": 1.0, "forehead": 0.6, "fringe": 0.4, "temples": -0.5,
			"below_chin": 0.5, "width": 2.5}
	var entry := func(part: int, amount: float, length: float = 0.7) -> Dictionary:
		var cut := HairCut.new()
		cut.length = length
		cut.part = part
		var view: Dictionary = seen.duplicate()
		view["amount"] = amount
		return {"cut": cut.to_bytes().hex_encode(), "views": {"0": view}}
	var spread: Dictionary = {}
	for key: String in PhotoHair.FEATURES:
		spread[key] = 1.0
	# Five renders combed back, the nearest; one parted in the middle and one on the left, a little further.
	var cuts: Array = []
	for k in 5:
		cuts.append(entry.call(HairCut.Part.BACK, 3.0 + 0.02 * k))
	cuts.append(entry.call(HairCut.Part.CENTRE, 3.3))
	cuts.append(entry.call(HairCut.Part.LEFT, 3.3))
	PhotoHair._library = {"turn_45": "45", "spread": spread, "cuts": cuts}
	var with := func(parted: float, where: float) -> Array[Dictionary]:
		var view: Dictionary = seen.duplicate()
		view["parted"] = parted
		view["parting"] = where
		return [view] as Array[Dictionary]
	assert_eq(PhotoHair.match_cut([seen] as Array[Dictionary]).part, HairCut.Part.BACK, "no parting read: the nearest renders'")
	assert_eq(PhotoHair.match_cut(with.call(-1.0, 0.0)).part, HairCut.Part.BACK, "nor one that could not be")
	assert_eq(PhotoHair.match_cut(with.call(1.0, 0.0)).part, HairCut.Part.CENTRE, "a parting in the middle read: the cut wears it")
	assert_eq(PhotoHair.match_cut(with.call(1.0, 0.3)).part, HairCut.Part.LEFT)
	assert_eq(PhotoHair.match_cut(with.call(1.0, -0.3)).part, HairCut.Part.RIGHT, "even where no render does")
	# The renders measured with the parting read come first: of two cuts as near, the parted one's length is taken.
	PhotoHair._library = {"turn_45": "45", "spread": spread, "cuts": [entry.call(HairCut.Part.BACK, 3.0, 0.9),
			entry.call(HairCut.Part.CENTRE, 3.05, 0.5)]}
	assert_almost_eq(PhotoHair.match_cut([seen] as Array[Dictionary]).length, 0.9, 0.01)
	assert_almost_eq(PhotoHair.match_cut(with.call(1.0, 0.0)).length, 0.5, 0.01, "the render that wears the parting read")
	# Strands that show no parting: the parted renders are left out.
	PhotoHair._library = {"turn_45": "45", "spread": spread, "cuts": [entry.call(HairCut.Part.CENTRE, 3.0),
			entry.call(HairCut.Part.LEFT, 3.0), entry.call(HairCut.Part.CROWN, 3.4)]}
	assert_eq(PhotoHair.match_cut([seen] as Array[Dictionary]).part, HairCut.Part.CENTRE)
	assert_eq(PhotoHair.match_cut(with.call(0.0, 0.0)).part, HairCut.Part.CROWN, "hair combed back is not given a parting")
	# Short hair shows no parting, whatever was read.
	PhotoHair._library = {"turn_45": "45", "spread": spread, "cuts": [entry.call(HairCut.Part.CROWN, 3.0, 0.2)]}
	assert_eq(PhotoHair.match_cut(with.call(1.0, 0.3)).part, HairCut.Part.CROWN, "a crop stays combed from its whorl")
	PhotoHair._library = kept


# Was: the texture was one of the measures matched against our renders', whose strands read more ordered than hair --
# 10 % of the Europeans' hair came out straight, a third of the East Asians' curly.
func test_the_hairs_texture_tells_its_curl() -> void:
	var straight: Array[Dictionary] = [{"coherence": 0.6}]
	var wavy: Array[Dictionary] = [{"coherence": 0.45}]
	var curly: Array[Dictionary] = [{"coherence": 0.2}]
	var unknown: Array[Dictionary] = [{"coherence": -1.0}]
	assert_almost_eq(PhotoHair.curl_for(0.4, straight), PhotoHair.STRAIGHT_CURL, 1e-6,
			"strands running together: a wavy render's curl comes down")
	assert_almost_eq(PhotoHair.curl_for(0.05, straight), 0.05, 1e-6, "a straight one's stays")
	assert_almost_eq(PhotoHair.curl_for(0.1, curly), PhotoHair.CURLY_CURL, 1e-6, "no order: the hair curls, whatever the render's")
	assert_almost_eq(PhotoHair.curl_for(0.9, curly), 0.9, 1e-6, "a curly render's stays")
	assert_between(PhotoHair.curl_for(0.0, wavy), PhotoHair.WAVY_CURL.x, PhotoHair.WAVY_CURL.y, "in between it waves")
	assert_between(PhotoHair.curl_for(1.0, wavy), PhotoHair.WAVY_CURL.x, PhotoHair.WAVY_CURL.y, "from either side")
	assert_almost_eq(PhotoHair.curl_for(0.7, unknown), 0.7, 1e-6, "no texture read (too dark, too soft, too small): the render's curl")
	assert_almost_eq(PhotoHair.curl_for(0.7, unknown, true), PhotoHair.STRAIGHT_CURL, 1e-6,
			"or straight hair at most, where the caller says it is the rule")
	assert_almost_eq(PhotoHair.curl_for(0.1, curly, true), PhotoHair.CURLY_CURL, 1e-6, "a texture read is still the photo's")
	assert_almost_eq(PhotoHair.curl_for(0.7, [unknown[0], straight[0]] as Array[Dictionary]), PhotoHair.STRAIGHT_CURL, 1e-6,
			"the first photo that shows a texture tells")
	assert_false(PhotoHair.FEATURES.has("coherence"), "the texture does not choose the cut")
	# Black hair in the shade shows no texture; a dark skin's black hair is read all the same (an afro came out a
	# straight bob, 2026-12-14).
	var black := Vector3(0.006, 0.005, 0.005)
	assert_false(PhotoHair.texture_shows(black, 0.2), "black hair on a fair skin: too dark to tell its texture")
	assert_true(PhotoHair.texture_shows(black, 0.75), "on a dark skin it is read")
	assert_true(PhotoHair.texture_shows(Vector3(0.05, 0.03, 0.02), 0.2), "brown hair shows its strands")


func test_one_receding_neighbour_does_not_push_a_hairline_back() -> void:
	assert_eq(PhotoHair.weighted_median([[0.0, 1.0], [0.0, 1.0], [0.6, 1.5]]), 0.0, "the weight of the bare-front ones wins")
	assert_eq(PhotoHair.weighted_median([[0.6, 1.0], [0.0, 0.5], [0.2, 0.4]]), 0.6, "unless the receding one weighs more")
	assert_eq(PhotoHair.weighted_median([]), 0.0, "none: no recession")
	assert_eq(PhotoHair.weighted_quantile([[0.7, 1.0], [0.6, 1.0], [0.0, 1.0], [0.5, 1.0]], 0.25), 0.0,
			"the lower quarter: one head of hair among four balding ones")
	assert_eq(PhotoHair.weighted_quantile([[0.7, 1.0], [0.6, 1.0], [0.4, 1.0], [0.5, 1.0]], 0.25), 0.4, "all balding: the least of them")


func test_a_persons_face_is_found_again_from_its_landmarks() -> void:
	if FaceFit.native() == null:
		fail_test("FaceFitNative.cs must load (rebuild the C#)")
		return
	var look: CharacterAppearance = CharacterAppearance.preset("default_female")
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	# Somebody: the mean face, then a draw along each direction real heads differ in.
	var somebody: CharacterAppearance = FaceFit.faceless(look)
	var keys: PackedStringArray = FacePopulation.keys()
	var drawn := PackedFloat32Array()
	for k in keys.size() - 1:
		drawn.append(rng.randfn(0.0, 0.8))
	var worn: PackedFloat32Array = FacePopulation.away(FacePopulation.mean(look.origins, float(look.macros["gender"]), look.years()), drawn)
	for k in keys.size():
		somebody.modifiers[CharacterAppearance.modifier_id(keys[k])] = worn[k] / CharacterAppearance.slider_range(keys[k])
	var head: PackedVector3Array = _landmarks(somebody)
	var metres: float = 0.6
	var views: Array[PackedVector3Array] = []
	for yaw: float in [0.0, 0.7, -0.7]:
		var turn := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, 0.08)
		var pts := PackedVector3Array()
		var read: PackedVector3Array = _read(head, FaceFitData.Reading.PHOTO if yaw == 0.0 else FaceFitData.Reading.ASIDE, yaw < 0.0)
		for p in read:  # a photo taken from [metres]: pixels, y down, MediaPipe's depth (towards the camera negative), half a pixel of noise
			var q: Vector3 = turn * (p - head[1])
			var larger: float = 3000.0 * metres / (metres - q.z)
			pts.append(Vector3(q.x * larger + 500.0 + rng.randfn(0.0, 0.5), -q.y * larger + 400.0 + rng.randfn(0.0, 0.5), -q.z * 3000.0))
		views.append(pts)
	var mean: float = _aligned_error(_landmarks(FaceFit.faceless(look)), head)
	var errors: Array[float] = []
	for count: int in [1, 3]:
		var result: Dictionary = FaceFit.fit(look, views.slice(0, count))
		errors.append(_aligned_error(_landmarks(result["look"]), head))
		gut.p("from %d photos: %.2f mm off (the mean face %.2f mm), taken from %.2f m" % [count, errors[-1] * 1000.0, mean * 1000.0,
				1.0 / maxf(float(result["nears"][0]), 0.01)])
		var expression := 0.0
		for key: String in result["expression"]:
			expression = maxf(expression, float(result["expression"][key]))
		assert_lt(expression, 0.25, "little expression found on a face at rest")
	assert_lt(errors[0], 0.7 * mean, "one photo tells a good part of what sets a face apart")
	assert_lt(errors[1], 0.95 * errors[0], "its sides tell more")


# Was (2026-12-26): each landmark told apart from the others, a brow or a jaw read 2 mm off as a whole was taken for the face's.
func test_the_readers_errors_are_not_taken_for_the_faces_shape() -> void:
	if FaceFit.native() == null:
		fail_test("FaceFitNative.cs must load (rebuild the C#)")
		return
	var look: CharacterAppearance = CharacterAppearance.preset("default_male")
	var head: PackedVector3Array = _landmarks(FaceFit.faceless(look))
	var data: FaceFitData = FaceFitData.load_shared()
	var ways: PackedFloat32Array = data.ways_of(FaceFitData.Reading.PHOTO)
	var read: PackedVector3Array = _read(head)
	var off: float = 0.0
	for i in head.size():  # a photo two deviations off along the widest way its reader errs
		var way := 2.0 * Vector3(ways[i * 3], ways[i * 3 + 1], ways[i * 3 + 2])
		read[i] += way
		off += Vector2(way.x, way.y).length() / head.size()
	var result: Dictionary = FaceFit.fit(look, [_photo(read)] as Array[PackedVector3Array])
	var moved: float = _aligned_error(_landmarks(result["look"]), head)
	gut.p("read %.2f mm off, the face is made %.2f mm off" % [off * 1000.0, moved * 1000.0])
	assert_gt(off, 0.0005, "the reader is half a millimetre off, or more")
	assert_lt(moved, 0.6 * off, "most of it is told for what it is")
	var told: PackedVector3Array = result["read"]
	assert_almost_eq(told[10].y, read[10].y - head[10].y, 0.0006, "and kept, for whoever lays the head on the photo")


## The landmarks of [param look]'s head (m).
func _landmarks(look: CharacterAppearance) -> PackedVector3Array:
	var order: HumanBuilder.Order = HumanBuilder.order_for(look, false)
	var marks: PackedVector3Array = FaceFitData.load_shared().landmarks(HumanBuilder.prepare().morph(order.targets, order.weights))
	for i in marks.size():
		marks[i] *= HumanBuilder.stature_of(order)
	return marks


# Was (2026-12-25, 184 neutral FFHQ photos): the fit lowered the jaw on two shut mouths in three to reach a long face's
# chin, then the look, made without the photo's expression, came out too short.
func test_shut_lips_give_no_lowered_jaw() -> void:
	if FaceFit.native() == null:
		fail_test("FaceFitNative.cs must load (rebuild the C#)")
		return
	var look: CharacterAppearance = CharacterAppearance.preset("default_male")
	var m: Dictionary = FaceFit.model(look)
	var keys: Array = m["keys"]
	var jaw := PackedFloat32Array()
	for key: String in keys:
		jaw.append(0.7 if key == "FACS_aa_02" else 0.0)
	var opened: PackedVector3Array = _head(m["base"], m["deltas"], jaw)
	var long: PackedVector3Array = m["base"]
	var lips: Array = [[14, 13], [87, 82], [178, 81], [88, 80], [317, 312], [402, 311], [318, 310]]  # inside: the lower one's, the upper one's
	for pair: Array in lips:
		assert_gt(long[pair[0]].y - opened[pair[0]].y, 0.01, "landmark %d goes down with the jaw: it is the lower lip's" % pair[0])
		assert_lt(long[pair[1]].y - opened[pair[1]].y, 0.004, "and %d stays: the upper lip's" % pair[1])
	for i in long.size():
		if long[i].y < long[17].y:  # under the lower lip: a chin 5 mm lower
			long[i].y -= 0.005
	var shut: PackedVector3Array = _photo(_read(long))
	var open: PackedVector3Array = _photo(_read(opened))
	for pair: Array in lips:  # and lips that touch
		shut[pair[0]] = shut[pair[1]]
	assert_eq(FaceFit.lips_parted(shut), 0.0, "lips that touch are shut")
	assert_gt(FaceFit.lips_parted(open), 0.03, "and these are parted")
	assert_lt(_lowered(look, shut), 1e-6, "a long lower face with shut lips is no lowered jaw")
	assert_gt(_lowered(look, open), 0.25, "an open mouth is one")


# Was (2026-12-26): told by the bank's smiles, which draw the jaw in and leave the nose, a smiling photo gave a face with a mouth, a nose
# and a jaw too wide.
func test_a_smile_is_not_taken_for_the_faces_shape() -> void:
	if FaceFit.native() == null:
		fail_test("FaceFitNative.cs must load (rebuild the C#)")
		return
	var look: CharacterAppearance = CharacterAppearance.preset("default_female")
	var m: Dictionary = FaceFit.model(look)
	var keys: Array = m["keys"]
	for smile: String in FaceFitData.SMILES:
		assert_has(keys, smile, "%s is fitted" % smile)
	assert_does_not_have(keys, "FACS_Happy", "and the bank's are not")
	var worn: Dictionary = {FaceFit.SMILE: 1.0, "Smile_Teeth": 0.8}
	var weights := PackedFloat32Array()
	for key: String in keys:
		weights.append(float(worn.get(key, 0.0)))
	var rest: PackedVector3Array = m["base"]
	var smiling: PackedVector3Array = _head(rest, m["deltas"], weights)
	var width := func(head: PackedVector3Array, a: int, b: int) -> float: return head[a].distance_to(head[b]) * 1000.0
	var wider: float = width.call(smiling, 61, 291) - width.call(rest, 61, 291)
	gut.p("a smile widens the mouth by %.1f mm, the nose by %.1f, the jaw by %.1f" % [wider,
			width.call(smiling, 129, 358) - width.call(rest, 129, 358), width.call(smiling, 172, 397) - width.call(rest, 172, 397)])
	assert_between(wider, 8.0, 20.0, "a smile widens the mouth")
	assert_gt(width.call(smiling, 129, 358), width.call(rest, 129, 358) + 2.0, "and the nose")
	var points: PackedVector3Array = _photo(_read(smiling))
	var fitted: Dictionary = FaceFit.fit(look, [points] as Array[PackedVector3Array])
	assert_almost_eq(float(fitted["expression"][FaceFit.SMILE]), 1.0, 0.2, "the fit tells the smile")
	var stood: Dictionary = FaceFit.pose_on(fitted["look"], points, fitted["expression"], fitted["nears"][0])
	var still: Dictionary = FaceFit.pose_on(fitted["look"], points, {}, fitted["nears"][0])
	assert_almost_eq(width.call(still["marks"], 61, 291), width.call(rest, 61, 291), 0.2 * wider, "the face under it has its own mouth")
	assert_almost_eq(width.call(still["marks"], 129, 358), width.call(rest, 129, 358), 1.0, "its own nose")
	assert_almost_eq(width.call(still["marks"], 172, 397), width.call(rest, 172, 397), 3.0, "and its own jaw")
	assert_almost_eq(width.call(stood["marks"], 61, 291), width.call(smiling, 61, 291), 2.0, "and smiles as the photo where it is laid on it")


# Was (2026-12-26): the character of an unusual face came out past the creator's budget, shown with all its sliders shrunk, and none of them
# could be raised in the creator.
func test_a_face_far_from_the_usual_leaves_the_creator_room() -> void:
	if not FaceFromPhoto.available():
		fail_test("FaceFromPhoto needs the C# detector and solver (rebuild the C#)")
		return
	var look: CharacterAppearance = CharacterAppearance.preset("default_male")
	var m: Dictionary = FaceFit.model(look)
	var far: CharacterAppearance = look.duplicate_appearance()
	var weights := PackedFloat32Array()
	for key: String in m["keys"]:
		weights.append(-0.95 * CharacterAppearance.slider_range(key) if FaceFit.REST_KEYS.has(key) else 0.0)
		if weights[-1] != 0.0:
			far.modifiers[CharacterAppearance.modifier_id(key)] = -0.95
	assert_gt(CreatorLimits.load_of(far), CreatorLimits.budget(), "a face the creator would not let anybody make")
	var points: PackedVector3Array = _photo(_head(m["base"], m["deltas"], weights))
	var made: CharacterAppearance = FaceFromPhoto.shape_of(look, points)["look"]
	gut.p("loads the face by %.3f of the %.3f it may, asked for %.3f" % [CreatorLimits.load_of(made), CreatorLimits.budget(),
			CreatorLimits.load_of(far)])
	assert_between(CreatorLimits.load_of(made) / CreatorLimits.budget(), 0.5, 0.92, "it is taken far, and leaves the player some room")
	var nose: int = CharacterAppearance.modifier_id("Nose_NoseHeight")
	assert_gt(CreatorLimits.max_move(made, nose, 1.0), float(made.modifiers.get(nose, 0.0)) + 0.1, "the nose can be made longer")


## How far the fit of [param points] lowers the jaw, its three expressions together.
func _lowered(look: CharacterAppearance, points: PackedVector3Array) -> float:
	var weights: Dictionary = FaceFit.fit(look, [points] as Array[PackedVector3Array])["weights"]
	var out := 0.0
	for key: String in FaceFit.JAW_DROPS:
		assert_true(weights.has(key), "%s is in the bank" % key)
		out += float(weights.get(key, 0.0))
	return out


## A head's landmarks (m) as a front photo's: pixels, y down, MediaPipe's depth (towards the camera negative).
func _photo(head: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for p in head:
		out.append(Vector3(p.x * 3000.0 + 500.0, 5500.0 - p.y * 3000.0, -p.z * 3000.0))
	return out


func _head(base: PackedVector3Array, deltas: PackedFloat32Array, weights: PackedFloat32Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	var n: int = base.size()
	for i in n:
		var p: Vector3 = base[i]
		for j in weights.size():
			if weights[j] != 0.0:
				var at: int = (j * n + i) * 3
				p += Vector3(deltas[at], deltas[at + 1], deltas[at + 2]) * weights[j]
		out.append(p)
	return out


## Mean distance (m) between two sets of landmarks once [param a] is scaled and shifted onto [param b] (a photo
## does not tell a head's size).
func _aligned_error(a: PackedVector3Array, b: PackedVector3Array) -> float:
	var weights: PackedFloat32Array = FaceFit.landmark_weights()
	var ma := Vector3.ZERO
	var mb := Vector3.ZERO
	var n := 0.0
	for i in a.size():
		if weights[i] > 0.0:
			ma += a[i]
			mb += b[i]
			n += 1.0
	ma /= n
	mb /= n
	var num := 0.0
	var den := 0.0
	for i in a.size():
		if weights[i] > 0.0:
			num += (a[i] - ma).dot(b[i] - mb)
			den += (a[i] - ma).length_squared()
	var s: float = num / den
	var total := 0.0
	for i in a.size():
		if weights[i] > 0.0:
			total += ((a[i] - ma) * s - (b[i] - mb)).length()
	return total / n


func test_a_profile_photo_reads_the_bridge() -> void:
	if not FaceFromPhoto.available():
		fail_test("the profile's fit needs the C# detector and solver (rebuild the C#)")
		return
	# Our renders of the default man side-on, his bridge's hump at +0.8 and -0.8 (test/data/face/profile_hump_*.jpg):
	# read from the photo, over the same man with a straight bridge, each hump comes back on its side and most of
	# the two's difference with it (the bridge's two keys share some of a profile: the curve takes the rest).
	var base: CharacterAppearance = CharacterAppearance.preset("default_male")
	var humps: Dictionary = {}
	for case: Array in [["up", 1.0], ["down", -1.0]]:
		var image: Image = (load("res://test/data/face/profile_hump_%s.jpg" % case[0]) as Texture2D).get_image()
		var read: Dictionary = FaceFromPhoto.read(image, FacePhotoCheck.Role.PROFILE)
		assert_eq(read["problems"], [], "the %s photo passes as a profile" % case[0])
		var fit: Dictionary = FaceFit.fit_profile(base, read.get("profile", {}))
		assert_false(fit.is_empty(), "the profile is fitted")
		if fit.is_empty():
			return
		var hump: float = float(fit["weights"]["Nose_Dorsum_Hump"])
		humps[case[0]] = hump
		gut.p("%s: %s, laid to %.2f mm, %.0f degrees off" % [case[0], fit["weights"], fit["score"], fit["view"]])
		assert_gt(hump * float(case[1]), 0.1, "the hump read back on its side (%s: %.2f, rendered at %.1f)" % [case[0], hump, 0.8 * case[1]])
		assert_lt(float(fit["score"]), 3.0, "the photo's outline laid on ours (mm)")
	assert_gt(float(humps["up"]) - float(humps["down"]), 0.8, "most of the humps' difference (1.6) read back")
	# A front photo is no profile.
	var front: Image = (load("res://test/data/face/beard_none.jpg") as Texture2D).get_image()
	var problems: Array = FaceFromPhoto.read(front, FacePhotoCheck.Role.PROFILE)["problems"]
	assert_has(problems, FacePhotoCheck.Problem.NO_PROFILE, "a front photo is refused as a profile")
