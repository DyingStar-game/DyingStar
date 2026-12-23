class_name RockCarve
extends RefCounted
## The shape of a cut rock piece, worked out on a worker by the native carver (RockCarver.cs) instead of by CSG on the
## main thread. Going down a mine, 118 cut pieces came one CSG a frame: 45 ms each, 16 fps for 8 s (prod, 2026-12-22).
##
## A piece is known by its rock's whole shape and its cuts, so the pieces a player meets again, and a rock whose next
## fault has just been drawn, find theirs ready. RockMining keeps its CSG for the few the carver declines.

const CARVER_PATH := "res://scenes/planet/cave/RockCarver.cs"
## Pieces kept, oldest dropped first: a few hundred triangles each.
const KEEP_PIECES := 512
## Main-thread time (µs) a frame may spend putting carved pieces on their rocks (mesh, hull, mass). One at least.
const WEAR_BUDGET_US := 2000

## null until the first piece, then [the carver] ([null] when the C# assembly is missing or stale).
static var _carver: Array = []
static var _pieces: Dictionary = {}
static var _order: Array[String] = []
static var _jobs: Dictionary = {}
static var _wear_frame: int = -1
static var _wear_us: int = 0


## True when the native carver can be used. Main thread.
static func usable() -> bool:
	if _carver.is_empty():
		var script := NativeScript.load_usable(CARVER_PATH, ["Carve"])
		_carver = [script.new() if script != null else null]
	return _carver[0] != null


## The piece [param cuts] (the applied entries of RockMining.fractures) leave of the closed mesh [param arrays]
## (surface arrays), its hull scaled by [param sc]: null while a worker carves it (ask again on a later frame), then
## {mesh, shape, centre}, or {} when it takes CSG. [param mesh] has the skin on surface 0 and the cut faces on surface
## 1, no material. Shared between rocks: never changed. [param source] names the whole rock. Main thread.
static func piece_for(source: String, arrays: Array, cuts: Array, sc: float) -> Variant:
	var key := key_of(source, cuts, sc)
	if _pieces.has(key):
		return _pieces[key]
	var job: Variant = _jobs.get(key)
	if job == null:
		_collect()  # the jobs of rocks gone since
		var result: Array = [{}]
		var carver: RefCounted = _carver[0]
		var planes := _planes(cuts)
		# High priority: a player waits for it, and it lasts a few ms.
		var task := PerfTasks.add_task("rock:carve", func() -> void: result[0] = _carve(carver, arrays, planes), true)
		_jobs[key] = {"task": task, "result": result, "scale": sc}
		return null
	if not WorkerThreadPool.is_task_completed(job.task):
		return null
	_finish(key)
	return _pieces[key]


## What tells a piece from another: only what shapes it, so a new fault drawn on it changes nothing.
static func key_of(source: String, cuts: Array, sc: float) -> String:
	var parts := PackedStringArray([source, str(sc)])
	for cut: Dictionary in cuts:
		parts.append("%s,%s,%s,%s,%s" % [cut.get("keep_side", 1), cut.get("plane_offset", 0.0),
				cut.get("rotation_x", 0.0), cut.get("rotation_y", 0.0), cut.get("rotation_z", 0.0)])
	return "|".join(parts)


## May one more piece be put on its rock this frame? Its cost is then given to [method wore].
static func may_wear() -> bool:
	var frame := Engine.get_process_frames()
	if frame != _wear_frame:
		_wear_frame = frame
		_wear_us = 0
	return _wear_us < WEAR_BUDGET_US


static func wore(spent_us: int) -> void:
	_wear_us += spent_us


static func _collect() -> void:
	for key: String in _jobs.keys():
		if WorkerThreadPool.is_task_completed(_jobs[key].task):
			_finish(key)


static func _finish(key: String) -> void:
	var job: Dictionary = _jobs[key]
	PerfTasks.wait(job.task, "rock_carve")
	_jobs.erase(key)
	var piece: Dictionary = job.result[0]
	if not piece.is_empty():
		var points: PackedVector3Array = piece.points
		piece.erase("points")
		if not is_equal_approx(float(job.scale), 1.0):
			for i in points.size():
				points[i] *= float(job.scale)
		var shape := ConvexPolygonShape3D.new()
		shape.points = points
		piece.shape = shape
	_pieces[key] = piece
	_order.append(key)
	while _order.size() > KEEP_PIECES:
		_pieces.erase(_order.pop_front())


static func _planes(cuts: Array) -> Array:
	var rotations := PackedVector3Array()
	var offsets := PackedFloat64Array()
	var sides := PackedInt32Array()
	for cut: Dictionary in cuts:
		rotations.append(Vector3(deg_to_rad(cut.get("rotation_x", 0.0)), deg_to_rad(cut.get("rotation_y", 0.0)),
				deg_to_rad(cut.get("rotation_z", 0.0))))
		offsets.append(cut.get("plane_offset", 0.0))
		sides.append(int(cut.get("keep_side", 1)))
	return [rotations, offsets, sides]


## Worker.
static func _carve(carver: RefCounted, arrays: Array, planes: Array) -> Dictionary:
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	var carved: Dictionary = carver.call("Carve", arrays[Mesh.ARRAY_VERTEX], arrays[Mesh.ARRAY_NORMAL], indices,
			planes[0], planes[1], planes[2])
	if carved.has("failed"):
		return {}
	var mesh := ArrayMesh.new()
	for part: Dictionary in [carved.skin, carved.cut]:
		if (part.indices as PackedInt32Array).is_empty():
			continue
		var surface := []
		surface.resize(Mesh.ARRAY_MAX)
		surface[Mesh.ARRAY_VERTEX] = part.vertices
		surface[Mesh.ARRAY_NORMAL] = part.normals
		surface[Mesh.ARRAY_INDEX] = part.indices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	return {"mesh": mesh, "centre": carved.centre, "points": carved.points}
