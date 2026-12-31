extends GutTest
## The DataPad's two radios (VoiceRadio): what they are tuned to, who is heard, and what is said to whom.

const ALICE := "11111111-1111-4111-8111-111111111111"
const BOB := "22222222-2222-4222-8222-222222222222"
const CAROL := "33333333-3333-4333-8333-333333333333"
const SQUAD := {"id": "s", "kind": "squad", "name": "Alpha", "members": [ALICE, BOB], "speakers": [ALICE, BOB]}
const COMMAND := {"id": "c", "kind": "command", "name": "Exil", "members": [ALICE, CAROL], "speakers": [ALICE, CAROL]}
const MINING := {"id": "m", "kind": "corporation", "name": "Mining", "members": [ALICE, BOB, CAROL], "speakers": [CAROL]}

var _radio: VoiceRadio
var _said: Array = []
var _before: Array = []


func before_each() -> void:
	_before = []
	for radio: int in 2:
		_before.append(SettingsManager.config.get_value(VoiceRadio.SECTION, VoiceRadio.SETTING % radio, ""))
		SettingsManager.config.set_value(VoiceRadio.SECTION, VoiceRadio.SETTING % radio, null)
	_said = []
	_radio = VoiceRadio.new()
	_radio.say = func(word: String, to: PackedStringArray) -> void: _said.append([word, Array(to)])
	_radio.learn([SQUAD, COMMAND, MINING], ALICE)
	_radio._age_s = 0.0


func after_each() -> void:
	for radio: int in 2:
		SettingsManager.config.set_value(VoiceRadio.SECTION, VoiceRadio.SETTING % radio, _before[radio])
	SettingsManager.save_settings()


func test_the_squad_and_the_command_until_tuned() -> void:
	assert_eq(_radio.tuned(0).id, "s")
	assert_eq(_radio.tuned(1).id, "c")
	_radio.tune(1, "m")
	assert_eq(_radio.tuned(1).id, "m")
	_radio.tune(0, VoiceRadio.OFF)
	assert_eq(_radio.tuned(0), {})


func test_a_radio_stays_on_the_squad_whichever_it_is() -> void:
	_radio.tune(1, VoiceRadio.key_of(SQUAD))
	_radio.learn([SQUAD.merged({"id": "another"}, true)], ALICE)
	assert_eq(_radio.tuned(1).id, "another")


func test_a_chosen_channel_that_is_gone_leaves_none() -> void:
	# Deleted under them, the radio went to the command: they would have spoken there without having chosen it.
	_radio.tune(1, "m")
	_radio.learn([SQUAD, COMMAND], ALICE)
	assert_eq(_radio.tuned(1), {})
	assert_string_contains(_radio.text(1), tr("%%RADIO_LOST"))
	_radio.tick(0.01, 1)
	assert_false(_radio.on_air())
	assert_eq(_said, [], "the key sends nothing")
	assert_eq(_radio.tuned(0).id, "s", "never tuned: on its first one")
	_radio.learn([SQUAD, COMMAND, MINING], ALICE)
	assert_eq(_radio.tuned(1).id, "m", "back on it when it returns")


func test_a_chosen_channel_is_not_gone_before_the_service_answers() -> void:
	_radio.tune(1, "m")
	_radio.forget()
	assert_eq(_radio.tuned(1), {})
	assert_false(_radio.is_lost(1))
	assert_string_contains(_radio.text(1), tr("%%RADIO_OFF"))
	_radio.learn([SQUAD, COMMAND, MINING], ALICE)
	assert_eq(_radio.tuned(1).id, "m")


func test_a_channel_opens_and_closes_for_its_players_only() -> void:
	_radio.tick(0.01, 0)
	_radio.tick(0.01, 0)
	assert_true(_radio.on_air())
	assert_eq(_said, [["s", [BOB]]])
	_radio.tick(0.01, VoiceRadio.NONE)
	assert_true(_radio.on_air(), "the last word is on its way")
	_radio.tick(VoiceRadio.TAIL_S, VoiceRadio.NONE)
	assert_false(_radio.on_air())
	assert_eq(_said.back(), ["-", [BOB]])


func test_from_one_radio_to_the_other() -> void:
	_radio.tick(0.01, 0)
	_radio.tick(0.01, 1)
	assert_eq(_said, [["s", [BOB]], ["-", [BOB]], ["c", [CAROL]]])


