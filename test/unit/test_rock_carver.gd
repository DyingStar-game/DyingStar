extends GutTest
## A cut rock piece carved by planes on a worker (RockCarver.cs, RockCarve) is the piece CSG carved: same box, same
## volume, same hull. The server and a client that carve differently would not agree on what can be carried.
##
## godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_rock_carver.gd

const ROCK := "res://scenes/_universe/environment/terrain/rocks/rock_mining_sm.tscn"


func _cut(turn: Vector3, offset: float, side: int, seq: int = 0) -> Dictionary:
	return {"fractured": true, "rotation_x": turn.x, "rotation_y": turn.y, "rotation_z": turn.z,
			"plane_offset": offset, "keep_side": side, "seq": seq}


## What CSG leaves of [param mesh], with the very boxes RockMining subtracts.
func _by_csg(mesh: Mesh, cuts: Array) -> Mesh:
	var rock := RockMining.new()
	var csg := CSGMesh3D.new()
	csg.mesh = mesh
	rock.add_child(csg)
	for cut: Dictionary in cuts:
		csg.add_child(rock._make_cut_box(cut))
	rock.remove_child(csg)
	add_child(csg)
	csg.call("_update_shape")
	var baked := csg.get_meshes()[1] as Mesh
	csg.free()
	rock.free()
	return baked


func _by_carver(mesh: Mesh, cuts: Array) -> Dictionary:
	assert_true(RockCarve.usable(), "the C# assembly is built")
	return RockCarve._carve(RockCarve._carver[0], mesh.surface_get_arrays(0), RockCarve._planes(cuts))


func _volume(mesh: Mesh) -> float:
	var faces := mesh.get_faces()
	var sum := 0.0
	for i in range(0, faces.size(), 3):
		sum += faces[i].dot(faces[i + 2].cross(faces[i + 1])) / 6.0
	return sum


func _assert_same_piece(mesh: Mesh, cuts: Array, label: String) -> void:
	var expected := _by_csg(mesh, cuts)
	var piece := _by_carver(mesh, cuts)
	if piece.is_empty():
		fail_test("%s: the carver declined it" % label)
		return
	var carved: Mesh = piece.mesh
	var box := carved.get_aabb()
	var wanted := expected.get_aabb()
	assert_lt((box.position - wanted.position).length() + (box.end - wanted.end).length(), 1.0e-4, "%s: same box" % label)
	assert_almost_eq(_volume(carved) / _volume(expected), 1.0, 0.002, "%s: same volume" % label)
	var hull := AABB(piece.points[0], Vector3.ZERO)
	for point: Vector3 in piece.points:
		hull = hull.expand(point)
	assert_lt((hull.position - box.position).length() + (hull.end - box.end).length(), 1.0e-4, "%s: a hull its size" % label)


func test_field_rocks_are_cut_as_csg_cuts_them() -> void:
	seed(7)
	var maker := RockMining.new()
	for path: String in ["rock_mining_001.mesh", "rock_medium.res", "rock_large.res"]:
		var mesh := load("res://assets/_universe/environment/terrain/rocks/" + path) as Mesh
		var cuts: Array = []
		for depth in 3:
			var box := mesh.get_aabb() if cuts.is_empty() else _by_csg(mesh, cuts).get_aabb()
			var plane := maker._compute_fracture_plane(box)
			cuts.append(_cut(Vector3(plane.rotation_x, plane.rotation_y, plane.rotation_z), plane.plane_offset, 1 + depth % 2))
			_assert_same_piece(mesh, cuts, "%s, %d cuts" % [path, cuts.size()])
	maker.free()


