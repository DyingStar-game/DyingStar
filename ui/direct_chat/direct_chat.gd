class_name DirectChat
extends PanelContainer

signal send_message

const CrowdTalk := preload("res://scenes/_universe/characters/crowd/crowd_talk.gd")

## Channel enum name -> its translation key.
const CHANNEL_LABELS : Dictionary = {
	"GENERAL": "%%CHAT_GENERAL",
	"DIRECT_MESSAGE": "%%CHAT_DIRECT_MESSAGE",
	"GROUP": "%%CHAT_GROUP",
	"CORPORATION": "%%CHAT_CORPORATION",
	"REGION": "%%CHAT_REGION",
	"UNSPECIFIED": "%%CHAT_UNSPECIFIED",
	"SAY": "%%CHAT_SAY",
}
## The log's tabs, in the order they are shown: the first shows every channel, each of the others one
## channel only (ChatChannel.ChannelE), so a busy channel does not bury the one the player follows.
## Private messages have their own pinned bar (DmHeader) and no tab. After "All", ChatChannel.POSTABLE,
## the channel menu's entries, in its order (test_chat_tabs checks it).
const FILTER_ALL: int = -1
const FILTERS: Array[int] = [FILTER_ALL, ChatChannel.ChannelE.GENERAL, ChatChannel.ChannelE.SAY,
		ChatChannel.ChannelE.GROUP, ChatChannel.ChannelE.CORPORATION]
## How see-through the tabs are at rest (0..1), when a filter is on: the mouse drives the camera then, so
## they only remind which channel the log is narrowed to.
const TABS_REST_ALPHA: float = 0.55
## How see-through (0..1) the tab of a channel the player cannot write to now is (no squad, no corporation).
const TABS_INACTIVE_ALPHA: float = 0.4
## The keys that answer wherever the player is, typing included: the captures and the bug report. A bug
## in the chat is reported with the chat open.
const PASS_THROUGH_ACTIONS: Array[StringName] = [&"bug_report", &"screenshot", &"screenshot_debug"]

## Line where the player types a message; Enter sends it on the selected channel, then closes write mode.
@export var input_field: LineEdit
## Chat log: received messages are appended here as BBCode ([time] (channel) author: text).
@export var output_field: RichTextLabel
#@export var channel_selector: OptionButton

var is_shown: bool = false

var can_write: bool = false
var loggin := "all"

## Messages the log holds before it is trimmed, and how many of the newest a trim keeps.
const _LOG_MAX: int = 100
const _LOG_KEEP: int = 50

# List for storing messages
var messages_list: Array[ChatMessage] = []
var messages_waiting: Array[ChatMessage] = []

# Forced colors in hexadecimal according to channel
var forced_colors := {
	str(ChatChannel.ChannelE.GENERAL): "FFFFFF",
	str(ChatChannel.ChannelE.UNSPECIFIED): "AAAAAA",
	str(ChatChannel.ChannelE.GROUP): "27C8F5",
	str(ChatChannel.ChannelE.CORPORATION): "D327F5",
	str(ChatChannel.ChannelE.REGION): "F7F3B5",
	str(ChatChannel.ChannelE.DIRECT_MESSAGE): "79F25E",
	str(ChatChannel.ChannelE.SAY): "FFD27A"
}

# Panel backgrounds toggled by write mode: a semi-transparent box while typing
# (Enter mode), an empty (fully transparent) box at rest — so the log has no
# background once a message is sent or the input closes. Readability at rest comes
# from the text outline. NB: removing the override would fall back to the theme's
# default (opaque) panel, so we always re-apply the empty box instead.
var _write_bg: StyleBoxFlat
var _empty_bg: StyleBoxEmpty

