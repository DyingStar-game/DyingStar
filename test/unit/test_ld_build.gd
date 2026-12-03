extends GutTest
## Building in the level designers' sandbox: the shapes (LdShapes, LdGeometry), what the server accepts
## (LdRules), the click-and-stretch placement (LdGesture), the aim (LdAim), the percements (LdCutters),
## and what Horizon must know of it all (items_def).


# ── Shapes ───────────────────────────────────────────────────────────────────────────────────────

func test_a_flight_of_stairs_is_its_steps_rising_along_z() -> void:
	var parts: Array[Dictionary] = LdShapes.parts(LdShapes.STAIRS, Vector3(2, 1, 4), 4)
	assert_eq(parts.size(), 4)
	var last: Dictionary = parts[3]
	assert_almost_eq((last["size"] as Vector3).y, 1.0, 0.0001, "the top step reaches the full height")
	assert_gt((last["origin"] as Vector3).z, (parts[0]["origin"] as Vector3).z, "the stairs climb towards +Z")
	assert_almost_eq((parts[0]["origin"] as Vector3).y - (parts[0]["size"] as Vector3).y * 0.5, -0.5, 0.0001,
			"every step stands on the volume's floor")
	assert_eq(LdShapes.parts(LdShapes.STAIRS, Vector3(1, 0.9, 3)).size(), 5, "0.9 m at 18 cm a riser")


func test_sizes_are_clamped_and_a_cylinder_is_round() -> void:
	assert_eq(LdShapes.clamp_size(LdShapes.BOX, Vector3(0.0, -3.0, 999.0)),
			Vector3(LdShapes.MIN_SIDE_M, 3.0, LdShapes.MAX_SIDE_M))
	assert_eq(LdShapes.clamp_size(LdShapes.CYLINDER, Vector3(2.0, 3.0, 7.0)), Vector3(2.0, 3.0, 2.0))
	assert_eq(LdShapes.valid_shape("pyramid"), LdShapes.BOX)


## Godot draws the front faces: a ramp turned inside out would be invisible from outside.
func test_the_ramp_faces_outwards() -> void:
	var mesh: Mesh = LdGeometry.mesh_of({"kind": "wedge", "size": Vector3(2, 1, 3)})
	var faces: PackedVector3Array = mesh.get_faces()
	assert_eq(faces.size(), 8 * 3, "a prism of 2 triangles + 3 quads")
	var centre := Vector3(0, -0.5 + 1.0 / 3.0, 0.5)  # inside the prism
	for i in range(0, faces.size(), 3):
		var a: Vector3 = faces[i]
		var b: Vector3 = faces[i + 1]
		var c: Vector3 = faces[i + 2]
		var inward: Vector3 = (b - a).cross(c - a)  # a front face's right-hand normal points inside
		var middle: Vector3 = (a + b + c) / 3.0
		assert_gt(inward.dot(centre - middle), 0.0, "face %d is drawn the wrong way round" % (i / 3))
	# Every vertex normal is a face's own, unit and outward: a smoothed or cancelled normal lights the ramp
	# as a glowing blade.
	var arrays: Array = mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	assert_eq(normals.size(), verts.size())
	for i in normals.size():
		assert_almost_eq(normals[i].length(), 1.0, 0.001, "normal %d is not a unit vector" % i)
		var n: Vector3 = normals[i].abs()  # stored compressed: a few 1e-5 off
		var side: bool = n.distance_to(Vector3.RIGHT) < 0.001
		var bottom_back_or_slope: bool = n.x < 0.001  # bottom, back and slope all face across X
		assert_true(side or bottom_back_or_slope, "normal %d = %s is smoothed between faces" % [i, normals[i]])


# ── Built shapes: room, curved wall, curved corridor ─────────────────────────────────────────────

func test_a_room_is_a_floor_and_four_walls() -> void:
	var parts: Array[Dictionary] = LdShapes.parts(LdShapes.ROOM, Vector3(6, 3, 4), 0, {"wall": 0.3})
	assert_eq(parts.size(), 5, "a floor and four walls, no ceiling by default")
	var floor_part: Dictionary = parts[0]
	assert_almost_eq((floor_part["origin"] as Vector3).y, -1.5 + 0.15, 0.0001, "the floor lies at the bottom")
	var with_ceiling: Array[Dictionary] = LdShapes.parts(LdShapes.ROOM, Vector3(6, 3, 4), 0, {"wall": 0.3, "ceiling": true})
	assert_eq(with_ceiling.size(), 6)
	var box: AABB = LdShapes.bounds(LdShapes.ROOM, Vector3(6, 3, 4), 0, {"wall": 0.3})
	assert_true(box.size.is_equal_approx(Vector3(6, 3, 4)), "its walls make its outer size: %s" % box.size)


func test_a_wall_never_fills_its_room() -> void:
	var extra: Dictionary = LdShapes.clamp_extra(LdShapes.ROOM, Vector3(2, 3, 2), {"wall": 5.0})
	assert_lt(float(extra["wall"]), 1.0, "a 5 m wall in a 2 m room")
	var odd: Dictionary = LdShapes.clamp_extra(LdShapes.ARC, Vector3(10, 3, 10), {"angle": 999, "ceiling": "yes"})
	assert_eq(odd["angle"], LdShapes.MAX_ANGLE_DEG)
	assert_false(odd["ceiling"], "only true is a ceiling")


func test_a_curved_wall_follows_its_circle() -> void:
	var parts: Array[Dictionary] = LdShapes.parts(LdShapes.ARC, Vector3(10, 3, 10), 0, {"wall": 0.5, "angle": 90.0})
	assert_eq(parts.size(), ceili(90.0 / LdShapes.ARC_STEP_DEG))
	for part in parts:
		var flat := Vector2((part["origin"] as Vector3).x, (part["origin"] as Vector3).z)
		assert_almost_eq(flat.length(), 5.0 - 0.25, 0.0001, "every segment on the wall's middle circle")
	var box: AABB = LdShapes.bounds(LdShapes.ARC, Vector3(10, 3, 10), 0, {"wall": 0.5, "angle": 90.0})
	assert_lt(box.size.x, 10.0, "a quarter of a circle is not the whole circle's box")
	assert_gt(box.position.z, 0.0, "it opens towards +Z")


