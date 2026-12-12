extends GutTest
## The fine sub-grid of a chunk refined for the pack canyons' walls alone, in C# (TileFrameNative.Refine.cs, through
## GradeRefine.build's [param native]) against the GDScript it stands for (GradeRefine.use_native_pack = false), BIT FOR
## BIT: every array of every surface of the mesh, and the collision faces (doubles: what float32 mesh vertices would
## hide). A C# half that served no patch would pass every equality, so the patches it built are counted too.
##
## A synthetic planet: random tiles round R045's spot on Tarsis 3's radius, R045's record (CanyonLines.RELIEF)
## registered for the tile, the finest chunks across its north and south walls.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_pack_refine_native.gd -gexit

const ModifierPackScript := preload("res://scenes/planet/modifier_pack.gd")
const Lines := preload("res://scenes/planet/canyon/canyon_lines.gd")
const PlanetDataScript := preload("res://scenes/planet/planet_data.gd")
const R := 6356000.0
const MPD := R * PI / 180.0
const LON := 97.30832
const LAT := -9.68155
const NSIDE := 1024
const DEPTH := 13
const TILE_RES := 32
const STRINGS := ["canyon", "depth", "width_top", "width_bottom", "profile", "staircase", "u", "along_start_m",
		"along_end_m", "line_length_m", "name", "R045"]

var _pd: PlanetData = null


func after_each() -> void:
	GradeRefine.use_native_pack = true


func _ll(x: float, y: float) -> Vector2:
	return Vector2(LON + x / (MPD * cos(deg_to_rad(LAT))), LAT + y / MPD)


func _dir(x: float, y: float) -> Vector3:
	var p := _ll(x, y)
	return HEALPix.lonlat2vec(p.x, p.y)


func _put(b: PackedByteArray, size: int, v: Variant, kind: String) -> void:
	var o := b.size()
	b.resize(o + size)
	match kind:
		"u16":
			b.encode_u16(o, v)
		"u32":
			b.encode_u32(o, v)
		"s32":
			b.encode_s32(o, v)
		"f32":
			b.encode_float(o, v)


func _prop(b: PackedByteArray, key: int, v: Variant, sid: bool) -> void:
	_put(b, 2, key, "u16")
	b.append(1 if sid else 0)
	b.append(0)
	_put(b, 4, v, "u32" if sid else "f32")


## R045's record (914 m deep, 4 574 m rim to rim, 1 026 m of floor) on a straight east-west line 40 km long.
func _record() -> PackedByteArray:
	var pts := PackedVector2Array()
	for i in 17:
		pts.append(_ll(-20000.0 + i * 2500.0, 0.0))
	var b := PackedByteArray()
	_put(b, 2, 0, "u16")
	b.append(ModifierPackScript.COVERAGE_PARTIAL)
	b.append(8)
	_put(b, 4, 1, "s32")
	_put(b, 2, pts.size(), "u16")
	_put(b, 2, 0, "u16")
	_prop(b, 7, 0.0, false)
	_prop(b, 8, 40000.0, false)
	_prop(b, 1, 914.0, false)
	_prop(b, 9, 40000.0, false)
	_prop(b, 10, 11, true)
	_prop(b, 4, 5, true)
	_prop(b, 3, 1026.0, false)
	_prop(b, 2, 4574.0, false)
	for p: Vector2 in pts:
		_put(b, 4, int(round(p.x * 1.0e7)), "s32")
		_put(b, 4, int(round(p.y * 1.0e7)), "s32")
	return b


func _canyon_set() -> RefCounted:
	var rec := _record()
	var tile := PackedByteArray()
	_put(tile, 2, 1, "u16")
	_put(tile, 2, 1, "u16")
	tile.append(ModifierPackScript.KIND_CANYON)
	tile.append(0)
	_put(tile, 2, 1, "u16")
	_put(tile, 4, rec.size(), "u32")
	tile.append_array(rec)
	var pack = ModifierPackScript.new()
	pack._apply_manifest({"strings": STRINGS})
	var recs: Array = pack.decode_tile(tile, MPD, ModifierPackScript.MASK_ALL | ModifierPackScript.MASK_CANYON)["canyon_lines"]
	return Lines.build_set(Lines.lines_from_records(recs, MPD), MPD)


func _tile_image(seed_value: int) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var img := Image.create(TILE_RES, TILE_RES, false, Image.FORMAT_RF)
	for y in TILE_RES:
		for x in TILE_RES:
			img.set_pixel(x, y, Color(0.5 + rng.randf_range(-0.01, 0.01), 0, 0))
	return img


func _planet() -> PlanetData:
	if _pd != null:
		return _pd
	var pd = PlanetDataScript.new()
	pd.planet_name = "pack_refine_native"
	pd.radius = R
	pd.max_height = 10700.0
	pd.height_offset = -1700.0
	pd.terrain_exaggeration = 1.0
	pd.chunk_heightmap_res = TILE_RES
	pd.chunk_resolution = 32
	pd.max_quadtree_depth = DEPTH
	pd.chunk_heightmaps_dir = ""
	pd.export_nside = NSIDE
	pd.export_nside_min = 1
	pd.chunk_is_pyramid = true
	var ipix: int = HEALPix.vec2pix_nest(NSIDE, _dir(0, 0))
	var around: Array = [ipix]
	around.append_array(HEALPix.get_neighbors_nest(NSIDE, ipix).values())
	var seed_value := 70
	for t: Variant in around:
		seed_value += 1
		pd.store_chunk_image("hp_n%d_p%d" % [NSIDE, int(t)], _tile_image(seed_value), [])
	pd._cy_tiles = Lines.make_registry(NSIDE)
	if pd._cy_tiles == null:
		return null
	var s := _canyon_set()
	for t: Variant in around:
		pd._cy_tiles.Put((NSIDE << 32) | int(t), s if int(t) == ipix else null)
	pd.warm_mountains()
	_pd = pd
	return pd


