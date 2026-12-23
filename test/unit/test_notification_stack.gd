extends GutTest
## NotificationStack: news rings the wrist DataPad (pushed), a line of information does not.
##
## 2026-12-23: the ground still loading at arrival was pushed like news, and the wrist beeped every three
## seconds until the DataPad was opened.

var _stack: NotificationStack
var _rings: int = 0


func before_each() -> void:
	_stack = NotificationStack.new()
	add_child_autofree(_stack)
	_rings = 0
	_stack.pushed.connect(func() -> void: _rings += 1)


func test_news_rings_the_wrist() -> void:
	_stack.push("A friend request")
	assert_eq(_stack.line_count(), 1, "the line is shown")
	assert_eq(_rings, 1, "news: the DataPad beeps until read")


func test_information_shows_without_ringing() -> void:
	_stack.inform("The ground is still loading")
	assert_eq(_stack.line_count(), 1, "the line is shown all the same")
	assert_eq(_rings, 0, "information: nothing to read later, the DataPad stays silent")


func test_an_empty_line_neither_shows_nor_rings() -> void:
	_stack.push("  ")
	_stack.inform("")
	assert_eq(_stack.line_count(), 0)
	assert_eq(_rings, 0)
