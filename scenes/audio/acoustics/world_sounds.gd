class_name WorldSounds
extends Node
## The sounds of the world heard through it: steps, doors, tools, crates. Each body that makes some gets a
## mixer bus of its own while they last (AcousticBus), and how they reach us is asked again as they go on
## (AcousticProbe). CLIENT. Callers go through Sfx3D (in_world), or follow() for a loop they hold, or stay()
## for a machine that runs on and on.
##
## A few buses are made once and lent: with all of them taken a sound is heard as recorded, no more. One bus
## per body, not per sound: what a body does, it does in one place. The one who listens has a bus that is
## never lent: their own steps ring whatever the noise around. The machines have a few of their own, which go
## to the loudest where we stand: a generator that never stops takes nothing from the steps.

const SLOTS: int = 8
## Before the players: one told to play begins in its own physics step, its bus chosen by then.
const PRIORITY: int = -100
const BUS_PREFIX: String = "World"
## Buses of the machines, and how often (s) they are shared out again and the way of a machine asked.
const PLACES: int = 4
const PLACES_INTERVAL_S: float = 0.4
## A machine that has a bus keeps it against one that is louder by less than this (dB).
const KEEP_DB: float = 3.0
## How often (s) the way of a body's sounds is asked again.
const INTERVAL_S: float = 0.2
## A bus stays with its body this long (s) after its last sound: the place goes on ringing.
const TAIL_S: float = 3.0
## The sound is asked for this much (m) above where it is made, and this much towards us: a step is made on
## the floor and a hinge in the wall, and neither is what stands between us.
const LIFT_M: float = 0.5
const PULL_M: float = 0.25
## What a person does is asked for at this height (m) above their feet: it rings as their voice does.
const PERSON_M: float = 1.5
## With no air it comes through the ground and the suit: this muffled.
const SUIT_MUFFLE: float = 0.7


## A bus, and the body it is lent to.
class Slot extends RefCounted:
	var acoustics: AcousticBus = null
	var body: Node3D = null
	var players: Array[AudioStreamPlayer3D] = []
	var idle_s: float = INF
	var age_s: float = INF
	var carried: bool = true
	var interval_s: float = INTERVAL_S


static var _instance: WorldSounds = null

var _own: Slot = null  # the listener's
var _slots: Array[Slot] = []  # the others', lent
var _places: Array[Slot] = []  # the machines'
var _machines: Array[AudioStreamPlayer3D] = []  # all those that stay, running or not
var _share_in: float = 0.0
var _looked: bool = false  # one body asked for again per physics step, no more: a look is a dozen rays
var _waiting: Array[AudioStreamPlayer3D] = []  # taken at the next physics step


## Have [param player], just told to play, heard through the world. A loop its owner starts and stops: call it each
## time it is started. The world can only be asked in a physics step, which is where a player really begins:
## nothing is heard before we know how.
static func follow(player: AudioStreamPlayer3D) -> void:
	_of(player)._take(player)


## Have [param player], in the tree, heard through the world for as long as it lives: a motor, a generator, a
## belt. Its owner starts, stops and tunes it as it likes. Those too faint to be given a bus, and those of the
## vehicle we ride in, are heard as recorded.
static func stay(player: AudioStreamPlayer3D) -> void:
	var sounds: WorldSounds = _of(player)
	if not sounds._machines.has(player):
		sounds._machines.append(player)
	sounds._share_in = 0.0


static func _of(node: Node) -> WorldSounds:
	if not is_instance_valid(_instance):
		_instance = WorldSounds.new()
		_instance.name = "WorldSounds"
		node.get_tree().root.add_child.call_deferred(_instance)
	return _instance


## Bodies that have a bus now (tests, diagnostics).
func busy() -> int:
	return _all().reduce(func(sum: int, slot: Slot) -> int: return sum + int(slot.idle_s < TAIL_S), 0)


func _init() -> void:
	process_physics_priority = PRIORITY


func _all() -> Array[Slot]:
	var out: Array[Slot] = _slots + _places
	if _own != null:
		out.append(_own)
	return out


func _take(player: AudioStreamPlayer3D) -> void:
	if Engine.is_in_physics_frame() and is_inside_tree():
		var camera: Camera3D = get_viewport().get_camera_3d()
		_begin(player, body_of(camera, camera) if camera != null else null, camera)
	else:
		_waiting.append(player)


func _physics_process(delta: float) -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	var listener: Node3D = body_of(camera, camera) if camera != null else null
	for player: Variant in _waiting:
		if is_instance_valid(player) and player.is_inside_tree():
			_begin(player, listener, camera)
	_waiting.clear()
	_looked = false
	_share_in -= delta
	if _share_in <= 0.0 and camera != null:
		_share_in = PLACES_INTERVAL_S
		_share_places(listener, camera)
	for slot: Slot in _all():
		_keep(slot, delta, listener, camera)


