extends ServicePanel

## Section "Radio" of the Social app: which channel each of our two radios is on ([VoiceRadio]), and the channels of
## our corporation ([ActiveCorporation]) with the ranks that hear them and speak on them. Its members read the second
## page; the CEO and the ranks holding `manage_radio` change it. Covers /api/me/radio and
## /api/corporations/{id}/radio-channels*.

## What a rank does on a channel.
enum { OUT, HEARS, SPEAKS }

const LIST_WIDTH: float = 420.0

var _picks: Array[OptionButton] = []
var _notes: Array[Label] = []
var _channels: ItemList
var _none: Label
var _editor: ServicePanel.Card
var _name: LineEdit
var _rank_rows: VBoxContainer
var _rank_picks: Dictionary = {}  # rank id -> its OptionButton
var _delete_button: Button
var _new_button: Button

var _corporation_id: String = ""
var _ranks: Array = []
## The channel being edited, "" for a new one.
var _channel_id: String = ""


func _build() -> void:
	add_chrome(_app_bar(tr("%%SVC_TAB_RADIO"), ServiceAppIcon.Kind.CONTACTS))
	var pages := _segments_pages(PackedStringArray([tr("%%SVC_TAB_MY_RADIOS"), tr("%%SVC_TAB_CORP_CHANNELS")]))
	_build_radios(pages[0])
	_build_channels(pages[1])
	add_chrome(_status_line())
	VoiceRadio.current().learned.connect(_fill_radios)
	_fill_radios()


func _build_radios(page: VBoxContainer) -> void:
	_frameless(page)
	var columns := _columns()
	for radio: int in VoiceRadio.RADIOS.size():
		var card := _panel(tr("%%SVC_RADIO_N") % (radio + 1))
		var pick := _option_enum([], 280.0)
		pick.item_selected.connect(func(_i: int) -> void: VoiceRadio.current().tune(radio, _enum_value(pick)))
		card.body.add_child(_form_field(tr("%%SVC_LBL_CHANNEL"), pick))
		var note := _label("", DIM)
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		card.body.add_child(note)
		_picks.append(pick)
		_notes.append(note)
		columns.add_child(card)
	page.add_child(columns)


func _fill_radios() -> void:
	var ours: VoiceRadio = VoiceRadio.current()
	for radio: int in _picks.size():
		var pick: OptionButton = _picks[radio]
		pick.clear()
		_add_choice(pick, tr("%%RADIO_OFF"), VoiceRadio.OFF)
		for channel: Dictionary in ours.channels():
			_add_choice(pick, VoiceRadio.name_of(channel), VoiceRadio.key_of(channel))
		var on: Dictionary = ours.tuned(radio)
		_select_enum_value(pick, VoiceRadio.OFF if on.is_empty() else VoiceRadio.key_of(on))
		var note: String = "" if on.is_empty() else tr("%%SVC_RADIO_OTHERS") % ours.others(on).size()
		if ours.is_lost(radio):
			note = tr("%%SVC_RADIO_LOST")
		if not on.is_empty() and not ours.may_speak(on):
			note += "\n" + tr("%%SVC_RADIO_LISTEN_ONLY")
		note += "\n" + tr("%%SVC_RADIO_KEY") % InputLabel.for_action(VoiceRadio.RADIOS[radio].key)
		_notes[radio].text = note.strip_edges()


func _add_choice(pick: OptionButton, text: String, value: String) -> void:
	pick.add_item(text)
	pick.set_item_metadata(pick.item_count - 1, value)


func _build_channels(page: VBoxContainer) -> void:
	_frameless(page)
	var columns := _columns()
	var list_card := _panel(tr("%%SVC_TAB_CORP_CHANNELS"))
	_fixed(list_card, LIST_WIDTH)
	_none = _label("", DIM)
	_none.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	list_card.body.add_child(_none)
	_channels = _list(260.0)
	_channels.item_selected.connect(func(_i: int) -> void: _edit(_selected_meta(_channels)))
	list_card.body.add_child(_channels)
	_new_button = _action_button(list_card.body, tr("%%SVC_ACT_NEW_CHANNEL"), func() -> void: _edit({}))
	columns.add_child(list_card)

	_editor = _panel(tr("%%SVC_LBL_CHANNEL"))
	_name = _field(tr("%%SVC_PH_CHANNEL_NAME"), 0.0)
	_name.max_length = 32
	_editor.body.add_child(_form_field(tr("%%SVC_LBL_NAME"), _name))
	_editor.body.add_child(_subheading(tr("%%SVC_LBL_CHANNEL_RANKS")))
	_rank_rows = VBoxContainer.new()
	_rank_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rank_rows.add_theme_constant_override("separation", 8)
	_editor.body.add_child(_scroll(_rank_rows))
	var actions := _actions_bar()
	_delete_button = _action_button(actions, tr("%%SVC_ACT_DELETE_CHANNEL"), func() -> void: _delete())
	ServiceStyle.apply_button_kind(_delete_button, ServiceStyle.ButtonKind.DANGER)
	actions.add_child(_spacer())
	_primary_button(actions, tr("%%SVC_ACT_SAVE"), func() -> void: _save())
	_editor.body.add_child(actions)
	columns.add_child(_editor)
	page.add_child(columns)
	_apply_channels({}, [])


