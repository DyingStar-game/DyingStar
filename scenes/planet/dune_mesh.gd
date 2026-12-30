extends RefCounted
## The dunes of a terrain chunk cut finer than its grid where the sand turns (native/DuneMeshNative.cs): crests are edges
## of a few metres on a grid of 25 m, in the drawn mesh and in the collision alike — both builders (PlanetChunk) come
## through [method begin] with the same fineness, so the server and the players stand on the same triangles.
##
## Without the C# half (a stale assembly, DuneRelief.use_native off) the chunks keep the dunes of their own grid.

const NATIVE_PATH := "res://scenes/planet/native/DuneMeshNative.cs"
const NATIVE_METHODS: Array[String] = ["Begin", "Missing", "Build", "Corners", "Grid", "Quads", "Count", "Positions", "Normals",
		"Pairs", "Detail", "Colors", "Bytes", "Floats", "Rocks", "Steps", "Triangles", "Faces", "Ground"]

## By the grid's pitch, up to (m): how many times a cell may be halved, and how far (m) the ground drawn may stand off the
## dunes. About a pixel at the distance each level is drawn from. None past the last.
const FINENESS: Array[Array] = [[30.0, 3, 0.2], [60.0, 2, 1.0], [130.0, 2, 2.5], [260.0, 2, 5.0]]
## A border's skirt hangs this many times the coarser neighbour's tolerance.
const SKIRT_TOLS := 2.5
## Begin's answers (DuneMeshNative).
const READY := 1
const MASKS_MISSING := 2
## Rounds of missing dune masks before a chunk goes without its fine dunes.
const MASK_ROUNDS := 6

## Off for the comparisons of the tests and probes: the chunks keep the dunes of their own grid.
static var enabled := true
static var _script: Script = null
static var _asked := false


## [levels, tolerance m] of a grid of pitch [param pitch_m], or [] where it stays as it is.
static func fineness(pitch_m: float) -> Array:
	for step in FINENESS:
		if pitch_m <= float(step[0]):
			return [step[1], step[2]]
	return []


## The skirt (m) of a chunk of pitch [param pitch_m]: deep enough for a neighbour one level coarser.
static func skirt_m(pitch_m: float) -> float:
	var next := fineness(pitch_m * 2.0)
	return SKIRT_TOLS * float(next[1] if not next.is_empty() else FINENESS[-1][2])


## Loaded once, off the worker pool with the other chunk scripts (NativeScript.warm).
static func _native_script() -> Script:
	if not _asked:
		_script = NativeScript.load_usable(NATIVE_PATH, NATIVE_METHODS)
		_asked = true
	return _script


## The fine dunes of a chunk read (DuneMeshNative.Begin), to be built; null where there is nothing to refine.
## [param dirs]: its grid directions row by row. [param heights], [param at]: the final heights and where the vertices
## stand. [param moved]: {band, carved}, the vertices something else than the dunes moved.
## [param seam]: {coarser: the STITCH_* sides that meet a coarser chunk, blend: vertex index → share of its level}.
static func begin(data: PlanetData, dirs: PackedVector3Array, res: int, pitch_m: float, heights: PackedFloat32Array,
		at: PackedVector3Array, moved: Dictionary, seam: Dictionary = {}) -> RefCounted:
	var fine := fineness(pitch_m)
	if not enabled or fine.is_empty() or data._dune_native == null or _native_script() == null:
		return null
	var blend := PackedFloat32Array()
	var shares: Dictionary = seam.get("blend", {})
	if not shares.is_empty():
		blend.resize(dirs.size())
		for i: int in shares:
			blend[i] = shares[i]
	var native: RefCounted = _script.new()
	for _round in MASK_ROUNDS:
		var answer: int = native.Begin(data._dune_native, dirs, res, heights, at, moved.get("band", PackedByteArray()),
				moved.get("carved", PackedByteArray()), blend, int(seam.get("coarser", 0)), pitch_m, pitch_m * 2.0,
				int(fine[0]), float(fine[1]), data.radius)
		if answer != MASKS_MISSING:
			return native if answer == READY else null
		for ipix: int in native.Missing():
			data.dune_mask(ipix)
	# A mask still provisional (its modifier tiles are streaming): the grid's own dunes, not to be kept on disk.
	data.climb_mark()
	return null


## Adds the vertices and triangles of [param native] at the end of a chunk's surface [param arrays] (Mesh.ARRAY_*).
static func append_to(arrays: Array, native: RefCounted, centre: Vector3) -> void:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var first := vertices.size()
	vertices.append_array(native.Positions(centre))
	arrays[Mesh.ARRAY_VERTEX] = vertices
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	normals.append_array(native.Normals())
	arrays[Mesh.ARRAY_NORMAL] = normals
	if arrays[Mesh.ARRAY_TANGENT] != null:
		arrays[Mesh.ARRAY_TANGENT] = native.Floats(arrays[Mesh.ARRAY_TANGENT], 4, false)
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	uvs.append_array(native.Pairs(uvs))
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var uv2s: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	uv2s.append_array(native.Detail(uv2s))
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	colors.append_array(native.Colors(colors))
	arrays[Mesh.ARRAY_COLOR] = colors
	var offsets: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	@warning_ignore("integer_division")
	arrays[Mesh.ARRAY_CUSTOM0] = native.Floats(offsets, offsets.size() / first, true)
	if arrays[Mesh.ARRAY_CUSTOM1] != null:
		arrays[Mesh.ARRAY_CUSTOM1] = native.Rocks(arrays[Mesh.ARRAY_CUSTOM1])
	if arrays[Mesh.ARRAY_CUSTOM2] != null:
		arrays[Mesh.ARRAY_CUSTOM2] = native.Steps(arrays[Mesh.ARRAY_CUSTOM2])
	if arrays[Mesh.ARRAY_CUSTOM3] != null:
		arrays[Mesh.ARRAY_CUSTOM3] = native.Bytes(arrays[Mesh.ARRAY_CUSTOM3], 4)
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	indices.append_array(native.Triangles(first))
	arrays[Mesh.ARRAY_INDEX] = indices


## What the scattered objects stand on over the cut cells (NovaScatter.Ground.fine): DuneMeshNative.Ground and the body's
## radius its heights are over, added to [param fine], the cells another change of the ground cut finer (empty: none), which
## stay as it gave them. [param native]: null without dunes.
static func ground_of(native: RefCounted, radius: float, fine: Array = []) -> Array:
	if native == null or not (native.Quads() as PackedByteArray).has(1):
		return fine
	var ground: Array = native.Ground()
	ground.append(radius)
	if fine.is_empty():
		return ground
	var levels: PackedByteArray = fine[0]
	var starts: PackedInt32Array = fine[1]
	var heights: PackedFloat32Array = fine[2]
	var turned: PackedByteArray = fine[3]
	var cut: PackedByteArray = ground[0]
	var cut_from: PackedInt32Array = ground[1]
	for q in cut.size():
		if cut[q] != 0 and levels[q] == 0:
			levels[q] = cut[q]
			starts[q] = heights.size() + cut_from[q]
	heights.append_array(ground[2])
	turned.append_array(ground[3])
	return [levels, starts, heights, turned, radius]
