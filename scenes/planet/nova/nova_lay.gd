extends RefCounted
## NovaScatter.lay_chunk's ordinary layers laid in C# (NovaLayNative), for one laying of one chunk: the same objects, the same
## rows. A layer whose objects can stand on a landform the C# does not know (PLACES), keep to a wall, turn to the wind or meet a road
## is only sieved there: the cells its other questions refuse are taken out, and lay_chunk asks the rest of those that stay.
## Used by one thread, as the zones it reads (NovaScatter.zone_context).

const NovaSites := preload("res://scenes/planet/nova/nova_sites.gd")
const MassifSite := preload("res://scenes/planet/nova/sites/massif_site.gd")
const PlainHillSite := preload("res://scenes/planet/nova/sites/plain_hill_site.gd")
const Foliage := preload("res://scenes/planet/nova/foliage/foliage_library.gd")

## Where a point can stand among the landforms the C# knows, in its order (EarthSiteNative.Place, NovaLayNative.HillPlace).
const PLACES := ["", "massif/foot", "massif/slope", "massif/crest", "hill", "hill/top"]

## False: the GDScript lays everything (the reference: tests).
static var use := true
static var _scripts: Array[Script] = []  # NovaLayNative, EarthSiteNative
static var _tried := false
static var _mutex := Mutex.new()

var _native: RefCounted = null
var _asks := Asks.new()
var _sites := false  # a landform reaches the chunk
var _known := false  # the C# knows them all
var _roads := false  # a road, a building or a village does


## What the C# asks back while it lays, as plain methods of an object: Godot hands it a lambda or a bound function empty.
class Asks:
	extends RefCounted
	var give: Callable
	var lend: Callable
	var shore_x: Callable
	var ground_at: Callable
	var data: RefCounted = null  # the massifs' planet, and the level their records are read at
	var level := 0

	func tile(id: int) -> void:
		give.call(id)

	func shore_tiles(up: Vector3) -> RefCounted:
		return lend.call(up)

	func shore(up: Vector3) -> float:
		return shore_x.call(up)

	func ground(up: Vector3) -> float:
		return ground_at.call(up)

	## The ground's height (m) at [param d] and the mask of massif [param key] there.
	func node(d: Vector3, key: String) -> Vector2:
		return Vector2(data.ground_under_massif(d), MountainRelief.dm_massif_mask(data, d, key))

	## What MountainRelief.dm_massif_at reads of a tile, for EarthSiteNative.Begin.
	func massifs_of(id: int) -> Array:
		var outlines: Array = []
		var shapes: Array = []
		var keys := PackedStringArray()
		var lines := PackedFloat64Array()
		for z: MountainRelief.Zone in data.get_chunk_mountain_zones(level, id):
			var key := z.dm_key if z.dm != null else z.dm_hole_of
			if key == "":
				continue
			outlines.append(z.native)
			shapes.append(z.dm)
			keys.append(key)
			lines.append_array(PackedFloat64Array([z.earth.get("tree_m", INF), z.earth.get("snow_m", INF)]))
		var volcanoes := PackedFloat64Array()
		for v: VolcanoRelief.Volcano in data.get_chunk_volcanoes(level, id):
			volcanoes.append_array(PackedFloat64Array([v.c.x, v.c.y, v.c.z, v.reach_m()]))
		return [outlines, shapes, keys, lines, volcanoes]

	## Lets go of the chunk's zones: the C# keeps this object until its next collection.
	func clear() -> void:
		give = Callable()
		lend = Callable()
		shore_x = Callable()
		ground_at = Callable()
		data = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_asks.clear()


