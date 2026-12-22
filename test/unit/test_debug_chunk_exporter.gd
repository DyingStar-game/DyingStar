extends GutTest
## The export of the ground's chunks holds the game for tens of seconds: never on a bare F10.


class Counting:
	extends DebugChunkExporter
	var exports: int = 0

	func _do_export() -> void:
		exports += 1


func _key(ctrl: bool) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = KEY_F10
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func test_f10_alone_exports_nothing() -> void:
	var tool: Counting = autofree(Counting.new())
	tool._input(_key(false))
	assert_eq(tool.exports, 0)
	tool._input(_key(true))
	assert_eq(tool.exports, 1)
