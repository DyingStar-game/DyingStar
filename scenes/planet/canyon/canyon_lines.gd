extends RefCounted
## The canyon lines of the terrain-modifier pack (kind 13, export_canyons.py, layout "clipped_v2"), carved by the
## canyon code: one CanyonPackSetNative per pack tile, registered in a
## CanyonTilesNative the sampler asks (PlanetData.pack_canyon_set).
##
## A record is a PIECE of a line: the part inside the tile's box grown by the line's reach, simplified for the level,
## with the abscissa of its first and last vertex along the whole line (along_start_m, along_end_m, line_length_m,
## metres from the head) and the line's fields (depth below the surrounding ground, width_top rim to rim, width_bottom
## of the floor, profile). Stage 1 carves one class only (accepts): staircase lines 1 to 8 km wide, the regional
## canyons; the giant troughs, the u and v profiles, the canyon zones and the cliffs are not drawn yet.
##
## The depth is RELATIVE to the local ground (the floor at ground - depth, the rim at the ground: the floor follows the
## ground's long slopes, a trunk descending a kilometre or two from its head to its mouth), the strata are ABSOLUTE: a
## regional stack (STACKS) of horizontal beds repeated without end above and below its datum, so the same bed stands at
## the same altitude on both walls, in the tributaries and in the neighbouring canyons of the plateau, and a canyon of
## any depth finds beds to cut. The walls wander by a noise read at the planet position (the same in every tile).
##
## A line may carry an ABSOLUTE floor profile instead (stage 5, export/planet/canyons.py "floor_profile"): the records'
## floor_n / floor_i0 / floor_ds and their repeated floor_z (floor altitude, m) and floor_w (width_top, width_bottom and
## nominal depth in 4 m units, bits 0-11 / 12-21 / 22-30), one per point of a profile uniform along the line (point i at i x floor_ds m
## from the head; a record holds the points its piece needs). The floor is then the profile's altitude wherever the
## ground stands above it and the depth max(0, ground - floor): the floor descends the line however the ground rises and
## falls under it, and the canyon opens where the ground drops below its floor (a mouth). The record's depth / width_top
## / width_bottom stay the line's nominal values: what an older reader carves, and every wavelength of the relief.
##
## Pure static functions; built from worker threads (PlanetData.get_chunk_modifiers' callers), read-only afterwards.

const NATIVE_PATH := "res://scenes/planet/native/CanyonPackSetNative.cs"
const NATIVE_METHODS: Array[String] = ["SetStack", "SetOrigin", "SetPlanNoise", "AddLine", "AddLineEx", "SetRelief",
		"ReliefOn", "ReliefRevision", "Finish", "Offset",
		"SurfaceAt", "Shade", "Near", "CrackMask", "BedAt", "BedBounds", "StationZ", "LineCount", "IsReady", "AddCliff",
		"HasCliffs", "CliffFeet", "CliffOffset", "CliffCount", "DetCos", "AddLineProfile", "ShadeAt"]
const TILES_PATH := "res://scenes/planet/native/CanyonTilesNative.cs"
const TILES_METHODS: Array[String] = ["SimpleHeight", "FeetAt", "CarveAt", "Configure", "Key", "Put", "Has", "Get",
		"Count", "Clear", "Offset", "Hold", "HeldCount", "NearOf", "CrackMask", "MaskOf"]
## In the chunk cache key with the part's fingerprint (PlanetData.pack_canyon_signature): bump on any change of what
## a set carves or colours (class filter, stack, taper, noise, build). 2: the absolute stack, the plan noise, the strata
## colours, the refined walls and the crack mask (2026-12-03). 3: the relief (RELIEF: meander, varying station, side
## canyons, alcoves, bays and buttes, platforms, gorge, wash, aprons, cones; 2026-12-03, stage 3). 4: every sine, cosine,
## tangent, arctangent and power of the canyons from CanyonMath, the same bits on every machine (2026-12-04). 5: the
## absolute floor profile lines (the floor_* fields, build_set's AddLineProfile; 2026-12-04, stage 5). 6: the far levels'
## footprint filter (RELIEF lod_filter) and the meshing of stage 6 (GradeRefine.pack_samples: refined centres, diagonals
## along the breaks of slope).
const ALGO_VERSION := 6

## The cliffs (kind 14) by shape: the talus share of the rise and the face's angle (deg). Unknown → "eroded".
const CLIFF_SHAPES := {
	"straight": [0.15, 82.0],
	"eroded": [0.45, 70.0],
	"fractured": [0.3, 75.0],
	"spiky": [0.25, 84.0],
}
## A cliff's free end tapers to nothing over this many heights (at most half its length).
const CLIFF_TAPER_HEIGHTS := 2.0

## The class drawn so far.
const PROFILE := "staircase"
const MIN_WIDTH_M := 1000.0
const MAX_WIDTH_M := 8000.0
## The crack network is kept off a canyon this far past its rim, and comes back over CRACK_FADE_M (the hand-made
## canyon's crack_clearance_m and the POI spheres' margin).
const CRACK_CLEARANCE_M := 250.0
const CRACK_FADE_M := 150.0
## The walls' wander in plan: a share of the rim half-width, capped, over a wavelength (planet metres).
const PLAN_NOISE_SHARE := 0.08
const PLAN_NOISE_MAX_M := 120.0
const PLAN_NOISE_LEN_M := 900.0
## How much of its bed's colour a FLAT pack canyon face keeps (benches, platforms, terrace tops: their ground is the
## plateau's rubble), the cliffs keeping all of it (canyon_strata.gdshaderinc, canyon_pack_range.w). A colour, like
## STACKS': GDScript only, no chunk cache rebuild.
const FLAT_STRATA := 0.3
## The strata LUT of the pack canyons (build_lut): metres of altitude per texel at best, and the most texels.
const LUT_STEP_M := 0.5
const LUT_MAX_TEXELS := 16384
## The shaders tell a pack canyon's vertex by its CUSTOM1.w: its altitude plus this (canyon_strata.gdshaderinc).
const SHADER_FLAG := 100000.0
## A free end (one no other line of the tile shares) is tapered over this share of width_top: to nothing at the
## mouth (the canyon opens onto the lower ground), to HEAD_SHARE of the depth at the head (an amphitheatre). Half a
## width keeps the taper inside the reach of the line's records, so a tile that does not hold the end never needs it.
const TAPER_WIDTH_SHARE := 0.5
const HEAD_SHARE := 0.35
## Two vertices closer than this (degrees, two quanta of the pack's 1e-7 degree coordinates) are the same vertex.
const SAME_VERTEX_DEG := 2.0e-7
## How far (m) an abscissa may miss its neighbour's and still be read as the same point of the line.
const ALONG_TOL_M := 1.0

