@tool
class_name PerfTasks
extends RefCounted
## WorkerThreadPool, with each task's time put to its name: what keeps the cores busy behind the frame.
##
## A client at the village burnt 6.5-7.8 cores for minutes (2026-11-27, `cpu=` on [CPerf+]) and nothing in
## the log said which tasks: the main thread was starved and every figure it printed was inflated by it.
## Every game call site goes through here with a short site name ("nova:scatter_chunk", "terrain:mesh").
## When ClientPerf is off (`on` false) this is WorkerThreadPool itself, one boolean test more.
##
## The figure is the WALL time the task held a worker thread (thread-seconds), not CPU time: GDScript has
## no per-thread CPU clock. With no more workers than cores the two agree; [CPerfT] gives the CPU side.
## A task still running when a window closes counts the part of the window it ran in, so a 20 s Nova chunk
## shows in every window it spans rather than in the one it ends in.
##
## Waiting goes through here too (wait, wait_group), profiling or not: the main thread answers the workers'
## read-backs while it waits (_serve_until_done). WorkerThreadPool's own waits are for the workers' side only;
## test_perf_tasks_wait keeps them out of the game's scripts.

## How long (us) the main thread sleeps between two looks at the task it waits for: from the first, doubled up
## to the second. Short at first, as most waits are for a task all but done.
const SERVE_SLEEP_MIN_US := 50
const SERVE_SLEEP_MAX_US := 500
## A wait of the main thread this long (s) is written to the log, once: the game looks frozen, and the line names
## who waits and whether the task ever started.
const LONG_WAIT_S := 5.0

## Set by ClientPerf when the heartbeat is on. Read on the main thread when a task is added.
static var on: bool = false

static var _mutex: Mutex = Mutex.new()
## token -> [site, start usec]: tasks running now.
static var _running: Dictionary = {}
## site -> usec held inside the current window by the tasks that finished in it.
static var _busy: Dictionary = {}
## site -> tasks finished in the current window.
static var _done: Dictionary = {}
static var _window_start: int = 0
static var _next_token: int = 0
## The tasks and groups given out here and not waited for yet (id -> true; the pool numbers both in one series).
## The pool says "not completed" of an id it does not know, for ever: only one listed here is polled.
static var _unjoined: Dictionary = {}
## The tasks of [method add_claimable_task] not waited for yet: id -> its [_Claim].
static var _claims: Dictionary = {}
## Tasks the main thread did itself ([method wait]), that the pool has still to go through: released when it has.
static var _done_here: Array[int] = []


## A task's work, for the first that takes it: the worker the pool gives it to, or the main thread waiting for it.
class _Claim:
	extends RefCounted
	var _action: Callable
	var _mutex: Mutex = Mutex.new()

	func _init(action: Callable) -> void:
		_action = action

	## The work, once; null when it was taken already.
	func take() -> Variant:
		_mutex.lock()
		var action: Variant = _action if _action.is_valid() else null
		_action = Callable()
		_mutex.unlock()
		return action

	func is_taken() -> bool:
		_mutex.lock()
		var taken: bool = not _action.is_valid()
		_mutex.unlock()
		return taken


## WorkerThreadPool.add_task, timed under [param site]. Returns the pool's task id.
static func add_task(site: String, action: Callable, high_priority: bool = false, description: String = "") -> int:
	if not on:
		return _given_out(WorkerThreadPool.add_task(action, high_priority, description))
	return _given_out(WorkerThreadPool.add_task(func() -> void: _timed(site, action), high_priority, description))


## [method add_task] (low priority), for a task the main thread may need at once: when [method wait] finds that no
## worker has started it, the main thread does it itself instead of waiting for its turn. That turn is behind every
## task queued before it (up to 42 s a wait at 4 CPUs, 2026-12-16), and it never comes when the running tasks wait
## for the main thread themselves: the game froze for good there.
## Only for [param action] that does the same on either thread: it must not read which thread it runs on, nor take
## a lock that another task holds while it waits for the main thread (a mesh read back, a load).
static func add_claimable_task(site: String, action: Callable, description: String = "") -> int:
	_release_done_here()
	var claim := _Claim.new(action)
	var id: int = add_task(site, _run_claim.bind(claim), false, description)
	_mutex.lock()
	_claims[id] = claim
	_mutex.unlock()
	return id


static func _run_claim(claim: _Claim) -> void:
	var action: Variant = claim.take()
	if action != null:
		(action as Callable).call()


