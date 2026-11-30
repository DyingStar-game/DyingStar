class_name PropBatch
extends MultiMeshInstance3D
## One mesh drawn for every sleeping prop of one place that wears it (PropDormancy): a shelf's 24 crates
## are one draw of their box, one of their plates' paper, one of the bezels, where they were 24 nodes
## each with labels, plates and bodies. Child of a PropDormancy holder, itself a child of the props'
## parent (a shelf, a building, the planet), so the instances ride that frame and their transforms
## stay small numbers (a MultiMesh keeps them in single precision).
##
## A slot is handed out per sleeping mesh and taken back when its prop wakes; the last instance moves
## into the freed one. Empty, the batch frees itself.

## One instance of the batch, held by the prop's sleep record. Its index moves when another is freed.
class Slot:
	extends RefCounted
	var batch: PropBatch = null
	var index: int = -1

## Paper of a crate plate, day [0] and backlit [1]: set when the batch draws plates, switched by its
## own Photocell like the plates it stands for.
var pair: Array = []
## What this batch draws, as PropDormancy keys it (holder, mesh, look, shadow, layers, ranges).
var look: Array = []

var _slots: Array[Slot] = []
var _xforms: Array[Transform3D] = []


func _init() -> void:
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.instance_count = 0


## Set the mesh and the look this batch draws with: those of [param from], the mesh node it stands for.
func dress(mesh_res: Mesh, material: Material, from: GeometryInstance3D) -> void:
	multimesh.mesh = mesh_res
	material_override = material
	cast_shadow = from.cast_shadow
	layers = from.layers
	visibility_range_begin = from.visibility_range_begin
	visibility_range_end = from.visibility_range_end
	visibility_range_begin_margin = from.visibility_range_begin_margin
	visibility_range_end_margin = from.visibility_range_end_margin
	visibility_range_fade_mode = from.visibility_range_fade_mode


## Photocell contract (when [member pair] is set): the plates' backlight on at dusk.
func set_lit(on: bool, _animate: bool = false) -> void:
	if pair.size() == 2:
		material_override = pair[1 if on else 0]


func count() -> int:
	return _slots.size()


## A new instance at [param xform] (in this batch's frame).
func add_instance(xform: Transform3D) -> Slot:
	if _slots.size() >= multimesh.instance_count:
		_grow()
	var slot := Slot.new()
	slot.batch = self
	slot.index = _slots.size()
	_slots.append(slot)
	_xforms.append(xform)
	multimesh.set_instance_transform(slot.index, xform)
	multimesh.visible_instance_count = _slots.size()
	return slot


## Give back [param slot]: the last instance takes its place. The batch frees itself once empty.
func remove_instance(slot: Slot) -> void:
	if slot == null or slot.batch != self or slot.index < 0 or slot.index >= _slots.size():
		return
	var last := _slots.size() - 1
	if slot.index != last:
		var moved: Slot = _slots[last]
		moved.index = slot.index
		_slots[slot.index] = moved
		_xforms[slot.index] = _xforms[last]
		multimesh.set_instance_transform(slot.index, _xforms[last])
	_slots.pop_back()
	_xforms.pop_back()
	slot.batch = null
	slot.index = -1
	multimesh.visible_instance_count = _slots.size()
	if _slots.is_empty():
		var holder := get_parent()
		queue_free()
		# The holder goes with its last batch (a Photocell is not one).
		if holder != null and holder.get_children().all(func(c: Node) -> bool: return c == self or c.is_queued_for_deletion()):
			holder.queue_free()


## Room for twice as many: the instance data is set again from our own copy (reading it back from the
## MultiMesh would ask the GPU).
func _grow() -> void:
	multimesh.instance_count = maxi(8, multimesh.instance_count * 2)
	for i in _xforms.size():
		multimesh.set_instance_transform(i, _xforms[i])
	multimesh.visible_instance_count = _slots.size()
