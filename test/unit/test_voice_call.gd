extends GutTest
## A call from one DataPad to another (VoiceCall): two of them wired to each other, no broker.

const ALICE := "11111111-1111-4111-8111-111111111111"
const BOB := "22222222-2222-4222-8222-222222222222"
const CAROL := "33333333-3333-4333-8333-333333333333"

var _alice: VoiceCall
var _bob: VoiceCall
var _said: Array = []


func before_each() -> void:
	VoiceMutes.set_blocked([])
	_said = []
	_alice = VoiceCall.new()
	_bob = VoiceCall.new()
	_alice.say = func(to: String, word: String) -> bool: return _carry(ALICE, to, word)
	_bob.say = func(to: String, word: String) -> bool: return _carry(BOB, to, word)


func after_each() -> void:
	VoiceMutes.set_blocked([])


func _carry(from: String, to: String, word: String) -> bool:
	_said.append([from, to, word])
	if to == ALICE:
		_alice.hear.call_deferred(from, word)
	elif to == BOB:
		_bob.hear.call_deferred(from, word)
	return true


func _arrive() -> void:
	await get_tree().process_frame
	await get_tree().process_frame


func test_a_call_answered_then_hung_up() -> void:
	watch_signals(_alice)
	assert_true(_alice.dial(BOB))
	await _arrive()
	assert_eq(_bob.state, VoiceCall.State.RINGING)
	assert_eq(_bob.peer, ALICE)
	_bob.answer()
	await _arrive()
	assert_eq(_alice.state, VoiceCall.State.TALKING)
	assert_eq(_bob.state, VoiceCall.State.TALKING)
	_bob.hang_up()
	await _arrive()
	assert_eq(_alice.state, VoiceCall.State.IDLE)
	assert_signal_emitted_with_parameters(_alice, "over", [BOB, "%%CALL_ENDED"])


func test_calling_each_other_is_one_call() -> void:
	_alice.dial(BOB)
	_bob.dial(ALICE)
	await _arrive()
	await _arrive()
	assert_eq(_alice.state, VoiceCall.State.TALKING)
	assert_eq(_bob.state, VoiceCall.State.TALKING)


func test_a_third_finds_the_line_busy_and_cannot_end_the_call() -> void:
	_alice.dial(BOB)
	await _arrive()
	_bob.answer()
	await _arrive()
	_bob.hear(CAROL, "ring")
	assert_eq(_said.back(), [BOB, CAROL, "busy"])
	for word: String in ["end", "accept", "busy", "nonsense"]:
		_bob.hear(CAROL, word)
	assert_eq(_bob.state, VoiceCall.State.TALKING)
	assert_eq(_bob.peer, ALICE)


func test_nobody_answers() -> void:
	watch_signals(_alice)
	watch_signals(_bob)
	_alice.dial(BOB)
	await _arrive()
	_alice.tick(VoiceCall.RING_S + 1.0, false)
	await _arrive()
	assert_signal_emitted_with_parameters(_alice, "over", [BOB, "%%CALL_NO_ANSWER"])
	assert_signal_emitted_with_parameters(_bob, "over", [ALICE, "%%CALL_MISSED"])


func test_the_other_game_stopped() -> void:
	_alice.dial(BOB)
	_alice.hear(BOB, "accept")
	_alice.tick(VoiceCall.LOST_S - 1.0, false)
	_alice.tick(1.0, true)
	_alice.tick(VoiceCall.LOST_S - 1.0, false)
	assert_eq(_alice.state, VoiceCall.State.TALKING, "a hole in the link is no end")
	_alice.tick(2.0, false)
	assert_eq(_alice.state, VoiceCall.State.IDLE)


func test_the_line_is_free_soon_after_the_other_left_the_room() -> void:
	_alice.dial(BOB)
	_alice.hear(BOB, "accept")
	_alice.left("somebody else")
	_alice.tick(VoiceCall.LEFT_S + 0.1, false)
	assert_eq(_alice.state, VoiceCall.State.TALKING)
	_alice.tick(0.1, true)
	_alice.left(BOB)
	_alice.tick(VoiceCall.LEFT_S - 0.1, false)
	assert_eq(_alice.state, VoiceCall.State.TALKING, "they may join it again")
	_alice.tick(0.1, true)
	_alice.left(BOB)
	_alice.tick(VoiceCall.LEFT_S + 0.1, false)
	assert_eq(_alice.state, VoiceCall.State.IDLE)


func test_the_blocked_do_not_ring() -> void:
	VoiceMutes.set_blocked([ALICE])
	_bob.hear(ALICE, "ring")
	assert_eq(_bob.state, VoiceCall.State.IDLE)
	assert_eq(_said, [], "and are told nothing")


func test_no_messenger_no_call() -> void:
	_alice.say = func(_to: String, _word: String) -> bool: return false
	assert_false(_alice.dial(BOB))
	assert_eq(_alice.state, VoiceCall.State.IDLE)


func test_a_word_of_a_call_is_no_message() -> void:
	var before: String = Globals.player_uuid
	Globals.player_uuid = ALICE
	var me: String = ChatNetwork._my_id()
	assert_eq(me, ALICE)
	watch_signals(ChatNetwork)
	ChatNetwork._on_broker_message("chat/dm/%s/%s" % [BOB, me], '{"call": "end"}')
	assert_signal_emitted_with_parameters(ChatNetwork, "call_word", [BOB, "end"])
	assert_signal_not_emitted(ChatNetwork, "message_received")
	ChatNetwork._on_broker_message("chat/global", '{"call": "ring"}')
	assert_signal_emit_count(ChatNetwork, "call_word", 1, "never from a public channel")
	Globals.player_uuid = before


func test_the_bar_offers_to_answer_only_when_it_rings() -> void:
	var call: VoiceCall = VoiceCall.current()
	var before: Callable = call.say
	call.say = func(_to: String, _word: String) -> bool: return true
	var bar := CallBar.new()
	add_child_autofree(bar)
	assert_false(bar.visible)
	call.hear(BOB, "ring")
	assert_true(bar.visible)
	assert_true(bar._answer.visible)
	call.answer()
	assert_false(bar._answer.visible)
	assert_eq(VoiceCall.on_the_line(), BOB)
	call.hang_up()
	assert_false(bar.visible)
	assert_eq(VoiceCall.on_the_line(), "")
	call.say = before
