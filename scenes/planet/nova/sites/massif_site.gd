extends RefCounted

## The Dying Mountain massifs (MountainRelief.dm_massif_mask) as a landform of NovaSites: the foot of their walls, where
## the massif rises from the plain and its fine mesh still lies low over the ground the chunk draws, and the massif
## itself (under its mesh: nothing laid there shows).

## Below this mask a point of a massif is the foot of its walls.
const FOOT_MASK := 0.45
const MassifCrystals := preload("res://scenes/planet/volcano/massif_crystals.gd")
## The finest tiles of a massif's mesh dip so deep (m) under the plain where it has not risen, up to that height of it
## (DmFineField, DmFineMesh.FootM).
const SINK_M := 16.0
const FOOT_M := 15.0


## Its tiles read the ground and their mask every so far (m): a quarter of the finest one's side.
const GROUND_M := 64.0


## An Earth-like massif (DmEarth) under one chunk, for the thousands of things laid on it: the zone of a point and the rock
## there are worked out together, and kept for the next question. For one laying, on one thread. Things stand on the
## triangles its mesh draws and collides with, wherever the chunk's own coarser ground is: heights are told from that ground.
class EarthSite extends RefCounted:
	var data: RefCounted
	var _alone: MountainRelief.Zone = null  # the only massif that reaches the chunk: its envelope is the mask
	var _several := true  # other landforms may: MountainRelief.dm_massif_at tells
	var _mpd := 0.0
	var _up := Vector3.ZERO
	var _here: MountainRelief.Zone = null
	var _found: MountainRelief.Zone = null
	var _rock := Vector4.ZERO
	var _shift := 0.0  # the ground the massif's mesh takes there, over the chunk's (m)
	var _grounds := {}  # massif's key -> {its ground's grid point -> [height (m), mask]}

	func _init(of: RefCounted, nside: int, ipix: int, level: int, tile: int) -> void:
		data = of
		_mpd = data.radius * PI / 180.0
		var middle := HEALPix.pix2vec_nest(nside, ipix)
		var ll := HEALPix.vec2lonlat(middle)
		var reach := 1.2 / nside  # from its middle to its corners (rad)
		var half := Vector2(rad_to_deg(reach) / maxf(cos(deg_to_rad(ll.y)), 0.01), rad_to_deg(reach))
		if nside < level or absf(ll.x) + half.x > 180.0:
			return
		for vv in data.get_chunk_volcanoes(level, tile):
			var v: VolcanoRelief.Volcano = vv
			if (middle.angle_to(v.c) - reach) * data.radius < v.reach_m() + MountainRelief.DM_VOLCANO_CLEAR_M:
				return
		var found: MountainRelief.Zone = null
		for zz in data.get_chunk_mountain_zones(level, tile):
			var z: MountainRelief.Zone = zz
			if (z.dm == null and z.dm_hole_of == "") or not (z.full or z.bbox.intersects(Rect2(ll - half, 2.0 * half), true)):
				continue
			if found != null or z.dm == null or z.native == null:
				return
			found = z
		_alone = found
		_several = false

	## Its foot where its mesh is still under the plain, its crest above its tree line.
	func zone(up: Vector3, altitude_m: float) -> String:
		_look(up, altitude_m)
		if _here == null:
			return ""
		if _rock.x <= 0.0:
			return "massif/foot"
		return "massif/crest" if altitude_m + _rock.x > float(_here.earth.tree_m) else "massif/slope"

	func surface(up: Vector3) -> Vector4:
		_look(up, NAN)
		return _rock

	func wall(up: Vector3, reach: float, from: Vector4) -> Array:
		var out := MountainRelief.dm_massif_wall(data, up, reach, from)
		if not out.is_empty():
			out[0] += _shift
		return out

	## The rock's height over the plain (m) as a mesh of that [param pitch] (m) draws it, 0 where it stays under the plain.
	func height(up: Vector3, pitch: float) -> float:
		var m := _mask(up)
		if _found == null:
			return 0.0
		var h := float(_found.dm.HeightAt(up, data.radius, pitch, m))
		return maxf(h - SINK_M * (1.0 - smoothstep(0.0, FOOT_M, h)) + _shift, 0.0)

	## How much fallen rock lies there, 0 to 1 (DmMassifNative.TalusAt); under the lasting snow, less and less of it shows.
	func scree(up: Vector3, altitude_m: float) -> float:
		var m := _mask(up)
		var share := float(_found.dm.TalusAt(up, data.radius, m)) if _found != null else 0.0
		if share <= 0.0:
			return 0.0
		_look(up, altitude_m)
		var snow := float(_here.earth.snow_m)
		return share * (1.0 - smoothstep(snow - 300.0, snow + 500.0, altitude_m + _rock.x))

	## How many limestone towers stand there, 0 to 1 (DmMassifNative.TowersAt).
	func towers(up: Vector3) -> float:
		var m := _mask(up)
		return float(_found.dm.TowersAt(up, data.radius, m)) if _found != null else 0.0

	## [param altitude_m]: the chunk's own ground at [param up]; NAN, the massif's.
	func _look(up: Vector3, altitude_m: float) -> void:
		if up == _up:
			return
		_up = up
		_mask(up)
		_here = _found
		_rock = Vector4.ZERO
		_shift = 0.0
		if _here == null:
			return
		var dm := _here.dm
		var at: Vector2 = dm.PlaneAt(up, data.radius) / GROUND_M
		var cell := Vector2i(at.floor())
		var known: Dictionary = _grounds.get_or_add(_here.dm_key, {})
		var ground := Vector4.ZERO
		var mask := Vector4.ZERO
		for i in 4:
			@warning_ignore("integer_division")
			var node := cell + Vector2i(i % 2, i / 2)
			if not known.has(node):
				var d: Vector3 = (dm.Centre() + (dm.East() * node.x + dm.North() * node.y) * (GROUND_M / data.radius)).normalized()
				known[node] = Vector2(data.ground_under_massif(d), MountainRelief.dm_massif_mask(data, d, _here.dm_key))
			ground[i] = known[node].x
			mask[i] = known[node].y
		_rock = dm.DrawnAt(up, data.radius, GROUND_M, ground, mask, SINK_M)
		if not is_nan(altitude_m):
			at -= Vector2(cell)
			_shift = lerpf(lerpf(ground.x, ground.y, at.x), lerpf(ground.z, ground.w, at.x), at.y) - altitude_m
			_rock.x += _shift

	## How far in the massif at [param up] the point is (0 its outline .. 1 its heart), and _found: that massif.
	func _mask(up: Vector3) -> float:
		if _several:
			var at := MountainRelief.dm_massif_at(data, up)
			_found = at[1]
			return float(at[0])
		_found = _alone
		if _alone == null:
			return 0.0
		var ll := HEALPix.vec2lonlat(up)
		var m := float(_alone.native.Envelope(ll.x, ll.y, _mpd, -1.0))
		if m <= 0.0:
			_found = null
		return m


