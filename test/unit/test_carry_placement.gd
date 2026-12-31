extends GutTest
## CarryPlacement: a load is put down on what it can stand on. Aimed at a floor, the disc lies on it;
## aimed at a wall (a truck's tailgate), it goes to the floor at the wall's foot instead of lying flat
## against it; only a wall-mountable body (a poster) keeps the wall.

const GlobalsDefs := preload("res://scenes/globals/globals.gd")
const BayVehicle := preload("res://test/unit/fixtures/bay_vehicle.gd")
const SpecHolder := preload("res://test/unit/fixtures/spec_holder.gd")
## The wall's face, along +Z, standing on the floor (top at y = 0).
const WALL_Z := 2.0

var _root: Node3D
var _floor: StaticBody3D
var _wall: StaticBody3D


func before_each() -> void:
	_root = Node3D.new()
	add_child_autofree(_root)
	_root.global_position = Vector3(300.0, 50.0, -700.0)
	_floor = _box(Vector3(20.0, 1.0, 20.0), Vector3(0.0, -0.5, 0.0))
	_wall = _box(Vector3(4.0, 3.0, 0.5), Vector3(0.0, 1.5, WALL_Z + 0.25))
	await wait_physics_frames(2)


func _box(size: Vector3, at: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1 << (GlobalsDefs.LAYER_WORLD - 1)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	_root.add_child(body)
	body.position = at
	return body


## Eye at [param from] (local to the root), looking towards [param at].
func _resolve(from: Vector3, at: Vector3, held: Node3D = null) -> Dictionary:
	var eye := Transform3D(Basis.IDENTITY, _root.to_global(from)).looking_at(_root.to_global(at), Vector3.UP)
	return CarryPlacement.resolve(get_viewport().world_3d.direct_space_state, eye, Vector3.UP, [],
			get_tree(), held)


func test_a_floor_takes_the_load() -> void:
	var place := _resolve(Vector3(0.0, 1.6, 0.0), Vector3(0.0, 0.0, 1.0))
	assert_true(place["on_surface"])
	assert_almost_eq((place["normal"] as Vector3).dot(Vector3.UP), 1.0, 0.001)
	assert_almost_eq(_root.to_local(place["position"]).y, 0.0, 0.001)


func test_a_wall_sends_the_load_to_its_foot() -> void:
	var place := _resolve(Vector3(0.0, 1.0, 0.5), Vector3(0.0, 1.0, WALL_Z))
	assert_true(place["on_surface"], "the floor at the foot of the wall")
	assert_almost_eq((place["normal"] as Vector3).dot(Vector3.UP), 1.0, 0.001, "flat, not against the wall")
	var local: Vector3 = _root.to_local(place["position"])
	assert_almost_eq(local.y, 0.0, 0.001)
	assert_lt(local.z, WALL_Z - CarryPlacement.disc_radius(null) + 0.001, "the whole disc clear of the wall")
	assert_eq(place["collider"], _floor)


func test_no_floor_under_the_wall_leaves_it_in_mid_air() -> void:
	_floor.queue_free()
	await wait_physics_frames(2)
	var place := _resolve(Vector3(0.0, 1.0, 0.5), Vector3(0.0, 1.0, WALL_Z))
	assert_false(place["on_surface"])
	assert_lt(_root.to_local(place["position"]).z, WALL_Z, "hanging clear of the wall")


func test_a_poster_keeps_the_wall() -> void:
	var poster := Node3D.new()
	add_child_autofree(poster)
	poster.add_to_group(CarryPlacement.WALL_MOUNTABLE_GROUP)
	var place := _resolve(Vector3(0.0, 1.0, 0.5), Vector3(0.0, 1.0, WALL_Z), poster)
	assert_true(place["on_surface"])
	assert_almost_eq((place["normal"] as Vector3).dot(Vector3.FORWARD), 1.0, 0.001, "against the wall")
	assert_eq(place["collider"], _wall)


## A vehicle with one free bay just in front of the wall, at mid-height: aimed into it, the ray meets
## the wall behind the bay (playtest 2026-12-09).
func _bay_by_the_wall() -> VehicleComponentSlot:
	var vehicle: Node3D = BayVehicle.new()
	_root.add_child(vehicle)
	var slot := VehicleComponentSlot.new()
	vehicle.add_child(slot)
	slot.position = Vector3(0.0, 1.0, WALL_Z - 0.2)
	return slot


func test_a_part_aimed_into_a_bay_goes_to_the_bay() -> void:
	var slot := _bay_by_the_wall()
	var part: Node3D = SpecHolder.new()
	add_child_autofree(part)
	var place := _resolve(Vector3(0.0, 1.0, 0.5), Vector3(0.0, 1.0, WALL_Z), part)
	assert_eq(place.get("bay"), slot, "the bay claims the part, not the floor at the wall's foot")
	assert_almost_eq((place["position"] as Vector3).distance_to(slot.global_position), 0.0, 0.001)


func test_a_crate_aimed_into_a_bay_still_goes_to_the_floor() -> void:
	_bay_by_the_wall()
	var place := _resolve(Vector3(0.0, 1.0, 0.5), Vector3(0.0, 1.0, WALL_Z))
	assert_null(place.get("bay"))
	assert_almost_eq(_root.to_local(place["position"]).y, 0.0, 0.001, "a crate is freight, not a part")


func test_a_taken_bay_is_not_aimed_into() -> void:
	var slot := _bay_by_the_wall()
	slot.occupant_uuid = "already-fitted"
	var part: Node3D = SpecHolder.new()
	add_child_autofree(part)
	assert_null(_resolve(Vector3(0.0, 1.0, 0.5), Vector3(0.0, 1.0, WALL_Z), part).get("bay"))


func test_stands_on_stops_at_the_slope_limit() -> void:
	var limit := deg_to_rad(CarryPlacement.MAX_SLOPE_DEG)
	assert_true(CarryPlacement.stands_on(Vector3.UP.rotated(Vector3.RIGHT, limit - 0.01), Vector3.UP))
	assert_false(CarryPlacement.stands_on(Vector3.UP.rotated(Vector3.RIGHT, limit + 0.01), Vector3.UP))
	assert_false(CarryPlacement.stands_on(Vector3.DOWN, Vector3.UP), "a ceiling")


## A load in the hands: a box, or a hull of that size.
func _load(size: Vector3, box: bool = true) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.freeze = true
	var shape := CollisionShape3D.new()
	if box:
		shape.shape = BoxShape3D.new()
		(shape.shape as BoxShape3D).size = size
	else:
		var hull := ConvexPolygonShape3D.new()
		hull.points = PackedVector3Array([Vector3.UP * size.y, Vector3.LEFT * size.x, Vector3.RIGHT * size.x, Vector3.BACK * size.z,
				Vector3.FORWARD * size.z, Vector3.DOWN * size.y])
		shape.shape = hull
	body.add_child(shape)
	add_child_autofree(body)
	return body


func _floor_at(position: Vector3, normal: Vector3 = Vector3.UP) -> Dictionary:
	return {"position": position, "normal": normal, "on_surface": true}


## How high the lowest point of [param body] is over a surface through [param at], once it is there as [param pose] says.
func _lowest(body: Node3D, pose: Transform3D, at: Vector3, normal: Vector3 = Vector3.UP) -> float:
	var over: Basis = CarryPlacement.surface_basis(Basis.IDENTITY, normal)
	return Globals.collision_aabb(body, Transform3D(over, at).affine_inverse() * pose).position.y


func test_a_crate_is_laid_as_it_is_held() -> void:
	var crate := _load(Vector3(0.3, 0.4, 0.6))
	var at := Vector3(10.0, 2.0, -4.0)
	for yaw: float in [0.0, 0.7, -2.4]:
		var held := Basis(Vector3.UP, yaw)
		var pose := CarryPlacement.seat(crate, _floor_at(at), held)
		assert_true(pose.basis.is_equal_approx(held), "turned with who lays it, by %.1f" % yaw)
		assert_almost_eq(_lowest(crate, pose, at), 0.0, 0.001)


func test_a_crate_lies_flat_on_a_slope_and_on_the_face_it_is_held_by() -> void:
	var crate := _load(Vector3(0.3, 0.4, 0.6))
	var at := Vector3(1.0, 0.0, 1.0)
	var slope: Vector3 = Vector3.UP.rotated(Vector3.RIGHT, deg_to_rad(20.0))
	var pose := CarryPlacement.seat(crate, _floor_at(at, slope), Basis(Vector3.UP, 0.7))
	assert_almost_eq(pose.basis.y, slope, Vector3.ONE * 0.001, "flat on it")
	assert_almost_eq(_lowest(crate, pose, at, slope), 0.0, 0.001)
	var on_its_side: Basis = Basis(Vector3.UP, 0.7) * Basis(Vector3.BACK, PI * 0.5)
	pose = CarryPlacement.seat(crate, _floor_at(at), on_its_side)
	assert_true(pose.basis.is_equal_approx(on_its_side), "it stays on its side")
	assert_almost_eq(_lowest(crate, pose, at), 0.0, 0.001)
	pose = CarryPlacement.seat(crate, _floor_at(at), on_its_side * Basis(Vector3.UP, 0.4))
	assert_almost_eq(absf(pose.basis.x.dot(Vector3.UP)), 1.0, 0.001, "held tilted, it is laid flat all the same")


func test_a_rock_is_laid_just_as_it_is() -> void:
	var rock := _load(Vector3(0.2, 0.3, 0.25), false)
	var held := Basis(Vector3(1.0, 2.0, 0.5).normalized(), 1.1)
	var pose := CarryPlacement.seat(rock, _floor_at(Vector3.ZERO), held)
	assert_true(pose.basis.is_equal_approx(held), "it has no face to lie on")
	assert_almost_eq(_lowest(rock, pose, Vector3.ZERO), 0.0, 0.001, "on the ground, not over it nor in it")


func test_a_crate_lines_up_with_the_one_it_is_laid_against() -> void:
	var size := Vector3.ONE * 0.4
	var there := _load(size)
	there.add_to_group("carriable")
	there.global_transform = Transform3D(Basis(Vector3.UP, 0.5), _root.to_global(Vector3(0.0, 0.2, 1.0)))
	var held := _load(size)
	await wait_physics_frames(1)
	var beside: Vector3 = _root.to_local(there.global_transform * Vector3(-0.42, -0.2, 0.0))
	var place := _resolve(Vector3(beside.x, 1.6, beside.z - 0.3), beside, held)
	assert_true(place["snapped"])
	for turn: Array in [[0.3, 0.5], [0.9, 0.5], [2.0, 0.5 + PI * 0.5], [-0.6, 0.5 - PI * 0.5]]:
		var pose := CarryPlacement.seat(held, place, Basis(Vector3.UP, turn[0]))
		assert_true(pose.basis.is_equal_approx(Basis(Vector3.UP, turn[1])), "held at %.1f: by the least that has them side by side" % turn[0])
	var alone := _resolve(Vector3(-3.0, 1.6, -3.0), Vector3(-3.0, 0.0, -2.0), held)
	assert_false(alone.has("along"), "nothing there to line up with")
