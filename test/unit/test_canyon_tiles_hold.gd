extends GutTest
## CanyonTilesNative keeps a managed reference to every pack canyon set the GDScript may still call but the registry
## does not hold (a tile still streaming, a set built twice by two threads, a registry starting over): a C# script
## instance held by a GDScript variable alone has a weak GC handle, the collector took it during chunk tasks and every
## call then threw "Handle is not initialized" (Nova's game view by a canyon, 2026-12-05).

const Lines := preload("res://scenes/planet/canyon/canyon_lines.gd")

## The two scripts, held for the whole file as the game holds them (CanyonLines' statics, NativeScript.warm): loaded
## again after the first test let it go, CanyonTilesNative came out null once in CI ("Could not create C# script").
var _held_scripts: Array[Resource] = []


func before_all() -> void:
	_held_scripts = [load(Lines.NATIVE_PATH), load(Lines.TILES_PATH)]


func after_all() -> void:
	_held_scripts.clear()


func _new_set() -> RefCounted:
	var script: Script = load(Lines.NATIVE_PATH)
	return script.new() if script != null else null


func _tiles() -> RefCounted:
	var script: Script = load(Lines.TILES_PATH)
	return script.new() if script != null else null


func test_a_set_the_registry_refuses_is_held() -> void:
	var tiles := _tiles()
	var a := _new_set()
	var b := _new_set()
	if tiles == null or a == null or b == null:
		fail_test("no C# assembly")
		return
	tiles.Configure(1024, 250.0, 150.0)
	tiles.Put(42, a)
	assert_eq(int(tiles.HeldCount()), 0, "the registered set needs no hold")
	tiles.Put(42, b)
	assert_eq(int(tiles.HeldCount()), 1, "the second set for the same tile (another thread's) is held")
	assert_true(tiles.Get(42) == a, "the first one stays registered")


func test_a_streaming_tiles_set_and_a_cleared_registry_are_held() -> void:
	var tiles := _tiles()
	var a := _new_set()
	var b := _new_set()
	if tiles == null or a == null or b == null:
		fail_test("no C# assembly")
		return
	tiles.Hold(a)
	assert_eq(int(tiles.HeldCount()), 1, "a set answered with but not registered is held")
	tiles.Hold(a)
	assert_eq(int(tiles.HeldCount()), 1, "once")
	tiles.Put(5, b)
	tiles.Clear()
	assert_eq(int(tiles.Count()), 0, "the registry starts over")
	assert_eq(int(tiles.HeldCount()), 2, "and holds what it held")
	assert_true(b.Near(Vector3.UP, 1.0) is bool, "the held set still answers")
