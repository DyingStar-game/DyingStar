extends GutTest
## The person the Asset TurnTable stands beside an asset for its scale (addons/dyingstar/turntable/
## scale_figure.gd): brought to 1.80 m, feet on the floor, beside the asset's box and not in it; and the guide
## "Human" of turntable_gizmos.gd, off until asked for.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_scale_figure.gd -gexit

const ScaleFigure := preload("res://addons/dyingstar/turntable/scale_figure.gd")
const Gizmos := preload("res://addons/dyingstar/turntable/turntable_gizmos.gd")


func test_a_figure_stands_on_the_floor_beside_the_box() -> void:
	var asset := AABB(Vector3(-2.0, 0.0, -1.0), Vector3(4.0, 6.0, 2.0))
	var figure := AABB(Vector3(-0.3, 0.1, -0.2), Vector3(0.6, 1.8, 0.4))
	var at := ScaleFigure.placement(asset, figure, 0.0)
	var standing := AABB(figure.position + at, figure.size)
	assert_almost_eq(standing.position.y, 0.0, 0.0001, "feet on the floor")
	assert_gt(standing.position.x, asset.end.x, "beside the box, not in it")
	assert_almost_eq(standing.get_center().z, asset.get_center().z, 0.0001, "centred on its depth")


func test_the_box_of_a_model_is_read_from_its_transforms() -> void:
	var root: Node3D = autofree(Node3D.new())
	var body := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(1.0, 2.0, 1.0)
	body.mesh = box
	body.position = Vector3(0.0, 1.0, 0.0)
	root.add_child(body)
	var bounds := ScaleFigure.local_bounds(root)
	assert_almost_eq(bounds.position.y, 0.0, 0.0001)
	assert_almost_eq(bounds.size.y, 2.0, 0.0001, "the mesh's box, moved by its node, before any tree")


func test_the_astronaut_is_brought_to_one_metre_eighty() -> void:
	if not ResourceLoader.exists(ScaleFigure.MODEL):
		pass_test("the astronaut is not imported in this checkout")
		return
	var figure: ScaleFigure = autofree(ScaleFigure.new())
	assert_true(figure.place(AABB(Vector3(-1.0, 0.0, -1.0), Vector3(2.0, 2.0, 2.0)), 0.0), "the model loads")
	var model: Node3D = null
	for child in figure.get_children():
		if not child is Label3D:
			model = child
	var own := ScaleFigure.local_bounds(model)
	assert_almost_eq(own.size.y * model.scale.y, ScaleFigure.HEIGHT, 0.001, "1.80 m tall")


func test_the_human_guide_is_off_until_asked_for() -> void:
	var guides: Gizmos = autofree(Gizmos.new())
	assert_true(Gizmos.HUMAN in Gizmos.ALL, "listed in the Guides menu")
	assert_false(guides.is_shown(Gizmos.HUMAN), "off by default: an asset is first seen alone")
