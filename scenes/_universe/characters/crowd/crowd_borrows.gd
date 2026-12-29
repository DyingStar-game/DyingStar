class_name CrowdBorrows
extends RefCounted

## Who talks to which citizen of the background crowd, and which "parleur" NPC stands in for them. The game server keeps one
## of these (a server has its own parleurs; one that changes server with its village takes its talk along, [method adopt]),
## asks it before it moves anybody, and tells the
## clients which citizens are held. Pure: time and "does anyone watch" are given, nothing is read from the scene.
##
## A parleur is an NPC the cluster client keeps for this (it plays the citizen's persona: see `lent` in the NPC gateway).
## A citizen is lent to one parleur at a time; a second player who wants the same citizen joins their talk.

## A player lends at most this many citizens at once (none for another until they stop).
const MAX_PER_PLAYER := 1
## A talk with no word for this long (s) is over.
const IDLE_S := 90.0
## However lively, a borrow ends after this long (s): a parleur is dear.
const MAX_S := 600.0
## With nobody left in the talk, the body is handed back after this long (s) (a player who steps away and comes back).
const GRACE_S := 15.0
## When the talk is over the parleur walks to where the plan has the citizen by now; the two are exchanged there, or as
## soon as nobody sees it, or after this long (s).
const RETURN_WAIT_S := 90.0

## One borrow: `{ npc, village, citizen, players: {id: true}, started, last_word, empty_since, ended }`.
var _borrows: Dictionary = {}  # key "village:citizen" -> Dictionary
var _parleurs: Dictionary = {}  # npc id -> true


static func key_of(village: String, citizen: int) -> String:
	return "%s:%d" % [village, citizen]


## An NPC of this server that can play a citizen.
func add_parleur(npc: String) -> void:
	_parleurs[npc] = true


## A parleur that left (its borrow, if any, is dropped with it).
func remove_parleur(npc: String) -> void:
	_parleurs.erase(npc)
	for key: String in _borrows.keys():
		if _borrows[key]["npc"] == npc:
			_borrows.erase(key)


func parleur_count() -> int:
	return _parleurs.size()


func free_count() -> int:
	# A parleur is busy until it has walked back and the citizen shows again.
	return maxi(_parleurs.size() - _borrows.size(), 0)


## [param player] wants to talk to [param citizen] of [param village]. `{ ok: true, npc, joined }` or `{ ok: false, why }`
## with why = "player_limit" (already talking to someone), "no_parleur" (all busy or none), "ending" (the citizen is
## walking back: speak to them, see [method spoke]).
## [param order]: the parleurs in the order to take them, by id without it.
func request(player: String, village: String, citizen: int, now_s: float, order: Array = []) -> Dictionary:
	var key := key_of(village, citizen)
	if _borrows.has(key):
		var b: Dictionary = _borrows[key]
		if b["ended"]:
			return { "ok": false, "why": "ending" }
		if b["players"].has(player):
			return { "ok": true, "npc": b["npc"], "joined": true }
		if _talking(player) >= MAX_PER_PLAYER:
			return { "ok": false, "why": "player_limit" }
		b["players"][player] = true
		b["empty_since"] = -1.0
		b["last_word"] = now_s
		return { "ok": true, "npc": b["npc"], "joined": true }
	if _talking(player) >= MAX_PER_PLAYER:
		return { "ok": false, "why": "player_limit" }
	var npc := _free_parleur(order)
	if npc == "":
		return { "ok": false, "why": "no_parleur" }
	_borrows[key] = _new_borrow(npc, village, citizen, { player: true }, now_s)
	return { "ok": true, "npc": npc, "joined": false }


## [param npc] came from another server in the middle of a talk with [param players]: it goes on here. False when somebody already
## stands for that citizen, or it for somebody.
func adopt(npc: String, village: String, citizen: int, players: Array, now_s: float) -> bool:
	var key := key_of(village, citizen)
	if _borrows.has(key) or not borrow_of_npc(npc).is_empty():
		return false
	add_parleur(npc)
	var talking := {}
	for p: String in players:
		if _talking(p) < MAX_PER_PLAYER:
			talking[p] = true
	_borrows[key] = _new_borrow(npc, village, citizen, talking, now_s)
	return true


