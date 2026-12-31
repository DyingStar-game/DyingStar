extends GutTest
## NovaLayNative (C#) against the GDScript of NovaScatter.lay_chunk, its reference: the same blocks, the same objects in the same
## order, the same rows, whether the C# lays a layer whole or only sieves its cells. The server lays its colliders with the same
## function: a differing row would put one where the client draws no tree. The two languages take their arc tangents from two
## libraries that can part at the last digit of a double, a nanometre at a planet's radius: now and then a number of a row shows it.

const NovaLay := preload("res://scenes/planet/nova/nova_lay.gd")
const RADIUS := 6356000.0
const EXPORT := 1024
const NSIDE := 8192
const RES := 16
const ROCKS := ["corundum_red", "basalt", "granite"]
const EARTH := preload("res://scenes/planet/volcano/dm_earth.gd")
const NovaSites := preload("res://scenes/planet/nova/nova_sites.gd")


## A planet whose every tile holds the same zones, without a pack.
class ZonedPlanet:
	extends PlanetData
	var zones: Array = []

	func populate_zones_at(_nside: int, _ipix: int) -> Array:
		return zones


## A landform for the layers kept to a zone: a hill where the direction says so.
class Hills:
	extends RefCounted

	static func zone(state: Variant, up: Vector3, _altitude_m: float) -> String:
		return "hill" if sin(up.x * float(state)) > 0.2 else ""


## A landform for the layers kept to any one zone: [param state]'s site where the direction says so.
class Landform:
	extends RefCounted

	static func zone(state: Variant, up: Vector3, _altitude_m: float) -> String:
		return state if sin(up.x * 90000.0) > 0.2 else ""


## What the landforms ask of a planet's data: massifs, plains and volcanoes, the same on every tile, over a rolling plain.
class Country:
	extends RefCounted
	var export_nside := EXPORT
	var radius := RADIUS
	var zones: Array = []
	var volcanoes: Array = []

	func get_chunk_mountain_zones(_nside: int, _ipix: int) -> Array:
		return zones

	func get_chunk_volcanoes(_nside: int, _ipix: int) -> Array:
		return volcanoes

	func sample_height_for_direction(d: Vector3) -> float:
		return 20.0 + 12.0 * sin(d.x * 9000.0) + 7.0 * cos(d.y * 14000.0)

	## Its ground under the massif's rock (PlanetData.ground_under_massif): no marsh here.
	func ground_under_massif(d: Vector3) -> float:
		return sample_height_for_direction(d)

	## How far a marsh lies over its rock (PlanetData.marsh_over_rock): there is none.
	func marsh_over_rock(_d: Vector3) -> float:
		return 0.0


func after_each() -> void:
	NovaLay.use = true


func _data(ipix: int) -> ZonedPlanet:
	var data := ZonedPlanet.new()
	data.radius = RADIUS
	data.export_nside = EXPORT
	var body := NovaBody.new()
	var vs: Array[Dictionary] = [NovaBody._variant(1, NovaBody.DEFAULT_KEY, {})]
	for rock: String in ROCKS:
		var z := {"biome_type": "outcrop-plateau", "rock_type": rock, "coverage": "full"}
		vs.append(NovaBody._variant(vs.size() + 1, NovaBody.zone_key(z), z))
	body.variants = vs
	for v: Dictionary in vs:
		body._id_by_key[v.key] = v.id
	data.nova = body
	# Zones that wind across the chunk, over each other.
	var ll := HEALPix.vec2lonlat(HEALPix.pix2vec_nest(NSIDE, ipix))
	var wide := rad_to_deg(1.0 / NSIDE)
	for k in ROCKS.size():
		var outline := []
		for i in 60:
			var a := TAU * i / 60.0
			var r := wide * (0.55 + 0.2 * sin(a * (3 + k)))
			outline.append([ll.x + wide * 0.4 * cos(k * 2.1) + r * cos(a), ll.y + wide * 0.4 * sin(k * 2.1) + r * sin(a)])
		var z := {"biome_type": "outcrop-plateau", "rock_type": ROCKS[k], "coverage": "polygon", "vertices": outline}
		PlanetChunk.index_populate_zone(z)
		data.zones.append(z)
	return data


