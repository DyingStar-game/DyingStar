class_name DmFineField
extends Node3D
## The fine mesh of one Dying Mountain relief — a volcano (DmVolcanNative), a mountain chain (DmChainNative) or a
## massif (DmMassifNative); dunes give their own height function the same way — laid over the 25 m terrain.
## A quadtree of square tiles follows the viewer: 64 cells a side, from 4 096 m tiles at a 64 m pitch far
## away down to 256 m tiles at 4 m underfoot. A tile is built on a worker (its ground, then
## DmFineMesh.BuildTile in C#) and freed once out of range. The finest tiles around the players are the
## server's collision (collision_shape), from the same arrays.

## [tile side (m), grid pitch (m)] of each quadtree level, coarsest first.
const LEVELS := [[16384.0, 256.0], [8192.0, 128.0], [4096.0, 64.0], [2048.0, 32.0], [1024.0, 16.0], [512.0, 8.0], [256.0, 4.0]]
## A tile is split when the viewer is nearer than this many of its sides.
const SPLIT := 2.2
## Extra depth (in grid pitches) a massif's mesh sinks to where it has not risen from the plain.
const MASSIF_SINK_PER_PITCH := 2.0
## A massif's tiles split this much further out than a chain's or a volcano's. 1.6 until 2026-12-20: measured
## against 1.2 in one session from three viewpoints, it cost 0.6 ms of GPU flying over a massif and a third more
## tiles to build on arriving (658 against 445 at the village, ~243 ms of worker each), for crests a little more
## jagged at 8 km; seen from the village, 25 km away, no difference in GPU time.
const MASSIF_SPLIT := 1.2
## A shore cliff's wall, drawn by its own mesh.
const SHORE_WALL := preload("res://scenes/planet/volcano/shore_wall_field.gd")
const CRYSTALS := preload("res://scenes/planet/volcano/massif_crystals.gd")
## The Earth-like kinds of massif (Tarsis 4).
const DM_EARTH := preload("res://scenes/planet/volcano/dm_earth.gd")
## The grass of the country around, on an Earth-like massif's lower slopes.
const GRASS := preload("res://scenes/planet/nova/grass/grass_massif.gd")
## An Earth-like massif's tiles take one another's place without a jump.
const SWAP := preload("res://scenes/planet/volcano/dm_fine_swap.gd")
## Tiles are drawn up to this distance (m).
const FAR_M := 96000.0
## Side of a collision tile (m) and its level: the finest.
const TILE_M := 256.0
const COLLISION_PITCH_M := 4.0
## Pitch (m) along and down of a shore cliff wall's collision (its drawn ribbon, ShoreWallField draws it at 1 m near).
const SHORE_WALL_COLLISION_PITCH_M := 1.0
## Where the relief is only a few metres high the mesh dips this deep under the terrain (m), and a tile's
## skirt hangs this low (m).
const RIM_SINK_M := 8.0
const SKIRT_M := 6.0
## Tiles started per frame, and running at once.
const STARTS_PER_FRAME := 3
const MAX_RUNNING := 8
## The wanted tiles are worked out again once the viewer has moved this far (m) where the finest tiles are wanted,
## and in proportion to the finest tile wanted elsewhere (refresh_step): a tile is split at a distance of so many of
## its sides, so it is split late by the same share of that distance at every level.
const REFRESH_M := 24.0
## The same from high up, as a share of the altitude: from 100 km, 2 km change nothing one can see.
const REFRESH_PER_ALTITUDE := 0.02
## Seconds between two looks at the distance of a relief too far away to want any tile (out_of_reach).
const REST_S := 0.2
## Seconds before asking again for the tiles of a massif whose record was still downloading (Relief.unanswered).
const RETRY_S := 0.5
## Seconds between two looks at the data of the tiles waiting for it (data_here).
const LOOK_S := 0.25
## Queued tiles looked at in a frame.
const LOOKS_PER_FRAME := 12
## How far (m) past a tile its ground is read.
const AROUND_M := 128.0
## Tiles up to this side (m), those near the viewer, are drawn from the data the server's collision has, never from what
## stands in for it while it is downloading. The wider ones are drawn at once, from what is here.
const SURE_TILE_M := 512.0
## At least this long (s) between two lines of the log from one field.
const LOG_S := 10.0