## Main thread: do the task [param id] here if it may be ([method add_claimable_task]) and no worker has started it.
## True when done: the pool still has its empty turn to give, released later (_release_done_here).
static func _claimed_here(id: int) -> bool:
	_mutex.lock()
	var claim: _Claim = _claims.get(id)
	_mutex.unlock()
	var action: Variant = claim.take() if claim != null else null
	if action == null:
		return false
	(action as Callable).call()
	_joined(id)
	_mutex.lock()
	_done_here.append(id)
	_mutex.unlock()
	return true


## Releases the tasks done by the main thread whose turn in the pool has passed since.
static func _release_done_here() -> void:
	_mutex.lock()
	var passed: Array[int] = []
	for i in range(_done_here.size() - 1, -1, -1):
		if WorkerThreadPool.is_task_completed(_done_here[i]):
			passed.append(_done_here[i])
			_done_here.remove_at(i)
	_mutex.unlock()
	for id: int in passed:
		WorkerThreadPool.wait_for_task_completion(id)


## WorkerThreadPool.add_group_task, each element timed under [param site]. Returns the pool's group id.
static func add_group_task(site: String, action: Callable, elements: int, tasks_needed: int = -1,
		high_priority: bool = false, description: String = "") -> int:
	if not on:
		return _given_out(WorkerThreadPool.add_group_task(action, elements, tasks_needed, high_priority, description))
	return _given_out(WorkerThreadPool.add_group_task(func(i: int) -> void: _timed(site, action, [i]),
			elements, tasks_needed, high_priority, description))


## WorkerThreadPool.wait_for_task_completion, the main thread's wait put to [param site] (the caller's file):
## a task joined before it is done holds the frame -- and so does a pool kept full by long tasks, which the
## physics step's own jobs (Jolt) then queue behind. A task of [method add_claimable_task] that no worker has started
## is done here, at once. Returns its Error.
static func wait(task_id: int, site: String = "") -> Error:
	if OS.get_thread_caller_id() != OS.get_main_thread_id():
		var answer := WorkerThreadPool.wait_for_task_completion(task_id)
		_joined(task_id)
		return answer
	var start: int = Time.get_ticks_usec()
	var err: Error = OK
	if not _claimed_here(task_id):
		_serve_until_done(task_id, WorkerThreadPool.is_task_completed, site)
		err = WorkerThreadPool.wait_for_task_completion(task_id)
		_joined(task_id)
	if on:
		_add_wait(site, Time.get_ticks_usec() - start)
	return err


## WorkerThreadPool.wait_for_group_task_completion, timed as [method wait].
static func wait_group(group_id: int, site: String = "") -> void:
	if OS.get_thread_caller_id() != OS.get_main_thread_id():
		WorkerThreadPool.wait_for_group_task_completion(group_id)
		_joined(group_id)
		return
	var start: int = Time.get_ticks_usec()
	_serve_until_done(group_id, WorkerThreadPool.is_group_task_completed, site)
	WorkerThreadPool.wait_for_group_task_completion(group_id)
	_joined(group_id)
	if on:
		_add_wait(site, Time.get_ticks_usec() - start)


## Main thread: hold until [param is_done] says the task or group [param id] is over, answering the workers
## meanwhile. A worker that reads a mesh back (surface_get_arrays, saving a mesh to the disk) or an image goes
## through the RenderingServer, which answers another thread only when the main thread flushes its queue. Held in
## the pool's own wait the main thread never does: the game froze for good as soon as such workers took every
## thread the task waited for could have run on. With 4 CPUs, 3 tasks run at a time: both cold starts measured
## on 2026-12-16 ended so, one as the intro was made, one on its way.
static func _serve_until_done(id: int, is_done: Callable, site: String) -> void:
	var sleep_us: int = SERVE_SLEEP_MIN_US
	var start: int = Time.get_ticks_usec()
	var said: bool = false
	while _is_unjoined(id) and not is_done.call(id):
		if not said and Time.get_ticks_usec() - start > LONG_WAIT_S * 1_000_000.0:
			said = true
			print("[PerfTasks] the main thread has waited %.0f s for a task of %s" % [LONG_WAIT_S, site])
		RenderingServer.force_sync()
		OS.delay_usec(sleep_us)
		sleep_us = mini(sleep_us * 2, SERVE_SLEEP_MAX_US)


## [param action] on a thread of its own, timed under [param site]: for work that waits for the main thread (a mesh
## read back, saved to the disk). In the pool such tasks can hold every worker at once, and the engine's own waits
## on the main thread (occlusion culling, physics) need one free: they answer no read-back, the game froze there
## for good (2026-12-16, 4 CPUs, four chunks being saved). Waiting on its own thread, the work costs no worker.
## Null when the thread cannot be started. Join it with [method wait_thread].
static func start_thread(site: String, action: Callable) -> Thread:
	var thread := Thread.new()
	if thread.start(_timed.bind(site, action) if on else action) != OK:
		return null
	return thread


