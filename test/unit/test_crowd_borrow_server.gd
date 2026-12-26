extends GutTest
## CrowdBorrowServer: a lent citizen stays for as long as somebody speaks.

const CROWD_BORROW_SERVER := preload("res://server/crowd_borrow_server.gd")


class Body extends Node3D:
	var client_uuid := ""
	var lines_said := 0


func test_a_line_of_either_side_counts_and_silence_does_not() -> void:
	var server: Node = autofree(CROWD_BORROW_SERVER.new())
	var npc: Body = autofree(Body.new())
	var player: Body = autofree(Body.new())
	player.client_uuid = "p"
	server.body_of = func(uuid: String) -> Node3D: return player if uuid == "p" else null
	var before: int = server._lines_said(npc, ["p", "gone"])
	assert_eq(server._lines_said(npc, ["p", "gone"]), before)
	player.lines_said += 1
	assert_eq(server._lines_said(npc, ["p", "gone"]), before + 1)
	npc.lines_said += 1
	assert_eq(server._lines_said(npc, ["p", "gone"]), before + 2)


func test_the_player_script_counts_its_lines() -> void:
	var names := (load("res://scenes/player/player.gd") as Script).get_script_property_list().map(
			func(p: Dictionary) -> String: return p["name"])
	assert_has(names, "lines_said", "read by name on the bodies: a missing one would read as silence")
