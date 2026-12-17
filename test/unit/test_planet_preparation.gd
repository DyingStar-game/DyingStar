extends GutTest
## A planet made without holding the main thread: its data prepared on a thread that outlives the scene that asked
## (PlanetData.start_preparing), the rocks read once for every scene of the planet (NovaBody.read_scatter), the pack's
## tiles decoded on the workers with the same answer. On tarsis_3 (2026-12-17) these held it 18 s at a first launch,
## and 7 to 10 s more on leaving the menu.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_planet_preparation.gd

const TILES := 300
const TERRAIN := "res://scenes/planet/planet_terrain.gd"
const DATA := "res://scenes/planet/planet_data.gd"
const INTRO := "res://levels/intro_shuttle/intro_shuttle.gd"
## What both PlanetTerrain.initialize and the preparation call, in this order: each reads what those before it set.
const STEPS: Array[String] = ["attach_remote_modifiers()", "prepare_pack_canyons()", "set_crack_exclusions(", "prepare_dunes()",
	"prepare_shores()", "biome_signature()", "warm_fumaroles()", "has_lava()", "get_bridge_spans()", "warm_bridge_plans()",
	"warm_grade_profiles()"]


## A pack of TILES tiles whose zones are made from their number: three kinds repeated, plus one of its own a tile.
class NumberedPack:
	extends ModifierPack

	var missing := -1

	func read_tile(_nside: int, ipix: int) -> PackedByteArray:
		return PackedByteArray() if ipix == missing else PackedByteArray([ipix & 0xFF, ipix >> 8])

	func decode_tile(bytes: PackedByteArray, _m_per_deg: float = 0.0, _mask: int = MASK_ALL) -> Dictionary:
		if bytes.is_empty():
			return {}
		var n := bytes.decode_u16(0)
		return {"populate_zones": [{"biome_type": "kind_%d" % (n % 3), "name": str(n)},
				{"biome_type": "own_%d" % n, "name": str(n)}]}


class Asker:
	extends Node
	var got: Array = []

	func take(descs: Array, tag: String) -> void:
		got.append([tag, descs])


func _tiles() -> PackedInt64Array:
	var tiles := PackedInt64Array()
	for i in TILES:
		tiles.append(i)
	return tiles


# ---------------------------------------------------------------- threads that outlive their scene

func test_a_lasting_thread_is_told_to_stop_and_joined_at_the_end() -> void:
	var stop := [false]
	var seen := [0]
	var thread := PerfTasks.start_lasting_thread("test:lasting", func() -> void:
		while not stop[0]:
			OS.delay_msec(1)
		seen[0] = 1, stop)
	assert_true(thread.is_alive(), "it runs on, nobody waits for it")
	PerfTasks.stop_lasting_threads()
	PerfTasks.join_lasting_threads()
	assert_eq(seen[0], 1, "told to stop, it ended by itself")
	assert_false(thread.is_started(), "joined")


func test_a_wait_for_a_thread_is_put_to_its_site() -> void:
	var was := PerfTasks.on
	PerfTasks.on = true
	PerfTasks.take_waits()
	PerfTasks.wait_thread(PerfTasks.start_thread("test:slow", func() -> void: OS.delay_msec(20)), "test_site")
	var waits := PerfTasks.take_waits()
	PerfTasks.on = was
	assert_gt(int(waits.get("test_site", 0)), 10_000, "a wait nobody timed hid 7-10 s of the start")


# ---------------------------------------------------------------- the rocks, read once

func test_one_reading_answers_every_asker() -> void:
	var body := NovaBody.new()
	var menu := Asker.new()
	var intro: Asker = autofree(Asker.new())
	body.read_scatter(1000.0, "", menu.take.bind("menu"))
	menu.free()  # the menu is left while the rocks are being read
	body.read_scatter(1000.0, "", intro.take.bind("intro"))
	assert_eq(body._scatter_gen, 1, "the reading under way is taken over, not started again")
	await wait_until(func() -> bool: return not intro.got.is_empty(), 5.0)
	assert_eq(intro.got.size(), 1)
	body.read_scatter(1000.0, "", intro.take.bind("game"))
	assert_eq(intro.got.size(), 1, "the answer comes later, as the first did")
	await wait_until(func() -> bool: return intro.got.size() == 2, 5.0)
	assert_eq(intro.got[1][0], "game")
	assert_same(intro.got[0][1], intro.got[1][1], "the same rocks")
	assert_eq(body._scatter_gen, 1, "read once")


