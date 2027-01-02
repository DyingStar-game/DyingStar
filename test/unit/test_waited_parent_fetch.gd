extends GutTest
## A joining player whose building this server does not hold waits for it: asked of Horizon when they come, and
## again while it does not come (GameServer._fetch_waited_parent). Horizon reads it from its database and may not
## manage in time; asked once, the player waited for good.

const HAB := "hab-1"

var _sent: Array = []
var _server: Node


func before_each() -> void:
	_sent.clear()
	ServerNetwork.outbox_tap = func(m: Dictionary) -> void: _sent.append(m)
	_server = load("res://server/server.gd").new()
	_server._interest = load("res://server/server_interest.gd").new(_server)
	_server._interest.active = true
	_server.create_player({"data": {"object_uuid": "player-1", "object_type": "player",
		"object_data": {"name": "P", "parent_id": HAB, "position": {"x": 0.0, "y": 0.0, "z": 0.0}}}})


func after_each() -> void:
	ServerNetwork.outbox_tap = Callable()
	_server.free()


func _asked() -> Array:
	var out: Array = []
	for m in _sent:
		if m["event"] == "fetch":
			out.append(m["data"])
	return out


## What the main loop does of it, every 20 frames.
func _look_again() -> void:
	_server._fetch_waited_parent(_server.pending_messages_player_parenting[0])


func test_it_is_asked_again_once_horizon_answered_without_it() -> void:
	assert_eq(_server.pending_messages_player_parenting.size(), 1, "waiting")
	assert_eq(_asked().map(func(d: Dictionary) -> Array: return d["uuids"]), [[HAB]])
	var waiting: Dictionary = _server.pending_messages_player_parenting[0]
	waiting["_fetch_again_ms"] -= _server.WAITED_PARENT_RETRY_MS
	_look_again()
	assert_eq(_asked().size(), 1, "not answered yet: fetches are done in turn, this one would hold up the others")
	_server._interest.on_fetch_done({"request_id": _asked()[0]["request_id"], "sent": 0})
	_look_again()
	assert_eq(_asked().size(), 2)
	_server._interest.on_fetch_done({"request_id": _asked()[1]["request_id"], "sent": 0})
	_look_again()
	assert_eq(_asked().size(), 2, "not before a while")


func test_what_came_is_not_asked_again() -> void:
	_server._interest.on_fetch_done({"request_id": _asked()[0]["request_id"], "sent": 1})
	_server.prop_registry.upsert({"data": {"object_uuid": HAB, "object_type": "spawnbuilding", "object_data": {}}})
	_server.pending_messages_player_parenting[0]["_fetch_again_ms"] = 0
	_look_again()
	assert_eq(_asked().size(), 1)


## Another Horizon, or the same restarted: it was asked nothing.
func test_a_question_lost_with_horizon_is_asked_again() -> void:
	_server.horizon_connected()
	_server.pending_messages_player_parenting[0]["_fetch_again_ms"] = 0
	_look_again()
	assert_eq(_asked().size(), 2)
