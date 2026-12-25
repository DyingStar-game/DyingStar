extends GutTest

## A character from photos, in the game: MediaPipe's models run with ONNX Runtime (FaceDetectNative.cs) and the
## face's shape fitted to the landmarks (FaceFit, FaceFitNative.cs).

const FACE := "res://test/data/face/npc_face.png"
const FACE_LANDMARKS := "res://test/data/face/npc_face_landmarks.json"


func test_the_landmark_correspondences_are_packed() -> void:
	var data: FaceFitData = FaceFitData.load_shared()
	assert_not_null(data, "face_fit.res (tools/character/face_survey/pack_face_fit.tscn)")
	assert_eq(data.vertices.size(), FaceFitData.LANDMARKS * 3)
	assert_gt(data.valid.count(1), 470, "nearly every landmark lies on our head")
	var weights: PackedFloat32Array = FaceFit.landmark_weights()
	assert_eq(weights.size(), FaceFitData.LANDMARKS)
	for sure: int in [159, 145, 0, 17]:  # the lids' and the lips' middles, always seen at the same place
		for loose: int in [152, 172, 234, 10]:  # the chin, the jaw, the cheek's edge, the forehead's top
			assert_gt(weights[sure], 2.0 * weights[loose], "landmark %d counts more than %d" % [sure, loose])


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
	var smiling: Array[FacePhotoCheck.Problem] = FacePhotoCheck.problems(measures, FacePhotoCheck.Role.FRONT, {"FACS_Happy": 0.6})
	assert_eq(smiling, [FacePhotoCheck.Problem.NOT_NEUTRAL] as Array[FacePhotoCheck.Problem], "a smile on the front photo")
	for problem: int in FacePhotoCheck.Problem.values():
		assert_true(FacePhotoCheck.TEXT.has(problem), "every problem has its text")


func test_a_photos_colours_are_read_back_on_the_creators_scales() -> void:
	for tone in [0.0, 0.2, 0.5, 0.9]:
		var back: float = PhotoAppearance.tone_for_ita(PhotoAppearance.ita(PhotoAppearance.lab_of(PhotoAppearance.skin_albedo(tone))))
		assert_almost_eq(back, tone, 0.011, "the skin tone back from its albedo's ITA")
	for k in CharacterAppearance.EYE_TINTS.size():
		var tint: Color = CharacterAppearance.EYE_TINTS[k].srgb_to_linear()
		var ratio := Vector3(tint.r, tint.g, tint.b) / PhotoAppearance.EYE_WHITE
		var mean: float = (log(ratio.x) + log(ratio.y) + log(ratio.z)) / 3.0
		# A photo dulls an iris' hue: take its log colour's spread down as estimate() takes it up.
		var dulled := Vector3(exp(mean + (log(ratio.x) - mean) / PhotoAppearance.EYE_CHROMA),
				exp(mean + (log(ratio.y) - mean) / PhotoAppearance.EYE_CHROMA), exp(mean + (log(ratio.z) - mean) / PhotoAppearance.EYE_CHROMA))
		assert_eq(PhotoAppearance.eye_colour_for(dulled), k, "eye colour %d found again" % k)
	# An iris' family first: each family's mean is told as that family (iris over a white of 1, its green/blue given).
	for f in PhotoAppearance.EYE_FAMILY_MEANS.size():
		var m: Vector3 = PhotoAppearance.EYE_FAMILY_MEANS[f]
		var light: float = exp(m.x) * 3.0
		# A ratio of that lightness and red/blue whose green sits so that the iris' own green/blue is m.z.
		var b: float = light / (exp(m.y) + exp(m.z) + 1.0)
		var iris := Vector3(b * exp(m.y), b * exp(m.z), b)
		assert_eq(PhotoAppearance.eye_family(iris, Vector3.ONE), f, "family %d told from its mean" % f)
	# A dark eye in a shaded socket: its near-black iris has the noise's hue, the white beside it the lid's.
	assert_eq(PhotoAppearance.eye_family(Vector3(0.004, 0.005, 0.008), Vector3(0.2, 0.15, 0.1)), 0, "an iris too dark for a hue is brown")
	var brown_iris := Vector3(0.04, 0.022, 0.014)
	assert_eq(PhotoAppearance.eye_family(brown_iris, Vector3(0.9, 0.5, 0.2)), 0, "a brown iris beside a yellowed white stays brown")
	assert_eq(PhotoAppearance.eye_family(brown_iris * Vector3(1.6, 1.0, 0.7), Vector3(0.8, 0.5, 0.35)), 0, "and under a warm light")
	assert_eq(PhotoAppearance.eye_family(Vector3(0.06, 0.07, 0.075) * Vector3(1.6, 1.0, 0.7), Vector3(0.8, 0.5, 0.35)), 2,
			"where a blue one stays blue")
	var look := CharacterAppearance.new()
	for pigments in [Vector2(0.1, 0.0), Vector2(0.5, 1.0), Vector2(0.9, 0.1)]:
		look.hair_eumelanin = pigments.x
		look.hair_pheomelanin = pigments.y
		var c: Color = look.hair_colour().srgb_to_linear()
		var lab: Vector3 = PhotoAppearance.lab_of(Vector3(c.r, c.g, c.b))
		# As a photo shows it: saturated like a render.
		var seen: Vector3 = _linear_of_lab(Vector3(lab.x, lab.y * PhotoAppearance.HAIR_SATURATION, lab.z * PhotoAppearance.HAIR_SATURATION))
		var found: Dictionary = PhotoAppearance.hair_pigments(seen)
		assert_almost_eq(float(found["hair_eumelanin"]), pigments.x, 0.06, "eumelanin %.1f found again" % pigments.x)
		assert_almost_eq(float(found["hair_pheomelanin"]), pigments.y, 0.12, "pheomelanin %.1f found again" % pigments.y)
	var script: Script = NativeScript.load_usable("res://scenes/_universe/characters/human/native/FaceDetectNative.cs", ["Detect"])
	if script == null:
		fail_test("FaceDetectNative.cs must load (rebuild the C#)")
		return
	var detector: Object = script.new()
	detector.call("Load", "res://assets/_universe/characters/human/face_models")
	var image: Image = load(FACE).get_image()
	var estimate: Dictionary = PhotoAppearance.estimate(PhotoAppearance.measure(image, detector.call("Detect", image, true)))
	gut.p("estimate on our render: %s" % estimate)
	for key in ["skin_tone", "skin_warmth", "redness", "eye_colour", "hair_eumelanin", "hair_pheomelanin"]:
		assert_true(estimate.has(key), "the render tells " + key)
	var seen: Dictionary = PhotoAppearance.measure(image, detector.call("Detect", image, true))
	assert_between(float(seen.get("hair_thin", -1.0)), 0.0, 1.0, "and how much of its hair's mask is hair")
	assert_true(seen.get("lips", Vector3.ZERO) != Vector3.ZERO, "and its lips' colour")
	assert_lt(float(estimate["skin_tone"]), 0.45, "our fair render is told a light skin")