@onready var channel_selector: OptionButton = $MarginContainer/VBoxContainer/HBoxContainer/ChannelSelector
@onready var input_bar: HBoxContainer = $MarginContainer/VBoxContainer/HBoxContainer
## The tabs that narrow the log to one channel (FILTERS). Clicked while writing, the only time the mouse
## is free.
@onready var filter_tabs: HBoxContainer = $MarginContainer/VBoxContainer/FilterTabs
## The tabs, one flat toggle button per filter (FILTERS order): a button, and not a TabBar, because a
## TabBar cannot give one tab its own text colour -- each channel's tab is written in its colour.
var _tab_buttons: Array[Button] = []
## The filters (FILTERS values) that received a message not shown since: their tab carries a mark.
var _unread: Dictionary = {}
## The channel the log is narrowed to, FILTER_ALL for every channel.
var _filter: int = FILTER_ALL
## The pinned private conversation: who we are talking to. Its OWN bar rather than an entry in
## the channel selector — there is one private thread at a time, and listing every correspondent
## in the selector is what this bar replaces.
@onready var dm_header: PanelContainer = $MarginContainer/VBoxContainer/DmHeader
@onready var dm_peer_button: Button = $MarginContainer/VBoxContainer/DmHeader/DmHeaderRow/DmPeerName
@onready var dm_close_button: Button = $MarginContainer/VBoxContainer/DmHeader/DmHeaderRow/DmClose
## Background of that bar. The panel itself is transparent at rest (see _empty_bg), so a pinned
## conversation needs a box of its own to be readable.
var _dm_bg: StyleBoxFlat
## The pinned peer whose thread the log is filtered on, or "" for no private conversation.
var _dm_filter_peer: String = ""

func _enter_tree() -> void:
	if not OS.has_feature("dedicated_server"):
		# _enter_tree fires again on every reparent of an ancestor (reparent = tree exit + re-enter),
		# but signal connections survive a tree exit, so guard against connecting the same callable twice.
		if not is_connected("visibility_changed", _on_visibility_changed):
			connect("visibility_changed", _on_visibility_changed)

func _ready():
	# Shown by default (F12 still toggles it). MOUSE_FILTER_IGNORE so the always-visible
	# panel never steals the mouse/look from gameplay; its children (input field, channel
	# selector) still receive clicks while writing.
	visible = true
	is_shown = visible
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	# The input bar (channel selector + text field) stays hidden until the player
	# presses Enter to write; the message log is always visible.
	input_bar.visible = false

	# Build the write-mode backdrop once (applied to the panel only while typing).
	_write_bg = StyleBoxFlat.new()
	_write_bg.bg_color = Color(0, 0, 0, 0.4)
	_write_bg.content_margin_left = 8.0
	_write_bg.content_margin_top = 4.0
	_write_bg.content_margin_right = 8.0
	_write_bg.content_margin_bottom = 4.0
	_write_bg.corner_radius_top_left = 4
	_write_bg.corner_radius_top_right = 4
	_write_bg.corner_radius_bottom_right = 4
	_write_bg.corner_radius_bottom_left = 4
	# Empty (transparent) box applied at rest — re-applied instead of removing the
	# override, which would otherwise fall back to the theme's opaque default panel.
	_empty_bg = StyleBoxEmpty.new()
	add_theme_stylebox_override("panel", _empty_bg)
	# The log's scrollbar is for write mode only: at rest the mouse drives the camera, so the bar
	# could never be used and only stood over the end of the lines.
	_set_scrollbar_shown(false)

	_build_filter_tabs()
	channel_selector.item_selected.connect(func(_at: int) -> void: _tint_selector())
	_show_filter_tabs()

	# Populate the channel selector (inactive channels are greyed — see _refresh_channels).
	_refresh_channels()

	# Bind the UI to the chat transport for the local player only (not remote copies,
	# not the headless server). The owning Player's remote_player flag is the reliable
	# local/remote signal here (clients talk to Horizon over WebSocket, not Godot's
	# multiplayer peer, so is_multiplayer_authority() is not usable).
	if _is_local():
		send_message.connect(ChatNetwork.publish_message)
		ChatNetwork.message_received.connect(receive_message_from_server)
		ChatNetwork.channels_changed.connect(_refresh_channels)
		# Contacts app → "Message": the DM provider is already registered, just land on the
		# channel (channels_changed has already refreshed the list by the time this fires)
		# and reveal the log in case the player hid it with F12.
		ChatNetwork.dm_requested.connect(_on_dm_requested)
		ChatNetwork.dm_peer_changed.connect(_on_dm_peer_changed)
		ChatNetwork.peer_name_resolved.connect(_on_peer_name_resolved)
		ChatNetwork.pending_dm_peer.connect(_on_pending_dm_peer)
		dm_peer_button.pressed.connect(_on_dm_peer_button)
		dm_close_button.pressed.connect(_on_dm_close_button)
		dm_close_button.tooltip_text = tr("%%CHAT_DM_CLOSE")
		_dm_bg = StyleBoxFlat.new()
		_dm_bg.bg_color = Color(0.0, 0.0, 0.0, 0.55)
		_dm_bg.content_margin_left = 8.0
		_dm_bg.content_margin_top = 4.0
		_dm_bg.content_margin_right = 8.0
		_dm_bg.content_margin_bottom = 4.0
		_dm_bg.corner_radius_top_left = 4
		_dm_bg.corner_radius_top_right = 4
		_dm_bg.corner_radius_bottom_left = 4
		_dm_bg.corner_radius_bottom_right = 4
		dm_header.add_theme_stylebox_override("panel", _dm_bg)
		_refresh_dm_header()
		ChatNetwork.ensure_connected()

