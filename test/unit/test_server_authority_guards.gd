extends GutTest
## What the server refuses of a client's own say-so: the properties it may write on its player, the
## vectors it sends, a second seat while it holds one.


func test_a_client_writes_only_its_own_look_and_tool() -> void:
	var sent := {"action": "update_property", "head": 0.2, "tools": "perforator", "perforating": true,
			"mining_tool": true, "repair_tool": true, "conversation": "hello", "name": "admin",
			"seat": "seat_driver", "is_npc": true, "ld_return": {"x": 0}, "appearance": "{}"}
	assert_eq(PlayerServer.client_writable(sent), {"head": 0.2, "tools": "perforator", "perforating": true})


func test_every_key_the_clients_send_is_writable() -> void:
	# What MiningTool, PlayerClient and VrHandsSender send through update_property.
	for key: String in ["tools", "perforating", "head", "head_yaw", "eye", "vr_hands", "voice_reach"]:
		assert_true(PlayerServer.client_writable({key: 1}).has(key), key)


func test_a_vector_that_is_not_one_is_zero() -> void:
	assert_eq(PlayerServer.vector_of({"x": 1, "y": 2.5, "z": -3}), Vector3(1, 2.5, -3))
	assert_eq(PlayerServer.vector_of(null), Vector3.ZERO)
	assert_eq(PlayerServer.vector_of("1,2,3"), Vector3.ZERO)
	assert_eq(PlayerServer.vector_of({"x": "far", "y": null}), Vector3.ZERO)


func _truck() -> Vehicle:
	var truck := Vehicle.new()
	truck._empty_mass = 1000.0
	for spec: Array in [["SeatDriver", VehicleSeat.Role.DRIVER], ["SeatPassenger", VehicleSeat.Role.PASSENGER]]:
		var seat := VehicleSeat.new()
		seat.name = spec[0]
		seat.role = spec[1]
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


## Seated, a player takes no other seat: in the same cab they held both, and in the truck alongside they
## stayed the pilot of the first, driving it from the second.
func test_a_seated_player_takes_no_second_seat() -> void:
	var first := _truck()
	var second := _truck()
	var player := _player("p1")
	first.server_enter(player, "seat_driver")
	assert_eq(first._pilot, player, "at the wheel of the first")
	first.server_enter(player, "seat_passenger")
	assert_true((first.find_seat("seat_passenger") as VehicleSeat).is_free(), "not the seat beside")
	second.server_enter(player, "seat_driver")
	assert_true((second.find_seat("seat_driver") as VehicleSeat).is_free(), "nor another truck's")
	assert_null(second._pilot)
	first.server_release_seat(player)  # server_exit moves the body: it wants the tree
	second.server_enter(player, "seat_driver")
	assert_eq(second._pilot, player, "once out, they board")
