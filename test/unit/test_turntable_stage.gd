extends GutTest
## The Asset TurnTable's stage (addons/dyingstar/turntable/turntable_stage.gd) turns the asset under a light
## that stays. A reflection probe in the asset turns with it: drawn once, it was drawn again at every step
## and lit nothing meanwhile, so the asset blinked. On the stage every probe of the copy is drawn every frame.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_stage.gd -gexit

const Stage := preload("res://addons/dyingstar/turntable/turntable_stage.gd")
const LibraryStage := preload("res://addons/dyingstar/asset_library/asset_stage.gd")


func test_the_probes_of_an_asset_are_drawn_every_frame() -> void:
	var stage: SubViewport = add_child_autofree(Stage.new())
	var asset := Node3D.new()
	var probe := ReflectionProbe.new()
	var deep := ReflectionProbe.new()
	var room := Node3D.new()
	asset.add_child(probe)
	asset.add_child(room)
	room.add_child(deep)
	assert_eq(probe.update_mode, ReflectionProbe.UPDATE_ONCE, "a probe is drawn once as it comes")
	stage.show_node(asset)
	assert_eq(probe.update_mode, ReflectionProbe.UPDATE_ALWAYS, "the asset's probe follows the table")
	assert_eq(deep.update_mode, ReflectionProbe.UPDATE_ALWAYS, "a probe deeper in the asset too")


func test_an_asset_that_is_a_probe_is_drawn_every_frame() -> void:
	var stage: SubViewport = add_child_autofree(Stage.new())
	var probe := ReflectionProbe.new()
	stage.show_node(probe)
	assert_eq(probe.update_mode, ReflectionProbe.UPDATE_ALWAYS, "the root of the asset counts")


## An asset is judged through the game's lens (ADR 0032), not the long one of the library's thumbnails.
func test_the_turntable_looks_through_the_game_s_field_of_view() -> void:
	var stage: SubViewport = add_child_autofree(Stage.new())
	assert_eq(stage.camera().fov, SettingsManager.DEFAULT_FOV, "the reference field of view")
	var library: SubViewport = add_child_autofree(LibraryStage.new())
	assert_eq((library.get_child(1) as Camera3D).fov, LibraryStage.FIELD_OF_VIEW, "a thumbnail keeps its long lens")
	var asset := MeshInstance3D.new()
	asset.mesh = BoxMesh.new()
	stage.show_node(asset)
	var near: float = stage.view_distance()
	stage.set_field_of_view(LibraryStage.FIELD_OF_VIEW)
	assert_gt(stage.view_distance(), near, "a longer lens stands further back to frame the same asset")
	assert_string_contains(FileAccess.get_file_as_string("res://addons/dyingstar/turntable/turntable.gd"),
			"FOV %d° vertical", "its hint says which lens it looks through")
