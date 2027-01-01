extends GutTest
## server/server_interest.gd: the points this server publishes to Horizon (props/interest), what an
## interest_ready acknowledges, and the decisions waiting on it (covered, near_point).

const SCRIPT := "res://server/server_interest.gd"


## What ServerInterest reads of the game server.
class FakeAgent:
	extends Node
	var players_list: Dictionary = {}
	var props_list: Dictionary = {}
	var _dormant_players: Dictionary = {}
	## node -> planet uuid ("" = space)
	var planet_of: Dictionary = {}

	func _planet_ancestor_of(node: Node) -> Variant:
		var uuid: String = str(planet_of.get(node, ""))
		if uuid == "":
			return null
		return {"uuid": uuid}

	func _anchor_offset(_node: Node) -> Vector3:
		return Vector3.ZERO

	func _stream_level_viewer(_world: String, v: Vector3) -> Variant:
		return Vector3(v.x, 0.0, v.z)


var _sent: Array = []
var _agent: FakeAgent
var _interest: RefCounted


func before_each() -> void:
	_sent.clear()
	ServerNetwork.outbox_tap = func(m: Dictionary) -> void: _sent.append(m)
	_agent = FakeAgent.new()
	add_child_autofree(_agent)
	_interest = load(SCRIPT).new(_agent)
	_interest.check_interval_ms = 0
	_interest.min_interval_ms = 0


func after_each() -> void:
	ServerNetwork.outbox_tap = Callable()


func _player(at: Vector3, planet: String = "p1") -> Node3D:
	var body := Node3D.new()
	_agent.add_child(body)
	body.global_position = at
	_agent.players_list[str(body.get_instance_id())] = body
	_agent.planet_of[body] = planet
	return body


func _published() -> Array:
	return _sent.filter(func(m: Dictionary) -> bool: return m["event"] == "interest")


func test_points_are_published_when_they_change_enough() -> void:
	var p := _player(Vector3(100, 0, 0))
	_interest.tick()
	assert_eq(_published().size(), 1, "the first points")
	var data: Dictionary = _published()[0]["data"]
	assert_eq(data["points"], [{"planet": "p1", "x": 100.0, "y": 0.0, "z": 0.0}], "planet-local, with the planet")
	p.global_position = Vector3(110, 0, 0)
	_interest.tick()
	assert_eq(_published().size(), 1, "10 m is not worth a query")
	p.global_position = Vector3(130, 0, 0)
	_interest.tick()
	assert_eq(_published().size(), 2, "30 m is")
	assert_gt(int(_published()[1]["data"]["seq"]), int(data["seq"]), "a new seq")
	_player(Vector3(0, 0, 0))
	_interest.tick()
	assert_eq(_published().size(), 3, "a new player")


func test_covered_waits_for_the_acknowledgement_in_interest_mode() -> void:
	_player(Vector3(100, 0, 0))
	_interest.tick()
	var seq: int = int(_published()[0]["data"]["seq"])
	assert_false(_interest.covered("p1", Vector3(100, 0, 0)), "published, not answered yet")
	_interest.on_ready({"seq": seq, "mode": "near"})
	assert_true(_interest.active)
	assert_true(_interest.covered("p1", Vector3(110, 0, 0)), "near an acknowledged point")
	assert_false(_interest.covered("p1", Vector3(400, 0, 0)), "far from it")
	assert_false(_interest.covered("p2", Vector3(100, 0, 0)), "another planet")


func test_a_horizon_sending_whole_zones_holds_nothing_back() -> void:
	_player(Vector3(100, 0, 0))
	_interest.tick()
	_interest.on_ready({"seq": 1, "mode": "zones"})
	assert_false(_interest.active, "zones: no release, no if_absent")
	assert_true(_interest.covered("p1", Vector3(9000, 0, 0)), "everything is there")


func test_an_older_horizon_that_never_answers_is_waited_for_a_while_only() -> void:
	_player(Vector3(100, 0, 0))
	_interest.tick()
	assert_false(_interest.covered("p1", Vector3(100, 0, 0)))
	_interest._first_publish_ms -= _interest.ANSWER_GRACE_MS + 1
	assert_true(_interest.covered("p1", Vector3(100, 0, 0)), "no answer after the grace: whole zones")


func test_near_point_with_the_level_viewers_of_unfitted_caves() -> void:
	_player(Vector3(100, 50, 0))
	_interest.tick()
	var cache: Dictionary = {}
	assert_true(_interest.near_point("p1", Vector3(150, 50, 0), 60.0, false, cache))
	assert_false(_interest.near_point("p1", Vector3(150, 50, 0), 40.0, false, cache))
	assert_false(_interest.near_point("p1", Vector3(100, 0, 0), 40.0, false, cache), "50 m above")
	assert_true(_interest.near_point("p1", Vector3(100, 0, 0), 40.0, true, cache), "brought down to sea level")
	assert_false(_interest.near_point("space", Vector3(100, 50, 0), 40.0, false, cache), "another world")


