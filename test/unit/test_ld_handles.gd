extends GutTest
## The level designers' handles (LdGizmo), pencil (LdItems.NOTE), percement on a wall, full turn (pitch
## and roll), the beam's tie with the floor, and the map's grid.


# ── Handles ──────────────────────────────────────────────────────────────────────────────────────

func test_the_beam_takes_the_handle_it_points_at() -> void:
	var s := 2.0
	var eye := Vector3(0, 0.0, 10)
	# Straight at the tip of the X arrow.
	var at_arrow: Dictionary = LdGizmo.pick(eye, Vector3(s * 0.9, 0, 0) - eye, Vector3.ZERO, Basis(), s, true)
	assert_eq(int(at_arrow["kind"]), LdGizmo.Kind.MOVE)
	assert_eq(int(at_arrow["axis"]), 0)
	# At the cube past the -X end: that face.
	var at_face: Dictionary = LdGizmo.pick(eye, Vector3(-s * LdGizmo.FACE_AT, 0, 0) - eye, Vector3.ZERO, Basis(), s, true)
	assert_eq(int(at_face["kind"]), LdGizmo.Kind.SCALE)
	assert_eq(int(at_face["sign"]), -1)
	assert_true(LdGizmo.pick(eye, Vector3(-s * LdGizmo.FACE_AT, 0, 0) - eye, Vector3.ZERO, Basis(), s, false).is_empty(),
			"no faces on what cannot be resized")
	# On the Z ring (in the XY plane, facing the eye), between the X and Y arrows.
	var on_ring: Vector3 = Vector3(1, 1, 0).normalized() * s * LdGizmo.RING_RADIUS
	var at_ring: Dictionary = LdGizmo.pick(eye, on_ring - eye, Vector3.ZERO, Basis(), s, true)
	assert_eq(int(at_ring["kind"]), LdGizmo.Kind.ROTATE)
	assert_eq(int(at_ring["axis"]), 2)
	assert_true(LdGizmo.pick(eye, Vector3(30, 30, 0) - eye, Vector3.ZERO, Basis(), s, true).is_empty(), "nothing")


func test_a_drag_along_an_axis_reads_where_the_beam_is() -> void:
	# The beam from above, pointing at x = 3 on the X axis.
	var eye := Vector3(3, 10, 0)
	assert_almost_eq(float(LdGizmo.line_param(eye, Vector3.DOWN, Vector3.ZERO, Vector3.RIGHT)), 3.0, 1e-6)
	assert_null(LdGizmo.line_param(eye, Vector3.RIGHT, Vector3.ZERO, Vector3.RIGHT), "along the axis: no reading")
	assert_almost_eq(LdGizmo.snap_travel(1.26, 0.25), 1.25, 1e-6)
	assert_almost_eq(LdGizmo.snap_travel(0.014, 0.01), 0.01, 1e-6, "the centimetre grid")


