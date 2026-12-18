extends ServicePanel

## The "Missions" section: 4 MASTER-DETAIL tabs — the first three are list on the left, CONTRACT on
## the right: Available (filters + search), My missions (assignments), My contracts (missions I
## issued — status filter, sharing, issuer-objective confirmation). The contract is a DOCUMENT CARD
## shared with the creation form: title header + status stamp, rules, metadata (FMT_MISSION_DETAIL_*
## labels), numbered sections "1. …", contextual action footer (Accept / Abandon·Complete + progress
## / Share / Confirm). Tab 4 "New contract" reuses the same shell in edit mode: objectives are
## CLAUSES whose sentence comes from the catalogue (GET /api/missions/kinds, `{variables}` decomposed
## into inline fields, substituted into the `title` on send) — dry-run POST /validate before create.
## Each clause's kind list is filtered to the contract's category: the catalogue marks every kind
## `all` or with an explicit category list, and the service rejects mismatches at validate time.

## Value/key pairs: the raw value goes to the API, the key is the localized label. An empty value is
## the "all" filter and sends no filter.
const STATUS_ENTRIES: Array = [
	["", "%%SVC_ENUM_ALL"],
	["available", "%%SVC_ENUM_STATUS_AVAILABLE"],
	["active", "%%SVC_ENUM_STATUS_ACTIVE"],
	["completed", "%%SVC_ENUM_STATUS_COMPLETED"],
	["cancelled", "%%SVC_ENUM_STATUS_CANCELLED"],
	["expired", "%%SVC_ENUM_STATUS_EXPIRED"],
]
const KIND_ENTRIES: Array = [
	["", "%%SVC_ENUM_ALL"],
	["dynamic", "%%SVC_ENUM_KIND_DYNAMIC"],
	["scenario", "%%SVC_ENUM_KIND_SCENARIO"],
	["player", "%%SVC_ENUM_KIND_PLAYER"],
]
## The full category enum, reused as the create form's fallback when the catalogue is unreachable.
const CATEGORY_ENTRIES: Array = [
	["", "%%SVC_ENUM_ALL"],
	["delivery", "%%SVC_ENUM_CATEGORY_DELIVERY"],
	["transport", "%%SVC_ENUM_CATEGORY_TRANSPORT"],
	["generic", "%%SVC_ENUM_CATEGORY_GENERIC"],
	["mining", "%%SVC_ENUM_CATEGORY_MINING"],
	["farming", "%%SVC_ENUM_CATEGORY_FARMING"],
	["crafting", "%%SVC_ENUM_CATEGORY_CRAFTING"],
	["construction", "%%SVC_ENUM_CATEGORY_CONSTRUCTION"],
	["trading", "%%SVC_ENUM_CATEGORY_TRADING"],
	["exploration", "%%SVC_ENUM_CATEGORY_EXPLORATION"],
	["salvage", "%%SVC_ENUM_CATEGORY_SALVAGE"],
	["combat", "%%SVC_ENUM_CATEGORY_COMBAT"],
	["reception", "%%SVC_ENUM_CATEGORY_RECEPTION"],
]
const VISIBILITY_ENTRIES: Array = [
	["public", "%%SVC_ENUM_VISIBILITY_PUBLIC"],
	["corporation", "%%SVC_ENUM_VISIBILITY_CORPORATION"],
]
## Who funds the credits escrow: the creator's wallet (service default) or the issuing
## corporation's treasury (`escrowSource: issuer` — CEO/manage_corporation checked server-side).
const ESCROW_ENTRIES: Array = [
	["creator", "%%SVC_ENUM_ESCROW_CREATOR"],
	["issuer", "%%SVC_ENUM_ESCROW_ISSUER"],
]
## The create form's zone kinds — exactly the MissionZone discriminator the service validates (a
## `.strict()` union of just two shapes: the whole star system, or one point of interest). The
## `scene` / `area` kinds this form once offered are not in that union: every zone carrying one was
## answered with a validation error. A mission with no zone is global.
const ZONE_ENTRIES: Array = [
	["system", "%%SVC_ENUM_ZONE_SYSTEM"],
	["poi", "%%SVC_ENUM_ZONE_POI"],
]
## The create form's fallback objective kinds when the catalogue is unreachable.
const OBJECTIVE_TYPE_ENTRIES: Array = [
	["deliver_material", "%%SVC_ENUM_OBJECTIVE_DELIVER_MATERIAL"],
	["transport", "%%SVC_ENUM_OBJECTIVE_TRANSPORT"],
	["visit", "%%SVC_ENUM_OBJECTIVE_VISIT"],
	["custom", "%%SVC_ENUM_OBJECTIVE_CUSTOM"],
]
## Fallback prerequisite kinds — the OpenAPI names these as the registry's examples; displayed raw.
const PREREQ_FALLBACK: PackedStringArray = [
	"has_credits", "owns_items", "min_reputation", "corporation_member",
]
## Sentence variables: `{name}` (the convention the catalogue now ships) and `{path.to.value}` for a
## param the service documents as a nested object — `{zone.poiId}`, `{source.poiId}` — with the
## legacy `` `name` `` still matched so an older summary keeps rendering mid-transition.
##
## The dot is not decoration. Without it the OBJECTIVE kinds shipped `{zone.poiId}` as literal text:
## the variable was never recognised, so no picker was offered for it and the uuid it names went
## out in the title exactly as written.
const TEMPLATE_PATTERN := "\\{([A-Za-z_][A-Za-z0-9_]*(?:\\.[A-Za-z_][A-Za-z0-9_]*)*)\\}|`([^`]+)`"

## Segment 0-2 left columns.
var _filter_status: OptionButton
var _kind: OptionButton
var _category: OptionButton
var _visibility: OptionButton
var _browse: MissionCards
var _page_browse: ServicePage
var _mine: MissionCards
var _page_mine: ServicePage
## Each list segment's master-detail parts ([method _card_master_detail]), by segment index.
var _views: Dictionary = {}
## The rows the last loads brought, kept for the chart's roles ([method _classify_mission_pois]).
var _mine_rows: Array = []
var _created_rows: Array = []
## Each contract box's share popover (the mock-up's `shareOpen` dialog), by contract box.
var _popovers: Dictionary = {}
## Invitations to join a mission somebody else took (My missions, over the list).
var _invites_box: VBoxContainer
## The "My missions" segment's contract box, and the mission it is to show once the list has it
## (focus_mission), "" when none.
var _mine_contract: VBoxContainer
var _focus_id: String = ""
## _focus_id is the mission that was open before a refresh (not one asked for from outside): gone from
## the list, its contract is closed instead of waited for.
var _refocus: bool = false
## Segments whose list picks its first mission when it next fills: on its first reading and when a tab
## of it is chosen (playtest 2026-11-09); a later refresh leaves the player's choice alone.
var _pick_first: Dictionary = {0: true, 1: true, 2: true}
## The "My missions" tabs (MINE_TABS) and the one shown.
var _mine_tabs: HBoxContainer
var _mine_tab: int = 0
## The status the "My contracts" chips ask the service for ("" = all).
var _created_filter: String = "active"
var _created: MissionCards
var _page_created: ServicePage
## Segment 3 — the creation document.
var _create_title: LineEdit
var _create_description: TextEdit
var _create_category: OptionButton
var _create_visibility: OptionButton
## Issuer block — the corporation pick, alone on its own row (shown with the corporation
## visibility; a public contract is paid by its creator).
var _create_corp_row: VBoxContainer
var _create_corp_picker: ServiceTargetPicker
## Funding selector — shown with the corporation visibility, hidden again in public.
var _escrow_caption: Label
var _create_escrow: OptionButton
var _create_amount: LineEdit
var _create_max: LineEdit
## Zone block — the availability zones (no row = the service's "global" mission): a titled box of
## repeatable rows, each {panel, index, kind, system, poi, fields, controls}.
var _create_zones: VBoxContainer
var _zone_rows: Array = []
## The caller's own points of interest, fetched the first time a zone row needs to name one: the
## zone points at a POI rather than at coordinates the player would have to type.
var _create_objectives: VBoxContainer
var _create_prereqs: VBoxContainer
## Editable clauses, each {panel, index, kind, badge, qty?, flow, fallback_box, with_title,
## segments, vars, title_field, param_fields, param_raw, schema_required, schema_has_required}.
var _objective_rows: Array = []
var _prereq_rows: Array = []
## The catalogue (categories, objectiveKinds, prerequisiteKinds), fetched once.
var _catalog: Dictionary = {}
## The market catalogue, fetched once and shared by every [GoodTypePicker] on this panel. A clause
## that names a goodType (deliver_material, transport) needs it, and so does the market tab — one
## fetch between them.
var _goods: Array = []
var _goods_loaded: bool = false


## The structured widget a clause param deserves, or null when the param is an ordinary scalar and
## the caller should fall back to a text field.
##
## The service's objective kinds carry their params as a JSON Schema, and the four that place
## something name their place as a nested OBJECT — `{ zone: { kind: "poi", poiId } }`,
## `{ goodType, source: {…}, zone: {…} }`. Until now [method _rebuild_params] skipped every
## non-primitive type and the builder fell through to a raw JSON box, so the one thing a delivery
## contract is made of had to be typed by hand. These four names are what the service documents, so
## they get the widget that makes them pickable.
## [param param_name], not `name`: Node owns a `name`, and a parameter of that name shadows it in
## every warning the editor prints for this file.
func structured_param_widget(param_name: String, width: float = 240.0) -> Control:
	match param_name:
		"zone", "source":
			var place := MissionPlacePicker.new()
			place.setup("%%SVC_POI_MISSION_DEFAULT", width)
			return place
		"passengerId":
			# The passenger is a PLAYER, so the player picker answers it — collapsed, because a
			# clause is a sentence and a full picker would swallow the line.
			var who := ServiceTargetPicker.new()
			who.setup(ServiceTargetPicker.Mask.PLAYERS, true)
			# Shrink, not fill: setup asks to expand, which is what a FORM row wants — and exactly
			# what a sentence does not. This control sits between two labels of a clause, so its
			# minimum width is the whole of its answer.
			who.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			adopt_field(who.search_field())
			return who
		"goodType", "itemId":
			var good := GoodTypePicker.new()
			# setup() is not optional: without it the picker has no field and no list, so it draws
			# as an empty box in the middle of the sentence and its own param_value() reads a
			# `_field` that was never made. The market tab calls it; this branch forgot to.
			good.setup(width)
			# Shrink, for the same reason the passenger picker does: a clause control takes its own
			# width and leaves the rest of the line to the words around it.
			good.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			return good
	return null


## Fill a [GoodTypePicker] with the catalogue, fetching it the first time. Safe to call on any
## widget: a picker created before the catalogue arrives fills itself when the fetch lands.
func _feed_goods(picker: Control) -> void:
	if not (picker is GoodTypePicker):
		return
	if _goods_loaded:
		(picker as GoodTypePicker).fill(_goods)
		return
	_load_goods()


func _load_goods() -> void:
	if _goods_loaded:
		return
	_goods_loaded = true
	var result: Dictionary = await PlayerServices.market_catalog()
	if bool(result.get("ok", false)) and result.get("data") is Array:
		_goods = result["data"]
	else:
		# Not fatal: the picker keeps its text field, and a goodType the catalogue does not carry is
		# still one the service would accept.
		_goods = []
	for row: Dictionary in _objective_rows:
		for widget: Control in row.get("params_widgets", []):
			if widget is GoodTypePicker:
				(widget as GoodTypePicker).fill(_goods)


func _build() -> void:
	var bar := _app_bar(tr("%%SVC_APP_MISSIONS"), ServiceAppIcon.Kind.MISSIONS)
	add_chrome(bar)

	var pages := _segments_pages(PackedStringArray([
			tr("%%SVC_TAB_AVAILABLE"), tr("%%SVC_TAB_MY_MISSIONS"),
			tr("%%SVC_TAB_MY_CREATIONS"), tr("%%SVC_TAB_CREATE")]))
	_build_browse_page(pages[0])
	_build_mine_page(pages[1])
	_build_created_page(pages[2])
	# The builder is the whole of the fourth segment: it goes to the column, which then takes
	# the card — the document needs every pixel it can get.
	_build_create_page(_side_page(3))
	add_chrome(_status_line())
	# The DataPad CONSULTS the missions the player took: the offers are taken at a town hall kiosk,
	# so the Available tab is hidden (kept built: segments are addressed by index) and the app
	# opens on My missions.
	hide_segment_tab(0)
	goto_segment(1)

	# One clause up front: the contract is never empty. Built AFTER the places are in hand, because
	# its place picker reads the cache as it is created and would otherwise open on "no point of
	# interest yet" — a sentence about a destination the builder has several of.
	_preload_builder_data()
	_add_objective_row()
	_update_corp_field()


## Fetch what the builder's first clause draws on. Detached on purpose: [method _build] runs while
## the panel is still being assembled, and the panel must appear immediately; [method refresh] lands
## the same data a moment later and refills anything built in between.
func _preload_builder_data() -> void:
	_load_goods()
	MissionPoiCache.ensure_loaded()


# ---------------------------------------------------------------------------------------------
# Master-detail shell and document card
# ---------------------------------------------------------------------------------------------

## The list column's width (px): the mock-up's 400 px list, scaled to the tablet's 1920.
const LIST_WIDTH: float = 480.0


## A column of mission cards with one selected at a time (the mock-up's mission list). A card is a
## panel sized to its content with a flat button over it: a [Button] cannot grow with what it holds.
class MissionCards extends VBoxContainer:
	## A card was picked: its meta (a mission, or a {mission, assignment} entry).
	signal picked(meta: Variant)
	var _metas: Array = []
	var _cards: Array[PanelContainer] = []
	var _selected: int = -1

	func _init() -> void:
		add_theme_constant_override("separation", 10)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL

	## Drop every card.
	func clear_cards() -> void:
		for child: Node in get_children():
			remove_child(child)
			child.queue_free()
		_metas.clear()
		_cards.clear()
		_selected = -1

	## Add a card showing [param content]; picking it hands back [param meta].
	func add_card(content: Control, meta: Variant) -> void:
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		content.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(content)
		var hit := Button.new()
		hit.focus_mode = Control.FOCUS_NONE
		hit.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		for state: String in ["normal", "pressed", "focus", "disabled"]:
			hit.add_theme_stylebox_override(state, StyleBoxEmpty.new())
		hit.add_theme_stylebox_override("hover", ServiceStyle.flat(Color.TRANSPARENT, ServiceStyle.RADIUS,
				ServiceStyle.LINE_HOVER, 1))
		card.add_child(hit)
		var index: int = _metas.size()
		hit.pressed.connect(func() -> void: select(index))
		_metas.append(meta)
		_cards.append(card)
		_paint(card, false)
		add_child(card)

	## Select card [param index]: lit amber, and announced.
	func select(index: int) -> void:
		if index < 0 or index >= _metas.size():
			return
		_selected = index
		for i: int in range(_cards.size()):
			_paint(_cards[i], i == index)
		picked.emit(_metas[index])

	## Select the first card whose meta passes [param test] (meta -> bool). False when none does.
	func select_where(test: Callable) -> bool:
		for i: int in range(_metas.size()):
			if test.call(_metas[i]):
				select(i)
				return true
		return false

	func selected_meta() -> Variant:
		return _metas[_selected] if _selected >= 0 and _selected < _metas.size() else null

	func card_count() -> int:
		return _metas.size()

	static func _paint(card: PanelContainer, on: bool) -> void:
		card.add_theme_stylebox_override("panel", ServiceStyle.flat(ServiceStyle.SELECTED_BG, ServiceStyle.RADIUS,
				ServiceStyle.ACCENT, 1, 18.0, 16.0) if on else ServiceStyle.flat(ServiceStyle.SURFACE_2,
				ServiceStyle.RADIUS, Color("#222A38"), 1, 18.0, 16.0))


