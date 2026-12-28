extends GutTest
## The DataPad's two radio channels (VoiceRadio): who is on them, who speaks, and what is said to whom.

const ALICE := "11111111-1111-4111-8111-111111111111"
const BOB := "22222222-2222-4222-8222-222222222222"
const CAROL := "33333333-3333-4333-8333-333333333333"
const LIVEKIT_AUDIO := preload("res://scenes/audio/livekit.gd")

var _radio: VoiceRadio
var _said: Array = []


func before_each() -> void:
	_said = []
	_radio = VoiceRadio.new()
	_radio.say = func(word: String, to: PackedStringArray) -> void: _said.append([word, Array(to)])
	_radio.learn({"squad": {"id": "s", "members": [ALICE, BOB]}, "command": {"id": "c", "members": [ALICE, CAROL]}}, ALICE)
	_radio._age_s = 0.0


func test_a_channel_opens_and_closes_for_its_players_only() -> void:
	_radio.tick(0.01, VoiceRadio.SQUAD)
	assert_eq(_radio.on_air(), VoiceRadio.SQUAD)
	_radio.tick(0.01, VoiceRadio.SQUAD)
	assert_eq_deep(_said, [["0", [BOB]]])
	_radio.tick(0.01, VoiceRadio.NONE)
	assert_eq(_radio.on_air(), VoiceRadio.SQUAD, "the last word is on its way")
	_radio.tick(VoiceRadio.TAIL_S, VoiceRadio.NONE)
	assert_eq(_radio.on_air(), VoiceRadio.NONE)
	assert_eq(_said.back(), ["-", [BOB]])


func test_from_one_channel_to_the_other() -> void:
	_radio.tick(0.01, VoiceRadio.SQUAD)
	_radio.tick(0.01, VoiceRadio.COMMAND)
	assert_eq_deep(_said, [["0", [BOB]], ["-", [BOB]], ["1", [CAROL]]])


func test_said_again_for_who_arrives() -> void:
	_radio.tick(0.01, VoiceRadio.SQUAD)
	_radio.tick(VoiceRadio.REPEAT_S, VoiceRadio.SQUAD)
	assert_eq(_said.size(), 2)


func test_with_no_channel_nothing_is_said() -> void:
	_radio.learn({"squad": null, "command": {"id": "c", "members": [ALICE]}}, ALICE)
	for channel: int in [VoiceRadio.SQUAD, VoiceRadio.COMMAND]:
		_radio.tick(0.01, channel)
		assert_eq(_radio.held, channel, "the HUD says so")
		assert_eq(_radio.on_air(), VoiceRadio.NONE)
	assert_eq(_said, [])


func test_only_the_players_of_the_channel_are_heard_on_it() -> void:
	assert_true(_radio.hear(BOB, "0"))
	assert_eq_deep(_radio.speakers(), {BOB: VoiceRadio.SQUAD})
	assert_false(_radio.hear(BOB, "0"), "again: nothing new")
	assert_false(_radio.hear(CAROL, "0"), "of the command, not of our squad")
	assert_true(_radio.hear(CAROL, "1"))
	assert_true(_radio.hear(BOB, "-"))
	assert_eq_deep(_radio.speakers(), {CAROL: VoiceRadio.COMMAND})
	_radio.tick(VoiceRadio.BELIEVED_S + 0.1, VoiceRadio.NONE)
	assert_eq(_radio.speakers(), {}, "their game stopped without a word")
	for word: String in ["", "7", "-1", "nonsense"]:
		assert_false(_radio.hear(BOB, word))


func test_somebody_new_is_heard_once_the_service_knows_them() -> void:
	_radio.hear("newcomer", "0")
	assert_eq(_radio.speakers(), {})
	_radio.learn({"squad": {"members": [ALICE, "newcomer"]}, "command": null}, ALICE)
	assert_eq_deep(_radio.speakers(), {"newcomer": VoiceRadio.SQUAD})


func test_each_channel_has_its_key_and_its_ear() -> void:
	var general: Dictionary = MenuConfig.labels_of(MenuConfig.ACTION_GROUPS["%%KM_GROUP_GENERAL"])
	for channel: Dictionary in VoiceRadio.CHANNELS:
		assert_true(InputMap.has_action(channel.key), channel.key)
		assert_true(general.has(String(channel.key)), channel.key)
	assert_lt(VoiceRadio.CHANNELS[VoiceRadio.SQUAD].pan * VoiceRadio.CHANNELS[VoiceRadio.COMMAND].pan, 0.0)
	var speaker := VoiceSpeaker.new(48000.0, 0.0, -0.6)
	add_child_autofree(speaker)
	var bus: int = AudioServer.get_bus_index(speaker.bus)
	var last: AudioEffect = AudioServer.get_bus_effect(bus, AudioServer.get_bus_effect_count(bus) - 1)
	assert_true(last is AudioEffectPanner)