func test_a_ring_turns_by_its_steps() -> void:
	var a: float = LdGizmo.turn_between(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
	assert_almost_eq(rad_to_deg(a), 90.0, 1e-4, "right to forward, about up")
	assert_almost_eq(rad_to_deg(LdGizmo.snap_turn(deg_to_rad(37.0), false)), 30.0, 1e-4)
	assert_almost_eq(rad_to_deg(LdGizmo.snap_turn(deg_to_rad(37.4), true)), 37.0, 1e-4, "Shift: degree by degree")


func test_pushing_a_face_keeps_the_opposite_one() -> void:
	var r: Dictionary = LdGizmo.pushed_face(Vector3(4, 3, 2), Basis(), 0, 1, 1.0, false)
	assert_eq(r["size"], Vector3(5, 3, 2))
	assert_almost_eq((r["shift"] as Vector3).x, 0.5, 1e-6, "the centre moves half the push, towards the face")
	var back: Dictionary = LdGizmo.pushed_face(Vector3(4, 3, 2), Basis(), 0, -1, 1.0, false)
	assert_almost_eq((back["shift"] as Vector3).x, -0.5, 1e-6, "the -X face goes the other way")
	var thin: Dictionary = LdGizmo.pushed_face(Vector3(4, 3, 2), Basis(), 2, 1, -5.0, false)
	assert_almost_eq((thin["size"] as Vector3).z, LdShapes.MIN_SIDE_M, 1e-6, "never thinner than the smallest side")
	var round_one: Dictionary = LdGizmo.pushed_face(Vector3(2, 3, 2), Basis(), 0, 1, 1.0, true)
	assert_eq(round_one["size"], Vector3(3, 3, 3), "a cylinder stays round")


func test_a_drag_asks_only_what_changed() -> void:
	var before := Transform3D(Basis(), Vector3(1, 0.5, 2))
	assert_true(LdTool.drag_edit("v", Transform3D(), before, Vector3.ONE, before, Vector3.ONE).is_empty(), "nothing moved")
	var slid: Dictionary = LdTool.drag_edit("v", Transform3D(), before, Vector3.ONE, before.translated(Vector3(2, 0, 0)), Vector3.ONE)
	assert_eq(slid["pos"], {"x": 3.0, "y": 0.5, "z": 2.0})
	assert_false(slid.has("size") or slid.has("rot_deg"))
	var tilted := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(30.0)), before.origin)
	var turned: Dictionary = LdTool.drag_edit("v", Transform3D(), before, Vector3.ONE, tilted, Vector3.ONE)
	assert_almost_eq(float(turned["rot_deg"]["x"]), 30.0, 1e-3, "a pitch, as the server takes it")


# ── Full turn ────────────────────────────────────────────────────────────────────────────────────

func test_a_full_turn_is_made_safe_and_a_yaw_keeps_the_tilt() -> void:
	var f: Dictionary = LdRules.volume_fields({"rot_deg": {"x": 190.2, "y": -45.0, "z": 12.26}})
	assert_almost_eq((f["rot_deg"] as Vector3).x, -170.0, 0.01, "within -180..180")
	assert_almost_eq((f["rot_deg"] as Vector3).z, 12.5, 0.01, "on the half degree")
	assert_false(LdRules.volume_fields({"rot_deg": {"x": INF, "y": 0, "z": 0}}).has("rot_deg"), "not finite: dropped")
	var tilt := Vector3(0.3, 0.0, 0.1)
	var yawed: Vector3 = LdRules.rotation_of({"yaw_deg": 90.0}, tilt)
	assert_almost_eq(yawed.x, 0.3, 1e-6, "a yaw alone keeps the pitch")
	assert_almost_eq(yawed.y, deg_to_rad(90.0), 1e-6)


func test_a_prefab_turns_a_tilted_item_whole() -> void:
	var items: Array = [{"pos": {"x": 0.0, "y": 0.0, "z": 0.0}, "fields": {"shape": "box", "rot_deg": {"x": 20.0, "y": 0.0, "z": 0.0}}}]
	var placed: Array = LdPrefab.placed(items, Vector3.ZERO, 90.0)
	var r: Vector3 = LdRules._vec(placed[0]["fields"]["rot_deg"])
	var b := Basis.from_euler(r * (PI / 180.0))
	var expected := Basis(Vector3.UP, deg_to_rad(90.0)) * Basis(Vector3.RIGHT, deg_to_rad(20.0))
	assert_true(b.is_equal_approx(expected), "turned about the vertical, its tilt carried along")


func test_a_tilted_box_draws_its_true_footprint() -> void:
	var flat: PackedVector2Array = LdShapes.hull_xz(Transform3D(), Vector3.ZERO, Vector3(2, 2, 2))
	assert_eq(flat.size(), 4, "a square")
	var leaning: PackedVector2Array = LdShapes.hull_xz(Transform3D(Basis(Vector3.RIGHT, deg_to_rad(45.0)), Vector3.ZERO),
			Vector3.ZERO, Vector3(2, 2, 2))
	var deepest := 0.0
	for p in leaning:
		deepest = maxf(deepest, absf(p.y))
	assert_almost_eq(deepest, sqrt(2.0), 1e-4, "leaning 45° it reaches further on the floor")


# ── Pencil ───────────────────────────────────────────────────────────────────────────────────────

