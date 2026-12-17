extends Node3D
## The wall of one shore cliff (Dying Cliffs), drawn by its own mesh: a ribbon along the line whose points the C#
## (ShoreCliffFineNative.BuildWallPiece) moves seaward in broken blocks, so the wall has a real relief (panels standing
## out and back, fractures, ledges, a broken outline against the haze) that a height field cannot hold on a near
## vertical face. The server's collision is the same ribbon (ShoreCliffFineNative.BuildWallCollision, from
## DmFineField.collision_shape), the fine height field's wall pushed behind it in both.
## Pieces follow the viewer along the line as a binary tree: 1 024 m long at a 32 m pitch far away down to 32 m long
## at a 1 m pitch near the eye; a piece's end columns follow a coarser neighbour's rows (no crack between them).

## Longest and shortest piece (m); a piece is cut into PIECE_CELLS columns.
const ROOT_M := 1024.0
const LEAF_M := 32.0
const PIECE_CELLS := 32.0
## A piece is split when the viewer is nearer than this many of its lengths.
const SPLIT := 3.0
## Pieces are drawn up to this distance (m).
const FAR_M := 16000.0
## The wanted pieces are worked out again once the viewer has moved this far (m).
const REFRESH_M := 8.0
const STARTS_PER_FRAME := 4
const MAX_RUNNING := 6

var _native: RefCounted
var _radius := 1.0
var _centre := Vector3.UP
var _mat: Material
var _length := 0.0
## "a0_len_before_after" -> {"node", "task", "dead"}; the names the probe reads (DmFine_s_*: _queue, _running, _built).
var _pieces := {}
var _wanted := {}
var _queue: Array[String] = []
var _running := 0
var _built := 0
var _built_ms := 0.0
var _tris := 0
var _last_view := Vector3.INF
var _dirty := false


static func build(native: RefCounted, radius: float, centre: Vector3, mat: Material, node_name: String) -> Node3D:
	var f = new()
	f.name = node_name
	f._native = native
	f._radius = radius
	f._centre = centre
	f._mat = mat
	f._length = float(native.WallLength())
	return f


func _process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var eye := to_local(cam.global_position)
	if eye.distance_to(_last_view) > REFRESH_M:
		_last_view = eye
		_collect(eye)
	var started := 0
	while not _queue.is_empty() and started < STARTS_PER_FRAME and _running < MAX_RUNNING:
		var key: String = _queue.pop_back()
		var w: Array = _wanted[key]
		var t := {"node": null, "task": true, "dead": false}
		_pieces[key] = t
		started += 1
		_running += 1
		t.job = PerfTasks.add_task("dm:shore_wall", _build_piece.bind(t, w))
	if _dirty and _queue.is_empty() and _running == 0:
		for key: String in _pieces.keys():
			if not _wanted.has(key):
				var t: Dictionary = _pieces[key]
				if t.node != null:
					(t.node as Node).queue_free()
				t.dead = true
				_pieces.erase(key)
		_dirty = false
		_tris = 0
		for t: Dictionary in _pieces.values():
			_tris += int(t.get("tris", 0))


func _exit_tree() -> void:
	for t in _pieces.values():
		if t.has("job"):
			WorkerThreadPool.wait_for_task_completion(t.job)
			t.erase("job")


## The pieces wanted from [param eye] (body frame): [a0, length, distance], each piece's neighbours' pitches added
## to its key.
func _collect(eye: Vector3) -> void:
	var leaves := []
	var a := 0.0
	while a < _length:
		_split(leaves, a, ROOT_M, eye)
		a += ROOT_M
	var wanted := {}
	for i in leaves.size():
		var p: Array = leaves[i]
		var before := 0.0
		var after := 0.0
		if i > 0 and is_equal_approx(leaves[i - 1][0] + leaves[i - 1][1], p[0]):
			before = leaves[i - 1][1] / PIECE_CELLS
		if i + 1 < leaves.size() and is_equal_approx(p[0] + p[1], leaves[i + 1][0]):
			after = leaves[i + 1][1] / PIECE_CELLS
		var key := "%d_%d_%d_%d" % [int(p[0]), int(p[1]), int(before * 100.0), int(after * 100.0)]
		wanted[key] = [p[0], p[1], before, after, p[2]]
	_wanted = wanted
	_queue.clear()
	for key: String in _wanted:
		if not _pieces.has(key):
			_queue.append(key)
	_queue.sort_custom(func(x: String, y: String) -> bool: return _wanted[x][4] > _wanted[y][4])
	_dirty = true


func _split(out: Array, a0: float, length: float, eye: Vector3) -> void:
	if a0 >= _length:
		return
	var mid: Vector3 = _native.WallPoint(_radius, minf(a0 + 0.5 * length, _length))
	var d := maxf(eye.distance_to(mid) - 0.5 * length, 0.0)
	if d > FAR_M:
		return
	if length > LEAF_M and d < SPLIT * length:
		_split(out, a0, 0.5 * length, eye)
		_split(out, a0 + 0.5 * length, 0.5 * length, eye)
		return
	out.append([a0, length, d])


func _build_piece(t: Dictionary, w: Array) -> void:
	var t0 := Time.get_ticks_usec()
	var a0: float = w[0]
	var length: float = w[1]
	var arr: Array = _native.BuildWallPiece(_radius, a0, minf(a0 + length, _length), length / PIECE_CELLS, w[2], w[3])
	var mesh: ArrayMesh = null
	var tris := 0
	if (arr[2] as PackedInt32Array).size() > 0:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = arr[0]
		arrays[Mesh.ARRAY_NORMAL] = arr[1]
		arrays[Mesh.ARRAY_INDEX] = arr[2]
		arrays[Mesh.ARRAY_CUSTOM0] = arr[3]
		mesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
				Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
		tris = (arr[2] as PackedInt32Array).size() / 3
	_piece_built.call_deferred(t, mesh, arr[4], tris, (Time.get_ticks_usec() - t0) / 1000.0)


func _piece_built(t: Dictionary, mesh: ArrayMesh, origin: Vector3, tris: int, ms: float) -> void:
	_running -= 1
	_built += 1
	_built_ms += ms
	if t.has("job"):
		WorkerThreadPool.wait_for_task_completion(t.job)
		t.erase("job")
	t.task = false
	t.tris = tris
	if t.dead or mesh == null:
		return
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _mat
	mi.position = origin
	mi.set_instance_shader_parameter("dm_tile_origin", origin - _centre * _radius)
	mi.set_instance_shader_parameter("dm_origin_mod", Vector3(fposmod(origin.x, 8192.0), fposmod(origin.y, 8192.0),
			fposmod(origin.z, 8192.0)))
	add_child(mi)
	t.node = mi
