class_name CharacterCreator
extends CanvasLayer

## The character creator, over the main menu: the categories and their sliders on the left, the figure
## on the right (CreatorPreview), undo / redo, random, presets, from photos (PhotoDialog), and save.
##
## It edits a CharacterAppearance and keeps it on this machine (CharacterStore.save_edit): the next spawn
## sends it to the server, which validates it, replicates it and has it persisted (set_appearance). It
## opens from the menu bar ("Character"), and on its own at the first "Enter universe" of a player who
## has no look kept here yet (first_enter): its main button then saves and enters.
##
## Built in code from the slider catalogue (CharacterAppearance.catalogue): a slider added to the bank
## appears here with its translated name, nothing to lay out by hand.
##
## Every line has a die (draws that line alone again) and a lock; a menu locks whole from its first line. The
## random draws ("Random": the open menu, "All random") and "Vary" (small moves in the open menu) leave the locked
## lines as they are, and keep the character's sex and origin unless they draw them (LookFields). The locks last as
## long as the creator is open; "Unlock all" clears them. Keys: ui_creator_dice and ui_creator_lock on the focused line.

## The player asked to enter the universe with this look (first_enter only; already saved).
signal enter_requested

const _SOUNDS: PackedScene = preload("res://ui/InstallSounds.tscn")
const _ICON_DICE: Texture2D = preload("res://ui/character_creator/icons/dice-solid-full.svg")
const _ICON_LOCKED: Texture2D = preload("res://ui/character_creator/icons/lock-solid-full.svg")
const _ICON_OPEN: Texture2D = preload("res://ui/character_creator/icons/lock-open-solid-full.svg")
## A line's die and lock buttons (px, before the interface scale); an open lock's tint (a closed one: ACTIVE_COLOR).
const _ROW_TOOL_PX: float = 26.0
const _OPEN_LOCK_TINT := Color(1.0, 1.0, 1.0, 0.45)
## Categories: key -> caption. Body and face hold sub-tabs (the catalogue's `tab` of each slider).
const TABS: Dictionary = {
	&"body": "%%CHAR_TAB_BODY", &"face": "%%CHAR_TAB_FACE", &"skin": "%%CHAR_TAB_SKIN",
	&"hair": "%%CHAR_TAB_HAIR", &"eyes": "%%CHAR_TAB_EYES", &"outfit": "%%CHAR_TAB_OUTFIT",
}
const SUBTABS: Dictionary = {
	&"body": {&"shape": "%%CHAR_SUB_SHAPE", &"torso": "%%CHAR_SUB_TORSO", &"hips": "%%CHAR_SUB_HIPS",
			&"arms": "%%CHAR_SUB_ARMS", &"legs": "%%CHAR_SUB_LEGS"},
	&"face": {&"overall": "%%CHAR_SUB_OVERALL", &"head": "%%CHAR_SUB_HEAD", &"eyes": "%%CHAR_SUB_EYES", &"nose": "%%CHAR_SUB_NOSE",
			&"mouth": "%%CHAR_SUB_MOUTH", &"jaw": "%%CHAR_SUB_JAW", &"ears": "%%CHAR_SUB_EARS"},
}
## Where the preview camera goes for each category.
## The label of each skin detail's slider (CharacterAppearance.SKIN_DETAILS and SKIN_FLAWS).
const SKIN_DETAIL_LABELS: Dictionary = {&"freckles": "%%CHAR_SKIN_FRECKLES", &"moles": "%%CHAR_SKIN_MOLES",
	&"wrinkles": "%%CHAR_SKIN_WRINKLES", &"redness": "%%CHAR_SKIN_REDNESS", &"eye_bags": "%%CHAR_SKIN_EYE_BAGS",
	&"unevenness": "%%CHAR_SKIN_UNEVENNESS", &"blemishes": "%%CHAR_SKIN_BLEMISHES", &"vessels": "%%CHAR_SKIN_VESSELS",
	&"scars": "%%CHAR_SKIN_SCARS", &"pores": "%%CHAR_SKIN_PORES"}
## Layouts of a skin's marks the creator offers: what its shader tells apart.
const SKIN_LAYOUTS: int = HumanAppearance.MARK_LAYOUTS
## The head of hair's settings shown as sliders, 0..1 (HairCut fields), after its length.
const HAIR_SLIDERS: Array = [["sides", "%%CHAR_HAIR_SIDES"], ["volume", "%%CHAR_HAIR_VOLUME"], ["curl", "%%CHAR_HAIR_CURL"],
	["density", "%%CHAR_HAIR_DENSITY"], ["fringe", "%%CHAR_HAIR_FRINGE"], ["recession", "%%CHAR_HAIR_RECESSION"],
	["crown_bald", "%%CHAR_HAIR_CROWN_BALD"], ["low_line", "%%CHAR_HAIR_LOW_LINE"],
	["flyaways", "%%CHAR_HAIR_FLYAWAYS"]]
## Labels of HairCut.Part and HairCut.Tie, in their order.
const HAIR_PARTS: Array = ["%%CHAR_HAIR_PART_CROWN", "%%CHAR_HAIR_PART_CENTRE", "%%CHAR_HAIR_PART_LEFT", "%%CHAR_HAIR_PART_RIGHT",
	"%%CHAR_HAIR_PART_BACK", "%%CHAR_HAIR_PART_CREST", "%%CHAR_HAIR_PART_UP"]
const HAIR_TIES: Array = ["%%CHAR_HAIR_TIE_LOOSE", "%%CHAR_HAIR_TIE_PONYTAIL", "%%CHAR_HAIR_TIE_BUN", "%%CHAR_HAIR_TIE_TOP_BUN"]
## The label of each hair style (catalogue id; HairCut.PRESETS) a head of hair may start from.
const HAIR_PRESET_LABELS: Dictionary = {"none": "%%CHAR_NONE", "buzz": "%%CHAR_HAIR_PRESET_BUZZ",
	"short_crop": "%%CHAR_HAIR_PRESET_SHORT_CROP", "side_part": "%%CHAR_HAIR_PRESET_SIDE_PART",
	"swept_back": "%%CHAR_HAIR_PRESET_SWEPT_BACK", "bob": "%%CHAR_HAIR_PRESET_BOB", "medium_wavy": "%%CHAR_HAIR_PRESET_MEDIUM_WAVY",
	"long_straight": "%%CHAR_HAIR_PRESET_LONG_STRAIGHT", "ponytail": "%%CHAR_HAIR_PRESET_PONYTAIL", "bun": "%%CHAR_HAIR_PRESET_BUN",
	"curly": "%%CHAR_HAIR_PRESET_CURLY", "afro": "%%CHAR_HAIR_PRESET_AFRO", "crest": "%%CHAR_HAIR_PRESET_CREST",
	"pixie": "%%CHAR_HAIR_PRESET_PIXIE", "undercut": "%%CHAR_HAIR_PRESET_UNDERCUT", "quiff": "%%CHAR_HAIR_PRESET_QUIFF",
	"mohawk": "%%CHAR_HAIR_PRESET_MOHAWK", "short_coils": "%%CHAR_HAIR_PRESET_SHORT_COILS",
	"shoulder_length": "%%CHAR_HAIR_PRESET_SHOULDER_LENGTH", "long_fringe": "%%CHAR_HAIR_PRESET_LONG_FRINGE",
	"long_swept_back": "%%CHAR_HAIR_PRESET_LONG_SWEPT_BACK", "long_wavy": "%%CHAR_HAIR_PRESET_LONG_WAVY",
	"long_curly": "%%CHAR_HAIR_PRESET_LONG_CURLY", "top_bun": "%%CHAR_HAIR_PRESET_TOP_BUN",
	"messy_bun": "%%CHAR_HAIR_PRESET_MESSY_BUN"}
