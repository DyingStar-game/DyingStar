extends GutTest
## Where every asset stands in the reviews (addons/dyingstar/turntable/review_statuses.gd), read from the service's
## public list for the asset library and the TurnTable's list to mark the Validated assets; and the credit mark
## the library draws beside it (asset_library_panel.gd's credit_state).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_review_statuses.gd -gexit

const Statuses := preload("res://addons/dyingstar/turntable/review_statuses.gd")
const Store := preload("res://addons/dyingstar/turntable/review_store.gd")
const LibraryPanel := preload("res://addons/dyingstar/asset_library/asset_library_panel.gd")


func test_the_statuses_of_the_list() -> void:
	var found := Statuses.statuses_of({"enabled": true, "reviews": [
		{"asset": "res://assets/x/crate.glb", "status": "VALIDATED", "url": "https://discord.com/x"},
		{"asset": "res://assets/x/bed.glb", "status": "TO_FIX"},
		{"asset": "res://assets/x/lamp.glb", "status": ""},
		{"asset": "res://assets/x/chair.glb", "status": null},
		{"status": "VALIDATED"},
		"not a review",
	]})
	assert_eq(found, {"res://assets/x/crate.glb": Store.VALIDATED, "res://assets/x/bed.glb": Store.TO_FIX},
			"an asset with no decision, or a malformed review, has no status")


func test_an_unreadable_answer_holds_none() -> void:
	assert_eq(Statuses.statuses_of(null), {})
	assert_eq(Statuses.statuses_of([1, 2]), {})
	assert_eq(Statuses.statuses_of({"enabled": false}), {}, "the service keeps no reviews")


func test_never_read_means_nothing_validated() -> void:
	assert_eq(Statuses.status_of("res://assets/never/listed.glb"), &"")
	assert_false(Statuses.is_validated("res://assets/never/listed.glb"))


func test_the_credit_mark() -> void:
	assert_eq(LibraryPanel.credit_state({"needs_credit": true, "credit": "Discord - x - 1"}), &"ok")
	assert_eq(LibraryPanel.credit_state({"needs_credit": true, "credit": ""}), &"missing")
	assert_eq(LibraryPanel.credit_state({"needs_credit": false, "material_credit": &"fix"}), &"fix", "a library material")
	assert_eq(LibraryPanel.credit_state({"needs_credit": false}), &"", "a scene needs no credit: no mark")


func test_the_credit_plate_has_rounded_corners() -> void:
	var plate := Image.create(20, 20, false, Image.FORMAT_RGBA8)
	plate.fill(Color.GREEN)
	LibraryPanel._round_corners(plate, 6.0)
	for corner: Vector2i in [Vector2i(0, 0), Vector2i(19, 0), Vector2i(0, 19), Vector2i(19, 19)]:
		assert_eq(plate.get_pixelv(corner).a, 0.0, "corner %s cleared" % corner)
	assert_eq(plate.get_pixel(10, 0), Color.GREEN, "an edge's middle kept")
	assert_eq(plate.get_pixel(6, 6), Color.GREEN, "inside kept")


func test_the_credit_letter_comes_from_a_font() -> void:
	var letter := LibraryPanel.letter_image("C", ThemeDB.fallback_font, 40)
	assert_not_null(letter, "the font's picture of a C")
	if letter == null:
		return
	assert_between(letter.get_height(), 20, 44, "about the size asked")
	assert_true(letter.get_used_rect().has_area(), "something is drawn")