## The chunk's laying in C#, null where the GDScript lays it all: [param zones] made without a body (tests), or an assembly without
## the class.
## [param fxy]: the chunk's place on its face (HEALPix.pix2face_xy).
static func begin(zones: Dictionary, fxy: Dictionary, ground: RefCounted) -> RefCounted:
	if not use or not zones.has("lay") or _usable().is_empty():
		return null
	var out := new()
	out._native = _scripts[0].new()
	out._native.Begin(fxy.face, fxy.ix, fxy.iy, ground.res, ground.grid, ground.center)
	if not (ground.fine as Array).is_empty():
		out._native.SetFine(ground.fine)
	var said: Array = zones["lay"]
	var asks: Asks = out._asks
	asks.give = said[2]
	asks.lend = said[4]
	asks.shore_x = zones.get("shore_x", Callable())
	asks.ground_at = zones.get("ground_at", Callable())
	out._native.SetZones(said[0], said[1], asks.tile, said[3], float(zones.get("ground_radius", 0.0)))
	out._native.SetSea(float(zones.get("sea_radius", 0.0)), asks.shore_x.is_valid(), asks.shore, asks.lend.is_valid(), asks.shore_tiles)
	out._native.SetWater(zones.get("shore"), zones.get("river"))
	var sites: Array = zones.get("sites", [])
	out._sites = not sites.is_empty()
	out._known = out._tell_sites(sites)
	for entry: Array in sites:
		if entry[0] == NovaSites.CrackSite:
			out._native.SetHeaps(entry[1][5], NovaSites.CrackSite.PAST_TOE_M)
	# Beside a cutting's walls the script asks more of the wide objects (GradeBed.CutGround.near).
	var cut: GradeBed.CutGround = zones.get("cut")
	out._roads = zones.get("clearance") != null \
			or (not (ground.fine as Array).is_empty() and cut != null and not cut._lines().is_empty())
	if asks.ground_at.is_valid():
		out._native.SetGround(asks.ground)
	return out


## Gives the C# the landforms [param sites] (NovaSites.chunk_context): false when it does not know one of them.
func _tell_sites(sites: Array) -> bool:
	var massifs: RefCounted = null
	var hills: Array = []
	for entry: Array in sites:
		if entry[0] == MassifSite and entry[1] is MassifSite.EarthSite:
			massifs = _earth(entry[1])
		elif entry[0] == PlainHillSite:
			hills = entry[1][0]
		else:
			return false
	_native.SetSites(massifs, hills)
	return true


## [param site] in C# (EarthSiteNative).
func _earth(site: MassifSite.EarthSite) -> RefCounted:
	var out: RefCounted = _scripts[1].new()
	_asks.data = site.data
	_asks.level = mini(int(site.data.export_nside), MountainRelief.DM_MASK_NSIDE)
	out.Begin(site.data.radius, _asks.level, _asks.massifs_of, _asks.node)
	if not site._several:
		var alone := site._alone
		out.SetAlone(alone.native, alone.dm, alone.dm_key, float(alone.earth.tree_m), float(alone.earth.snow_m))
	return out


## What zone_context tells begin: [the zones' C# (NovaSharesNative), the level of their tiles, how it is given a tile it lacks, whether
## every point the chunk's objects can ask lies in one same variant, what lends it the tiles that tell the distance to the sea]. Null
## without the assembly. [param candidates]: the variants that
## can stand on the chunk, [param sure]: read from its tiles, not guessed from its grid.
static func said_of(data: PlanetData, nova: NovaBody, level: int, candidates: Dictionary, sure: bool) -> Variant:
	if _usable().is_empty():
		return null
	var tiles := PlanetChunk._new_nova_shares()
	if tiles == null or not tiles.has_method("SetTolerance"):
		return null
	tiles.SetTolerance(PlanetChunk.CLIP_EDGE_TOL_DEG)
	var give := func(tile: int) -> void:
		PlanetChunk._give_nova_tile(tiles, tile, PlanetChunk.nova_entries(nova, PlanetChunk.nova_zones_of(data, level, tile)))
	return [tiles, level, give, sure and candidates.size() == 1, _shore_tiles(data) if data.shore_on() else Callable()]


## The tiles PlanetData.shore_distance_sampler reads, lent to the C#: direction -> their TileFrameNative, that direction's own read.
static func _shore_tiles(data: PlanetData) -> Callable:
	var held: Array = []  # made at the first question: most chunks never ask
	return func(dir: Vector3) -> RefCounted:
		if held.is_empty():
			held.append(data.make_tile_frame())
		var frame: PlanetData.TileFrame = held[0]
		if frame.native != null:
			data._base_height_for_direction(dir, -1, -1, Vector2i(-1, -1), null, data.export_nside, frame)
			data._shore_slope(dir, data.export_nside, frame)
		return frame.native