## True only for the local player's chat (not remote player copies, not the server).
##
## The body is found with [method Player.of], NOT `owner`: this node is an `instance=` of
## direct_chat.tscn inside player.tscn, so `owner` is the scene root rather than the Player — the
## test never passed, the chat was never wired to the transport and F12 did nothing.
func _is_local() -> bool:
	if OS.has_feature("dedicated_server"):
		return false
	var player := Player.of(self)
	return player != null and not player.remote_player

func _on_visibility_changed() -> void:
	pass

## Rebuild the channel dropdown: every channel is listed, but the ones with no
## active topic (GROUP/CORPORATION/REGION, whose context the transport resolves
## from social) are greyed out. They light up automatically once ChatNetwork has a
## non-empty id for them — this is the multi-channel extension point. The channel the player was
## on survives a rebuild when it is still active, so a provider landing mid-session (group joined)
## does not throw them back to GENERAL.
##
## DIRECT_MESSAGE is deliberately absent: the private thread is the pinned bar (see
## _refresh_dm_header), so listing it here would put one more entry in a menu that the player
## would otherwise have to open to find out who they are talking to.
func _refresh_channels() -> void:
	var previous: int = channel_selector.get_selected_id()
	channel_selector.clear()
	var active: Array = ChatNetwork.active_channels()
	for channel: int in ChatChannel.POSTABLE:
		var index: int = channel_selector.item_count
		# Use the enum value as the item id so get_selected_id() returns the channel.
		# The enum name is an identifier ("CORPORATION"), not something to show a player. Falls
		# back to the raw name so a new channel is visible straight away rather than blank.
		var name : String = str(ChatChannel.ChannelE.keys()[channel])
		channel_selector.add_icon_item(channel_mark(channel), str(CHANNEL_LABELS.get(name, name)), channel)
		if not (channel in active):
			channel_selector.set_item_disabled(index, true)
			channel_selector.set_item_tooltip(index, tr(inactive_reason(channel)))
	_mark_inactive_tabs(active)
	var wanted: int = previous if previous in active else ChatChannel.ChannelE.GENERAL
	var wanted_index: int = channel_selector.get_item_index(wanted)
	if wanted_index == -1:
		wanted_index = channel_selector.get_item_index(ChatChannel.ChannelE.GENERAL)
	if wanted_index != -1:
		channel_selector.select(wanted_index)
	_tint_selector()
	_refresh_dm_header()


## Why [param channel] cannot be written to now (a translation key): no squad, no corporation. Pure.
static func inactive_reason(channel: int) -> String:
	match channel:
		ChatChannel.ChannelE.GROUP:
			return "%%CHAT_NO_GROUP"
		ChatChannel.ChannelE.CORPORATION:
			return "%%CHAT_NO_CORPORATION"
	return "%%CHAT_SOON"


## The tab of a channel that cannot be written to now is faded and says why, as its menu entry does: it
## still opens (its past lines stay readable), but a click on it says why nothing will be sent there.
func _mark_inactive_tabs(active: Array) -> void:
	for i: int in _tab_buttons.size():
		var filter: int = FILTERS[i]
		var off: bool = filter != FILTER_ALL and not (filter in active)
		_tab_buttons[i].self_modulate.a = TABS_INACTIVE_ALPHA if off else 1.0
		_tab_buttons[i].tooltip_text = tr(inactive_reason(filter)) if off else ""


## The pinned bar: the correspondent's name, and nothing at all when no private thread is open.
## The button is the switcher — it lists every thread the player has, so the pinned conversation
## is reachable without opening the contacts app again.
func _refresh_dm_header() -> void:
	var peer: String = ChatNetwork.dm_peer()
	_dm_filter_peer = peer
	dm_header.visible = peer != ""
	if peer == "":
		return
	var name_text: String = ChatNetwork.display_name_of(peer)
	if name_text == "":
		# We know the person exists (their message arrived), we just have not asked social yet.
		name_text = tr("%%CHAT_DM_UNRESOLVED")
	dm_peer_button.text = tr("%%CHAT_DM_HEADER") % name_text
	var pending: int = 0
	for entry: Dictionary in ChatNetwork.dm_peers():
		if bool(entry["pending"]):
			pending += 1
	dm_peer_button.tooltip_text = tr("%%CHAT_DM_PICK") if pending > 0 else \
			tr("%%CHAT_DM_PICK_PLAIN")