func test_a_stroke_is_asked_around_its_middle() -> void:
	var points := PackedVector3Array([Vector3(1, 1, 0), Vector3(2, 1, 0), Vector3(3, 2, 0)])
	var ask: Dictionary = LdTool.stroke_request(points, Vector3.BACK, 3, 0.05, "")
	assert_eq(ask["kind"], LdItems.NOTE)
	assert_eq(ask["pos"], {"x": 2.0, "y": 1.5, "z": 0.0})
	assert_eq((ask["item"]["points"] as Array)[0], [-1.0, -0.5, 0.0], "relative to the middle")
	assert_true(LdTool.stroke_request(PackedVector3Array([Vector3.ONE]), Vector3.UP, 0, 0.03, "").is_empty(), "a dot is nothing")


func test_a_stroke_from_the_wire_is_made_safe() -> void:
	var raw: Array = []
	for i in LdItems.MAX_NOTE_POINTS + 50:
		raw.append([i * 0.01, 0.0, 0.0])
	raw.append(["x", 0, 0])
	raw.append([999.0, 0.0, 0.0])
	var item: Dictionary = LdItems.clamp_item(LdItems.NOTE, {"points": raw, "normal": [0, 0, 5], "tint": 99, "width": 9.0})
	assert_eq((item["points"] as Array).size(), LdItems.MAX_NOTE_POINTS, "at most its points")
	assert_almost_eq(float(item["width"]), LdItems.NOTE_WIDTH_M.y, 1e-6)
	assert_eq(item["normal"], [0.0, 0.0, 1.0], "a unit normal")
	assert_eq(int(item["tint"]), LdPalette.clamp_index(99))
	var far: Dictionary = LdItems.clamp_item(LdItems.NOTE, {"points": [[999.0, 0.0, 0.0], [0.0, 0.0, 0.0]]})
	assert_eq((far["points"] as Array).size(), 1, "a point too far from its origin is dropped")


func test_a_stroke_is_aimed_at_by_a_box_around_it() -> void:
	var item: Dictionary = LdItems.clamp_item(LdItems.NOTE, {"points": [[0, 0, 0], [2, 0, 0]], "normal": [0, 0, 1], "width": 0.02})
	var box: AABB = LdItems.bounds(LdItems.NOTE, Vector3.ONE, item)
	assert_true(box.has_point(Vector3(1, 0, 0)))
	assert_true(box.size.z >= 0.08, "never too thin for the beam")
	var parts: Array[Dictionary] = LdItems.parts(LdItems.NOTE, Vector3.ONE, item)
	assert_eq(parts.size(), 1)


# ── Percement on a wall ──────────────────────────────────────────────────────────────────────────

func test_a_percement_on_a_wall_goes_through_it() -> void:
	# A wall 0.3 m thick along X, its face towards +Z at z = 0.15.
	var wall := Transform3D(Basis(), Vector3(0, 1.5, 0))
	var hole: Dictionary = LdTool.wall_cut_at(Vector3(0.2, 0.3, 0.15), Vector3(1.1, 2.4, 0.15), Vector3.BACK, wall,
			Vector3(6, 3, 0.3), 0.5)
	var size: Vector3 = hole["size"]
	assert_almost_eq(size.x, 1.5, 1e-6, "the cells from the first corner to the second, along the wall")
	assert_almost_eq(size.y, 2.5, 1e-6, "and up it")
	assert_almost_eq(size.z, 0.3 + LdTool.WALL_CUT_MARGIN_M * 2.0, 1e-6, "through the whole thickness")
	assert_almost_eq((hole["centre"] as Vector3).z, 0.0, 1e-6, "centred in the wall")
	var turned: Basis = Basis(Vector3.UP, deg_to_rad(float(hole["yaw_deg"])))
	assert_almost_eq(absf((turned * Vector3.BACK).z), 1.0, 1e-6, "its depth across the wall")


# ── Aim and map ──────────────────────────────────────────────────────────────────────────────────

func test_a_flat_disc_on_the_floor_wins_the_beam() -> void:
	# A slab whose top is the floor's own plane (put down "downwards").
	var slab := {"node": "slab", "transform": Transform3D(Basis(), Vector3(0, -0.05, 0)), "size": Vector3(4, 0.1, 4)}
	var hit: Dictionary = LdAim.cast(Vector3(0, 5, 3), Vector3(0, -5, -3), [slab])
	assert_eq(hit["volume"], "slab", "the volume, not the floor")
	assert_true(hit.has("part_transform"), "with the part it hit")


