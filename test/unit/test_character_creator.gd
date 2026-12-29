extends GutTest
## The character creator: every category builds its lines, a slider edits the look, the changes become
## undo steps, and saving keeps the look on this machine (CharacterStore) for the next spawn to send.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_character_creator.gd -gexit

const SCENE := "res://ui/character_creator/character_creator.tscn"
const STORE := "user://test_character_creator.cfg"


const LIBRARY := "user://test_character_creator_sheets"


func before_each() -> void:
	CharacterStore.path = STORE
	CharacterStore.clear()
	CharacterLibrary.backend = CharacterLibrary.Local.new(LIBRARY)
	_clear_library()


func after_all() -> void:
	CharacterStore.clear()
	CharacterStore.path = CharacterStore.PATH
	_clear_library()
	CharacterLibrary.backend = CharacterLibrary.Local.new()


func _clear_library() -> void:
	if not DirAccess.dir_exists_absolute(LIBRARY):
		return
	for file: String in DirAccess.get_files_at(LIBRARY):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(LIBRARY.path_join(file)))


func _creator(first_enter: bool = false) -> CharacterCreator:
	var creator: CharacterCreator = (load(SCENE) as PackedScene).instantiate()
	creator.first_enter = first_enter
	add_child_autofree(creator)
	return creator


func _sliders(creator: CharacterCreator) -> Array:
	return creator._rows.find_children("*", "HSlider", true, false)


func test_every_category_has_its_lines() -> void:
	var creator: CharacterCreator = _creator()
	for tab: StringName in CharacterCreator.TABS:
		creator._open_tab(tab)
		var subs: Dictionary = CharacterCreator.SUBTABS.get(tab, {&"": ""})
		for sub: StringName in subs:
			if sub != &"":
				creator._open_subtab(sub)
			var controls: int = creator._rows.find_children("*", "Range", true, false).size() \
					+ creator._rows.find_children("*", "Button", true, false).size()
			assert_gt(controls, 0, "%s / %s has something to set" % [tab, sub])


func test_every_lip_colour_has_its_name() -> void:
	# The names are written whole in the creator (the localisation's test only sees a key a script names): they
	# must stay the look's colours, in their order.
	assert_eq(CharacterCreator.LIP_LABELS.size(), CharacterAppearance.LIP_TINTS.size(), "a label per lip colour")
	for i in mini(CharacterCreator.LIP_LABELS.size(), CharacterAppearance.LIP_NAMES.size()):
		assert_eq(CharacterCreator.LIP_LABELS[i], "%%CHAR_LIPS_" + CharacterAppearance.LIP_NAMES[i].to_upper())


func test_every_make_up_of_the_eyes_has_its_name() -> void:
	assert_eq(CharacterCreator.SHADOW_LABELS.size(), CharacterAppearance.SHADOW_TINTS.size(), "a label per shadow")
	for i in mini(CharacterCreator.SHADOW_LABELS.size(), CharacterAppearance.SHADOW_NAMES.size()):
		assert_eq(CharacterCreator.SHADOW_LABELS[i], "%%CHAR_SHADOW_" + CharacterAppearance.SHADOW_NAMES[i].to_upper())
	assert_eq(CharacterCreator.LINER_LABELS.size(), CharacterAppearance.LINER_NAMES.size(), "a label per line")
	for i in range(1, mini(CharacterCreator.LINER_LABELS.size(), CharacterAppearance.LINER_NAMES.size())):
		assert_eq(CharacterCreator.LINER_LABELS[i], "%%CHAR_LINER_" + CharacterAppearance.LINER_NAMES[i].to_upper())
	assert_eq(CharacterCreator.LASH_LABELS.size(), CharacterAppearance.choice_count("eyelashes"), "a label per style of lashes")
	assert_eq(CharacterCreator.LASH_LABELS[CharacterAppearance.slot_of("eyelashes", CharacterAppearance.MASCARA)], "%%CHAR_LASHES_MASCARA")


# A colour clicked on bare lids shows at once; on lids that wear some, it is another colour of as much.
func test_a_shadow_picked_is_worn() -> void:
	var creator: CharacterCreator = _creator()
	creator.look.eye_shadow = 0
	creator._wear_shadow(4)
	assert_eq([creator.look.shadow_colour, creator.look.eye_shadow], [4, CharacterCreator.USUAL_SHADOW])
	creator.look.eye_shadow = 6
	creator._wear_shadow(2)
	assert_eq([creator.look.shadow_colour, creator.look.eye_shadow], [2, 6])


