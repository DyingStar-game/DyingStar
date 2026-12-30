extends GutTest
## The grain of the plants' fades moves only when the picture is averaged over time.

const Field := preload("res://scenes/planet/nova/foliage/foliage_field.gd")


func test_the_grain_moves_only_under_a_temporal_smoothing() -> void:
	var view := SubViewport.new()
	add_child_autofree(view)
	assert_eq(Field.grain_turn(view), 0, "no smoothing: a grain that moved would crawl")
	view.use_taa = true
	assert_eq(Field.grain_turn(view), Engine.get_process_frames() % 64, "TAA")
	view.use_taa = false
	view.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
	assert_eq(Field.grain_turn(view), Engine.get_process_frames() % 64, "FSR 2")
