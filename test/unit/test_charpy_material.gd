extends GutTest
## Charpy's materials (CharpyMaterial): every material of the shared library has physical values from its
## family, the R&D report's figures hold, and a "physical" block in a material.json is read or refused.


func _library_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	for folder in DirAccess.get_directories_at(CharpyMaterial.LIBRARY_DIR):
		if folder.begins_with("mat_") and FileAccess.file_exists("%s/%s/material.json" % [
				CharpyMaterial.LIBRARY_DIR, folder]):
			ids.append(folder)
	return ids


func test_every_family_of_the_library_has_a_preset() -> void:
	var missing := PackedStringArray()
	for id in _library_ids():
		var family := CharpyMaterial.family_of(id)
		if not CharpyMaterial.FAMILY_PRESET.has(family) and not missing.has(family):
			missing.append("%s (%s)" % [family, id])
	assert_eq(missing.size(), 0, "families with no preset in FAMILY_PRESET: %s" % ", ".join(missing))


func test_every_library_material_resolves_to_sane_values() -> void:
	var ids := _library_ids()
	assert_gt(ids.size(), 10, "the shared library is found")
	var wrong := PackedStringArray()
	for id in ids:
		var m := CharpyMaterial.for_id(id)
		if m.density_kg_m3 <= 0.0 or m.strength_mpa <= 0.0 or m.young_gpa <= 0.0 or m.fracture_mj_m3 <= 0.0 \
				or m.mohs <= 0.0 or m.fracture_mj_m3 < m.elastic_mj_m3() * 0.999:
			wrong.append(id)
	assert_eq(wrong.size(), 0, "materials with values that make no sense: %s" % ", ".join(wrong))


func test_every_physical_block_written_is_valid() -> void:
	var wrong := PackedStringArray()
	for id in _library_ids():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("%s/%s/material.json" % [
				CharpyMaterial.LIBRARY_DIR, id]))
		if parsed is Dictionary and (parsed as Dictionary).has(CharpyMaterial.BLOCK_KEY):
			var problems := CharpyMaterial.validate_block((parsed as Dictionary)[CharpyMaterial.BLOCK_KEY])
			if not problems.is_empty():
				wrong.append("%s: %s" % [id, "; ".join(problems)])
	assert_eq(wrong.size(), 0, "\n".join(wrong))


func test_every_preset_has_the_six_fields() -> void:
	for name: String in CharpyMaterial.PRESETS:
		var preset: Dictionary = CharpyMaterial.PRESETS[name]
		for field in CharpyMaterial.FIELDS:
			assert_true(preset.has(field), "%s has %s" % [name, field])
		assert_true(preset.get("source") in ["report", "reference"], "%s says where its values come from" % name)


func test_the_reports_toughness_ratios_hold() -> void:
	# Toughness over elastic energy: ~400 for mild steel, ~75 for aluminium, ~1 for glass and concrete.
	var steel := CharpyMaterial.from_block("mat_metal_x", {})
	assert_almost_eq(steel.elastic_mj_m3(), 0.15625, 1e-6, "250^2 / (2 * 200 000)")
	assert_almost_eq(steel.toughness_ratio(), 416.0, 1.0)
	var alu := CharpyMaterial.from_block("mat_metal_x", {"like": "aluminium"})
	assert_almost_eq(alu.toughness_ratio(), 71.3, 0.5)
	assert_almost_eq(CharpyMaterial.from_block("mat_glass_x", {}).toughness_ratio(), 1.0, 1e-6)
	assert_almost_eq(CharpyMaterial.from_block("mat_concrete_x", {}).toughness_ratio(), 1.0, 1e-6)


func test_brittle_and_ductile_families() -> void:
	for family in ["glass", "concrete", "rock", "mineral", "stone"]:
		assert_true(CharpyMaterial.from_block("mat_%s_x" % family, {}).brittle, "%s breaks clean" % family)
	for family in ["metal", "plastic", "rubber", "fabric", "vegetation"]:
		assert_false(CharpyMaterial.from_block("mat_%s_x" % family, {}).brittle, "%s bends" % family)


func test_what_scratches_what() -> void:
	var glass := CharpyMaterial.from_block("mat_glass_x", {})
	var steel := CharpyMaterial.from_block("mat_metal_x", {})
	var plastic := CharpyMaterial.from_block("mat_plastic_x", {})
	var corundum := CharpyMaterial.from_block("mat_mineral_x", {})
	assert_true(glass.scratches(steel), "glass (5.5) scratches steel (4-4.5)")
	assert_true(steel.scratches(plastic), "steel scratches polycarbonate (2-2.5)")
	assert_true(corundum.scratches(glass), "corundum (9) scratches everything here")
	assert_false(plastic.scratches(steel))