func test_the_map_grid_follows_the_zoom() -> void:
	assert_eq(LdMap.grid_step(20.0), 250.0, "the whole block: every 250 m")
	assert_eq(LdMap.grid_step(0.05), 1.0, "close: every metre")
	assert_eq(LdMap.grid_step(0.0005), 0.01, "all the way: every centimetre")
	assert_eq(LdFormat.step(0.01), "1 cm")
	assert_eq(LdFormat.step(0.25), "25 cm")


# ── Decors' collision ────────────────────────────────────────────────────────────────────────────

func test_a_decor_keeps_its_own_collision_not_a_box_around_it() -> void:
	var shapes: Array = LdDecor.shapes_of("wardrobe")
	assert_gt(shapes.size(), 4, "the wardrobe's sides, back, top, bottom and shelves")
	var box: AABB = LdDecor.box_of("wardrobe").grow(0.05)
	for entry: Dictionary in shapes:
		assert_true(entry["shape"] is Shape3D)
		assert_true(box.has_point((entry["transform"] as Transform3D).origin), "within the model")
	var host := StaticBody3D.new()
	var made: Array[Node] = LdDecor.add_collision(host, "wardrobe", Vector3.ONE)
	assert_eq(made.size(), shapes.size(), "one collision shape for each of its own")
	host.free()
	var bare := StaticBody3D.new()
	assert_eq(LdDecor.add_collision(bare, "no_such_decor", Vector3(2, 1, 1)).size(), 1, "a single box for one with none")
	bare.free()


# ── Building onto a face ─────────────────────────────────────────────────────────────────────────

func test_a_block_built_on_a_turned_wall_sits_square_where_its_cell_lit() -> void:
	# A wall 4 m long, 3 m high, 0.5 m thick, turned 20° about the vertical.
	var wall := Transform3D(Basis(Vector3.UP, deg_to_rad(20.0)), Vector3(10, 1.5, 0))
	var size := Vector3(4, 3, 0.5)
	var frame: Transform3D = LdGesture.part_anchor(wall, size)
	var out: Vector3 = wall.basis.z  # its +Z face
	var hit: Vector3 = wall * Vector3(0.3, 0.6, 0.25)
	var g := LdGesture.new()
	g.grid = 0.5
	g.begin(hit, out, frame)
	assert_eq(g.axis, 2, "the face across the wall's Z")
	g.far = frame.affine_inverse() * (wall * Vector3(1.2, -0.6, 0.25))
	g.height = 1.0
	var v: Dictionary = g.volume()
	assert_true((v["basis"] as Basis).is_equal_approx(wall.basis), "square on the wall, turned as it is")
	var local: Vector3 = wall.affine_inverse() * (v["centre"] as Vector3)
	assert_almost_eq(local.z, 0.25 + 0.5, 1e-4, "out of the face, by its height")
	var size_out: Vector3 = v["size"]
	assert_almost_eq(size_out.z, 1.0, 1e-4, "its depth is how far it comes out")
	assert_almost_eq(size_out.x, 1.5, 1e-4, "the wall's cells from the first to the aimed one, along it")
	assert_almost_eq(size_out.y, 2.0, 1e-4, "and up it")
	var lit: Dictionary = LdGesture.cell_preview(hit, out, frame, 0.5)
	assert_true((v["centre"] as Vector3).distance_to(lit["centre"]) < 1.5, "where the cell lit up")


func test_a_column_built_on_a_wall_lies_along_its_axis() -> void:
	var v: Dictionary = LdGesture.describe_on(LdShapes.CYLINDER, Transform3D(), 0, 0.0, Vector3(0, 1.2, 0.3),
			Vector3(0, 1.2, 0.3), 2.0, 0.5)
	var b: Basis = v["basis"]
	assert_almost_eq(absf(b.y.normalized().dot(Vector3.RIGHT)), 1.0, 1e-4, "its own Y out of the wall")
	assert_almost_eq((v["size"] as Vector3).y, 2.0, 1e-4, "its length is how far it comes out")


