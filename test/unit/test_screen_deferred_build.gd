extends GutTest
## A machine's screen is built when the camera first comes near it (Gui3D.defer_build), not as its
## building streams in: a village's screens all built at once cost 100+ ms frames (2026-11-29).

const GUI := "res://scenes/interactables/gui_3d.tscn"

var _builds: int = 0


func before_all() -> void:
	# The DataPad first, as the game loads it: a fresh run loading gui_3d.tscn first meets the
	# gui_3d.gd -> ... -> wrist_datapad.tscn -> gui_3d.gd cycle ("referenced non-existent resource"),
	# on develop too.
	load("res://scenes/_universe/props/datapad/wrist_datapad.tscn")


func _gui() -> Node3D:
	var gui := (load(GUI) as PackedScene).instantiate() as Node3D
	add_child_autofree(gui)
	return gui


func _camera(at: Vector3) -> Camera3D:
	var camera := Camera3D.new()
	add_child_autofree(camera)
	camera.global_position = at
	camera.make_current()
	return camera


func _count_build() -> void:
	_builds += 1


func before_each() -> void:
	_builds = 0


func test_with_no_camera_it_is_built_at_once() -> void:
	var gui := _gui()
	if get_viewport().get_camera_3d() != null:
		pending("a camera is current in this test tree")
		return
	gui.defer_build(_count_build)
	assert_eq(_builds, 1)
	assert_true(gui.is_built())


func test_far_from_the_camera_it_waits_then_builds_once_near() -> void:
	var gui := _gui()
	var camera := _camera(Vector3(0.0, 0.0, gui.build_range_m * 4.0))
	gui.defer_build(_count_build)
	assert_eq(_builds, 0, "not built while far")
	assert_false(gui.is_built())
	camera.global_position = Vector3(0.0, 0.0, gui.build_range_m * 0.5)
	gui.set("_build_frame", -1)
	gui._build_if_near()
	assert_eq(_builds, 1, "built once the camera came near")
	assert_true(gui.is_built())
	gui._build_if_near()
	assert_eq(_builds, 1, "and only once")


func test_two_screens_near_are_built_some_frames_apart() -> void:
	var gui := _gui()
	_camera(Vector3(0.0, 0.0, gui.build_range_m * 4.0))
	gui.defer_build(_count_build)
	get_viewport().get_camera_3d().global_position = Vector3(0.0, 0.0, gui.build_range_m * 0.5)
	gui.set_process(false)  # the test asks itself
	gui.set("_build_frame", Engine.get_process_frames())
	gui._build_if_near()
	assert_eq(_builds, 0, "another screen was just built")
	gui.set("_build_frame", Engine.get_process_frames() - int(gui.get_script().get_script_constant_map()["BUILD_GAP_FRAMES"]))
	gui._build_if_near()
	assert_eq(_builds, 1, "its turn")


func test_build_now_does_it_whatever_the_distance() -> void:
	var gui := _gui()
	_camera(Vector3(0.0, 0.0, gui.build_range_m * 4.0))
	gui.defer_build(_count_build)
	gui.build_now()
	assert_eq(_builds, 1)
	assert_true(gui.is_built())


func test_a_waiting_screen_shows_its_stand_in_then_its_own_interface() -> void:
	# A screen as the machines have it: a viewport shown on a quad (gui_3d.tscn alone has neither).
	var gui := (load(GUI) as PackedScene).instantiate() as Node3D
	var viewport := SubViewport.new()
	gui.add_child(viewport)
	var quad := MeshInstance3D.new()
	quad.mesh = QuadMesh.new()
	gui.add_child(quad)
	gui.set("node_viewport", viewport)
	gui.set("node_quad", quad)
	add_child_autofree(gui)
	_camera(Vector3(0.0, 0.0, gui.build_range_m * 4.0))
	var stand_in := ImageTexture.create_from_image(Image.create(4, 4, false, Image.FORMAT_RGB8))
	gui.defer_build(_count_build, stand_in)
	var screen := gui.get("_screen_material") as StandardMaterial3D
	assert_not_null(screen, "the screen's own material")
	assert_eq(screen.albedo_texture, stand_in, "its screen saver meanwhile")
	gui.build_now()
	assert_eq(screen.albedo_texture, (gui.get("node_viewport") as SubViewport).get_texture(), "its interface after")
