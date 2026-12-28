class_name VoiceRadio
extends RefCounted
## The DataPad's two radio channels, as a chain of command: the squad's, where all its members speak, and the
## command's, where the leaders of a corporation's squads speak with its officers (service-social says who is on
## them). Hold a channel's key to speak on it: its players hear us wherever they are, and those around us as ever.
##
## Who speaks on which is said by a few bytes sent through the voice room to the players of the channel only; the
## room says who they really come from. The voice is the one track everybody has (livekit.gd). CLIENT.

enum { SQUAD, COMMAND }

const NONE: int = -1
## key: its action. field: its name in the service's answer. pan: the ear it comes to, so that two channels
## can be told apart without a word on the screen.
const CHANNELS: Array[Dictionary] = [
	{"key": &"voice_radio_squad", "field": "squad", "pan": -0.6, "label": "%%RADIO_SQUAD", "none": "%%RADIO_NO_SQUAD"},
	{"key": &"voice_radio_command", "field": "command", "pan": 0.6, "label": "%%RADIO_COMMAND",
			"none": "%%RADIO_NO_COMMAND"},
]
const TOPIC: String = "radio"
## Said again this often (s) while we speak, for who has just arrived; believed for that long.
const REPEAT_S: float = 1.0
const BELIEVED_S: float = 3.0
## The channel stays open this long (s) after its key: the last word is on its way.
const TAIL_S: float = 0.25
## The members are asked for again when this old (s), as we speak; and no sooner than the second for a voice
## that says it is on a channel of ours and is not known to be.
const STALE_S: float = 60.0
const ASK_AGAIN_S: float = 10.0

static var _current: VoiceRadio = null

## The channel whose key is held, NONE for none: what the HUD shows, whether or not we are on it.
var held: int = NONE
## Sends a word to some players: (word: String, to: PackedStringArray). livekit.gd's, or a test's.
var say: Callable = Callable()
var _members: Array[Dictionary] = [{}, {}]  # per channel, its players but us: id -> true
var _claims: Dictionary = {}  # who says they speak: id -> [channel, seconds left]
var _tail_s: float = 0.0
var _repeat_s: float = 0.0
var _age_s: float = INF
var _asking: bool = false
var _again: bool = false


static func current() -> VoiceRadio:
	if _current == null:
		_current = VoiceRadio.new()
	return _current


## Whether anybody can be on [param channel] with us.
func has(channel: int) -> bool:
	return channel != NONE and not _members[channel].is_empty()


## The channel we are speaking on, NONE for none.
func on_air() -> int:
	return held if has(held) else NONE


## Those speaking on a channel of ours now: id -> channel.
func speakers() -> Dictionary:
	var out: Dictionary = {}
	for id: String in _claims:
		if _members[_claims[id][0]].has(id):
			out[id] = _claims[id][0]
	return out


## [param word] came from [param player_id]: the number of the channel they speak on, anything else when they stopped.
## True when that changes who is heard.
func hear(player_id: String, word: String) -> bool:
	var before: Dictionary = speakers()
	if word in ["0", "1"]:
		_claims[player_id] = [int(word), BELIEVED_S]
		if not _members[int(word)].has(player_id) and _age_s > ASK_AGAIN_S:
			refresh()  # somebody new, or nobody of ours: the service says
	else:
		_claims.erase(player_id)
	return speakers() != before


## [param delta] seconds went by with the key of [param key] held (NONE for none).
func tick(delta: float, key: int) -> void:
	_age_s += delta
	for id: String in _claims.keys():
		_claims[id][1] -= delta
		if _claims[id][1] <= 0.0:
			_claims.erase(id)
	if key != NONE:
		_tail_s = TAIL_S
	else:
		_tail_s -= delta
	var next: int = key if key != NONE else (held if _tail_s > 0.0 else NONE)
	_repeat_s -= delta
	if next == held and (next == NONE or _repeat_s > 0.0):
		return
	if next != held and has(held):
		_tell(held, "-")
	held = next
	_repeat_s = REPEAT_S
	if has(held):
		_tell(held, str(held))
	if held != NONE and _age_s > STALE_S:
		refresh()


func _tell(channel: int, word: String) -> void:
	if say.is_valid():
		say.call(word, PackedStringArray(_members[channel].keys()))


## Ask the service again who is on our channels. What was known stays when it does not answer.
func refresh() -> void:
	if _asking:
		_again = true  # what is on its way may be from before the change
		return
	_asking = true
	var answer: Dictionary = await PlayerServices.my_radio(ActiveCorporation.chosen())
	_asking = false
	_age_s = 0.0
	if answer.get("ok", false) and answer.get("data") is Dictionary:
		learn(answer["data"], PlayerServices.player_id())
	if _again:
		_again = false
		refresh()


## Take in the service's answer, [param own] being our own id.
func learn(channels: Dictionary, own: String) -> void:
	for i: int in CHANNELS.size():
		_members[i].clear()
		var channel: Variant = channels.get(CHANNELS[i].field)
		if channel is Dictionary:
			for id: Variant in (channel as Dictionary).get("members", []):
				if str(id) != own:
					_members[i][str(id)] = true


## Leaving the game: nothing of it goes to the next one.
func forget() -> void:
	learn({}, "")
	_claims.clear()
	held = NONE
	say = Callable()
	_age_s = INF
