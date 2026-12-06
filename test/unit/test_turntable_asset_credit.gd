extends GutTest
## An asset's credit as the Asset TurnTable shows and edits it (addons/dyingstar/turntable/asset_credit.gd): where an
## asset stands (missing, credited, malformed, credited elsewhere, not asked), the credit grammar of
## tools/generate_credits.py, and the file written. The folders are handed in: no disk but for write().
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_asset_credit.gd -gexit

const Credit := preload("res://addons/dyingstar/turntable/asset_credit.gd")

const MODEL := "res://assets/x/crate.glb"
const MEMBER := "Discord - Pierro - 852633379459039302"
const SOURCE := "Sketchfab - Bob - https://sketchfab.com/3d-models/crate - CC BY 4.0"
const WRITTEN := "user://turntable_credit_test.txt"


func after_each() -> void:
	DirAccess.remove_absolute(WRITTEN)


func _status(files: Dictionary, asset: String = MODEL) -> Dictionary:
	return Credit.status_of(asset, func(folder: String) -> PackedStringArray:
			return PackedStringArray(files.get(folder, [])),
			func(file: String) -> String: return String(files.get("text:" + file, "")))


func test_a_model_without_a_credit_is_missing() -> void:
	var status := _status({"res://assets/x": ["crate.glb"]})
	assert_eq(status["state"], Credit.MISSING)
	assert_eq(Credit.file_to_edit(MODEL, status), "res://assets/x/crate.txt", "a new <name>.txt beside it")


func test_a_credited_model_names_its_authors() -> void:
	var status := _status({"res://assets/x": ["crate.glb", "crate.txt"],
			"text:res://assets/x/crate.txt": MEMBER + "\n" + SOURCE + "\n"})
	assert_eq(status["state"], Credit.CREDITED)
	assert_eq(status["authors"], PackedStringArray(["Pierro", "Bob"]))
	assert_eq(Credit.file_to_edit(MODEL, status), "res://assets/x/crate.txt")


func test_a_set_of_files_edits_the_sets_credit() -> void:
	var texture := "res://assets/x/metal_albedo.png"
	var status := _status({"res://assets/x": ["metal_albedo.png", "metal.txt"],
			"text:res://assets/x/metal.txt": MEMBER}, texture)
	assert_eq(Credit.file_to_edit(texture, status), "res://assets/x/metal.txt", "not a second file")


func test_a_malformed_line_is_shown() -> void:
	var status := _status({"res://assets/x": ["crate.glb", "crate.txt"],
			"text:res://assets/x/crate.txt": MEMBER + "\nDiscord - Pierro - pierro#12\n"})
	assert_eq(status["state"], Credit.MALFORMED)
	assert_string_contains(status["problem"], "line 2", "says which line")


func test_a_material_or_a_licence_credits_elsewhere() -> void:
	var status := _status({"res://assets/lib/x": ["crate.glb"], "res://assets/lib": ["license.txt"]},
			"res://assets/lib/x/crate.glb")
	assert_eq(status["state"], Credit.ELSEWHERE)


func test_a_library_material_is_credited_by_its_manifests_author() -> void:
	var folder := "res://assets/_universe/_shared/materials/mat_metal_a"
	var files := {folder: ["material.json", "mat_metal_a.tres", "tex_metal_a_albedo.png"],
			"text:" + folder + "/material.json": JSON.stringify({"author": MEMBER, "license": "CC0-1.0"})}
	var material := _status(files, folder + "/mat_metal_a.tres")
	assert_eq(material["state"], Credit.ELSEWHERE, "a .tres is asked nothing, but its manifest credits it")
	assert_eq(material["authors"], PackedStringArray(["Pierro"]), "by name, from the manifest's credit line")
	assert_eq(material["problem"], "")
	var texture := _status(files, folder + "/tex_metal_a_albedo.png")
	assert_eq(texture["authors"], PackedStringArray(["Pierro"]), "its maps too")


func test_an_older_manifests_bare_name_is_shown_to_fix() -> void:
	var folder := "res://assets/_universe/_shared/materials/mat_rock_b"
	var status := _status({folder: ["material.json", "mat_rock_b.tres"],
			"text:" + folder + "/material.json": JSON.stringify({"author": "AmbientCG"})}, folder + "/mat_rock_b.tres")
	assert_eq(status["authors"], PackedStringArray(["AmbientCG"]))
	assert_ne(status["problem"], "", "not in a credit form yet")


func test_a_library_material_is_marked_by_its_manifest() -> void:
	var folder := "res://assets/_universe/_shared/materials/mat_c"
	var marks := {}
	for author: String in [MEMBER, "AmbientCG", ""]:
		var files := {folder: ["material.json", "mat_c.tres"],
				"text:" + folder + "/material.json": JSON.stringify({"author": author})}
		marks[author] = Credit.material_mark(_status(files, folder + "/mat_c.tres"))
	assert_eq(marks[MEMBER], &"ok", "a credit line: green")
	assert_eq(marks["AmbientCG"], &"fix", "a bare name: to put in a credit form")
	assert_eq(marks[""], &"missing", "no author: red")
	assert_eq(Credit.material_mark(_status({"res://assets/x": ["paint.tres"]}, "res://assets/x/paint.tres")), &"",
			"a material outside the library: no mark")