func test_every_face_and_body_slider_is_offered() -> void:
	var creator: CharacterCreator = _creator()
	var offered: int = 0
	for tab: StringName in [&"body", &"face"]:
		creator._open_tab(tab)
		for sub: StringName in CharacterCreator.SUBTABS[tab]:
			creator._open_subtab(sub)
			offered += _sliders(creator).size()
			if sub == &"shape":
				offered -= HumanMacros.MACROS.size() + CharacterAppearance.ORIGINS  # gender, age, height, origins
			if sub == &"overall":
				offered -= FaceAxes.axes().size()  # the overall shape: each moves several sliders
	var hidden: int = 0  # FLAME's identity directions: moved by the overall shape and the random draw, not one by one
	for entry: Dictionary in CharacterAppearance.catalogue()["modifiers"]:
		hidden += 1 if entry["tab"] == "flame" else 0
	assert_eq(offered + hidden, (CharacterAppearance.catalogue()["modifiers"] as Array).size(), "the whole catalogue")


func test_a_slider_edits_the_look_and_becomes_an_undo_step() -> void:
	var creator: CharacterCreator = _creator()
	creator._open_tab(&"face")
	creator._open_subtab(&"nose")
	var before: String = creator.look.encode()
	var bar: HSlider = _sliders(creator)[0]
	bar.value = 0.6
	assert_ne(creator.look.encode(), before, "the look changed")
	creator._commit_pending()
	assert_true(creator._history.can_undo())
	creator._step_back()
	assert_eq(creator.look.encode(), before, "undone")
	creator._step_forward()
	assert_ne(creator.look.encode(), before, "redone")


func test_saving_keeps_the_look_for_the_next_spawn() -> void:
	var creator: CharacterCreator = _creator()
	assert_true(creator._save.disabled, "nothing to save yet")
	creator._randomise_all()
	assert_false(creator._save.disabled)
	creator._on_save()
	assert_true(CharacterStore.saved().equals(creator.look))
	assert_true(CharacterStore.is_pending(), "to be sent on the next spawn")
	assert_true(creator._save.disabled, "saved")
	var sheet: Dictionary = await CharacterLibrary.fetch(CharacterStore.active_id())
	assert_false(sheet.is_empty(), "kept as the player's character sheet too")
	assert_eq((CharacterSheet.read(sheet)["look"] as CharacterAppearance).encode(), creator.look.encode())
	creator._randomise_all()
	creator._on_save()
	assert_eq((await CharacterLibrary.list()).size(), 1, "saving again updates that same sheet")


func test_first_enter_saves_and_asks_to_enter() -> void:
	var creator: CharacterCreator = _creator(true)
	watch_signals(creator)
	creator._on_save()
	assert_signal_emitted(creator, "enter_requested")
	assert_not_null(CharacterStore.saved(), "the look offered is kept")


func test_random_category_keeps_the_rest() -> void:
	var creator: CharacterCreator = _creator()
	var macros: Dictionary = creator.look.macros.duplicate()
	creator._open_tab(&"eyes")
	for i in 5:
		creator._randomise_tab()
	assert_eq(creator.look.macros, macros, "the body did not change")


func test_an_overall_axis_moves_several_sliders() -> void:
	var creator: CharacterCreator = _creator()
	creator._open_tab(&"face")
	assert_eq(creator._subtab[&"face"], &"overall", "the face opens on its overall shape")
	var bars: Array = _sliders(creator)
	assert_eq(bars.size(), FaceAxes.axes().size())
	var before: Dictionary = creator.look.modifiers.duplicate()
	(bars[0] as HSlider).value = 0.6
	var moved: int = 0
	for id: int in creator.look.modifiers:
		if not is_equal_approx(float(creator.look.modifiers[id]), float(before.get(id, 0.0))):
			moved += 1
	assert_gt(moved, 2, "one axis, several sliders")


func test_the_outfit_tab_never_leaves_the_body_naked() -> void:
	# No underwear yet: the torso's suits have no "None", the shoes keep theirs.
	var creator: CharacterCreator = _creator()
	creator._open_tab(&"outfit")
	var none: String = creator.tr("%%CHAR_NONE")
	var firsts: Array = _outfit_pickers(creator).map(func(p: OptionButton) -> bool: return p.get_item_text(0) == none)
	assert_true(firsts.has(false), "a picker without None (the suits)")
	assert_true(firsts.has(true), "a picker with None (the shoes)")
	var at: int = firsts.find(false)
	for i in _outfit_pickers(creator)[at].item_count:  # every suit worn in turn: still dressed
		var picker: OptionButton = _outfit_pickers(creator)[at]  # the rows are built again after a choice
		picker.select(i)
		picker.item_selected.emit(i)
		assert_eq(CharacterAppearance.bare_zones(creator.look.garments), [], "dressed after choice %d" % i)


