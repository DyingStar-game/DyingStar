class_name PlayerSpeech
extends Node
## CLIENT: what a body says, and, for our own, whom we speak to and what we hear. A child of its PlayerClient, which hands
## it the replicated properties. Words are read in the subtitles (Subtitles) and kept in the chat; a body that speaks has
## a mark over its head, and an NPC moves its lips (SpeechBabble).

const CrowdTalk := preload("res://scenes/_universe/characters/crowd/crowd_talk.gd")
const Acquaintances := preload("res://scenes/player/acquaintances.gd")
const PersonAim := preload("res://scenes/player/person_aim.gd")

## Over the head of somebody speaking.
const MARK := "…"
## The same words again within this long (s) are the same line, replicated twice as a zone is entered.
const SAME_LINE_S := 6.0

## Something the player asked for was refused: [param text] tells why.
signal refused(text: String)

## Whose speech this is.
var body: Player = null
## Where our own screens go: () -> Node.
var screens: Callable

## The citizen of a crowd this body stands for (the `lent` property), {} for itself.
var stands_for: Dictionary = {}

var _mark: Label = null
var _babble: SpeechBabble = null
var _subtitles: Subtitles = null
var _sight_ray: RayCast3D = null
var _last_line := ""
var _last_line_ms := 0
## We asked to talk to a citizen and wait for the answer; the number of the last answer seen.
var _asked := false
var _last_answer := ""
## The last refusal the server sent for a line of ours ("reason:number").
var _last_refusal := ""


func _init(whose: Player, own_screens: Callable) -> void:
	name = "Speech"
	body = whose
	screens = own_screens


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(_mark):
		_mark.queue_free()  # it lives on the name tags' layer


## A line said as each player reads it: a translation key (a line the game itself has an NPC say) in
## their language, anything else as it was said. Pure, for the tests.
static func text_of(line: String) -> String:
	return TranslationServer.translate(line) if line.begins_with("%%") else line


## Our own subtitles, made at the first word.
func subtitles() -> Subtitles:
	if _subtitles == null:
		_subtitles = Subtitles.new()
		(screens.call() as Node).add_child(_subtitles)
	return _subtitles


# --- Whom we speak to -------------------------------------------------------------------------

## The player or NPC we look at and may speak to, null for nobody.
func aimed_person() -> Node3D:
	if _sight_ray == null:
		_sight_ray = SightLine.make_ray(self)
	return PersonAim.aimed(body, body.camera, PersonAim.people().values(), _sight_ray)


## What the key would do with who is before us, a citizen of a crowd included: talk, to whom if we know. "" for nobody.
func talk_prompt() -> String:
	var citizen: Dictionary = CrowdTalk.aimed(body.camera)
	var person: Node3D = aimed_person() if citizen.is_empty() else null
	if citizen.is_empty() and person == null:
		return ""
	var known: String = person.speech().known_name() if person != null else Acquaintances.name_of(CrowdTalk.id_of(citizen))
	return tr("%%HUD_TALK") if known == "" else tr("%%HUD_TALK_TO") % known


## Speak to whoever is before us: a citizen is asked first ([method _hear_answer]). False for nobody.
func talk() -> bool:
	var citizen: Dictionary = CrowdTalk.aimed(body.camera)
	if not citizen.is_empty():
		_asked = true
		CrowdTalk.ask(body, citizen)
		return true
	if aimed_person() == null or body.direct_chat == null:
		return false
	body.direct_chat.speak()  # it asks us who we look at
	return true


## We said [param text] to [param to] (a uuid, "" for nobody): shown too, and "…" for an NPC who will answer.
func said(text: String, to: String) -> void:
	subtitles().say(body, tr("%%CHAT_YOU"), text, false)
	var listener: Variant = PersonAim.people().get(to)
	if is_instance_valid(listener) and listener.is_npc:
		subtitles().expect(listener, name_of(listener))


## How [param person] is named to us: a stranger until they give their name.
func name_of(person: Node) -> String:
	var known: String = person.speech().known_name()
	return known if known != "" else tr(person.speech().stranger())


## What we call whoever this body is until we know their name: a guard is known by the uniform.
func stranger() -> String:
	return "%%CROWD_GUARD" if str(stands_for.get("r", "")) == CrowdStatus.GUARD else "%%CHAT_SOMEONE"


## The name we know this body by, "" for a stranger.
func known_name() -> String:
	return Acquaintances.name_for(body, stands_for) if body.is_npc else Acquaintances.name_of(Acquaintances.id_of(body, stands_for))


# --- What the server tells --------------------------------------------------------------------

