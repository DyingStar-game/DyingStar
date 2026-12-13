class_name CrowdFar
extends Node3D

## CLIENT: the crowd seen from afar, with real bodies. One look per variant (CrowdLooks), baked once by HumanMeshCache and
## drawn with one MultiMesh per part (body and clothes, head, hair) for all the citizens who wear it: 900 people are a
## few dozen draw calls. The bodies stand in the pose they were modelled in (arms down, no walk cycle): at this distance
## it is the silhouette, the clothes and the colours that count; the ones close enough to be looked at are real puppets
## (CrowdNear), which hide their copy here.
##
## Until a variant is baked its citizens are not drawn here (VillageCrowd keeps drawing capsules for them).

## Floats of one instance in a MultiMesh buffer (a 3x4 transform).
const STRIDE := 12

## One look (variant): its three parts and what they were made with.
class Look:
	extends RefCounted
	var baked: HumanBuilder.Baked
	var parts: Array[MultiMeshInstance3D] = []
	## The part that wears the hair (its instances are placed apart: the hair hangs on the head), or null.
	var hair_part: MultiMeshInstance3D = null
	var hair_offset := Transform3D.IDENTITY
	var citizens := PackedInt32Array()  # everyone who wears it (drawn by this look when shown)
	var buffer := PackedFloat32Array()
	var hair_buffer := PackedFloat32Array()

var _seed: int = 0
var _variants: Array[Look] = []
var _of := PackedInt32Array()
var _height := PackedFloat32Array()
var _yaw := PackedFloat32Array()
var _from := PackedVector3Array()
var _to := PackedVector3Array()
var _hidden := PackedByteArray()
var _skip := PackedByteArray()
var _reach_m: float = 1000.0


## The village's seed and how many citizens are drawn (changes: the looks of the citizens are drawn again).
func configure(crowd_seed: int, count: int, reach_m: float) -> void:
	_reach_m = reach_m
	if crowd_seed == _seed and _of.size() == count and not _variants.is_empty():
		return
	for v in _variants:
		for part in v.parts:
			part.queue_free()
	_variants.clear()
	_seed = crowd_seed
	_of.resize(count)
	_height.resize(count)
	_yaw.resize(count)
	_yaw.fill(0.0)
	var lists: Array = []
	for k in CrowdLooks.VARIANTS:
		lists.append([])
	for c in count:
		_of[c] = CrowdLooks.variant_of(crowd_seed, c)
		_height[c] = CrowdLooks.height_of(crowd_seed, c)
		(lists[_of[c]] as Array).append(c)
	# Built apart then given: a Packed*Array reached through a property is a copy, changing it changes nothing.
	for k in CrowdLooks.VARIANTS:
		var look := Look.new()
		look.citizens = PackedInt32Array(lists[k])
		_variants.append(look)
	_from.resize(count)
	_to.resize(count)
	_hidden.resize(count)
	_skip.resize(count)


func variant_of(citizen: int) -> int:
	return _of[citizen] if citizen < _of.size() else 0


func height_of(citizen: int) -> float:
	return _height[citizen] if citizen < _height.size() else 1.0


## Whether the variant's body is baked and drawn here.
func is_ready(variant: int) -> bool:
	return variant < _variants.size() and _variants[variant].baked != null


## How many variants are baked.
func ready_count() -> int:
	var n := 0
	for v in _variants:
		if v.baked != null:
			n += 1
	return n


## Ask for the bodies not yet baked (a few at a time: the cache bakes two at once) and take the finished ones.
func poll_bakes() -> void:
	if OS.has_feature("dedicated_server") or _variants.is_empty() or not HumanBuilder.warm():
		return
	HumanMeshCache.poll()
	for i in _variants.size():
		var v: Look = _variants[i]
		if v.baked != null or v.citizens.is_empty():
			continue
		var baked := HumanMeshCache.request(CrowdLooks.appearance(_seed, i), true)
		if baked != null:
			_build(i, baked)