func test_a_curved_corridor_is_two_walls_on_a_floor() -> void:
	var parts: Array[Dictionary] = LdShapes.parts(LdShapes.CORRIDOR, Vector3(16, 3, 16), 0,
			{"wall": 0.3, "span": 3.0, "angle": 90.0})
	assert_eq(parts.size(), 3 * ceili(90.0 / LdShapes.ARC_STEP_DEG), "a floor and two walls, segment by segment")


func test_a_built_shape_goes_down_on_the_aimed_level() -> void:
	var room: Dictionary = LdTool.place_preset_at(LdShapes.ROOM, Vector3(0.4, 2.0, 0.3), Vector3.UP, Vector3(6, 3, 4), 0.0, 1.0)
	assert_eq(room["centre"], Vector3(0.0, 3.5, 0.0), "standing on the top it was clicked on, sides on the grid")
	var arc: Dictionary = LdTool.place_preset_at(LdShapes.ARC, Vector3(3.4, 0, -2.6), Vector3.UP, Vector3(10, 3, 10), 0.0, 1.0)
	assert_eq(arc["centre"], Vector3(3.0, 1.5, -3.0), "its circle centred on the nearest grid point")


func test_turned_parts_are_aimed_at_in_their_own_frame() -> void:
	var parts: Array[Dictionary] = LdShapes.parts(LdShapes.ARC, Vector3(10, 3, 10), 0, {"wall": 0.5, "angle": 360.0})
	var entries: Array = []
	for part in parts:
		entries.append({"node": "tower", "transform": LdShapes.part_frame(part), "size": part["size"]})
	var from_inside: Dictionary = LdAim.cast(Vector3(0, 1, 0), Vector3(1, 0, 0), entries)
	assert_eq(from_inside["volume"], "tower", "the tower's wall, seen from inside it")
	assert_almost_eq(float(from_inside["t"]), 4.5, 0.05, "met at its inner face")


# ── What the server accepts ──────────────────────────────────────────────────────────────────────

func test_a_request_is_made_safe() -> void:
	var f: Dictionary = LdRules.volume_fields({
		"shape": "box", "size": {"x": 0, "y": 500, "z": 2}, "tint": 99, "label": "a\nlong\tlabel " + "x".repeat(100),
		"yaw_deg": -15.2, "steps": 900, "cut": "yes", "evil": "drop table",
	})
	assert_eq(f["size"], Vector3(LdShapes.MIN_SIDE_M, LdShapes.MAX_SIDE_M, 2.0))
	assert_eq(f["tint"], 0, "an unknown colour is the bare grid")
	assert_false(f["label"].contains("\n"), "a label is one line")
	assert_lte((f["label"] as String).length(), LdRules.LABEL_MAX)
	assert_almost_eq(float(f["yaw_deg"]), 345.0, 0.01)
	assert_eq(f["steps"], LdShapes.MAX_STEPS)
	assert_false(f["cut"], "only true is a percement")
	assert_false(f.has("evil"), "unknown keys are dropped")


func test_an_edit_carries_only_what_it_changes() -> void:
	assert_eq(LdRules.volume_fields({"tint": 3}), {"tint": 3})
	assert_eq(LdRules.volume_fields({}), {})


func test_points_off_the_block_are_refused() -> void:
	assert_eq(LdRules.block_point({"x": 10, "y": 2, "z": -30}), Vector3(10, 2, -30))
	assert_null(LdRules.block_point({"x": 9000, "y": 0, "z": 0}), "past the edge")
	assert_eq(LdRules.block_point({"x": 0, "y": 4000, "z": 0}), Vector3(0, 4000, 0), "the block is 5 km high too")
	assert_null(LdRules.block_point({"x": 0, "y": 5001, "z": 0}), "above the builders' ceiling")
	assert_null(LdRules.block_point({"x": INF, "y": 0, "z": 0}), "not finite")
	assert_null(LdRules.block_point({"x": "1", "y": 0, "z": 0}), "not a number")
	assert_null(LdRules.block_point(null))
	assert_true(LdRules.within_plan(Vector3(600, 0, 600), Vector3.ZERO))
	assert_false(LdRules.within_plan(Vector3(900, 0, 900), Vector3.ZERO))


func test_a_locked_plan_is_its_owners() -> void:
	assert_true(LdRules.may_edit_plan(false, "alice", "bob", ["leveldesigner"]), "an open plan is everyone's")
	assert_false(LdRules.may_edit_plan(true, "alice", "bob", ["leveldesigner"]))
	assert_true(LdRules.may_edit_plan(true, "alice", "alice", ["leveldesigner"]))
	assert_true(LdRules.may_edit_plan(true, "alice", "bob", ["admin"]), "an admin opens anything")
	assert_true(LdRules.may_lock_plan("alice", "alice", []))
	assert_false(LdRules.may_lock_plan("alice", "bob", ["leveldesigner"]), "only its owner locks a plan")


func test_the_free_flight_is_kept_only_in_the_sandbox_with_the_role() -> void:
	assert_true(LdRules.keeps_in_sandbox("god_mode", ["leveldesigner"], true))
	assert_false(LdRules.keeps_in_sandbox("god_mode", ["leveldesigner"], false), "kept outside the sandbox")
	assert_false(LdRules.keeps_in_sandbox("god_mode", ["player"], true), "kept without the role")
	assert_false(LdRules.keeps_in_sandbox("delete_prop", ["leveldesigner"], true), "the admin zapette kept")
	var high: Vector3 = LdSandbox.flight_bounds(Vector3(0, 99999, 9999))
	assert_eq(high.y, LdRules.MAX_Y_M)
	assert_false(LdSandbox.has_fallen(LdSandbox.flight_bounds(Vector3(-99999, -99999, 0))),
			"the flight's own bounds count as fallen")


