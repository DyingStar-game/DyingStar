class_name LdPrefs
extends RefCounted
## CLIENT: what a level designer set up for themselves in the sandbox's tools, kept from one session to
## the next — where the edit window stands, the pivot, the handles' axes — in a small file of their own
## (PATH), apart from the game's settings. Nothing here is replicated: it only changes how their own tools
## behave.

const PATH := "user://level_design.cfg"
const SECTION := "tools"

static var _file: ConfigFile = null


## The value kept under [param key], or [param fallback].
static func read(key: String, fallback: Variant) -> Variant:
	var file: ConfigFile = _loaded()
	return file.get_value(SECTION, key) if file.has_section_key(SECTION, key) else fallback


## Keep [param value] under [param key] (null: forget it), written at once.
static func write(key: String, value: Variant) -> void:
	var file: ConfigFile = _loaded()
	if value != null:
		file.set_value(SECTION, key, value)
	elif file.has_section_key(SECTION, key):
		file.erase_section_key(SECTION, key)
	file.save(PATH)


static func _loaded() -> ConfigFile:
	if _file == null:
		_file = ConfigFile.new()
		_file.load(PATH)  # no file yet: an empty one
	return _file
