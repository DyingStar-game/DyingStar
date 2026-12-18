extends GutTest
## The level designers' objects: lamps, spotlights, switches and their circuits, the sandbox's hour,
## markers, rulers, gravity zones, gabarits and the library (LdItems, LdTemplates, LdDecor).


# ── Lights: lamps, spotlights, switches, the hour ────────────────────────────────────────────────

func test_an_object_s_settings_are_made_safe() -> void:
	var lamp: Dictionary = LdItems.clamp_item(LdItems.LAMP, {"range": 9999, "energy": -3, "colour": "pink!", "x": 1})
	assert_eq(lamp["range"], LdItems.MAX_RANGE_M)
	assert_eq(lamp["energy"], 0.0)
	assert_eq(lamp["colour"], LdItems.DEFAULT_ITEM["colour"], "not a colour: the default warm white")
	assert_false(lamp.has("x"), "unknown keys dropped")
	assert_false(lamp.has("angle"), "a lamp has no beam angle")
	assert_eq(LdItems.clamp_item(LdItems.SWITCH, {"circuit": "hall 2", "range": 5}), {"circuit": "HALL2"},
			"a switch only has its circuit")
	assert_eq(LdItems.clamp_item("", {"range": 5}), {}, "a plain volume has no item")
	assert_eq(LdItems.valid_kind("bomb"), "")


func test_a_circuit_name_is_made_safe() -> void:
	assert_eq(LdItems.clean_circuit("salle-1"), "SALLE-1")
	assert_eq(LdItems.clean_circuit("<script>"), "SCRIPT")
	assert_eq(LdItems.clean_circuit(""), "C1")
	assert_eq(LdItems.clean_circuit(42), "C1")


func test_a_spotlight_shines_away_from_its_face() -> void:
	assert_eq(LdItems.pitch_for_face(Vector3.DOWN), -90.0, "from a ceiling, down")
	assert_eq(LdItems.pitch_for_face(Vector3.UP), 90.0, "from the floor, up")
	assert_eq(LdItems.pitch_for_face(Vector3.LEFT), 0.0, "from a wall, level")
	assert_true(LdItems.spot_direction(-90.0).is_equal_approx(Vector3.DOWN))
	var on_wall: Dictionary = LdTool.place_item_at(LdItems.SPOT, Vector3(4, 2.3, 1.1), Vector3.LEFT, 0.0, 1.0, {})
	var out_of_wall: Vector3 = Basis(Vector3.UP, deg_to_rad(float(on_wall["yaw_deg"]))) * LdItems.spot_direction(0.0)
	assert_true(out_of_wall.is_equal_approx(Vector3.LEFT), "its beam leaves the wall: %s" % out_of_wall)
	assert_lt((on_wall["centre"] as Vector3).x, 4.0, "standing in front of the wall, not in it")


func test_a_switch_sticks_to_its_wall() -> void:
	var v: Dictionary = LdTool.place_item_at(LdItems.SWITCH, Vector3(0.2, 1.37, 5.0), Vector3.BACK, 0.0, 1.0, {})
	assert_almost_eq((v["centre"] as Vector3).z, 5.0 + LdItems.SIZES[LdItems.SWITCH].z * 0.5 + 0.01, 0.0001)
	assert_almost_eq((v["centre"] as Vector3).y, 1.5, 0.0001, "on the half-grid up the wall")


func test_a_circuit_never_switched_is_on() -> void:
	var plan := LdPlan.new()
	assert_true(plan.circuit_on("C1"))
	plan.apply_prop_data({"circuits": {"c1": false, "bad": "yes"}})
	assert_false(plan.circuit_on("C1"), "names are made safe the same way as the lamps'")
	assert_false(plan.circuits.has("BAD"), "only true and false are kept")
	plan.free()


func test_the_sandbox_sun_rises_east_and_sets_west() -> void:
	assert_gt(LdSandbox.sun_direction(7.0).x, 0.5, "morning: east (+X)")
	assert_lt(LdSandbox.sun_direction(17.0).x, -0.5, "evening: west")
	assert_gt(LdSandbox.sun_direction(12.0).y, 0.8, "noon: high")
	assert_gt(LdSandbox.sun_direction(12.0).z, 0.0, "its path leans south: shadows are never straight down")
	assert_eq(LdSandbox.day_strength(0.0), 0.0, "midnight is night")
	assert_eq(LdSandbox.day_strength(12.0), 1.0)