func _process(delta: float) -> void:
	for slot: Slot in _all():
		if slot.acoustics.advance(delta):
			_level(slot)


func _begin(player: AudioStreamPlayer3D, listener: Node3D, camera: Camera3D) -> void:
	if not player.playing:
		return  # stopped before we came to it
	player.bus = Sfx3D.SFX_BUS
	var near: bool = camera != null and (player.max_distance <= 0.0
			or camera.global_position.distance_to(player.global_position) <= player.max_distance)
	var slot: Slot = _slot_for(body_of(player, player.get_parent_node_3d()), listener) if near else null
	if slot != null:
		if not slot.players.has(player):
			slot.players.append(player)
		if slot.age_s >= INTERVAL_S:
			_ask(slot, player, listener, camera, slot.idle_s >= TAIL_S)
		slot.idle_s = 0.0
		player.bus = slot.acoustics.name


## The bus of [param body], or a free one, or the one that has been silent the longest; null when all play.
func _slot_for(body: Node3D, listener: Node3D) -> Slot:
	if body == listener:
		if _own == null:
			_own = _new_slot("Own")
		if _own.body != body:
			_lend(_own, body)
		return _own
	for slot: Slot in _places:
		if slot.body == body and not slot.players.is_empty():
			return slot  # a truck's horn, on its engine's
	var best: Slot = null
	for slot: Slot in _slots:
		if slot.body == body and slot.idle_s < TAIL_S:
			return slot
		if slot.players.is_empty() and (best == null or slot.idle_s > best.idle_s):
			best = slot
	if (best == null or best.idle_s < TAIL_S) and _slots.size() < SLOTS:
		best = _new_slot(str(_slots.size()))
		_slots.append(best)
	if best != null:
		_lend(best, body)
	return best


## Give the machines' buses to the loudest bodies here. One body new to its bus per step, the next at the next:
## its way has to be known before it is heard through it.
func _share_places(listener: Node3D, camera: Camera3D) -> void:
	var running: Dictionary = {}  # body -> its players
	var loudness: Dictionary = {}  # body -> dB
	var ride: Node3D = AcousticProbe.vehicle_of(listener)
	for i in range(_machines.size() - 1, -1, -1):
		var player: Variant = _machines[i]
		if not is_instance_valid(player):
			_machines.remove_at(i)
			continue
		if not player.is_inside_tree() or not player.playing:
			continue
		var db: float = loudness_db(player, camera.global_position)
		var body: Node3D = body_of(player, player.get_parent_node_3d()) if db > -INF else null
		if body == null or body == ride or body == listener:
			player.bus = Sfx3D.SFX_BUS
			continue
		if not running.has(body):
			running[body] = []
		running[body].append(player)
		loudness[body] = maxf(db, loudness.get(body, -INF))
	var held: Dictionary = {}  # body -> its slot
	for slot: Slot in _places:
		if not is_instance_valid(slot.body) or not running.has(slot.body):
			_let_go(slot)  # it runs on, out of our reach
		elif not slot.players.is_empty():
			held[slot.body] = slot
	var chosen: Dictionary = loudest(loudness, held, PLACES)
	for body: Node3D in running:
		if not chosen.has(body):
			for player: AudioStreamPlayer3D in running[body]:
				player.bus = Sfx3D.SFX_BUS
			if held.has(body):
				_let_go(held[body])
	for body: Node3D in chosen:
		var slot: Slot = held.get(body)
		if slot == null:
			if _looked:
				_share_in = 0.0
				continue
			slot = _free_place()
			_lend(slot, body)
			_looked = true
			_ask(slot, running[body].back(), listener, camera, true)
		slot.idle_s = 0.0
		for player: AudioStreamPlayer3D in running[body]:
			if not slot.players.has(player):
				slot.players.append(player)
			player.bus = slot.acoustics.name


## The machines of [param slot] leave its bus; a horn on it is heard to its end.
func _let_go(slot: Slot) -> void:
	slot.players.assign(slot.players.filter(func(p: Variant) -> bool: return is_instance_valid(p) and not _machines.has(p)))


## One of the machines' buses that none has now; the longest silent first, its place may still ring.
func _free_place() -> Slot:
	var best: Slot = null
	for slot: Slot in _places:
		if slot.players.is_empty() and (best == null or slot.idle_s > best.idle_s):
			best = slot
	if best == null or (best.idle_s < TAIL_S and _places.size() < PLACES):
		best = _new_slot("Place%d" % _places.size())
		best.interval_s = PLACES_INTERVAL_S
		_places.append(best)
	return best