## Where each citizen was and is, who is hidden (asleep, at work inside) and who is drawn by a puppet instead (skip).
func retarget(from: PackedVector3Array, to: PackedVector3Array, hidden: PackedByteArray, skip: PackedByteArray,
		yaw: PackedFloat32Array) -> void:
	var n := mini(_of.size(), to.size())
	for c in n:
		_from[c] = from[c] if c < from.size() else to[c]
		_to[c] = to[c]
		_hidden[c] = hidden[c]
		_skip[c] = skip[c] if c < skip.size() else 0
		_yaw[c] = yaw[c] if c < yaw.size() else 0.0


## Put every citizen at [param progress] (0..1) of the way from where they were to where they are.
func place(progress: float) -> void:
	for v in _variants:
		if v.baked == null:
			continue
		# Taken out of the look so that they are the only reference: written in place, not copied at each write.
		var body := v.buffer
		var hair := v.hair_buffer
		v.buffer = PackedFloat32Array()
		v.hair_buffer = PackedFloat32Array()
		var shown := 0
		for c in v.citizens:
			if _hidden[c] != 0 or _skip[c] != 0:
				continue
			var at: Vector3 = _from[c].lerp(_to[c], progress)
			var placed := Transform3D(Basis(Vector3.UP, _yaw[c]).scaled(Vector3.ONE * _height[c]), at)
			var o := shown * STRIDE
			var row := _row(placed)
			for i in STRIDE:
				body[o + i] = row[i]
			if not hair.is_empty():
				row = _row(placed * v.hair_offset)
				for i in STRIDE:
					hair[o + i] = row[i]
			shown += 1
		v.buffer = body
		v.hair_buffer = hair
		for part in v.parts:
			part.multimesh.buffer = hair if part == v.hair_part else body
			part.multimesh.visible_instance_count = shown


## A transform as a MultiMesh buffer holds it: three rows of the basis, each followed by the origin's coordinate.
static func _row(t: Transform3D) -> PackedFloat32Array:
	return PackedFloat32Array([t.basis.x.x, t.basis.y.x, t.basis.z.x, t.origin.x, t.basis.x.y, t.basis.y.y, t.basis.z.y,
			t.origin.y, t.basis.x.z, t.basis.y.z, t.basis.z.z, t.origin.z])


func _build(index: int, baked: HumanBuilder.Baked) -> void:
	var v: Look = _variants[index]
	v.baked = baked
	var look := CrowdLooks.appearance(_seed, index)
	var count: int = v.citizens.size()
	v.buffer = _zeros(count * STRIDE)
	_part(v, baked.mesh, baked.surface_assets, look, count)
	_part(v, baked.head_mesh, baked.head_surface_assets, look, count)
	if baked.hair_mesh != null:
		var bone: int = HumanMorph.shared().bank.bone_names.find("Head")
		var head: Transform3D = baked.rests[bone] if bone != -1 else Transform3D.IDENTITY
		v.hair_offset = head * baked.hair_transform
		v.hair_buffer = _zeros(count * STRIDE)
		v.hair_part = _part(v, baked.hair_mesh, [baked.hair_asset], look, count)


## One MultiMesh of the variant. Its materials are put on the (shared) mesh: the avatars set their own on their instances,
## which come first, so they are not changed.
func _part(v: Look, mesh: Mesh, assets: Array, look: CharacterAppearance, count: int) -> MultiMeshInstance3D:
	if mesh == null:
		return null
	for s in mesh.get_surface_count():
		mesh.surface_set_material(s, CharacterMaterials.human_material(assets[s], look, false))
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = mesh
	multimesh.instance_count = count
	multimesh.visible_instance_count = 0
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = multimesh
	instance.name = "Look%d_%d" % [_variants.find(v), v.parts.size()]
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.custom_aabb = AABB(Vector3(-_reach_m, -50.0, -_reach_m), Vector3(2.0 * _reach_m, 150.0, 2.0 * _reach_m))
	HumanAppearance.dress_params(instance, look)
	add_child(instance)
	v.parts.append(instance)
	return instance


static func _zeros(size: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(size)
	out.fill(0.0)
	return out