## One relief the field can mesh: its plane (centre, east, north), its C# object (BuildTile, TouchesTile)
## and the ground under it WITHOUT it.
class Relief:
	extends RefCounted
	var key := ""
	var data: PlanetData
	var c := Vector3.UP
	var east := Vector3.RIGHT
	var north := Vector3.FORWARD
	var native: RefCounted
	## The volcano whose terrain layer must be taken out of the ground; null for a chain (its layer adds nothing).
	var volcano: VolcanoRelief.Volcano = null
	## A massif's key (MountainRelief.Zone.dm_key), "" for any other relief: where it stands is its record's
	## outline feathered inwards (mask_at), read from the pack tile under each point.
	var zone_key := ""
	## Farthest (m) the relief goes from its centre; INF where it is not known (a massif: its record's outline).
	var extent_m := INF
	## Massif: what its rock is drawn from (DmFineMeshNode.massif_material): its own palette and patches.
	var look_seed := 0
	## An Earth-like massif (MountainRelief.Zone.earth): its own drawing (DM_EARTH.material), {} for any other relief.
	var earth := {}
	## A shore cliff (ShoreCliffFineNative, Dying Cliffs): drawn with a massif's rock, its ground read without the
	## cracks (the terrain layer's plateau under its slabs).
	var shore := false
	## Massif: its crystals where it stands on a corundum plateau (MassifCrystals), null elsewhere.
	var crystals: RefCounted = null
	## Massif: [level, ix, iy] -> whether that quadtree tile touches it (the mask is read on a grid of points).
	var _touch := {}
	var _touch_lock := Mutex.new()
	## Massif: pack tile (DM_MASK_NSIDE) -> whether it names the massif; only the tiles read for good.
	var _named := {}
	## Export tile -> HELD once it and those around it are on this machine, else when to look again (µs) (data_here). Main thread.
	var looked := {}
	const HELD := -1
	## Massif: a tile asked since this was last cleared could not be answered, its pack tile still downloading.
	var unanswered := false

	## Does the square [x0, x0 + size]² of the plane hold any of the relief? [param within]: it lies in a bigger one
	## that does, whose pack tiles are therefore here.
	func touches(x0: float, y0: float, size: float, within := false) -> bool:
		if zone_key == "":
			return native.TouchesTile(x0, y0, size)
		var key := Vector3(x0, y0, size)
		_touch_lock.lock()
		var known: Variant = _touch.get(key)
		_touch_lock.unlock()
		if known != null:
			return known
		# Its pack tiles first, the ring _build_tile reads around it included. Not downloaded yet = no answer, kept by
		# nobody: "no massif here" was remembered for good, and a first visit kept holes in its massifs.
		var ring := size / 4.0
		var hit := false
		var named := within
		for j in 0 if within else 2:
			for i in 2:
				var names := _pack_tile_names(x0 - ring + i * (size + 2.0 * ring), y0 - ring + j * (size + 2.0 * ring))
				if names < 0:
					unanswered = true
					return false
				named = named or names > 0
		# A massif is tens of kilometres across and rises over its feather: a 5 × 5 grid of points (every quarter
		# of a 16 km root tile at most 4 km apart) cannot miss one. None of its
		# pack tiles names it (they are ~100 km wide): nothing to read.
		for j in 5 if named else 0:
			for i in 5:
				var x := x0 + size * i / 4.0
				var y := y0 + size * j / 4.0
				if mask_at(x, y) > 0.0:
					hit = true
					break
			if hit:
				break
		_touch_lock.lock()
		_touch[key] = hit
		_touch_lock.unlock()
		return hit

	## Does the pack tile under (x east, y north) name this massif: 1, 0, or -1 while it is still downloading (queued).
	func _pack_tile_names(x: float, y: float) -> int:
		var level := mini(data.export_nside, MountainRelief.DM_MASK_NSIDE)
		var tile := HEALPix.vec2pix_nest(level, dir_at(x, y))
		_touch_lock.lock()
		var known: Variant = _named.get(tile)
		_touch_lock.unlock()
		if known != null:
			return known
		if not TileResidency.modifiers_ready(data, [Vector2i(tile, level)] as Array[Vector2i]):
			return -1
		var names := 0
		for zone: MountainRelief.Zone in data.get_chunk_mountain_zones(level, tile):
			if zone.dm != null and zone.dm_key == zone_key:
				names = 1
				break
		_touch_lock.lock()
		_named[tile] = names
		_touch_lock.unlock()
		return names

	## Massif: its mask at (x east, y north), 0 outside its outline, 1 past its feather — the same on client and
	## server, worker-thread safe.
	func mask_at(x: float, y: float) -> float:
		return MountainRelief.dm_massif_mask(data, dir_at(x, y), zone_key)

	func dir_at(x: float, y: float) -> Vector3:
		return (c + (east * x + north * y) / data.radius).normalized()

	## The ground without the relief at (x east, y north) — the same on client and server, worker-thread safe. [param frame]
	## (ground_frame): what is read once for several points.
	func ground(x: float, y: float, frame: PlanetData.TileFrame = null) -> float:
		var d := dir_at(x, y)
		if shore:
			return data.sample_height_for_direction(d, -1, -1, Vector2i(-1, -1), null, -1, frame, 0.0, CrackCarve.NONE)
		var h := data.ground_under_massif(d, frame)
		if volcano != null:
			h -= VolcanoRelief.offset(d, data.radius, volcano, data._mtn_finest_spacing)
		return h

	## The height tiles under a few points of the ground, each loaded and climbed once. It holds no mountain nor canal of its own:
	## the ground read through it is the one read without, to the bit.
	func ground_frame() -> PlanetData.TileFrame:
		var frame := data.make_tile_frame()
		frame.native = null
		frame.native_ok = false
		return frame

	## (x east, y north) of a point of the planet's frame, as dir_at reads them back. A massif's plane goes on for a
	## thousand kilometres and more from its centre: taken straight down on it, that point was 17 km off its tiles there, and
	## neither the fine ones nor their collision were where one stood (2026-12-22). Far past it, a third of the way round
	## the planet, some place where nothing of it is.
	func plane_of(p: Vector3) -> Vector2:
		var unit := p.normalized()
		var up := unit.dot(c)
		return Vector2(unit.dot(east), unit.dot(north)) * (data.radius / up) if up > 0.1 else Vector2.ONE * 10.0 * data.radius

	## Is [param eye] (the planet's frame) so far that no tile can be wanted? Exact: a wanted root tile has its
	## middle within FAR_M + 0.71 side of the viewer, and within extent_m + 0.71 side of the relief's centre.
	func out_of_reach(eye: Vector3) -> bool:
		return (eye.normalized() - c).length() * data.radius > extent_m + FAR_M + 1.42 * float(LEVELS[0][0])

	## The tile's own origin in the planet's frame: its south-west corner at altitude 0.
	func origin_of(x0: float, y0: float) -> Vector3:
		return dir_at(x0, y0) * data.radius


static func relief_of_volcano(data: PlanetData, v: VolcanoRelief.Volcano) -> Relief:
	if v.dm == null or v.native == null or not v.native.has_method("BuildTile"):
		return null
	var r := Relief.new()
	r.key = "v_" + VolcanoFeatures.key_of(v)
	r.data = data
	r.c = v.c
	r.east = v.native.East()
	r.north = v.native.North()
	r.native = v.native
	r.volcano = v
	r.extent_m = v.native.Reach()
	return r


static func relief_of_massif(data: PlanetData, zone: MountainRelief.Zone) -> Relief:
	if zone.dm == null:
		return null
	var r := Relief.new()
	r.key = "m_" + zone.dm_key
	r.data = data
	r.c = zone.dm.Centre()
	r.east = zone.dm.East()
	r.north = zone.dm.North()
	r.native = zone.dm
	r.zone_key = zone.dm_key
	r.look_seed = zone.prm.seed
	r.crystals = CRYSTALS.of(data, zone)
	r.earth = zone.earth
	return r


## The key of shore line [param index]'s relief (Relief.key), without making the relief.
static func shore_key(data: PlanetData, index: int) -> String:
	return "s_%d" % int(data._shore_native.LineId(index))


