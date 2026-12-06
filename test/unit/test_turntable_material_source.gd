extends GutTest
## A model exported with no material of its own (addons/dyingstar/turntable/material_source.gd): the TurnTable says
## so and names the scenes that lay materials on it (the vehicle lift's beacon.tscn draws beacon_p01_lod0.mesh,
## saved beside Beacon.glb, with its own materials).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_material_source.gd -gexit

const Source := preload("res://addons/dyingstar/turntable/material_source.gd")

const MODEL := "res://assets/lift/beacon/Beacon.glb"
const MESH := "res://assets/lift/beacon/beacon_p01_lod0.mesh"


func test_what_the_gltf_lists() -> void:
	assert_false(Source.lists_materials('{"asset": {"version": "2.0"}, "meshes": []}'), "no materials key")
	assert_false(Source.lists_materials('{"materials": []}'), "an empty list")
	assert_true(Source.lists_materials('{"materials": [{"name": "mat_metal_iron_001"}]}'))
	assert_true(Source.lists_materials("not json"), "a file not understood is said nothing of")
	assert_true(Source.lists_materials(""))


func test_the_json_of_a_glb() -> void:
	var json := '{"materials":[]}'
	var bytes := PackedByteArray()
	bytes.append_array("glTF".to_ascii_buffer())
	bytes.resize(20)
	bytes.encode_u32(4, 2)
	bytes.encode_u32(12, json.length())
	for index in 4:
		bytes[16 + index] = "JSON".unicode_at(index)
	bytes.append_array(json.to_utf8_buffer())
	assert_eq(Source.glb_json(bytes), json)
	assert_eq(Source.glb_json("not a glb at all, too".to_utf8_buffer()), "")
	assert_eq(Source.glb_json(PackedByteArray()), "")


func test_the_files_of_the_project() -> void:
	assert_true(Source.has_no_material(
			"res://assets/_universe/structures/industrial/vehicle_lift/common/beacon/Beacon.glb"),
			"the vehicle lift's beacon is dressed by its scene")
	assert_false(Source.has_no_material("res://assets/_universe/props/containers/box.glb"), "the crate has its own")
	assert_false(Source.has_no_material("res://scenes/_universe/structures/industrial/vehicle_lift/common/beacon/"
			+ "beacon.tscn"), "a scene is not a model")
	assert_false(Source.has_no_material(
			"res://assets/_universe/structures/industrial/vehicle_lift/platform/Platform_Colliders.glb"),
			"collision volumes are never drawn: no warning")


func test_collision_models_by_name() -> void:
	for name in ["Platform_Colliders.glb", "Base_Collider.glb", "RailHead_Colilder.glb", "Platform_AreaDetection.glb",
			"wall-colonly.glb", "col_bed.glb", "bed_convcol.glb"]:
		assert_true(Source.is_collision_model("res://x/" + name), name)
	for name in ["Platform.glb", "column.glb", "Collider_room.glb", "colour_swatch.glb"]:
		assert_false(Source.is_collision_model("res://x/" + name), name)


func test_the_scenes_that_dress_it() -> void:
	var texts := {
		"res://scenes/lift/beacon.tscn": '[ext_resource type="ArrayMesh" path="%s" id="1"]\n' % MESH
				+ 'surface_material_override/0 = ExtResource("2")',
		"res://scenes/lift/whole_lift.tscn": '[ext_resource type="PackedScene" path="%s" id="1"]\n' % MODEL
				+ "material_override = ExtResource(\"3\")",
		"res://scenes/lift/plain.tscn": '[ext_resource type="PackedScene" path="%s" id="1"]' % MODEL,
		"res://scenes/other.tscn": 'surface_material_override/0 = ExtResource("2")',
		"res://scenes/lift/longer_name.tscn": '[ext_resource path="%s2" id="1"]\nmaterial_override = x' % MODEL,
	}
	assert_eq(Source.scenes_dressing(MODEL, [MESH], texts),
			PackedStringArray(["res://scenes/lift/beacon.tscn", "res://scenes/lift/whole_lift.tscn"]),
			"by the model or a mesh of its folder, with a material set; a scene that only places it does not count")
