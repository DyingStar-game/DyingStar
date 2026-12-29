extends GutTest

## What the picture itself shows of a face's shape (PhotoShape, face_shape.onnx), and how much it counts beside the landmarks (FaceFit).

const FACE := "res://test/data/face/npc_face.png"


## [param look]'s landmarks as a photo from the front has them.
func _photo_of(look: CharacterAppearance) -> PackedVector3Array:
	var out: PackedVector3Array = FaceFit.marks_of(look)
	var off: PackedVector3Array = FaceFitData.load_shared().usual_of(FaceFitData.Reading.PHOTO)
	for i in out.size():
		var at: Vector3 = out[i] + off[i]
		out[i] = Vector3(at.x * 3000.0 + 500.0, -at.y * 3000.0 + 6000.0, -at.z * 3000.0)
	return out


func test_a_face_and_its_mirror_image_say_the_same() -> void:
	var detector: Object = FaceFromPhoto.detector()
	if detector == null:
		fail_test("FaceDetectNative.cs must load (rebuild the C#)")
		return
	var image: Image = (load(FACE) as Texture2D).get_image()
	image.convert(Image.FORMAT_RGB8)
	var points: PackedVector3Array = detector.call("Detect", image, false)["points"]
	var other: Image = image.duplicate()
	other.flip_x()
	var mirror: PackedInt32Array = FaceFitData.load_shared().mirror
	var there := PackedVector3Array()
	for i in points.size():
		var at: Vector3 = points[mirror[i]]
		there.append(Vector3(image.get_width() - 1 - at.x, at.y, at.z))
	var one: Dictionary = PhotoShape.read(image, {"found": true, "points": points}, detector)
	var two: Dictionary = PhotoShape.read(other, {"found": true, "points": there}, detector)
	var law: PackedStringArray = FacePopulation.keys().slice(1)
	assert_eq((one["ways"] as PackedFloat32Array).size(), law.size() + FaceFitData.SMILES.size(), "every way, then the smiles")
	var furthest: float = 0.0
	var leans: float = 0.0
	for k in one["ways"].size():
		var uneven: bool = k < law.size() and law[k].begins_with(FacePopulation.UNEVEN)
		furthest = maxf(furthest, absf(float(one["ways"][k]) - (-1.0 if uneven else 1.0) * float(two["ways"][k])))
		leans = maxf(leans, absf(float(one["ways"][k])) if uneven else 0.0)
	assert_gt(leans, 0.02, "this face is a little uneven")
	assert_lt(furthest, leans * 0.2, "a wide face is as wide in a mirror, one that leans to the left leans to the right")


# What the network says and what the landmarks do are weighed by the same smile and the same turn of the head: written once in the game and
# once in the network's file (shape_export.py).
func test_the_network_and_the_landmarks_go_by_the_same_marks() -> void:
	var text: String = FileAccess.get_file_as_string("res://tools/character/face_survey/shape_export.py")
	var numbers := func(pattern: String) -> PackedFloat64Array:
		var found: RegExMatch = RegEx.create_from_string(pattern).search(text)
		return PackedFloat64Array() if found == null else found.get_string(1).replace(" ", "").split_floats(",")
	assert_eq(numbers.call("(?m)^SMILING = ([\\d., ]+)$"), PackedFloat64Array([FaceFit.SMILING.x, FaceFit.SMILING.y]))
	assert_eq(numbers.call("(?m)^TURNS, SMILE_COSTS = \\(([\\d., ]+)\\)"),
			PackedFloat64Array([FaceFit.TURNS.x, FaceFit.TURNS.y, FaceFit.TURNS.z]))
	assert_eq(numbers.call("(?m)^TURNS, SMILE_COSTS = \\([\\d., ]+\\), ([\\d.]+)$"), PackedFloat64Array([FaceFit.SMILE_COSTS]))
	assert_eq(numbers.call("(?m)^NOSE, CHEEKS = ([\\d]+),"), PackedFloat64Array([1.0]), "the landmarks FaceFit.turn() goes by")


