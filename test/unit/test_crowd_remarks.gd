extends GutTest
## CrowdRemarks: when a citizen has a word for the player; TalkLine: what may be said at the press of a key.

const REMARKS := preload("res://scenes/_universe/characters/crowd/crowd_remarks.gd")


func test_a_citizen_speaks_up_when_run_into_at_the_siren_and_at_night() -> void:
	assert_eq(REMARKS.about(0.7, 4.0, false, 12.0), REMARKS.BUMPED)
	assert_eq(REMARKS.about(0.7, 1.0, false, 12.0), [], "walked past")
	assert_eq(REMARKS.about(0.7, 40.0, false, 12.0), [], "in a vehicle, or moved by the game")
	assert_eq(REMARKS.about(5.0, 1.0, true, 12.0), REMARKS.SIREN)
	assert_eq(REMARKS.about(9.0, 1.0, true, 23.0), [])
	assert_eq(REMARKS.about(2.0, 1.0, false, 23.0), REMARKS.NIGHT)
	assert_eq(REMARKS.about(2.0, 1.0, false, 14.0), [])


func test_a_digit_says_a_choice_until_something_is_written() -> void:
	var line := TalkLine.new()
	add_child_autofree(line)
	watch_signals(line)
	line.open("", TalkLine.TO_A_STRANGER)
	var two := InputEventKey.new()
	two.physical_keycode = KEY_2
	two.pressed = true
	line._on_key(two)
	assert_signal_emitted_with_parameters(line, "submitted", [tr("%%TALK_ASK_WORK")])
	line.field.text = "J'ai "
	line._on_key(two)
	assert_signal_emit_count(line, "submitted", 1, "a digit of the sentence")
	var nine := InputEventKey.new()
	nine.physical_keycode = KEY_9
	assert_eq(TalkLine.choice_of(nine, 4), -1)


func test_what_is_offered_is_translated() -> void:
	for key: String in TalkLine.TO_A_STRANGER + TalkLine.TO_AN_ACQUAINTANCE + REMARKS.BUMPED + REMARKS.SIREN + REMARKS.NIGHT:
		assert_ne(tr(key), key)