func test_the_hour_reads_as_a_clock() -> void:
	assert_eq(LdPanel.LightSection.clock(14.25), "14:15")
	assert_eq(LdPanel.LightSection.clock(24.0), "00:00")



# ── Gabarits, markers, rulers, gravity zones ─────────────────────────────────────────────────────

func test_a_door_goes_into_the_aimed_wall_on_its_foot() -> void:
	var door: Dictionary = LdTemplates.entry("door")
	var v: Dictionary = LdTool.place_template_at(door, Vector3(4.0, 1.7, 2.3), Vector3.LEFT, 0.0, 0.0, 1.0)
	assert_almost_eq((v["centre"] as Vector3).y, 1.05, 0.0001, "its bottom on the wall's foot")
	assert_gt((v["centre"] as Vector3).x, 4.0, "into the wall, behind the aimed face (it faces -X)")
	assert_almost_eq(fposmod(float(v["yaw_deg"]), 180.0), 90.0, 0.01, "its depth across the wall")
	assert_almost_eq(fposmod((v["centre"] as Vector3).z, 0.5), 0.0, 0.0001, "on the half-grid along the wall")
	var window: Dictionary = LdTool.place_template_at(LdTemplates.entry("window"), Vector3(0, 2, 0), Vector3.FORWARD,
			0.0, 0.0, 1.0)
	assert_almost_eq((window["centre"] as Vector3).y, 1.5, 0.0001, "a window sits on its sill")
	assert_true(LdTool.place_template_at(door, Vector3.ZERO, Vector3.UP, 0.0, 0.0, 1.0).is_empty(),
			"a door does not go into a floor")


func test_every_gabarit_is_named_and_drawn() -> void:
	for e: Dictionary in LdTemplates.ENTRIES:
		assert_true(LdIcons.NAMES.has(e["icon"]), "%s has no listed icon" % e["key"])
		assert_true(LdShapes.ALL.has(e["shape"]))
	assert_eq(LdTemplates.entry("nope"), {})


func test_a_marker_or_a_ruler_or_a_zone_is_made_safe() -> void:
	assert_eq(LdItems.clamp_item(LdItems.MARKER, {"marker": "boss"}), {"marker": "spawn"})
	var ruler: Dictionary = LdItems.clamp_item(LdItems.RULER, {"end": {"x": 9000, "y": 0, "z": 0}})
	assert_almost_eq(float(ruler["end"]["x"]), LdItems.MAX_RULER_M, 0.001, "a ruler is never longer than the block allows")
	assert_eq(LdItems.clamp_item(LdItems.GRAVITY, {"gravity": -5}), {"gravity": 0.0}, "weightless at most, never upwards")
	assert_true(LdItems.ONE_CLICK.has(LdItems.MARKER))
	assert_false(LdItems.ONE_CLICK.has(LdItems.GRAVITY), "a zone is stretched like a box")


func test_a_ruler_is_aimed_at_by_its_ends_and_middle() -> void:
	var parts: Array[Dictionary] = LdItems.parts(LdItems.RULER, Vector3.ONE * 0.2, {"end": {"x": 6, "y": 0, "z": 0}})
	assert_eq(parts.size(), 3)
	assert_eq(parts[2]["origin"], Vector3(6, 0, 0))
	var box: AABB = LdItems.bounds(LdItems.RULER, Vector3.ONE * 0.2, {"end": {"x": 6, "y": 0, "z": 0}})
	assert_gt(box.size.x, 6.0, "its box spans the whole measure")






# ── Library ──────────────────────────────────────────────────────────────────────────────────────

## A decor runs no game logic in the sandbox: its model exists, shows something, and carries no script —
## a .glb is a bare model, a .tscn is copied mesh by mesh.
func test_every_decor_is_a_script_free_model() -> void:
	for key: String in LdDecor.ENTRIES:
		var path: String = LdDecor.ENTRIES[key]["scene"]
		assert_true(ResourceLoader.exists(path), "decor %s: %s is missing" % [key, path])
		var model: Node3D = LdDecor.instance(key)
		assert_not_null(model, "decor %s builds" % key)
		if model == null:
			continue
		assert_eq(_scripted(model), [], "decor %s runs no script" % key)
		assert_gt(LdDecor.size_of(key).length(), 0.1, "decor %s has a size" % key)
		model.free()