## The replicated properties about speech in [param data]; [param live]: a change, not what was there when we arrived.
func receive(data: Dictionary, live: bool) -> void:
	if data.has("lent"):
		stands_for = data["lent"] if data["lent"] is Dictionary else {}
	if not body.remote_player:
		if data.has("say_rejected"):
			_hear_refusal(str(data["say_rejected"]))
		if data.has("crowd_talk"):
			_hear_answer(data["crowd_talk"])
		return
	if data.has("conversation"):
		# null = the server's "done talking" marker, sent once the dialog queue drains. Guard it:
		# str(null) is the literal "<null>".
		var line: Variant = data["conversation"]
		_speak("" if line == null else text_of(str(line)), str(data.get("conversation_to", "")), live)
	if data.has("shout") and not (data["shout"] == null and data.get("conversation") != null):
		_speak("" if data["shout"] == null else str(data["shout"]), "", live)


## The server refused a line we said (reason:number), and says so again with every line of ours: only a new number is a
## new refusal.
func _hear_refusal(refusal: String) -> void:
	var reason := refusal.split(":")[0] if refusal != _last_refusal else ""
	_last_refusal = refusal
	if body.direct_chat != null:
		body.direct_chat.show_say_rejected(reason)


## The server's answer to "talk to this citizen" (CrowdBorrowServer), sent again with every property of ours: only a new
## number, after we asked, is an answer. Yes: the input line opens, said to who stands there now.
func _hear_answer(answer: Variant) -> void:
	var number: String = str((answer as Dictionary).get("n", "")) if answer is Dictionary else ""
	var is_new: bool = _asked and number != _last_answer
	_last_answer = number
	if not is_new:
		return
	_asked = false
	var no: String = CrowdTalk.refusal(answer)
	if no != "":
		refused.emit(tr(no))
	elif body.direct_chat != null:
		body.direct_chat.speak(str(answer.get("npc", "")))


## This body says [param text] ("" = no more) to the player [param to] ("" = nobody in particular). A line already up when
## we arrived (not [param live]) is not replayed.
func _speak(text: String, to: String, live: bool) -> void:
	if _mark != null:
		_mark.text = "" if text.is_empty() else MARK
		_mark.visible = not text.is_empty()
	if text.is_empty() or not live or _is_said_again(text):
		return
	_tell_us(text, to)
	if body.is_npc and body.puppet != null:  # a player has a voice of their own
		_babble_out(text)


func _is_said_again(text: String) -> bool:
	var again: bool = text == _last_line and Time.get_ticks_msec() - _last_line_ms < SAME_LINE_S * 1000.0
	_last_line = text
	_last_line_ms = Time.get_ticks_msec()
	return again


## The NPC's lips and voice, at its head: a woman's or a man's as its look is now (a citizen is stood for by any NPC).
func _babble_out(text: String) -> void:
	if _babble == null:
		_babble = SpeechBabble.new()
		_babble.voice = BabbleVoice.new()
		body.puppet.add_child(_babble)
		(body.head_mount if is_instance_valid(body.head_mount) else body.puppet).add_child(_babble.voice)
	var looks := body.puppet.get_node_or_null(^"HumanAppearance") as HumanAppearance
	_babble.voice.be(str(body.client_uuid), looks != null and looks.appearance != null and looks.appearance.is_female())
	_babble.say(text)


## What this body says, in our subtitles and our chat.
func _tell_us(text: String, to: String) -> void:
	var me := PlayerLocation.local_player() as Player
	var ours: PlayerSpeech = me.speech() if me != null else null
	if ours == null:
		return
	# Nobody named (an older server, a line of a script): the answer we were waiting for is for us.
	var to_us: bool = to == str(me.horizon_id()) if to != "" else ours.subtitles().is_expecting(body)
	ours.subtitles().say(body, name_of(body), text, to_us)
	var real: String = Acquaintances.real_name(body, stands_for)
	if Acquaintances.gives_name(text, real) and Acquaintances.meet(Acquaintances.id_of(body, stands_for), real):
		ours.subtitles().reveal(body, real)
	if me.direct_chat != null:
		me.direct_chat.receive_message_from_server(ChatMessage.new(text, ChatChannel.ChannelE.SAY, name_of(body)))


# --- The mark over the head ------------------------------------------------------------------

## Make the mark, on the [param layer] of the name tags.
func make_mark(layer: CanvasLayer) -> void:
	_mark = ServiceStyle.over_the_world(Label.new(), 26)
	_mark.visible = false  # nothing said yet
	layer.add_child(_mark)


## Under the name tag [param tag] while this body speaks; null: the tag is not shown, nor is the mark.
func place_mark(tag: Label) -> void:
	if _mark == null:
		return
	_mark.visible = tag != null and not _mark.text.is_empty()
	if _mark.visible:
		_mark.position = tag.position + Vector2((tag.size.x - _mark.size.x) * 0.5, tag.size.y)