## The fine relief of shore line [param index] of the body (PlanetData.shores_near), null without the C# half.
static func relief_of_shore(data: PlanetData, index: int) -> Relief:
	if data._shore_native == null:
		return null
	var fine: RefCounted = data._shore_native.Fine(index)
	# Without the C# assembly (ShoreCliffRelief): no fine relief, the terrain draws the cliff alone.
	if fine == null:
		return null
	var r := Relief.new()
	r.key = shore_key(data, index)
	r.data = data
	r.c = fine.Centre()
	r.east = fine.East()
	r.north = fine.North()
	r.native = fine
	r.shore = true
	r.extent_m = fine.Reach()  # out of reach it rests: a coast has hundreds of lines, most of them beyond the horizon
	r.look_seed = int(data._shore_native.LineSeed(index))
	return r


static func relief_of_chain(data: PlanetData, ridge: MountainRelief.Ridge) -> Relief:
	if ridge.dm == null:
		return null
	var r := Relief.new()
	r.key = "c_" + ridge.dm_key
	r.data = data
	r.c = ridge.dm.Centre()
	r.east = ridge.dm.East()
	r.north = ridge.dm.North()
	r.native = ridge.dm
	r.extent_m = ridge.dm.Extent()
	return r


## How far (m) the viewer moves before the wanted tiles of [param finest], the finest level among them, are worked
## out again: 24 m over the 256 m tiles underfoot, 1.5 km where only 16 km tiles (or none) are wanted. It was 24 m
## everywhere, so every field of the planet asked its worker again every frame of the intro trip, for the same
## tiles (7-9 ms a frame, 340 s of workers, 2026-12-16).
static func refresh_step(finest: int) -> float:
	return REFRESH_M * float(LEVELS[finest][0]) / TILE_M


## Is everything the tile at (x0, y0) of [param size] metres is made from on this machine: its ground, its massif's outline,
## and what its crystals read further out? What is missing is asked for. Main thread, the server's as the client's.
static func data_here(rel: Relief, x0: float, y0: float, size: float) -> bool:
	var level: int = rel.data.export_nside
	var tiles := {}
	for j in 3:
		for i in 3:
			var p := Vector2(x0, y0) + Vector2(i, j) * 0.5 * (size + 2.0 * AROUND_M) - Vector2(AROUND_M, AROUND_M)
			tiles[HEALPix.vec2pix_nest(level, rel.dir_at(p.x, p.y))] = true
	if rel.crystals != null:
		# What the crystals of the tile are made from reaches kilometres away: the data of each site of it.
		var m: float = rel.crystals.native.Around(true)
		for tile: int in rel.crystals.native.Pixels(level, x0 - m, y0 - m, x0 + size + m, y0 + size + m):
			tiles[tile] = true
	var now := Time.get_ticks_usec()
	var here := true
	for tile: int in tiles:
		var again: int = rel.looked.get(tile, 0)
		if again <= now and again != Relief.HELD:
			again = Relief.HELD if TileResidency.request_chunk_tiles(rel.data, level, tile, false, true) \
					else now + int(LOOK_S * 1e6)
			rel.looked[tile] = again
		here = here and again == Relief.HELD
	return here


## The arrays of the tile whose south-west corner is (x0, y0), of [param size] metres a side at [param pitch]:
## [vertices, normals, indices, colours] relative to rel.origin_of(x0, y0). Worker-thread safe; the client's
## mesh and the server's collision both come from here. [param with_look]: a massif's tile also carries what its rock
## is drawn from (DmMassifNative.BuildDrawnTile), the client's only; on a corundum plateau it has its crystals too
## (DmCrystalNative.BuildDrawnTile). [param crystals_met]: [the faces of a massif's tile with its crystals], for the collision.
static func tile_arrays(rel: Relief, x0: float, y0: float, size: float, pitch: float, with_look := false,
		crystals_met := false) -> Array:
	# The ground without the relief is smooth: 4 cells a tile side, one more ring around (reading it is the cost of a tile).
	var gp := size / 4.0
	var gn := 4 + 3
	var ground := PackedFloat64Array()
	ground.resize(gn * gn)
	var frame := rel.ground_frame()
	for j in gn:
		for i in gn:
			ground[j * gn + i] = rel.ground(x0 + (i - 1) * gp, y0 + (j - 1) * gp, frame)
	if rel.shore:
		var stint := PackedFloat64Array()
		stint.resize(3 * gn * gn if with_look else 0)  # nobody sees the collision
		for j in gn if with_look else 0:
			for i in gn:
				var gc: Color = rel.data.ground_albedo_at(rel.dir_at(x0 + (i - 1) * gp, y0 + (j - 1) * gp))
				stint[3 * (j * gn + i)] = gc.r
				stint[3 * (j * gn + i) + 1] = gc.g
				stint[3 * (j * gn + i) + 2] = gc.b
		var scells := int(round(size / pitch))
		if with_look:
			return rel.native.BuildDrawnTile(rel.data.radius, x0, y0, scells, pitch, ground, gn, x0 - gp, y0 - gp, gp,
					stint, rel.origin_of(x0, y0), SKIRT_M)
		return rel.native.BuildTile(rel.data.radius, x0, y0, scells, pitch, ground, gn, x0 - gp, y0 - gp, gp,
				stint, rel.origin_of(x0, y0), SKIRT_M)
	if rel.zone_key != "":
		var mask := PackedFloat64Array()
		var tint := PackedFloat64Array()
		mask.resize(gn * gn)
		tint.resize(3 * gn * gn if with_look else 0)  # nobody sees the collision
		for j in gn:
			for i in gn:
				var mx := x0 + (i - 1) * gp
				var my := y0 + (j - 1) * gp
				mask[j * gn + i] = rel.mask_at(mx, my)
				if not with_look:
					continue
				# The plain's colour there (the biome the massif stands on): the rock takes its hue (dm_massif.gdshader).
				var gc: Color = rel.data.ground_albedo_at(rel.dir_at(mx, my))
				tint[3 * (j * gn + i)] = gc.r
				tint[3 * (j * gn + i) + 1] = gc.g
				tint[3 * (j * gn + i) + 2] = gc.b
		# A massif's foot runs for kilometres over a plain the coarse ground grid only follows from afar (cracks,
		# dunes): where it has not risen yet its mesh sinks deep enough to stay under the real ground at that pitch.
		var cells := int(round(size / pitch))
		var sink := RIM_SINK_M + MASSIF_SINK_PER_PITCH * pitch
		if crystals_met:
			return [rel.crystals.native.BuildCollision(x0, y0, cells, pitch, ground, gn, x0 - gp, y0 - gp, gp, mask,
					rel.origin_of(x0, y0), sink)]
		if with_look:
			if rel.crystals != null and rel.crystals.any_in(x0, y0, x0 + size, y0 + size):
				return rel.crystals.native.BuildDrawnTile(rel.native, x0, y0, cells, pitch, ground, gn, x0 - gp, y0 - gp, gp, mask,
						tint, rel.origin_of(x0, y0), sink, SKIRT_M)
			var drawn: Array = rel.native.BuildDrawnTile(rel.data.radius, x0, y0, cells, pitch, ground, gn, x0 - gp,
					y0 - gp, gp, mask, tint, rel.origin_of(x0, y0), sink, SKIRT_M)
			if not rel.earth.is_empty():
				# And the shape it has in the coarser tile, for dm_fine_swap.gd.
				drawn.append_array(rel.native.Coarser(rel.data.radius, x0, y0, cells, pitch, ground, gn, gp, mask, drawn[0],
						rel.origin_of(x0, y0), RIM_SINK_M + MASSIF_SINK_PER_PITCH * 2.0 * pitch))
			return drawn
		return rel.native.BuildTile(rel.data.radius, x0, y0, cells, pitch, ground, gn, x0 - gp,
				y0 - gp, gp, mask, tint, rel.origin_of(x0, y0), sink, SKIRT_M)
	return rel.native.BuildTile(rel.data.radius, x0, y0, int(round(size / pitch)), pitch, ground, gn, x0 - gp, y0 - gp, gp,
			rel.origin_of(x0, y0), RIM_SINK_M, SKIRT_M)