## The beard's settings shown as sliders, 0..1 (BeardCut fields), after its length; its shapes' labels.
const BEARD_SLIDERS: Array = [["moustache", "%%CHAR_BEARD_MOUSTACHE_ZONE"], ["chin", "%%CHAR_BEARD_CHIN"],
	["cheeks", "%%CHAR_BEARD_CHEEKS"], ["neck", "%%CHAR_BEARD_NECK"], ["connect", "%%CHAR_BEARD_CONNECT"],
	["density", "%%CHAR_BEARD_DENSITY"]]
const BEARD_SHAPES: Array = ["%%CHAR_BEARD_SHAPE_ROUNDED", "%%CHAR_BEARD_SHAPE_SQUARE", "%%CHAR_BEARD_SHAPE_POINTED"]
## The beard picker's label of each catalogue beard id.
const BEARD_LABELS: Dictionary = {"none": "%%CHAR_NONE", "full": "%%CHAR_BEARD_FULL", "moustache": "%%CHAR_BEARD_MOUSTACHE",
	"goatee": "%%CHAR_BEARD_GOATEE", "stubble": "%%CHAR_BEARD_STUBBLE"}
const FRAMING: Dictionary = {&"face": &"face", &"skin": &"face", &"hair": &"hair", &"eyes": &"face"}
## The swatch shown for each eye colour (human_catalogue.json eye_colours), and its name.
const EYE_SWATCHES: Dictionary = {
	"brown": [Color(0.33, 0.2, 0.1), "%%CHAR_EYE_BROWN"], "brownlight": [Color(0.55, 0.38, 0.2), "%%CHAR_EYE_LIGHTBROWN"],
	"green": [Color(0.35, 0.5, 0.25), "%%CHAR_EYE_GREEN"], "bluegreen": [Color(0.3, 0.5, 0.5), "%%CHAR_EYE_BLUEGREEN"],
	"blue": [Color(0.3, 0.45, 0.7), "%%CHAR_EYE_BLUE"], "lightblue": [Color(0.5, 0.65, 0.85), "%%CHAR_EYE_LIGHTBLUE"],
	"deepblue": [Color(0.15, 0.25, 0.55), "%%CHAR_EYE_DEEPBLUE"], "grey": [Color(0.55, 0.58, 0.6), "%%CHAR_EYE_GREY"],
	"ice": [Color(0.75, 0.85, 0.92), "%%CHAR_EYE_ICE"], "browndark": [Color(0.16, 0.09, 0.05), "%%CHAR_EYE_DARKBROWN"],
	"amber": [Color(0.7, 0.42, 0.12), "%%CHAR_EYE_AMBER"], "hazel": [Color(0.5, 0.45, 0.24), "%%CHAR_EYE_HAZEL"],
}
## The swatch of bare lips, among the colours they may wear (CharacterAppearance.LIP_TINTS).
const LIPS_BARE_SWATCH := Color(0.78, 0.6, 0.56)
## The names of the lips' colours, in CharacterAppearance.LIP_TINTS' order. Written whole: the localisation's test reads
## the keys a script names, and one put together from LIP_NAMES is a key it cannot see.
const LIP_LABELS: Array[String] = ["%%CHAR_LIPS_ROSEWOOD", "%%CHAR_LIPS_NUDE", "%%CHAR_LIPS_PEACH", "%%CHAR_LIPS_CORAL",
	"%%CHAR_LIPS_PINK", "%%CHAR_LIPS_ROSE", "%%CHAR_LIPS_MAUVE", "%%CHAR_LIPS_RED", "%%CHAR_LIPS_DEEP_RED", "%%CHAR_LIPS_WINE",
	"%%CHAR_LIPS_PLUM", "%%CHAR_LIPS_BROWN", "%%CHAR_LIPS_FUCHSIA", "%%CHAR_LIPS_ORANGE_RED", "%%CHAR_LIPS_DARK"]
## The same of the eye shadows' colours (CharacterAppearance.SHADOW_TINTS), and of the lines along the lashes (LINER_NAMES).
const SHADOW_LABELS: Array[String] = ["%%CHAR_SHADOW_TAUPE", "%%CHAR_SHADOW_BROWN", "%%CHAR_SHADOW_CHARCOAL", "%%CHAR_SHADOW_PLUM",
	"%%CHAR_SHADOW_COPPER", "%%CHAR_SHADOW_ROSE", "%%CHAR_SHADOW_BLUE", "%%CHAR_SHADOW_GREEN"]
const LINER_LABELS: Array[String] = ["%%CHAR_NONE", "%%CHAR_LINER_THIN", "%%CHAR_LINER_FULL", "%%CHAR_LINER_WINGED"]
const UNDER_LABELS: Array[String] = ["%%CHAR_NONE", "%%CHAR_LINER_THIN", "%%CHAR_LINER_FULL"]
## The catalogue's eyelashes, in its order.
const LASH_LABELS: Array[String] = ["%%CHAR_LASHES_BARE", "%%CHAR_LASHES_MASCARA"]
## How much shadow a click on its colour puts on bare lids, of CharacterAppearance.EYE_SHADOW_MOST.
const USUAL_SHADOW: int = 3
## The outfit tab: one group per GDD zone (the first zone of a garment's code), in this order.
const GARMENT_ZONES: Array = [["1", "%%CHAR_GARMENT_HEAD"], ["3", "%%CHAR_GARMENT_TORSO"], ["4", "%%CHAR_GARMENT_ARMS"],
	["5", "%%CHAR_GARMENT_HANDS"], ["8", "%%CHAR_GARMENT_LEGS"], ["9", "%%CHAR_GARMENT_FEET"], ["0", "%%CHAR_GARMENT_BODY"]]
