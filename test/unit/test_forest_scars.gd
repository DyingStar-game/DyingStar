extends GutTest
## A way through a forest as a networked prop (ForestScars on the server, ForestScar everywhere): created once, told again as it grows,
## and a machine that only got its text has the same trees on the ground, until they have grown again.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_forest_scars.gd

const CLEARING := preload("res://scenes/planet/nova/nova_clearing.gd")
const ROCKS := preload("res://scenes/planet/nova/nova_rock_collision.gd")
const SCARS := preload("res://scenes/planet/nova/nova_scars.gd")
const RADIUS := 6000000.0

var _planet: Planet
var _server: ForestScars
var _sent: Array = []  # [what, uuid, text]
var _now := 1000


func before_each() -> void:
	SCARS.clear()
	_sent.clear()
	_planet = Planet.new()
	_planet.uuid = "planet"
	add_child_autofree(_planet)
	_server = ForestScars.new()
	_server.now_ms = func() -> int: return _now
	_server.spawn_prop = func(data: Dictionary) -> void: _sent.append(["spawn", data.uuid, JSON.stringify(data)])
	_server.update_prop = func(uuid: String, props: Dictionary, _type: String) -> void: _sent.append(["update", uuid, JSON.stringify(props)])
	_server.delete_prop = func(uuid: String, _type: String) -> void: _sent.append(["delete", uuid, ""])
	add_child_autofree(_server)


func after_each() -> void:
	SCARS.clear()


func _trees() -> StaticBody3D:
	var trunk := CylinderShape3D.new()
	trunk.radius = 0.3
	trunk.height = 20.0
	var parts: Array = []
	for i in 400:
		parts.append([Transform3D(Basis.IDENTITY, Vector3(sin(i * 12.9898) * 10.0, 0.0, -i * 0.25)), trunk, null, null, 50.0])
	var body := ROCKS.make_body(parts, "trees", Vector3.UP * RADIUS)
	_planet.add_child(body)
	return body


## A way [param long] metres long, as NovaClearing tells it.
func _way(id: int, long: float) -> Dictionary:
	var points := PackedVector3Array()
	var belly := PackedFloat32Array()
	var at := PackedFloat32Array()
	for i in ceili(long / 8.0) + 1:
		points.append(Vector3(0.123, RADIUS, -minf(i * 8.0, long)))
		belly.append(0.5)
		at.append(points[-1].z / -100.0)
	return SCARS.measured({"id": id, "body": "test", "half_m": 3.5, "keep_s": 60.0, "regrow_s": 30.0, "start": SCARS.clock, "number": 1.234,
			"burn": 0.0, "burn_from": 0.0, "points": points, "belly": belly, "at": at})


func _prop() -> ForestScar:
	return (load("res://" + ForestScar.SCENE) as PackedScene).instantiate() as ForestScar


func _tell(scar: Dictionary, done: bool) -> void:
	SCARS.add(scar)
	CLEARING.of(get_tree()).grown.emit(_planet, scar, done, null)


func test_it_is_created_once_then_told_as_it_grows() -> void:
	var id := SCARS.new_id()
	for i in 10:
		_tell(_way(id, 10.0 + i * 4.0), i == 9)
		_now += 50
		await wait_process_frames(2)
	assert_eq(_sent.filter(func(s: Array) -> bool: return s[0] == "spawn").size(), 1)
	assert_between(_sent.size(), 4, 7, "not at every step")
	for s: Array in _sent:
		assert_eq(s[1], ForestScar.uuid_for(id))
	assert_eq(int(JSON.parse_string(_sent[0][2]).id), id, "its id goes through the text whole")


func test_whoever_gets_the_text_has_the_same_trees_down() -> void:
	var here := _trees()
	var id := SCARS.new_id()
	_tell(_way(id, 20.0), false)
	await wait_process_frames(2)
	_now += 1000
	var last := _way(id, 71.0)
	_tell(last, true)
	await wait_process_frames(2)
	ROCKS.follow(get_tree(), last)
	await wait_seconds(0.2)
	var want: PackedByteArray = here.get_meta(ROCKS.CUT)
	assert_between(want.count(1), 50, 390)
	# Another machine: it has the trees, and what was sent.
	SCARS.clear()
	here.free()
	var there := _trees()
	var prop := _prop()
	for s: Array in _sent:
		prop.apply_prop_data(JSON.parse_string(s[2]))
	_planet.add_child(prop)
	await wait_seconds(0.2)
	assert_eq(there.get_meta(ROCKS.CUT), want)
	# One whose trees come after the scar.
	assert_eq(_trees().get_meta(ROCKS.CUT), want)


