extends GutTest
## A hull in flight among the trees (NovaClearing): it goes through those it has the energy for, loses that energy, is stopped by the
## first that is stronger, and its way, sent as text, fells the same trees elsewhere.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_nova_clearing.gd

const CLEARING := preload("res://scenes/planet/nova/nova_clearing.gd")
const ROCKS := preload("res://scenes/planet/nova/nova_rock_collision.gd")
const SCARS := preload("res://scenes/planet/nova/nova_scars.gd")
const RADIUS := 6000000.0
const MASS := 1000.0
const HULL := Vector3(3.6, 3.0, 7.4)
const THIN := 0.2
const GIANT := 1.6

var _planet: Planet
var _clearing: Node
var _ways: Array[Dictionary] = []


func before_each() -> void:
	SCARS.clear()
	_ways.clear()
	_planet = Planet.new()
	add_child_autofree(_planet)
	_planet.planet_data = PlanetData.new()
	_planet.planet_data.planet_name = "test"
	_planet.planet_data.radius = RADIUS
	_planet.position = Vector3.DOWN * RADIUS
	_clearing = CLEARING.new()
	add_child_autofree(_clearing)
	_clearing.grown.connect(func(_on: Planet, scar: Dictionary, done: bool, _body: RigidBody3D) -> void:
		if done:
			_ways.append(scar))


func after_each() -> void:
	SCARS.clear()


## Six-sided trunks 20 m high, [radius, x, z] each, on the flat ground round the world's origin, or [param on_m] above it.
func _trees(list: Array, on_m := 0.0, holds := 50.0) -> StaticBody3D:
	var parts: Array = []
	for tree: Array in list:
		var points := PackedVector3Array()
		for i in 6:
			var out := Vector3(cos(i * PI / 3.0), 0.0, sin(i * PI / 3.0)) * float(tree[0])
			points.append_array([out, out + Vector3.UP * 20.0])
		var trunk := ConvexPolygonShape3D.new()
		trunk.points = points
		parts.append([Transform3D(Basis.IDENTITY, Vector3(tree[1], on_m, tree[2])), trunk, null, null, holds])
	var body := ROCKS.make_body(parts, "trees", Vector3.UP * RADIUS)
	_planet.add_child(body)
	autofree(body)
	return body


## A hull that flies north, [param speed] m/s, its belly [param high] m over the ground.
func _hull(speed: float, high := 0.5) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.mass = MASS
	body.gravity_scale = 0.0
	body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.continuous_cd = true
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = HULL
	body.add_child(shape)
	body.position = Vector3.UP * (RADIUS + high + HULL.y * 0.5)
	body.linear_velocity = Vector3.FORWARD * speed
	_planet.add_child(body)
	autofree(body)
	_clearing.watch(body, AABB(-HULL * 0.5, HULL))
	return body


func _left(trees: StaticBody3D) -> Array:
	var out: Array = []
	var cut: PackedByteArray = trees.get_meta(ROCKS.CUT, PackedByteArray())
	cut.resize((trees.get_meta(&"feet") as PackedVector3Array).size())
	out.assign(cut)
	return out


func test_thicker_trees_take_far_more() -> void:
	assert_almost_eq(CLEARING.break_j(0.15), 100000.0, 5000.0, "a fir 30 cm thick")
	assert_gt(CLEARING.break_j(GIANT), 20.0 * CLEARING.break_j(0.4))


func test_the_hull_takes_more_of_a_thick_trunk() -> void:
	var thin := CLEARING.break_j(0.15)
	var thick := CLEARING.break_j(0.5)
	assert_lt(CLEARING.hull_j(thin, 260000.0), 0.5 * thin, "a thin one breaks first")
	assert_gt(CLEARING.hull_j(thick, 260000.0), 2.0 * thick, "a thick one crushes the hull")
	assert_eq(CLEARING.hull_j(thick, INF), 0.0)


func test_it_goes_through_thin_trees_and_pays_for_them() -> void:
	var trees := _trees([[THIN, 0.0, -20.0], [THIN, 1.0, -30.0], [THIN, -1.0, -40.0], [THIN, 12.0, -30.0]])
	var hull := _hull(60.0)
	await wait_physics_frames(75)
	assert_eq(_left(trees), [1, 1, 1, 0], "those on its way are down, the one beside it stands")
	assert_lt(hull.position.z, -50.0, "it is past them")
	var kept := 0.5 * MASS * hull.linear_velocity.length_squared()
	var paid := 0.5 * MASS * 3600.0 - 3.0 * CLEARING.break_j(THIN)
	assert_almost_eq(kept, paid, 0.05 * paid, "what broke them is gone from its speed")


func test_a_giant_stops_it() -> void:
	var trees := _trees([[THIN, 0.0, -20.0], [THIN, 0.0, -38.0], [GIANT, 0.0, -42.0], [THIN, 0.0, -60.0]])
	var hull := _hull(60.0)
	await wait_physics_frames(120)
	assert_eq(_left(trees), [1, 1, 0, 0], "down to the one just before the giant")
	assert_gt(hull.position.z, -42.0, "it did not go through")


