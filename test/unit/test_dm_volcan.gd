extends GutTest
## DmVolcanRelief: the volcanoes shaped by Dying Mountain (relief = "dying_mountain"
## on the record). They ride VolcanoRelief, so the mesh, the collision and every
## ground query stand on one volcano; the C# twin (DmVolcanNative) must equal the
## GDScript reference bit for bit, inside a MountainSetNative mixed with a cone.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_dm_volcan.gd

const RADIUS := 1000000.0
const CENTRE := Vector2(12.0, 20.0)

var _mpd: float = RADIUS * PI / 180.0


func _ll_offset(c: Vector2, east_m: float, north_m: float) -> Vector2:
	return c + Vector2(east_m / _mpd / cos(deg_to_rad(c.y)), north_m / _mpd)


## A Dying Mountain cinder cone at [param c] (the "scories" study's size).
func _dm(c: Vector2, style: Dictionary = {}) -> VolcanoRelief.Volcano:
	var s := {"seed": 914, "has_lava_lake": 1, "relief": VolcanoRelief.RELIEF_DM}
	s.merge(style, true)
	return VolcanoRelief.prepare(VolcanoRelief.debug_record("cinder_cone", c, s))


func _dir(c: Vector2, east_m: float, north_m: float) -> Vector3:
	var ll := _ll_offset(c, east_m, north_m)
	return HEALPix.lonlat2vec(ll.x, ll.y)


func test_the_record_switches_the_shape() -> void:
	var dm := _dm(CENTRE)
	assert_true(dm.dm != null, "relief = dying_mountain builds the Dying Mountain shape")
	var cone := VolcanoRelief.prepare(VolcanoRelief.debug_record("cinder_cone", CENTRE, {"seed": 914}))
	assert_true(cone.dm == null, "no relief field: the cone")
	var dome := VolcanoRelief.prepare(VolcanoRelief.debug_record("lava_dome", CENTRE,
			{"relief": VolcanoRelief.RELIEF_DM}))
	assert_true(dome.dm == null, "no crater to shape: the cone stays")
	assert_eq(dm.reach_m(), dm.dm.reach)
	assert_true(dm.dm.reach <= dm.rb * (1.0 + dm.irr), "the outline stays inside the exporter's reach")


func test_a_cinder_cone_has_its_crater_and_fades_to_nothing() -> void:
	var v := _dm(CENTRE)
	var rim := 0.0
	for i in 360:
		var a := deg_to_rad(float(i))
		rim = maxf(rim, v.dm.height(125.0 * cos(a), 125.0 * sin(a), 2.0))
	var vent: float = v.dm.height(0.0, 0.0, 2.0)
	assert_between(rim, 120.0, 200.0, "the rim stands about the record's 150 m")
	assert_lt(vent, rim - 30.0, "the vent sits in a crater")
	assert_eq(v.dm.height(v.dm.reach + 5.0, 0.0, 2.0), 0.0)
	# The terrain layer is the base under the fine mesh: the relief, sink() lower, back to the ground at the reach.
	assert_almost_eq(VolcanoRelief.offset(_dir(CENTRE, 0.0, 0.0), RADIUS, v, 2.0), vent - v.dm.sink(), 0.001)
	assert_eq(VolcanoRelief.offset(_dir(CENTRE, v.dm.reach + 5.0, 0.0), RADIUS, v, 2.0), 0.0)
	assert_eq(VolcanoRelief.offset(_dir(CENTRE, 0.0, 0.0), RADIUS, v, 0.5 * v.dm.base_r), 0.0,
			"dropped on a grid too coarse for it, like the cone")


func test_golden_heights() -> void:
	# Pinned values: a change of the shape must be deliberate (bump VolcanoRelief.DM_VERSION).
	var v := _dm(CENTRE)
	var got := PackedFloat64Array()
	for p in [Vector3(0.0, 0.0, 2.0), Vector3(90.0, -40.0, 2.0), Vector3(-210.0, 130.0, 8.0), Vector3(180.0, 60.0, 30.0)]:
		got.append(v.dm.height(p.x, p.y, p.z))
	var want := PackedFloat64Array(GOLDEN)
	for i in want.size():
		assert_eq(got[i], want[i], "golden height %d" % i)


