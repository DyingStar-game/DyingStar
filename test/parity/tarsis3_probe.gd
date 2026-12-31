extends Node
## The ground of tarsis_3 as the server collides with it against the ground the client draws, place by place, headless:
## the terrain chunk under each place with its canal walls and what fell from them, its plateau's and its canyon's blocks, and
## the fine tiles of the massifs, volcanoes and shore cliffs around it (DmFineField). For each place:
##   [parity]  vertical rays over the chunk, physics minus drawing (m), and what only one of the two has;
##   [cost]    what the server's shape and the client's mesh cost (ms, alone on their thread);
##   [hash]    a fingerprint of the collision's faces, bit for bit: the same line on Linux and on Windows, or the ground
##             differs from one machine to the other;
##   [drawn]   how high (m) what a player sees stands at 25 spots round the place, for tarsis3_server_probe.tscn to hold
##             the real server against (expect=this file).
##
##     godot --headless --path . res://test/parity/tarsis3_probe.tscn -- places=name:lon,lat;name:lon,lat [only=hash] [ring=1] [out=file]
## [dump=folder]: the faces themselves, a file each, to measure a difference.

const HeadlessPlanet := preload("res://tools/planettech/headless_planet.gd")
const CanalWalls := preload("res://scenes/planet/canal_walls.gd")
const CanalTalus := preload("res://scenes/planet/canal_talus.gd")
const PlateauBlocks := preload("res://scenes/planet/plateau_blocks.gd")
const CanyonBlocks := preload("res://scenes/planet/canyon_blocks.gd")

const PLANET := "tarsis_3"
## Rays a side of a chunk.
const RAYS := 48
## The furthest (m) the other surface is looked for around a place.
const FAR_OFF_M := 12.0
## A slope one stands on: the cosine of 45 degrees.
const WALK_COS := 0.707
## How far (m) round a place its fine tiles are looked at: about a chunk.
const FINE_REACH_M := 400.0
## The spots round a place, SPOTS a side, this far (m) apart.
const SPOTS := 5
const SPOT_M := 9.0

var _client: PlanetData
var _server: PlanetData
var _out: FileAccess
var _dump := ""
var _profile := false
## What is drawn round the place: [origin, TriangleMesh] of its chunks, then of each relief's fine tiles.
var _shown: Array[Array] = []


func _ready() -> void:
	_run.call_deferred()


func say(text: String) -> void:
	print(text)
	if _out != null:
		_out.store_line(text)
		_out.flush()


func _run() -> void:
	var args := {}
	for a: String in OS.get_cmdline_user_args():
		var at := a.find("=")
		args[a if at < 0 else a.substr(0, at)] = "" if at < 0 else a.substr(at + 1)
	if args.has("out"):
		_out = FileAccess.open(str(args.out), FileAccess.WRITE)
	_dump = str(args.get("dump", ""))
	_profile = args.has("profile")
	var t0 := Time.get_ticks_msec()
	_client = _planet(false)
	_server = _planet(true)
	say("[start] %s %s, %s, relief %s, modifiers %s, both sides in %.1f s" % [PLANET, OS.get_environment("DS_TILE_CHANNEL"), OS.get_name(),
			_server.chunk_data_version, _server.populate_fingerprint().substr(0, 12), (Time.get_ticks_msec() - t0) / 1000.0])
	var places := str(args.get("places", ""))
	if args.has("lines"):
		places += ";" + _lines(int(args.lines))
	say("[ground] %s" % ground_of(_server))
	say("[maths] %s" % _maths())
	var hash_only := str(args.get("only", "")) == "hash"
	var ring := int(args.get("ring", "0"))
	for spec: String in places.split(";", false):
		var name := spec.get_slice(":", 0)
		var nside := 1 << _server.max_quadtree_depth
		var dir := dir_of(spec.get_slice(":", 1), nside)
		_shown.clear()
		var seen := {}
		for y in range(-ring, ring + 1):
			for x in range(-ring, ring + 1):
				var axes: Array = Planet.local_axes(dir)
				var side := HEALPix.pixel_side_length(nside, _server.radius)
				var d := (dir + ((axes[0] as Vector3) * x + (axes[1] as Vector3) * y) * side / _server.radius).normalized()
				var ipix := HEALPix.vec2pix_nest(nside, d)
				if seen.has(ipix):
					continue
				seen[ipix] = true
				await _place(name, nside, ipix, hash_only)
		await _fine(name, dir, hash_only)
		if not _shown.is_empty():
			say("[drawn] %s: %s" % [name, " ".join(spots(dir, _client.radius).map(_drawn_at))])
	say("[end] %.1f s" % ((Time.get_ticks_msec() - t0) / 1000.0))
	get_tree().quit()


