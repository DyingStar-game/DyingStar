extends GutTest
## The weather's wind on a truck's doors where the weather does not reach (Vehicle._wind_let_in): none down a
## mine, too little to slam a door in the hall over its shaft, all of it in the open. Playtest 2026-12-22: 566 m
## down a mine, the surface's wind shut the cab doors as soon as they were opened.

const WIND := preload("res://scenes/_universe/vehicles/door_wind.gd")
const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"
const PORTAL := "res://scenes/_universe/structures/industrial/mines/mine_portal.tscn"
## The strongest wind read on that truck that day (m/s).
const STORM := 87.0 / 3.6
## The truck's cab door, as in test_door_wind, in the densest air of Tarsis 3.
const AREA := 1.0
const WIDTH := 0.9
const OPEN := 60.0
const HOLD := 25.0
const RHO := 1.265

var _truck: Vehicle


func before_each() -> void:
	_truck = (load(TRUCK) as PackedScene).instantiate() as Vehicle
	_truck.freeze = true
	add_child_autofree(_truck)


## The hardest a wind of [param speed] pushes the cab door shut, whatever side it blows from.
func _worst_torque(speed: float) -> float:
	var push: Vector3 = WIND.push_direction(Vector3.FORWARD, Vector3.UP, Vector3(-0.9, 1.0, -1.0), OPEN)
	return WIND.torque_from_air_nm(RHO, push.normalized() * speed, push, AREA, WIDTH)


## The hall over a mine's shaft, as players meet it: the model's own walls, roof and doorway.
func _hall() -> Node3D:
	var portal := (load(PORTAL) as PackedScene).instantiate()
	var hall := portal.get_node("Blockout") as Node3D
	portal.remove_child(hall)
	hall.owner = null
	for child in hall.get_children():
		child.owner = null
	portal.free()
	add_child_autofree(hall)
	return hall


func test_in_the_open_all_the_wind_is_on_the_doors() -> void:
	await wait_physics_frames(3)
	assert_eq(_truck._wind_let_in(Vector3.UP, Vector3.RIGHT * STORM), 1.0)
	assert_gt(_worst_torque(STORM), HOLD, "it slams the door")


func test_in_the_hall_over_the_shaft_no_wind_slams_a_door() -> void:
	var hall := _hall()
	# Along the hall, from the middle to the doorway's side, on its floor.
	for z: float in [0.0, 6.0, -6.0]:
		_truck.global_position = Vector3(0.0, 0.0, hall.position.z + z)
		await wait_physics_frames(3)
		for from: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
			var kept := _truck._wind_let_in(Vector3.UP, from * STORM)
			assert_lt(_worst_torque(STORM * kept), HOLD, "z %.0f, wind %s: %.2f of it left" % [z, from, kept])


func test_a_street_between_two_walls_is_no_hall() -> void:
	for side: float in [-1.0, 1.0]:
		var wall := StaticBody3D.new()
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(1.0, 10.0, 60.0)
		shape.shape = box
		wall.add_child(shape)
		add_child_autofree(wall)
		wall.global_position = Vector3(side * 20.0, 5.0, 0.0)
	await wait_physics_frames(3)
	assert_eq(_truck._wind_let_in(Vector3.UP, Vector3.BACK * STORM), 1.0, "no roof overhead: the far walls do not count")


func test_down_a_mine_there_is_no_wind() -> void:
	var mine := MineSite.new()
	mine.seed = 4242
	add_child_autofree(mine)
	await wait_physics_frames(3)
	assert_false(mine.layout().is_empty(), "the mine has its plan")
	_truck.global_position = Vector3(0.0, -float(mine.layout().depth) + 3.0, 0.0)
	assert_eq(_truck._wind_let_in(Vector3.UP, Vector3.RIGHT * STORM), 0.0)
