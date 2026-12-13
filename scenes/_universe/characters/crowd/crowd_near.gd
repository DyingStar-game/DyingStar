class_name CrowdNear
extends Node3D

## CLIENT: the citizens close enough to be looked at, as real people: the game's own puppet (human_puppet.tscn, the one of
## the players and the menu's mannequins) in the look of the citizen's variant (CrowdLooks), walking or standing with the
## animation library. A few at most (the pool): each is a skeleton and a few draw calls. The same bodies as the far crowd's
## (HumanMeshCache shares them), so nobody changes face when they come near.
##
## A puppet is shown only once its body is baked; the far copy of the citizen is hidden at that moment ([method covered]),
## never before.

const PUPPET := preload("res://scenes/_universe/characters/humanoids/human_puppet.tscn")
## The walk clip is tuned for this ground speed (m/s): feet do not slide at it (CharacterAnimator.WALK_REF_SPEED).
const WALK_SPEED_M := 1.0
## Planar speed (m/s) above which a citizen walks.
const MOVING_M := 0.3
## A puppet this far from its citizen (m) is put on them at once.
const SNAP_M := 3.0

## How many real people at most.
@export var pool_size: int = 24
## Citizens closer than this to the camera (m) are candidates for a puppet.
@export var radius_m: float = 35.0
## A puppet keeps its citizen until they are this far (m): a margin so that nobody flickers on the edge.
@export var keep_radius_m: float = 42.0

class Slot:
	extends RefCounted
	var puppet: Node3D
	var looks: HumanAppearance
	var anim: AnimationPlayer
	var citizen: int = -1
	var variant: int = -1
	var clip: StringName = &""
	var shown: bool = false

var _slots: Array[Slot] = []
var _by_citizen: Dictionary = {}  # citizen -> Slot
var _seed: int = 0
var _covered := PackedByteArray()


## Which citizens a puppet stands for now (1 = covered): their far copy is not drawn.
func covered() -> PackedByteArray:
	return _covered


## Give puppets to the closest citizens [param viewer] sees ([param pos] etc. as CrowdScene.positions, [param speed]: m/s
## of each, [param yaw]: heading, from CrowdFar). Call at each look of the plan.
func update(crowd_seed: int, viewer: Vector3, pos: PackedVector3Array, hidden: PackedByteArray, speed: PackedFloat32Array,
		yaw: PackedFloat32Array, variant_of: Callable, height_of: Callable) -> void:
	if crowd_seed != _seed:
		_release_all()
		_seed = crowd_seed
	if _covered.size() != pos.size():
		_covered.resize(pos.size())
	_covered.fill(0)
	var near: Array = []  # [distance, citizen]
	var r2 := radius_m * radius_m
	var keep2 := keep_radius_m * keep_radius_m
	for c in pos.size():
		if hidden[c] != 0:
			continue
		var d2 := Vector2(pos[c].x - viewer.x, pos[c].z - viewer.z).length_squared() \
				+ (pos[c].y - viewer.y) * (pos[c].y - viewer.y)
		if d2 <= r2 or (d2 <= keep2 and _by_citizen.has(c)):
			near.append([d2, c])
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var wanted: Dictionary = {}
	for i in mini(near.size(), pool_size):
		wanted[int(near[i][1])] = true
	# Those who are no longer wanted give their puppet back.
	for c: int in _by_citizen.keys():
		if not wanted.has(c):
			_release(_by_citizen[c])
	for c: int in wanted:
		var slot: Slot = _by_citizen.get(c)
		if slot == null:
			slot = _free_slot()
			if slot == null:
				continue
			_assign(slot, c, int(variant_of.call(c)))
		slot.puppet.scale = Vector3.ONE * float(height_of.call(c))
		_follow(slot, pos[c], speed[c], yaw[c])
		if slot.shown:
			_covered[c] = 1


## Slide the puppets towards their citizen between two looks (call each frame).
func glide(delta: float) -> void:
	for slot in _slots:
		if slot.citizen < 0 or not slot.shown:
			continue
		var target: Vector3 = slot.puppet.get_meta(&"target")
		slot.puppet.position = slot.puppet.position.move_toward(target, 3.0 * delta)
		var heading: float = slot.puppet.get_meta(&"yaw")
		slot.puppet.rotation.y = lerp_angle(slot.puppet.rotation.y, heading, clampf(8.0 * delta, 0.0, 1.0))


func active_count() -> int:
	return _by_citizen.size()


func shown_count() -> int:
	var n := 0
	for slot in _slots:
		if slot.citizen >= 0 and slot.shown:
			n += 1
	return n


func _free_slot() -> Slot:
	for slot in _slots:
		if slot.citizen < 0:
			return slot
	if _slots.size() >= pool_size:
		return null
	var slot := Slot.new()
	slot.puppet = PUPPET.instantiate()
	slot.puppet.visible = false
	add_child(slot.puppet)
	slot.looks = slot.puppet.get_node("HumanAppearance") as HumanAppearance
	slot.anim = slot.puppet.get_node("AnimationPlayer") as AnimationPlayer
	_slots.append(slot)
	return slot


func _assign(slot: Slot, citizen: int, variant: int) -> void:
	slot.citizen = citizen
	_by_citizen[citizen] = slot
	slot.shown = false
	slot.puppet.visible = false
	slot.puppet.set_meta(&"target", Vector3.ZERO)
	slot.puppet.set_meta(&"yaw", 0.0)
	slot.clip = &""
	if slot.variant != variant:
		slot.variant = variant
		slot.looks.set_appearance(CrowdLooks.appearance(_seed, variant))


func _release(slot: Slot) -> void:
	_by_citizen.erase(slot.citizen)
	slot.citizen = -1
	slot.shown = false
	slot.puppet.visible = false
	if slot.anim != null:
		slot.anim.pause()
	slot.clip = &""


func _release_all() -> void:
	for slot in _slots:
		if slot.citizen >= 0:
			_release(slot)
		slot.variant = -1


func _follow(slot: Slot, at: Vector3, speed: float, yaw: float) -> void:
	var first := not slot.shown
	if first:
		if not slot.looks.shows_wanted():
			return  # its body is not baked yet: nothing shown, its far copy stays
		slot.shown = true
		slot.puppet.visible = true
		slot.puppet.position = at
		slot.puppet.rotation.y = yaw
	slot.puppet.set_meta(&"target", at)
	slot.puppet.set_meta(&"yaw", yaw)
	if slot.puppet.position.distance_to(at) > SNAP_M:
		slot.puppet.position = at
	var wanted: StringName = &"Walk" if speed > MOVING_M else &"Idle"
	if wanted != slot.clip and slot.anim != null and slot.anim.has_animation(wanted):
		slot.clip = wanted
		slot.anim.play(wanted, 0.2)
		if first:
			# Out of step with its neighbours.
			slot.anim.seek(CrowdLooks.phase_of(_seed, slot.citizen) * slot.anim.current_animation_length, true)
	if slot.anim != null:
		slot.anim.speed_scale = clampf(speed / WALK_SPEED_M, 0.6, 2.0) if wanted == &"Walk" else 1.0