func _ground(ipix: int) -> NovaScatter.Ground:
	var center := PlanetChunk.snap_to_f32(HEALPix.pix2vec_nest(NSIDE, ipix) * RADIUS)
	var grid := PackedVector3Array()
	var k := 0
	for row: Variant in HEALPix.get_pixel_grid(NSIDE, ipix, RES):
		for d: Vector3 in row:
			grid.append(d * (RADIUS + 20.0 + 14.0 * sin(k * 0.37) + 9.0 * cos(k * 0.11)) - center)
			k += 1
	var vid := PackedInt32Array()
	vid.resize(grid.size())
	return NovaScatter.Ground.new(RES, grid, vid, center)


## The same ground, two cells in three cut finer (the form of DuneMesh.ground_of), some of those left to the grid.
func _cut_ground(ipix: int) -> NovaScatter.Ground:
	var ground := _ground(ipix)
	var levels := PackedByteArray()
	var starts := PackedInt32Array()
	var heights := PackedFloat32Array()
	var turned := PackedByteArray()
	for q in RES * RES:
		levels.append([0, 1 + q % 5 % 3, GradeRefine.FINE_LEFT_OUT if q % 7 == 0 else 3][q % 3])
		starts.append(heights.size())
		if levels[q] == 0 or levels[q] == GradeRefine.FINE_LEFT_OUT:
			continue
		for i in ((1 << levels[q]) + 1) ** 2:
			heights.append(24.0 + 1.5 * sin(q * 0.7 + i * 1.3))
			turned.append((q + i) % 2)
	ground.fine = [levels, starts, heights, turned, RADIUS]
	return ground


## zone_context's answers for [param data]'s chunk.
func _zones(data: ZonedPlanet, one := false) -> Dictionary:
	var entries := PlanetChunk.nova_entries(data.nova, data.zones)
	var candidates := {2: true} if one else {1: true, 2: true, 3: true, 4: true}
	return {"variant_at": func(dir: Vector3) -> int: return 2 if one else PlanetChunk.nova_variant_in(entries, dir), "candidates": candidates,
			"ground_radius": RADIUS, "lay": NovaLay.said_of(data, data.nova, EXPORT, candidates, true)}


func _layer(variant: int, seed_value: int, more := {}) -> Dictionary:
	var small := BoxMesh.new()
	small.size = Vector3(1.0, 1.0, 1.0)
	var big := BoxMesh.new()
	big.size = Vector3(4.0, 7.0, 4.0)
	var d := {
		"variant": variant, "slot": 3, "seed": seed_value, "nside": NSIDE << 6, "clump_cells": 1, "clump_share": 1.0, "clump_seed": seed_value,
		"cell_side_m": HEALPix.pixel_side_length(NSIDE << 6, RADIUS), "view_m": 700.0, "view_limit": 0.0, "spill": 30.0 / RADIUS, "density": 0.7,
		"scale_min": 0.3, "scale_max": 1.5, "sink": 0.05, "align": 0.5, "cos_slope": 0.8, "meshes": [small, big, small],
		"heights": PackedFloat32Array([1.0, 7.0, 1.0]), "reaches": PackedFloat32Array([0.5, 2.0, 0.5]),
		"solid_scales": PackedFloat32Array([1.1, 0.4, 1.1]), "sheets": PackedFloat32Array([0.0, 0.0, 0.0]),
	}
	d.merge(more, true)
	return d