func test_every_builder_action_is_gated() -> void:
	for action: String in LdRules.BUILDER_ACTIONS:
		assert_eq(PlayerServer.DEV_TOOL_OF_ACTION.get(action, &""), LdRules.TOOL, "%s not switched off in prod" % action)
		assert_false(LdRules.is_allowed(action, ["player"], true), "%s ran without the role" % action)
		assert_false(LdRules.is_allowed(action, ["leveldesigner"], false), "%s ran outside the sandbox" % action)
		assert_true(LdRules.is_allowed(action, ["leveldesigner"], true))


# ── Click and stretch, on cells ──────────────────────────────────────────────────────────────────

func test_a_box_covers_every_cell_from_the_first_to_the_aimed_one() -> void:
	var v: Dictionary = LdGesture.describe(LdShapes.BOX, Vector3(1.4, 0, 1.6), 0.0, Vector3(3.2, 0, 2.1), 2.6, 0.0, 1.0)
	assert_eq(v["size"], Vector3(3, 3, 2), "cells 1..3 by 1..2, both ends included")
	assert_eq(v["centre"], Vector3(2.5, 1.5, 2.0), "standing on its level")


func test_one_click_is_one_cell() -> void:
	var v: Dictionary = LdGesture.describe(LdShapes.BOX, Vector3(-0.3, 0, 4.7), 0.0, Vector3(-0.3, 0, 4.7), 0.1, 0.0, 0.5)
	assert_eq(v["size"], Vector3(0.5, 0.5, 0.5), "the aimed cell, one cell high at least")
	assert_eq(v["centre"], Vector3(-0.25, 0.25, 4.75), "centred on the cell, not on its corner")


func test_dragging_backwards_and_down_grows_that_way() -> void:
	var v: Dictionary = LdGesture.describe(LdShapes.BOX, Vector3(0.5, 2, 0.5), 2.0, Vector3(-1.5, 2, 0.5), -1.0, 0.0, 1.0)
	assert_eq(v["size"], Vector3(3, 1, 1))
	assert_eq(v["centre"], Vector3(-0.5, 1.5, 0.5), "from the level downwards")


func test_a_ramp_rises_away_from_its_first_cell() -> void:
	var along_z: Dictionary = LdGesture.describe(LdShapes.RAMP, Vector3(0.5, 0, 0.5), 0.0, Vector3(1.5, 0, -5.5), 2.0, 0.0, 1.0)
	assert_almost_eq(float(along_z["yaw_deg"]), 180.0, 0.01, "dragged towards -Z, it climbs towards -Z")
	assert_eq(along_z["size"], Vector3(2, 2, 7))
	var along_x: Dictionary = LdGesture.describe(LdShapes.STAIRS, Vector3(0.5, 0, 0.5), 0.0, Vector3(7.5, 0, 1.5), 3.0, 0.0, 1.0)
	assert_almost_eq(float(along_x["yaw_deg"]), 90.0, 0.01, "dragged towards +X, it climbs towards +X")
	assert_eq(along_x["size"], Vector3(2, 3, 8), "its length is the dragged side")


func test_a_cylinder_grows_from_the_centre_of_its_cell() -> void:
	var one: Dictionary = LdGesture.describe(LdShapes.CYLINDER, Vector3(5.2, 0, 5.7), 0.0, Vector3(5.2, 0, 5.7), 4.0, 0.0, 1.0)
	assert_eq(one["size"], Vector3(1, 4, 1), "one cell across")
	assert_eq(one["centre"], Vector3(5.5, 2, 5.5))
	var wide: Dictionary = LdGesture.describe(LdShapes.CYLINDER, Vector3(5.2, 0, 5.7), 0.0, Vector3(8.4, 0, 5.1), 1.0, 0.0, 1.0)
	assert_eq(wide["size"], Vector3(7, 1, 7), "three cells out on each side of its own")


func test_on_a_wall_the_first_cell_is_outside_the_face() -> void:
	var on_wall: Dictionary = LdGesture.first_cell(Vector3(3.0, 1.2, 4.6), Vector3.RIGHT, 1.0)
	assert_gt((on_wall["start"] as Vector3).x, 3.0, "built onto the wall, not into it")
	assert_eq(on_wall["level"], 1.0, "standing on the bottom of the cell")
	var on_top: Dictionary = LdGesture.first_cell(Vector3(1.3, 2.37, -0.8), Vector3.UP, 0.5)
	assert_eq(on_top["level"], 2.37, "on a top face the level is the face's own height")


func test_the_aimed_cell_lights_up_just_above_its_face() -> void:
	var v: Dictionary = LdGesture.cell_preview(Vector3(2.3, 0, -1.6), Vector3.UP, Transform3D(), 1.0)
	assert_almost_eq((v["centre"] as Vector3).x, 2.5, 0.0001)
	assert_almost_eq((v["centre"] as Vector3).z, -1.5, 0.0001)
	assert_almost_eq((v["centre"] as Vector3).y, LdGesture.CELL_LIFT_M, 0.0001, "floating off the floor, not in it")
	assert_eq(v["normal"], Vector3.UP)
	var on_wall: Dictionary = LdGesture.cell_preview(Vector3(4.0, 1.3, 0.2), Vector3.LEFT, Transform3D(), 1.0)
	assert_almost_eq((on_wall["centre"] as Vector3).x, 4.0 - LdGesture.CELL_LIFT_M, 0.0001, "in front of the wall")
	assert_almost_eq((on_wall["centre"] as Vector3).y, 1.5, 0.0001, "the wall's own cell")
	assert_eq(on_wall["normal"], Vector3.LEFT)


