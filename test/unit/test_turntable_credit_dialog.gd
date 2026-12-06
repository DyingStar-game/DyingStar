extends GutTest
## The credit window of the TurnTable and the asset library (addons/dyingstar/turntable/credit_dialog.gd) offers
## the authors already credited (assets/credits.json) under the field being typed in: the arrows move in them,
## Enter takes one and fills the row, typing goes on meanwhile.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_credit_dialog.gd -gexit

const CreditDialog := preload("res://addons/dyingstar/turntable/credit_dialog.gd")
const Credit := preload("res://addons/dyingstar/turntable/asset_credit.gd")

const FILE := "user://turntable_credit_dialog_test.txt"


func after_each() -> void:
	DirAccess.remove_absolute(FILE)


func _dialog() -> CreditDialog:
	var dialog: CreditDialog = add_child_autofree(CreditDialog.new())
	dialog.edit("res://assets/x/crate.glb", FILE)
	return dialog


func _field(dialog: CreditDialog, name: String) -> LineEdit:
	return dialog.find_child(name, true, false) as LineEdit


func _type(edit: LineEdit, text: String) -> void:
	edit.text = text
	edit.text_changed.emit(text)


func _key(edit: LineEdit, keycode: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	edit.gui_input.emit(event)


func _known_member() -> Dictionary:
	var members: Array = Credit.known_authors(FileAccess.get_file_as_string(Credit.CREDITS_LIST))["members"]
	return members[0] if not members.is_empty() else {}


func test_typing_part_of_a_known_pseudo_offers_it() -> void:
	var member := _known_member()
	if member.is_empty():
		pass_test("no member credited in assets/credits.json to offer")
		return
	var dialog := _dialog()
	var pseudo := _field(dialog, "pseudo")
	_type(pseudo, String(member["pseudo"]).left(3))
	var suggestions: ItemList = dialog.get("_suggestions")
	assert_true(suggestions.visible, "the members whose name holds what is typed show under the field")
	var shown := range(suggestions.item_count).map(func(i: int) -> Dictionary: return suggestions.get_item_metadata(i))
	var at := shown.find(member)
	assert_gt(at, -1, "%s is among them" % member["pseudo"])
	for i in at:
		_key(pseudo, KEY_DOWN)
	_key(pseudo, KEY_ENTER)
	assert_false(suggestions.visible, "taken: the list closes")
	assert_eq(pseudo.text, member["pseudo"])
	assert_eq(_field(dialog, "id").text, member["id"], "and the id is filled")


func test_nothing_matching_offers_nothing() -> void:
	var dialog := _dialog()
	_type(_field(dialog, "pseudo"), "zzzz-nobody-zzzz")
	assert_false((dialog.get("_suggestions") as ItemList).visible)


func test_escape_closes_the_suggestions_and_keeps_the_text() -> void:
	var dialog := _dialog()
	var pseudo := _field(dialog, "pseudo")
	_type(pseudo, "a")
	_key(pseudo, KEY_ESCAPE)
	assert_false((dialog.get("_suggestions") as ItemList).visible)
	assert_eq(pseudo.text, "a")
