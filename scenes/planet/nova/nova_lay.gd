extends RefCounted
## NovaScatter.lay_chunk's ordinary layers laid in C# (NovaLayNative), for one laying of one chunk: the same objects, the same
## rows. A layer whose objects can stand on a landform, keep to a wall, turn to the wind or meet a road is only sieved there: the
## cells its other questions refuse are taken out, and lay_chunk asks the rest of those that stay.
## Used by one thread, as the zones it reads (NovaScatter.zone_context).

const NovaSites := preload("res://scenes/planet/nova/nova_sites.gd")

## False: the GDScript lays everything (the reference: tests).
static var use := true
static var _script: Script = null  # NovaLayNative
static var _tried := false
static var _mutex := Mutex.new()

var _native: RefCounted = null
var _asks := Asks.new()
var _sites := false  # a landform reaches the chunk
var _roads := false  # a road, a building or a village does


## What the C# asks back while it lays, as plain methods of an object: Godot hands it a lambda or a bound function empty.
class Asks:
	extends RefCounted
	var give: Callable
	var ground_at: Callable

	func tile(id: int) -> void:
		give.call(id)

	func ground(up: Vector3) -> float:
		return ground_at.call(up)

	## Lets go of the chunk's zones: the C# keeps this object until its next collection.
	func clear() -> void:
		give = Callable()
		ground_at = Callable()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_asks.clear()


## The chunk's laying in C#, null where the GDScript lays it all: [param zones] made without a body (tests), or an assembly without
## the class.
## [param fxy]: the chunk's place on its face (HEALPix.pix2face_xy).
static func begin(zones: Dictionary, fxy: Dictionary, ground: RefCounted) -> RefCounted:
	if not use or not zones.has("lay") or _usable() == null:
		return null
	var out := new()
	out._native = _script.new()
	out._native.Begin(fxy.face, fxy.ix, fxy.iy, ground.res, ground.grid, ground.center)
	if not (ground.fine as Array).is_empty():
		out._native.SetFine(ground.fine)
	var said: Array = zones["lay"]
	var asks: Asks = out._asks
	asks.give = said[2]
	asks.ground_at = zones.get("ground_at", Callable())
	out._native.SetZones(said[0], said[1], asks.tile, said[3], float(zones.get("ground_radius", 0.0)))
	out._native.SetCliffs(zones.get("shore"))
	out._sites = not (zones.get("sites", []) as Array).is_empty()
	for entry: Array in zones.get("sites", []):
		if entry[0] == NovaSites.CrackSite:
			out._native.SetHeaps(entry[1][5], NovaSites.CrackSite.PAST_TOE_M)
	# Beside a cutting's walls the script asks more of the wide objects (GradeBed.CutGround.near).
	var cut: GradeBed.CutGround = zones.get("cut")
	out._roads = zones.get("clearance") != null \
			or (not (ground.fine as Array).is_empty() and cut != null and not cut._lines().is_empty())
	if asks.ground_at.is_valid():
		out._native.SetGround(asks.ground)
	return out


## What zone_context tells begin: [the zones' C# (NovaSharesNative), the level of their tiles, how it is given a tile it lacks,
## whether every point the chunk's objects can ask lies in one same variant]. Null without the assembly. [param candidates]: the
## variants that can stand on the chunk, [param sure]: read from its tiles, not guessed from its grid.
static func said_of(data: PlanetData, nova: NovaBody, level: int, candidates: Dictionary, sure: bool) -> Variant:
	if _usable() == null:
		return null
	var tiles := PlanetChunk._new_nova_shares()
	if tiles == null or not tiles.has_method("SetTolerance"):
		return null
	tiles.SetTolerance(PlanetChunk.CLIP_EDGE_TOL_DEG)
	var give := func(tile: int) -> void:
		PlanetChunk._give_nova_tile(tiles, tile, PlanetChunk.nova_entries(nova, PlanetChunk.nova_zones_of(data, level, tile)))
	return [tiles, level, give, sure and candidates.size() == 1]


## Lays layer [param index] ([param d], of layer_descs) into [param out] on its [param cells] (chunk_cells), cut in [param blocks] a side of
## which those of [param mask]: null when it is laid whole, else the cells left to lay_chunk (its cell_rows).
func layer(d: Dictionary, index: int, cells: Dictionary, blocks: int, mask: int, solid_only: bool, out: Dictionary) -> Variant:
	var site := int(d.get("site", 0))
	if site != 0 and not _sites and not NovaSites.is_exclusion(site):
		return null
	# On the flat floor of a plateau's canal (#710) the grid's slope says nothing: lay_chunk decides.
	var cos_slope: float = -1.0 if NovaSites.id_of(site).begins_with("crack") else d.cos_slope
	var numbers := PackedFloat64Array([d.variant, d.seed, d.density, d.nside, cells.x0, cells.y0, cells.r, d.clump_cells, d.clump_share,
			blocks, d.scale_min, d.scale_max, d.sink, d.align, d.get("regular", 0.0), cos_slope, d.spill, d.get("slot", 0),
			float(bool(d.get("body_wide", false))), float(solid_only), float(NovaSites.id_of(site) == "crack/wall_foot")])
	var meshes: Array = d.meshes
	var reaches: PackedFloat32Array = d.reaches
	var solid_from: PackedFloat32Array = d.get("solid_scales", PackedFloat32Array())
	var models := PackedFloat64Array()
	for m in meshes.size():
		models.append_array(PackedFloat64Array([d.heights[m], reaches[m], solid_from[m] if solid_from.size() == meshes.size() else INF,
				meshes.find(meshes[m])]))
	if _roads or (site != 0 and _sites) or float(d.get("wall_cos", 0.0)) > 0.0 or float(d.get("wind_align", 0.0)) > 0.0:
		return _native.Sieve(numbers, models, mask)
	var laid: Array = _native.Lay(numbers, models, mask)
	var named: PackedInt32Array = laid[0]
	for k in laid.size() - 1:
		out[[meshes[named[2 * k]], named[2 * k + 1], float(d.view_limit), index]] = laid[k + 1]
	return null


## The C# class, null when it is not there.
static func _usable() -> Script:
	_mutex.lock()
	if not _tried:
		_tried = true
		_script = NativeScript.load_usable("res://scenes/planet/native/NovaLayNative.cs",
				["Begin", "SetFine", "SetZones", "SetCliffs", "SetHeaps", "SetGround", "Lay", "Sieve"])
	var script := _script
	_mutex.unlock()
	return script