## The regional strata stacks, by name. A stack is ONE cycle of beds, top first, repeated every sum(thickness) x scale
## metres above and below datum_m (the altitude of a cycle's top: the cap rock of the plateau); each cycle varies its
## beds' thicknesses by up to `vary` (a hash of the seed, the cycle and the bed; the cycle's length stays). Bed fields:
## thickness_m, kind (cliff / slope), angle_deg, bench_m (a ledge at the bed's top), and the colours of the LUT:
## color, color2 / color2_share (alternate sub-beds), beds (the sub-beds' value contrast).
## "corundum_plateau": the hand-made test canyon's sequence (assets/qgis/export/tarsis_3_canyons.json, 11 layers,
## 394 m) 2.5 times thicker (a cycle of 985 m). Its cap rock at 3 800 m: the corundum plateau's rims run from about
## 3 300 to 3 800 m, so the walls cut the cream cap, the pale cliff and the red cliffs below it (with the datum at 3 400 m
## the rims at 3 750 m cut the grey and dark beds at the bottom of the cycle above). The cap's colour is the plateau's own
## ground tint (the biomes' rocky #8f7862, dusty #b8ad97, sand #b0956e), so a rim cut in it shows no colour step.
##
## THE COLOUR TABLE OF THE PACK CANYONS: edit "color", "color2", "color2_share" and "beds" (the sub-beds' value
## contrast) here. A colour change is GDScript only (no C# rebuild), read when the body loads (the LUT of
## PlanetData.apply_pack_canyon_globals): no chunk cache rebuild (meshes carry altitudes, not colours), no bake. Changing
## datum_m, scale, vary, seed or a layer's thickness / kind / angle / bench moves the beds: the chunk cache rebuilds by
## itself (relief_signature hashes those fields), no line-profile re-bake (no road or rail within the canyons' reach).
const STACKS := {
	"corundum_plateau": {"datum_m": 3800.0, "scale": 2.5, "vary": 0.25, "seed": 4211, "talus_exponent": 1.15,
		"layers": [
			{"thickness_m": 26, "kind": "cliff", "angle_deg": 78, "bench_m": 0, "color": "#a48b6c", "color2": "#b39a78",
				"color2_share": 0.35, "beds": 0.14},
			{"thickness_m": 20, "kind": "slope", "angle_deg": 33, "bench_m": 8, "color": "#a4785a", "beds": 0.1},
			{"thickness_m": 34, "kind": "cliff", "angle_deg": 76, "bench_m": 0, "color": "#c8a47c", "color2": "#b98d68",
				"color2_share": 0.35, "beds": 0.16},
			{"thickness_m": 42, "kind": "slope", "angle_deg": 31, "bench_m": 24, "color": "#8f4b33", "beds": 0.1},
			{"thickness_m": 46, "kind": "cliff", "angle_deg": 72, "bench_m": 0, "color": "#a85a3c", "color2": "#c08562",
				"color2_share": 0.35, "beds": 0.2},
			{"thickness_m": 22, "kind": "slope", "angle_deg": 33, "bench_m": 8, "color": "#8e4d38", "beds": 0.1},
			{"thickness_m": 70, "kind": "cliff", "angle_deg": 78, "bench_m": 0, "color": "#933b2a", "color2": "#ad5238",
				"color2_share": 0.3, "beds": 0.2},
			{"thickness_m": 24, "kind": "slope", "angle_deg": 31, "bench_m": 14, "color": "#7a5f50", "beds": 0.08},
			{"thickness_m": 28, "kind": "slope", "angle_deg": 24, "bench_m": 50, "color": "#8d8068", "color2": "#9b8a6c",
				"color2_share": 0.25, "beds": 0.08},
			{"thickness_m": 62, "kind": "cliff", "angle_deg": 74, "bench_m": 0, "color": "#5e4238", "color2": "#74503f",
				"color2_share": 0.3, "beds": 0.18},
			{"thickness_m": 20, "kind": "slope", "angle_deg": 34, "bench_m": 0, "color": "#5c473c", "beds": 0.08},
		]},
	# The stone desert's canyons (Tarsis 3's 18 v9d networks cross it): the corundum stack's beds (same geometry, so the
	# same walls), grey-green sandstones and dark shales, one rusty band in the middle, the cap the desert's grey-beige.
	"rocky_desert": {"datum_m": 3800.0, "scale": 2.5, "vary": 0.25, "seed": 4211, "talus_exponent": 1.15,
		"layers": [
			{"thickness_m": 26, "kind": "cliff", "angle_deg": 78, "bench_m": 0, "color": "#9a9384", "color2": "#a8a191",
				"color2_share": 0.35, "beds": 0.14},
			{"thickness_m": 20, "kind": "slope", "angle_deg": 33, "bench_m": 8, "color": "#7f8070", "beds": 0.1},
			{"thickness_m": 34, "kind": "cliff", "angle_deg": 76, "bench_m": 0, "color": "#a3a796", "color2": "#8f9585",
				"color2_share": 0.35, "beds": 0.16},
			{"thickness_m": 42, "kind": "slope", "angle_deg": 31, "bench_m": 24, "color": "#6b6f61", "beds": 0.1},
			{"thickness_m": 46, "kind": "cliff", "angle_deg": 72, "bench_m": 0, "color": "#7c8577", "color2": "#939a8b",
				"color2_share": 0.35, "beds": 0.2},
			{"thickness_m": 22, "kind": "slope", "angle_deg": 33, "bench_m": 8, "color": "#666a5c", "beds": 0.1},
			{"thickness_m": 70, "kind": "cliff", "angle_deg": 78, "bench_m": 0, "color": "#86705c", "color2": "#97806a",
				"color2_share": 0.3, "beds": 0.2},
			{"thickness_m": 24, "kind": "slope", "angle_deg": 31, "bench_m": 14, "color": "#5f6156", "beds": 0.08},
			{"thickness_m": 28, "kind": "slope", "angle_deg": 24, "bench_m": 50, "color": "#868372", "color2": "#949080",
				"color2_share": 0.25, "beds": 0.08},
			{"thickness_m": 62, "kind": "cliff", "angle_deg": 74, "bench_m": 0, "color": "#4f5650", "color2": "#5d6560",
				"color2_share": 0.3, "beds": 0.18},
			{"thickness_m": 20, "kind": "slope", "angle_deg": 34, "bench_m": 0, "color": "#4c4f48", "beds": 0.08},
		]},
}
const DEFAULT_STACK := "corundum_plateau"
## The stack whose colours the pack canyons' strata LUT takes (PlanetData.apply_pack_canyon_globals): one table per body
## for now, the stone desert's on Tarsis 3, where its canyons all run. Colours only: the beds stay DEFAULT_STACK's.
const LUT_STACK := "rocky_desert"

