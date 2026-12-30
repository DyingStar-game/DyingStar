extends GutTest
## The ground overlay surfaces of a chunk (meadow grass_ground, lunar ground, forest ground, cliff, dry river bed) are
## drawn by double-sided BaseMaterial3D: Godot turns a BACK face's normal around, so a triangle seen from the side its
## normals point to must be wound clockwise (Godot's front face). PlanetChunk._overlay_front_up (2026-11-26, relief2:
## the meadow was nearly black on foot on tarsis_4, lit from below).


func _grid(flip_axis: bool) -> Array:
	# A 2 x 2 quad grid on the plane y = 0, normals up (+y), triangles wound like PlanetChunk's base grid
	# (i00, i01, i10), (i10, i01, i11) with x along +x and rows along +z (or -z when flip_axis).
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	for j in 3:
		for i in 3:
			verts.append(Vector3(i, 0.0, -j if flip_axis else j))
			norms.append(Vector3.UP)
	var idx := PackedInt32Array()
	for j in 2:
		for i in 2:
			var i00 := j * 3 + i
			var i10 := i00 + 1
			var i01 := i00 + 3
			var i11 := i01 + 1
			idx.append_array([i00, i01, i10, i10, i01, i11])
	return [idx, verts, norms]


func _all_front(idx: PackedInt32Array, verts: PackedVector3Array, norms: PackedVector3Array) -> bool:
	for t in range(0, idx.size(), 3):
		var g := (verts[idx[t + 1]] - verts[idx[t]]).cross(verts[idx[t + 2]] - verts[idx[t]])
		if g.dot(norms[idx[t]]) >= 0.0:   # clockwise seen from the normal's side: the cross product points away
			return false
	return true


func test_overlay_triangles_face_their_normals_either_way() -> void:
	for flip: bool in [false, true]:
		var g := _grid(flip)
		var out: PackedInt32Array = PlanetChunk._overlay_front_up(g[0], g[1], g[2])
		assert_eq(out.size(), (g[0] as PackedInt32Array).size())
		assert_true(_all_front(out, g[1], g[2]), "every triangle front-facing from above (flip %s)" % flip)
		# the same vertices, each triangle once
		var a := Array(out)
		a.sort()
		var b := Array(g[0])
		b.sort()
		assert_eq(a, b)


func test_already_front_facing_is_left_alone() -> void:
	var g := _grid(false)
	var once: PackedInt32Array = PlanetChunk._overlay_front_up(g[0], g[1], g[2])
	var twice: PackedInt32Array = PlanetChunk._overlay_front_up(once, g[1], g[2])
	assert_eq(twice, once)
