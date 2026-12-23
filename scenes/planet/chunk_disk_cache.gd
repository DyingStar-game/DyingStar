class_name ChunkDiskCache
extends RefCounted
## Manages on-disk caching of generated terrain chunk meshes and collision
## shapes.
##
## Client visual meshes are stored under [code]user://chunk_cache/<planet>/[/code].
## Server pre-baked collision shapes are stored under
## [code]user://prebaked_collision/<planet>/[/code].
##
## A [code]version.txt[/code] file stores a hash of key planet parameters.
## When those parameters change (re-export, radius tweak, etc.), the cache
## for that planet is automatically invalidated on next load.
##
## Pass [code]--clean-chunks-cache[/code] on the command line to wipe the
## client visual mesh cache ([code]user://chunk_cache/[/code]) on startup.

const CHUNK_WORK := preload("res://scenes/planet/chunk_work.gd")

## Cache root for client visual meshes.
const BASE_DIR := "user://chunk_cache/"
## Cache root for server pre-baked collision shapes.
const SERVER_COLLISION_BASE_DIR := "user://prebaked_collision/"

## Number of resources loaded from disk cache.
var cache_hits: int = 0
## Number of resources saved to disk cache.
var cache_saves: int = 0

var _planet_dir: String
var _enabled: bool = true
## The geometry version this cache was opened with (PlanetTerrain's
## _cache_version) — printed at init so a client log and a server log can
## be compared.
var version: String = ""

## The cache files known good: published from a mesh built on a usable elevation tile (commit_pending,
## save_mesh), or checked once against the live surface (PlanetTerrain._cached_geom_valid). That check
## reads the chunk's elevation tile cold on the main thread, 0.1-0.7 ms a chunk: 3 ms of every frame
## while the ground streams in, every session, for files that were good the time before. Kept in
## trusted.txt beside them, cleared with them when the version changes. ONE list a planet folder, shared
## by every cache open on it: the menu stage's planet and the game's are two terrains of the same planet,
## and each writing its own list erased what the other had added.
const TRUSTED_FILE := "trusted.txt"
## Least time between two writes of trusted.txt (ms): a wave of loads trusts dozens of files a frame.
const TRUSTED_SAVE_MS := 10000
## Planet folder -> {names: {file name: true}, changed: bool, saved_at: msec, files: {file name: true}}. files: the
## mesh files there are, so that looking for one asks the disk nothing (has_mesh): a chunk that is not there was
## looked for under its 16 stitch masks, ~0.4 ms of main thread a chunk over new ground (2026-12-22).
static var _trusted_lists: Dictionary = {}
var _trusted: Dictionary = {"names": {}, "changed": false, "saved_at": 0, "files": {}}
## True when this cache found its folder at another version and cleared it.
var _cleared: bool = false


## [param base_dir] selects the root folder.
## Use [constant BASE_DIR] for client meshes (default) or
## [constant SERVER_COLLISION_BASE_DIR] for server collision prebakes.
func _init(planet_name: String, version_hash: String,
		base_dir: String = BASE_DIR) -> void:
	if planet_name.is_empty():
		_enabled = false
		return

	_planet_dir = base_dir + planet_name + "/"
	version = version_hash

	# Handle --clean-chunks-cache CLI argument
	var args := OS.get_cmdline_args() + OS.get_cmdline_user_args()
	if "--clean-chunks-cache" in args:
		clean_all_cache()

	DirAccess.make_dir_recursive_absolute(_planet_dir)
	_validate_version(version_hash)
	_drop_stale_pending()
	_load_trusted()


## Temporary files of mesh writes a previous session never published (the
## chunk was dropped, or the game quit before its assembly): see
## [method write_mesh_pending].
func _drop_stale_pending() -> void:
	var dir := DirAccess.open(_planet_dir)
	if dir == null:
		return
	var n := 0
	for fname in dir.get_files():
		if ".tmp." in fname:
			dir.remove(fname)
			n += 1
	if n > 0:
		print("[ChunkDiskCache] %d unpublished mesh write(s) dropped in '%s'" % [n, _planet_dir])