func test_what_the_picture_shows_counts_as_it_is_sure() -> void:
	if FaceFit.native() == null:
		fail_test("FaceFitNative.cs must load (rebuild the C#)")
		return
	var look: CharacterAppearance = CharacterAppearance.preset("default_female")
	var mean: PackedFloat32Array = FacePopulation.mean(look.origins, float(look.macros["gender"]), look.years())
	var usual: PackedFloat32Array = mean.slice(1)
	var views: Array[PackedVector3Array] = [_photo_of(FaceFit.faceless(look))]
	# Somebody one deviation from the mean face along the third way people differ, whose landmarks do not say so.
	var drawn := PackedFloat32Array([0.0, 0.0, 1.0])
	var ways: PackedFloat32Array = FacePopulation.away(mean, drawn).slice(1)
	var sure := func(much: float) -> PackedFloat32Array:
		var out := PackedFloat32Array()
		out.resize(ways.size() * ways.size())
		for k in ways.size():
			out[k * ways.size() + k] = much
		return out
	var away := func(shown: Dictionary) -> float:
		var weights: Dictionary = FaceFit.fit(look, views, PackedFloat32Array(), shown)["weights"]
		var along: float = 0.0
		var whole: float = 0.0
		for k in ways.size():
			along += (float(weights[FacePopulation.keys()[k + 1]]) - usual[k]) * (ways[k] - usual[k])
			whole += (ways[k] - usual[k]) ** 2
		return along / whole
	var alone: float = away.call({})
	assert_between(alone, -0.3, 0.3, "the landmarks say: about the mean face")
	assert_almost_eq(away.call({"ways": ways, "sure": sure.call(0.0)}), alone, 1e-3, "a word that is not sure counts for nothing")
	assert_gt(away.call({"ways": ways, "sure": sure.call(1e5)}), 0.97, "one that is, for all")
	var half: float = away.call({"ways": ways, "sure": sure.call(3.0)})
	gut.p("the landmarks alone: %.2f of the way; and one half sure: %.2f" % [alone, half])
	assert_between(half, alone + 0.1, 0.9, "and in between, it is weighed")
	# Was (2026-12-29): what the pictures from the sides show was left out.
	var one: Dictionary = {"ways": ways, "sure": sure.call(3.0)}
	var twice: Dictionary = FaceFit.fit(look, views, PackedFloat32Array(), one, [one, one] as Array[Dictionary])["weights"]
	var thrice: Dictionary = FaceFit.fit(look, views, PackedFloat32Array(), {"ways": ways, "sure": sure.call(9.0)})["weights"]
	for key: String in twice:
		assert_almost_eq(float(twice[key]), float(thrice[key]), 1e-3, "three pictures that say the same count as one three times as sure")
	assert_gt(away.call({"ways": ways, "sure": sure.call(9.0)}), half + 0.02)


# Was (2026-12-27): what the network tells of a smiling face, more than its landmarks show, was taken for its shape: a mouth and a nose too
# wide by as much as sets two people apart.
func test_a_smile_the_picture_shows_is_worn_as_a_smile() -> void:
	if FaceFit.native() == null:
		fail_test("FaceFitNative.cs must load (rebuild the C#)")
		return
	var look: CharacterAppearance = CharacterAppearance.preset("default_female")
	var usual: PackedFloat32Array = FacePopulation.mean(look.origins, float(look.macros["gender"]), look.years()).slice(1)
	var each: int = usual.size() + FaceFitData.SMILES.size()
	var views: Array[PackedVector3Array] = [_photo_of(FaceFit.faceless(look))]
	var fitted := func(smile: float) -> Dictionary:
		var ways: PackedFloat32Array = usual.duplicate()
		ways.append_array([smile, 0.0])
		var sure := PackedFloat32Array()
		sure.resize(each * each)
		sure[usual.size() * (each + 1)] = 1e4  # (the smile alone is sure)
		return FaceFit.fit(look, views, PackedFloat32Array(), {"ways": ways, "sure": sure})
	assert_lt(float(fitted.call(0.0)["expression"][FaceFit.SMILE]), 0.05, "none seen, none worn")
	assert_almost_eq(float(fitted.call(0.8)["expression"][FaceFit.SMILE]), 0.8, 0.1, "one seen is worn by the photo's expression")