func test_changed_settings_are_read_again() -> void:
	var body := NovaBody.new()
	var asker: Asker = autofree(Asker.new())
	body.read_scatter(1000.0, "", asker.take.bind("old"))
	body.read_scatter(1000.0, "", asker.take.bind("new"), true)
	assert_eq(body._scatter_gen, 2)
	await wait_until(func() -> bool: return asker.got.size() == 2, 5.0)
	await wait_physics_frames(3)
	assert_eq(asker.got.size(), 2, "the older reading's answer is dropped, both askers get the new one")
	assert_null(body._scatter_thread)


func test_a_reading_stops_between_two_models() -> void:
	var source := FileAccess.get_file_as_string("res://scenes/planet/nova/nova_scatter.gd")
	assert_string_contains(source, "				if stop[0]:\n					return []\n				var m := load_mesh(")


func test_leaving_the_planet_waits_for_no_reading() -> void:
	var source := FileAccess.get_file_as_string(TERRAIN)
	var leaving := source.get_slice("\nfunc _exit_tree", 1).get_slice("\nfunc ", 0)
	assert_string_contains(leaving, "if Engine.is_editor_hint() and planet_data != null and planet_data.nova != null:")
	assert_eq(leaving.count("join_scatter"), 1)
	assert_eq(leaving.count("join_textures"), 1)


# ---------------------------------------------------------------- the same answer from the workers

func test_the_workers_list_the_same_zones() -> void:
	var pack := NumberedPack.new()
	var expected := {}
	for i in TILES:
		for zone: Dictionary in pack.decode_tile(pack.read_tile(1, i))["populate_zones"]:
			if not expected.has(NovaBody.zone_key(zone)):
				expected[NovaBody.zone_key(zone)] = zone
	var keys := {}
	assert_true(NovaBody._read_level(pack, 1, _tiles(), keys))
	assert_eq(keys.keys(), expected.keys(), "in the same order")
	for k: String in expected:
		if keys[k]["name"] != expected[k]["name"]:
			fail_test("%s: the first tile's zone is kept" % k)


func test_a_zone_met_at_a_coarser_level_is_kept() -> void:
	var keys := {"kind_1": {"name": "coarser"}}
	NovaBody._read_level(NumberedPack.new(), 2, _tiles(), keys)
	assert_eq(keys["kind_1"]["name"], "coarser")


func test_a_tile_not_read_is_told() -> void:
	var pack := NumberedPack.new()
	pack.missing = TILES - 1
	assert_false(NovaBody._read_level(pack, 1, _tiles(), {}), "the list is not written to the disk")
	assert_true(NovaBody._read_level(pack, 1, PackedInt64Array(), {}), "no tile, nothing missing")


# ---------------------------------------------------------------- the preparation

func test_the_preparation_is_made_once() -> void:
	var data := PlanetData.new()
	data.start_preparing()
	var first := data._preparing
	data.start_preparing()
	assert_same(data._preparing, first, "the intro takes over the menu's")
	data.join_preparation()
	assert_false(data.is_preparing())
	assert_true(data._biome_cache_built)
	assert_null(data.take_prepared_source(), "no tiles asked for, no source")


func test_without_a_tile_service_the_next_scene_asks_again() -> void:
	var data := PlanetData.new()
	data.planet_name = ""  # no service answers for it
	data.chunk_heightmaps_dir = "assets/qgis/export/tarsis_3_chunks"
	data.start_preparing()
	data.join_preparation()
	assert_false(data._preparation_asked)
	assert_false(data._modifier_pack_tried, "the planet is not taken for one without modifiers")


