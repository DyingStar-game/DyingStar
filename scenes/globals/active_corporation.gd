class_name ActiveCorporation
extends RefCounted
## Which of our corporations the chat's corporation channel and the command radio are those of. Chosen in the
## DataPad and kept on this machine; the first by name when nothing was chosen, or when we have left the chosen one.

const SECTION: String = "social"
const KEY: String = "active_corporation"
## What the service gives in one answer at most: nobody is in more corporations than that.
const LIMIT: int = 100


## The one chosen, "" for none. We may have left it since: see [method pick].
static func chosen() -> String:
	return str(SettingsManager.config.get_value(SECTION, KEY, ""))


## Choose [param corporation_id]: the chat and the radio go over to it at once.
static func choose(corporation_id: String) -> void:
	if corporation_id == chosen():
		return
	SettingsManager.config.set_value(SECTION, KEY, corporation_id)
	SettingsManager.save_settings()
	PlayerServices.changed.emit("corporations")


## Our corporations as the service lists them, by name; empty when it does not answer.
static func ours() -> Array:
	return ServicePage.items_of(await PlayerServices.my_corporations(LIMIT))


## The id of the active one among [param corporations], "" when there are none.
static func pick(corporations: Array) -> String:
	var ids: Array = corporations.map(func(row: Dictionary) -> String: return str(row.get("id", "")))
	if ids.is_empty():
		return ""
	return chosen() if ids.has(chosen()) else ids[0]