# Was (2026-12-13, 184 FFHQ photos remade): the tone came from the cheeks' lightness, the camera's exposure as much as
# the skin: 16 of 31 African-origin faces came out light-skinned, underexposed East Asian ones brown.
func test_the_skin_tone_does_not_follow_the_photos_exposure() -> void:
	var white := Vector3(0.6, 0.58, 0.55)
	var fair := {"skin": Vector3(0.45, 0.25, 0.19), "sclera": white, "lips": Vector3(0.36, 0.11, 0.1)}
	var dark := {"skin": Vector3(0.16, 0.075, 0.045), "sclera": white, "lips": Vector3(0.15, 0.065, 0.05)}
	for gain in [0.4, 1.0, 1.6]:
		var fair_shot: Dictionary = {}
		var dark_shot: Dictionary = {}
		for key: String in fair:
			fair_shot[key] = (fair[key] as Vector3) * gain
			dark_shot[key] = (dark[key] as Vector3) * gain
		assert_lt(PhotoAppearance.skin_tone_for(fair_shot), 0.35, "a fair skin exposed %.1f times is fair" % gain)
		assert_gt(PhotoAppearance.skin_tone_for(dark_shot), 0.6, "a dark skin exposed %.1f times is dark" % gain)
	# The origins chosen tell where the photo does not.
	var unsure := {"skin": Vector3(0.2, 0.1, 0.07), "sclera": Vector3(0.24, 0.22, 0.2), "lips": Vector3(0.19, 0.07, 0.06)}
	assert_between(PhotoAppearance.dark_skin(unsure["skin"], unsure["sclera"], unsure["lips"]), 0.3, 0.7, "a photo that tells neither")
	assert_gt(PhotoAppearance.skin_tone_for(unsure, 0.85), 0.6, "leaves the tone of a dark-skinned origin")
	assert_lt(PhotoAppearance.skin_tone_for(unsure, 0.12), 0.3, "and of a fair one")
	assert_gt(PhotoAppearance.skin_tone_for(dark, 0.12), 0.6, "a photo that is sure is believed over the origin")
	assert_almost_eq(PhotoAppearance.skin_tone_for({"skin": fair["skin"]}, 0.3), 0.3, 1e-6, "no eyes, no lips read: the origin's")
	# Was (2026-12-14): every dark skin came out at the one tone, a brown skin like the darkest.
	var brown := {"skin": Vector3(0.2, 0.1, 0.065), "sclera": white, "lips": Vector3(0.2, 0.075, 0.07)}
	var brown_tone: float = PhotoAppearance.skin_tone_for(brown)
	assert_gt(brown_tone, 0.6, "a brown skin is a dark one")
	assert_gt(PhotoAppearance.skin_tone_for(dark), brown_tone + 0.05, "and a darker one, with lips no redder than it, darker")
	assert_lte(PhotoAppearance.skin_tone_for(dark), PhotoAppearance.DARK_TONE_MAX, "not past the darkest the photos showed")
	# A dark skin's eyes are brown, whatever a shaded iris shows.
	var blue := {"iris": Vector3(0.06, 0.07, 0.075), "sclera": white}
	assert_gt(int(PhotoAppearance.estimate(blue)["eye_colour"]), 3, "a blue iris is a blue eye")
	blue.merge(dark)
	assert_lt(int(PhotoAppearance.estimate(blue)["eye_colour"]), 2, "but a brown one on a dark skin")
	# And its hair dark: cropped black hair shows as much scalp as hair.
	var cropped := {"hair": Vector3(0.09, 0.06, 0.045), "hair_thin": 1.0}
	assert_lt(float(PhotoAppearance.estimate(cropped)["hair_eumelanin"]), 0.8, "hair of the scalp's colour reads brown")
	cropped.merge(dark)
	var on_dark: Dictionary = PhotoAppearance.estimate(cropped)
	assert_gte(float(on_dark["hair_eumelanin"]), PhotoAppearance.DARK_SKIN_HAIR.x, "on a dark skin it is dark hair")
	assert_lte(float(on_dark["hair_pheomelanin"]), PhotoAppearance.DARK_SKIN_HAIR.y, "and not red")


