extends GutTest
## ClientPerf's render census ([CPerfR]): what the camera draws, by the scene (and script) it comes from —
## in view or not, its surfaces, MultiMesh instances, shadow casters and shadowed lights.

var _root: Node3D = null
var _cam: Camera3D = null


func before_each() -> void:
	_root = Node3D.new()
	add_child(_root)
	_cam = Camera3D.new()
	_root.add_child(_cam)
	_cam.current = true  # looks down -Z from the origin
	var house := Node3D.new()
	house.name = "House"
	house.scene_file_path = "res://test/house.tscn"
	_root.add_child(house)
	house.add_child(_box("Front", Vector3(0, 0, -20), true))
	house.add_child(_box("Behind", Vector3(0, 0, 20), false))
	var lamp := OmniLight3D.new()
	lamp.shadow_enabled = true
	lamp.omni_range = 5.0
	lamp.position = Vector3(2, 0, -15)
	house.add_child(lamp)
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = MultiMesh.new()
	mmi.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	mmi.multimesh.mesh = BoxMesh.new()
	mmi.multimesh.instance_count = 12
	mmi.position = Vector3(0, 0, -30)
	house.add_child(mmi)


func after_each() -> void:
	_root.queue_free()
	await get_tree().process_frame


func _box(box_name: String, at: Vector3, shadow: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = box_name
	mi.mesh = BoxMesh.new()
	mi.position = at
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _census() -> Dictionary:
	ClientPerf._census_start()
	while not ClientPerf._census_stack.is_empty():
		ClientPerf._census_step()
	return ClientPerf._render


func test_frustum_planes_point_out() -> void:
	await get_tree().process_frame
	var planes := _cam.get_frustum()
	for pl: Plane in planes:
		assert_lt(pl.distance_to(Vector3(0, 0, -20)), 0.0, "a point ahead is inside every plane")


func test_what_is_in_view_counts_by_its_scene() -> void:
	await get_tree().process_frame
	var render := _census()
	assert_true(render.has("house"), str(render.keys()))
	var row: Array = render.get("house", [0, 0, 0, 0, 0])
	assert_eq(int(row[0]), 2, "the box ahead and the MultiMesh, not the box behind")
	assert_eq(int(row[1]), 2, "one surface each")
	assert_eq(int(row[2]), 12, "the MultiMesh's instances")
	assert_eq(int(row[3]), 2, "the box ahead casts, the MultiMesh too (default on); the one behind is off")
	assert_eq(int(row[4]), 1, "the shadowed lamp in view")


func test_past_its_visibility_range_nothing_is_drawn() -> void:
	await get_tree().process_frame
	var front: MeshInstance3D = _root.get_node("House/Front")
	front.visibility_range_end = 5.0
	var row: Array = _census().get("house", [0, 0, 0, 0, 0])
	assert_eq(int(row[0]), 1, "only the MultiMesh left in view")