func test_mine_blocks_are_cut_as_csg_cuts_them() -> void:
	seed(11)
	var mine := MineSite.new()
	mine.seed = 4242
	mine._layout = MineLayout.generate(mine.seed, mine.layout_settings(), MineLayout.STYLE_STRAIGHT)
	mine._dug = MineLayout.dug(mine._layout, mine.faces, mine.gallery_max_m)
	var from := float(mine._dug[0])
	var blocks := MineFracture.build(MineFracture.plan(mine, 0, 0, from, from + mine.layer_m, 0.0))
	var maker := RockMining.new()
	var seen := 0
	for block: Dictionary in blocks:
		if MineFracture.is_dust(block):
			continue
		seen += 1
		var mesh := MineFracture.rock_mesh(block)
		var plane := maker._compute_fracture_plane(mesh.get_aabb())
		_assert_same_piece(mesh, [_cut(Vector3(plane.rotation_x, plane.rotation_y, plane.rotation_z), plane.plane_offset,
				1 + seen % 2)], "block %d" % int(block.index))
	assert_gt(seen, 10)
	maker.free()
	mine.free()


func test_the_two_halves_make_the_rock() -> void:
	var mesh := load("res://assets/_universe/environment/terrain/rocks/rock_large.res") as Mesh
	var turn := Vector3(3.0, 20.0, -4.0)
	var one := _by_carver(mesh, [_cut(turn, 0.1, 1)])
	var two := _by_carver(mesh, [_cut(turn, 0.1, 2)])
	assert_almost_eq(_volume(one.mesh) + _volume(two.mesh), _volume(mesh), _volume(mesh) * 1.0e-4)


func test_a_section_with_a_hole_is_filled_round_it() -> void:
	# A square tube cut across: the face is a square ring, not a square.
	var tube := _tube()
	var piece := _by_carver(tube, [_cut(Vector3(0, 0, 90), 0.1, 1)])
	assert_false(piece.is_empty(), "carved")
	if piece.is_empty():
		return
	assert_almost_eq(_volume(piece.mesh), (4.0 - 1.0) * 0.9, 1.0e-4, "the ring, from y = 0.1 to 1")
	var face := 0.0
	var arrays: Array = (piece.mesh as Mesh).surface_get_arrays(1)
	var at: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for i in range(0, indices.size(), 3):
		face += (at[indices[i + 1]] - at[indices[i]]).cross(at[indices[i + 2]] - at[indices[i]]).length() * 0.5
	assert_almost_eq(face, 3.0, 1.0e-4, "the hole is left open")


## A square tube along y, 2 m wide, 2 m high, its hole 1 m wide.
func _tube() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ring := [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
	for i in 4:
		var a: Vector2 = ring[i]
		var b: Vector2 = ring[(i + 1) % 4]
		var out := Vector3((a + b).x, 0, (a + b).y).normalized()
		_quad(st, _at(a, -1), _at(b, -1), _at(b, 1), _at(a, 1), out)
		_quad(st, _at(a * 0.5, -1), _at(b * 0.5, -1), _at(b * 0.5, 1), _at(a * 0.5, 1), -out)
		_quad(st, _at(a, 1), _at(b, 1), _at(b * 0.5, 1), _at(a * 0.5, 1), Vector3.UP)
		_quad(st, _at(a, -1), _at(b, -1), _at(b * 0.5, -1), _at(a * 0.5, -1), Vector3.DOWN)
	st.index()
	return st.commit()


func _at(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)


## Two triangles seen from [param out], wound as Godot's front faces.
func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, out: Vector3) -> void:
	st.set_normal(out)
	var turned := (b - a).cross(c - a).dot(out) > 0.0
	for v: Vector3 in ([a, c, b, a, d, c] if turned else [a, b, c, a, c, d]):
		st.add_vertex(v)


func test_what_the_carver_declines() -> void:
	var tube := _tube()
	assert_true(_by_carver(tube, [_cut(Vector3.ZERO, 5.0, 1)]).is_empty(), "nothing left")
	var open := tube.surface_get_arrays(0)
	open[Mesh.ARRAY_INDEX] = (open[Mesh.ARRAY_INDEX] as PackedInt32Array).slice(6)
	var torn := ArrayMesh.new()
	torn.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, open)
	assert_true(_by_carver(torn, [_cut(Vector3(0, 0, 90), 0.1, 1)]).is_empty(), "an open mesh")
	# 0.2 m wide, 2 m high: the box, 0.4 m deep, leaves the top of the half it should remove.
	var thin := ArrayMesh.new()
	thin.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _box_arrays(Vector3(0.2, 2.0, 1.0)))
	assert_true(_by_carver(thin, [_cut(Vector3(0, 0, 90), 0.0, 1)]).is_empty(), "a box too short")


