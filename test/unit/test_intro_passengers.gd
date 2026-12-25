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
