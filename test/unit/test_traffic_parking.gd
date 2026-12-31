extends GutTest
## The parked background trucks: where (TrafficParking, TrafficWalls), which look (TrafficLooks), what they are made of
## (BackgroundTruck), and their bodies (ParkedBodies).
##
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_traffic_parking.gd

const VILLAGE := "res://scenes/_universe/structures/urban/villages/ares_village_mining.tscn"

var _layout: TrafficLayout = null
var _places: Array = []
var _routes: CrowdRoutes = null


func before_all() -> void:
	TrafficLayout.read_now(VILLAGE)
	_layout = TrafficLayout.of(VILLAGE)
	_places = CrowdPlaces.of_scene(VILLAGE)
	_routes = CrowdPlaces.routes_of_scene(VILLAGE)


func _parked(village_seed: int) -> Array:
	return TrafficParking.parked(village_seed, _layout, BackgroundTruck.data(), _places, _routes)


func test_nothing_of_it_is_in_the_game_by_default() -> void:
	assert_false(TrafficSwitch.PARKED)


func test_the_light_truck_is_made_from_the_current_model() -> void:
	assert_eq(BackgroundTruck.data().signature, BackgroundTruck.signature_of(load(BackgroundTruck.TRUCK_PATH)),
			"the truck's model changed: run tools/traffic/bake_background_truck.tscn")


func test_the_light_truck_is_the_players_truck() -> void:
	var real: Node = (load(BackgroundTruck.TRUCK_PATH) as PackedScene).instantiate()
	var light: Node = (load(BackgroundTruck.SCENE_PATH) as PackedScene).instantiate()
	var triangles := 0
	var materials: Dictionary = {}
	for node: Node in real.find_children("*", "MeshInstance3D", true, false):
		var piece := node as MeshInstance3D
		if piece.visible and piece.mesh != null and not str(piece.name).begins_with("Col_"):
			for i in piece.mesh.get_surface_count():
				triangles += _triangles(piece.mesh, i)
				materials[piece.get_active_material(i).resource_path] = true
	var mesh := (light.get_node("Body") as MeshInstance3D).mesh
	var mine := 0
	for i in mesh.get_surface_count():
		mine += _triangles(mesh, i)
		assert_true(materials.has(mesh.surface_get_material(i).resource_path), "the game's own material, not a copy")
	assert_eq(mine, triangles)
	assert_eq(mesh.get_surface_count(), materials.size())
	var paint := int(light.get_node("Body").get_meta(&"paint_surface"))
	assert_eq(mesh.surface_get_material(paint).resource_name, "mat_metal_yellow_hauling")
	assert_eq(light.find_children("*", "Label3D", true, false).size(), real.find_children("*", "Label3D", true, false).size())
	add_child(real)
	assert_almost_eq(BackgroundTruck.data().clearance_m, StageOutpost.ground_clearance(real), 0.001)
	real.free()
	light.free()


