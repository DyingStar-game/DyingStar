extends GutTest
## What flies where a ship breaks trees (ForestDebris): off the trees just seen to fall, and off none that fell long ago.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_forest_debris.gd

const DEBRIS := preload("res://scenes/planet/nova/forest_debris.gd")
const SCARS := preload("res://scenes/planet/nova/nova_scars.gd")
const RADIUS := 6000000.0

var _planet: Node3D
var _scar: Dictionary
var _debris: Node3D


func before_each() -> void:
	SCARS.clear()
	SCARS.held = true
	SCARS.clock = 1000.0
	_planet = Node3D.new()
	add_child_autofree(_planet)
	_scar = SCARS.measured({"id": 1, "body": "test", "half_m": 3.5, "keep_s": 60.0, "regrow_s": 30.0, "start": 1000.0, "number": 1.0,
			"points": PackedVector3Array([Vector3(0.0, RADIUS, 0.0), Vector3(0.0, RADIUS, -8.0), Vector3(0.0, RADIUS, -16.0)]),
			"belly": PackedFloat32Array([0.5, 0.5, 0.5]), "at": PackedFloat32Array([0.0, 0.1, 0.2])})
	_debris = DEBRIS.under(_planet, _scar)


func after_each() -> void:
	SCARS.held = false
	SCARS.clear()


func test_its_frame_stands_where_the_way_begins() -> void:
	assert_almost_eq(_debris.position, Vector3(0.0, RADIUS, 0.0), Vector3.ONE * 0.001)
	assert_almost_eq(_debris.basis.y, Vector3.UP, Vector3.ONE * 0.001)
	assert_almost_eq(_debris.basis.determinant(), 1.0, 0.001)
	var way: Dictionary = _debris._way_at(_scar, 9.0)
	assert_almost_eq(_debris.basis * (way.ahead as Vector3), Vector3.FORWARD, Vector3.ONE * 0.001)
	assert_almost_eq(float(way.speed), 80.0, 0.1)


func test_a_tree_just_broken_throws_until_it_lies() -> void:
	_debris.broke(_scar, Vector3(0.0, RADIUS, -10.0), 0.25, 15.0)
	assert_eq(_debris._due.size(), 4)
	SCARS.clock += 0.1
	await wait_process_frames(2)
	assert_eq(_debris._due.size(), 3)
	SCARS.clock += 3.0
	await wait_process_frames(2)
	assert_eq(_debris._due.size(), 0)
	SCARS.clock += DEBRIS.SETTLED_S + 1.0
	await wait_process_frames(2)
	assert_false(is_instance_valid(_debris), "gone once all has settled")


func test_nothing_flies_off_one_that_fell_long_ago() -> void:
	SCARS.clock += 30.0
	_debris.broke(_scar, Vector3(0.0, RADIUS, -10.0), 0.25, 15.0)
	assert_eq(_debris._due.size(), 0)


func test_the_plants_are_mown_once() -> void:
	_debris.mow(_scar)
	assert_almost_eq(float(_debris._mown_m), 16.0, 0.001)
