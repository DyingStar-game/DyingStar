extends GutTest
## The crowd with several servers on a planet: a village changes server, with the parleurs and the settled that stand for its
## citizens (server.gd wakes them there with what Horizon last heard of them, activate_object).

const MINING := "scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
const VILLAGE := "village"
const CITIZEN := 7

var _clock := 0.0


class Body extends Node3D:
	var client_uuid := ""
	var player_display_name := ""
	var is_npc := false
	var lines_said := 0
	var npc_go_to_position: Variant = null
	var npc_face_position: Variant = null
	## What Horizon holds of it.
	var told: Dictionary = {}
	func server_teleport_to(to: Node, local: Vector3) -> void:
		reparent(to)
		position = local
	func server_send_properties_to_client(data: Dictionary) -> void:
		told.merge(JSON.parse_string(JSON.stringify(data)), true)


class Village extends Node3D:
	var spawn_scene := MINING
	var alarm := "off"
	var crowd_held := ""
	var says := 0
	func server_set_crowd_held(wire: String, again: bool = false) -> void:
		if wire != crowd_held or again:
			crowd_held = wire
			says += 1
	func crowd_scene_now(snapshot: CrowdSnapshot) -> Dictionary:
		var pos := PackedVector3Array()
		var hidden := PackedByteArray()
		for c in snapshot.drawn():
			pos.append(Vector3(c * 3.0, 0.0, 0.0))
			hidden.append(1 if CrowdBorrows.held_from_wire(crowd_held).has(c) else 0)
		return { "pos": pos, "hidden": hidden }


## One server: its bodies, its copy of the village.
class OneServer extends "res://server/crowd_borrow_server.gd":
	var here: Array = []
	var village: Village
	var time := 0.0
	func _ready() -> void:
		pass  # beaten by the test
	func _now() -> float:
		return time
	func _village(uuid: String) -> Node3D:
		return village if uuid == VILLAGE and is_instance_valid(village) else null
	func _sync_villages() -> void:
		if is_instance_valid(village):
			_hold(village, VILLAGE)


func before_each() -> void:
	_clock = 0.0
	VillageCrowds._known[VILLAGE] = CrowdSnapshot.from_facts({ "villageId": VILLAGE, "identitySeed": "seed", "crowd": 40, "revision": 1 })


func after_each() -> void:
	VillageCrowds.clear()


func _side(held: String = "") -> OneServer:
	var side := OneServer.new()
	add_child_autofree(side)
	side.village = Village.new()
	side.village.name = "M0001"
	side.village.crowd_held = held
	var sync := PropSync.new()
	sync.name = "PropSync"
	sync.uuid = VILLAGE
	side.village.add_child(sync)
	side.add_child(side.village)
	side.time = _clock
	side.bodies = func() -> Array: return side.here
	side.body_of = func(uuid: String) -> Node3D:
		for b: Body in side.here:
			if b.client_uuid == uuid:
				return b
		return null
	return side


func _body(side: OneServer, id: String, called: String, at: Vector3, told: Dictionary = {}) -> Body:
	var body := Body.new()
	body.client_uuid = id
	body.player_display_name = called
	body.is_npc = called != ""
	body.told = told
	side.village.add_child(body)
	body.position = at
	side.here.append(body)
	return body


func _beat(sides: Array, seconds: int) -> void:
	for s in seconds:
		_clock += 1.0
		for side: OneServer in sides:
			side.time = _clock
			side._tick()


## [param body] goes from one server to the other, as Horizon last heard of it.
func _hand_over(body: Body, from: OneServer, to: OneServer) -> Body:
	from.here.erase(body)
	var copy := _body(to, body.client_uuid, body.player_display_name, body.position, body.told)
	body.free()
	if copy.is_npc and copy.told.get("lent") is Dictionary:
		to.adopt(copy, copy.told["lent"])
	return copy


func _talk(side: OneServer) -> Array:
	var npc := _body(side, "n", "Parleur 1", Vector3(500, 0, 9))
	var player := _body(side, "p", "", Vector3(CITIZEN * 3.0, 0, 2))
	side.talk(player, { "village": VILLAGE, "citizen": CITIZEN, "yaw": 0.0 })
	await wait_physics_frames(1)
	assert_true(player.told["crowd_talk"]["ok"])
	assert_eq(side.village.crowd_held, str(CITIZEN))
	return [npc, player]


func test_a_talk_goes_on_when_the_village_changes_server() -> void:
	var a := _side()
	var both: Array = await _talk(a)
	_beat([a], 20)
	var b := _side(a.village.crowd_held)
	a.village.set_meta(CharpyBody.ZONE_FROZEN_META, {})
	var player := _hand_over(both[1], a, b)
	_beat([a, b], 2)
	var npc := _hand_over(both[0], a, b)
	_beat([a, b], 3)
	assert_eq(a.village.crowd_held, str(CITIZEN), "it is not for the old server to show them again")
	assert_eq(b.village.crowd_held, str(CITIZEN), "one stands for the citizen, the crowd does not draw them too")
	for k in 10:
		player.lines_said += 1
		_beat([a, b], 20)
	assert_eq(b.village.crowd_held, str(CITIZEN), "they still talk")
	assert_true(npc.told["lent"] is Dictionary)
	player.position = Vector3(900, 0, 0)
	_beat([b], 20)
	await wait_physics_frames(1)
	assert_eq(b.village.crowd_held, "", "the talk is over: the citizen is of the crowd again")
	assert_null(npc.told["lent"])
	assert_almost_eq(npc.position, Vector3(500, 0, 9), Vector3.ONE * 0.01, "and the parleur back where the other server took it")
	b.talk(_body(b, "q", "", Vector3(CITIZEN * 3.0, 0, 2)), { "village": VILLAGE, "citizen": CITIZEN })
	assert_eq(b.village.crowd_held, str(CITIZEN), "it can be lent again")


func test_a_parleur_that_does_not_come_leaves_nobody_hidden() -> void:
	var a := _side()
	await _talk(a)
	var b := _side(a.village.crowd_held)
	_beat([b], 3)
	assert_eq(b.village.crowd_held, str(CITIZEN), "it may be on its way")
	_beat([b], 4)
	assert_eq(b.village.crowd_held, "")


func test_a_settled_citizen_stays_so_on_the_other_server() -> void:
	var a := _side()
	var npc := _body(a, "s", "Marta", Vector3(0, 0, 50))
	a.settle(npc, { "village": VILLAGE, "citizen": CITIZEN })
	await wait_physics_frames(1)
	assert_eq(a.village.crowd_held, str(CITIZEN))
	var b := _side(a.village.crowd_held)
	a.village.set_meta(CharpyBody.ZONE_FROZEN_META, {})
	npc = _hand_over(npc, a, b)
	_beat([a, b], 30)
	assert_eq(b.village.crowd_held, str(CITIZEN), "they still stand for the citizen")
	b.here.clear()
	npc.free()
	_beat([b], 2)
	assert_eq(b.village.crowd_held, "")


func test_the_new_server_says_it_again_once() -> void:
	var b := _side("")
	_beat([b], 30)
	assert_eq(b.village.says, 1, "the old one may have spoken after it, and a village at rest costs nothing")