func _triangles(mesh: Mesh, surface: int) -> int:
	var arrays := mesh.surface_get_arrays(surface)
	var index: Variant = arrays[Mesh.ARRAY_INDEX]
	return ((index as PackedInt32Array).size() if index != null else (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3


func test_a_village_has_its_trucks_apart_from_each_other_and_from_the_walls() -> void:
	var truck := BackgroundTruck.data()
	var back := -(truck.box.end.z - truck.rear_axle_z)
	var front := truck.rear_axle_z - truck.box.position.z
	for village_seed in 60:
		var parked := _parked(village_seed)
		assert_between(parked.size(), TrafficParking.FEWEST, TrafficParking.MOST)
		var rects: Array = []
		for spot: Dictionary in parked:
			assert_true(_layout.walls.is_clear(spot["rear"], spot["way"], back - 0.3, front + 0.3, truck.box.size.x * 0.5 + 0.3, true))
			for road: Dictionary in _layout.roads:
				assert_gt(LayoutRoads.distance_to_line(spot["rear"], road["points"]), float(road["width"]) * 0.5 + 1.0)
			rects.append(_corners(spot, back, front, truck.box.size.x * 0.5 + 0.35))
		for i in rects.size():
			for j in i:
				assert_true(Geometry2D.intersect_polygons(rects[i], rects[j]).is_empty(), "70 cm between two trucks")
		if is_failing():
			return


func _corners(spot: Dictionary, back: float, front: float, half: float) -> PackedVector2Array:
	var way: Vector2 = spot["way"]
	var side := Vector2(-way.y, way.x) * half
	var at: Vector2 = spot["rear"]
	return PackedVector2Array([at + way * back - side, at + way * front - side, at + way * front + side, at + way * back + side])


func test_a_building_drawn_as_a_blockout_is_a_wall_too() -> void:
	# mine_maintenance, west of the garage: a CSG box and no collision shape. A truck was once parked inside.
	assert_false(_layout.walls.is_clear(Vector2(-157.5, -4.2), Vector2(1, 0), -8.0, 8.0, 8.0))


func test_two_villages_do_not_look_the_same_and_one_always_does() -> void:
	assert_eq(_parked(5), _parked(5))
	assert_ne(_parked(5), _parked(6))
	var paints: Dictionary = {}
	for truck in 200:
		paints[TrafficLooks.paint_of(5, truck)] = true
	assert_eq(paints.size(), TrafficLooks.PAINTS.size())
	for entry in TrafficLooks.PAINTS:
		assert_true(entry[0] == "" or ResourceLoader.exists(entry[0]), entry[0])


func test_nobody_of_the_crowd_walks_through_a_parked_truck() -> void:
	var truck := BackgroundTruck.data()
	var rects: Array = []
	# Every bay, not only one village's: the crowd below stands for those of the others.
	for bay: Dictionary in TrafficParking.bays(_layout, truck, _places, _routes):
		var rear: Vector2 = (bay["nose"] as Vector2) - (bay["way"] as Vector2) * (truck.rear_axle_z - truck.box.position.z)
		rects.append(_corners({ "rear": rear, "way": bay["way"] }, -(truck.box.end.z - truck.rear_axle_z), 3.0, truck.box.size.x * 0.5 + 0.2))
	var snapshot := CrowdSnapshot.new()
	snapshot.identity_seed = "traffic"
	snapshot.size = 8000
	snapshot.draw_cap = 8000
	snapshot.day_s = 90000.0
	var in_one := 0
	var seen := 0
	for step in 48:
		var scene := CrowdScene.positions(snapshot, _places, _routes, step * 0.5, [], PackedVector3Array())
		var pos: PackedVector3Array = scene["pos"]
		var hidden: PackedByteArray = scene["hidden"]
		for c in pos.size():
			if hidden[c] != 0:
				continue
			seen += 1
			for rect: PackedVector2Array in rects:
				var at := Vector2(pos[c].x, pos[c].z)
				if rect[0].distance_squared_to(at) < 25.0 and Geometry2D.is_point_in_polygon(at, rect):
					in_one += 1
	gut.p("%d bays, %d sightings of citizens, %d in a truck" % [rects.size(), seen, in_one])
	assert_gt(seen, 10000)
	assert_eq(in_one, 0)


func test_a_truck_stands_on_a_slope_on_its_wheels() -> void:
	var truck := BackgroundTruck.data()
	var slope := func(at: Vector3) -> float: return 0.1 * at.x - 0.05 * at.z
	var way := Vector3(0.6, 0.0, -0.8)
	var frame := truck.stand(Vector3(10, 0, 4), way, slope)
	assert_almost_eq(frame.basis.determinant(), 1.0, 1e-6)
	assert_gt((-frame.basis.z).dot(way), 0.98)
	for z: float in [truck.front_axle_z, truck.rear_axle_z]:
		for x: float in [-truck.half_track_m, truck.half_track_m]:
			var wheel := frame * Vector3(x, -truck.clearance_m, z)
			assert_almost_eq(wheel.y, float(slope.call(wheel)), 0.01)


func test_the_server_has_a_body_for_each_truck_where_it_is_drawn() -> void:
	var bodies := ParkedBodies.new()
	add_child_autofree(bodies)
	bodies.hold(5, VILLAGE, null, _places, _routes)
	for _i in 200:
		if not bodies.bodies().is_empty():
			break
		await get_tree().physics_frame
	var poses := ParkedPoses.of(5, VILLAGE, null, _places, _routes)
	assert_eq(bodies.bodies().size(), poses.size())
	await get_tree().physics_frame
	await get_tree().physics_frame
	var space := bodies.get_world_3d().direct_space_state
	var hit := ReusableRay.new()
	for i in poses.size():
		assert_almost_eq(bodies.bodies()[i].transform.origin, poses[i].origin, Vector3.ONE * 1e-6)
		var cabin := poses[i] * Vector3(0.0, 1.0, -0.7)
		assert_true(hit.cast(space, cabin + Vector3(0, 0, 0) + poses[i].basis.x * 3.0, cabin, Globals.MASK_SOLID, []),
				"a player walking into it is stopped")


func test_a_client_puts_in_one_truck_a_frame_at_most() -> void:
	var parking := VillageParking.new()
	add_child_autofree(parking)
	parking.show_trucks(5, VILLAGE, null, _places, _routes)
	var expected := _parked(5).size()
	var before := 0
	for _i in 600:
		await get_tree().process_frame
		assert_lte(parking.trucks().size() - before, 1)
		before = parking.trucks().size()
		if before == expected:
			break
	assert_eq(before, expected)
	await get_tree().process_frame
	assert_false(parking.is_processing(), "then nothing more to do each frame")


func test_the_villages_ground_fringe_leaves_the_crowd_and_the_trucks_alone() -> void:
	var village := Node3D.new()
	var wall := MeshInstance3D.new()
	village.add_child(wall)
	for kind: GDScript in [VillageCrowd, VillageParking]:
		var holder: Node3D = kind.new()
		holder.add_child(MeshInstance3D.new())
		village.add_child(holder)
	var fringe := TerrainBlend.new()
	village.add_child(fringe)
	fringe._collect_targets()
	assert_eq(fringe._targets, [wall] as Array[GeometryInstance3D])
	village.free()