## A linear RGB colour of a Lab one (D65): lab_of's inverse.
func _linear_of_lab(lab: Vector3) -> Vector3:
	var fy: float = (lab.x + 16.0) / 116.0
	var fx: float = fy + lab.y / 500.0
	var fz: float = fy - lab.z / 200.0
	var inv := func(f: float) -> float: return f * f * f if f > 0.2069 else (f - 16.0 / 116.0) / 7.787
	var x: float = inv.call(fx) * 0.9505
	var y: float = inv.call(fy)
	var z: float = inv.call(fz) * 1.089
	return Vector3(3.2406 * x - 1.5372 * y - 0.4986 * z, -0.9689 * x + 1.8758 * y + 0.0415 * z, 0.0557 * x - 0.2040 * y + 1.0570 * z)


# Was (2026-12-13, 184 FFHQ photos remade): golden blond hair matched with red for its chroma alone, and with grey past
# 35 years (pheomelanin 1.0, grey 0.45 for a blond woman of 38); a short cut's scalp showing through read auburn.
func test_hair_is_red_or_grey_only_where_it_shows() -> void:
	var lab_colour := func(lightness: float, chroma: float, hue: float) -> Vector3:
		return _linear_of_lab(Vector3(lightness, chroma * cos(deg_to_rad(hue)), chroma * sin(deg_to_rad(hue))))
	var blond: Dictionary = PhotoAppearance.hair_pigments(lab_colour.call(52.0, 22.0, 77.0), 1.0)
	assert_lte(float(blond["hair_pheomelanin"]), PhotoAppearance.GOLDEN_RED + 0.001, "golden blond is not red: golden at most")
	# Golden as drawn: the creator's studio shows hair HAIR_SATURATION times its pigments' chroma (1.57 since 2026-12-14,
	# and pheomelanin 0.075 here; 1.27 and 0.15 before).
	var drawn := CharacterAppearance.new()
	drawn.hair_eumelanin = blond["hair_eumelanin"]
	drawn.hair_pheomelanin = blond["hair_pheomelanin"]
	var blond_made: Color = drawn.hair_colour().srgb_to_linear()
	var blond_lab: Vector3 = PhotoAppearance.lab_of(Vector3(blond_made.r, blond_made.g, blond_made.b))
	assert_gt(float(blond["hair_pheomelanin"]), 0.04, "but it is golden, not ash")
	var blond_chroma: float = Vector2(blond_lab.y, blond_lab.z).length() * PhotoAppearance.HAIR_SATURATION
	assert_gt(blond_chroma, 22.0 - 3.0, "nearly as vivid as the photo's, drawn")
	assert_almost_eq(float(blond["hair_grey"]), 0.0, 0.01, "nor grey, whatever the age: it has its colour")
	assert_lt(float(blond["hair_eumelanin"]), 0.4, "it is blond")
	var pale: Vector3 = lab_colour.call(62.0, 4.0, 60.0)
	assert_gt(float(PhotoAppearance.hair_pigments(pale, 1.0)["hair_grey"]), 0.4, "pale hair with no colour left is grey")
	assert_almost_eq(float(PhotoAppearance.hair_pigments(pale, 0.0)["hair_grey"]), 0.0, 0.01, "but on nobody too young for it")
	assert_lte(float(PhotoAppearance.hair_pigments(pale, 0.25)["hair_grey"]), 0.25, "and no more than the age allows")
	var years := func(age: float) -> float:
		return float(PhotoAppearance.estimate({"hair": pale}, age)["hair_grey"])
	assert_almost_eq(years.call(PhotoAppearance.GREY_YEARS.x), 0.0, 0.01, "the age grey hair starts from: none yet")
	assert_gt(years.call(PhotoAppearance.GREY_YEARS.y), 0.4, "the age it may be all grey")
	assert_lt(years.call(40.0), years.call(PhotoAppearance.GREY_YEARS.y), "and less in between")
	var copper: Vector3 = lab_colour.call(40.0, 34.0, 55.0)
	assert_gt(float(PhotoAppearance.hair_pigments(copper)["hair_pheomelanin"]), 0.6, "copper hair is red")
	# A short cut on fair skin: the scalp's hue, half its chroma.
	var scalp: Vector3 = lab_colour.call(40.0, 20.0, 47.0)
	assert_gt(float(PhotoAppearance.hair_pigments(scalp, 0.0, 0.0)["hair_pheomelanin"]), 0.15, "thick hair of that colour is auburn")
	assert_almost_eq(float(PhotoAppearance.hair_pigments(scalp, 0.0, 1.0)["hair_pheomelanin"]), 0.0, 0.01,
			"a short cut's is the scalp showing through")
	assert_gt(float(PhotoAppearance.hair_pigments(copper, 0.0, 1.0)["hair_pheomelanin"]), 0.6, "a red-haired short cut stays red")
	# Was (2026-12-14): a golden dark blond, a colour our pigments do not have, was given the red that has its chroma
	# and came out copper (pheomelanin 0.5, the hue 14 degrees redder than the photo's).
	var dark_blond: Dictionary = PhotoAppearance.hair_pigments(lab_colour.call(28.0, 20.0, 65.0))
	assert_lt(float(dark_blond["hair_pheomelanin"]), 0.25, "golden dark blond hair is not copper")
	assert_between(float(dark_blond["hair_eumelanin"]), 0.35, 0.6, "it is as dark as it shows")
	# The values tried reach the most a pigment may be, and never pass it.
	assert_eq(PhotoAppearance._range(0.5, 0.5, 0.1, 0.0), [0.0] as Array[float], "a pigment that may not show is not tried")
	var tried: Array[float] = PhotoAppearance._range(0.5, 0.5, 0.1, 0.37)
	assert_almost_eq(tried[-1], 0.37, 1e-6, "the cap itself is tried")
	assert_lt(tried[-2], 0.37, "nothing past it")