# ── The prefab library's folders ─────────────────────────────────────────────────────────────────

func test_a_prefab_path_is_made_safe() -> void:
	assert_eq(LdPrefab.clean_path(" Maisons // Portes/\nPorte simple "), "Maisons/Portes/Porte simple")
	assert_eq(LdPrefab.clean_label("Maisons/Portes/"), "Maisons/Portes/", "a folder's marker keeps its final /")
	assert_eq(LdPrefab.clean_path("a/b/c/d/e/f/g/h/i").split("/").size(), LdPrefab.MAX_DEPTH + 1, "never too deep")
	assert_eq(LdPrefab.clean_path(42), "", "text only")


func test_a_prefab_knows_its_folder_and_its_name() -> void:
	assert_eq(LdPrefab.folder_of("Maisons/Portes/Porte simple"), "Maisons/Portes")
	assert_eq(LdPrefab.leaf_of("Maisons/Portes/Porte simple"), "Porte simple")
	assert_eq(LdPrefab.folder_of("Seul"), "", "at the top")
	assert_eq(LdPrefab.folder_of("Maisons/Portes/"), "Maisons/Portes", "a marker keeps the folder it names")
	assert_true(LdPrefab.is_marker("Maisons/", 0))
	assert_false(LdPrefab.is_marker("Maisons/", 3), "with items it is a prefab")
	assert_eq(LdPrefab.renamed("Maisons/Portes/Porte", "Maisons", "Bâtiments"), "Bâtiments/Portes/Porte")
	assert_eq(LdPrefab.renamed("Maisonnette/Porte", "Maison", "X"), "Maisonnette/Porte", "a name that only begins alike stays")


func test_a_folder_lists_its_subfolders_then_its_prefabs() -> void:
	var labels: Array = [
		{"label": "Couloir", "items": 4},
		{"label": "Maisons/Porte", "items": 2},
		{"label": "Maisons/Fenêtres/Grande", "items": 1},
		{"label": "Maisons/Vide/", "items": 0},
		{"label": "Hangars/", "items": 0},
	]
	var top: Dictionary = LdPrefab.listing(labels, "")
	assert_eq(top["folders"], ["Hangars", "Maisons"], "an empty folder shows too")
	assert_eq(top["prefabs"], [0])
	var houses: Dictionary = LdPrefab.listing(labels, "Maisons")
	assert_eq(houses["folders"], ["Fenêtres", "Vide"])
	assert_eq(houses["prefabs"], [1])


func test_a_prefab_picture_draws_its_volumes() -> void:
	var items: Array = [{"pos": {"x": 0.0, "y": 0.5, "z": 0.0}, "fields": {"shape": "box", "size": Vector3.ONE}},
			{"pos": {"x": 1.0, "y": 0.5, "z": 0.0}, "fields": {"shape": "box", "size": Vector3.ONE, "cut": true}}]
	var root := Node3D.new()
	assert_eq(LdLibrary.prefab_model(items, root), 1, "the percement is not drawn")
	root.free()


# ── Mapper's feedback (2026-11-30) ───────────────────────────────────────────────────────────────

func test_a_volume_deleted_while_selected_leaves_the_tool_alone() -> void:
	var tool := LdTool.new()
	add_child_autofree(tool)
	var gone := LdVolume.new()
	var kept := LdVolume.new()
	tool.selection.append(gone)
	tool.selection.append(kept)
	gone.free()  # freed by the replication after "Delete" in its edit window
	tool._drop_freed()
	assert_eq(tool.selection.size(), 1, "the freed one is out, without an error")
	tool.forget(kept)
	assert_true(tool.selection.is_empty(), "forgotten before it goes")
	kept.free()


func _pos_of(ask: Dictionary) -> Vector3:
	return LdRules._vec(ask.get("pos")) if ask.has("pos") else Vector3.INF