## The collision of the finest tile (ix, iy): its own triangles at COLLISION_PITCH_M, without its skirt,
## relative to rel.origin_of(ix · TILE_M, iy · TILE_M).
static func collision_shape(rel: Relief, ix: int, iy: int) -> ConcavePolygonShape3D:
	if rel.crystals != null and rel.crystals.any_in(ix * TILE_M, iy * TILE_M, (ix + 1) * TILE_M, (iy + 1) * TILE_M):
		var standing := ConcavePolygonShape3D.new()
		standing.set_faces(tile_arrays(rel, ix * TILE_M, iy * TILE_M, TILE_M, COLLISION_PITCH_M, false, true)[0])
		return standing
	var arr := tile_arrays(rel, ix * TILE_M, iy * TILE_M, TILE_M, COLLISION_PITCH_M)
	var verts: PackedVector3Array = arr[0]
	var idx: PackedInt32Array = arr[2]
	var cells := int(round(TILE_M / COLLISION_PITCH_M))
	var faces := PackedVector3Array()
	var surface := cells * cells * 6
	var skirt := cells * 4 * 6
	faces.resize(idx.size() - skirt)
	for k in faces.size():
		faces[k] = verts[idx[k if k < surface else k + skirt]]
	# A shore cliff: its wall's own mesh too (ShoreCliffFineNative.BuildWallCollision), the drawn ribbon, in front of the
	# height field's plain face.
	if rel.shore and rel.native.has_method("BuildWallCollision"):
		faces.append_array(rel.native.BuildWallCollision(rel.data.radius, ix * TILE_M, iy * TILE_M, TILE_M,
				SHORE_WALL_COLLISION_PITCH_M, rel.origin_of(ix * TILE_M, iy * TILE_M)))
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	# The wall's mesh folds (ledges stepping back, overhangs): a ray or a body coming from the sea met the inland face of
	# a fold from its back and went through.
	shape.backface_collision = rel.shore
	return shape


## The finest tiles (Vector2i) of [param rel] a ground disc of [param radius_m] around [param dir] touches.
static func tiles_near(rel: Relief, dir: Vector3, radius_m: float) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var c := rel.plane_of(dir)
	# The plane stretches the ground away from its centre.
	radius_m *= 1.0 + c.length_squared() / (rel.data.radius * rel.data.radius)
	for iy in range(int(floor((c.y - radius_m) / TILE_M)), int(floor((c.y + radius_m) / TILE_M)) + 1):
		for ix in range(int(floor((c.x - radius_m) / TILE_M)), int(floor((c.x + radius_m) / TILE_M)) + 1):
			var m := Vector2((ix + 0.5) * TILE_M, (iy + 0.5) * TILE_M)
			if (m - c).length() - 0.71 * TILE_M <= radius_m and rel.touches(ix * TILE_M, iy * TILE_M, TILE_M):
				out.append(Vector2i(ix, iy))
	return out


var _rel: Relief
var _mat: Material
## An Earth-like massif's images while they are read (DM_EARTH.warm).
var _earth_files := {}
## An Earth-like massif: who takes whose place among its tiles (SWAP), null for any other relief.
var _swap: RefCounted = null
var _chain_anchor := Vector2.INF

# An export tile may hold hundreds of remote ridges. Only resolve terrain colour
# and allocate the material once this chain actually needs a visible tile.
static func build_chain(rel: Relief, anchor: Vector2) -> Node3D:
	var field = build(rel, null)
	field._chain_anchor = anchor
	return field

## "level_ix_iy" -> {"node": MeshInstance3D or null, "task": bool, "dead": bool}
var _tiles := {}
var _wanted := {}
var _queue: Array[String] = []
## The queued tiles whose data was not here when last looked at -> when to look again (µs).
var _waiting := {}
var _joins_dirty := false
var _running := 0
var _built := 0
var _built_ms := 0.0
var _last_view := Vector2.INF
var _altitude := -INF
var _step := REFRESH_M
var _logged_ms := -INF
## Out of reach (Relief.out_of_reach): nothing is looked at before this time (µs).
var _rest_until := 0
## Some tiles could not be answered (Relief.unanswered): looked at again from this time on (µs), 0 = nothing to ask.
var _retry_at := 0
## The worker working out the wanted tiles (_collect_wanted), -1 when none, and what it hands back ("wanted"). On the
## main thread, a massif's mask read on a grid of points for each new quadtree tile took up to 3.9 s of a frame of the
## intro's descent, the view moving past REFRESH_M every frame (2026-12-14).
var _collect_task := -1
var _collect_out := {}


