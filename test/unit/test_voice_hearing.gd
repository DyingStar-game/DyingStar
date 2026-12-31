extends GutTest
## Who is heard, and from where: Horizon names the players we may hear, livekit.gd asks for their voice
## while their body is in our world and in range (develop until 2026-12-28 lost a voice for good as soon as
## its player had left once, and played every voice on the listener's own body).

const LIVEKIT_AUDIO := preload("res://scenes/audio/livekit.gd")
const ALICE := "11111111-1111-4111-8111-111111111111"

class FakeAgent extends Node:
	var players_list: Dictionary = {}

var _voice: Node
var _agent: FakeAgent
var _agent_before: Variant


func before_each() -> void:
	_agent_before = NetworkOrchestrator.network_agent
	_agent = FakeAgent.new()
	add_child_autofree(_agent)
	NetworkOrchestrator.network_agent = _agent
	_voice = autofree(LIVEKIT_AUDIO.new())  # out of the tree: it never joins a room


func after_each() -> void:
	NetworkOrchestrator.network_agent = _agent_before


func test_a_voice_is_wanted_within_its_reach_only() -> void:
	for row: Dictionary in VoiceReach.TABLE:
		assert_true(LIVEKIT_AUDIO.wants_voice(row.range_m, row.range_m, false))
		assert_false(LIVEKIT_AUDIO.wants_voice(row.range_m * 1.3, row.range_m, true))


func test_the_edge_of_the_range_does_not_flicker() -> void:
	assert_true(LIVEKIT_AUDIO.wants_voice(35.0, 30.0, true), "heard: kept")
	assert_false(LIVEKIT_AUDIO.wants_voice(35.0, 30.0, false), "not heard: not asked for yet")


func test_a_voice_plays_on_its_speakers_body() -> void:
	var body := Node3D.new()
	add_child_autofree(body)
	_agent.players_list[ALICE] = body
	assert_same(_voice._find_player_node(ALICE), body, "without a word from Horizon")


func test_a_player_met_again_is_found_again() -> void:
	var body := Node3D.new()
	add_child(body)
	_agent.players_list[ALICE] = body
	body.free()  # gone, and the list still holds it
	assert_null(_voice._find_player_node(ALICE))
	var next := Node3D.new()
	add_child_autofree(next)
	_agent.players_list[ALICE] = next
	assert_same(_voice._find_player_node(ALICE), next)


func test_a_forbidden_voice_has_no_body() -> void:
	var body := Node3D.new()
	add_child_autofree(body)
	_agent.players_list[ALICE] = body
	_voice.forbid_participant(ALICE)
	assert_null(_voice._find_player_node(ALICE))
	_voice.allow_participant(ALICE)
	assert_same(_voice._find_player_node(ALICE), body, "allowed again")


func test_a_late_speaker_catches_up_a_little() -> void:
	assert_eq(VoiceSpeaker.catch_up(VoiceSpeaker.LEAD_S), 1.0, "on time: the voice as it is")
	assert_eq(VoiceSpeaker.catch_up(0.0), 1.0, "short of voice: never slowed")
	assert_almost_eq(VoiceSpeaker.catch_up(1.0), 1.0 + VoiceSpeaker.CATCH_UP_MAX, 0.0001)


func test_in_a_crowd_the_nearest_are_heard() -> void:
	var kept: Dictionary = LIVEKIT_AUDIO.nearest({"a": 30.0, "b": 5.0, "c": 10.0}, {}, 2)
	assert_eq_deep(kept, {"b": true, "c": true})
	kept = LIVEKIT_AUDIO.nearest({"a": 10.0, "b": 11.0}, {"b": true}, 1)
	assert_eq_deep(kept, {"b": true})  # heard already, and about as near: not swapped


func test_a_voice_taken_away_and_given_back() -> void:
	assert_false(_voice.use_token("same", true), "a token more, nothing new")
	assert_true(_voice.use_token("listens", false))
	assert_false(_voice.may_speak)
	assert_eq(_voice.livekit_token, "listens", "that of the next time it joins")
	assert_false(_voice.use_token("listens again", false))
	assert_true(_voice.use_token("speaks", true))
	assert_true(_voice.may_speak)


func test_a_delayed_voice_keeps_its_delay() -> void:
	var speaker := VoiceSpeaker.new(48000.0, 2.0)
	add_child_autofree(speaker)
	var waiting: float = (speaker._capacity - speaker._playback.get_frames_available()) / 48000.0
	assert_almost_eq(waiting, 2.0 + VoiceSpeaker.LEAD_S, 0.05, "as much silence first")
	assert_gt(speaker._capacity / 48000.0, waiting + 0.1, "with room for a stall")
	assert_eq(VoiceSpeaker.catch_up(waiting, speaker._lead_s), 1.0, "and does not hurry to lose it")


func test_a_room_that_resumes_for_ever_is_lost() -> void:
	# LiveKit's server stopped for a second (2026-12-28): the room said "reconnecting" from then on, without a voice.
	assert_true(LIVEKIT_AUDIO.is_lost(LiveKitRoom.STATE_DISCONNECTED, 0.0))
	assert_false(LIVEKIT_AUDIO.is_lost(LiveKitRoom.STATE_CONNECTED, 0.0))
	assert_false(LIVEKIT_AUDIO.is_lost(LiveKitRoom.STATE_RECONNECTING, LIVEKIT_AUDIO.RESUME_MAX_S - 1.0), "it may resume")
	assert_true(LIVEKIT_AUDIO.is_lost(LiveKitRoom.STATE_RECONNECTING, LIVEKIT_AUDIO.RESUME_MAX_S + 1.0))
