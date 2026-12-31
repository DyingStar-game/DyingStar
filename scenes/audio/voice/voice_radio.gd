class_name VoiceRadio
extends RefCounted
## The DataPad's two radios. Each is tuned to one channel among those we are on: our squad's, the command's, those
## our corporation made (service-social says which, and who hears and speaks on each). Hold a radio's key to speak on
## its channel: its players hear us wherever they are, and those around us as ever.
##
## Who speaks on which channel is said by a few bytes sent through the voice room to the players of that channel only;
## the room says who they really come from. The voice is the one track everybody has (livekit.gd). CLIENT.
##
## A channel is a Dictionary: {id, kind, name, members, speakers}, the last two being player ids. Whatever has channels
## of its own (a ship's intercom, one day) offers them under its name with [method offer], and they are tuned to and
## heard like the others.

## The channels or their players changed: what is on show about them is out of date.
signal learned

const NONE: int = -1
## The radios. key: its action. pan: the ear it comes to, so that two channels can be told apart without a word on
## the screen. first: the kind of channel it is on until the player tunes it.
const RADIOS: Array[Dictionary] = [
	{"key": &"voice_radio_1", "pan": -0.6, "first": "squad"},
	{"key": &"voice_radio_2", "pan": 0.6, "first": "command"},
]
## The source of the channels that come from service-social.
const SERVICE: StringName = &"service"
## The kind of those a corporation made: there are many of them, told apart by their id. Of any other kind there is
## one at a time, and a radio stays on it when the squad or the corporation is another.
const KIND_CORPORATION: String = "corporation"
const KIND_NAMES: Dictionary = {"squad": "%%RADIO_SQUAD", "command": "%%RADIO_COMMAND"}
## Tuned to nothing.
const OFF: String = "off"
const SECTION: String = "audio"
const SETTING: String = "radio_%d"

const TOPIC: String = "radio"
const OVER: String = "-"
## The longest word there is: a channel's id.
const WORD_MAX: int = 36
## Said again this often (s) while we speak, for who has just arrived; believed for that long.
const REPEAT_S: float = 1.0
const BELIEVED_S: float = 3.0
## The channel stays open this long (s) after its key: the last word is on its way.
const TAIL_S: float = 0.25
## The channels are asked for again when this old (s), as we speak; and no sooner than the second for a voice
## that says it is on one of ours and is not known to be.
const STALE_S: float = 60.0
const ASK_AGAIN_S: float = 10.0

static var _current: VoiceRadio = null

## The radio whose key is held, NONE for none: what the HUD shows, whether or not it can be spoken on.
var held: int = NONE
## Sends a word to some players: (word: String, to: PackedStringArray). livekit.gd's, or a test's.
var say: Callable = Callable()
var _own: String = ""
var _known: bool = false  # the service has answered: a channel that is not there is gone, not late
var _sources: Dictionary = {}  # source -> its channels
var _claims: Dictionary = {}  # who says they speak: id -> [channel id, seconds left]
var _air: Dictionary = {}  # the channel we speak on, empty for none
var _tail_s: float = 0.0
var _repeat_s: float = 0.0
var _age_s: float = INF
var _asking: bool = false
var _again: bool = false


static func current() -> VoiceRadio:
	if _current == null:
		_current = VoiceRadio.new()
	return _current


# ------------------------------------------------------------------------ channels

## Every channel we can tune to, in the order they are offered.
func channels() -> Array:
	var out: Array = []
	for source: StringName in _sources:
		out.append_array(_sources[source])
	return out


## [param source] has these channels, [param theirs], for us now, in place of those it had; none to take them back.
func offer(source: StringName, theirs: Array) -> void:
	_sources[source] = theirs
	if theirs.is_empty():
		_sources.erase(source)
	learned.emit()


## What a radio keeps of the channel it is tuned to (see KIND_CORPORATION).
static func key_of(channel: Dictionary) -> String:
	var kind: String = str(channel.get("kind", ""))
	return str(channel.get("id", "")) if kind == KIND_CORPORATION else kind


static func name_of(channel: Dictionary) -> String:
	var kind: String = str(channel.get("kind", ""))
	return TranslationServer.translate(KIND_NAMES[kind]) if KIND_NAMES.has(kind) else str(channel.get("name", ""))


## The channel [param radio] is on, empty for none. One the player chose and is not on any more (deleted, their rank
## taken off it, another corporation active) leaves the radio without a channel, never on another they did not choose;
## the choice is kept, for when it comes back.
func tuned(radio: int) -> Dictionary:
	if radio == NONE:
		return {}
	var wanted: String = _chosen(radio)
	if wanted == "":
		wanted = RADIOS[radio].first
	for channel: Dictionary in channels():
		if key_of(channel) == wanted:
			return channel
	return {}