## Lay a list segment out as the mock-up's two panels: the list on the left (its caption, room for
## filters over the cards, the cards, an empty state, the pager) and the contract on the right, with
## the share popover floating over its bottom-right corner. Returns the parts by name: `left` (Card),
## `top` (where filters go), `list` (MissionCards), `scroll`, `empty`, `contract`, `detail` (Card).
func _card_master_detail(page: VBoxContainer, title: String, paged: ServicePage) -> Dictionary:
	_frameless(page)
	var columns := _columns()
	page.add_child(columns)

	var left := _panel(title)
	_fixed(left, LIST_WIDTH)
	columns.add_child(left)
	var top := VBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	left.body.add_child(top)
	var list := MissionCards.new()
	var scroll := _scroll(list)
	left.body.add_child(scroll)
	var empty := VBoxContainer.new()
	empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	empty.visible = false
	left.body.add_child(empty)
	left.body.add_child(_pager(paged))

	var detail := _panel("", "", 32.0)
	columns.add_child(detail)
	var stack := Control.new()
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail.body.add_child(stack)
	var detail_scroll := ScrollContainer.new()
	detail_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	stack.add_child(detail_scroll)
	var contract := VBoxContainer.new()
	contract.add_theme_constant_override("separation", 14)
	contract.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_scroll.add_child(contract)
	contract.add_child(_empty_state("", tr("%%SVC_MSG_SELECT_MISSION_DETAIL")))

	# The share popover: hidden until the footer's Share asks for it, grown up and left from the
	# panel's bottom-right corner so it sits over the footer's end, as in the mock-up.
	var popover := PanelContainer.new()
	popover.visible = false
	popover.anchor_left = 1.0
	popover.anchor_top = 1.0
	popover.anchor_right = 1.0
	popover.anchor_bottom = 1.0
	popover.offset_left = -440.0
	popover.offset_right = -4.0
	popover.offset_top = -96.0
	popover.offset_bottom = -96.0
	popover.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	popover.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var pop_style := ServiceStyle.flat(ServiceStyle.SURFACE, ServiceStyle.RADIUS + 2, ServiceStyle.LINE_2, 1, 22.0, 20.0)
	pop_style.shadow_color = Color(0, 0, 0, 0.5)
	pop_style.shadow_size = 18
	pop_style.shadow_offset = Vector2(0, 8)
	popover.add_theme_stylebox_override("panel", pop_style)
	stack.add_child(popover)
	_popovers[contract] = popover

	return {"left": left, "top": top, "list": list, "scroll": scroll, "empty": empty,
		"contract": contract, "detail": detail}


## Show the list's empty state ([param title] and [param text], an optional action) instead of its
## cards, or the cards again when [param title] is "".
func _set_list_empty(view: Dictionary, title: String, text: String = "", action: String = "",
		handler: Callable = Callable()) -> void:
	var empty: VBoxContainer = view["empty"]
	_clear(empty)
	var nothing: bool = title != ""
	empty.visible = nothing
	(view["scroll"] as Control).visible = not nothing
	if nothing:
		empty.add_child(_empty_state(title, text, action, handler))


## One mission's card: its category tag and reward, its title, where it happens, and — for one the
## player holds, outside "In progress" — the assignment's status. [param owned] tints the title
## amber: a contract the player raised, seen in the catalogue. [param progress] is the row's
## `progress` (GET /api/me/missions): when it is there the card names the route and shows the step
## under way over a bar ("Étape 2/4"), as the mock-up's cards do.
func _mission_card(mission: Dictionary, status_text: String = "", owned: bool = false,
		progress: Dictionary = {}) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var top := _row(8)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(_tag(ServiceTypes.mission_category_label(mission.get("category"))))
	top.add_child(_spacer())
	var rewards: Variant = mission.get("rewards")
	if rewards == null:
		rewards = mission.get("reward")
	top.add_child(ServiceStyle.label(ServiceTypes.rewards_text(rewards), ServiceStyle.ACCENT,
			ServiceStyle.SIZE_SMALL, true))
	box.add_child(top)
	var title := ServiceStyle.label(str(ServiceTypes.dash(mission.get("title"))),
			ServiceStyle.ACCENT if owned else ServiceStyle.TEXT, 17, true)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.max_lines_visible = 2
	box.add_child(title)
	var zones: Variant = mission.get("zones")
	var route := ServiceTypes.progress_route(progress)
	var where := ServiceStyle.label(route if route != "" else ServiceTypes.zones_text(zones if zones is Array else []),
			ServiceStyle.MUTED, ServiceStyle.SIZE_CAPTION)
	where.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	box.add_child(where)
	if int(progress.get("steps", 0)) > 0:
		var steps := _row(10)
		steps.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var bar := _progress_bar(ServiceTypes.progress_ratio(progress), 5.0)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		steps.add_child(bar)
		steps.add_child(ServiceStyle.label(tr("%%SVC_FMT_MISSION_STEP_SHORT") % [int(progress.get("step", 0)),
				int(progress.get("steps", 0))], ServiceStyle.MUTED, ServiceStyle.SIZE_CAPTION))
		box.add_child(steps)
	if status_text != "":
		box.add_child(ServiceStyle.label(status_text, ServiceStyle.HINT, ServiceStyle.SIZE_CAPTION, true))
	return box


## A status enum label with its first letter up ("en cours" -> "En cours"), for a chip.
static func _cap(text: String) -> String:
	return text.left(1).to_upper() + text.substr(1) if text != "" else text


## The document shell both the read contract and the creation form live in.
##
## [param framed] = false for the read contract, which already sits in its own detail panel.
func _document_card(framed: bool = true) -> PanelContainer:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel",
			ServiceStyle.flat(ServiceStyle.SURFACE_2, ServiceStyle.RADIUS_PANEL, ServiceStyle.LINE, 1, 30.0, 26.0)
			if framed else StyleBoxEmpty.new())
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return card


## A one-pixel horizontal rule inside a document.
func _rule() -> Control:
	var rule := Panel.new()
	rule.custom_minimum_size = Vector2(0, 1)
	rule.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rule.add_theme_stylebox_override("panel",
			ServiceStyle.flat(ServiceStyle.LINE, 0, Color.TRANSPARENT, 0))
	return rule


## The status stamp on a contract header.
func _status_pill(status: String) -> Control:
	var colour := _status_colour(status)
	var pill := PanelContainer.new()
	pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ServiceStyle.apply_pill(pill, colour)
	var label := _label(ServiceTypes.mission_status_label(status).capitalize(), colour)
	ServiceStyle.font_of(label, ServiceStyle.SIZE_SMALL, true)
	pill.add_child(label)
	return pill


func _status_colour(status: String) -> Color:
	match status:
		"available":
			return ACCENT
		"active":
			return GOOD
		"cancelled":
			return WARN
		_:
			return DIM


# ---------------------------------------------------------------------------------------------
# Tab 0 — available
# ---------------------------------------------------------------------------------------------

func _build_browse_page(page: VBoxContainer) -> void:
	_page_browse = ServicePage.new()
	_page_browse.rows_key = "missions"
	_page_browse.load_requested.connect(_load_browse)
	var view := _card_master_detail(page, tr("%%SVC_LBL_AVAILABLE_MISSIONS"), _page_browse)
	_views[0] = view
	# The filters ride over the list, two by two: the column beside the contract stays free.
	var top: VBoxContainer = view["top"]
	_filter_status = _option_enum(STATUS_ENTRIES, 0.0)
	_kind = _option_enum(KIND_ENTRIES, 0.0)
	_category = _option_enum(CATEGORY_ENTRIES, 0.0)
	_visibility = _option_enum(VISIBILITY_ENTRIES, 0.0)
	top.add_child(_field_row([_form_field(tr("%%SVC_LBL_STATUS"), _filter_status),
			_form_field(tr("%%SVC_LBL_TYPE"), _kind)], 12))
	top.add_child(_field_row([_form_field(tr("%%SVC_LBL_CATEGORY"), _category),
			_form_field(tr("%%SVC_LBL_VISIBILITY"), _visibility)], 12))
	var browse := _button(tr("%%SVC_ACT_BROWSE"))
	browse.pressed.connect(func() -> void: _browse_missions())
	top.add_child(browse)
	_browse = view["list"]
	var contract: VBoxContainer = view["contract"]
	_browse.picked.connect(func(meta: Variant) -> void: _open_mission_meta(meta, contract))


# ---------------------------------------------------------------------------------------------
# Tab 1 — my missions (assignments)
# ---------------------------------------------------------------------------------------------

## "My missions" in three tabs (playtest 2026-11-07): [label key, the assignment statuses it lists].
const MINE_TABS: Array = [
	["%%SVC_TAB_MINE_ACTIVE", "active"],
	["%%SVC_TAB_MINE_DONE", "completed,partially_completed"],
	["%%SVC_TAB_MINE_STOPPED", "abandoned,expired,failed"],
]


func _build_mine_page(page: VBoxContainer) -> void:
	_page_mine = ServicePage.new()
	_page_mine.rows_key = "missions"
	_page_mine.load_requested.connect(_load_mine)
	var view := _card_master_detail(page, tr("%%SVC_LBL_MY_MISSIONS"), _page_mine)
	_views[1] = view
	var top: VBoxContainer = view["top"]
	# The status groove first, as in the mock-up: In progress / Done / Stopped.
	_mine_tabs = _row(4)
	var groove := PanelContainer.new()
	groove.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ServiceStyle.apply_segment_groove(groove)
	groove.add_child(_mine_tabs)
	top.add_child(groove)
	_show_mine_tabs()
	# Invitations to join a mission somebody else took, under the groove: Join / Decline.
	_invites_box = VBoxContainer.new()
	_invites_box.add_theme_constant_override("separation", 8)
	top.add_child(_invites_box)
	_mine = view["list"]
	_mine_contract = view["contract"]
	_mine.picked.connect(func(meta: Variant) -> void: _open_mission_meta(meta, _mine_contract))


## The three tabs over "My missions", the chosen one lit.
func _show_mine_tabs() -> void:
	for child: Node in _mine_tabs.get_children():
		child.queue_free()
	for i: int in MINE_TABS.size():
		var tab := Button.new()
		tab.text = tr(str(MINE_TABS[i][0]))
		tab.focus_mode = Control.FOCUS_NONE
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ServiceStyle.apply_segment(tab, i == _mine_tab)
		tab.pressed.connect(_set_mine_tab.bind(i))
		_mine_tabs.add_child(tab)


func _set_mine_tab(index: int) -> void:
	if index == _mine_tab:
		return
	_mine_tab = index
	_show_mine_tabs()
	_page_mine.offset = 0
	_reset_contract(_mine_contract)
	_pick_first[1] = true
	_load_mine()


## Show mission [param mission_id] in "My missions": selected in the list and its contract open, now
## when the list already holds it, else as soon as it does (the next refresh brings it).
func focus_mission(mission_id: String) -> void:
	_focus_id = mission_id
	_refocus = false  # asked from outside: a list read before it must not take it for a mission gone
	goto_segment(1)  # "My missions"
	_select_focus()


func _select_focus() -> void:
	if _focus_id == "" or _mine == null:
		return
	var wanted: String = _focus_id
	# Selecting the card opens its contract (MissionCards.picked).
	if _mine.select_where(func(meta: Variant) -> bool: return _entry_id(meta) == wanted):
		_focus_id = ""


# ---------------------------------------------------------------------------------------------
# Tab 2 — my contracts (missions I issued)
# ---------------------------------------------------------------------------------------------

func _build_created_page(page: VBoxContainer) -> void:
	_page_created = ServicePage.new()
	_page_created.rows_key = "missions"
	_page_created.load_requested.connect(_load_created)
	var view := _card_master_detail(page, tr("%%SVC_LBL_ISSUED_CONTRACTS"), _page_created)
	_views[2] = view
	# The statuses the service filters on, one chip each. It opens on the running ones: a list of
	# what has been done is a list of what is not to do.
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 8)
	flow.add_theme_constant_override("v_separation", 8)
	for entry: Array in STATUS_ENTRIES:
		var chip := Button.new()
		chip.text = _cap(tr(str(entry[1])))
		chip.focus_mode = Control.FOCUS_NONE
		chip.set_meta(&"status", str(entry[0]))
		ServiceStyle.apply_choice(chip, str(entry[0]) == _created_filter)
		var status: String = str(entry[0])
		chip.pressed.connect(func() -> void:
			_created_filter = status
			_pick_first[2] = true  # another tab of contracts: its first one shows
			for other: Node in flow.get_children():
				ServiceStyle.apply_choice(other as Button, str(other.get_meta(&"status")) == status)
			_created_missions())
		flow.add_child(chip)
	(view["top"] as VBoxContainer).add_child(flow)
	_created = view["list"]
	var contract: VBoxContainer = view["contract"]
	_created.picked.connect(func(meta: Variant) -> void: _open_mission_meta(meta, contract))



# ---------------------------------------------------------------------------------------------
# Tab 3 — new contract (edit mode, same document shell)
# ---------------------------------------------------------------------------------------------

func _build_create_page(side: VBoxContainer) -> void:
	var card := _document_card()
	var create := VBoxContainer.new()
	create.add_theme_constant_override("separation", 12)

	var eyebrow := _label(tr("%%SVC_LBL_CREATE_MISSION"), ACCENT)
	ServiceStyle.font_of(eyebrow, 13, true)
	create.add_child(eyebrow)
	_create_title = _field(tr("%%SVC_PH_TITLE"), 420.0)
	ServiceStyle.font_of(_create_title, 20, true)
	create.add_child(_label(tr("%%SVC_LBL_TITLE"), DIM))
	create.add_child(_create_title)
	_create_description = _textarea(tr("%%SVC_LBL_DESCRIPTION"), 90.0)
	create.add_child(_create_description)

	var meta := _row(14)
	_create_category = _option_enum(_category_options(), 170.0)
	if _create_category.selected < 0 and _create_category.item_count > 0:
		_create_category.select(0)
	_create_category.item_selected.connect(func(_i: int) -> void: _on_category_changed(_i))
	_create_visibility = _option_enum(VISIBILITY_ENTRIES, 150.0)
	if _create_visibility.selected < 0 and _create_visibility.item_count > 0:
		_create_visibility.select(0)
	_create_visibility.item_selected.connect(func(_i: int) -> void: _update_corp_field())
	_escrow_caption = _label(tr("%%SVC_LBL_ESCROW"), DIM)
	_create_escrow = _option_enum(ESCROW_ENTRIES, 170.0)
	if _create_escrow.selected < 0 and _create_escrow.item_count > 0:
		_create_escrow.select(0)
	_create_amount = _number_field(tr("%%SVC_PH_REWARD"), 110.0)
	_create_max = _number_field(tr("%%SVC_LBL_MAX_ASSIGNEES"), 80.0)
	meta.add_child(_label(tr("%%SVC_LBL_CATEGORY"), DIM))
	meta.add_child(_create_category)
	meta.add_child(_label(tr("%%SVC_LBL_VISIBILITY"), DIM))
	meta.add_child(_create_visibility)
	meta.add_child(_escrow_caption)
	meta.add_child(_create_escrow)
	meta.add_child(_label(tr("%%SVC_LBL_REWARD_CREDITS"), DIM))
	meta.add_child(_create_amount)
	meta.add_child(_label(tr("%%SVC_LBL_MAX_ASSIGNEES"), DIM))
	meta.add_child(_create_max)
	create.add_child(meta)
	# Issuer block: the corporation is picked, not typed. Its own row, so the meta line above
	# never has to carry a control this wide.
	_create_corp_row = VBoxContainer.new()
	_create_corp_row.add_theme_constant_override("separation", 6)
	_create_corp_row.add_child(_label(tr("%%SVC_LBL_CORPORATION"), DIM))
	_create_corp_picker = ServiceTargetPicker.new()
	_create_corp_picker.setup(ServiceTargetPicker.Mask.CORPORATIONS, true)
	adopt_field(_create_corp_picker.search_field())
	_create_corp_row.add_child(_create_corp_picker)
	create.add_child(_create_corp_row)

	# Zones: the availability list — no row means the mission is global. Every row owns the
	# fields its kind needs; "my position" prefills the first one from the presence location.
	var zones := VBoxContainer.new()
	zones.add_theme_constant_override("separation", 8)
	_create_zones = VBoxContainer.new()
	_create_zones.add_theme_constant_override("separation", 8)
	zones.add_child(_create_zones)
	var zone_actions := _row()
	_action_button(zone_actions, tr("%%SVC_ACT_ADD_ZONE"), func() -> void: _new_zone_row())
	_action_button(zone_actions, tr("%%SVC_ACT_ZONE_MINE"), func() -> void: _use_my_position())
	zones.add_child(zone_actions)
	create.add_child(_titled(tr("%%SVC_LBL_ZONES"), zones))
	create.add_child(_rule())

	# Clauses: objectives then prerequisites, each with its decomposed sentence.
	_create_objectives = VBoxContainer.new()
	_create_objectives.add_theme_constant_override("separation", 8)
	create.add_child(_titled(tr("%%SVC_LBL_OBJECTIVES"), _create_objectives))
	_action_button(create, tr("%%SVC_ACT_ADD_OBJECTIVE"), func() -> void: _add_objective_row())

	_create_prereqs = VBoxContainer.new()
	_create_prereqs.add_theme_constant_override("separation", 8)
	create.add_child(_titled(tr("%%SVC_LBL_PREREQUISITES"), _create_prereqs))
	_action_button(create, tr("%%SVC_ACT_ADD_PREREQ"), func() -> void: _add_prereq_row())

	create.add_child(_rule())
	var submit := _row()
	_action_button(submit, tr("%%SVC_ACT_VALIDATE"), func() -> void: _validate_spec())
	_primary_button(submit, tr("%%SVC_ACT_CREATE_MISSION"), func() -> void: _create())
	create.add_child(submit)

	card.add_child(create)
	side.add_child(card)


