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


func test_a_voice_is_wanted_in_range_only() -> void:
	assert_true(LIVEKIT_AUDIO.wants_voice(10.0, false))
	assert_false(LIVEKIT_AUDIO.wants_voice(LIVEKIT_AUDIO.HEAR_UNTIL_M + 1.0, true))


func test_the_edge_of_the_range_does_not_flicker() -> void:
	var between: float = (LIVEKIT_AUDIO.HEAR_WITHIN_M + LIVEKIT_AUDIO.HEAR_UNTIL_M) * 0.5
	assert_true(LIVEKIT_AUDIO.wants_voice(between, true), "heard: kept")
	assert_false(LIVEKIT_AUDIO.wants_voice(between, false), "not heard: not asked for yet")


func test_a_voice_plays_on_its_speakers_body() -> void:
	var body := Node3D.new()
	add_child_autofree(body)
	_agent.players_list[ALICE] = body
	assert_null(_voice._find_player_node(ALICE), "Horizon has not named her: nobody to hear")
	_voice.allow_participant(ALICE, ALICE)
	assert_same(_voice._find_player_node(ALICE), body)


func test_a_player_met_again_is_found_again() -> void:
	_voice.allow_participant(ALICE, ALICE)
	var body := Node3D.new()
	add_child(body)
	_agent.players_list[ALICE] = body
	body.free()  # gone, and the list still holds it
	assert_null(_voice._find_player_node(ALICE))
	var next := Node3D.new()
	add_child_autofree(next)
	_agent.players_list[ALICE] = next
	assert_same(_voice._find_player_node(ALICE), next, "no second word from Horizon needed")


func test_a_forbidden_voice_has_no_body() -> void:
	var body := Node3D.new()
	add_child_autofree(body)
	_agent.players_list[ALICE] = body
	_voice.allow_participant(ALICE, ALICE)
	_voice.forbid_participant(ALICE)
	assert_null(_voice._find_player_node(ALICE))


func test_a_late_speaker_catches_up_a_little() -> void:
	assert_eq(VoiceSpeaker.catch_up(VoiceSpeaker.LEAD_S), 1.0, "on time: the voice as it is")
	assert_eq(VoiceSpeaker.catch_up(0.0), 1.0, "short of voice: never slowed")
	assert_almost_eq(VoiceSpeaker.catch_up(1.0), 1.0 + VoiceSpeaker.CATCH_UP_MAX, 0.0001)


func test_in_a_crowd_the_nearest_are_heard() -> void:
	var kept: Dictionary = LIVEKIT_AUDIO.nearest({"a": 30.0, "b": 5.0, "c": 10.0}, {}, 2)
	assert_eq_deep(kept, {"b": true, "c": true})
	kept = LIVEKIT_AUDIO.nearest({"a": 10.0, "b": 11.0}, {"b": true}, 1)
	assert_eq_deep(kept, {"b": true})  # heard already, and about as near: not swapped
