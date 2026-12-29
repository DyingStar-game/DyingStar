extends GutTest
## FacePopulation: whole faces drawn as real heads vary (face_population.json), and the random looks that wear them.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_face_population.gd -gexit


## A standard normal from numbers of its own, as CharacterAppearance.random draws one.
func _normal(seed_value: int) -> Callable:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var u := func() -> float: return float(rng.randi() & 0xFFFFFF) / 16777216.0
	return func() -> float: return (u.call() + u.call() + u.call() + u.call() - 2.0) * 1.7320508


## All of one origin.
func _of(origin: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(CharacterAppearance.ORIGINS)
	out[origin] = 1.0
	return out


func _stored() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FacePopulation.PATH))


func test_every_slider_of_a_face_is_the_catalogues_and_the_banks() -> void:
	var bank := load(HumanBank.PATH) as HumanBank
	var keys: PackedStringArray = FacePopulation.keys()
	assert_gt(keys.size(), 40, "a face is made of many shapes")
	for key in keys:
		var id: int = CharacterAppearance.modifier_id(key)
		assert_true(id != -1 and key.begins_with(FacePopulation.PREFIX), "%s is a creator slider" % key)
		assert_ne(bank.target_index(key), -1, "%s is in the bank" % key)
		assert_eq(CharacterAppearance.slider_range(key), FacePopulation.RANGE, "%s: in deviations of real heads" % key)
		assert_eq(String(CharacterAppearance.catalogue()["modifiers"][id]["tab"]), LookFields.FLAME_TAB,
				"%s: drawn and locked with the whole face" % key)
	assert_eq(CharacterAppearance.slider_range("Head_TopScalpPotrusion"), 1.0, "the skull's own sliders are not of them")
	# A body's sliders and a player's own come on top.
	assert_lt(keys.size() + 40, CharacterAppearance.MAX_MODIFIERS, "a face leaves room for the rest of a look")


func test_the_numbers_go_together() -> void:
	var data: Dictionary = _stored()
	var count: int = (data["keys"] as Array).size()
	assert_between(int(data["both_sides"]), 2, count - 1, "even shapes, then uneven ones")
	for group: String in FacePopulation.GROUPS:
		for sex: String in ["female", "male"]:
			assert_eq((data["means"][group][sex] as Array).size(), count, "%s %s: a mean per key" % [group, sex])
			assert_almost_eq(float(data["means"][group][sex][0]), 1.0, 1e-4, "the first key is what every face takes")
	for sex: String in ["female", "male"]:
		assert_eq((data["per_15_years"][sex] as Array).size(), count)
	var spread: Array = data["spread"]
	assert_eq(spread.size(), count - 1, "a row of the spread per key drawn")
	for k in spread.size():
		assert_between((spread[k] as Array).size(), 1, k + 1, "row %d: on its own draw and those before it" % k)
		var variance: float = 0.0
		for v: float in spread[k]:
			variance += v * v
		assert_between(sqrt(variance), 0.5, 1.5, "row %d: about one deviation of real heads" % k)


func test_a_face_is_its_groups_mean_and_a_draw() -> void:
	var still := func() -> float: return 0.0
	for origin: int in [CharacterAppearance.ORIGIN_AFRICAN, CharacterAppearance.ORIGIN_WHITE, 9]:
		for gender: float in [0.0, 1.0]:
			assert_eq(FacePopulation.face(_of(origin), gender, 30.0, still), FacePopulation.mean_face(_of(origin), gender, 30.0))
	var one: Dictionary = FacePopulation.face(_of(2), 1.0, 30.0, _normal(1))
	assert_eq(one, FacePopulation.face(_of(2), 1.0, 30.0, _normal(1)), "the same draw, the same face")
	assert_ne(one, FacePopulation.face(_of(2), 1.0, 30.0, _normal(2)), "another draw, another face")
	for key: String in one:
		assert_between(float(one[key]), -1.0, 1.0, "%s: a slider's travel" % key)


func test_a_mean_goes_by_origin_sex_and_years() -> void:
	var african: PackedFloat32Array = FacePopulation.mean(_of(0), 0.0, 35.0)
	var european: PackedFloat32Array = FacePopulation.mean(_of(2), 0.0, 35.0)
	var man: PackedFloat32Array = FacePopulation.mean(_of(2), 1.0, 35.0)
	var both := PackedFloat32Array(_of(0))
	both[0] = 0.5
	both[2] = 0.5
	var mixed: PackedFloat32Array = FacePopulation.mean(both, 0.0, 35.0)
	var between: PackedFloat32Array = FacePopulation.mean(_of(2), 0.5, 35.0)
	var old: PackedFloat32Array = FacePopulation.mean(_of(2), 0.0, 50.0)
	var aged: Array = _stored()["per_15_years"]["female"]
	var apart := Vector3.ZERO
	for k in african.size():
		assert_almost_eq(mixed[k], (african[k] + european[k]) * 0.5, 1e-4, "half of each origin, half of each mean")
		assert_almost_eq(between[k], (european[k] + man[k]) * 0.5, 1e-4, "between the sexes, between their means")
		assert_almost_eq(old[k] - european[k], float(aged[k]), 1e-4, "fifteen years on")
		apart += Vector3(absf(african[k] - european[k]), absf(man[k] - european[k]), absf(old[k] - european[k]))
	assert_gt(apart.x, 5.0, "origins differ")
	assert_gt(apart.y, 5.0, "sexes differ")
	assert_gt(apart.z, 0.5, "years tell")
	assert_eq(FacePopulation.mean(_of(5), 0.0, 35.0), FacePopulation.mean(_of(11), 0.0, 35.0), "South Asian origins share a mean")