## The relief of the regional canyons (CanyonPackSetNative.SetRelief; its comment block tells each term). Shares of
## width_top unless named otherwise; "wall" = rim half-width minus floor half-width. Everything is a pure function of
## the planet position and the line's fields, so every tile, the server and every LOD agree. Bounded so that the
## carving stays inside the exporter's reach (half a width_top past the rim, canyons.py line_reach_m): meander 0.15 +
## rim variation 0.07 + side-canyon heads 0.55 x wall + fretting stay under 0.46 x width_top past the nominal rim.
##   meander_share / meander_len / meander_max_m: the axis' lateral wander (amplitude, wavelength, cap);
##   width_vary / floor_vary / depth_vary / vary_len: the station along the line (rims each wall its own);
##   retreat / retreat_len (x wall): each soft bed's own retreat; bench_vary: the platforms' width along the canyon;
##   main_share: the share of the width the beds leave that the main wall takes (the rest: side canyons), slope_take
##   of it widening its talus slopes, the remainder its platforms;
##   fret (x wall): spurs and bays of the upper wall at three scales, ramped from the wall's foot;
##   gully_cell / gully_share: one side feature per cell of that length per side, this share of the cells
##   (side canyons 50 %, hanging alcoves 30 %, bays with a butte 20 %);
##   floor_cap (x depth): the floor's width at most (0 = the record's width_bottom); gorge (x depth, <= 80 m): the
##   dry wash's channel; apron (x depth): talus at the wall feet; cone_*, slump_*, flute_*,
##   bench_tilt_deg, bump_m: the hand-made canyon's erosion (tarsis_3_canyons.json "erosion"), scaled to these canyons;
##   inner_*: a line wider than inner_ratio_lo x its depth is an outer terraced canyon round an inner one of the
##   hand-made canyon's proportions (inner_width x its depth rim to rim, inner_floor x floor), which takes inner_share_min
##   of the depth past inner_ratio_hi; inner_platform: the platform round the inner rim (share of the outer wall),
##   inner_meander: its wander on it, inner_tilt (x the outer depth): its rise toward the outer wall's foot,
##   inner_sand: the inner floor's sand; rim_fade: how much the beds' colours give way to the plateau's at the rim;
##   lod_filter: on a grid coarser than CanyonPackSetNative.ExactMaxSpacing (the far levels), each vertex takes the
##   mean over an n x n box of its own spacing (0 = the point value; stage 6: no benches or ravines aliased into spikes);
##   fine_m / fine_len_m, retreat2 / retreat2_len_m, flute_m: the hand-made canyon's fine terms (crumbly walls, seen
##   on the refined walls); bench_scale: the beds' own benches; narrow_vary: how far the band between the walls pinches
##   (share of the record's width); plan_warp (x wall): the plan's multi-octave warp (no straight outline); ease: the
##   cliffs' rounded foot and top; gully_curve: their bow.
const RELIEF := {"on": true,
	"meander_share": 0.15, "meander_len": 1.7, "meander_max_m": 1500.0,
	"width_vary": 0.14, "floor_vary": 0.35, "depth_vary": 0.1, "vary_len": 2.5,
	"retreat": 0.55, "retreat_len": 0.35, "bench_vary": 0.8, "fret": 0.13, "main_share": 0.3, "slope_take": 0.7, "floor_cap": 0.7,
	"gully_cell": 0.8, "gully_share": 0.9,
	"gorge": 0.012, "apron": 0.06,
	"cone_share": 0.5, "cone_cover": 0.45, "cone_len_m": 700.0, "cone_angle_deg": 34.0,
	"slump_share": 0.2, "slump_len_m": 900.0, "slump_angle_deg": 52.0,
	"flute_m": 0.0, "flute_len_m": 45.0, "bench_tilt_deg": 3.0, "bump_m": 2.5, "floor_strata": 0.15,
	"inner_ratio_lo": 3.2, "inner_ratio_hi": 5.0, "inner_share_min": 0.62, "inner_width": 2.5, "inner_floor": 0.15,
	"inner_platform": 0.3, "inner_meander": 0.85, "inner_tilt": 0.12, "inner_sand": 0.8, "rim_fade": 0.85,
	"narrow_vary": 0.6, "plan_warp": 0.06, "ease": 0.5, "gully_curve": 0.9,
	"fine_m": 14.0, "fine_len_m": 150.0, "retreat2": 0.0, "retreat2_len_m": 70.0, "bench_scale": 0.6,
	"lod_filter": 0}

## What the relief adds to the chunk cache key (PlanetData.pack_canyon_signature): its constants and the C# revision
## of its code (CanyonPackSetNative.ReliefRevision), "" without the C# assembly.
## Stage 6 lot 2: a pack canyon vertex's COLOR.a from its two smooth colour weights (CanyonPackSetNative.ShadeAt x,
## w): [param canyon] 0..1 (inside the canyon, fading past the rim) and [param floor_w] 0..1 (the floor's ramp across
## the walls' foot in its lower half, the wash in its upper half; only inside),
## as s = canyon + floor_w in [0, 2]: a = 1 - 0.49 s up to 1, then 0.49 (2 - s) (canyon_strata.gdshaderinc decodes it,
## continuous across the split, so a triangle from a wall to the floor interpolates smoothly).
static func encode_pack_alpha(canyon: float, floor_w: float) -> float:
	var c := clampf(canyon, 0.0, 1.0)
	if c < 0.999 or floor_w <= 0.0:
		return 1.0 - 0.49 * c
	return 0.49 * (1.0 - clampf(floor_w, 0.0, 1.0))


