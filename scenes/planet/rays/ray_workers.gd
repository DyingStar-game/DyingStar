extends RefCounted
## Knows when the workers are through with all they were given before, which the engine does not say of what it compiles. They take tasks in
## the order these came: one that answers here is done with what it took earlier, and once all have answered so is everything.

var _answered: Dictionary = {}  # by which worker
var _lock := Mutex.new()
var _call := -1


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _call != -1:
		PerfTasks.wait_group(_call, "rays")


## To be asked every frame until it is so.
func are_through() -> bool:
	if _call != -1:
		if not WorkerThreadPool.is_group_task_completed(_call):
			return false
		PerfTasks.wait_group(_call, "rays")
		_call = -1
	if _answered.size() >= count():
		return true
	_call = PerfTasks.add_group_task("rays:workers", _answer, count(), -1, true)
	return false


static func count() -> int:
	var most := int(ProjectSettings.get_setting_with_override("threading/worker_pool/max_threads"))
	return most if most > 0 else OS.get_processor_count()


func _answer(_index: int) -> void:
	_lock.lock()
	_answered[OS.get_thread_caller_id()] = true
	_lock.unlock()
	OS.delay_usec(100)  # the next one is for another worker