# Was (2026-12-13, a high-key studio portrait remade): the hair's colour was matched as the photo shows it, the
# cheeks at 0.57 where our skin of that tone is 0.21: dark blond hair came out a pale copper blond.
func test_the_hairs_colour_does_not_follow_the_photos_exposure() -> void:
	for tone in [0.1, 0.5, 0.9]:
		var albedo: Vector3 = PhotoAppearance.skin_albedo(tone)
		assert_almost_eq(PhotoAppearance.exposure(albedo, tone), 1.0, 1e-4, "cheeks at our albedo: the photo's light is ours")
		assert_almost_eq(PhotoAppearance.exposure(albedo * 2.0, tone), 0.5, 1e-4, "twice as bright: halved")
		assert_almost_eq(PhotoAppearance.exposure(albedo * 100.0, tone), PhotoAppearance.EXPOSURE_RANGE.x, 1e-4, "no further than the range")
		assert_almost_eq(PhotoAppearance.exposure(albedo * 0.01, tone), PhotoAppearance.EXPOSURE_RANGE.y, 1e-4, "either way")
	var hair := Vector3(0.07, 0.045, 0.025)
	var fair := {"skin": Vector3(0.45, 0.25, 0.19), "sclera": Vector3(0.6, 0.58, 0.55), "lips": Vector3(0.36, 0.11, 0.1), "hair": hair}
	var read := func(gain: float) -> Dictionary:
		var shot: Dictionary = {}
		for key: String in fair:
			shot[key] = (fair[key] as Vector3) * gain
		return PhotoAppearance.estimate(shot)
	var even: Dictionary = read.call(1.0)
	var as_shown: float = float(PhotoAppearance.hair_pigments(hair * 2.0)["hair_eumelanin"])
	assert_gt(absf(as_shown - float(PhotoAppearance.hair_pigments(hair)["hair_eumelanin"])), 0.1,
			"the same hair shown twice as bright is other hair, read as it comes")
	for gain in [0.5, 2.0]:
		var shot: Dictionary = read.call(gain)
		assert_almost_eq(float(shot["hair_eumelanin"]), float(even["hair_eumelanin"]), 0.03, "exposed %.1f times: as dark" % gain)
		assert_almost_eq(float(shot["hair_pheomelanin"]), float(even["hair_pheomelanin"]), 0.03, "and as red")
	assert_true(PhotoAppearance.estimate({"hair": hair}).has("hair_eumelanin"), "no skin read: the hair as it comes")