func test_a_turned_placement_follows_its_yaw() -> void:
	var turn := Basis(Vector3.UP, deg_to_rad(90))
	var v: Dictionary = LdGesture.describe(LdShapes.BOX, turn * Vector3(0.5, 0, 0.5), 0.0, turn * Vector3(3.5, 0, 1.5),
			1.0, 90.0, 1.0)
	assert_almost_eq((v["size"] as Vector3).x, 4.0, 0.001)
	assert_almost_eq((v["size"] as Vector3).z, 2.0, 0.001)


# ── Aim ──────────────────────────────────────────────────────────────────────────────────────────

func test_the_beam_meets_the_floor_and_the_nearest_volume() -> void:
	var floor_hit: Dictionary = LdAim.cast(Vector3(0, 10, 0), Vector3(0, -1, 1), [])
	assert_true(floor_hit["hit"])
	assert_almost_eq((floor_hit["point"] as Vector3).z, 10.0, 0.001)
	assert_null(floor_hit["volume"])
	var wall := {"node": "wall", "transform": Transform3D(Basis.IDENTITY, Vector3(0, 1, 5)), "size": Vector3(4, 2, 0.5)}
	var hit: Dictionary = LdAim.cast(Vector3(0, 1, 0), Vector3(0, 0, 1), [wall])
	assert_eq(hit["volume"], "wall")
	assert_almost_eq(float(hit["t"]), 4.75, 0.001)
	assert_eq(hit["normal"], Vector3(0, 0, -1), "the face turned to the eye")


func test_a_turned_volume_is_aimed_at_through_its_own_frame() -> void:
	var turned := {"node": "post", "transform": Transform3D(Basis(Vector3.UP, deg_to_rad(45)), Vector3(10, 0, 0)),
			"size": Vector3(1, 4, 1)}
	var hit: Dictionary = LdAim.cast(Vector3(0, 0, 0), Vector3(1, 0, 0), [turned])
	assert_eq(hit["volume"], "post")
	assert_almost_eq(float(hit["t"]), 10.0 - sqrt(0.5), 0.001, "it meets the post's corner")


func test_the_beam_misses_what_is_out_of_reach() -> void:
	assert_false(LdAim.cast(Vector3(0, 10, 0), Vector3(0, 1, 0), [])["hit"], "looking at the sky")
	var far := {"node": "far", "transform": Transform3D(Basis.IDENTITY, Vector3(0, 1, 900)), "size": Vector3.ONE}
	assert_false(LdAim.cast(Vector3(0, 1, 0), Vector3(0, 0, 1), [far])["hit"])


func test_heights_are_read_on_a_plane_facing_the_eye() -> void:
	var y: Variant = LdAim.height_at(Vector3(0, 2, -10), Vector3(0, 0.3, 1).normalized(), Vector3.ZERO)
	assert_almost_eq(float(y), 5.0, 0.001)
	assert_null(LdAim.height_at(Vector3(0, 2, 0), Vector3(0, 0, 1), Vector3.ZERO), "standing on the base's centre")


# ── Percements ───────────────────────────────────────────────────────────────────────────────────

func test_a_percement_cuts_the_volumes_it_meets() -> void:
	var entries := [
		{"id": "wall", "aabb": LdCutters.plan_aabb(Vector3(0, 1.5, 0), 0.0, LdShapes.local_aabb(Vector3(6, 3, 0.3))),
				"cut": false},
		{"id": "far_wall", "aabb": LdCutters.plan_aabb(Vector3(20, 1.5, 0), 0.0, LdShapes.local_aabb(Vector3(6, 3, 0.3))),
				"cut": false},
		{"id": "door", "aabb": LdCutters.plan_aabb(Vector3(0, 1.0, 0), 0.0, LdShapes.local_aabb(Vector3(1, 2, 1))),
				"cut": true},
	]
	var cut_by: Dictionary = LdCutters.affected(entries)
	assert_eq(cut_by.get("wall"), ["door"])
	assert_false(cut_by.has("far_wall"), "a percement cuts only what it meets")
	assert_false(cut_by.has("door"), "a percement is never cut")


func test_a_volume_takes_its_nearest_percements_only() -> void:
	var entries := [{"id": "slab", "aabb": AABB(Vector3(-50, 0, -50), Vector3(100, 1, 100)), "cut": false}]
	for i in LdCutters.MAX_PER_SOLID + 4:
		entries.append({"id": i, "aabb": AABB(Vector3(float(i) * 2.0, 0, 0), Vector3.ONE), "cut": true})
	var ids: Array = LdCutters.affected(entries)["slab"]
	assert_eq(ids.size(), LdCutters.MAX_PER_SOLID)
	assert_eq(ids[0], 0, "the nearest first")


## A door drawn on a wall from the floor up: its sill and its jambs are in the wall's thickness and stay
## where they were drawn — level with the floor beside the wall; only the faces that go through reach on.
func test_a_percement_reaches_further_only_through_the_surface() -> void:
	var wall: Array[Dictionary] = LdShapes.parts(LdShapes.BOX, Vector3(7.5, 8, 0.5))
	var door := {"kind": LdShapes.BOX, "size": Vector3(1, 2, 0.5), "origin": Vector3.ZERO}
	# The wall's centre is 4 m up: a door from 1 m to 3 m stands 2 m under it.
	var fitted: Dictionary = LdGeometry.cut_part(door, Transform3D(Basis(), Vector3(2, -2, 0)), wall)
	var size: Vector3 = fitted["part"]["size"]
	var at: Vector3 = (fitted["frame"] as Transform3D).origin
	assert_almost_eq(size.x, 1.0, 1e-6, "the jambs stay where they were drawn")
	assert_almost_eq(size.y, 2.0, 1e-6, "the sill stays level with the floor beside the wall")
	assert_almost_eq(at.y, -2.0, 1e-6)
	assert_almost_eq(size.z, 0.5 + 2.0 * LdGeometry.CUT_OVERSHOOT_M, 1e-6, "through the wall: no sliver left")
	# The same door down to the wall's foot: its bottom lies on the wall's surface, and reaches under it.
	fitted = LdGeometry.cut_part(door, Transform3D(Basis(), Vector3(2, -3, 0)), wall)
	assert_almost_eq(float(fitted["part"]["size"].y), 2.0 + LdGeometry.CUT_OVERSHOOT_M, 1e-6)
	assert_almost_eq((fitted["frame"] as Transform3D).origin.y, -3.0 - LdGeometry.CUT_OVERSHOOT_M * 0.5, 1e-6)
	# Turned half a turn (a percement drawn from the other side), nothing changes.
	fitted = LdGeometry.cut_part(door, Transform3D(Basis(Vector3.UP, PI), Vector3(2, -2, 0)), wall)
	assert_almost_eq(float(fitted["part"]["size"].y), 2.0, 1e-6)