# ---------------------------------------------------------------------------------------------
# List loading
# ---------------------------------------------------------------------------------------------

func refresh() -> void:
	if not _begin_refresh():
		return
	if _catalog.is_empty():
		await _load_catalog()
	# The place pickers and the zone rows draw from one shared list of the caller's POIs; the goods
	# pickers from the market catalogue. Both are fetched once and reused, so a builder that opens
	# six clauses costs one round trip between them rather than twelve.
	await MissionPoiCache.ensure_loaded()
	await _load_goods()
	for row: Dictionary in _objective_rows:
		for entry: Dictionary in row.get("params_widgets", []):
			var control: Variant = entry.get("control")
			if control is MissionPlacePicker:
				(control as MissionPlacePicker).refresh_list()
			elif control is GoodTypePicker:
				(control as GoodTypePicker).fill(_goods)
	for row: Dictionary in _zone_rows:
		var zone_picker: Variant = row.get("poi")
		if zone_picker is MissionPlacePicker:
			(zone_picker as MissionPlacePicker).refresh_list()
	# The mission open in "My missions" opens again on the fresh list: its progress is what changed.
	if _focus_id == "":
		_focus_id = _selected_mine_id()
		_refocus = _focus_id != ""
	await _load_mine()
	await _load_created()
	_end_refresh()


## The id of the mission selected in "My missions", "" when none is.
func _selected_mine_id() -> String:
	return _entry_id(_mine.selected_meta()) if _mine != null else ""


## The mission id of a list meta: a mission dict, or a {mission, assignment} entry of My missions.
static func _entry_id(meta: Variant) -> String:
	if not (meta is Dictionary):
		return ""
	var mission: Variant = (meta as Dictionary).get("mission")
	if mission is Dictionary:
		return str((mission as Dictionary).get("id", ""))
	return str((meta as Dictionary).get("id", ""))


## The catalogue feeds every dynamic dropdown; on failure the hardcoded lists stay in place.
func _load_catalog() -> void:
	var result: Dictionary = await PlayerServices.mission_kinds()
	if bool(result.get("ok", false)) and result.get("data") is Dictionary:
		_catalog = result.get("data")
		_fill_options(_create_category, _category_options())
		for row: Dictionary in _objective_rows:
			_refill_row(row)
		for row: Dictionary in _prereq_rows:
			_refill_row(row)
	else:
		_say(tr("%%SVC_MSG_NO_CATALOG") + " " + HttpClient.describe_error(result), WARN)


## New filters ask a new question: back to the first window, which loads it.
func _browse_missions() -> void:
	_page_browse.reset()


func _load_browse() -> void:
	var at: int = _page_browse.offset
	var result: Dictionary = await PlayerServices.missions_list(
			_enum_value(_filter_status), _enum_value(_kind), _enum_value(_category),
			"", "", _enum_value(_visibility), _page_browse.limit, at)
	if _land(_page_browse, at, result):
		_fill_missions_list(_page_browse, 0, result, tr("%%SVC_MSG_NO_MISSIONS"))


func _created_missions() -> void:
	_page_created.reset()


## My own contracts: the creator's management view, which lists them whatever their visibility or
## issuer. Filtering the catalogue by issuerId never found them — a player mission leaves issuerId
## null and records the creator under createdBy, and a corporation-issued one names the corporation.
func _load_created() -> void:
	var at: int = _page_created.offset
	var result: Dictionary = await PlayerServices.missions_created(_created_filter, _page_created.limit, at)
	if _land(_page_created, at, result):
		_fill_missions_list(_page_created, 2, result, tr("%%SVC_MSG_NO_CREATED"), true)


func _load_mine() -> void:
	var at: int = _page_mine.offset
	# The contracts of the tab chosen: running, done, or stopped (given up, expired, failed).
	var result: Dictionary = await PlayerServices.my_missions(str(MINE_TABS[_mine_tab][1]), _page_mine.limit, at)
	if _land(_page_mine, at, result):
		_apply_mine(_page_mine, result)
	await _load_invitations()


## The invitations to join a mission a friend or my group took: one line each, Join / Decline.
func _load_invitations() -> void:
	var result: Dictionary = await PlayerServices.mission_invitations()
	_clear_children(_invites_box)
	var data: Variant = result.get("data")
	var rows: Variant = data.get("invitations") if data is Dictionary else null
	if not (rows is Array) or (rows as Array).is_empty():
		return
	_invites_box.add_child(_label(tr("%%SVC_LBL_MISSION_INVITATIONS"), ServiceStyle.ACCENT))
	for row: Variant in rows:
		if not (row is Dictionary):
			continue
		var invitation: Dictionary = row.get("invitation") if row.get("invitation") is Dictionary else {}
		var mission: Dictionary = row.get("mission") if row.get("mission") is Dictionary else {}
		var id := str(invitation.get("id", ""))
		var line := _row()
		line.add_child(_label(ServiceTypes.dash(mission.get("title")), ServiceStyle.TEXT))
		_action_button(line, tr("%%SVC_ACT_JOIN"), func() -> void: _answer_invitation(id, true))
		_action_button(line, tr("%%SVC_ACT_DECLINE"), func() -> void: _answer_invitation(id, false))
		_invites_box.add_child(line)


func _answer_invitation(invitation_id: String, join: bool) -> void:
	var result: Dictionary
	if join:
		result = await PlayerServices.mission_join(invitation_id)
	else:
		result = await PlayerServices.mission_decline(invitation_id)
	if _report(result, tr("%%SVC_MSG_MISSION_JOINED") if join else tr("%%SVC_MSG_INVITATION_DECLINED")):
		await _load_mine()


static func _clear_children(box: Node) -> void:
	for child: Node in box.get_children():
		box.remove_child(child)
		child.queue_free()


## Shared loader for the two mission-dict lists (browse + created), into segment [param segment]'s
## cards. [param own] marks every row as the player's contract: true for "My contracts", where the
## server has already done the selecting. The ids are recorded because the CATALOGUE needs them later
## and has no way to ask for them: a card of the catalogue whose contract the player raised gets its
## title in amber ([method _is_mine], or seen in "My contracts").
func _fill_missions_list(page: ServicePage, segment: int, result: Dictionary,
		empty_text: String, own: bool = false) -> void:
	var view: Dictionary = _views[segment]
	var list: MissionCards = view["list"]
	list.clear_cards()
	(view["left"] as ServicePanel.Card).set_count("")
	if not bool(result.get("ok", false)):
		_set_list_empty(view, tr("%%SVC_MSG_ERROR_PREFIX"), str(result.get("error", "")))
		return
	var rows: Array = page.rows(result)
	if own:
		_created_rows = rows
	for mission: Dictionary in rows:
		if own:
			_record_mine(mission)
		# Its time: how long it gives once taken (or when the offer ends).
		var time_line := MissionTile.deadline_line(mission, Time.get_unix_time_from_system())
		list.add_card(_mission_card(mission, time_line, own or _is_mine(mission) or _mine_ids.has(str(mission.get("id", "")))),
				mission)
	(view["left"] as ServicePanel.Card).set_count(str(page.total) if page.total > 0 else "")
	if rows.is_empty():
		if own:
			_set_list_empty(view, empty_text, tr("%%SVC_EMPTY_CREATED_TEXT"), tr("%%SVC_ACT_CREATE_CONTRACT"),
					func() -> void: goto_segment(3))
		else:
			_set_list_empty(view, empty_text)
	else:
		_set_list_empty(view, "")
	if own:
		# The contracts the player raised name their own places: the chart tells them apart from
		# the ones the player took on.
		_classify_mission_pois()
	_pick_first_card(segment, list)


## Pick the first card of [param list] (segment [param segment]) when it is to (_pick_first), nothing being
## selected yet: its contract opens beside it.
func _pick_first_card(segment: int, list: MissionCards) -> void:
	if not bool(_pick_first.get(segment, false)) or list.card_count() == 0:
		return
	_pick_first[segment] = false
	if list.selected_meta() == null:
		list.select(0)


## Ids of contracts the player raised, learned whenever a list of them has been read.
func _record_mine(mission: Dictionary) -> void:
	_mine_ids[str(mission.get("id", ""))] = true


## The empty titles of "My missions", by tab (MINE_TABS order).
const MINE_EMPTY: Array = ["%%SVC_HOME_NO_MISSIONS", "%%SVC_MISSIONS_NONE_DONE", "%%SVC_MISSIONS_NONE_STOPPED"]


func _apply_mine(page: ServicePage, result: Dictionary) -> void:
	var view: Dictionary = _views[1]
	_mine.clear_cards()
	(view["left"] as ServicePanel.Card).set_count("")
	if not bool(result.get("ok", false)):
		_mine_rows = []
		_set_list_empty(view, tr("%%SVC_MSG_ERROR_PREFIX"), str(result.get("error", "")))
		return
	_mine_rows = page.rows(result)
	for entry: Dictionary in _mine_rows:
		var mission: Dictionary = entry.get("mission") if entry.get("mission") is Dictionary else {}
		var assignment: Variant = entry.get("assignment")
		# In progress says it in its tab; Done and Stopped name which end each one had.
		var status := ServiceTypes.mission_status_label((assignment as Dictionary).get("status")) \
				if assignment is Dictionary and _mine_tab != 0 else ""
		if _mine_tab == 0:  # in progress: the time left to the player's own deadline
			status = MissionTile.deadline_line(mission, Time.get_unix_time_from_system(), assignment)
		var progress: Dictionary = entry.get("progress") if entry.get("progress") is Dictionary else {}
		_mine.add_card(_mission_card(mission, _cap(status), false, progress), entry)
	(view["left"] as ServicePanel.Card).set_count(str(page.total) if page.total > 0 else "")
	if _mine_rows.is_empty():
		# No button: a mission is taken at a town hall's kiosk, not from the DataPad.
		_set_list_empty(view, tr(str(MINE_EMPTY[_mine_tab])),
				tr("%%SVC_HOME_NO_MISSIONS_TEXT") if _mine_tab == 0 else tr("%%SVC_MISSIONS_NONE_DONE_TEXT"))
	else:
		_set_list_empty(view, "")
	_classify_mission_pois()
	_select_focus()
	if _refocus and _mine.selected_meta() == null:
		# The mission that was open left this tab (finished, given up): its contract goes too, and the
		# first one left opens (playtest 2026-11-10: a finished mission stayed on show).
		_close_mine_contract()
	_refocus = false
	_pick_first_card(1, _mine)


# ---------------------------------------------------------------------------------------------
# Read-only contract
# ---------------------------------------------------------------------------------------------

## Selection handlers: the mission id of the picked row, rendered in that segment's contract box.
func _open_mission_meta(meta: Variant, contract: VBoxContainer) -> void:
	var mission_id := _entry_id(meta)
	if mission_id != "":
		await _open_contract(contract, mission_id)


## Empty a contract box back to its "select a mission" line, its share popover closed.
func _reset_contract(box: VBoxContainer) -> void:
	_close_popover(box)
	_clear_contract(box)
	box.add_child(_empty_state("", tr("%%SVC_MSG_SELECT_MISSION_DETAIL")))


## Load one mission and render it as a document in [param box].
func _open_contract(box: VBoxContainer, mission_id: String) -> void:
	# Every caller comes here after the services answered, and the answer is waited for again below: the
	# card this box belongs to may have been rebuilt meanwhile (a refresh, another tab), the box freed.
	if not is_instance_valid(box):
		return
	_close_popover(box)
	_clear_contract(box)
	var result: Dictionary = await PlayerServices.mission_get(mission_id)
	if not is_instance_valid(box):
		return
	if not bool(result.get("ok", false)):
		box.add_child(_label(HttpClient.describe_error(result), WARN))
		return
	if not (result.get("data") is Dictionary):
		box.add_child(_label(tr("%%SVC_MSG_UNEXPECTED"), WARN))
		return
	var data: Dictionary = result.get("data")
	var mission: Dictionary = data.get("mission", {}) if data.get("mission") is Dictionary else {}
	# The contract names its places, and the client has to remember them: a list of contracts does
	# not carry their objectives, so this is the only place the whole of one is ever read.
	_remember_contract_pois(mission_id, mission)
	box.add_child(_contract_document(mission_id, mission, data, box))


## The points a contract names, remembered by contract id.
##
## A contract's place dies with the contract, and the client is the one that has to forget it: the
## service sweeps the point, and the cache must stop offering it. The objectives are read when the
## contract is opened — a list of contracts carries its zones, not its clauses.
var _contract_pois: Dictionary = {}


func _remember_contract_pois(mission_id: String, mission: Dictionary) -> void:
	var ids: Array = []
	for objective: Dictionary in mission.get("objectives", []):
		var params: Variant = objective.get("params")
		if not (params is Dictionary):
			continue
		for field: String in ["zone", "source"]:
			var place: Variant = (params as Dictionary).get(field)
			if not (place is Dictionary):
				continue
			var poi_id := str((place as Dictionary).get("poiId", ""))
			if poi_id != "" and not ids.has(poi_id):
				ids.append(poi_id)
	if ids.is_empty():
		return
	_contract_pois[mission_id] = ids


## The points a mission names, as far as the client can see them: the availability zones' and the
## objectives' targets, plus whatever a contract the player opened has told us.
static func _poi_ids_of(mission: Dictionary) -> Array:
	return MissionPoiCache.poi_ids_of(mission)


## Is this contract over? A contract that is completed, cancelled or expired has said everything it
## had to say, and the place it named is gone with it.
static func _is_closed_status(status: String) -> bool:
	return status in ["completed", "partially_completed", "cancelled", "expired", "abandoned", "failed"]


## Tell the cache what the missions naming its points are: the ones the player created, the ones
## they hold, and the contracts that are over.
##
## Run whenever the contracts are loaded: a contract's place dies with the contract, and the chart
## tells the two kinds of live contract apart — a delivery point of your own making and one you took
## on are not the same thing.
func _classify_mission_pois() -> void:
	var created: Array = []
	var accepted: Array = []
	var closed: Array = []
	for entry: Variant in _mine_rows:
		if not (entry is Dictionary):
			continue
		var mission: Variant = (entry as Dictionary).get("mission")
		if not (mission is Dictionary):
			continue
		var assignment: Variant = (entry as Dictionary).get("assignment")
		var status := str((assignment as Dictionary).get("status", "")) \
				if assignment is Dictionary else ""
		var ids: Array = _poi_ids_of(mission as Dictionary)
		ids.append_array(_contract_pois.get(str((mission as Dictionary).get("id", "")), []))
		if _is_closed_status(status):
			closed.append_array(ids)
		elif _mine_tab == 0:
			accepted.append_array(ids)
	if _mine_tab != 0:
		# Done or Stopped on show: the missions held are not in the list, keep what is known of them.
		accepted = MissionPoiCache.accepted_ids()
	for mission: Variant in _created_rows:
		if not (mission is Dictionary):
			continue
		var ids: Array = _poi_ids_of(mission as Dictionary)
		ids.append_array(_contract_pois.get(str((mission as Dictionary).get("id", "")), []))
		if _is_closed_status(str((mission as Dictionary).get("status", ""))):
			closed.append_array(ids)
		else:
			created.append_array(ids)
	MissionPoiCache.set_mission_roles(created, accepted, closed)
	# The places the live contracts point at, fetched when the client does not have them: the chart
	# is asked to show where the missions point, and a place nobody can name is a place nobody finds.
	await _fetch_contract_pois(created + accepted)


## The points the contracts name, fetched when this session does not hold them.
##
## A mission's point is invisible to the list of the caller's own points — the service does not
## list it — so the only way to have it on the chart is to go and get it. A point the player cannot
## read is simply not fetched: the service says so, and the contract's clause says it too.
func _fetch_contract_pois(ids: Array) -> void:
	for poi_id: String in ids:
		if poi_id == "" or MissionPoiCache.has(poi_id):
			continue
		var result: Dictionary = await PlayerServices.poi_get(poi_id)
		if not bool(result.get("ok", false)):
			continue
		var data: Variant = result.get("data")
		if data is Dictionary:
			MissionPoiCache.add(data as Dictionary, MissionPoiCache.ORIGIN_CONTRACT)