# Was (2026-12-13, a portrait whose face is 88 px high): an iris 3 px in radius was read on the photo's own pixels,
# each part pupil, rim or lid: light blue eyes came out brown.
func test_a_small_eye_is_read_enlarged() -> void:
	var white := Vector3(0.6, 0.58, 0.55)
	var blue := Vector3(0.09, 0.11, 0.13)
	assert_eq(PhotoAppearance.eye_family(blue, white), 2, "the iris painted is a light one")
	for radius: float in [12.0, 4.0, 2.6]:
		var eye: Dictionary = _painted_eye(radius, blue, white)
		var sclera: Array[Vector3] = []
		var iris: Array[Vector3] = []
		PhotoAppearance._eye(eye["image"], eye["points"], eye["eye"], sclera, iris)
		assert_gt(iris.size(), 20, "an iris %.1f px in radius gives enough pixels" % radius)
		var seen: Vector3 = PhotoAppearance._band_mean(iris, 0.1, 0.7)
		gut.p("iris %.1f px: %d pixels, %s over %s" % [radius, iris.size(), seen, PhotoAppearance._band_mean(sclera, 0.8, 0.98)])
		assert_eq(PhotoAppearance.eye_family(seen, PhotoAppearance._band_mean(sclera, 0.8, 0.98)), 2,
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


func test_a_look_is_made_from_a_photo() -> void:
	if not FaceFromPhoto.available():
		fail_test("FaceFromPhoto needs the C# detector and solver (rebuild the C#)")
		return
	var base: CharacterAppearance = CharacterAppearance.preset("default_female")
	base.macros["age"] = HumanMacros.age_of(62.0)  # the skin left a young woman's: the look made must not keep it
	var heavy: int = CharacterAppearance.modifier_id("BodyType_Fat")
	var jaw: int = CharacterAppearance.modifier_id("Chin_ChinCleft")
	base.modifiers[heavy] = 0.5  # the body chosen: kept
	base.modifiers[jaw] = 1.0  # a face slider the photo does not set: the face is the photo's, not the base's
	base.scars = 0.6  # nor its marks
	base.vessels = 0.6
	var photos: Array[Image] = [load(FACE).get_image()]
	var t0: int = Time.get_ticks_msec()
	var result: Dictionary = FaceFromPhoto.make(base, photos)
	gut.p("made in %d ms, problems %s" % [Time.get_ticks_msec() - t0, result["problems"]])
	var made: CharacterAppearance = result["look"]
	assert_true(made != null, "a look from a front photo")
	if made == null:
		return
	assert_false(made.modifiers.is_empty(), "the face's sliders fitted")
	assert_eq(made.macros["gender"], base.macros["gender"], "the body chosen is kept")
	assert_almost_eq(float(made.modifiers.get(heavy, 0.0)), 0.5, 0.01, "its sliders too: a heavy character stays heavy")
	assert_almost_eq(float(made.modifiers.get(jaw, 0.0)), 0.0, 0.01, "the base's face sliders are not")
	assert_lt(base.wrinkles, 0.3, "the base's skin is a young face's")
	for flaw: StringName in CharacterAppearance.SKIN_FLAWS:
		assert_eq(made.get(flaw), 0.0, "no %s the photo does not tell of" % flaw)
	var detection: Dictionary = FaceFromPhoto.detector().call("Detect", photos[0], false)
	var brows: Dictionary = PhotoBrows.look_for(PhotoBrows.measure(photos[0], detection), true, made.hair_eumelanin)
	assert_eq(made.eyebrows, brows["style"], "the eyebrows are the photo's")
	assert_eq(made.brow_shade, brows["shade"], "and their shade")
	assert_eq(made.lip_colour, PhotoAppearance.lip_colour_for(PhotoAppearance.measure(photos[0],
			FaceFromPhoto.detector().call("Detect", photos[0], true))), "the lips' colour too")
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
	assert_almost_eq(made.wrinkles, CharacterAppearance.wrinkles_at(62.0), 0.02, "the skin's lines are those of the chosen age")
	assert_almost_eq(made.eye_bags, CharacterAppearance.eye_bags_at(62.0), 0.02, "and the shadows under the eyes")
	assert_eq(CharacterAppearance.decode(made.encode()).encode(), made.encode(), "a canonical look")
	var nothing: Dictionary = FaceFromPhoto.make(base, [Image.create(64, 64, false, Image.FORMAT_RGB8)] as Array[Image])
	assert_true(nothing["look"] == null, "no look without a face")


# Was (2026-12-13, 184 FFHQ photos remade): a face made from a photo showed eyes narrower and less open than its
# photo's, a wider mouth and a thicker lower lip, the fit's corners being where the photo's are and not what shows.
func test_what_our_renders_show_against_photos_is_taken_off() -> void:
	var look: CharacterAppearance = CharacterAppearance.preset("default_female")
	var eyes: int = CharacterAppearance.modifier_id("Eye_Size")
	var mouth: int = CharacterAppearance.modifier_id("Mouth_Lips_Length")
	for key: String in FaceFromPhoto.RENDER_LEAN:
		var id: int = CharacterAppearance.modifier_id(key)
		assert_ne(id, -1, "%s is a slider of the creator" % key)
		look.modifiers[id] = 0.3
		assert_false(look.body_modifiers().has(id), "%s is not kept from the base: it would grow from photo to photo" % key)
	look.modifiers[eyes] = 0.1
	look.modifiers[mouth] = -0.95
	var made: CharacterAppearance = FaceFromPhoto.without_render_lean(look)
	# A look's sliders are stored in steps of 1 / 127.
	assert_almost_eq(float(made.modifiers[eyes]), 0.1 + float(FaceFromPhoto.RENDER_LEAN["Eye_Size"]), 0.005, "the eyes larger by it")
	assert_almost_eq(float(made.modifiers[mouth]), -1.0, 1e-5, "a slider stays within its reach")
	assert_almost_eq(float(look.modifiers[eyes]), 0.1, 0.005, "the look given is left as it was")
	assert_eq(CharacterAppearance.decode(made.encode()).encode(), made.encode(), "a canonical look")


## A face of class 3 on a mask of [param size] px: an ellipse [param half] wide and high about the middle, the eyes'
## corners 100 px apart above it, the landmarks' oval on its edge; [param beside]: the class around it.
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
	points[PhotoOutline.HEIGHTS[0]] = Vector3(centre.x, centre.y, 0.0)
	points[PhotoOutline.HEIGHTS[1]] = Vector3(centre.x, centre.y + 20.0, 0.0)
	for i in FaceFit.FACE_OVAL.size():
		var angle: float = TAU * i / FaceFit.FACE_OVAL.size()
		points[FaceFit.FACE_OVAL[i]] = Vector3(centre.x + cos(angle) * half.x * oval_scale, centre.y + sin(angle) * half.y * oval_scale, 0.0)
	return {"found": true, "points": points, "mask": mask}


func test_a_faces_width_is_read_on_its_outline() -> void:
	# An ellipse 80 px wide a side at the mouth: 1.6 of the 100 px between the eyes' corners.
	var free: Dictionary = PhotoOutline.measure(_outline_detection(320, Vector2(80.0, 110.0)))
	assert_almost_eq(float(free["widths"][0]), 1.6, 0.03, "the width at the mouth, in distances between the eyes' corners")
	assert_lt(float(free["widths"][1]), float(free["widths"][0]), "narrower at the lower lip, down the ellipse")
	assert_eq(free["floor"], [false, false], "the background beside it: the face's true edge")
	var wide: Dictionary = PhotoOutline.measure(_outline_detection(320, Vector2(95.0, 110.0)))
	assert_almost_eq(float(wide["widths"][0]), 1.9, 0.03, "a fuller face reads wider")
	var haired: Dictionary = PhotoOutline.measure(_outline_detection(320, Vector2(80.0, 110.0), PhotoHair.CLASS_HAIR))
	assert_eq(haired["floor"], [false, false], "hair hanging beside it: the face's edge as well")
	var collared: Dictionary = PhotoOutline.measure(_outline_detection(320, Vector2(80.0, 110.0), 4))
	assert_eq(collared["floor"], [true, true], "cloth beside it: the face is at least that wide")
	var hidden: Dictionary = PhotoOutline.measure(_outline_detection(320, Vector2(80.0, 110.0), 0, 1.25))
	assert_eq(hidden["floor"], [true, true], "an edge well inside the landmarks' oval: a covered cheek")
	var other: Dictionary = PhotoOutline.measure(_outline_detection(320, Vector2(80.0, 110.0), 0, 0.7))
	assert_eq(float(other["widths"][0]), -1.0, "an edge far outside the oval is not the face's")
	# A turned face: the mouth off the outline's middle. Past MAX_LEAN nothing is read.
	var turned: Dictionary = _outline_detection(320, Vector2(80.0, 110.0))
	var moved: PackedVector3Array = turned["points"]
	for mark: int in PhotoOutline.HEIGHTS:
		moved[mark] += Vector3(16.0, 0.0, 0.0)
	turned["points"] = moved
	var seen: Dictionary = PhotoOutline.measure(turned)
	assert_between(float(seen["widths"][0]), 1.5, float(free["widths"][0]) - 0.005,
			"a slightly turned face: its outline over eyes that look nearer each other, a little narrower")
	for mark: int in PhotoOutline.HEIGHTS:
		moved[mark] += Vector3(30.0, 0.0, 0.0)
	turned["points"] = moved
	assert_eq(float(PhotoOutline.measure(turned)["widths"][0]), -1.0, "too turned to tell a width")
	assert_true(PhotoOutline.measure({"found": true, "points": turned["points"]}).is_empty(), "no mask, no width")
	# What is asked of our head: the photo's width less the mask's own, nothing where a covered face is no wider.
	var ours := PackedFloat32Array([1.5, 1.4])
	var gap: PackedFloat32Array = PhotoOutline.gaps({"widths": PackedFloat32Array([1.7, -1.0]), "floor": [false, false]}, ours)
	assert_almost_eq(gap[0], 0.2 - PhotoOutline.MASK_OVER_MESH[0], 0.001, "wider by the gap")
	assert_true(is_nan(gap[1]), "a height not read is left free")
	assert_true(PhotoOutline.gaps({"widths": PackedFloat32Array([1.3, 1.2]), "floor": [true, true]}, ours).is_empty(),
			"a covered face no wider than ours tells nothing")
	assert_lt(PhotoOutline.gaps({"widths": PackedFloat32Array([1.3, 1.2]), "floor": [false, false]}, ours)[0], 0.0,
			"a free one that is narrower does")
	assert_almost_eq(PhotoOutline.gaps({"widths": PackedFloat32Array([2.6, 1.4]), "floor": [false, false]}, ours)[0], PhotoOutline.MAX_GAP,
			0.001, "a gap is bounded")


func test_the_outlines_gap_is_closed_by_the_keys_cheapest_move() -> void:
	# Two keys widen both heights alike, the second at four times the cost; a third only moves landmarks.
	var moves: Array[PackedFloat32Array] = [PackedFloat32Array([0.1, 0.1]), PackedFloat32Array([0.1, 0.1]), PackedFloat32Array([0.0, 0.0])]
	var costs := PackedFloat32Array([1.0, 4.0, 1.0])
	var steps: PackedFloat32Array = PhotoOutline.solve(moves, costs, PackedFloat32Array([0.2, 0.2]))
	assert_almost_eq(steps[0], 4.0 * steps[1], 0.001, "the cheaper key moves the more")
	assert_eq(steps[2], 0.0, "a key that moves no width stays")
	var reached: float = 0.1 * steps[0] + 0.1 * steps[1]
	assert_between(reached, 0.14, 0.2, "most of a gap both heights share is closed")
	var torn: PackedFloat32Array = PhotoOutline.solve(moves, costs, PackedFloat32Array([0.2, -0.2]))
	assert_almost_eq(torn[0], 0.0, 0.001, "a gap the heights disagree on moves keys that cannot tell them apart nowhere")
	var one: PackedFloat32Array = PhotoOutline.solve(moves, costs, PackedFloat32Array([NAN, 0.2]))
	assert_between(0.1 * one[0] + 0.1 * one[1], 0.14, 0.2, "one height read alone is followed")
	# On a real head: a photo 0.15 wider than it at both heights widens it there, and hardly moves its features.
	if FaceFitData.load_shared() == null:
		pending("the landmark correspondences are not packed")
		return
	var look: CharacterAppearance = CharacterAppearance.preset("default_female")
	var before: PackedFloat32Array = _outline_widths(look)
	assert_between(before[0], 1.2, 1.8, "our head's width at the mouth")
	var seen: Dictionary = {"widths": PackedFloat32Array([before[0] + 0.15 + PhotoOutline.MASK_OVER_MESH[0],
			before[1] + 0.15 + PhotoOutline.MASK_OVER_MESH[1]]), "floor": [false, false]}
	var fuller: CharacterAppearance = PhotoOutline.fit(look, seen)
	var after: PackedFloat32Array = _outline_widths(fuller)
	assert_between(after[0] - before[0], 0.08, 0.17, "the mouth's height widened by most of the gap")
	assert_between(after[1] - before[1], 0.08, 0.17, "and the lower lip's")
	assert_eq(fuller.body_modifiers(), look.body_modifiers(), "the body's sliders are not what widens a face")
	assert_eq(CharacterAppearance.decode(fuller.encode()).encode(), fuller.encode(), "a canonical look")
	seen["floor"] = [true, true]
	seen["widths"] = PackedFloat32Array([before[0] - 0.2, before[1] - 0.2])
	assert_eq(PhotoOutline.fit(look, seen).encode(), look.encode(), "a covered face that reads narrower is left as fitted")
	assert_eq(PhotoOutline.fit(look, {}).encode(), look.encode(), "as is one no width was read on")


func _outline_widths(look: CharacterAppearance) -> PackedFloat32Array:
	var morph: HumanMorph = HumanBuilder.prepare()
	var order: HumanBuilder.Order = HumanBuilder.order_for(look, false)
	var points: PackedVector3Array = morph.morph(order.targets, order.weights)
	var marks: PackedVector3Array = FaceFitData.load_shared().landmarks(points)
	return PhotoOutline.widths_of(points, marks, PhotoOutline.band_triangles(morph.bank, points, marks))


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
			PhotoBrows.STYLE_MASS_FEMALE[faint].x + PhotoBrows.STYLE_MASS_FEMALE[faint].y + 0.08)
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
		assert_eq(PhotoBrows.look_for(dark, female, 0.9), {"style": 0, "shade": 0, "density": 1.0},
				"dark brows under dark hair are the hair's colour, and whole")
		var thin: Dictionary = {"head": 0.024, "body": 0.02, "tail": 0.012, "depth": 0.34}
		assert_lt(float(PhotoBrows.look_for(thin, female, 0.9)["density"]), 1.0, "thinner than any style: some of its hairs are missing")
		var blonde: Dictionary = PhotoBrows.look_for(dark, female, 0.15)
		assert_eq(blonde["style"], 0, "the same brows under blond hair keep their style")
		assert_gte(blonde["shade"], 12, "and take a dark shade of their own")
		# The palest brows read, under black hair: a light shade of their own (a deeper pale band is as well a thin
		# style of the hair's colour, and keeps it).
		var k: int = PhotoBrows.FIRST_SHADE - 1
		var pale: Dictionary = PhotoBrows.look_for({"head": mass.x * PhotoBrows.SHADE_MASS[k], "body": mass.y * PhotoBrows.SHADE_MASS[k],
				"depth": depth * PhotoBrows.SHADE_DEPTH[k]}, female, 0.95)
		assert_between(int(pale["shade"]), PhotoBrows.FIRST_SHADE, PhotoBrows.FIRST_SHADE + 3, "pale brows under black hair: a light shade")
		assert_eq(PhotoBrows.look_for({"head": mass.x, "body": mass.y}, female, 0.15),
				{"style": PhotoBrows.style_for({"head": mass.x, "body": mass.y}, female), "shade": 0, "density": 1.0},
				"no depth read: the style alone")
	assert_eq(PhotoBrows.look_for({}, true, 0.5), {"style": -1, "shade": 0, "density": 1.0}, "nothing from brows that were not read")


