extends RefCounted
## A planet for a headless tool: its scene's PlanetData, and the elevation tiles it reads,
## fetched before it samples — in parallel, the published ancestors of the pruned ones, then a
## wait until every one is readable. Shared by tools/bake_grade_profiles.gd,
## tools/bake_dust_sea_map.gd and tools/planettech/terrain_dem.gd. Static only:
##   const HeadlessPlanet := preload("res://tools/planettech/headless_planet.gd")

const SCENES_DIR := "res://scenes/systems"


## Planet scenes under SCENES_DIR (recursively), by planet name.
static func planet_scenes() -> Dictionary:
	var out := {}
	var dirs: Array[String] = [SCENES_DIR]
	while not dirs.is_empty():
		var d: String = dirs.pop_back()
		for sub in DirAccess.get_directories_at(d):
			dirs.append(d.path_join(sub))
		for f in DirAccess.get_files_at(d):
			if f.ends_with(".tscn"):
				out[f.get_basename()] = d.path_join(f)
	return out


## The planet's own PlanetData, as its scene configures it — read from the
## PackedScene state, nothing instantiated. null when no scene has one.
static func planet_data(planet: String) -> PlanetData:
	var path: String = planet_scenes().get(planet, "")
	if path == "":
		return null
	var ps := load(path) as PackedScene
	if ps == null:
		return null
	var st := ps.get_state()
	for ni in st.get_node_count():
		for pi in st.get_node_property_count(ni):
			if st.get_node_property_name(ni, pi) == &"planet_data":
				var res: Variant = st.get_node_property_value(ni, pi)
				if res is PlanetData:
					return (res as PlanetData).duplicate(true)
	return null


## The ground PlanetTerrain.initialize prepares before the cache key and the first chunk, in its order: the pack's
## canyon lines, the POI spheres the crack network spares (the dunes keep off them too), the dune fields,
## the shore cliffs. Without it the sampler lays none of them, and the line bake's key (grade_bake_key) does not see them.
static func prepare_ground(data: PlanetData, planet: String) -> void:
	data.prepare_pack_canyons()
	data.set_crack_exclusions(PlanetTerrain.poi_crack_exclusions(planet))
	data.prepare_dunes()
	data.prepare_shores()


## Keep every tile on disk until [method release_tiles]: the cache's budget is a player's, and a bake reads more of a
## planet than it holds. Call it once the planet's sources are open, before anything is downloaded.
static func hold_tiles(data: PlanetData) -> void:
	for src in _cached_sources(data):
		src.lru.hold()


## The bake has read its tiles: the cache goes back under its budget.
static func release_tiles(data: PlanetData) -> void:
	for src in _cached_sources(data):
		src.lru.release()


static func _cached_sources(data: PlanetData) -> Array[RemoteTileSource]:
	var out: Array[RemoteTileSource] = []
	if data.remote_source != null and data.remote_source.lru != null:
		out.append(data.remote_source)
	if data.remote_modifiers != null and data.remote_modifiers.source.lru != null:
		out.append(data.remote_modifiers.source)
	return out


## Download [param tiles] (level [param nside], the export level by default) with
## [param fetchers] connections of their own: RemoteTileSource.fetch_now shares one connection
## per source, so one source per fetcher. Returns how many are on disk afterwards.
static func fetch_parallel(data: PlanetData, tiles: Array, fetchers: int, nside: int = -1) -> int:
	var srcs := _sources(data, fetchers)
	var ns := nside if nside > 0 else data.export_nside
	var n_src := srcs.size()
	var task := WorkerThreadPool.add_group_task(func(k: int) -> void:
		var src: RemoteTileSource = srcs[k]
		var i := k
		while i < tiles.size():
			src.fetch_now(ns, int(tiles[i]))
			i += n_src,
		n_src, n_src, true, "tool tile fetch")
	WorkerThreadPool.wait_for_group_task_completion(task)
	var present := 0
	for t in tiles:
		if FileAccess.file_exists(data.remote_source.tile_cache_path(ns, int(t))):
			present += 1
	return present