func test_a_door_in_a_room_stops_on_its_floor() -> void:
	var room: Array[Dictionary] = LdShapes.parts(LdShapes.ROOM, Vector3(6, 3, 4), 0, {"wall": 0.3})
	# In the wall at -Z (0.3 thick, its middle at z = -1.85), from the floor's top (y = -1.2) up 2 m.
	var door := {"kind": LdShapes.BOX, "size": Vector3(1, 2, 0.4), "origin": Vector3.ZERO}
	var fitted: Dictionary = LdGeometry.cut_part(door, Transform3D(Basis(), Vector3(0, -0.2, -1.85)), room)
	assert_almost_eq(float(fitted["part"]["size"].y), 2.0, 1e-6, "no trench in the room's floor under the door")
	assert_almost_eq(float(fitted["part"]["size"].x), 1.0, 1e-6)


## A round hole sunk into a cylinder from its top (a cup): round, its side and its bottom as drawn.
func test_a_round_percement_stays_round() -> void:
	var cup: Array[Dictionary] = LdShapes.parts(LdShapes.CYLINDER, Vector3(2, 1, 2))
	var hole := {"kind": LdShapes.CYLINDER, "size": Vector3(1, 0.5, 1), "origin": Vector3.ZERO}
	var fitted: Dictionary = LdGeometry.cut_part(hole, Transform3D(Basis(), Vector3(0, 0.25, 0)), cup)
	var size: Vector3 = fitted["part"]["size"]
	assert_almost_eq(size.x, 1.0, 1e-6, "its side is in the cup's thickness")
	assert_almost_eq(size.z, size.x, 1e-6, "round")
	assert_almost_eq(size.y, 0.5 + LdGeometry.CUT_OVERSHOOT_M, 1e-6, "it reaches over the cup's top only")
	assert_almost_eq((fitted["frame"] as Transform3D).origin.y, 0.25 + LdGeometry.CUT_OVERSHOOT_M * 0.5, 1e-6)
	# As wide as the cup: its side lies on the cup's, and reaches out all round.
	hole["size"] = Vector3(2, 0.5, 2)
	fitted = LdGeometry.cut_part(hole, Transform3D(Basis(), Vector3(0, 0.25, 0)), cup)
	assert_almost_eq(float(fitted["part"]["size"].x), 2.0 + 2.0 * LdGeometry.CUT_OVERSHOOT_M, 1e-6)


func test_a_point_is_told_inside_a_part() -> void:
	var ramp := {"kind": "wedge", "size": Vector3(2, 1, 4), "origin": Vector3.ZERO}
	assert_true(LdShapes.part_contains(ramp, Vector3(0, -0.4, 1.9)), "under the slope, at its high end")
	assert_false(LdShapes.part_contains(ramp, Vector3(0, 0.4, -1.9)), "over the slope, at its low end")
	var column := {"kind": LdShapes.CYLINDER, "size": Vector3(2, 3, 2), "origin": Vector3(5, 0, 0)}
	assert_true(LdShapes.part_contains(column, Vector3(5.9, 1.4, 0)))
	assert_false(LdShapes.part_contains(column, Vector3(5.9, 0, 0.9)), "a corner of its box, outside the circle")
	var turned := {"kind": LdShapes.BOX, "size": Vector3(4, 1, 0.2), "origin": Vector3.ZERO, "yaw": PI * 0.5}
	assert_true(LdShapes.part_contains(turned, Vector3(0, 0, 1.9)), "a turned part, in its own frame")


## A percement begun on the top of a volume digs into it (a cup's hollow): standing on the face, it would
## cut nothing. A plain volume, or a percement on the bare floor, comes out of the face as before.
func test_a_percement_begun_on_a_volume_goes_into_it() -> void:
	var gesture := LdGesture.new()
	gesture.shape = LdShapes.CYLINDER
	gesture.grid = 0.5
	gesture.inward = true
	gesture.begin(Vector3(0.2, 1.0, 0.2), Vector3.UP, LdGesture.floor_anchor(0.0))
	var hollow: Dictionary = gesture.volume()
	assert_almost_eq((hollow["centre"] as Vector3).y, 0.75, 1e-6, "one cell under the face")
	assert_almost_eq((hollow["size"] as Vector3).y, 0.5, 1e-6)
	gesture.stage = LdGesture.Stage.HEIGHT
	gesture.stretch_height(Vector3(3.0, 1.2, 0.25), Vector3(-1.0, 0.0, 0.0))  # aimed level with the face: no depth said
	assert_lt(gesture.height, 0.0, "it stays inwards until the aim says how deep")
	gesture.stretch_height(Vector3(0.25, 6.0, 3.0), Vector3(0.0, -0.4, -1.0).normalized())  # from above, over the line
	assert_lt(gesture.height, 0.0, "looking down from above, it never comes back out on the face")
	gesture.stretch_height(Vector3(0.25, 1.2, 3.0), Vector3(0.0, -0.45, -1.0).normalized())  # aimed below the face
	assert_almost_eq(gesture.height, -1.04, 0.01, "aimed below the face: that deep")
	gesture.inward = false
	gesture.begin(Vector3(0.2, 1.0, 0.2), Vector3.UP, LdGesture.floor_anchor(0.0))
	assert_almost_eq((gesture.volume()["centre"] as Vector3).y, 1.25, 1e-6, "a volume stands on the face")


