extends MultiMeshInstance3D
## One block of plants of the scatter, in the place of a MultiMesh node (NovaScatter.build_node): it draws nothing itself,
## it tells the field of its chunks (FoliageField) where the block's plants stand while it is in the tree.
## Loaded by path.

const FoliageField := preload("res://scenes/planet/nova/foliage/foliage_field.gd")

var plant := ""
var rows := PackedFloat32Array()
var view := 0.0
var reach := 1.0  # Graphics > Terrain distance
var _field: Node3D = null
var _outlives := false


static func make(path: String, block_rows: PackedFloat32Array, view_m: float, on_layers: int, mult := 1.0) -> MultiMeshInstance3D:
	var node: MultiMeshInstance3D = (load("res://scenes/planet/nova/foliage/foliage_block.gd") as GDScript).new()
	node.plant = path
	node.rows = block_rows
	node.view = view_m
	node.reach = mult
	node.layers = on_layers
	return node


func _enter_tree() -> void:
	var chunk := get_parent() as Node3D
	_field = FoliageField.at(chunk.get_parent())
	_field.set_reach(reach)
	_field.add_block(get_instance_id(), plant, rows, chunk.position, view, layers)


## The plants stay in the field when this node goes (FoliageStandIns takes them off: remove_block of its instance id).
## The field, null when they are not in it.
func outlive() -> Node3D:
	if not is_instance_valid(_field):
		return null
	_outlives = true
	return _field


## NovaScatter.set_view_mult, for a block of plants.
func set_view_mult(mult: float) -> void:
	reach = mult
	if is_instance_valid(_field):
		_field.set_reach(mult)


func _exit_tree() -> void:
	if is_instance_valid(_field) and not _outlives:
		_field.remove_block(get_instance_id())
	_field = null