## The read-only contract: header + stamp, meta block, description, prerequisites, numbered
## objective clauses, footer actions. Every action captures the mission id and [param contract], so
## the contract re-renders in place after a mutation.
func _contract_document(mission_id: String, mission: Dictionary, data: Dictionary,
		contract: VBoxContainer) -> Control:
	var card := _document_card(false)
	var doc := VBoxContainer.new()
	doc.add_theme_constant_override("separation", 22)
	doc.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	# Header: the type tag over the title, the status stamp at the end.
	var header := _row(16)
	var heading := VBoxContainer.new()
	heading.add_theme_constant_override("separation", 10)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var tags := _row(10)
	tags.add_child(_tag(ServiceTypes.mission_kind_label(mission.get("kind"))))
	tags.add_child(_tag("·", ServiceStyle.LINE_HOVER))
	tags.add_child(_tag(ServiceTypes.mission_category_label(mission.get("category")), ServiceStyle.MUTED))
	heading.add_child(tags)
	var title := _label(ServiceTypes.dash(mission.get("title")), ServiceStyle.TEXT)
	ServiceStyle.font_of(title, 26, true)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.add_child(title)
	header.add_child(heading)
	var stamp := _status_pill(str(mission.get("status", "")))
	stamp.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	header.add_child(stamp)
	doc.add_child(header)

	# The four facts, as cards: reward, issuer, crew, zone.
	var rewards: Variant = mission.get("rewards")
	if rewards == null:
		rewards = mission.get("reward")
	var assignment: Dictionary = data.get("assignment") if data.get("assignment") is Dictionary else {}
	var facts := GridContainer.new()
	facts.columns = 4
	facts.add_theme_constant_override("h_separation", 14)
	facts.add_theme_constant_override("v_separation", 14)
	facts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	facts.add_child(_stat_card(tr("%%SVC_MISSION_CAP_REWARD"), ServiceTypes.rewards_text(rewards),
			tr("%%SVC_MISSION_REWARD_WHEN"), ServiceStyle.ACCENT, 20))
	# Who funded the escrow — absent on missions created before escrowPayerType existed.
	var payer := ServiceTypes.escrow_payer_text(mission)
	if payer != "":
		payer = tr("%%SVC_FMT_MISSION_DETAIL_ESCROW") % payer
	facts.add_child(_stat_card(tr("%%SVC_MISSION_CAP_ISSUER"), ServiceTypes.issuer_text(mission), payer,
			ServiceStyle.TEXT, 18))
	# Who takes part (a shared mission): its participants are shown to its participants only.
	var participants: Variant = data.get("participants")
	var taken: int = (participants as Array).size() if participants is Array else 0
	facts.add_child(_stat_card(tr("%%SVC_MISSION_CAP_CREW"),
			tr("%%SVC_FMT_MISSION_CREW") % [taken, ServiceTypes.num(mission.get("maxAssignees"))],
			ServiceTypes.participants_text(participants), ServiceStyle.TEXT, 18))
	# Availability zones — an empty list is the service's "global" mission.
	var zones: Variant = mission.get("zones")
	facts.add_child(_stat_card(tr("%%SVC_MISSION_CAP_ZONE"),
			ServiceTypes.zones_text(zones if zones is Array else []), "", ServiceStyle.TEXT, 18))
	doc.add_child(facts)
	# The reward once it is paid; a running assignment says nothing here (its status is the stamp above).
	var paid := ServiceTypes.assignment_line(assignment)
	if paid != "":
		doc.add_child(_label(paid, DIM))
	# Its time: the time left once taken, else the time it gives (playtest 2026-11-09).
	doc.add_child(_label(MissionTile.deadline_line(mission, Time.get_unix_time_from_system(), assignment),
			ServiceStyle.ACCENT))

	# Description.
	var described: Variant = mission.get("description")
	var description := "" if described == null else str(described).strip_edges()  # null: none, not "<null>"
	if description != "":
		var body := _label(description, ServiceStyle.TEXT_2)
		body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		doc.add_child(_titled(tr("%%SVC_LBL_DESCRIPTION"), body))

	# Prerequisites.
	var prereqs: Variant = mission.get("prerequisites")
	if prereqs is Array and not (prereqs as Array).is_empty():
		var list := VBoxContainer.new()
		list.add_theme_constant_override("separation", 4)
		for prereq: Variant in prereqs:
			if prereq is Dictionary:
				var entry := _kind_entry("prerequisiteKinds", str((prereq as Dictionary).get("kind", "")))
				var line := _label(ServiceTypes.prerequisite_line(prereq,
						str(entry.get("name", ""))), ServiceStyle.TEXT)
				line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				list.add_child(line)
		doc.add_child(_titled(tr("%%SVC_LBL_PREREQUISITES"), list))

	# The objectives, as a timeline: done, the one under way, those to come.
	var items: Variant = data.get("objectives")
	var clauses: Array = (items as Array).filter(func(o: Variant) -> bool: return o is Dictionary) \
			if items is Array else []
	var current: int = clauses.size()
	for i: int in range(clauses.size()):
		if str((clauses[i] as Dictionary).get("status", "")) != "completed":
			current = i
			break
	var objectives := VBoxContainer.new()
	objectives.add_theme_constant_override("separation", 6)
	objectives.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i: int in range(clauses.size()):
		objectives.add_child(_objective_clause(mission_id, contract, mission, clauses[i], i + 1,
				i < current, i == current))
	if clauses.is_empty():
		objectives.add_child(_label(tr("%%SVC_MSG_NO_OBJECTIVES"), DIM))
	var objectives_head := _row(12)
	objectives_head.add_child(_subheading(tr("%%SVC_LBL_OBJECTIVES")))
	if not clauses.is_empty():
		objectives_head.add_child(_label(tr("%%SVC_FMT_MISSION_STEP_OF") % [
				mini(current + 1, clauses.size()), clauses.size()], DIM))
	var objectives_box := VBoxContainer.new()
	objectives_box.add_theme_constant_override("separation", 10)
	objectives_box.add_child(objectives_head)
	objectives_box.add_child(objectives)
	doc.add_child(objectives_box)

	doc.add_child(_rule())
	doc.add_child(_contract_actions(mission_id, mission, assignment, contract, clauses,
			clauses[current] if current < clauses.size() else {}, ServiceTypes.turn_in_preview(data)))
	card.add_child(doc)
	return card


## The point of interest an objective names, as {id, name}, or {} when it names none.
##
## `zone` before `source`: a transport carries both a departure and an arrival, and only the arrival
## is "where this clause happens". The keys are the ones the service documents for the objective
## kinds (visit, deliver_material, transport, transport_passenger) — see
## docs/MISSION_PLACE_FRAME.md §1.3 — read rather than guessed from the sentence, which is written
## by the service and may say anything.
##
## The name is resolved here so the clause reads as a place, not as a uuid: [method MissionPoiCache]
## holds the player's own points, which covers every mission the player can build or has taken from
## themselves. A point belonging to someone else's contract is simply not known by name yet — the
## chart fetches it on the click, and the link says what it is rather than what it is called.
##
## A repair (the simulator's breakdowns) has no params: its place is `locationTo` -- the village's point
## (`poiUuid`) -- and its `payload.machineId` names the broken machine, returned as "machine" so the
## chart frames the machine itself when it is loaded around the player.
static func _objective_poi(objective: Dictionary) -> Dictionary:
	var params: Variant = objective.get("params")
	for field: String in ["zone", "source"]:
		var place: Variant = (params as Dictionary).get(field) if params is Dictionary else null
		if not (place is Dictionary):
			continue
		var poi_id := str((place as Dictionary).get("poiId", ""))
		if poi_id != "":
			var name := _poi_name_of(poi_id)
			if name == "":
				name = location_name(objective.get("locationTo" if field == "zone" else "locationFrom"))
			return {"id": poi_id, "name": name, "machine": ""}
	var to: Variant = objective.get("locationTo")
	if to is Dictionary and to.get("poiUuid") != null and str(to.get("poiUuid")) != "":
		var payload: Variant = objective.get("payload")
		var machine := str(payload.get("machineId")) if payload is Dictionary and payload.get("machineId") != null else ""
		return {"id": str(to.get("poiUuid")), "name": location_name(to), "machine": machine}
	return {}


## Show a mission's place on the chart ([param request], MissionLocate.request's): through PlayerServices,
## the kiosk's own path, so both screens show the same place the same way. An inspection's zone is
## previewed first (MissionSites), to be drawn on a mission not taken yet as on one held; a mission
## without one leaves the preview alone (a kiosk's sheet may be showing its own).
func _show_place(request: Dictionary) -> void:
	if not MissionSites.sites_of(request.get("objectives")).is_empty():
		MissionSites.preview(request.get("objectives"), str(request.get("mission_id", "")))
	PlayerServices.locate_requested.emit(request)


## The name a mission's location carries ({village, name}, as the simulator writes it): "F0001 · CargoDepot_2",
## the village alone or the place alone when only one is known, "" when neither. A warehouse is no POI
## of the player's (MissionPoiCache), so this is the only name it has on the DataPad.
static func location_name(location: Variant) -> String:
	return MissionLocate.place_name(location)


static func _poi_name_of(poi_id: String) -> String:
	for poi: Dictionary in MissionPoiCache.entries():
		if str(poi.get("id", "")) == poi_id:
			return MissionPoiCache.label_of(poi)
	return ""


## A word you can click, inside a sentence that is otherwise not clickable. Flat, so it takes no room
## beside the objective — a boxed button per clause would outweigh the clause it points at — and
## lit on hover, which is the one thing on screen that says "this word goes somewhere". That is the
## rest of the terminal's own answer to the same question (ServiceStyle.apply_button), so the link
## reads as part of the same screen rather than as a borrowed control.
##
## The point it names is not always one the player can read: a contract taken from someone else
## carries a place of theirs, and the service decides who may see it. The chart fetches the point on
## the click, and says so plainly when it cannot be shown.
func _poi_link(text: String, poi_id: String, machine_id: String = "") -> Button:
	var button := Button.new()
	button.text = text
	button.add_theme_stylebox_override("normal", ServiceStyle.flat(Color.TRANSPARENT,
			ServiceStyle.RADIUS_SMALL, Color.TRANSPARENT, 0, 6.0, 4.0))
	button.add_theme_stylebox_override("hover", ServiceStyle.flat(ServiceStyle.ACCENT_SOFT,
			ServiceStyle.RADIUS_SMALL, Color.TRANSPARENT, 0, 6.0, 4.0))
	button.add_theme_stylebox_override("pressed", ServiceStyle.flat(ServiceStyle.ACCENT_SOFT,
			ServiceStyle.RADIUS_SMALL, Color.TRANSPARENT, 0, 6.0, 4.0))
	button.add_theme_stylebox_override("focus", ServiceStyle.flat(Color.TRANSPARENT,
			ServiceStyle.RADIUS_SMALL, ServiceStyle.ACCENT, 1, 6.0, 4.0))
	button.add_theme_color_override("font_color", ServiceStyle.ACCENT)
	button.add_theme_color_override("font_hover_color", ServiceStyle.ACCENT_HOVER)
	button.add_theme_color_override("font_pressed_color", ServiceStyle.ACCENT_PRESSED)
	button.add_theme_color_override("font_focus_color", ServiceStyle.ACCENT_HOVER)
	# The sentence's own size, so the word does not grow when it becomes a control.
	ServiceStyle.font_of(button, 15)
	button.tooltip_text = tr("%%SVC_TIP_SHOW_POI_ON_CHART")
	# This clause's own place, the one the word names -- not the mission's step under way.
	var target := MissionLocate.make(MissionLocate.WHY_DELIVER, poi_id, machine_id, Vector3.ZERO, "", text, "")
	button.pressed.connect(func() -> void: _show_place({"targets": [target]}))
	return button


## One numbered objective clause of the timeline: its disc (a tick once done, amber while it is the
## step under way), the sentence, where it happens, and — on the step under way — its measure over a
## progress bar, the evaluation badge and, on my own contracts, the issuer confirmation button.
func _objective_clause(mission_id: String, contract: VBoxContainer, mission: Dictionary,
		objective: Dictionary, index: int, done: bool = false, current: bool = false) -> Control:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", ServiceStyle.flat(
			Color("#1A1F2B") if current else Color.TRANSPARENT, ServiceStyle.RADIUS,
			Color("#3A3220") if current else Color.TRANSPARENT, 1, 18.0, 14.0))
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var line := _row(18)
	card.add_child(line)

	var disc := PanelContainer.new()
	disc.custom_minimum_size = Vector2(38, 38)
	disc.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var disc_bg: Color = ServiceStyle.ACCENT if current else (ServiceStyle.GOOD_SOFT if done else Color("#141922"))
	disc.add_theme_stylebox_override("panel", ServiceStyle.flat(disc_bg, 19,
			ServiceStyle.ACCENT if current else ServiceStyle.LINE_2, 1))
	var number := _label("✓" if done else str(index),
			ServiceStyle.ON_ACCENT if current else (ServiceStyle.GOOD if done else ServiceStyle.MUTED))
	ServiceStyle.font_of(number, ServiceStyle.SIZE_SMALL, true)
	number.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	number.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	disc.add_child(number)
	line.add_child(disc)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(box)

	var top := _row(12)
	var sentence := _label(ServiceTypes.dash(objective.get("title")),
			ServiceStyle.TEXT if current else ServiceStyle.done_colour(done, ServiceStyle.TEXT_2))
	ServiceStyle.font_of(sentence, 17, true)
	sentence.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sentence.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(sentence)
	if current:
		var now := PanelContainer.new()
		now.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		now.add_theme_stylebox_override("panel", ServiceStyle.flat(Color("#3A2C0E"), 5,
				Color.TRANSPARENT, 0, 10.0, 3.0))
		now.add_child(_tag(tr("%%SVC_MISSION_CURRENT_STEP"), ServiceStyle.ACCENT))
		top.add_child(now)
	box.add_child(top)

	# Where this clause happens, as a word that takes you there. A clause you cannot locate is a
	# sentence about somewhere you have never seen, which is the difference between a contract you
	# can take and one you can only hope about.
	#
	# A point of a contract that is OVER is a point that is gone: the service sweeps it with the
	# contract, so the name is all that is left, and it is not a link to anywhere.
	var poi := _objective_poi(objective)
	if not poi.is_empty():
		var where := _row(4)
		where.add_child(_label(tr("%%SVC_LBL_AT"), DIM))
		var poi_name := str(poi["name"])
		var poi_id := str(poi["id"])
		if MissionPoiCache.is_closed(poi_id):
			where.add_child(_label(
					poi_name if poi_name != "" else tr("%%SVC_LBL_POI"), ServiceStyle.TEXT_2))
		else:
			where.add_child(_poi_link(
					poi_name if poi_name != "" else tr("%%SVC_LBL_POI"), poi_id, str(poi.get("machine", ""))))
		box.add_child(where)

	if current:
		for step: String in ServiceTypes.transport_steps(objective):
			box.add_child(_label(step, ServiceStyle.step_colour(step, ServiceStyle.ACCENT)))
	# The measure: on the step under way, over its bar; on the others, a quiet line.
	var target: int = ServiceTypes.num(objective.get("targetQuantity"))
	if current and target > 0:
		var measure := VBoxContainer.new()
		measure.add_theme_constant_override("separation", 6)
		measure.custom_minimum_size = Vector2(420, 0)
		measure.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		var figures := _row(10)
		var progress := _label(_objective_progress(objective), ServiceStyle.TEXT_2)
		progress.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		figures.add_child(progress)
		measure.add_child(figures)
		measure.add_child(_progress_bar(
				float(ServiceTypes.num(objective.get("currentProgress"))) / float(target)))
		box.add_child(measure)
	elif not done:
		box.add_child(_label(_objective_progress(objective), DIM))

	var footer := _row(10)
	var entry := _kind_entry("objectiveKinds", str(objective.get("type", "")))
	var evaluation := str(entry.get("evaluation", ""))
	if evaluation != "" and not done:
		var badge := _label(ServiceTypes.evaluation_label(evaluation), ServiceStyle.HINT)
		ServiceStyle.font_of(badge, 12)
		footer.add_child(badge)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(spacer)
	if _can_confirm(mission, objective):
		var confirm := _action_button(footer, tr("%%SVC_ACT_CONFIRM_OBJECTIVE"),
				func() -> void: _confirm(mission_id, str(objective.get("id", "")), contract))
		ServiceStyle.apply_button(confirm, true)
	if footer.get_child_count() > 1:
		box.add_child(footer)
	return card