func test_native_is_bit_identical_to_the_gdscript_reference() -> void:
	assert_true(VolcanoRelief.dm_native_available(), "the C# assembly must be built")
	var vols: Array = [
		_dm(CENTRE),
		VolcanoRelief.prepare(VolcanoRelief.debug_record("cinder_cone", _ll_offset(CENTRE, 500.0, 200.0),
				{"seed": 3, "relief": VolcanoRelief.RELIEF_DM, "dm_breche": 30.0, "dm_effondrement": 0.6})),
		VolcanoRelief.prepare(VolcanoRelief.debug_record("cinder_cone", _ll_offset(CENTRE, -700.0, 300.0),
				{"seed": 5})),
	]
	var mset: RefCounted = MountainRelief.build_set([], [], vols)
	assert_true(mset != null, "set built")  # GUT cannot stringify a C# object
	assert_eq(mset.VolcanoCount(), 3)
	var mismatches := 0
	var nonzero := 0
	for i in 3000:
		var d := _dir(CENTRE, fmod(i * 7919.0, 2400.0) - 1200.0, fmod(i * 104729.0, 2000.0) - 1000.0)
		for pitch in [0.5, 2.0, 8.0, 40.0, 200.0]:
			var gd := MountainRelief.offset(d, RADIUS, [], [], pitch, vols)
			var cs: float = mset.Offset(d, RADIUS, pitch)
			if gd != cs:
				mismatches += 1
			if gd != 0.0:
				nonzero += 1
		if MountainRelief.core(d, RADIUS, [], [], vols) != float(mset.Core(d, RADIUS)):
			mismatches += 1
		if MountainRelief.mask(d, RADIUS, [], [], 60.0, vols) != float(mset.Mask(d, RADIUS, 60.0)):
			mismatches += 1
	assert_gt(nonzero, 2000)
	assert_eq(mismatches, 0, "C# and GDScript must agree bit for bit")


const GOLDEN := [100.0, 135.86689614575545, 37.910801310081666, 71.97764055908094]


# ===================================================================
# Fine mesh (DmFineMesh): the same on every run, and on the terrain layer's own heights
# ===================================================================

func test_fine_mesh_is_reproducible_and_stands_on_the_reference_heights() -> void:
	var v := _dm(CENTRE)
	assert_true(v.native != null and v.native.has_method("BuildMesh"), "the C# assembly must be built")
	var gn := 9
	var gpitch := 100.0
	var ground := PackedFloat64Array()
	ground.resize(gn * gn)
	for i in gn * gn:
		ground[i] = 40.0 + 0.5 * float(i % gn) - 0.25 * float(i / gn)  # a tilted plane
	var pitch := 4.0
	var a: Array = v.native.BuildMesh(RADIUS, pitch, 64, ground, gn, gpitch, 25.0)
	var b: Array = v.native.BuildMesh(RADIUS, pitch, 64, ground, gn, gpitch, 25.0)
	assert_gt(a.size(), 4, "several pieces")
	assert_eq(a.size(), b.size())
	var same := true
	for i in a.size():
		if a[i][0] != b[i][0] or a[i][1] != b[i][1] or a[i][2] != b[i][2]:
			same = false
	assert_true(same, "two builds give the same arrays (threads do not change the result)")
	# Every vertex inside the rim stands on the GDScript reference height over the ground plane.
	var east: Vector3 = v.native.East()
	var north: Vector3 = v.native.North()
	var g0: float = ground[(gn / 2) * gn + gn / 2]
	var origin := v.c * (RADIUS + g0)
	var worst := 0.0
	var checked := 0
	for p in a:
		var verts: PackedVector3Array = p[0]
		for k in range(0, verts.size(), 97):
			var pos := origin + verts[k]
			var d := pos.normalized() - v.c
			var x := d.dot(east) * RADIUS
			var y := d.dot(north) * RADIUS
			if sqrt(x * x + y * y) > 0.85 * v.dm.reach:
				continue
			var gx := (x + 0.5 * (gn - 1) * gpitch) / gpitch
			var gy := (y + 0.5 * (gn - 1) * gpitch) / gpitch
			var rel: float = v.dm.height(x, y, pitch)
			if rel < DmVolcanRelief.FOOT_M:
				continue  # the apron is left to the terrain: the fine mesh dips under it there
			var want := 40.0 + 0.5 * gx - 0.25 * gy + rel
			worst = maxf(worst, absf(pos.length() - RADIUS - want))
			checked += 1
	assert_gt(checked, 100)
	assert_lt(worst, 0.02, "the fine mesh is the reference surface (m)")


