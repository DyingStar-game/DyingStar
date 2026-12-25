extends GutTest
## What the lips say (MouthSpeech): from a line of text, and from how a voice sounds.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_mouth_speech.gd -gexit

## The level of each band (dB under the voice's loudest) of a few sounds, as 24 actors say them (RAVDESS, their mean).
const OH: Array = [-10.0, -11.0, -7.0, -7.0, -14.0, -30.0, -28.0, -36.0, -47.0]  # the vowel of "dogs"
const EE: Array = [-10.0, -4.0, -8.0, -29.0, -31.0, -21.0, -25.0, -33.0, -43.0]  # the one of "kids"
const DOOR: Array = [-11.0, -9.0, -10.0, -24.0, -33.0, -42.0, -43.0, -49.0, -54.0]
const BEE: Array = [-6.0, -10.0, -20.0, -33.0, -39.0, -40.0, -44.0, -50.0, -55.0]  # the lips shut of "by"
const HISS: Array = [-45.0, -45.0, -45.0, -45.0, -42.0, -36.0, -28.0, -20.0, -17.0]
const SILENCE: Array = [-55.0, -55.0, -55.0, -55.0, -55.0, -55.0, -55.0, -55.0, -55.0]


func _lips(bands: Array, loudest: float = 0.0) -> Dictionary:
	var weights: PackedFloat32Array = MouthSpeech.of_bands(PackedFloat32Array(bands), loudest)
	var out: Dictionary = {}
	for k in weights.size():
		out[MouthSpeech.SHAPES[k]] = weights[k]
	return out


func test_every_sound_moves_life_shapes_within_their_reach() -> void:
	var names: Array = HumanBuilder.LIFE_SHAPES.map(func(shape: Array) -> StringName: return shape[0])
	for shape: StringName in MouthSpeech.SHAPES:
		assert_has(names, shape)
	for sound: String in MouthSpeech.SOUNDS:
		assert_eq((MouthSpeech.SOUNDS[sound] as Array).size(), MouthSpeech.SHAPES.size(), sound)
		for weight: float in MouthSpeech.SOUNDS[sound]:
			assert_between(weight, 0.0, 1.0)
	for letters: String in MouthSpeech.LETTERS:
		for sound in String(MouthSpeech.LETTERS[letters]):
			assert_true(MouthSpeech.SOUNDS.has(sound), "%s is said %s" % [letters, sound])
	for sound in MouthSpeech.MURMUR:
		assert_true(MouthSpeech.SOUNDS.has(sound), "and murmured %s" % sound)


func test_lines_are_spelled_as_they_are_said() -> void:
	assert_eq(MouthSpeech.sounds_of("Bateau"), "maso")
	assert_eq(MouthSpeech.sounds_of("moon"), "mus")
	assert_eq(MouthSpeech.sounds_of("Photo"), "foso")
	assert_eq(MouthSpeech.sounds_of("chou, fou."), "ju,fu.")
	assert_eq(MouthSpeech.sounds_of("are"), "ar", "an e that ends a word is not said")
	assert_eq(MouthSpeech.sounds_of("l'été"), "lese")
	assert_eq(MouthSpeech.sounds_of(""), "")
	assert_eq(MouthSpeech.sounds_of("  ...  "), "...")
	assert_gt(MouthSpeech.sounds_of("Привет, как дела?").length(), 8, "another script moves the lips too")
	assert_gt(MouthSpeech.sounds_of("你好 42").length(), 4)


func test_a_line_takes_the_time_people_take() -> void:
	# The two lines RAVDESS' actors say, in 1.6 s.
	for line: String in ["Kids are talking by the door", "Dogs are sitting by the door"]:
		assert_between(MouthSpeech.duration(MouthSpeech.sounds_of(line)), 1.3, 2.0, line)
	var sounds: String = MouthSpeech.sounds_of("mama")
	assert_eq(MouthSpeech.at(sounds, 0.0)[MouthSpeech.CLOSED], 1.0)
	assert_eq(MouthSpeech.at(sounds, 0.1)[MouthSpeech.CLOSED], 0.0)
	assert_gt(MouthSpeech.at(sounds, 0.1)[MouthSpeech.JAW], 0.3)
	assert_true(MouthSpeech.at(sounds, 5.0).is_empty(), "said")
	assert_true(MouthSpeech.at("", 0.0).is_empty())


func test_a_voice_shapes_the_lips() -> void:
	var oh: Dictionary = _lips(OH)
	var ee: Dictionary = _lips(EE)
	var door: Dictionary = _lips(DOOR)
	var bee: Dictionary = _lips(BEE)
	var hiss: Dictionary = _lips(HISS)
	assert_gt(oh[&"jaw_open"], 0.25, "an open vowel")
	assert_gt(oh[&"jaw_open"], 2.0 * ee[&"jaw_open"])
	assert_gt(oh[&"mouth_round"], 0.3)
	assert_gt(ee[&"mouth_wide"], 0.15, "spread")
	assert_lt(ee[&"mouth_round"], 0.2)
	assert_gt(door[&"mouth_round"], 0.35, "rounded, hardly open")
	assert_lt(door[&"jaw_open"], 0.15)
	assert_gt(bee[&"mouth_closed"], 0.6, "the lips meet")
	assert_lt(bee[&"jaw_open"], 0.05)
	assert_lt(oh[&"mouth_closed"], 0.1)
	assert_gt(hiss[&"teeth_shown"], 0.2)
	for weight: float in _lips(SILENCE).values():
		assert_almost_eq(weight, 0.0, 0.01)


func test_a_voice_is_heard_against_its_loudest() -> void:
	# The same voice three times as far: the same lips.
	var near: Dictionary = _lips(OH)
	var far: Dictionary = _lips(OH.map(func(level: float) -> float: return level - 20.0), -20.0)
	for shape: StringName in near:
		assert_almost_eq(far[shape], near[shape], 0.02)
	assert_eq(MouthSpeech.of_bands(PackedFloat32Array(), 0.0).size(), MouthSpeech.SHAPES.size(), "nothing heard yet")


func test_the_meter_hears_the_bands_of_a_sound() -> void:
	assert_eq(VoiceMeter.BAND_EDGES.size(), VoiceMeter.BAND_COUNT + 1)
	assert_true(VoiceMeter.bands(null).is_empty())
	var speaker := AudioStreamPlayer.new()
	add_child_autofree(speaker)
	assert_true(VoiceMeter.bands(speaker).is_empty(), "not metered")
	VoiceMeter.level(speaker)
	assert_true(VoiceMeter.bands(speaker).is_empty(), "its analyser has just been put on")
	var bus: int = AudioServer.get_bus_index(speaker.bus)
	assert_eq(AudioServer.get_bus_effect_count(bus), 1)
	assert_eq(VoiceMeter.bands(speaker).size(), VoiceMeter.BAND_COUNT)
	assert_eq(AudioServer.get_bus_effect_count(bus), 1, "one analyser, however often it is read")
	VoiceMeter.release(speaker)
	assert_eq(VoiceMeter.metered_count(), 0)