## How loud (dB, about) [param player] is at [param ear], walls apart; -INF out of its reach.
static func loudness_db(player: AudioStreamPlayer3D, ear: Vector3) -> float:
	var distance_m: float = ear.distance_to(player.global_position)
	if player.max_distance > 0.0 and distance_m > player.max_distance:
		return -INF
	return player.volume_db - linear_to_db(maxf(distance_m / maxf(player.unit_size, 0.1), 1.0))


## The [param most] loudest of [param loudness] (body -> dB), as a set; those in [param held] first when about
## as loud.
static func loudest(loudness: Dictionary, held: Dictionary, most: int) -> Dictionary:
	var bodies: Array = loudness.keys()
	if bodies.size() > most:
		var rank := func(body: Variant) -> float: return loudness[body] + (KEEP_DB if held.has(body) else 0.0)
		bodies.sort_custom(func(a: Variant, b: Variant) -> bool: return rank.call(a) > rank.call(b))
		bodies.resize(most)
	var out: Dictionary = {}
	for body: Variant in bodies:
		out[body] = true
	return out


static func _new_slot(called: String) -> Slot:
	var slot := Slot.new()
	slot.acoustics = AcousticBus.new(StringName(BUS_PREFIX + called), Sfx3D.SFX_BUS)
	return slot


static func _lend(slot: Slot, body: Node3D) -> void:
	slot.body = body
	slot.idle_s = INF
	slot.age_s = INF
	slot.carried = true


func _keep(slot: Slot, delta: float, listener: Node3D, camera: Camera3D) -> void:
	if slot.idle_s >= TAIL_S:
		return
	slot.age_s += delta
	slot.idle_s += delta
	for i in range(slot.players.size() - 1, -1, -1):
		var player: Variant = slot.players[i]
		if is_instance_valid(player) and player.is_inside_tree() and player.playing:
			slot.idle_s = 0.0
		else:
			slot.players.remove_at(i)
	if slot.idle_s >= TAIL_S:
		slot.acoustics.snap(SoundPath.new())  # nothing left to ring: its effects go off
		_level(slot)
	elif not slot.players.is_empty() and slot.age_s >= slot.interval_s and camera != null and not _looked:
		_looked = true
		_ask(slot, slot.players.back(), listener, camera, false)


func _ask(slot: Slot, player: AudioStreamPlayer3D, listener: Node3D, camera: Camera3D, at_once: bool) -> void:
	slot.age_s = 0.0
	var path: SoundPath = path_of(player, listener, camera.global_position, slot.carried)
	slot.carried = path.carried
	if not path.carried:
		path.muffle = SUIT_MUFFLE
		path.wet = 0.0
	if at_once:
		slot.acoustics.snap(path)
		_level(slot)
	else:
		slot.acoustics.follow(path)


static func _level(slot: Slot) -> void:
	var at: int = AudioServer.get_bus_index(slot.acoustics.name)
	if at != -1:
		AudioServer.set_bus_volume_db(at, slot.acoustics.level_db())


## How the sound [param player] makes reaches [param ear], on [param listener]. Physics frame only.
static func path_of(player: Node3D, listener: Node3D, ear: Vector3, was_carried: bool = true) -> SoundPath:
	var source: Node3D = body_of(player, player.get_parent_node_3d())
	var up: Vector3 = source.global_basis.y.normalized()
	var skip: Array[RID] = AcousticProbe.bodies_on(source)
	if source == listener:
		return AcousticProbe.place(source, source.global_position + up * PERSON_M, skip, was_carried)
	var from: Vector3 = source.global_position + up * PERSON_M if source is CharacterBody3D \
			else player.global_position + up * LIFT_M
	from = from.move_toward(ear, PULL_M)
	skip.append_array(AcousticProbe.bodies_on(listener))
	# A vehicle's own noises are made outside its cab, except for those who sit in it.
	var ours: bool = source is Vehicle and AcousticProbe.vehicle_of(listener) == source
	return AcousticProbe.probe(player if ours else source, from, listener, ear, skip, was_carried, ours)


## The physics body [param node] is part of (a tool: whoever holds it, a door: its truck), else [param or_else].
static func body_of(node: Node3D, or_else: Node3D) -> Node3D:
	var walk: Node = node
	while walk != null:
		if walk is CollisionObject3D:
			return walk
		walk = walk.get_parent()
	return or_else if or_else != null else node


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for slot: Slot in _all():
			slot.acoustics.release()
