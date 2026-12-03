extends GutTest
## The Asset TurnTable's stage (addons/dyingstar/turntable/turntable_stage.gd) turns the asset under a light
## that stays. A reflection probe in the asset turns with it: drawn once, it was drawn again at every step
## and lit nothing meanwhile, so the asset blinked. On the stage every probe of the copy is drawn every frame.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_stage.gd -gexit

const Stage := preload("res://addons/dyingstar/turntable/turntable_stage.gd")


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
