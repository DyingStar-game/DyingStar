extends RefCounted

## The kopjes of a dry plain (DmPlain: a mountain_range zone with `relief` = "plain") as a landform of NovaSites: their low
## mounds, whose top the great rocks stand on and whose flanks the fallen ones lie on, the grass between them left alone.

## This far up a mound's flank (0 its foot, 1 the edge of its top) a point belongs to it.
const FLANK := 0.1
## From this far up, the great rocks: they come over the edge of the top and hide it.
const TOP := 0.7
## Room (m) round the middle of a chunk of nside 1 that surely holds it all: 1.1 radius / nside.
const CHUNK_REACH := 1.1


## [the plain zones whose hills may reach chunk ([param nside], [param ipix]), the radius (m)], null when none does.
static func chunk(data: RefCounted, nside: int, ipix: int) -> Variant:
	if not data.has_method("get_chunk_mountain_zones") or not MountainRelief.native_available():
		return null
	var up := HEALPix.pix2vec_nest(nside, ipix)
	var level := mini(int(data.export_nside), nside)
	var near := []
	for zz in data.get_chunk_mountain_zones(level, HEALPix.vec2pix_nest(level, up)):
		var native: RefCounted = (zz as MountainRelief.Zone).native
		if native != null and native.HillNear(up, data.radius, CHUNK_REACH * data.radius / nside):
			near.append(native)
	return null if near.is_empty() else [near, data.radius]


static func zone(state: Variant, up: Vector3, _altitude_m: float) -> String:
	var place := 0.0
	for native: RefCounted in state[0]:
		place = maxf(place, native.HillAt(up, state[1]))
	return "hill/top" if place > TOP else "hill" if place > FLANK else ""