## A percement cuts only the volumes of its plan: begun on a wall, it goes to that wall's plan whatever
## the active one is, or it would cut nothing.
func test_a_percement_joins_the_plan_of_what_it_is_begun_on() -> void:
	assert_eq(LdTool.cut_plan("wall-plan", true, "active-plan"), "wall-plan")
	assert_eq(LdTool.cut_plan("wall-plan", true, ""), "wall-plan", "with no active plan too")
	assert_eq(LdTool.cut_plan("", false, "active-plan"), "active-plan", "on the bare floor: as any volume")
	assert_eq(LdTool.cut_plan("locked-plan", false, "active-plan"), "active-plan", "a plan we may not edit is left alone")


# ── Pushing a face, carrying a volume ────────────────────────────────────────────────────────────

func test_the_right_click_brings_the_tool_back_to_neutral() -> void:
	var tool := LdTool.new()
	assert_eq(tool.mode, LdTool.Mode.NEUTRAL, "out of the pocket, the zapette does nothing")
	tool.set_mode(LdTool.Mode.DELETE)
	tool.go_neutral()
	assert_eq(tool.mode, LdTool.Mode.NEUTRAL)
	assert_eq(tool.gesture_stage(), LdGesture.Stage.IDLE, "a placement under way is dropped")
	for mode in LdTool.Mode.values():
		assert_true(LdTool.MODE_COLOURS.has(mode) and LdTool.MODE_KEYS.has(mode), "mode %d has no colour or name" % mode)
	tool.free()


func test_a_carried_volume_falls_on_the_grid_by_its_sides() -> void:
	assert_eq(LdTool.snap_centre(Vector3(0.4, 2.0, 0.2), Vector3(3, 1, 2), 0.0, 1.0), Vector3(0.5, 2.0, 0.0))
	assert_eq(LdTool.snap_centre(Vector3(0.4, 2.0, 0.2), Vector3(3, 1, 2), 90.0, 1.0), Vector3(0.0, 2.0, 0.5),
			"turned a quarter, its sides swap")


# ── Words and numbers ────────────────────────────────────────────────────────────────────────────

func test_measures_use_the_language_s_decimal_mark() -> void:
	assert_eq(LdFormat.number(2.4, "fr"), "2,40")
	assert_eq(LdFormat.number(2.4, "en"), "2.40")


func test_the_wheel_offers_every_function_and_shape() -> void:
	var entries: Array = LdClient.wheel_entries()
	var modes: Array = entries.filter(func(e: Dictionary) -> bool: return e.get("data", {}).has("mode"))
	assert_eq(modes.size(), 4, "place, move, delete, measure — painting is the palette's slice")
	var paint: Array = entries.filter(func(e: Dictionary) -> bool: return e.get("text") == LdTool.MODE_KEYS[LdTool.Mode.PAINT])
	assert_eq(paint.size(), 1)
	if paint.size() == 1:
		assert_eq((paint[0]["submenu"] as Array).size(), LdPalette.COLOURS.size() + 1, "the palette, and the label")
	var shapes: Array = entries.filter(func(e: Dictionary) -> bool: return e.get("text") == "%%LD_WHEEL_SHAPE")
	assert_eq(shapes.size(), 1)
	if shapes.size() == 1:
		assert_eq((shapes[0]["submenu"] as Array).size(), LdShapes.ALL.size() + 2, "every shape and the two percements")


func test_a_palette_index_is_always_valid() -> void:
	assert_eq(LdPalette.clamp_index(3), 3)
	assert_eq(LdPalette.clamp_index(-1), 0)
	assert_eq(LdPalette.clamp_index("red"), 0)
	assert_eq(LdPalette.NAME_KEYS.size(), LdPalette.COLOURS.size())


# ── What Horizon must know ───────────────────────────────────────────────────────────────────────

## Every key the server sends for a plan or a volume must be in its definition, or Horizon drops it
## silently: the volume would appear as a 1 m grey box on every other screen. Never `type`, `uuid` or
## `name` (the envelope's keys, and PropSync renames a node from `name`).
func test_horizon_knows_every_key_the_sandbox_sends() -> void:
	var sent := {
		"ld_plan": ["position", "rotation", "parent_id", "scenename"] + LdPlan.new().fields().keys(),
		"ld_volume": ["position", "rotation", "parent_id", "scenename"] + LdVolume.new().fields().keys(),
		"ld_prefab": ["position", "rotation", "parent_id", "scenename", "label", "owner_id", "owner_name", "items"],
		"ld_sandbox": ["position", "rotation", "parent_id", "scenename", "visitors", "hour"],
	}
	sent["ld_plan"].append("area")
	for type: String in sent:
		var def: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://items_def/%s_def.json" % type))
		assert_true(def is Dictionary, "no definition for %s in items_def/" % type)
		if not (def is Dictionary):
			continue
		var listed: Array = []
		var has_zone6 := false
		for channel: Dictionary in def["channels"]:
			listed.append_array(channel["properties"])
			has_zone6 = has_zone6 or int(channel["zone"]) == 6
		assert_true(has_zone6, "%s has no zone 6" % type)
		for key in sent[type]:
			assert_has(listed, key, "%s sends '%s', which Horizon would drop" % [type, key])
		for forbidden in ["type", "uuid", "name"]:
			assert_does_not_have(listed, forbidden, "%s replicates '%s'" % [type, forbidden])


# ── Icons ────────────────────────────────────────────────────────────────────────────────────────