static func relief_signature() -> String:
	var script := native_script()
	if script == null:
		return ""
	var probe: RefCounted = script.new()
	# The stacks' geometry moves the beds (and the ground): in the key. Their colours are not (the LUT, read at load).
	var geo: Array = []
	for name: String in STACKS:
		var st: Dictionary = STACKS[name]
		geo.append([name, st["datum_m"], st.get("scale", 1.0), st.get("vary", 0.0), st.get("seed", 1), st.get("talus_exponent", 1.25)])
		for layer: Dictionary in (st["layers"] as Array):
			geo.append([layer["thickness_m"], layer["kind"], layer["angle_deg"], layer.get("bench_m", 0)])
	return "%d_%s_%s" % [int(probe.ReliefRevision()), JSON.stringify(RELIEF, "", true).md5_text().substr(0, 8),
			JSON.stringify(geo).md5_text().substr(0, 6)]


## A record's field that may name another stack later (a QGIS attribute `strata`, or its rock_type through
## STACK_BY_ROCK): unknown or absent → DEFAULT_STACK.
const STACK_FIELD := "strata"
const STACK_BY_ROCK := {}

static var _native_script: Script = null
static var _native_tried := false
## A set that only lends its CanyonMath (DetCos): made with the registry, on the main thread.
static var _det: RefCounted = null


## The cosine of a line's latitude, the same bits on every machine (CanyonMath, through the C# set), the engine's
## without the assembly (then no set is built anyway).
static func _cos(x: float) -> float:
	if _det == null:
		var script := native_script()
		if script == null:
			return cos(x)
		_det = script.new()
	return float(_det.DetCos(x))
static var _tiles_script: Script = null
static var _tiles_tried := false


## The CanyonPackSetNative script, or null without a usable C# assembly.
static func native_script() -> Script:
	if not _native_tried:
		_native_tried = true
		_native_script = NativeScript.load_usable(NATIVE_PATH, NATIVE_METHODS)
	return _native_script


## A new, empty registry for a body of export nside [param export_nside], or null without the C# assembly.
static func make_registry(export_nside: int) -> RefCounted:
	if not _tiles_tried:
		_tiles_tried = true
		_tiles_script = NativeScript.load_usable(TILES_PATH, TILES_METHODS)
	if _tiles_script == null or native_script() == null:
		return null
	if _det == null:
		_det = native_script().new()
	var reg: RefCounted = _tiles_script.new()
	reg.Configure(export_nside, CRACK_CLEARANCE_M, CRACK_FADE_M)
	return reg


## The registry key of the pack tile that answers for elevation tile ([param ipix], [param nside]): CanyonTilesNative.Key.
static func tile_key(ipix: int, nside: int, export_nside: int) -> int:
	var level := nside
	var ip := ipix
	while level > export_nside:
		level >>= 1
		ip >>= 2
	return (level << 32) | ip


## Does Stage 1 carve this record's line?
static func accepts(rec: Dictionary) -> bool:
	if str(rec.get("profile", "")) != PROFILE:
		return false
	var w := float(rec.get("width_top", 0.0))
	if w < MIN_WIDTH_M or w > MAX_WIDTH_M:
		return false
	if float(rec.get("depth", 0.0)) <= 0.0:
		return false
	return (rec.get("polygon", PackedVector2Array()) as PackedVector2Array).size() >= 2


## Metres between two lon/lat points (deg) on a sphere of [param m_per_deg] (equirectangular at their mean latitude:
## vertices are kilometres apart at most).
static func _seg_m(a: Vector2, b: Vector2, m_per_deg: float) -> float:
	var dl := b.x - a.x
	if dl > 180.0:
		dl -= 360.0
	elif dl < -180.0:
		dl += 360.0
	var c := _cos(deg_to_rad(0.5 * (a.y + b.y)))
	return sqrt(dl * dl * c * c + (b.y - a.y) * (b.y - a.y)) * m_per_deg


## The abscissa of every vertex of a piece (m from the line's head): the cumulative chord length, scaled to run from
## [param a0] to [param a1] (the simplified piece is a little shorter than the line it stands for).
static func vertex_along(pts: PackedVector2Array, a0: float, a1: float, m_per_deg: float) -> PackedFloat64Array:
	var n := pts.size()
	var cum := PackedFloat64Array()
	cum.resize(n)
	if n == 0:
		return cum
	cum[0] = 0.0
	for i in range(1, n):
		cum[i] = cum[i - 1] + _seg_m(pts[i - 1], pts[i], m_per_deg)
	var total := cum[n - 1]
	for i in n:
		var t := cum[i] / total if total > 1e-9 else (float(i) / float(maxi(n - 1, 1)))
		cum[i] = a0 + (a1 - a0) * t
	return cum


## The accepted records of one tile as lines: {id, points, along, length, depth, width_top, width_bottom}. Pieces of
## one line that meet (same vertex, same abscissa) are joined into one; [param skip_box] [lon0, lat0, lon1, lat1]
## (a box the lines are kept out of, empty for none) drops every line whose box meets it.
static func lines_from_records(recs: Array, m_per_deg: float,
		skip_box: PackedFloat64Array = PackedFloat64Array()) -> Array:
	var by_id: Dictionary = {}
	for rec: Dictionary in recs:
		if not accepts(rec):
			continue
		var pts: PackedVector2Array = rec["polygon"]
		var length := float(rec.get("line_length_m", 0.0))
		var a0 := float(rec.get("along_start_m", 0.0))
		var a1 := float(rec.get("along_end_m", -1.0))
		if a1 < a0:
			# A record without the abscissa fields (an older layout): the piece is the whole line.
			a0 = 0.0
			a1 = 0.0
			for i in range(1, pts.size()):
				a1 += _seg_m(pts[i - 1], pts[i], m_per_deg)
			length = a1
		if length < a1:
			length = a1
		var piece := {"id": int(rec.get("biome_index", -1)), "points": pts,
				"along": vertex_along(pts, a0, a1, m_per_deg), "length": length,
				"depth": float(rec["depth"]), "width_top": float(rec["width_top"]), "stack": stack_name_of(rec),
				"width_bottom": clampf(float(rec.get("width_bottom", 0.0)), 0.0, float(rec["width_top"]))}
		var prof := profile_of(rec)
		if not prof.is_empty():
			piece["prof"] = prof
		if not skip_box.is_empty() and _meets(piece, skip_box, m_per_deg):
			continue
		var key: int = piece["id"]
		if not by_id.has(key):
			by_id[key] = []
		(by_id[key] as Array).append(piece)
	var out: Array = []
	var ids: Array = by_id.keys()
	ids.sort()
	for key: int in ids:
		out.append_array(stitch(by_id[key]))
	return out


