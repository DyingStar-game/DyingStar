@tool
extends RefCounted
## What a Dying Mountain massif is where it stands on a corundum plateau: giant crystals of the plateau's own rock, in its own
## colours (DmCrystalNative). This gives them the plateau under them, read once a site on a lattice of the massif's plane: the
## mask, whether the ground there wears the corundum's rock, its height and its colours. One a massif and a body, shared by the
## drawn tiles, the server's collision and the chunks around its foot. Any thread.

const NATIVE := "res://scenes/planet/native/DmCrystalNative.cs"
## The lattice's step (m): the mask, the ground and the colours are smooth at that size.
const STEP_M := 512.0
## How deep in the rock (m) a crystal's foot takes its colour (RockImpurity), as the plateau's blocks do (PlateauBlocks).
const DEEP_M := 120.0
## Numbers of a site (DmCrystalNative.SiteNumbers).
const NUMBERS := 10

static var _script: Script
static var _tried := false
static var _mutex := Mutex.new()

var data: PlanetData
var key := ""
var native: RefCounted
var c := Vector3.UP
var east := Vector3.RIGHT
var north := Vector3.FORWARD


## The crystals of the massif of [param zone] on [param data]'s body; null where no ground wears the corundum's rock.
static func of(planet_data: PlanetData, zone: MountainRelief.Zone) -> RefCounted:
	if zone == null or zone.dm == null or not planet_data.corundum_default_biome or _body_of(planet_data) == null:
		return null
	_mutex.lock()
	if not _tried:
		_tried = true
		_script = NativeScript.load_usable(NATIVE, ["Configure", "Missing", "Pixels", "Known", "Put", "Any", "BuildDrawnTile",
				"BuildCollision", "Holds", "Climbs", "Over"])
	var found: RefCounted = planet_data.massif_crystals.get(zone.dm_key)
	if found == null and _script != null:
		found = new()
		found.data = planet_data
		found.key = zone.dm_key
		found.c = zone.dm.Centre()
		found.east = zone.dm.East()
		found.north = zone.dm.North()
		found.native = _script.new()
		found.native.Configure(found.c, planet_data.radius, zone.dm_height_m, maxf(zone.prm.wavelength_m, 200.0), zone.prm.seed,
				zone.prm.feather_m, STEP_M)
		planet_data.massif_crystals[zone.dm_key] = found
	_mutex.unlock()
	return found


static func _body_of(planet_data: PlanetData) -> NovaBody:
	return planet_data.nova if planet_data.nova != null else planet_data.nova_relief


## The crystals whose massif comes near the ground at those directions (a chunk's), its plateau read there.
static func near(planet_data: PlanetData, dirs: PackedVector3Array) -> Array[RefCounted]:
	var out: Array[RefCounted] = []
	if dirs.is_empty() or not planet_data.mountains_active() or not planet_data.corundum_default_biome:
		return out
	var level := mini(planet_data.export_nside, MountainRelief.DM_MASK_NSIDE)
	@warning_ignore("integer_division")
	var tile := HEALPix.vec2pix_nest(level, dirs[dirs.size() / 2])
	for zone: MountainRelief.Zone in planet_data.get_chunk_mountain_zones(level, tile):
		var one := of(planet_data, zone)
		if one == null or out.has(one):
			continue
		var b: PackedFloat64Array = one.native.Bounds(dirs)
		if one.any_in(b[0], b[1], b[2], b[3], STEP_M):
			out.append(one)
	return out


## Reads the plateau under the rectangle and [param m] metres around it (what reaches into it). Is there corundum in it, or near
## enough to change the massif there?
func any_in(x0: float, y0: float, x1: float, y1: float, m: float = native.Around(true)) -> bool:
	x0 -= m
	y0 -= m
	x1 += m
	y1 += m
	var sites: PackedInt32Array = native.Missing(x0, y0, x1, y1)
	if not sites.is_empty():
		_read(sites)
	var past := maxf(m - native.Around(false), 0.0)
	return native.Any(x0 + past, y0 + past, x1 - past, y1 - past)


## Is there corundum under the massif at direction [param d]?
func any_at(d: Vector3) -> bool:
	var b: PackedFloat64Array = native.Bounds(PackedVector3Array([d]))
	return any_in(b[0], b[1], b[2], b[3], 0.0) and native.On(d)


## A site read from data still downloading stands as it is until that data is here: read again by every tile, those sites
## took more of a worker than the tiles themselves.
func _read(asked: PackedInt32Array) -> void:
	var known := {}
	var sites := PackedInt32Array()
	for k in range(0, asked.size(), 2):
		var at_site := (c + (east * asked[k] + north * asked[k + 1]) * STEP_M / data.radius).normalized()
		var on := HEALPix.vec2pix_nest(data.export_nside, at_site)
		if not known.has(on):
			known[on] = _here(on)
		if known[on] or not native.Known(asked[k], asked[k + 1]):
			sites.append(asked[k])
			sites.append(asked[k + 1])
	@warning_ignore("integer_division")
	var count := sites.size() / 2
	if count == 0:
		return
	var out := PackedFloat64Array()
	var ready := PackedByteArray()
	out.resize(count * NUMBERS)
	ready.resize(count)
	var body := _body_of(data)
	var colours := data.nova != null
	var plateau: BiomeDefinition = data.get_biome_by_type(ArideDesertCorundumPlateauTerrain.BIOME_TYPE)
	var wears := {}
	for k in count:
		var d := (c + (east * sites[2 * k] + north * sites[2 * k + 1]) * STEP_M / data.radius).normalized()
		var tile := HEALPix.vec2pix_nest(data.export_nside, d)
		ready[k] = 1 if known[tile] else 0
		var at := k * NUMBERS
		out[at] = MountainRelief.dm_massif_mask(data, d, key)
		var zone := data.first_zone_at(d)
		var id := body.variant_id_for_zone(zone)
		if not wears.has(id):
			wears[id] = NovaScatter.wears_corundum(body, id, data.corundum_default_rock)
		var h := data.sample_height_for_direction(d)
		out[at + 1] = 1.0 if wears[id] else 0.0
		out[at + 2] = id
		out[at + 3] = h
		if not colours or not wears[id]:
			continue
		var light := PlanetChunk.road_ground_tint(data, d, zone, plateau, h)
		var deep := PlanetChunk.road_ground_tint(data, d, zone, plateau, h, DEEP_M)
		out[at + 4] = light.r
		out[at + 5] = light.g
		out[at + 6] = light.b
		out[at + 7] = deep.r
		out[at + 8] = deep.g
		out[at + 9] = deep.b
	native.Put(sites, out, ready)


## Is export tile [param tile] here whole: its zones, its heights, and the massifs' outlines, on a coarser tile? Of that one
## the heights are nobody's to ask for: with them, its sites were never known for good.
func _here(tile: int) -> bool:
	var coarse := tile
	var level := data.export_nside
	while level > MountainRelief.DM_MASK_NSIDE:
		level >>= 1
		coarse >>= 2
	var tiles: Array[Vector2i] = [Vector2i(tile, data.export_nside), Vector2i(coarse, level)]
	return TileResidency.modifiers_ready(data, tiles) and TileResidency.tile_available(data, tile, data.export_nside)
