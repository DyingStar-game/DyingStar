extends GutTest
## The DataPad's radio page: tuning the two radios, and the corporation's channels with their ranks.

const RADIO_PANEL := preload("res://ui/services/radio_panel.gd")
const RANKS: Array = [{"id": 1, "name": "CEO", "isCeo": true}, {"id": 2, "name": "Officer"}, {"id": 3, "name": "Member"}]
const CHANNEL: Dictionary = {"id": "m", "name": "Mining",
		"ranks": [{"rankId": 2, "canSpeak": true}, {"rankId": 3, "canSpeak": false}]}

var _panel: ServicePanel
var _before: Variant


func before_each() -> void:
	_before = SettingsManager.config.get_value(VoiceRadio.SECTION, VoiceRadio.SETTING % 1, "")
	VoiceRadio.current().learn([{"id": "s", "kind": "squad", "name": "Alpha", "members": ["me"], "speakers": ["me"]},
			{"id": "m", "kind": "corporation", "name": "Mining", "members": ["me", "you"], "speakers": ["you"]}], "me")
	_panel = RADIO_PANEL.new()
	add_child_autofree(_panel)


func after_each() -> void:
	SettingsManager.config.set_value(VoiceRadio.SECTION, VoiceRadio.SETTING % 1, _before)
	SettingsManager.save_settings()
	VoiceRadio.current().forget()


func test_a_radio_is_tuned_from_the_page() -> void:
	var pick: OptionButton = _panel._picks[1]
	assert_eq(pick.item_count, 3, "off, the squad, the corporation's")
	assert_eq(_panel._enum_value(pick), VoiceRadio.OFF, "no command: on nothing")
	var hold: String = tr("%%SVC_RADIO_KEY") % InputLabel.for_action(VoiceRadio.RADIOS[1].key)
	assert_false(_panel._notes[1].text.contains(hold), "no key to hold on no channel")
	pick.select(2)
	pick.item_selected.emit(2)
	assert_eq(VoiceRadio.current().tuned(1).id, "m")
	assert_eq(_panel._enum_value(pick), "m")
	assert_string_contains(_panel._notes[1].text, tr("%%SVC_RADIO_LISTEN_ONLY"))
	assert_false(_panel._notes[1].text.contains(hold), "nor where we only listen")
	pick.select(1)
	pick.item_selected.emit(1)
	assert_string_contains(_panel._notes[1].text, hold)


func test_who_may_change_the_channels_gets_the_editor() -> void:
	_panel._corporation_id = "corp"
	_panel._apply_channels({"ok": true, "data": {"items": [CHANNEL], "canManage": false}}, RANKS)
	assert_eq(_panel._channels.item_count, 1)
	assert_false(_panel._editor.visible)
	assert_false(_panel._new_button.visible)
	_panel._apply_channels({"ok": true, "data": {"items": [], "canManage": true}}, RANKS)
	assert_true(_panel._editor.visible)
	assert_false(_panel._delete_button.visible, "a new one: nothing to delete")
	assert_eq(_panel._picked_ranks(), [])


func test_the_ranks_of_a_channel_go_through_the_editor_unchanged() -> void:
	_panel._apply_channels({"ok": true, "data": {"items": [CHANNEL], "canManage": true}}, RANKS)
	_panel._edit(CHANNEL)
	assert_eq(_panel._name.text, "Mining")
	assert_eq(_panel._picked_ranks(), CHANNEL.ranks)
	assert_false(_panel._rank_picks.has(1), "the CEO is on every channel")
	(_panel._rank_picks[2] as OptionButton).select(RADIO_PANEL.OUT)
	assert_eq(_panel._picked_ranks(), [{"rankId": 3, "canSpeak": false}])
