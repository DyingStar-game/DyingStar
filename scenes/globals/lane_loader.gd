extends RefCounted
## ResourceLoader.load_threaded_request for resources that hold meshes, asked for by the dozen: the planets' chunks
## read from the disk cache. Same calls: request, then status each frame, then take (or leave).
##
## With few processor threads the files are read by threads of our own (LANES), never by a pool worker. A mesh that
## gets its material waits there until its shader is compiled, and that compilation runs on the pool: with 4 CPUs,
## four chunks read at once held the 4 workers, the shader never came and the game froze for good as the player
## entered the world (5 entries out of 12, 2026-12-22), or ran at 2 images a second for half a minute with 3 of the 4
## held. Reading fewer of them at a time only made it rarer, as any other shader not met yet did it again, or slow, a
## read starting once a frame.
## From POOL_MIN_THREADS up there are workers left over, and the pool reads as before.

## Reading threads, when it is not the pool. Two: one waiting for a shader leaves the other to go on.
const LANES := 2
## Processor threads from which the reads are ResourceLoader's own (its pool tasks).
const POOL_MIN_THREADS := 8

static var _mutex: Mutex = Mutex.new()
## The files asked for and not started yet, first come first served: [path, cache mode].
static var _queue: Array = []
## path -> its ResourceLoader.ThreadLoadStatus.
static var _status: Dictionary = {}
## path -> the resource read, until it is taken.
static var _read: Dictionary = {}
## Paths nobody wants any more while a lane reads them.
static var _left: Dictionary = {}
## Lanes at work: a lane ends when the queue is empty, the next request starts another.
static var _lanes: int = 0
## Given to every lane: true when the game quits (PerfTasks.stop_lasting_threads).
static var _stop: Array = [false]
## Processor threads the choice is made on (the tests set it).
static var processors: int = OS.get_processor_count()


static func _own() -> bool:
	return processors < POOL_MIN_THREADS


## Main thread: ask for [param path]. Every request is ended by [method take] or [method leave].
static func request(path: String, cache_mode := ResourceLoader.CACHE_MODE_REUSE) -> Error:
	if not _own():
		return ResourceLoader.load_threaded_request(path, "", false, cache_mode)
	if not ResourceLoader.exists(path):
		return ERR_FILE_NOT_FOUND
	_mutex.lock()
	_left.erase(path)
	if not _status.has(path):
		_status[path] = ResourceLoader.THREAD_LOAD_IN_PROGRESS
		_queue.append([path, cache_mode])
	var start: bool = _lanes < LANES and not _queue.is_empty()
	if start:
		_lanes += 1
	_mutex.unlock()
	if start and PerfTasks.start_lasting_thread("lane_loader", _run_lane, _stop) == null:
		_mutex.lock()
		_lanes -= 1
		var alone: bool = _lanes == 0
		if alone:
			_queue.clear()
			_status.erase(path)
		_mutex.unlock()
		return ERR_CANT_CREATE if alone else OK
	return OK


static func status(path: String) -> ResourceLoader.ThreadLoadStatus:
	if not _own():
		return ResourceLoader.load_threaded_get_status(path)
	_mutex.lock()
	var out: ResourceLoader.ThreadLoadStatus = _status.get(path, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE)
	_mutex.unlock()
	return out


## Main thread: what was read at [param path], once its status says loaded (or failed: null). Never waits.
static func take(path: String) -> Resource:
	if not _own():
		return ResourceLoader.load_threaded_get(path)
	_mutex.lock()
	var out: Resource = _read.get(path)
	if _status.get(path) != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		_status.erase(path)
		_read.erase(path)
	_mutex.unlock()
	return out


## Main thread: [param path] is no longer wanted, read or not.
static func leave(path: String) -> void:
	if not _own():
		PerfTasks.leave_load(path)
		return
	_mutex.lock()
	if _status.get(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		var waiting: int = _queue.size()
		_queue = _queue.filter(func(entry: Array) -> bool: return entry[0] != path)
		if _queue.size() == waiting:
			_left[path] = true  # a lane has it: dropped when it is read
		else:
			_status.erase(path)
	else:
		_status.erase(path)
		_read.erase(path)
	_mutex.unlock()


## A lane's work: the queue, one file after the other, until it is empty.
static func _run_lane() -> void:
	while true:
		_mutex.lock()
		if _queue.is_empty() or _stop[0]:
			_lanes -= 1
			_mutex.unlock()
			return
		var entry: Array = _queue.pop_front()
		_mutex.unlock()
		var path: String = entry[0]
		var res: Resource = ResourceLoader.load(path, "", entry[1])
		_mutex.lock()
		if _left.erase(path):
			_status.erase(path)
		else:
			_read[path] = res
			_status[path] = ResourceLoader.THREAD_LOAD_LOADED if res != null else ResourceLoader.THREAD_LOAD_FAILED
		_mutex.unlock()