## Pinning a different correspondent empties the log: what it holds belongs to the thread that was
## on show, and leaving it there would show one person's conversation under another person's name.
func _on_dm_peer_changed(peer_id: String, _display_name: String) -> void:
	if peer_id != _dm_filter_peer:
		messages_list.clear()
		output_field.clear()
	_refresh_dm_header()


func _on_peer_name_resolved(peer_id: String, _display_name: String) -> void:
	# Only redraw when it is the pinned one: a name landing for somebody else changes the picker,
	# which is rebuilt when it is next opened.
	if peer_id == _dm_filter_peer:
		_refresh_dm_header()


func _on_pending_dm_peer(_peer_id: String, _display_name: String) -> void:
	if _dm_filter_peer == "":
		_refresh_dm_header()


## Unpin: the bar goes away and the log goes back to the shared channels, so the player can
## post without a private thread being implied. The conversation is not forgotten — it stays
## in the switcher.
func _on_dm_close_button() -> void:
	ChatNetwork.close_dm()


## Open the switcher: every thread we have, the ones with something new first. Only people the
## player has actually spoken to — this is a conversation list, not the whole contacts list.
func _on_dm_peer_button() -> void:
	var menu := PopupMenu.new()
	add_child(menu)
	for entry: Dictionary in ChatNetwork.dm_peers():
		var name_text: String = str(entry["name"])
		if name_text == "":
			name_text = tr("%%CHAT_DM_UNRESOLVED")
		if bool(entry["pending"]):
			name_text = tr("%%CHAT_DM_HAS_NEW") % name_text
		menu.add_item(name_text)
		menu.set_item_metadata(menu.item_count - 1, str(entry["id"]))
	menu.id_pressed.connect(func(id: int) -> void:
		ChatNetwork.start_dm(str(menu.get_item_metadata(id)))
		menu.queue_free())
	menu.canceled.connect(menu.queue_free)
	menu.popup_at_position(
			dm_peer_button.get_screen_position() + Vector2(0.0, dm_peer_button.size.y))


## A DM was opened from outside (contacts app → Message): land on the DM channel. The list
## has already been refreshed by channels_changed (set_id_provider fires it before
## dm_requested), so this only has to select — and reveal the log if it was hidden.
func _on_dm_requested(_peer_id: String) -> void:
	_show_chat()

## Select the next ACTIVE (non-greyed) channel, wrapping around. Inactive channels
## are skipped so the player never lands on a channel they cannot post to.
func _cycle_channel() -> void:
	var count: int = channel_selector.item_count
	if count == 0:
		return
	var current: int = channel_selector.selected
	for offset in range(1, count + 1):
		var next: int = (current + offset) % count
		if not channel_selector.is_item_disabled(next):
			channel_selector.select(next)
			return

func _on_input_text_text_submitted(message: String) -> void:
	# Enter inside the input line: send (when not empty), then leave write mode.
	if message.strip_edges() != "":
		var chat_message = ChatMessage.new(message, channel_selector.get_selected_id())
		if chat_message.channel == ChatChannel.ChannelE.SAY:
			if not _say(message):
				return  # refused and explained in the log: the text stays in the field to be fixed
		else:
			send_message.emit(chat_message)
	input_field.text = ""
	_stop_writing()

## Time (ms) of the last line said, so the client does not flood the server (see SayMessage.MIN_INTERVAL).
var _last_say_ms: int = -100000

## Say [param message] to the players around: the game server replicates it to whoever sees our
## avatar (GORC) and they show it as a bubble. We log it ourselves, since the echo is not sent back.
## Returns false when the line was refused here (the log says why); the server checks again and answers
## through [method show_say_rejected] if it refuses too.
func _say(message: String) -> bool:
	var now_ms: int = Time.get_ticks_msec()
	var error: String = SayMessage.check(message, (now_ms - _last_say_ms) / 1000.0, 0)
	if error != "":
		show_say_rejected(error)
		return false
	var text: String = SayMessage.sanitize(message)
	_last_say_ms = now_ms
	var me: Player = Player.of(self)
	if me == null:
		return false
	# The SAME action an NPC's lines use ("dialog"): every game server already understands it, and the
	# line then follows the NPC path to the end (queue, `conversation`, bubble over the head).
	# `lang`: the language of the game, for an NPC that answers in the language it is spoken to.
	# `to`: who we looked at when we started to write.
	me.client_send_action_to_server({"action": "dialog", "text": text, "lang": TranslationServer.get_locale(),
			"to": _spoken_to})
	receive_message_from_server(ChatMessage.new(text, ChatChannel.ChannelE.SAY, Globals.player_name))
	me.speech().said(text, _spoken_to)
	return true