## ... and one picker per layer a character is created in (GDD layers 0..3: underwear to coat; armour is
## equipment, worn in game).
const GARMENT_LAYERS: Array = ["%%CHAR_GARMENT_LAYER_0", "%%CHAR_GARMENT_LAYER_1", "%%CHAR_GARMENT_LAYER_2",
	"%%CHAR_GARMENT_LAYER_3"]
## Seconds a look must stay unchanged to become an undo step (a slider drag is one step, not fifty).
const STEP_SETTLE_S: float = 0.4
## Width of the column of categories and sliders (px, before the interface scale).
const PANEL_WIDTH_PX: float = 560.0
const _MARGIN_PX: float = 32.0
const _TAB_FONT_SIZE: int = 17

## Set before adding: opened by "Enter universe" for a player without a look yet.
var first_enter: bool = false
## The look being edited.
var look: CharacterAppearance
var _saved: CharacterAppearance
var _history := AppearanceHistory.new()
var _tab: StringName = &"body"
var _subtab: Dictionary = {&"body": &"shape", &"face": &"overall"}
var _factory := SettingsRowFactory.new(SettingsStyle.FONT_SIZE, 14, 230.0, true)
var _tabs: TabStrip
var _subtabs: TabStrip
var _rows: VBoxContainer
var _scroll: ScrollContainer
var _preview: CreatorPreview
var _undo: Button
var _redo: Button
var _save: Button
var _presets: OptionButton
var _settle: Timer
## The fields the random draws and "Vary" keep as they are (LookFields keys), for as long as the creator is open.
var _locks: Dictionary = {}
var _unlock_all: Button
## The lines on show: LookFields key -> [die, lock]; and the open menu's own lock.
var _row_buttons: Dictionary = {}
var _menu_lock: Button


## The look the creator starts from: the one kept here, else the one the server would give this player
## until they make theirs (CharacterAppearance.from_uuid of their account), else the default.
static func starting_look() -> CharacterAppearance:
	var kept: CharacterAppearance = CharacterStore.saved()
	if kept != null:
		return kept
	var account: String = PlayerServices.token_subject()
	return CharacterAppearance.from_uuid(account) if account != "" else CharacterAppearance.preset("default_male")


func _ready() -> void:
	look = starting_look()
	_saved = look.duplicate_appearance()
	_history.reset(look.encode())
	_settle = Timer.new()
	_settle.one_shot = true
	_settle.wait_time = STEP_SETTLE_S
	_settle.timeout.connect(_commit_step)
	add_child(_settle)
	_build_layout()
	_preview.set_appearance(look)
	_open_tab(_tab)
	_refresh_buttons()


# --- layout ----------------------------------------------------------------------------------------------

func _build_layout() -> void:
	var root := MarginContainer.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_theme_constant_override("margin_top", int(TopBar.HEIGHT_PX + 16.0))
	for side in ["margin_left", "margin_right", "margin_bottom"]:
		root.add_theme_constant_override(side, int(_MARGIN_PX))
	add_child(root)
	SafeArea.keep(root)
	var split := HBoxContainer.new()
	split.mouse_filter = Control.MOUSE_FILTER_IGNORE
	split.add_theme_constant_override("separation", 24)
	root.add_child(split)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(PANEL_WIDTH_PX, 0.0)
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.0, 0.0, 0.0, 0.9)
	box.set_corner_radius_all(6)
	box.set_content_margin_all(16)
	panel.add_theme_stylebox_override("panel", box)
	panel.theme = load("res://ui/settings_page/settings_theme.tres") as Theme
	split.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	panel.add_child(column)

	_tabs = TabStrip.new(_TAB_FONT_SIZE, 22)
	_tabs.alignment = BoxContainer.ALIGNMENT_BEGIN
	for key: StringName in TABS:
		_tabs.add_entry(key, TABS[key])
	_tabs.selected.connect(_open_tab)
	_tabs.pad_navigation(&"ui_page_previous", &"ui_page_next")
	column.add_child(_tabs)
	_subtabs = TabStrip.new(_TAB_FONT_SIZE - 3, 16)
	_subtabs.alignment = BoxContainer.ALIGNMENT_BEGIN
	_subtabs.selected.connect(_open_subtab)
	_subtabs.pad_navigation(&"ui_subpage_previous", &"ui_subpage_next")
	column.add_child(_subtabs)
	column.add_child(HSeparator.new())

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(_scroll)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_rows)
	MenuFocus.follow(_rows)
	column.add_child(HSeparator.new())

	var tools := HFlowContainer.new()  # wraps when the translated captions do not fit one line
	tools.name = "Tools"
	column.add_child(tools)
	_tool_button(tools, "%%CHAR_RANDOM_TAB", _randomise_tab)
	_tool_button(tools, "%%CHAR_RANDOM_ALL", _randomise_all)
	_tool_button(tools, "%%CHAR_VARY", _vary)
	_tool_button(tools, "%%CHAR_RESET", _reset)
	_undo = _tool_button(tools, "%%CHAR_UNDO", _step_back)
	_redo = _tool_button(tools, "%%CHAR_REDO", _step_forward)
	_unlock_all = _tool_button(tools, "%%CHAR_UNLOCK_ALL", _unlock_everything)
	var actions := HBoxContainer.new()
	actions.name = "Actions"
	column.add_child(actions)
	_presets = OptionButton.new()
	_presets.add_theme_font_override("font", SettingsRowFactory.FONT)
	_presets.add_item(tr("%%CHAR_PRESET"))
	_presets.add_item(tr("%%CHAR_PRESET_MALE"))
	_presets.add_item(tr("%%CHAR_PRESET_FEMALE"))
	_presets.item_selected.connect(_pick_preset)
	actions.add_child(_presets)
	_tool_button(actions, "%%CHAR_FROM_PHOTOS", _from_photos)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_child(gap)
	_save = Button.new()
	_save.text = "%%CHAR_ENTER_WITH" if first_enter else "%%CHAR_SAVE"
	_save.add_theme_font_override("font", SettingsRowFactory.FONT)
	_save.add_theme_color_override("font_color", SettingsStyle.ACTIVE_COLOR)
	_save.pressed.connect(_on_save)
	actions.add_child(_save)
	var sounds: Node = _SOUNDS.instantiate()
	sounds.root_path = NodePath("../Root")  # it wants one; the buttons are in the two rows below
	add_child(sounds)
	sounds.install_sounds(tools)
	sounds.install_sounds(actions)

	_preview = CreatorPreview.new()
	_preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(_preview)


