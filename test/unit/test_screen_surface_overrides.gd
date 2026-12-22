extends GutTest
## A Gui3D that shows its viewport through its own material_override drops its quad's surface override
## materials: the screen scenes give the quad an empty local-to-scene one, held by that quad alone on a
## mesh every copy of the scene shares, and Godot frees such a material before the quad's render
## instance, which then reads it: 4 "Parameter "material" is null" errors per screen freed (a mine
## leaving the client's range, the world at quit).

const SCREENS: Array[String] = [
	# The vehicle lift's kiosks, through the scenes that hold them (kiosk.tscn loaded first meets a load cycle).
	"res://scenes/_universe/structures/industrial/vehicle_lift/landings/lower_landing/lower_landing.tscn",
	"res://scenes/_universe/structures/industrial/vehicle_lift/landings/upper_landing/upper_landing.tscn",
	"res://scenes/_universe/structures/industrial/vehicle_lift/platform/platform.tscn",
	# The truck elevator's screens (a mine's lift).
	"res://scenes/_universe/structures/industrial/truck_elevator/lower_landing.tscn",
	"res://scenes/_universe/structures/industrial/truck_elevator/upper_landing.tscn",
	"res://scenes/_universe/structures/industrial/truck_elevator/level_landing.tscn",
	"res://scenes/_universe/structures/industrial/truck_elevator/platform.tscn",
]
const GUI_SCENE := "res://scenes/interactables/gui_3d.tscn"


func _is_gui(n: Node) -> bool:
	return "node_quad" in n and "node_viewport" in n  # a Gui3D (its script is not loaded alone: a cycle)


func test_each_screen_quad_keeps_no_surface_override() -> void:
	for path: String in SCREENS:
		var scene: Node3D = autofree((load(path) as PackedScene).instantiate())
		var guis: Array = scene.find_children("*", "", true, false).filter(_is_gui)
		assert_gt(guis.size(), 0, "%s has a Gui3D" % path.get_file())
		for gui: Node in guis:
			var quad: MeshInstance3D = gui.get("node_quad")
			assert_not_null(quad, "%s: its Gui3D has a quad" % path.get_file())
			if quad == null:
				continue
			assert_eq(quad.get_surface_override_material_count(), 1, "%s: one surface" % path.get_file())
			assert_not_null(quad.get_surface_override_material(0),
					"%s: the scene still gives its quad a surface override (else this test proves nothing)" % path.get_file())
		add_child(scene)
		for gui: Node in guis:
			var quad: MeshInstance3D = gui.get("node_quad")
			if quad == null:
				continue
			assert_not_null(quad.material_override, "%s: the screen shows its viewport" % path.get_file())
			assert_null(quad.get_surface_override_material(0), "%s: its surface override is dropped" % path.get_file())


func test_a_quad_with_its_own_material_override_is_left_alone() -> void:
	var gui: Node3D = autofree((load(GUI_SCENE) as PackedScene).instantiate())
	var quad := MeshInstance3D.new()
	quad.mesh = QuadMesh.new()
	var mine := StandardMaterial3D.new()
	var surface := StandardMaterial3D.new()
	quad.material_override = mine
	quad.set_surface_override_material(0, surface)
	gui.add_child(quad)
	gui.set("node_quad", quad)
	gui.set("node_viewport", SubViewport.new())
	gui.add_child(gui.get("node_viewport"))
	add_child(gui)
	assert_true(quad.material_override == mine, "a scene that sets its own material keeps it")
	assert_true(quad.get_surface_override_material(0) == surface, "and its surface overrides")
