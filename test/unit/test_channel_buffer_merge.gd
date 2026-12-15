extends GutTest
## A prop is built once its scene and its parent are both there, and they travel on two replication channels.
## An update that comes between the two must add to what the first channel brought, never replace it.
##
## Preprod 2026-12-15: the player's own building (spawnbuilding 99de5b0a) entered on channel 0 (parent_id,
## position, apartments), then Horizon wrote the arriving player in its `apartments` -- an update of channel 0
## -- before its channel 6 (scenename) was read. The update took the place of the whole channel: parent_id was
## gone, the building was never built, and the player got "ERREUR 1337 ... il manque PARENT_ID".

const CLIENT := "res://server/client.gd"
const BUILDING := "99de5b0a-c82d-52c3-9514-20a2c459e4bd"
const PLANET := "c0379c08-1d5b-4ca2-8876-230908141b68"
const TYPE := "spawnbuilding"
const SCENE := "scenes/_universe/structures/buildings/spawn_building.tscn"

var _client: Node = null


func before_each() -> void:
	_client = (load(CLIENT) as GDScript).new()


func after_each() -> void:
	_client.free()


func _event(channel: float, data: Dictionary) -> Dictionary:
	return {"object_id": BUILDING, "object_type": TYPE, "channel": channel, "object_data": data}


func _placement() -> Dictionary:
	return {"parent_id": PLANET, "position": {"x": 1.0, "y": 2.0, "z": 3.0}, "available": 4, "apartments": []}


## What waits for the planet: the building, whole.
func _waiting_for_planet() -> Dictionary:
	var pending: Array = _client.pending_messages_generic_objects_parenting
	assert_eq(pending.size(), 1, "the building is complete: it only waits for its planet, once")
	return pending[0]["object_data"] if pending.size() == 1 else {}


func test_an_update_between_two_channels_keeps_the_parent() -> void:
	_client.create_generic_object(_event(0.0, _placement()))
	_client.update_generic_object(_event(0.0, {"available": 3, "apartments": [{"player": "me"}]}))
	_client.create_generic_object(_event(6.0, {"scenename": SCENE}))

	var data: Dictionary = _waiting_for_planet()
	assert_eq(data.get("parent_id"), PLANET, "the channel's first reading is still there")
	assert_eq(data.get("scenename"), SCENE)
	assert_eq(data.get("available"), 3, "with the update over it")
	assert_eq(data.get("apartments"), [{"player": "me"}])
	assert_true(_client.props_pre_creations.is_empty(), "nothing left half-received")


func test_an_update_while_waiting_for_the_parent_is_kept() -> void:
	_client.create_generic_object(_event(0.0, _placement()))
	_client.create_generic_object(_event(6.0, {"scenename": SCENE}))
	_client.update_generic_object(_event(0.0, {"available": 3}))

	var data: Dictionary = _waiting_for_planet()
	assert_eq(data.get("available"), 3, "the building will be built as it is now, not as it entered")
	assert_eq(data.get("parent_id"), PLANET)
	assert_true(_client.props_pre_creations.is_empty(), "a building that waits for its planet is not half-received")


func test_the_buffer_does_not_write_into_the_events() -> void:
	var first: Dictionary = _placement()
	_client.create_generic_object(_event(0.0, first))
	_client.update_generic_object(_event(0.0, {"available": 3}))
	assert_eq(first["available"], 4)
