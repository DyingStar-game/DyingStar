class_name CharpySandView
extends RefCounted
## Charpy, layer 10 (look): draws the wind's sand wear on an object's meshes, client side. Each mesh gets an
## overlay pass (charpy_sand.gdshader, its material_overlay: every surface, whatever its material, so a
## crate or a wall wears like a truck) with how far the sand wore the object and the side it came from;
## none at all while it is not worn. A new amount only changes the passes' parameters.

const SHADER := preload("res://scenes/common/charpy/charpy_sand.gdshader")
## Meta on a MeshInstance3D: the overlay it had before the sand's (put back when the wear is cleared).
const BEFORE_META := &"charpy_sand_before"

var _frame: Node3D
var _targets: Array[MeshInstance3D] = []
var _passes: Dictionary = {}  # MeshInstance3D -> its sand pass


## [param frame]: the node the side is written in (the object).
func _init(frame: Node3D) -> void:
	_frame = frame


## The meshes to wear (descendants of the frame).
func set_targets(targets: Array[MeshInstance3D]) -> void:
	_targets = targets


## Show [param amount] (0..1) of wear from [param from_side] (unit vector, the frame's): 0 takes it away.
func show_wear(amount: float, from_side: Vector3) -> void:
	for mi in _targets:
		if not is_instance_valid(mi):
			continue
		if amount <= 0.0 or _shattered(mi):
			_clear(mi)  # nothing worn, or a pane gone: no haze left hanging where the glass was
			continue
		var pass_mat: ShaderMaterial = _passes.get(mi)
		if pass_mat == null:
			pass_mat = ShaderMaterial.new()
			pass_mat.shader = SHADER
			mi.set_meta(BEFORE_META, mi.material_overlay)
			mi.material_overlay = pass_mat
			_passes[mi] = pass_mat
		pass_mat.set_shader_parameter("mesh_to_frame", Projection(_to_frame(mi)))
		pass_mat.set_shader_parameter("sand_amount", clampf(amount, 0.0, 1.0))
		pass_mat.set_shader_parameter("sand_from", from_side if from_side.length_squared() > 1e-6 else Vector3.FORWARD)


## Whether [param mi] carries a sand pass now.
func is_worn(mi: MeshInstance3D) -> bool:
	return _passes.has(mi)


## Whether every surface of [param mi] is a shattered pane (CharpyDents.gone_material).
static func _shattered(mi: MeshInstance3D) -> bool:
	if mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return false
	for i in mi.mesh.get_surface_count():
		if mi.get_surface_override_material(i) != CharpyDents.gone_material():
			return false
	return true


func _clear(mi: MeshInstance3D) -> void:
	if not _passes.has(mi):
		return
	mi.material_overlay = mi.get_meta(BEFORE_META, null)
	mi.remove_meta(BEFORE_META)
	_passes.erase(mi)


## [param mi]'s transform in the frame, by its parents' local transforms (exact far from the origin).
func _to_frame(mi: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node = mi
	while n != null and n != _frame:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t
