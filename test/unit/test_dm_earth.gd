extends GutTest
## DmEarth: the Earth-like massifs (Tarsis 4). A mountain_range record with relief = "dying_mountain" and `dm_kind` reads
## a relief carved by water and ice; without `dm_kind`, a massif keeps the shape it has on Tarsis 3.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_dm_earth.gd

const RADIUS := 5875000.0
const CENTRE := Vector2(53.0, 33.0)
const HEIGHT := 3800.0
const EARTH := preload("res://scenes/planet/volcano/dm_earth.gd")


func _native(kind: String, height := HEIGHT, seed_ := 4107) -> RefCounted:
	var m: RefCounted = load("res://scenes/planet/native/DmMassifNative.cs").new()
	m.Configure(HEALPix.lonlat2vec(CENTRE.x, CENTRE.y), RADIUS, height, 8000.0, seed_)
	if kind != "":
		assert_true(EARTH.shape(m, kind), "the kind '%s' has its relief" % kind)
	return m


func _record(extra: Dictionary) -> Dictionary:
	var ring := PackedVector2Array()
	for i in 24:
		ring.append(CENTRE + Vector2(0.4 * cos(TAU * i / 24.0), 0.3 * sin(TAU * i / 24.0)))
	var z := {"name": "essai", "seed": 4107, "amplitude_m": HEIGHT, "lift_m": 0.0, "wavelength_m": 8000.0, "feather_m": 6000.0,
			"relief": VolcanoRelief.RELIEF_DM, "dm_lon": CENTRE.x, "dm_lat": CENTRE.y, "polygon": ring, "coverage": "partial"}
	z.merge(extra, true)
	return z