## The field of [param rel] with material [param mat]; it sits at the planet's centre (every tile carries its
## own origin). Add it under the node that holds the terrain chunks.
static func build(rel: Relief, mat: Material) -> Node3D:
	if rel == null:
		return null
	var f = new()  # not DmFineField.new(): the class cache may not know the name yet on a first run
	f.name = "DmFine_" + rel.key
	f._rel = rel
	f._mat = mat
	if not rel.earth.is_empty():
		f._earth_files = DM_EARTH.warm(rel.earth)
		f._swap = SWAP.new()
	return f


## The way to the star, for the crystals' material (the chunks' star_dir_world), and who tells it (PlanetTerrain).
var star_of := Callable()
var _star := Vector3.UP


func _turn_to_star() -> void:
	var now: Vector3 = star_of.call()
	if now.is_equal_approx(_star):
		return
	_star = now
	for t: Dictionary in _tiles.values():
		if t.node != null and t.has("palette"):
			for mi: MeshInstance3D in (t.node as Node).get_children():
				mi.set_instance_shader_parameter("star_dir_world", _star)


func _process(delta: float) -> void:
	if star_of.is_valid():
		_turn_to_star()
	if Time.get_ticks_usec() < _rest_until:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var eye := to_local(cam.global_position)
	var view := _rel.plane_of(eye)
	var altitude := maxf(0.0, eye.length() - _rel.data.radius)
	if _collect_task >= 0 and WorkerThreadPool.is_task_completed(_collect_task):
		PerfTasks.wait(_collect_task, "dm_fine_field")
		_collect_task = -1
		var tok: int = ClientPerf.scope_begin()
		_step = float(_collect_out.get("step", REFRESH_M))
		_retry_at = Time.get_ticks_usec() + int(RETRY_S * 1e6) if _collect_out.get("unanswered", false) else 0
		# The same tiles as before: nothing to queue, to free nor to join.
		if not _collect_out.get("same", false):
			_apply_collect(_collect_out.get("wanted", {}))
		ClientPerf.scope_end("dm:apply", tok)
	var placed: bool = _swap == null or _swap.step(_tiles, delta)
	# Most of the volcanoes of an approach are too far to want a tile: 293 of them, worked out every frame on five
	# cores (intro, 2026-12-16). Once the last tiles are freed and the worker joined, only a distance is left.
	if _collect_task < 0 and _wanted.is_empty() and _tiles.is_empty() and not _joins_dirty and _rel.out_of_reach(eye):
		_last_view = Vector2.INF  # the first look on coming back is never skipped
		_rest_until = Time.get_ticks_usec() + int(REST_S * 1e6)
		return
	# Keep all close levels on high peaks. Above them, stop refining invisible detail.
	var step := maxf(_step, altitude * REFRESH_PER_ALTITUDE)
	var retry := _retry_at > 0 and Time.get_ticks_usec() >= _retry_at
	if _collect_task < 0 and (retry or view.distance_to(_last_view) > step or absf(altitude - _altitude) > step):
		_last_view = view
		_altitude = altitude
		_collect_out = {}
		_collect_task = PerfTasks.add_claimable_task("dm:collect", _collect_wanted.bind(_collect_out, view, altitude, _wanted))
	# Rebuild the priority list only when the view changes. Once settled there is
	# no scan of resident tiles, even if several reliefs are visible at once.
	if not _joins_dirty:
		return
	var started := 0
	# dm:start / dm:joins (debug_perf): the material's first ground read and the tiles started, then the seams.
	var tok_start: int = ClientPerf.scope_begin()
	# A tile reads the plain's colour on its worker: not before the ground's images have been (NovaBody.means_ready).
	var nova: NovaBody = _rel.data.nova
	var colours := nova == null or nova.means_ready
	colours = colours and (_mat != null or DM_EARTH.warmed(_earth_files))
	var next := _queue.size()
	var looks := LOOKS_PER_FRAME
	while colours and next > 0 and looks > 0 and started < STARTS_PER_FRAME and _running < MAX_RUNNING:
		next -= 1
		if _waiting.get(_queue[next], 0) > Time.get_ticks_usec():
			continue
		looks -= 1
		if not _may_start(_queue[next]):
			continue
		if _mat == null and _chain_anchor.is_finite():
			var dir := HEALPix.lonlat2vec(_chain_anchor.x, _chain_anchor.y)
			var albedo := _rel.data.ground_albedo_at(dir)
			if _rel.shore:
				var slabs := _shore_slabs()
				_mat = DmFineMeshNode.shore_material(_rel.east, _rel.c, _rel.north, _rel.native, _rel.data.radius,
						slabs)
				if bool(_rel.native.get("WallMesh")):
					var wall_mat := DmFineMeshNode.shore_wall_material(_rel.east, _rel.c, _rel.north, _rel.data.radius,
							float(_rel.native.Lip()), slabs)
					add_child(SHORE_WALL.build(_rel.native, _rel.data.radius, _rel.c, wall_mat, name + "_wall"))
			elif _rel.zone_key == "":
				_mat = DmFineMeshNode.material(_rel.east, _rel.c, _rel.north, albedo)
			elif not _rel.earth.is_empty():
				_mat = DM_EARTH.material(_rel.east, _rel.c, _rel.north, _rel.data.radius, _rel.native, _rel.look_seed, _rel.earth)
			else:
				_mat = DmFineMeshNode.massif_material(_rel.east, _rel.c, _rel.north, albedo, _rel.look_seed)
		var key: String = _queue[next]
		_queue.remove_at(next)
		var w: Array = _wanted[key]
		var t := {"node": null, "task": true, "dead": false}
		_tiles[key] = t
		if _swap != null:
			t.key = key
		started += 1
		_running += 1
		t.job = PerfTasks.add_claimable_task("dm:fine_tile", _build_tile.bind(t, float(w[0]), float(w[1]), int(w[2])))
	ClientPerf.scope_end("dm:start", tok_start)
	if _queue.is_empty() and _running == 0 and placed:
		var tok_joins: int = ClientPerf.scope_begin()
		for key: String in _tiles.keys():
			if not _wanted.has(key):
				var t: Dictionary = _tiles[key]
				if t.node != null:
					(t.node as Node).queue_free()
				t.dead = true
				_tiles.erase(key)
		_update_joins()
		_joins_dirty = false
		if _swap != null:
			_swap.joined()
		ClientPerf.scope_end("dm:joins", tok_joins)