## Computes the railways and graded roads as the game does when the published bake is out of date (minutes), once: both sides then
## read them. Returns a place in the middle of [param many] of them.
func _lines(many: int) -> String:
	var t0 := Time.get_ticks_msec()
	_server.warm_bridge_plans()
	_server.warm_grade_profiles()
	_server.flush_grade_profiles()
	for table: String in ["_grade_profiles", "_grade_spans", "_grade_plans", "_grade_excl", "_grade_built"]:
		_client.set(table, _server.get(table))
	var profiles := _server.known_grade_profiles()
	var fids := profiles.keys()
	fids.sort()
	var all := PackedByteArray()
	for fid: int in fids:
		all.append_array(var_to_bytes([fid, profiles[fid]]))
		say("[line] %d %s" % [fid, _digest(var_to_bytes(profiles[fid]))])
	say("[hash] lines: %d, %s, still to come %s" % [fids.size(), _digest(all), _server.grade_profiles_incomplete()])
	say("[lines] in %.0f s" % ((Time.get_ticks_msec() - t0) / 1000.0))
	var out := PackedStringArray()
	var lines := _server._whole_profiled_lines().filter(func(r: Dictionary) -> bool: return profiles.has(int(r.get("feature_id", -1))))
	for k in mini(many, lines.size()):
		@warning_ignore("integer_division")
		var line: Dictionary = lines[k * lines.size() / many]
		var cum: PackedFloat64Array = line["_cum_lengths"]
		var dir := GradeGeom.dir_at(line["centerline"], cum, 0.5 * (cum[0] + cum[-1]))
		out.append("line_%d:#%d" % [int(line["feature_id"]), HEALPix.vec2pix_nest(1 << _server.max_quadtree_depth, dir)])
	return ";".join(out)


## What the ground of [param data] is made of, as the chunk cache's key names it: the same here and on the real server.
static func ground_of(data: PlanetData) -> String:
	return " ".join([data.mountain_fingerprint(), data.dm_volcano_signature(), data.dune_signature(), data.dm_massif_signature(),
			data.shore_signature(), data.pack_canyon_signature(), data.crack_exclusion_fingerprint(), data.road_fingerprint(),
			data.crack_noise().fingerprint(), data.nova_relief.fingerprint() if data.nova_relief != null else ""])


## The direction of a place: "lon,lat", or "#pixel" for a chunk of [param nside].
static func dir_of(place: String, nside: int) -> Vector3:
	if place.begins_with("#"):
		return HEALPix.pix2vec_nest(nside, int(place.substr(1)))
	return HEALPix.lonlat2vec(float(place.get_slice(",", 0)), float(place.get_slice(",", 1)))


## The directions of the spots round [param dir], on a planet of [param radius] metres.
static func spots(dir: Vector3, radius: float) -> Array:
	var axes: Array = Planet.local_axes(dir)
	var out := []
	for j in SPOTS:
		for i in SPOTS:
			var by := (Vector2(i, j) - Vector2.ONE * 0.5 * (SPOTS - 1)) * SPOT_M / radius
			out.append((dir + (axes[0] as Vector3) * by.x + (axes[1] as Vector3) * by.y).normalized())
	return out


## How high (m, a text) the uppermost thing drawn stands in direction [param dir], "-" for nothing.
func _drawn_at(dir: Vector3) -> String:
	var best := -INF
	for one: Array in _shown:
		var hit: Dictionary = one[1].intersect_ray(dir * (_client.radius + 12000.0) - (one[0] as Vector3), -dir)
		if not hit.is_empty():
			best = maxf(best, ((hit.position as Vector3) + (one[0] as Vector3)).length() - _client.radius)
	return "%.3f" % best if best > -INF else "-"


