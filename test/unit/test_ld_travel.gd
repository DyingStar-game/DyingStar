extends GutTest
## The trip to the level designers' sandbox and back (LdTravel) when the places at both ends are held by other
## game servers: Horizon says where they are, and the player is handed over -- never lost on the way.

const SANDBOX_WORLD := {"planet": "", "x": 0.0, "y": -1.5e11, "z": 0.0}
const PLANET := "planet-a"


## The game server as LdTravel uses it.
class _Server extends Node:
	## uuid -> node held here.
	var held: Dictionary = {}
	## uuid -> what Horizon says of it.
	var horizon: Dictionary = {}
	## The worlds ("" = space) this server simulates.
	var mine: Array = []
	var prop_registry: Dictionary = {}
	var handed: Array = []
	var asked: Array = []

	func _search_parent_node(uuid: String) -> Node:
		return held.get(uuid)

	func locate_object(uuid: String, told: Callable) -> void:
		asked.append(uuid)
		told.call_deferred({"world": horizon[uuid]} if horizon.has(uuid) else {})

	func is_ours_at(world: Dictionary) -> bool:
		return mine.has(world["planet"])

	func hand_over_to(player: Node3D, uuid: String, local: Vector3) -> void:
		handed.append([player, uuid, local])


class _Traveller extends Node3D:
	var client_uuid := "p1"
	var piloting := false
	var _seat_node: Node = null
	var _in_vehicle_bed: Node = null
	var lying_on: Node = null
	var hands_item: Node = null
	var god_mode := false
	var ld_return: Dictionary = {}
	var told: Array = []
	var trips: Array = []

	func server_send_properties_to_client(data: Dictionary) -> void:
		told.append(data)

	func server_teleport_to(frame: Node, local: Vector3) -> void:
		trips.append([frame, local])


class _Role extends Node:
	var refused: Array = []

	func ld_refuse(why: String) -> void:
		refused.append(why)


var _server: _Server
var _player: _Traveller
var _role: _Role
var _agent_before: Node = null


func before_each() -> void:
	_server = add_child_autofree(_Server.new())
	_server.mine = [PLANET]
	_player = add_child_autofree(_Traveller.new())
	_role = add_child_autofree(_Role.new())
	_agent_before = NetworkOrchestrator.network_agent
	NetworkOrchestrator.network_agent = _server


func after_each() -> void:
	NetworkOrchestrator.network_agent = _agent_before


func _over() -> bool:
	return not (_server.handed.is_empty() and _role.refused.is_empty() and _player.trips.is_empty())


## Away in the sandbox, [member _player] came from the building [param parent] of PLANET.
func _came_from(parent: String) -> void:
	_player.ld_return = {"parent": parent, "pos": [1.0, 2.0, 3.0], "planet": PLANET, "planet_pos": [6e6, 0.0, 9.0]}


## THE regression: with two servers the sandbox was "not on this server", and the key did nothing.
func test_a_sandbox_on_another_server_gets_the_player() -> void:
	_server.horizon[LdSandbox.sandbox_uuid()] = SANDBOX_WORLD
	LdTravel._go_to_sandbox(_role, _player)
	await wait_until(func() -> bool: return not _player.ld_return.is_empty(), 2.0)
	assert_eq(_server.handed, [], "Horizon hears the way back first")
	assert_eq(_player.told, [{LdTravel.RETURN_KEY: _player.ld_return}])
	await wait_until(_over, 3.0)
	assert_eq(_server.handed.size(), 1)
	assert_eq(_server.handed[0][1], LdSandbox.sandbox_uuid())
	assert_almost_eq((_server.handed[0][2] as Vector3).distance_to(LdSandbox.ARRIVAL), 0.0, LdSandbox.ARRIVAL_SPREAD_M)
	assert_eq(_role.refused, [])


func test_a_sandbox_held_here_is_reached_at_once() -> void:
	var sandbox: LdSandbox = autofree(LdSandbox.new())
	_server.held[LdSandbox.sandbox_uuid()] = sandbox
	LdTravel._go_to_sandbox(_role, _player)
	await wait_until(_over, 2.0)
	assert_eq(_player.trips[0][0], sandbox)
	assert_eq(_server.asked, [], "nothing to ask")
	assert_eq(_server.handed, [])