## Every icon the tools ask for is listed (LdIcons.NAMES is the list handed to whoever draws them), and
## a missing file is no icon, never an error.
func test_every_icon_asked_for_is_listed() -> void:
	var asked: Array[String] = ["mode_place", "mode_move", "mode_paint", "mode_delete", "mode_measure", "mode_draw", "shape_cut",
			"grid", "colour",
			"plan_new", "plan_shown", "plan_hidden", "plan_locked", "plan_open", "plan_rename", "plan_delete"]
	for shape in LdShapes.ALL:
		asked.append("shape_" + shape)
	for mode in LdClient.MODE_ICONS:
		assert_has(asked, LdClient.MODE_ICONS[mode])
	for name in asked:
		assert_true(LdIcons.NAMES.has(name), "icon '%s' is asked for but not listed" % name)
	assert_null(LdIcons.of("no_such_icon"))


func test_the_wheel_shows_colours_as_colours() -> void:
	var colours: Array = LdClient.wheel_entries().filter(
			func(e: Dictionary) -> bool: return e.get("text") == LdTool.MODE_KEYS[LdTool.Mode.PAINT])
	assert_eq(colours.size(), 1)
	if colours.size() == 1:
		for entry: Dictionary in colours[0]["submenu"]:
			if (entry.get("data", {}) as Dictionary).has("tint"):
				assert_true(entry.get("swatch") is Color, "%s has no swatch" % entry["text"])


func test_every_listed_icon_is_drawn() -> void:
	for name: String in LdIcons.NAMES:
		assert_true(ResourceLoader.exists("%s/%s.svg" % [LdIcons.ICON_DIR, name]), "icon '%s' has no file" % name)



func test_side_by_side_plans_get_different_colours() -> void:
	assert_eq(LdPlan.free_tint([]), 1)
	assert_eq(LdPlan.free_tint([1, 2]), 3)
	assert_ne(LdPlan.free_tint([1, 2, 3, 4, 5, 6, 7, 8, 9]), 0, "never the bare grid, even all taken")
	assert_eq(LdPlan.plan_tint(0), 1, "a plan is never the bare grid: its footprint would not show")
	assert_eq(LdPlan.plan_tint(99), 1)


func test_a_plan_s_footprint_holds_all_its_volumes() -> void:
	assert_eq(LdPlan.footprint_of([]), AABB(), "an empty plan draws nothing")
	var area: AABB = LdPlan.footprint_of([AABB(Vector3(0, 0, 0), Vector3(2, 3, 1)), AABB(Vector3(5, 0, -4), Vector3(1, 1, 1))])
	var m: float = LdPlan.FOOTPRINT_MARGIN_M
	assert_almost_eq(area.position.x, -m, 0.0001)
	assert_almost_eq(area.end.x, 6.0 + m, 0.0001)
	assert_almost_eq(area.position.z, -4.0 - m, 0.0001)
	assert_almost_eq(area.end.z, 1.0 + m, 0.0001)


# ── Undo, selection ──────────────────────────────────────────────────────────────────────────────

func test_the_undo_history_keeps_the_last_requests() -> void:
	var history := LdUndo.new()
	history.push([])
	assert_eq(history.size(), 0, "a request that changed nothing is not remembered")
	for i in LdUndo.CAPACITY + 5:
		history.push([{"op": "delete", "uuid": str(i)}])
	assert_eq(history.size(), LdUndo.CAPACITY, "only the last ones")
	assert_eq(history.pop()[0]["uuid"], str(LdUndo.CAPACITY + 4), "the last first")
	var empty := LdUndo.new()
	assert_eq(empty.pop(), [], "nothing to undo")


func test_an_action_on_a_selected_volume_concerns_the_whole_selection() -> void:
	var tool := LdTool.new()
	var a := LdVolume.new()
	var b := LdVolume.new()
	var c := LdVolume.new()
	tool.toggle_selected(a)
	tool.toggle_selected(b)
	assert_eq(tool.concerned(a).size(), 2, "a selected volume brings its selection")
	assert_eq(tool.concerned(c), [c], "an unselected one is alone")
	tool.toggle_selected(a)
	assert_eq(tool.selection, [b], "a second click takes it out")
	tool.set_mode(LdTool.Mode.DELETE)
	tool.go_neutral()
	assert_eq(tool.selection.size(), 1, "the first right click only comes back to neutral")
	tool.go_neutral()
	assert_true(tool.selection.is_empty(), "the second one, at rest, empties the selection")
	for node in [a, b, c, tool]:
		node.free()



# ── Groups ───────────────────────────────────────────────────────────────────────────────────────

## A click on a volume of a group takes the whole group; a second click on one of them takes it alone
## (the third opens its window); a function used on an unselected one concerns its whole group.
func test_a_group_is_taken_whole_then_one_of_it_alone() -> void:
	var tool := LdTool.new()
	var a := LdVolume.new()
	var b := LdVolume.new()
	var c := LdVolume.new()
	a.group = "g1"
	b.group = "g1"
	var all: Array = [a, b, c]
	assert_eq(LdTool.group_members(a, all), [a, b] as Array[LdVolume], "the clicked one first, then its group")
	assert_eq(LdTool.group_members(c, all), [c] as Array[LdVolume], "no group: itself")
	assert_true(LdTool.group_members(null, all).is_empty())
	var whole: Array[LdVolume] = LdTool.picked([], a, LdTool.group_members(a, all))
	assert_eq(whole.size(), 2, "one click: the whole group")
	assert_eq(LdTool.picked(whole, b, LdTool.group_members(b, all)), [b] as Array[LdVolume], "a second click: that one alone")
	assert_eq(LdTool.picked([b], a, LdTool.group_members(a, all)).size(), 2, "another of the group: the whole group again")
	assert_eq(LdTool.picked(whole, c, LdTool.group_members(c, all)), [c] as Array[LdVolume])
	tool._volumes = all
	assert_eq(tool.concerned(a).size(), 2, "used on a volume that is not selected, a function takes its group")
	tool.toggle_selected(a)
	assert_eq(tool.selection.size(), 2, "Shift + click adds the whole group")
	assert_eq(tool.selection_group(), "g1")
	tool.toggle_selected(c)
	assert_eq(tool.selection_group(), "", "a group and a loose volume: not one group")
	tool.toggle_selected(b)
	assert_eq(tool.selection, [c] as Array[LdVolume], "and takes the whole group out")
	for node in [a, b, c, tool]:
		node.free()


