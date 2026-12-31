extends GutTest


func test_one_stands_on_a_slab_and_not_on_a_wall_nor_a_roof() -> void:
	var floors := CrowdFloors.new()
	floors.add_box(Transform3D(Basis.IDENTITY, Vector3(10, 0.1, 0)), Vector3(4, 0.6, 4))  # a slab, its top at 0.4
	floors.add_box(Transform3D(Basis.IDENTITY, Vector3(30, 2, 0)), Vector3(4, 4, 4))  # a building, its top at 4
	assert_almost_eq(floors.height_at(Vector3(10, 0, 0)), 0.4, 0.001)
	assert_eq(floors.height_at(Vector3(20, 0, 0)), 0.0, "beside it")
	assert_eq(floors.height_at(Vector3(30, 0, 0)), 0.0, "nobody is put on a roof")
	assert_between(floors.height_at(Vector3(12.0, 0, 0)), 0.01, 0.39, "a stride at the edge")


func test_a_ramp_goes_up_along_its_slope() -> void:
	var floors := CrowdFloors.new()
	floors.add_faces(PackedVector3Array([Vector3(0, 0, -2), Vector3(4, 0.4, -2), Vector3(4, 0.4, 2),
			Vector3(0, 0, -2), Vector3(4, 0.4, 2), Vector3(0, 0, 2)]))
	assert_almost_eq(floors.height_at(Vector3(2, 0, 0)), 0.2, 0.03)
	assert_almost_eq(floors.height_at(Vector3(3, 0, 0.5)), 0.3, 0.03)
