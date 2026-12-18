extends GutTest
## A player moved straight under their planet from another frame (stepping out of a home, out of a vehicle)
## gets the ground hold back (PlayerServer._watch_ground_on_reparent): the server may not have built the
## ground there yet. A player fell through the planet stepping out of their home at a cold-booted village
## (2026-11-29): the hold had let go 20 s after the spawn, on the home's floor.

var _role: PlayerServer
var _body: Node3D


func before_each() -> void:
	_role = PlayerServer.new()
	_body = Node3D.new()
	_role.player = _body


func after_each() -> void:
	_role.free()


func test_stepping_out_of_a_building_onto_the_planet_rearms_the_hold() -> void:
	var planet := Planet.new()  # planet_data left null: _ready stays inert
	var home := Node3D.new()
	planet.add_child(home)
	add_child_autofree(planet)
	home.add_child(_body)
	_role._watch_ground_on_reparent()  # first tick: where it stands is where it spawned
	_role._ground_seen = true  # the spawn hold let go
	_body.reparent(planet)
	_role._watch_ground_on_reparent()
	assert_false(_role._ground_seen, "on the open ground: held until it is there")
	assert_eq(_role._ground_wait, 0.0)


func test_moving_into_a_building_leaves_the_hold_alone() -> void:
	var planet := Planet.new()
	var home := Node3D.new()
	planet.add_child(home)
	add_child_autofree(planet)
	planet.add_child(_body)
	_role._watch_ground_on_reparent()
	_role._ground_seen = true
	_body.reparent(home)
	_role._watch_ground_on_reparent()
	assert_true(_role._ground_seen, "the building's floor carries it")


func test_the_first_tick_is_not_a_move() -> void:
	var planet := Planet.new()
	add_child_autofree(planet)
	planet.add_child(_body)
	_role._ground_seen = true
	_role._watch_ground_on_reparent()
	assert_true(_role._ground_seen, "the spawn hold is the spawn's business")