func _outfit_pickers(creator: CharacterCreator) -> Array:
	return creator._rows.find_children("*", "OptionButton", true, false).filter(
			func(p: OptionButton) -> bool: return not p.is_queued_for_deletion())


# Was (2026-12-29): a shaven man's beard, whose shade shows, stayed as dark or as white as it was when his hair turned grey.
func test_a_shaven_beard_turns_grey_with_the_hair() -> void:
	var creator: CharacterCreator = _creator()
	creator._open_tab(&"hair")
	var grey := func() -> HSlider:
		return (creator._row_buttons["prop:hair_grey"][0] as Button).get_parent().find_children("*", "HSlider", true, false)[0]
	creator.look.beard = 0
	(grey.call() as HSlider).value = 0.8
	assert_almost_eq(creator.look.hair_grey, 0.8, 0.01)
	assert_almost_eq(creator.look.beard_grey, creator.look.hair_grey, 1e-6)
	creator.look.beard = 1
	(grey.call() as HSlider).value = 0.2
	assert_almost_eq(creator.look.beard_grey, 0.8, 0.01, "a beard that is worn has its own slider")


func test_a_line_die_draws_that_line_only() -> void:
	var creator: CharacterCreator = _creator()
	creator._open_tab(&"face")
	creator._open_subtab(&"jaw")
	var key: String = "mod:Chin_Width"
	assert_true(creator._row_buttons.has(key), "the chin's width has its die")
	var before: CharacterAppearance = creator.look.duplicate_appearance()
	var changed: bool = false
	for i in 6:
		(creator._row_buttons[key][0] as Button).pressed.emit()
		changed = changed or not is_equal_approx(LookFields.value(creator.look, key), LookFields.value(before, key))
	assert_true(changed, "the die draws the line")
	for other: String in LookFields.menu_keys(&"face", &"jaw"):
		if other != key:
			assert_eq(LookFields.value(creator.look, other), LookFields.value(before, other), other)


func test_a_menu_lock_locks_its_lines_and_unlock_all_clears() -> void:
	var creator: CharacterCreator = _creator()
	creator._open_tab(&"skin")
	creator._menu_lock.pressed.emit()
	for key: String in LookFields.menu_keys(&"skin", &""):
		assert_true(creator._locks.get(key, false), key)
	var before: CharacterAppearance = creator.look.duplicate_appearance()
	creator._randomise_all()
	for key: String in LookFields.menu_keys(&"skin", &""):
		assert_eq(LookFields.value(creator.look, key), LookFields.value(before, key), "%s kept by all random" % key)
	assert_true((creator._row_buttons["prop:skin_tone"][0] as Button).disabled, "a locked line's die is off")
	assert_false(creator._unlock_all.disabled)
	creator._unlock_all.pressed.emit()
	assert_true(creator._locks.is_empty())
	assert_true(creator._unlock_all.disabled)
	creator._step_back()
	assert_eq(creator.look.encode(), before.encode(), "a draw is an undo step")


func test_an_expression_button_holds_a_face_not_a_look() -> void:
	var creator: CharacterCreator = _creator()
	var before: String = creator.look.encode()
	var could_undo: bool = creator._history.can_undo()
	var laugh: Button = creator._preview._expressions[&"laugh"]
	laugh.pressed.emit()
	assert_eq(creator._preview.expression(), &"laugh")
	var face: FaceLife = creator._preview._puppet.get_node("FaceLife")
	assert_eq(face.expression, &"laugh")
	for key: StringName in creator._preview._expressions:
		assert_eq((creator._preview._expressions[key] as Button).button_pressed, key == &"laugh", "%s pressed" % key)
	assert_eq(creator.look.encode(), before, "an expression is presentation: the look is the same")
	assert_eq(creator._history.can_undo(), could_undo, "and no undo step")
	assert_eq(CreatorPreview.EXPRESSION_BUTTONS.size() + CreatorPreview.LIT_FOR.size(), FaceLife.EXPRESSIONS.size(), "a button per expression")
	for key: StringName in CreatorPreview.LIT_FOR:
		assert_true(FaceLife.EXPRESSIONS.has(key), "or one that is lit for it: %s" % key)
		creator._preview.set_expression(key)
		assert_true((creator._preview._expressions[CreatorPreview.LIT_FOR[key]] as Button).button_pressed)


