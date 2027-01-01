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
## The walk clip (CrowdBody.WALK) is made for this ground speed (m/s), its metadata "ground_speed": feet do not slide at it.
const WALK_SPEED_M := 1.5
## A citizen who has a puppet counts as this much closer than they are: in a dense crowd the puppets do not change hands
## The closest ones, one for this many full characters and within this distance (m), have their hair strand by strand, as the players; the
## others the
## volume of hair of their light body: 40 heads of strands were 20 ms of an image (RX 7900 XTX, 2560x1440).
const PER_STRANDS := 12
const STRANDS_M := 5.0
const Glance := preload("res://scenes/_universe/characters/crowd/crowd_glance.gd")
## Their eyes above their feet (m), as those of whoever they look at.
const EYES_M := 1.6
const GuardGear := preload("res://scenes/_universe/characters/crowd/guard_gear.gd")
const WIG_SHADER := preload("res://scenes/_universe/characters/crowd/crowd_wig.gdshader")
## The volume of hair of a look (its number), or null (CrowdFar.wig_of).
var wig_of := Callable()
## at each step.
const KEEP_BIAS := 0.6
## So does a guard: they are to be seen coming, and to speak.
const GUARD_BIAS := 0.4
## The face's fine skin and lighting within this (m), kept until CLOSE_UP_KEEP_M. (Not HumanAppearance's far head: changing
## a skinned mesh on the way is a hitch of some 40 ms, seen in game.)
const CLOSE_UP_M := 7.0
const CLOSE_UP_KEEP_M := 9.0
## Puppets made in one go (prepare).
const PREPARED_AT_ONCE := 8
## A puppet this far from its citizen (m) is put on them at once.
const SNAP_M := 3.0

## How many real people at most.
@export var pool_size: int = 24
## Citizens closer than this to the camera (m) are candidates for a puppet.
@export var radius_m: float = 35.0
## A puppet keeps its citizen until they are this far (m): a margin so that nobody flickers on the edge.
@export var keep_radius_m: float = 42.0
## Who wears the guards' uniform: citizen -> true (CrowdGuards.of).
var guards: Dictionary = {}

class Slot:
	extends RefCounted
	var wig: MeshInstance3D = null  # its hair past the first few
	var puppet: Node3D
	var looks: HumanAppearance
	var anim: AnimationPlayer
	var glance: Glance
	var face: Node  # FaceLife
	var citizen: int = -1
	var variant: int = -1
	var clip: StringName = &""
	var shown: bool = false
	var close: bool = false
	var from := Vector3.ZERO
	var target := Vector3.ZERO
	var yaw := 0.0

var _slots: Array[Slot] = []
var _by_citizen: Dictionary = {}  # citizen -> Slot
## Who holds each place (CrowdSnapshot.holders). A puppet whose citizen gave their place up is given back.
var holders := PackedInt32Array():
	set(value):
		for c: int in _by_citizen.keys():
			if _holder(c) != (value[c] if c < value.size() else c):
				_release(_by_citizen[c])
		holders = value


func _holder(citizen: int) -> int:
	return holders[citizen] if citizen < holders.size() else citizen


var _seed: int = 0
var _covered := PackedInt32Array()
## Citizens to give a puppet to, [citizen, variant], the farthest first: one a frame (a body to dress each), so that a crowd
## coming into view does not stall a frame.
var _waiting: Array = []


## The citizens a puppet stands for now: their light body is not drawn.
func covered() -> PackedInt32Array:
	return _covered


## The citizens within [param keep_m] of [param viewer], the closest first, [param most] of them at most. Pure, any thread.
static func candidates(viewer: Vector3, pos: PackedVector3Array, hidden: PackedByteArray, keep_m: float, most: int) -> Array:
	var near: Array = []  # [squared distance, citizen]
	var keep2 := keep_m * keep_m
	for c in pos.size():
		if hidden[c] == 0:
			var d2 := pos[c].distance_squared_to(viewer)
			if d2 <= keep2:
				near.append([d2, c])
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	return near.slice(0, most)