## The edit window reads and types a thing's position at its PIVOT, and that point stays put when a size
## or a turn is typed: the request carries the centre that does it.
func test_the_edit_window_holds_the_thing_by_its_pivot() -> void:
	var box := LdVolume.new()
	box.uuid = "box-1"
	box.position = Vector3(3.004, 1.5, -2.0)  # a 1 m cube: its foot at 1 m, its top at 2 m
	var bottom := Vector3i(0, -1, 0)
	assert_almost_eq(LdEditor.pivot_position(box, bottom).distance_to(Vector3(3.004, 1.0, -2.0)), 0.0, 1e-6)
	var untouched: Dictionary = LdEditor.request(box, {"pos_x": 3.0, "pos_y": 1.0, "pos_z": -2.0}, "", "", false, bottom)
	assert_false(untouched.has("pos"), "the centimetre rounding of the fields is no move")
	var taller: Dictionary = LdEditor.request(box, {"pos_x": 3.0, "pos_y": 1.0, "pos_z": -2.0, "y": 4.0}, "", "", false, bottom)
	assert_almost_eq(_pos_of(taller).distance_to(Vector3(3.004, 3.0, -2.0)), 0.0, 1e-6, "from the bottom: it keeps its foot")
	var hung: Dictionary = LdEditor.request(box, {"y": 4.0}, "", "", false, Vector3i(0, 1, 0))
	assert_almost_eq(_pos_of(hung).y, 0.0, 1e-6, "from the top: it grows downwards")
	var centred: Dictionary = LdEditor.request(box, {"y": 4.0}, "", "", false, LdPivot.CENTRE)
	assert_almost_eq(_pos_of(centred).y, 1.5, 1e-6, "from the centre: said all the same, or the server would keep its foot")
	var moved: Dictionary = LdEditor.request(box, {"pos_x": 10.25, "pos_y": 1.0, "pos_z": -2.0}, "", "", false, bottom)
	assert_almost_eq(_pos_of(moved).distance_to(Vector3(10.25, 1.5, -2.0)), 0.0, 1e-6, "typed: the pivot goes there")
	# A door 2 m wide hinged on its left side (-X): turned a quarter, the hinge has not moved.
	box.size = Vector3(2, 1, 1)
	var left := Vector3i(-1, 0, 0)
	var hinge: Vector3 = LdEditor.pivot_position(box, left)
	var swung: Dictionary = LdEditor.request(box, {"yaw": 90.0}, "", "", false, left)
	var after := Transform3D(Basis(Vector3.UP, PI * 0.5), _pos_of(swung))
	assert_almost_eq(LdPivot.point(after, box.bounds(), left).distance_to(hinge), 0.0, 1e-5)
	assert_gt(_pos_of(swung).distance_to(box.position), 0.5, "its centre swung round the hinge")
	box.free()


func test_a_pivot_is_a_point_of_the_box() -> void:
	var box := AABB(Vector3(-1, -2, -3), Vector3(2, 4, 6))
	assert_eq(LdPivot.in_box(box, LdPivot.CENTRE), Vector3.ZERO)
	assert_eq(LdPivot.in_box(box, LdPivot.BOTTOM), Vector3(0, -2, 0))
	assert_eq(LdPivot.in_box(box, Vector3i(0, 0, 1)), Vector3(0, 0, 3))
	assert_eq(LdPivot.DEFAULT, LdPivot.CENTRE, "a level designer starts on the centre")
	assert_eq(LdPivot.valid(Vector3i(1, 1, 1)), LdPivot.DEFAULT, "only the ones offered")
	assert_eq(LdPivot.valid("bottom"), LdPivot.DEFAULT)
	assert_eq(LdPivot.valid(Vector3i(1, 0, 0)), Vector3i(1, 0, 0))
	var frame := Transform3D(Basis(Vector3.UP, 0.7), Vector3(5, 1, 2))
	var at: Vector3 = LdPivot.point(frame, box, Vector3i(-1, 0, 0))
	assert_almost_eq(LdPivot.origin_for(at, frame.basis, box, Vector3i(-1, 0, 0)).distance_to(frame.origin), 0.0, 1e-6)
	for spec: Array in LdPivot.ALL:
		assert_eq(LdPivot.name_key(spec[0]), spec[1])


