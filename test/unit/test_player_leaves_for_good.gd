extends GutTest
## A player freed for good -- they quit, or a reconnection replaces their stale body (GameServer.
## _release_for_good). Nothing they hold goes with them: the seat is given back whatever its door, and what
## hangs from them is not reported to Horizon as destroyed.


## A bare vehicle with one driver's seat behind a door, out of the tree like test_teleport_seated's.
func _truck() -> Vehicle:
	var truck := Vehicle.new()
	truck._empty_mass = 1000.0  # a body weighs something once its rider is gone
	var seat := VehicleSeat.new()
	seat.name = "SeatDriver"
	seat.role = VehicleSeat.Role.DRIVER
	seat.door_id = "door_fl"
	truck.add_child(seat)
	autofree(truck)
	return truck


func _player(uuid: String) -> Player:
	var player := Player.new()
	player.client_uuid = uuid
	var role := PlayerServer.new()
	role.player = player
	player._role = role
	autofree(role)
	autofree(player)
	return player


## Seated with the door shut -- how one drives. server_exit refuses there (nobody steps through a shut
## door), and the body was freed inside the truck, its seat held for ever (preprod 2026-09-13).
func test_a_player_who_quits_behind_a_shut_door_gives_the_seat_back() -> void:
	var server: GameServer = autofree(GameServer.new())
	var truck := _truck()
	var player := _player("p1")
	truck.server_enter(player, "seat_driver", true)
	truck.add_child(player)
	var seat := truck.find_seat("seat_driver") as VehicleSeat
	assert_false(seat.is_free(), "seated")
	truck.server_exit(player)
	assert_false(seat.is_free(), "the shut door keeps them in: server_exit alone is not enough")
	server._release_for_good(player)
	assert_true(seat.is_free(), "the seat is free again")
	assert_null(truck._pilot, "nobody at the wheel")
	assert_null(player._seat_node)
	assert_null(player.get_parent(), "out of the vehicle before it is freed")


class Carried:
	extends Node3D
	var uuid := "crate-1"
	var server_reparenting := false


## What could not be put down (the body is out of the tree here) leaves with the player without being
## reported as destroyed: PropSync tells Horizon of a delete unless `server_reparenting` says otherwise.
func test_what_a_quitting_player_still_holds_is_not_reported_destroyed() -> void:
	var server: GameServer = autofree(GameServer.new())
	var player := _player("p1")
	var crate := Carried.new()
	player.add_child(crate)
	server.props_list["crate_container"] = {"crate-1": crate}
	server._release_for_good(player)
	assert_true(crate.server_reparenting, "its free is not a world delete")
	assert_false(server.props_list["crate_container"].has("crate-1"), "and the server forgets it")
