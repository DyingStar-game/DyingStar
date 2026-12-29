extends RefCounted
## Server: the fine ground of the Dying Mountain massifs, volcanoes and chains and of the shore cliffs (DmFineField), a body a
## tile, round the terrain's own chunks. The chunk under a massif stays the plain's: until its tile stands, a body let go over a
## massif would fall to the plain, hundreds of metres under the rock it sees. So a tile is laid once, on data that is all there,
## and PlanetTerrain.has_collision_under waits for the one under a body ([method ready_at]).

const FIELD := preload("res://scenes/planet/volcano/dm_fine_field.gd")
## Seconds between two looks at what is still downloading.
const LOOK_S := 0.25
## Tiles built at once: the pool keeps workers for the chunks.
const MAX_RUNNING := 4
## A body this near (m) a tile's edge stands on the next one too.
const EDGE_M := 8.0
## The same where great crystals stand: they lean that far over the next tile (DmMassifShape.CrystalReach, the ones a tile has whole).
const LEAN_M := 230.0

enum Step { WAITS, BUILDS, SETTLES }

var _terrain: Node3D
var _data: PlanetData
## Tile key -> {"rel", "at": Vector2i, "chunks": {chunk key: true}, "body": StaticBody3D or null, "step", "task", "shape": [shape]}.
var _tiles := {}
## Chunk key -> its tile keys.
var _of_chunk := {}
## The tiles without a body yet, in the order they are built.
var _pending: Array[String] = []
## One Relief a massif, whatever the chunk that asks (its touch cache is shared).
var _reliefs := {}
## Chunks whose massif was still downloading when they asked for their tiles: key -> Vector2i(nside, ipix).
var _asking := {}
var _next_look := 0


func _init(terrain: Node3D, data: PlanetData) -> void:
	_terrain = terrain
	_data = data


## The tiles round chunk [param key], for as long as it stands.
func acquire(key: String, nside: int, ipix: int) -> void:
	_asking.erase(key)
	var dir := HEALPix.pix2vec_nest(nside, ipix)
	var half := 0.75 * _data.radius * sqrt(PI / 3.0) / float(nside)
	var mine: Array = _of_chunk.get(key, [])
	for rel: RefCounted in _reliefs_near(dir, half):
		rel.unanswered = false
		for t: Vector2i in FIELD.tiles_near(rel, dir, half):
			var tkey := "%s_%d_%d" % [rel.key, t.x, t.y]
			if not _tiles.has(tkey):
				_tiles[tkey] = {"rel": rel, "at": t, "chunks": {}, "body": null, "step": Step.WAITS, "task": -1, "shape": [null]}
				_pending.append(tkey)
			_tiles[tkey].chunks[key] = true
			if not mine.has(tkey):
				mine.append(tkey)
		if rel.unanswered:
			_asking[key] = Vector2i(nside, ipix)
	if not mine.is_empty():
		_of_chunk[key] = mine


func _reliefs_near(dir: Vector3, half: float) -> Array:
	var out: Array = []
	if _data.has_shores():
		for i in _data.shores_near(dir, half):
			out.append(FIELD.relief_of_shore(_data, i))
	if _data.mountains_active():
		# The export tile under the chunk's centre lists every volcano and ridge whose reach touches it.
		var tile := HEALPix.vec2pix_nest(_data.export_nside, dir)
		for v: Variant in _data.get_chunk_volcanoes(_data.export_nside, tile):
			out.append(FIELD.relief_of_volcano(_data, v))
		for r: Variant in _data.get_chunk_ridges(_data.export_nside, tile):
			out.append(FIELD.relief_of_chain(_data, r))
		for z: Variant in _data.get_chunk_mountain_zones(_data.export_nside, tile):
			out.append(FIELD.relief_of_massif(_data, z))
	out = out.filter(func(rel: RefCounted) -> bool: return rel != null)
	for k in out.size():
		if out[k].shore or out[k].zone_key != "":
			out[k] = _reliefs.get_or_add(out[k].key, out[k])
	return out


func release(key: String) -> void:
	_asking.erase(key)
	for tkey: String in _of_chunk.get(key, []):
		var entry: Dictionary = _tiles[tkey]
		entry.chunks.erase(key)
		if entry.chunks.is_empty() and entry.task < 0:
			_drop(tkey)
	_of_chunk.erase(key)