## Lays layer [param index] ([param d], of layer_descs) into [param out] on its [param cells] (chunk_cells), cut in [param blocks] a side of
## which those of [param mask]: null when it is laid whole, else the cells left to lay_chunk (its cell_rows).
func layer(d: Dictionary, index: int, cells: Dictionary, blocks: int, mask: int, solid_only: bool, out: Dictionary) -> Variant:
	var site := int(d.get("site", 0))
	if site != 0 and not _sites and not NovaSites.is_exclusion(site):
		return null
	var keeps := -1
	if site != 0 and _sites:
		keeps = 0
		for k in PLACES.size():
			keeps |= int(NovaSites.keeps(site, PLACES[k])) << k
	# On the flat floor of a plateau's canal (#710) the grid's slope says nothing: lay_chunk decides.
	var cos_slope: float = -1.0 if NovaSites.id_of(site).begins_with("crack") else d.cos_slope
	var numbers := PackedFloat64Array([d.variant, d.seed, d.get("clump_seed", d.seed), d.density, d.nside, cells.x0, cells.y0, cells.r,
			d.clump_cells, d.clump_share, blocks, d.scale_min, d.scale_max, d.sink, d.align, d.get("regular", 0.0),
			d.get("shore_min", 0.0), d.get("shore_max", 0.0), d.get("bank_min", 0.0), d.get("bank_max", 0.0),
			d.get("bank_coarse", 0.0), d.get("bank_face", 0.0),
			cos_slope, d.spill, d.get("slot", 0), float(bool(d.get("body_wide", false))), float(solid_only), keeps,
			float(site == NovaSites.SCREE), float(bool(d.get("on_massif", false))), d.view_m, float(bool(d.get("carpet", false))),
			float(NovaSites.id_of(site) == "crack/wall_foot")])
	var meshes: Array = d.meshes
	var reaches: PackedFloat32Array = d.reaches
	var solid_from: PackedFloat32Array = d.get("solid_scales", PackedFloat32Array())
	var sheets: PackedFloat32Array = d.get("sheets", PackedFloat32Array())
	var models := PackedFloat64Array()
	for m in meshes.size():
		var size := (meshes[m] as Mesh).get_aabb().size
		models.append_array(PackedFloat64Array([d.heights[m], reaches[m], solid_from[m] if solid_from.size() == meshes.size() else INF,
				sheets[m] if m < sheets.size() else 0.0, float((meshes[m] as Mesh).has_meta(Foliage.PLANT_META)), meshes.find(meshes[m]),
				maxf(size.x, size.z)]))
	if site == NovaSites.TOWER or _roads or (site != 0 and _sites and not _known) or float(d.get("wall_cos", 0.0)) > 0.0 \
			or float(d.get("wind_align", 0.0)) > 0.0:
		return _native.Sieve(numbers, models, mask)
	var laid: Array = _native.Lay(numbers, models, mask)
	var named: PackedInt32Array = laid[0]
	for k in laid.size() - 1:
		var key := [meshes[named[3 * k]], named[3 * k + 1], float(d.view_limit), index]
		if named[3 * k + 2] != 0:
			key.append(true)
		out[key] = laid[k + 1]
	return null


## The two C# classes, [] when one is not there.
static func _usable() -> Array[Script]:
	_mutex.lock()
	if not _tried:
		_tried = true
		var made: Array[Script] = [
			NativeScript.load_usable("res://scenes/planet/native/NovaLayNative.cs",
					["Begin", "SetFine", "SetZones", "SetSea", "SetWater", "SetSites", "SetHeaps", "SetGround", "Lay", "Sieve"]),
			NativeScript.load_usable("res://scenes/planet/native/EarthSiteNative.cs", ["Begin", "SetAlone"])]
		if not made.has(null):
			_scripts = made
	var scripts := _scripts
	_mutex.unlock()
	return scripts
