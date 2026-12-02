class_name PipelineMarker
extends RefCounted
## Tells when the pipelines Godot has queued so far are compiled, without freezing the frames. Godot queues a
## surface's pipelines on worker threads as soon as a render meets it, and a frame that DRAWS the surface
## blocks the main thread until they are done. A high-priority marker task queued after them runs once all of
## those have started (the queue is first in, first out): poll done() meanwhile, the frames go on.
## Used by the menu stage (MenuStage._pipelines_compiled) and the spawn splash (PlayerClient.spawn_steps).

var _site: String
var _task: int = -1
var _done: bool = false


## [param site] names the task for PerfTasks ("spawn", …).
func _init(site: String) -> void:
	_site = site


## Queue the marker behind what the last render met: call after a frame was drawn with the scene in it.
func start() -> void:
	if _task != -1 or _done:
		return
	_task = PerfTasks.add_task(_site + ":pipelines", _mark, true, _site + " pipelines")


## Whether the marker has run: what was queued before it is compiled. False before start().
func done() -> bool:
	if _done:
		return true
	if _task == -1 or not WorkerThreadPool.is_task_completed(_task):
		return false
	release()
	return true


func started() -> bool:
	return _task != -1 or _done


## Wait for the marker and give its task back (a WorkerThreadPool task must be waited for once).
func release() -> void:
	if _task == -1:
		return
	PerfTasks.wait(_task, _site)
	_task = -1
	_done = true


static func _mark() -> void:
	pass
