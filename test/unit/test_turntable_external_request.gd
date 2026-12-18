extends GutTest
## The Asset TurnTable takes requests left by Blender's Dying Star menu in a small file
## (addons/dyingstar/turntable/external_request.gd). These checks write such a file by hand: the asset asked for
## is announced once and the file removed (that removal is what tells Blender an editor took it), and a file
## nobody can read is removed without a word.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_external_request.gd -gexit

const ExternalRequest := preload("res://addons/dyingstar/turntable/external_request.gd")
const FILE := "user://test_turntable_request.json"


func after_each() -> void:
	if FileAccess.file_exists(FILE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(FILE))


func _leave(text: String) -> void:
	var file := FileAccess.open(FILE, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func test_no_file_is_no_request() -> void:
	assert_eq(ExternalRequest.take(FILE), "")


func test_a_request_is_taken_once_and_its_file_removed() -> void:
	_leave('{"path": "res://assets/props/crate/crate.glb"}')
	assert_eq(ExternalRequest.take(FILE), "res://assets/props/crate/crate.glb")
	assert_false(FileAccess.file_exists(FILE), "removing the file is the answer Blender waits for")
	assert_eq(ExternalRequest.take(FILE), "", "a request is answered once")


func test_an_unreadable_request_is_removed_and_ignored() -> void:
	for text: String in ["not json", "[1, 2]", '{"path": 3}', '{"path": "C:/elsewhere/crate.glb"}', "{}"]:
		_leave(text)
		assert_eq(ExternalRequest.take(FILE), "", text)
		assert_false(FileAccess.file_exists(FILE), "%s is not read again every second" % text)


func test_the_node_announces_the_asset_asked_for() -> void:
	var requests: Node = autofree(ExternalRequest.new())
	requests.request_file = FILE
	watch_signals(requests)
	requests.check()
	assert_signal_not_emitted(requests, "asset_requested")
	_leave('{"path": "res://assets/props/crate/crate.glb"}')
	requests.check()
	assert_signal_emitted_with_parameters(requests, "asset_requested", ["res://assets/props/crate/crate.glb"])
