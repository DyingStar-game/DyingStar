extends GutTest
## The ground must be the same, bit for bit, on the Linux servers and on the players' Windows: the last bit of a sine, an angle or a
## power is the C library's, one on each. What the ground is computed from takes them from CanyonMath, DmDet, or PortableMath in GDScript.

const FOLDER := "res://scenes/planet/native/"
## Only sort out which lines are near, or turn the rock's look: nothing of theirs reaches a height.
const LET_BE := ["ShoreCliffNative.cs", "ShoreCliffShape.cs"]
const LIBRARY := "\\bMathF?\\.(Sin|Cos|SinCos|Tan|Asin|Acos|Atan|Atan2|Sinh|Cosh|Tanh|Pow|Exp|Log|Log2|Log10|Cbrt)\\s*\\("
const SCRIPTS := ["biome_relief", "mountain_noise", "mountain_relief", "rock_field_relief", "rock_impurity", "surface_noise",
		"volcano_relief", "dm_volcan_relief", "dune_relief", "road/grade_geom", "road/road_bridge", "road/road_terrain",
		"pad/pad_bed", "pad/pad_levels", "pad/village_bed", "pad/village_road_bed"]
const ENGINE := "(^|[^_a-zA-Z.])(sin|cos|tan|asin|acos|atan|atan2|pow|exp|log)\\("


func _calls(path: String, pattern: String, comment: String) -> PackedStringArray:
	var calls := RegEx.create_from_string(pattern)
	var out := PackedStringArray()
	var n := 0
	for line: String in FileAccess.get_file_as_string(path).split("\n"):
		n += 1
		if calls.search(line.get_slice(comment, 0)) != null:
			out.append("%s:%d: %s" % [path.get_file(), n, line.strip_edges()])
	return out


func test_no_shape_takes_its_maths_from_the_c_library() -> void:
	var read := 0
	for file: String in DirAccess.get_files_at(FOLDER):
		if file.ends_with(".cs") and not LET_BE.has(file):
			read += 1
			assert_eq(_calls(FOLDER + file, LIBRARY, "//"), PackedStringArray(), file)
	assert_gt(read, 30, "the files are where this test looks")
	for file: String in SCRIPTS:
		var path := "res://scenes/planet/%s.gd" % file
		assert_true(FileAccess.file_exists(path), path)
		assert_eq(_calls(path, ENGINE, "#"), PackedStringArray(), file)


## The bits themselves: the same line on every machine this test runs on.
## The planet's @tool scripts call these in the editor, which sets no static variable of a script without @tool: their lock was
## null there, and tarsis_3.tscn filled the log with errors (2026-12-22).
func test_what_the_editor_calls_is_a_tool_script() -> void:
	for path: String in ["portable_math", "canal_walls", "plateau_blocks", "volcano/massif_crystals"]:
		assert_true((load("res://scenes/planet/%s.gd" % path) as Script).is_tool(), path)


func test_the_same_bits_on_every_machine() -> void:
	if PortableMath.native() == null:
		pending("no C# assembly")
		return
	var got := PackedFloat64Array()
	for k in 4000:
		var x := float(k) * 0.00371 - 7.42
		got.append_array([PortableMath.sine(x), PortableMath.cosine(x), PortableMath.arc_sine(x / 7.5),
				PortableMath.arc_tangent2(x, 3.1 - x * 0.375), PortableMath.power(absf(x) + 0.0078125, 1.7)])
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(got.to_byte_array())
	for nside: int in [4, 256, 8192]:
		for k in 24:
			@warning_ignore("integer_division")
			for row: PackedVector3Array in HEALPix.get_pixel_grid(nside, 12 * nside * nside / 24 * k + k % 7, 8):
				ctx.update(row.to_byte_array())
	assert_eq(ctx.finish().hex_encode().substr(0, 16), "746ab51233617b03")


## The C# HEALPix against the GDScript's own formulas, the engine's sines within a few last bits of them.
func test_healpix_says_the_same_without_the_assembly() -> void:
	var native: RefCounted = PortableMath.native()
	if native == null:
		pending("no C# assembly")
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var worst := 0.0
	var other := 0
	for k in 3000:
		var nside: int = [1, 16, 256, 8192][k % 4]
		var ipix := rng.randi_range(0, 12 * nside * nside - 1)
		var one := HEALPix.pix2vec_nest(nside, ipix)
		var grid := HEALPix.get_pixel_grid(nside, ipix, 4)
		var face := HEALPix.pix2face_xy(nside, ipix)
		var at := HEALPix._vec_to_face_xy(one, face.face, nside)
		PortableMath._native = null
		worst = maxf(worst, one.distance_to(HEALPix.pix2vec_nest(nside, ipix)))
		var plain := HEALPix.get_pixel_grid(nside, ipix, 4)
		for y in 5:
			for x in 5:
				worst = maxf(worst, (grid[y][x] as Vector3).distance_to(plain[y][x]))
		worst = maxf(worst, at.distance_to(HEALPix._vec_to_face_xy(one, face.face, nside)) / nside)
		if HEALPix.vec2pix_nest(nside, one) != ipix:
			other += 1
		PortableMath._native = native
		if HEALPix.vec2pix_nest(nside, one) != ipix:
			other += 1
	assert_lt(worst, 2e-15)
	assert_eq(other, 0, "a pixel's middle is in it")
