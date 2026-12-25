extends GutTest
## The intro shuttle's passengers are the chosen people (levels/intro_shuttle/passenger_looks.gd), each of the sex
## and age their place was given, and a Mannequin with no chosen look stays the random one of its seed.

const ShuttleCabin := preload("res://levels/intro_shuttle/shuttle_cabin.gd")
const PassengerLooks := preload("res://levels/intro_shuttle/passenger_looks.gd")
const MannequinScene := preload("res://levels/menu_stage/mannequin.tscn")
## Passenger by passenger: whether a woman, and the age of the place (years).
const PLACES: Array = [
	[false, 27], [true, 27], [false, 37], [false, 37], [false, 37], [false, 45], [false, 46], [true, 21], [true, 37],
	[true, 28], [true, 23], [false, 57], [true, 36], [false, 31], [false, 57], [false, 25], [true, 25], [false, 21],
]
## How far from it they may be (years): 2, and the rounding of the ages above.
const AGE_SLACK := 2.5


func test_one_chosen_person_a_passenger() -> void:
	assert_eq(PassengerLooks.LOOKS.size(), ShuttleCabin.SEATED.size() + ShuttleCabin.STANDING.size())
	assert_eq(PassengerLooks.LOOKS.size(), PLACES.size())
	var seen: Dictionary = {}
	for i in PassengerLooks.LOOKS.size():
		var text: String = PassengerLooks.LOOKS[i]
		assert_false(seen.has(text), "passenger %d is someone else than the others" % i)
		seen[text] = true
		var who: CharacterAppearance = CharacterAppearance.decode(text)
		assert_not_null(who, "passenger %d's look reads" % i)
		if who == null:
			continue
		assert_eq(who.is_female(), PLACES[i][0], "passenger %d's sex" % i)
		assert_almost_eq(who.years(), float(PLACES[i][1]), AGE_SLACK, "passenger %d's age" % i)


func test_each_sits_in_their_place() -> void:
	var shuttle: Node3D = autofree(Node3D.new())
	ShuttleCabin._seat_passengers(shuttle)
	var figures: Array[Node] = shuttle.get_node(^"Passengers").get_children()
	assert_eq(figures.size(), PLACES.size())
	for i in figures.size():
		var who: CharacterAppearance = (figures[i] as Mannequin).appearance()
		assert_eq(who.encode(), CharacterAppearance.decode(PassengerLooks.LOOKS[i]).encode(), "passenger %d" % i)


func test_no_chosen_look_is_the_random_one() -> void:
	var figure: Mannequin = autofree(MannequinScene.instantiate())
	figure.name = "Miner03"
	assert_eq(figure.appearance().encode(), CharacterAppearance.from_uuid("Miner03").encode())
	figure.look_seed = "someone"
	assert_eq(figure.appearance().encode(), CharacterAppearance.from_uuid("someone").encode())
	figure.look = PassengerLooks.LOOKS[0]
	assert_eq(figure.appearance().encode(), CharacterAppearance.decode(PassengerLooks.LOOKS[0]).encode())


## A cabin with [param places] taken by passengers, an eye at [param eye] and the two parts that make them live: the lines, then the
## gazes, as the intro has them.
func _cabin(places: Array[Vector3], eye: Vector3) -> Node3D:
	var cabin: Node3D = add_child_autofree(Node3D.new())
	var group := Node3D.new()
	group.name = "Passengers"
	cabin.add_child(group)
	for i in places.size():
		var figure: Mannequin = MannequinScene.instantiate()
		figure.look = PassengerLooks.LOOKS[i]
		figure.clip = &"Sitting_Idle"
		figure.position = places[i]
		figure.set_meta(ShuttleCabin.META_SEAT_Z, places[i].z)
		group.add_child(figure)
	var camera := Camera3D.new()
	cabin.add_child(camera)
	camera.position = eye
	for part: String in ["passenger_lines", "passenger_gaze"]:
		var node: Node3D = (load("res://levels/intro_shuttle/%s.gd" % part) as GDScript).new()
		node.set(&"camera", camera)
		if part == "passenger_lines":
			node.set(&"active", func() -> bool: return true)
		cabin.add_child(node)
	return cabin