func test_a_rare_face_is_drawn_again() -> void:
	var draws: Array = [0]
	var count: int = FacePopulation.keys().size() - 1
	var first_far := func() -> float:
		draws[0] += 1
		return 3.0 if draws[0] <= count else 0.0
	assert_eq(FacePopulation.face(_of(2), 0.0, 30.0, first_far), FacePopulation.mean_face(_of(2), 0.0, 30.0),
			"three deviations off in everything: nobody, drawn again")
	assert_eq(draws[0], 2 * count)
	draws[0] = 0
	var always_far := func() -> float:
		draws[0] += 1
		return 3.0
	FacePopulation.face(_of(2), 0.0, 30.0, always_far)
	assert_eq(draws[0], FacePopulation.TRIES * count, "but not for ever")


## The faces drawn vary as much, and as much together, as the numbers say real heads do.
func test_faces_vary_as_real_heads_do() -> void:
	const FACES: int = 1500
	var spread: Array = _stored()["spread"]
	var mean: PackedFloat32Array = FacePopulation.mean(_of(2), 1.0, 30.0)
	var keys: PackedStringArray = FacePopulation.keys()
	var normal: Callable = _normal(7)
	var watched: int = 8
	var sums := PackedFloat32Array()
	sums.resize(watched * watched)
	for _face in FACES:
		var face: Dictionary = FacePopulation.face(_of(2), 1.0, 30.0, normal)
		for i in watched:
			var of_i: float = float(face[keys[i + 1]]) * FacePopulation.RANGE - mean[i + 1]
			for j in i + 1:
				sums[i * watched + j] += of_i * (float(face[keys[j + 1]]) * FacePopulation.RANGE - mean[j + 1]) / FACES
	for i in watched:
		for j in i + 1:
			var told: float = 0.0
			for k in mini((spread[i] as Array).size(), (spread[j] as Array).size()):
				told += float(spread[i][k]) * float(spread[j][k])
			# Those drawn again were the furthest off: a little less than the numbers.
			assert_almost_eq(sums[i * watched + j], told, 0.14, "shapes %d and %d together" % [i, j])


# Was (2026-12-28): White men's mean stood at five along the first shape, whose slider stops at four: every White face was cut there.
func test_no_peoples_mean_face_is_further_than_its_sliders_go() -> void:
	var furthest: float = 0.0
	var where: String = ""
	var spread: Array = _stored()["spread"]
	for origin in 6:
		for man: float in [0.0, 1.0]:
			for years: float in [18.0, 80.0]:
				var mean: PackedFloat32Array = FacePopulation.mean(_of(origin), man, years)
				for k in range(1, mean.size()):
					var deviation: float = 0.0
					for share: float in spread[k - 1]:
						deviation += share * share
					var far: float = absf(mean[k]) + 2.0 * sqrt(deviation)
					if far > furthest:
						furthest = far
						where = "%s, origin %d, %s of %d" % [FacePopulation.keys()[k], origin, "men" if man > 0.5 else "women", years]
	assert_lt(furthest, FacePopulation.RANGE, "nor are those two deviations from it: " + where)


func test_random_looks_wear_whole_faces_within_the_limits() -> void:
	var keys: PackedStringArray = FacePopulation.keys()
	var seen: Dictionary = {}
	for seed_value in 200:
		var look: CharacterAppearance = CharacterAppearance.random(seed_value)
		assert_eq(CreatorLimits.limit(look).encode(), look.encode(), "seed %d: within the creator's limits" % seed_value)
		assert_lt(look.modifiers.size(), CharacterAppearance.MAX_MODIFIERS, "none of its sliders is lost")
		var face: Array = []
		var past: int = 0
		for key in keys:
			var v: float = float(look.modifiers.get(CharacterAppearance.modifier_id(key), 0.0))
			face.append(v)
			past += 1 if absf(v) > 0.999 else 0
		assert_lt(past, 3, "seed %d: its shapes within their sliders" % seed_value)
		assert_false(seen.has(face), "seed %d: a face of their own" % seed_value)
		seen[face] = true
	assert_eq(CharacterAppearance.random(77).encode(), CharacterAppearance.random(77).encode(), "deterministic")
