extends GutTest
## Whispering, speaking, shouting (VoiceReach), and silencing somebody for oneself (VoiceMutes).

const ALICE := "11111111-1111-4111-8111-111111111111"
const BOB := "22222222-2222-4222-8222-222222222222"

var _silenced_before: PackedStringArray


class FakeNpc extends Node3D:
	var is_npc: bool = true


func before_each() -> void:
	_silenced_before = VoiceMutes.silenced()
	VoiceMutes.clear()
	VoiceMutes.set_blocked([])


func after_each() -> void:
	VoiceMutes.clear()
	for id: String in _silenced_before:
		VoiceMutes.toggle(id)
	VoiceMutes.set_blocked([])


func test_each_reach_carries_further_than_the_one_before() -> void:
	for i in range(1, VoiceReach.TABLE.size()):
		assert_gt(VoiceReach.TABLE[i].range_m, VoiceReach.TABLE[i - 1].range_m)
		assert_gt(VoiceReach.TABLE[i].near_m, VoiceReach.TABLE[i - 1].near_m)
	assert_eq(VoiceReach.next(VoiceReach.SHOUT), VoiceReach.WHISPER, "and round again")


func test_what_a_client_sends_is_a_reach_or_plain_speech() -> void:
	assert_eq(VoiceReach.valid(2.0), VoiceReach.SHOUT, "a number, once through JSON")
	for sent: Variant in [null, "2", 7, -1, 0.5, {}]:
		assert_eq(VoiceReach.valid(sent), VoiceReach.SPEAK, str(sent))


func test_a_whisper_stops_where_speech_goes_on() -> void:
	var speaker := VoiceSpeaker.new()
	add_child_autofree(speaker)
	assert_eq(speaker.max_distance, VoiceReach.TABLE[VoiceReach.SPEAK].range_m)
	speaker.reach_as(VoiceReach.WHISPER)
	assert_eq(speaker.max_distance, VoiceReach.TABLE[VoiceReach.WHISPER].range_m)
	var space := SoundPath.new()
	space.carried = false
	speaker.hear_as(space)
	assert_eq(speaker.max_distance, VoiceReach.MAX_M, "on the radio, even a whisper")
	speaker.hear_as(SoundPath.new())
	assert_eq(speaker.max_distance, VoiceReach.TABLE[VoiceReach.WHISPER].range_m, "back in the air")


func test_silenced_until_silenced_again() -> void:
	assert_true(VoiceMutes.toggle(ALICE))
	assert_true(VoiceMutes.is_muted(ALICE))
	assert_false(VoiceMutes.is_muted(BOB))
	assert_false(VoiceMutes.toggle(ALICE))
	assert_false(VoiceMutes.is_muted(ALICE))


func test_the_blocked_are_silent_whatever_the_key_says() -> void:
	VoiceMutes.set_blocked([BOB])
	assert_true(VoiceMutes.is_muted(BOB))
	VoiceMutes.clear()
	assert_true(VoiceMutes.is_muted(BOB))


func test_the_one_looked_at() -> void:
	var bodies: Dictionary = {}
	for at: Array in [[ALICE, Vector3(0, 0, -5)], [BOB, Vector3(1.5, 0, -5)], ["far", Vector3(0, 0, -40)]]:
		var body := Node3D.new()
		body.position = at[1]
		add_child_autofree(body)
		bodies[at[0]] = body
	var eye := Vector3(0, 1.6, 0)
	assert_eq(VoiceMutes.aimed(bodies, eye, Vector3.FORWARD, Vector3.UP), ALICE)
	assert_eq(VoiceMutes.aimed(bodies, eye, Vector3(1.5, 0, -5), Vector3.UP), BOB)
	assert_eq(VoiceMutes.aimed(bodies, eye, Vector3.BACK, Vector3.UP), "", "behind us")


func test_an_npc_does_not_hide_the_player_behind_them() -> void:
	var npc := FakeNpc.new()
	npc.position = Vector3(0, 0, -4)
	add_child_autofree(npc)
	var body := Node3D.new()
	body.position = Vector3(0.5, 0, -5)
	add_child_autofree(body)
	assert_eq(VoiceMutes.aimed({"npc": npc, BOB: body}, Vector3(0, 1.2, 0), Vector3.FORWARD, Vector3.UP), BOB)


func test_the_two_keys_can_be_found_and_changed() -> void:
	var general: Dictionary = MenuConfig.labels_of(MenuConfig.ACTION_GROUPS["%%KM_GROUP_GENERAL"])
	for action: String in ["voice_reach", "voice_mute_player"]:
		assert_true(InputMap.has_action(action), action)
		assert_true(general.has(action), action)


func test_a_whisper_stays_under_a_voice_however_near() -> void:
	var speaker := VoiceSpeaker.new()
	add_child_autofree(speaker)
	assert_eq(speaker.max_db, 0.0)
	speaker.reach_as(VoiceReach.WHISPER)
	assert_almost_eq(speaker.max_db, float(VoiceReach.TABLE[VoiceReach.WHISPER].db), 0.001)
	assert_lt(speaker.max_db, 0.0)
	var suit := SoundPath.new()
	suit.carried = false
	speaker.hear_as(suit)
	assert_eq(speaker.max_db, 0.0, "the suit's radio does not care")
