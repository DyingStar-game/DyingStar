extends RefCounted

## The Dying Mountain massifs (MountainRelief.dm_massif_mask) as a landform of NovaSites: the foot of their walls, where
## the massif rises from the plain and its fine mesh still lies low over the ground the chunk draws, and the massif
## itself (under its mesh: nothing laid there shows).

## Below this mask a point of a massif is the foot of its walls.
const FOOT_MASK := 0.45
const MassifCrystals := preload("res://scenes/planet/volcano/massif_crystals.gd")


## The planet's data when a massif reaches chunk ([param nside], [param ipix]), null when none does.
static func chunk(data: RefCounted, nside: int, ipix: int) -> Variant:
	if not data.has_method("get_chunk_mountain_zones"):
		return null
	var level := mini(int(data.export_nside), MountainRelief.DM_MASK_NSIDE)
	var tile := HEALPix.vec2pix_nest(level, HEALPix.pix2vec_nest(nside, ipix))
	for zz in data.get_chunk_mountain_zones(level, tile):
		if (zz as MountainRelief.Zone).dm != null:
			return data
	return null


## Above this height (m over the plain) a steep point of a massif is a crest or a summit.
const CREST_M := 900.0
## Steeper than this (the cosine of the slope) a high point is a crest.
const CREST_COS := 0.82


static func zone(state: Variant, up: Vector3, _altitude_m: float) -> String:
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
	return MountainRelief.dm_massif_surface(state, up)


## The wall a wide piece lies on (MountainRelief.dm_massif_wall).
static func wall(state: Variant, up: Vector3, reach: float, from: Vector4) -> Array:
	return MountainRelief.dm_massif_wall(state, up, reach, from)


## A massif's zone (NovaSites) from its mask [param m]: the foot of its walls, the massif, or "" off it.
static func massif_zone(m: float) -> String:
	if m <= 0.0:
		return ""
	return "massif/foot" if m < FOOT_MASK else "massif"