## "2/5 units · in progress" — language-neutral numbers, localized objective status.
func _objective_progress(objective: Dictionary) -> String:
	var unit: Variant = objective.get("unit")
	var progress := "%s / %s" % [ServiceTypes.quantity_text(ServiceTypes.num(objective.get("currentProgress")), unit),
			ServiceTypes.quantity_text(ServiceTypes.num(objective.get("targetQuantity")), unit)]
	return progress + " · " + ServiceTypes.objective_status_label(objective.get("status"))


## Confirm only on my own open contract, for an issuer-evaluated objective not yet completed.
##
## "Mine" is the CREATOR, not the issuer: a mission I raised leaves issuerId null and records me
## under createdBy, and filtering on issuerId is exactly what left "My contracts" empty forever.
## A corporation-issued contract names the corporation as its issuer, so issuerId still counts.
func _can_confirm(mission: Dictionary, objective: Dictionary) -> bool:
	if not _is_mine(mission):
		return false
	var status := str(mission.get("status", ""))
	if status != "available" and status != "active":
		return false
	if str(objective.get("status", "")) == "completed":
		return false
	var entry := _kind_entry("objectiveKinds", str(objective.get("type", "")))
	return str(entry.get("evaluation", "")) == "issuer"


## Ids of the player's own contracts, from "My contracts" (see [method _record_mine]).
var _mine_ids: Dictionary = {}


## Whether the caller is the one who raised [param mission] — by creation (a player contract) or by
## issuance (a corporation contract). One question, answered the two ways the service records it.
func _is_mine(mission: Dictionary) -> bool:
	var me := PlayerServices.player_id()
	if me == "":
		return false
	if str(mission.get("createdBy", "")) == me:
		return true
	return str(mission.get("issuerId", "")) == me


func _confirm(mission_id: String, objective_id: String, contract: VBoxContainer) -> void:
	if _report(await PlayerServices.mission_confirm(mission_id, objective_id),
			tr("%%SVC_MSG_OBJECTIVE_CONFIRMED")):
		await _open_contract(contract, mission_id)


## "Show <place> on the chart" for [param mission] (with its [param objectives], the service's), added to
## [param row]: the places the kiosk's Locate shows, in the same order (MissionLocate) -- the step under
## way's first, so a hauling mission shows its source warehouse until the goods are loaded, its
## destination after. null when the mission names no place, or only points gone with a contract that is
## over (_reachable_targets).
func _locate_button(row: Control, mission: Dictionary, objectives: Array) -> Button:
	var request := MissionLocate.request(mission, objectives)
	var targets: Array = _reachable_targets(request["targets"])
	if targets.is_empty():
		return null
	request["targets"] = targets
	var first: Dictionary = targets[0]
	# A repair's place is a machine, not the village its mission names: "Show M0001" promised the village
	# (playtest 2026-11-12).
	var text: String = tr("%%MISSION_LOCATE")
	if str(first["machine"]) == "":
		var name: String = _poi_name_of(str(first["poi"]))
		if name == "":
			name = str(first["name"]) if str(first["name"]) != "" else tr("%%SVC_LBL_POI")
		text = tr("%%SVC_FMT_MISSION_SHOW_ON_CHART") % name
	return _action_button(row, text, func() -> void: _show_place(request))


## The [param targets] (MissionLocate's) the chart can still be sent to: all but those whose only place is
## a point gone with a contract that is over (MissionPoiCache.is_closed). A target that also carries a
## machine or a position keeps them: the chart frames a repair's truck without asking for its village, and
## a closed village took the Locate off every repair raised there (preprod 2026-12-11).
static func _reachable_targets(targets: Array) -> Array:
	return targets.filter(func(t: Dictionary) -> bool:
		return str(t["poi"]) == "" or not MissionPoiCache.is_closed(str(t["poi"])) \
				or str(t["machine"]) != "" or not (t["position"] as Vector3).is_zero_approx())


## Footer: contextual lifecycle actions + the group share line.
##
## [param objectives] are the mission's (the service's): where they send the player is what the locate
## button shows on the chart, the step under way's place first (MissionLocate). [param _current] is the
## objective under way ({} when none). [param turn_in] is what turning it in now would pay
## (ServiceTypes.turn_in_preview).
func _contract_actions(mission_id: String, mission: Dictionary, assignment: Dictionary,
		contract: VBoxContainer, objectives: Array, _current: Dictionary = {}, turn_in: Dictionary = {}) -> Control:
	var actions := VBoxContainer.new()
	actions.add_theme_constant_override("separation", 14)
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var status := str(mission.get("status", ""))
	var assignment_status := str(assignment.get("status", ""))

	# Accept stays on any open mission — the service is the one saying 409 (already assigned,
	# completed, full), exactly like the panel before the rework.
	if status == "available":
		var accept := _row()
		# Where it would send the player, before they take it: as the kiosk's sheet offers it.
		if assignment_status != "active":
			_locate_button(accept, mission, objectives)
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		accept.add_child(spacer)
		ServiceStyle.apply_button(_action_button(accept, tr("%%SVC_ACT_ACCEPT"),
				func() -> void: _accept(mission_id, contract)), true)
		actions.add_child(accept)

	if assignment_status == "active":
		var lifecycle := _row(12)
		ServiceStyle.apply_button_kind(_action_button(lifecycle, tr("%%SVC_ACT_ABANDON"),
				func() -> void: _abandon(mission_id, contract)), ServiceStyle.ButtonKind.DANGER)
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lifecycle.add_child(spacer)
		# The DataPad only CONSULTS a mission that is turned in at a town hall (autoComplete false):
		# the kiosk there validates it, the game server checking it is the right village. Progress is
		# measured by the service (goods put into a warehouse...), never reported by hand.
		if mission.get("autoComplete") == false:
			lifecycle.add_child(_label(tr("%%SVC_LBL_TURN_IN_AT_TOWN_HALL"), DIM))
		# Where the step under way happens, on the chart: the way there.
		var go := _locate_button(lifecycle, mission, objectives)
		if go != null:
			ServiceStyle.apply_button(go, mission.get("autoComplete") == false)
		# Share the mission I took: my group may join it, or one player I pick. Their crates then
		# count for it too, the reward is split equally, and any of us turns it in. The choice is a
		# popover, opened from here: it is not on screen until asked for (the mock-up's Share).
		_action_button(lifecycle, tr("%%SVC_ACT_SHARE_OPEN"),
				func() -> void: _toggle_share(mission_id, contract))
		if mission.get("autoComplete") != false:
			ServiceStyle.apply_button(_action_button(lifecycle, tr("%%SVC_ACT_COMPLETE"),
					func() -> void: _complete(mission_id, contract)), true)
		actions.add_child(lifecycle)
		var partial := _partial_turn_in_row(mission_id, mission, contract, turn_in)
		if partial != null:
			actions.add_child(partial)

	# The share line is the CREATOR's business: handing a contract to a group is a decision about
	# who may take it, and that is not the taker's to make. It also names the group rather than
	# printing the opaque id the service stores.
	if _is_mine(mission):
		actions.add_child(_share_line(mission, mission_id, contract))
	return actions


## The group-sharing line: the group's NAME (or nothing shared yet), over its action.
##
## The name is resolved AFTER the line is built: fetching it would make this a coroutine, and the
## whole contract card is laid out in one synchronous pass. The id stands in until the service
## answers, then the line corrects itself.
func _share_line(mission: Dictionary, mission_id: String, contract: VBoxContainer) -> Control:
	var group_id := str(mission.get("groupId", "")).strip_edges()
	var share := _row()
	if group_id == "":
		share.add_child(_label(tr("%%SVC_LBL_SHARED_GROUP") + " : —", DIM))
		_action_button(share, tr("%%SVC_ACT_SHARE"),
				func() -> void: _share(mission_id, contract))
		return share
	var caption := _label(tr("%%SVC_LBL_SHARED_GROUP") + " : " + group_id, DIM)
	share.add_child(caption)
	_action_button(share, tr("%%SVC_ACT_UNSHARE"),
			func() -> void: _unshare(mission_id, contract))
	_resolve_group_name(group_id, caption)
	return share


## Replace [param caption]'s text with the group's name once the service has answered. The id it
## showed is kept as the fallback, so a lookup that fails leaves the line still saying something.
func _resolve_group_name(group_id: String, caption: Label) -> void:
	var result: Dictionary = await PlayerServices.group_get(group_id)
	if not is_instance_valid(caption):
		return  # the card was closed while the lookup was in flight
	if not bool(result.get("ok", false)) or not (result.get("data") is Dictionary):
		return
	# Not `name`: that is Node's own, and shadowing it is a warning this file has enough of.
	var group_label := str((result.get("data") as Dictionary).get("name", "")).strip_edges()
	if group_label != "":
		caption.text = tr("%%SVC_LBL_SHARED_GROUP") + " : " + group_label


func _accept(mission_id: String, contract: VBoxContainer) -> void:
	if _report(await PlayerServices.mission_accept(mission_id), tr("%%SVC_MSG_MISSION_ACCEPTED")):
		await _open_contract(contract, mission_id)


func _abandon(mission_id: String, contract: VBoxContainer) -> void:
	if _report(await PlayerServices.mission_abandon(mission_id), tr("%%SVC_MSG_MISSION_ABANDONED")):
		_close_contract_pois(mission_id)
		await _after_ended(mission_id, contract)


## The partial turn-in of an unfinished mission, from the service's preview [param turn_in]: what it would
## pay now and, on a mission turned in from here (autoComplete), "Turn in now (partial)" -- pressed once it
## asks, pressed again it goes: the mission ends there for everyone on it. A mission turned in at a town hall
## is turned in partially at the kiosk there, so here it only says what it would pay. null on a finished
## mission (its own turn-in pays in full) or when the service sent no preview.
func _partial_turn_in_row(mission_id: String, mission: Dictionary, contract: VBoxContainer,
		turn_in: Dictionary) -> Control:
	if turn_in.is_empty() or bool(turn_in.get("full", false)):
		return null
	var row := _row(12)
	if not ServiceTypes.can_turn_in_partially(turn_in):
		row.add_child(_label(tr("%%MISSION_PARTIAL_NOTHING_DONE"), DIM))
		return row
	var offer := _label(ServiceTypes.partial_turn_in_text(turn_in), DIM)
	offer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	offer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(offer)
	if mission.get("autoComplete") == false:
		return row
	var label := tr("%%MISSION_TURN_IN_PARTIAL")
	var sure := tr("%%MISSION_TURN_IN_PARTIAL_SURE")
	var button := _button(label)
	ServiceStyle.apply_button_kind(button, ServiceStyle.ButtonKind.DANGER)
	button.pressed.connect(func() -> void:
		if button.text != sure:
			# The first press only asks: the mission would end here, for what it says.
			button.text = sure
			_say(ServiceTypes.partial_turn_in_confirm(turn_in), WARN)
			return
		button.disabled = true
		await _complete(mission_id, contract, true)
		# Refused (the service says why): the offer stands again; done, the contract is gone with it.
		if is_instance_valid(button):
			button.disabled = false
			button.text = label)
	row.add_child(button)
	return row


func _complete(mission_id: String, contract: VBoxContainer, partial: bool = false) -> void:
	var result: Dictionary = await PlayerServices.mission_complete(mission_id, partial)
	if not _report(result, tr("%%MISSION_TURNED_IN_PARTIAL") if partial else tr("%%SVC_MSG_MISSION_COMPLETED")):
		return
	if not partial and result.get("data") is Dictionary \
			and (result.get("data") as Dictionary).get("settlement") != null:
		_say(tr("%%SVC_MSG_MISSION_COMPLETED") + " " + ServiceTypes.settlement_text(
				(result.get("data") as Dictionary).get("settlement")), GOOD)
	_close_contract_pois(mission_id)
	await _after_ended(mission_id, contract)


## A mission the player just gave up or finished: in My missions it leaves the sheet with the list, and the
## first one left opens (playtest 2026-11-10: it stayed on show); elsewhere (the browse) its sheet is read
## again, back on offer.
func _after_ended(mission_id: String, contract: VBoxContainer) -> void:
	if contract != _mine_contract:
		await _open_contract(contract, mission_id)
		refresh()
		return
	_close_mine_contract()
	refresh()


## The mission open in "My missions" is over or left the tab: its contract goes, and the first one
## left opens.
func _close_mine_contract() -> void:
	_focus_id = ""
	_reset_contract(_mine_contract)
	_pick_first[1] = true


## The contract is over: the place it named is gone with it. The service sweeps the point, and the
## client has to stop offering it and stop drawing it — a point of a contract that no longer runs
## is a place nobody should be sent to.
func _close_contract_pois(mission_id: String) -> void:
	var ids: Array = _contract_pois.get(mission_id, [])
	_contract_pois.erase(mission_id)
	if ids.is_empty():
		return
	MissionPoiCache.close_pois(ids)


# ---------------------------------------------------------------------------------------------
# Sharing with the group (Squad)
# ---------------------------------------------------------------------------------------------

func _share(mission_id: String, contract: VBoxContainer) -> void:
	var mine: Dictionary = await PlayerServices.my_group()
	if not bool(mine.get("ok", false)):
		_say(HttpClient.describe_error(mine), WARN)
		return
	var group: Variant = mine.get("data")
	if not (group is Dictionary):
		_say(tr("%%SVC_MSG_NO_GROUP"), WARN)
		return
	var result: Dictionary = await PlayerServices.mission_share(mission_id,
			str((group as Dictionary).get("id", "")))
	if _report(result, tr("%%SVC_MSG_MISSION_SHARED")):
		await _open_contract(contract, mission_id)


## Open the share popover of [param contract] for mission [param mission_id], or close it when it is
## open: "with my group", or one player picked, then Invite. An invite that lands reopens the
## contract, which closes it.
func _toggle_share(mission_id: String, contract: VBoxContainer) -> void:
	var popover: PanelContainer = _popovers.get(contract)
	if popover == null:
		return
	if popover.visible:
		_close_popover(contract)
		return
	_close_popover(contract)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	box.add_child(ServiceStyle.label(tr("%%SVC_LBL_SHARE_MISSION"), ServiceStyle.TEXT, 17, true))
	var group := Button.new()
	group.custom_minimum_size = Vector2(0, 52)
	ServiceStyle.apply_button(group)
	var group_row := _row(10)
	group_row.set_anchors_preset(Control.PRESET_FULL_RECT)
	group_row.offset_left = 18.0
	group_row.offset_right = -18.0
	group_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var group_label := ServiceStyle.label(tr("%%SVC_ACT_SHARE_GROUP"), ServiceStyle.TEXT, ServiceStyle.SIZE_BODY, true)
	group_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	group_row.add_child(group_label)
	group_row.add_child(_spacer())
	var all := ServiceStyle.label(tr("%%SVC_LBL_SHARE_ALL_MEMBERS"), ServiceStyle.MUTED, ServiceStyle.SIZE_CAPTION)
	all.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	group_row.add_child(all)
	group.add_child(group_row)
	group.pressed.connect(func() -> void: _invite_group(mission_id, contract))
	box.add_child(group)
	var picker := ServiceTargetPicker.new()
	picker.setup(ServiceTargetPicker.Mask.PLAYERS, true)
	adopt_field(picker.search_field())
	var player_row := _row(8)
	player_row.add_child(picker)
	_primary_button(player_row, tr("%%SVC_ACT_INVITE"),
			func() -> void: _invite_player(mission_id, contract, picker))
	box.add_child(_form_field(tr("%%SVC_LBL_SHARE_ONE_PLAYER"), player_row))
	popover.add_child(box)
	popover.visible = true


## Close [param contract]'s share popover and empty it (its picker's field leaves the keyboard registry).
func _close_popover(contract: VBoxContainer) -> void:
	var popover: PanelContainer = _popovers.get(contract)
	if popover == null:
		return
	popover.visible = false
	var kept: Array[LineEdit] = []
	for field: LineEdit in _fields:
		if field != null and popover.is_ancestor_of(field):
			continue
		kept.append(field)
	_fields = kept
	_clear(popover)


## Share the mission I took with my group: each member may join it.
func _invite_group(mission_id: String, contract: VBoxContainer) -> void:
	var mine: Dictionary = await PlayerServices.my_group()
	var group: Variant = mine.get("data")
	if not (group is Dictionary):
		_say(tr("%%SVC_MSG_NO_GROUP"), WARN)
		return
	var target := {"groupId": str((group as Dictionary).get("id", ""))}
	if _report(await PlayerServices.mission_invite(mission_id, target), tr("%%SVC_MSG_MISSION_INVITED")):
		await _open_contract(contract, mission_id)


