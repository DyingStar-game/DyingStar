extends GutTest

## The lines of a face and the dimple of its chin as its photo shows them (PhotoLines, face_lines.onnx), and as its character then has them.

const FACE := "res://test/data/face/npc_face.png"
const CLEFT_SHADER := "res://assets/_universe/characters/human/shaders/human_skin_cleft.gdshaderinc"


## Somebody plain of [param years], a woman or a man.
func _someone(female: bool, years: float) -> CharacterAppearance:
	var white := PackedFloat32Array([1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
	return PhotoTraits.blank({"male": 0.0 if female else 1.0, "years": years, "groups": white})


## What PhotoLines tells of a face as lined as most people of [param look]'s kind with [param wrinkles], each zone so much deeper as
## [param deeper] says (the logarithm), and the dimple [param chin] ({}: none).
func _told(look: CharacterAppearance, wrinkles: float, deeper: Array[float], chin: Dictionary = {}) -> Dictionary:
	var lines := PackedFloat32Array()
	for k in PhotoLines.ZONES.size():
		var usual: float = ComplexionMaps.usual_lines(PhotoLines.ZONES[k], wrinkles, 1.0 if look.is_female() else -1.0, look.kin())
		lines.append(log(usual) + deeper[k])
	return {"lines": lines, "dimple": 0.02, "kind": 0, "height": 0.5, "deep": 0.8}.merged(chin, true)


## How deep the lines of [param look]'s skin are drawn, zone by zone of PhotoLines.ZONES (the logarithm).
func _drawn(look: CharacterAppearance) -> PackedFloat32Array:
	var sex: float = 1.0 - 2.0 * float(look.macros["gender"])
	var all: PackedFloat32Array = ComplexionMaps.line_depths(look.wrinkles, sex, look.skin_seed % ComplexionMaps.SEEDS, look.kin())
	var out := PackedFloat32Array()
	for zone in PhotoLines.ZONES:
		out.append(log(maxf(all[zone] * ComplexionMaps.LINES_FULL, 1e-4)))
	return out


func test_a_photo_and_its_mirror_image_are_read_together() -> void:
	var each: int = PhotoLines.ZONES.size() * 2
	var lines := PackedFloat32Array()
	lines.resize(each * 2)
	lines[2] = -1.0
	lines[each + 2] = -2.0
	lines[PhotoLines.ZONES.size()] = log(0.5)
	lines[each + PhotoLines.ZONES.size()] = log(0.5)
	var chin := PackedFloat32Array([2.0, -1.0, 0.5, 0.0, 0.57, 0.6, 1.0, -1.0, 0.5, 0.2, 0.57, 0.8])
	var told: Dictionary = PhotoLines.of_outputs({"lines": lines, "chin_told": chin})
	assert_almost_eq(float(told["lines"][2]), -1.5, 1e-5, "the mean of both")
	assert_almost_eq(float(told["doubt"][0]), 0.5, 1e-5)
	assert_almost_eq(float(told["dimple"]), 1.0 / (1.0 + exp(-1.5)), 1e-5)
	assert_eq(told["kind"], 1, "a notch")
	assert_almost_eq(float(told["height"]), 0.5, 1e-4, "as low as most notches are")
	assert_almost_eq(float(told["deep"]), 0.7, 1e-5)
	assert_eq(PhotoLines.of_outputs({"lines": lines.slice(1), "chin_told": chin}), {}, "another network's numbers are not taken for these")
	assert_eq(PhotoLines.of_outputs({}), {}, "no network, no word")


# Was (2026-12-28): the lines of its age, whatever the photo showed: five deep furrows across a man's smooth forehead.
func test_a_character_has_the_lines_of_its_photo() -> void:
	var smooth: Array[float] = [-1.5, -1.0, -0.4, 0.0, 0.5, 0.3, 0.0, 0.2]
	for female: bool in [true, false]:
		var look: CharacterAppearance = _someone(female, 47.0)
		var told: Dictionary = _told(look, 0.5, smooth)
		var left: Dictionary = PhotoLines.wear(look, told, false)
		look.skin_seed = PhotoSeed.of(5, 0.0, 0.0, left["lines"], left["cleft"])
		var drawn: PackedFloat32Array = _drawn(look)
		for k in PhotoLines.ZONES.size():
			assert_almost_eq(drawn[k], float(told["lines"][k]), 0.6, "zone %d" % PhotoLines.ZONES[k])
		assert_eq(look.chin_cleft(), 0.0, "and no dimple where the photo has none")
	var plain: CharacterAppearance = _someone(true, 47.0)
	var level: float = PhotoLines.wrinkles_of(_told(plain, 0.35, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])["lines"], plain)
	assert_almost_eq(level, 0.35, 0.011, "one as lined as most people with these wrinkles has these wrinkles")
	var aged: float = plain.wrinkles
	PhotoLines.wear(plain, {}, false)
	assert_eq(plain.wrinkles, aged, "without the network, those of its age")


func test_a_chin_has_the_dimple_of_its_photo() -> void:
	var even: Array[float] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
	for kind in 3:
		for height: float in [0.2, 0.8]:
			var look: CharacterAppearance = _someone(false, 30.0)
			var told: Dictionary = _told(look, 0.2, even, {"dimple": 0.9, "kind": kind, "height": height, "deep": 0.64})
			var left: Dictionary = PhotoLines.wear(look, told, false)
			assert_almost_eq(look.chin_cleft(), 0.8, 0.01, "a little deeper than it is told")
			look.skin_seed = PhotoSeed.of(5, 0.0, 0.0, left["lines"], left["cleft"])
			var own: float = float(look.skin_seed % ComplexionMaps.SEEDS) / ComplexionMaps.SEEDS  # (the shader's skin_marks.z)
			var picked: float = fposmod(own * 29.31, 1.0)
			assert_eq((0 if picked < 0.3 else 1 if picked < 0.72 else 2), kind, "of its kind")
			assert_almost_eq(fposmod(own * 17.93, 1.0), height, 0.25, "at its height")
	# Was (2026-12-28): a deep dimple told at 0.56 with every other hardly showed on the character.
	var faint: CharacterAppearance = _someone(false, 30.0)
	PhotoLines.wear(faint, _told(faint, 0.2, even, {"dimple": 0.9, "deep": 0.2}), false)
	assert_almost_eq(faint.chin_cleft(), PhotoLines.DIMPLE_WORN.x, 0.01, "deep enough to be seen")
	var shaven: CharacterAppearance = _someone(false, 30.0)
	PhotoLines.wear(shaven, _told(shaven, 0.2, even, {"dimple": 0.9}), true)
	assert_eq(shaven.chin_cleft(), 0.0, "none told under a beard")
	PhotoLines.wear(shaven, _told(shaven, 0.2, even, {"dimple": 0.3}), false)
	assert_eq(shaven.chin_cleft(), 0.0, "nor where it is hardly likely")


## The places the reading is told by are the shader's.
func test_the_dimple_is_read_as_the_shader_draws_it() -> void:
	var code: String = FileAccess.get_file_as_string(CLEFT_SHADER)
	assert_true(code.contains("const float CLEFT_SPREAD = %.1f;" % PhotoLines.KIND_SPREAD), "as far up and down")
	assert_true(code.contains("const vec2 CLEFT_KINDS = vec2(0.3, 0.72);"), "and as many of each kind")


func test_the_network_reads_a_photo() -> void:
	if FaceFromPhoto.detector() == null:
		fail_test("FaceDetectNative.cs must load (rebuild the C#)")
		return
	var image: Image = (load(FACE) as Texture2D).get_image()
	var detection: Dictionary = FaceFromPhoto.detector().call("Detect", image, false)
	var told: Dictionary = PhotoLines.read(image, detection, FaceFromPhoto.detector())
	assert_eq((told["lines"] as PackedFloat32Array).size(), PhotoLines.ZONES.size())
	for k in PhotoLines.ZONES.size():
		assert_between(float(told["lines"][k]), -14.0, 1.5, "a depth, none on a smooth skin, zone %d" % PhotoLines.ZONES[k])
		assert_between(float(told["doubt"][k]), 0.1, 4.0, "and how far off")
	var again: Dictionary = PhotoLines.read(image, detection, FaceFromPhoto.detector())
	assert_eq(told["lines"], again["lines"], "the same each time")
	assert_eq(PhotoLines.read(image, {"found": false}, FaceFromPhoto.detector()), {}, "nothing of no face")
