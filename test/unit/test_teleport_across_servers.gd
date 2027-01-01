extends GutTest
## A trip whose destination another game server simulates: what this one keeps until the trip is over, what
## it hands over, and that it never hands a player to itself (Horizon would put them on no server).


class _Server extends GameServer:
	var moves: Array = []

	func _ground_missing_under(_body: Node3D) -> bool:
		return false


## A traveller whose seat is there to be given back, or not.
class _Rider extends Node3D:
	var seat_is_free := true

	func server_reseat(_kept: Dictionary) -> bool:
		return seat_is_free


## What the teleporter tells the game server at the end of a trip.
class _Agent extends Node:
	var ended: Array = []

	func end_hand_over_hold(node: Node3D) -> void:
		ended.append(node)


const MINE := {"min_x": -1e9, "max_x": 1e9, "min_y": -1e9, "max_y": 1e9, "min_z": -1e9, "max_z": 0.0}

var _srv: _Server
var _planet: Planet
var _agent_before: Node = null


func before_each() -> void:
	_srv = _Server.new()  # never enters the tree: no _ready, no network
	_srv.serverinfo_uuid = "me"
	_planet = Planet.new()
	_planet.uuid = "planet-a"
	_srv.server_zones = [{"id": "z", "world": "planet", "planet_uuid": "planet-a", "bounds": MINE}]
	_srv._zones_initialized = true
	_agent_before = NetworkOrchestrator.network_agent
	NetworkOrchestrator.network_agent = _srv


func after_each() -> void:
	NetworkOrchestrator.network_agent = _agent_before
	_planet.free()
	_srv.free()


func _player(uuid: String) -> Player:
	var player := Player.new()
	player.client_uuid = uuid
	_srv.players_list[uuid] = player
	return player


func test_what_is_ours_is_read_from_the_zones() -> void:
	assert_true(_srv.is_ours(_planet, Vector3(0, 0, -10)))
	assert_false(_srv.is_ours(_planet, Vector3(0, 0, 10)), "the other half of the planet")
	assert_false(_srv.is_ours(null, Vector3(0, 0, -10)), "space")
	_srv._zones_initialized = false
	assert_true(_srv.is_ours(null, Vector3.ZERO), "no zone told yet: a single server")


## The same, for a place as Horizon tells it.
func test_a_place_told_by_horizon_is_ours_or_not() -> void:
	_srv.props_list["planets"]["planet-a"] = _planet
	assert_true(_srv.is_ours_at({"planet": "planet-a", "x": 0.0, "y": 0.0, "z": -10.0}))
	assert_false(_srv.is_ours_at({"planet": "planet-a", "x": 0.0, "y": 0.0, "z": 10.0}))
	assert_false(_srv.is_ours_at({"planet": "unknown", "x": 0.0, "y": 0.0, "z": -10.0}), "a planet we do not hold")
	assert_false(_srv.is_ours_at({"planet": "", "x": 0.0, "y": -1.5e11, "z": 0.0}), "space")
	_srv.server_zones.append({"id": "s", "world": "space", "bounds": null})
	assert_true(_srv.is_ours_at({"planet": "", "x": 0.0, "y": -1.5e11, "z": 0.0}))
	_srv.props_list["planets"].erase("planet-a")


func test_a_player_handed_to_a_frame_we_do_not_hold() -> void:
	var player := _player("p1")
	_srv.hand_over_to(player, "station-1", Vector3(1, 2, 3))
	assert_false(_srv.players_list.has("p1"), "no longer ours")
	assert_true(player.is_queued_for_deletion())
	var sent: Dictionary = _srv.players_newposition["p1"]
	assert_eq(sent["parent_id"], "station-1")
	assert_eq(sent["out_of_zone"], "me", "the request Horizon acts on")
	assert_eq(sent["pos"], {"x": 1.0, "y": 2.0, "z": 3.0})


func test_a_player_already_gone_is_not_handed_over_twice() -> void:
	var player := _player("p1")
	_srv.players_list.erase("p1")
	_srv.hand_over_to(player, "station-1", Vector3.ZERO)
	assert_true(_srv.players_newposition.is_empty())
	player.free()


func test_a_kept_vehicle_is_flagged_once_the_trip_is_over() -> void:
	var truck := Vehicle.new()
	truck.uuid = "t1"
	_srv.props_list["vehicle"] = {"t1": truck}
	_srv.hold_hand_over(truck, 15000)
	assert_gt(int(_srv.props_list_creationdate["t1"]), Time.get_ticks_msec() + 10000, "not zone-checked")
	_srv.end_hand_over_hold(truck)
	assert_false(_srv.props_list_creationdate.has("t1"), "checked again")
	assert_true(_srv.props_update.has("t1"), "at rest it publishes nothing: its pose goes out once more")
	assert_eq(_srv.props_update["t1"]["type"], "vehicle")
	_srv.props_list.erase("vehicle")
	truck.free()


func test_a_kept_player_is_checked_at_once_when_the_trip_is_over() -> void:
	var player := _player("p1")
	player.hs_server_move.connect(func(uuid: String, _p: Vector3, _r: Vector3) -> void: _srv.moves.append(uuid))
	_srv.players_list_last_movement["p1"] = player.position
	_srv.hold_hand_over(player, 15000)
	assert_gt(int(_srv.players_list_creationdate["p1"]), Time.get_ticks_msec() + 10000)
	_srv.end_hand_over_hold(player)
	assert_eq(int(_srv.players_list_creationdate["p1"]), 0)
	assert_false(_srv.players_list_last_movement.has("p1"), "standing still is news again")
	assert_eq(_srv.moves, ["p1"], "and said")
	_srv.players_list.erase("p1")
	player.free()