func _box_arrays(size: Vector3) -> Array:
	var box := BoxMesh.new()
	box.size = size
	return box.get_mesh_arrays()


func _rock(fractures: Array) -> RockMining:
	var rock: RockMining = (load(ROCK) as PackedScene).instantiate()
	rock.freeze = true
	rock.fractures = fractures
	add_child_autofree(rock)
	return rock


func _wait_carved(rock: RockMining) -> void:
	for i in 300:
		if rock._applied_cut_signature != "" and not rock._apply_cuts_running:
			return
		await get_tree().process_frame


func test_a_rock_wears_its_piece() -> void:
	var cuts := [_cut(Vector3(2.0, 30.0, 0.0), 0.1, 1)]
	var rock := _rock(cuts)
	var whole := rock._source_mesh()
	rock._apply_cuts()
	await _wait_carved(rock)
	var node := rock._mesh_node()
	assert_true(node is MeshInstance3D, "no CSG node")
	assert_eq(rock._source_mesh(), whole, "its whole shape is still known")
	assert_ne(rock._rendered_mesh(), whole)
	assert_lt(rock._piece_aabb().get_volume(), whole.get_aabb().get_volume(), "smaller")
	var shape := (rock.get_node("CollisionShape3D") as CollisionShape3D).shape
	assert_true(shape is ConvexPolygonShape3D, "a hull of its own")
	assert_eq((rock.get_node("Area3D/CollisionShape3D") as CollisionShape3D).shape, shape, "looked at by it too")
	var centre: Vector3 = rock.global_transform.affine_inverse() * rock.aim_point()
	assert_lt((centre - RockMining.surface_centre(rock._rendered_mesh(), Vector3.INF)).length(), 1.0e-3,
			"pointed at on its surface's middle")
	rock._show_faults()
	var mesh_node := node as MeshInstance3D
	var skin := mesh_node.get_surface_override_material(0) as ShaderMaterial
	var inside := mesh_node.get_surface_override_material(1) as ShaderMaterial
	assert_eq(float(skin.get_shader_parameter("ore_threshold")), 1.0, "no ore on the skin")
	assert_lt(float(inside.get_shader_parameter("ore_threshold")), 1.0, "the ore on the cut face")


func test_a_new_fault_does_not_carve_again() -> void:
	var cuts := [_cut(Vector3(2.0, 30.0, 0.0), 0.12, 1)]
	var rock := _rock(cuts)
	rock._apply_cuts()
	await _wait_carved(rock)
	var mesh := rock._rendered_mesh()
	var fault := _cut(Vector3(0, 0, 90), 0.0, 1, 1)
	fault.fractured = false
	rock.fractures = [cuts[0], fault]
	await get_tree().process_frame  # a frame of its own: the first wearing may have spent this one's time (RockCarve.may_wear)
	rock._apply_cuts()
	assert_false(rock._apply_cuts_running, "known already: worn within the call")
	assert_eq(rock._rendered_mesh(), mesh)


func test_a_piece_the_carver_declines_is_carved_by_csg() -> void:
	var rock := _rock([_cut(Vector3(2.0, 30.0, 0.0), 0.14, 1)])
	var key := RockCarve.key_of(rock._source_key(), rock.fractures, rock._mesh_scale())
	RockCarve._pieces[key] = {}
	rock._apply_cuts()
	await _wait_carved(rock)
	RockCarve._pieces.erase(key)
	assert_true(rock._mesh_node() is CSGMesh3D)
	assert_lt(rock._piece_aabb().get_volume(), rock._source_mesh().get_aabb().get_volume(), "carved all the same")
	assert_true((rock.get_node("CollisionShape3D") as CollisionShape3D).shape is ConvexPolygonShape3D)