## The planet's data when a massif reaches chunk ([param nside], [param ipix]), null when none does.
static func chunk(data: RefCounted, nside: int, ipix: int) -> Variant:
	if not data.has_method("get_chunk_mountain_zones"):
		return null
	var level := mini(int(data.export_nside), MountainRelief.DM_MASK_NSIDE)
	var tile := HEALPix.vec2pix_nest(level, HEALPix.pix2vec_nest(nside, ipix))
	for zz in data.get_chunk_mountain_zones(level, tile):
		if (zz as MountainRelief.Zone).dm != null:
			if not (zz as MountainRelief.Zone).earth.is_empty():
				var site := EarthSite.new(data, nside, ipix, level, tile)
				return site if site._several or site._alone != null else null  # most chunks of the tile: none near
			return data
	return null


## Above this height (m over the plain) a steep point of a massif is a crest or a summit.
const CREST_M := 900.0
## Steeper than this (the cosine of the slope) a high point is a crest.
const CREST_COS := 0.82


static func zone(state: Variant, up: Vector3, altitude_m: float) -> String:
	if state is EarthSite:
		return (state as EarthSite).zone(up, altitude_m)
	var at := MountainRelief.dm_massif_at(state, up)
	var m: float = at[0]
	# Where it stands on a corundum plateau: the plateau's own ground up its foot, then its crystals (MassifCrystals), which
	# wear none of the usual rock's pieces.
	var crystals: RefCounted = MassifCrystals.of(state, at[1]) if m > 0.0 and state is PlanetData else null
	if crystals != null and crystals.any_at(up):
		return "massif/crystals" if crystals.native.Holds(up) else ""
	var z := massif_zone(m)
	if z != "massif":
		return z
	var s := MountainRelief.dm_massif_surface(state, up)
	return slope_zone(s.x, Vector3(s.y, s.z, s.w).dot(up))


## Where on the massif's rock a point of height [param h] (m) and slope cosine [param c] is: its crests and summits
## (high and steep) or its slopes.
static func slope_zone(h: float, c: float) -> String:
	return "massif/crest" if h > CREST_M and c < CREST_COS else "massif/slope"


## The rock the scatter lays an object of zone "massif/slope" or "massif/crest" on: Vector4(height over the plain,
## normal xyz).
static func surface(state: Variant, up: Vector3) -> Vector4:
	if state is EarthSite:
		return (state as EarthSite).surface(up)
	return MountainRelief.dm_massif_surface(state, up)


## The wall a wide piece lies on (MountainRelief.dm_massif_wall).
static func wall(state: Variant, up: Vector3, reach: float, from: Vector4) -> Array:
	if state is EarthSite:
		return (state as EarthSite).wall(up, reach, from)
	return MountainRelief.dm_massif_wall(state, up, reach, from)


## The rock's height over the plain (m) at [param up], as a mesh of that [param pitch] (m) draws it.
static func height(state: Variant, up: Vector3, pitch: float) -> float:
	return (state as EarthSite).height(up, pitch) if state is EarthSite else MountainRelief.dm_massif_surface(state, up).x


## How much fallen rock lies there, 0 to 1: only an Earth-like massif tells.
static func scree(state: Variant, up: Vector3, altitude_m: float) -> float:
	return (state as EarthSite).scree(up, altitude_m) if state is EarthSite else 0.0


## How many limestone towers stand there, 0 to 1: only an Earth-like massif tells.
static func towers(state: Variant, up: Vector3) -> float:
	return (state as EarthSite).towers(up) if state is EarthSite else 0.0


## A massif's zone (NovaSites) from its mask [param m]: the foot of its walls, the massif, or "" off it.
static func massif_zone(m: float) -> String:
	if m <= 0.0:
		return ""
	return "massif/foot" if m < FOOT_MASK else "massif"
