extends GutTest
## PlayerSpeech: what is a new line, and the texts of the game itself.


func test_the_same_words_replicated_twice_are_one_line() -> void:
	var speech := PlayerSpeech.new(null, Callable())
	add_child_autofree(speech)
	assert_false(speech._is_said_again("Salut."))
	assert_true(speech._is_said_again("Salut."))
	assert_false(speech._is_said_again("Ça va ?"))
	speech._last_line_ms -= int(PlayerSpeech.SAME_LINE_S * 1000.0) + 1
	assert_false(speech._is_said_again("Ça va ?"), "said again later: a new line")


func test_the_mark_is_shown_only_with_the_tag_and_while_speaking() -> void:
	var speech := PlayerSpeech.new(null, Callable())
	add_child_autofree(speech)
	var layer := CanvasLayer.new()
	add_child_autofree(layer)
	speech.make_mark(layer)
	var tag := Label.new()
	layer.add_child(tag)
	speech.place_mark(tag)
	assert_false(speech._mark.visible, "silent")
	speech._speak("Salut.", "", false)
	speech.place_mark(tag)
	assert_true(speech._mark.visible)
	speech.place_mark(null)
	assert_false(speech._mark.visible, "too far, or behind us")


func test_a_guard_is_known_by_the_uniform_anybody_else_is_a_stranger() -> void:
	var speech := PlayerSpeech.new(null, Callable())
	add_child_autofree(speech)
	assert_eq(speech.stranger(), "%%CHAT_SOMEONE")
	speech.stands_for = { "c": 1, "r": CrowdStatus.WORKER }
	assert_eq(speech.stranger(), "%%CHAT_SOMEONE")
	speech.stands_for = { "c": 1, "r": CrowdStatus.GUARD }
	assert_eq(speech.stranger(), "%%CROWD_GUARD")