## Tell the player in the log that a line was not said, and why (a [constant SayMessage] ERR_* reason).
func show_say_rejected(error: String) -> void:
	var reason: String = tr(SayMessage.message_key(error))
	if error == SayMessage.ERR_TOO_LONG:
		reason = reason % SayMessage.MAX_LENGTH  # the only message that names a number
	if _is_talking():
		_talk.refuse(reason)
		return
	receive_message_from_server(ChatMessage.new(
			"[color=#FF6B6B]%s[/color]" % reason, ChatChannel.ChannelE.UNSPECIFIED, tr("%%CHAT_SAY_NOTICE")))

## What a tab is called: "All", or its channel's name.
static func filter_label(filter: int) -> String:
	if filter == FILTER_ALL:
		return "%%CHAT_TAB_ALL"
	return str(CHANNEL_LABELS.get(str(ChatChannel.ChannelE.keys()[filter]), ""))


## Whether a message of [param channel] is shown while the log is narrowed to [param filter]. The chat's
## own notices (UNSPECIFIED: a line refused, and why) show on every tab: they answer what the player just
## did there. Static and pure.
static func passes_filter(channel: int, filter: int) -> bool:
	return filter == FILTER_ALL or channel == filter or channel == ChatChannel.ChannelE.UNSPECIFIED


## Whether [param event] is one of the keys that answer everywhere (PASS_THROUGH_ACTIONS). Static.
static func passes_through(event: InputEvent) -> bool:
	for action: StringName in PASS_THROUGH_ACTIONS:
		if InputMap.has_action(action) and event.is_action(action):
			return true
	return false


## One flat toggle button per filter, written in its channel's colour ("All" in white), the picked one
## on a dark backing. Focus none: Tab cycles the channel while typing, it must not walk the buttons.
func _build_filter_tabs() -> void:
	var group := ButtonGroup.new()
	var picked := StyleBoxFlat.new()
	picked.bg_color = Color(0.0, 0.0, 0.0, 0.55)
	picked.set_content_margin_all(4.0)
	picked.set_corner_radius_all(3)
	var plain := StyleBoxEmpty.new()
	plain.set_content_margin_all(4.0)
	for i: int in FILTERS.size():
		var tab := Button.new()
		tab.text = filter_label(FILTERS[i])
		tab.toggle_mode = true
		tab.button_group = group
		tab.focus_mode = Control.FOCUS_NONE
		tab.expand_icon = false
		tab.add_theme_stylebox_override("normal", plain)
		tab.add_theme_stylebox_override("hover", plain)
		tab.add_theme_stylebox_override("pressed", picked)
		tab.add_theme_stylebox_override("hover_pressed", picked)
		var colour: Color = tab_colour(FILTERS[i])
		for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
			tab.add_theme_color_override(state, colour)
		tab.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
		tab.add_theme_constant_override("outline_size", 4)
		tab.pressed.connect(_on_filter_tab_changed.bind(i))
		filter_tabs.add_child(tab)
		_tab_buttons.append(tab)
	_tab_buttons[0].button_pressed = true


## The colour a tab is written in: its channel's (forced_colors), white for "All".
func tab_colour(filter: int) -> Color:
	return Color.WHITE if filter == FILTER_ALL else Color(get_hexa_color_from_hash(str(filter)))


## Show the log through the filter at [param index] in FILTERS, as a click on its tab does.
func select_filter(index: int) -> void:
	_tab_buttons[clampi(index, 0, _tab_buttons.size() - 1)].button_pressed = true
	_on_filter_tab_changed(index)


## Which tabs a message of [param channel] marks unread while the log shows [param filter]: none when
## it is shown; else its own channel's tab (when it has one) and "All", which would have shown it.
## Static and pure.
static func tabs_marked_by(channel: int, filter: int) -> Array[int]:
	var marked: Array[int] = []
	if passes_filter(channel, filter):
		return marked
	if FILTERS.has(channel):
		marked.append(channel)
	marked.append(FILTER_ALL)
	return marked