## Pieces of ONE line, joined where one ends where the next starts. Sorted by abscissa; returns new dictionaries.
static func stitch(pieces: Array) -> Array:
	var sorted_pieces := pieces.duplicate()
	sorted_pieces.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float((a["along"] as PackedFloat64Array)[0]) < float((b["along"] as PackedFloat64Array)[0]))
	var out: Array = []
	for p: Dictionary in sorted_pieces:
		if not out.is_empty():
			var last: Dictionary = out[out.size() - 1]
			var lp: PackedVector2Array = last["points"]
			var la: PackedFloat64Array = last["along"]
			var pp: PackedVector2Array = p["points"]
			var pa: PackedFloat64Array = p["along"]
			if _same(lp[lp.size() - 1], pp[0]) and absf(la[la.size() - 1] - pa[0]) <= ALONG_TOL_M:
				var pts := lp.duplicate()
				var al := la.duplicate()
				for i in range(1, pp.size()):
					pts.append(pp[i])
					al.append(pa[i])
				last["points"] = pts
				last["along"] = al
				if last.has("prof") and p.has("prof"):
					last["prof"] = merge_profiles(last["prof"], p["prof"])
				continue
		out.append(p.duplicate())
	return out


static func _same(a: Vector2, b: Vector2) -> bool:
	return absf(a.x - b.x) <= SAME_VERTEX_DEG and absf(a.y - b.y) <= SAME_VERTEX_DEG


## A record's absolute floor profile (its floor_* fields): {n, i0, ds, z, d, wt, wb} (z floor altitude, d nominal depth,
## wt / wb rim to rim and floor widths, m; point k of the arrays at (i0 + k) x ds m from the line's head), or {} for a
## record without one or with an inconsistent one (then the line carves by its depth, as before).
static func profile_of(rec: Dictionary) -> Dictionary:
	if not rec.has("floor_z"):
		return {}
	var z: Variant = rec.get("floor_z")
	var w: Variant = rec.get("floor_w")
	if not (z is PackedFloat64Array and w is PackedFloat64Array):
		return {}
	var m := (z as PackedFloat64Array).size()
	var ds := float(rec.get("floor_ds", 0.0))
	var i0 := int(rec.get("floor_i0", -1))
	var n := int(rec.get("floor_n", 0))
	if m < 2 or (w as PackedFloat64Array).size() != m or not (ds > 0.0) or i0 < 0 or i0 + m > n:
		return {}
	var d := PackedFloat64Array()
	var wt := PackedFloat64Array()
	var wb := PackedFloat64Array()
	d.resize(m)
	wt.resize(m)
	wb.resize(m)
	for k in m:
		var wi := int((w as PackedFloat64Array)[k])
		wt[k] = 4.0 * float(wi & 4095)
		wb[k] = 4.0 * float((wi >> 12) & 1023)
		d[k] = 4.0 * float((wi >> 22) & 511)
	return {"n": n, "i0": i0, "ds": ds, "z": z, "d": d, "wt": wt, "wb": wb}


## Two pieces' profiles of one line as one (the points of either, from the first one's first to the last one's last):
## [param a] itself when they do not describe the same profile or leave a gap between them.
static func merge_profiles(a: Dictionary, b: Dictionary) -> Dictionary:
	if int(a["n"]) != int(b["n"]) or float(a["ds"]) != float(b["ds"]):
		return a
	var ia := int(a["i0"])
	var ib := int(b["i0"])
	var ea := ia + (a["z"] as PackedFloat64Array).size()
	var eb := ib + (b["z"] as PackedFloat64Array).size()
	if ib > ea or ia > eb:
		return a
	var i0 := mini(ia, ib)
	var e := maxi(ea, eb)
	var out := {"n": a["n"], "i0": i0, "ds": a["ds"]}
	for key: String in ["z", "d", "wt", "wb"]:
		var va: PackedFloat64Array = a[key]
		var vb: PackedFloat64Array = b[key]
		var v := PackedFloat64Array()
		v.resize(e - i0)
		for i in range(i0, e):
			v[i - i0] = va[i - ia] if i >= ia and i < ea else vb[i - ib]
		out[key] = v
	return out


## How each end of [param line] ends, [head, mouth]: 0 a piece's end inside the line, 1 a free end (the line's true end
## and no other line of [param lines] has a vertex there), 2 a junction (its true end on another line's vertex).
## [param index]: vertex_index(lines), built here when not given (a caller asking for many lines builds it once).
static func ends_mode(line: Dictionary, lines: Array, index: Dictionary = {}) -> Array:
	var pts: PackedVector2Array = line["points"]
	var al: PackedFloat64Array = line["along"]
	var head := 1 if al[0] <= ALONG_TOL_M else 0
	var mouth := 1 if al[al.size() - 1] >= float(line["length"]) - ALONG_TOL_M else 0
	if head == 0 and mouth == 0:
		return [head, mouth]
	if index.is_empty():
		index = vertex_index(lines)
	var id := int(line["id"])
	if head == 1 and _vertex_of_other(index, pts[0], id):
		head = 2
	if mouth == 1 and _vertex_of_other(index, pts[pts.size() - 1], id):
		mouth = 2
	return [head, mouth]