## The copies of a group are a group of their own; a group is the server's to give, never a client's.
func test_copies_of_a_group_are_another_group() -> void:
	var map := {}
	var first: Dictionary = LdActions.regrouped({"shape": "box", "group": "g1"}, map)
	var second: Dictionary = LdActions.regrouped({"shape": "ramp", "group": "g1"}, map)
	var other: Dictionary = LdActions.regrouped({"shape": "box", "group": "g2"}, map)
	assert_ne(first["group"], "g1", "not their originals' group")
	assert_ne(first["group"], "")
	assert_eq(second["group"], first["group"], "the copies of one group stay together")
	assert_ne(other["group"], first["group"], "two groups stay two")
	assert_false(LdActions.regrouped({"shape": "box"}, map).has("group"), "a loose volume stays loose")
	assert_ne(LdActions.new_group(), LdActions.new_group())
	assert_eq(LdRules.clean_group("G-1 <b>é"), "g1b", "letters and digits only")
	assert_eq(LdRules.clean_group(12), "")
	assert_eq(LdRules.clean_group("a".repeat(40)).length(), LdRules.GROUP_MAX)
	assert_eq(LdRules.volume_fields({"group": "Ab_c"})["group"], "abc", "it travels with a volume's fields")
	assert_true(LdRules.BUILDER_ACTIONS.has("ld_group") and LdRules.BUILDER_ACTIONS.has("ld_ungroup"))
	var v: LdVolume = autofree(LdVolume.new())
	v.apply_prop_data({"group": "g7"})
	assert_eq(v.group, "g7")
	assert_eq(v.fields()["group"], "g7", "and comes back in a snapshot, an export, a prefab")


## Several volumes turned together go round their middle and keep their shape.
func test_several_volumes_turn_together() -> void:
	var frames: Array = [Transform3D(Basis(), Vector3(2, 0, 0)), Transform3D(Basis(), Vector3(-2, 0, 0))]
	var turned: Array = LdTool.turned_about(frames, Vector3.ZERO, PI * 0.5)
	assert_almost_eq((turned[0] as Transform3D).origin.distance_to(Vector3(0, 0, -2)), 0.0, 1e-6)
	assert_almost_eq((turned[1] as Transform3D).origin.distance_to(Vector3(0, 0, 2)), 0.0, 1e-6)
	assert_true((turned[0] as Transform3D).basis.is_equal_approx(Basis(Vector3.UP, PI * 0.5)), "each turns with the whole")


# ── Prefabs, the map's data ──────────────────────────────────────────────────────────────────────

func test_a_prefab_keeps_its_volumes_around_its_anchor() -> void:
	var snaps: Array = [
		{"pos": Vector3(10, 1.5, 4), "fields": {"shape": "box", "size": Vector3(2, 3, 1)}},
		{"pos": Vector3(14, 0.5, 4), "fields": {"shape": "box", "size": Vector3(1, 1, 1)}},
	]
	var boxes: Array = [AABB(Vector3(9, 0, 3.5), Vector3(2, 3, 1)), AABB(Vector3(13.5, 0, 3.5), Vector3(1, 1, 1))]
	var made: Dictionary = LdPrefab.items_from(snaps, boxes)
	assert_eq(made["anchor"], Vector3(11.75, 0, 4), "the middle of its footprint, on its floor")
	assert_eq(made["items"][0]["pos"], {"x": -1.75, "y": 1.5, "z": 0.0})


func test_a_prefab_put_down_turned_turns_every_volume_with_it() -> void:
	var items: Array = [{"pos": {"x": 2.0, "y": 0.5, "z": 0.0}, "fields": {"shape": "box", "yaw_deg": 10.0}}]
	var placed: Array = LdPrefab.placed(items, Vector3(100, 0, 100), 90.0)
	assert_almost_eq((placed[0]["pos"] as Vector3).distance_to(Vector3(100, 0.5, 98)), 0.0, 0.001,
			"a quarter turn sends +X to -Z")
	assert_almost_eq(float(placed[0]["fields"]["yaw_deg"]), 100.0, 0.001, "its own turn adds up")


func test_a_prefab_s_items_are_made_safe() -> void:
	var items: Array = LdPrefab.clean_items([
		{"pos": {"x": 1, "y": 0, "z": 0}, "fields": {"shape": "pyramid", "tint": 99}},
		"junk", {"pos": "nowhere", "fields": {}},
	])
	assert_eq(items.size(), 1, "junk dropped")
	assert_eq(items[0]["fields"]["shape"], LdShapes.BOX)
	assert_eq(items[0]["fields"]["tint"], 0)


func test_a_plan_publishes_its_footprint_for_the_map() -> void:
	assert_eq(LdPlan.area_of([]), {}, "an empty plan has none")
	var area: Dictionary = LdPlan.area_of([AABB(Vector3(0, 0, 0), Vector3(4, 3, 2))])
	assert_almost_eq(float(area["x1"]) - float(area["x0"]), 4.0 + 2.0 * LdPlan.FOOTPRINT_MARGIN_M, 0.11)


func test_anyone_may_jump_around_with_the_map() -> void:
	assert_true(LdRules.is_allowed("ld_goto", ["player"], true))
	assert_eq(PlayerServer.DEV_TOOL_OF_ACTION.get("ld_goto"), LdRules.TOOL, "switched off in prod with the rest")


func test_a_volume_grown_taller_keeps_its_foot() -> void:
	var centre: Vector3 = LdActions.keep_foot(Vector3(4, 0.5, 2), Vector3(1, 1, 6), Vector3(1, 23, 6))
	assert_eq(centre, Vector3(4, 11.5, 2), "a 1 m block made 23 m high still stands on the floor")
	assert_almost_eq(centre.y - 23.0 * 0.5, 0.0, 0.0001)