## The handles stand on the pivot, along the object's own axes or the block's.
func test_the_handles_follow_the_object_or_the_block() -> void:
	var turned := Transform3D(Basis(Vector3.UP, deg_to_rad(30.0)), Vector3(4, 1, 0))
	var box: AABB = LdShapes.local_aabb(Vector3(2, 2, 2))
	var own: Dictionary = LdTool.gizmo_frame([turned], [box], LdPivot.BOTTOM, true, true)
	assert_almost_eq((own["pivot"] as Vector3).distance_to(Vector3(4, 0, 0)), 0.0, 1e-6, "on its foot")
	assert_true((own["basis"] as Basis).is_equal_approx(turned.basis), "its own axes")
	assert_true(own["can_scale"])
	var block: Dictionary = LdTool.gizmo_frame([turned], [box], LdPivot.CENTRE, false, true)
	assert_true((block["basis"] as Basis).is_equal_approx(Basis()), "the block's axes")
	assert_false(block["can_scale"], "a face is not pushed along an axis that is not the volume's")
	var square: Dictionary = LdTool.gizmo_frame([Transform3D(Basis(), Vector3.ZERO)], [box], LdPivot.CENTRE, false, true)
	assert_true(square["can_scale"], "unless the two are the same")
	var far := Transform3D(Basis(), Vector3(10, 3, 0))
	var both: Dictionary = LdTool.gizmo_frame([Transform3D(Basis(), Vector3(0, 1, 0)), far], [box, box], LdPivot.BOTTOM, false, true)
	assert_almost_eq((both["pivot"] as Vector3).distance_to(Vector3(5, 0, 0)), 0.0, 1e-6, "several: under the box around them")
	assert_false(both["can_scale"])


## A round percement on a wall: a cylinder lying across it, from the first cell's middle.
func test_a_round_percement_on_a_wall_goes_through_it() -> void:
	var wall := Transform3D(Basis(), Vector3(0, 1.5, 0))  # 6 x 3 x 0.3, its faces at z = +-0.15
	var hole: Dictionary = LdTool.wall_round_cut_at(Vector3(0.2, 1.3, 0.15), Vector3(1.2, 1.4, 0.15), Vector3.BACK, wall,
			Vector3(6, 3, 0.3), 0.5)
	var size: Vector3 = hole["size"]
	assert_almost_eq(size.x, 2.5, 1e-6, "two cells away: a radius of two cells and a half")
	assert_almost_eq(size.z, size.x, 1e-6, "round")
	assert_almost_eq(size.y, 0.3 + 2.0 * LdTool.WALL_CUT_MARGIN_M, 1e-6, "through the wall, and a little more")
	assert_almost_eq((hole["centre"] as Vector3).distance_to(Vector3(0.25, 1.25, 0.0)), 0.0, 1e-6, "the first cell's middle, in the wall")
	var axis: Vector3 = (hole["basis"] as Basis).y
	assert_almost_eq(absf(axis.dot(Vector3.BACK)), 1.0, 1e-6, "its axis goes through the wall")
	assert_almost_eq((hole["basis"] as Basis).determinant(), 1.0, 1e-6, "a turn, not a mirror")


func test_the_bare_grid_is_the_floor_grey() -> void:
	var bare := LdGeometry.grid_material(0) as ShaderMaterial
	assert_true(bool(bare.get_shader_parameter(&"bare")), "drawn with the floor's own texture")
	assert_false(bool((LdGeometry.grid_material(3) as ShaderMaterial).get_shader_parameter(&"bare")), "a colour stays a colour")
	assert_lt(LdPalette.colour(0).v, 0.7, "shown grey, not white")


func test_the_percement_ghosts_follow_the_zapette() -> void:
	var was: bool = LdVolume.cutter_ghosts_shown
	var ghost := Node3D.new()
	add_child_autofree(ghost)
	ghost.add_to_group(LdVolume.CUTTER_GHOST_GROUP)
	LdVolume.show_cutter_ghosts(get_tree(), false)
	assert_false(ghost.visible, "the zapette put away: hidden")
	LdVolume.show_cutter_ghosts(get_tree(), true)
	assert_true(ghost.visible, "out again: shown")
	LdVolume.show_cutter_ghosts(get_tree(), was)


