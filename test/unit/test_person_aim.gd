extends GutTest
## PersonAim: the player or NPC under the crosshair.

const PersonAim := preload("res://scenes/player/person_aim.gd")

var _me: Node3D
var _camera: Camera3D
var _ray: RayCast3D


func before_each() -> void:
	_me = add_child_autofree(Node3D.new())
	_camera = Camera3D.new()
	_me.add_child(_camera)
	_camera.position = Vector3(0, 1.6, 0)
	_ray = SightLine.make_ray(_me)


func _person(at: Vector3) -> Node3D:
	var body := Node3D.new()
	_me.get_parent().add_child(body)
	autofree(body)
	body.global_transform = _me.global_transform * Transform3D(Basis(), at)
	return body


func test_who_we_look_at_and_the_nearest_first() -> void:
	var far := _person(Vector3(0, 0, -6))
	assert_eq(PersonAim.aimed(_me, _camera, [_me, far], _ray), far)
	var near := _person(Vector3(0.1, 0, -3))
	assert_eq(PersonAim.aimed(_me, _camera, [far, near], _ray), near)


func test_nobody_beside_behind_or_out_of_a_normal_voice() -> void:
	for at: Vector3 in [Vector3(2, 0, -3), Vector3(0, 0, 3), Vector3(0, 0, -8.5)]:
		assert_null(PersonAim.aimed(_me, _camera, [_person(at)], _ray), str(at))
	assert_null(PersonAim.aimed(_me, _camera, [], _ray))


func test_upright_is_ours_not_the_worlds() -> void:
	_me.rotation = Vector3(0.0, 0.7, 2.0)  # somewhere round the planet
	var person := _person(Vector3(0, 0, -4))
	assert_eq(PersonAim.aimed(_me, _camera, [person], _ray), person)


func test_not_through_a_wall() -> void:
	var person := _person(Vector3(0, 0, -5))
	var wall := StaticBody3D.new()
	wall.collision_layer = Globals.MASK_OBSTACLE
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = Vector3(4, 4, 0.2)
	wall.add_child(shape)
	add_child_autofree(wall)
	wall.global_position = Vector3(0, 1, -2.5)
	await wait_physics_frames(2)
	assert_null(PersonAim.aimed(_me, _camera, [person], _ray))