func test_said_again_for_who_arrives() -> void:
	_radio.tick(0.01, 0)
	_radio.tick(VoiceRadio.REPEAT_S, 0)
	assert_eq(_said, [["s", [BOB]], ["s", [BOB]]])


func test_nothing_is_said_with_no_channel_nobody_there_or_no_right_to_speak() -> void:
	_radio.tune(1, "m")
	_radio.tick(0.01, 1)
	_radio.learn([SQUAD.merged({"members": [ALICE], "speakers": [ALICE]}, true)], ALICE)
	_radio.tick(0.01, 0)
	_radio.tick(0.01, 1)
	assert_eq(_radio.held, 1, "the HUD says why")
	assert_false(_radio.on_air())
	assert_eq(_said, [])


func test_only_who_may_speak_on_our_channels_is_heard() -> void:
	assert_true(_radio.hear(BOB, "s"))
	assert_eq(_radio.speakers(), {BOB: 0})
	assert_false(_radio.hear(BOB, "s"), "again: nothing new")
	assert_false(_radio.hear(CAROL, "s"), "not of our squad")
	assert_false(_radio.hear(CAROL, "m"), "neither radio is on it")
	_radio.tune(1, "m")
	assert_eq(_radio.speakers(), {BOB: 0, CAROL: 1})
	assert_true(_radio.hear(BOB, "m"), "he left the squad's, and may only listen there")
	assert_eq(_radio.speakers(), {CAROL: 1})
	_radio.tick(VoiceRadio.BELIEVED_S + 0.1, VoiceRadio.NONE)
	assert_eq(_radio.speakers(), {}, "their game stopped without a word")
	for word: String in ["", "-", "nonsense", "x".repeat(99)]:
		assert_false(_radio.hear(BOB, word))


func test_both_radios_on_one_channel_give_one_voice() -> void:
	_radio.tune(1, VoiceRadio.key_of(SQUAD))
	_radio.hear(BOB, "s")
	assert_eq(_radio.speakers(), {BOB: 0})


func test_somebody_new_is_heard_once_the_service_knows_them() -> void:
	_radio.hear("newcomer", "s")
	assert_eq(_radio.speakers(), {})
	_radio.learn([SQUAD.merged({"speakers": [ALICE, "newcomer"]}, true)], ALICE)
	assert_eq(_radio.speakers(), {"newcomer": 0})


func test_another_source_brings_its_channels_and_takes_them_back() -> void:
	var intercom: Dictionary = {"id": "i", "kind": "ship", "name": "Bridge", "members": [ALICE, BOB], "speakers": [BOB]}
	_radio.offer(&"ship", [intercom])
	_radio.tune(1, "ship")
	_radio.learn([SQUAD], ALICE)
	assert_eq(_radio.tuned(1).id, "i", "the service has no say in it")
	assert_true(_radio.hear(BOB, "i"))
	_radio.offer(&"ship", [])
	assert_eq(_radio.tuned(1), {})


func test_each_radio_has_its_key_and_its_ear() -> void:
	var general: Dictionary = MenuConfig.labels_of(MenuConfig.ACTION_GROUPS["%%KM_GROUP_GENERAL"])
	for radio: Dictionary in VoiceRadio.RADIOS:
		assert_true(InputMap.has_action(radio.key), radio.key)
		assert_true(general.has(String(radio.key)), radio.key)
	assert_lt(VoiceRadio.RADIOS[0].pan * VoiceRadio.RADIOS[1].pan, 0.0)
	var speaker := VoiceSpeaker.new(48000.0, 0.0, -0.6)
	add_child_autofree(speaker)
	var bus: int = AudioServer.get_bus_index(speaker.bus)
	var last: AudioEffect = AudioServer.get_bus_effect(bus, AudioServer.get_bus_effect_count(bus) - 1)
	assert_true(last is AudioEffectPanner)


func test_the_hud_says_what_the_radio_is_on() -> void:
	assert_string_contains(_radio.text(0), tr("%%RADIO_SQUAD"))
	_radio.tune(1, "m")
	assert_string_contains(_radio.text(1), "Mining")
	assert_string_contains(_radio.text(1), tr("%%RADIO_LISTEN_ONLY"))
	_radio.tune(1, VoiceRadio.OFF)
	assert_string_contains(_radio.text(1), tr("%%RADIO_OFF"))