func test_a_label_floats_in_front_of_the_face_seen() -> void:
	var box := AABB(Vector3(-2, -1, -0.5), Vector3(4, 2, 1))
	var front: Vector3 = LdVolume.label_spot(box, Vector3(0, 0, 10))
	assert_almost_eq(front.z, 0.5 + LdVolume.LABEL_LIFT_M, 1e-4, "just past the face towards the eye")
	assert_almost_eq(front.y, 0.0, 1e-4, "at its middle, not over the top under a ceiling")
	var below: Vector3 = LdVolume.label_spot(box, Vector3(0, -10, 0))
	assert_lt(below.y, -1.0, "seen from under it: under it")


# ── Circuits: which lamp a switch works ──────────────────────────────────────────────────────────

func _item_volume(kind: String, circuit: String, at: Vector3) -> LdVolume:
	var v := LdVolume.new()
	v.kind = kind
	v.item = {"circuit": circuit}
	v.position = at
	return v


func test_each_switch_is_linked_to_the_lamps_of_its_circuit() -> void:
	var s1 := _item_volume(LdItems.SWITCH, "C1", Vector3(0, 1, 0))
	var s2 := _item_volume(LdItems.SWITCH, "C1", Vector3(5, 1, 0))
	var lamp := _item_volume(LdItems.LAMP, "C1", Vector3(2, 3, 0))
	var other := _item_volume(LdItems.SPOT, "SALON", Vector3(9, 3, 0))
	var all: Array = [s1, s2, lamp, other]
	var links: Array = LdTool.circuit_links(all)
	assert_eq(links.size(), 2, "both switches of C1 to its lamp (a two-way switch), none to SALON's spot")
	assert_eq(links[0]["to"], Vector3(2, 3, 0))
	var found: Dictionary = LdItems.circuits_of(all)
	assert_eq(found.keys(), ["C1", "SALON"])
	assert_eq(found["C1"], {"lamps": 1, "switches": 2})
	assert_eq(LdItems.circuit_colour("C1"), LdItems.circuit_colour("C1"), "one colour per name")
	assert_ne(LdItems.circuit_colour("C1"), LdItems.circuit_colour("C2"))
	for v in all:
		v.free()


func test_the_arrows_step_further_with_ctrl_and_shift() -> void:
	assert_almost_eq(LdEditor.arrow_step(0.01, false, false, 5000.0), 0.01, 1e-9, "alone: the field's centimetre")
	assert_almost_eq(LdEditor.arrow_step(0.01, true, false, 5000.0), 0.1, 1e-9, "Ctrl: ten centimetres")
	assert_almost_eq(LdEditor.arrow_step(0.01, true, true, 5000.0), 1.0, 1e-9, "Shift: a metre")
	assert_almost_eq(LdEditor.arrow_step(0.5, false, true, LdEditor.MAX_ANGLE_STEP_DEG), 50.0, 1e-9)
	assert_almost_eq(LdEditor.arrow_step(5.0, false, true, LdEditor.MAX_ANGLE_STEP_DEG), 90.0, 1e-9, "an angle stops at 90°")


func test_enter_applies_and_keeps_the_edit_window_open() -> void:
	var sent: Array = []
	var editor: LdEditor = LdEditor.new().setup(func(r: Dictionary) -> void: sent.append(r), func(_v) -> bool: return true)
	add_child_autofree(editor)
	editor.pivot = LdPivot.CENTRE  # whatever the level designer of this PC kept (LdPrefs)
	var box: LdVolume = autofree(LdVolume.new())
	box.uuid = "box-2"
	box.size = Vector3(1.0, 1.0, 1.0)
	box.position = Vector3(0.0, 0.5, 0.0)
	editor.open(box)
	editor._apply(true)
	assert_eq(sent.size(), 1, "applied")
	assert_true(editor.is_open(), "Enter keeps the window, to try the next value")
	box.position = Vector3(0.0, 2.0, 0.0)  # a new height kept its foot: its centre went up
	editor._process(0.0)
	assert_almost_eq((editor._fields["pos_y"] as SpinBox).value, 2.0, 0.001, "the stale position follows the thing")
	editor._apply()
	assert_false((sent[1] as Dictionary).has("pos"), "so the next apply does not put it back")
	assert_false(editor.is_open(), "the Apply button closes")
