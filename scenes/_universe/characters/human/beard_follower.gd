class_name BeardFollower
extends Node

## Carries the hairs of a beard seen from close by (HairPortrait.of_beard) with the skin they grow on: the face's blend
## shapes and the turn of the neck under the head, on the frames where one of them moves. Beside the hairs, for as long as
## they are shown (HumanAppearance).
##
## The skin is a small table (BeardSkinNative) the hairs' shader reads: where each of its vertices is on the head the
## hairs were made for, and where it is now -- on another head, while a slider is dragged.

const NATIVE_PATH: String = "res://scenes/_universe/characters/human/native/BeardSkinNative.cs"

## The bones that carry the beard's skin otherwise than the head's does (HumanBank.bone_names), and per bone, per
## HairHead.beard_vertex, how much: the same for everyone.
static var _bones := PackedInt32Array()
static var _shares := PackedFloat32Array()
static var _first: Object = null  # adopt_native
static var _lock := Mutex.new()

var _native: Object = null
var _head: MeshInstance3D = null
var _skeleton: Skeleton3D = null
var _shapes := PackedInt32Array()  # LIFE_SHAPES entries that move it
var _head_at: int = -1  # in the skeleton
var _at := PackedInt32Array()  # of _bones, in the skeleton
var _head_unbind := Transform3D.IDENTITY
var _binds: Array[Transform3D] = []
var _turned: Array[Transform3D] = []  # of _bones, seen from the head
var _weights := PackedFloat64Array()
var _table: ImageTexture = null


func _init() -> void:
	name = "BeardFollower"
	process_priority = 100  # after the face (FaceLife)


## Follow the skin of [param baked]'s head -- [param live]'s blend shapes, null while the face is still -- under the hairs
## of [param portrait], drawn with [param mat]. [param head]: the face shown; [param skeleton]: the one it hangs on.
func setup(portrait: HairPortrait, mat: ShaderMaterial, baked: HumanBuilder.Baked, live: HumanBuilder.Baked, head: MeshInstance3D,
		skeleton: Skeleton3D) -> void:
	if _native == null:
		_native = native_instance()
		if _native == null:
			return
	get_ready(portrait.skin)
	_head = head
	_native.call("Setup", portrait.skin, baked.beard_skin, live.beard_moves if live != null else [], _shares)
	_shapes = _native.call("Shapes")
	_weights.resize(_shapes.size())
	_weights.fill(0.0)
	_turned.clear()
	_binds.clear()
	for bone in _bones:
		_turned.append(Transform3D.IDENTITY)
		_binds.append(baked.skin.get_bind_pose(bone))
	_head_unbind = baked.head_bind.affine_inverse()
	var image: Image = _image()
	if _table == null or _table.get_width() != image.get_width():
		_table = ImageTexture.create_from_image(image)
	else:
		_table.update(image)
	mat.set_shader_parameter(&"portrait_skin", _table)
	_follow(skeleton)
	_process(0.0)


## The bones are [param skeleton]'s: the body's, or its double's in the mirrors (whose head is not hidden from us).
func _follow(skeleton: Skeleton3D) -> void:
	if _skeleton != null and is_instance_valid(_skeleton) and _skeleton.skeleton_updated.is_connected(_on_posed):
		_skeleton.skeleton_updated.disconnect(_on_posed)
	_skeleton = skeleton
	if skeleton == null:
		return
	var bank: HumanBank = HumanMorph.shared().bank
	_head_at = skeleton.find_bone("Head")
	_at.clear()
	for bone in _bones:
		_at.append(skeleton.find_bone(bank.bone_names[bone]))
	skeleton.skeleton_updated.connect(_on_posed)
	_on_posed()


## The skeleton's final pose of the frame.
func _on_posed() -> void:
	if _head_at == -1:
		return
	var head: Transform3D = _head_unbind * _skeleton.get_bone_global_pose(_head_at).affine_inverse()
	for k in _at.size():
		if _at[k] != -1:
			_turned[k] = head * _skeleton.get_bone_global_pose(_at[k]) * _binds[k]


func _process(_delta: float) -> void:
	if _native == null or not is_instance_valid(_head):
		return
	for k in _shapes.size():
		# (The head's mesh may be the still one's for a moment: it has none.)
		_weights[k] = _head.get_blend_shape_value(_shapes[k]) if _shapes[k] < _head.get_blend_shape_count() else 0.0
	if _native.call("Update", _weights, _turned):
		_table.update(_image())


func _image() -> Image:
	return Image.create_from_data(HairHead.shared().beard_vertex.size(), 2, false, Image.FORMAT_RGBAF, _native.call("Texels"))


static func native_instance() -> Object:
	var script: Script = NativeScript.load_usable(NATIVE_PATH, ["Setup", "Update"])
	return script.new() if script != null else null


## [param native]: from native_instance(), made on the main thread, for get_ready() on a worker.
static func adopt_native(native: Object) -> void:
	if _first == null:
		_first = native


## What the session's first beard would otherwise be a frame late for (20 ms): the bones that carry the skin, and the first
## run of the code that follows it. Any thread. [param skin]: a portrait's.
static func get_ready(skin: PackedVector3Array) -> void:
	_lock.lock()
	if _bones.is_empty():
		_find_bones()
		if _first != null:
			var still: Array[Transform3D] = []
			still.resize(_bones.size())
			still.fill(Transform3D.IDENTITY)
			_first.call("Setup", skin, skin, [], _shares)
			_first.call("Update", PackedFloat64Array(), still)
	_lock.unlock()


static func _find_bones() -> void:
	var bank: HumanBank = HumanMorph.shared().bank
	var bones: PackedByteArray = bank.skin_bones
	var weights: PackedFloat32Array = bank.skin_weights
	var vertices: PackedInt32Array = HairHead.shared().beard_vertex
	var of_head: int = HairHead.shared().head_bone
	var found: Dictionary = {}  # bone -> its weights
	for v in vertices.size():
		for k in 4:
			var bone: int = bones[vertices[v] * 4 + k]
			var weight: float = weights[vertices[v] * 4 + k]
			if weight <= 0.0 or bone == of_head:
				continue
			if not found.has(bone):
				var none := PackedFloat32Array()
				none.resize(vertices.size())
				found[bone] = none
			found[bone][v] += weight
	for bone: int in found:
		_bones.append(bone)
		_shares.append_array(found[bone])
