extends GutTest
## The microphone as the others get it (VoiceMic).

const RATE := 48000.0


## [param seconds] of a tone of RMS [param level_db], in pieces as a game frame captures them.
func _feed(mic: VoiceMic, level_db: float, seconds: float, gated: bool) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var peak: float = db_to_linear(level_db) * sqrt(2.0)
	for _piece in int(seconds * 50.0):
		var frames := PackedVector2Array()
		frames.resize(960)
		for i in 960:
			frames[i] = Vector2.ONE * peak * sin(i * TAU / 96.0)
		out.append_array(mic.feed(frames, gated))
	return out


func test_a_faint_microphone_is_raised_and_a_loud_one_lowered() -> void:
	for level_db: float in [-32.0, -12.0]:
		var mic := VoiceMic.new(RATE)
		_feed(mic, level_db, 5.0, false)
		assert_almost_eq(level_db + mic.gain_db, VoiceMic.TARGET_DB, 1.0, "from %d dB" % level_db)


func test_noise_alone_is_never_raised() -> void:
	var mic := VoiceMic.new(RATE)
	_feed(mic, -58.0, 5.0, false)
	assert_eq(mic.gain_db, 0.0)


func test_an_open_microphone_is_silent_until_someone_speaks() -> void:
	var mic := VoiceMic.new(RATE)
	assert_eq(_feed(mic, -58.0, 1.0, true).size(), 0)
	var sent: int = _feed(mic, -25.0, 0.1, true).size()
	assert_gt(sent, int(0.2 * RATE), "with what came just before the word")
	assert_gt(_feed(mic, -58.0, 0.3, true).size(), 0, "a pause between two words")
	_feed(mic, -58.0, 1.0, true)
	assert_eq(_feed(mic, -58.0, 0.5, true).size(), 0)


func test_a_held_key_sends_everything() -> void:
	assert_eq(_feed(VoiceMic.new(RATE), -58.0, 1.0, false).size(), int(RATE))


func test_a_shout_never_clips() -> void:
	var mic := VoiceMic.new(RATE)
	mic.gain_db = 15.0
	for sample: float in _feed(mic, -6.0, 0.04, false):
		if absf(sample) > 1.0:
			fail_test("clipped")
			return
	pass_test("rounded")