## Every vertex of [param lines] by cell of SAME_VERTEX_DEG: {cell key: [id, point, id, point…]}. Two vertices that
## _same() matches lie in the same cell or in adjacent ones, so free_ends / ends_mode read 9 cells instead of every
## vertex of every line: a pack tile n1 (~600 lines, ~1 400 cliffs) took 7 s per set to build, the far shell
## of the intro 26 s (2026-12-14).
static func vertex_index(lines: Array) -> Dictionary:
	var index: Dictionary = {}
	for line: Dictionary in lines:
		var id := int(line["id"])
		for q: Vector2 in (line["points"] as PackedVector2Array):
			var key := _vertex_cell(floori(q.x / SAME_VERTEX_DEG), floori(q.y / SAME_VERTEX_DEG))
			var cell: Array = index.get(key, [])
			if cell.is_empty():
				index[key] = cell
			cell.append(id)
			cell.append(q)
	return index


static func _vertex_cell(cx: int, cy: int) -> int:
	return cx * 4294967296 + cy


## Does a line other than [param id] have a vertex _same() as [param p] in [param index] (vertex_index)?
static func _vertex_of_other(index: Dictionary, p: Vector2, id: int) -> bool:
	var cx := floori(p.x / SAME_VERTEX_DEG)
	var cy := floori(p.y / SAME_VERTEX_DEG)
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			var cell: Array = index.get(_vertex_cell(cx + dx, cy + dy), [])
			for k in range(0, cell.size(), 2):
				if int(cell[k]) != id and _same(cell[k + 1], p):
					return true
	return false


static func _meets(piece: Dictionary, box: PackedFloat64Array, m_per_deg: float) -> bool:
	var pad := 0.5 * float(piece["width_top"]) / m_per_deg
	for p: Vector2 in (piece["points"] as PackedVector2Array):
		var c := maxf(_cos(deg_to_rad(p.y)), 1e-3)
		if p.x + pad / c >= box[0] and p.x - pad / c <= box[2] and p.y + pad >= box[1] and p.y - pad <= box[3]:
			return true
	return false


## Which ends of [param line] are free, [head, mouth]: the line's true end (abscissa 0 or its length) and no other
## line of [param lines] has a vertex there. A chained reach continues the line, a tributary meets its trunk at a
## shared vertex (the exporter cuts the trees at their junctions): those ends are not tapered.
## [param index]: vertex_index(lines), built here when not given (a caller asking for many lines builds it once).
static func free_ends(line: Dictionary, lines: Array, index: Dictionary = {}) -> Array:
	var pts: PackedVector2Array = line["points"]
	var al: PackedFloat64Array = line["along"]
	var head := al[0] <= ALONG_TOL_M
	var mouth := al[al.size() - 1] >= float(line["length"]) - ALONG_TOL_M
	if not head and not mouth:
		return [head, mouth]
	if index.is_empty():
		index = vertex_index(lines)
	var id := int(line["id"])
	if head and _vertex_of_other(index, pts[0], id):
		head = false
	if mouth and _vertex_of_other(index, pts[pts.size() - 1], id):
		mouth = false
	return [head, mouth]


## The share of the depth at abscissa [param s] of a line of [param length]: 1, less near a free end.
static func depth_share(s: float, length: float, taper_m: float, head_free: bool, mouth_free: bool) -> float:
	var f := 1.0
	if taper_m <= 0.0:
		return f
	if head_free and s < taper_m:
		f = minf(f, HEAD_SHARE + (1.0 - HEAD_SHARE) * maxf(s, 0.0) / taper_m)
	if mouth_free and length - s < taper_m:
		f = minf(f, maxf(length - s, 0.0) / taper_m)
	return f


## [param line]'s vertices with one more at each abscissa where the taper starts, so that the depth, interpolated
## linearly between vertices by the set, is the taper exactly: [points, along].
static func with_breaks(line: Dictionary, breaks: Array) -> Array:
	var pts: PackedVector2Array = line["points"]
	var al: PackedFloat64Array = line["along"]
	var op := PackedVector2Array()
	var oa := PackedFloat64Array()
	for i in pts.size():
		if i > 0:
			for b: float in breaks:
				if b > al[i - 1] + ALONG_TOL_M and b < al[i] - ALONG_TOL_M:
					var t := (b - al[i - 1]) / (al[i] - al[i - 1])
					op.append(pts[i - 1].lerp(pts[i], t))
					oa.append(b)
		op.append(pts[i])
		oa.append(al[i])
	return [op, oa]