## Share the mission I took with the player picked.
func _invite_player(mission_id: String, contract: VBoxContainer, picker: ServiceTargetPicker) -> void:
	release_fields()
	var player_id := picker.picked_id()
	if player_id == "":
		_say(tr("%%SVC_MSG_PICK_PLAYER"), WARN)
		return
	var target := {"playerId": player_id}
	if _report(await PlayerServices.mission_invite(mission_id, target), tr("%%SVC_MSG_MISSION_INVITED")):
		# The picker lives in the share popover, emptied when it closes (_close_popover): another card
		# opened, or Share pressed again, while the invitation was on its way.
		if is_instance_valid(picker):
			picker.clear_pick()
		await _open_contract(contract, mission_id)


func _unshare(mission_id: String, contract: VBoxContainer) -> void:
	if _report(await PlayerServices.mission_unshare(mission_id), tr("%%SVC_MSG_SHARE_REMOVED")):
		await _open_contract(contract, mission_id)


# ---------------------------------------------------------------------------------------------
# Clauses — construction (edit mode)
# ---------------------------------------------------------------------------------------------

func _add_objective_row() -> void:
	_create_objectives.add_child(_new_clause("objectiveKinds", true, _objective_rows))
	_renumber_clauses()


func _add_prereq_row() -> void:
	_create_prereqs.add_child(_new_clause("prerequisiteKinds", false, _prereq_rows))
	_renumber_clauses()


## Keep the "1. 2. 3." contract numbering honest across adds and removals.
func _renumber_clauses() -> void:
	var index := 1
	for row: Dictionary in _objective_rows:
		(row["index"] as Label).text = "%d." % index
		index += 1
	index = 1
	for row: Dictionary in _prereq_rows:
		(row["index"] as Label).text = "%d." % index
		index += 1


# ---------------------------------------------------------------------------------------------
# Tab 3 — zone rows (the availability list)
# ---------------------------------------------------------------------------------------------

## One zone card: numbered head (N. kind ▾ · ×) over the fields its kind owns. The kind is the
## service's strict MissionZone discriminator; picking another one tears the fields down and
## rebuilds them, the way a clause rebuilds when its kind changes. [param kind_value] preselects
## a kind (the position prefill starts the row on the richest thing the location carries).
func _new_zone_row(kind_value: String = "") -> PanelContainer:
	var row := {}
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel",
			ServiceStyle.flat(ServiceStyle.PANEL_ALT, ServiceStyle.RADIUS, ServiceStyle.BORDER, 1, 14.0, 10.0))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	var head := _row(8)
	var index := _label("1.", ACCENT)
	ServiceStyle.font_of(index, 14, true)
	index.custom_minimum_size = Vector2(26, 0)
	head.add_child(index)
	var kind := _option_enum(ZONE_ENTRIES, 140.0)
	if kind.selected < 0 and kind.item_count > 0:
		kind.select(0)
	var entry_index := 0
	for entry: Array in ZONE_ENTRIES:
		if str(entry[0]) == kind_value:
			kind.select(entry_index)
			break
		entry_index += 1
	head.add_child(kind)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	_action_button(head, "×", func() -> void: _remove_zone_row(row))
	box.add_child(head)

	var flow := FlowContainer.new()
	flow.add_theme_constant_override("h_separation", 8)
	flow.add_theme_constant_override("v_separation", 6)
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(flow)

	# Fill the SAME dictionary the × lambda captured above — rebinding `row` would leave that
	# closure holding an empty dict.
	row["panel"] = panel
	row["index"] = index
	row["kind"] = kind
	row["flow"] = flow
	row["fields"] = []
	row["controls"] = []
	_create_zones.add_child(panel)
	_zone_rows.append(row)
	_renumber_zones()
	_rebuild_zone_fields(row)
	kind.item_selected.connect(func(_i: int) -> void: _rebuild_zone_fields(row))
	return panel


func _remove_zone_row(row: Dictionary) -> void:
	_zone_rows.erase(row)
	for field: Variant in row.get("fields", []):
		# Only the free-text inputs were registered for the keyboard contract; the place picker is
		# a widget and has nothing to give back.
		if field is LineEdit:
			_forget_field(field as LineEdit)
	for control: Variant in row.get("controls", []):
		if control is Node and is_instance_valid(control):
			(control as Node).queue_free()
	var panel: Variant = row.get("panel")
	if panel is Node and is_instance_valid(panel):
		(panel as Node).queue_free()
	_renumber_zones()


## Zone rows number "1. 2. 3." the way the clauses do.
func _renumber_zones() -> void:
	var index := 1
	for row: Dictionary in _zone_rows:
		(row["index"] as Label).text = "%d." % index
		index += 1


## Drop a zone row's current fields (they belonged to the previous kind) and build the ones the
## chosen kind owns: `system` names a star system, `poi` names one of the caller's points of
## interest (optionally widened by a radius in metres).
##
## Nothing here is a coordinate the player types — the service takes a POI and asks Inventory where
## it is. A zone that names a POI and carries no radius matches that POI's whole scene subtree
## (`tarsis_1` matches `tarsis_1/new-paris`, never `tarsis_10`); a radius narrows it to the ground
## around the point, which is the one match that depends on coordinates agreeing between services.
func _rebuild_zone_fields(row: Dictionary) -> void:
	for field: Variant in row.get("fields", []):
		if field is LineEdit:
			_forget_field(field as LineEdit)
	var flow: FlowContainer = row["flow"]
	_clear(flow)
	for key: String in ["system", "poi"]:
		row[key] = null
	row["fields"] = []
	# The place picker of the previous kind: not a LineEdit, so the loop above did not catch it.
	# Freed here rather than leaked, since _clear(flow) only detaches children.
	for control: Variant in row.get("controls", []):
		if control is Node and is_instance_valid(control):
			(control as Node).queue_free()
	row["controls"] = []
	# Every kind carries only its own fields: the service's union is strict, so a field this kind
	# does not own is not ignored, it is a validation error.
	if _enum_value(row["kind"] as OptionButton) == "system":
		_zone_edit(row, flow, "system", tr("%%SVC_PH_ZONE_SYSTEM"), 150.0, false)
		return
	_zone_poi_picker(row, flow)
	# NO radius field here any more. The service refuses a zone radius that does not fit the POI's
	# own (POI_RADIUS_EXCEEDED), and a POI placed from the chart is a POINT with no radius at all —
	# so a typed radius was a guaranteed 400. The radius now belongs to the POI itself, edited where
	# the POI is chosen (see MissionPlacePicker): one place, one rule.


## The POI a `poi` zone points at, and the ways to put one there.
##
## What to call the points of interest this panel creates, so two on one body are not named alike.
##
## Asked by a place picker at the moment it creates one rather than kept in sync: the title is free
## text the player is still typing while the picker sits open, so a single question at the one
## instant it matters beats a signal on every keystroke. Empty while the title is blank, which the
## picker takes as "no prefix".
func mission_name_for_poi() -> String:
	return _create_title.text.strip_edges()


## The same [MissionPlacePicker] an objective's `zone` param uses, so an availability zone and a
## delivery target are chosen the same way: a POI that already exists, one placed « Ici » where the
## builder stands, or one placed « Carte » where the click lands. Before this, a zone could only
## name a POI that existed somewhere else — so making a delivery zone meant leaving the builder,
## creating a POI in another tab, and coming back to find it in a list.
func _zone_poi_picker(row: Dictionary, flow: FlowContainer) -> void:
	var picker := MissionPlacePicker.new()
	picker.setup("%%SVC_POI_MISSION_ZONE", 220.0)
	_wire_place_widget(picker)
	row["poi"] = picker
	flow.add_child(picker)
	# The zone row's own teardown only walks LineEdits; this one is not one, so it is queued for the
	# panel to free with the row rather than left dangling in a cleared flow.
	(row["controls"] as Array).append(picker)


## The id the [param picker] names, or "" when it carries no POI (nothing to point a zone at).
static func _picked_poi_id(picker: Variant) -> String:
	if picker is MissionPlacePicker:
		return (picker as MissionPlacePicker).picked_id()
	return ""


## One zone field: registered with the keyboard contract, named on the row, and listed in the
## row's field registry so a kind change or a removal can drop it again.
func _zone_edit(row: Dictionary, flow: FlowContainer, key: String, placeholder: String,
		width: float, integer: bool) -> void:
	var field: LineEdit = _number_field(placeholder, width) if integer \
			else _field(placeholder, width)
	row[key] = field
	(row["fields"] as Array).append(field)
	flow.add_child(field)


## Use the player's own presence location (`/api/me` → `presence.location` =
## {system, scene, position}) on the first zone row.
##
## Which kind that row ends up on depends on what a place CAN be. A `system` zone names a star
## system, so it can be filled straight from the presence — but only where there IS a system: off-
## world there is none, and the place that actually matters is a point of interest. Since the zone
## row now carries the same place picker as an objective, that case is no longer a dead end — it
## becomes a POI placed right here, and the off-world message only stays for a player who is nowhere
## at all.
func _use_my_position() -> void:
	var loc: Dictionary = await _my_presence()
	if loc.is_empty():
		return
	var system := str(loc.get("system", "")).strip_edges()
	if _zone_rows.is_empty():
		_new_zone_row("system" if system != "" else "poi")
	var row: Dictionary = _zone_rows[0]
	var kind: Variant = row.get("kind")
	var wanted := "system" if system != "" else "poi"
	if kind is OptionButton and _enum_value(kind as OptionButton) != wanted:
		(kind as OptionButton).select(_zone_kind_index(wanted))
		_rebuild_zone_fields(row)
	if system != "":
		_prefill_zone_field(row.get("system"), system)
		var where := ServiceTypes.location_text(loc)
		_say(where if where != "" else system, GOOD)
		return
	var picker: Variant = row.get("poi")
	if picker is MissionPlacePicker:
		(picker as MissionPlacePicker).place_here()
	else:
		_say(tr("%%SVC_MSG_ZONE_OFFWORLD"), DIM)


## The caller's presence location, or {} when there is none to take a place from.
func _my_presence() -> Dictionary:
	var result: Dictionary = await PlayerServices.profile_get()
	if not bool(result.get("ok", false)):
		_say(HttpClient.describe_error(result), WARN)
		return {}
	var data: Variant = result.get("data")
	var presence: Variant = (data as Dictionary).get("presence") if data is Dictionary else null
	var location: Variant = (presence as Dictionary).get("location") if presence is Dictionary \
			else null
	if not (location is Dictionary):
		_say(tr("%%SVC_MSG_NO_POSITION"), WARN)
		return {}
	return location


## The row of [constant ZONE_ENTRIES] a zone kind sits at, so a row can be switched without
## searching the list by hand.
static func _zone_kind_index(kind_value: String) -> int:
	for i: int in range(ZONE_ENTRIES.size()):
		if str((ZONE_ENTRIES[i] as Array)[0]) == kind_value:
			return i
	return 0


## One clause card: numbered head (N. kind ▾ · evaluation badge · quantity · ×) over the sentence
## flow, with a stacked fallback box for catalogue-less kinds. Registered in [param rows].
func _new_clause(catalog_key: String, with_title: bool, rows: Array) -> PanelContainer:
	var row := {}
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel",
			ServiceStyle.flat(ServiceStyle.PANEL_ALT, ServiceStyle.RADIUS, ServiceStyle.BORDER, 1, 14.0, 10.0))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	var head := _row(8)
	var index := _label("1.", ACCENT)
	ServiceStyle.font_of(index, 14, true)
	index.custom_minimum_size = Vector2(26, 0)
	head.add_child(index)
	var kind := _option_enum(_kind_options(catalog_key, _current_category()), 170.0)
	if kind.selected < 0 and kind.item_count > 0:
		kind.select(0)
	head.add_child(kind)
	var badge := _label("", DIM)
	ServiceStyle.font_of(badge, 11)
	head.add_child(badge)
	var qty := _number_field(tr("%%SVC_PH_QUANTITY"), 90.0) if with_title else null
	if with_title:
		head.add_child(qty)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	_action_button(head, "×", func() -> void: _remove_clause(row))
	box.add_child(head)

	var flow := FlowContainer.new()
	flow.add_theme_constant_override("h_separation", 8)
	flow.add_theme_constant_override("v_separation", 6)
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(flow)
	var fallback_box := VBoxContainer.new()
	fallback_box.add_theme_constant_override("separation", 6)
	box.add_child(fallback_box)

	# Fill the SAME dictionary the × lambda captured above — rebinding `row` would leave that
	# closure holding an empty dict.
	row["panel"] = panel
	row["index"] = index
	row["kind"] = kind
	row["badge"] = badge
	row["qty"] = qty
	row["flow"] = flow
	row["fallback_box"] = fallback_box
	row["catalog_key"] = catalog_key
	row["with_title"] = with_title
	row["segments"] = []
	row["vars"] = []
	row["title_field"] = null
	row["param_fields"] = []
	row["param_raw"] = null
	row["params_widgets"] = []
	row["schema_required"] = []
	row["schema_has_required"] = false
	kind.item_selected.connect(func(i: int) -> void: _kind_changed(row, i))
	rows.append(row)
	_kind_changed(row, maxi(kind.selected, 0))
	return panel


func _remove_clause(row: Dictionary) -> void:
	_objective_rows.erase(row)
	_prereq_rows.erase(row)
	for field: LineEdit in _row_fields(row):
		_forget_field(field)
	(row["panel"] as Node).queue_free()
	_renumber_clauses()


## Kind chosen: tear the clause down and rebuild it from the new kind's summary — a decomposed
## sentence when it carries variables, the stacked form otherwise.
func _kind_changed(row: Dictionary, index: int) -> void:
	var kind_button := row["kind"] as OptionButton
	if index < 0 or index >= kind_button.item_count:
		return
	for field: LineEdit in _dynamic_fields(row):
		_forget_field(field)
	row["vars"] = []
	row["segments"] = []
	row["title_field"] = null
	row["param_fields"] = []
	row["param_raw"] = null
	row["params_widgets"] = []
	row["schema_required"] = []
	row["schema_has_required"] = false
	_clear(row["flow"])
	_clear(row["fallback_box"])

	var kind := str(kind_button.get_item_metadata(index))
	var entry := _kind_entry(str(row["catalog_key"]), kind)
	var evaluation := str(entry.get("evaluation", ""))
	var badge := row["badge"] as Label
	badge.visible = evaluation != ""
	badge.text = ServiceTypes.evaluation_label(evaluation)

	var schema: Variant = entry.get("params")
	if schema is Dictionary and (schema as Dictionary).get("required") is Array:
		row["schema_required"] = (schema as Dictionary).get("required")
		row["schema_has_required"] = true

	var summary := str(entry.get("summary", "")).strip_edges()
	var segments := _split_template(summary)
	var has_vars := false
	for segment: Dictionary in segments:
		if segment.has("var"):
			has_vars = true
			break
	if has_vars:
		row["segments"] = segments
		_render_sentence(row, segments, entry, badge.visible)
	else:
		if summary != "":
			(row["flow"] as FlowContainer).add_child(_label(_without_trailing_note(summary, badge.visible),
					DIM))
		if bool(row["with_title"]):
			var title := _field(tr("%%SVC_PH_OBJECTIVE"), 260.0)
			(row["fallback_box"] as VBoxContainer).add_child(title)
			row["title_field"] = title
		_rebuild_params(row, entry)

	# The quantity field joins the head only for quantity objectives whose sentence has no
	# {targetQuantity} of its own.
	var qty: Variant = row.get("qty")
	if qty is LineEdit:
		var has_target := false
		for variable: Dictionary in row["vars"]:
			if str(variable["name"]) == "targetQuantity":
				has_target = true
		(qty as LineEdit).visible = bool(row["with_title"]) \
				and bool(entry.get("quantity", true)) and not has_target


## The sentence: literals as labels (parenthetical notes muted, the trailing one dropped when the
## evaluation badge already says it), variables as their typed inline controls.
func _render_sentence(row: Dictionary, segments: Array, entry: Dictionary, drop_note: bool) -> void:
	var flow := row["flow"] as FlowContainer
	var objective := bool(row["with_title"])
	var last := segments.size() - 1
	for i: int in range(segments.size()):
		var segment: Dictionary = segments[i]
		if segment.has("var"):
			# `var_name`, not `name`: Node owns a `name`, and shadowing it makes every warning in
			# this file harder to read than the code it is about.
			var var_name := str(segment["var"])
			# `{zone.poiId}` is a path INTO a param, not a param of its own: the widget is the
			# object `zone`, and one object takes one control however many times a summary names
			# it — the transport clause names `source` and `zone`, each once, but a wording that
			# named a place twice would otherwise put two pickers on one line.
			var root := var_name.split(".")[0]
			if _has_var(row, root):
				continue
			var parts := _var_control(root, entry, objective)
			flow.add_child(parts[0])
			(row["vars"] as Array).append({"name": root, "control": parts[0], "meta": parts[1]})
		else:
			var literal := str(segment["text"]).strip_edges()
			if literal == "":
				continue
			var note := i == last and _is_parenthetical(literal)
			if note and drop_note:
				continue
			flow.add_child(_label(literal, DIM if note else ServiceStyle.TEXT))


