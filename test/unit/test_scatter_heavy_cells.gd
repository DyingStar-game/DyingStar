extends GutTest
## A block of a heavy model of the scatter (NovaScatter.heavy_cells): the stones' carpets of Tarsis 4's screes are drawn cell by
## cell, so that only those near the camera are at their finest. The same objects, each once, on cells no wider than said.

const CARPET := "res://assets/planets/tarsis_4/environment/scree/scree_stones_1.glb"
const BLOCK_M := 184.0
const COUNT := 475


func _carpet() -> Mesh:
	var scene := (load(CARPET) as PackedScene).instantiate()
	var mesh := NovaScatter.with_lods(NovaScatter.lod_levels(scene.find_children("*", "MeshInstance3D", true, false)))
	scene.free()
	return mesh


func _center() -> Vector3:
	return Vector3(2.0, 3.0, -1.5).normalized() * 5875000.0


## [param count] objects over a square of BLOCK_M on the ground at _center.
func _rows(count: int) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 12
	var up := _center().normalized()
	var east := up.cross(Vector3.UP).normalized()
	var north := up.cross(east)
	var rows := PackedFloat32Array()
	for i in count:
		var p := east * (rng.randf() - 0.5) * BLOCK_M + north * (rng.randf() - 0.5) * BLOCK_M + up * rng.randf() * 40.0
		rows.append_array([1.0, 0.0, 0.0, p.x, 0.0, 1.0, 0.0, p.y, 0.0, 0.0, 1.0, p.z, p.x, p.y, p.z, -13.0])
	return rows


## The rows of [param block] as one sorted list of texts.
func _sorted(block: Array[PackedFloat32Array]) -> Array:
	var out := []
	for rows in block:
		for at in range(0, rows.size(), NovaScatter.ROW):
			out.append(str(rows.slice(at, at + NovaScatter.ROW)))
	out.sort()
	return out


func test_a_heavy_block_is_cut_and_keeps_every_object() -> void:
	var rows := _rows(COUNT)
	var carpet := _carpet()
	var t0 := Time.get_ticks_usec()
	var cells := NovaScatter.heavy_cells(carpet, rows, _center())
	gut.p("cut in %d cells in %.2f ms" % [cells.size(), (Time.get_ticks_usec() - t0) / 1000.0])
	assert_between(cells.size(), 16, 25)
	var whole: Array[PackedFloat32Array] = [rows]
	assert_eq(_sorted(cells), _sorted(whole))
	var up := _center().normalized()
	var east := up.cross(Vector3.UP).normalized()
	for cell in cells:
		for along: Vector3 in [east, up.cross(east)]:
			var from := INF
			var to := -INF
			for at in range(0, cell.size(), NovaScatter.ROW):
				var x := Vector3(cell[at + 3], cell[at + 7], cell[at + 11]).dot(along)
				from = minf(from, x)
				to = maxf(to, x)
			assert_lt(to - from, NovaScatter.HEAVY_CELL_M + 0.01)


func test_a_light_block_stays_whole() -> void:
	assert_eq(NovaScatter.heavy_cells(_carpet(), _rows(20), _center()).size(), 1)
	assert_eq(NovaScatter.heavy_cells(BoxMesh.new(), _rows(COUNT), _center()).size(), 1)


func test_the_node_of_a_heavy_block() -> void:
	var rows := _rows(COUNT)
	var node := NovaScatter.build_node([_carpet(), 0, 240.0, 11, true], rows, 1, _center(), 1.0, true)
	var drawn := 0
	for cell: MultiMeshInstance3D in node.get_children():
		drawn += cell.multimesh.instance_count
	assert_eq(drawn, COUNT)
	NovaScatter.set_view_mult(node, 2.0)
	for cell: MultiMeshInstance3D in node.get_children():
		assert_almost_eq(float(cell.get_instance_shader_parameter("fade_end_m")), 480.0, 0.01)
	node.free()
