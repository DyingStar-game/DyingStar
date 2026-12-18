extends GutTest
## A poi_village whose habs Horizon asked for (spawn_requested) stays with the server until it has spawned them:
## never put to sleep while it waits for its ground or spawns (GameServer._stream_sleep, PoiVillages.awaits_spawn),
## never let go of in interest mode, and woken again if it sleeps (GameServer._interest_release_sweep). Put to
## sleep 10 s after a wake during the server's loading, M0002 never spawned and held every new player out
## (2026-12-14).

const PLANET := "planet-1"
const POI_VILLAGES := "res://scenes/_universe/structures/urban/poi_villages.gd"

var _sent: Array = []
var _server: Node


func before_each() -> void:
	_sent.clear()
	ServerNetwork.outbox_tap = func(m: Dictionary) -> void: _sent.append(m)
	_server = load("res://server/server.gd").new()
	_server._interest = load("res://server/server_interest.gd").new(_server)
	_server._release_delay_ms = 0
	_server._interest._published = {1: [PLANET, Vector3(100, 0, 0)]}
	_server._interest.active = true


func after_each() -> void:
	ServerNetwork.outbox_tap = Callable()
	_server.free()


## A village far from the only point (20 km), [param od] merged into its data.
func _village(uuid: String, od: Dictionary) -> void:
	var data := {"parent_id": PLANET, "position": {"x": 20000.0, "y": 0.0, "z": 0.0}, "spawn_scene": "x.tscn"}
	data.merge(od, true)
	_server.prop_registry.upsert({"data": {"object_uuid": uuid, "object_type": "poi_village", "object_data": data}})
	_server.prop_registry.place_ground(uuid, PLANET, Vector3(20000, 0, 0), PackedStringArray(["k"]))


func _released() -> Array:
	var out: Array = []
	for m in _sent:
		if m["event"] == "released":
			out.append_array(m["data"])
	return out


func _woken(uuid: String) -> bool:
	for m: Dictionary in _server.pending_messages_generic_objects_parenting:
		if str(m["data"].get("object_uuid", "")) == uuid:
			return true
	return false


func test_an_asleep_requested_village_is_kept_and_woken() -> void:
	_village("asked", {"spawn_requested": true, "is_spawned": false})
	_village("done", {"spawn_requested": true, "is_spawned": true})
	_village("plain", {})
	for i in 4:
		_server._interest_release_sweep()
	assert_false(_released().has("asked"), "its habs are still to spawn: never let go of")
	assert_true(_server.prop_registry.has("asked"))
	# The bare server has no planet: the wake ends as a prop waiting for its parent, which shows it was tried.
	assert_true(_woken("asked"), "woken to spawn them")
	assert_true(_released().has("done") and _released().has("plain"), "the others go as before")


func test_a_village_with_nothing_to_spawn_is_let_go_of() -> void:
	_village("broken", {"spawn_requested": true, "is_spawned": false, "_spawn_gave_up": true})
	for i in 4:
		_server._interest_release_sweep()
	assert_true(_released().has("broken"), "not woken again and again for a spawn that cannot happen")


func test_a_spawning_village_does_not_sleep_until_it_is_done() -> void:
	_village("asked", {"spawn_requested": true})
	var node: Node3D = (load(POI_VILLAGES) as GDScript).new()
	node.spawn_requested = true
	node.spawn_scene = "x.tscn"
	var e: Dictionary = _server.prop_registry.get_entry("asked")
	e["node"] = node
	_server.prop_registry.live["asked"] = true
	assert_true(node.awaits_spawn(), "asked for, not spawned yet")
	assert_false(_server._stream_sleep("asked"), "kept awake while it waits for its ground")
	assert_true(is_instance_valid(node))
	node.is_spawned = true  # its items are out
	assert_false(node.awaits_spawn())
	assert_true(_server._stream_sleep("asked"), "then it sleeps")
	var od: Dictionary = e["event"]["data"]["object_data"]
	assert_true(bool(od.get("is_spawned", false)), "asleep, its data says its items are out: not woken for them")
	assert_false(_server._awaits_village_spawn(e))
	if is_instance_valid(node):
		node.free()  # queued for deletion: never processed outside the tree


func test_only_a_requested_village_waits_for_its_spawn() -> void:
	var node: Node3D = (load(POI_VILLAGES) as GDScript).new()
	node.spawn_scene = "x.tscn"
	assert_false(node.awaits_spawn(), "not asked for: sleeps as any village")
	node.free()