## How rows [param a] and [param b] differ: x numbers by that last digit (a float32 rounded the other way, a few nanometres), y others.
static func _apart(a: PackedFloat32Array, b: PackedFloat32Array) -> Vector2i:
	if a == b:
		return Vector2i.ZERO
	if a.size() != b.size():
		return Vector2i(0, maxi(a.size(), b.size()))
	var out := Vector2i.ZERO
	for i in a.size():
		if a[i] != b[i]:
			if absf(a[i] - b[i]) <= maxf(1.3e-7 * absf(b[i]), 5e-9):
				out.x += 1
			else:
				out.y += 1
	return out


## The first row of block [param key] that differs, in both.
func _tell(what: String, key: Array, a: PackedFloat32Array, b: PackedFloat32Array) -> void:
	for at in range(0, maxi(a.size(), b.size()), NovaScatter.ROW):
		if a.slice(at, at + NovaScatter.ROW) != b.slice(at, at + NovaScatter.ROW):
			gut.p("%s, layer %d, block %d, on rock %s, object %d of %d (C#: %d):\n  C#       %s\n  GDScript %s" % [what, key[3], key[1],
					key.size() > 4, at / NovaScatter.ROW, b.size() / NovaScatter.ROW, a.size() / NovaScatter.ROW,
					a.slice(at, at + NovaScatter.ROW), b.slice(at, at + NovaScatter.ROW)])
			return


## Every way of laying [param descs], in both: how many objects came out.
func _same(descs: Array, ipix: int, ground: NovaScatter.Ground, make: Callable, what: String) -> int:
	var objects := 0
	for solid: bool in [false, true]:
		for masks: PackedInt64Array in [PackedInt64Array(), PackedInt64Array([5, 1, 9, 2, 6, 3, 1])]:
			NovaLay.use = false
			var gd := NovaScatter.lay_chunk(descs, NSIDE, ipix, ground, make.call(), [], solid, masks)
			NovaLay.use = true
			var cs := NovaScatter.lay_chunk(descs, NSIDE, ipix, ground, make.call(), [], solid, masks)
			assert_eq(cs.keys(), gd.keys(), "%s: the same blocks, in the same order (solid %s)" % [what, solid])
			var off := Vector2i.ZERO
			for key: Array in gd:
				var there: PackedFloat32Array = cs.get(key, PackedFloat32Array())
				var apart := _apart(there, gd[key])
				if apart != Vector2i.ZERO:
					_tell(what, key, there, gd[key])
				off += apart
				objects += (gd[key] as PackedFloat32Array).size() / NovaScatter.ROW
			assert_eq(off.y, 0, "%s: the same rows in every block (solid %s)" % [what, solid])
			assert_lt(off.x, 4, "%s: hardly a number a last digit off (solid %s)" % [what, solid])
	return objects


func test_the_assembly_has_the_twin() -> void:
	assert_false(NovaLay._usable().is_empty(), "NovaLayNative.cs must load, or the GDScript lays everything")
	var data := _data(4242)
	assert_not_null(NovaLay.begin(_zones(data), HEALPix.pix2face_xy(NSIDE, 4242), _ground(4242)), "and lay_chunk uses it")


func test_the_ordinary_layers_come_out_the_same() -> void:
	# A chunk of the belt, one of each cap.
	for ipix: int in [4 * NSIDE * NSIDE + 4242, 3 * NSIDE * NSIDE - 777, 9 * NSIDE * NSIDE + 99]:
		var data := _data(ipix)
		var descs := [_layer(2, 11), _layer(3, 12, {"clump_cells": 9, "clump_share": 0.45, "clump_seed": 77}),
				_layer(4, 13, {"regular": 0.85, "spill": 0.0}),
				_layer(1, 14, {"align": 1.0, "sink": 0.2}), _layer(1, 15, {"body_wide": true, "density": 0.2}),
				# A piece of the far carpet, cut along the frontier.
				_layer(2, 16, {"nside": NSIDE << 3, "sheets": PackedFloat32Array([40.0, 0.0, 40.0]), "density": 1.0}),
				# The same cut along the clumps its forest stands in, and lone trees that go far over the frontier.
				_layer(2, 18, {"nside": NSIDE << 3, "sheets": PackedFloat32Array([40.0, 0.0, 40.0]), "density": 1.0, "carpet": true,
						"clump_cells": 2, "clump_share": 0.55, "clump_seed": 78}),
				_layer(3, 19, {"spill": 900.0 / RADIUS, "density": 0.1}),
				# Kept off a landform that does not reach the chunk, and kept to one.
				_layer(2, 17, {"site": _site("+massif")}), _layer(2, 22, {"site": 1}), _layer(2, 23, {"site": 4})]
		assert_gt(_same(descs, ipix, _ground(ipix), _zones.bind(data), "chunk %d" % ipix), 3000)
		assert_gt(_same([_layer(2, 11)], ipix, _ground(ipix), _zones.bind(data, true), "one variant"), 1000)