# Was (2026-12-14): a photo's vivid red lipstick came out our pale pink lips.
func test_a_lipstick_is_read_only_far_from_bare_lips() -> void:
	assert_eq(PhotoAppearance.LIPS_DRAWN.size(), CharacterAppearance.LIP_TINTS.size() + 1,
			"our renders' measure of bare lips and of each colour")
	assert_eq(PhotoAppearance.lip_colour_of(PhotoAppearance.LIPS_NATURAL), 0, "the photos' usual bare lips are bare")
	var red: int = 1 + CharacterAppearance.LIP_NAMES.find("red")
	assert_eq(PhotoAppearance.lip_colour_of(PhotoAppearance.LIPS_DRAWN[red]), red, "a red lipstick is red")
	for k in range(1, PhotoAppearance.LIPS_DRAWN.size()):
		assert_has([0, k], PhotoAppearance.lip_colour_of(PhotoAppearance.LIPS_DRAWN[k]), "never another colour than the one worn")
	var nude: int = 1 + CharacterAppearance.LIP_NAMES.find("nude")
	assert_eq(PhotoAppearance.lip_colour_of(PhotoAppearance.LIPS_DRAWN[nude]), 0,
			"a colour as near bare lips as one mouth is from the next is left bare")
	# On colours: the same lips whatever the photo's exposure, and none where the lips or the cheeks were not read.
	var skin := Vector3(0.45, 0.25, 0.18)
	var bare := Vector3(0.78, 0.62, 0.72) * skin
	var painted := Vector3(0.7, 0.12, 0.15) * skin
	for light: float in [0.4, 1.0, 2.0]:
		assert_eq(PhotoAppearance.lip_colour_for({"skin": skin * light, "lips": bare * light}), 0, "bare lips, light x%.1f" % light)
		assert_eq(PhotoAppearance.lip_colour_for({"skin": skin * light, "lips": painted * light}), red, "red lips, light x%.1f" % light)
	assert_eq(PhotoAppearance.lip_colour_for({"skin": skin}), 0)
	assert_eq(PhotoAppearance.lip_colour_for({}), 0)