## May the queued tile [param key] be built? One near the viewer (SURE_TILE_M), once its data is here.
func _may_start(key: String) -> bool:
	var w: Array = _wanted[key]
	var size: float = LEVELS[w[2]][0]
	if size <= SURE_TILE_M and not data_here(_rel, w[0], w[1], size):
		_waiting[key] = Time.get_ticks_usec() + int(LOOK_S * 1e6)
		return false
	_waiting.erase(key)
	return true


## Leaving the tree: the tasks no worker has started have nothing left to do.
var _leaving := false


# Tiles can still be sampling the field when the last chunk releases it on teleport. Those still queued are claimed,
# and do nothing: waited for their turn behind a first launch's shaders, they held the menu's last frame 3 s.
func _exit_tree() -> void:
	_leaving = true
	if _collect_task >= 0:
		PerfTasks.wait(_collect_task, "dm_fine_field")
		_collect_task = -1
	for t in _tiles.values():
		t.dead = true
	for t in _tiles.values():
		if t.has("job"):
			PerfTasks.wait(t.job, "dm_fine_field")
			t.erase("job")


## Worker: the tiles wanted from [param view] at [param altitude], into [param out] ("wanted": "level_ix_iy" ->
## [x0, y0, level, distance]; "same": these are the tiles of [param before], the field's own, which is replaced and
## never edited; "step": refresh_step; "unanswered": some tiles must be asked again). Reads only the
## relief, whose mask and C# object are worker-thread safe.
func _collect_wanted(out: Dictionary, view: Vector2, altitude: float, before: Dictionary) -> void:
	if _leaving:
		return
	var wanted := {}
	_rel.unanswered = false
	var root: float = LEVELS[0][0]
	# Include the complete outer ring of root tiles on both sides.
	var limit := FAR_M
	var span := limit + root
	if not (_chain_anchor.is_finite() and _rel.zone_key == ""
			and not _rel.native.TouchesTile(view.x - span, view.y - span, 2.0 * span)):
		for iy in range(floori((view.y - limit) / root), floori((view.y + limit) / root) + 1):
			for ix in range(floori((view.x - limit) / root), floori((view.x + limit) / root) + 1):
				_want(wanted, altitude, 0, ix, iy, view)
	var finest := 0
	var same := wanted.size() == before.size()
	for key: String in wanted:
		finest = maxi(finest, int(wanted[key][2]))
		same = same and before.has(key)
	out["wanted"] = wanted
	out["same"] = same
	out["unanswered"] = _rel.unanswered
	out["step"] = refresh_step(finest)


## Main thread: [param wanted] (_collect_wanted) becomes the field's, the tiles it lacks queued, nearest last.
func _apply_collect(wanted: Dictionary) -> void:
	_joins_dirty = true
	_wanted = wanted
	if _swap != null:
		_swap.plan(_tiles, _wanted)
	_queue.clear()
	for key: String in _wanted:
		if not _tiles.has(key):
			_queue.append(key)
	_queue.sort_custom(func(a: String, b: String) -> bool: return _wanted[a][3] > _wanted[b][3])


## Quadtree descent: tile (ix, iy) of [param level] is wanted whole, or split in four nearer the viewer.
func _want(wanted: Dictionary, altitude: float, level: int, ix: int, iy: int, view: Vector2) -> void:
	var size: float = LEVELS[level][0]
	var x0 := ix * size
	var y0 := iy * size
	if not _rel.touches(x0, y0, size, level > 0):
		return
	var d := (Vector2(x0 + 0.5 * size, y0 + 0.5 * size) - view).length()
	if d - 0.71 * size > FAR_M:
		return
	# A massif fills the whole view: finer tiles further out, or its mid-distance slopes look faceted.
	var split := SPLIT * (MASSIF_SPLIT if _rel.zone_key != "" else 1.0)
	if level < LEVELS.size() - 1 and maxf(d, altitude - 16000.0) < split * size:
		for j in 2:
			for i in 2:
				_want(wanted, altitude, level + 1, ix * 2 + i, iy * 2 + j, view)
		return
	wanted["%d_%d_%d" % [level, ix, iy]] = [x0, y0, level, d]


## Worker: the tile's ground grid, then its arrays (C#).
func _build_tile(t: Dictionary, x0: float, y0: float, level: int) -> void:
	if t.dead:
		return
	var t0 := Time.get_ticks_usec()
	var size: float = LEVELS[level][0]
	var arr := tile_arrays(_rel, x0, y0, size, float(LEVELS[level][1]), true)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = arr[0]
	arrays[Mesh.ARRAY_NORMAL] = arr[1]
	arrays[Mesh.ARRAY_INDEX] = arr[2]
	if arr.size() > 3:
		arrays[Mesh.ARRAY_COLOR] = arr[3]  # the relief's height over the ground (dm_roche.gdshader: fade at the foot)
	var edges := {"verts": _edges(arr[0]), "norms": _edges(arr[1])}
	if arr.size() > 4 and not (arr[4] as PackedColorArray).is_empty():
		edges["colors"] = _edges(arr[3])
		edges["looks"] = _edges(arr[4])
	# On a corundum plateau (DmCrystalNative): its crystals and the ground between them, in the terrain's own material. On an
	# Earth-like massif (DmMassifNative.Coarser): its shape in the coarser tile.
	var crystals := []
	var coarser := []
	if arr.size() > 7 and _rel.earth.is_empty():
		edges["wear"] = _edges(arr[7])
		crystals = [_crystal_mesh(arr[5]), arr[6]]
	elif arr.size() > 7:
		edges["coarser"] = _edges(arr[5])
		edges["coarser_looks"] = _edges(arr[6])
		edges["moves_m"] = float(arr[7])
		coarser = arr.slice(5, 7)
	var mesh := _mesh(arrays, arr[4] if arr.size() > 4 else PackedColorArray(), coarser)
	if not _rel.earth.is_empty():
		edges["country"] = GRASS.country(_rel, mesh, x0, y0, size, arr)
	_tile_built.call_deferred(t, mesh, edges, _rel.origin_of(x0, y0), (Time.get_ticks_usec() - t0) / 1000.0, crystals)