## The finest chunks across both walls of the line (rim at ~2.3 km from the axis, floor half-width 0.5 km).
func _wall_chunks() -> Array:
	var ns := 1 << DEPTH
	var out: Array = []
	for p: Vector2 in [Vector2(0, 1500), Vector2(0, 2000), Vector2(2500, 1800), Vector2(0, -1700), Vector2(-2500, -2100)]:
		var ip := HEALPix.vec2pix_nest(ns, _dir(p.x, p.y))
		if not out.has(ip):
			out.append(ip)
	return out


func _mesh(pd: PlanetData, ip: int, native: bool) -> ArrayMesh:
	GradeRefine.use_native_pack = native
	var ns := 1 << DEPTH
	var mesh := PlanetChunk.generate_mesh_healpix(pd, ns, ip, pd.chunk_resolution,
			PlanetChunk.snap_to_f32(HEALPix.pix2vec_nest(ns, ip) * pd.radius))
	GradeRefine.use_native_pack = true
	return mesh


func _faces(pd: PlanetData, ip: int, native: bool) -> PackedVector3Array:
	GradeRefine.use_native_pack = native
	var shape := PlanetChunk.generate_collision_shape_healpix(pd, 1 << DEPTH, ip, pd.chunk_resolution)
	GradeRefine.use_native_pack = true
	return shape.get_faces()


func test_the_assembly_is_there() -> void:
	assert_true(_planet() != null, "the C# assembly is usable")


func test_wall_chunks_are_identical_and_served() -> void:
	var pd := _planet()
	if pd == null:
		fail_test("no C# assembly")
		return
	var before := GradeRefine.native_pack_patches
	var refined := 0
	for ip: int in _wall_chunks():
		var slow := _mesh(pd, ip, false)
		var fast := _mesh(pd, ip, true)
		assert_eq(fast.get_surface_count(), slow.get_surface_count(), "chunk %d: as many surfaces" % ip)
		for si in mini(fast.get_surface_count(), slow.get_surface_count()):
			var a: Array = fast.surface_get_arrays(si)
			var b: Array = slow.surface_get_arrays(si)
			for k in Mesh.ARRAY_MAX:
				assert_true(a[k] == b[k], "chunk %d: surface %d, array %d bit for bit" % [ip, si, k])
		if bool(slow.get_meta("canyon_refined", false)):
			refined += 1
		var fa := _faces(pd, ip, true)
		var fb := _faces(pd, ip, false)
		assert_eq(fa.size(), fb.size(), "chunk %d: as many collision faces" % ip)
		assert_true(fa == fb, "chunk %d: collision faces bit for bit" % ip)
	assert_gt(refined, 0, "the fixture refines pack walls (%d chunks)" % refined)
	assert_gt(GradeRefine.native_pack_patches - before, refined, "the C# half built the patches (mesh and collision)")


## Any other refinement in the context keeps the whole chunk on the GDScript path: a pad, a village, a profiled
## line, a cave opening (a CaveRefine record without "pack").
func test_other_refinements_stay_gdscript() -> void:
	var pd := _planet()
	if pd == null:
		fail_test("no C# assembly")
		return
	var ns := 1 << DEPTH
	var ip: int = _wall_chunks()[0]
	var frame: PlanetData.TileFrame = pd.make_tile_frame()
	pd.prepare_mountain_frame(frame, ns, ip)
	var native := {"frame": frame, "ipix": HEALPix.vec2pix_nest(NSIDE, _dir(0, 0)), "nside": NSIDE, "spacing": 25.0}
	var grid: Array = HEALPix.get_pixel_grid(ns, ip, 32)
	var h := PackedFloat64Array()
	h.resize(33 * 33)
	var band := PackedByteArray()
	band.resize(33 * 33)
	var pack := {"canyon": pd.pack_canyon_set(ip, ns), "pack": true, "steep_tan": 1.73}
	var cave := CaveRefine.zone(Transform3D(), [Rect2(0, 0, 10, 10)])
	var base := {"m_per_deg": MPD, "floor_margin": 1.0}
	for case: Array in [["a pad", {"pads": [{}], "caves": [pack]}], ["a village", {"villages": [{}], "caves": [pack]}],
			["a profiled line", {"pieces": [{}], "caves": [pack]}], ["a cave opening", {"caves": [pack, cave]}],
			["no pack record", {"caves": [cave]}]]:
		var ctx := base.duplicate()
		ctx.merge(case[1])
		var out := GradeRefine._build_pack_native(pd, ns, ip, 32, grid, h, band, ctx, PackedByteArray(), true, [],
				native, 25.0, ctx["caves"])
		assert_eq(int(out.get("status", -1)), 2, "%s: back to GDScript" % case[0])
	var moved := band.duplicate()
	moved[100] = 1
	var ctx2 := base.duplicate()
	ctx2["caves"] = [pack]
	var out2 := GradeRefine._build_pack_native(pd, ns, ip, 32, grid, h, moved, ctx2, PackedByteArray(), true, [],
			native, 25.0, [pack])
	assert_eq(int(out2.get("status", -1)), 2, "a vertex the railway rule moved: back to GDScript")
