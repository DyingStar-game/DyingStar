class_name SayMessage
extends RefCounted
## Local "say" chat: what a player types on the SAY channel is said the way an NPC speaks, through the
## `dialog` queue of its body (see PlayerServer._server_say), so players and NPCs share ONE path and one
## display: the replicated `conversation` property, shown over the head of the speaker.
##
## Pure helpers, so a test can pin the limits without standing up a body.

## How far (m) a line carries, by how loud it is said. The NPC service keeps the same (npc `Voice::range_m`),
## and Horizon carries speech no further than the loudest (`player_def.json`, zone 3).
const VOICE_RANGE_M: Dictionary = {"whisper": 3.0, "say": 8.0, "shout": 25.0}
const VOICE_SAY := "say"
## What a player types before a line to change its loudness.
const VOICE_COMMANDS: Dictionary = {"/c": "whisper", "/w": "whisper", "/cri": "shout", "/y": "shout"}

## Longest line a PLAYER may say (characters). A longer one is REJECTED, not cut: the speaker is told
## and rewrites it, instead of seeing half a sentence go out. An NPC's is said in several lines ([method split]).
const MAX_LENGTH: int = 120
## Shortest gap (s) between two lines of the same player; anything sooner is rejected (anti-spam).
## Not applied to an NPC: its lines are already paced by the dialog queue, and the AI pushes a whole
## conversation in one burst.
const MIN_INTERVAL: float = 0.8
## Most lines a player may have waiting to be shown; further ones are rejected.
const MAX_QUEUED: int = 3
## Same limit for an NPC, which queues a whole conversation at once (see PlayerServer's dialog queue).
const MAX_QUEUED_NPC: int = 20

## Why a line was rejected. Carried to the speaker as the replicated `say_rejected` property, and
## matched to a translated message by [method message_key].
const ERR_EMPTY := "empty"
const ERR_TOO_LONG := "too_long"
const ERR_TOO_FAST := "too_fast"
const ERR_QUEUE_FULL := "queue_full"


## The line with control characters turned into spaces and the ends trimmed. Not cut: see [method check].
static func sanitize(text: String) -> String:
	var clean := ""
	for i in text.length():
		var code := text.unicode_at(i)
		clean += " " if code < 32 or code == 127 else text[i]
	return clean.strip_edges()


## The ONE rule for every speaker, player or NPC. [param since_last] is the seconds since the speaker's
## previous line, [param queued] how many of its lines still wait, [param is_npc] whether an AI speaks.
## Returns "" when the line is accepted (the text to say is then [method sanitize] of [param raw]),
## else the ERR_* reason.
static func check(raw: String, since_last: float, queued: int, is_npc: bool = false) -> String:
	var text := sanitize(raw)
	if text.is_empty():
		return ERR_EMPTY
	if text.length() > MAX_LENGTH and not is_npc:
		return ERR_TOO_LONG
	if not is_npc and since_last < MIN_INTERVAL:
		return ERR_TOO_FAST
	if queued >= (MAX_QUEUED_NPC if is_npc else MAX_QUEUED):
		return ERR_QUEUE_FULL
	return ""


## The loudness [param sent] names, a normal voice for anything else. Pure.
static func voice_of(sent: Variant) -> String:
	return sent if typeof(sent) == TYPE_STRING and VOICE_RANGE_M.has(sent) else VOICE_SAY


## How far (m) a line said with [param voice] is heard. Pure.
static func range_of(voice: Variant) -> float:
	return VOICE_RANGE_M[voice_of(voice)]


## The quietest voice, from a normal one up, that carries to someone [param distance] m away: how an NPC, which
## does not choose, answers whoever spoke to it. Pure.
static func voice_reaching(distance: float) -> String:
	return VOICE_SAY if distance <= VOICE_RANGE_M[VOICE_SAY] else "shout"


## What a player typed, its loudness command taken off: `{ text, voice }`. Pure.
static func typed(raw: String) -> Dictionary:
	var text := sanitize(raw)
	var command := text.get_slice(" ", 0).to_lower()
	if VOICE_COMMANDS.has(command):
		return {"text": text.substr(command.length()).strip_edges(), "voice": VOICE_COMMANDS[command]}
	return {"text": text, "voice": VOICE_SAY}


## [param text] in lines of at most [param longest] characters, cut after a sentence when one ends in the second
## half of the line, else between two words. Pure.
static func split(text: String, longest: int = MAX_LENGTH) -> PackedStringArray:
	var lines := PackedStringArray()
	var rest := text.strip_edges()
	while rest.length() > longest:
		var cut := 0
		for i in range(longest - 1, longest >> 1, -1):
			if rest[i] in ".!?…" and rest[i + 1] == " ":
				cut = i + 1
				break
		if cut == 0:
			cut = rest.rfind(" ", longest)
		if cut <= 0:
			cut = longest  # one endless word
		lines.append(rest.substr(0, cut).strip_edges())
		rest = rest.substr(cut).strip_edges()
	if not rest.is_empty():
		lines.append(rest)
	return lines


## Each rejection reason's message, spelled out: test_localisation_keys finds the keys the code uses
## by reading it, and a key built by concatenation would read as unused.
const _MESSAGE_KEYS: Dictionary = {
	ERR_EMPTY: "%%CHAT_SAY_REJECTED_EMPTY",
	ERR_TOO_LONG: "%%CHAT_SAY_REJECTED_TOO_LONG",
	ERR_TOO_FAST: "%%CHAT_SAY_REJECTED_TOO_FAST",
	ERR_QUEUE_FULL: "%%CHAT_SAY_REJECTED_QUEUE_FULL",
}


## The language of a line: the primary subtag of a locale the speaker sent ("fr_FR" -> "fr", "en-US" -> "en"),
## lower case, two or three letters; "" when absent or not a locale. It is a hint for whoever reads the line
## (an NPC answers in it), never trusted for anything else. Pure.
static func language_of(sent: Variant) -> String:
	if typeof(sent) != TYPE_STRING:
		return ""
	var primary: String = str(sent).strip_edges().to_lower().split("_")[0].split("-")[0]
	if primary.length() < 2 or primary.length() > 3:
		return ""
	for i in primary.length():
		var code := primary.unicode_at(i)
		if code < 97 or code > 122:
			return ""
	return primary


## Localisation key of the message shown to the speaker for a rejection reason.
static func message_key(error: String) -> String:
	return str(_MESSAGE_KEYS.get(error, "%%CHAT_SAY_REJECTED_EMPTY"))
