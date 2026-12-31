extends RefCounted
## CLIENT: gives back to the system, once, the memory that loading the world took and freed: the C allocator keeps it, spread over a
## heap for each thread. Measured 2026-12-27: 4.7 GB held, 0.8 GB given back in 83 ms on a worker, no frame above 8 ms. Linux only
## (HeapTrim.cs), nothing elsewhere. The server has its own (server/heap_trimmer.gd). Used by path (no class_name).

const NATIVE_SCRIPT := "res://tools/native/HeapTrim.cs"
## After our player is there (s): the village and its crowd are loaded by then.
const AFTER_S := 25.0


static func give_back(tree: SceneTree) -> void:
	if not OS.has_feature("linux"):
		return
	await tree.create_timer(AFTER_S).timeout
	var script: Script = NativeScript.load_usable(NATIVE_SCRIPT, ["Trim"])
	if script == null:
		return
	var native: Object = script.new()
	var task := PerfTasks.add_task("client:heap_trim", func() -> void:
		print("[Mem] what loading left was given back in %d ms" % (int(native.call("Trim")) / 1000)), false, "HeapTrim")
	while not WorkerThreadPool.is_task_completed(task):
		await tree.process_frame
	PerfTasks.wait(task, "client:heap_trim")
