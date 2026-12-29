extends GutTest
## An avatar's gestures and what it has in its hands (CharacterAnimator): a door worked or a ledge climbed while nobody saw the
## body is not played when it is seen again, and a tool is on the belt while an emote has the hands.


## What the animator asks of a Player here.
class Body:
	extends Node3D
	var emote_key: String = ""
	var vault_key: String = ""
	var mining_tool: MiningTool = null
	var repair_held: RepairToolHeld = null


var _body: Body
var _animator: CharacterAnimator


func before_each() -> void:
	_body = Body.new()
	add_child_autofree(_body)
	_animator = autofree(CharacterAnimator.new())
	_animator._player = _body


# Was (2026-12-25): the body turned to a door it had worked behind our back, up to minutes before.
func test_what_was_worked_or_climbed_unseen_is_not_played_late() -> void:
	_animator.set_dormant(true)
	_body.emote_key = BodyHands.REACH_EMOTE
	_body.vault_key = "vault:climb_1m:1.0:4"
	_animator.set_dormant(false)
	assert_eq(_body.emote_key, _animator._emote_seen, "nothing left to start")
	assert_eq(_body.vault_key, _animator._vault_seen)
	_body.emote_key = BodyHands.REACH_EMOTE
	assert_ne(_body.emote_key, _animator._emote_seen, "the next one, before our eyes, is played")


func test_what_goes_on_is_still_shown() -> void:
	_animator.set_dormant(true)
	_body.emote_key = "sit"
	_animator.set_dormant(false)
	assert_ne(_body.emote_key, _animator._emote_seen, "it sat down unseen: it sits")
	# In bed: the bed is worked like a door, and the emote under way is the bed's.
	_animator._lying_shown = true
	_animator._start_emote("lay")
	var phase: int = _animator._emote_phase
	_animator.set_dormant(true)
	_body.emote_key = BodyHands.REACH_EMOTE
	_animator.set_dormant(false)
	assert_eq(int(_animator._emote_phase), phase, "it lies there still")


# Was (2026-12-25): the hands waved, and the drill hung in the air where they had held it.
func test_a_tool_is_on_the_belt_while_an_emote_has_the_hands() -> void:
	var drill: MiningTool = autofree(MiningTool.new())
	drill._perforator = autofree(Node3D.new())
	drill._equipped = true
	_body.mining_tool = drill
	var wrench := RepairToolHeld.new()
	_body.add_child(wrench)
	wrench.setup(_body)
	wrench.show_held(true)
	_body.repair_held = wrench
	assert_true(drill.in_hand() and wrench.in_hand() != null, "both out")
	_animator._emote_phase = CharacterAnimator.EmotePhase.HOLD
	_animator._emote_key = "wave"
	assert_true(_animator._emote_takes_hands())
	_animator._hold_tools(not _animator._emote_takes_hands())
	assert_false(drill.in_hand(), "nobody holds it")
	assert_null(wrench.in_hand())
	drill.is_perforating = true
	assert_true(drill.in_hand(), "at work it is held, whatever else")
	drill.is_perforating = false
	_animator._emote_key = BodyHands.REACH_EMOTE
	assert_false(_animator._emote_takes_hands(), "a button out of reach: the hands keep the tool")
	_animator._emote_phase = CharacterAnimator.EmotePhase.NONE
	_animator._emote_key = "wave"
	assert_false(_animator._emote_takes_hands(), "it is over")
	_animator._hold_tools(true)
	assert_true(drill.in_hand() and wrench.in_hand() != null, "back in the hands")