func _scripted(node: Node) -> Array:
	var out: Array = [] if node.get_script() == null else [str(node.get_path())]
	for child in node.get_children():
		out.append_array(_scripted(child))
	return out


func test_a_decor_is_sized_by_its_model_and_made_safe() -> void:
	var size: Vector3 = LdDecor.size_of("container")
	assert_gt(size.x, 10.0, "a 12 m container is about 12 m long: %s" % size)
	assert_eq(LdItems.clamp_item(LdItems.DECOR, {"decor": "../../secret.tscn"})["decor"], LdDecor.ENTRIES.keys()[0],
			"never a path, only a listed key")
	assert_eq(LdDecor.valid_key("rocks"), "rocks")


func test_the_library_lists_the_game_s_objects_not_its_actions() -> void:
	var all: Array = LdLibrary.entries()
	var games: Array = LdLibrary.matching(all, LdLibrary.GAME, "").map(func(e: Dictionary) -> String: return e["key"])
	assert_has(games, "truck")
	assert_does_not_have(games, "stock_ore", "an action is not an object")
	var decors: int = 0
	for category: String in LdDecor.CATEGORIES:
		decors += LdLibrary.matching(all, category, "").size()
	assert_eq(decors, LdDecor.ENTRIES.size(), "every decor under one family")
	assert_gt(LdLibrary.matching(all, "characters", "").size(), 0, "characters to judge the scale against")


func test_the_library_search_puts_the_best_matches_first_and_ignores_accents() -> void:
	var all: Array = [
		{"key": "a", "name": "Grande caisse", "game": false, "category": "props"},
		{"key": "b", "name": "Caisse", "game": true, "category": LdLibrary.GAME},
		{"key": "c", "name": "Écran", "game": false, "category": "props"},
	]
	var found: Array = LdLibrary.matching(all, LdLibrary.ALL, "cais")
	assert_eq(found.map(func(e: Dictionary) -> String: return e["key"]), ["b", "a"], "a name starting with it first")
	assert_eq(LdLibrary.matching(all, LdLibrary.ALL, "ecr").size(), 1, "accents do not count")
	assert_eq(LdLibrary.matching(all, "props", "cais").size(), 1, "the filter keeps one family")


func test_the_library_tells_and_filters_a_model_s_file_format() -> void:
	assert_eq(LdLibrary.format_of("res://a/crate.tscn"), "tscn")
	assert_eq(LdLibrary.format_of("res://a/Mannequin.GLB"), "glb")
	assert_eq(LdLibrary.format_of("res://a/b.gltf"), "glb", "a gltf is a glb")
	assert_eq(LdLibrary.format_of("prefab:uuid:3"), "", "a prefab is no file")
	var all: Array = LdLibrary.entries()
	var glb: Array = LdLibrary.matching(all, LdLibrary.ALL, "", "glb")
	var tscn: Array = LdLibrary.matching(all, LdLibrary.ALL, "", "tscn")
	assert_gt(glb.size(), 0, "the library has glb models")
	assert_gt(tscn.size(), 0, "and tscn scenes")
	assert_eq(glb.size() + tscn.size(), all.size(), "every model is one or the other")
	for e: Dictionary in glb:
		assert_true(str(e["scene"]).to_lower().ends_with(".glb"), str(e["scene"]))


func test_a_library_picture_copies_meshes_without_running_any_script() -> void:
	var root := Node3D.new()
	var truck := load(str(SpawnCatalog.ENTRIES["truck"]["scene"])) as PackedScene
	var count: int = LdDecor.inert_copy(truck, root, Transform3D.IDENTITY, 0)
	assert_gt(count, 0, "the model's meshes are copied")
	for child in root.get_children():
		assert_true((child is MeshInstance3D or child is Decal) and child.get_script() == null,
				"only bare meshes and decals")
	root.free()


