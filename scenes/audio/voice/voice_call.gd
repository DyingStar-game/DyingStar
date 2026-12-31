class_name VoiceCall
extends RefCounted
## A call from one DataPad to another: ringing, answered, over. One at a time, between two contacts. The words
## of it travel as private messages (ChatNetwork.call_word: the broker says who really sent them, and lets
## contacts only); the voice is the one of the room everybody is in, asked for whatever the distance while
## TALKING (livekit.gd). CLIENT.

signal changed
## It is over: [param reason] is the text to show the player (a translation key taking the other's name).
signal over(peer_id: String, reason: String)

enum State { IDLE, CALLING, RINGING, TALKING }

const RING_S: float = 30.0
## The other's voice missing from the room for this long (s): their game stopped without hanging up.
const LOST_S: float = 15.0
## And this long when the room says that they left: time for a game that joins it again, no more.
const LEFT_S: float = 3.0

## The longest delay a call may be given (s).
const DELAY_MAX_S: float = 10.0

## How late (s) the other's voice reaches us, each way: to try what the distance of light, or too many relays,
## would do to a conversation. 0, but for `call_delay_s` in client.ini.
static var delay_s: float = clampf(ClientConfig.get_float("call_delay_s", 0.0), 0.0, DELAY_MAX_S)
static var _current: VoiceCall = null

var state: State = State.IDLE
var peer: String = ""
## Says a word ("ring", "accept", "end", "busy") to a player; whether it went out. ChatNetwork's, but in tests.
var say: Callable = ChatNetwork.publish_call_word
var _waited_s: float = 0.0


static func current() -> VoiceCall:
	if _current == null:
		_current = VoiceCall.new()
		ChatNetwork.call_word.connect(_current.hear)
	return _current


## Who we are talking to, "" when to nobody.
static func on_the_line() -> String:
	return _current.peer if _current != null and _current.state == State.TALKING else ""


## Call [param player_id]. False when it cannot be: a call is under way, or the messenger is not connected.
func dial(player_id: String) -> bool:
	if state != State.IDLE or player_id == "" or not say.call(player_id, "ring"):
		return false
	_go(State.CALLING, player_id)
	return true


func answer() -> void:
	if state == State.RINGING and say.call(peer, "accept"):
		_go(State.TALKING, peer)


## Hang up, decline, or give up calling.
func hang_up() -> void:
	if state != State.IDLE:
		say.call(peer, "end")
		_go(State.IDLE, "")


## [param word] came from [param player_id].
func hear(player_id: String, word: String) -> void:
	if player_id != peer or state == State.IDLE:
		if word == "ring" and not VoiceMutes.is_muted(player_id):  # silenced: rings out, and they learn nothing
			if state == State.IDLE:
				_go(State.RINGING, player_id)
			else:
				say.call(player_id, "busy")
		return
	match word:
		"ring":
			if state == State.CALLING:  # we called each other
				say.call(peer, "accept")
				_go(State.TALKING, peer)
			elif state == State.TALKING:  # their game started again
				_go(State.RINGING, peer)
		"accept":
			if state == State.CALLING:
				_go(State.TALKING, peer)
		"busy":
			if state == State.CALLING:
				_end("%%CALL_BUSY")
		"end":
			match state:
				State.CALLING:
					_end("%%CALL_DECLINED")
				State.RINGING:
					_end("%%CALL_MISSED")
				_:
					_end("%%CALL_ENDED")


## The voice room says that [param player_id] left it: their game stopped, or joins again.
func left(player_id: String) -> void:
	if state == State.TALKING and player_id == peer:
		_waited_s = maxf(_waited_s, LOST_S - LEFT_S)


## [param delta] seconds went by; [param peer_in_room]: whether the other's voice can be had.
func tick(delta: float, peer_in_room: bool) -> void:
	match state:
		State.IDLE:
			return
		State.TALKING:
			_waited_s = 0.0 if peer_in_room else _waited_s + delta
			if _waited_s > LOST_S:
				_end("%%CALL_ENDED")
		State.CALLING:
			_waited_s += delta
			if _waited_s > RING_S:
				say.call(peer, "end")
				_end("%%CALL_NO_ANSWER")
		State.RINGING:
			_waited_s += delta
			if _waited_s > RING_S + 5.0:  # theirs ends first; this is for a game that stopped
				_end("%%CALL_MISSED")


func _go(next: State, with: String) -> void:
	state = next
	peer = with
	_waited_s = 0.0
	changed.emit()


func _end(reason: String) -> void:
	var was: String = peer
	_go(State.IDLE, "")
	over.emit(was, reason)