func _validate_version(version_hash: String) -> void:
	var version_path := _planet_dir + "version.txt"
	if FileAccess.file_exists(version_path):
		var f := FileAccess.open(version_path, FileAccess.READ)
		if f:
			var stored := f.get_as_text().strip_edges()
			f.close()
			if stored == version_hash:
				print("[ChunkDiskCache] Cache valid for '%s'" % _planet_dir)
				return
		print("[ChunkDiskCache] Version mismatch — clearing cache for '%s'" % _planet_dir)
	else:
		print("[ChunkDiskCache] No existing cache — creating '%s'" % _planet_dir)
	_cleared = true

	_clear_dir(_planet_dir)
	DirAccess.make_dir_recursive_absolute(_planet_dir)
	AtomicFile.write_string(version_path, version_hash)


## Remove all client visual mesh caches for all planets.
static func clean_all_cache() -> void:
	print("[ChunkDiskCache] Cleaning ALL chunk cache at '%s'" % BASE_DIR)
	_clear_dir(BASE_DIR)


## Remove all server pre-baked collision caches for all planets.
static func clean_server_collision_cache() -> void:
	print("[ChunkDiskCache] Cleaning ALL prebaked collision cache at '%s'" % SERVER_COLLISION_BASE_DIR)
	_clear_dir(SERVER_COLLISION_BASE_DIR)