func test_a_sandbox_of_our_zones_nobody_was_near_is_waited_for() -> void:
	_server.mine = [""]
	_server.horizon[LdSandbox.sandbox_uuid()] = SANDBOX_WORLD
	LdTravel._go_to_sandbox(_role, _player)
	await wait_physics_frames(5)
	assert_false(_over(), "on its way")
	var sandbox: LdSandbox = autofree(LdSandbox.new())
	_server.held[LdSandbox.sandbox_uuid()] = sandbox
	_server.prop_registry[LdSandbox.sandbox_uuid()] = true
	await wait_until(_over, 2.0)
	assert_eq(_player.trips.size(), 1)
	assert_eq(_server.handed, [], "never handed to ourselves: Horizon would lose them")


func test_no_sandbox_anywhere_is_refused_and_leaves_no_way_back() -> void:
	LdTravel._go_to_sandbox(_role, _player)
	await wait_until(_over, 2.0)
	assert_eq(_role.refused, ["unreachable"])
	assert_eq(_player.ld_return, {})


func test_what_changed_meanwhile_stops_the_trip() -> void:
	_server.horizon[LdSandbox.sandbox_uuid()] = SANDBOX_WORLD
	LdTravel._go_to_sandbox(_role, _player)
	await wait_until(func() -> bool: return not _player.ld_return.is_empty(), 2.0)
	_player.piloting = true  # sat down during the wait
	await wait_until(_over, 3.0)
	assert_eq([_role.refused, _server.handed, _player.ld_return], [["seated"], [], {}])
	_player.piloting = false
	_role.refused.clear()
	LdTravel._go_to_sandbox(_role, _player)
	await wait_until(func() -> bool: return not _player.ld_return.is_empty(), 2.0)
	_server.mine = [PLANET, ""]  # the two servers were merged
	await wait_until(_over, 3.0)
	assert_eq([_role.refused, _server.handed, _player.ld_return], [["unreachable"], [], {}])


func test_a_player_who_quit_meanwhile_is_forgotten() -> void:
	_server.horizon[LdSandbox.sandbox_uuid()] = SANDBOX_WORLD
	var gone := _Traveller.new()
	add_child(gone)
	LdTravel._go_to_sandbox(_role, gone)
	gone.free()
	await wait_physics_frames(5)
	assert_false(_over())


func test_the_way_back_goes_to_the_building_another_server_holds() -> void:
	_server.mine = [""]
	_server.horizon["hab"] = {"planet": PLANET, "x": 6e6, "y": 0.0, "z": 8.0}
	_came_from("hab")
	LdTravel._go_back(_role, _player)
	await wait_until(_over, 3.0)
	assert_eq(_server.handed, [[_player, "hab", Vector3(1, 2, 3)]])
	assert_eq(_player.ld_return, {}, "back: no way back any more")


func test_the_way_back_to_a_building_that_is_gone_goes_to_its_planet() -> void:
	_server.mine = [""]
	var planet: Node3D = autofree(Node3D.new())
	_server.held[PLANET] = planet
	_came_from("hab")
	LdTravel._go_back(_role, _player)
	await wait_until(_over, 3.0)
	assert_eq(_player.trips, [[planet, Vector3(6e6, 0, 9)]], "every server holds the planets: they cross from there")
	assert_eq(_server.handed, [])


## The building is the other server's, the very spot ours: handed over, Horizon could choose us.
func test_the_way_back_astride_a_border_goes_by_the_planet() -> void:
	_server.mine = ["", PLANET]
	var planet: Node3D = autofree(Node3D.new())
	_server.held[PLANET] = planet
	_server.horizon["hab"] = {"planet": "other half", "x": 6e6, "y": 0.0, "z": 8.0}
	_came_from("hab")
	LdTravel._go_back(_role, _player)
	await wait_until(_over, 3.0)
	assert_eq(_player.trips.size(), 1)
	assert_eq(_server.handed, [])


func test_with_nothing_left_the_way_back_is_a_station_even_elsewhere() -> void:
	var site: StationSite = StationSites.of_system(LdTravel.FALLBACK_SYSTEM)[0]
	_server.mine = [""]
	_server.horizon[site.uuid()] = {"planet": PLANET, "x": 7e6, "y": 0.0, "z": 0.0}
	LdTravel._go_back(_role, _player)
	await wait_until(_over, 3.0)
	assert_eq(_server.handed, [[_player, site.uuid(), site.arrival_local]])


func test_no_way_back_is_said() -> void:
	_came_from("hab")
	var point: Dictionary = _player.ld_return
	LdTravel._go_back(_role, _player)
	await wait_until(_over, 3.0)
	assert_eq(_role.refused, ["no_return"])
	assert_eq(_player.ld_return, point, "kept: the next press tries again")