func test_collision_tile_is_the_fine_surface() -> void:
	# The server's collision tile holds the same triangles as the client's tile at the same pitch, skirt left out.
	var pd := _flat_planet()
	var v := _dm(CENTRE)
	var field: GDScript = load("res://scenes/planet/volcano/dm_fine_field.gd")
	var rel: RefCounted = field.relief_of_volcano(pd, v)
	assert_true(rel != null, "a Dying Mountain volcano gives a relief")
	var near: Array[Vector2i] = field.tiles_near(rel, v.c, 200.0)
	assert_true(near.has(Vector2i(0, 0)) and near.has(Vector2i(-1, -1)), "the four tiles around the vent")
	assert_true(field.tiles_near(rel, _dir(CENTRE, 5000.0, 0.0), 200.0).is_empty(), "none far away")
	var shape: ConcavePolygonShape3D = field.collision_shape(rel, 0, 0)
	var faces := shape.get_faces()
	var cells := int(field.TILE_M / field.COLLISION_PITCH_M)
	assert_eq(faces.size(), cells * cells * 6)
	var arr: Array = field.tile_arrays(rel, 0.0, 0.0, field.TILE_M, field.COLLISION_PITCH_M)
	var verts: PackedVector3Array = arr[0]
	var idx: PackedInt32Array = arr[2]
	var same := true
	for k in range(0, faces.size(), 53):
		if faces[k] != verts[idx[k]]:
			same = false
	assert_true(same, "collision faces are the mesh's own vertices")


func test_a_chain_follows_its_ridge_line() -> void:
	# A ridge record with relief = dying_mountain: its terrain layer is flat, its chain rises along the line.
	assert_true(MountainRelief.dm_chain_available(), "the C# assembly must be built")
	var a := _ll_offset(CENTRE, -4000.0, 0.0)
	var b := _ll_offset(CENTRE, 4000.0, 0.0)
	var rec := {"polygon": PackedVector2Array([a, b]), "height_m": 500.0, "width_m": 1400.0, "seed": 9,
			"relief": VolcanoRelief.RELIEF_DM, "name": "essai"}
	var ridge := MountainRelief.prepare_ridge(rec, _mpd)
	assert_true(ridge.dm != null, "the chain is built")
	assert_eq(ridge.height_m, 0.0, "the terrain layer adds nothing")
	var plain := MountainRelief.prepare_ridge({"polygon": PackedVector2Array([a, b]), "height_m": 500.0}, _mpd)
	assert_true(plain.dm == null and plain.height_m == 500.0, "no relief field: the game's ridge")
	var crest := 0.0
	for i in 200:
		for j in 21:
			crest = maxf(crest, ridge.dm.Height(-3500.0 + 35.0 * i, -300.0 + 30.0 * j, 4.0))
	assert_between(crest, 350.0, 1200.0, "summits about the record's height")
	assert_eq(float(ridge.dm.Height(0.0, 3000.0, 4.0)), 0.0, "nothing far from the line")
	assert_true(ridge.dm.TouchesTile(-128.0, 200.0, 256.0) and not ridge.dm.TouchesTile(0.0, 4000.0, 256.0))
	var pd := _flat_planet()
	var field: GDScript = load("res://scenes/planet/volcano/dm_fine_field.gd")
	var rel: RefCounted = field.relief_of_chain(pd, ridge)
	var t1: Array = field.tile_arrays(rel, 0.0, 256.0, 256.0, 4.0)
	var t2: Array = field.tile_arrays(rel, 0.0, 256.0, 256.0, 4.0)
	assert_true(t1[0] == t2[0] and t1[1] == t2[1], "a tile is the same on every build")
	assert_eq((t1[0] as PackedVector3Array).size(), 65 * 65 + 4 * 64)


## A flat planet held in memory (no file, no network): 12 tiles of one grey.
func _flat_planet() -> PlanetData:
	var pd := PlanetData.new()
	pd.planet_name = "dm_volcan_test"
	pd.radius = RADIUS
	pd.max_height = 500.0
	pd.height_offset = 0.0
	pd.terrain_exaggeration = 1.0
	pd.chunk_heightmap_res = 16
	pd.chunk_resolution = 8
	pd.max_quadtree_depth = 6
	pd.export_nside = 1
	pd.export_nside_min = 1
	pd.chunk_is_pyramid = true
	pd.chunk_heightmaps_dir = ""
	for ipix in 12:
		var img := Image.create_empty(16, 16, false, Image.FORMAT_RF)
		img.fill(Color(0.2, 0.0, 0.0))
		pd.store_chunk_image("hp_n1_p%d" % ipix, img, [])
	return pd
