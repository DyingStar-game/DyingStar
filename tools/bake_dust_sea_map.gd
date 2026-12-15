extends Node
## Bake the colour of the rock under a planet's dust sea (DustSeaMap) into <chunks dir>/dust_sea_map.bin,
## published as body <planet>.dust.
##
## Why: the map is 32 768 ground readings spread over the whole planet, minutes of a core. Every player's game
## paid them, again at each build and each modifier pack. It only depends on the planet's published data and on
## the biomes, so it is computed once here and downloaded.
##
## Run it after an export that changes the ground's look (biomes, massifs, volcanoes, elevation) or a change of the
## biomes' or Nova's colours. A map baked from older data is still used by the game, which says so in its log.
##
##   godot --headless --path . res://tools/bake_dust_sea_map.tscn -- --planet=tarsis_3
## Several planets: --planet=a,b. Without --planet, every planet whose atmosphere holds a dust sea.
## --fetchers=N sets the parallel tile downloads (default 48).
## --tile-channel=CHANNEL reads that channel (StreamChannel): unstable right after an export.
## --log=PATH writes the progress there instead of user://dust_sea_bake.log (the QGIS plugin follows it).
## --no-publish leaves the bake local: the caller publishes it (the QGIS plugin, from its own export folder).

const HeadlessPlanet := preload("res://tools/planettech/headless_planet.gd")

var _fetchers := 48
## stdout is buffered through the observability bridge: the progress goes to a file too, line by line.
var _log: FileAccess = null
var _log_path := "user://dust_sea_bake.log"
var _publish_bake := true


func _say(t: String) -> void:
	if _log == null:
		_log = FileAccess.open(_log_path, FileAccess.WRITE)
	if _log != null:
		_log.store_line(t)
		_log.flush()
	print(t)


func _err(t: String) -> void:
	_say("ERROR " + t)
	printerr(t)


func _ready() -> void:
	var planets := PackedStringArray()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--planet="):
			for p in a.trim_prefix("--planet=").split(",", false):
				planets.append(p.strip_edges())
		elif a.begins_with("--fetchers="):
			_fetchers = maxi(int(a.trim_prefix("--fetchers=")), 1)
		elif a.begins_with("--log="):
			_log_path = a.trim_prefix("--log=")
		elif a == "--no-publish":
			_publish_bake = false
	if planets.is_empty():
		for p: String in HeadlessPlanet.planet_scenes():
			if has_dust_sea(HeadlessPlanet.planet_data(p)):
				planets.append(p)
	var failed := 0
	for p in planets:
		if not _bake(p):
			failed += 1
	_say("[DustSeaBake] done — %d planet(s), %d failed" % [planets.size(), failed])
	get_tree().quit(1 if failed else 0)


## Does [param data]'s atmosphere hold a dust sea (DustSea.wanted's rule)?
static func has_dust_sea(data: PlanetData) -> bool:
	var profile: AtmosphereProfile = data.atmosphere_profile if data != null else null
	return profile != null and profile.haze_top > profile.haze_bottom


## Prepares [param data] as PlanetTerrain.initialize does for a client. False without a tile service.
func _open(data: PlanetData, planet: String) -> bool:
	data.apply_chunk_manifest()
	data.remote_source = RemoteTileSource.for_planet(planet)
	data.attach_remote_modifiers()
	if data.remote_source == null or data.remote_modifiers == null:
		_err("[DustSeaBake] %s: the tile service does not serve its elevation and modifiers on channel %s (client.ini)"
				% [planet, StreamChannel.configured_name()])
		return false
	HeadlessPlanet.hold_tiles(data)
	# What one sees is Nova's textures where it dresses the ground (GroundLook.colour_at).
	if NovaBody.is_enabled_for(planet):
		var nova := NovaBody.open_body(planet)
		nova.build_material(data.terrain_material)
		nova.join_textures()
		data.nova_relief = nova
		data.nova = nova
	HeadlessPlanet.prepare_ground(data, planet)
	data.warm_mountains()
	data.warm_fumaroles()
	data.has_lava()
	data.has_relief_biomes()
	return true


func _bake(planet: String) -> bool:
	var t_start := Time.get_ticks_msec()
	_say("[DustSeaBake] === %s ===" % planet)
	var data := HeadlessPlanet.planet_data(planet)
	if data == null:
		_err("[DustSeaBake] %s: no planet scene with a PlanetData under %s" % [planet, HeadlessPlanet.SCENES_DIR])
		return false
	if not has_dust_sea(data):
		_say("[DustSeaBake] %s: no dust sea — nothing to bake" % planet)
		return true
	if not _open(data, planet):
		return false
	var baked := _bake_open(data, t_start)
	HeadlessPlanet.release_tiles(data)
	data.remote_source.stop()
	return baked