## A tile the service pruned is read on its finest PUBLISHED ancestor
## (TileResidency.tile_available). The game learns the presence maps and
## fetches those ancestors on the source's own thread; a tool may block:
## the maps are read here, on the planet's source (so its presence_of()
## knows them afterwards), and the ancestors fetched in parallel.
## Returns how many ancestors were fetched.
static func fetch_ancestors(data: PlanetData, tiles: Array, fetchers: int,
		nside: int = -1) -> int:
	var src := data.remote_source
	var level := nside if nside > 0 else data.export_nside
	var ancestors := {}
	for t in tiles:
		var ns := level
		var ip := int(t)
		while ns >= data.export_nside_min:
			if src.has_tile(ns, ip):
				if ns != level:
					ancestors[Vector2i(ns, ip)] = true
				break
			ns >>= 1
			ip >>= 2
	var keys: Array = ancestors.keys()
	if keys.is_empty():
		return 0
	var srcs := _sources(data, fetchers)
	var n_src := srcs.size()
	var task := WorkerThreadPool.add_group_task(func(k: int) -> void:
		var f: RemoteTileSource = srcs[k]
		var i := k
		while i < keys.size():
			var a: Vector2i = keys[i]
			f.fetch_now(a.x, a.y)
			i += n_src,
		n_src, n_src, true, "tool ancestor fetch")
	WorkerThreadPool.wait_for_group_task_completion(task)
	return keys.size()


## Everything readings spread over the whole planet need of [param src]: the tiles it publishes at
## [param tiles] (level [param nside]) and over them, up to its coarsest level. With [param finest_only] a chain
## stops at its first published tile, all an elevation is read from (a pruned tile climbs to it); without, every
## level of it, as biome zones are inherited from the coarser tiles (PlanetData.populate_zones_at).
## Each presence map is asked once, shared between the [param fetchers] connections: they are not kept on disk, and
## fetch_parallel asks each of them once per connection, then fetch_ancestors again, one after the other.
## Returns {"wanted": published tiles, "missing": those that could not be had}.
static func fetch_chains(src: RemoteTileSource, nside: int, tiles: Array, fetchers: int,
		finest_only: bool) -> Dictionary:
	var srcs: Array = []
	for k in fetchers:
		var s := RemoteTileSource.new()
		if s.open_planet(src.base_url, src.planet):
			s.lru = src.lru  # what it downloads counts in the planet's cache
			srcs.append(s)
	if srcs.is_empty():
		srcs.append(src)
	var wanted: Array = []
	var level := {}
	for t: Variant in tiles:
		level[int(t)] = true
	var ns := nside
	while ns >= src.nside_min and not level.is_empty():
		if src.serves(ns):
			_learn_presence(src, srcs, ns, level.keys())
		var parents := {}
		for ip: int in level:
			var published := src.has_tile(ns, ip)
			if published:
				wanted.append(Vector2i(ns, ip))
			if not (published and finest_only):
				parents[ip >> 2] = true
		level = parents
		ns >>= 1
	for s: RemoteTileSource in srcs:
		if s != src:
			s._present = src._present.duplicate()
	var missing := wanted
	for attempt in 4:
		if attempt > 0:
			OS.delay_msec(5000)  # a failed tile is refused for a while (RemoteTileSource.retry_delays_ms)
		_share(srcs, missing, func(s: RemoteTileSource, t: Vector2i) -> void: s.fetch_now(t.x, t.y))
		missing = missing.filter(func(t: Vector2i) -> bool:
			return not FileAccess.file_exists(src.tile_cache_path(t.x, t.y)))
		if missing.is_empty():
			break
	return {"wanted": wanted.size(), "missing": missing.size()}


## The presence maps of the shards holding [param ipixes] at level [param ns], each asked by one of
## [param srcs] and given to [param src].
static func _learn_presence(src: RemoteTileSource, srcs: Array, ns: int, ipixes: Array) -> void:
	var shards := {}
	for ip: int in ipixes:
		@warning_ignore("integer_division")
		var shard := ip / src.shard_tiles
		if not src._present.has("n%d/f%d" % [ns, shard]):
			shards[shard] = ip
	_share(srcs, shards.values(), func(s: RemoteTileSource, ip: int) -> void: s.has_tile(ns, ip))
	src._mutex.lock()
	for s: RemoteTileSource in srcs:
		if s != src:
			src._present.merge(s._present)
	src._mutex.unlock()