# Was (2026-12-25): the gazes looked for the face where it is not, and no line was ever said by a face: nobody turned to who spoke.
func test_the_passenger_who_speaks_is_heard_and_looked_at() -> void:
	var cabin: Node3D = _cabin([Vector3.ZERO, Vector3(0.0, 0.0, 1.2), Vector3(0.0, 0.0, 6.0)], Vector3(0.9, 1.2, -0.2))
	var figures: Array[Node] = cabin.get_node(^"Passengers").get_children()
	cabin.get_node(^"PassengerLines")._process(1.0 / 60.0)
	cabin.get_node(^"PassengerGaze")._process(1.0 / 60.0)
	var gazes: Dictionary = cabin.get_node(^"PassengerGaze")._gazes
	for i in 3:
		var face: FaceLife = figures[i].get_node(^"Puppet/FaceLife")
		assert_eq((gazes[figures[i]] as BodyGaze).face, face, "passenger %d's gaze has its face" % i)
		assert_eq(face.is_speaking(), i == 0, "the nearest to the eye says its line")
		assert_eq((gazes[figures[i]] as BodyGaze).is_speaking(), i == 0)
		assert_eq((figures[i].get_node(^"Puppet/HumanAppearance") as HumanAppearance).face_life, i < 2, "alive near the eye alone")
	var key: String = "%%INTRO_NPC_LINE_1"
	assert_ne(MouthSpeech.sounds_of(tr(key)), MouthSpeech.sounds_of(key))
	assert_eq((figures[0].get_node(^"Puppet/FaceLife") as FaceLife)._line, MouthSpeech.sounds_of(tr(key)), "it says the words, not their key")


# Was (2026-12-25): the live heads of the passengers walked past stayed in video memory for the whole game, some 10 MB each.
func test_the_intro_s_living_faces_are_not_kept() -> void:
	var cabin: Node3D = _cabin([Vector3.ZERO, Vector3(0.0, 0.0, 6.0)], Vector3(0.9, 1.2, -0.2))
	var plain: int = 7
	HumanMeshCache._store(plain, HumanBuilder.Baked.new())
	HumanMeshCache._store(HumanMeshCache.key_of(plain, true), HumanBuilder.Baked.new())
	cabin.get_node(^"PassengerGaze").free()
	assert_false(HumanMeshCache._done.keys().any(func(key: int) -> bool: return (key & HumanMeshCache.LIVE_KEY) != 0))
	assert_false(HumanMeshCache._lru.any(func(key: int) -> bool: return (key & HumanMeshCache.LIVE_KEY) != 0))
	assert_true(HumanMeshCache._done.has(plain), "the bodies stay, whoever wears them next")
	HumanMeshCache._done.erase(plain)
	HumanMeshCache._lru.erase(plain)


func test_a_seated_figure_s_hands_are_laid_on_its_thighs() -> void:
	var seated: Mannequin = MannequinScene.instantiate()
	seated.clip = &"Sitting_Idle"
	var standing: Mannequin = MannequinScene.instantiate()
	for figure: Mannequin in [seated, standing]:
		figure.look = PassengerLooks.LOOKS[0]
		add_child_autofree(figure)
		(figure.get_node("Puppet/HumanAppearance") as HumanAppearance).set_appearance_now(figure.appearance())
	assert_null(standing._hands, "a figure on its feet needs none")
	assert_not_null(seated._hands)
	if seated._hands == null:
		return
	var skeleton: Skeleton3D = seated._hands.get_skeleton()
	assert_eq(seated._hands._lap, skeleton.get_meta(&"lap"), "measured on the body it was given")
	# The gaze turns the chest, and comes later: the hands reach from where it leaves the shoulders.
	var gaze: Node3D = autofree((load("res://levels/intro_shuttle/passenger_gaze.gd") as GDScript).new())
	var added: BodyGaze = gaze._add_gaze(seated)
	assert_lt(added.get_index(), seated._hands.get_index(), "the hands after the gaze")