func refresh() -> void:
	if not _begin_refresh():
		return
	await VoiceRadio.current().refresh()
	await _load_channels()
	_end_refresh()


func _load_channels() -> void:
	_corporation_id = ActiveCorporation.pick(await ActiveCorporation.ours())
	if _corporation_id == "":
		_apply_channels({}, [])
		return
	var ranks: Dictionary = await PlayerServices.corporation_ranks(_corporation_id)
	_apply_channels(await PlayerServices.corporation_radio_channels(_corporation_id), ServicePage.items_of(ranks))


## The channels of the corporation in [param result], and its [param ranks]. The editor is only for who may change them.
func _apply_channels(result: Dictionary, ranks: Array) -> void:
	_ranks = ranks
	var rows: Array = ServicePage.items_of(result)
	var data: Variant = result.get("data")
	var can_manage: bool = data is Dictionary and bool((data as Dictionary).get("canManage", false))
	_new_button.visible = can_manage
	_channels.clear()
	for row: Dictionary in rows:
		_channels.add_item(str(row.get("name", "")))
		_channels.set_item_metadata(_channels.item_count - 1, row)
	_channels.visible = not rows.is_empty()
	_none.visible = rows.is_empty()
	if _corporation_id == "":
		_none.text = tr("%%SVC_POI_CORP_NONE")
	elif not bool(result.get("ok", false)):
		_none.text = HttpClient.describe_error(result)
	else:
		_none.text = tr("%%SVC_MSG_NO_CHANNELS")
	_editor.visible = can_manage
	if can_manage:
		_edit({})


## Show [param channel] in the editor; an empty one is a channel to create.
func _edit(channel: Variant) -> void:
	if not (channel is Dictionary):
		return
	_channel_id = str((channel as Dictionary).get("id", ""))
	if _channel_id == "":
		_channels.deselect_all()
	_name.text = str((channel as Dictionary).get("name", ""))
	_delete_button.visible = _channel_id != ""
	var levels: Dictionary = {}
	for rank: Dictionary in (channel as Dictionary).get("ranks", []):
		levels[ServiceTypes.num(rank.get("rankId"))] = SPEAKS if bool(rank.get("canSpeak", true)) else HEARS
	_clear(_rank_rows)
	_rank_picks.clear()
	for rank: Dictionary in _ranks:
		var row := _row()
		var caption := _label(str(rank.get("name", "")), ServiceStyle.TEXT)
		caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(caption)
		if bool(rank.get("isCeo", false)):
			row.add_child(_label(tr("%%SVC_RADIO_CEO"), DIM))
		else:
			var pick := _option_enum([[OUT, "%%SVC_RADIO_OUT"], [HEARS, "%%SVC_RADIO_HEARS"], [SPEAKS, "%%SVC_RADIO_SPEAKS"]],
					220.0)
			pick.select(int(levels.get(ServiceTypes.num(rank.get("id")), OUT)))
			_rank_picks[ServiceTypes.num(rank.get("id"))] = pick
			row.add_child(pick)
		_rank_rows.add_child(row)


## The ranks as the editor has them, for the service.
func _picked_ranks() -> Array:
	var out: Array = []
	for rank_id: int in _rank_picks:
		var level: int = (_rank_picks[rank_id] as OptionButton).selected
		if level != OUT:
			out.append({"rankId": rank_id, "canSpeak": level == SPEAKS})
	return out


func _save() -> void:
	release_fields()
	var channel_name: String = _name.text.strip_edges()
	if channel_name == "":
		_say(tr("%%SVC_MSG_CHANNEL_NAME"), WARN)
		return
	var result: Dictionary = await PlayerServices.corporation_radio_channel_save(_corporation_id, _channel_id,
			channel_name, _picked_ranks())
	if _report(result, tr("%%SVC_MSG_CHANNEL_SAVED")):
		await _load_channels()


func _delete() -> void:
	if _channel_id == "":
		return
	var result: Dictionary = await PlayerServices.corporation_radio_channel_delete(_corporation_id, _channel_id)
	if _report(result, tr("%%SVC_MSG_CHANNEL_DELETED")):
		await _load_channels()