func test_a_material_outside_the_library_is_not_asked() -> void:
	assert_eq(_status({"res://assets/x": ["paint.tres"]}, "res://assets/x/paint.tres")["state"], Credit.NOT_ASKED)


func test_a_scene_or_a_mesh_is_not_asked() -> void:
	assert_eq(_status({}, "res://scenes/x/garage.tscn")["state"], Credit.NOT_ASKED)
	assert_eq(_status({}, "res://assets/x/base.mesh")["state"], Credit.NOT_ASKED)


func test_the_credit_grammar() -> void:
	assert_eq(Credit.check_line(MEMBER), "")
	assert_eq(Credit.check_line(SOURCE), "")
	assert_eq(Credit.check_line("Unknown"), "")
	assert_eq(Credit.check_line(""), "", "an empty line says nothing")
	assert_string_contains(Credit.check_line("Discord - Pierro - pierro"), "long number")
	assert_ne(Credit.check_line("Pierro made it"), "")
	assert_eq(Credit.member_line(" Pierro ", " 852633379459039302 "), MEMBER)
	assert_eq(Credit.source_line("Sketchfab", "Bob", "https://sketchfab.com/3d-models/crate", "CC BY 4.0"), SOURCE)


func test_a_line_is_read_into_its_fields_and_back() -> void:
	var member := Credit.parse_line(MEMBER)
	assert_eq(member, {"kind": Credit.MEMBER, "pseudo": "Pierro", "id": "852633379459039302"})
	var source := Credit.parse_line(SOURCE)
	assert_eq(source["site"], "Sketchfab")
	assert_eq(source["licence"], "CC BY 4.0")
	assert_eq(Credit.parse_line("Unknown"), {"kind": Credit.LOST})
	assert_eq(Credit.parse_line("Pierro made it")["kind"], Credit.OTHER, "kept as it is, to be fixed")
	assert_eq(Credit.parse_line("   "), {}, "an empty line is no author")
	for line in [MEMBER, SOURCE, "Unknown"]:
		assert_eq(Credit.line_of(Credit.parse_line(line)), line, "the same line comes back: %s" % line)


func test_no_validation_without_a_credit() -> void:
	var TurnTable: GDScript = load("res://addons/dyingstar/turntable/turntable.gd")
	var missing := {"state": Credit.MISSING}
	assert_ne(TurnTable.validation_refused(&"VALIDATED", missing), "", "Validated needs the credit")
	assert_ne(TurnTable.validation_refused(&"VALIDATED", {"state": Credit.MALFORMED, "problem": "line 1"}), "")
	assert_eq(TurnTable.validation_refused(&"TO_FIX", missing), "", "To fix is how one asks for it")
	assert_eq(TurnTable.validation_refused(&"VALIDATED", {"state": Credit.CREDITED}), "")
	assert_eq(TurnTable.validation_refused(&"VALIDATED", {"state": Credit.NOT_ASKED}), "", "a scene's are its models'")


func test_the_authors_already_credited_are_offered() -> void:
	var credits := JSON.stringify({
		"music": [{"author": "Koothka", "source": "Discord", "id": "311230863675359232", "license": "CC BY-NC-SA 4.0"}],
		"models": [
			{"author": "WarpZone", "source": "Discord", "id": "111043432687874048", "license": "CC BY-NC-SA 4.0"},
			{"author": "WarpZone again", "source": "Discord", "id": "111043432687874048"},
			{"author": "Bob", "source": "Blender Artists", "id": "", "license": "CC0"},
			{"author": "", "source": "Unknown", "id": "", "license": "unknown"},
		],
	})
	var known := Credit.known_authors(credits)
	assert_eq(known["members"], [{"pseudo": "Koothka", "id": "311230863675359232"},
			{"pseudo": "WarpZone", "id": "111043432687874048"}], "one per Discord id, sorted by name")
	assert_eq(known["sources"], [{"site": "Blender Artists", "author": "Bob", "licence": "CC0"}])
	assert_true("Blender Artists" in known["sites"], "a site already used is offered")
	assert_true("Sketchfab" in known["sites"], "beside the usual ones")
	assert_true("CC0" in known["licences"])
	assert_eq(Credit.known_authors("")["members"], [], "no list yet: nothing offered")


func test_the_file_is_written_one_author_a_line() -> void:
	assert_eq(Credit.write(WRITTEN, "  %s  \n\n%s" % [MEMBER, SOURCE]), OK)
	assert_eq(Credit.read(WRITTEN), MEMBER + "\n" + SOURCE + "\n", "trimmed, no empty line, a line feed after each")