## Give puppets to the closest citizens ([param near]: [method candidates]); [param walks]: who is walking, [param yaw]:
## their headings. Call at each look of the plan.
func update(crowd_seed: int, near: Array, pos: PackedVector3Array, walks: PackedByteArray, activity: PackedInt32Array,
		yaw: PackedFloat32Array, variant_of: Callable, height_of: Callable, gust := 0.0, once := {}) -> void:
	if crowd_seed != _seed:
		_release_all()
		_seed = crowd_seed
	_covered.clear()
	var r2 := radius_m * radius_m
	var wanted: Dictionary = {}  # citizen -> squared distance
	var ranked: Array = near.map(func(e: Array) -> Array:
		return [e[0], e[1], e[0] * (KEEP_BIAS * KEEP_BIAS if _by_citizen.has(e[1]) else 1.0)
				* (GUARD_BIAS * GUARD_BIAS if guards.has(e[1]) else 1.0)])
	ranked.sort_custom(func(a: Array, b: Array) -> bool: return a[2] < b[2])
	for entry: Array in ranked:
		if wanted.size() >= pool_size:
			break
		if entry[0] <= r2 or _by_citizen.has(entry[1]):
			wanted[entry[1]] = entry[0]
	# Those who are no longer wanted give their puppet back.
	for c: int in _by_citizen.keys():
		if not wanted.has(c):
			_release(_by_citizen[c])
	_waiting.clear()
	var combed := 0
	var closest: Array = wanted.keys()
	closest.sort_custom(func(a: int, b: int) -> bool: return wanted[a] < wanted[b])
	for c: int in closest:
		var slot: Slot = _by_citizen.get(c)
		if slot == null:
			_waiting.push_front([c, int(variant_of.call(c))])
			continue  # their light body stays until their turn
		var wide := CrowdLooks.width_of(crowd_seed, _holder(c))
		slot.puppet.scale = Vector3(wide, float(height_of.call(c)), wide)
		var close := CLOSE_UP_KEEP_M if slot.close else CLOSE_UP_M
		slot.close = wanted[c] < close * close
		_comb(slot, combed * PER_STRANDS < pool_size and wanted[c] < STRANDS_M * STRANDS_M)
		combed += 1
		slot.looks.set_detail(slot.close)
		var clip := CrowdBody.CLIPS[CrowdLooks.clip_of(crowd_seed, c, activity[c], walks[c], gust)]
		if activity[c] == CrowdPlan.Activity.STARTLED:
			clip = CrowdBody.STARTLED
		slot.face.set(&"expression", &"fear" if walks[c] == 2 or activity[c] >= CrowdPlan.Activity.URGING
				else (&"surprise" if activity[c] >= CrowdPlan.Activity.ALARMED else &"neutral"))
		_follow(slot, pos[c], clip, yaw[c], once.get(c, []))
		if slot.shown:
			_covered.append(c)


## Slide the puppets to [param progress] (0..1) of the way to where their citizen is (call each frame). [param people]: the
## feet of the players around (same frame), whom the closest citizens look at.
func slide(progress: float, delta: float, people: Array = []) -> void:
	if not _waiting.is_empty():
		var next: Array = _waiting.pop_back()
		var free := _free_slot(next[1])
		if free != null:
			_assign(free, next[0])  # shown at the next look
	for slot in _slots:
		if slot.citizen < 0 or not slot.shown:
			continue
		slot.puppet.position = slot.from.lerp(slot.target, progress)
		slot.puppet.rotation.y = lerp_angle(slot.puppet.rotation.y, slot.yaw, clampf(6.0 * delta, 0.0, 1.0))
		if slot.glance != null:
			_look_at_someone(slot, people, delta)


func _look_at_someone(slot: Slot, people: Array, delta: float) -> void:
	var closest := Vector3.INF
	var least := Glance.REACH_M * Glance.REACH_M
	for at: Vector3 in people:
		var d2 := at.distance_squared_to(slot.puppet.position)
		if d2 < least:
			least = d2
			closest = at
	if closest == Vector3.INF:
		slot.glance.look(closest, delta)
		slot.face.set(&"has_gaze_point", false)
		return
	var looks := slot.glance.look((closest - slot.puppet.position).rotated(Vector3.UP, -slot.puppet.rotation.y), delta)
	slot.face.set(&"has_gaze_point", looks)
	if looks:
		slot.face.set(&"gaze_point", to_global(closest + Vector3.UP * EYES_M))


## The clip the puppet of [param citizen] plays and where it is in it (s): [clip, at], [] without a puppet.
func pose_of(citizen: int) -> Array:
	var slot: Slot = _by_citizen.get(citizen)
	if slot == null or not slot.shown or slot.anim == null or slot.anim.current_animation == "":
		return []
	return [StringName(slot.anim.current_animation), slot.anim.current_animation_position]