func _tool_button(parent: Container, text_key: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text_key
	button.add_theme_font_override("font", SettingsRowFactory.FONT)
	button.pressed.connect(action)
	parent.add_child(button)
	return button


# --- tabs ------------------------------------------------------------------------------------------------

func _open_tab(key: StringName) -> void:
	_tab = key
	_tabs.set_active(key)
	_subtabs = _rebuild_subtabs(key)
	_preview.focus(FRAMING.get(key, &"body"))
	_build_rows()


func _rebuild_subtabs(key: StringName) -> TabStrip:
	var parent: Node = _subtabs.get_parent()
	var at: int = _subtabs.get_index()
	_subtabs.queue_free()
	var strip := TabStrip.new(_TAB_FONT_SIZE - 3, 16)
	strip.alignment = BoxContainer.ALIGNMENT_BEGIN
	var subs: Dictionary = SUBTABS.get(key, {})
	for sub: StringName in subs:
		strip.add_entry(sub, subs[sub])
	strip.selected.connect(_open_subtab)
	strip.pad_navigation(&"ui_subpage_previous", &"ui_subpage_next")
	strip.visible = not subs.is_empty()
	parent.add_child(strip)
	parent.move_child(strip, at)
	if not subs.is_empty():
		strip.set_active(_subtab[key])
	return strip


func _open_subtab(sub: StringName) -> void:
	_subtab[_tab] = sub
	_subtabs.set_active(sub)
	_build_rows()


# --- rows ------------------------------------------------------------------------------------------------

func _build_rows(keep_place: bool = false) -> void:
	var scrolled: int = _scroll.scroll_vertical
	var focused: String = _focused_key()
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	_row_buttons.clear()
	_menu_lock_row()
	match _tab:
		&"body":
			if _subtab[&"body"] == &"shape":
				_shape_rows()
			else:
				_modifier_rows(_subtab[&"body"])
		&"face":
			if _subtab[&"face"] == &"overall":
				_axis_rows()
			else:
				_modifier_rows(_subtab[&"face"])
		&"skin":
			_skin_rows()
		&"hair":
			_hair_rows()
		&"eyes":
			_eye_rows()
		&"outfit":
			_garment_rows()
	SettingsRow.wrap_rows(_rows)
	_paint_locks()
	if keep_place:  # a draw in the same menu: the same place, the same line in focus
		_scroll.set_deferred("scroll_vertical", scrolled)
		if not InputDevice.pointer and _row_buttons.has(focused):
			(_row_buttons[focused][0] as Button).grab_focus.call_deferred()
		return
	_scroll.scroll_vertical = 0
	if not InputDevice.pointer:
		MenuFocus.take.call_deferred(_rows)


## The sex, the age and the origins carry the face with them: what sets it apart stays, the mean it is set around moves
## (FacePopulation; nothing for a face that is not one of its own).
func _shape_rows() -> void:
	var apart: PackedFloat32Array = FacePopulation.own(look)
	var with_face := func(change: Callable) -> Callable:
		return func(v: float) -> void:
			change.call(v)
			FacePopulation.wear(look, apart)
	_rows.add_child(_factory.header("%%CHAR_SUB_SHAPE"))
	_macro_row("%%CHAR_GENDER", "gender", with_face)
	_slider_row("%%CHAR_AGE", HumanMacros.MIN_YEARS, HumanMacros.MAX_YEARS, 1.0, roundf(look.years()),
			func(v: float) -> String: return "%d" % int(v),
			with_face.call(func(v: float) -> void: look.macros["age"] = HumanMacros.age_of(v)), "macro:age")
	_macro_row("%%CHAR_HEIGHT", "height")
	_modifier_rows(&"shape")
	_rows.add_child(_factory.header("%%CHAR_ORIGIN"))
	var origins: Array = CharacterAppearance.catalogue().get("origin_labels", [])
	for i in mini(origins.size(), CharacterAppearance.ORIGINS):
		_slider_row(String(origins[i]), 0.0, 1.0, 1.0 / 255.0, look.origins[i], _percent,
				with_face.call(func(v: float) -> void: look.origins[i] = v), "origin:%d" % i)


## [param wrap] makes of a slider's change what else it brings (none: the change alone).
func _macro_row(label_key: String, macro: String, wrap := Callable()) -> void:
	var change := func(v: float) -> void: look.macros[macro] = v
	_slider_row(label_key, 0.0, 1.0, 1.0 / 255.0, look.macros[macro], _percent,
			wrap.call(change) if wrap.is_valid() else change, "macro:" + macro)


## The face or body sliders of one catalogue tab (head, nose, torso...), in catalogue order. A face slider stops where
## the face would stop looking human (CreatorLimits.max_move: how much the face's other sliders already push); a
## capped body slider (Emaciated) at its cap.
func _modifier_rows(tab: StringName) -> void:
	var sliders: Array = CharacterAppearance.catalogue()["modifiers"]
	for id in sliders.size():
		var entry: Dictionary = sliders[id]
		if StringName(entry["tab"]) != tab:
			continue
		var lowest: float = 0.0 if entry["unipolar"] else -1.0
		_slider_row(entry["label"], lowest, 1.0, 1.0 / 127.0, float(look.modifiers.get(id, 0.0)), _percent,
				func(v: float) -> float:
					var allowed: float = CreatorLimits.max_move(look, id, v)
					if absf(allowed) < 0.5 / 127.0:
						look.modifiers.erase(id)
					else:
						look.modifiers[id] = allowed
					return allowed, "mod:" + String(entry["key"]))


## The overall shape (FaceAxes): each slider moves several detailed ones; its position is read from them.
func _axis_rows() -> void:
	for axis: Array in FaceAxes.axes():
		var at: Array = [FaceAxes.value_of(look, axis)]  # where the slider was, so a move is a difference
		_slider_row(axis[1], -1.0, 1.0, 1.0 / 127.0, at[0], _percent,
				func(v: float) -> void:
					FaceAxes.move(look, axis, v - at[0])
					at[0] = v, "axis:%s" % axis[0])


## [param of] (a look's skin_seed) with its marks laid out the [param layout]th way, a man's shaven beard as thick as it was;
## with the layout it had, itself again (a temper and an uneven smile come from the whole number).
static func _laid_out(of: int, layout: int) -> int:
	var both: int = SKIN_LAYOUTS * HumanAppearance.BEARD_THICKNESSES  # they share no divisor: one number under it has each pair
	var out: int = of - of % both + layout
	while out % HumanAppearance.BEARD_THICKNESSES != of % HumanAppearance.BEARD_THICKNESSES:
		out += SKIN_LAYOUTS
	return out if out <= 0xFFFFFFFF else out - both


func _skin_rows() -> void:
	_rows.add_child(_factory.header("%%CHAR_TAB_SKIN"))
	_slider_row("%%CHAR_SKIN_TONE", 0.0, 1.0, 1.0 / 255.0, look.skin_tone, _percent,
			func(v: float) -> void: look.skin_tone = v, "prop:skin_tone")
	_slider_row("%%CHAR_SKIN_WARMTH", 0.0, 1.0, 1.0 / 255.0, look.skin_warmth, _centred,
			func(v: float) -> void: look.skin_warmth = v, "prop:skin_warmth")
	_slider_row("%%CHAR_SKIN_ROSE", 0.0, 1.0, 1.0 / 255.0, look.skin_rose, _centred,
			func(v: float) -> void: look.skin_rose = v, "prop:skin_rose")
	_rows.add_child(_factory.header("%%CHAR_SKIN_DETAILS"))
	for detail: StringName in CharacterAppearance.SKIN_DETAILS:
		_slider_row(SKIN_DETAIL_LABELS[detail], 0.0, 1.0, 1.0 / 255.0, look.get(detail), _percent,
				func(v: float) -> void: look.set(detail, v), "prop:" + String(detail))
	_slider_row("%%CHAR_SKIN_DIMPLES", 0.0, 1.0, 1.0 / 255.0, look.dimples, _percent,
			func(v: float) -> void: look.dimples = v, "prop:dimples")
	_rows.add_child(_factory.header("%%CHAR_SKIN_FLAWS"))
	for flaw: StringName in CharacterAppearance.SKIN_FLAWS:
		_slider_row(SKIN_DETAIL_LABELS[flaw], 0.0, 1.0, 1.0 / 255.0, look.get(flaw), _percent,
				func(v: float) -> void: look.set(flaw, v), "prop:" + String(flaw))
	# Where they are, and the moles, the freckles and the lines with them.
	_slider_row("%%CHAR_SKIN_LAYOUT", 0.0, SKIN_LAYOUTS - 1.0, 1.0, float(look.skin_seed % SKIN_LAYOUTS),
			func(v: float) -> String: return "%d" % (int(v) + 1),
			func(v: float) -> void: look.skin_seed = _laid_out(look.skin_seed, int(v)), "prop:skin_seed")
	_rows.add_child(_factory.header("%%CHAR_FACE_MAKEUP"))
	_slider_row("%%CHAR_FOUNDATION", 0.0, 1.0, 1.0 / 255.0, look.foundation, _percent,
			func(v: float) -> void: look.foundation = v, "prop:foundation")
	_slider_row("%%CHAR_BLUSH", 0.0, 1.0, 1.0 / 255.0, look.blush, _percent,
			func(v: float) -> void: look.blush = v, "prop:blush")
	_rows.add_child(_factory.header("%%CHAR_LIPS"))
	var lips_line: HBoxContainer = _factory.row("%%CHAR_LIPS_COLOUR")
	_row_tools(lips_line, "prop:lip_colour")
	_rows.add_child(lips_line)
	var lips: Array = [[LIPS_BARE_SWATCH, "%%CHAR_LIPS_BARE"]]
	for i in CharacterAppearance.LIP_TINTS.size():
		lips.append([CharacterAppearance.LIP_TINTS[i], LIP_LABELS[i]])
	_swatch_grid(lips, look.lip_colour, func(i: int) -> void: look.lip_colour = i, 8)


func _hair_rows() -> void:
	_rows.add_child(_factory.header("%%CHAR_TAB_HAIR"))
	_hair_style_row()
	if look.hair > 0:
		# The head of hair's settings (HairCut): every combination is a style. Through look.cut each time:
		# canonicalising makes it anew.
		_slider_row("%%CHAR_HAIR_LENGTH", 0.0, 1.0, 1.0 / 255.0, look.cut.length,
				func(v: float) -> String: return "%d cm" % roundi((0.004 + 0.55 * pow(v, 1.7)) * 100.0),
				func(v: float) -> void: look.cut.length = v, "cut:length")
		for row: Array in HAIR_SLIDERS:
			_slider_row(row[1], 0.0, 1.0, 1.0 / 255.0, float(look.cut.get(row[0])), _percent,
					func(v: float) -> void: look.cut.set(row[0], v), "cut:" + String(row[0]))
		_pick_row("%%CHAR_HAIR_PART", HAIR_PARTS, look.cut.part, func(i: int) -> void: look.cut.part = i, "cut:part")
		_pick_row("%%CHAR_HAIR_TIE", HAIR_TIES, look.cut.tie, func(i: int) -> void: look.cut.tie = i, "cut:tie")
	_slider_row("%%CHAR_HAIR_DARKNESS", 0.0, 1.0, 1.0 / 255.0, look.hair_eumelanin, _percent,
			func(v: float) -> void: look.hair_eumelanin = v, "prop:hair_eumelanin")
	_slider_row("%%CHAR_HAIR_RED", 0.0, 1.0, 1.0 / 255.0, look.hair_pheomelanin, _percent,
			func(v: float) -> void: look.hair_pheomelanin = v, "prop:hair_pheomelanin")
	_slider_row("%%CHAR_HAIR_GREY", 0.0, 1.0, 1.0 / 255.0, look.hair_grey, _percent,
			func(v: float) -> void:
				look.hair_grey = v
				if look.beard == 0:  # (a shaven beard's shade shows too, and has no slider)
					look.beard_grey = v,
			"prop:hair_grey")
	_beard_row()
	if look.beard > 0:  # the beard's settings (BeardCut), through look.beard_cut each time
		_slider_row("%%CHAR_BEARD_LENGTH", 0.0, 1.0, 1.0 / 255.0, look.beard_cut.length,
				func(v: float) -> String: return "%d mm" % roundi((0.0015 + 0.12 * pow(v, 1.6)) * 1000.0),
				func(v: float) -> void: look.beard_cut.length = v, "beard_cut:length")
		for row: Array in BEARD_SLIDERS:
			_slider_row(row[1], 0.0, 1.0, 1.0 / 255.0, float(look.beard_cut.get(row[0])), _percent,
					func(v: float) -> void: look.beard_cut.set(row[0], v), "beard_cut:" + String(row[0]))
		_pick_row("%%CHAR_BEARD_SHAPE", BEARD_SHAPES, look.beard_cut.shape,
				func(i: int) -> void: look.beard_cut.shape = i, "beard_cut:shape")
		_slider_row("%%CHAR_BEARD_GREY", 0.0, 1.0, 1.0 / 255.0, look.beard_grey, _percent,
				func(v: float) -> void: look.beard_grey = v, "prop:beard_grey")
	if CharacterAppearance.choice_count("eyebrows") > 0:
		_rows.add_child(_factory.header("%%CHAR_EYEBROWS"))
		_choice_row("%%CHAR_EYEBROWS", "eyebrows", look.eyebrows, func(i: int) -> void: look.eyebrows = i, "prop:eyebrows")
		# Their own shade, or the hair's (0): 1 the lightest blond .. the darkest.
		_slider_row("%%CHAR_EYEBROW_SHADE", 0.0, float(CharacterAppearance.BROW_SHADES), 1.0, float(look.brow_shade),
				func(v: float) -> String: return tr("%%CHAR_EYEBROW_AS_HAIR") if roundi(v) == 0 else "%d" % roundi(v),
				func(v: float) -> void: look.brow_shade = roundi(v), "prop:brow_shade")
		_slider_row("%%CHAR_EYEBROW_GREY", 0.0, 1.0, 1.0 / CharacterAppearance.BROW_GREYS, look.brow_grey, _percent,
				func(v: float) -> void: look.brow_grey = v, "prop:brow_grey")
		_slider_row("%%CHAR_EYEBROW_DENSITY", 0.0, 1.0, 1.0 / 255.0, look.brow_density, _percent,
				func(v: float) -> void: look.brow_density = v, "prop:brow_density")
		_slider_row("%%CHAR_EYEBROW_THICKNESS", 0.0, 1.0, 1.0 / 255.0, look.brow_thickness, _centred,
				func(v: float) -> void: look.brow_thickness = v, "prop:brow_thickness")


## The style a head of hair starts from (HairCut.PRESETS, by catalogue id, then HairCut.MORE_PRESETS), or none:
## picking one sets every setting below to it.
func _hair_style_row() -> void:
	var line: HBoxContainer = _factory.row("%%CHAR_HAIR_STYLE")
	var picker: OptionButton = _factory.option_button()
	var styles: Array = CharacterAppearance.catalogue()["assets"].get("hair", [])
	for entry: Dictionary in styles:
		picker.add_item(tr(HAIR_PRESET_LABELS.get(entry["id"], "%%CHAR_HAIR_STYLE")))
	# The styles past the catalogue's: a look stores their settings and the catalogue's nearest style, so one shows
	# as picked while the cut is still its own.
	var more: Array = HairCut.MORE_PRESETS.keys()
	var picked: int = look.hair
	for k in more.size():
		picker.add_item(tr(HAIR_PRESET_LABELS.get(more[k], "%%CHAR_HAIR_STYLE")))
		if look.hair > 0 and look.cut != null and look.cut.to_bytes() == HairCut.preset(more[k]).to_bytes():
			picked = styles.size() + k
	picker.select(picked)
	SettingsRowFactory.fit_names(picker)
	picker.item_selected.connect(func(i: int) -> void:
		if i < styles.size():
			look.hair = i
			look.cut = look.style_cut(i)
		else:
			var id: String = more[i - styles.size()]
			look.hair = 1
			for slot in styles.size():
				if String(styles[slot]["id"]) == String(HairCut.MORE_PRESETS[id]["base"]):
					look.hair = slot
			look.cut = HairCut.preset(id)
		_changed()
		_build_rows.call_deferred(true))
	line.add_child(picker)
	_row_tools(line, "hair_style")
	_rows.add_child(line)


## A line choosing one of [param keys] (labels), the [param current] one selected; [param field]: its LookFields key.
func _pick_row(label_key: String, keys: Array, current: int, apply: Callable, field: String = "") -> void:
	var line: HBoxContainer = _factory.row(label_key)
	var picker: OptionButton = _factory.option_button()
	for key: String in keys:
		picker.add_item(tr(key))
	picker.select(current)
	SettingsRowFactory.fit_names(picker)
	picker.item_selected.connect(func(i: int) -> void:
		apply.call(i)
		_changed())
	line.add_child(picker)
	_row_tools(line, field)
	_rows.add_child(line)


## Facial hair (CharacterAppearance.beard), drawn on the skin in the hair's colour.
func _beard_row() -> void:
	var line: HBoxContainer = _factory.row("%%CHAR_BEARD")
	var picker: OptionButton = _factory.option_button()
	# Named after the catalogue's ids, in its order (the bank's: none, full, moustache, goatee, stubble).
	for entry: Dictionary in CharacterAppearance.catalogue()["assets"].get("beard", []):
		picker.add_item(tr(BEARD_LABELS.get(entry["id"], "%%CHAR_BEARD")))
	picker.select(look.beard)
	picker.item_selected.connect(func(i: int) -> void:
		look.beard = i
		look.beard_cut = look.beard_style_cut(i)
		_changed()
		_build_rows.call_deferred(true))
	line.add_child(picker)
	_row_tools(line, "beard_style")
	_rows.add_child(line)


func _eye_rows() -> void:
	_rows.add_child(_factory.header("%%CHAR_EYE_COLOUR"))
	var tools_line: HBoxContainer = _factory.row("%%CHAR_EYE_COLOUR")
	_row_tools(tools_line, "prop:eye_colour")
	_rows.add_child(tools_line)
	var swatches: Array = []
	for colour: Variant in CharacterAppearance.catalogue()["eye_colours"]:
		swatches.append(EYE_SWATCHES.get(colour, [Color.GRAY, "%%CHAR_EYE_COLOUR"]))
	_swatch_grid(swatches, look.eye_colour, func(i: int) -> void: look.eye_colour = i, 5)
	_rows.add_child(_factory.header("%%CHAR_EYE_MAKEUP"))
	_slider_row("%%CHAR_EYE_SHADOW", 0.0, float(CharacterAppearance.EYE_SHADOW_MOST), 1.0, float(look.eye_shadow),
			func(v: float) -> String: return tr("%%CHAR_NONE") if roundi(v) == 0 else "%d" % roundi(v),
			func(v: float) -> void: look.eye_shadow = roundi(v), "prop:eye_shadow")
	var shadow_line: HBoxContainer = _factory.row("%%CHAR_SHADOW_COLOUR")
	_row_tools(shadow_line, "prop:shadow_colour")
	_rows.add_child(shadow_line)
	var shadows: Array = []
	for i in CharacterAppearance.SHADOW_TINTS.size():
		shadows.append([CharacterAppearance.SHADOW_TINTS[i], SHADOW_LABELS[i]])
	_swatch_grid(shadows, look.shadow_colour, _wear_shadow, 8)
	_pick_row("%%CHAR_EYE_LINER", LINER_LABELS, look.eye_liner, func(i: int) -> void: look.eye_liner = i, "prop:eye_liner")
	_pick_row("%%CHAR_EYE_LINER_UNDER", UNDER_LABELS, look.eye_under, func(i: int) -> void: look.eye_under = i, "prop:eye_under")
	_pick_row("%%CHAR_EYELASHES", LASH_LABELS, look.eyelashes, func(i: int) -> void: look.eyelashes = i, "prop:eyelashes")


## The eye shadow of colour [param colour]: a usual amount of it on lids that wear none.
func _wear_shadow(colour: int) -> void:
	look.shadow_colour = colour
	if look.eye_shadow == 0:
		look.eye_shadow = USUAL_SHADOW


## A grid of round colour buttons, [param columns] a line: [param swatches] are [Color, tooltip] each, [param current]
## the one worn, [param apply] takes the position of the one picked.
func _swatch_grid(swatches: Array, current: int, apply: Callable, columns: int) -> void:
	var grid := GridContainer.new()
	grid.columns = columns
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	for i in swatches.size():
		var swatch: Array = swatches[i]
		var button := Button.new()
		button.custom_minimum_size = Vector2(56.0, 56.0)
		button.tooltip_text = swatch[1]
		button.toggle_mode = true
		button.button_pressed = current == i
		var face := StyleBoxFlat.new()
		face.bg_color = swatch[0]
		face.set_corner_radius_all(28)
		face.set_border_width_all(3 if current == i else 0)
		face.border_color = SettingsStyle.ACTIVE_COLOR
		for state in ["normal", "hover", "pressed", "focus", "hover_pressed"]:
			button.add_theme_stylebox_override(state, face)
		button.pressed.connect(func() -> void:
			apply.call(i)
			_changed()
			_build_rows(true))
		grid.add_child(button)
	_rows.add_child(grid)


## The garments, zone by zone (GARMENT_ZONES), a picker per layer that has garments there.
func _garment_rows() -> void:
	for zone: Array in GARMENT_ZONES:
		var titled: bool = false
		for layer in GARMENT_LAYERS.size():
			var choices: Array[int] = LookFields.garment_choices(String(zone[0]), layer)
			if choices.is_empty():
				continue
			if not titled:
				_rows.add_child(_factory.header(zone[1]))
				titled = true
			_garment_row(GARMENT_LAYERS[layer], choices, "garment:%s:%d" % [zone[0], layer])


## A picker among [param choices] (garment positions in the catalogue): "None" then their names (marked for the
## body they suit). Picking one takes off what it cannot be worn with (GarmentRules): the last choice wins. No
## "None" when taking off this row's garment would leave the body naked (CharacterAppearance.COVERED_ZONES).
func _garment_row(label_key: String, choices: Array[int], key: String) -> void:
	var entries: Array = CharacterAppearance.garment_entries()
	var line: HBoxContainer = _factory.row(label_key)
	var picker: OptionButton = _factory.option_button()
	var others: Array = look.garments.filter(func(g: Array) -> bool: return not choices.has(int(g[0])))
	var first: int = 0 if CharacterAppearance.bare_zones(others).is_empty() else 1  # first choice's position
	if first == 0:
		picker.add_item(tr("%%CHAR_NONE"))
	var selected: int = 0
	for k in choices.size():
		var e: Dictionary = entries[choices[k]]
		var text: String = tr(String(e.get("label", e["id"])))
		if e.get("gender", "any") != "any":
			text += "  (%s)" % tr("%%CHAR_FOR_WOMEN" if e["gender"] == "female" else "%%CHAR_FOR_MEN")
		picker.add_item(text)
		if look.garments.any(func(g: Array) -> bool: return int(g[0]) == choices[k]):
			selected = k + 1 - first
	picker.select(selected)
	SettingsRowFactory.fit_names(picker)
	picker.item_selected.connect(func(i: int) -> void:
		var kept: Array = look.garments.filter(func(g: Array) -> bool: return not choices.has(int(g[0])))
		if i + first > 0:
			kept.push_front([choices[i + first - 1], 0])
		look.garments = CharacterAppearance.dressed(kept, "female" if look.is_female() else "male")
		_changed()
		_build_rows(true))  # what the choice took off shows as "None"
	line.add_child(picker)
	_row_tools(line, key)
	_rows.add_child(line)


## A line choosing one asset of [param kind] (eyebrows...): "None", then "Style 1", "Style 2"...
func _choice_row(label_key: String, kind: String, current: int, apply: Callable, key: String = "") -> void:
	var line: HBoxContainer = _factory.row(label_key)
	var picker: OptionButton = _factory.option_button()
	var entries: Array = CharacterAppearance.catalogue()["assets"].get(kind, [])
	var n: int = 0
	for entry: Dictionary in entries:
		if entry["id"] == "none":
			picker.add_item(tr("%%CHAR_NONE"))
			continue
		n += 1
		picker.add_item(tr("%%CHAR_STYLE_N") % n)
	picker.select(current)
	SettingsRowFactory.fit_names(picker)
	picker.item_selected.connect(func(i: int) -> void:
		apply.call(i)
		_changed())
	line.add_child(picker)
	_row_tools(line, key)
	_rows.add_child(line)


## A labelled slider: [param apply] takes each new value; if it returns a float, that is the value it kept (a limit),
## and the bar goes back to it.
func _slider_row(label_key: String, lowest: float, highest: float, step: float, value: float, shown: Callable,
		apply: Callable, key: String = "") -> void:
	var line: HBoxContainer = _factory.row(label_key)
	var bar: HSlider = _factory.slider(lowest, highest, step)
	bar.value = value
	var number: Label = _factory.value_label()
	number.text = shown.call(value)
	bar.value_changed.connect(func(v: float) -> void:
		var kept: Variant = apply.call(v)
		if kept is float and not is_equal_approx(kept, v):
			v = kept
			bar.set_value_no_signal(v)
		number.text = shown.call(v)
		_changed())
	line.add_child(bar)
	line.add_child(number)
	_row_tools(line, key)
	_rows.add_child(line)


func _percent(v: float) -> String:
	return "%d" % roundi(v * 100.0)


## A value around a neutral middle (0.5 = the texture's own tone): -100 .. 100.
func _centred(v: float) -> String:
	return "%d" % roundi((v - 0.5) * 200.0)


# --- edits -----------------------------------------------------------------------------------------------

## The look changed (a slider, a choice): on the figure at once, an undo step once it settles.
func _changed() -> void:
	_preview.set_appearance(look)
	_settle.start()
	_refresh_buttons()


func _commit_step() -> void:
	_history.push(look.duplicate_appearance().encode())
	_refresh_buttons()


## Replace the whole look (undo, reset, a preset, random): the rows show it, the figure wears it.
func _show(new_look: CharacterAppearance, record: bool = true, keep_place: bool = false) -> void:
	look = new_look.duplicate_appearance()
	_preview.set_appearance(look)
	if record:
		_settle.stop()
		_history.push(look.encode())
	_build_rows(keep_place)
	_refresh_buttons()


func _step_back() -> void:
	_commit_pending()
	var state: String = _history.undo()
	if state != "":
		_show(CharacterAppearance.decode(state), false)


func _step_forward() -> void:
	var state: String = _history.redo()
	if state != "":
		_show(CharacterAppearance.decode(state), false)


## A change still settling becomes its step now (undo right after a drag undoes that drag).
func _commit_pending() -> void:
	if not _settle.is_stopped():
		_settle.stop()
		_commit_step()


func _reset() -> void:
	_commit_pending()
	_show(_saved)


func _pick_preset(index: int) -> void:
	_presets.select(0)
	if index == 0:
		return
	_commit_pending()
	_show(CharacterAppearance.preset("default_male" if index == 1 else "default_female"))


## The open menu's fields (LookFields keys), as its lines show them.
func _menu_keys() -> Array:
	return LookFields.menu_keys(_tab, _subtab.get(_tab, &""))


## Draw the open menu again at random, its locked lines and the rest of the look kept.
func _randomise_tab() -> void:
	_commit_pending()
	_show(LookFields.draw(look, _menu_keys(), _locks, randi()), true, true)


## Draw every field again at random but the locked ones (none locked: a whole new random look).
func _randomise_all() -> void:
	_commit_pending()
	_show(LookFields.draw(look, LookFields.all_keys(), _locks, randi()), true, true)


## Small moves of the open menu's unlocked sliders and colours, the choices kept: to refine a face nearly done.
func _vary() -> void:
	_commit_pending()
	_show(LookFields.vary(look, _menu_keys(), _locks, randi()), true, true)


## One line drawn again at random (its die).
func _dice(key: String) -> void:
	if _locks.get(key, false):
		return
	_commit_pending()
	_show(LookFields.draw(look, [key], _locks, randi()), true, true)


# --- locks -----------------------------------------------------------------------------------------------

## A line's die and lock, after its control. A line without a key (none) gets neither.
func _row_tools(line: HBoxContainer, key: String) -> void:
	if key == "":
		return
	line.set_meta(&"look_key", key)
	var dice: Button = _icon_button(_ICON_DICE, "%%CHAR_DICE_ROW")
	dice.pressed.connect(func() -> void: _dice(key))
	var lock: Button = _icon_button(_ICON_OPEN, "%%CHAR_LOCK_ROW")
	lock.pressed.connect(func() -> void: _set_locked([key], not _locks.get(key, false)))
	line.add_child(dice)
	line.add_child(lock)
	_row_buttons[key] = [dice, lock]


func _icon_button(icon: Texture2D, tooltip_key: String) -> Button:
	var button := Button.new()
	button.icon = icon
	button.expand_icon = true
	button.flat = true
	button.tooltip_text = tooltip_key
	button.custom_minimum_size = Vector2(_ROW_TOOL_PX, _ROW_TOOL_PX)
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return button


## The first line of a menu: locks or unlocks all its lines at once.
func _menu_lock_row() -> void:
	var line: HBoxContainer = _factory.row("%%CHAR_LOCK_MENU")
	_menu_lock = _icon_button(_ICON_OPEN, "%%CHAR_LOCK_MENU")
	_menu_lock.pressed.connect(func() -> void:
		var keys: Array = _menu_keys()
		_set_locked(keys, not keys.all(func(k: String) -> bool: return _locks.get(k, false))))
	line.add_child(_menu_lock)
	_rows.add_child(line)


func _set_locked(keys: Array, locked: bool) -> void:
	for k: String in keys:
		if locked:
			_locks[k] = true
		else:
			_locks.erase(k)
	_paint_locks()


func _unlock_everything() -> void:
	_locks.clear()
	_paint_locks()


## The lines' locks and dice, the menu's lock and "Unlock all" as the locks now are.
func _paint_locks() -> void:
	for key: String in _row_buttons:
		var locked: bool = _locks.get(key, false)
		(_row_buttons[key][0] as Button).disabled = locked
		_paint_lock(_row_buttons[key][1], locked)
	if is_instance_valid(_menu_lock):
		_paint_lock(_menu_lock, _menu_keys().all(func(k: String) -> bool: return _locks.get(k, false)))
	if _unlock_all != null:
		_unlock_all.disabled = _locks.is_empty()
		_unlock_all.text = tr("%%CHAR_UNLOCK_ALL") + ("" if _locks.is_empty() else " (%d)" % _locks.size())


func _paint_lock(button: Button, locked: bool) -> void:
	button.icon = _ICON_LOCKED if locked else _ICON_OPEN
	var tint: Color = SettingsStyle.ACTIVE_COLOR if locked else _OPEN_LOCK_TINT
	for state in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color", "icon_hover_pressed_color"]:
		button.add_theme_color_override(state, tint)


## The key of the line holding the focused control ("" when none).
func _focused_key() -> String:
	var node: Node = get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	while node != null and node != _rows:
		if node.has_meta(&"look_key"):
			return String(node.get_meta(&"look_key"))
		node = node.get_parent()
	return ""


## The focused line's die and lock from the keyboard or a pad (ui_creator_dice, ui_creator_lock).
func _unhandled_input(event: InputEvent) -> void:
	for action: StringName in [&"ui_creator_dice", &"ui_creator_lock"]:
		if InputMap.has_action(action) and event.is_action_pressed(action):
			var key: String = _focused_key()
			if key == "":
				return
			if action == &"ui_creator_dice":
				_dice(key)
			else:
				_set_locked([key], not _locks.get(key, false))
			get_viewport().set_input_as_handled()
			return


## A character made from the player's photos (PhotoDialog), of nothing else: it takes the place of the look being edited,
## undoable like any change.
func _from_photos() -> void:
	_commit_pending()
	var dialog := PhotoDialog.new()
	dialog.preview = _preview
	dialog.made.connect(func(made_look: CharacterAppearance, expression: StringName) -> void:
		_show(made_look)
		# It is about to be set against the photo: at rest, who smiles on it looks like someone else, and older. The button is lit.
		_preview.set_expression(expression))
	dialog.given_up.connect(func() -> void: _preview.set_appearance(look))
	# The arrows do not reach the creator's own lines behind it: one moved would change the figure while the photo is compared to it.
	var behind: Control = $Root
	behind.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
	dialog.tree_exiting.connect(func() -> void: behind.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED)
	add_child(dialog)


func _on_save() -> void:
	_commit_pending()
	look.canonicalise()
	CharacterStore.save_edit(look)
	_saved = look.duplicate_appearance()
	_refresh_buttons()
	# Awaited before entering: the creator goes then, and the portrait is drawn by its preview.
	await _keep_sheet(look.duplicate_appearance())
	if first_enter:
		enter_requested.emit()


## The saved look into the player's character sheet (CharacterLibrary), with its portrait: the one it was
## made from, else a new one.
func _keep_sheet(saved_look: CharacterAppearance) -> void:
	var portrait: Image = await _preview.portrait()
	var base: Dictionary = await CharacterLibrary.fetch(CharacterStore.active_id())
	var empty: bool = portrait == null or portrait.is_empty()
	var sheet: Dictionary = CharacterSheet.make(String(base.get("name", "")), saved_look, null if empty else portrait, base)
	var kept: Dictionary = await CharacterLibrary.save(sheet)
	if not kept.is_empty():
		CharacterStore.set_active_id(String(kept["id"]))


func _refresh_buttons() -> void:
	_undo.disabled = not _history.can_undo() and _settle.is_stopped()
	_redo.disabled = not _history.can_redo()
	if not first_enter:
		var unsaved: bool = not look.duplicate_appearance().equals(_saved)
		_save.disabled = not unsaved
		_save.text = "%%CHAR_SAVE" if unsaved else "%%CHAR_SAVED"
