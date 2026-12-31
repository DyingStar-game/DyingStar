extends GutTest
## How far our voice carries, as the HUD shows it (VoiceReachIndicator).

var _shown: VoiceReachIndicator


func before_each() -> void:
	_shown = VoiceReachIndicator.new()
	add_child_autofree(_shown)


func test_every_reach_has_its_wave_and_its_own_colour() -> void:
	assert_eq(VoiceReachIndicator.COLORS.size(), VoiceReach.TABLE.size())
	assert_eq(VoiceReachIndicator.WAVES, VoiceReach.TABLE.size())
	for a: int in VoiceReach.TABLE.size():
		for b: int in a:
			assert_ne(VoiceReachIndicator.COLORS[a], VoiceReachIndicator.COLORS[b])


func test_a_change_is_said_with_its_distance_then_only_the_shout_keeps_its_name() -> void:
	for reach: int in VoiceReach.TABLE.size():
		_shown.show_reach(reach, 4.0, true)
		assert_string_contains(_shown._name.text, "4 m")
		assert_string_contains(_shown._name.text, tr(VoiceReach.TABLE[reach].label))
		_shown._announcing.custom_step(VoiceReachIndicator.ANNOUNCED_S + VoiceReachIndicator.FADE_S + 0.1)
		assert_eq(_shown._name.text != "", reach == VoiceReach.SHOUT)
		assert_eq(_shown._name.scale, Vector2.ONE)


func test_nothing_is_said_when_nothing_changed() -> void:
	_shown.show_reach(VoiceReach.SPEAK, 30.0, false)
	assert_eq(_shown._name.text, "")


func test_the_radio_does_not_hide_the_reach() -> void:
	_shown.show_reach(VoiceReach.SHOUT, 150.0, false)
	_shown.show_radio("squad")
	assert_eq(_shown._radio.text, "squad")
	assert_ne(_shown._name.text, "")
	_shown.show_radio("")
	assert_eq(_shown._radio.text, "")