## The set carving [param lines] (lines_from_records), or null when there is none or no C# assembly. Its frame is
## the mean of the lines' vertices on a sphere of [param m_per_deg]. [param relief]: RELIEF, or {} for the stage 2
## staircase (tests of the plain profile).
static func build_set(lines: Array, m_per_deg: float, cliffs: Array = [], relief: Dictionary = RELIEF) -> RefCounted:
	if lines.is_empty() and cliffs.is_empty():
		return null
	var script := native_script()
	if script == null:
		return null
	var cset: RefCounted = script.new()
	# One stack per set (one LUT per body for now): the first line's, the others follow it (DESIGN stage 2, A).
	var first: Dictionary = lines[0] if not lines.is_empty() else cliffs[0]
	_apply_stack(cset, stack(str(first.get("stack", DEFAULT_STACK))))
	var c := Vector2.ZERO
	var n := 0
	for line: Dictionary in lines + cliffs:
		for p: Vector2 in (line["points"] as PackedVector2Array):
			c += p
			n += 1
	c /= float(n)
	cset.SetOrigin(c.x, c.y, m_per_deg)
	cset.SetPlanNoise(PLAN_NOISE_SHARE, PLAN_NOISE_LEN_M, PLAN_NOISE_MAX_M)
	cset.SetRelief(relief)
	# The relief's floor at most floor_cap x the depth (the regional lines' floors are ~1 x their depth, the hand-made
	# canyon's 0.1-0.2 x): from the record's own fields, so every tile holding a piece of the line agrees.
	var floor_cap := float(relief.get("floor_cap", 0.0)) if bool(relief.get("on", false)) else 0.0
	var line_index := vertex_index(lines)
	for line: Dictionary in lines:
		if line.has("prof"):
			_add_profile_line(cset, line, lines, floor_cap, line_index)
			continue
		var ends := free_ends(line, lines, line_index)
		var length := float(line["length"])
		var taper := TAPER_WIDTH_SHARE * float(line["width_top"])
		var breaks: Array = []
		if ends[0]:
			breaks.append(taper)
		if ends[1]:
			breaks.append(length - taper)
		var pa: Array = with_breaks(line, breaks)
		var pts: PackedVector2Array = pa[0]
		var al: PackedFloat64Array = pa[1]
		var lon := PackedFloat64Array()
		var lat := PackedFloat64Array()
		var dep := PackedFloat64Array()
		var wt := PackedFloat64Array()
		var wb := PackedFloat64Array()
		for i in pts.size():
			lon.append(pts[i].x)
			lat.append(pts[i].y)
			dep.append(float(line["depth"]) * depth_share(al[i], length, taper, ends[0], ends[1]))
			wt.append(0.5 * float(line["width_top"]))
			var bottom := float(line["width_bottom"])
			if floor_cap > 0.0:
				bottom = minf(bottom, floor_cap * float(line["depth"]))
			wb.append(0.5 * bottom)
		cset.AddLineEx(lon, lat, dep, wt, wb, al, length, int(line["id"]))
	var cliff_index := vertex_index(cliffs)
	for cliff: Dictionary in cliffs:
		var ends := free_ends(cliff, cliffs, cliff_index)
		var length := float(cliff["length"])
		var taper := minf(CLIFF_TAPER_HEIGHTS * float(cliff["height"]), 0.5 * length)
		var breaks: Array = []
		if ends[0]:
			breaks.append(taper)
		if ends[1]:
			breaks.append(length - taper)
		var pa: Array = with_breaks(cliff, breaks)
		var pts: PackedVector2Array = pa[0]
		var al: PackedFloat64Array = pa[1]
		var lon := PackedFloat64Array()
		var lat := PackedFloat64Array()
		var hh := PackedFloat64Array()
		var sh := PackedFloat64Array()
		for i in pts.size():
			lon.append(pts[i].x)
			lat.append(pts[i].y)
			hh.append(float(cliff["height"]))
			var f := 1.0
			if taper > 0.0:
				if ends[0] and al[i] < taper:
					f = minf(f, maxf(al[i], 0.0) / taper)
				if ends[1] and length - al[i] < taper:
					f = minf(f, maxf(length - al[i], 0.0) / taper)
			sh.append(f)
		var shape: Array = CLIFF_SHAPES.get(str(cliff.get("shape", "eroded")), CLIFF_SHAPES["eroded"])
		cset.AddCliff(lon, lat, hh, sh, float(shape[0]), float(shape[1]))
	cset.Finish()
	return cset if bool(cset.IsReady()) else null


## A line with an absolute floor profile (profile_of): its vertices and abscissa as they are (the free ends' taper is
## the set's, read at each sample's abscissa), the profile's points, the nominal fields, how its ends end (ends_mode).
static func _add_profile_line(cset: RefCounted, line: Dictionary, lines: Array, floor_cap: float,
		index: Dictionary = {}) -> void:
	var pts: PackedVector2Array = line["points"]
	var lon := PackedFloat64Array()
	var lat := PackedFloat64Array()
	for p: Vector2 in pts:
		lon.append(p.x)
		lat.append(p.y)
	var pr: Dictionary = line["prof"]
	var z: PackedFloat64Array = pr["z"]
	var d: PackedFloat64Array = pr["d"]
	var wt: PackedFloat64Array = pr["wt"]
	var wb: PackedFloat64Array = pr["wb"]
	var ht := PackedFloat64Array()
	var hf := PackedFloat64Array()
	for k in z.size():
		ht.append(0.5 * wt[k])
		var bottom := minf(wb[k], wt[k])
		if floor_cap > 0.0:
			bottom = minf(bottom, floor_cap * d[k])
		hf.append(0.5 * bottom)
	var nom_bottom := float(line["width_bottom"])
	if floor_cap > 0.0:
		nom_bottom = minf(nom_bottom, floor_cap * float(line["depth"]))
	var modes := ends_mode(line, lines, index)
	cset.AddLineProfile(lon, lat, line["along"], float(line["length"]), int(line["id"]), int(pr["i0"]), float(pr["ds"]),
			z, d, ht, hf, 0.5 * float(line["width_top"]), 0.5 * nom_bottom, float(line["depth"]),
			TAPER_WIDTH_SHARE * float(line["width_top"]), HEAD_SHARE, int(modes[0]), int(modes[1]))


static func _apply_stack(cset: RefCounted, st: Dictionary) -> void:
	var scale := float(st.get("scale", 1.0))
	var thick := PackedFloat64Array()
	var kinds := PackedInt32Array()
	var angles := PackedFloat64Array()
	var benches := PackedFloat64Array()
	for layer: Dictionary in (st["layers"] as Array):
		thick.append(float(layer["thickness_m"]) * scale)
		kinds.append(0 if str(layer["kind"]) == "cliff" else 1)
		angles.append(float(layer["angle_deg"]))
		benches.append(float(layer.get("bench_m", 0.0)) * scale)
	cset.SetStack(float(st["datum_m"]), thick, kinds, angles, benches, float(st.get("vary", 0.0)), int(st.get("seed", 1)),
			float(st.get("talus_exponent", 1.25)))


## A set holding stack [param name] and no line: what the LUT and the tests read the beds from (BedAt), null without the
## C# assembly.
static func stack_set(name: String) -> RefCounted:
	var script := native_script()
	if script == null:
		return null
	var cset: RefCounted = script.new()
	_apply_stack(cset, stack(name))
	return cset


