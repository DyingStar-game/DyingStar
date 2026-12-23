@tool
extends RefCounted
## One piece of work a chunk's dressing (PlateauBlocks, CanalWalls) has done on a worker, its result asked for when it is
## there and never waited for: a chunk that leaves drops it, and its task is joined later, once it is over.

static var _left: Array[int] = []

var _id := -1
var _out: Array = []


## Runs [param action] on a worker, timed under [param site]. It must read nothing of a node: the node may go meanwhile.
func _init(site: String, action: Callable) -> void:
	_reap()
	var out := _out  # the task holds the result, not this: dropped, it is told at once
	_id = PerfTasks.add_task(site, func() -> void: out.append(action.call()))


func done() -> bool:
	return WorkerThreadPool.is_task_completed(_id) if _id >= 0 else true


## What the action returned, once [method done].
func result() -> Variant:
	if _id >= 0:
		PerfTasks.wait(_id, "chunk_work")
		_id = -1
	return _out[0] if not _out.is_empty() else null


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _id >= 0:
		_left.append(_id)


## Joins the dropped tasks that are over. [param all]: the others too (the terrain is leaving).
static func _reap(all := false) -> void:
	for i in range(_left.size() - 1, -1, -1):
		if all or WorkerThreadPool.is_task_completed(_left[i]):
			PerfTasks.wait(_left[i], "chunk_work")
			_left.remove_at(i)


static func join_all() -> void:
	_reap(true)