func _drop(tkey: String) -> void:
	if is_instance_valid(_tiles[tkey].body):
		_tiles[tkey].body.queue_free()
	_tiles.erase(tkey)
	_pending.erase(tkey)


## Does every tile under direction [param dir], in chunk [param key], stand? The missing one is built first.
func ready_at(key: String, dir: Vector3) -> bool:
	if _asking.has(key):
		return false
	for tkey: String in _of_chunk.get(key, []):
		var entry: Dictionary = _tiles[tkey]
		if entry.body != null:
			continue
		var off: Vector2 = (entry.rel.plane_of(dir) - (Vector2(entry.at) + Vector2(0.5, 0.5)) * FIELD.TILE_M).abs()
		if maxf(off.x, off.y) < 0.5 * FIELD.TILE_M + (EDGE_M if entry.rel.crystals == null else LEAN_M):
			_pending.erase(tkey)
			_pending.push_front(tkey)
			return false
	return true


## Main thread, each physics step. [param space]: the private space the shapes are built in (PlanetTerrain._jolt_prebuild_space).
func poll(space: Callable) -> void:
	if _pending.is_empty() and _asking.is_empty():
		return
	var now := Time.get_ticks_usec()
	var look := now >= _next_look
	if look:
		_next_look = now + int(LOOK_S * 1e6)
		for key: String in _asking.keys():
			acquire(key, _asking[key].x, _asking[key].y)
	var running := 0
	for tkey: String in _pending:
		running += int(_tiles[tkey].task >= 0)
	for tkey: String in _pending.duplicate():
		var entry: Dictionary = _tiles[tkey]
		if entry.step == Step.WAITS:
			if running < MAX_RUNNING and (look or not entry.has("asked")):
				entry.asked = true
				if _data_here(entry.rel, entry.at):
					_build(entry)
					running += 1
		elif WorkerThreadPool.is_task_completed(entry.task):
			PerfTasks.wait(entry.task, "dm_collision")
			entry.task = -1
			if entry.chunks.is_empty():
				_drop(tkey)
			elif entry.step == Step.BUILDS:
				_settle(entry, space.call())
			else:
				_stand(tkey, entry)


func _data_here(rel: RefCounted, at: Vector2i) -> bool:
	return FIELD.data_here(rel, at.x * FIELD.TILE_M, at.y * FIELD.TILE_M, FIELD.TILE_M)


func _build(entry: Dictionary) -> void:
	var rel: RefCounted = entry.rel
	var at: Vector2i = entry.at
	var out: Array = entry.shape
	entry.step = Step.BUILDS
	entry.task = PerfTasks.add_task("dm:fine_collision", func() -> void:
		var shape: ConcavePolygonShape3D = FIELD.collision_shape(rel, at.x, at.y)
		PlanetTerrain.tint_in_debug(shape)
		out[0] = shape)


## Its Jolt mesh, on a worker as the chunks' (PlanetTerrain._server_submit_jolt_build says why it takes a second task):
## built in add_child it held the server's main thread.
func _settle(entry: Dictionary, space: RID) -> void:
	PhysicsServer3D.space_is_active(space)
	var state := PhysicsServer3D.space_get_direct_state(space)
	var shape: ConcavePolygonShape3D = entry.shape[0]
	entry.step = Step.SETTLES
	entry.task = PerfTasks.add_task("dm:fine_jolt", func() -> void: PlanetTerrain.prebuild_jolt_shape(shape, state))


func _stand(tkey: String, entry: Dictionary) -> void:
	var body := StaticBody3D.new()
	body.name = "DmCol_" + tkey
	var part := CollisionShape3D.new()
	part.shape = entry.shape[0]
	body.add_child(part)
	body.position = entry.rel.origin_of(entry.at.x * FIELD.TILE_M, entry.at.y * FIELD.TILE_M)
	_terrain.add_child(body)
	entry.body = body
	_pending.erase(tkey)


## The terrain goes: no task of these outlives it.
func join() -> void:
	for tkey: String in _pending:
		if _tiles[tkey].task >= 0:
			PerfTasks.wait(_tiles[tkey].task, "dm_collision")
			_tiles[tkey].task = -1
