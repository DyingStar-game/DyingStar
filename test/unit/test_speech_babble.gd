extends GutTest
## An NPC's mouth follows the words it says (SpeechBabble).


func _end(syllables: Array) -> float:
	return syllables[-1][0] + syllables[-1][1]


func test_a_sentence_takes_the_time_to_say_it() -> void:
	var short := SpeechBabble.plan("Oui.")
	assert_eq(short.size(), 2)
	var long := SpeechBabble.plan("Le dépôt est derrière la mairie, juste après la grande antenne.")
	assert_between(_end(long), 2.5, 6.0)
	assert_eq(long, SpeechBabble.plan("Le dépôt est derrière la mairie, juste après la grande antenne."))
	assert_eq(SpeechBabble.plan("... !"), [], "nothing to say")
	assert_eq(SpeechBabble.plan(""), [])


func test_it_breathes_at_the_punctuation() -> void:
	var syllables := SpeechBabble.plan("Oui, oui")
	assert_almost_eq(float(syllables[2][0]) - float(syllables[1][0]) - float(syllables[1][1]), SpeechBabble.COMMA_S, 0.001)
	var between: float = syllables[2][0] - SpeechBabble.COMMA_S * 0.5
	assert_eq(SpeechBabble.level_at(syllables, between), 0.0, "mouth shut while it breathes")
	assert_gt(SpeechBabble.level_at(syllables, syllables[0][1] * 0.5), 0.5)


func test_the_mouth_moves_then_rests() -> void:
	var puppet := Node3D.new()
	add_child_autofree(puppet)
	var face := FaceLife.new()
	face.name = "FaceLife"
	face.set_process(false)
	puppet.add_child(face)
	var babble := SpeechBabble.new()
	puppet.add_child(babble)
	babble.say("Bonjour.")
	babble.say("Ça va ?")
	babble.set_process(false)
	var loudest := 0.0
	var steps := 0
	while babble.is_talking() and steps < 400:
		babble._process(0.02)
		loudest = maxf(loudest, face.voice_level)
		steps += 1
	assert_gt(loudest, 0.5)
	assert_between(steps * 0.02, 0.7, 2.5)
	assert_eq(face.voice_level, 0.0)