## Main thread: join a [method start_thread], answering its read-backs while it still runs. The wait is put to
## [param site], as [method wait]'s.
static func wait_thread(thread: Thread, site: String = "") -> void:
	if thread == null or not thread.is_started():
		return
	var start: int = Time.get_ticks_usec()
	while thread.is_alive():
		RenderingServer.force_sync()
		OS.delay_usec(SERVE_SLEEP_MIN_US)
	thread.wait_to_finish()
	if on and OS.get_thread_caller_id() == OS.get_main_thread_id():
		_add_wait(site, Time.get_ticks_usec() - start)


## ResourceLoader.load for a thread the main thread may wait for ([method wait_thread]). Some resources (a noise
## texture, a shader with includes) have signals to connect once loaded: a load ended on a thread hands them to the
## main thread and waits for its next frame. Held in our wait it has none, and both waited for good (2026-12-17, the
## biomes). So the thread does not end the load: it takes the resource once it is there, the main thread ends it later.
static func load_waitable(path: String) -> Resource:
	if OS.get_thread_caller_id() == OS.get_main_thread_id():
		return ResourceLoader.load(path)
	if ResourceLoader.load_threaded_request(path) != OK:
		return null
	while ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		OS.delay_usec(SERVE_SLEEP_MIN_US)
	var res: Resource = ResourceLoader.get_cached_ref(path)
	(func() -> void: ResourceLoader.load_threaded_get(path)).call_deferred()
	return res


## Lock [param mutex], which a thread may hold while it loads: what loads asks the RenderingServer, which the main
## thread answers meanwhile.
static func lock_serving(mutex: Mutex) -> void:
	if OS.get_thread_caller_id() != OS.get_main_thread_id():
		mutex.lock()
		return
	while not mutex.try_lock():
		RenderingServer.force_sync()
		OS.delay_usec(SERVE_SLEEP_MIN_US)


## Threads that outlive the node that started them: [Thread, its stop flag]. See [method start_lasting_thread].
static var _lasting: Array = []


## [method start_thread], for work whose result is kept beyond the node that asked for it (a planet's data, read again
## by the next scene): nobody waits for it on leaving that node. Leaving the menu held the main thread 7-10 s for the
## rocks' models the next scene was to read again (2026-12-17). The game joins it on quitting
## ([method join_lasting_threads]); [param stop] is then [true]: the work looks at it between two steps and ends.
static func start_lasting_thread(site: String, action: Callable, stop: Array) -> Thread:
	_lasting = _lasting.filter(func(entry: Array) -> bool: return (entry[0] as Thread).is_started())
	var thread := start_thread(site, action)
	if thread != null:
		_lasting.append([thread, stop])
	return thread


## The game is quitting: the lasting threads are told to stop. Joined apart ([method join_lasting_threads]), once the
## downloads they may be waiting for are given up too.
static func stop_lasting_threads() -> void:
	for entry: Array in _lasting:
		(entry[1] as Array)[0] = true


static func join_lasting_threads() -> void:
	for entry: Array in _lasting:
		wait_thread(entry[0], "lasting_thread")
	_lasting.clear()
	while not _loads_left.is_empty():
		_collect_loads()
		RenderingServer.force_sync()
		OS.delay_usec(SERVE_SLEEP_MIN_US)


## Threaded loads nobody wants any more, still running: [method leave_load].
static var _loads_left: PackedStringArray = []


## Main thread: the ResourceLoader.load_threaded_request of [param path] is no longer wanted. Its result is dropped when
## it comes, at a later frame, or ResourceLoader would keep it for good. Waited for instead, a planet's disk-cache reads
## held the main thread 5 s as the menu was left, behind the shaders of a first launch (2026-12-17).
static func leave_load(path: String) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if not tree.process_frame.is_connected(_collect_loads):
		tree.process_frame.connect(_collect_loads)
	_loads_left.append(path)


static func _collect_loads() -> void:
	var left: PackedStringArray = []
	for path in _loads_left:
		match ResourceLoader.load_threaded_get_status(path):
			ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				left.append(path)
			ResourceLoader.THREAD_LOAD_LOADED:
				ResourceLoader.load_threaded_get(path)
	_loads_left = left
	var tree := Engine.get_main_loop() as SceneTree
	if left.is_empty() and tree.process_frame.is_connected(_collect_loads):
		tree.process_frame.disconnect(_collect_loads)


static func _given_out(id: int) -> int:
	_mutex.lock()
	_unjoined[id] = true
	_mutex.unlock()
	return id


