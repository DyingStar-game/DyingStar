extends GutTest
## A building, cave or mine that only leaves a zone (out of the client's range, put to sleep or handed to another
## server on the server) stays in the world: the ground it laid stays, and no chunk is rebuilt under it.

const CLIENT_SCRIPT := "res://server/client.gd"
const SERVER_SCRIPT := "res://server/server.gd"
const MINE_SCRIPT := "res://scenes/_universe/structures/industrial/mines/shaft/mine_site.gd"


func _building() -> Node3D:
	var building: Node3D = autofree(Node3D.new())
	var pad := TerrainPad.new()
	building.add_child(pad)
	var cave := CaveSite.new()
	building.add_child(cave)
	var mine: Node = (load(MINE_SCRIPT) as GDScript).new()
	pad.add_child(mine)  # deeper: the whole subtree is walked
	return building


func _kept(building: Node) -> Array:
	var out: Array = []
	for n: Node in building.find_children("*", "", true, false):
		out.append(bool(n.get("keep_on_exit")))
	return out


func test_the_client_keeps_the_ground_of_what_left_its_range() -> void:
	var client: Node = autofree((load(CLIENT_SCRIPT) as GDScript).new())
	var building := _building()
	client._retire(building)
	assert_eq(_kept(building), [true, true, true], "pad, cave and mine keep their ground")
	client._retired.clear()


func test_the_server_keeps_the_ground_of_what_sleeps() -> void:
	var server: Node = autofree((load(SERVER_SCRIPT) as GDScript).new())
	var building := _building()
	server._keep_pads_of(building)
	assert_eq(_kept(building), [true, true, true], "pad, cave and mine keep their ground")
