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


## Down a mine the planet's ground is hundreds of metres overhead: no fringe of surface soil on what lies there,
## and no measure of it (429 blocks, 4-5 ms of every frame for 30 s, prod log 2026-12-22).
func test_down_a_mine_there_is_no_ground_to_meet() -> void:
	var mine := MineSite.new()
	add_child_autofree(mine)
	mine._layout = MineLayout.generate(1234, {}, "")
	mine._dug = MineLayout.dug(mine._layout, {}, {})
	mine._bounds = AABB(Vector3(-2000, -2000, -2000), Vector3(4000, 4000, 4000))
	if not MineSite._live.has(mine):
		MineSite._live.append(mine)
	var tb := _prop_with_blend(mine)
	var prop := tb.get_parent() as Node3D
	prop.position = (mine._layout.levels[0].station as Vector3) + Vector3.UP
	assert_true(tb._down_a_mine(), "on a level's floor")
	prop.position = Vector3(0.0, 1.0, 0.0)
	assert_false(tb._down_a_mine(), "at the collar, in the open air")
	prop.position = Vector3(0.0, 1.0, 300.0)
	assert_false(tb._down_a_mine(), "on the ground beside the shaft")
	MineSite._live.erase(mine)