## Somebody spoke in the talk (the player or the citizen, or a passer-by it answers): it is not idle. Said to one who was
## walking back, it starts the talk again.
func spoke(village: String, citizen: int, now_s: float) -> void:
	var b: Variant = _borrows.get(key_of(village, citizen))
	if b == null:
		return
	b["last_word"] = now_s
	b["ended"] = false
	if b["players"].is_empty():
		b["empty_since"] = now_s


## [param player] stops talking to everyone (walked away, left, closed the talk).
func leave(player: String, now_s: float) -> void:
	for b: Dictionary in _borrows.values():
		if b["players"].erase(player) and b["players"].is_empty() and not b["ended"]:
			b["empty_since"] = now_s


## The borrow of [param citizen], if there is one: `{ npc, village, citizen, players }` (a copy).
func borrow_of(village: String, citizen: int) -> Dictionary:
	var b: Variant = _borrows.get(key_of(village, citizen))
	return {} if b == null else { "npc": b["npc"], "village": village, "citizen": citizen, "players": b["players"].keys(),
			"ended": b["ended"] }


## The citizen a parleur plays now (`ended`: it walks back), or {}.
func borrow_of_npc(npc: String) -> Dictionary:
	for b: Dictionary in _borrows.values():
		if b["npc"] == npc:
			return borrow_of(b["village"], b["citizen"])
	return {}


## Hand back what is over. Returns `{ over: [borrow...], returned: [borrow...] }`: those whose parleur walks back from now
## on, and those exchanged now (the caller moves the NPC away and gives its look back, the citizen shows again).
## [param unseen]: Callable(village, citizen) -> bool, whether the exchange can be made without a player noticing.
func tick(now_s: float, unseen: Callable) -> Dictionary:
	var ended: Array = []
	var returned: Array = []
	for key: String in _borrows.keys():
		var b: Dictionary = _borrows[key]
		if not b["ended"]:
			var over: bool = (now_s - float(b["last_word"]) >= IDLE_S or now_s - float(b["started"]) >= MAX_S
					or (b["empty_since"] >= 0.0 and now_s - float(b["empty_since"]) >= GRACE_S))
			if over:
				b["ended"] = true
				b["ended_at"] = now_s
				ended.append(borrow_of(b["village"], b["citizen"]))
		elif now_s - float(b["ended_at"]) >= RETURN_WAIT_S or bool(unseen.call(b["village"], b["citizen"])):
			returned.append(borrow_of(b["village"], b["citizen"]))
			_borrows.erase(key)
	return { "over": ended, "returned": returned }


## The citizens of [param village] that are not drawn by the crowd now (lent, or the parleur walks back).
func held(village: String) -> PackedInt32Array:
	var out := PackedInt32Array()
	for b: Dictionary in _borrows.values():
		if b["village"] == village:
			out.append(int(b["citizen"]))
	out.sort()
	return out


## The same, as the village replicates it ("3,17"; empty = none).
func held_wire(village: String) -> String:
	return wire_of(held(village))


static func wire_of(citizens: PackedInt32Array) -> String:
	var parts := PackedStringArray()
	for c in citizens:
		parts.append(str(c))
	return ",".join(parts)


static func held_from_wire(wire: String) -> PackedInt32Array:
	var out := PackedInt32Array()
	for part in wire.split(",", false):
		if part.is_valid_int():
			out.append(int(part))
	return out


static func _new_borrow(npc: String, village: String, citizen: int, players: Dictionary, now_s: float) -> Dictionary:
	return { "npc": npc, "village": village, "citizen": citizen, "players": players, "started": now_s, "last_word": now_s,
			"empty_since": now_s if players.is_empty() else -1.0, "ended": false, "ended_at": 0.0 }


func _talking(player: String) -> int:
	var n := 0
	for b: Dictionary in _borrows.values():
		if not b["ended"] and b["players"].has(player):
			n += 1
	return n


func _free_parleur(order: Array) -> String:
	var taken: Dictionary = {}
	for b: Dictionary in _borrows.values():
		taken[b["npc"]] = true
	var ids: Array = order
	if ids.is_empty():
		ids = _parleurs.keys()
		ids.sort()
	for id: String in ids:
		if _parleurs.has(id) and not taken.has(id):
			return id
	return ""
