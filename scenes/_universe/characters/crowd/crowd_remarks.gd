extends Node

## CLIENT: a word from a citizen of the crowd to the player who runs into them, is still out when the siren sounds, or walks
## by at night. Each player has their own, nothing goes over the network. One per VillageCrowd; used by path (no class_name).

const Acquaintances := preload("res://scenes/player/acquaintances.gd")
const Guards := preload("res://scenes/_universe/characters/crowd/crowd_guards.gd")
const BUMPED := ["%%CROWD_BUMPED_1", "%%CROWD_BUMPED_2", "%%CROWD_BUMPED_3"]
const SIREN := ["%%CROWD_SIREN_1", "%%CROWD_SIREN_2"]
const NIGHT := ["%%CROWD_NIGHT_1", "%%CROWD_NIGHT_2"]
## Run into: this close (m) to somebody who comes at this speed (m/s) at least, but not carried by anything (m/s).
const BUMP_M := 0.9
const BUMP_M_S := 2.5
const CARRIED_M_S := 12.0
const SIREN_M := 6.0
const NIGHT_M := 2.5
const NIGHT_FROM_H := 22.0
const NIGHT_TO_H := 5.0
## The least time (s) between two remarks of a kind.
const EVERY_S := { BUMPED: 6.0, SIREN: 20.0, NIGHT: 120.0, Guards.CHECK: 14.0, Guards.MOVE_ON: 45.0, Guards.CURFEW: 25.0 }
## Whoever is checked answers this long (s) after the guard spoke.
const ANSWER_S := 2.6
## Only so many looks closely at who is around: the nearest.
const LOOKED_AT := 4

var _was := Vector3.INF
var _was_at := 0.0
var _said: Dictionary = {}  # lines -> when
var _voice: BabbleVoice = null


## What somebody [param apart] m from a player going at [param speed] has to say: one of the lists above, [] for nothing. Pure.
static func about(apart: float, speed: float, siren: bool, hour: float) -> Array:
	if apart <= BUMP_M and speed >= BUMP_M_S and speed <= CARRIED_M_S:
		return BUMPED
	if siren:
		return SIREN if apart <= SIREN_M else []
	return NIGHT if apart <= NIGHT_M and (hour >= NIGHT_FROM_H or hour < NIGHT_TO_H) else []


## The player stands at [param at] among [param near], citizens drawn close up: [citizen, their body (Node3D)], the nearest
## first. [param siren]: the alarm sounds; [param village]: whose crowd it is.
func look(at: Vector3, near: Array, siren: bool, hour: float, village: String, crowd_seed: int) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	var speed := at.distance_to(_was) / maxf(now - _was_at, 0.01) if _was != Vector3.INF else 0.0
	_was = at
	_was_at = now
	for person: Array in near.slice(0, LOOKED_AT):
		var lines := about(at.distance_to((person[1] as Node3D).position), speed, siren, hour)
		if not lines.is_empty() and now - float(_said.get(lines, -INF)) >= float(EVERY_S[lines]):
			_said[lines] = now
			_say(person[0], person[1], tr(lines.pick_random()), village, crowd_seed)
			return


## The guards have a word for those they deal with ([param dealing]: CrowdGuards.checks), one at a time. [param number]: the
## number of who holds a place; [param body_of]: their body as shown, or null.
func orders(dealing: Dictionary, number: Callable, body_of: Callable, curfew: bool, village: String, crowd_seed: int) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	for g: int in dealing:
		var whom: int = dealing[g]
		var lines: Array = Guards.CHECK if whom != Guards.PLAYER else (Guards.CURFEW if curfew else Guards.MOVE_ON)
		var body: Node3D = body_of.call(g)
		if body == null or now - float(_said.get(lines, -INF)) < float(EVERY_S[lines]):
			continue
		_said[lines] = now
		_say(number.call(g), body, tr(lines.pick_random()), village, crowd_seed, tr("%%CROWD_GUARD"))
		if whom != Guards.PLAYER:
			get_tree().create_timer(ANSWER_S).timeout.connect(_answer.bind(whom, number, body_of, village, crowd_seed))
		return


func _answer(citizen: int, number: Callable, body_of: Callable, village: String, crowd_seed: int) -> void:
	var body: Node3D = body_of.call(citizen) if body_of.is_valid() else null
	if body != null and is_inside_tree():
		_say(number.call(citizen), body, tr(Guards.ANSWER.pick_random()), village, crowd_seed)


## [param stranger]: what the player calls them until they know their name.
func _say(citizen: int, body: Node3D, text: String, village: String, crowd_seed: int, stranger := tr("%%CHAT_SOMEONE")) -> void:
	var me := PlayerLocation.local_player() as Player
	if me == null:
		return
	var known: String = Acquaintances.name_of(Acquaintances.citizen_id(village, citizen))
	me.speech().subtitles().say(body, known if known != "" else stranger, text, false)
	if _voice == null:
		_voice = BabbleVoice.new()
		add_child(_voice)
	_voice.be("%s:%d" % [village, citizen], CrowdLooks.citizen_look(crowd_seed, citizen).is_female())
	_voice.global_position = body.global_position + body.global_basis.y * 1.6
	_voice.talk(1.2)