## The cliff records of one tile (kind 14) as lines: {id, points, along, length, height, shape, stack}, pieces of one
## line joined (stitch); [param skip_box] as lines_from_records.
static func cliffs_from_records(recs: Array, m_per_deg: float, skip_box: PackedFloat64Array = PackedFloat64Array()) -> Array:
	var by_id: Dictionary = {}
	for rec: Dictionary in recs:
		var pts: PackedVector2Array = rec.get("polygon", PackedVector2Array())
		var h := float(rec.get("height", 0.0))
		if pts.size() < 2 or h <= 0.0:
			continue
		var a0 := float(rec.get("along_start_m", 0.0))
		var a1 := float(rec.get("along_end_m", -1.0))
		var length := float(rec.get("line_length_m", 0.0))
		if a1 < a0:
			a0 = 0.0
			a1 = 0.0
			for i in range(1, pts.size()):
				a1 += _seg_m(pts[i - 1], pts[i], m_per_deg)
			length = a1
		if length < a1:
			length = a1
		var piece := {"id": int(rec.get("biome_index", -1)), "points": pts, "along": vertex_along(pts, a0, a1, m_per_deg),
				"length": length, "height": h, "shape": str(rec.get("shape", "eroded")), "stack": stack_name_of(rec),
				"width_top": 6.0 * h}
		if not skip_box.is_empty() and _meets(piece, skip_box, m_per_deg):
			continue
		var key: int = piece["id"]
		if not by_id.has(key):
			by_id[key] = []
		(by_id[key] as Array).append(piece)
	var out: Array = []
	var ids: Array = by_id.keys()
	ids.sort()
	for key: int in ids:
		out.append_array(stitch(by_id[key]))
	return out


## The rubble colour of stack [param name] (LUT_STACK by default): its layers' colours ("#rrggbb", sRGB) weighed by
## their thickness. What the rocks fallen from its walls wear (NovaScatter: a canyon layer's models).
static func stack_rubble_color(name: String = LUT_STACK) -> Color:
	var sum := Color(0, 0, 0, 0)
	var w := 0.0
	for layer: Dictionary in (stack(name)["layers"] as Array):
		var t := float(layer.get("thickness_m", 1.0))
		var c := Color.html(str(layer.get("color", "#a0705a")))
		sum += Color(c.r * t, c.g * t, c.b * t, 0.0)
		w += t
	return Color(sum.r / w, sum.g / w, sum.b / w, 1.0) if w > 0.0 else Color(0.6, 0.6, 0.6)


## The stack named [param name] (STACKS), DEFAULT_STACK when unknown.
static func stack(name: String) -> Dictionary:
	return STACKS.get(name, STACKS[DEFAULT_STACK])


## The stack a record asks for: its STACK_FIELD, else its rock_type through STACK_BY_ROCK, else DEFAULT_STACK.
static func stack_name_of(rec: Dictionary) -> String:
	var asked := str(rec.get(STACK_FIELD, ""))
	if STACKS.has(asked):
		return asked
	return str(STACK_BY_ROCK.get(str(rec.get("rock_type", "")), DEFAULT_STACK))


## The strata LUT of a stack over altitudes [param lo]..[param hi] (m): [ImageTexture, lo, hi], one texel per
## LUT_STEP_M at best (coarser past LUT_MAX_TEXELS). The beds are read from a set built on the stack ([param cset], any
## CanyonPackSetNative of it: BedAt), so the colours change exactly where the walls' beds do. Each bed takes its layer's
## colour, sub-beds of 0.6 to 4 m of their own value (and colour2 on alternate ones), alpha 1 on a cliff-forming bed:
## Main thread (PlanetTerrain), once per body.
static func build_lut(st: Dictionary, cset: RefCounted, lo: float, hi: float) -> Array:
	var layers: Array = st["layers"]
	var span := maxf(hi - lo, 1.0)
	var step := maxf(LUT_STEP_M, span / float(LUT_MAX_TEXELS - 1))
	var n := int(ceil(span / step)) + 1
	var img := Image.create(n, 1, false, Image.FORMAT_RGBA8)
	var cols: Array[Color] = []
	var cols2: Array = []
	for layer: Dictionary in layers:
		cols.append(Color.html(str(layer.get("color", "#a0705a"))).srgb_to_linear())
		cols2.append(Color.html(str(layer["color2"])).srgb_to_linear() if layer.has("color2") else null)
	var nl := layers.size()
	# Sub-beds: a walk from the top of the LUT down, of hashed thickness.
	var bed_lo := PackedFloat64Array()
	var bed_h := PackedFloat64Array()
	var at := hi
	var k := 0
	while at > lo - 4.0:
		var hk := _hash01(k * 2 + 1)
		at -= lerpf(0.6, 4.0, hk * hk)
		bed_lo.append(at)
		bed_h.append(_hash01(k * 2 + 2))
		k += 1
	var bi := 0
	for i in n:
		var alt := hi - float(i) * step
		while bi + 1 < bed_lo.size() and alt < bed_lo[bi]:
			bi += 1
		var bed: Vector4 = cset.BedAt(alt)
		var li := posmod(int(bed.x), nl)
		var layer: Dictionary = layers[li]
		var col := _bed_color(cols[li], cols2[li], clampf(float(layer.get("color2_share", 0.45)), 0.0, 1.0),
				clampf(float(layer.get("beds", 0.06)), 0.0, 0.4), bed_h[bi])
		col.a = 1.0 if str(layer.get("kind", "slope")) == "cliff" else 0.0
		img.set_pixel(n - 1 - i, 0, col)
	return [ImageTexture.create_from_image(img), lo, lo + float(n - 1) * step]


## The colour of a sub-bed: [param base], or [param alt_col] for the top [param share2] of the hash [param h], its
## value shifted by up to [param contrast] either way.
static func _bed_color(base: Color, alt_col: Variant, share2: float, contrast: float, h: float) -> Color:
	var c := base
	if alt_col is Color and h > 1.0 - share2:
		c = (alt_col as Color)
	var v := 1.0 + contrast * (2.0 * fposmod(h * 7.31, 1.0) - 1.0)
	return Color(clampf(c.r * v, 0.0, 1.0), clampf(c.g * v, 0.0, 1.0), clampf(c.b * v, 0.0, 1.0), 1.0)


## A hash in [0, 1) of an integer (the same on every machine).
static func _hash01(i: int) -> float:
	var x := (i * 2654435761 + 0x9E3779B9) & 0xFFFFFFFF
	x = ((x ^ (x >> 16)) * 0x45d9f3b) & 0xFFFFFFFF
	x = ((x ^ (x >> 16)) * 0x45d9f3b) & 0xFFFFFFFF
	x = x ^ (x >> 16)
	return float(x & 0xFFFFFF) / 16777216.0