func _heights(m: RefCounted, spacing: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for j in 40:
		for i in 40:
			out.append(m.HeightAt(HEALPix.lonlat2vec(CENTRE.x + 0.02 * (i - 20), CENTRE.y + 0.015 * (j - 20)), RADIUS, spacing, 1.0))
	return out


func test_only_a_record_that_names_a_kind_is_an_earth_massif() -> void:
	if not MountainRelief.dm_massif_available():
		pending("no C# assembly")
		return
	var mpd := RADIUS * PI / 180.0
	var earth := MountainRelief.prepare_zone(_record({"dm_kind": "alpine", "dm_snow_m": 4000.0, "dm_tree_m": 2560.0}), mpd)
	var plain := MountainRelief.prepare_zone(_record({}), mpd)
	assert_eq(earth.earth.get("kind"), "alpine")
	assert_eq(earth.earth.get("snow_m"), 4000.0)
	assert_eq(plain.earth, {}, "no dm_kind: a massif as on Tarsis 3")
	assert_eq(_heights(plain.dm, 16.0), _heights(_native(""), 16.0), "and its shape")
	assert_ne(_heights(earth.dm, 16.0), _heights(plain.dm, 16.0))


func test_every_kind_has_its_relief_its_rock_and_its_images() -> void:
	if not MountainRelief.dm_massif_available():
		return
	for kind: String in EARTH.ROCKS:
		var m := _native(kind)
		var relief: Image = load(EARTH.DIR + kind + "_relief.res")
		assert_almost_eq(float(m.ReliefSide()), relief.get_width() * float(relief.get_meta("cell")), 0.01, "%s: the side of its square" % kind)
		var mat := EARTH.material(Vector3.RIGHT, Vector3.UP, Vector3.BACK, RADIUS, m, 4107, EARTH.look({"dm_kind": kind}))
		assert_almost_eq(float(mat.get_shader_parameter("relief_side")), float(m.ReliefSide()), 0.01)
		for image: String in EARTH.CARVED:
			assert_true(mat.get_shader_parameter(image) is Texture, "%s: %s" % [kind, image])
		assert_eq(_heights(m, 16.0), _heights(_native(kind), 16.0), "%s: the same wherever it is built" % kind)


func test_what_is_laid_on_a_massif_stands_on_its_drawn_triangles() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var data := OneMassif.new()
	var zone := MountainRelief.prepare_zone(_record({"dm_kind": "granite", "dm_snow_m": 9000.0, "dm_tree_m": 8000.0}), RADIUS * PI / 180.0)
	data.zones = [zone]
	var field: GDScript = load("res://scenes/planet/volcano/dm_fine_field.gd")
	var site: GDScript = load("res://scenes/planet/nova/sites/massif_site.gd")
	assert_eq(site.GROUND_M, field.TILE_M / 4.0)
	assert_eq(site.SINK_M, field.RIM_SINK_M + field.MASSIF_SINK_PER_PITCH * field.COLLISION_PITCH_M)
	for corner: Vector2 in [Vector2(-5120.0, 2560.0), Vector2(20480.0, -7680.0)]:
		var ground := PackedFloat64Array()
		var mask := PackedFloat64Array()
		for k in 49:
			@warning_ignore("integer_division")
			var d := _on_plane(zone.dm, corner + Vector2(k % 7 - 1, k / 7 - 1) * 64.0)
			ground.append(data.sample_height_for_direction(d))
			mask.append(MountainRelief.dm_massif_mask(data, d, zone.dm_key))
		var origin := _on_plane(zone.dm, corner) * RADIUS
		var tile: Array = zone.dm.BuildTile(RADIUS, corner.x, corner.y, 64, 4.0, ground, 7, corner.x - 64.0, corner.y - 64.0, 64.0,
				mask, PackedFloat64Array(), origin, 16.0, 6.0)
		var verts: PackedVector3Array = tile[0]
		var index: PackedInt32Array = tile[2]
		var middle := _on_plane(zone.dm, corner + Vector2(128.0, 128.0))
		var here: RefCounted = site.chunk(data, 4096, HEALPix.vec2pix_nest(4096, middle))
		var off := 0.0
		var count := 0
		for t in range(0, 64 * 64 * 6, 3 * 37):
			var p := (verts[index[t]] + verts[index[t + 1]] + verts[index[t + 2]]) / 3.0
			var x := float(origin.x) + p.x  # in doubles: a 32-bit place is half a metre off
			var y := float(origin.y) + p.y
			var z := float(origin.z) + p.z
			var far := sqrt(x * x + y * y + z * z)
			var up := Vector3(x / far, y / far, z / far)
			var chunk_m := data.sample_height_for_direction(up) + 7.0
			here.zone(up, chunk_m)
			off += absf(RADIUS + chunk_m + here.surface(up).x - far)
			count += 1
		assert_lt(off / count, 0.25, "on the triangle, but for the 0.3 m a 32-bit direction is off on a slope (%.2f m)" % (off / count))


## The unit direction of a point (m) of a massif's plane (DmFineField.Relief.dir_at).
func _on_plane(dm: RefCounted, at: Vector2) -> Vector3:
	return (dm.Centre() + (dm.East() * at.x + dm.North() * at.y) / RADIUS).normalized()


func test_fallen_blocks_are_their_massif_s_rock() -> void:
	for kind: String in EARTH.ROCKS:
		var block := MultiMeshInstance3D.new()
		EARTH.dress(block, EARTH.look({"dm_kind": kind}), 4107)
		var mat := ShaderMaterial.new()
		mat.shader = load("res://assets/planets/tarsis_4/environment/scree/scree_rock.gdshader")
		var rock: Array = EARTH._rock(kind, 4107)
		for i in 4:
			var c := (rock[i] as Color).srgb_to_linear()
			assert_eq(block.get_instance_shader_parameter(EARTH.ROCK_PARTS[i]), Vector3(c.r, c.g, c.b), "%s: %s" % [kind, EARTH.ROCK_PARTS[i]])
		assert_eq((block.get_instance_shader_parameter("growth") as Vector4).w > 0.0, EARTH.LOOKS.get(kind, {}).has("cling"),
				"%s: green where its slopes are" % kind)
		block.free()


func test_an_unknown_kind_keeps_the_massif() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var m: RefCounted = load("res://scenes/planet/native/DmMassifNative.cs").new()
	m.Configure(HEALPix.lonlat2vec(CENTRE.x, CENTRE.y), RADIUS, HEIGHT, 8000.0, 4107)
	assert_false(EARTH.shape(m, "no_such_kind"))
	assert_eq(_heights(m, 16.0), _heights(_native(""), 16.0))


func test_the_massif_is_the_same_wherever_it_is_built() -> void:
	if not MountainRelief.dm_massif_available():
		return
	for spacing: float in [4.0, 64.0]:
		assert_eq(_heights(_native("alpine"), spacing), _heights(_native("alpine"), spacing), "at %.0f m" % spacing)
	assert_ne(_heights(_native("alpine", HEIGHT, 1), 16.0), _heights(_native("alpine", HEIGHT, 2), 16.0), "each seed, its own massif")


func test_the_drawn_ground_is_the_solid_one() -> void:
	if not MountainRelief.dm_massif_available():
		return
	# The player's tile (its mesh) and the server's, built apart, and the height asked point by point.
	var gn := 7
	var ground := PackedFloat64Array()
	var mask := PackedFloat64Array()
	var tint := PackedFloat64Array()
	ground.resize(gn * gn)
	mask.resize(gn * gn)
	tint.resize(3 * gn * gn)
	ground.fill(120.0)
	mask.fill(1.0)
	tint.fill(0.5)
	var a := _native("alpine")
	var b := _native("alpine")
	var origin := HEALPix.lonlat2vec(CENTRE.x, CENTRE.y) * RADIUS
	var drawn: Array = a.BuildTile(RADIUS, 0.0, 0.0, 64, 4.0, ground, gn, -64.0, -64.0, 64.0, mask, tint, origin, 8.0, 6.0)
	var solid: Array = b.BuildTile(RADIUS, 0.0, 0.0, 64, 4.0, ground, gn, -64.0, -64.0, 64.0, mask, tint, origin, 8.0, 6.0)
	assert_eq(drawn[0], solid[0], "the same vertices")
	var worst := 0.0
	for k in range(0, 65 * 65, 97):
		var p: Vector3 = (drawn[0] as PackedVector3Array)[k] + origin
		worst = maxf(worst, absf(p.length() - RADIUS - 120.0 - a.HeightAt(p.normalized(), RADIUS, 4.0, 1.0)))
	assert_lt(worst, 0.02, "the mesh stands on the height the game asks for (%.3f m)" % worst)


func test_its_summits_stay_near_the_records_height() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var top := 0.0
	var low := INF
	for h in _heights(_native("alpine"), 64.0):
		top = maxf(top, h)
		low = minf(low, h)
	assert_gte(low, 0.0, "never below the ground")
	assert_between(top, HEIGHT * 0.6, HEIGHT * 1.6)


func test_its_images_are_read_before_it_is_drawn() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var look := EARTH.look({"dm_kind": "alpine"})
	var files := EARTH.warm(look)
	var until := Time.get_ticks_msec() + 30000
	while not EARTH.warmed(files) and Time.get_ticks_msec() < until:
		await wait_process_frames(1)
	for path: String in files:
		assert_true(files[path] is Resource, path)
	var m := EARTH.material(Vector3.RIGHT, Vector3.UP, Vector3.BACK, RADIUS, _native("alpine"), 4107, look)
	for image: String in EARTH.IMAGES.keys() + EARTH.CARVED.keys():
		var drawn: Texture = m.get_shader_parameter(image)
		assert_true(drawn != null and files.values().has(drawn), "%s: the image already read" % image)


func _plain(extra := {}) -> MountainRelief.Zone:
	var z := _record({"relief": EARTH.RELIEF_PLAIN, "dm_kind": "savanna", "dm_lon": 60.0, "dm_lat": 36.0, "dm_hill_m": 100.0,
			"amplitude_m": 290.0, "lift_m": -145.0, "wavelength_m": 3300.0, "feather_m": 3000.0, "seed": 9104})
	z.merge(extra, true)
	return MountainRelief.prepare_zone(z, RADIUS * PI / 180.0)


func _ground(zone: MountainRelief.Zone, spacing: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for j in 60:
		for i in 60:
			out.append(zone.native.Offset(HEALPix.lonlat2vec(CENTRE.x + 0.002 * (i - 30), CENTRE.y + 0.002 * (j - 30)), RADIUS, spacing))
	return out


func test_a_plain_reads_its_carved_ground_instead_of_noise() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var plain := _plain()
	var ground := _ground(plain, 25.0)
	assert_null(plain.dm, "the terrain chunks carry it, not a fine mesh")
	assert_eq(ground, _ground(_plain(), 25.0), "the same wherever it is built: the player's ground is the server's")
	assert_ne(ground, _ground(_plain({"relief": ""}), 25.0), "not the noise of a common zone")
	plain.native.SetWater(null)
	assert_eq(_ground(plain, 25.0), ground, "a body without rivers keeps every height")
	assert_eq(_ground(_plain({"dm_kind": "no_such_kind"}), 25.0), _ground(_plain({"relief": ""}), 25.0), "an unknown one keeps its noise")
	var low := INF
	var high := -INF
	for h in ground:
		low = minf(low, h)
		high = maxf(high, h)
	assert_between(high - low, 20.0, 600.0, "valleys and hills")
	assert_almost_eq(float(plain.native.Offset(HEALPix.lonlat2vec(CENTRE.x + 0.41, CENTRE.y), RADIUS, 25.0)), 0.0, 1e-9,
			"nothing outside the outline")
	assert_almost_eq(float(plain.native.Offset(HEALPix.lonlat2vec(CENTRE.x, CENTRE.y), RADIUS, 2000.0)), 0.0, 1e-9, "level ground from orbit")


func test_two_plains_of_a_region_carry_on_into_each_other() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var wider := PackedVector2Array([CENTRE + Vector2(-1.0, -1.0), CENTRE + Vector2(1.0, -1.0), CENTRE + Vector2(1.0, 1.0),
			CENTRE + Vector2(-1.0, 1.0)])
	assert_eq(_ground(_plain(), 25.0), _ground(_plain({"polygon": wider}), 25.0), "same region, same valleys")


func test_kopjes_stand_on_their_mounds() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var zone := _plain()
	var bare := _plain({"dm_hill_m": 0.0})
	var up := HEALPix.lonlat2vec(CENTRE.x, CENTRE.y)
	var on := 0
	for j in 160:
		for i in 160:
			var dir := HEALPix.lonlat2vec(CENTRE.x + 0.001 * (i - 80), CENTRE.y + 0.001 * (j - 80))
			var place := float(zone.native.HillAt(dir, RADIUS))
			var mound := float(zone.native.Offset(dir, RADIUS, 25.0)) - float(bare.native.Offset(dir, RADIUS, 25.0))
			assert_eq(place > 0.0, mound > 0.0, "the ground rises where the kopje is, there only")
			if place > 1.0:
				on += 1
				assert_gt(mound, 1.0, "its top over the grass")
				assert_true(zone.native.HillNear(up, RADIUS, 40000.0), "a hill is announced to its chunk")
				assert_true(zone.native.HillNear(dir, RADIUS, 0.0))
	assert_gt(on, 0, "kopjes on this plain")
	assert_false(bare.native.HillNear(up, RADIUS, 40000.0), "none where the record asks for none")
	var sites := preload("res://scenes/planet/nova/nova_sites.gd")
	var hill_site: int = sites.SITES.map(func(e: Array) -> String: return e[0]).find("hill")
	assert_true(sites.keeps(hill_site, "hill") and sites.keeps(hill_site, "hill/top") and not sites.keeps(hill_site, ""))
	assert_false(sites.keeps(hill_site + 1, "hill"), "the great rocks stay on the tops")


## What the scatter asks of a planet's data, with one massif on it.
class OneMassif extends RefCounted:
	var export_nside := 1024
	var radius := RADIUS
	var zones: Array = []
	var marsh := 0.0

	func get_chunk_mountain_zones(_nside: int, _ipix: int) -> Array:
		return zones

	func get_chunk_volcanoes(_nside: int, _ipix: int) -> Array:
		return []

	## A plain that rises to the east.
	func sample_height_for_direction(d: Vector3) -> float:
		return 200.0 + 300.0 * (HEALPix.vec2lonlat(d).x - CENTRE.x)

	## Its ground under the massif's rock (PlanetData.ground_under_massif): no marsh here.
	func ground_under_massif(d: Vector3) -> float:
		return sample_height_for_direction(d)

	## How far a marsh lies over its rock (PlanetData.marsh_over_rock).
	func marsh_over_rock(_d: Vector3) -> float:
		return marsh


func test_one_stands_on_the_marsh_that_covers_a_massif_s_rock() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var data := OneMassif.new()
	data.zones = [MountainRelief.prepare_zone(_record({"dm_kind": "alpine"}), RADIUS * PI / 180.0)]
	var up := HEALPix.lonlat2vec(CENTRE.x, CENTRE.y)
	var rock := MountainRelief.dm_massif_surface(data, up).x
	assert_gt(rock, 20.0)
	assert_eq(MountainRelief.rock_over(data, up), rock)
	data.marsh = rock - 5.0
	assert_almost_eq(MountainRelief.rock_over(data, up), 5.0, 1e-3)
	data.marsh = rock + 5.0
	assert_eq(MountainRelief.rock_over(data, up), 0.0, "all of it under the marsh")


func test_a_country_s_trees_climb_its_massif_from_where_its_ground_comes_out_of_the_plain() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var sites := preload("res://scenes/planet/nova/nova_sites.gd")
	var ids: Array = sites.SITES.map(func(e: Array) -> String: return e[0])
	var trees := ids.find("+massif")
	assert_true(sites.climbs(trees) and sites.climbs(ids.find("massif/slope")) and not sites.climbs(ids.find("!canyon")))
	assert_true(sites.is_exclusion(trees), "they grow where no massif is")
	assert_true(sites.keeps(trees, "") and sites.keeps(trees, "massif/foot") and sites.keeps(trees, "massif/slope") \
			and not sites.keeps(trees, "massif/crest"))
	var data := OneMassif.new()
	data.zones = [MountainRelief.prepare_zone(_record({"dm_kind": "alpine", "dm_snow_m": 4000.0, "dm_tree_m": 1500.0}), RADIUS * PI / 180.0)]
	var middle := HEALPix.lonlat2vec(CENTRE.x, CENTRE.y)
	var site: GDScript = load("res://scenes/planet/nova/sites/massif_site.gd")
	var context := [[site, site.chunk(data, 4096, HEALPix.vec2pix_nest(4096, middle))]]
	# A neighbour on the same tile, far from the chunk: it changes nothing there, and the massif is still told alone.
	var aside := PackedVector2Array([CENTRE + Vector2(0.6, 0.0), CENTRE + Vector2(0.7, 0.0), CENTRE + Vector2(0.7, 0.1)])
	data.zones.append(MountainRelief.prepare_zone(
			_record({"name": "voisin", "seed": 12, "dm_kind": "old", "polygon": aside}), RADIUS * PI / 180.0))
	var near: RefCounted = site.chunk(data, 4096, HEALPix.vec2pix_nest(4096, middle))
	var wide: RefCounted = site.chunk(data, 32, HEALPix.vec2pix_nest(32, middle))
	assert_true(near._alone == data.zones[0] and not near._several and wide._several)
	for i in 40:
		var up := HEALPix.lonlat2vec(CENTRE.x + 0.0001 * i, CENTRE.y)
		assert_eq(near.surface(up), wide.surface(up), "the same rock either way")
	var seen := {}
	for i in 4000:
		var up := HEALPix.lonlat2vec(CENTRE.x + 0.00012 * i, CENTRE.y)
		var chunk_m := data.sample_height_for_direction(up) - 5.0  # the ground the chunk draws, a little off
		var here: String = sites.site_at(context, up, chunk_m)
		var lift: Vector4 = sites.lift_at(context, up, here)
		seen[here] = int(seen.get(here, 0)) + 1
		if here == "massif/slope":
			assert_between(chunk_m + lift.x, chunk_m, 1500.0, "on the drawn slope, under the tree line")
			if lift.x > 15.0 and i % 16 == 0:
				var rock := MountainRelief.dm_massif_surface(data, up)
				assert_almost_eq(lift.x, rock.x + 5.0, 25.0, "the massif's own height, but for the cracks its mesh steps over")
		elif here == "massif/crest":
			assert_gt(chunk_m + lift.x, 1500.0)
		else:
			assert_eq(lift, Vector4.ZERO, "on the plain")
	# Fallen rock: under walls only, on a slope that holds it, and none on Tarsis 3's massifs nor on the plain.
	var scree := ids.find("massif/scree")
	assert_eq(scree, sites.SCREE)
	assert_true(sites.climbs(scree) and not sites.is_exclusion(scree) and sites.keeps(scree, "massif/slope") \
			and sites.keeps(scree, "massif/crest") and not sites.keeps(scree, "massif/foot") and not sites.keeps(scree, ""))
	var dm: RefCounted = data.zones[0].dm
	var stony := 0
	for i in 4000:
		var up := HEALPix.lonlat2vec(CENTRE.x - 0.2 + 0.0001 * i, CENTRE.y + 0.02)
		var share: float = sites.scree_at(context, up, 200.0)
		assert_between(share, 0.0, 1.0)
		if share < 0.5:
			continue
		stony += 1
		var here := float(dm.HeightAt(up, RADIUS, 50.0, 1.0))
		var tallest := 0.0
		for k in 48:
			var far := HEALPix.lonlat2vec(CENTRE.x - 0.2 + 0.0001 * i + 0.0035 * cos(TAU * k / 48.0), CENTRE.y + 0.02 + 0.003 * sin(TAU * k / 48.0))
			tallest = maxf(tallest, float(dm.HeightAt(far, RADIUS, 50.0, 1.0)) - here)
		assert_gt(tallest, 90.0, "a wall over it, within 300 m")
	assert_between(stony, 10, 1500, "belts, not whole slopes")
	assert_eq(float(_native("").TalusAt(middle, RADIUS, 1.0)), 0.0, "a massif without a kind has none")
	assert_eq(sites.scree_at(context, HEALPix.lonlat2vec(CENTRE.x + 0.45, CENTRE.y), 200.0), 0.0, "nor the plain")
	# A piece of the far carpet lies along the slope, and is cut where the rock falls away.
	var scatter: GDScript = load("res://scenes/planet/nova/nova_scatter.gd")
	var cut := 0
	for i in 60:
		var up := HEALPix.lonlat2vec(CENTRE.x + 0.008 * i, CENTRE.y)
		var lies: Array = scatter.sheet_on_rock(context, up, RADIUS, 0.1 * i, 66.0)
		cut += int(int(lies[2]) != 511)
		assert_true(int(lies[2]) != 0, "one point at least lies on the rock")
		var frame: Basis = scatter._basis_on(lies[1], 0.1 * i)
		for k in 9:
			@warning_ignore("integer_division")
			var to := (frame.x * (k % 3 - 1) + frame.z * (k / 3 - 1)) * 66.0
			var rock: float = sites.rock_at(context, (up + to / RADIUS).normalized(), 8.25)
			if int(lies[2]) & (1 << k):
				assert_lt(float(lies[0]) + to.dot(up) - rock, 8.7, "no crown drawn far over the rock")
	assert_between(cut, 1, 59, "whole on even slopes, cut on broken ones")
	assert_eq(seen.size(), 4, "off it, its foot, its slopes, its crests: %s" % seen)