## The mark on the tabs whose channel received a message not shown since: the tab's own colour, so
## it reads as "something new on this channel", not as a decoration.
func _show_unread() -> void:
	for i: int in _tab_buttons.size():
		var filter: int = FILTERS[i]
		_tab_buttons[i].icon = BugReportDialog.mark_of(tab_colour(filter)) if _unread.has(filter) else null


## A tab was picked: the log shows that channel only, and what is typed next goes there too when the
## channel can be written to -- following a channel and answering on another is never what is meant.
## What it held unread is seen now ("All" shows everything: nothing stays unread).
func _on_filter_tab_changed(tab: int) -> void:
	_filter = FILTERS[clampi(tab, 0, FILTERS.size() - 1)]
	if _filter == FILTER_ALL:
		_unread.clear()
	else:
		_unread.erase(_filter)
	_show_unread()
	_rebuild_log()
	_show_filter_tabs()
	var at: int = channel_selector.get_item_index(_filter) if _filter != FILTER_ALL else -1
	if at != -1 and not channel_selector.is_item_disabled(at):
		channel_selector.select(at)
		_tint_selector()
	elif at != -1:
		# The tab opens, but nothing typed will go there: say so, rather than keep writing on the last
		# channel without a word (playtest 2026-11-29: on the Squad tab, the lines went to Corporation).
		receive_message_from_server(ChatMessage.new(tr(inactive_reason(_filter)),
				ChatChannel.ChannelE.UNSPECIFIED, tr("%%CHAT_SAY_NOTICE")))
	if can_write:
		input_field.grab_focus()  # the click on the tab took it


## The round mark of [param channel]'s colour (forced_colors), for its tab and its entry in the
## selector: the same colour its lines' time takes, so a tab, a line and the channel written to match.
func channel_mark(channel: int) -> Texture2D:
	return BugReportDialog.mark_of(Color(get_hexa_color_from_hash(str(channel))))


## The selector's text in the colour of the channel it will send to.
func _tint_selector() -> void:
	var channel: int = channel_selector.get_selected_id()
	if channel < 0:
		channel_selector.remove_theme_color_override("font_color")
		return
	var colour := Color(get_hexa_color_from_hash(str(channel)))
	for state: String in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color"]:
		channel_selector.add_theme_color_override(state, colour)


## The tabs are there while writing, and stay, faded, while the log is narrowed: a log that hides
## channels must say so.
func _show_filter_tabs() -> void:
	filter_tabs.visible = can_write or _filter != FILTER_ALL
	filter_tabs.modulate.a = 1.0 if can_write else TABS_REST_ALPHA


## Whether the log, open to write in it ([param reading]) or at rest, shows a message of [param channel]: what is said around
## is read in the subtitles, and only kept here for whoever opens the chat. Static and pure.
static func shows_line(channel: int, filter: int, reading: bool) -> bool:
	return passes_filter(channel, filter) and (reading or channel != ChatChannel.ChannelE.SAY or filter == channel)


## The chat itself is open to write in (not a line to somebody before us).
func _is_reading() -> bool:
	return can_write and not _is_talking()


## The log again from the messages kept, each with its own time, the tab's channel only.
func _rebuild_log() -> void:
	output_field.clear()
	for message: ChatMessage in messages_list:
		if shows_line(message.channel, _filter, _is_reading()):
			parse_message(message)


## While typing, TAB cycles the channel and Escape closes the input. Both are caught
## here (in _input, before the GUI focus system) — otherwise the focused input field
## consumes TAB (focus change) and Escape before _unhandled_input sees them. TAB is a
## fixed text-field key (not a rebindable action).
func _input(event: InputEvent) -> void:
	if not _is_local() or not can_write:
		return
	if event is InputEventKey and event.pressed and event.keycode == KEY_TAB:
		# Swallow EVERY TAB while typing, auto-repeat echoes included: an unconsumed echo reaches
		# Godot's GUI focus system (ui_focus_next), which then walks the focus through every
		# focusable control on screen. Only the initial press cycles the channel, so holding TAB
		# does not spin through the list.
		if not event.echo and not _is_talking():
			_cycle_channel()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("pause"):
		# Escape while typing closes the input (cancels writing) without pausing.
		_stop_writing()
		get_viewport().set_input_as_handled()