static func _joined(id: int) -> void:
	_mutex.lock()
	_unjoined.erase(id)
	_claims.erase(id)
	_mutex.unlock()


static func _is_unjoined(id: int) -> bool:
	_mutex.lock()
	var listed: bool = _unjoined.has(id)
	_mutex.unlock()
	return listed


## [param action] called on the main thread at its next message-queue flush (call_deferred), its time put to
## [param site]: how a task hands its result over, and what a prop puts off to after its spawn. Deferred from a
## worker while the main thread flushes, it runs in that very flush -- after the physics step's, inside
## ClientPerf's `pengine` (2026-11-28). A call whose object was freed meanwhile is dropped, as call_deferred does.
static func deferred(site: String, action: Callable) -> void:
	_run_deferred.call_deferred(site, action)


static func _run_deferred(site: String, action: Callable) -> void:
	if not action.is_valid():
		return  # its object freed meanwhile: call_deferred dropped the call silently too
	if not on:
		action.call()
		return
	var start: int = Time.get_ticks_usec()
	action.call()
	var spent: int = Time.get_ticks_usec() - start
	if spent >= 500:
		_waits["defer:" + site] = int(_waits.get("defer:" + site, 0)) + spent


## site -> usec the main thread waited on its tasks since take_waits (only waits of 0.5 ms or more); the
## deferred hand-overs (deferred) as "defer:<site>".
static var _waits: Dictionary = {}


static func _add_wait(site: String, usec: int) -> void:
	if usec >= 500:
		_waits[site] = int(_waits.get(site, 0)) + usec


## The main thread's waits since the last call, emptied (ClientPerf's `wait:<site>` scopes, per frame).
static func take_waits() -> Dictionary:
	var out := _waits
	_waits = {}
	return out


## How many of the game's tasks are running now.
static func running() -> int:
	_mutex.lock()
	var n: int = _running.size()
	_mutex.unlock()
	return n


static func _timed(site: String, action: Callable, args: Array = []) -> void:
	var start: int = Time.get_ticks_usec()
	_mutex.lock()
	_next_token += 1
	var token: int = _next_token
	_running[token] = [site, start]
	_mutex.unlock()
	action.callv(args)
	var end: int = Time.get_ticks_usec()
	_mutex.lock()
	_running.erase(token)
	_busy[site] = int(_busy.get(site, 0)) + end - maxi(start, _window_start)
	_done[site] = int(_done.get(site, 0)) + 1
	_mutex.unlock()


## Closes the window at [param now_usec] (Time.get_ticks_usec) and opens the next one. Returns
## site -> [usec held in the window, tasks finished in it, tasks running at its end, oldest running (s)].
static func take_window(now_usec: int) -> Dictionary:
	var out: Dictionary = {}
	_mutex.lock()
	for site: String in _busy:
		out[site] = [int(_busy[site]), int(_done.get(site, 0)), 0, 0.0]
	for token: int in _running:
		var entry: Array = _running[token]
		var site: String = entry[0]
		var start: int = entry[1]
		var row: Array = out.get(site, [0, 0, 0, 0.0])
		row[0] = int(row[0]) + now_usec - maxi(start, _window_start)
		row[2] = int(row[2]) + 1
		row[3] = maxf(float(row[3]), float(now_usec - start) / 1_000_000.0)
		out[site] = row
	_busy.clear()
	_done.clear()
	_window_start = now_usec
	_mutex.unlock()
	return out


## "site=busy%(done/running, oldest)" from the busiest, for a [param window_s] seconds window, where busy%
## is a share of ONE core (400 % = four workers held the whole window). Sites under [param min_pct] dropped.
static func line(rows: Dictionary, window_s: float, min_pct: float = 1.0) -> String:
	var pct: Dictionary = {}
	var total: float = 0.0
	for site: String in rows:
		pct[site] = float((rows[site] as Array)[0]) / 10_000.0 / maxf(window_s, 0.001)
		total += float(pct[site])
	var names: Array = pct.keys().filter(func(k: String) -> bool: return float(pct[k]) >= min_pct)
	names.sort_custom(func(a: String, b: String) -> bool: return float(pct[a]) > float(pct[b]))
	var parts: PackedStringArray = []
	for site: String in names:
		var row: Array = rows[site]
		var running: String = ""
		if int(row[2]) > 0:
			running = " run=%d oldest=%.1fs" % [int(row[2]), float(row[3])]
		parts.append("%s=%.0f%%(done=%d%s)" % [site, float(pct[site]), int(row[1]), running])
	return "busy=%.0f%% | %s" % [total, " ".join(parts) if not parts.is_empty() else "none"]