## Whether the clause already holds a control for [param root] — a path such as `{zone.poiId}` is
## answered by the object it points into, and an object takes one control.
static func _has_var(row: Dictionary, root: String) -> bool:
	for variable: Variant in row["vars"]:
		if variable is Dictionary and str((variable as Dictionary).get("name", "")) == root:
			return true
	return false


## One inline control for a sentence variable, and where its value must land: the kind's params
## schema first, then the objective's own fields, then params in the open. A prerequisite is only
## {kind, params} — its variables never reach an objective field.
func _var_control(var_name: String, entry: Dictionary, objective: bool) -> Array:
	var properties := {}
	var schema: Variant = entry.get("params")
	if schema is Dictionary:
		var declared: Variant = (schema as Dictionary).get("properties")
		if declared is Dictionary:
			properties = declared
	# A place, a passenger, a good — the params the service documents as something other than a
	# scalar. Checked BEFORE the primitive types below, because these are exactly the ones that used
	# to fall through to a typed field (or, being objects, to the raw JSON box).
	var widget := structured_param_widget(var_name, 240.0)
	if widget != null:
		if widget is GoodTypePicker:
			_feed_goods(widget)
		if widget.has_signal("placement_requested"):
			_wire_place_widget(widget)
		return [widget, {"name": var_name, "target": "param_object"}]
	if properties.has(var_name):
		var property: Dictionary = properties[var_name] if properties[var_name] is Dictionary else {}
		var hint := str(property.get("title", property.get("description", var_name)))
		var enum_values: Variant = property.get("enum")
		if enum_values is Array and not (enum_values as Array).is_empty():
			var option := OptionButton.new()
			ServiceStyle.apply_option(option)
			option.custom_minimum_size = Vector2(140, 34)
			for value: Variant in enum_values:
				option.add_item(str(value))
				option.set_item_metadata(option.item_count - 1, str(value))
			var chosen := 0
			var default_value: Variant = property.get("default")
			if default_value != null:
				for i: int in range(option.item_count):
					if str(option.get_item_metadata(i)) == str(default_value):
						chosen = i
						break
			option.select(chosen)
			return [option, {"name": var_name, "target": "param",
					"ptype": str(property.get("type", "string"))}]
		var ptype: String = str(property.get("type", "string"))
		if ptype == "boolean":
			var check := CheckBox.new()
			check.button_pressed = bool(property.get("default", false))
			return [check, {"name": var_name, "target": "param", "ptype": "boolean"}]
		var field: LineEdit = _number_field(hint, 110.0) if ptype in ["integer", "number"] \
				else _field(hint, 150.0)
		var default_scalar: Variant = property.get("default")
		if default_scalar != null:
			field.text = str(default_scalar)
		return [field, {"name": var_name, "target": "param", "ptype": ptype}]
	if not objective:
		var free := _field(var_name, 140.0)
		return [free, {"name": var_name, "target": "param", "ptype": "string"}]
	match var_name:
		"targetQuantity":
			return [_number_field(var_name, 90.0), {"name": var_name, "target": "targetQuantity",
					"ptype": "integer"}]
		"locationTo", "locationFrom":
			return [_field(tr("%%SVC_PH_LOCATION"), 150.0), {"name": var_name, "target": name,
					"ptype": "location"}]
		"unit":
			return [_field(name, 90.0), {"name": var_name, "target": "unit", "ptype": "string"}]
	return [_field(var_name, 140.0), {"name": var_name, "target": "param", "ptype": "string"}]


## Catalogue-less kinds: the params schema still rendered as stacked fields under the summary
## (fields were already forgotten by the caller; this appends into the cleared fallback box).
func _rebuild_params(row: Dictionary, entry: Dictionary) -> void:
	var box := row["fallback_box"] as VBoxContainer
	var schema: Variant = entry.get("params")
	var properties: Variant = (schema as Dictionary).get("properties") if schema is Dictionary else null
	if not (properties is Dictionary) or (properties as Dictionary).is_empty():
		return
	var rendered: bool = false
	var skipped: int = 0
	for key: Variant in properties:
		var property: Variant = properties[key]
		if not (property is Dictionary):
			continue
		var param_name := str(key)
		var hint: String = str((property as Dictionary).get("title",
				(property as Dictionary).get("description", param_name)))
		# A place, a passenger, a good: the params the service documents as something other than a
		# scalar. These get a widget, and a widget that picks — never a field to type an id into.
		var widget := structured_param_widget(param_name, 260.0)
		if widget != null:
			var labelled := _titled(hint, widget)
			box.add_child(labelled)
			(row["params_widgets"] as Array).append({"name": param_name, "control": widget})
			if widget is GoodTypePicker:
				_feed_goods(widget)
			if widget.has_signal("placement_requested"):
				_wire_place_widget(widget)
			rendered = true
			continue
		var ptype: String = str((property as Dictionary).get("type", "string"))
		if not (ptype in ["string", "integer", "number", "boolean"]):
			# An object or an array we have no widget for: counted, so the raw box below still
			# appears rather than the clause silently losing the field.
			skipped += 1
			continue
		var field := _field(hint, 160.0)
		box.add_child(field)
		(row["param_fields"] as Array).append([param_name, ptype, field])
		rendered = true
	if skipped > 0 or not rendered:
		# Either nothing was renderable, or something was but is not fully understood: both leave a
		# way to send the rest by hand. The widgets above still go; this only adds to them.
		var raw := _field(tr("%%SVC_PH_PARAMS_JSON"), 320.0)
		box.add_child(raw)
		row["param_raw"] = raw


## Existing clauses re-option themselves when the catalogue lands after they were built.
func _refill_row(row: Dictionary) -> void:
	_fill_options(row["kind"] as OptionButton,
			_kind_options(str(row["catalog_key"]), _current_category()))
	_kind_changed(row, maxi((row["kind"] as OptionButton).selected, 0))


## Re-filter one clause's kind dropdown for the category now selected, keeping the kind when it is
## still allowed (the sentence and its typed values survive); a kind the new category forbids falls
## back to the first allowed one and its clause silently rebuilds.
func _filter_row_kind(row: Dictionary) -> void:
	var kind_button := row["kind"] as OptionButton
	var previous := _enum_value(kind_button)
	_fill_options(kind_button, _kind_options(str(row["catalog_key"]), _current_category()))
	if _enum_value(kind_button) != previous:
		_kind_changed(row, maxi(kind_button.selected, 0))


## The create form's current category — what the clause kind filters read.
func _current_category() -> String:
	return _enum_value(_create_category) if _create_category != null else ""


## Category picked: re-filter every clause (objectives and prerequisites alike — the service
## rejects a mismatched pair with OBJECTIVE_NOT_IN_CATEGORY / PREREQ_NOT_IN_CATEGORY).
func _on_category_changed(_index: int) -> void:
	for row: Dictionary in _objective_rows:
		_filter_row_kind(row)
	for row: Dictionary in _prereq_rows:
		_filter_row_kind(row)


# ---------------------------------------------------------------------------------------------
# Template — splitting and rebuilding the sentence
# ---------------------------------------------------------------------------------------------

## Split a catalogue summary into alternating literal / variable segments. `{name}` matches first,
## the legacy backtick form too; an unbalanced delimiter simply stays literal.
static func _split_template(text: String) -> Array:
	var out: Array = []
	if text.strip_edges() == "":
		return out
	var regex := RegEx.create_from_string(TEMPLATE_PATTERN)
	if regex == null:
		return out
	var cursor := 0
	for found: RegExMatch in regex.search_all(text):
		var before := text.substr(cursor, found.get_start() - cursor)
		if before != "":
			out.append({"text": before})
		var captured := found.get_string(1)
		if captured == "":
			captured = found.get_string(2)
		out.append({"var": captured})
		cursor = found.get_end()
	var tail := text.substr(cursor)
	if tail != "":
		out.append({"text": tail})
	return out


## The objective title the server receives: the template with every variable replaced by the value
## the player typed (an empty optional one falls back to its name).
static func _sentence_title(row: Dictionary, values: Dictionary) -> String:
	var out := ""
	for segment: Dictionary in row.get("segments", []):
		if segment.has("var"):
			var var_name := str(segment["var"])
			if values.has(var_name):
				out += str(values[var_name])
				continue
			# A path into an object: `{zone.poiId}` reads what the OBJECT carries, and what it
			# carries is its picker's LABEL — "Depot — tarsis_3" — where the uuid under it would be
			# unreadable in a sentence the player is about to restate out loud.
			var root := var_name.split(".")[0]
			out += str(values.get(root, root))
		else:
			out += str(segment["text"])
	return out.strip_edges()


static func _is_parenthetical(text: String) -> bool:
	var trimmed := text.strip_edges()
	return trimmed.length() >= 2 and trimmed.begins_with("(") and trimmed.ends_with(")")


## Drop the trailing "(measured against Economy)" note when the badge already carries it.
static func _without_trailing_note(summary: String, drop: bool) -> String:
	if not drop or not summary.ends_with(")"):
		return summary
	var open := summary.rfind("(")
	if open < 0:
		return summary
	return summary.substr(0, open).strip_edges()


# ---------------------------------------------------------------------------------------------
# Creation — collection and send
# ---------------------------------------------------------------------------------------------

func _validate_spec() -> void:
	var body := _build_body()
	if body.is_empty():
		return
	var result: Dictionary = await PlayerServices.mission_validate(body)
	if bool(result.get("ok", false)):
		_say(tr("%%SVC_MSG_SPEC_VALID"), GOOD)
	else:
		_say(HttpClient.describe_error(result), WARN)


func _create() -> void:
	var body := _build_body()
	if body.is_empty():
		return
	# Dry-run first: the service answers the exact 400 the create would, without escrow held.
	var check: Dictionary = await PlayerServices.mission_validate(body)
	if not bool(check.get("ok", false)):
		_say(HttpClient.describe_error(check), WARN)
		return
	var result: Dictionary = await PlayerServices.mission_create(body)
	if _report(result, tr("%%SVC_MSG_MISSION_CREATED")):
		await _reset_create()
		refresh()


## The CreatePlayerMission body, or {} after reporting the first local problem.
func _build_body() -> Dictionary:
	release_fields()
	var title: String = _create_title.text.strip_edges()
	var objectives: Variant = _collect_objectives()
	if objectives == null:
		return {}  # the collector already said which clause is incomplete
	if title == "" or (objectives as Array).is_empty():
		_say(tr("%%SVC_MSG_TITLE_OBJECTIVE_REQUIRED"), WARN)
		return {}
	var visibility: String = _enum_value(_create_visibility)
	if visibility == "corporation" and _create_corp_picker.picked_id() == "":
		_say(tr("%%SVC_MSG_NEED_CORP_ID"), WARN)
		return {}
	var raw_amount: String = _create_amount.text.strip_edges()
	var amount: int = maxi(int(raw_amount) if raw_amount.is_valid_int() else 1, 1)
	var body := {
		"title": title,
		"visibility": visibility,
		"rewards": [{"type": "credits", "currency": "credits", "amount": amount}],
		"objectives": objectives,
	}
	var description: String = _create_description.text.strip_edges()
	if description != "":
		body["description"] = description
	var category: String = _enum_value(_create_category)
	if category != "":
		body["category"] = category
	var raw_max: String = _create_max.text.strip_edges()
	if raw_max.is_valid_int():
		body["maxAssignees"] = int(raw_max)
	if visibility == "corporation":
		body["corporationId"] = _create_corp_picker.picked_id()
		# Sent only when picked: the service default is `creator`, and the dry-run does not see
		# this field — the real POST answers ESCROW_SOURCE_INVALID / TREASURY_FORBIDDEN /
		# INSUFFICIENT_FUNDS, which _report shows verbatim.
		if _enum_value(_create_escrow) == "issuer":
			body["escrowSource"] = "issuer"
	var prereqs: Variant = _collect_prereqs()
	if prereqs == null:
		return {}  # an incomplete required variable was reported by the collector
	if not (prereqs as Array).is_empty():
		body["prerequisites"] = prereqs
	var zones: Variant = _collect_zones()
	if zones == null:
		return {}  # an incomplete zone was reported by the collector
	if not (zones as Array).is_empty():
		body["zones"] = zones
	return body


## Objectives: sentence clauses substitute their variables into the title; stacked clauses keep a
## plain title field. Null when a clause is incomplete (reported here).
func _collect_objectives() -> Variant:
	var out: Array = []
	var order: int = 0
	for row: Dictionary in _objective_rows:
		var objective := {}
		if not (row["vars"] as Array).is_empty():
			var got: Variant = _collect_vars(row)
			if got == null:
				_say(tr("%%SVC_MSG_FILL_CLAUSE"), WARN)
				return null
			objective = {"type": _enum_value(row["kind"] as OptionButton),
					"title": _sentence_title(row, (got as Dictionary)["values"]), "order": order}
			_merge_clause(objective, got)
		else:
			var title_field: LineEdit = row.get("title_field")
			var title: String = title_field.text.strip_edges() if title_field != null else ""
			if title == "":
				_say(tr("%%SVC_MSG_TITLE_OBJECTIVE_REQUIRED"), WARN)
				return null
			objective = {"type": _enum_value(row["kind"] as OptionButton),
					"title": title, "order": order}
			var qty: Variant = row.get("qty")
			if qty is LineEdit and (qty as LineEdit).visible:
				var raw: String = (qty as LineEdit).text.strip_edges()
				objective["targetQuantity"] = maxi(int(raw) if raw.is_valid_int() else 1, 1)
			var stacked: Variant = _collect_params(row)
			if stacked != null:
				objective["params"] = stacked
		out.append(objective)
		order += 1
	return out


func _collect_prereqs() -> Variant:
	var out: Array = []
	for row: Dictionary in _prereq_rows:
		var prereq := {"kind": _enum_value(row["kind"] as OptionButton)}
		if not (row["vars"] as Array).is_empty():
			var got: Variant = _collect_vars(row)
			if got == null:
				_say(tr("%%SVC_MSG_FILL_CLAUSE"), WARN)
				return null
			if not (got as Dictionary)["params"].is_empty():
				prereq["params"] = (got as Dictionary)["params"]
		else:
			var stacked: Variant = _collect_params(row)
			if stacked != null:
				prereq["params"] = stacked
		out.append(prereq)
	return out


## Zones: [] when no row is left (the service's "global" mission), null after the first
## incomplete row has been reported — the same contract as the objective/prereq collectors.
func _collect_zones() -> Variant:
	var out: Array = []
	for row: Dictionary in _zone_rows:
		var zone: Variant = _collect_zone(row)
		if zone == null:
			return null
		out.append(zone)
	return out


## One row's MissionZone payload, carrying only the keys the service's strict schema accepts for
## its kind — a `.strict()` union, so an extra key is a validation error, not an ignored field.
## One POI zone, and nothing else. The shape is the whole contract: a service union that is strict
## (`MissionZone`), so an extra key is a validation error rather than an ignored field — which is
## exactly why the radius is NOT here. It is a property of the POI, edited where the POI is chosen;
## a zone radius could only ever ask for more than the POI allows (POI_RADIUS_EXCEEDED).
static func _poi_zone(poi_id: String) -> Dictionary:
	return {"kind": "poi", "poiId": poi_id}


func _collect_zone(row: Dictionary) -> Variant:
	if _enum_value(row["kind"] as OptionButton) == "system":
		var system := _zone_text(row.get("system"))
		if system == "":
			_say(tr("%%SVC_MSG_ZONE_SYSTEM_REQUIRED"), WARN)
			return null
		return {"kind": "system", "system": system}
	var poi_id := _picked_poi_id(row.get("poi"))
	if poi_id == "":
		_say(tr("%%SVC_MSG_ZONE_NEED_POI"), WARN)
		return null
	# The radius is the one number here, and it is optional: without it the zone is the POI's whole
	# scene subtree, which needs no coordinates to agree between the services.
	# No radiusM: it lives on the POI now (MissionPlacePicker), and the service takes it from there.
	# Sending one from the zone could only ever be refused — POI_RADIUS_EXCEEDED is exactly a zone
	# radius asking for more than the POI allows.
	return _poi_zone(poi_id)