## Whether [param radio] is without a channel because the one the player chose is not there for them now. Not said
## before the service has answered once.
func is_lost(radio: int) -> bool:
	return _known and not _chosen(radio) in ["", OFF] and tuned(radio).is_empty()


## What the player tuned [param radio] to, there or not: a key, OFF, or "" when they never did.
static func _chosen(radio: int) -> String:
	return str(SettingsManager.config.get_value(SECTION, SETTING % radio, ""))


## Put [param radio] on the channel of that [param key] (see [method key_of]), or OFF.
func tune(radio: int, key: String) -> void:
	SettingsManager.config.set_value(SECTION, SETTING % radio, key)
	SettingsManager.save_settings()
	learned.emit()


## Whether we may speak on [param channel], alone there or not.
func may_speak(channel: Dictionary) -> bool:
	return (channel.get("speakers", []) as Array).has(_own)


## Those who hear [param channel], but us.
func others(channel: Dictionary) -> Array:
	return (channel.get("members", []) as Array).filter(func(id: Variant) -> bool: return str(id) != _own)


## What the HUD says of [param radio].
func text(radio: int) -> String:
	var channel: Dictionary = tuned(radio)
	var what: String
	if channel.is_empty():
		what = TranslationServer.translate("%%RADIO_LOST" if is_lost(radio) else "%%RADIO_OFF")
	else:
		what = name_of(channel)
		if not may_speak(channel):
			what += " - " + TranslationServer.translate("%%RADIO_LISTEN_ONLY")
		elif others(channel).is_empty():
			what += " - " + TranslationServer.translate("%%RADIO_ALONE")
	return TranslationServer.translate("%%RADIO_N") % [radio + 1, what]


# ------------------------------------------------------------------------ voices

## Whether we are speaking on a channel somebody hears.
func on_air() -> bool:
	return not _air.is_empty()


## Those speaking now on the channels our radios are on: id -> radio.
func speakers() -> Dictionary:
	var out: Dictionary = {}
	for radio: int in RADIOS.size():
		var channel: Dictionary = tuned(radio)
		for id: String in _claims:
			if _claims[id][0] == channel.get("id") and not out.has(id) and (channel.speakers as Array).has(id):
				out[id] = radio
	return out


## [param word] came from [param player_id]: the id of the channel they speak on, or OVER. True when that changes who
## is heard.
func hear(player_id: String, word: String) -> bool:
	var before: Dictionary = speakers()
	if word == OVER:
		_claims.erase(player_id)
	elif word.length() <= WORD_MAX:
		_claims[player_id] = [word, BELIEVED_S]
		var known: bool = channels().any(func(channel: Dictionary) -> bool:
			return channel.get("id") == word and (channel.speakers as Array).has(player_id))
		if not known and _age_s > ASK_AGAIN_S:
			refresh()  # somebody new, or nobody of ours: the service says
	return speakers() != before


## [param delta] seconds went by with the key of [param radio] held (NONE for none).
func tick(delta: float, radio: int) -> void:
	_age_s += delta
	for id: String in _claims.keys():
		_claims[id][1] -= delta
		if _claims[id][1] <= 0.0:
			_claims.erase(id)
	_tail_s = TAIL_S if radio != NONE else _tail_s - delta
	if radio != NONE or _tail_s <= 0.0:
		held = radio
	var next: Dictionary = tuned(held)
	if not may_speak(next) or others(next).is_empty():
		next = {}
	_repeat_s -= delta
	if next.get("id") != _air.get("id"):
		_tell(_air, OVER)
		_repeat_s = 0.0
	_air = next
	if _repeat_s <= 0.0 and on_air():
		_repeat_s = REPEAT_S
		_tell(_air, str(_air.id))
	if held != NONE and _age_s > STALE_S:
		refresh()


func _tell(channel: Dictionary, word: String) -> void:
	if say.is_valid() and not channel.is_empty():
		say.call(word, PackedStringArray(others(channel)))


# ------------------------------------------------------------------------ the service

## Ask the service again which channels we are on. What was known stays when it does not answer.
func refresh() -> void:
	if _asking:
		_again = true  # what is on its way may be from before the change
		return
	_asking = true
	var answer: Dictionary = await PlayerServices.my_radio(ActiveCorporation.chosen())
	_asking = false
	_age_s = 0.0
	if answer.get("ok", false):
		learn(ServicePage.items_of(answer, "channels"), PlayerServices.player_id())
	if _again:
		_again = false
		refresh()


## Take in the service's channels, [param own] being our own id.
func learn(theirs: Array, own: String) -> void:
	_own = own
	_known = true
	offer(SERVICE, theirs)


## Leaving the game: nothing of it goes to the next one.
func forget() -> void:
	_known = false
	_sources.clear()
	_claims.clear()
	_air = {}
	held = NONE
	say = Callable()
	_age_s = INF
