extends GutTest
## The scene behind the splash is loaded on a thread of its own, never by the worker pool: its scripts' preloads
## went to a second worker, the two held each other, and no start with 2 CPUs left the splash (2026-12-16).

const ORCHESTRATOR := "res://scenes/globals/game_orchestrator.gd"
const SCENE := "res://ui/loading.tscn"


func _code() -> String:
	var code := ""
	for line: String in FileAccess.get_file_as_string(ORCHESTRATOR).split("\n"):
		code += line.get_slice("#", 0) + "\n"
	return code


func test_no_threaded_request_behind_the_splash() -> void:
	assert_false("load_threaded_request" in _code(), "the pool loads no scene here")


func test_a_scene_loads_on_a_plain_thread() -> void:
	var loader := Thread.new()
	assert_eq(loader.start(GameOrchestrator._load_resource.bind(SCENE)), OK)
	while loader.is_alive():
		await get_tree().process_frame
	assert_not_null(loader.wait_to_finish() as PackedScene)


## The game closed while the scene still loads: the thread is joined, not left running behind a freed tree.
func test_closing_the_game_joins_the_loader() -> void:
	var orchestrator: Node = load(ORCHESTRATOR).new()
	orchestrator._scene_loader = PerfTasks.start_thread("test:load", func() -> void: OS.delay_msec(50))
	orchestrator._exit_tree()
	assert_false(orchestrator._scene_loader.is_started(), "joined")
	orchestrator.free()
