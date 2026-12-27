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
	var law: PackedStringArray = FacePopulation.keys().slice(1)
	var uneven: int = law.find("Head_Uneven_01")
	assert_gt(uneven, 0, "the law has uneven keys")
	var both := PackedFloat32Array()
	both.resize(law.size() * 2)
	both[0] = 1.0
	both[law.size()] = 0.6
	both[uneven] = 0.5
	both[law.size() + uneven] = -0.3
	var told: Dictionary = PhotoShape.of_outputs({"ways": both, "sure": PackedFloat32Array([1.0])})
	assert_almost_eq(told["ways"][0], 0.8, 1e-5, "a wide face is as wide in a mirror")
	assert_almost_eq(told["ways"][uneven], 0.4, 1e-5, "one that leans to the left leans to the right")
	assert_eq(PhotoShape.of_outputs({}), {}, "no network, no word")
	var other: Dictionary = told.duplicate(true)
	other["ways"][0] = 0.2
	var all: Dictionary = PhotoShape.together([told, {}, other] as Array[Dictionary])
	assert_almost_eq(all["ways"][0], 0.5, 1e-5, "several photos: their mean")
	assert_eq(all["sure"], told["sure"], "no surer for that: what misleads it about a face does on each")
	assert_eq(PhotoShape.together([{}] as Array[Dictionary]), {})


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
	assert_eq((told["ways"] as PackedFloat32Array).size(), law.size(), "a weight for each of the law's keys")
	var sure: PackedFloat32Array = told["sure"]
	assert_eq(sure.size(), law.size() * law.size())
	for k in law.size():
		assert_gte(sure[k * law.size() + k], 0.0)
		assert_almost_eq(sure[k * law.size()], sure[k], 1e-3 + absf(sure[k]) * 1e-3, "sureness goes both ways")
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