## The puppet of [param citizen] as shown, null without one.
func body_of(citizen: int) -> Node3D:
	var slot: Slot = _by_citizen.get(citizen)
	return slot.puppet if slot != null and slot.shown else null


## Take the puppet of [param citizen] away at once. Their light body, hidden under it, stays so until the next look.
func let_go(citizen: int) -> void:
	if _by_citizen.has(citizen):
		_release(_by_citizen[citizen])


func active_count() -> int:
	return _by_citizen.size()


func shown_count() -> int:
	var n := 0
	for slot in _slots:
		if slot.citizen >= 0 and slot.shown:
			n += 1
	return n


## A puppet nobody uses in the look [param variant], or null: that citizen stays a light body. None is made nor dressed again
## here: a new skinned body on the way is a hitch of some 40 ms (prepare makes them all beforehand).
func _free_slot(variant: int) -> Slot:
	if _by_citizen.size() >= pool_size:
		return null
	for slot in _slots:
		if slot.citizen < 0 and slot.variant == variant:
			return slot
	return null


## How many puppets of each look are kept: those shown, and up to twice as many in reserve.
func each_look() -> int:
	return ceili(float(pool_size + mini(pool_size * 2, CrowdLooks.VARIANTS * 2)) / CrowdLooks.VARIANTS) if pool_size > 0 else 0


## Make the next puppets of the reserve, dressed and hidden, PREPARED_AT_ONCE at most; true once all are there. Call when the
## bodies of all the looks are baked: arriving in a village, a few short hitches while it loads, and none after.
func prepare(crowd_seed: int) -> bool:
	if crowd_seed != _seed:
		_release_all()
		_seed = crowd_seed
	var have := PackedInt32Array()
	have.resize(CrowdLooks.VARIANTS)
	var idle: Array[Slot] = []  # made for another village's looks
	for slot in _slots:
		if slot.variant >= 0:
			have[slot.variant] += 1
		else:
			idle.append(slot)
	var made := 0
	for round_of in each_look():
		for variant in CrowdLooks.VARIANTS:
			if have[variant] > round_of:
				continue
			if made >= PREPARED_AT_ONCE:
				return false
			var slot: Slot = idle.pop_back() if not idle.is_empty() else _new_slot()
			slot.variant = variant
			slot.looks.set_appearance(CrowdLooks.coloured(CrowdLooks.appearance(_seed, variant), 0))
			have[variant] += 1
			made += 1
	return true


## The puppets of a village that is gone, dressed, for the next one or for coming back to it (_seed: whose looks they wear).
static var _reserve: Array[Slot] = []
static var _reserve_seed := 0


func _ready() -> void:
	for slot in _reserve:
		if not is_instance_valid(slot.puppet):
			continue  # a release build does not check: adding a freed puppet crashes the game
		add_child(slot.puppet)
		slot.anim.pause()
		_slots.append(slot)
	if not _reserve.is_empty():
		_seed = _reserve_seed
	_reserve = []


## Keep the puppets for the next village, this one is going. The client calls it before it takes the village apart a leaf at a
## time (client.gd _retire): at PREDELETE they would be freed already. Nothing when a reserve is kept: these go with the village.
func set_aside() -> void:
	if not _reserve.is_empty():
		return
	_waiting.clear()
	_by_citizen.clear()
	_covered.clear()
	var kept: Array[Slot] = []
	for slot in _slots:
		if not is_instance_valid(slot.puppet) or slot.puppet.get_parent() != self:
			continue
		if slot.citizen >= 0:
			slot.citizen = -1
			slot.shown = false
			slot.clip = &""
			slot.puppet.visible = false
		remove_child(slot.puppet)
		kept.append(slot)
	_slots = []
	_reserve = kept
	_reserve_seed = _seed


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and Engine.get_main_loop() is SceneTree \
			and (Engine.get_main_loop() as SceneTree).root.is_inside_tree():
		set_aside()


## Free the puppets kept from a village that is gone (the game leaves the world).
static func forget() -> void:
	for slot in _reserve:
		slot.puppet.free()
	_reserve = []