func test_the_sea_keeps_the_same_plants_away() -> void:
	var ipix := 4 * NSIDE * NSIDE + 4242
	var data := _data(ipix)
	var belt := {"shore_min": 60.0, "shore_max": 300.0}
	var plant := _layer(2, 21)
	for m: Mesh in plant.meshes:
		m.set_meta(NovaScatter.Foliage.PLANT_META, "")
	var middle := HEALPix.pix2vec_nest(NSIDE, ipix)
	for asked: bool in [true, false]:
		var make := func() -> Dictionary:
			var zones := _zones(data)
			zones["sea_radius"] = RADIUS + 12.0
			if asked:
				zones["shore_x"] = func(d: Vector3) -> float: return (d.y - middle.y) * RADIUS
			return zones
		assert_gt(_same([_layer(2, 20, belt), plant], ipix, _ground(ipix), make, "the sea (its distance known: %s)" % asked), 300)


## Dunes, a road's cutting, a canyon's walls: the objects stand on the finer triangles (NovaScatter.Ground.fine).
func test_on_a_ground_cut_finer_the_layers_come_out_the_same() -> void:
	var ipix := 4 * NSIDE * NSIDE + 4242
	var data := _data(ipix)
	var ground := _cut_ground(ipix)
	var descs := [_layer(2, 21), _layer(3, 22, {"align": 1.0, "cos_slope": 0.95}), _layer(1, 23, {"wind_align": 0.7})]
	assert_gt(_same(descs, ipix, ground, _zones.bind(data), "cut finer"), 1000)
	var on_grid := NovaScatter.lay_chunk(descs, NSIDE, ipix, _ground(ipix), _zones(data))
	assert_ne(NovaScatter.lay_chunk(descs, NSIDE, ipix, ground, _zones(data)), on_grid, "and not where the grid alone puts them")


func test_what_the_script_goes_on_with_comes_out_the_same() -> void:
	var ipix := 4 * NSIDE * NSIDE + 4242
	var data := _data(ipix)
	var make := func() -> Dictionary:
		var zones := _zones(data)
		zones["sites"] = [[Hills, 90000.0]]
		zones["radius"] = RADIUS
		zones["ground_at"] = func(d: Vector3) -> float: return 20.0 + 3.0 * sin(d.x * 50000.0)
		return zones
	var descs := [_layer(2, 31, {"site": _site("hill")}), _layer(3, 32, {"site": _site("+massif")}), _layer(2, 33, {"wind_align": 0.7}),
			_layer(3, 34, {"reaches": PackedFloat32Array([0.5, 14.0, 0.5]), "density": 0.1}), _layer(2, 35)]
	assert_gt(_same(descs, ipix, _ground(ipix), make, "with hills and wide rocks"), 1000)


