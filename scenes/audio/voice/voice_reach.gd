class_name VoiceReach
extends RefCounted
## How far a voice is meant to carry: whispered, spoken or shouted. The speaker chooses it (a key), their
## game replicates it (Player.voice_reach) and every other plays the voice accordingly. One line per reach.
##
## The microphone is levelled (VoiceMic), so it is this and not how loud one speaks at home that says who
## hears. In space the suits' radio does not care: there everyone is heard as far as MAX_M.

enum { WHISPER, SPEAK, SHOUT }

## near_m: full level within it, then half each time the distance doubles, down to silence at range_m.
## db: that full level. Measured in game outdoors (2026-12-28), at 2 m a whisper is about 3 dB over
## what is around and well under the spoken voice; at -4 dB and 1 m of near_m it was under it.
const TABLE: Array[Dictionary] = [
	{"range_m": 4.0, "near_m": 3.0, "db": -3.0, "label": "%%VOICE_WHISPER"},
	{"range_m": 30.0, "near_m": 4.0, "db": 0.0, "label": "%%VOICE_SPEAK"},
	{"range_m": 150.0, "near_m": 12.0, "db": 0.0, "label": "%%VOICE_SHOUT"},
]
const MAX_M: float = 150.0


## A reach as received: SPEAK for anything that is none.
static func valid(sent: Variant) -> int:
	if not (sent is int or sent is float):
		return SPEAK
	return int(sent) if float(sent) in [0.0, 1.0, 2.0] else SPEAK


static func next(reach: int) -> int:
	return (valid(reach) + 1) % TABLE.size()


## That of [param body], a player's (SPEAK for one that has none).
static func of(body: Node) -> int:
	return valid(body.get(&"voice_reach")) if body != null else SPEAK


## How far (m) [param body] is heard now: its reach, or the radio's where there is no air.
static func range_of(body: Node3D) -> float:
	if AcousticProbe.air_at(body, body.global_position) < AcousticRules.SILENT_AIR:
		return MAX_M
	return TABLE[of(body)].range_m