## Read in another order, the planet's data gives another cache key, or bridges thought out of date.
func test_the_preparation_follows_the_terrain() -> void:
	var makes := _body_of(TERRAIN, "initialize")
	var prepares := _body_of(DATA, "prepare_off_main_thread")
	for source: String in [makes, prepares]:
		var last := -1
		for step in STEPS:
			var at := source.find(step, last + 1)
			assert_gt(at, last, step)
			last = at
	assert_lt(makes.find("join_preparation()"), makes.find(STEPS[0]), "waited for before anything is read")
	var tiles := prepares.find("_warm_whole_lines()")
	assert_gt(tiles, prepares.find("warm_mountains()"), "the decoding's scripts are loaded by one thread first")
	assert_gt(tiles, prepares.find("prepare_pack_canyons()"), "which says what is decoded")


## Without it the first chunks with a road each wait for its shader, and no worker is left to compile it.
func test_the_roads_materials_are_there_before_a_chunk_wears_them() -> void:
	var data := PlanetData.new()
	data.warm_road_materials()
	for path: String in [RoadTerrain.ASPHALT_MATERIAL_PATH, RoadTerrain.CORUNDUM_HIGHWAY_MATERIAL_PATH]:
		assert_not_null(data._road_material_cache.get(path), path)
	assert_eq(data._road_overlays_kept.size(), data._road_material_cache.size(), "one worn copy of each, kept")
	for mat in data._road_overlays_kept:
		if mat is BaseMaterial3D:
			assert_eq((mat as BaseMaterial3D).cull_mode, BaseMaterial3D.CULL_DISABLED, "with the options a chunk sets")
	assert_string_contains(_body_of("res://scenes/planet/planet_data.gd", "prepare_off_main_thread"),
			"warm_road_materials()")
	assert_string_contains(FileAccess.get_file_as_string("res://scenes/planet/planet_chunk.gd"),
			"rd_mat = road_overlay(rd_mat, mat_path)")


## A C# script loaded by a chunk's task is the same freeze: each one named under scenes/planet is loaded ahead.
func test_the_chunks_scripts_are_loaded_before_a_chunk_asks() -> void:
	var named := RegEx.create_from_string("\"(res://[\\w/]+\\.cs)\"")
	for file in _scripts_under("res://scenes/planet"):
		for hit in named.search_all(FileAccess.get_file_as_string(file)):
			assert_true(NativeScript.CHUNK_SCRIPTS.has(hit.get_string(1)), "%s, named in %s" % [hit.get_string(1), file])
	for path in NativeScript.CHUNK_SCRIPTS:
		assert_true(ResourceLoader.exists(path), path)
	NativeScript.warm()
	assert_eq(NativeScript._kept.size(), NativeScript.CHUNK_SCRIPTS.size())
	assert_string_contains(_body_of(DATA, "warm_mountains"), "NativeScript.warm()")


func _scripts_under(dir: String) -> PackedStringArray:
	var out: PackedStringArray = []
	for sub in DirAccess.get_directories_at(dir):
		out.append_array(_scripts_under(dir.path_join(sub)))
	for file in DirAccess.get_files_at(dir):
		if file.ends_with(".gd"):
			out.append(dir.path_join(file))
	return out


# ---------------------------------------------------------------- the village

func test_the_village_is_whole_before_it_is_shown() -> void:
	var source := _body_of(INTRO, "_build")
	assert_gt(source.find("_world.visible = true"), source.find("if not await _place_village("))
	assert_gt(source.find("_place_village("), 0)
	var place := _body_of(INTRO, "_place_village")
	assert_gt(place.find("_world.transform = Transform3D.IDENTITY"), place.find("village.add_child(piece)"),
			"the universe is back in its place for what follows")
	assert_lt(place.find("return n is TerrainPad"), place.find("return not n is TerrainPad"),
			"the layout's pads before its buildings, whose own would dig the ground otherwise")


func _body_of(path: String, name: String) -> String:
	return FileAccess.get_file_as_string(path).get_slice("\nfunc %s(" % name, 1).get_slice("\nfunc ", 0)