func _new_slot() -> Slot:
	var slot := Slot.new()
	slot.puppet = PUPPET.instantiate()
	slot.puppet.visible = false
	# Its shadow is its light body's (CrowdFar.show_composed): strand by strand, those of 40 people were 9 ms of an image.
	for mesh: Node in slot.puppet.find_children("*", "GeometryInstance3D", true, false):
		(mesh as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(slot.puppet)
	slot.looks = slot.puppet.get_node("HumanAppearance") as HumanAppearance
	slot.anim = slot.puppet.get_node("AnimationPlayer") as AnimationPlayer
	slot.anim.add_animation_library(CrowdBody.Gestures.LIBRARY, CrowdBody.Gestures.library())
	slot.anim.pause()
	slot.face = slot.puppet.get_node("FaceLife")
	slot.glance = Glance.on(slot.puppet.find_children("*", "Skeleton3D", true, false)[0])
	_slots.append(slot)
	return slot


func _assign(slot: Slot, citizen: int) -> void:
	slot.citizen = citizen
	_by_citizen[citizen] = slot
	slot.shown = false
	slot.puppet.visible = false
	slot.clip = &""
	slot.glance.become(_seed, citizen)
	GuardGear.wear(slot.looks, guards.has(citizen))
	slot.looks.dye = CrowdLooks.dye_of(_seed, _holder(citizen), guards.has(citizen))
	slot.looks.set_appearance(CrowdLooks.citizen_look(_seed, _holder(citizen)))  # the same body: colours only


## Hair strand by strand for [param slot], or its volume of hair.
func _comb(slot: Slot, strands: bool) -> void:
	var hair := slot.looks.hair_mesh()
	if hair == null or not wig_of.is_valid() or not slot.looks.shows_wanted():
		return
	if slot.wig == null or slot.wig.get_parent() != hair.get_parent():
		slot.wig = MeshInstance3D.new()
		slot.wig.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		slot.wig.material_override = _wig_material()
		hair.get_parent().add_child(slot.wig)
	slot.wig.mesh = wig_of.call(slot.variant)
	if slot.wig.mesh == null:
		strands = true
	var colour := slot.looks.appearance.hair_colour().srgb_to_linear()
	slot.wig.set_instance_shader_parameter(&"hair_colour", Vector4(colour.r, colour.g, colour.b, 1.0))
	hair.visible = strands and not slot.looks.hatted
	slot.wig.visible = not strands and not slot.looks.hatted


static var _wig_shared: ShaderMaterial = null


static func _wig_material() -> ShaderMaterial:
	if _wig_shared == null:
		_wig_shared = ShaderMaterial.new()
		_wig_shared.shader = WIG_SHADER
	return _wig_shared


func _release(slot: Slot) -> void:
	_by_citizen.erase(slot.citizen)
	slot.citizen = -1
	slot.shown = false
	slot.puppet.visible = false
	if slot.anim != null:
		slot.anim.pause()
	slot.clip = &""


func _release_all() -> void:
	_waiting.clear()
	for slot in _slots:
		if slot.citizen >= 0:
			_release(slot)
		slot.variant = -1


func _follow(slot: Slot, at: Vector3, clip: StringName, yaw: float, once: Array) -> void:
	var first := not slot.shown
	if first:
		if not slot.looks.shows_wanted():
			return  # its body is not baked yet: nothing shown, its light body stays
		slot.shown = true
		slot.puppet.visible = true
		slot.puppet.position = at
		slot.puppet.rotation.y = yaw
	slot.from = slot.puppet.position
	slot.target = at
	slot.yaw = yaw
	if slot.from.distance_to(at) > SNAP_M:
		slot.from = at
	# A gesture is made once, then they look about.
	if clip == slot.clip and clip == CrowdBody.STARTLED and not slot.anim.is_playing():
		slot.anim.play(&"ds_idle_2", 0.3)
	if clip != slot.clip and slot.anim != null and slot.anim.has_animation(clip):
		slot.clip = clip
		slot.anim.play(clip, 0.25)
		if not once.is_empty():
			slot.anim.seek(clampf(once[0], 0.0, 0.99) * slot.anim.current_animation_length, true)
		elif first or clip != CrowdBody.STARTLED:
			# Out of step with its neighbours.
			slot.anim.seek(CrowdLooks.phase_of(_seed, slot.citizen) * slot.anim.current_animation_length, true)
		slot.anim.speed_scale = CrowdFar.WALK_RATE if clip == CrowdBody.WALK else 1.0
