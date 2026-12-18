extends GutTest
## GameServer._interest_release_sweep: in interest mode the server lets go of the sleeping roots far from
## every point it published (data dropped, Horizon told with props/released), never of what is near one,
## awake, carried or unplaced — and nothing at all while Horizon sends whole zones.

const PLANET := "planet-1"

var _sent: Array = []
var _server: Node


func before_each() -> void:
	_sent.clear()
	ServerNetwork.outbox_tap = func(m: Dictionary) -> void: _sent.append(m)
	_server = load("res://server/server.gd").new()
	_server._interest = load("res://server/server_interest.gd").new(_server)
	_server._release_delay_ms = 0
	# One published point at the planet's (100, 0, 0), acknowledged: interest mode.
	_server._interest._published = {1: [PLANET, Vector3(100, 0, 0)]}
	_server._interest.active = true


func after_each() -> void:
	ServerNetwork.outbox_tap = Callable()
	_server.free()


func _rock(uuid: String, at: Vector3) -> void:
	_server.prop_registry.upsert({"data": {"object_uuid": uuid, "object_type": "miningrock",
		"object_data": {"parent_id": PLANET, "position": {"x": at.x, "y": at.y, "z": at.z}}}})
	_server.prop_registry.place_ground(uuid, PLANET, at, PackedStringArray(["k"]))


func _sweeps(n: int) -> void:
	for i in n:
		_server._interest_release_sweep()


func _released() -> Array:
	var out: Array = []
	for m in _sent:
		if m["event"] == "released":
			out.append_array(m["data"])
	return out


func test_a_far_sleeping_root_goes_with_its_subtree() -> void:
	_rock("near", Vector3(300, 0, 0))  # 200 m: within 1.5 x 203 m
	_rock("far", Vector3(2000, 0, 0))
	_server.prop_registry.upsert({"data": {"object_uuid": "chip", "object_type": "miningrock",
		"object_data": {"parent_id": "far"}}})
	_server.prop_registry.place_child("chip", "far")
	_sweeps(4)
	assert_eq(_released(), ["far", "chip"], "the root, then what hangs from it")
	assert_false(_server.prop_registry.has("far"))
	assert_false(_server.prop_registry.has("chip"))
	assert_true(_server.prop_registry.has("near"), "near a point")


func test_awake_carried_and_unplaced_items_stay() -> void:
	_rock("awake", Vector3(5000, 0, 0))
	_server.prop_registry.live["awake"] = true  # has a node: the streaming puts it to sleep first
	_server.prop_registry.upsert({"data": {"object_uuid": "carried", "object_type": "miningrock", "object_data": {}}})
	_server.prop_registry.place_always("carried")
	_sweeps(4)
	assert_eq(_released(), [], "nothing let go of")


func test_a_root_is_kept_until_the_delay_is_over() -> void:
	_server._release_delay_ms = 60000
	_rock("far", Vector3(2000, 0, 0))
	_sweeps(4)
	assert_eq(_released(), [], "far, but not for a minute yet")
	assert_gt(int(_server.prop_registry.get_entry("far").get("release_since", 0)), 0, "its clock runs")


func test_nothing_is_let_go_of_while_horizon_sends_whole_zones() -> void:
	_server._interest.active = false
	_rock("far", Vector3(2000, 0, 0))
	_sweeps(4)
	assert_eq(_released(), [], "Horizon would never send it again")
	assert_true(_server.prop_registry.has("far"))


## A joining player whose building was fetched from Horizon waits for it as a pending message: no interest
## point is near it until the player exists, but it must not be let go of meanwhile — nor what it hangs from.
func test_what_a_joining_player_waits_for_stays() -> void:
	_rock("building", Vector3(2000, 0, 0))
	_server.prop_registry.upsert({"data": {"object_uuid": "flat", "object_type": "miningrock",
		"object_data": {"parent_id": "building"}}})
	_server.prop_registry.place_child("flat", "building")
	_rock("other", Vector3(3000, 0, 0))
	_server.pending_messages_player_parenting.append({"data": {"object_uuid": "player-1",
		"object_data": {"parent_id": "flat"}}})
	assert_eq(_server._pending_player_parents(), {"flat": true, "building": true}, "the parent, up to its root")
	_sweeps(4)
	assert_eq(_released(), ["other"], "only what nobody waits for")
	assert_true(_server.prop_registry.has("building"))
	assert_true(_server.prop_registry.has("flat"))
