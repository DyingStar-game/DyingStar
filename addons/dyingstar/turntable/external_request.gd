@tool
extends Node

## Requests to show an asset in the TurnTable that come from outside the editor.
##
## Blender's Dying Star menu ("Open in the TurnTable", tools/blender_scripts/addons/dyingstar_material_library/
## godot_bridge.py) exports a model, then leaves a small JSON file in the project's .godot folder naming it. This
## node looks for that file at start-up and once a second after, removes it and says which asset was asked for.
## Removing the file is the answer: a request still there after a few seconds tells Blender no editor is open,
## and it starts one, which finds the request waiting.
##
## A file rather than a port or a command-line argument: it reaches an editor that is already open as well as
## one that is starting, and costs one "does this file exist" a second.

## An asset was asked for from outside: its res:// path.
signal asset_requested(path: String)

## Where the request is left. Shared with godot_bridge.py; .godot/ is never committed.
const REQUEST_FILE := "res://.godot/dyingstar/turntable_request.json"
## Seconds between two looks at the request file.
const CHECK_INTERVAL := 1.0

## The file this node watches (the tests point it elsewhere).
var request_file := REQUEST_FILE


func _ready() -> void:
	var timer := Timer.new()
	timer.wait_time = CHECK_INTERVAL
	timer.timeout.connect(check)
	add_child(timer)
	timer.start()
	check.call_deferred()


## Take the request waiting in the file, if any, and announce it.
func check() -> void:
	var path := take(request_file)
	if path != "":
		asset_requested.emit(path)


## The res:// path asked for in [param file_path], "" when there is no request or it cannot be read. The file
## is removed either way: a request is answered once, and one nobody can read must not be read every second.
static func take(file_path: String) -> String:
	if not FileAccess.file_exists(file_path):
		return ""
	var text := FileAccess.get_file_as_string(file_path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(file_path))
	var json := JSON.new()  # parse() says a malformed text by its result; JSON.parse_string() logs an error
	if json.parse(text) != OK or not json.data is Dictionary:
		return ""
	var path: Variant = (json.data as Dictionary).get("path", "")
	if not path is String or not (path as String).begins_with("res://"):
		return ""
	return path