func test_it_only_leans_on_them_when_slow() -> void:
	var trees := _trees([[THIN, 0.0, -8.0]])
	_hull(3.0)
	await wait_physics_frames(120)
	assert_eq(_left(trees), [0])


func test_higher_up_it_leaves_stumps() -> void:
	var trees := _trees([[THIN, 0.0, -20.0]])
	_hull(60.0, 8.0)
	await wait_physics_frames(60)
	assert_between(int(_left(trees)[0]), 7, 9, "broken where the belly went by")
	var space := trees.get_world_3d().direct_space_state
	var struck := func(high: float) -> bool:
		return not space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(0.0, high, -10.0), Vector3(0.0, high, -30.0))).is_empty()
	assert_true(struck.call(5.0), "the stump is solid")
	assert_false(struck.call(12.0), "what stood over it is not")


func test_a_stump_s_tip_costs_nothing() -> void:
	var trees := _trees([[THIN, 0.0, -20.0]])
	var paid := [0]
	_clearing.broke.connect(func(_body: RigidBody3D, _radius: float, _energy: float, _at: Vector3) -> void: paid[0] += 1)
	_hull(60.0, 8.3)
	await wait_physics_frames(60)
	assert_eq([_left(trees), paid], [[8], [1]])
	_hull(60.0, 7.5)
	await wait_physics_frames(60)
	assert_eq([_left(trees), paid], [[7], [1]], "the next one brushes it")
	_hull(60.0, 2.5)
	await wait_physics_frames(60)
	assert_eq([_left(trees), paid], [[1], [2]], "lower, it breaks it again, at its foot")


func test_weaker_trees_let_it_further() -> void:
	var list: Array = []
	for i in 12:
		list.append([0.27, 0.0, -20.0 - i * 6.0])
	var fell := func(toughness: float) -> int:
		SCARS.clear()
		var trees := _trees(list)
		_clearing.toughness = toughness
		var hull := _hull(80.0)
		await wait_physics_frames(120)
		var down := _left(trees).count(1)
		hull.queue_free()
		trees.queue_free()
		await wait_physics_frames(2)
		return down
	var real: int = await fell.call(1.0)
	assert_between(real, 1, 11)
	assert_gt(await fell.call(0.1), real)


func test_what_it_felled_stays_down_for_good() -> void:
	_trees([[THIN, 0.0, -20.0]])
	_hull(60.0)
	await wait_physics_frames(75)
	assert_eq(float(_ways[0].keep_s), 0.0)


func test_a_rock_stays_solid_under_its_way() -> void:
	var rocks := _trees([[THIN, 2.2, -30.0]], 0.0, INF)  # just beside the hull, where the way always reaches
	_trees([[THIN, 0.0, -20.0], [THIN, 0.0, -35.0]])
	_hull(60.0)
	await wait_physics_frames(75)
	assert_eq(_ways.size(), 1)
	assert_eq(_left(rocks), [0])


func test_a_way_still_open_as_the_game_closes() -> void:
	_trees([[THIN, 0.0, -20.0]])
	var hull := _hull(60.0)
	await wait_physics_frames(20)
	assert_eq(_ways.size(), 0, "still open")
	remove_child(_clearing)
	_clearing.unwatch(hull)
	assert_eq(_ways.size(), 1)
	add_child(_clearing)


func test_trees_on_a_hill_the_plain_does_not_know() -> void:
	var hill := StaticBody3D.new()
	var rock := CollisionShape3D.new()
	rock.shape = BoxShape3D.new()
	(rock.shape as BoxShape3D).size = Vector3(200.0, 2.0, 200.0)
	hill.add_child(rock)
	hill.position = Vector3.UP * (RADIUS + 119.0)  # a massif's fine relief: its top is 120 m over the planet's data
	_planet.add_child(hill)
	autofree(hill)
	var trees := _trees([[THIN, 0.0, -20.0], [THIN, 12.0, -30.0]], 120.0)
	_hull(60.0, 124.5)
	await wait_physics_frames(45)
	assert_eq(_left(trees), [4, 0], "broken 4 m over the hill it stands on")


func test_the_others_fell_the_same_from_its_text(number: int = use_parameters([1, 2, 3, 4])) -> void:
	seed(number)  # its edge is drawn by lot
	var list: Array = []
	for i in 400:
		list.append([0.08 + 0.02 * (i % 5), sin(i * 12.9898) * 12.0, -15.0 - i * 0.3])
	var here := _trees(list)
	_hull(120.0)
	await wait_physics_frames(150)
	var felled := _left(here)
	assert_between(felled.count(1), 20, 399, "a part of them only")
	assert_between(_ways.size(), 1, 3)  # one ends where no tree stands for a while
	var texts := _ways.map(func(way: Dictionary) -> String: return JSON.stringify(SCARS.to_data(way)))
	assert_lt("".join(texts).length(), 1500, "a way is told in little")
	SCARS.clear()
	var there := _trees(list)
	assert_eq(_left(there).count(1), 0)
	var told: Array[Dictionary] = []
	told.assign(texts.map(func(text: String) -> Dictionary: return SCARS.measured(SCARS.from_data(JSON.parse_string(text)))))
	ROCKS.set_felled(there, ROCKS.felled(there.get_meta(&"feet"), there.position, told))
	assert_eq(_left(there), felled)
