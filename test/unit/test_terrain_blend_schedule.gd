extends GutTest
## TerrainBlend measures through ONE schedule (no Timer per object), and never measures an object held
## off the ground: a depot's crates on their shelves were 218 live Timers and 10-28 ms frames
## (2026-11-29 preprod log).

const SHELF := "res://scenes/_universe/props/furniture/metal_shelf.tscn"


func _scheduled(tb: TerrainBlend) -> bool:
	return TerrainBlend._schedule.any(func(e: Array) -> bool: return e[2] == tb)


func _prop_with_blend(parent: Node) -> TerrainBlend:
	var prop := Node3D.new()
	var tb := TerrainBlend.new()
	prop.add_child(tb)
	parent.add_child(prop)
	return tb


func test_a_prop_on_the_ground_is_scheduled_without_a_timer() -> void:
	var ground := Node3D.new()
	add_child_autofree(ground)
	var tb := _prop_with_blend(ground)
	assert_true(_scheduled(tb), "its first measure is due")
	assert_eq(tb.find_children("*", "Timer", true, false).size(), 0, "no Timer of its own")


func test_a_crate_on_a_shelf_is_not_measured() -> void:
	var shelf: Node = (load(SHELF) as PackedScene).instantiate()
	add_child_autofree(shelf)
	var tb := _prop_with_blend(shelf)
	assert_true(tb._held_off_ground())
	assert_false(_scheduled(tb), "stored: nothing to measure")


func test_a_reparent_starts_a_new_chain() -> void:
	var ground := Node3D.new()
	add_child_autofree(ground)
	var tb := _prop_with_blend(ground)
	var chain := tb._measure_chain
	var prop := tb.get_parent()
	ground.remove_child(prop)
	ground.add_child(prop)
	assert_eq(tb._measure_chain, chain + 1, "the old chain's entry is stale and skipped")