func test_every_zone_a_layer_can_be_kept_to_comes_out_the_same() -> void:
	# On some the script takes another ground than the grid's.
	var ipix := 4 * NSIDE * NSIDE + 4242
	var data := _data(ipix)
	var make := func(site: String) -> Dictionary:
		var zones := _zones(data)
		zones["sites"] = [[Landform, site]]
		zones["radius"] = RADIUS
		return zones
	for site in range(1, NovaSites.SITES.size()):
		if not NovaSites.is_exclusion(site) and site != NovaSites.SCREE and site != NovaSites.TOWER:
			var id := NovaSites.id_of(site)
			assert_gt(_same([_layer(2, 40 + site, {"site": site})], ipix, _ground(ipix), make.bind(id), "on " + id), 100)


## The chunks whose ground is told by _country lie round there (deg).
const CENTRE := Vector2(53.0, 33.0)


func _zone(more := {}) -> MountainRelief.Zone:
	var ring := PackedVector2Array()
	for i in 24:
		ring.append(CENTRE + Vector2(0.4 * cos(TAU * i / 24.0), 0.3 * sin(TAU * i / 24.0)))
	var z := {"name": "essai", "seed": 4107, "amplitude_m": 3800.0, "lift_m": 0.0, "wavelength_m": 8000.0, "feather_m": 6000.0,
			"relief": VolcanoRelief.RELIEF_DM, "dm_lon": CENTRE.x, "dm_lat": CENTRE.y, "polygon": ring, "coverage": "partial",
			"dm_kind": "alpine", "dm_snow_m": 2600.0, "dm_tree_m": 1100.0}
	z.merge(more, true)
	return MountainRelief.prepare_zone(z, RADIUS * PI / 180.0)


## zone_context's answers for [param data]'s chunk [param ipix] in [param country].
func _in(data: ZonedPlanet, country: Country, ipix: int, wide := false) -> Dictionary:
	var zones := _zones(data)
	var sites: Array = []
	for provider: GDScript in [NovaSites.MassifSite, NovaSites.PlainHillSite]:
		var state: Variant = provider.chunk(country, NSIDE, ipix)
		if state != null:
			sites.append([provider, state])
	zones["sites"] = sites
	zones["radius"] = RADIUS
	if wide:
		zones["ground_at"] = country.sample_height_for_direction
	return zones


func _site(id: String) -> int:
	return NovaSites.SITES.map(func(e: Array) -> String: return e[0]).find(id)


func _on(variant: int, seed_value: int, id: String, more := {}) -> Dictionary:
	var d := _layer(variant, seed_value, {"site": _site(id), "on_massif": NovaSites.climbs(_site(id)), "cos_slope": 0.4})
	d.merge(more, true)
	return d


## The same models, grown: plants, of [param size] times theirs.
func _plants(d: Dictionary, size := 1.0) -> Dictionary:
	for m in d.meshes.size():
		var plant := BoxMesh.new()
		plant.size = (d.meshes[m] as BoxMesh).size * size
		plant.set_meta(NovaScatter.Foliage.PLANT_META, "")
		d.meshes[m] = plant
	return d


func _mountain_layers() -> Array:
	return [_plants(_on(2, 41, "+massif")), _on(3, 42, "massif/slope", {"body_wide": true}), _on(1, 43, "massif/scree", {"body_wide": true}),
			_on(1, 44, "massif/foot", {"body_wide": true}), _on(1, 45, "massif/crest", {"body_wide": true}),
			_on(1, 46, "!canyon", {"body_wide": true}),
			# Seen from afar: a tree that a crest would hang in the air, a grove on the plane of the slope, a piece of the carpet.
			_plants(_on(2, 47, "+massif", {"view_m": 16000.0})),
			_plants(_on(2, 48, "+massif", {"view_m": 16000.0, "density": 0.3}), 30.0),
			_plants(_on(2, 49, "+massif", {"view_m": 16000.0, "nside": NSIDE << 3, "sheets": PackedFloat32Array([40.0, 40.0, 40.0])})),
			# Wide rocks, on the plane of their footprint off the massif.
			_on(1, 50, "!canyon", {"body_wide": true, "reaches": PackedFloat32Array([14.0, 30.0, 14.0]), "density": 0.1}),
			_layer(1, 51, {"body_wide": true, "reaches": PackedFloat32Array([14.0, 30.0, 14.0]), "density": 0.1})]