func _unhandled_input(event):
	if not _is_local(): return

	if not is_shown and not _is_talking():
		# F12 reveals the chat.
		if event.is_action_pressed("toggle_chat"):
			_show_chat()
			get_viewport().set_input_as_handled()
		return

	# Chat is visible.
	if event.is_action_pressed("toggle_chat"):
		_hide_chat()
		get_viewport().set_input_as_handled()
		return

	# Escape while typing is handled in _input (closes the input). Here it belongs to the pause menu:
	# we let it through untouched. This used to set the game state to PAUSE_MENU itself WITHOUT
	# opening any menu, which made the state lie — _menu_open() reads exactly that value to decide
	# whether player input is locked, so it reported "paused" with nothing on screen. One owner for
	# the pause state, and it is the node that actually shows the menu.
	if event.is_action_pressed("pause"):
		return

	if not can_write:
		# Enter opens the input line for typing.
		if event.is_action_pressed("write_in_chat"):
			_start_writing()
			get_viewport().set_input_as_handled()
	else:
		# While writing, Enter is consumed by the LineEdit (-> _on_input_text_text_submitted,
		# which sends and closes). A mouse click cancels writing without sending.
		# Everything else is swallowed, so no key of the game answers under the text -- but for the
		# capture and bug report keys, which this node (deep in the tree) is asked about before the
		# autoload that holds them: swallowed here, F9 did nothing while the chat was being typed in.
		if passes_through(event):
			return
		if event is InputEventMouseButton:
			_stop_writing()
		get_viewport().set_input_as_handled()

## Show the chat panel (messages visible, not yet in write mode).
func _show_chat() -> void:
	visible = true
	is_shown = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE

## Hide the chat panel, making sure we are not left stuck in write mode.
func _hide_chat() -> void:
	_stop_writing()
	visible = false
	is_shown = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE

## The uuid of who the line being written is said to, "" for whoever is around.
var _spoken_to: String = ""

## The line written to somebody before us, made at the first word.
var _talk: TalkLine = null


## Write to whoever the player looks at, or to [param to] (a uuid: a citizen who was just asked): a line under the
## subtitles, the chat itself stays as it is.
func speak(to: String = "") -> void:
	if can_write:
		return
	var me: Player = Player.of(self)
	var person: Node3D = me.speech().aimed_person() if me != null else null
	_spoken_to = to if to != "" else (str(person.get("client_uuid")) if person != null else "")
	var listener: String = "" if _spoken_to == "" else tr("%%CHAT_SOMEONE_HERE")
	if person != null and str(person.get("client_uuid")) == _spoken_to:
		listener = CrowdTalk.shown_name(str(person.name), listener)
	if _talk == null:
		_talk = TalkLine.new()
		_talk.submitted.connect(_on_talk_submitted)
		add_child(_talk)
	can_write = true
	_talk.open(listener)


func _on_talk_submitted(text: String) -> void:
	if _say(text):
		_stop_talking()


## Whether a line to somebody before us is being written.
func _is_talking() -> bool:
	return _talk != null and _talk.visible


func _stop_talking() -> void:
	_talk.close()
	can_write = false


## Take who the player looks at as the listener, and name them in the empty input line.
func _choose_listener() -> void:
	var me: Player = Player.of(self)
	var person: Node3D = me.speech().aimed_person() if me != null else null
	_spoken_to = str(person.get("client_uuid")) if person != null else ""
	_show_listener(CrowdTalk.shown_name(str(person.name), tr("%%CHAT_SOMEONE_HERE")) if person != null else "")


func _show_listener(listener: String) -> void:
	if channel_selector.get_selected_id() != ChatChannel.ChannelE.SAY:
		input_field.placeholder_text = ""
	elif listener.is_empty():
		input_field.placeholder_text = tr("%%CHAT_SAY_AROUND")
	else:
		input_field.placeholder_text = tr("%%CHAT_SAY_TO") % listener


## Focus the input line: the player can type and the mouse is freed.
func _start_writing() -> void:
	_choose_listener()
	can_write = true
	_rebuild_log()
	input_bar.visible = true
	# Show the backdrop only while typing, for comfort when composing a message.
	add_theme_stylebox_override("panel", _write_bg)
	_set_scrollbar_shown(true)
	_show_filter_tabs()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	input_field.grab_focus()

## Leave write mode: release the input line and recapture the mouse for gameplay.
func _stop_writing() -> void:
	if _is_talking():
		_stop_talking()
		return
	if input_field.has_focus():
		input_field.release_focus()
	can_write = false
	_rebuild_log()
	input_bar.visible = false
	# Back to the transparent box → the log is background-free once the message is
	# sent or the input closes (re-apply, don't remove — see _ready).
	add_theme_stylebox_override("panel", _empty_bg)
	_set_scrollbar_shown(false)
	_show_filter_tabs()
	# Back to the newest line: with the bar gone, a log left scrolled up would just look frozen.
	# Reaching the bottom also resumes scroll_following for the next messages.
	output_field.scroll_to_line(maxi(output_field.get_line_count() - 1, 0))
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

