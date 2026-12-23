extends GutTest
## A chart tile whose build comes back with nothing to draw is rebuilt once from the disk, then left: one under
## the view was queued again at every decision, for ever, and the centre of the chart stayed a dark square
## (PREPROD report, 2026-12).


func _mesh(points: PackedVector3Array) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func test_a_tile_with_points_is_drawable() -> void:
	assert_true(StarMapGround.drawable(_mesh(PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP]))))


func test_no_mesh_or_a_nan_point_is_not() -> void:
	assert_false(StarMapGround.drawable(null), "no mesh")
	assert_false(StarMapGround.drawable(ArrayMesh.new()), "no surface")
	assert_false(StarMapGround.drawable(_mesh(PackedVector3Array([Vector3(NAN, 0.0, 0.0), Vector3.RIGHT,
			Vector3.UP]))), "a NaN corner draws nothing")


func test_a_failed_tile_is_rebuilt_once_then_left() -> void:
	var ground: StarMapGround = autofree(StarMapGround.new())
	ground.body_key = "tarsis_3"
	var id := StarMapGround.tile_id(1024, 42)
	ground._note_failed(id)
	assert_eq(ground._pending, [id] as Array[int], "rebuilt at once, first in line")
	ground._pending.clear()
	ground._note_failed(id)
	assert_true(ground._pending.is_empty(), "twice: not queued again")
	assert_eq(int(ground._failed[id]), 2)
	ground.clear()
	assert_true(ground._failed.is_empty(), "forgotten with the rest when the body changes")