func test_a_mountain_carries_the_same_trees_and_the_same_blocks() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var country := Country.new()
	country.zones = [_zone()]
	# Its foot, its flank, its heart.
	var seen := 0
	for at: Vector2 in [Vector2(0.385, 0.0), Vector2(0.3, 0.05), Vector2(0.05, 0.1)]:
		var ipix := HEALPix.vec2pix_nest(NSIDE, HEALPix.lonlat2vec(CENTRE.x + at.x, CENTRE.y + at.y))
		var data := _data(ipix)
		assert_true(_in(data, country, ipix).sites[0][1]._alone == country.zones[0], "told alone")
		seen += _same(_mountain_layers(), ipix, _ground(ipix), _in.bind(data, country, ipix, true), "the massif at %s" % at)
	assert_gt(seen, 20000)


func test_two_mountains_a_valley_and_a_volcano_come_out_the_same() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var country := Country.new()
	var ring := func(x: float, y: float, r: float) -> PackedVector2Array:
		return PackedVector2Array([CENTRE + Vector2(x - r, y - r), CENTRE + Vector2(x + r, y - r), CENTRE + Vector2(x + r, y + r),
				CENTRE + Vector2(x - r, y + r)])
	country.zones = [_zone({"polygon": ring.call(0.0, 0.0, 0.2)}),
			_zone({"name": "voisin", "seed": 12, "dm_kind": "old", "polygon": ring.call(0.25, 0.0, 0.2)}),
			_zone({"relief": MountainRelief.RELIEF_DM_HOLE, "dm_kind": "", "polygon": ring.call(0.05, 0.05, 0.07)})]
	var fire := VolcanoRelief.Volcano.new()
	fire.c = HEALPix.lonlat2vec(CENTRE.x - 0.1, CENTRE.y)
	fire.rb = 3000.0
	country.volcanoes = [fire]
	var seen := 0
	for at: Vector2 in [Vector2(0.12, 0.0), Vector2(0.0, 0.03), Vector2(-0.05, 0.0)]:
		var ipix := HEALPix.vec2pix_nest(NSIDE, HEALPix.lonlat2vec(CENTRE.x + at.x, CENTRE.y + at.y))
		var data := _data(ipix)
		assert_true(_in(data, country, ipix).sites[0][1]._several, "several landforms")
		seen += _same(_mountain_layers(), ipix, _ground(ipix), _in.bind(data, country, ipix), "between them at %s" % at)
	assert_gt(seen, 20000)


func test_the_kopjes_carry_the_same_rocks() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var country := Country.new()
	var plain := _zone({"relief": EARTH.RELIEF_PLAIN, "dm_kind": "savanna", "dm_hill_m": 100.0, "amplitude_m": 290.0, "lift_m": -145.0,
			"feather_m": 3000.0, "wavelength_m": 3300.0, "seed": 9104})
	country.zones = [plain]
	var top := Vector3.ZERO
	for k in 25600:
		@warning_ignore("integer_division")
		var dir := HEALPix.lonlat2vec(CENTRE.x + 0.001 * (k % 160 - 80), CENTRE.y + 0.001 * (k / 160 - 80))
		if float(plain.native.HillAt(dir, RADIUS)) > 1.0:
			top = dir
			break
	assert_ne(top, Vector3.ZERO, "a kopje on this plain")
	var ipix := HEALPix.vec2pix_nest(NSIDE, top)
	var data := _data(ipix)
	var descs := [_on(1, 61, "hill", {"body_wide": true}), _on(1, 62, "hill/top", {"body_wide": true}),
			_on(2, 63, "+massif"), _on(1, 64, "massif/slope")]
	assert_gt(_same(descs, ipix, _ground(ipix), _in.bind(data, country, ipix), "the kopje"), 2000)