func test_a_block_refines_its_preset() -> void:
	var m := CharpyMaterial.from_block("mat_metal_panel", {"like": "aluminium", "mohs": 3.0})
	assert_eq(m.preset, "aluminium")
	assert_true(m.refined)
	assert_almost_eq(m.density_kg_m3, 2700.0, 1e-6, "from the preset")
	assert_almost_eq(m.mohs, 3.0, 1e-6, "from the block")
	var plain := CharpyMaterial.from_block("mat_metal_panel", {})
	assert_eq(plain.preset, "steel", "the family's preset")
	assert_false(plain.refined)


func test_a_wrong_block_is_refused() -> void:
	assert_eq(CharpyMaterial.validate_block({}).size(), 0, "no block is fine")
	assert_eq(CharpyMaterial.validate_block({"like": "glass", "density_kg_m3": 2500}).size(), 0)
	assert_eq(CharpyMaterial.validate_block({"densty_kg_m3": 2500}).size(), 1, "a typo is caught")
	assert_eq(CharpyMaterial.validate_block({"like": "kryptonite"}).size(), 1, "an unknown preset")
	assert_eq(CharpyMaterial.validate_block({"young_gpa": -3.0}).size(), 1, "a negative value")
	assert_eq(CharpyMaterial.validate_block({"brittle": "yes"}).size(), 1, "brittle is a boolean")
	assert_eq(CharpyMaterial.validate_block({"mohs": "hard"}).size(), 1, "a number is a number")


func test_family_of() -> void:
	assert_eq(CharpyMaterial.family_of("mat_metal_clamp_dark"), "metal")
	assert_eq(CharpyMaterial.family_of("mat_glass_dark_tinted"), "glass")
	assert_eq(CharpyMaterial.family_of("concrete_001"), "", "not a library id")
	assert_eq(CharpyMaterial.family_of("mat_metal"), "", "no description after the family")


func test_what_the_crash_solver_takes_is_told_beside_steel() -> void:
	assert_eq(CharpyMaterial.of_family(&"metal").beside_steel(), PackedFloat32Array([1.0, 1.0, 1.0, 1.0, 0.0]))
	var plastic := CharpyMaterial.of_family(&"plastic").beside_steel()
	assert_lt(plastic[1], 0.3, "far weaker")
	assert_gt(plastic[2], 1.0, "it springs back more")
	assert_gt(plastic[3], 2.0, "it stretches long before it tears")
	var alloy := CharpyMaterial.from_block("mat_metal_x", {"like": "aluminium"}).beside_steel()
	assert_between(alloy[3], 0.4, 0.6, "aluminium tears about twice as soon")
	var glass := CharpyMaterial.of_family(&"glass").beside_steel()
	assert_eq(glass[3], float(PackedFloat32Array([CharpyMaterial.LEAST_STRETCH])[0]), "glass hardly stretches")
	assert_eq(glass[4], 1.0, "and breaks clean")


func test_what_a_material_drawn_is_made_of() -> void:
	var drawn := StandardMaterial3D.new()
	assert_eq(CharpyMaterial.of(drawn).preset, "steel", "not a library one")
	assert_eq(CharpyMaterial.of(null).preset, "steel")
	drawn.resource_name = "mat_rubber_black"
	assert_eq(CharpyMaterial.of(drawn).preset, "rubber", "it says its id in its name")
	var dark: Material = load("%s/mat_glass_dark_tinted/mat_glass_dark_tinted.tres" % CharpyMaterial.LIBRARY_DIR)
	assert_eq(CharpyMaterial.of(dark).preset, "steel", "the opaque one is the sheet of the truck's body, only drawn like glass")


func test_what_is_hit_gives_way_as_it_is_made() -> void:
	var steel := CharpyMaterial.of_family(&"metal")
	assert_between(steel.hollow_pa(1400.0, 20.0) * 4.0, 200.0e3, 320.0e3, "the truck's own crush force (260 kN) from its steel alone")
	var concrete := CharpyMaterial.of_family(&"concrete").crush_pa()
	assert_between(concrete, 20.0e6, 60.0e6, "pressed, concrete holds ten times what it does pulled")
	assert_gt(CharpyMaterial.of_family(&"rock").crush_pa(), concrete, "rock is harder")
	assert_lt(CharpyMaterial.of_family(&"sand").crush_pa(), 1.0e6, "loose earth gives way")
	assert_lt(steel.hollow_pa(20.0, 0.22), concrete / 100.0, "so does a steel drum")