func _bake_open(data: PlanetData, t_start: int) -> bool:
	var planet := data.planet_name
	# The tiles under every texel first: a ground reading takes what is there, and would answer with a coarser
	# relief, or without the zones, for a tile still on its way.
	var tiles := {}
	for j in DustSeaMap.HEIGHT:
		for i in DustSeaMap.WIDTH:
			tiles[HEALPix.vec2pix_nest(data.export_nside, DustSeaMap.direction_of(i, j))] = true
	_say("[DustSeaBake] %s: %d export tile(s) under the map" % [planet, tiles.size()])
	if not _fetch(data, data.remote_source, tiles, true) \
			or not _fetch(data, data.remote_modifiers.source, tiles, false):
		return false
	var around := _tiles_around_pending(data, tiles.keys())
	if not around.is_empty() and not _fetch(data, data.remote_modifiers.source, around, false):
		return false
	if not HeadlessPlanet.wait_tiles(data, tiles, "[DustSeaBake] %s" % planet, _say, _err):
		return false

	var texels := _build(data)
	var path := data._chunk_base_path() + "/" + DustSeaMap.BAKE_FILE
	var source := DustSeaMap.source_of(data)
	var bytes := DustSeaMap.encode_bake(texels, source)
	if not AtomicFile.write_buffer(path, bytes):
		_err("[DustSeaBake] %s: cannot write %s" % [planet, path])
		return false
	# Read back through the game's own reader.
	var back := DustSeaMap.decode_bake(FileAccess.get_file_as_bytes(path))
	if back.is_empty() or back.source != source:
		_err("[DustSeaBake] %s: %s does not read back" % [planet, path])
		return false
	_say("[DustSeaBake] %s: %s — map baked, %.1f KiB, %d s in all (%s)"
			% [planet, path, bytes.size() / 1024.0, (Time.get_ticks_msec() - t_start) / 1000, source])
	if _publish_bake:
		_publish(path)
	return true


## The tiles of [param src] a reading at [param tiles] needs (HeadlessPlanet.fetch_chains). False when some could
## not be had.
func _fetch(data: PlanetData, src: RemoteTileSource, tiles: Dictionary, finest_only: bool) -> bool:
	var t0 := Time.get_ticks_msec()
	var got := HeadlessPlanet.fetch_chains(src, data.export_nside, tiles.keys(), _fetchers, finest_only)
	_say("[DustSeaBake] %s: %d tile(s) present after download (%d s)"
			% [src.planet, int(got.wanted) - int(got.missing), (Time.get_ticks_msec() - t0) / 1000])
	if int(got.missing) > 0:
		_err("[DustSeaBake] %s: %d tile(s) could not be downloaded" % [src.planet, got.missing])
	return int(got.missing) == 0


## The tiles round those of [param tiles] that still wait for one: the dunes and the canyon lines of a tile read
## its neighbours too (PlanetData.modifiers_pending_at). Shared between the cores: the answer decodes the tile.
func _tiles_around_pending(data: PlanetData, tiles: Array) -> Dictionary:
	var pending: Array = []
	pending.resize(tiles.size())
	var task := WorkerThreadPool.add_group_task(func(i: int) -> void:
		pending[i] = data.modifiers_pending_at(int(tiles[i]), data.export_nside),
		tiles.size(), -1, true, "dust sea map pending tiles")
	WorkerThreadPool.wait_for_group_task_completion(task)
	var around := {}
	for i in tiles.size():
		if pending[i]:
			for side: Variant in HEALPix.get_neighbors_nest(data.export_nside, int(tiles[i])).values():
				if int(side) >= 0:
					around[int(side)] = true
	return around


## DustSeaMap's texels, its rows shared between the cores (DustSeaMap.build_row, the game's own rule).
func _build(data: PlanetData) -> PackedFloat32Array:
	var t0 := Time.get_ticks_msec()
	var colour := func(d: Vector3) -> Color:
		return GroundLook.colour_at(data, d, WeatherSky.BLOW_FALLBACK_COLOUR)
	colour.call(Vector3.UP)  # a lazily built cache is built here, not raced on the workers
	var job := DustSeaMap.JobResult.new()
	var rows: Array = []
	rows.resize(DustSeaMap.HEIGHT)
	var task := WorkerThreadPool.add_group_task(func(j: int) -> void:
		var row := PackedFloat32Array()
		row.resize(DustSeaMap.WIDTH * DustSeaMap.HEIGHT * 3)
		DustSeaMap.build_row(row, j, colour, job)
		rows[j] = row.slice(j * DustSeaMap.WIDTH * 3, (j + 1) * DustSeaMap.WIDTH * 3),
		DustSeaMap.HEIGHT, -1, true, "dust sea map bake")
	var next_report := t0 + 10000
	while not WorkerThreadPool.is_group_task_completed(task):
		# A texture's image read from a worker is answered when this thread flushes the RenderingServer.
		RenderingServer.force_sync()
		OS.delay_msec(5)
		if Time.get_ticks_msec() < next_report:
			continue
		next_report += 10000
		_say("[DustSeaBake]   %d/%d row(s) — %d s" % [WorkerThreadPool.get_group_processed_element_count(task),
				DustSeaMap.HEIGHT, (Time.get_ticks_msec() - t0) / 1000])
	WorkerThreadPool.wait_for_group_task_completion(task)
	var texels := PackedFloat32Array()
	for row: PackedFloat32Array in rows:
		texels.append_array(row)
	_say("[DustSeaBake] %s: %d ground colour(s) read in %d s"
			% [data.planet_name, DustSeaMap.WIDTH * DustSeaMap.HEIGHT, (Time.get_ticks_msec() - t0) / 1000])
	return texels


## Hand the bake to the tile service (publish_remote.py, in the background). Without a target configured the
## script says so and nothing is sent.
func _publish(path: String) -> void:
	var script := ProjectSettings.globalize_path("res://tools/planettech/publish/publish_remote.py")
	var out: Array = []
	OS.execute("python3", [script, ProjectSettings.globalize_path(path), "--background"], out, true)
	for line: Variant in out:
		_say("[DustSeaBake] %s" % str(line).strip_edges())
