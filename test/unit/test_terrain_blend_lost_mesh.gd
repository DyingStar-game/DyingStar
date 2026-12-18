extends GutTest
## A ground fringe whose object changed its own meshes: a mined rock swaps its CSG for a MeshInstance3D (and
## back) on each cut and frees the old node (rock_mining.gd). The fringe kept the freed mesh in its list and its
## next measure read it: "Invalid access to property or key 'global_position' on a base object of type
## 'previously freed'" (terrain_blend.gd, 2026-12-10, breaking a rock into a box).
##
## godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_terrain_blend_lost_mesh.gd


func _rock() -> Node3D:
	var rock := Node3D.new()
	var mesh := MeshInstance3D.new()
	mesh.name = "Mesh"
	mesh.mesh = BoxMesh.new()
	rock.add_child(mesh)
	var blend := TerrainBlend.new()
	blend.name = "TerrainBlend"
	rock.add_child(blend)
	add_child_autofree(rock)
	return rock


## Swaps the rock's mesh node the way rock_mining.gd does: out of the tree, the old one freed, a new one in.
func _swap_mesh(rock: Node3D, free_now: bool) -> MeshInstance3D:
	var old: Node = rock.get_node("Mesh")
	rock.remove_child(old)
	if free_now:
		old.free()
	else:
		old.queue_free()
	var fresh := MeshInstance3D.new()
	fresh.name = "Mesh"
	fresh.mesh = BoxMesh.new()
	rock.add_child(fresh)
	return fresh


func test_a_freed_mesh_is_replaced_by_the_new_one() -> void:
	var rock := _rock()
	var blend: TerrainBlend = rock.get_node("TerrainBlend")
	blend.refresh()
	assert_eq(blend._targets.size(), 1, "the rock's mesh is collected")
	var fresh := _swap_mesh(rock, true)
	blend.refresh()
	assert_eq(blend._targets, [fresh] as Array[GeometryInstance3D], "the list is collected again")


func test_a_mesh_out_of_the_tree_waiting_to_be_freed_is_replaced_too() -> void:
	var rock := _rock()
	var blend: TerrainBlend = rock.get_node("TerrainBlend")
	blend.refresh()
	var fresh := _swap_mesh(rock, false)
	blend.refresh()
	assert_eq(blend._targets, [fresh] as Array[GeometryInstance3D])
	await get_tree().process_frame  # the old mesh freed before GUT counts orphans


func test_an_unchanged_object_keeps_its_list() -> void:
	var rock := _rock()
	var blend: TerrainBlend = rock.get_node("TerrainBlend")
	blend.refresh()
	var kept: Array[GeometryInstance3D] = blend._targets
	blend.refresh()
	assert_same(blend._targets, kept, "not walked again")