## The planet as PlanetTerrain.initialize prepares it on one side (_nova_setup, without the material).
func _planet(server: bool) -> PlanetData:
	var data := HeadlessPlanet.planet_data(PLANET)
	data.apply_chunk_manifest()
	data.remote_source = RemoteTileSource.for_planet(PLANET)
	data.attach_remote_modifiers()
	data.far_tier_res = 0 if server else data.chunk_resolution
	data.normal_probe_m = 0.0 if server else PlanetTerrain.NORMAL_PROBE_M
	data.lod_morph = not server and PlanetTerrain.lod_morph_enabled
	var body := NovaBody.open_body(PLANET)
	data.nova_relief = body
	body.fingerprint()  # reads the relief its variants set, as the cache's key does in the game: without it, 3.5 m off on the plains
	if not server:
		data.nova = body
	HeadlessPlanet.prepare_ground(data, PLANET)
	data.warm_mountains()
	data.warm_fumaroles()
	return data


## What this machine's own sines and angles give on a few thousand values: the engine's, whose last bit is the C library's.
func _maths() -> String:
	var got := {"sin": PackedFloat64Array(), "cos": PackedFloat64Array(), "atan2": PackedFloat64Array(), "asin": PackedFloat64Array(),
			"pow": PackedFloat64Array(), "exp": PackedFloat64Array()}
	got.portable = PackedFloat64Array()
	for k in 20000:
		var x := float(k) * 0.000731 - 7.3
		got.portable.append_array([PortableMath.sine(x), PortableMath.cosine(x), PortableMath.arc_tangent2(x, 3.1 - x * 0.375),
				PortableMath.arc_sine(x / 7.5), PortableMath.power(absf(x) + 0.0078125, 1.7)])
		got.sin.append(sin(x))
		got.cos.append(cos(x))
		got.atan2.append(atan2(x, 3.1 - x * 0.37))
		got.asin.append(asin(x / 7.4))
		got.pow.append(pow(absf(x) + 0.01, 1.7))
		got.exp.append(exp(x))
	var out := PackedStringArray()
	for what: String in got:
		out.append("%s %s" % [what, _digest(got[what].to_byte_array())])
	return ", ".join(out)