## What Horizon makes of the text the server sent: a message for each channel of the prop's definition that has something in it.
func _by_channel(text: String) -> Dictionary:
	var data: Dictionary = JSON.parse_string(text)
	var def: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://items_def/forest_scar_def.json"))
	var out := {}
	for channel: Dictionary in def.channels:
		var part := {}
		for key: String in channel.properties:
			if data.has(key):
				part[key] = data[key]
		if not part.is_empty():
			out[int(channel.zone)] = part
	return out


## The network side of a player's game, for which the planet is there already or not yet.
func _player(planet_there: bool) -> Node:
	var client: Node = (load("res://server/client.gd") as GDScript).new()
	add_child_autofree(client)
	if planet_there:
		client.props_list["planet"] = {_planet.uuid: _planet}
	return client


func _event(channel: int, data: Dictionary, uuid: String) -> Dictionary:
	return {"object_id": uuid, "object_type": ForestScar.TYPE, "channel": channel, "object_data": data}


func test_two_players_have_the_same_trees_down_through_the_game_s_network() -> void:
	var here := _trees()
	var id := SCARS.new_id()
	var uuid := ForestScar.uuid_for(id)
	for long: float in [20.0, 45.0, 71.0]:
		_tell(_way(id, long), long > 70.0)
		_now += 1000
		await wait_process_frames(2)
	assert_eq(_sent.size(), 3)
	ROCKS.follow(get_tree(), _way(id, 71.0))
	await wait_seconds(0.2)
	var want: PackedByteArray = here.get_meta(ROCKS.CUT)
	assert_between(want.count(1), 50, 390)
	here.free()
	# The first player is there as it happens.
	SCARS.clear()
	var there := _trees()
	var first := _player(true)
	var parts := _by_channel(_sent[0][2])
	assert_eq(parts.keys(), [0, 6, 2], "all of it is in the definition")
	for channel: int in parts:
		first.create_generic_object(_event(channel, parts[channel], uuid))
	for s: Array in _sent.slice(1):
		for channel: int in _by_channel(s[2]):
			first.update_generic_object(_event(channel, _by_channel(s[2])[channel], uuid))
	await wait_seconds(0.2)
	assert_eq(there.get_meta(ROCKS.CUT), want)
	first.props_list[ForestScar.TYPE][uuid].free()
	there.free()
	# The second comes later: the state as it is now, its channels in the other order.
	SCARS.clear()
	there = _trees()
	var second := _player(true)
	var now: Dictionary = JSON.parse_string(_sent[0][2])
	now.merge(JSON.parse_string(_sent[-1][2]), true)
	parts = _by_channel(JSON.stringify(now))
	for channel: int in [2, 6, 0]:
		second.create_generic_object(_event(channel, parts[channel], uuid))
	await wait_seconds(0.2)
	assert_eq(there.get_meta(ROCKS.CUT), want)


func test_its_trees_stand_again_and_it_goes() -> void:
	var trees := _trees()
	var prop := _prop()
	prop.apply_prop_data(SCARS.to_data(_way(SCARS.new_id(), 40.0)))
	_planet.add_child(prop)
	await wait_seconds(0.2)
	assert_gt((trees.get_meta(ROCKS.CUT) as PackedByteArray).count(1), 10)
	SCARS.held = true
	SCARS.clock += 75.0
	await wait_process_frames(3)
	assert_eq((trees.get_meta(ROCKS.CUT) as PackedByteArray).count(1), 0, "solid again")
	_now += 6000
	await wait_process_frames(2)
	assert_eq(_sent.size(), 0, "they are still growing")
	SCARS.clock += 30.0
	_now += 6000
	await wait_process_frames(2)
	assert_eq(_sent.size(), 1)
	assert_eq(_sent[0][0], "delete")
	SCARS.held = false


func test_a_malformed_one_is_left_out() -> void:
	var good := SCARS.to_data(_way(SCARS.new_id(), 40.0))
	assert_false(ForestScar.scar_from(good).is_empty())
	for bad: Dictionary in [{"way": "no"}, {"way": [1, 2, 3]}, {"from": [0, 0]}, {"half_m": null}, {"start": INF}]:
		assert_true(ForestScar.scar_from(good.merged(bad, true)).is_empty(), str(bad))
