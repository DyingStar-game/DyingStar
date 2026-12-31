extends GutTest
## The error screen holds its text, however long: a suspension says why, in up to 256 characters.

const SCENE := preload("res://ui/error_message/error_message.tscn")


func test_a_long_reason_stays_in_the_panel() -> void:
	var screen: ErrorMessage = autofree(SCENE.instantiate())
	add_child(screen)
	screen.error_container.scale = Vector2.ONE
	var icon: Sprite2D = screen.content.get_node("Icon")
	for reason: String in ["short", "You are barred from the game until 2026-12-28 19:53 UTC: " + "a reason ".repeat(28)]:
		screen.message_label.text = reason
		await wait_frames(3)
		assert_lt(screen.message_label.size.x, icon.position.x - icon.texture.get_width() * icon.scale.x / 2.0 + 1.0)
		assert_true(screen.panel.get_rect().size.y >= screen.content.size.y, reason.left(20))
		assert_gt(screen.message_label.size.y, 10.0)
