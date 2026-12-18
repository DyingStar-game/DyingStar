extends GutTest
## The level designers' plans in and out of the game: the CSG scene export (LdExport), read back as text
## (LdImport), the capture's file names, and where a duplicated plan goes (LdActions).

var _made: Array[Node] = []


func after_each() -> void:
	for node in _made:
		if is_instance_valid(node):
			node.free()
	_made.clear()


func _volume(fields: Dictionary, at: Vector3, yaw_deg: float = 0.0) -> LdVolume:
	var v := LdVolume.new()
	for key in fields:
		v.set(key, fields[key])
	v.position = at
	v.rotation = Vector3(0.0, deg_to_rad(yaw_deg), 0.0)
	_made.append(v)
	return v


func test_an_exported_plan_comes_back_exactly() -> void:
	var room := _volume({"shape": LdShapes.ROOM, "size": Vector3(6, 3, 5), "wall": 0.4, "ceiling": true, "tint": 2,
			"label": "Hall"}, Vector3(1, 1.5, 2), 90.0)
	var door := _volume({"shape": LdShapes.BOX, "size": Vector3(0.9, 2.1, 0.8), "cut": true}, Vector3(1, 1.05, -0.5))
	var lamp := _volume({"kind": LdItems.LAMP, "size": Vector3(0.3, 0.3, 0.3),
			"item": {"range": 9.0, "energy": 3.0, "colour": "#ffd2a1", "circuit": "C2"}}, Vector3(1, 2.7, 2))
	var text: String = LdExport.tscn_text("Hangar Nord", 2, [room, door, lamp])
	assert_true(text.begins_with("[gd_scene"), "a Godot scene")
	assert_string_contains(text, 'type="CSGCombiner3D"')
	assert_string_contains(text, "operation = 2", "the percement is a subtraction")
	assert_string_contains(text, 'type="OmniLight3D"')
	assert_lt(text.find('name="Hall"'), text.find('name="Cut"'), "the solids first, then the percements")
	var back: Dictionary = LdImport.parse(text)
	assert_eq(back["label"], "Hangar Nord")
	var items: Array = back["items"]
	assert_eq(items.size(), 3, "one item per volume or object, never one per part")
	var by_label: Dictionary = {}
	for item: Dictionary in items:
		var label: String = str(item["fields"].get("label", ""))
		by_label[label if label != "" else str(item["fields"].get("kind", ""))] = item
	var hall: Dictionary = by_label["Hall"]
	assert_eq(hall["fields"]["shape"], LdShapes.ROOM)
	assert_almost_eq(float(hall["fields"]["wall"]), 0.4, 0.001)
	assert_true(hall["fields"]["ceiling"])
	assert_almost_eq(float((LdRules._vec(hall["fields"]["rot_deg"]) as Vector3).y), 90.0, 0.01, "its turn comes back whole")
	assert_almost_eq((hall["pos"] as Vector3).distance_to(Vector3(1, 1.5, 2)), 0.0, 0.001, "where it stood")
	assert_eq(str(by_label[LdItems.LAMP]["fields"]["item"]["circuit"]), "C2", "a lamp keeps its circuit")
	assert_eq(LdRules.volume_fields(hall["fields"])["shape"], LdShapes.ROOM, "and the server takes it as it is")


## A ramp's node stands on its volume's side in the scene (LdExport.wedge_node): read back, the volume is
## where it stood — it came back half its width aside (Mapper, 2026-12-02).
func test_a_ramp_comes_back_where_it_stood() -> void:
	var ramp := _volume({"shape": LdShapes.RAMP, "size": Vector3(3.5, 1, 5)}, Vector3(24.5, 0.5, 17.5), -180.0)
	var rail := _volume({"shape": LdShapes.RAMP, "size": Vector3(0.5, 1, 4.5)}, Vector3(21, 0.5, 18.25), 90.0)
	var items: Array = LdImport.parse(LdExport.tscn_text("Garage", 1, [ramp, rail]))["items"]
	assert_eq(items.size(), 2)
	assert_almost_eq((items[0]["pos"] as Vector3).distance_to(ramp.position), 0.0, 0.001, "the ramp, turned half a turn")
	assert_almost_eq((items[1]["pos"] as Vector3).distance_to(rail.position), 0.0, 0.001, "its rail, a quarter")
	assert_eq(items[0]["fields"]["shape"], LdShapes.RAMP)


