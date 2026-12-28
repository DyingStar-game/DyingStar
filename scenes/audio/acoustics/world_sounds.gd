class_name WorldSounds
extends Node
## The sounds of the world heard through it: steps, doors, tools, crates. Each body that makes some gets a
## mixer bus of its own while they last (AcousticBus), and how they reach us is asked again as they go on
## (AcousticProbe). CLIENT. Callers go through Sfx3D (in_world), or follow() for a loop they hold.
##
## A few buses are made once and lent: with all of them taken a sound is heard as recorded, no more. One bus
## per body, not per sound: what a body does, it does in one place.

const SLOTS: int = 8
const BUS_PREFIX: String = "World"
## How often (s) the way of a body's sounds is asked again.
const INTERVAL_S: float = 0.2
## A bus stays with its body this long (s) after its last sound: the place goes on ringing.
const TAIL_S: float = 2.5
## The sound is asked for this much (m) above where it is made, and this much towards us: a step is made on
## the floor and a hinge in the wall, and neither is what stands between us.
const LIFT_M: float = 0.5
const PULL_M: float = 0.25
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


static var _instance: WorldSounds = null

var _slots: Array[Slot] = []
var _waiting: Array[AudioStreamPlayer3D] = []  # to be started, or picked up, at the next physics step


## Start [param player], in the tree already, at the next physics step: the world can only be asked from there,
## and a sound behind a wall must not begin in front of it.
static func play(player: AudioStreamPlayer3D) -> void:
	player.set_meta(&"world_start", true)
	_of(player)._waiting.append(player)


## The same for a loop that its owner starts and stops: call it each time it is started.
static func follow(player: AudioStreamPlayer3D) -> void:
	_of(player)._waiting.append(player)


static func _of(node: Node) -> WorldSounds:
	if not is_instance_valid(_instance):
		_instance = WorldSounds.new()
		_instance.name = "WorldSounds"
		node.get_tree().root.add_child.call_deferred(_instance)
	return _instance


## Bodies that have a bus now (tests, diagnostics).
func busy() -> int:
	return _slots.reduce(func(sum: int, slot: Slot) -> int: return sum + int(slot.idle_s < TAIL_S), 0)


func _physics_process(delta: float) -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	var listener: Node3D = body_of(camera, camera) if camera != null else null
	for player: Variant in _waiting:
		if is_instance_valid(player) and player.is_inside_tree():
			_begin(player, listener, camera)
	_waiting.clear()
	for slot: Slot in _slots:
		_keep(slot, delta, listener, camera)


func _process(delta: float) -> void:
	for slot: Slot in _slots:
		if slot.acoustics.advance(delta):
			_level(slot)


func _begin(player: AudioStreamPlayer3D, listener: Node3D, camera: Camera3D) -> void:
	var starts: bool = player.has_meta(&"world_start")
	player.remove_meta(&"world_start")
	if not starts and not player.playing:
		return  # stopped before we came to it
	player.bus = Sfx3D.SFX_BUS
	var near: bool = camera != null and (player.max_distance <= 0.0
			or camera.global_position.distance_to(player.global_position) <= player.max_distance)
	var slot: Slot = _slot_for(body_of(player, player.get_parent_node_3d())) if near else null
	if slot != null:
		slot.players.append(player)
		if slot.age_s >= INTERVAL_S:
			_ask(slot, player, listener, camera, slot.idle_s >= TAIL_S)
		slot.idle_s = 0.0
		player.bus = slot.acoustics.name
	if starts:
		player.play()


## The bus of [param body], or a free one, or the one that has been silent the longest; null when all play.
func _slot_for(body: Node3D) -> Slot:
	var best: Slot = null
	for slot: Slot in _slots:
		if slot.body == body and slot.idle_s < TAIL_S:
			return slot
		if slot.players.is_empty() and (best == null or slot.idle_s > best.idle_s):
			best = slot
	if (best == null or best.idle_s < TAIL_S) and _slots.size() < SLOTS:
		best = Slot.new()
		best.acoustics = AcousticBus.new(StringName("%s%d" % [BUS_PREFIX, _slots.size()]), Sfx3D.SFX_BUS)
		_slots.append(best)
	if best != null:
		best.body = body
		best.idle_s = INF
		best.age_s = INF
		best.carried = true
	return best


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
	elif not slot.players.is_empty() and slot.age_s >= INTERVAL_S and camera != null:
		_ask(slot, slot.players.back(), listener, camera, false)


func _ask(slot: Slot, player: AudioStreamPlayer3D, listener: Node3D, camera: Camera3D, at_once: bool) -> void:
	slot.age_s = 0.0
	var path: SoundPath = path_of(player, listener, camera.global_position, slot.carried)
	slot.carried = path.carried
	if not path.carried:
		path.muffle = SUIT_MUFFLE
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
	var from: Vector3 = player.global_position + source.global_basis.y.normalized() * LIFT_M
	from = from.move_toward(ear, PULL_M)
	var skip: Array[RID] = AcousticProbe.bodies_on(source)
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
		for slot: Slot in _slots:
			slot.acoustics.release()