# Everyone smiles in their own way: the landmarks of a face that does were believed as those of a face at rest, and what is left of a smile
# once the usual one is taken off went into the shape of the head (2026-12-28: 0.20 of its relief told, and 0.27 once they are not).
func test_the_landmarks_of_a_smile_are_believed_less() -> void:
	var points: PackedVector3Array = _photo_of(CharacterAppearance.preset("default_female"))
	var errors := func(smile: float) -> PackedFloat32Array:  # (per landmark, the square of how far off it is read, ways and all)
		var view: Dictionary = FaceFit._view(points, -1.0, smile)
		var ways: PackedFloat32Array = view["ways"]
		assert_eq(ways.size() % (FaceFitData.LANDMARKS * 3), 0, "ways of all the landmarks")
		var out := PackedFloat32Array()
		out.resize(FaceFitData.LANDMARKS)
		for at in ways.size():
			out[at / 3 % FaceFitData.LANDMARKS] += ways[at] ** 2
		for i in out.size():
			out[i] += 1.0 / (view["counts"][i] * FaceFit.ALIKE) if view["counts"][i] > 0.0 else 0.0
		return out
	var rest: PackedFloat32Array = errors.call(0.0)
	var smiling: PackedFloat32Array = errors.call(1.0)
	assert_eq(errors.call(FaceFit.SMILING.x), rest, "a hint of a smile is a face at rest")
	const CORNER: int = 61
	const UPPER_LIP: int = 0
	const NOSTRIL: int = 129
	for i: int in [CORNER, UPPER_LIP, NOSTRIL]:
		assert_gt(smiling[i], rest[i] * 2.0, "what a smile moves is less sure (%d)" % i)
	var half: PackedFloat32Array = errors.call((FaceFit.SMILING.x + FaceFit.SMILING.y) * 0.5)
	for i: int in [CORNER, UPPER_LIP, NOSTRIL]:
		assert_almost_eq(half[i], (rest[i] + smiling[i]) * 0.5, rest[i] * 0.05, "in between, as much of one as of the other (%d)" % i)
	assert_eq(PhotoShape.smile({}), 0.0, "nobody says so: at rest")
	var law: int = FacePopulation.keys().size() - 1
	var ways := PackedFloat32Array()
	ways.resize(law)
	ways.append_array([0.9, -0.2])
	assert_almost_eq(PhotoShape.smile({"ways": ways}), 0.9, 1e-5)


# The origins are read on the whole photo, and taken for others now and then: the shape was then told from the usual face of others, whose
# nose it kept for what a photo does not tell (2026-12-28).
func test_the_shape_of_a_face_tells_whose_usual_face_it_began_from() -> void:
	if FaceFit.native() == null:
		fail_test("FaceFitNative.cs must load (rebuild the C#)")
		return
	var each: int = FacePopulation.keys().size() - 1 + FaceFitData.SMILES.size()
	var sure := PackedFloat32Array()
	sure.resize(each * each)
	for k in each:
		sure[k * each + k] = 1e3
	var alone := func(group: int) -> PackedFloat32Array:
		var out := PackedFloat32Array()
		out.resize(PhotoTraits.ORIGINS_OF.size())
		out[group] = 1.0
		return out
	const BLACK: int = 1  # (of PhotoTraits.ORIGINS_OF)
	const EAST_ASIAN: int = 3
	var shown := func(group: int) -> Dictionary:
		var ways: PackedFloat32Array = FacePopulation.mean(PhotoTraits.origins(alone.call(group)), PhotoTraits.MAN, 35.0).slice(1)
		ways.append_array([0.0, 0.0])
		return {"ways": ways, "sure": sure}
	var doubted: PackedFloat32Array = alone.call(EAST_ASIAN)
	doubted[EAST_ASIAN] = 0.55
	doubted[BLACK] = 0.45
	var traits: Dictionary = {"male": 1.0, "years": 35.0, "groups": doubted}
	var found: PackedFloat32Array = PhotoShape.kin(shown.call(BLACK), traits)
	assert_gt(found[BLACK], found[EAST_ASIAN], "one who has the usual face of others is of those")
	assert_gt(PhotoShape.kin(shown.call(EAST_ASIAN), traits)[EAST_ASIAN], 0.55, "and of these, with theirs")
	var total: float = 0.0
	for odd in found:
		total += odd
	assert_almost_eq(total, 1.0, 1e-4)
	assert_eq(PhotoShape.kin({}, traits), doubted, "without the network, as they are read")


# The network speaks of keys and of smiles, the fit solves for the ways the keys go together in: what is said of the one must be what is
# said of the other.
func test_what_is_told_of_the_keys_and_the_smiles_is_told_of_the_ways() -> void:
	if FaceFit.native() == null:
		fail_test("FaceFitNative.cs must load (rebuild the C#)")
		return
	var root: PackedFloat32Array = FacePopulation.root()
	var count: int = FacePopulation.keys().size() - 1
	var each: int = count + FaceFitData.SMILES.size()
	var random := RandomNumberGenerator.new()
	random.seed = 5
	var usual := PackedFloat32Array()
	var shape := PackedFloat32Array()  # a face, as deviations along the ways, and a smile
	for k in each:
		shape.append(random.randfn() * 0.5 if k < count else 0.7)
		if k < count:
			usual.append(random.randfn() * 0.1)
	var told: PackedFloat32Array = shape.duplicate()
	for k in count:
		told[k] = usual[k]
		for j in count:
			told[k] += root[k * count + j] * shape[j]
	var sure := PackedFloat32Array()  # each number known, a little less where the next one is
	sure.resize(each * each)
	for k in each:
		sure[k * each + k] = 4.0
		sure[k * each + (k + 1) % each] = 0.5
		sure[((k + 1) % each) * each + k] = 0.5
	var word: Dictionary = FaceFit.native().call("Retold", told, sure, usual, root)
	assert_eq((word["says"] as PackedFloat32Array).size(), each, "of each way, then of each smile")
	var off := 0.0
	for k in each:
		var says := 0.0
		for j in each:
			says += word["sure"][k * each + j] * shape[j]
		off = maxf(off, absf(says - word["says"][k]))
	assert_lt(off, 1e-3, "it says of the ways and the smiles what was said of the keys and the smiles")
	assert_almost_eq(word["sure"][each * each - 1], 4.0, 1e-5, "a smile is known as surely as it was")