## Recursively remove a directory and all its contents.
static func _clear_dir(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var fname := dir.get_next()
	while fname != "":
		if dir.current_is_dir():
			_clear_dir(path.path_join(fname))
		else:
			dir.remove(fname)
		fname = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


# ── Path helpers ──────────────────────────────────────────────────

## [param stitch] — the LOD-seam stitch mask baked into a visual mesh
## (PlanetChunk.STITCH_*): a chunk has one file per mask it was built with.
func _res_path(chunk_key: String, lod: int, suffix: String, stitch: int = 0) -> String:
	if stitch != 0:
		return "%s%s_lod%d_st%d_%s.res" % [_planet_dir, chunk_key, lod, stitch, suffix]
	return "%s%s_lod%d_%s.res" % [_planet_dir, chunk_key, lod, suffix]


# ── Mesh cache ────────────────────────────────────────────────────

func has_mesh(chunk_key: String, lod: int, stitch: int = 0) -> bool:
	if not _enabled:
		return false
	return (_trusted.files as Dictionary).has(_res_path(chunk_key, lod, "mesh", stitch).get_file())


func load_mesh(chunk_key: String, lod: int, stitch: int = 0) -> ArrayMesh:
	if not _enabled:
		return null
	var path := _res_path(chunk_key, lod, "mesh", stitch)
	if not FileAccess.file_exists(path):
		return null
	var _t0 := Time.get_ticks_usec() if PropNet.prof_on else 0
	var res := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if _t0 != 0:
		PropNet.prof_cache_load_calls += 1
		PropNet.prof_cache_load_usec += Time.get_ticks_usec() - _t0
	if res is ArrayMesh:
		cache_hits += 1
		return res as ArrayMesh
	push_warning("[ChunkDiskCache] Failed to load mesh from '%s'" % path)
	return null


## Where the visual mesh of (chunk_key, lod, stitch) lives.
func mesh_path(chunk_key: String, lod: int, stitch: int = 0) -> String:
	return _res_path(chunk_key, lod, "mesh", stitch)


## THREAD-SAFE half of an asynchronous save: write [param mesh] to a unique
## temporary file next to its cache path and return that path ("" on failure
## or without a cache). Nothing reads it until [method commit_pending] renames
## it — the main thread decides THEN whether the chunk may be cached. Saving
## on the main thread cost 10-50 ms a chunk (GPU readback + compression +
## write), ~190 ms a second while the terrain rebuilt near a lava flow; from
## another thread the main thread never waits (measured on the RTX 2060). That
## thread is one of its own ([method PerfTasks.start_thread]), never a pool
## worker: the read-back waits for the main thread, and four of them at once
## left the pool no worker for what the main thread itself waited for.
func write_mesh_pending(chunk_key: String, lod: int, mesh: ArrayMesh, stitch: int = 0) -> String:
	if not _enabled or mesh == null:
		return ""
	stamp_first_vertex(mesh)
	var tmp := AtomicFile.temp_path(mesh_path(chunk_key, lod, stitch))
	if ResourceSaver.save(mesh, tmp, ResourceSaver.FLAG_COMPRESS) != OK:
		DirAccess.remove_absolute(tmp)
		return ""
	return tmp


## Main thread: publish a [method write_mesh_pending] file as the cache entry.
## [param later]: on a worker, the renaming too waits for the disk. Asked for before it is done, the file does not
## load and the chunk is built.
func commit_pending(tmp: String, chunk_key: String, lod: int, stitch: int = 0, later: bool = false) -> void:
	if tmp.is_empty() or not _enabled:
		return
	var path := mesh_path(chunk_key, lod, stitch)
	if later:
		CHUNK_WORK.new("terrain:mesh_commit", func() -> bool: return AtomicFile.commit(tmp, path))
	elif not AtomicFile.commit(tmp, path):
		return
	cache_saves += 1
	trust(path)


## Main thread: drop a [method write_mesh_pending] file (the chunk may not be cached).
static func discard_pending(tmp: String) -> void:
	if not tmp.is_empty():
		DirAccess.remove_absolute(tmp)


func save_mesh(chunk_key: String, lod: int, mesh: ArrayMesh, stitch: int = 0) -> void:
	if not _enabled:
		return
	var path := _res_path(chunk_key, lod, "mesh", stitch)
	stamp_first_vertex(mesh)
	var _t0 := Time.get_ticks_usec() if PropNet.prof_on else 0
	var err := AtomicFile.save_resource(mesh, path, ResourceSaver.FLAG_COMPRESS)
	if _t0 != 0:
		PropNet.prof_cache_save_calls += 1
		PropNet.prof_cache_save_usec += Time.get_ticks_usec() - _t0
	if err == OK:
		cache_saves += 1
		trust(path)
	else:
		push_warning("[ChunkDiskCache] Failed to save mesh to '%s': %d" % [path, err])


# ── Trusted files ─────────────────────────────────────────────────

## True when the cache file at [param path] is known good (see [constant TRUSTED_FILE]).
func is_trusted(path: String) -> bool:
	return _trusted.names.has(path.get_file())


func trust(path: String) -> void:
	_trusted.files[path.get_file()] = true
	if not _trusted.names.has(path.get_file()):
		_trusted.names[path.get_file()] = true
		_trusted.changed = true


## The file at [param path] failed its check: it is rebuilt, and trusted again once published.
func distrust(path: String) -> void:
	(_trusted.files as Dictionary).erase(path.get_file())
	if _trusted.names.erase(path.get_file()):
		_trusted.changed = true


## Write trusted.txt if it changed, at most every TRUSTED_SAVE_MS unless [param now].
func save_trusted(now: bool = false) -> void:
	if not _enabled or not _trusted.changed:
		return
	if not now and Time.get_ticks_msec() - int(_trusted.saved_at) < TRUSTED_SAVE_MS:
		return
	AtomicFile.write_string(_planet_dir + TRUSTED_FILE, "\n".join(PackedStringArray(_trusted.names.keys())))
	_trusted.changed = false
	_trusted.saved_at = Time.get_ticks_msec()


## The folder's list: the one already open on it, read from trusted.txt otherwise — empty when this cache
## has just cleared the folder.
func _load_trusted() -> void:
	if _trusted_lists.has(_planet_dir) and not _cleared:
		_trusted = _trusted_lists[_planet_dir]
		return
	var names: Dictionary = {}
	for name: String in FileAccess.get_file_as_string(_planet_dir + TRUSTED_FILE).split("\n", false):
		names[name] = true
	var files: Dictionary = {}
	for name: String in DirAccess.get_files_at(_planet_dir):
		if name.ends_with("_mesh.res"):
			files[name] = true
	_trusted = {"names": names, "changed": false, "saved_at": Time.get_ticks_msec(), "files": files}
	_trusted_lists[_planet_dir] = _trusted


## Metadata a cached mesh carries: its first vertex, which the load-time check
## (PlanetTerrain._cached_mesh_valid) compares to the live surface.
const FIRST_VERTEX_META := &"chunk_first_vertex"


## Record the first vertex on [param mesh] before it is saved, so that reading
## it back costs a metadata lookup instead of [method Mesh.surface_get_arrays],
## which copies every array of the surface — on the main thread, for each of the
## hundreds of chunks a fast flight reads back at once.
static func stamp_first_vertex(mesh: ArrayMesh) -> void:
	if mesh.has_meta(FIRST_VERTEX_META) or mesh.get_surface_count() == 0:
		return
	var verts: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	if not verts.is_empty():
		mesh.set_meta(FIRST_VERTEX_META, verts[0])


## The first vertex of a mesh, from its metadata, or from its arrays for a file
## written before the metadata existed; null when it has none.
static func first_vertex(mesh: ArrayMesh) -> Variant:
	if mesh.has_meta(FIRST_VERTEX_META):
		return mesh.get_meta(FIRST_VERTEX_META)
	if mesh.get_surface_count() == 0:
		return null
	var verts: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	return null if verts.is_empty() else verts[0]


# ── Collision shape cache (server) ────────────────────────────────

func has_collision(chunk_key: String, lod: int) -> bool:
	if not _enabled:
		return false
	return FileAccess.file_exists(_res_path(chunk_key, lod, "col"))


## Where the collision shape of (chunk_key, lod) lives: what a worker reads with [method read_collision].
func collision_path(chunk_key: String, lod: int) -> String:
	return _res_path(chunk_key, lod, "col")


## WORKER-SAFE: read the collision shape at [param path] (from [method collision_path]), null when the
## file is missing or holds anything else. No counter is touched, so it can run off the main thread: the
## server reads its cached chunks this way, 8-15 ms each that a zone change paid on the main thread five
## at a time (2026-11-07 measure). The caller counts the hit ([member cache_hits]) back on the main thread.
static func read_collision(path: String) -> ConcavePolygonShape3D:
	if not FileAccess.file_exists(path):
		return null
	return ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as ConcavePolygonShape3D


func load_collision(chunk_key: String, lod: int) -> ConcavePolygonShape3D:
	if not _enabled:
		return null
	var path := _res_path(chunk_key, lod, "col")
	if not FileAccess.file_exists(path):
		return null
	var _t0 := Time.get_ticks_usec() if PropNet.prof_on else 0
	var res := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if _t0 != 0:
		PropNet.prof_cache_load_calls += 1
		PropNet.prof_cache_load_usec += Time.get_ticks_usec() - _t0
	if res is ConcavePolygonShape3D:
		cache_hits += 1
		return res as ConcavePolygonShape3D
	push_warning("[ChunkDiskCache] Failed to load collision from '%s'" % path)
	return null


func save_collision(chunk_key: String, lod: int, shape: ConcavePolygonShape3D) -> void:
	if not _enabled:
		return
	var path := _res_path(chunk_key, lod, "col")
	var _t0 := Time.get_ticks_usec() if PropNet.prof_on else 0
	var err := AtomicFile.save_resource(shape, path, ResourceSaver.FLAG_COMPRESS)
	if _t0 != 0:
		PropNet.prof_cache_save_calls += 1
		PropNet.prof_cache_save_usec += Time.get_ticks_usec() - _t0
	if err == OK:
		cache_saves += 1
	else:
		push_warning("[ChunkDiskCache] Failed to save collision to '%s': %d" % [path, err])