## In the editor a bare Marker3D shows nothing: a marker comes with its stake, flag and name, a switch with
## the project's wall switch on its circuit — and the scene still loads, and still reads back one item each.
func test_markers_and_switches_are_seen_in_the_editor() -> void:
	var danger := _volume({"kind": LdItems.MARKER, "size": LdItems.SIZES[LdItems.MARKER], "item": {"marker": "danger"}},
			Vector3(1, 1, 1))
	var human := _volume({"kind": LdItems.MARKER, "size": LdItems.SIZES[LdItems.MARKER], "item": {"marker": "human"}},
			Vector3(3, 1, 1))
	var switch := _volume({"kind": LdItems.SWITCH, "size": LdItems.SIZES[LdItems.SWITCH], "item": {"circuit": "C2"}},
			Vector3(2, 1.5, 0))
	var text: String = LdExport.tscn_text("Garage", 1, [danger, human, switch])
	assert_string_contains(text, 'name="Pole" type="MeshInstance3D" parent="Markers/Danger"')
	assert_string_contains(text, 'name="Flag" type="MeshInstance3D" parent="Markers/Danger"')
	assert_string_contains(text, 'text = "Danger"')
	assert_string_contains(text, 'name="Body" type="MeshInstance3D" parent="Markers/Human"')
	assert_string_contains(text, 'circuit = "C2"')
	assert_true(ResourceLoader.exists(LdExport.SWITCH_SCENE), "the project's wall switch")
	assert_eq(LdImport.parse(text)["items"].size(), 3, "what a marker shows is not read back as volumes")
	var path := "user://test_ld_export_seen.tscn"
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()
	var packed := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	assert_not_null(packed, "the scene loads in Godot")
	if packed == null:
		return
	var scene: Node = packed.instantiate()
	_made.append(scene)
	var flag := scene.get_node_or_null("Markers/Danger/Flag") as MeshInstance3D
	assert_not_null(flag)
	if flag != null:
		assert_true(flag.mesh is BoxMesh, "the flag")
		assert_true(flag.get_surface_override_material(0) is StandardMaterial3D, "in the marker's colour")
	assert_true(scene.get_node_or_null("Markers/Danger/Tag") is Label3D, "its name over it")
	var plate := scene.get_node_or_null("Markers/SwitchC2/WallSwitch")
	assert_not_null(plate, "the wall switch")
	if plate != null:
		assert_eq(str(plate.get("circuit")), "C2")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_a_scene_made_in_the_editor_becomes_volumes_on_the_floor() -> void:
	var text := """[gd_scene format=3]

[node name="Bloc" type="Node3D"]

[node name="CSG" type="CSGCombiner3D" parent="."]
transform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, 10, 5, 0)

[node name="Wall" type="CSGBox3D" parent="CSG"]
size = Vector3(4, 3, 0.5)

[node name="Hole" type="CSGBox3D" parent="CSG"]
operation = 2
size = Vector3(1, 2, 1)

[node name="Post" type="CSGCylinder3D" parent="CSG"]
transform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, 3, 0, 0)
radius = 0.25

[node name="Logic" type="Node" parent="."]
script = ExtResource("1_evil")
"""
	var back: Dictionary = LdImport.parse(text)
	assert_eq(back["label"], "Bloc")
	var items: Array = back["items"]
	assert_eq(items.size(), 3, "two boxes and a cylinder; the scripted node brings nothing")
	assert_eq(items[0]["fields"]["size"], Vector3(4, 3, 0.5))
	assert_true(items[1]["fields"]["cut"], "a subtraction is a percement")
	assert_eq(items[2]["fields"]["size"], Vector3(0.5, 2.0, 0.5), "a cylinder: its diameter, Godot's default height")
	var lowest: float = INF
	for item: Dictionary in items:
		lowest = minf(lowest, (item["pos"] as Vector3).y - (item["fields"]["size"] as Vector3).y * 0.5)
	assert_almost_eq(lowest, 0.0, 0.001, "lifted or lowered onto the floor")


## A scene writes a basis row by row: a wall turned a quarter to the left in the editor (yaw +90) must not
## come in turned to the right.
func test_a_wall_turned_in_the_editor_keeps_its_turn() -> void:
	var text := """[gd_scene format=3]

[node name="Bloc" type="Node3D"]

[node name="Wall" type="CSGBox3D" parent="."]
transform = Transform3D(0, 0, 1, 0, 1, 0, -1, 0, 0, 5, 1.5, 0)
size = Vector3(4, 3, 0.5)
"""
	var items: Array = LdImport.parse(text)["items"]
	assert_eq(items.size(), 1)
	assert_almost_eq(float(items[0]["fields"]["rot_deg"]["y"]), 90.0, 0.01)
	assert_almost_eq(Basis(Vector3.UP, PI * 0.5).x.distance_to(Vector3(0, 0, -1)), 0.0, 0.0001, "what +90 is")


func test_a_quoted_record_is_read_by_hand_never_as_an_object() -> void:
	assert_eq(LdImport._json('"{\\"shape\\": \\"box\\"}"'), {"shape": "box"})
	assert_eq(LdImport._json('Object(Node,"script":null)'), {}, "anything but a quoted JSON string is ignored")


func test_file_names_and_a_duplicate_s_place() -> void:
	assert_eq(LdExport.file_stem("Hangar Nord / étage 2"), "hangar_nord_etage_2")
	assert_eq(LdExport.file_stem("???"), "plan")
	assert_eq(LdActions.duplicate_offset({"x0": -3.0, "z0": 0.0, "x1": 7.5, "z1": 4.0}), Vector3(15, 0, 0),
			"beside it: its width plus 4 m, to the metre")
	assert_eq(LdActions.duplicate_offset({}), Vector3(14, 0, 0), "an empty plan: a default width")