func test_a_beard_is_read_from_a_photo() -> void:
	if not FaceFromPhoto.available():
		fail_test("PhotoBeard needs the C# detector (rebuild the C#)")
		return
	assert_false(PhotoBeard.model().is_empty(), "the beard's model is shipped")
	assert_eq(PhotoBeard.feature_names().size() + 1, (PhotoBeard.model()["names"] as Array).size(),
			"the model reads measure()'s numbers and the sex")
	# Our renders of one man shaven, with a full beard, with a moustache alone (test/data/face/beard_*.jpg).
	var styles: Array = CharacterAppearance.catalogue()["assets"]["beard"]
	for id: String in ["none", "full", "moustache"]:
		var image: Image = (load("res://test/data/face/beard_%s.jpg" % id) as Texture2D).get_image()
		var detection: Dictionary = FaceFromPhoto.detector().call("Detect", image, true)
		var beard: Dictionary = PhotoBeard.read(image, detection, true)
		gut.p("%s: %s" % [id, beard["scores"]])
		assert_eq(String(styles[beard["slot"]]["id"]), id, "the beard read from the photo of a %s beard" % id)
		if id == "full":
			var cut: BeardCut = beard["cut"]
			assert_gt(cut.chin, 0.5, "a full beard covers the chin")
			assert_gt(cut.cheeks, 0.5, "and the cheeks")
		if id == "moustache":
			assert_lt(float(beard["scores"]["chin"]), PhotoBeard.ZONE_BARE + 0.02, "a moustache alone leaves the chin bare")


