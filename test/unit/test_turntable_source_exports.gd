extends GutTest
## The TurnTable list's "To import" kind (addons/dyingstar/turntable/source_exports.gd): the models of the team's
## Nextcloud (3D-Assets, which mirrors res://assets/) not in the game yet, but for the drafts (_wip/) and the kits
## (*_kit.blend); a name the game does not use is listed with the reason it cannot be exported; one click runs
## Blender without a window on the source.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_source_exports.gd -gexit

const Exports := preload("res://addons/dyingstar/turntable/source_exports.gd")


func _exists(paths: Array) -> Callable:
	return func(path: String) -> bool: return path in paths


func _sources(entries: Array[Dictionary]) -> Array:
	return entries.map(func(entry: Dictionary) -> String: return entry["source"])


func test_a_source_is_listed_until_its_model_is_in_the_game() -> void:
	var blends: PackedStringArray = ["_universe/props/containers/crate.blend", "_universe/props/containers/pallet.blend"]
	var found := Exports.pending(blends, _exists(["res://assets/_universe/props/containers/pallet.glb"]))
	assert_eq(_sources(found), ["_universe/props/containers/crate.blend"], "pallet.glb is in the game already")
	assert_eq(found[0]["path"], "res://assets/_universe/props/containers/crate.glb", "the same place under assets/")
	assert_eq(found[0]["name"], "crate.blend")
	assert_eq(found[0]["problem"], "", "nothing in the way")


func test_drafts_and_kits_are_never_listed() -> void:
	var blends: PackedStringArray = ["_wip/trucks/truck_idea.blend", "_universe/props/furniture/chamber_props_kit.blend",
			"_universe/props/furniture/Chamber_KIT.blend", "_universe/props/furniture/bed.blend1",
			"_universe/props/furniture/bed.blend"]
	assert_eq(_sources(Exports.pending(blends, _exists([]))), ["_universe/props/furniture/bed.blend"],
			"_wip/ holds the drafts, a _kit several models, a .blend1 is Blender's backup")
	assert_eq(_sources(Exports.pending(["_third_party/universal_animation_library/UAL1.blend"], _exists([]))), [],
			"a third-party pack is kept as it came, never imported")
	assert_eq(_sources(Exports.pending(["props/_wip/wip_but_inside.blend"], _exists([]))),
			["props/_wip/wip_but_inside.blend"], "only the _wip/ at the top of the sources is the drafts'")


func test_the_garments_reference_body_is_shown_but_never_imported() -> void:
	var blends: PackedStringArray = ["_universe/characters/humanoids/model/VitruvianProject142Pack.blend",
			"_universe/characters/humanoids/model/vitruvian_reference.blend", "_universe/characters/humanoids/man_001.blend"]
	var found := Exports.pending(blends, _exists([]))
	assert_eq(found.size(), 3, "listed, to be seen")
	for entry in found:
		if String(entry["source"]).contains("/model/"):
			assert_string_contains(entry["problem"], "a tool, not a model of the game", "with a warning, never imported")
		else:
			assert_eq(entry["problem"], "", "beside it, a model of the game is imported as any other")


func test_a_name_the_game_does_not_use_is_listed_with_why() -> void:
	var found := Exports.pending(["_universe/structures/industrial/dyingstar-miningdepot.blend",
			"_universe/props/Crate Big.002.blend", "_universe/My Props/crate_b.blend",
			"_universe/structures/buildings/habitat_12x2.6.blend"], _exists([]))
	var by_source := {}
	for entry in found:
		by_source[entry["source"]] = entry["problem"]
	assert_string_contains(by_source["_universe/structures/industrial/dyingstar-miningdepot.blend"], "rename the file")
	assert_string_contains(by_source["_universe/props/Crate Big.002.blend"], "no version suffix")
	assert_string_contains(by_source["_universe/My Props/crate_b.blend"], "folder \"My Props\"")
	assert_eq(by_source["_universe/structures/buildings/habitat_12x2.6.blend"], "", "a dot inside a number is fine")


func test_the_names_of_the_game() -> void:
	for name in ["crate", "habitat_12x2.6", "iron_plate_0.5x0.3", "outdoor_lamppost_2.2m_001", "_universe"]:
		assert_eq(Exports.is_tidy(name), name != "_universe", name)
	for name in ["Astronaut.02", "garage.002", "hammerdrill-v2", "hab 12.20m", "crate_", ""]:
		assert_false(Exports.is_tidy(name), name)


func test_blender_runs_the_export_without_a_window() -> void:
	var given := Exports.arguments("D:/game", "E:/Nextcloud/3D-Assets", "props/crate.blend", false)
	assert_eq(given.slice(0, 3), PackedStringArray(["-b", "--factory-startup", "E:/Nextcloud/3D-Assets/props/crate.blend"]),
			"in the background, without the artist's start-up file, on the source")
	assert_eq(given[4], "D:/game/tools/blender_scripts/export_model_for_game.py")
	assert_eq(given.slice(5), PackedStringArray(["--", "D:/game", "E:/Nextcloud/3D-Assets",
			"D:/game/.godot/dyingstar/source_export_result.json"]), "the project, the sources, where to say what happened")
	var credited := Exports.arguments("D:/game", "E:/Nextcloud/3D-Assets", "props/crate.blend", true)
	assert_eq(credited[-1], "D:/game/.godot/dyingstar/source_export_credit.txt", "the credit given in the window")
	assert_true(FileAccess.file_exists(Exports.SCRIPT), "the script is in the repository")


func test_what_blender_said() -> void:
	assert_eq(Exports.read_result('{"ok": true, "path": "res://assets/x.glb", "message": "Exported"}'),
			{"ok": true, "needs_credit": false, "path": "res://assets/x.glb", "message": "Exported"})
	assert_true(Exports.read_result('{"ok": false, "needs_credit": true, "path": "", "message": "x"}')["needs_credit"])
	assert_eq(Exports.read_result("not json"), {}, "unreadable: nothing said")
	assert_eq(Exports.read_result("[1]"), {})
