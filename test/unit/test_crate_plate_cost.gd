extends GutTest
## What a hauling crate's plate costs the client: a depot holds hundreds of crates (650 in the
## 2026-11-29 preprod log). A blank plate shares its paper, mesh and bezel with every other one, so the
## renderer instances them; and no plate runs a _process of its own.


func _plate() -> CratePlate:
	var plate := CratePlate.new()
	add_child_autofree(plate)
	return plate


func _bezel(plate: CratePlate) -> MeshInstance3D:
	for child in plate.get_children():
		if child is MeshInstance3D:
			return child
	return null


func test_blank_plates_share_one_paper_and_one_mesh() -> void:
	var a := _plate()
	var b := _plate()
	assert_not_null(a.material_override)
	assert_eq(a.material_override, b.material_override, "one paper")
	assert_eq(a.mesh, b.mesh, "one quad")


func test_backlit_plates_share_the_backlit_paper() -> void:
	var a := _plate()
	var b := _plate()
	a.set_lit(true)
	assert_ne(a.material_override, b.material_override, "lit and unlit differ")
	assert_true((a.material_override as StandardMaterial3D).emission_enabled)
	b.set_lit(true)
	assert_eq(a.material_override, b.material_override, "both lit: one paper again")
	a.set_lit(false)
	assert_false((a.material_override as StandardMaterial3D).emission_enabled)


func test_bezels_share_their_mesh_and_metal() -> void:
	var a := _bezel(_plate())
	var b := _bezel(_plate())
	assert_not_null(a)
	assert_eq(a.mesh, b.mesh)
	assert_eq(a.material_override, b.material_override)


func test_a_plate_with_content_runs_no_process() -> void:
	var plate := _plate()
	plate.show_content({"kind": "ore", "mass_kg": 12.0})
	assert_true(plate.visible, "shown")
	assert_false(plate.is_processing(), "looked at by the one loop of every plate")


func test_plates_of_one_content_share_one_drawing() -> void:
	var content := {"kind": "ore", "mass_kg": 12.0, "mineral": "iron"}
	var a := _plate()
	var b := _plate()
	a.show_content(content)
	b.show_content(content.duplicate())
	a._render()
	b._render()
	assert_eq(a._drawing_key, b._drawing_key, "one drawing for one content")
	var drawing: CratePlate.Drawing = CratePlate._drawings[a._drawing_key]
	assert_eq(drawing.users, 2)
	var other := _plate()
	other.show_content({"kind": "ingot", "mass_kg": 40.0, "mineral": "gold"})
	other._render()
	assert_ne(other._drawing_key, a._drawing_key, "another content, another drawing")
	a._forget()
	assert_eq(drawing.users, 1, "still worn by the other plate")
	b._forget()
	assert_false(CratePlate._drawings.values().has(drawing), "worn by none: gone, its viewport with it")
	other._forget()


func test_a_drawn_plate_falls_asleep_on_blank_paper() -> void:
	var a := _plate()
	a.show_content({"kind": "ore", "mass_kg": 3.0})
	a._render()
	var drawing: CratePlate.Drawing = CratePlate._drawings[a._drawing_key]
	assert_eq(CratePlate.paper_pair(drawing.day).size(), 2, "its batch draws the blank paper")
	a._forget()