## The creator with its "From photos" open, nobody holding a mouse.
func _photo_window(creator: CharacterCreator) -> PhotoDialog:
	creator._from_photos()
	return creator.find_children("*", "PhotoDialog", true, false)[0]


# Was (2026-12-26): Esc in the photo window closed the creator under it, the look being made with it, A opened a second window over the
# first, and the arrows moved the creator's own lines behind it.
func test_the_photo_window_has_the_keys_while_it_is_up() -> void:
	var pointer: bool = InputDevice.pointer
	InputDevice.pointer = false
	var creator: CharacterCreator = _creator()
	creator._open_tab(&"face")
	await wait_process_frames(2)  # (its first line takes the focus at the end of the frame)
	var line: Control = _sliders(creator)[0]
	var dialog: PhotoDialog = _photo_window(creator)
	var focused: Control = get_viewport().gui_get_focus_owner()
	assert_true(focused != null and dialog.is_ancestor_of(focused), "its first button has the focus")
	assert_true(MenuFocus.modal, "the bar and the tabs leave the keys to it")
	assert_eq(line.get_focus_mode_with_override(), Control.FOCUS_NONE, "a line of the creator behind it cannot take them")
	var esc := InputEventAction.new()
	esc.action = &"ui_cancel"
	esc.pressed = true
	get_viewport().push_input(esc)
	await wait_process_frames(2)
	assert_false(is_instance_valid(dialog), "Esc closes the window")
	assert_true(is_instance_valid(creator) and creator.is_inside_tree(), "not the creator")
	assert_false(MenuFocus.modal)
	line.grab_focus()
	assert_true(line.has_focus(), "whose lines take the keys again")
	InputDevice.pointer = pointer


# Was (2026-12-27): who smiled on the photo was shown with the corners of their mouth 7 mm lower, and ten years older for it.
func test_the_character_of_a_smiling_photo_is_first_seen_smiling() -> void:
	var creator: CharacterCreator = _creator()
	var before: String = creator.look.encode()
	for expression: StringName in [&"smile_shut", &"smile", &"neutral"]:
		var look: CharacterAppearance = RandomLook.person(7 if expression == &"smile" else 8)
		_photo_window(creator).made.emit(look, expression)
		assert_eq(creator._preview.expression(), expression)
		assert_eq(creator.look.encode(), look.duplicate_appearance().encode(), "the look has no smile of its own")
	assert_ne(creator.look.encode(), before)


# Was (2026-12-27): whatever the smile of the photo, its character's bared the teeth.
func test_the_smile_of_a_photo_is_shut_or_on_the_teeth() -> void:
	assert_eq(FaceFromPhoto.expression_of({"weights": {FaceFit.SMILE: 0.66, FaceFit.SMILE_ON_TEETH: 0.05}}), &"smile_shut")
	assert_eq(FaceFromPhoto.expression_of({"weights": {FaceFit.SMILE: 0.96, FaceFit.SMILE_ON_TEETH: 1.1}}), &"smile")
	assert_eq(FaceFromPhoto.expression_of({"weights": {FaceFit.SMILE: 0.2, FaceFit.SMILE_ON_TEETH: 0.35}}), &"neutral", "lips parted")
	assert_eq(FaceFromPhoto.expression_of({"look": null, "weights": {}}), &"neutral", "no face, no smile")


# Was (2026-12-26): the creator closed, or left, while a character was being made froze the game until the step under way ended.
func test_leaving_the_photo_window_does_not_wait_for_its_work() -> void:
	if not FaceFromPhoto.available():
		fail_test("FaceFromPhoto needs the C# detector and solver (rebuild the C#)")
		return
	var creator: CharacterCreator = _creator()
	var before: String = creator.look.encode()
	var dialog: PhotoDialog = _photo_window(creator)
	dialog._take(0, (load("res://test/data/face/npc_face.png") as Texture2D).get_image())
	assert_true(dialog._who.visible, "who the photo shows is told")
	dialog._on_make()
	assert_true(dialog._make.disabled and dialog._sex.disabled and not dialog._age.editable, "nothing else to do meanwhile")
	assert_false(dialog._cancel.disabled, "but to give up")
	await wait_process_frames(2)
	dialog._cancel.pressed.emit()
	await wait_process_frames(2)
	var work: Thread = PerfTasks._lasting[-1][0]
	assert_false(is_instance_valid(dialog), "gone at once")
	assert_true(work.is_alive(), "while what it was making is not done")
	assert_eq(creator.look.encode(), before, "the look being edited is as it was")
	await wait_until(func() -> bool: return not work.is_started(), 30.0)
	assert_false(work.is_started(), "which ends by itself")