# Was (2026-12-26): left after four passes, the solver gave an expression at -0.0002, under the 0 it starts from: no bounds for the next
# fit, and no character (2 photos of 680).
func test_no_weight_leaves_its_bounds() -> void:
	if FaceFit.native() == null:
		fail_test("FaceFitNative.cs must load (rebuild the C#)")
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	const KEYS: int = 40
	const MARKS: int = 48
	const MOVED: int = 8
	var none := PackedFloat32Array()
	var least: float = 0.0
	for _problem in 24:
		var head := PackedVector3Array()
		var normals := PackedVector3Array()
		var points := PackedVector3Array()
		var counts := PackedFloat32Array()
		for i in MARKS:
			var at := Vector3(rng.randf_range(-0.07, 0.07), rng.randf_range(-0.09, 0.09), rng.randf_range(0.0, 0.03))
			head.append(at)
			normals.append(Vector3.BACK)
			counts.append(1e6)
			if i < MOVED:  # (the photo has these somewhere else)
				at += Vector3(rng.randfn(0.0, 0.004), rng.randfn(0.0, 0.004), 0.0)
			points.append(Vector3(at.x * 3000.0, -at.y * 3000.0, -at.z * 3000.0))
		var deltas := PackedFloat32Array()
		deltas.resize(KEYS * MARKS * 3)
		for k in KEYS:
			for i in MOVED:
				for axis in 2:
					deltas[(k * MARKS + i) * 3 + axis] = rng.randfn(0.0, 0.004)
		var lower := PackedFloat32Array()
		var upper := PackedFloat32Array()
		var prior := PackedFloat32Array()
		for k in KEYS:
			lower.append(0.0)
			upper.append(1.0)
			prior.append(0.2)
		var solved: Dictionary = FaceFit.native().call("Fit", head, normals, deltas, lower, upper, prior,
				[{"points": points, "counts": counts, "near": 0.0}], 6, 0, none, none, 0.0, none, none)
		for weight: float in solved["weights"]:
			least = minf(least, minf(weight, 1.0 - weight))
	assert_eq(least, 0.0, "each weight is within its bounds")


func test_the_network_tells_a_drawn_face() -> void:
	var detector: Object = FaceFromPhoto.detector()
	if detector == null:
		fail_test("FaceDetectNative.cs and its models must load (rebuild the C#)")
		return
	var image: Image = Image.load_from_file(ProjectSettings.globalize_path(FACE))
	var detection: Dictionary = detector.call("Detect", image, false)
	var told: Dictionary = PhotoShape.read(image, detection, detector)
	var law: PackedStringArray = FacePopulation.keys().slice(1)
	var each: int = law.size() + FaceFitData.SMILES.size()
	assert_eq((told["ways"] as PackedFloat32Array).size(), each, "a weight for each of the law's keys, then for each smile")
	# (Told of a drawing: of 120 people at rest it says 0.08, give or take 0.16.)
	assert_between(told["ways"][law.size()], -0.7, 0.7, "a face at rest does not smile")
	var sure: PackedFloat32Array = told["sure"]
	assert_eq(sure.size(), each * each)
	for k in each:
		assert_gte(sure[k * each + k], 0.0)
		assert_almost_eq(sure[k * each], sure[k], 1e-3 + absf(sure[k]) * 1e-3, "sureness goes both ways")
	# (Its word alone is far off along the ways it hardly tells: it is what the fit makes of it that must be somebody's.)
	var look: CharacterAppearance = CharacterAppearance.preset("default_male")
	var views: Array[PackedVector3Array] = [detection["points"]]
	var without: Dictionary = FaceFit.fit(look, views)["weights"]
	var with: Dictionary = FaceFit.fit(look, views, PackedFloat32Array(), told)["weights"]
	var moved: float = 0.0
	for key in law:
		moved += absf(float(with[key]) - float(without[key]))
		assert_lt(absf(with[key]), CharacterAppearance.slider_range(key) + 1e-4, "%s is one people have" % key)
	assert_gt(moved, 0.5, "it has its say")
	assert_eq(PhotoShape.read(image, {"found": false}, detector), {}, "no face, no shape")