func test_fetch_and_released_messages() -> void:
	_interest.fetch(["a", "b"])
	assert_eq(_sent.size(), 1, "before any answer: Horizon may well be in interest mode")
	assert_eq(_sent[0]["event"], "fetch")
	assert_eq(_sent[0]["data"]["uuids"], ["a", "b"])
	_interest.send_released(PackedStringArray(["x", "y"]))
	assert_eq(_sent[1], {"namespace": "props", "event": "released", "data": ["x", "y"]})
	_interest.on_ready({"seq": 1, "mode": "zones"})
	_interest.fetch(["c"])
	assert_eq(_sent.size(), 2, "no fetch from a Horizon that sends whole zones")


## A server that starts with nobody on it has no point that could change: it publishes its empty set all the
## same, and again until Horizon answers, so that it learns Horizon's mode before its first player — whose
## building it must then fetch (2026-12-02 minikube: the player waited for it forever).
func test_an_empty_server_asks_until_horizon_answers() -> void:
	_interest.tick()
	assert_eq(_published().size(), 1, "the empty set, at once")
	assert_eq(_published()[0]["data"]["points"], [])
	_interest.tick()
	assert_eq(_published().size(), 1, "not every tick")
	_interest._last_publish_ms -= _interest.ANSWER_GRACE_MS
	_interest.tick()
	assert_eq(_published().size(), 2, "again after ANSWER_GRACE_MS without an answer (lost before the link was up)")
	_interest.on_ready({"seq": 2, "mode": "near"})
	assert_true(_interest.active)
	_interest._last_publish_ms -= _interest.ANSWER_GRACE_MS
	_interest.tick()
	assert_eq(_published().size(), 2, "answered: only a change publishes now")


## Horizon back to whole zones acknowledges no publish: those waiting are dropped, not kept for good.
func test_whole_zones_keeps_no_publish_waiting() -> void:
	_interest._in_flight = {1: [], 2: []}
	_interest.on_ready({"mode": "zones"})
	assert_true(_interest._in_flight.is_empty())


## A Horizon that never answers: the publishes waiting are bounded, the oldest goes as one comes in.
func test_publishes_never_acknowledged_are_bounded() -> void:
	for i in 100:
		_interest._publish({}, i)
	assert_eq(_interest._in_flight.size(), _interest.IN_FLIGHT_MAX)
	assert_true(_interest._in_flight.has(_interest._seq), "the latest is kept")


# ---------------------------------------------------------------------------
# What stands at a point, whoever simulates it (props/locate)
# ---------------------------------------------------------------------------

func test_a_locate_is_asked_and_its_answer_reaches_who_asked_once() -> void:
	var got: Array = []
	_interest.locate("poi_village", "p1", Vector3(1, 2, 3), 30.0, func(o: Dictionary) -> void: got.append(o))
	var sent: Dictionary = _sent.filter(func(m: Dictionary) -> bool: return m["event"] == "locate")[0]
	assert_eq(sent["namespace"], "props")
	assert_eq(sent["data"]["object_type"], "poi_village")
	assert_eq(sent["data"]["point"], {"planet": "p1", "x": 1.0, "y": 2.0, "z": 3.0})
	assert_eq(sent["data"]["within"], 30.0)
	_interest.on_located({"request_id": "someone else's", "object": {"object_uuid": "x"}})
	assert_eq(got, [])
	_interest.on_located({"request_id": sent["data"]["request_id"], "object": {"object_uuid": "v"}})
	_interest._on_locate_late(sent["data"]["request_id"])
	assert_eq(got, [{"object_uuid": "v"}], "once: the delay finds it answered")


func test_a_given_object_is_asked_by_its_uuid_alone() -> void:
	var got: Array = []
	_interest.locate_object("u1", func(o: Dictionary) -> void: got.append(o))
	var data: Dictionary = _sent[-1]["data"]
	assert_eq(data, {"object_uuid": "u1", "request_id": data["request_id"]})
	_interest.on_located({"request_id": data["request_id"], "object": {"world": {"planet": ""}}})
	assert_eq(got, [{"world": {"planet": ""}}])


func test_a_locate_finding_nothing_or_never_answered_says_so() -> void:
	var got: Array = []
	_interest.locate("poi_village", "p1", Vector3.ONE, 30.0, func(o: Dictionary) -> void: got.append(o))
	_interest.on_located({"request_id": _sent[-1]["data"]["request_id"], "object": null})
	assert_eq(got, [{}], "nothing there")
	_interest.locate("poi_village", "p1", Vector3.ONE, 30.0, func(o: Dictionary) -> void: got.append(o))
	_interest._on_locate_late(_sent[-1]["data"]["request_id"])
	assert_eq(got, [{}, {}], "an older Horizon: the trip goes on without it")