func test_the_slider_reader_learnt_on_real_faces_is_used() -> void:
	if not FaceFromPhoto.available():
		fail_test("FaceFromPhoto needs the C# detector and solver (rebuild the C#)")
		return
	var data: FaceFitData = FaceFitData.load_shared()
	assert_true(data.has_reader(), "face_fit.res carries the slider reader (pack_face_fit.tscn --reader=)")
	if not data.has_reader():
		return
	for female in [false, true]:
		for mask in [1, 3, 5, 7]:
			assert_eq(int(data.reader(mask, female).get("mask", 0)), mask, "a reader for views %d (female %s)" % [mask, female])
	assert_eq(int(data.reader(3 | 8, false)["mask"]), 3, "an unknown view is left out")
	var result: Dictionary = FaceFromPhoto.make(CharacterAppearance.preset("default_male"), [load(FACE).get_image()] as Array[Image])
	var read: Dictionary = result.get("read", {})
	assert_eq(read.size(), data.reader_keys.size(), "the front photo read")
	for key: String in read:
		var w: float = read[key]
		assert_true(is_finite(w) and absf(w) <= 3.0 * CharacterAppearance.slider_range(key), "%s read %.2f" % [key, w])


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


func test_the_landmark_fit_alone_finds_a_known_face_again_from_three_views() -> void:
	if FaceFit.native() == null:
		fail_test("FaceFitNative.cs must load (rebuild the C#)")
		return
	var look: CharacterAppearance = CharacterAppearance.preset("default_female")
	var m: Dictionary = FaceFit.model(look)
	var base: PackedVector3Array = m["base"]
	var deltas: PackedFloat32Array = m["deltas"]
	var keys: Array = m["keys"]
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var truth := PackedFloat32Array()
	for key: String in keys:
		truth.append(0.0 if FaceFit.is_expression(key) else (rng.randfn(0.0, 0.6) if key.begins_with("FLAME") else rng.randf_range(-0.3, 0.3)))
	var head: PackedVector3Array = _head(base, deltas, truth)
	var views: Array[PackedVector3Array] = []
	for yaw in [0.0, 0.7, -0.7]:
		var turn := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, 0.08)
		var pts := PackedVector3Array()
		for p in head:  # a photo: pixels, y down, MediaPipe's depth (towards the camera negative), half a pixel of noise
			var q: Vector3 = turn * p * 3000.0 + Vector3(500.0, 400.0, 0.0)
			pts.append(Vector3(q.x + rng.randfn(0.0, 0.5), -q.y + rng.randfn(0.0, 0.5), -q.z))
		views.append(pts)
	var result: Dictionary = FaceFit.fit(look, views, PackedFloat32Array(), 1.0, false)  # exact landmarks: no learned map
	var found := PackedFloat32Array()
	for key: String in keys:
		found.append(0.0 if FaceFit.is_expression(key) else float(result["weights"][key]))
	var error: float = _aligned_error(_head(base, deltas, found), head)
	var neutral: float = _aligned_error(base, head)
	gut.p("shape error %.2f mm (the neutral head's %.2f mm)" % [error * 1000.0, neutral * 1000.0])
	# Landmarks alone, under the ridge real photos need (MediaPipe's landmarks are loose): a third of the way, at least.
	assert_lt(error, 0.75 * neutral, "the fitted face is nearer the truth than the neutral head")
	var expression := 0.0
	for key: String in keys:
		if FaceFit.is_expression(key):
			expression = maxf(expression, float(result["weights"][key]))
	assert_lt(expression, 0.25, "little expression found on a neutral face")
	var fitted: CharacterAppearance = result["look"]
	assert_false(fitted.modifiers.is_empty(), "the look carries the fitted sliders")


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
	for i in FaceFit.LOWER_LIP_INSIDE.size():
		var under: int = FaceFit.LOWER_LIP_INSIDE[i]
		assert_gt(long[under].y - opened[under].y, 0.01, "landmark %d goes down with the jaw: it is the lower lip's" % under)
		var over: int = FaceFit.UPPER_LIP_INSIDE[i]
		assert_lt(long[over].y - opened[over].y, 0.004, "and %d stays: the upper lip's" % over)
	for i in long.size():
		if long[i].y < long[17].y:  # under the lower lip: a chin 5 mm lower
			long[i].y -= 0.005
	for i in FaceFit.LOWER_LIP_INSIDE.size():  # and lips that touch
		long[FaceFit.LOWER_LIP_INSIDE[i]] = long[FaceFit.UPPER_LIP_INSIDE[i]]
	var shut: PackedVector3Array = _photo(long)
	var open: PackedVector3Array = _photo(opened)
	assert_eq(FaceFit.lips_parted(shut), 0.0, "lips that touch are shut")
	assert_gt(FaceFit.lips_parted(open), 0.03, "and these are parted")
	assert_lt(_lowered(look, shut), 1e-6, "a long lower face with shut lips is no lowered jaw")
	assert_gt(_lowered(look, open), 0.3, "an open mouth is one")


## How far the fit of [param points] lowers the jaw, its three expressions together.
func _lowered(look: CharacterAppearance, points: PackedVector3Array) -> float:
	var weights: Dictionary = FaceFit.fit(look, [points] as Array[PackedVector3Array], PackedFloat32Array(), 1.0, false)["weights"]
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