## The station's server is found from its orbit, without the station. Never ours: nobody would take the player.
func test_a_station_is_elsewhere_only_outside_our_zones() -> void:
	var cabin: Teleporter = autofree(Teleporter.new())
	var site: StationSite = StationSites.of_system("tarsis")[0]
	assert_null(cabin._site_elsewhere(_srv, "no-such-station"), "a uuid no site answers to is refused")
	assert_null(cabin._site_elsewhere(null, site.uuid()), "no server")
	var body := _registered_body(site.body_key)
	_srv.server_zones = [{"id": "z", "world": "planet", "planet_uuid": body.uuid, "bounds": null}]
	assert_null(cabin._site_elsewhere(_srv, site.uuid()), "ours, only not loaded yet")
	_srv.server_zones = [{"id": "z", "world": "space", "bounds": null}]
	assert_eq(cabin._site_elsewhere(_srv, site.uuid()), site, "another server's")


func test_a_station_on_another_server_gets_the_player_through_horizon() -> void:
	var cabin: Teleporter = autofree(Teleporter.new())
	var site: StationSite = StationSites.of_system("tarsis")[0]
	var body := _registered_body(site.body_key)
	var player := _player("p1")
	var trip := {"body": null, "station": site.uuid(), "pos": site.arrival_local}
	_srv.server_zones = [{"id": "z", "world": "planet", "planet_uuid": body.uuid, "bounds": null}]
	cabin._send_aboard(player, trip, trip["pos"])
	assert_true(_srv.players_list.has("p1"), "the zone came back to us meanwhile: kept, Horizon would lose them")
	_srv.server_zones = [{"id": "z", "world": "space", "bounds": null}]
	cabin._send_aboard(player, trip, trip["pos"])
	assert_false(_srv.players_list.has("p1"))
	assert_eq(_srv.players_newposition["p1"]["parent_id"], site.uuid())


## The end of a trip taken seated, step by step: the seats first, then half a second for Horizon to hear who
## sits where, then the truck may go -- and who lost their seat, on their own.
func test_the_truck_may_go_only_after_the_seats_were_given_back() -> void:
	var agent: _Agent = autofree(_Agent.new())
	NetworkOrchestrator.network_agent = agent
	var cabin: Teleporter = autofree(Teleporter.new())
	var truck: Node3D = add_child_autofree(Node3D.new())
	var driver: _Rider = add_child_autofree(_Rider.new())
	var standing: _Rider = add_child_autofree(_Rider.new())
	standing.seat_is_free = false
	cabin._seats_kept = [{"player": driver, "vehicle": truck, "seat": "a"}, {"player": standing, "vehicle": truck, "seat": "b"}]
	cabin._reseat_wait = 1
	cabin._physics_process(0.0)
	await get_tree().process_frame
	assert_eq(cabin._hand_over_wait, Teleporter.HAND_OVER_DELAY_FRAMES, "the seats are given back, the wait starts")
	for i in Teleporter.HAND_OVER_DELAY_FRAMES - 1:
		cabin._physics_process(0.0)
	await get_tree().process_frame
	assert_eq(agent.ended, [], "not yet")
	assert_true(cabin.is_physics_processing())
	cabin._physics_process(0.0)
	await get_tree().process_frame
	assert_eq(agent.ended, [truck, standing], "the truck once, with its driver; the other one on foot")
	assert_false(cabin.is_physics_processing(), "the cabin rests again")


## Horizon's word on a village comes a moment after the button: it moves the one who pressed, unless another
## trip was asked for since, or they are gone.
class _Cabin extends Teleporter:
	var gone: Array = []

	func _go_to_ground(_body: Planet, dest: TeleportDestination, _arrival: Dictionary) -> void:
		gone.append([_actor, dest.label])


func test_horizon_s_word_on_a_village_is_for_the_last_trip_asked() -> void:
	var cabin: _Cabin = autofree(_Cabin.new())
	var first: Player = autofree(Player.new())
	var second: Player = autofree(Player.new())
	var dest := TeleportDestination.new("M0017", "a", 0.0, 0.0, 2.0)
	cabin._trip_asked = 2
	cabin._actor = second
	cabin._on_village_told({}, 1, first, _planet, dest)
	assert_eq(cabin.gone, [], "the first trip was given up for another")
	cabin._on_village_told({}, 2, first, _planet, dest)
	assert_eq(cabin.gone, [[first, "M0017"]], "who pressed, not who stands at the screen now")
	var left := Player.new()
	left.free()
	cabin._on_village_told({}, 2, left, _planet, dest)
	assert_eq(cabin.gone.size(), 1, "disconnected meanwhile")


## A live body the network registry answers [param key] with, one of Sandbox's size.
func _registered_body(key: String) -> Planet:
	_planet.planet_data = PlanetData.new()
	_planet.planet_data.planet_name = key
	_planet.set("map_radius_km", 6356.0)
	_planet.set("orbit_mass_earths", 0.788)
	_planet.set("rotation_period_hours", 25.0)
	_planet.set("axial_tilt_deg", 15.0)
	_srv.props_list["planets"] = {_planet.uuid: _planet}
	return _planet