## Show the log's scrollbar (write mode) or not (at rest). Faded rather than hidden: RichTextLabel
## shows and hides the bar itself whenever the text outgrows the panel, so `visible = false` would not
## hold. The lines keep wrapping short of the bar, so nothing reflows when it comes back.
func _set_scrollbar_shown(shown: bool) -> void:
	output_field.get_v_scroll_bar().modulate.a = 1.0 if shown else 0.0

# Receives a message from the server
func receive_message_from_server(receveid_message: ChatMessage) -> void:
	# A private message belongs to its own thread. The log shows the pinned conversation only, so
	# a DM from somebody else is not printed here: one log, one conversation, or three people
	# talk over each other. It is NOT lost — ChatNetwork flagged that correspondent as pending,
	# so the switcher offers their thread and opening it fills the log from what they sent.
	if _is_dm(receveid_message) and receveid_message.peer_id != _dm_filter_peer:
		return
	messages_list.append(receveid_message)
	if messages_list.size() > _LOG_MAX:
		# Rebuilt from the newest _LOG_KEEP only, each line with its own time (see parse_message).
		messages_list = messages_list.slice(-_LOG_KEEP)
		_rebuild_log()
	elif shows_line(receveid_message.channel, _filter, _is_reading()):
		parse_message(receveid_message)
	var marked: Array[int] = tabs_marked_by(receveid_message.channel, _filter)
	if not marked.is_empty():
		for filter: int in marked:
			_unread[filter] = true
		_show_unread()


## True for a private message — one that belongs to a thread of its own.
func _is_dm(message: ChatMessage) -> bool:
	return message.channel == ChatChannel.ChannelE.DIRECT_MESSAGE


## What the log prints in parentheses for a message: the channel for a shared one, and the
## correspondent's name for a private one. The enum name "DIRECT_MESSAGE" is an identifier,
## not something a player should read.
func _channel_tag(message: ChatMessage) -> String:
	if message.channel == ChatChannel.ChannelE.UNSPECIFIED:
		return ""
	if _is_dm(message):
		var peer_name: String = ChatNetwork.display_name_of(message.peer_id)
		if peer_name == "":
			peer_name = tr("%%CHAT_DM_UNRESOLVED")
		return tr("%%CHAT_DM_TO") % peer_name
	if message.channel == ChatChannel.ChannelE.SAY:
		return "(" + tr(CHANNEL_LABELS["SAY"]) + ") "
	# The shared channels say nothing more: the tabs name them, and the time takes the channel's
	# colour, which tells them apart on "All" ("(GENERAL)" on every line was noise, playtest 2026-11-28).
	# Said lines keep theirs: they are heard around the speaker, not read on a channel.
	return ""


## Append one message to the log.
func parse_message(message_to_parse: ChatMessage) -> void:
	# The message's own time (stamped when it arrived), not the clock now: a log rebuilt after a trim
	# prints every line again, and each must keep the time it came in at.
	var at: Dictionary = Time.get_datetime_dict_from_unix_time(
			int(message_to_parse.creation_schedule) + Time.get_time_zone_from_system().bias * 60)
	# To the minute: the seconds made every line longer and said nothing a reader uses.
	var gdh: String = "%02d:%02d" % [at.hour, at.minute]
	var channel_colour: String = get_hexa_color_from_hash(str(message_to_parse.channel))

	# Order: [time] (channel) name: message — the channel's tag only where it still says something.
	output_field.append_text(
		"[color=#%s][%s][/color] [color=#%s]%s[/color][color=#%s]%s[/color]: %s\n" % [
			channel_colour,
			gdh,
			channel_colour,
			(_channel_tag(message_to_parse)),
			get_hexa_color_from_hash(message_to_parse.author),
			message_to_parse.author,
			message_to_parse.content
		]
	)


# Returns a random but constant hex color code for a given text
func get_hexa_color_from_hash(text: String) -> String:
	if forced_colors.has(text):
		return forced_colors[text]

	var ctx = HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(text.to_utf8_buffer())
	var hash_bytes := ctx.finish()
	return hash_bytes.hex_encode().substr(0, 6)

func logg(to_log: String, _severity: String = "log"):
	if(loggin == "all" || loggin == "severity"):
		print(to_log)
