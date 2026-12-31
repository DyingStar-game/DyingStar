extends GutTest
## Which corporation the chat and the command radio are those of (ActiveCorporation), and its choice in the DataPad.

const OURS: Array = [{"id": "a", "name": "Alpha"}, {"id": "b", "name": "Beta"}]

var _before: Variant


func before_each() -> void:
	_before = SettingsManager.config.get_value(ActiveCorporation.SECTION, ActiveCorporation.KEY, null)
	SettingsManager.config.set_value(ActiveCorporation.SECTION, ActiveCorporation.KEY, "")


func after_each() -> void:
	SettingsManager.config.set_value(ActiveCorporation.SECTION, ActiveCorporation.KEY, _before)
	SettingsManager.save_settings()


func test_the_first_until_one_is_chosen() -> void:
	assert_eq(ActiveCorporation.pick(OURS), "a")
	watch_signals(PlayerServices)
	ActiveCorporation.choose("b")
	assert_eq(ActiveCorporation.pick(OURS), "b")
	assert_signal_emitted_with_parameters(PlayerServices, "changed", ["corporations"])


func test_choosing_the_same_again_disturbs_nobody() -> void:
	ActiveCorporation.choose("b")
	watch_signals(PlayerServices)
	ActiveCorporation.choose("b")
	assert_signal_not_emitted(PlayerServices, "changed")


func test_one_we_have_left_is_not_the_active_one() -> void:
	ActiveCorporation.choose("gone")
	assert_eq(ActiveCorporation.pick(OURS), "a")
	assert_eq(ActiveCorporation.pick([]), "")


func test_the_datapad_asks_only_who_has_several() -> void:
	var panel: Control = (load("res://ui/services/corporations_panel.gd") as GDScript).new()
	add_child_autofree(panel)
	panel._fill_active([OURS[0]])
	assert_false(panel._active_box.visible)
	ActiveCorporation.choose("b")
	panel._fill_active(OURS)
	assert_true(panel._active_box.visible)
	assert_eq(panel._enum_value(panel._active_pick), "b")
	panel._active_pick.select(0)
	panel._active_pick.item_selected.emit(0)
	assert_eq(ActiveCorporation.chosen(), "a")
