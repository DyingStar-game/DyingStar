extends RefCounted

## The places a scatter layer can be kept to (its "site", NovaSchema.SCATTER): the landforms that cross the biomes —
## canyons now, volcanoes, mountains or cliffs later — and their zones. A biome needs nothing here: Nova already gives
## each ground variant its own layers. A landform is declared once: its zones in SITES, and a provider in PROVIDERS
## that finds it near a chunk and tells the zone of a point. The scatter (NovaScatter.lay_chunk) only asks this file,
## so a new landform or a new zone never changes it, and a level designer keeps any layer to any zone from the Nova
## editor. A layer kept to a landform in the body's own file (the ground outside any zone) lies on the whole body,
## whatever biome the landform crosses: set once, not in every biome.
##
## A site is "landform" or "landform/zone". A layer kept to a landform lies on all its zones; kept to a zone, on that
## zone only. The value a layer stores is the index in SITES: add new sites at the end, never reorder them.

## [id, label shown in the Nova editor]. Index 0 is everywhere (an ordinary layer).
const SITES := [
	["", "Partout"],
	["canyon", "Canyon"],
	["canyon/wall_foot", "Canyon : pied des parois"],
	["canyon/bed", "Canyon : milieu du lit"],
	# "!landform": everywhere but on that landform (a biome's own rocks kept off the canyons that cross it).
	["!canyon", "Hors des canyons"],
	["massif", "Massif"],
	["massif/foot", "Massif : pied des parois"],
	["massif/slope", "Massif : pentes"],
	["massif/crest", "Massif : arêtes et sommets"],
	["crack", "Canal du plateau"],
	["crack/wall_foot", "Canal du plateau : pied des parois"],
	["crack/bed", "Canal du plateau : milieu du fond"],
	["block/passage", "Plateau : passages entre les grands blocs"],
]

## The landforms that tell a point's zone, each a script with two static functions:
##   chunk(data: PlanetData, nside: int, ipix: int) -> Variant   what it needs to answer on this chunk (any thread
##       may then read it), null when the landform does not reach the chunk;
##   zone(state: Variant, up: Vector3, altitude_m: float) -> String   the site at unit [param up] on the ground the
##       chunk draws there ([param altitude_m] over the planet's radius), "" when none.
const PackCanyonSite := preload("res://scenes/planet/nova/sites/pack_canyon_site.gd")
const MassifSite := preload("res://scenes/planet/nova/sites/massif_site.gd")
const CrackSite := preload("res://scenes/planet/nova/sites/crack_site.gd")
const PROVIDERS := [PackCanyonSite, MassifSite, CrackSite]
## The sites with a rock of their own to stand on, and the landform that tells it (surface(state, up), lift_at).
const CARRIERS := {"massif/slope": MassifSite, "massif/crest": MassifSite, "crack/wall_foot": CrackSite}

## The labels of SITES, in order (the Nova editor's list).
static func labels() -> Array:
	return SITES.map(func(s: Array) -> String: return s[1])


## The id of site [param index] ("" for everywhere or an unknown index).
static func id_of(index: int) -> String:
	return str(SITES[index][0]) if index > 0 and index < SITES.size() else ""


## Does a layer kept to site [param index] lie at a point of site [param here] ("" = no landform there)?
static func keeps(index: int, here: String) -> bool:
	var want := id_of(index)
	if want.begins_with("!"):
		var off := want.substr(1)
		return not (here == off or here.begins_with(off + "/"))
	return want == "" or here == want or here.begins_with(want + "/")


## Is site [param index] one kept OFF a landform ("!landform"): laid wherever that landform is not?
static func is_exclusion(index: int) -> bool:
	return id_of(index).begins_with("!")


## The landforms reaching chunk ([param nside], [param ipix]): [[provider, state], ...] for lay_chunk ([] = none).
## Main thread (zone_context).
static func chunk_context(data: RefCounted, nside: int, ipix: int) -> Array:
	var out: Array = []
	for provider: GDScript in PROVIDERS:
		var state: Variant = provider.chunk(data, nside, ipix)
		if state != null:
			out.append([provider, state])
	return out


## The rock an object of site [param here] stands on when that landform carries one (a massif's slopes and crests are
## its fine mesh, high over the ground the chunk draws; the foot of a canal's walls has its heap of fallen rock):
## Vector4(height over that ground (m), unit normal xyz), or Vector4.ZERO to stand on the ground. Any thread.
static func lift_at(context: Array, up: Vector3, here: String) -> Vector4:
	var carrier: GDScript = CARRIERS.get(here)
	if carrier != null:
		for entry: Array in context:
			if entry[0] == carrier:
				return carrier.surface(entry[1], up)
	return Vector4.ZERO


## How deep (m) the plateau's canals of [param context] go under its rim, 0 without any. Any thread.
static func canal_depth_m(context: Array) -> float:
	for entry: Array in context:
		if entry[0] == CrackSite:
			return entry[1][0].crack_depth_m
	return 0.0


## Whether a canal of the plateau reaches the chunk of [param context]. Any thread.
static func has_canal(context: Array) -> bool:
	for entry: Array in context:
		if entry[0] == CrackSite:
			return entry[1][3]
	return false


## The massif's wall under a piece reaching [param reach] (m), [param from] the rock at [param up] (lift_at):
## [height (m), normal, gap (m)], [] without one. Any thread.
static func wall_at(context: Array, up: Vector3, reach: float, from: Vector4) -> Array:
	for entry: Array in context:
		if entry[0] == MassifSite:
			return MassifSite.wall(entry[1], up, reach, from)
	return []


## The site at unit [param up] and [param altitude_m] among the landforms of [param context] (chunk_context): the
## first that knows the point, "" when none does. Any thread.
static func site_at(context: Array, up: Vector3, altitude_m: float) -> String:
	for entry: Array in context:
		var here: String = entry[0].zone(entry[1], up, altitude_m)
		if here != "":
			return here
	return ""