static func _digest(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode().substr(0, 8)


func _wait_tiles(data: PlanetData, nside: int, ipix: int) -> bool:
	var t0 := Time.get_ticks_msec()
	while not TileResidency.request_chunk_tiles(data, nside, ipix):
		if Time.get_ticks_msec() - t0 > 120000:
			return false
		await get_tree().create_timer(0.1).timeout
	return true


func _place(name: String, nside: int, ipix: int, hash_only: bool) -> void:
	if not await _wait_tiles(_server, nside, ipix) or not await _wait_tiles(_client, nside, ipix):
		say("[parity] %s n%d/%d: tiles never came" % [name, nside, ipix])
		return
	var res := _server.collision_col_res_for(nside)
	_server.climb_reset()
	var t := Time.get_ticks_usec()
	var shape := PlanetChunk.generate_collision_shape_healpix(_server, nside, ipix, res)
	var ms_server := (Time.get_ticks_usec() - t) / 1000.0
	var faces := shape.get_faces()
	@warning_ignore("integer_division")
	say("[hash] %s chunk %d: %d faces %s, provisional %d" % [name, ipix, faces.size() / 3,
			_print_of(faces, "%s chunk %d" % [name, ipix]), int(shape.get_meta("provisional_climbs", 0))])
	if hash_only:
		return
	ms_server = minf(ms_server, _time_shape(nside, ipix, res))
	# The same without a canyon's blocks, without the plateau's, then without the canals' relief either: what each adds.
	var kept := [PlateauBlocks.native_script(), CanalWalls.native_script(), CanyonBlocks.native_script()]
	CanyonBlocks._script = null
	var ms_no_canyon := _time_shape(nside, ipix, res)
	var bare_faces := PlanetChunk.generate_collision_shape_healpix(_server, nside, ipix, res).get_faces().size()
	PlateauBlocks._script = null
	var ms_no_blocks := _time_shape(nside, ipix, res)
	CanalWalls._script = null
	var ms_bare := _time_shape(nside, ipix, res)
	PlateauBlocks._script = kept[0]
	CanalWalls._script = kept[1]
	CanyonBlocks._script = kept[2]
	var spent := {}
	_parts.clear()
	var drawn := _drawn_chunk(nside, ipix, spent)
	@warning_ignore("integer_division")
	say(("[cost] %s chunk %d: server shape %.1f ms (ground %.1f, canal walls %.1f, blocks %.1f, a canyon's %.1f), %d faces "
			+ "(a canyon's blocks %d) | client mesh %.1f ms, walls %.1f ms, %d blocks %.1f ms") % [name, ipix, ms_server, ms_bare,
			ms_no_blocks - ms_bare, ms_no_canyon - ms_no_blocks, ms_server - ms_no_canyon, faces.size() / 3,
			(faces.size() - bare_faces) / 3, spent.mesh, spent.walls, spent.count, spent.blocks])
	# A block or a wall of the next chunk hangs over this one: all of them together, on this one's ground.
	var centre := _centre(nside, ipix)
	var met := faces.duplicate()
	for other: int in HEALPix.get_neighbors_nest(nside, ipix).values():
		if other < 0 or not await _wait_tiles(_server, nside, other) or not await _wait_tiles(_client, nside, other):
			continue
		var by := _centre(nside, other) - centre
		_add_moved(met, PlanetChunk.generate_collision_shape_healpix(_server, nside, other, res).get_faces(), by)
		_from = drawn.size() / 3
		_add_moved(drawn, _drawn_chunk(nside, other, {}), by)
	_from = 0
	var pair := _meshes(met, drawn)
	_shown.append([centre, pair[1]])
	_compare("%s chunk %d" % [name, ipix], pair, centre, HEALPix.pixel_side_length(nside, _client.radius) * 0.5)


func _centre(nside: int, ipix: int) -> Vector3:
	return PlanetChunk.snap_to_f32(HEALPix.pix2vec_nest(nside, ipix) * _client.radius)


## Where each part of what is drawn begins (face number), in order, and the first face of the chunk being added.
var _parts: Array[Array] = []
var _from := 0


func _part_of(face: int) -> String:
	var found := "?"
	for p: Array in _parts:
		if p[0] <= face:
			found = p[1]
	return found


## All the client draws of a finest chunk seen from close, three corners a triangle, from its centre; [param spent]: what each part cost.
func _drawn_chunk(nside: int, ipix: int, spent: Dictionary) -> PackedVector3Array:
	var t := Time.get_ticks_usec()
	var centre := _centre(nside, ipix)
	var mesh := PlanetChunk.generate_mesh_healpix(_client, nside, ipix, _client.get_resolution_for_lod(0), centre)
	spent.mesh = (Time.get_ticks_usec() - t) / 1000.0
	spent.walls = 0.0
	spent.blocks = 0.0
	spent.count = 0
	var out := PackedVector3Array()
	_parts.append([_from, "ground of %d" % ipix])
	for surface in mesh.get_surface_count():
		_add(out, mesh.surface_get_arrays(surface))
	if mesh.has_meta(CanalWalls.META) and CanalWalls.native_script() != null:
		t = Time.get_ticks_usec()
		var a: Array = CanalWalls.native_script().new().Build(mesh.get_meta(CanalWalls.META), centre, 1.0, _client.radius,
				_client.crack_noise().native, _client.crack_spacing_m, _client.terrain_vertex_spacing_m(), true)
		spent.walls = (Time.get_ticks_usec() - t) / 1000.0
		_parts.append([_from + out.size() / 3, "walls of %d" % ipix])
		_add_native(out, a)
	if mesh.has_meta(CanalTalus.META):
		var heap: Dictionary = mesh.get_meta(CanalTalus.META)
		_parts.append([_from + out.size() / 3, "heap of %d" % ipix])
		_add_native(out, CanalTalus.native_for(_client, centre, _client.terrain_vertex_spacing_m()).Build(heap.tris, heap.points,
				heap.shares, heap.tints, heap.res, 1.0, true, []))
	if mesh.has_meta(CanyonBlocks.META) and CanyonBlocks.native_script() != null:
		var pack: PackedFloat32Array = mesh.get_meta(CanyonBlocks.META)
		var standing := PackedInt32Array()
		for g: Dictionary in CanyonBlocks._grouped(pack, NovaClearance.for_chunk(_client, nside, ipix), centre):
			standing.append_array(g.of)
		_parts.append([_from + out.size() / 3, "canyon blocks of %d" % ipix])
		_add_native(out, CanyonBlocks.native_script().new().Mesh(pack, mesh.get_meta(CanyonBlocks.LOOK_META), standing, 0))
	var work: RefCounted = PlateauBlocks.prepare(mesh, _client, nside, ipix, centre)
	if work == null:
		return out
	while not work.done():
		OS.delay_msec(1)
	var laid: Array = work.result()
	var of := PackedInt32Array()
	for b: Dictionary in laid[1]:
		of.append(b.i)
	spent.count = of.size()
	if not of.is_empty():
		t = Time.get_ticks_usec()
		_parts.append([_from + out.size() / 3, "blocks of %d" % ipix])
		_add_native(out, laid[0].Mesh(of, 0, true))
		spent.blocks = (Time.get_ticks_usec() - t) / 1000.0
	return out


## The least of three builds (ms).
func _time_shape(nside: int, ipix: int, res: int) -> float:
	var least := INF
	for k in 3:
		var t := Time.get_ticks_usec()
		PlanetChunk.generate_collision_shape_healpix(_server, nside, ipix, res)
		least = minf(least, (Time.get_ticks_usec() - t) / 1000.0)
	return least


## The fine tiles (DmFineField) of every massif, volcano, chain and shore within a chunk's reach of [param dir]. What stands on a
## tile may be seated in another (the great crystals): all the tiles together are compared, not each with its own drawing.
func _fine(name: String, dir: Vector3, hash_only: bool) -> void:
	var theirs := _reliefs(_client, dir)
	var t := Time.get_ticks_usec()
	var ours := _reliefs(_server, dir)
	var ms_reliefs := (Time.get_ticks_usec() - t) / 1000.0
	for rel: DmFineField.Relief in ours:
		var drawn_by: DmFineField.Relief = null
		for other: DmFineField.Relief in theirs:
			if other.key == rel.key:
				drawn_by = other
		t = Time.get_ticks_usec()
		var tiles := DmFineField.tiles_near(rel, dir, FINE_REACH_M)
		var ms_near := (Time.get_ticks_usec() - t) / 1000.0
		var tries := 0
		while rel.unanswered and tries < 100:
			rel.unanswered = false
			await get_tree().create_timer(0.1).timeout
			tiles = DmFineField.tiles_near(rel, dir, FINE_REACH_M)
			tries += 1
		if tries > 0:
			say("[late] %s %s: its outline was still downloading, asked %d times" % [name, rel.key, tries])
		if tiles.is_empty() or drawn_by == null:
			continue
		for at: Vector2i in tiles:
			for side: DmFineField.Relief in [rel, drawn_by]:
				var asked := 0
				while not DmFineField.data_here(side, at.x * DmFineField.TILE_M, at.y * DmFineField.TILE_M, DmFineField.TILE_M):
					asked += 1
					if asked > 1200:
						say("[late] %s %s tile %d,%d: its data never came" % [name, side.key, at.x, at.y])
						break
					await get_tree().create_timer(0.1).timeout
		if _profile:
			_profile_tile(name, rel, tiles[0])
			continue
		var home := rel.origin_of(tiles[0].x * DmFineField.TILE_M, tiles[0].y * DmFineField.TILE_M)
		var met := PackedVector3Array()
		var ms_server := 0.0
		var most := 0.0
		for at: Vector2i in tiles:
			t = Time.get_ticks_usec()
			_server.climb_reset()
			var shape := DmFineField.collision_shape(rel, at.x, at.y)
			var ms := (Time.get_ticks_usec() - t) / 1000.0
			ms_server += ms
			most = maxf(most, ms)
			var faces := shape.get_faces()
			var label := "%s %s tile %d,%d" % [name, rel.key, at.x, at.y]
			@warning_ignore("integer_division")
			say("[hash] %s: %d faces %s, provisional %d" % [label, faces.size() / 3, _print_of(faces, label), _server.climb_count()])
			_add_moved(met, faces, rel.origin_of(at.x * DmFineField.TILE_M, at.y * DmFineField.TILE_M) - home)
		if hash_only:
			continue
		var drawn := PackedVector3Array()
		var crystals := 0
		var ms_client := 0.0
		var wide := int(ceil(1400.0 / DmFineField.TILE_M)) if rel.crystals != null else 0
		var asked := {}
		for at: Vector2i in tiles:
			for y in range(at.y - wide, at.y + wide + 1):
				for x in range(at.x - wide, at.x + wide + 1):
					var one := Vector2i(x, y)
					if asked.has(one) or (wide > 0 and not tiles.has(one) and not drawn_by.touches(x * DmFineField.TILE_M,
							y * DmFineField.TILE_M, DmFineField.TILE_M)):
						continue
					asked[one] = true
					t = Time.get_ticks_usec()
					var parts := _drawn_tile(drawn_by, one)
					if tiles.has(one):
						ms_client += (Time.get_ticks_usec() - t) / 1000.0
						drawn.append_array(_moved(parts[0], drawn_by, one, home))
					crystals += (parts[1] as PackedVector3Array).size()
					drawn.append_array(_moved(parts[1], drawn_by, one, home))
		@warning_ignore("integer_division")
		say(("[cost] %s %s: %d tiles, server %.1f ms each (%.1f the longest), %d faces in all, list %.1f + %.1f ms | "
				+ "client %.1f ms each, %d faces of crystals") % [
				name, rel.key, tiles.size(), ms_server / tiles.size(), most, met.size() / 3, ms_reliefs, ms_near, ms_client / tiles.size(),
				crystals / 3])
		# What leans in from the tiles around: theirs to carry, on the server too.
		for at: Vector2i in asked:
			if tiles.has(at) or not tiles.any(func(own: Vector2i) -> bool: return maxi(absi(own.x - at.x), absi(own.y - at.y)) == 1):
				continue
			_add_moved(met, DmFineField.collision_shape(rel, at.x, at.y).get_faces(),
					rel.origin_of(at.x * DmFineField.TILE_M, at.y * DmFineField.TILE_M) - home)
		_parts.assign([[0, "tile"]])
		var pair := _meshes(met, drawn)
		_shown.append([home, pair[1]])
		for at: Vector2i in tiles:
			_compare("%s %s tile %d,%d" % [name, rel.key, at.x, at.y], pair, home, DmFineField.TILE_M * 0.5,
					rel.origin_of((at.x + 0.5) * DmFineField.TILE_M, (at.y + 0.5) * DmFineField.TILE_M))


## Where the time of a fine tile's collision goes (ms, the least of five), its 49 readings of the ground part by part.
func _profile_tile(name: String, rel: DmFineField.Relief, at: Vector2i) -> void:
	var data := rel.data
	var side := DmFineField.TILE_M
	var dirs: Array[Vector3] = []
	for j in 7:
		for i in 7:
			dirs.append(rel.dir_at((at.x + (i - 1) * 0.25) * side, (at.y + (j - 1) * 0.25) * side))
	var nside := data.export_nside
	var some := DmFineField.collision_shape(rel, at.x, at.y).get_faces()
	var parts := {
		"whole tile": func() -> void: DmFineField.collision_shape(rel, at.x, at.y),
		"crystals near": func() -> void:
			if rel.crystals != null:
				rel.crystals.any_in(at.x * side, at.y * side, (at.x + 1) * side, (at.y + 1) * side),
		"arrays": func() -> void:
			DmFineField.tile_arrays(rel, at.x * side, at.y * side, side, DmFineField.COLLISION_PITCH_M, false, rel.crystals != null),
		"faces given": func() -> void:
			ConcavePolygonShape3D.new().set_faces(some),
		"ground by frame": func() -> void:
			var frame := rel.ground_frame()
			for j in 7:
				for i in 7:
					rel.ground((at.x + (i - 1) * 0.25) * side, (at.y + (j - 1) * 0.25) * side, frame),
		"ground": func() -> void:
			for d in dirs:
				data.sample_height_for_direction(d),
		"ground, no cracks": func() -> void:
			for d in dirs:
				data.sample_height_for_direction(d, -1, -1, Vector2i(-1, -1), null, -1, null, 0.0, CrackCarve.NONE),
		"base height": func() -> void:
			for d in dirs:
				data._base_height_for_direction(d, -1, -1, Vector2i(-1, -1), null, -1, null),
		"mountains": func() -> void:
			for d in dirs:
				data._mountain_offset(d, null, 0.0),
		"rock": func() -> void:
			for d in dirs:
				data._rock_offset(d, null, 0.0, 0.0),
		"dunes": func() -> void:
			for d in dirs:
				data._dune_offset(d, 0.0),
		"pixel": func() -> void:
			for d in dirs:
				HEALPix.vec2pix_nest(nside, d),
		"mask": func() -> void:
			for d in dirs:
				MountainRelief.dm_massif_mask(data, d, rel.zone_key),
	}
	for part: String in parts:
		var least := INF
		var first := 0.0
		for k in 5:
			var t := Time.get_ticks_usec()
			(parts[part] as Callable).call()
			var ms := (Time.get_ticks_usec() - t) / 1000.0
			least = minf(least, ms)
			if k == 0:
				first = ms
		say("[profile] %s %s tile %d,%d: %s %.2f ms (%.2f the first time)" % [name, rel.key, at.x, at.y, part, least, first])


## [the ground, the crystals] the client draws on a tile, three corners a triangle, from the tile's own origin.
func _drawn_tile(rel: DmFineField.Relief, at: Vector2i) -> Array:
	var side := DmFineField.TILE_M
	var arr := DmFineField.tile_arrays(rel, at.x * side, at.y * side, side, float(DmFineField.LEVELS[-1][1]), true)
	var ground := PackedVector3Array()
	_add_native(ground, arr)
	if rel.shore and rel.native.has_method("BuildWallCollision"):
		ground.append_array(rel.native.BuildWallCollision(rel.data.radius, at.x * side, at.y * side, side,
				DmFineField.SHORE_WALL_COLLISION_PITCH_M, rel.origin_of(at.x * side, at.y * side)))
	var crystals := PackedVector3Array()
	if arr.size() > 5 and not (arr[5] as Array).is_empty():
		_add_native(crystals, arr[5])
	return [ground, crystals]


static func _moved(faces: PackedVector3Array, rel: DmFineField.Relief, at: Vector2i, home: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	_add_moved(out, faces, rel.origin_of(at.x * DmFineField.TILE_M, at.y * DmFineField.TILE_M) - home)
	return out


static func _add_moved(out: PackedVector3Array, faces: PackedVector3Array, by: Vector3) -> void:
	out.append_array(Transform3D(Basis(), by) * faces)


static func _reliefs(data: PlanetData, dir: Vector3) -> Array[DmFineField.Relief]:
	var out: Array[DmFineField.Relief] = []
	if data.has_shores():
		for i in data.shores_near(dir, 600.0):
			out.append(DmFineField.relief_of_shore(data, i))
	var tile := HEALPix.vec2pix_nest(data.export_nside, dir)
	for v: Variant in data.get_chunk_volcanoes(data.export_nside, tile):
		out.append(DmFineField.relief_of_volcano(data, v))
	for r: Variant in data.get_chunk_ridges(data.export_nside, tile):
		out.append(DmFineField.relief_of_chain(data, r))
	for z: Variant in data.get_chunk_mountain_zones(data.export_nside, tile):
		out.append(DmFineField.relief_of_massif(data, z))
	return out.filter(func(r: Variant) -> bool: return r != null)


static func _add(out: PackedVector3Array, arrays: Array) -> void:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i: int in arrays[Mesh.ARRAY_INDEX]:
		out.append(verts[i])


static func _add_native(out: PackedVector3Array, a: Array) -> void:
	var verts: PackedVector3Array = a[0]
	for i: int in a[2]:
		out.append(verts[i])


func _print_of(faces: PackedVector3Array, label: String) -> String:
	if _dump != "":
		var f := FileAccess.open(_dump.path_join(label.replace(" ", "_").replace(",", "_") + ".bin"), FileAccess.WRITE)
		f.store_buffer(faces.to_byte_array())
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	if not faces.is_empty():
		ctx.update(faces.to_byte_array())
	return ctx.finish().hex_encode().substr(0, 16)


## [what is met, what is drawn, the box of both]: TriangleMesh or null.
static func _meshes(faces: PackedVector3Array, drawn: PackedVector3Array) -> Array:
	var out := [null, null, AABB()]
	var box := AABB((faces if not faces.is_empty() else drawn)[0], Vector3.ZERO)
	var both := [faces, drawn]
	for k in 2:
		var one: PackedVector3Array = both[k]
		if one.is_empty():
			continue
		out[k] = TriangleMesh.new()
		out[k].create_from_faces(one)
		for v in one:
			box = box.expand(v)
	out[2] = box
	return out


## Vertical rays on [param half] metres either side of the middle, what is met against what is drawn, both from [param origin].
func _compare(label: String, pair: Array, origin: Vector3, half: float, middle := Vector3.INF) -> void:
	var up := (origin if middle == Vector3.INF else middle).normalized()
	var axes: Array = Planet.local_axes(up)
	var off := Vector3.ZERO if middle == Vector3.INF else middle - origin
	var solid: TriangleMesh = pair[0]
	var shown: TriangleMesh = pair[1]
	var has_solid := solid != null
	var has_shown := shown != null
	var box: AABB = pair[2]
	var top := box.get_center().dot(up) + box.size.length()
	var gaps: Array[float] = []
	var afoot: Array[float] = []
	var off_drawn: Array[float] = []
	var off_solid: Array[float] = []
	var only_solid := 0
	var only_shown := 0
	var worst := 0.0
	var where := Vector2.ZERO
	var far := {}
	for j in RAYS:
		for i in RAYS:
			var x := (float(i) + 0.5) / RAYS * 2.0 - 1.0
			var y := (float(j) + 0.5) / RAYS * 2.0 - 1.0
			var flat := off + ((axes[0] as Vector3) * x + (axes[1] as Vector3) * y) * half
			var from := flat - up * flat.dot(up) + up * top
			var a := solid.intersect_ray(from, -up) if has_solid else {}
			var b := shown.intersect_ray(from, -up) if has_shown else {}
			if a.is_empty() and b.is_empty():
				continue
			if b.is_empty():
				only_solid += 1
			elif a.is_empty():
				only_shown += 1
			else:
				gaps.append(((a.position as Vector3) - (b.position as Vector3)).dot(up))
				if absf((a.normal as Vector3).dot(up)) > WALK_COS and absf((b.normal as Vector3).dot(up)) > WALK_COS:
					afoot.append(absf(gaps[-1]))
			# How far the place where one is met stands from the other's surface, whichever way: on a wall a ray from above
			# tells tens of metres for a few centimetres.
			if not a.is_empty() and has_shown:
				var d := _off(shown, a.position, absf(gaps[-1]) if not b.is_empty() else INF)
				off_drawn.append(d)
				if d > worst:
					worst = d
					where = Vector2(x, y) * half
			if not b.is_empty() and has_solid:
				off_solid.append(_off(solid, b.position, absf(gaps[-1]) if not a.is_empty() else INF))
				if off_solid[-1] > 3.0:
					var part := _part_of(b.face_index)
					var seen: Array = far.get_or_add(part, [0, []])
					seen[0] += 1
					if seen[1].size() < 5:
						seen[1].append("(%.0f, %.0f) %+.0f m" % [x * half, y * half, gaps[-1] if not a.is_empty() else INF])
	gaps.sort()
	afoot.sort()
	off_drawn.sort()
	off_solid.sort()
	if gaps.is_empty():
		say("[parity] %s: no common ray, only physics %d, only drawn %d" % [label, only_solid, only_shown])
		return
	say(("[parity] %s: %d rays, height median %+.3f m, 5-95%% %+.3f to %+.3f; underfoot (%d) %s; what is met stands off what is "
			+ "drawn by %s, worst %.2f at (%.0f, %.0f); what is drawn off what is met by %s; only physics %d, only drawn %d") % [
			label, gaps.size(), _share(gaps, 0.5), _share(gaps, 0.05), _share(gaps, 0.95), afoot.size(), _shares(afoot),
			_shares(off_drawn), worst, where.x, where.y, _shares(off_solid), only_solid, only_shown])
	for part: String in far:
		say("[far] %s: %d of the %s drawn over 3 m from anything met: %s" % [label, far[part][0], part, ", ".join(far[part][1])])


static func _share(sorted: Array[float], at: float) -> float:
	return sorted[mini(int(sorted.size() * at), sorted.size() - 1)] if not sorted.is_empty() else 0.0


static func _shares(sorted: Array[float]) -> String:
	return "%.2f / %.2f / %.2f / %.2f m (50, 90, 99, 100 %%)" % [_share(sorted, 0.5), _share(sorted, 0.9), _share(sorted, 0.99),
			_share(sorted, 1.0)]


## How far (m, FAR_OFF_M at most) [param at] is from [param mesh], looked for along 26 ways; [param known]: no further than that.
static func _off(mesh: TriangleMesh, at: Vector3, known: float) -> float:
	var least := minf(known, FAR_OFF_M)
	for x in range(-1, 2):
		for y in range(-1, 2):
			for z in range(-1, 2):
				if x == 0 and y == 0 and z == 0:
					continue
				if least < 0.01:
					return least
				# From a little behind: a surface it stands on is not met from itself.
				var way := Vector3(x, y, z).normalized()
				var hit := mesh.intersect_segment(at - way * 0.05, at + way * least)
				if not hit.is_empty():
					least = minf(least, (hit.position as Vector3).distance_to(at))
	return least
