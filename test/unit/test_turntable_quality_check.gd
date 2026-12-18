extends GutTest
## The Asset TurnTable's automatic check (addons/dyingstar/turntable/quality_check.gd, quality_rules.gd) reads an
## asset's report against the team's rules. These checks pin what it flags, that a provisional rule (no written
## standard) never counts as a fail, and that the team's settings file is read.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_quality_check.gd -gexit

const Rules := preload("res://addons/dyingstar/turntable/quality_rules.gd")
const Check := preload("res://addons/dyingstar/turntable/quality_check.gd")


## A clean report: a 1 m crate, 12 triangles, one material, no texture, origin at its base.
func _report() -> Dictionary:
	return {
		"geometry": {"size": Vector3.ONE, "triangles": 12, "odd_scales": [], "root_scale": Vector3.ONE,
				"pivot_offset": Vector3.ZERO},
		"meshes": [{"materials": ["mat_metal"]}],
		"materials": [{"name": "mat_metal"}],
		"textures": [],
		"lods": {},
	}


func _codes(issues: Array) -> Array:
	return issues.map(func(issue: Dictionary) -> String: return issue["code"])


func test_a_clean_asset_has_no_issue() -> void:
	assert_eq(Check.check(_report(), Rules.merge({})), [])
	assert_eq(Check.check({}, Rules.merge({})), [], "nothing on show, nothing to say")


func test_broken_maps_bare_surfaces_and_scales_are_flagged() -> void:
	var report := _report()
	report["textures"] = [{"name": "", "missing": true, "uses": ["mat_metal: normal"], "size": Vector2i.ZERO},
			{"name": "albedo.png", "missing": false, "uses": [], "size": Vector2i(1023, 1024)}]
	report["meshes"] = [{"materials": ["mat_metal", ""]}]
	report["geometry"]["odd_scales"] = [{"node": "Lid", "scale": Vector3(2, 2, 2)}]
	var codes := _codes(Check.check(report, Rules.merge({})))
	for code in ["missing_texture", "texture_not_multiple_of_4", "missing_material", "unapplied_scale"]:
		assert_has(codes, code)


func test_levels_of_detail_follow_the_art_guide() -> void:
	var report := _report()
	report["geometry"]["triangles"] = 4000
	assert_has(_codes(Check.check(report, Rules.merge({}))), "lods_missing", "4 000 triangles and no _LODn")
	report["lods"] = {0: 4000, 1: 3800}
	var codes := _codes(Check.check(report, Rules.merge({})))
	assert_has(codes, "lods_incomplete")
	assert_has(codes, "lod_ratio", "LOD1 keeps 95 %, the guide says ~50 %")
	assert_does_not_have(codes, "lods_missing")


func test_a_provisional_rule_never_fails_the_asset() -> void:
	var report := _report()
	report["geometry"]["triangles"] = 900000
	report["lods"] = {0: 900000, 1: 450000, 2: 180000, 3: 45000}
	var rules := Rules.merge({"triangles_high": {"severity": "error"}})
	assert_eq(rules["triangles_high"]["severity"], Rules.WARNING, "the settings file cannot make it an error")
	var issues := Check.check(report, rules)
	assert_eq(_codes(issues), ["triangles_high"])
	var counts := Check.summary(issues)
	assert_eq(counts["provisional"], 1)
	assert_eq(counts["errors"] + counts["warnings"], 0, "the verdict counts documented rules only")


func test_texture_limit_grows_with_the_asset() -> void:
	var report := _report()
	report["geometry"]["size"] = Vector3(0.5, 0.01, 0.3)
	report["textures"] = [{"name": "plate.png", "missing": false, "uses": [], "size": Vector2i(4096, 4096)}]
	assert_has(_codes(Check.check(report, Rules.merge({}))), "texture_oversized", "4K on a 50 cm plate")
	report["geometry"]["size"] = Vector3(8, 3, 3)
	assert_does_not_have(_codes(Check.check(report, Rules.merge({}))), "texture_oversized", "4K on an 8 m truck")


func test_pivot_size_credit_and_import_facts() -> void:
	var report := _report()
	report["geometry"]["pivot_offset"] = Vector3(0, 0.5, 0)
	report["geometry"]["size"] = Vector3(0.001, 0.001, 0.001)
	var facts := {"needs_credit": true, "credit": "", "generate_lods": true}
	var codes := _codes(Check.check(report, Rules.merge({}), facts))
	for code in ["pivot_off_base", "size_unusual", "credit_missing", "generate_lods_checked"]:
		assert_has(codes, code)
	facts = {"needs_credit": true, "credit": "res://assets/x/crate.txt", "generate_lods": null}
	codes = _codes(Check.check(report, Rules.merge({}), facts))
	assert_does_not_have(codes, "credit_missing")
	assert_does_not_have(codes, "generate_lods_checked")


func test_issues_are_sorted_most_serious_first_and_explained() -> void:
	var report := _report()
	report["geometry"]["triangles"] = 4000
	report["meshes"] = [{"materials": [""]}]
	var rules := Rules.merge({"missing_material": {"severity": "error"}})
	var issues := Check.check(report, rules)
	assert_eq(issues[0]["code"], "missing_material", "a documented rule can be raised to an error")
	for issue: Dictionary in issues:
		for key in ["title", "description", "explanation", "fix", "source"]:
			assert_ne(String(issue[key]), "", "%s says its %s" % [issue["code"], key])


func test_settings_file_switches_rules_off_and_retunes_them() -> void:
	var path := "user://turntable_rules_test.json"
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"rules": {"lods_missing": {"enabled": false},
			"triangles_high": {"max_triangles": 10}}}))
	file.close()
	var rules := Rules.load_rules(path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var report := _report()
	report["geometry"]["triangles"] = 4000
	var codes := _codes(Check.check(report, rules))
	assert_does_not_have(codes, "lods_missing")
	assert_has(codes, "triangles_high", "budget lowered to 10 by the file")
	var template: Variant = JSON.parse_string(Rules.template())
	assert_eq((template["rules"] as Dictionary).size(), Rules.DEFAULTS.size(), "the template lists every rule")