func test_the_files_list_offers_the_game_s_models_and_the_server_takes_only_those() -> void:
	var files: PackedStringArray = LdCatalog.files()
	assert_gt(files.size(), 50, "the generated list is read (tools/generate_ld_catalog.py)")
	for path in files:
		assert_true(path.begins_with("res://"), path)
		assert_true(path.get_extension().to_lower() in ["glb", "gltf", "tscn"], path)
	# A file no named decor shows: a named one (the standing man's glb) is found again under its key.
	var a_file: String = LdLibrary.file_entries(true)[0]["key"]
	assert_eq(LdDecor.valid_key(a_file), a_file, "a model of the list may be put down")
	assert_eq(LdDecor.valid_key("res://scenes/main.tscn"), "", "a scene off the list may not")
	assert_eq(LdDecor.category_of(a_file), LdCatalog.CATEGORY)
	assert_eq(LdDecor.name_of(a_file), a_file.get_file().get_basename(), "shown under its file name")
	assert_eq(LdItems.clamp_item(LdItems.DECOR, {"decor": a_file})["decor"], a_file)
	assert_eq(LdImport.decor_of(a_file), a_file, "an imported glTF finds it again")


func test_the_files_are_browsed_folder_by_folder() -> void:
	var paths := PackedStringArray(["res://assets/a/crate.glb", "res://assets/a/b/box.tscn", "res://assets/top.glb",
			"res://scenes/x.tscn"])
	assert_eq(LdCatalog.listing(paths, "")["folders"], ["assets", "scenes"])
	assert_eq(LdCatalog.listing(paths, "assets"), {"folders": ["a"], "files": ["res://assets/top.glb"]})
	assert_eq(LdCatalog.listing(paths, "assets/a"), {"folders": ["b"], "files": ["res://assets/a/crate.glb"]})
	var found: Array = LdLibrary.matching(LdLibrary.file_entries(), LdCatalog.CATEGORY, LdCatalog.name_of(LdCatalog.files()[0]))
	assert_gt(found.size(), 0, "a file is found by its name")
	var container: String = str(LdDecor.ENTRIES["container"]["scene"])
	var all_files: Array = LdLibrary.file_entries().map(func(e: Dictionary) -> String: return e["key"])
	var unnamed: Array = LdLibrary.file_entries(true).map(func(e: Dictionary) -> String: return e["key"])
	assert_has(all_files, container, "the Files browse every model")
	assert_does_not_have(unnamed, container, "All shows a named decor once, under its name")
	assert_lt(unnamed.size(), all_files.size())


func test_a_decor_keeps_the_decals_of_its_scene() -> void:
	var root := Node3D.new()
	var container := load(str(LdDecor.ENTRIES["container"]["scene"])) as PackedScene
	LdDecor.inert_copy(container, root, Transform3D(Basis.IDENTITY, Vector3(5.0, 0.0, 0.0)), 0)
	var decals: Array = root.get_children().filter(func(c: Node) -> bool: return c is Decal)
	assert_eq(decals.size(), 2, "the ARES logo on both sides")
	var logo := decals[0] as Decal
	assert_not_null(logo.texture_albedo, "with its picture")
	assert_almost_eq(logo.size, Vector3(3.6, 0.3, 1.22), Vector3.ONE * 0.001, "and its size")
	assert_almost_eq(logo.position, Vector3(5.0, 1.4, 1.2), Vector3.ONE * 0.001, "placed as in the scene, where the decor stands")
	assert_null(logo.get_script(), "no script")
	root.free()


func test_the_edit_window_asks_only_for_what_the_thing_has() -> void:
	var lamp := LdVolume.new()
	lamp.uuid = "lamp-1"
	lamp.kind = LdItems.LAMP
	lamp.item = {"range": 8.0, "energy": 2.0, "circuit": "C1"}
	var ask: Dictionary = LdEditor.request(lamp, {"range": 12.0, "circuit": "C2"}, "#ff0000", "", false)
	assert_eq(ask["action"], "ld_edit")
	assert_eq(ask["item"]["range"], 12.0)
	assert_eq(ask["item"]["circuit"], "C2")
	assert_eq(ask["item"]["colour"], "#ff0000")
	assert_false(ask.has("size"), "a lamp's window sends no size")
	lamp.free()
	var room := LdVolume.new()
	room.uuid = "room-1"
	room.shape = LdShapes.ROOM
	room.size = Vector3(6, 3, 5)
	ask = LdEditor.request(room, {"x": 8.0, "wall": 0.4, "yaw": 90.0}, "", "", true)
	assert_eq(ask["size"], {"x": 8.0, "y": 3.0, "z": 5.0})
	assert_eq(ask["wall"], 0.4)
	assert_eq(ask["yaw_deg"], 90.0)
	assert_true(ask["ceiling"])
	assert_false(ask.has("item"), "a volume has no object settings")
	room.free()