## The inline variables of one sentence: display values for the title substitution plus their typed
## destinations. Null when a required variable is empty — a half-filled sentence never ships.
func _collect_vars(row: Dictionary) -> Variant:
	var values := {}
	var params := {}
	var out := {"values": values, "params": params, "targetQuantity": null,
			"locationTo": null, "locationFrom": null, "unit": null}
	var objective := bool(row["with_title"])
	var has_required := bool(row.get("schema_has_required", false))
	var required_names: Array = row.get("schema_required", [])
	for variable: Dictionary in row["vars"]:
		var var_name := str(variable["name"])
		var control: Control = variable["control"]
		var target := str((variable["meta"] as Dictionary).get("target", "param"))
		var ptype := str((variable["meta"] as Dictionary).get("ptype", "string"))
		# Every objective word must be filled; a prerequisite only owes what its schema requires
		# (and everything when the schema is silent).
		var required: bool = objective or not has_required or var_name in required_names
		if control is CheckBox:
			var pressed := (control as CheckBox).button_pressed
			values[var_name] = "true" if pressed else "false"
			if target == "param":
				params[var_name] = pressed
			continue
		if target == "param_object":
			# A structured widget: a place picker ({kind:"poi",poiId}), a player picker (an id), a
			# good picker (a goodType). They answer `param_value`, so the collector does not have to
			# know which is which — and the label it gives is what the title prints, so a clause
			# reads "deliver to Depot — tarsis_3", never a uuid.
			var value: Variant = null
			if control.has_method("param_value"):
				value = control.call("param_value")
			if value == null:
				values[var_name] = var_name
				if required:
					_say(tr("%%SVC_MSG_CLAUSE_NEEDS_VALUE") % var_name, WARN)
					return null
				continue
			values[var_name] = str(control.call("param_label")) if control.has_method("param_label") \
					else str(value)
			params[var_name] = value
			continue
		var raw := ""
		var is_set := false
		if control is OptionButton:
			var option := control as OptionButton
			if option.selected >= 0:
				raw = str(option.get_item_metadata(option.selected))
				is_set = raw != ""
		elif control is LineEdit:
			raw = (control as LineEdit).text.strip_edges()
			is_set = raw != ""
		values[var_name] = raw if is_set else name
		if not is_set:
			if required:
				return null
			continue
		match target:
			"param":
				var typed: Variant = _typed(raw, ptype)
				if typed == null:
					if required:
						return null
					continue
				params[var_name] = typed
			"targetQuantity":
				if raw.is_valid_int() and int(raw) >= 1:
					out["targetQuantity"] = int(raw)
				elif required:
					return null
			"locationTo", "locationFrom":
				# The objective field is an object; the game reads the scene path out of it.
				out[target] = {"scene": raw}
			"unit":
				out["unit"] = raw
	return out


## Copy the non-params destinations of a collected sentence onto its objective.
static func _merge_clause(objective: Dictionary, got: Variant) -> void:
	var collected: Dictionary = got
	if not (collected["params"] as Dictionary).is_empty():
		objective["params"] = collected["params"]
	for key: String in ["targetQuantity", "locationTo", "locationFrom", "unit"]:
		if collected[key] != null:
			objective[key] = collected[key]


## The params of one stacked row: the structured widgets (a place, a passenger, a good), then every
## filled primitive field, then the raw JSON fallback for whatever the schema held that has no
## widget. Null means the row cannot be sent — either nothing was filled, or a REQUIRED structured
## widget is empty, which is said out loud here rather than left to fail at validate time with an
## error that does not name the field.
func _collect_params(row: Dictionary) -> Variant:
	var params := {}
	var missing: PackedStringArray = []
	var required_names: Array = row.get("schema_required", [])
	for entry: Dictionary in row.get("params_widgets", []):
		var param_name := str(entry.get("name", ""))
		var control: Variant = entry.get("control")
		var value: Variant = null
		if control is Control and (control as Control).has_method("param_value"):
			value = (control as Control).call("param_value")
		if value == null:
			if param_name in required_names:
				missing.append(param_name)
			continue
		params[param_name] = value
	if not missing.is_empty():
		_say(tr("%%SVC_MSG_CLAUSE_NEEDS_VALUE") % ", ".join(missing), WARN)
		return null
	for entry: Array in row.get("param_fields", []):
		var field: LineEdit = entry[2]
		var raw: String = field.text.strip_edges()
		if raw == "":
			continue
		var typed: Variant = _typed(raw, str(entry[1]))
		if typed != null:
			params[entry[0]] = typed
	var raw_field: Variant = row.get("param_raw")
	if raw_field is LineEdit and (raw_field as LineEdit).text.strip_edges() != "":
		var parsed: Variant = JSON.parse_string((raw_field as LineEdit).text)
		if parsed is Dictionary:
			for key: Variant in parsed:
				params[key] = parsed[key]
	return params if not params.is_empty() else null


static func _typed(raw: String, ptype: String) -> Variant:
	# Written as `if` rather than `x if test else y`: the branches disagree on type (an int against
	# null, a float against null), and a ternary has to pick one. Written out, each return is
	# simply its own type.
	match ptype:
		"integer":
			if raw.is_valid_int():
				return int(raw)
			return null
		"number":
			if raw.is_valid_float():
				return float(raw)
			return null
		"boolean":
			var lowered := raw.to_lower()
			if lowered in ["true", "1", "yes", "oui"]:
				return true
			if lowered in ["false", "0", "no", "non"]:
				return false
			return null
	return raw


func _reset_create() -> void:
	_create_title.text = ""
	_create_description.text = ""
	_create_amount.text = ""
	_create_max.text = ""
	_create_corp_picker.clear_pick()
	for row: Dictionary in _objective_rows:
		for field: LineEdit in _row_fields(row):
			_forget_field(field)
	for row: Dictionary in _prereq_rows:
		for field: LineEdit in _row_fields(row):
			_forget_field(field)
	_objective_rows.clear()
	_prereq_rows.clear()
	for row: Dictionary in _zone_rows:
		for field: LineEdit in row.get("fields", []):
			_forget_field(field)
	_zone_rows.clear()
	_clear(_create_objectives)
	_clear(_create_prereqs)
	_clear(_create_zones)
	# The builder is a fresh contract: the places it had open are closed with it. Kept in the panel
	# rather than the widget so the very next clause draws from a list that does not still offer
	# the last mission's delivery points.
	#
	# AWAITED BEFORE the clause is built, not after: [method _add_objective_row] builds its place
	# picker, which reads the cache the moment it appears. Loading afterwards left the fresh clause
	# showing "no point of interest yet" over a list that already held the player's places — and
	# nothing on screen would say so, because the list only fills when someone opens the panel again.
	MissionPoiCache.clear()
	await MissionPoiCache.ensure_loaded()
	_add_objective_row()


## The chart named a place for one of this panel's place pickers. It cannot tell which asked, so
## every one gets it and each decides whether it is waiting: a picker that asked for a place on the
## chart takes the answer, whatever the list had selected for it (the list selects its first row by
## itself, so a chosen id is no proof of a decision), and a picker that never asked is left alone,
## so a stray answer never overwrites a decision already taken.
##
## Answers whether one of them took it, so the console can hand the chart back to the app that asked
## rather than to whichever was built first.
func set_placed(place: Dictionary) -> bool:
	if place.is_empty():
		return false
	var pickers: Array = _place_pickers()
	# A picker that asked for the place is the ONLY one that takes it: the others would create a
	# POI each from the same marker, and the mission would point at several places at once.
	var waiting := false
	for picker: MissionPlacePicker in pickers:
		if picker.is_awaiting_chart():
			waiting = true
			break
	var taken := false
	for picker: MissionPlacePicker in pickers:
		if waiting and not picker.is_awaiting_chart():
			continue
		taken = _deliver_place(picker, place) or taken
	return taken


## Relay a picker's request for the chart, and make sure only ONE picker of this panel is waiting
## for the answer.
##
## The purge is not tidiness: a player who asks for a place, leaves the chart without a marker and
## asks again from another clause would otherwise have TWO pickers waiting, and the answer would
## land in both — two places created from one marker.
func _relay_placement(radius_m: float, source: MissionPlacePicker) -> void:
	for picker: MissionPlacePicker in _place_pickers():
		if picker != source:
			picker.cancel_awaiting()
	placement_requested.emit(radius_m)


## Wire a place widget to this panel's own signals: its request for the chart, and its request to
## look at a point on it.
##
## A place picker is wired with itself, so the panel can tell the other pickers that they are no
## longer the one waiting.
func _wire_place_widget(widget: Control) -> void:
	if widget is MissionPlacePicker:
		var picker := widget as MissionPlacePicker
		picker.placement_requested.connect(_relay_placement.bind(picker))
		picker.show_on_chart_requested.connect(
				func(poi_id: String) -> void: focus_poi_requested.emit(poi_id))
		return
	widget.connect("placement_requested",
			func(radius: float) -> void: placement_requested.emit(radius))


## Every place picker this panel holds: the ones in the clauses' sentences (an objective's `zone`
## and `source`, inline in the sentence), the ones in their stacked forms, and the availability
## zones' own picker.
##
## Both containers matter: a clause is either a sentence with its control inline, or a stacked form
## with the same control below it — which of the two a clause gets depends on its kind's summary,
## not on anything the player does. A picker the player pressed « Carte » on is therefore in one of
## the two, and the one that answers must be the one that asked.
func _place_pickers() -> Array:
	var pickers: Array = []
	for rows: Array in [_objective_rows, _prereq_rows]:
		for row: Dictionary in rows:
			for entry: Dictionary in row.get("vars", []):
				var inline: Variant = entry.get("control")
				if inline is MissionPlacePicker:
					pickers.append(inline)
			for entry: Dictionary in row.get("params_widgets", []):
				var control: Variant = entry.get("control")
				if control is MissionPlacePicker:
					pickers.append(control)
	for row: Dictionary in _zone_rows:
		var zone: Variant = row.get("poi")
		if zone is MissionPlacePicker:
			pickers.append(zone)
	return pickers


## The segment holding the form that asks the chart for a place: the builder's, which is the
## fourth one (browse, my missions, my creations, create). The player is taken back to the form they
## were filling in, not to the list of missions that opens the app.
func placement_segment() -> int:
	return 3


## Answers whether the picker takes the place, for the same reason [method set_placed] does.
##
## The rule is static and pure so a test can pin it without a picker that would create a POI: a
## picker that is WAITING takes the place, and one that is not takes it only while it holds no
## choice of its own.
static func _picker_wants_place(picker: MissionPlacePicker) -> bool:
	if picker.is_awaiting_chart():
		return true
	return picker.picked_id() == ""


## Answers whether the picker took the place, for the same reason [method set_placed] does.
func _deliver_place(control: Variant, place: Dictionary) -> bool:
	if not (control is MissionPlacePicker):
		return false
	var picker := control as MissionPlacePicker
	if not _picker_wants_place(picker):
		return false
	picker.accept_place(place)
	return true


# ---------------------------------------------------------------------------------------------
# Catalogue and options
# ---------------------------------------------------------------------------------------------

## Create-form categories: the catalogue's list, else every real entry of the browse enum.
func _category_options() -> Array:
	var out: Array = []
	var categories: Variant = _catalog.get("categories")
	if categories is Array and not (categories as Array).is_empty():
		for category: Variant in categories:
			var value := str(category)
			out.append([value, ServiceTypes.MISSION_CATEGORY_KEYS.get(value, value)])
		return out
	for entry: Array in CATEGORY_ENTRIES:
		if str(entry[0]) != "":
			out.append(entry)
	return out


## Kind options for one clause, filtered to the create form's current category: the catalogue
## marks each kind `all` or with an explicit category list (the service enforces the same pair at
## validate time). The label is the catalogue's own `name` — localized by the service, since
## PlayerServices sends Accept-Language with every call. No catalogue (or a category nothing
## matches) falls back to the full list, whose labels are the raw kind names.
func _kind_options(catalog_key: String, category: String) -> Array:
	var kinds: Variant = _catalog.get(catalog_key)
	if kinds is Array and not (kinds as Array).is_empty():
		var all: Array = []
		var allowed: Array = []
		for entry: Variant in kinds:
			if not (entry is Dictionary):
				continue
			var kind := str((entry as Dictionary).get("kind", ""))
			var pair := [kind, _kind_label(entry as Dictionary, kind)]
			all.append(pair)
			if _kind_fits_category(entry, category):
				allowed.append(pair)
		return allowed if not allowed.is_empty() else all
	if catalog_key == "prerequisiteKinds":
		var out: Array = []
		for kind: String in PREREQ_FALLBACK:
			out.append([kind, kind])
		return out
	return OBJECTIVE_TYPE_ENTRIES


## A kind's dropdown caption: the catalogue's localized `name` when it carries one, the raw kind
## otherwise (an old service, or a kind the catalogue never heard of).
static func _kind_label(entry: Dictionary, kind: String) -> String:
	var label: String = str(entry.get("name", "")).strip_edges()
	return label if label != "" else kind


## Does this catalogue entry allow [param category]? `all` covers everything, a list is an
## exact membership test; an absent field is tolerated (the dry-run is the enforcer).
static func _kind_fits_category(entry: Dictionary, category: String) -> bool:
	var allowed: Variant = entry.get("categories")
	if allowed is String:
		return str(allowed) == "all" or str(allowed) == category
	if allowed is Array:
		return (allowed as Array).has(category)
	return true


## The catalogue entry for one kind ({} when the catalogue never landed).
func _kind_entry(catalog_key: String, kind: String) -> Dictionary:
	var kinds: Variant = _catalog.get(catalog_key)
	if kinds is Array:
		for entry: Variant in kinds:
			if entry is Dictionary and str((entry as Dictionary).get("kind", "")) == kind:
				return entry
	return {}


## Refill an OptionButton from [value, label] pairs, keeping the previous selection when its value
## is still on offer (the catalogue landing must not reset what the player already picked).
func _fill_options(option: OptionButton, entries: Array) -> void:
	var previous: String = _enum_value(option)
	option.clear()
	for entry: Array in entries:
		option.add_item(tr(str(entry[1])))
		option.set_item_metadata(option.item_count - 1, str(entry[0]))
	var restored: bool = false
	if previous != "":
		for i: int in range(option.item_count):
			if str(option.get_item_metadata(i)) == previous:
				option.select(i)
				restored = true
				break
	if not restored and option.item_count > 0:
		option.select(0)


## The issuer block (corporation pick + funding selector) belongs to the corporation visibility
## only; a public contract is paid by its creator, so the whole row disappears.
func _update_corp_field() -> void:
	var corporate := _enum_value(_create_visibility) == "corporation"
	_create_corp_row.visible = corporate
	_escrow_caption.visible = corporate
	_create_escrow.visible = corporate


# ---------------------------------------------------------------------------------------------
# Local helpers
# ---------------------------------------------------------------------------------------------

## Empty a contract box after dropping its fields from the keyboard contract's registry.
func _clear_contract(box: VBoxContainer) -> void:
	var kept: Array[LineEdit] = []
	for field: LineEdit in _fields:
		if field != null and box.is_ancestor_of(field):
			continue
		kept.append(field)
	_fields = kept
	_clear(box)


## The clause's controls that die with the current kind (sentence variables, stacked title/params).
func _dynamic_fields(row: Dictionary) -> Array[LineEdit]:
	var out: Array[LineEdit] = []
	var title: Variant = row.get("title_field")
	if title is LineEdit:
		out.append(title)
	for entry: Variant in row.get("param_fields", []):
		if entry is Array and (entry as Array).size() >= 3 and (entry as Array)[2] is LineEdit:
			out.append((entry as Array)[2])
	var raw: Variant = row.get("param_raw")
	if raw is LineEdit:
		out.append(raw)
	for variable: Variant in row.get("vars", []):
		if variable is Dictionary and (variable as Dictionary).get("control") is LineEdit:
			out.append((variable as Dictionary)["control"])
	return out


## Every LineEdit of the clause, the static quantity field included (removal and reset tear it all
## down; a kind change only swaps the dynamic half).
func _row_fields(row: Dictionary) -> Array[LineEdit]:
	var out: Array[LineEdit] = _dynamic_fields(row)
	var qty: Variant = row.get("qty")
	if qty is LineEdit:
		out.append(qty)
	return out


## Drop a field the keyboard contract tracks — its clause (or kind) is being torn down.
func _forget_field(field: LineEdit) -> void:
	var index := _fields.find(field)
	if index >= 0:
		_fields.remove_at(index)


## A zone row's field text — a key the current kind does not own reads as "".
static func _zone_text(field: Variant) -> String:
	if field is LineEdit:
		return (field as LineEdit).text.strip_edges()
	return ""


## Prefill one zone field, leaving a value the player already typed alone.
static func _prefill_zone_field(field: Variant, value: String) -> void:
	if field is LineEdit and (field as LineEdit).text.strip_edges() == "":
		(field as LineEdit).text = value.strip_edges()