## A mesh of DmCrystalNative's arrays, for the terrain's own material (PlateauBlocks._mesh_of); null when they are empty.
static func _crystal_mesh(a: Array) -> ArrayMesh:
	if a.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = a[0]
	arrays[Mesh.ARRAY_NORMAL] = a[1]
	arrays[Mesh.ARRAY_INDEX] = a[2]
	arrays[Mesh.ARRAY_COLOR] = a[3]
	arrays[Mesh.ARRAY_TEX_UV] = a[4]
	arrays[Mesh.ARRAY_CUSTOM0] = a[5]
	arrays[Mesh.ARRAY_CUSTOM3] = a[6]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			(Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
			| (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT))
	return mesh


## The node of a [method _crystal_mesh] of the tile at [param origin], told what the terrain's material reads per chunk.
func _crystal_node(mesh: ArrayMesh, palette: PackedInt32Array, origin: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _rel.data.nova.material
	mi.set_instance_shader_parameter("chunk_origin_mod", _origin_mod(origin))
	mi.set_instance_shader_parameter("chunk_center_local", origin)
	mi.set_instance_shader_parameter("chunk_pitch_m", COLLISION_PITCH_M)  # nothing painted: the canals stop at its foot
	mi.set_instance_shader_parameter("nova_palette", Vector4(palette[0], palette[1], palette[2], palette[3]))
	mi.set_instance_shader_parameter("star_dir_world", _star)
	return mi


## A mesh of [param arrays]; [param look] (a massif's, DmMassifNative.BuildDrawnTile) rides in CUSTOM0 for dm_massif.gdshader, its
## shape in the [param coarser] tile (DmMassifNative.Coarser's two first) in CUSTOM1 and CUSTOM2 for dm_earth.gdshader.
## Null without a triangle.
static func _mesh(arrays: Array, look: PackedColorArray, coarser := []) -> ArrayMesh:
	if (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).is_empty():
		return null
	var mesh := ArrayMesh.new()
	var flags := 0
	if not look.is_empty():
		arrays[Mesh.ARRAY_CUSTOM0] = look.to_byte_array().to_float32_array()
		flags = Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	if not coarser.is_empty():
		arrays[Mesh.ARRAY_CUSTOM1] = _halves(coarser[0])
		arrays[Mesh.ARRAY_CUSTOM2] = _halves(coarser[1])
		flags |= (Mesh.ARRAY_CUSTOM_RGBA_HALF << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT) \
				| (Mesh.ARRAY_CUSTOM_RGBA_HALF << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
	return mesh


## [param values] on 16 bits a number, as a vertex attribute holds them.
static func _halves(values: PackedColorArray) -> PackedByteArray:
	var row := Image.create_from_data(values.size(), 1, false, Image.FORMAT_RGBAF, values.to_byte_array())
	row.convert(Image.FORMAT_RGBAH)
	return row.get_data()


func _tile_built(t: Dictionary, mesh: ArrayMesh, edges: Dictionary, origin: Vector3, ms: float, crystals := []) -> void:
	_running -= 1
	_built += 1
	_built_ms += ms
	if t.has("job"):
		PerfTasks.wait(t.job, "dm_fine_field")
		t.erase("job")
	t.task = false
	if t.dead:
		return
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _mat
	mi.position = origin
	# The material reads positions in the relief's own frame (dm_roche.gdshader): this tile's offset in it.
	mi.set_instance_shader_parameter("dm_tile_origin", origin - _rel.c * _rel.data.radius)
	if _rel.shore:
		# The terrain's texture position (chunk_origin_mod + vertex): the rim's slabs carry on the ground's.
		mi.set_instance_shader_parameter("dm_origin_mod", _origin_mod(origin))
	if not crystals.is_empty():
		t.palette = crystals[1]
		mi.set_instance_shader_parameter("corundum_near", 1.0)
		if crystals[0] != null:
			mi.add_child(_crystal_node(crystals[0], crystals[1], origin))
	GRASS.tell(mi, edges, origin)
	if _swap != null:
		mi.visible = _swap.shows(t.key, _wanted)
		mi.extra_cull_margin = edges.get("moves_m", 0.0)
	add_child(mi)
	t.node = mi
	t.edges = edges
	if _running == 0 and Time.get_ticks_msec() - _logged_ms > LOG_S * 1000.0:
		_logged_ms = Time.get_ticks_msec()
		print("[DmFine] %s: %d tile(s) shown, %d built so far, %.1f ms a tile (worker)" % [name, _tiles.size(), _built,
				_built_ms / _built])


# Edges run west to east or south to north. Keep only the perimeter on the CPU.
# [param vertices]: one value a vertex (positions, normals, colours).
static func _edges(vertices: Variant) -> Array:
	var empty: Variant = vertices.slice(0, 0)
	var result := [empty, empty.duplicate(), empty.duplicate(), empty.duplicate()]
	for i in 65:
		result[0].append(vertices[i])
		result[1].append(vertices[i * 65 + 64])
		result[2].append(vertices[64 * 65 + i])
		result[3].append(vertices[i * 65])
	return result


# A strip uses both original polylines. It never displaces a collision vertex.
static func _bridge(fine: PackedVector3Array, coarse: PackedVector3Array, start: int,
		shift: Vector3, verts: PackedVector3Array, indices: PackedInt32Array) -> void:
	var base := verts.size()
	verts.append_array(fine)
	for j in 33:
		verts.append(coarse[start + j] + shift)
	for j in 32:
		var a := base + j * 2
		var b := base + 65 + j
		# The profiles can cross. Emit both windings for a one-sided rock material.
		for tri in [[a, a+1, b], [a+1, b+1, b], [a+1, a+2, b+1]]:
			indices.append_array(PackedInt32Array([tri[0], tri[1], tri[2], tri[2], tri[1], tri[0]]))


func _update_joins() -> void:
	for key in _wanted:
		var w: Array = _wanted[key]
		var level := int(w[2])
		if level == 0:
			continue
		var size := float(LEVELS[level][0])
		var ix := roundi(float(w[0]) / size)
		var iy := roundi(float(w[1]) / size)
		var tile: Dictionary = _tiles[key]
		var mi: MeshInstance3D = tile.node
		var adjacent := []
		for step in [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
			var other := "%d_%d_%d" % [level-1, (ix+step.x)>>1, (iy+step.y)>>1]
			adjacent.append(other if _wanted.has(other) else "")
		if tile.get("adjacent", []) == adjacent:
			continue
		tile.adjacent = adjacent
		if tile.has("join"):
			tile.join.queue_free()
			tile.erase("join")
		var verts := PackedVector3Array()
		var idx := PackedInt32Array()
		var norms := PackedVector3Array()
		var colors := PackedColorArray()
		var looks := PackedColorArray()
		var wear := PackedColorArray()
		var coarser := [PackedColorArray(), PackedColorArray()] if tile.edges.has("coarser") else []
		for side in 4:
			if adjacent[side] == "":
				continue
			var other: Dictionary = _tiles[adjacent[side]]
			var shift := (other.node as Node3D).position - mi.position
			var start := 32 * ((ix if side % 2 == 0 else iy) & 1)
			var facing := (side + 2) % 4
			_bridge(tile.edges.verts[side], other.edges.verts[facing], start, shift, verts, idx)
			norms.append_array(tile.edges.norms[side])
			norms.append_array(other.edges.norms[facing].slice(start, start+33))
			if _rel.zone_key != "" or _rel.shore:
				for of: Array in [[tile, side, 0, 65], [other, facing, start, start + 33]]:
					colors.append_array(_edge_of(of[0], "colors", of[1], of[2], of[3], Color(1.0, 1.0, 1.0)))
					if tile.edges.has("wear") and not of[0].edges.has("wear"):
						for k in range(colors.size() - 33, colors.size()):
							colors[k].r = 0.0  # its red is not how near the corundum lies
					looks.append_array(_edge_of(of[0], "looks", of[1], of[2], of[3], Color(60.0, 0.0, 0.5, 1.0)))
					wear.append_array(_edge_of(of[0], "wear", of[1], of[2], of[3], Color(0.0, 0.0, 0.0, -1.0)))
			if not coarser.is_empty():
				# The strip follows its own tile's shape (SWAP); the coarser tile's edge stays where it is.
				coarser[0].append_array(tile.edges.coarser[side])
				coarser[1].append_array(tile.edges.coarser_looks[side])
				for k in 33:
					var up: Vector3 = other.edges.norms[facing][start + k]
					coarser[0].append(Color(0.0, up.x, up.y, up.z))
				coarser[1].append_array(other.edges.looks[facing].slice(start, start + 33))
		if verts.is_empty():
			continue

		if tile.edges.has("wear"):
			# The strips between corundum corners wear it, the rest the usual rock.
			var part := _crystal_mesh(_rel.crystals.native.BuildJoin(verts, norms, idx, wear, tile.palette))
			idx = _rel.crystals.native.Others(idx, wear)
			if part != null:
				tile.join = _crystal_node(part, tile.palette, mi.position)
				mi.add_child(tile.join)
			if idx.is_empty():
				continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = norms
		arrays[Mesh.ARRAY_INDEX] = idx
		if not colors.is_empty():
			arrays[Mesh.ARRAY_COLOR] = colors
		var join := MeshInstance3D.new()
		join.mesh = _mesh(arrays, looks, coarser)
		join.material_override = _mat
		join.set_instance_shader_parameter("dm_tile_origin", mi.position - _rel.c * _rel.data.radius)
		if _rel.shore:
			join.set_instance_shader_parameter("dm_origin_mod", _origin_mod(mi.position))
		if tile.edges.has("wear"):
			join.set_instance_shader_parameter("corundum_near", 1.0)
		GRASS.tell(join, tile.edges, mi.position)
		if _swap != null:
			_swap.tell(join, key)
		if tile.has("join"):
			(tile.join as Node).add_child(join)
			continue
		mi.add_child(join)
		tile.join = join


## Values [param from] to [param to] of a tile's edge ([member _edges], by name), or that many [param none] where it has none.
static func _edge_of(tile: Dictionary, what: String, side: int, from: int, to: int, none: Color) -> PackedColorArray:
	if tile.edges.has(what):
		return tile.edges[what][side].slice(from, to)
	var out := PackedColorArray()
	out.resize(to - from)
	out.fill(none)
	return out


## A position of the body wrapped like the terrain's texture position (PlanetTerrain: chunk_origin_mod).
static func _origin_mod(p: Vector3) -> Vector3:
	return Vector3(fposmod(p.x, 8192.0), fposmod(p.y, 8192.0), fposmod(p.z, 8192.0))


## The ground's slabs just inland of a shore line (Nova ground/slab_*, ground_slabs.gdshaderinc), for the fine mesh's rim
## to carry them on: {} where that ground has none.
func _shore_slabs() -> Dictionary:
	var nova: NovaBody = _rel.data.nova
	if nova == null:
		return {}
	var p: Vector2 = _rel.native.LandPoint()
	var id: int = _rel.data.nova_variant_at(_rel.dir_at(p.x, p.y))
	if id <= 0:
		return {}
	# The variant's own slabs (ground/slab_*), else the shore cliff's (ground/shore_slab_*, drawn toward its rock's hue).
	var look := nova.shore_look(id)
	var size := float(nova.resolve(id, "ground/slab_m"))
	if size > 0.0:
		look.prm = Vector4(size, float(nova.resolve(id, "ground/slab_joint_m")), float(nova.resolve(id, "ground/slab_vein")),
				float(nova.resolve(id, "ground/slab_gloss")))
		look.c0 = nova.resolve(id, "ground/tint")
		look.c1 = nova.resolve(id, "ground/layer2_tint")
		look.c2 = nova.resolve(id, "ground/layer3_tint")
	elif (look.prm as Vector4).x <= 0.0:
		return {"mod": look.mod, "tint": look.tint}
	return look