## [param work] called with (source, item) for every item, each source on a thread of its own: they spend their
## time waiting for the network, and the WorkerThreadPool has no more workers than cores.
static func _share(srcs: Array, items: Array, work: Callable) -> void:
	var n := srcs.size()
	var threads: Array[Thread] = []
	for k in mini(n, items.size()):
		var thread := Thread.new()
		thread.start(func() -> void:
			for i in range(k, items.size(), n):
				work.call(srcs[k], items[i]))
		threads.append(thread)
	for thread: Thread in threads:
		thread.wait_to_finish()


## Wait until every tile of [param tiles] (export ipix -> true) is readable — pruned tiles
## climb to their finest published ancestor, which the source fetches on its own thread once
## PlanetData._grade_tiles_missing has queued it. False when one never can, or after
## [param timeout_ms] without a single tile arriving: a long line (the 42 000 km ring) asks
## thousands, which take minutes but keep coming. [param what] names the job in the messages;
## [param say] and [param err] print a line.
static func wait_tiles(data: PlanetData, tiles: Dictionary, what: String, say: Callable,
		err: Callable, timeout_ms: int = 60000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	var next_report := 0
	var fewest := -1
	while true:
		var state := data._grade_tiles_missing(tiles)
		var missing := int(state["missing"])
		if missing == 0:
			return true
		var progress := fewest < 0 or missing < fewest
		if Time.get_ticks_msec() >= next_report:
			_report(data, tiles, what, missing, say)
			next_report = Time.get_ticks_msec() + 10000
		# From here, not from before the report: over a whole planet it takes longer than the timeout, and the
		# wait gave up without having looked a second time.
		if progress:
			fewest = missing
			deadline = Time.get_ticks_msec() + timeout_ms
		if bool(state["hopeless"]):
			err.call("%s: %d tile(s) can never be read" % [what, missing])
			return false
		if Time.get_ticks_msec() > deadline:
			err.call("%s: %d tile(s) still missing, none arrived in %d s"
					% [what, missing, timeout_ms / 1000])
			return false
		OS.delay_msec(500)
	return false


static func _report(data: PlanetData, tiles: Dictionary, what: String, missing: int,
		say: Callable) -> void:
	var hist := {}
	for ipix: int in tiles:
		if data._grade_tile_available(ipix):
			continue
		var st := TileResidency.finest_published_ancestor_state(data, ipix, data.export_nside)
		hist[st] = int(hist.get(st, 0)) + 1
	var src := data.remote_source
	for ipix: int in tiles:
		if data._grade_tile_available(ipix):
			continue
		var chain := ""
		var ns := data.export_nside
		var ip := ipix
		while ns >= data.export_nside_min:
			chain += " n%d/%d:p%d,f%d" % [ns, ip, src.presence_of(ns, ip),
					int(not data.load_chunk_floats(ip, ns).is_empty())]
			ns >>= 1
			ip >>= 2
		say.call("  first missing tile chain:%s" % chain)
		break
	say.call("%s: waiting for %d tile(s) — states %s — source queue %d, fetched %d, failed %d"
			% [what, missing, str(hist), int(src.queue_stats()["queued"]),
			src.stat_fetched, src.stat_failed])


## [param fetchers] sources of their own on the configured service, or the planet's.
static func _sources(data: PlanetData, fetchers: int) -> Array:
	var base := RemoteTileSource.configured_base_url(data.planet_name)
	var srcs: Array = []
	for k in fetchers:
		var s := RemoteTileSource.new()
		if s.open_planet(base, data.planet_name):
			s.lru = data.remote_source.lru  # what it downloads counts in the planet's cache
			srcs.append(s)
	if srcs.is_empty():
		srcs.append(data.remote_source)
	return srcs
