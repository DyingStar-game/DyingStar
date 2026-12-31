extends GutTest
## The plants of a chunk taken off screen stay until the same layer is laid on what took its place (FoliageStandIns).

const FoliageBlock := preload("res://scenes/planet/nova/foliage/foliage_block.gd")
const FoliageField := preload("res://scenes/planet/nova/foliage/foliage_field.gd")
const StandIns := preload("res://scenes/planet/nova/foliage/foliage_stand_ins.gd")


class Field extends Node3D:
	var gone: Array[int] = []

	func remove_block(id: int) -> void:
		gone.append(id)

	func let_go(id: int) -> void:
		gone.append(id)


func _nodes(field: Node3D, layers: Array) -> Dictionary:
	var out := {}
	for layer: int in layers:
		var node: MultiMeshInstance3D = autofree(FoliageBlock.make("res://plant.glb", PackedFloat32Array(), 100.0, 1))
		node._field = field
		out[[null, 0, 0.0, layer]] = node
	return out


func test_a_layer_goes_once_it_is_laid_again() -> void:
	var field: Field = autofree(Field.new())
	var nodes := _nodes(field, [1, 2])
	var kept := StandIns.new()
	kept.keep(nodes, 8, 3)
	assert_eq(kept.size(), 2, "one entry a layer")
	kept.look(func(_nside: int, _ipix: int, _layer: int) -> bool: return false)
	assert_eq(field.gone, [] as Array[int], "nothing in their place yet")
	var laid := func(nside: int, ipix: int, layer: int) -> bool: return nside == 8 and ipix == 3 and layer == 2
	var now := Time.get_ticks_msec()
	kept.look(laid, now)
	assert_eq(field.gone, [] as Array[int], "the new ones come pixel by pixel: the old stay under them")
	kept.look(laid, now + FoliageField.FADE_MS)
	assert_eq(field.gone, [(nodes[[null, 0, 0.0, 2]] as Node).get_instance_id()] as Array[int], "layer 2 alone")
	kept.clear()
	assert_eq(field.gone.size(), 2, "and all of them when the planet goes")


func test_the_node_leaves_its_plants_behind() -> void:
	var field: Field = autofree(Field.new())
	var node: MultiMeshInstance3D = _nodes(field, [1]).values()[0]
	node._exit_tree()
	assert_eq(field.gone.size(), 1, "a block dropped by the camera's distance goes at once")
	node = _nodes(field, [1]).values()[0]
	node.outlive()
	node._exit_tree()
	assert_eq(field.gone.size(), 1, "a kept one does not")
