@tool
class_name PlanetChunk

## How far a vertex may be slid onto a crack wall, in vertex pitches
## (ArideDesertCorundumPlateauTerrain.crack_rim_snap: onto the rim from the
## plateau side, onto the foot from the crack side). The wall is vertical only
## if BOTH vertices of every grid edge crossing it move, one onto the rim, one
## onto the foot, so the reach must cover the longest grid edge: not one
## nominal pitch (pixel_side_length / res) — HEALPix rhombi are distorted and
## neighbours sit up to 1.47 pitches apart (measured over 800 chunks, n2048
## and n8192); at 1.0 a plateau vertex 54 m off the rim stayed put and the
## wall leaned down to the moved foot. They never cross: each stops on its
## own side.
const RIM_SNAP_PITCHES := 1.6
## Tests flip this to exercise the GDScript normal pass on a frame that has its C# half.
static var use_native_normals := true
## Tests flip this to exercise the GDScript vertex loop on a frame that has its C# half.
static var use_native_verts := true
## A chunk reads nine tiles at most, a pruned one its ancestor too: the C# vertex loop asks GDScript to
## register what it misses at most this many times, then leaves the vertices it cannot answer to GDScript.
const NATIVE_VERTS_TILE_ASKS := 24
## Static helpers for generating terrain-chunk meshes & collision shapes.
##
## Each chunk covers a rectangular patch on one cube-sphere face.
## Vertices are displaced along the sphere normal by the heightmap value.
## Biome colours are baked into vertex colours so the base material uses
## [code]vertex_color_use_as_albedo = true[/code].

## Biome terrain constants are now in self-contained modules:
##   Linear: MaritimeRiverRiverTerrain, RockyLandformCanyonTerrain, IcyIceCrevasseTerrain,
##           ArideDesertDryRiverBedTerrain, RockyLandformPressureCanyonTerrain
##   Point:  CaveTerrain, SpatialCraterTerrain, VolcanicGeothermalIceGeyserTerrain,
##           VolcanicGeothermalMineralThermalSourceTerrain
##   Overlay: RoadTerrain (biome-adaptive road textures)


const DuneMesh := preload("res://scenes/planet/dune_mesh.gd")

## LOD-seam stitch mask: which edges of the chunk face a neighbour ONE quadtree
## level coarser (PlanetTerrain sets it from the balanced leaf set; see
## [method edge_stitch_applies] and [method _stitch_edge_heights]).
const STITCH_LEFT   := 1  # xi == 0   (HEALPix "W" neighbour)
const STITCH_RIGHT  := 2  # xi == res ("E")
const STITCH_BOTTOM := 4  # yi == 0   ("S")
const STITCH_TOP    := 8  # yi == res ("N")
## Rows blended from the parent level towards the chunk's own level behind a
## stitched edge, when the two read DIFFERENT pyramid tiles: row 0 is fully the
## parent's, row STITCH_BLEND_ROWS the chunk's own. Spreads the level-to-level
## data step over that many cells instead of one.
const STITCH_BLEND_ROWS := 3
## An edge is stitched only if bending the chunk onto the parent's border
## costs at most this slope over the rows it is spread on: past it the
## coarse neighbour's chord is nowhere near the terrain (tarsis_3 has 600 m
## cliffs inside one 200 m texel: the parent chord sits 300-800 m off the
## surface there) and the stitch would raise a sloped block along the
## border. Such an edge keeps its own heights and its skirt hides the seam
## as before — a vertical curtain where the terrain is a cliff anyway.
## 5 %: a 35 m level-to-level mismatch on a dune (what the stitch is for)
## spreads over 3 rows of 400 m at n1024 well under it; a 160 m one — the
## mesa's edge seen from 15 km — does not, and stays a curtain.
const STITCH_MAX_SLOPE := 0.05
## A zone edge along a meridian or a parallel is inclusive within this
## (_on_clip_edge): two pack coordinate quanta (dsmp.COORD_SCALE = 1e-7 deg, ~1.1 cm).
const CLIP_EDGE_TOL_DEG := 2.0e-7
## A populate zone's outline index (index_populate_zone), under this key of the zone (a leading "_": not
## one of the zone's attributes, NovaBody.attrs_of passes it by).
const ZONE_INDEX_KEY := "_outline_index"
## An outline is indexed by bands of latitude holding this many of its points each.
const OUTLINE_BAND_POINTS := 4

# One-shot guard for the corundum-default-biome debug print (temporary).
static var _corundum_logged := false

# The Globals SCRIPT, not the autoload: this file is @tool and builds chunks in the
# editor too, where a non-tool autoload is only a placeholder instance (calling a
# method on it errors out). Constants and static funcs read fine off the script.
const GlobalsDefs := preload("res://scenes/globals/globals.gd")
const CanalWalls := preload("res://scenes/planet/canal_walls.gd")
const CanalTalus := preload("res://scenes/planet/canal_talus.gd")
const PlateauBlocks := preload("res://scenes/planet/plateau_blocks.gd")
const CanyonBlocks := preload("res://scenes/planet/canyon_blocks.gd")
const MassifCrystals := preload("res://scenes/planet/volcano/massif_crystals.gd")


## The ground overlay surfaces below (lunar ground, meadow grass_ground, forest ground, cliff, dry river bed) are
## BaseMaterial3D drawn double-sided (CULL_DISABLED) on the base grid's own triangles. Those are wound (i00, i01, i10):
## counter-clockwise seen from the side their normals point to, the BACK face for Godot (clockwise is the front). A
## double-sided BaseMaterial3D turns a back face's normal around: the ground was lit as if it faced down, the sun never
## on it, only some sky "from below" (2026-11-26: tarsis_4's meadow nearly black on foot, linear radiance 0.0003 against
## 0.22 for its albedo alone; terrain_biome.gdshader writes NORMAL itself and never had the fault). Returns
## [param idx] with every triangle whose geometric normal (b - a) x (c - a) points the way of its vertex normals
## turned round (two corners swapped): front-facing from where its normals point. Degenerate triangles are kept.
static func _overlay_front_up(idx: PackedInt32Array, verts: PackedVector3Array,
		norms: PackedVector3Array) -> PackedInt32Array:
	var out := idx.duplicate()
	for t in range(0, out.size() - 2, 3):
		var a := verts[out[t]]
		var g := (verts[out[t + 1]] - a).cross(verts[out[t + 2]] - a)
		if g.dot(norms[out[t]] + norms[out[t + 1]] + norms[out[t + 2]]) > 0.0:
			var s := out[t + 1]
			out[t + 1] = out[t + 2]
			out[t + 2] = s
	return out


## Works out a linear feature's half width in degrees, the field the vertex loops below read.
##
## Called on a freshly decoded tile BEFORE PlanetData caches it, while it is one thread's
## alone. Once cached, every mesh task under that tile shares these Dictionaries, and each
## prepare_zone() INSERTS keys (`half_width_deg`, `_hw_converted`): two tasks inserting into
## the same Dictionary corrupt it natively — the cold-menu crashes seen once ~10 mesh tasks
## ran at once instead of 4 (2026-10-01). The calls in the loops then find the zone done and
## only read it. Same type dispatch as those loops.
static func prepare_linear_zone(zone: Dictionary, radius: float) -> void:
	match str(zone.get("type", "")):
		"volcanic_geothermal-lava_river", "maritime_river-river":
			return
		"icy-ice_crevasse":
			IcyIceCrevasseTerrain.prepare_zone(zone, radius)
		"aride_desert-dry_river_bed":
			ArideDesertDryRiverBedTerrain.prepare_zone(zone, radius)
		"rocky_landform-pressure_canyon":
			RockyLandformPressureCanyonTerrain.prepare_zone(zone, radius)
		_:
			RockyLandformCanyonTerrain.prepare_zone(zone, radius)


## Hands the frame's C# half what the vertex loop decides once per populate zone, and the chunk's roads,
## LOD stitch, cuttings and pads. False when it cannot serve a single vertex of this chunk. Fills
## [param slugs] with the rocks its slots index, in the order of [member _imp_slugs].
## [param relief_set]: the biome relief, {index: bd instance id → relief slot, bds: the slots' biomes, roads: the
## roads it is shaved along, fade: what each vertex keeps of it (relief_fades)}. [param stitch]: the LOD stitch,
## {edge: vertex → height on a coarser neighbour's chord, blend: vertex → (weight, height), vert_count: the chunk's vertices}.
static func _native_verts_setup(data: PlanetData, frame: PlanetData.TileFrame, zones: Array,
		corundum_bd: BiomeDefinition, surface_mat_index: Dictionary, relief_set: Dictionary, spacing: float,
		stitch: Dictionary, grade_ctx: Dictionary, slugs: Array[String]) -> bool:
	var relief_index: Dictionary = relief_set["index"]
	var relief_bds: Array = relief_set["bds"]
	var relief_roads: Array = relief_set["roads"]
	var st_edge: Dictionary = stitch["edge"]
	var st_blend: Dictionary = stitch["blend"]
	var vert_count: int = stitch["vert_count"]
	# What the C# leaves to GDScript by reach: the pads, and the ground of a village.
	var by_reach: Array = grade_ctx.get("pads", []) + grade_ctx.get("villages", [])
	var grade_args: Array = GradeBed.native_args(_without_pads(grade_ctx))
	if not grade_ctx.is_empty() and not grade_args[3]:
		return false  # Cuttings without their C# twin: every vertex would ask GDScript.
	var full := PackedInt32Array()
	var starts := PackedInt32Array([0])
	var outline := PackedFloat64Array()
	var entries: Array[Dictionary] = []
	for zone: Dictionary in zones:
		var coverage: String = zone.get("coverage", "")
		var vertices: Array = zone.get("vertices", [])
		if coverage == "point" or (coverage != "full" and vertices.size() < 3):
			continue  # _dir_in_populate_zone can never hold them.
		full.append(1 if coverage == "full" else 0)
		if coverage != "full":
			for v in vertices:
				outline.append(float(v[0]))
				outline.append(float(v[1]))
		starts.append(outline.size() / 2)
		entries.append(zone)
	entries.append({})
	var serve := PackedInt32Array()
	var crack := PackedInt32Array()
	var slot := PackedInt32Array()
	var relief := PackedInt32Array()
	var over := PackedInt32Array()
	var color := PackedColorArray()
	var detail := PackedVector2Array()
	var color_from_dir := PackedInt32Array()
	var nova_ids := PackedInt32Array()  # Nova variant per zone row (see NovaBody)
	var any := false
	var any_relief := false
	for zone: Dictionary in entries:
		if data.nova != null:
			nova_ids.append(data.nova.variant_id_for_zone(zone))
		var bd: BiomeDefinition = data.biome_of_zone(zone) if not zone.is_empty() else null
		var row := _native_verts_zone(data, zone, bd, corundum_bd, slugs)
		serve.append(1 if row["serve"] else 0)
		any = any or row["serve"]
		crack.append(1 if data.cracks_apply_to_zone(zone) else 0)
		slot.append(row["slot"])
		color.append(row["color"])
		color_from_dir.append(1 if row["from_dir"] else 0)
		var k := 0
		if bd != null and BiomeRelief.visible_at(bd, spacing):
			k = int(relief_index.get(bd.get_instance_id(), 0))
			any_relief = any_relief or k > 0
		relief.append(k)
		var override_k := 0
		if bd != null and bd.terrain_material_override and not bd.is_liquid:
			override_k = int(surface_mat_index.get(bd.terrain_material_override.resource_path, 0))
		over.append(override_k)
		var detail_bd: BiomeDefinition = corundum_bd if data.corundum_applies_to_zone(zone) and corundum_bd else bd
		var layer := data.get_detail_layer(detail_bd)
		detail.append(Vector2(float(layer), data.get_detail_scale_for_layer(layer)))
	if not any:
		return false
	var native = frame.native
	native.SetVertZones(full, starts, outline, serve, crack, slot, relief, over, color, detail, color_from_dir)
	if data.nova != null:
		native.SetVertNova(nova_ids)
	var points := PackedFloat64Array()
	var road_starts := PackedInt32Array([0])
	var half_widths := PackedFloat64Array()
	if any_relief:
		for road: Dictionary in relief_roads:
			for p: Vector2 in (road.get("centerline", PackedVector2Array()) as PackedVector2Array):
				points.append(p.x)
				points.append(p.y)
			road_starts.append(points.size() / 2)
			half_widths.append(RoadTerrain.get_half_width_m(road))
		var rl_min := PackedFloat64Array()
		var rl_max := PackedFloat64Array()
		var rl_wl := PackedFloat64Array()
		for rl_bd: BiomeDefinition in relief_bds:
			rl_min.append(rl_bd.relief_min_m)
			rl_max.append(rl_bd.relief_max_m)
			rl_wl.append(rl_bd.relief_wavelength_m)
		native.SetNormalRelief(PackedInt32Array(), PackedFloat32Array(), rl_min, rl_max, rl_wl)
	native.SetVertRoads(points, road_starts, half_widths, data.radius * PI / 180.0)
	native.SetVertReliefFade(relief_set["fade"] if any_relief else PackedFloat32Array())
	if not st_edge.is_empty() or not st_blend.is_empty():
		var edge := PackedFloat64Array()
		var weight := PackedFloat64Array()
		var height := PackedFloat64Array()
		edge.resize(vert_count)
		edge.fill(NAN)
		weight.resize(vert_count)
		weight.fill(NAN)
		height.resize(vert_count)
		for i: int in st_edge:
			edge[i] = st_edge[i]
		for i: int in st_blend:
			var b: Vector2 = st_blend[i]
			weight[i] = b.x
			height[i] = b.y
		native.SetVertStitch(edge, weight, height)
	if not grade_ctx.is_empty():
		native.SetVertGrade(grade_args[0], float(grade_ctx["m_per_deg"]), grade_args[1], grade_args[2])
	if not by_reach.is_empty():
		var reach := PackedFloat64Array()
		var band: float = float(grade_ctx.get("coarse_band_m", 0.0))
		for rec: Dictionary in by_reach:
			reach.append(float(rec["lon"]))
			reach.append(float(rec["lat"]))
			reach.append(PadBed.apply_reach_m(rec, band))
		native.SetVertPads(reach)
	return true


## Runs the C# vertex pass begun on [param native] to its end. A vertex it cannot answer is sampled here, which
## registers the tile it was missing, and the pass goes on from it.
static func _run_native_verts(data: PlanetData, native: Object, frame: PlanetData.TileFrame, res: int,
		ipix: int, nside: int, spacing: float) -> void:
	var asks := 0
	var last := -1
	var at: int = native.VertsRun(true)
	while at >= 0:
		if at == last or asks >= NATIVE_VERTS_TILE_ASKS:
			native.VertsRun(false)
			return
		last = at
		asks += 1
		# Through GDScript, which registers what was missing; the height itself is the C#'s to redo.
		var xi: int = at % (res + 1)
		@warning_ignore("integer_division")
		var yi: int = at / (res + 1)
		if xi == 0 or xi == res or yi == 0 or yi == res:
			data.sample_height_boundary(native.VertsDir(at), ipix, -1, Vector2i(-1, -1), null,
					nside, frame, spacing, CrackCarve.NONE)
		else:
			data.sample_height_for_direction(native.VertsDir(at), ipix, -1, Vector2i(-1, -1), null,
					nside, frame, spacing, CrackCarve.NONE)
		at = native.VertsRun(true)


## The vertices of a collision shape by the C# pass of the drawn mesh, which the server then shares with the
## players: [state, ground, carved, band, graded h] (TileFrameNative.VertsCollision), or [] when it cannot serve
## this chunk. [param at]: {ipix, nside, spacing} the heights are read at. [param relief_on]: [roads, fades], as the loop's.
static func _native_collision_verts(data: PlanetData, frame: PlanetData.TileFrame, grid_dirs: Array[PackedVector3Array],
		res: int, at: Dictionary, zones: Array, relief_on: Array, grade_ctx: Dictionary, masked: bool) -> Array:
	var relief := {"index": {}, "bds": [], "roads": relief_on[0], "fade": relief_on[1]}
	for zone: Dictionary in zones:
		var bd: BiomeDefinition = data.biome_of_zone(zone)
		if bd != null and bd.has_relief() and not relief["index"].has(bd.get_instance_id()):
			relief["bds"].append(bd)
			relief["index"][bd.get_instance_id()] = relief["bds"].size()
	var spacing: float = at["spacing"]
	var slugs: Array[String] = []
	if not _native_verts_setup(data, frame, zones, null, {}, relief, spacing,
			{"edge": {}, "blend": {}, "vert_count": (res + 1) * (res + 1)}, grade_ctx, slugs):
		return []
	var native: Object = frame.native
	var flat := PackedVector3Array()
	for row: PackedVector3Array in grid_dirs:
		flat.append_array(row)
	native.VertsBegin(flat, res, at["ipix"], at["nside"], spacing, spacing * RIM_SNAP_PITCHES,
			ArideDesertCorundumPlateauTerrain.CRACK_FOOT_INSET_M, masked, Vector3.ZERO)
	native.VertsForCollision()
	_run_native_verts(data, native, frame, res, at["ipix"], at["nside"], spacing)
	return native.VertsCollision()


## [param ctx] as GradeBed.native_args would see it without its pads and village beds, which the C# leaves to
## GDScript by reach.
static func _without_pads(ctx: Dictionary) -> Dictionary:
	var out := ctx.duplicate()
	out.erase("pads")
	out.erase("villages")
	return out


## What the vertex loop gives every vertex of [param zone] ({} = none): can the C# do them at all, the rock's
## slot in [param slugs], the colour before the impurity pass, or that the colour depends on the direction.
## Same order of tests as the loop's.
static func _native_verts_zone(data: PlanetData, zone: Dictionary, bd: BiomeDefinition, corundum_bd: BiomeDefinition,
		slugs: Array[String]) -> Dictionary:
	var hex: String = zone.get("color_hex", "")
	var serve := true
	var from_dir := false
	if bd != null and ((bd.is_liquid and data.has_ocean) or bd.has_shallow_water
			or SpatialLunarGroundTerrain.matches_zone(bd) or MeadowSteppeMeadowTerrain.matches_zone(bd)
			or ForestTemperateForestTerrain.matches_zone(bd) or RockyLandformCliffTerrain.matches_zone(bd)
			or CaveTerrain.is_cave_biome(bd) or VolcanicGeothermalIceGeyserTerrain.matches_zone(bd)
			or VolcanicGeothermalMineralThermalSourceTerrain.matches_zone(bd)):
		serve = false
	var rock := ""
	var col := Color(0.45, 0.35, 0.25)
	if data.corundum_applies_to_zone(zone) and corundum_bd:
		rock = data.corundum_default_rock
		col = corundum_bd.color
	elif zone.has("rock_type") and RockCatalogue.has(str(zone["rock_type"])):
		rock = str(zone["rock_type"])
		col = bd.color if bd else (Color(hex) if not hex.is_empty() else col)
	elif bd:
		col = bd.color
	elif not hex.is_empty():
		col = Color(hex)
	else:
		from_dir = true  # data.sample_biome_at(dir): set by GDScript after the pass.
	var index := 0
	if not rock.is_empty():
		var at := slugs.find(rock)
		if at < 0:
			at = slugs.size()
			slugs.append(rock)
		index = at + 1
	return {"serve": serve, "slot": index, "color": col, "from_dir": from_dir}


## The rays a frontier vertex looks along, out to its reach: 15 degrees, then every 30, their cosine and sine written out
## (one machine's sine may differ from another's by its last bit).
const NOVA_RAYS := [[0.9659258262890683, 0.25881904510252074], [0.7071067811865476, 0.7071067811865476],
		[0.25881904510252074, 0.9659258262890683], [-0.25881904510252074, 0.9659258262890683],
		[-0.7071067811865476, 0.7071067811865476], [-0.9659258262890683, 0.25881904510252074],
		[-0.9659258262890683, -0.25881904510252074], [-0.7071067811865476, -0.7071067811865476],
		[-0.25881904510252074, -0.9659258262890683], [0.25881904510252074, -0.9659258262890683],
		[0.7071067811865476, -0.7071067811865476], [0.9659258262890683, -0.25881904510252074]]
## A ray is read halfway and at its end, then halved this many times where two readings differ: the frontier it crosses is
## found to 1 % of the reach, and the shares slide with the vertex instead of jumping a sample at a time (a step a player
## saw as a line in a band a kilometre wide, and walked over in the relief: relief_fades). A stretch of ray counts for the
## area it sweeps: the shares are those of the disc the scatter draws its points in (NovaScatter._spilled).
const NOVA_RAY_HALVINGS := 5
## The least a vertex reaches, in grid pitches: under 1.6 the transition draws the grid's staircase instead
## of the zone's outline; wider, a frontier seen from afar (where the pitch is kilometres) stays a band
## and not a line.
const NOVA_MIN_REACH_PITCHES := 2.5
## The ground outside zones counts for nothing around a vertex under the first share and in full from the
## second: two zones drawn side by side in QGIS rarely share their outline to the metre, and the sliver of
## bare ground left between them drew a grey line along every frontier.
const NOVA_SLIVER_SHARES := [0.12, 0.45]
## Nova's shares in C# (NovaSharesNative) when the assembly has it; the GDScript stays the reference (tests).
static var use_native_nova_shares := true
static var _nova_shares_script: Script = null
static var _nova_shares_tried := false
static var _nova_shares_mutex := Mutex.new()
## nova_lookup's grid: columns (and rows) per square root of the tile's outlined zones, and at most.
const NOVA_LOOKUP_CELLS_PER_ROOT := 2.0
const NOVA_LOOKUP_MAX_SIDE := 64


## Nova: the share of each variant around grid vertices, {vertex index: {variant id: share}},
## for the vertices that are not wholly in their own variant. A vertex looks along NOVA_RAYS around its
## grid direction, out to its reach — the transition width its own variant sets (NovaBody.transition_m,
## metres: the same band at every level of detail), never under NOVA_MIN_REACH_PITCHES — every sample
## through the zones of the tile it falls in, at the chunk's own level of the pack (nova_zone_level): the
## zones its vertices were read from. Interpolated over the triangles, the shares are the transition, on
## the zone's real outline instead of the grid's staircase. A vertex's shares depend on nothing but its
## direction and the level, so neighbouring chunks agree on the vertices they share.
## Which vertices: all of them when the chunk holds two variants; else its outer rows, as deep as the
## reach (another variant may lie just outside the chunk).
static func nova_soft_weights(data: PlanetData, vid: PackedInt32Array, grid_dirs: Array, res: int,
		pitch: float, hp_nside: int, hp_ipix: int) -> Dictionary:
	var out := {}
	var n := res + 1
	if data.export_nside <= 0:
		return out
	var min_reach := NOVA_MIN_REACH_PITCHES * pitch
	var reach := maxf(data.nova.max_transition_m(), min_reach)
	if _nova_alone(data, hp_nside, hp_ipix, reach):
		return out
	var mixed := false
	for i in vid.size():
		if vid[i] != vid[0]:
			mixed = true
			break
	var margin := ceili(reach / pitch) + 1
	var level := nova_zone_level(data, hp_nside)
	var native := _new_nova_shares() if use_native_nova_shares else null
	if native != null:
		return _nova_soft_weights_native(native, data, vid, grid_dirs, res, -1 if mixed else margin, min_reach, level)
	var cache := {}
	for yi in n:
		for xi in n:
			if not mixed and xi >= margin and yi >= margin and xi <= res - margin and yi <= res - margin:
				continue
			var i := yi * n + xi
			var shares := _nova_shares(data, grid_dirs[yi][xi], vid[i],
					maxf(data.nova.transition_m(vid[i]), min_reach), level, cache)
			if not shares.is_empty():
				out[i] = shares
	return out


## nova_soft_weights' vertices through the C# twin (NovaSharesNative): the same shares, in the same order, bit for bit
## (test_nova_shares_native). [param margin]: the rows from the edge to do, -1 for all.
static func _nova_soft_weights_native(native: RefCounted, data: PlanetData, vid: PackedInt32Array, grid_dirs: Array,
		res: int, margin: int, min_reach: float, level: int) -> Dictionary:
	var reach_of := PackedFloat64Array()
	for i in 256:  # a variant id is a byte (nova_palette)
		reach_of.append(maxf(data.nova.transition_m(i), min_reach))
	_run_nova_shares(native, data, vid, grid_dirs, res, margin, reach_of, level)
	var found: Array = native.Result()
	var at: PackedInt32Array = found[0]
	var end: PackedInt32Array = found[1]
	var ids: PackedInt32Array = found[2]
	var parts: PackedFloat64Array = found[3]
	var out := {}
	var from := 0
	for v in at.size():
		var shares := {}
		for k in range(from, end[v]):
			shares[ids[k]] = parts[k]
		from = end[v]
		out[at[v]] = shares
	return out


## NovaSharesNative [param native] over a grid to its end, each variant's reach in [param reach_of] (m), the zones of the
## tiles its samples fall in handed to it as it meets them.
static func _run_nova_shares(native: RefCounted, data: PlanetData, vid: PackedInt32Array, grid_dirs: Array, res: int,
		margin: int, reach_of: PackedFloat64Array, level: int) -> void:
	var cosines := PackedFloat64Array()
	var sines := PackedFloat64Array()
	for ray: Array in NOVA_RAYS:
		cosines.append(ray[0])
		sines.append(ray[1])
	native.SetRays(cosines, sines, NOVA_RAY_HALVINGS, NOVA_SLIVER_SHARES[0], NOVA_SLIVER_SHARES[1], CLIP_EDGE_TOL_DEG)
	var body := frontier_body(data)
	native.Begin(flat_dirs(grid_dirs), vid, res, margin, reach_of, data.radius, level)
	var tile: int = native.Run()
	while tile >= 0:
		_give_nova_tile(native, tile, nova_entries(body, nova_zones_of(data, level, tile)))
		tile = native.Run()


## The Nova body whose variants the frontiers of [param data] are read by: the dressed one, else the server's.
static func frontier_body(data: PlanetData) -> NovaBody:
	return data.nova if data.nova != null else data.nova_relief


## How far (m) from a frontier the relief of a biome (BiomeRelief) is whole again: on the frontier it is 0 on both sides.
## Each biome has its own waves, up to 10 m high: cut along the zone's outline they left a step a player walked into.
const RELIEF_FADE_M := 400.0
## The share of its surroundings a vertex's own biome holds where its relief starts and where it is whole.
const RELIEF_FADE_SHARES := [0.55, 1.0]


## What each vertex of a chunk's grid keeps of its biome's relief near a frontier, 0 to 1 (RELIEF_FADE_M); empty when the
## chunk is far from any, or [param bds], the biomes with a relief on it, show none on a grid of [param spacing] m.
static func relief_fades(data: PlanetData, bds: Array, grid_dirs: Array, res: int, spacing: float, hp_nside: int,
		hp_ipix: int) -> PackedFloat32Array:
	if not bds.any(func(bd: BiomeDefinition) -> bool: return BiomeRelief.visible_at(bd, spacing)):
		return PackedFloat32Array()
	return _faded(own_shares(data, grid_dirs, res, hp_nside, hp_ipix, RELIEF_FADE_M, _relief_families(data)))


## The same over any (res + 1)² directions, for who reads the ground without a chunk of it (the sea's depths, SeaNearPatch):
## what the finest chunks drawn there keep of their relief.
static func relief_fades_at(data: PlanetData, grid_dirs: Array, res: int) -> PackedFloat32Array:
	if frontier_body(data) == null or data.export_nside <= 0:
		return PackedFloat32Array()
	return _faded(_own_shares_read(data, grid_dirs, res, nova_zone_level(data, 1 << data.max_quadtree_depth), RELIEF_FADE_M,
			_relief_families(data)))


## Two rocks of one biome have the same waves: no frontier between them.
static func _relief_families(data: PlanetData) -> PackedInt32Array:
	return _variant_families(data, func(v: Dictionary) -> Variant: return v.biome_type)


static func _faded(shares: PackedFloat32Array) -> PackedFloat32Array:
	for i in shares.size():
		shares[i] = smoothstep(RELIEF_FADE_SHARES[0], RELIEF_FADE_SHARES[1], shares[i])
	return shares


## Variant id → group, for [method own_shares]: the variants [param group_of] gives the same value are one ground.
static func _variant_families(data: PlanetData, group_of: Callable) -> PackedInt32Array:
	var family := PackedInt32Array()
	for id in 256:  # a variant id is a byte (nova_palette)
		family.append(id)
	var first := {}
	for v: Dictionary in frontier_body(data).variants if frontier_body(data) != null else []:
		family[v.id] = first.get_or_add(group_of.call(v), v.id)
	return family


## The share of the ground within [param reach] metres that each vertex's own variant holds, with those of its family
## ([param family]: variant id → group; empty: each is alone); empty when the chunk is further than that from any frontier.
## Depends on the direction only: the same for the drawn ground, the collision and the neighbouring chunks.
static func own_shares(data: PlanetData, grid_dirs: Array, res: int, hp_nside: int, hp_ipix: int, reach: float,
		family := PackedInt32Array()) -> PackedFloat32Array:
	if frontier_body(data) == null or data.export_nside <= 0 or _nova_alone(data, hp_nside, hp_ipix, reach):
		return PackedFloat32Array()
	return _own_shares_read(data, grid_dirs, res, nova_zone_level(data, hp_nside), reach, family)


## [method own_shares], the zones read at [param level] of the pack.
static func _own_shares_read(data: PlanetData, grid_dirs: Array, res: int, level: int, reach: float,
		family: PackedInt32Array) -> PackedFloat32Array:
	var native := _new_nova_shares() if use_native_nova_shares else null
	if native != null:
		var reach_of := PackedFloat64Array()
		reach_of.resize(256)
		reach_of.fill(reach)
		_run_nova_shares(native, data, PackedInt32Array(), grid_dirs, res, -1, reach_of, level)
		return native.OwnShares(family)
	var out := PackedFloat32Array()
	var cache := {}
	for d: Vector3 in flat_dirs(grid_dirs):
		var tile := HEALPix.vec2pix_nest(level, d)
		if not cache.has(tile):
			cache[tile] = nova_lookup(nova_entries(frontier_body(data), nova_zones_of(data, level, tile)))
		var own := nova_variant_at(cache[tile], d)
		var shares := _nova_shares(data, d, own, reach, level, cache)
		var share := 0.0
		for id: int in shares:
			if id == own or (not family.is_empty() and family[id] == family[own]):
				share += shares[id]
		out.append(1.0 if shares.is_empty() else share)
	return out


## A tile's [param entries] (nova_entries) handed to the C# twin, flat (NovaSharesNative.AddTile).
static func _give_nova_tile(native: RefCounted, tile: int, entries: Array) -> void:
	var whole := 1
	var ids := PackedInt32Array()
	var boxes := PackedFloat64Array()
	var point_at := PackedInt32Array()
	var lons := PackedFloat64Array()
	var lats := PackedFloat64Array()
	var bound_at := PackedInt32Array()
	var bounds := PackedFloat64Array()
	var band_at := PackedInt32Array()
	var bands := PackedInt32Array()
	var clip_at := PackedInt32Array()
	var clips := PackedFloat64Array()
	for e: Array in entries:
		if (e[1] as Array).is_empty():
			whole = e[0]
			break  # nova_entries puts nothing after it
		var index: Array = e[6]
		ids.append(e[0])
		boxes.append_array(PackedFloat64Array([e[2], e[3], e[4], e[5]]))
		lons.append_array(index[0])
		lats.append_array(index[1])
		point_at.append(lons.size())
		bounds.append_array(index[2])
		bound_at.append(bounds.size())
		for band: PackedInt32Array in index[3]:
			bands.append_array(band)
			band_at.append(bands.size())
		clips.append_array(index[4])
		clip_at.append(clips.size())
	native.AddTile(tile, whole, ids, boxes, point_at, lons, lats, bound_at, bounds, band_at, bands, clip_at, clips)


## The C# half of nova_soft_weights, new for a chunk: null when the assembly lacks it (NativeScript).
static func _new_nova_shares() -> RefCounted:
	_nova_shares_mutex.lock()
	if not _nova_shares_tried:
		_nova_shares_tried = true
		_nova_shares_script = NativeScript.load_usable("res://scenes/planet/native/NovaSharesNative.cs",
				["SetRays", "Begin", "AddTile", "Run", "Result", "OwnShares"])
	var script := _nova_shares_script
	_nova_shares_mutex.unlock()
	return script.new() if script != null else null


## The level of the pack a chunk of [param hp_nside] reads its zones from: its own, the export level at most
## (finer chunks share their export tile's zones).
static func nova_zone_level(data: PlanetData, hp_nside: int) -> int:
	return mini(hp_nside, data.export_nside)


## The zones of tile [param tile] of [param level] of the pack, as the chunks of that level read them: its
## own and those its ancestors' tiles hold for it (PlanetData.populate_zones_at).
static func nova_zones_of(data: PlanetData, level: int, tile: int) -> Array:
	return data.populate_zones_at(level, tile)


## The zones of a tile made ready for many lookups (nova_variant_in): one entry per zone that can hold a
## point, in the zones' order — [variant id, outline, lon min, lon max, lat min, lat max, the outline's
## index (_outline_index)], the outline empty for a zone covering the whole tile (nothing after it is ever
## reached). The variant id of a zone is a string built from its attributes: read once here instead of at
## every sample — it was most of the time a frontier chunk took. The index is the one the zone was given
## where it was made (index_populate_zone), built here only for a zone made elsewhere; never stored into
## the zone: this runs on worker threads.
static func nova_entries(nova: NovaBody, zones: Array) -> Array:
	var out: Array = []
	for z: Dictionary in zones:
		var coverage := str(z.get("coverage", ""))
		if coverage == "point":
			continue
		if coverage == "full":
			out.append([nova.variant_id_for_zone(z), []])
			break
		var outline: Array = z.get("vertices", [])
		if outline.size() < 3:
			continue
		var lon_min := INF
		var lon_max := -INF
		var lat_min := INF
		var lat_max := -INF
		for v in outline:
			lon_min = minf(lon_min, v[0])
			lon_max = maxf(lon_max, v[0])
			lat_min = minf(lat_min, v[1])
			lat_max = maxf(lat_max, v[1])
		var entry := [nova.variant_id_for_zone(z), outline, lon_min - CLIP_EDGE_TOL_DEG, lon_max + CLIP_EDGE_TOL_DEG,
				lat_min - CLIP_EDGE_TOL_DEG, lat_max + CLIP_EDGE_TOL_DEG]
		var index: Variant = z.get(ZONE_INDEX_KEY)
		entry.append(index if index != null else _outline_index(outline))
		out.append(entry)
	return out


## The variant at [param dir] among a tile's [param entries] (nova_entries): the first zone holding it, as
## _query_zones_at_direction's first answer, 1 (the ground outside zones) when none does.
static func nova_variant_in(entries: Array, dir: Vector3) -> int:
	var lonlat := Vector2.INF
	for e: Array in entries:
		if (e[1] as Array).is_empty():
			return e[0]
		if lonlat == Vector2.INF:
			lonlat = BiomeQuery._dir_to_lonlat(dir)
		if lonlat.x < e[2] or lonlat.x > e[3] or lonlat.y < e[4] or lonlat.y > e[5]:
			continue
		if _outline_holds(e[6], lonlat.x, lonlat.y):
			return e[0]
	return 1


## A tile's [param entries] (nova_entries) made ready for the many samples of a frontier (_nova_shares): the
## entries with an outline sorted into a grid over their boxes, so a sample tries only those whose box reaches its
## cell — at the coarse levels a tile holds hundreds of zones, and the samples of one hp_n2 chunk went through
## 16 million entries for 450 000 outline tests (2026-12-14). [outlined entries, has a whole-tile zone, its
## variant, lon min, lat min, cell width, cell height (deg), columns, rows, cells (Array of entry indices, in the
## entries' order), lon max, lat max] (the last two only with outlined entries). nova_variant_at answers as
## nova_variant_in on the entries, bit for bit.
static func nova_lookup(entries: Array) -> Array:
	var outlined: Array = []
	var whole := false
	var whole_id := 1
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for e: Array in entries:
		if (e[1] as Array).is_empty():
			whole = true
			whole_id = e[0]
			break  # nova_entries puts nothing after it
		outlined.append(e)
		lo = Vector2(minf(lo.x, e[2]), minf(lo.y, e[4]))
		hi = Vector2(maxf(hi.x, e[3]), maxf(hi.y, e[5]))
	if outlined.is_empty():
		return [outlined, whole, whole_id, 0.0, 0.0, 1.0, 1.0, 0, 0, []]
	var cols := clampi(ceili(sqrt(float(outlined.size())) * NOVA_LOOKUP_CELLS_PER_ROOT), 1, NOVA_LOOKUP_MAX_SIDE)
	var rows := cols
	var cw := maxf((hi.x - lo.x) / cols, 1e-9)
	var ch := maxf((hi.y - lo.y) / rows, 1e-9)
	var cells: Array = []
	cells.resize(cols * rows)
	for i in cells.size():
		cells[i] = []
	for k in outlined.size():
		var e: Array = outlined[k]
		var c0 := clampi(floori((float(e[2]) - lo.x) / cw), 0, cols - 1)
		var c1 := clampi(floori((float(e[3]) - lo.x) / cw), 0, cols - 1)
		var r0 := clampi(floori((float(e[4]) - lo.y) / ch), 0, rows - 1)
		var r1 := clampi(floori((float(e[5]) - lo.y) / ch), 0, rows - 1)
		for r in range(r0, r1 + 1):
			for c in range(c0, c1 + 1):
				(cells[r * cols + c] as Array).append(k)
	return [outlined, whole, whole_id, lo.x, lo.y, cw, ch, cols, rows, cells, hi.x, hi.y]


## The variant at [param dir] in a tile's [param lookup] (nova_lookup): nova_variant_in's answer.
static func nova_variant_at(lookup: Array, dir: Vector3) -> int:
	var outlined: Array = lookup[0]
	if not outlined.is_empty():
		var lonlat := BiomeQuery._dir_to_lonlat(dir)
		# Outside every box no outline holds the point: only the whole-tile zone, if any, can.
		if lonlat.x >= lookup[3] and lonlat.x <= lookup[10] and lonlat.y >= lookup[4] and lonlat.y <= lookup[11]:
			var cols: int = lookup[7]
			var c := mini(floori((lonlat.x - float(lookup[3])) / float(lookup[5])), cols - 1)
			var r := mini(floori((lonlat.y - float(lookup[4])) / float(lookup[6])), int(lookup[8]) - 1)
			for k: int in lookup[9][r * cols + c]:
				var e: Array = outlined[k]
				if lonlat.x < e[2] or lonlat.x > e[3] or lonlat.y < e[4] or lonlat.y > e[5]:
					continue
				if _outline_holds(e[6], lonlat.x, lonlat.y):
					return e[0]
	return lookup[2] if lookup[1] else 1


## A chunk's populate [param zones] made ready for its vertices (the vertex loop's first zone holding each one):
## the zones with an outline sorted into a grid over their boxes, so a vertex tests only those whose box reaches its
## cell. A far shell's tile holds hundreds of zones, and each vertex of hp_n1 went through them in order: 21 s of its
## 30 s of vertices (2026-12-14). [zone indices with an outline (before the first whole-coverage zone), their boxes
## (PackedFloat64Array, lon min, lon max, lat min, lat max each, padded by CLIP_EDGE_TOL_DEG), the first
## whole-coverage zone's index (-1: none), lon min, lat min, cell width, cell height (deg), columns, rows, cells
## (Array of Arrays, positions in the first array, ascending), lon max, lat max]. first_populate_zone_at
## answers as the loop over _dir_in_populate_zone, bit for bit.
static func populate_zone_lookup(zones: Array) -> Array:
	var outlined := PackedInt32Array()
	var boxes := PackedFloat64Array()
	var full := -1
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for zi in zones.size():
		var z: Dictionary = zones[zi]
		var coverage: String = z.get("coverage", "")
		if coverage == "full":
			full = zi
			break  # a zone after it never answers first
		if coverage == "point":
			continue
		var outline: Array = z.get("vertices", [])
		if outline.size() < 3:
			continue
		var b := [INF, -INF, INF, -INF]
		for v in outline:
			b[0] = minf(b[0], v[0])
			b[1] = maxf(b[1], v[0])
			b[2] = minf(b[2], v[1])
			b[3] = maxf(b[3], v[1])
		outlined.append(zi)
		boxes.append_array(PackedFloat64Array([b[0] - CLIP_EDGE_TOL_DEG, b[1] + CLIP_EDGE_TOL_DEG,
				b[2] - CLIP_EDGE_TOL_DEG, b[3] + CLIP_EDGE_TOL_DEG]))
		lo = Vector2(minf(lo.x, b[0] - CLIP_EDGE_TOL_DEG), minf(lo.y, b[2] - CLIP_EDGE_TOL_DEG))
		hi = Vector2(maxf(hi.x, b[1] + CLIP_EDGE_TOL_DEG), maxf(hi.y, b[3] + CLIP_EDGE_TOL_DEG))
	if outlined.is_empty():
		return [outlined, boxes, full, 0.0, 0.0, 1.0, 1.0, 0, 0, [], 0.0, 0.0]
	var cols := clampi(ceili(sqrt(float(outlined.size())) * NOVA_LOOKUP_CELLS_PER_ROOT), 1, NOVA_LOOKUP_MAX_SIDE)
	var rows := cols
	var cw := maxf((hi.x - lo.x) / cols, 1e-9)
	var ch := maxf((hi.y - lo.y) / rows, 1e-9)
	var cells: Array = []
	cells.resize(cols * rows)
	for i in cells.size():
		cells[i] = []
	for k in outlined.size():
		var c0 := clampi(floori((boxes[4 * k] - lo.x) / cw), 0, cols - 1)
		var c1 := clampi(floori((boxes[4 * k + 1] - lo.x) / cw), 0, cols - 1)
		var r0 := clampi(floori((boxes[4 * k + 2] - lo.y) / ch), 0, rows - 1)
		var r1 := clampi(floori((boxes[4 * k + 3] - lo.y) / ch), 0, rows - 1)
		for r in range(r0, r1 + 1):
			for c in range(c0, c1 + 1):
				(cells[r * cols + c] as Array).append(k)
	return [outlined, boxes, full, lo.x, lo.y, cw, ch, cols, rows, cells, hi.x, hi.y]


## The index in its zones of the first populate zone holding [param dir] (-1: none), from their [param lookup]
## (populate_zone_lookup): the first _dir_in_populate_zone answers true for.
static func first_populate_zone_at(lookup: Array, zones: Array, dir: Vector3) -> int:
	var outlined: PackedInt32Array = lookup[0]
	if not outlined.is_empty():
		var at := BiomeQuery._dir_to_lonlat(dir)
		if at.x >= lookup[3] and at.x <= lookup[10] and at.y >= lookup[4] and at.y <= lookup[11]:
			var boxes: PackedFloat64Array = lookup[1]
			var cols: int = lookup[7]
			var c := mini(floori((at.x - float(lookup[3])) / float(lookup[5])), cols - 1)
			var r := mini(floori((at.y - float(lookup[4])) / float(lookup[6])), int(lookup[8]) - 1)
			for k: int in (lookup[9][r * cols + c] as Array):
				if at.x < boxes[4 * k] or at.x > boxes[4 * k + 1] or at.y < boxes[4 * k + 2] or at.y > boxes[4 * k + 3]:
					continue
				if _dir_in_populate_zone(dir, zones[outlined[k]]):
					return outlined[k]
	return lookup[2]


## The variant a tile is wholly made of, 0 when it holds a frontier: 1 (the ground outside zones) for a
## tile without zones, the first zone's when that zone covers the whole tile (the first zone holding a
## point is the point's variant).
static func nova_tile_variant(data: PlanetData, level: int, tile: int) -> int:
	var zones := nova_zones_of(data, level, tile)
	if zones.is_empty():
		return 1
	var first: Dictionary = zones[0]
	return frontier_body(data).variant_id_for_zone(first) if str(first.get("coverage", "")) == "full" else 0


## The tiles (of nova_zone_level) a sample taken within [param reach] metres of chunk ([param hp_nside],
## [param hp_ipix]) can fall in: its own, and the eight around it when the tile's edge is that close (counted in
## chunks, at half their side: a pixel near the poles is a narrow diamond).
static func nova_tiles_within(data: PlanetData, hp_nside: int, hp_ipix: int, reach: float) -> PackedInt64Array:
	var level := nova_zone_level(data, hp_nside)
	@warning_ignore("integer_division")
	var r := hp_nside / level
	var fxy := HEALPix.pix2face_xy(hp_nside, hp_ipix)
	@warning_ignore("integer_division")
	var tile := hp_ipix / (r * r)  # NESTED: a chunk's index starts with its tile's
	var tiles := PackedInt64Array([tile])
	var cx: int = int(fxy.ix) % r
	var cy: int = int(fxy.iy) % r
	var between := mini(mini(cx, cy), r - 1 - maxi(cx, cy))
	if between == 0 or reach > 0.5 * between * HEALPix.pixel_side_length(hp_nside, data.radius):
		# On its own base face, then those of the other faces that touch any of these: a corner where faces meet is skewed.
		var npface := level * level
		for around: int in HEALPix.get_neighbors_nest(level, tile).values():
			@warning_ignore("integer_division")
			if around >= 0 and around / npface == tile / npface:
				tiles.append(around)
		for near in tiles.duplicate():
			for across in HEALPix.touching_across_faces(level, near):
				if not tiles.has(across):
					tiles.append(across)
	return tiles


## True when no sample of the chunk can meet another variant: every tile within reach is wholly the same
## one.
static func _nova_alone(data: PlanetData, hp_nside: int, hp_ipix: int, reach: float) -> bool:
	var level := nova_zone_level(data, hp_nside)
	var tiles := nova_tiles_within(data, hp_nside, hp_ipix, reach)
	var own := nova_tile_variant(data, level, tiles[0])
	if own == 0:
		return false
	for i in range(1, tiles.size()):
		if nova_tile_variant(data, level, tiles[i]) != own:
			return false
	return true


## The shares of each variant within [param reach] metres of [param d], or {} when the outer ring is
## wholly [param own]. [param level]: the pack level the zones are read at (nova_zone_level).
static func _nova_shares(data: PlanetData, d: Vector3, own: int, reach: float, level: int,
		cache: Dictionary) -> Dictionary:
	var t1 := d.cross(Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT).normalized()
	var t2 := d.cross(t1)
	var ends := PackedInt32Array()
	var whole := true
	for ray: Array in NOVA_RAYS:
		ends.append(_nova_variant_along(data, d, t1 * ray[0] + t2 * ray[1], reach / data.radius, level, cache))
		whole = whole and ends[-1] == own
	if whole:
		return {}
	var shares := {own: 0.0}
	for k in NOVA_RAYS.size():
		var along: Vector3 = t1 * NOVA_RAYS[k][0] + t2 * NOVA_RAYS[k][1]
		var id := own
		var from := 0.0
		for to: float in [0.5, 1.0]:
			var next := ends[k] if to == 1.0 else _nova_variant_along(data, d, along, to * reach / data.radius, level, cache)
			var cut := to
			if next != id:
				var beyond := to
				cut = from
				for i in NOVA_RAY_HALVINGS:
					var mid := 0.5 * (cut + beyond)
					if _nova_variant_along(data, d, along, mid * reach / data.radius, level, cache) == id:
						cut = mid
					else:
						beyond = mid
				cut = 0.5 * (cut + beyond)
				shares[next] = float(shares.get(next, 0.0)) + (to * to - cut * cut)
			shares[id] = float(shares[id]) + (cut * cut - from * from)
			id = next
			from = to
	var total := float(NOVA_RAYS.size())
	if shares.size() > 1 and shares.has(1):
		var bare: float = shares[1] / total
		var kept: float = shares[1] * smoothstep(NOVA_SLIVER_SHARES[0], NOVA_SLIVER_SHARES[1], bare)
		total += kept - float(shares[1])
		shares[1] = kept
	for id in shares:
		shares[id] = shares[id] / total
	return shares


## The variant [param r] radians from [param d] along the unit tangent [param along] (_nova_shares).
static func _nova_variant_along(data: PlanetData, d: Vector3, along: Vector3, r: float, level: int, cache: Dictionary) -> int:
	var s := (d + along * r).normalized()
	var tile := HEALPix.vec2pix_nest(level, s)
	if not cache.has(tile):
		cache[tile] = nova_lookup(nova_entries(frontier_body(data), nova_zones_of(data, level, tile)))
	return nova_variant_at(cache[tile], s)


## Nova: the rock tint of a frontier vertex blended like its textures. Its own variant brings its baked colour (impurities
## and all) deep inside, its rock's plain tint on the frontier; each other variant around brings the tint of its rock
## (rocks.json) at the vertex's direction. Without this the tint, one rock a vertex, would draw the grid's staircase that
## the texture weights avoid. A ground that takes nothing of the vertices' colour (NovaBody.rock_share) has no say in it:
## the ochre under the rocky desert, which nobody sees there, browned the green plateau's rock for a kilometre around it.
## Variants without a known rock keep the vertex colour.
static func nova_blend_colors(data: PlanetData, colors: PackedColorArray, soft: Dictionary,
		vid: PackedInt32Array, grid_dirs: Array, res: int) -> void:
	var n := res + 1
	for i: int in soft:
		var shares: Dictionary = soft[i]
		@warning_ignore("integer_division")
		var d: Vector3 = grid_dirs[i / n][i % n]
		var c := Color(0, 0, 0, 0)
		var total := 0.0
		for id: int in shares:
			var w := float(shares[id]) * float(data.nova.rock_share.get(id, 1.0))
			if w <= 0.0:
				continue
			var tint := colors[i]
			var slug := nova_rock_of(data, id)
			if slug != "":
				tint = RockCatalogue.tint(d, data.radius, slug, colors[i])
				if id == vid[i]:
					tint = tint.lerp(colors[i], clampf(2.0 * float(shares[id]) - 1.0, 0.0, 1.0))
			c += tint * w
			total += w
		if total > 0.0:
			c /= total
			c.a = colors[i].a
			colors[i] = c


## The rock (rocks.json slug) a Nova variant's ground is tinted with, "" when none is known.
static func nova_rock_of(data: PlanetData, id: int) -> String:
	var slug := data.nova.rock_of(id, data.default_rock())
	return slug if RockCatalogue.has(slug) else ""


## Nova's data for a chunk from the variant id of each vertex: [weights (RGBA8, 4 bytes a vertex), palette
## (4 bytes for the chunk)]. The palette holds the chunk's 4 most frequent variants (their ids); a variant
## beyond those weighs nothing: its ground is drawn in the vertex colour, its own rock's. Counted as the most frequent
## one, it wore its colour: seen from orbit, where a chunk spans many biomes, whole squares of the plateau were the
## green of the corundum next to it, until finer chunks came (2026-12-22). A vertex's weights are one-hot on its slot, or its shares
## from [param soft] (nova_soft_weights) on a frontier — the GPU interpolates them across the triangles
## into the transition.
static func nova_palette(vid: PackedInt32Array, soft: Dictionary = {}) -> Array:
	var counts := {}
	for id in vid:
		counts[id] = int(counts.get(id, 0)) + 1
	for shares: Dictionary in soft.values():
		for id in shares:
			if counts.get(id, 0) < 1:  # no vertex of its own: the most it weighs on one, so that what is left out shows least
				counts[id] = maxf(counts.get(id, 0.0), shares[id])
	var ids := counts.keys()
	ids.sort_custom(func(a, b): return counts[a] > counts[b] or (counts[a] == counts[b] and a < b))
	ids = ids.slice(0, 4)
	var slot_of := {}
	for i in ids.size():
		slot_of[ids[i]] = i
	var palette := PackedByteArray([0, 0, 0, 0])
	for i in ids.size():
		palette[i] = clampi(int(ids[i]), 0, 255)
	var weights := PackedByteArray()
	weights.resize(vid.size() * 4)
	for v in vid.size():
		if soft.has(v):
			var acc := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
			var shares: Dictionary = soft[v]
			for id in shares:
				if slot_of.has(id):
					acc[int(slot_of[id])] += float(shares[id])
			for c in 4:
				weights[v * 4 + c] = clampi(roundi(acc[c] * 255.0), 0, 255)
		else:
			if slot_of.has(vid[v]):
				weights[v * 4 + int(slot_of[vid[v]])] = 255
	return [weights, palette]


## Coarsest level (nside) whose chunks carry the wetlands' sheet of water, on a body with Nova data. The sheet takes
## whole quads: on coarser chunks they are hundreds of metres to kilometres wide and showed as white diamonds from orbit.
const SHALLOW_WATER_MIN_NSIDE := 512


## Generate a visual [ArrayMesh] for one HEALPix terrain chunk ([param hp_nside], [param hp_ipix]).
## [param data] — planet configuration (heightmap, radius, etc.)
## [param resolution] — number of quads per edge (vertex count = res + 1)
static func generate_mesh_healpix(
		data: PlanetData,
		hp_nside: int,
		hp_ipix: int,
		resolution: int,
		chunk_center: Vector3 = Vector3.ZERO,
		prof: Dictionary = {},
		stitch: int = 0) -> ArrayMesh:

	# Découpage du coût de génération, phase 0 de docs/PLANET_CHUNK_STREAMING.md.
	# Cette fonction tourne sur WorkerThreadPool : on n'écrit QUE dans `prof`, qui
	# appartient à l'appelant et n'est vu que par ce thread. Le reversement dans les
	# compteurs partagés (PropNet.prof_chunk_*) se fait sur le thread principal, dans
	# PlanetTerrain._poll_mesh_tasks. Rig éteint => un test booléen par section.
	var _pf: bool = PropNet.prof_on
	# The phases' times (prof["prepare"], ["verts"]…, ["overlay"] and its o_* laps, GradeRefine's r_*) are
	# always taken: a dozen clock reads a chunk, and TerrainProfiler.note_slow prints a chunk that took
	# seconds even with the rig off (the rig also turns the C# loops off, which changes what is measured).
	# _pf adds the fine timers (v_*, normal probes, tile reads).
	var _ph := true
	var _t_phase: int = Time.get_ticks_usec()
	var _t_start: int = _t_phase
	# Coût de lecture de tuile propre À CE MESH : le compteur global compte aussi les
	# lectures faites hors génération (chunks servis par le cache disque, requêtes de
	# gameplay, spawners), ce qui donnait une part de 144 % du temps mesh.
	var _t_tile0: int = PlanetData.prof_thread_tile_usec() if _pf else 0

	var res := resolution
	var vert_count := (res + 1) * (res + 1)
	# Même garde que le constructeur de collision : un mesh bâti sur un ancêtre supposé
	# ne doit pas être persisté, sans quoi il survit à l'arrivée de la vraie tuile.
	data.climb_reset()
	var vertices := PackedVector3Array()
	var normals  := PackedVector3Array()
	var uvs      := PackedVector2Array()
	var uv2s     := PackedVector2Array()  # .x = detail layer index, .y = detail tiling scale
	var colors   := PackedColorArray()
	var indices  := PackedInt32Array()
	# CUSTOM0: inverse skirt offset (3 floats per vertex).  Zero for terrain
	# vertices; non-zero for skirt vertices so the shader can recover the
	# surface position for triplanar UV:  surface_pos = VERTEX + CUSTOM0.
	var skirt_offsets := PackedFloat32Array()

	vertices.resize(vert_count)
	normals.resize(vert_count)
	uvs.resize(vert_count)
	uv2s.resize(vert_count)
	colors.resize(vert_count)
	skirt_offsets.resize(vert_count * 3)  # initialized to 0.0 for surface verts

	var hp_mode := hp_nside > 0

	# HEALPix direction grid (replaces cube-sphere u/v iteration).
	var grid_dirs: Array[PackedVector3Array] = []
	# Export-level ipix for height sampling.  Using the deterministic
	# parent-chain avoids vec2pix_nest rounding at the polar/equatorial
	# cap boundary where it may return a pixel on the wrong face.
	# When the chunk is COARSER than export_nside (low-LOD chunks like
	# hp_n1/2/4/8 vs export_nside=64), it spans many export tiles, so
	# there is no single export ipix; leave it -1 and let
	# sample_height_for_direction resolve per-vertex via vec2pix_nest.
	# Pyramid level this chunk samples heights from (its own nside, clamped to the
	# baked range; == export_nside for legacy single-level exports).
	var _sample_nside := data.sample_nside_for(hp_nside)
	var _export_ipix: int = -1
	if hp_mode:
		grid_dirs = HEALPix.get_pixel_grid(hp_nside, hp_ipix, res)
		if hp_nside >= data.export_nside:
			# Finer than the finest tile → walk UP to the finest (nside_max) tile.
			_export_ipix = hp_ipix
			var _ns := hp_nside
			while _ns > data.export_nside:
				_export_ipix >>= 2
				_ns /= 2
		elif hp_nside == _sample_nside:
			# Pyramid: this chunk's own coarse level is baked → one tile per chunk.
			_export_ipix = hp_ipix
		# else: coarser than the coarsest baked level (or legacy flat export) →
		# leave -1 so each vertex resolves its tile via vec2pix at _sample_nside.
	# Cadre d'échantillonnage du chunk : face, position dans la face, voisines et tableau de
	# floats, résolus au premier accès et mémorisés PAR TUILE. Un chunk en touche neuf au
	# plus — la sienne et celles que ses sommets de bord atteignent — contre 5 445
	# échantillons, dont chacun refaisait le travail, get_neighbors_nest() en tête.
	#
	# Le cadre remplace les trois précalculs qu'on passait à la main, et pas seulement pour
	# la vitesse : eux décrivaient la tuile DEMANDÉE, alors qu'un sommet de bord bascule sur
	# la tuile voisine et qu'un pack creux fait remonter à un ancêtre. Le cadre est indexé
	# par tuile, donc il donne toujours ceux de la tuile réellement lue.
	#
	# Mesuré sur un chunk de tarsis_3 dont les sommets tombent dans la marge de mélange de
	# 4 texels : 550 → 185 ms de génération, dont les sommets de bord 120 → 45 µs. Hauteurs
	# identiques au bit près (test/perf/bench_height_sampling.gd,
	# test/unit/test_chunk_sampling_precompute.gd).
	var _frame: PlanetData.TileFrame = data.make_tile_frame() if hp_mode else null
	# The procedural mountains of this chunk (MountainRelief), resolved once per
	# frame so the sampler never looks them up per vertex; and what the normal
	# probes' crack carve reads (CrackCarve.CARVE).
	if _frame != null:
		data.prepare_mountain_frame(_frame, hp_nside, hp_ipix)
		CrackCarve.prepare_frame(data, _frame, hp_nside, hp_ipix)

	# ── Float32 precision fix ──────────────────────────────────────
	# Vertex positions are stored as float32 in PackedVector3Array.
	# To minimise seams between adjacent chunks we force chunk_center
	# through a float32 round-trip so that the GPU-side mi.position
	# (camera-relative f32) is consistent.
	#
	# We compute  local = world_f64 - cc_f32  in float64 (GDScript
	# native precision in Double-Precision builds), then snap the
	# *result* to float32 for the mesh buffer.  This preserves height
	# precision to ~60 µm (ULP at ±500 m local range) instead of the
	# ~0.12–0.25 m terracing caused by snapping the world position to
	# float32 before subtracting.
	# Skirt geometry hides any sub-mm boundary seams this introduces.
	var _cc_f32 := PackedFloat32Array([chunk_center.x, chunk_center.y, chunk_center.z])
	var cc_f32 := Vector3(_cc_f32[0], _cc_f32[1], _cc_f32[2])
	# Reusable buffer for snapping local-space offsets to float32.
	var _wp_f32 := PackedFloat32Array([0.0, 0.0, 0.0])

	# Pre-fetch recipe biome data for this chunk (replaces BiomeQuery).
	var _rbd := _get_recipe_biome_data(data, hp_nside, hp_ipix)
	var _pz_zones: Array = _rbd[0]   # populate_zones
	var _lf_arr: Array = _rbd[1]     # linear_features
	# _rbd[2] = radial features: nothing reads them since the volcanoes and
	# fumaroles became procedural kinds of their own.
	var _cr_arr: Array = _rbd[3]     # sub-pixel craters
	var _road_arr: Array = _rbd[4]   # road pieces, already clipped to this chunk
	# Lava flows (LavaSettings): their own pack kind, partitioned per pixel
	# like the roads and drawn with them (the road_groups below).
	var _lava_arr: Array = data.get_lava_for_chunk(hp_nside, hp_ipix) \
			if hp_mode and data.has_lava() else []

	# Cuttings of profiled lines (railways, graded roads) and the levelled pads
	# under buildings: the per-vertex rule of GradeBed.apply, armed only on the
	# finest grid (see GradeBed.carve_enabled) and only when such a line with a
	# profile — or a pad — reaches this chunk or one of its eight neighbours.
	# `_rw_band` remembers which vertices it moved, so the normal pass below
	# carves its gradient probes the same way (sharp walls) and nowhere else.
	var _rw_ctx: Dictionary = {}
	var _rw_band := PackedByteArray()
	# Final coarse heights in double, for the refinement patch (the f32
	# _chunk_heights below is for the skirt sizing only).
	var _rw_h := PackedFloat64Array()
	# On the coarser LODs the cutting is not carved (the grid cannot hold it),
	# but the terrain is still shaved down to the bed top around the line so
	# it never pierces the bed — `_rw_shave` (visual only, see GradeBed).
	var _rw_shave: Dictionary = {}
	if hp_mode and res > 0 and GradeBed.has_work(data):
		var _rw_pitch := HEALPix.pixel_side_length(hp_nside, data.radius) / float(res)
		_rw_ctx = GradeBed.make_ctx(data, hp_nside, hp_ipix, _rw_pitch)
		if not _rw_ctx.is_empty():
			_rw_band.resize((res + 1) * (res + 1))
			_rw_h.resize((res + 1) * (res + 1))
		else:
			_rw_shave = GradeBed.make_coarse_ctx(data, hp_nside, hp_ipix, _rw_pitch)
			if not _rw_shave.is_empty():
				_rw_band.resize((res + 1) * (res + 1))
	# Cave openings refine their cells like a pad (CaveRefine): the ground meets
	# an entrance built on the exact relief instead of passing metres under it
	# on a mountain slope. Same finest-grid gate, so never alongside the shave.
	if hp_mode and res > 0:
		var _cv_pitch := HEALPix.pixel_side_length(hp_nside, data.radius) / float(res)
		var _cv_zones := CaveRefine.zones(data, hp_nside, hp_ipix, _cv_pitch)
		if not _cv_zones.is_empty():
			if _rw_ctx.is_empty():
				_rw_ctx = {"m_per_deg": data.radius * PI / 180.0,
						"floor_margin": GradeBed.floor_margin_m(_cv_pitch)}
				_rw_band.resize((res + 1) * (res + 1))
				_rw_h.resize((res + 1) * (res + 1))
			_rw_ctx["caves"] = _cv_zones

	# Quick check: does this chunk potentially overlap any liquid/shallow zone?
	# Derived from recipe data — no GeoJSON needed.
	var has_liquid_overlap := false
	var has_shallow_water_overlap := false
	var has_river_overlap := false
	var _river_zones: Array[Dictionary] = []  # linear features matching river
	var has_linear_overlap := false
	var has_point_overlap := false
	var has_crater_overlap := not _cr_arr.is_empty()
	var has_lunar_ground_overlap := false
	var has_meadow_overlap := false
	var has_forest_ground_overlap := false
	var has_cliff_overlap := false
	var has_dry_river_bed_overlap := false
	var _dry_river_bed_zones: Array[Dictionary] = []  # linear features matching dry riverbed
	# Biomes whose BiomeDefinition carries a (non-liquid) terrain_material_override
	# — an outcrop's hex-tiled rock, say: their quads leave the base surface for
	# one surface per material. Index 0 = none; k = _surface_mats[k - 1].
	var has_surface_override_overlap := false
	var _surface_mats: Array = []
	var _surface_mat_index: Dictionary = {}   # material path → k
	# Biomes with a relief noise (BiomeDefinition.relief_*): k = _relief_bds[k - 1].
	var has_relief_overlap := false
	var _relief_bds: Array = []
	var _relief_index: Dictionary = {}        # the definition's instance id → k (Nova: one per variant)

	# Road overlay. The tile from the modifier pack holds this chunk's own
	# disjoint stretch, so the test is just "is it empty".
	var has_road_overlap := not _road_arr.is_empty() or not _lava_arr.is_empty()
	# Far LODs carry no road overlay at all (RoadTerrain.OVERLAY_MIN_RES);
	# the carve and the relief flattening below stay, they are the ground.
	# Nor do the far shells, whatever their resolution (up to FAR_RES_MAX since their quads were capped): a chunk this
	# coarse is cut finer long before its road node is near enough to be drawn (RoadTerrain.FAR_VISIBILITY_M), and
	# laying every line of a base face cost it seconds (about 5 of tarsis_3's hp_n1_p3's 48, 2026-12-17).
	var _road_overlay_wanted := res >= RoadTerrain.OVERLAY_MIN_RES and (not hp_mode
			or HEALPix.pixel_side_length(hp_nside, data.radius) / float(res) <= GradeSettings.COARSE_SHAVE_MAX_VTX_SPACING_M)

	# HEALPix lon/lat bounding box (reused for road overlay).
	var _cbb: Array[Vector2] = []
	if hp_mode:
		_cbb = _healpix_lonlat_bbox(hp_nside, hp_ipix)

	# Each zone's biome and Nova variant, read once for the vertex loop (it finds a vertex's zone by its index):
	# biome_of_zone and variant_id_for_zone build the zone's key from its attributes, 40 µs a vertex twice.
	var _pz_bds: Array = []
	var _pz_nova := PackedInt32Array()
	for _pz in _pz_zones:
		_pz_bds.append(data.biome_of_zone(_pz))
		_pz_nova.append(data.nova.variant_id_for_zone(_pz) if data.nova != null else 0)
	var _nova_bare: int = data.nova.variant_id_for_zone({}) if data.nova != null else 0

	# ── Recipe-based overlap detection ─────────────────────────────
	# Populate zones (polygon/point biomes).
	for _pz in _pz_zones:
		var _bt: String = _pz.get("biome_type", "")
		var _bd = data.biome_of_zone(_pz)
		if _bd == null:
			continue
		if _bd.is_liquid and data.has_ocean:
			has_liquid_overlap = true
		if _bd.get("has_shallow_water") and (data.nova == null or hp_nside >= SHALLOW_WATER_MIN_NSIDE):
			has_shallow_water_overlap = true
		if CaveTerrain.is_cave_biome(_bd) \
				or VolcanicGeothermalIceGeyserTerrain.matches_zone(_bd) \
				or VolcanicGeothermalMineralThermalSourceTerrain.matches_zone(_bd):
			has_point_overlap = true
		if SpatialLunarGroundTerrain.matches_zone(_bd):
			has_lunar_ground_overlap = true
		if MeadowSteppeMeadowTerrain.matches_zone(_bd) and (data.nova == null or not data.nova.own_meadow(_pz)):
			has_meadow_overlap = true
		if ForestTemperateForestTerrain.matches_zone(_bd) and (data.nova == null or not data.nova.own_forest(_pz)):
			has_forest_ground_overlap = true
		if RockyLandformCliffTerrain.matches_zone(_bd):
			has_cliff_overlap = true
		if SpatialCraterTerrain.is_crater_biome(_bd):
			has_crater_overlap = true
		# Nova paints every zone's ground itself, in the base surface (smooth transitions).
		if _bd.terrain_material_override and not _bd.is_liquid and data.nova == null:
			has_surface_override_overlap = true
			var _om_path: String = _bd.terrain_material_override.resource_path
			if not _surface_mat_index.has(_om_path):
				_surface_mats.append(_bd.terrain_material_override)
				_surface_mat_index[_om_path] = _surface_mats.size()
		if _bd.has_relief():
			has_relief_overlap = true
			if not _relief_index.has(_bd.get_instance_id()):
				_relief_bds.append(_bd)
				_relief_index[_bd.get_instance_id()] = _relief_bds.size()

	# Linear features (rivers, canyons, crevasses, lava rivers, etc.).
	for _lf in _lf_arr:
		var _lt: String = _lf.get("type", "")
		var _lcl: Array = _lf.get("centerline", [])
		if _lcl.size() < 2:
			continue
		if _lt == "maritime_river-river":
			has_river_overlap = true
			_river_zones.append(_lf)
		elif _lt == "aride_desert-dry_river_bed":
			has_linear_overlap = true
			has_dry_river_bed_overlap = true
			_dry_river_bed_zones.append(_lf)
		elif _lt == "rocky_landform-canyon" or _lt == "icy-ice_crevasse" \
				or _lt == "rocky_landform-pressure_canyon":
			has_linear_overlap = true

	# Pre-prepare river zones (linear features have same keys as prepare_zone expects).
	if has_river_overlap:
		for _rz in _river_zones:
			var _rcl: Array = _rz.get("centerline", [])
			if _rcl.size() >= 2:
				MaritimeRiverRiverTerrain.prepare_zone(_rz, data.radius)
	if has_dry_river_bed_overlap:
		for _drbz in _dry_river_bed_zones:
			var _drbcl: Array = _drbz.get("centerline", [])
			if _drbcl.size() >= 2:
				ArideDesertDryRiverBedTerrain.prepare_zone(_drbz, data.radius)

	# Per-vertex: liquid flag + original terrain height (before depression).
	var is_liquid_vertex: PackedByteArray = PackedByteArray()
	var original_height: PackedFloat32Array = PackedFloat32Array()
	if has_liquid_overlap:
		is_liquid_vertex.resize(vert_count)
		original_height.resize(vert_count)

	# Per-vertex: shallow water flag (swamp, bog, marsh).
	var is_shallow_water_vertex: PackedByteArray = PackedByteArray()
	if has_shallow_water_overlap:
		is_shallow_water_vertex.resize(vert_count)

	# Per-vertex: lunar_ground flag for lunar ground material overlay.
	var is_lunar_ground_vertex: PackedByteArray = PackedByteArray()
	if has_lunar_ground_overlap:
		is_lunar_ground_vertex.resize(vert_count)

	# Per-vertex: meadow flag for grass ground material overlay.
	var is_meadow_vertex: PackedByteArray = PackedByteArray()
	if has_meadow_overlap:
		is_meadow_vertex.resize(vert_count)

	# Per-vertex: forest_ground flag for leaf-litter material overlay.
	var is_forest_ground_vertex: PackedByteArray = PackedByteArray()
	if has_forest_ground_overlap:
		is_forest_ground_vertex.resize(vert_count)

	# Per-vertex: surface-override material index (0 = none).
	var surface_override_vertex: PackedInt32Array = PackedInt32Array()
	if has_surface_override_overlap:
		surface_override_vertex.resize(vert_count)

	# Per-vertex: Nova variant id (1 = ground outside zones), extended with every vertex copy below.
	var nova_vid := PackedInt32Array()
	if data.nova != null:
		nova_vid.resize(vert_count)
		nova_vid.fill(1)

	# Per-vertex: relief biome index (0 = none) and its road weight, so the
	# normal probes re-evaluate the same relief at their own directions.
	var relief_vertex: PackedInt32Array = PackedInt32Array()
	var relief_road_w: PackedFloat32Array = PackedFloat32Array()
	if has_relief_overlap:
		relief_vertex.resize(vert_count)
		relief_road_w.resize(vert_count)

	# Per-vertex: cliff flag for cliff face material overlay.
	var is_cliff_vertex: PackedByteArray = PackedByteArray()
	if has_cliff_overlap:
		is_cliff_vertex.resize(vert_count)

	# Per-vertex: dry_river_bed flag + flow-aligned UVs for pebble texture overlay.
	# The pebble material sits on the carved riverbed floor (post-depression).
	var is_dry_river_bed_vertex: PackedByteArray = PackedByteArray()
	var dry_river_bed_flow_uv: PackedVector2Array = PackedVector2Array()
	if has_dry_river_bed_overlap:
		is_dry_river_bed_vertex.resize(vert_count)
		dry_river_bed_flow_uv.resize(vert_count)

	# Per-vertex: river flag + original terrain height before V-depression.
	var is_river_vertex: PackedByteArray = PackedByteArray()
	var river_original_height: PackedFloat32Array = PackedFloat32Array()
	var river_cross_t: PackedFloat32Array = PackedFloat32Array()  # 0=center, 1=edge
	var river_along_t: PackedFloat32Array = PackedFloat32Array()  # 0=start, 1=end of river
	var river_zone_for_flow: Dictionary = {}
	if has_river_overlap:
		is_river_vertex.resize(vert_count)
		river_original_height.resize(vert_count)
		river_cross_t.resize(vert_count)
		river_along_t.resize(vert_count)

	# How far the terrain is pushed below the water surface (metres).
	const LIQUID_DEPTH := 10.0
	# How far above the original terrain the water surface sits.
	const WATER_OFFSET := 2.0

	# Ensure the detail texture array is built so the shader has it.
	data.get_detail_texture_array()

	# ── Corundum default biome ─────────────────────────────────────
	# When enabled, a vertex that no populate zone assigns a KNOWN biome is
	# coloured / detailed as aride_desert-corundum_plateau and carved with the
	# crack network; a vertex inside a biome's zone is that biome's, uncarved
	# (PlanetData.corundum_applies_to_zone — the collision applies the same).
	var _corundum_bd: BiomeDefinition = null
	# ── Rock impurity provenance ───────────────────────────────────
	# A vertex whose ground is a catalogue rock (the corundum default rock, or
	# a zone's rock_type) is shaded by RockImpurity from where its rock came
	# from: the mountain core and the carve depth below the sampled surface.
	# Both are measured in the vertex loop; the colour itself is baked in a
	# pass AFTER the normals, which the dust on the flats needs. Slot 0 = not
	# a rock vertex; else 1 + index into _imp_slugs.
	var _imp_slugs: Array[String] = []
	var _imp_slot := PackedByteArray()
	var _imp_core := PackedFloat32Array()
	var _imp_carve := PackedFloat32Array()
	# Distance outward from the nearest crack wall (INF = no crack network
	# here): the vein halo of RockImpurity.
	var _imp_wall := PackedFloat32Array()
	# The direction of every vertex AFTER the rim snap (crack_rim_snap): the
	# normal and impurity passes below must read this, not the grid.
	var _vdirs := PackedVector3Array()
	_vdirs.resize(vert_count)
	# Crack wall bookkeeping: carved by the network (the quad diagonal and the
	# hard wall edges follow it, see _quad_takes_other_diagonal), and slid onto
	# the rim or the foot by the snap (its normal is the ground's, not the wall's).
	var _carved := PackedByteArray()
	_carved.resize(vert_count)
	var _snapped := PackedByteArray()
	_snapped.resize(vert_count)
	_imp_slot.resize(vert_count)
	_imp_core.resize(vert_count)
	_imp_carve.resize(vert_count)
	_imp_wall.resize(vert_count)
	_imp_wall.fill(INF)
	# Mesh vertex spacing (m) for this chunk — the LOD gate of every feature
	# that must exist in the mesh and the collision alike (the crack carve is
	# skipped past half its width, the biome relief past half its wavelength).
	var _crack_vtx_spacing := 0.0
	if hp_mode and res > 0:
		_crack_vtx_spacing = HEALPix.pixel_side_length(hp_nside, 1.0) \
				* data.radius / float(res)
	# What keeps the ground whole (PlanetData.crack_factor): the POI spheres
	# this chunk can meet — depth 0 inside, a ramp over crack_poi_margin_m —
	# and the mountains of the frame, under which the network fades out.
	var _crack_pois: Array = []
	var _crack_masked := false
	if data.corundum_default_biome and hp_mode:
		_crack_pois = _frame.crack_pois
		# The pack's canyon lines keep it off their walls too (PlanetData.crack_factor).
		_crack_masked = not _crack_pois.is_empty() or data.mountains_active() or data.has_pack_canyons()
	if data.corundum_default_biome:
		_corundum_bd = data.get_biome_by_type(
				ArideDesertCorundumPlateauTerrain.BIOME_TYPE)
		if not _corundum_logged:
			_corundum_logged = true
			print("[PlanetChunk] corundum default biome ACTIVE on planet=%s  bd=%s  spacing=%.0f width=%.0f depth=%.0f" % [
				data.planet_name, str(_corundum_bd != null),
				data.crack_spacing_m, data.crack_width_m, data.crack_depth_m])

	# Roads flatten the relief: the chunk's pieces plus its neighbours'.
	var _relief_roads: Array = []
	var _relief_fade := PackedFloat32Array()  # what each vertex keeps of it near a frontier
	var _relief_mpd := data.radius * PI / 180.0
	if has_relief_overlap and hp_mode:
		_relief_roads = BiomeRelief.gather_roads(data, hp_nside, hp_ipix)
		_relief_fade = relief_fades(data, _relief_bds, grid_dirs, res, _crack_vtx_spacing, hp_nside, hp_ipix)

	# ── Recipe crater data ─────────────────────────────────────────
	# Craters from recipes are too small to resolve in the recipe heightmap
	# (sub-pixel at 128px / ~60km chunks).  Fetch cached recipe crater data
	# and apply displacement per-vertex instead.
	var recipe_craters: Array = []
	if not data.craters_baked:
		if hp_mode:
			var _crater_ipix := hp_ipix
			var _cur_nside := hp_nside
			while _cur_nside > data.export_nside:
				_crater_ipix = HEALPix.parent_pixel(_crater_ipix)
				_cur_nside /= 2
			while _cur_nside < data.export_nside:
				_crater_ipix = _crater_ipix * 4
				_cur_nside *= 2
			recipe_craters = data.get_chunk_craters(_crater_ipix)

	# ── Pre-query compact craters for this chunk ───────────────────
	# Recipe craters are already cached; no BiomeQuery needed.
	var _chunk_compact_craters: Array = []
	if has_crater_overlap and not data.craters_baked:
		_chunk_compact_craters = _cr_arr

	# Record per-vertex height so the edge skirt can be sized from the steepest
	# single cell (the actual LOD-seam mismatch), not the whole-chunk relief.
	# Whole-chunk relief × exaggeration produced kilometre-deep skirt walls →
	# massive overdraw. The seam between a chunk and a 2× coarser neighbour is
	# only ~a couple of cells of slope, so a small multiple of the max cell step
	# covers it cheaply.
	var _chunk_heights := PackedFloat32Array()
	_chunk_heights.resize((res + 1) * (res + 1))
	# Distance au bord de crack la plus proche, par sommet — INF quand aucune crack n'est
	# dessinée ici. Le Voronoï 3D qui la produit est la partie chère de crack_offset ; en la
	# gardant, le calcul des normales sait sans rien réévaluer que ses quatre points de
	# gradient sont hors crack, donc que leurs offsets sont nuls.
	var _crack_edge := PackedFloat32Array()
	_crack_edge.resize((res + 1) * (res + 1))

	# ── LOD-seam stitch ──────────────────────────────────────────────
	# Edges facing a one-level-coarser neighbour take the PARENT grid's heights
	# (see _stitch_edge_heights), so the two meshes share their border exactly
	# instead of leaving a gap for the skirt to hide.
	var _st_edge: Dictionary = {}   # vertex index → base height forced by the stitch
	var _st_blend: Dictionary = {}  # vertex index → Vector2(weight, parent-level height)
	if stitch != 0 and hp_mode and edge_stitch_applies(data, hp_nside):
		# The border reads the PARENT level: only with its tiles here. A
		# missing one would climb to the coarse floor levels and put the
		# border hundreds of metres off on a cliff — then an unstitched
		# border (a small seam under the skirt) is the lesser evil, and the
		# mesh is marked provisional so it is not cached under this mask.
		if TileResidency.tiles_available(data,
				TileResidency.stitch_parent_tile_set(data, hp_nside, hp_ipix)):
			_stitch_edge_heights(data, hp_nside, hp_ipix, res, grid_dirs, stitch,
					_frame, _st_edge, _st_blend, _crack_vtx_spacing)
		else:
			data.climb_mark()

	if _ph:
		var _now := Time.get_ticks_usec()
		prof["prepare"] = _now - _t_phase
		_t_phase = _now
	# --- vertices -----------------------------------------------------------
	# The whole loop in the frame's C# half (TileFrameNative.Verts.cs): the same values as the loop below,
	# which then only does the vertices left to it. Not under the profiling rig, which counts in the
	# GDScript path; not where a feature reaches every vertex (a river, a canyon, a crater).
	var _v_state := PackedByteArray()
	# Why this chunk's vertices go through the GDScript loop instead of the C# one ("" when they do not): to
	# the log, counted by TerrainProfiler.note_gdscript (a village's chunks, 15-20 s each, ran the GDScript
	# loop for their roads, and nothing said so, 2026-11-29).
	var _gd_reason := native_verts_refusal(_pf, hp_mode, _frame, has_river_overlap, has_dry_river_bed_overlap,
			has_linear_overlap, not recipe_craters.is_empty())
	if _gd_reason == "":
		var _rw_native: Dictionary = _rw_ctx if not _rw_ctx.is_empty() else _rw_shave
		var _v_slugs: Array[String] = []
		var _v_relief := {"index": _relief_index, "bds": _relief_bds, "roads": _relief_roads, "fade": _relief_fade}
		var _v_stitch := {"edge": _st_edge, "blend": _st_blend, "vert_count": vert_count}
		if _native_verts_setup(data, _frame, _pz_zones, _corundum_bd, _surface_mat_index, _v_relief,
				_crack_vtx_spacing, _v_stitch, _rw_native, _v_slugs):
			var _nv = _frame.native
			var _flat := PackedVector3Array()
			for _row: PackedVector3Array in grid_dirs:
				_flat.append_array(_row)
			_nv.VertsBegin(_flat, res, _export_ipix, _sample_nside, _crack_vtx_spacing,
					_crack_vtx_spacing * RIM_SNAP_PITCHES, ArideDesertCorundumPlateauTerrain.CRACK_FOOT_INSET_M,
					_crack_masked, cc_f32)
			_run_native_verts(data, _nv, _frame, res, _export_ipix, _sample_nside, _crack_vtx_spacing)
			var _v: Array = _nv.VertsResult()
			_v_state = _v[0]
			vertices = _v[1]
			_vdirs = _v[2]
			normals = _vdirs.duplicate()
			uvs = _v[3]
			uv2s = _v[4]
			colors = _v[5]
			_chunk_heights = _v[6]
			_crack_edge = _v[7]
			_imp_core = _v[8]
			_imp_carve = _v[9]
			_imp_wall = _v[10]
			_carved = _v[12]
			_snapped = _v[13]
			_imp_slot = _v[15]
			_imp_slugs = _v_slugs
			if has_relief_overlap:
				relief_vertex = _v[16]
				relief_road_w = _v[11]
			if has_surface_override_overlap:
				surface_override_vertex = _v[17]
			if data.nova != null:
				nova_vid = _v[20]
			if not _rw_native.is_empty():
				_rw_band = _v[14]
			if not _rw_ctx.is_empty():
				_rw_h = _v[18]
			prof["verts_served"] = _v_state.count(1)
			var _v_from_dir: PackedByteArray = _v[19]
			if _v_from_dir.has(1):
				for _i: int in vert_count:
					if _v_from_dir[_i] == 1:
						colors[_i] = data.sample_biome_at(_vdirs[_i])
		else:
			_gd_reason = "setup"  # _native_verts_setup refused (a zone or feature the C# does not know)
	if _gd_reason == "" and _v_state.count(1) < vert_count:
		_gd_reason = "partial"  # the C# left vertices to the GDScript loop
	if hp_mode and _gd_reason != "":
		prof["gd_reason"] = _gd_reason
	# The vertex loop's zones by cell (populate_zone_lookup), built at its first vertex.
	var _pz_lookup: Array = []
	for yi in res + 1:
		for xi in res + 1:
			var idx := yi * (res + 1) + xi
			if not _v_state.is_empty() and _v_state[idx] == 1:
				continue
			var dir: Vector3
			var height: float
			var _is_border := xi == 0 or xi == res or yi == 0 or yi == res
			var _vt: int = Time.get_ticks_usec() if _pf else 0  # v_* timers (profiling rig): where a vertex goes
			if hp_mode:
				dir = grid_dirs[yi][xi]

			if _pf: _vt = _lap(prof, "v_dir", _vt)
			# ── Single biome query per vertex (from populate zones) ──────
			# Reused for liquid detection, colour, AND detail texture. Done
			# on the GRID direction, before the rim snap below moves the
			# vertex by up to a pitch — nothing a zone outline resolves.
			var bd: BiomeDefinition = null
			var zone_color_hex: String = ""
			var first_zone: Dictionary = {}
			# The first zone holding the vertex (_query_zones_at_direction's first answer), the others untested.
			if _pz_lookup.is_empty():
				_pz_lookup = populate_zone_lookup(_pz_zones)
			var _first_zi := first_populate_zone_at(_pz_lookup, _pz_zones, dir)
			if _first_zi >= 0:
				first_zone = _pz_zones[_first_zi]
				bd = _pz_bds[_first_zi]
				zone_color_hex = first_zone.get("color_hex", "")
			if not nova_vid.is_empty():
				nova_vid[idx] = _pz_nova[_first_zi] if _first_zi >= 0 else _nova_bare
			# The corundum default yields to a zone that names a known biome —
			# and only to that (a first_zone with no biome is a rock_type /
			# colour-only zone, which sits ON the corundum, not instead of it).
			# Geometry hangs on this flag alone, never on _corundum_bd: the
			# collision shape carves by the same rule and has no colour to bake.
			var _cor_here: bool = data.corundum_applies_to_zone(first_zone)
			# The crack network carves a wider ground than the default paints:
			# every zone whose rock is corundum (PlanetData.cracks_apply_to_zone
			# — the collision shape applies the same).
			var _crack_here: bool = data.cracks_apply_to_zone(first_zone)

			if _pf: _vt = _lap(prof, "v_zones", _vt)
			# ── Rim snap ───────────────────────────────────────────
			# A vertex within RIM_SNAP_PITCHES of a crack wall is slid onto its
			# rim or its foot, so the wall is vertical and the rim a straight
			# edge, not a row of teeth (see crack_rim_snap). A border vertex too: the neighbour chunk at the
			# same LOD runs the same pure function on the same grid direction
			# and moves it the same way — except on an edge the LOD stitch
			# owns (_st_edge), whose heights come from the coarser neighbour's
			# grid and carry no crack anyway. The edge distance comes back
			# with it — the one Voronoi of this vertex, reused by the carve
			# below. The moved direction is what everything after this reads
			# (_vdirs), the grid stays. No wall where the crack is not carved
			# (see _snap_lands_on_wall): the vertex stays on the grid.
			var _crack_d := INF
			if hp_mode and _crack_here:
				var _snap := ArideDesertCorundumPlateauTerrain.crack_rim_snap(
					dir, data.radius, data.crack_spacing_m, data.crack_width_m,
					_crack_vtx_spacing,
					0.0 if _st_edge.has(idx) else _crack_vtx_spacing * RIM_SNAP_PITCHES, data.crack_noise())
				if not _snap_lands_on_wall(data, dir, _snap, _crack_masked, _crack_pois, _frame):
					_snap = Vector4(dir.x, dir.y, dir.z, INF)
				var _moved := Vector3(_snap.x, _snap.y, _snap.z)
				if _moved != dir:
					_snapped[idx] = 1
				dir = _moved
				_crack_d = _snap.w
			_vdirs[idx] = dir

			if _pf: _vt = _lap(prof, "v_rimsnap", _vt)
			if hp_mode:
				# Boundary vertices may be shared with a chunk that has a different
				# _export_ipix (at HEALPix face or export-tile seams).
				# sample_height_boundary picks the same canonical export tile for
				# any given direction, so both sides of the seam are consistent.
				if _st_edge.has(idx):
					height = _st_edge[idx]
				elif _is_border:
					height = data.sample_height_boundary(dir, _export_ipix,
							-1, Vector2i(-1, -1), null, _sample_nside, _frame, _crack_vtx_spacing, CrackCarve.NONE)
				else:
					height = data.sample_height_for_direction(dir, _export_ipix,
							-1, Vector2i(-1, -1), null, _sample_nside, _frame, _crack_vtx_spacing, CrackCarve.NONE)
					if _st_blend.has(idx):
						var _sb: Vector2 = _st_blend[idx]
						height = lerpf(height, _sb.y, _sb.x)

			# The surface as sampled (relief + mountains, before any carve):
			# what the carve depth of the impurity provenance is measured from.
			var _h_sampled := height

			if _pf: _vt = _lap(prof, "v_sample", _vt)
			# River depression — V-shaped cross-section with progressive width.
			# The recipe heightmap resolution (~122m/pixel at nside=64) is too
			# coarse to carve rivers that are typically 1–50m wide.  Carving is
			# therefore performed at runtime per-vertex.
			#
			# River zone lookup bypasses point-in-polygon (query_at_direction)
			# because the buffered polygon may be narrower than the vertex grid
			# spacing at coarse LODs — no grid vertex falls inside the polygon.
			# Instead, we compute get_cross_section_t directly from the cached
			# river zones found during the AABB pre-pass.
			if has_river_overlap:
				var lonlat := BiomeQuery._dir_to_lonlat(dir)
				var best_t: float = 1.0
				var best_along: float = 0.0
				var best_rzone: Dictionary = {}
				for _rz in _river_zones:
					var _rcl: PackedVector2Array = _rz.get("centerline", PackedVector2Array())
					if _rcl.size() < 2:
						continue
					var cs := BiomeQuery.get_cross_section_t(_rz, lonlat)
					var t: float = cs.t
					if t < best_t:
						best_t = t
						best_along = cs.along_t
						best_rzone = _rz
				if best_t < 1.0 and not best_rzone.is_empty():
					is_river_vertex[idx] = 1
					river_cross_t[idx] = best_t
					river_along_t[idx] = best_along
					# Progressive depth: interpolate width, then depth = width × 0.1.
					var ws: float = best_rzone.get("width_start_m", 0.0)
					var we: float = best_rzone.get("width_end_m", 0.0)
					var width_here: float
					if ws > 0.0 or we > 0.0:
						width_here = lerpf(ws, we, best_along)
					else:
						width_here = best_rzone.get("width", 10.0)
					var zdepth: float = width_here * MaritimeRiverRiverTerrain.DEPTH_RATIO
					if zdepth < 0.5:
						zdepth = 0.5
					# Store bank height, then carve the V-shaped depression
					# at runtime (recipe heightmap is too coarse for this).
					river_original_height[idx] = height
					height -= zdepth * (1.0 - best_t * best_t)
					if river_zone_for_flow.is_empty():
						river_zone_for_flow = best_rzone
				elif has_liquid_overlap and bd and bd.is_liquid:
					# Not inside a river — check for other liquid zones.
					is_liquid_vertex[idx] = 1
					original_height[idx] = height
					height -= LIQUID_DEPTH
			# Regular liquid depression (ocean, lake…) — only when no river overlap.
			elif has_liquid_overlap and bd and bd.is_liquid:
				is_liquid_vertex[idx] = 1
				original_height[idx] = height
				height -= LIQUID_DEPTH

			# Shallow water (swamp, bog) — no terrain depression.
			if has_shallow_water_overlap and bd and bd.has_shallow_water:
				is_shallow_water_vertex[idx] = 1

			# Lunar ground — flag for lunar ground material overlay surface.
			if has_lunar_ground_overlap and bd \
					and SpatialLunarGroundTerrain.matches_zone(bd):
				is_lunar_ground_vertex[idx] = 1

			# Surface override — the biome's own material replaces the base
			# shader on this vertex's quads (outcrop rock, tinted by COLOR).
			if has_surface_override_overlap and bd \
					and bd.terrain_material_override and not bd.is_liquid:
				surface_override_vertex[idx] = int(_surface_mat_index.get(
						bd.terrain_material_override.resource_path, 0))

			# Meadow — flag for grass ground material overlay surface.
			if has_meadow_overlap and bd \
					and MeadowSteppeMeadowTerrain.matches_zone(bd):
				is_meadow_vertex[idx] = 1

			# Forest ground — flag for leaf-litter material overlay surface.
			if has_forest_ground_overlap and bd \
					and ForestTemperateForestTerrain.matches_zone(bd):
				is_forest_ground_vertex[idx] = 1

			# Cliff — flag for cliff face material overlay surface.
			if has_cliff_overlap and bd \
					and RockyLandformCliffTerrain.matches_zone(bd):
				is_cliff_vertex[idx] = 1

			# Dry riverbed — flag for pebble texture overlay, with flow-aligned UVs.
			# The pebble surface follows the carved floor (post-depression vertices).
			if has_dry_river_bed_overlap:
				var _drb_lonlat := BiomeQuery._dir_to_lonlat(dir)
				var _drb_best_t: float = 1.0
				var _drb_best_zone: Dictionary = {}
				for _drbz in _dry_river_bed_zones:
					var _drb_cl: PackedVector2Array = _drbz.get("centerline", PackedVector2Array())
					if _drb_cl.size() < 2:
						continue
					var _drb_cs := BiomeQuery.get_cross_section_t(_drbz, _drb_lonlat)
					if _drb_cs.t < _drb_best_t:
						_drb_best_t = _drb_cs.t
						_drb_best_zone = _drbz
				if _drb_best_t < 1.0 and not _drb_best_zone.is_empty():
					is_dry_river_bed_vertex[idx] = 1
					var _drb_m_per_deg := data.radius * PI / 180.0
					var _drb_flow := BiomeQuery.get_flow_aligned_coords(
						_drb_best_zone, _drb_lonlat, _drb_m_per_deg)
					dry_river_bed_flow_uv[idx] = _drb_flow

			# No per-vertex road pass here: roads don't depress the terrain, and
			# the overlay is an independent strip extruded from the centerline
			# further down. The vegetation spawners run their own road query to
			# suppress grass and trees, so flagging grid vertices was a
			# query_at_direction() + get_cross_section_t() per vertex whose
			# result nothing ever read.

			# Linear depression — steep-walled U-profile (1 − t⁴).
			# Iterates recipe linear features directly for canyon/crevasse types.
			if has_linear_overlap:
				var _lin_lonlat := BiomeQuery._dir_to_lonlat(dir)
				for _lin_z in _lf_arr:
					var _lin_type: String = _lin_z.get("type", "")
					# The water river is handled by its own section; the old
					# biome lava river is gone (lava flows: LavaSettings).
					if _lin_type == "volcanic_geothermal-lava_river" \
							or _lin_type == "maritime_river-river":
						continue
					var _lin_cl: PackedVector2Array = _lin_z.get("centerline", PackedVector2Array())
					if _lin_cl.size() < 2:
						continue
					var _lin_depth_m: float = RockyLandformCanyonTerrain.DEFAULT_DEPTH_M
					match _lin_type:
						"rocky_landform-canyon":
							RockyLandformCanyonTerrain.prepare_zone(_lin_z, data.radius)
							_lin_depth_m = RockyLandformCanyonTerrain.DEFAULT_DEPTH_M
						"icy-ice_crevasse":
							IcyIceCrevasseTerrain.prepare_zone(_lin_z, data.radius)
							_lin_depth_m = IcyIceCrevasseTerrain.DEFAULT_DEPTH_M
						"aride_desert-dry_river_bed":
							ArideDesertDryRiverBedTerrain.prepare_zone(_lin_z, data.radius)
							_lin_depth_m = ArideDesertDryRiverBedTerrain.DEFAULT_DEPTH_M
						"rocky_landform-pressure_canyon":
							RockyLandformPressureCanyonTerrain.prepare_zone(_lin_z, data.radius)
							_lin_depth_m = RockyLandformPressureCanyonTerrain.DEFAULT_DEPTH_M
						_:
							RockyLandformCanyonTerrain.prepare_zone(_lin_z, data.radius)
					var _lin_cs := BiomeQuery.get_cross_section_t(_lin_z, _lin_lonlat)
					var _lin_t: float = _lin_cs.t
					if _lin_t < 1.0:
						var cdepth: float = _lin_z.get("depth_override", 0.0)
						if cdepth <= 0.0:
							cdepth = _lin_depth_m
						var t2 := _lin_t * _lin_t
						height -= cdepth * (1.0 - t2 * t2)
						break

			# Point depression — radial funnel around polygon centroid.
			# Cave uses vertex-collapse hole; others use smooth bowl.
			if has_point_overlap and bd:
				var _pt_radius: float = 0.0
				var _pt_depth: float = 0.0
				var _pt_hole_radius: float = 0.0
				var _pt_has_hole := false
				if CaveTerrain.is_cave_biome(bd):
					_pt_radius = CaveTerrain.ENTRANCE_RADIUS_M
					_pt_depth = CaveTerrain.ENTRANCE_DEPTH_M
					_pt_hole_radius = CaveTerrain.HOLE_RADIUS_M
					_pt_has_hole = true
				elif VolcanicGeothermalIceGeyserTerrain.matches_zone(bd):
					_pt_radius = VolcanicGeothermalIceGeyserTerrain.DEPRESSION_RADIUS_M
					_pt_depth = VolcanicGeothermalIceGeyserTerrain.DEPRESSION_DEPTH_M
				elif VolcanicGeothermalMineralThermalSourceTerrain.matches_zone(bd):
					_pt_radius = VolcanicGeothermalMineralThermalSourceTerrain.DEPRESSION_RADIUS_M
					_pt_depth = VolcanicGeothermalMineralThermalSourceTerrain.DEPRESSION_DEPTH_M
				if _pt_radius > 0.0:
					# Determine centroid from populate zone structure.
					var centroid := Vector2.ZERO
					var _pz_cov: String = first_zone.get("coverage", "")
					var _has_centroid := false
					if _pz_cov == "point":
						centroid = Vector2(first_zone.get("lon", 0.0), first_zone.get("lat", 0.0))
						_has_centroid = true
					else:
						var _pz_verts: Array = first_zone.get("vertices", [])
						if _pz_verts.size() >= 3:
							for _pv in _pz_verts:
								centroid += Vector2(_pv[0], _pv[1])
							centroid /= float(_pz_verts.size())
							_has_centroid = true
					if _has_centroid:
						var lonlat := BiomeQuery._dir_to_lonlat(dir)
						var m_per_deg := data.radius * PI / 180.0
						var dist_m := (lonlat - centroid).length() * m_per_deg
						if dist_m < _pt_radius:
							if _pt_has_hole and dist_m < _pt_hole_radius:
								# Cave-style vertex collapse — creates a real hole.
								var hole_centre_dir := CaveTerrain.lonlat_to_dir(centroid)
								var hole_pos := hole_centre_dir * (data.radius + height - _pt_depth)
								vertices[idx] = _world_to_local(hole_pos, cc_f32, _wp_f32)
								normals[idx]  = dir
								uvs[idx]      = PlanetData.direction_to_uv(dir)
								continue
							else:
								# Smooth taper depression.
								var _t_outer: float
								if _pt_has_hole:
									_t_outer = (dist_m - _pt_hole_radius) / (_pt_radius - _pt_hole_radius)
								else:
									_t_outer = dist_m / _pt_radius
								height -= _pt_depth * (1.0 - _t_outer * _t_outer)

			# ── Recipe crater displacement ─────────────────────────
			# Sub-pixel craters from recipe JSON, applied per-vertex
			# because the recipe heightmap is too coarse to resolve them.
			if not recipe_craters.is_empty():
				height += SpatialCraterTerrain.apply_craters(
					dir, recipe_craters, data.radius)

			# ── Cliff displacement ─────────────────────────────────
			# Vertices inside the cliff polygon are pushed down to form
			# a steep drop at the polygon boundary.
			if has_cliff_overlap and bd and RockyLandformCliffTerrain.matches_zone(bd):
				var _cl_poly := _zone_outline(first_zone)
				if _cl_poly.size() >= 3:
					var _cl_lonlat := BiomeQuery._dir_to_lonlat(dir)
					var _cl_m_per_deg := data.radius * PI / 180.0
					var _cl_dist_deg := BiomeQuery._dist_to_polygon_edge(_cl_lonlat, _cl_poly)
					var _cl_dist_m := _cl_dist_deg * _cl_m_per_deg
					var _cl_drop: float = first_zone.get("depth", 0.0)
					if _cl_drop <= 0.0:
						_cl_drop = RockyLandformCliffTerrain.DROP_M
					height -= RockyLandformCliffTerrain.height_offset(_cl_dist_m, _cl_drop)

			if _pf: _vt = _lap(prof, "v_features", _vt)
			# ── Biome relief ───────────────────────────────────────
			# Pure function of dir + the biome's constants, flattened near
			# roads; the collision builder applies the very same call.
			# Gated on what the grid can show first (BiomeRelief.visible_at): past half the wavelength
			# the offset is 0 and the road weight it would scale is a walk over every road for nothing.
			if has_relief_overlap and BiomeRelief.visible_at(bd, _crack_vtx_spacing):
				var _rl_w := BiomeRelief.road_weight(HEALPix.vec2lonlat(dir),
						_relief_roads, _relief_mpd, _crack_vtx_spacing) * data.relief_left(dir)
				if not _relief_fade.is_empty():
					_rl_w *= _relief_fade[idx]
				if _rl_w > 0.0:
					height += _rl_w * BiomeRelief.offset(dir, data.radius, bd, _crack_vtx_spacing)
					relief_vertex[idx] = int(_relief_index.get(bd.get_instance_id(), 0))
					relief_road_w[idx] = _rl_w

			if _pf: _vt = _lap(prof, "v_relief", _vt)
			# ── Corundum crack network ─────────────────────────────
			# Pure function of dir + PlanetData params → identical on the
			# server collision path (see generate_collision_shape), which
			# gates it on the very same zone rule (corundum_applies_to_zone):
			# a crack stops at the edge of another biome's zone, in both.
			# Offset (≤ 0) is reused below to stain the crack interiors; the
			# INF edge distance of an uncarved vertex also tells the normal
			# pass below that its probes have nothing to carve.
			var _crack_off := 0.0
			if _crack_here:
				# A POI or a massif keeps its ground whole: depth factor 0
				# there (the edge distance goes INF too, so the normal probes
				# and the veins see no crack), a ramp over the margin.
				var _crack_w := 1.0
				if _crack_masked:
					_crack_w = data.crack_factor(dir, _crack_pois, _frame)
				if _crack_w > 0.0:
					if not hp_mode:
						_crack_d = ArideDesertCorundumPlateauTerrain.crack_edge_distance_m(
							dir, data.radius, data.crack_spacing_m,
							data.crack_width_m, _crack_vtx_spacing, data.crack_noise())
					_crack_off = ArideDesertCorundumPlateauTerrain.crack_offset_from_edge(
						_crack_d, data.crack_width_m, data.crack_depth_m) * _crack_w
					height += _crack_off
				else:
					_crack_d = INF
			_crack_edge[idx] = _crack_d
			if _crack_off < 0.0:
				_carved[idx] = 1

			if _pf: _vt = _lap(prof, "v_crack", _vt)
			# ── Profiled-line cutting, then building pad ───────────
			# Same rule, same pieces, same profile, same pads as the
			# collision builder.
			if not _rw_ctx.is_empty():
				var _rw_carved := GradeBed.apply(height, HEALPix.vec2lonlat(dir), _rw_ctx)
				if _rw_carved != height:
					height = _rw_carved
					_rw_band[idx] = 1
				_rw_h[idx] = height
			elif not _rw_shave.is_empty():
				var _rw_shaved := GradeBed.apply(height, HEALPix.vec2lonlat(dir), _rw_shave)
				if _rw_shaved != height:
					height = _rw_shaved
					_rw_band[idx] = 1

			if _pf: _vt = _lap(prof, "v_grade_pad", _vt)
			_chunk_heights[idx] = height
			vertices[idx] = _world_to_local(dir * (data.radius + height), cc_f32, _wp_f32)
			normals[idx]  = dir  # placeholder — overwritten below
			uvs[idx]      = PlanetData.direction_to_uv(dir)

			# ── Biome colour ────────────────────────────────────────
			# Use the single biome query result directly.  The GPU's
			# hardware vertex-colour interpolation across triangles smooths
			# boundaries at ~6 m spacing, making expensive multi-sample
			# jittering unnecessary.
			var base_col := Color(0.45, 0.35, 0.25)  # fallback
			# The rock this vertex is made of, when it is a catalogue rock:
			# the planet's default rock on the corundum default, the zone's
			# rock_type else. Its shade is baked after the normals (see
			# _imp_slot); here only the provenance and the fallback colour.
			var _imp_rock := ""
			if _cor_here and _corundum_bd:
				_imp_rock = data.corundum_default_rock
				base_col = _corundum_bd.color
			elif first_zone.has("rock_type") \
					and RockCatalogue.has(str(first_zone["rock_type"])):
				_imp_rock = str(first_zone["rock_type"])
				base_col = bd.color if bd \
						else (Color(zone_color_hex) if not zone_color_hex.is_empty() else base_col)
			if not _imp_rock.is_empty():
				var _imp_i := _imp_slugs.find(_imp_rock)
				if _imp_i < 0:
					_imp_i = _imp_slugs.size()
					_imp_slugs.append(_imp_rock)
				_imp_slot[idx] = _imp_i + 1
				# 0 until PlanetData.warm_mountains has run (main thread, before
				# the first chunk) — never resolved from a worker here.
				_imp_core[idx] = data.mountain_core(dir, _frame)
				_imp_carve[idx] = maxf(_h_sampled - height, 0.0)
				# Veins follow the planet's fracture network: the carved cracks
				# of every corundum ground, and the SAME network, uncarved
				# (hairline fractures the fluids used), under a zone of another
				# rock — a pure function of dir, so the collision path, which
				# has no colour, needs nothing. INF where the planet has no
				# network or the pitch cannot carry it (LOD fade).
				var _imp_d := _crack_d
				if is_inf(_imp_d) and not _crack_here and data.corundum_default_biome:
					_imp_d = ArideDesertCorundumPlateauTerrain.crack_edge_distance_m(
						dir, data.radius, data.crack_spacing_m,
						data.crack_width_m, _crack_vtx_spacing, data.crack_noise())
				if not is_inf(_imp_d):
					_imp_wall[idx] = _imp_d - data.crack_width_m * 0.5
			elif bd:
				base_col = bd.color
			elif not zone_color_hex.is_empty():
				base_col = Color(zone_color_hex)
			else:
				base_col = data.sample_biome_at(dir)
			colors[idx] = base_col

			# Detail texture info → UV2.
			var _detail_bd: BiomeDefinition = _corundum_bd if (_cor_here and _corundum_bd) else bd
			var detail_layer := data.get_detail_layer(_detail_bd)
			var detail_scale := data.get_detail_scale_for_layer(detail_layer)
			uv2s[idx] = Vector2(float(detail_layer), detail_scale)
			if _pf: _vt = _lap(prof, "v_colour", _vt)

	if _ph:
		var _now := Time.get_ticks_usec()
		prof["verts"] = _now - _t_phase
		_t_phase = _now
	# --- indices (two triangles per quad) -----------------------------------
	# A pack canyon's cells (GradeRefine.pack_samples / pack_flips): the diagonal along the break of slope, as the
	# collision builder cuts them; the refinement reads the same samples.
	var _pk_samples := PackedFloat64Array()
	if hp_mode and res > 0 and _frame != null:
		_pk_samples = GradeRefine.pack_samples(data, hp_nside, hp_ipix, res, grid_dirs,
				{"frame": _frame, "ipix": _export_ipix, "nside": _sample_nside, "spacing": _crack_vtx_spacing})
	var _pk_flips := GradeRefine.pack_flips(res, _pk_samples)
	indices.resize(res * res * 6)
	var ii := 0
	for yi in res:
		for xi in res:
			var i := yi * (res + 1) + xi
			if _quad_flips(_carved, i, res, _pk_flips, yi * res + xi):
				indices[ii]     = i + 1
				indices[ii + 1] = i
				indices[ii + 2] = i + res + 2
				indices[ii + 3] = i + res + 2
				indices[ii + 4] = i
				indices[ii + 5] = i + res + 1
			else:
				indices[ii]     = i
				indices[ii + 1] = i + res + 1
				indices[ii + 2] = i + 1
				indices[ii + 3] = i + 1
				indices[ii + 4] = i + res + 1
				indices[ii + 5] = i + res + 2
			ii += 6

	# --- triangle winding correction ----------------------------------------
	# HEALPix base faces (and cube-sphere faces) have inconsistent (xi, yi)
	# grid orientations relative to the outward sphere normal.  For some
	# faces the iteration produces CCW triangles when viewed from outside
	# (correct for CULL_BACK), for others CW (treated as back-faces and
	# culled — the chunk renders invisible while skirts remain visible).
	# Detect the actual winding using the first triangle's geometric normal
	# vs an outward reference direction; if reversed, swap the second and
	# third index of every triangle.
	# The first triangle that is not a crack wall: a vertical wall's normal is
	# square to the reference, and its sign would decide the whole chunk.
	if indices.size() >= 3 and vertices.size() > indices[2]:
		var outward_ref: Vector3
		if hp_mode:
			outward_ref = grid_dirs[0][0]
		var tri_n := Vector3.ZERO
		for _t0 in range(0, mini(indices.size(), res * res * 6), 3):
			var v0: Vector3 = vertices[indices[_t0]]
			tri_n = (vertices[indices[_t0 + 1]] - v0).cross(vertices[indices[_t0 + 2]] - v0)
			if absf(tri_n.normalized().dot(outward_ref)) > 0.5:
				break
		if tri_n.dot(outward_ref) < 0.0:
			var swapped := PackedInt32Array()
			swapped.resize(indices.size())
			var jj := 0
			while jj < indices.size():
				swapped[jj]     = indices[jj]
				swapped[jj + 1] = indices[jj + 2]
				swapped[jj + 2] = indices[jj + 1]
				jj += 3
			indices = swapped

	if _ph:
		var _now := Time.get_ticks_usec()
		prof["index"] = _now - _t_phase
		_t_phase = _now
	# --- smooth normals from analytical heightmap gradient -------------------
	# Previously we used _recalculate_normals (face-accumulated) for interior
	# vertices and analytical gradient only for boundary vertices.  The two
	# methods produced slightly different normals, causing a visible dark band
	# at the edge-to-interior transition.
	# Fix: compute analytical normals for ALL vertices.  The heightmap gradient
	# is the "true" normal and is consistent across chunk boundaries, so every
	# vertex uses the same method — no transition artifact.
	if hp_mode:
		var _eps_frac := 0.25 / float(res)
		# Invariants de boucle : pixel_side_length ne dépend que de hp_nside, et l'était
		# recalculé à chaque sommet.
		var _eps_rad := HEALPix.pixel_side_length(hp_nside, 1.0) * _eps_frac
		# Wider probes (data.normal_probe_m) where no crack is near: they light the ground of the 198 m height
		# grid smoothly instead of facet by facet. Near a crack they would reach over the rim and bend the
		# plateau's edge down like a slope (test_crack_walls), so a vertex within a crack's half width plus
		# three probe lengths keeps the narrow ones.
		var _eps_wide := maxf(_eps_rad, data.normal_probe_m / data.radius)
		var _wide_from_m: float = data.crack_width_m * 0.5 + 3.0 * data.normal_probe_m
		# Un sommet dont le bord de crack le plus proche est au-delà de cette distance a
		# ses quatre points de gradient hors crack : ils ne sont qu'à _eps_rad de lui, et la
		# distance au bord varie d'au plus ~1,8 m par mètre (Voronoï 1-lipschitzien, plus
		# la pente du bruit de CrackNoise). Leurs offsets valent donc zéro, et les quatre
		# Voronoï sont inutiles. Marge de 3× sur le décalage : elle couvre cette pente et
		# ne coûte presque rien en taux de saut.
		var _crack_skip_m: float = data.crack_width_m * 0.5 + 3.0 * _eps_rad * data.radius
		# Sous-découpage de la phase "normals", qui pèse 74 % de la génération d'un chunk
		# (mesuré à froid : 623 ms/chunk). Trois postes candidats, et le correctif n'est pas
		# le même selon lequel domine :
		#   _t_sm : les 4 échantillons de hauteur par sommet, crack comprise (CrackCarve.CARVE :
		#           un Voronoï 3D chacune, deux passes 3×3×3, ~160 sin())
		#   _t_ck : le relief de biome et la tranchée des lignes profilées sur les 4 sondes
		#   le reste : repère tangent, normalisations, produit vectoriel
		var _t_sm := 0
		var _t_ck := 0
		var _t_sub := 0
		# The whole pass in ONE call to the frame's C# half (TileFrameNative.Normals): the same values as
		# the loop below, which then only does the vertices it could not answer. Not under the profiling
		# rig, which counts in the GDScript path.
		# The shore cliffs' lip (Dying Cliffs) bends the plateau's edge down like a crack's rim: the vertices near it keep
		# the narrow probes too (the crack's rule, which reads _crack_edge).
		if data.has_shores() and data.corundum_default_biome:
			var _sh_reach := 3.0 * data.normal_probe_m
			for _si in mini(_vdirs.size(), _crack_edge.size()):
				if _crack_edge[_si] >= _wide_from_m and data._shore_native.NearEdge(_vdirs[_si], _sh_reach):
					_crack_edge[_si] = 0.5 * _wide_from_m
		var _n_served := PackedByteArray()
		if use_native_normals and not _pf and _frame != null and _frame.native_ok:
			if has_relief_overlap:
				var _rl_min := PackedFloat64Array()
				var _rl_max := PackedFloat64Array()
				var _rl_wl := PackedFloat64Array()
				for _rl_bd: BiomeDefinition in _relief_bds:
					_rl_min.append(_rl_bd.relief_min_m)
					_rl_max.append(_rl_bd.relief_max_m)
					_rl_wl.append(_rl_bd.relief_wavelength_m)
				_frame.native.SetNormalRelief(relief_vertex, relief_road_w, _rl_min, _rl_max, _rl_wl)
			var _rw_native_ctx: Dictionary = _rw_ctx if not _rw_ctx.is_empty() else _rw_shave
			if not _rw_native_ctx.is_empty():
				var _rw_args: Array = GradeBed.native_args(_rw_native_ctx)
				_frame.native.SetNormalGrade(_rw_band, _rw_args[0], float(_rw_native_ctx["m_per_deg"]), _rw_args[1],
						_rw_args[2], _rw_args[3])
			normals = _frame.native.Normals(_vdirs, _crack_edge, _snapped, res, _export_ipix, _sample_nside,
					_crack_vtx_spacing, _eps_rad, _crack_skip_m, data.corundum_default_biome, _eps_wide, _wide_from_m)
			_n_served = _frame.native.NormalsServed()
		for yi in res + 1:
			for xi in res + 1:
				var idx := yi * (res + 1) + xi
				if not _n_served.is_empty() and _n_served[idx] == 1:
					continue
				var dir_c: Vector3 = _vdirs[idx]
				# Build tangent frame on sphere at this vertex.
				var up := dir_c
				var arbitrary := Vector3.UP if absf(up.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
				var tan_u := up.cross(arbitrary).normalized()
				var tan_v := up.cross(tan_u).normalized()
				var _eps := _eps_rad if data.corundum_default_biome and _crack_edge[idx] < _wide_from_m else _eps_wide
				var dir_l := (dir_c - tan_u * _eps).normalized()
				var dir_r := (dir_c + tan_u * _eps).normalized()
				var dir_b := (dir_c - tan_v * _eps).normalized()
				var dir_t := (dir_c + tan_v * _eps).normalized()
				# Edge vertices: use sample_height_boundary so both sides of
				# a chunk seam resolve to the same canonical export tile →
				# identical normals.  Interior vertices can use the fast path.
				var h_l: float
				var h_r: float
				var h_b: float
				var h_t: float
				if _pf:
					_t_sub = Time.get_ticks_usec()
				var _rim := xi == 0 or xi == res or yi == 0 or yi == res
				# Carve the crack network into the gradient samples too, so the
				# near-vertical crack walls get correct (sharp) shading normals.
				# Sauté quand le sommet est assez loin d'un bord pour que les quatre
				# offsets soient nuls par construction : le résultat est identique, sans
				# les quatre Voronoï. Mesuré à 39 % du temps des normales, soit 29 % de la
				# génération d'un chunk sur tarsis_3.
				# The sampler carves them (CrackCarve.CARVE: the vertex's zone rule, per probe
				# its POI and mountain factor — a ramp is a slope the shading must see).
				# A vertex snapped onto the rim or the foot takes the normal of the ground
				# it stands on (the wall gets its own, _split_crack_walls): its probes see
				# no crack, or the wall would tilt the plateau's edge by ~85°.
				var _probe_mode := CrackCarve.CARVE \
						if data.corundum_default_biome and _crack_edge[idx] < _crack_skip_m \
								and _snapped[idx] == 0 \
						else CrackCarve.NONE
				# The four probes in ONE call to the frame's C# half (TileFrameNative.Sample4) —
				# the same values the four calls below would return, each through its own
				# GDScript wrapper and C# call. A probe it cannot serve (NaN) sends all four the
				# usual way.
				var _probed := false
				if not _pf and _frame != null and _frame.native_ok:
					var _h4: Vector4 = _frame.native.Sample4(dir_l, dir_r, dir_b, dir_t, _export_ipix,
							_sample_nside, _crack_vtx_spacing, _rim, _probe_mode)
					if not (is_nan(_h4.x) or is_nan(_h4.y) or is_nan(_h4.z) or is_nan(_h4.w)):
						h_l = _h4.x
						h_r = _h4.y
						h_b = _h4.z
						h_t = _h4.w
						_probed = true
				if _probed:
					pass
				elif _rim:
					h_l = data.sample_height_boundary(dir_l, _export_ipix, -1, Vector2i(-1, -1), null, _sample_nside,
							_frame, _crack_vtx_spacing, _probe_mode)
					h_r = data.sample_height_boundary(dir_r, _export_ipix, -1, Vector2i(-1, -1), null, _sample_nside,
							_frame, _crack_vtx_spacing, _probe_mode)
					h_b = data.sample_height_boundary(dir_b, _export_ipix, -1, Vector2i(-1, -1), null, _sample_nside,
							_frame, _crack_vtx_spacing, _probe_mode)
					h_t = data.sample_height_boundary(dir_t, _export_ipix, -1, Vector2i(-1, -1), null, _sample_nside,
							_frame, _crack_vtx_spacing, _probe_mode)
				else:
					h_l = data.sample_height_for_direction(dir_l, _export_ipix, -1, Vector2i(-1, -1), null, _sample_nside,
							_frame, _crack_vtx_spacing, _probe_mode)
					h_r = data.sample_height_for_direction(dir_r, _export_ipix, -1, Vector2i(-1, -1), null, _sample_nside,
							_frame, _crack_vtx_spacing, _probe_mode)
					h_b = data.sample_height_for_direction(dir_b, _export_ipix, -1, Vector2i(-1, -1), null, _sample_nside,
							_frame, _crack_vtx_spacing, _probe_mode)
					h_t = data.sample_height_for_direction(dir_t, _export_ipix, -1, Vector2i(-1, -1), null, _sample_nside,
							_frame, _crack_vtx_spacing, _probe_mode)
				if _pf:
					var _now := Time.get_ticks_usec()
					_t_sm += _now - _t_sub
					_t_sub = _now
				# Biome relief on the probes: the vertex's own road weight is
				# reused (a quarter-cell away it is the same to the eye), the
				# noise is evaluated at each probe's exact direction.
				if has_relief_overlap and relief_vertex[idx] > 0:
					var _rl_bd: BiomeDefinition = _relief_bds[relief_vertex[idx] - 1]
					var _rl_wv: float = relief_road_w[idx]
					h_l += _rl_wv * BiomeRelief.offset(dir_l, data.radius, _rl_bd, _crack_vtx_spacing)
					h_r += _rl_wv * BiomeRelief.offset(dir_r, data.radius, _rl_bd, _crack_vtx_spacing)
					h_b += _rl_wv * BiomeRelief.offset(dir_b, data.radius, _rl_bd, _crack_vtx_spacing)
					h_t += _rl_wv * BiomeRelief.offset(dir_t, data.radius, _rl_bd, _crack_vtx_spacing)
				var _rw_probe_ctx: Dictionary = _rw_ctx if not _rw_ctx.is_empty() else _rw_shave
				if not _rw_probe_ctx.is_empty() and _rw_band[idx] == 1:
					h_l = GradeBed.apply(h_l, HEALPix.vec2lonlat(dir_l), _rw_probe_ctx)
					h_r = GradeBed.apply(h_r, HEALPix.vec2lonlat(dir_r), _rw_probe_ctx)
					h_b = GradeBed.apply(h_b, HEALPix.vec2lonlat(dir_b), _rw_probe_ctx)
					h_t = GradeBed.apply(h_t, HEALPix.vec2lonlat(dir_t), _rw_probe_ctx)
				if _pf:
					_t_ck += Time.get_ticks_usec() - _t_sub
				var world_l := dir_l * (data.radius + h_l)
				var world_r := dir_r * (data.radius + h_r)
				var world_b := dir_b * (data.radius + h_b)
				var world_t := dir_t * (data.radius + h_t)
				var tangent_u := world_r - world_l
				var tangent_v := world_t - world_b
				var n := tangent_u.cross(tangent_v)
				# HEALPix face winding varies between base pixels — flip if the
				# computed normal points inward (away from the surface).
				if n.dot(dir_c) < 0.0:
					n = -n
				if n.length_squared() > 0.0:
					normals[idx] = n.normalized()
				else:
					normals[idx] = dir_c
		if _pf:
			prof["normals_sample"] = _t_sm
			prof["normals_crack"] = _t_ck

	if _ph:
		var _now := Time.get_ticks_usec()
		prof["normals"] = _now - _t_phase
		_t_phase = _now
	# --- rock impurity shading ----------------------------------------------
	# The rock vertices' colours, now that the normals give the slope: the
	# rock's light → dark tint by its impurity concentration at the vertex
	# (mountain core + carve depth + strata), paled by dust on the flats of a
	# massif. Pure per vertex, so the cache bakes it and every client agrees.
	if not _imp_slugs.is_empty():
		var _tinted := RockImpurity.tint_chunk(_imp_slugs, _imp_slot, _vdirs, normals, data.radius, _chunk_heights,
				_imp_core, _imp_carve, colors, _imp_wall)
		if not _tinted.is_empty():
			colors = _tinted
		else:
			for yi in res + 1:
				for xi in res + 1:
					var idx := yi * (res + 1) + xi
					var slot := _imp_slot[idx]
					if slot == 0:
						continue
					var vdir: Vector3 = _vdirs[idx]
					var slope := 1.0 - normals[idx].dot(vdir)
					colors[idx] = RockImpurity.tint(_imp_slugs[slot - 1], vdir, data.radius,
							_chunk_heights[idx], _imp_core[idx], _imp_carve[idx], slope, colors[idx],
							_imp_wall[idx])
	# --- fumarole deposits ----------------------------------------------------
	# The gas deposits of a fumarole field over whatever rock is there (the
	# field is not a biome: the rock keeps its own colour underneath).
	if hp_mode and data.has_fumaroles():
		var _fm_fields := data.fumaroles_for_chunk(hp_nside, hp_ipix)
		if not _fm_fields.is_empty():
			for idx in (res + 1) * (res + 1):
				colors[idx] = FumaroleField.tint(_vdirs[idx], colors[idx], _fm_fields, data.radius)
	if _ph:
		var _now := Time.get_ticks_usec()
		prof["impurity"] = _now - _t_phase
		_t_phase = _now
	# --- skirt geometry to hide chunk boundary seams -------------------------
	# Duplicate every edge vertex, nudge outward from the chunk interior
	# (so the skirt overlaps slightly with the neighbour's terrain), then
	# drop toward the planet centre.  The outward nudge ensures micro-gaps
	# between adjacent chunks are always covered by overlapping skirts.
	# Skirt depth = a small multiple of the steepest single-cell height step, which
	# is what actually has to be bridged where this chunk meets a coarser-LOD
	# neighbour. Sizing from whole-chunk relief (× exaggeration) produced
	# kilometre-deep walls and crushing overdraw; the seam mismatch is only a
	# couple of cells of slope, so max_step × 6 (+ margin) covers it cheaply.
	# Build switch (Globals.ENABLED_DEV_TOOLS): OFF bakes the bare grid, seams exposed.
	# The chunks too coarse to carve the crack network (pitch in [width/2, 8 widths): resolutions change with the
	# LOD, so a carving neighbour can be several pitches finer) border chunks that carve it up to the shared edge:
	# there the crack's floor meets the edge crack_depth under this chunk's ground, and with skirts off the gap
	# showed the sky through it (white triangles at the crack ends seen from the air). Those chunks hang a skirt a
	# crack deep, skirts on or off.
	var _crack_ring := _corundum_bd != null and data.crack_width_m > 0.0 \
			and _crack_vtx_spacing >= data.crack_width_m * ArideDesertCorundumPlateauTerrain.CARVE_PITCH \
			and _crack_vtx_spacing < data.crack_width_m * 8.0
	var _skirt_of := {}  # border vertex -> the skirt vertex under it
	if GlobalsDefs.is_dev_tool_enabled(&"build_chunk_skirts") or _crack_ring:
		var _max_step := 0.0
		var _stride := res + 1
		for _yi in res + 1:
			for _xi in res + 1:
				var _i := _yi * _stride + _xi
				var _hc := _chunk_heights[_i]
				if _xi > 0:
					_max_step = maxf(_max_step, absf(_hc - _chunk_heights[_i - 1]))
				if _yi > 0:
					_max_step = maxf(_max_step, absf(_hc - _chunk_heights[_i - _stride]))
		var skirt_drop := maxf(_max_step * 6.0 + 25.0, 40.0)  # metres below surface
		# Corundum cracks create ~crack_depth single-cell steps, which would inflate
		# skirt_drop into kilometre-tall walls (overdraw + dark vertical faces at LOD
		# seams).  A LOD-seam mismatch never exceeds the crack depth, so cap it there.
		if _corundum_bd:
			skirt_drop = minf(skirt_drop, data.crack_depth_m * 1.5 + 40.0)
		if _crack_ring:
			skirt_drop = maxf(skirt_drop, data.crack_depth_m + 40.0)
		var skirt_nudge := 0.1  # metres along surface, outward from chunk interior
		var edge_indices_list: Array[int] = []
		# Bottom edge (yi == 0, all xi)
		for xi in res + 1:
			edge_indices_list.append(0 * (res + 1) + xi)
		# Top edge (yi == res, all xi)
		for xi in res + 1:
			edge_indices_list.append(res * (res + 1) + xi)
		# Left edge (xi == 0, yi 1..res-1) — corners already included above
		for yi in range(1, res):
			edge_indices_list.append(yi * (res + 1) + 0)
		# Right edge (xi == res, yi 1..res-1)
		for yi in range(1, res):
			edge_indices_list.append(yi * (res + 1) + res)

		# Map: original vertex index → skirt (dropped) vertex index
		var skirt_map: Dictionary = {}
		for ei in edge_indices_list:
			if skirt_map.has(ei):
				continue
			var world_pos := vertices[ei] + cc_f32
			var dir_s := world_pos.normalized()
			# Compute outward nudge: push the skirt base slightly beyond the
			# chunk edge so it tucks under the neighbour's terrain surface.
			var _sk_xi: int = ei % (res + 1)
			@warning_ignore("integer_division")
			var _sk_yi: int = ei / (res + 1)
			var nudge := Vector3.ZERO
			if _sk_yi == 0:  # bottom edge → nudge toward yi = -1
				nudge += vertices[ei] - vertices[1 * (res + 1) + _sk_xi]
			if _sk_yi == res:  # top edge → nudge toward yi = res+1
				nudge += vertices[ei] - vertices[(res - 1) * (res + 1) + _sk_xi]
			if _sk_xi == 0:  # left edge → nudge toward xi = -1
				nudge += vertices[ei] - vertices[_sk_yi * (res + 1) + 1]
			if _sk_xi == res:  # right edge → nudge toward xi = res+1
				nudge += vertices[ei] - vertices[_sk_yi * (res + 1) + (res - 1)]
			# Project onto tangent plane and scale to SKIRT_NUDGE metres.
			if nudge.length_squared() > 0.0:
				nudge = nudge - dir_s * nudge.dot(dir_s)
				if nudge.length_squared() > 0.0:
					nudge = nudge.normalized() * skirt_nudge
			var dropped := _world_to_local(world_pos + nudge - dir_s * skirt_drop, cc_f32, _wp_f32)
			var surface_local := vertices[ei]
			var surface_offset := surface_local - dropped
			var skirt_idx := vertices.size()
			# Store the DROPPED position directly as VERTEX so the geometry is
			# correct even without shader support for CUSTOM0.  CUSTOM0 holds
			# the inverse offset (dropped → surface) so the shader can recover
			# the surface position for triplanar UV continuity:
			#   surface_pos = VERTEX + CUSTOM0
			vertices.append(dropped)
			normals.append(normals[ei])
			uvs.append(uvs[ei])
			uv2s.append(uv2s[ei])
			if not nova_vid.is_empty():
				nova_vid.append(nova_vid[ei])
			# Debug: paint skirt curtains bright magenta so they can be told apart
			# from real terrain / crack interiors in-game.
			colors.append(Color.MAGENTA if data.debug_color_skirts else colors[ei])
			skirt_offsets.append(surface_offset.x)
			skirt_offsets.append(surface_offset.y)
			skirt_offsets.append(surface_offset.z)
			skirt_map[ei] = skirt_idx
		_skirt_of = skirt_map

		# Connect skirt triangles along each continuous edge strip.
		# For each consecutive pair of edge vertices (a, b), form a quad
		# with their dropped counterparts (sa, sb) → 2 triangles.
		# Bottom edge (left to right)
		for xi in res:
			var a := 0 * (res + 1) + xi
			var b := 0 * (res + 1) + xi + 1
			var sa: int = skirt_map[a]
			var sb: int = skirt_map[b]
			indices.append(a);  indices.append(sa); indices.append(b)
			indices.append(b);  indices.append(sa); indices.append(sb)
		# Top edge (left to right)
		for xi in res:
			var a := res * (res + 1) + xi
			var b := res * (res + 1) + xi + 1
			var sa: int = skirt_map[a]
			var sb: int = skirt_map[b]
			indices.append(a);  indices.append(b);  indices.append(sa)
			indices.append(b);  indices.append(sb); indices.append(sa)
		# Left edge (bottom to top)
		for yi in res:
			var a := yi * (res + 1) + 0
			var b := (yi + 1) * (res + 1) + 0
			var sa: int = skirt_map[a]
			var sb: int = skirt_map[b]
			indices.append(a);  indices.append(b);  indices.append(sa)
			indices.append(b);  indices.append(sb); indices.append(sa)
		# Right edge (bottom to top)
		for yi in res:
			var a := yi * (res + 1) + res
			var b := (yi + 1) * (res + 1) + res
			var sa: int = skirt_map[a]
			var sb: int = skirt_map[b]
			indices.append(a);  indices.append(sa); indices.append(b)
			indices.append(b);  indices.append(sa); indices.append(sb)

	if _ph:
		var _now := Time.get_ticks_usec()
		prof["skirt"] = _now - _t_phase
		_t_phase = _now
	var _ot := _t_phase  # laps of the overlay phase (o_*)
	# --- collect lunar_ground quad indices for material overlay ---
	var lunar_ground_indices := PackedInt32Array()
	if has_lunar_ground_overlap:
		for qi in range(0, res * res * 6, 6):
			var i00 := indices[qi]
			var i01 := indices[qi + 1]
			var i10 := indices[qi + 2]
			var i11 := indices[qi + 5]
			if is_lunar_ground_vertex[i00] == 1 \
					or is_lunar_ground_vertex[i10] == 1 \
					or is_lunar_ground_vertex[i01] == 1 \
					or is_lunar_ground_vertex[i11] == 1:
				for oi in range(qi, qi + 6):
					lunar_ground_indices.append(indices[oi])

	# --- collect meadow quad indices for grass ground overlay ---
	var meadow_indices := PackedInt32Array()
	if has_meadow_overlap:
		for qi in range(0, res * res * 6, 6):
			var i00 := indices[qi]
			var i01 := indices[qi + 1]
			var i10 := indices[qi + 2]
			var i11 := indices[qi + 5]
			if is_meadow_vertex[i00] == 1 \
					or is_meadow_vertex[i10] == 1 \
					or is_meadow_vertex[i01] == 1 \
					or is_meadow_vertex[i11] == 1:
				for oi in range(qi, qi + 6):
					meadow_indices.append(indices[oi])

	# --- collect forest_ground quad indices for leaf-litter overlay ---
	var forest_ground_indices := PackedInt32Array()
	if has_forest_ground_overlap:
		for qi in range(0, res * res * 6, 6):
			var i00 := indices[qi]
			var i01 := indices[qi + 1]
			var i10 := indices[qi + 2]
			var i11 := indices[qi + 5]
			if is_forest_ground_vertex[i00] == 1 \
					or is_forest_ground_vertex[i10] == 1 \
					or is_forest_ground_vertex[i01] == 1 \
					or is_forest_ground_vertex[i11] == 1:
				for oi in range(qi, qi + 6):
					forest_ground_indices.append(indices[oi])

	# --- collect surface-override quad indices, one list per material -------
	# Any flagged vertex claims the quad (like the other overlays); the
	# material is the first flagged vertex's, so a quad never straddles two.
	var surface_override_indices: Array = []   # k-1 → PackedInt32Array
	if has_surface_override_overlap:
		for _k in _surface_mats.size():
			surface_override_indices.append(PackedInt32Array())
		for qi in range(0, res * res * 6, 6):
			var _k := 0
			for oi in [qi, qi + 2, qi + 1, qi + 5]:
				_k = surface_override_vertex[indices[oi]]
				if _k > 0:
					break
			if _k > 0:
				var _lst: PackedInt32Array = surface_override_indices[_k - 1]
				for oi in range(qi, qi + 6):
					_lst.append(indices[oi])
				surface_override_indices[_k - 1] = _lst

	# --- collect cliff face indices for steep triangles only ---------------
	# Only triangles within the cliff biome whose face normal is steep
	# (dot with planet-up < SLOPE_THRESHOLD) get the cliff ORMMaterial3D.
	var cliff_indices := PackedInt32Array()
	if has_cliff_overlap:
		for qi in range(0, res * res * 6, 6):
			var i00 := indices[qi]
			var i01 := indices[qi + 1]
			var i10 := indices[qi + 2]
			var i11 := indices[qi + 5]
			# At least one vertex must belong to the cliff biome.
			if is_cliff_vertex[i00] == 0 \
					and is_cliff_vertex[i10] == 0 \
					and is_cliff_vertex[i01] == 0 \
					and is_cliff_vertex[i11] == 0:
				continue
			# Check the two triangles' face normals for steepness.
			# Use absf() because cross-product winding may flip across
			# cube faces, producing an inward-facing normal.
			for ti in 2:
				var oi := qi + ti * 3
				var a := vertices[indices[oi]] + chunk_center
				var b := vertices[indices[oi + 1]] + chunk_center
				var c := vertices[indices[oi + 2]] + chunk_center
				var face_normal := (b - a).cross(c - a).normalized()
				var planet_up := ((a + b + c) / 3.0).normalized()
				if absf(face_normal.dot(planet_up)) < RockyLandformCliffTerrain.SLOPE_THRESHOLD:
					for k in 3:
						cliff_indices.append(indices[oi + k])

	# --- exclude overlay quads from base terrain surface --------------------
	# When an overlay (lava, lunar, meadow, forest, cliff) covers a quad, the
	# two different shader programs (ShaderMaterial base vs ORMMaterial3D
	# overlay) produce subtly different fragment depths for the same vertex
	# positions, causing z-fighting sparkle.  Removing covered quads from the
	# base surface eliminates the overlap entirely.
	if _ph: _ot = _lap(prof, "o_collect", _ot)
	var _grid_quad_count := res * res
	var _quad_has_overlay := PackedByteArray()
	_quad_has_overlay.resize(_grid_quad_count)
	# Mark quads that appear in any overlay.
	for qi in range(0, _grid_quad_count * 6, 6):
		var qi_idx := qi / 6
		var i00 := indices[qi]
		var i10 := indices[qi + 2]
		var i01 := indices[qi + 1]
		var i11 := indices[qi + 5]
		if (has_lunar_ground_overlap \
					and (is_lunar_ground_vertex[i00] == 1 \
					or is_lunar_ground_vertex[i10] == 1 \
					or is_lunar_ground_vertex[i01] == 1 \
					or is_lunar_ground_vertex[i11] == 1)) \
				or (has_meadow_overlap \
					and (is_meadow_vertex[i00] == 1 \
					or is_meadow_vertex[i10] == 1 \
					or is_meadow_vertex[i01] == 1 \
					or is_meadow_vertex[i11] == 1)) \
				or (has_forest_ground_overlap \
					and (is_forest_ground_vertex[i00] == 1 \
					or is_forest_ground_vertex[i10] == 1 \
					or is_forest_ground_vertex[i01] == 1 \
					or is_forest_ground_vertex[i11] == 1)) \
				or (has_cliff_overlap \
					and (is_cliff_vertex[i00] == 1 \
					or is_cliff_vertex[i10] == 1 \
					or is_cliff_vertex[i01] == 1 \
					or is_cliff_vertex[i11] == 1)) \
				or (has_surface_override_overlap \
					and (surface_override_vertex[i00] > 0 \
					or surface_override_vertex[i10] > 0 \
					or surface_override_vertex[i01] > 0 \
					or surface_override_vertex[i11] > 0)):
			_quad_has_overlay[qi_idx] = 1
	if _ph: _ot = _lap(prof, "o_mark", _ot)
	# Profile refinement patch: the cells a cutting or a tunnel mouth runs
	# through are re-meshed finer (GradeRefine); their coarse quads leave the
	# base surface and the patch's triangles join it below.
	var _rw_ref: Dictionary = {}
	if not _rw_ctx.is_empty():
		# The canonical tile, as the coarse border vertices read it: inside this
		# chunk's tile it IS that tile, but a sub-vertex on an export-tile border
		# read from each chunk's own tile put the two sides 26 cm apart (tarsis_3,
		# 39.556 W 24.784 N). The bed, ribbon and lava samplers below do the same.
		# With the crack (AUTO, the coarse vertex's zone rule and pitch): the corners
		# are carved by the vertex loop, and a sub-vertex read without the crack came
		# back at the plateau's height — the bed's cutting floor laid INSIDE the
		# canyon under a bridge (tarsis_3, 39.519 W 24.738 N). The cutting rule
		# (GradeBed.apply, a min) runs on the carved height, as on the corners.
		var _rw_ref_sampler := func(d: Vector3) -> float:
			return data.sample_height_boundary(d, _export_ipix, -1,
					Vector2i(-1, -1), null, _sample_nside, _frame, _crack_vtx_spacing, CrackCarve.AUTO)
		# Overlay quads stay coarse (lava, meadow… are drawn by their own
		# surface on the coarse grid) — EXCEPT the surface-override quads: an
		# outcrop's rock is a full replacement of the base surface, so its
		# cells must be refined like any other, and their patch triangles are
		# routed to the override surface below.
		var _rw_skip := _quad_has_overlay
		if has_surface_override_overlap:
			_rw_skip = _quad_has_overlay.duplicate()
			for qi_idx in _grid_quad_count:
				if _rw_skip[qi_idx] == 0:
					continue
				var qi := qi_idx * 6
				if surface_override_vertex[indices[qi]] > 0 \
						or surface_override_vertex[indices[qi + 2]] > 0 \
						or surface_override_vertex[indices[qi + 1]] > 0 \
						or surface_override_vertex[indices[qi + 5]] > 0:
					_rw_skip[qi_idx] = 0
		# The corners where the vertices stand (rim snap included), not the grid:
		# the patch's edges must meet the unrefined cells beside it.
		var _rw_world: Array[Vector3] = []
		_rw_world.resize(_rw_h.size())
		for _wi in _rw_h.size():
			_rw_world[_wi] = _vdirs[_wi] * (data.radius + _rw_h[_wi])
		_rw_ref = GradeRefine.build(data, hp_nside, hp_ipix,
				GradeRefine.Grid.new(res, grid_dirs, _rw_h, _rw_band, _rw_skip, _rw_world), _rw_ctx,
				_rw_ref_sampler, true, prof,
				{"frame": _frame, "ipix": _export_ipix, "nside": _sample_nside, "spacing": _crack_vtx_spacing},
				_pk_samples)
		if _ph: _ot = _lap(prof, "o_refine", _ot)
	var _rw_ref_quads: PackedByteArray = _rw_ref.get("quads", PackedByteArray())
	# Dunes: the cells where the sand turns are cut finer (DuneMesh), and the grid's own vertices take the dunes of that
	# finer cut. What it adds joins the surface last, past the passes that walk every vertex.
	var _dune: RefCounted = null
	var _dune_quads := PackedByteArray()
	if hp_mode and res > 0:
		var _dn_blend := {}
		for _di: int in _st_edge:
			_dn_blend[_di] = 1.0
		for _di: int in _st_blend:
			_dn_blend[_di] = (_st_blend[_di] as Vector2).x
		var _dn_moved := {"band": _rw_band, "carved": _carved}
		_dune = DuneMesh.begin(data, flat_dirs(grid_dirs), res, _crack_vtx_spacing, _chunk_heights, _vdirs, _dn_moved,
				{"coarser": stitch, "blend": _dn_blend})
	if _dune != null:
		var _dn_skip := _quad_has_overlay.duplicate()
		for _qi in _rw_ref_quads.size():
			_dn_skip[_qi] |= _rw_ref_quads[_qi]
		_dune.Build(_dn_skip, true, DuneMesh.skirt_m(_crack_vtx_spacing))
		_dune_quads = _dune.Quads()
		var _dn_was := vertices.slice(0, (res + 1) * (res + 1))
		var _dn_eps := maxf(HEALPix.pixel_side_length(hp_nside, 1.0) * 0.25 / float(res), data.normal_probe_m / data.radius)
		var _dn: Array = _dune.Corners(vertices, normals, uv2s, _chunk_heights, cc_f32, _dn_eps)
		vertices = _dn[0]
		normals = _dn[1]
		uv2s = _dn[2]
		_chunk_heights = _dn[3]
		for _di: int in _skirt_of:
			vertices[_skirt_of[_di]] += vertices[_di] - _dn_was[_di]
	if _ph: _ot = _lap(prof, "o_dunes", _ot)
	# A refined override quad is drawn by its patch triangles, not by the
	# coarse quad: drop those from the override lists.
	if not _rw_ref_quads.is_empty() and not surface_override_indices.is_empty():
		for _k in surface_override_indices.size():
			var _src: PackedInt32Array = surface_override_indices[_k]
			var _kept := PackedInt32Array()
			for oi in range(0, _src.size(), 6):
				var _qi_idx := _quad_of_indices(_src, oi, res)
				if _qi_idx < _grid_quad_count and _rw_ref_quads[_qi_idx] == 1:
					continue
				for j in 6:
					_kept.append(_src[oi + j])
			surface_override_indices[_k] = _kept
	# Build filtered base indices: non-overlay grid quads + all skirt tris.
	var base_indices := PackedInt32Array()
	for qi_idx in _grid_quad_count:
		if _quad_has_overlay[qi_idx] == 0 \
				and (_rw_ref_quads.is_empty() or _rw_ref_quads[qi_idx] == 0) \
				and (_dune_quads.is_empty() or _dune_quads[qi_idx] == 0):
			var qi := qi_idx * 6
			for oi in range(qi, qi + 6):
				base_indices.append(indices[oi])
	# Append skirt triangles (everything after grid quads in indices).
	var _skirt_start := _grid_quad_count * 6
	for si in range(_skirt_start, indices.size()):
		base_indices.append(indices[si])
	# What the broken rock of a canyon's walls is laid out from (CanyonBlocks): the grid whole, then the patch.
	var _cy_ground := indices.slice(0, _skirt_start) if hp_mode and data.has_pack_canyons() else PackedInt32Array()
	# Append the refinement patch: its sub-vertices go at the end of every
	# per-vertex array (colour bilinear from the cell's corners, detail layer
	# from the nearest corner, no skirt offset), its triangles re-indexed.
	var _rf_first := 0  # its first vertex, and the grid's nearest to each
	var _rf_near := PackedInt32Array()
	if not _rw_ref.is_empty():
		var _rf_pos: Array = _rw_ref["pos"]
		var _rf_dirs: PackedVector3Array = _rw_ref["dirs"]
		var _rf_norms: PackedVector3Array = _rw_ref["normals"]
		var _rf_quad: PackedInt32Array = _rw_ref["quad_of"]
		var _rf_frac: PackedVector2Array = _rw_ref["frac"]
		var _rf_base := vertices.size()
		_rf_first = _rf_base
		var _rf_ncoarse := (res + 1) * (res + 1)
		for _ri in _rf_pos.size():
			var _qi: int = _rf_quad[_ri]
			@warning_ignore("integer_division")
			var _c00: int = (_qi / res) * (res + 1) + (_qi % res)
			var _c10 := _c00 + 1
			var _c01 := _c00 + res + 1
			var _c11 := _c01 + 1
			var _f: Vector2 = _rf_frac[_ri]
			var _near: int = _c00
			if _f.x >= 0.5:
				_near = _c11 if _f.y >= 0.5 else _c10
			elif _f.y >= 0.5:
				_near = _c01
			_rf_near.append(_near)
			vertices.append(_world_to_local(_rf_pos[_ri], cc_f32, _wp_f32))
			normals.append(_rf_norms[_ri])
			uvs.append(PlanetData.direction_to_uv(_rf_dirs[_ri]))
			uv2s.append(uv2s[_near])
			if not nova_vid.is_empty():
				nova_vid.append(nova_vid[_near])
			colors.append(colors[_c00].lerp(colors[_c10], _f.x).lerp(
					colors[_c01].lerp(colors[_c11], _f.x), _f.y))
			skirt_offsets.append(0.0)
			skirt_offsets.append(0.0)
			skirt_offsets.append(0.0)
		var _rf_tris: PackedInt32Array = _rw_ref["tris"]
		var _patch_base := PackedInt32Array()
		var _patch_over: Array = []          # k-1 → PackedInt32Array
		for _k in surface_override_indices.size():
			_patch_over.append(PackedInt32Array())
		for _t0 in range(0, _rf_tris.size(), 3):
			# The cell of this sub-triangle: any of its sub-vertices tells
			# (a refined cell has no triangle made of three coarse corners).
			var _cell := -1
			for j in 3:
				var _ti := _rf_tris[_t0 + j]
				if _ti >= _rf_ncoarse:
					_cell = _rf_quad[_ti - _rf_ncoarse]
					break
			var _dst_k := -1
			if _cell >= 0 and has_surface_override_overlap:
				var _cq := _cell * 6
				for oi in [_cq, _cq + 2, _cq + 1, _cq + 5]:
					var _kk := surface_override_vertex[indices[oi]]
					if _kk > 0:
						_dst_k = _kk - 1
						break
			for j in 3:
				var _ti := _rf_tris[_t0 + j]
				var _vi := _ti if _ti < _rf_ncoarse else _rf_base + (_ti - _rf_ncoarse)
				if not _cy_ground.is_empty():
					_cy_ground.append(_vi)
				if _dst_k >= 0:
					var _lst: PackedInt32Array = _patch_over[_dst_k]
					_lst.append(_vi)
					_patch_over[_dst_k] = _lst
				else:
					_patch_base.append(_vi)
		base_indices.append_array(_patch_base)
		for _k in _patch_over.size():
			var _merged: PackedInt32Array = surface_override_indices[_k]
			_merged.append_array(_patch_over[_k])
			surface_override_indices[_k] = _merged
	if _ph: _ot = _lap(prof, "o_patch", _ot)

	# --- hard crack walls ---------------------------------------------------
	# The wall triangles of the base and override surfaces get corners of their
	# own with the wall's normal (_split_crack_walls), appended like the patch's.
	var _canal_walls := PackedVector3Array()
	var _canal_vid := 0
	var _canal_src := PackedInt32Array()
	var _wall_src := {}  # a wall's own corner -> the vertex it doubles
	var _end_rim := {}  # a corner of a wall that ends a canal (end_wall_rock) -> how far it is past the canal's edge
	if data.corundum_default_biome:
		var _wall_lists: Array = [base_indices]
		_wall_lists.append_array(surface_override_indices)
		for _wl_i in _wall_lists.size():
			var _split: Array = _split_crack_walls(_wall_lists[_wl_i], _carved, vertices,
					vertices.size(), _vdirs, data, _crack_vtx_spacing)
			var _src: PackedInt32Array = _split[1]
			var _wn: PackedVector3Array = _split[2]
			# The stretches of rim the walls hang from, for their relief near the eye (CanalWalls): the facets with two
			# corners on the rim, and the foot under them.
			if _crack_vtx_spacing <= CANAL_WALL_PITCH_M and not nova_vid.is_empty():
				for _j in range(0, _src.size() - 2, 3):
					var _rims: Array[int] = []
					var _foot := -1
					for _m in 3:
						if _carved[_src[_j + _m]] == 0:
							_rims.append(_src[_j + _m])
						else:
							_foot = _src[_j + _m]
					if _rims.size() == 2 and _foot >= 0:
						_canal_walls.append_array([vertices[_rims[0]], vertices[_rims[1]], vertices[_foot]])
						_canal_vid = nova_vid[_foot]
						for _v: int in [_rims[0], _rims[1], _foot]:
							_canal_src.append(_foot if is_inf(_crack_edge[_v]) else _v)
			var _end_rock := -1
			for _j in _src.size():
				var _v := _src[_j]
				if _j % 3 == 0:
					_end_rock = end_wall_rock(_src.slice(_j, _j + 3), _carved, _crack_edge)
				var _of := _end_rock if _end_rock >= 0 and is_inf(_crack_edge[_v]) else _v  # what it is made of comes from this one
				if _end_rock >= 0:
					_end_rim[vertices.size()] = -ArideDesertCorundumPlateauTerrain.CRACK_FOOT_INSET_M * _carved[_v]
				_wall_src[vertices.size()] = _v
				vertices.append(vertices[_v])
				normals.append(_wn[_j])
				uvs.append(uvs[_v])
				uv2s.append(uv2s[_v])
				if not nova_vid.is_empty():
					nova_vid.append(nova_vid[_of])
				colors.append(colors[_of])
				skirt_offsets.append(skirt_offsets[_v * 3])
				skirt_offsets.append(skirt_offsets[_v * 3 + 1])
				skirt_offsets.append(skirt_offsets[_v * 3 + 2])
			var _tris: PackedInt32Array = _split[0]
			var _ends := canal_wall_ends(_src, _wn, _carved, vertices, cc_f32, res)
			if _wl_i == 0 and hp_mode and not _src.is_empty():
				_ends.append_array(border_fill(grid_dirs, _vdirs, _carved, vertices, cc_f32, res, _tris))
			for _end: Array in _ends:
				_end_rock = end_wall_rock(_end[0], _carved, _crack_edge)
				for _k in 3:
					var _v: int = _end[0][_k]
					var _of := _end_rock if _end_rock >= 0 and is_inf(_crack_edge[_v]) else _v
					if _end_rock >= 0:
						_end_rim[vertices.size()] = -ArideDesertCorundumPlateauTerrain.CRACK_FOOT_INSET_M * _carved[_v]
					_wall_src[vertices.size()] = _v
					_tris.append(vertices.size())
					vertices.append(_end[1][_k])
					normals.append(_end[2])
					uvs.append(uvs[_v])
					uv2s.append(uv2s[_v])
					if not nova_vid.is_empty():
						nova_vid.append(nova_vid[_of])
					colors.append(colors[_of])
					skirt_offsets.append_array([0.0, 0.0, 0.0])
			if _wl_i == 0:
				base_indices = _tris
			else:
				surface_override_indices[_wl_i - 1] = _tris
		if _ph: _ot = _lap(prof, "o_walls", _ot)

	# --- compute tangents ---------------------------------------------------
	# Required for normal-mapped terrain materials. We compute tangents
	# inline (rather than via SurfaceTool) to preserve UV2 / COLOR /
	# CUSTOM0(skirt_offsets) which SurfaceTool's tangent path would
	# complicate. Standard per-triangle accumulation, then ortho-normalize
	# against the vertex normal and pack as Vector4(t.xyz, sign).
	var tangents := _compute_tangents(vertices, normals, uvs, base_indices)
	if _ph: _ot = _lap(prof, "o_tangents", _ot)

	if _ph:
		var _now := Time.get_ticks_usec()
		prof["overlay"] = _now - _t_phase
		_t_phase = _now
	# --- rocky terrain mask (CUSTOM1) ---------------------------------------
	# What the terrain shaders draw of a rocky_terrain field below the mesh
	# pitch (RockFieldRelief.surface, rock_blocks.gdshaderinc): x = intensity ×
	# envelope, y = the small blocks' size (m), z = level + 8 × type, w = the
	# vertex's altitude (m, from doubles: the flint bands of a chalk wall need
	# centimetres, which a float32 planet radius cannot give the shader). Only
	# in a chunk a field reaches: a mesh without CUSTOM1 reads zero there, i.e.
	# no rock. Every final vertex (skirt, patch, wall copies too) from its own
	# surface position.
	# --- canyons: the colour pass ----------------------------------------------------------
	# Each final vertex of a chunk the pack's canyon lines reach (CanyonLines) takes in COLOR.a how much of it is
	# canyon wall and how much canyon floor (CanyonLines.encode_pack_alpha; every other vertex keeps a = 1 and the
	# shaders' canyon_strata_albedo() leaves it untouched), from its own surface position (patch sub-vertices too).
	# The shaders colour the strata by the vertex's own altitude: CUSTOM1.w carries it plus CanyonLines.SHADER_FLAG,
	# which tells them the vertex is canyon ground.
	var _cy_chunk := false
	var _cy_shift := PackedFloat32Array()
	if hp_mode and data.has_pack_canyons():
		var _pc: RefCounted = data.pack_canyon_chunk_set(hp_nside, hp_ipix,
				1.5 * HEALPix.pixel_side_length(hp_nside, data.radius))
		if _pc != null:
			_cy_chunk = true
			_cy_shift.resize(vertices.size())
			for _ci in vertices.size():
				var _csp := cc_f32 + vertices[_ci] + Vector3(skirt_offsets[_ci * 3],
						skirt_offsets[_ci * 3 + 1], skirt_offsets[_ci * 3 + 2])
				_cy_shift[_ci] = -PlanetData.CanyonLinesScript.SHADER_FLAG
				# At the vertex's own altitude: a floor profile line colours no wall past its mouth.
				var _cs: Vector4 = _pc.ShadeAt(_csp.normalized(), _csp.length() - data.radius)
				if _cs.x <= 0.0 and _cs.y <= 0.0:
					continue
				var _cc := colors[_ci]
				# x: canyon weight, w: floor weight (sand, wash), linear across the walls' foot: the sand's edge is
				# shaped per pixel by the shader whatever the size of the triangle.
				_cc.a = PlanetData.CanyonLinesScript.encode_pack_alpha(_cs.x, _cs.w)
				colors[_ci] = _cc
	var rock_custom := PackedFloat32Array()
	if _cy_chunk and (_frame == null or _frame.rck.is_empty()):
		# No rocky field here: CUSTOM1 carries the altitude alone (x = 0: no rock block drawn).
		rock_custom.resize(vertices.size() * 4)
		for _ri in vertices.size():
			var _sp := cc_f32 + vertices[_ri] + Vector3(skirt_offsets[_ri * 3],
					skirt_offsets[_ri * 3 + 1], skirt_offsets[_ri * 3 + 2])
			rock_custom[_ri * 4 + 3] = _sp.length() - data.radius - _cy_shift[_ri]
	elif _frame != null and not _frame.rck.is_empty():
		rock_custom.resize(vertices.size() * 4)
		var _rock_any := false
		for _ri in vertices.size():
			var _sp := cc_f32 + vertices[_ri] + Vector3(skirt_offsets[_ri * 3],
					skirt_offsets[_ri * 3 + 1], skirt_offsets[_ri * 3 + 2])
			var _rs := data.rock_surface(_sp.normalized(), _frame)
			if _rs.x > 0.0:
				_rock_any = true
			rock_custom[_ri * 4] = _rs.x
			rock_custom[_ri * 4 + 1] = _rs.y
			rock_custom[_ri * 4 + 2] = _rs.z
			# A canyon chunk: the altitude plus the canyon flag.
			rock_custom[_ri * 4 + 3] = _sp.length() - data.radius - (_cy_shift[_ri] if _cy_chunk else 0.0)
		# A canyon chunk keeps its CUSTOM1 for the strata even where no rock block is drawn.
		if not _rock_any and not _cy_chunk:
			rock_custom = PackedFloat32Array()

	if _ph: _ot = _lap(prof, "s_canyon_rock", _ot)

	# --- LOD morph: where each vertex stands on the next coarser grid --------
	var lod_morph_offsets := PackedByteArray()
	var _morph_steps := PackedFloat32Array()  # unpacked, for the level sea's depth on the parent's shape
	if data.lod_morph and hp_mode:
		_morph_steps = lod_morph_offsets_for(vertices, res)
		if _carved.has(1) and not _morph_steps.is_empty():
			# A canal is carved from the first moment, where the coarser ground painted it: its depth is no step to ease.
			_morph_steps = lod_morph_offsets_for(lifted_from_cracks(vertices, _carved, cc_f32, data.crack_depth_m), res)
			keep_upright(_morph_steps, vertices, cc_f32, _wall_src)
		lod_morph_offsets = pack_half4(_morph_steps)

	# --- build mesh ---------------------------------------------------------
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]  = vertices
	arrays[Mesh.ARRAY_NORMAL]  = normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_TEX_UV]  = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_COLOR]   = colors
	arrays[Mesh.ARRAY_INDEX]   = base_indices
	arrays[Mesh.ARRAY_CUSTOM0] = skirt_offsets

	var mesh := ArrayMesh.new()
	# A canyon's chunk with its refined sub-grid casts its shadow through a plain twin (PlanetTerrain._canyon_shadow_twin).
	# So does a chunk whose dunes are cut fine.
	if (_cy_chunk and not _rw_ref.is_empty()) or _dune_quads.has(1):
		mesh.set_meta("canyon_refined", true)
	var _c0_fmt := Mesh.ARRAY_CUSTOM_RGB_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	var _block_free := PackedByteArray()
	var _massifs: Array[RefCounted] = []
	# A chunk too coarse to carve the crack network lets the ground shader paint it (terrain_biome crack_paint): each
	# vertex says in CUSTOM0.w how much of the network's depth the ground keeps there, by the carve's own rule — the
	# zone (cracks_apply_to_zone, first populate zone holding the vertex, as the vertex loop finds it) and
	# crack_factor (the POI spheres, the massifs, the canyons' walls), so the paint never climbs a mountain nor runs
	# along a canyon.
	if _corundum_bd != null and hp_mode and data.crack_width_m > 0.0 \
			and _crack_vtx_spacing >= data.crack_width_m * ArideDesertCorundumPlateauTerrain.CARVE_PITCH:
		var _c4 := PackedFloat32Array()
		var _nv_all := vertices.size()
		_c4.resize(_nv_all * 4)
		# Found in the vertex loop's index, never zone after zone: hp_n1_p3 spent 28 s of its 51 here (2026-12-17).
		if _pz_lookup.is_empty():
			_pz_lookup = populate_zone_lookup(_pz_zones)
		for _vi in _nv_all:
			var _off := Vector3(skirt_offsets[_vi * 3], skirt_offsets[_vi * 3 + 1], skirt_offsets[_vi * 3 + 2])
			var _d := (cc_f32 + vertices[_vi] + _off).normalized()
			var _zi := first_populate_zone_at(_pz_lookup, _pz_zones, _d)
			var _fz: Dictionary = _pz_zones[_zi] if _zi >= 0 else {}
			var _w := 0.0
			if data.cracks_apply_to_zone(_fz):
				_w = data.crack_factor(_d, _crack_pois, _frame) if _crack_masked else 1.0
			_c4[_vi * 4] = _off.x
			_c4[_vi * 4 + 1] = _off.y
			_c4[_vi * 4 + 2] = _off.z
			_c4[_vi * 4 + 3] = _w
		arrays[Mesh.ARRAY_CUSTOM0] = _c4
		_c0_fmt = Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		mesh.set_meta("crack_paint_w", true)
		if PlateauBlocks.worn_at(data, hp_nside):
			_massifs = MassifCrystals.near(data, _vdirs) if _crack_masked else _massifs
			_block_free = plateau_free(data, data.nova, _vdirs, nova_vid, _crack_masked, _crack_pois, _frame, _massifs)
	elif _corundum_bd != null and hp_mode and data.crack_width_m > 0.0 and data.crack_noise().native != null \
			and _crack_vtx_spacing < data.crack_width_m * ArideDesertCorundumPlateauTerrain.CARVE_PITCH:
		# A chunk that carves the network tells the ground shader how far each vertex is from a canal's wall, for the
		# rock of its walls and its floor (corundum_rock.gdshaderinc). Out of the network's reach (another zone, a POI's
		# sphere, a massif) nothing is carved: the ground there is all block.
		var _rim: PackedFloat32Array = data.crack_noise().native.RimDistances(vertices, skirt_offsets, cc_f32, data.radius,
				data.crack_spacing_m, data.crack_width_m, _crack_vtx_spacing, ArideDesertCorundumPlateauTerrain.CRACK_FOOT_INSET_M)
		if _pz_lookup.is_empty():
			_pz_lookup = populate_zone_lookup(_pz_zones)
		_massifs = MassifCrystals.near(data, _vdirs) if _crack_masked else _massifs
		_block_free = plateau_free(data, data.nova, _vdirs, nova_vid, _crack_masked, _crack_pois, _frame, _massifs)
		var _no_plateau := _block_free.is_empty() and not nova_vid.is_empty()
		var _c4 := PackedFloat32Array()
		_c4.resize(_rim.size() * 4)
		for _vi in _rim.size():
			var _off := Vector3(skirt_offsets[_vi * 3], skirt_offsets[_vi * 3 + 1], skirt_offsets[_vi * 3 + 2])
			# No block stands where the network is kept off (corundum_rock.gdshaderinc, COR_BARE), nor on a chunk without
			# any plateau, which a transition may still draw some of.
			var _on := _rf_near[_vi - _rf_first] if _vi >= _rf_first and _vi - _rf_first < _rf_near.size() else _vi
			if _rim[_vi] > 0.0 and (_no_plateau or (_on < _block_free.size() and _block_free[_on] == 0)):
				_rim[_vi] = 3000.0
			elif _rim[_vi] > 0.0:
				_rim[_vi] = minf(_rim[_vi], 190.0)  # well under COR_BARE
			if _rim[_vi] <= 0.0:
				var _d := (cc_f32 + vertices[_vi] + _off).normalized()
				var _zi := first_populate_zone_at(_pz_lookup, _pz_zones, _d)
				if not data.cracks_apply_to_zone(_pz_zones[_zi] if _zi >= 0 else {}) \
						or (_crack_masked and data.crack_factor(_d, _crack_pois, _frame) < 0.5):
					_rim[_vi] = 3000.0
			_rim[_vi] = _end_rim.get(_vi, _rim[_vi])
			_c4[_vi * 4] = _off.x
			_c4[_vi * 4 + 1] = _off.y
			_c4[_vi * 4 + 2] = _off.z
			_c4[_vi * 4 + 3] = _rim[_vi]
		arrays[Mesh.ARRAY_CUSTOM0] = _c4
		_c0_fmt = Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	if _ph: _ot = _lap(prof, "s_crack_paint", _ot)
	if not lod_morph_offsets.is_empty():
		arrays[Mesh.ARRAY_CUSTOM2] = lod_morph_offsets
		_c0_fmt |= Mesh.ARRAY_CUSTOM_RGBA_HALF << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT
	if not rock_custom.is_empty():
		arrays[Mesh.ARRAY_CUSTOM1] = rock_custom
		_c0_fmt |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT
		# The field's loose rocks, placed here in the worker and kept with the
		# mesh (disk cache included); PlanetTerrain shows them on the finest LOD.
		if hp_mode and HEALPix.pixel_side_length(hp_nside, data.radius) / float(res) \
				<= RockFieldScree.MAX_PITCH_M:
			mesh.set_meta("rock_scree", RockFieldScree.pack(RockFieldScree.place(vertices, normals,
					colors, rock_custom, res, hp_ipix + hp_nside, cc_f32.normalized())))
	# Nova: a palette of up to 4 variants for the chunk (the mesh's "nova_palette", handed to the shader
	# per chunk) and each vertex's weight on them (CUSTOM3; CUSTOM2 is the LOD morph's): interpolated
	# over the triangles, the weights ARE the smooth transition.
	# The grid and its ids ride along on the mesh for the scatter (NovaScatter.lay_chunk).
	var _t_nova := Time.get_ticks_usec()
	if not nova_vid.is_empty() and nova_vid.size() == vertices.size():
		var _soft := {}
		if hp_mode:
			_soft = nova_soft_weights(data, nova_vid, grid_dirs, res,
					HEALPix.pixel_side_length(hp_nside, data.radius) / float(res), hp_nside, hp_ipix)
			nova_blend_colors(data, colors, _soft, nova_vid, grid_dirs, res)
		var _sp := nova_palette(nova_vid, _soft)
		arrays[Mesh.ARRAY_CUSTOM3] = _sp[0]
		_c0_fmt |= Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT
		var _pal: PackedByteArray = _sp[1]
		mesh.set_meta("nova_palette", Vector4(_pal[0], _pal[1], _pal[2], _pal[3]))
		mesh.set_meta("nova", true)
		if _block_free.has(1):
			mesh.set_meta(&"plateau_free", _block_free)
			# The ground's colours, then those of the same rock deeper down: a block's walls go from one to the other.
			var _block_col := colors.slice(0, (res + 1) * (res + 1))
			var _deep := _imp_carve.duplicate()
			for _k in _deep.size():
				_deep[_k] += PlateauBlocks.DEEP_M
			_block_col.append_array(RockImpurity.tint_chunk(_imp_slugs, _imp_slot, _vdirs, normals, data.radius, _chunk_heights,
					_imp_core, _deep, _block_col, _imp_wall).slice(0, _block_col.size()))
			mesh.set_meta(&"plateau_colors", _block_col)
			PlateauBlocks.keep(mesh, data, hp_nside, hp_ipix, cc_f32, vertices.slice(0, _block_free.size()), _block_free, _block_col, res,
					[PlateauBlocks.raised(_massifs, _vdirs.slice(0, _block_free.size())),
					block_heights(data, grid_dirs, res, hp_nside, hp_ipix)])
		if not _canal_walls.is_empty():
			mesh.set_meta(&"canal_walls", _canal_walls)
			var _canal_col := PackedColorArray()
			for _k in _canal_src:
				_canal_col.append(colors[_k])
			mesh.set_meta(&"canal_walls_colors", _canal_col)
			mesh.set_meta(&"canal_walls_slot", maxi(_pal.find(_canal_vid), 0))
		if data.corundum_default_biome and _crack_vtx_spacing <= CANAL_WALL_PITCH_M and _carved.has(1):
			# The heap at the foot of the canals' walls lies on this floor (CanalTalus), in the colour the ground has there.
			var _heap_on := CanalTalus.floor_of(CanalTalus.native_for(data, cc_f32, _crack_vtx_spacing), cc_f32,
					vertices.slice(0, (res + 1) * (res + 1)), res, _carved, _rw_band, _rw_ref_quads,
					func(d: Vector3) -> float: return data.crack_factor(d, _crack_pois, _frame) if _crack_masked else 1.0)
			if not _heap_on.is_empty():
				# In the colour of the stones on it (PlanetData.canal_rock_tint_at).
				var _none := PackedFloat32Array()
				_none.resize(vert_count)
				var _rim_col := RockImpurity.tint_chunk(_imp_slugs, _imp_slot, _vdirs, normals, data.radius, _chunk_heights,
						_imp_core, _none, colors.slice(0, vert_count), _none)
				var _heap_col := PackedColorArray()
				for _k: int in _heap_on.tris:
					_heap_col.append(colors[_k] if _rim_col.is_empty() else colors[_k].lerp(_rim_col[_k], PlanetData.FALLEN_FROM))
				_heap_on["tints"] = _heap_col
				mesh.set_meta(CanalTalus.META, _heap_on)
				mesh.set_meta(&"canal_walls_slot", maxi(_pal.find(nova_vid[_heap_on.tris[0]]), 0))
		if _cy_chunk:
			CanyonBlocks.keep(mesh, data, hp_nside, hp_ipix, cc_f32, [vertices, _cy_ground, _rw_ref_quads], colors,
					arrays[Mesh.ARRAY_CUSTOM3])
		if hp_mode:
			var _grid_n := (res + 1) * (res + 1)
			mesh.set_meta("nova_res", res)
			mesh.set_meta("nova_grid", vertices.slice(0, _grid_n))
			mesh.set_meta("nova_vid", nova_vid.slice(0, _grid_n))
			# The cells a cutting, a pad, a cave opening, the dunes or a canyon's walls refine: the objects stand on these, not
			# on the grid's.
			var _fine: Array = DuneMesh.ground_of(_dune, data.radius, _rw_ref.get("fine", []))
			if _cy_chunk:
				_fine = CanyonBlocks.ground_of(_fine, data, cc_f32, [vertices, _cy_ground, _rw_ref_quads],
						PackedVector3Array() if _pk_flips.is_empty() else mesh.get_meta("nova_grid"))
			mesh.set_meta("nova_fine", _fine)
	if _ph:
		prof["nova"] = Time.get_ticks_usec() - _t_nova
	if _dune != null and _dune.Count() > 0:
		var _t_dune := Time.get_ticks_usec()
		arrays[Mesh.ARRAY_INDEX] = base_indices
		DuneMesh.append_to(arrays, _dune, cc_f32)
		vertices = arrays[Mesh.ARRAY_VERTEX]
		normals = arrays[Mesh.ARRAY_NORMAL]
		uvs = arrays[Mesh.ARRAY_TEX_UV]
		uv2s = arrays[Mesh.ARRAY_TEX_UV2]
		colors = arrays[Mesh.ARRAY_COLOR]
		base_indices = arrays[Mesh.ARRAY_INDEX]
		if not rock_custom.is_empty():
			rock_custom = arrays[Mesh.ARRAY_CUSTOM1]
		if not lod_morph_offsets.is_empty():
			lod_morph_offsets = arrays[Mesh.ARRAY_CUSTOM2]
		if _ph:
			prof["dunes"] = Time.get_ticks_usec() - _t_dune
	# A chunk whose every quad belongs to an overlay surface (an outcrop zone
	# covering it whole) and that bakes without skirts has NO base triangle:
	# an empty index array is refused by the renderer (five errors per
	# chunk), and the material would then land on the first overlay surface.
	if not base_indices.is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, _c0_fmt)
		# Apply terrain material — use the one from PlanetData if provided,
		# otherwise fall back to a default vertex-colour material.
		if data.terrain_material:
			mesh.surface_set_material(0, data.terrain_material)
		else:
			var mat := StandardMaterial3D.new()
			mat.vertex_color_use_as_albedo = true
			mat.cull_mode = BaseMaterial3D.CULL_BACK
			mesh.surface_set_material(0, mat)

	# --- surface override: the biome's own material, tinted by COLOR ---------
	# One surface per material; same vertex arrays as the base (the shader
	# reads COLOR for the rock tint and shares the instance uniforms) plus
	# CUSTOM0 so planet_surface.gdshader keeps its triplanar position.
	for _k in surface_override_indices.size():
		var _so_idx: PackedInt32Array = surface_override_indices[_k]
		if _so_idx.is_empty():
			continue
		var _so_arrays: Array = []
		_so_arrays.resize(Mesh.ARRAY_MAX)
		_so_arrays[Mesh.ARRAY_VERTEX]  = vertices
		_so_arrays[Mesh.ARRAY_NORMAL]  = normals
		_so_arrays[Mesh.ARRAY_TEX_UV]  = uvs
		_so_arrays[Mesh.ARRAY_TEX_UV2] = uv2s
		_so_arrays[Mesh.ARRAY_COLOR]   = colors
		# The base's CUSTOM0, RGBA on a chunk that paints the cracks: _c0_fmt says which.
		_so_arrays[Mesh.ARRAY_CUSTOM0] = arrays[Mesh.ARRAY_CUSTOM0]
		if not rock_custom.is_empty():
			_so_arrays[Mesh.ARRAY_CUSTOM1] = rock_custom
		if not lod_morph_offsets.is_empty():
			_so_arrays[Mesh.ARRAY_CUSTOM2] = lod_morph_offsets
		_so_arrays[Mesh.ARRAY_INDEX]   = _so_idx
		var _so_surface := mesh.get_surface_count()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _so_arrays,
				[], {}, _c0_fmt)
		mesh.surface_set_material(_so_surface, _surface_mats[_k])

	# --- lunar ground: ORMMaterial3D overlay on lunar ground terrain ----------
	# Build local tiling UVs from world-space position so the texture repeats
	# at a natural scale.  No vertex colours — the material's own albedo,
	# ORM and normal textures provide all visual detail.
	if lunar_ground_indices.size() > 0:
		var reg_mat: Material = data.get_lunar_ground_material()
		if reg_mat:
			reg_mat = own_overlay(reg_mat)
			if reg_mat is BaseMaterial3D:
				(reg_mat as BaseMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED
				# Disable deep parallax — each chunk has independent normals so
				# POM ray-marching produces different offsets at chunk seams.
				(reg_mat as BaseMaterial3D).heightmap_enabled = false
			# Build tiling UVs from vertex world position.
			# Subtract a chunk-level integer-tile offset so UV values stay
			# near zero — prevents float32 precision loss on the GPU.
			const LUNAR_GROUND_TILE_M := 8.0  # texture repeats every 8 metres
			var _rg_cd := chunk_center.normalized()
			var _rg_clon := atan2(-_rg_cd.z, _rg_cd.x)
			var _rg_clat := asin(clampf(_rg_cd.y, -1.0, 1.0))
			var _rg_u_off := floorf(_rg_clon * data.radius / LUNAR_GROUND_TILE_M)
			var _rg_v_off := floorf(_rg_clat * data.radius / LUNAR_GROUND_TILE_M)
			var rg_uvs := PackedVector2Array()
			rg_uvs.resize(vertices.size())
			for vi in vertices.size():
				# vertices are chunk-local; add chunk_center for world pos.
				var world_pos := vertices[vi] + chunk_center
				var d := world_pos.normalized()
				# Project onto tangent plane using lon/lat.
				var lon := atan2(-d.z, d.x)
				var lat := asin(clampf(d.y, -1.0, 1.0))
				# Arc-length in metres along surface.
				var x_m := lon * data.radius
				var y_m := lat * data.radius
				rg_uvs[vi] = Vector2(x_m / LUNAR_GROUND_TILE_M - _rg_u_off, y_m / LUNAR_GROUND_TILE_M - _rg_v_off)
			var rg_arrays: Array = []
			rg_arrays.resize(Mesh.ARRAY_MAX)
			rg_arrays[Mesh.ARRAY_VERTEX]  = vertices
			rg_arrays[Mesh.ARRAY_NORMAL]  = normals
			rg_arrays[Mesh.ARRAY_TEX_UV]  = rg_uvs
			rg_arrays[Mesh.ARRAY_INDEX]   = _overlay_front_up(lunar_ground_indices, vertices, normals)
			var rg_surface_idx := mesh.get_surface_count()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, rg_arrays)
			mesh.surface_set_material(rg_surface_idx, reg_mat)

	# --- meadow: grass ground texture overlay on meadow terrain -------
	# Same pattern as lunar ground — an additional mesh surface with tiled UVs
	# and the grass_ground ORMMaterial3D drawn on top of the base terrain,
	# giving a grassy ground beneath the 3D grass blade MultiMesh.
	if meadow_indices.size() > 0:
		var gl_mat: Material = data.get_meadow_material()
		if gl_mat:
			gl_mat = own_overlay(gl_mat)
			if gl_mat is BaseMaterial3D:
				(gl_mat as BaseMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED
				# Disable deep parallax — each chunk has independent normals so
				# POM ray-marching produces different offsets at chunk seams.
				(gl_mat as BaseMaterial3D).heightmap_enabled = false
			const GRASS_TILE_M := 4.0  # grass texture repeats every 4 metres
			var _gl_cd := chunk_center.normalized()
			var _gl_clon := atan2(-_gl_cd.z, _gl_cd.x)
			var _gl_clat := asin(clampf(_gl_cd.y, -1.0, 1.0))
			var _gl_u_off := floorf(_gl_clon * data.radius / GRASS_TILE_M)
			var _gl_v_off := floorf(_gl_clat * data.radius / GRASS_TILE_M)
			var gl_uvs := PackedVector2Array()
			gl_uvs.resize(vertices.size())
			for vi in vertices.size():
				var world_pos := vertices[vi] + chunk_center
				var d := world_pos.normalized()
				var lon := atan2(-d.z, d.x)
				var lat := asin(clampf(d.y, -1.0, 1.0))
				var x_m := lon * data.radius
				var y_m := lat * data.radius
				gl_uvs[vi] = Vector2(x_m / GRASS_TILE_M - _gl_u_off, y_m / GRASS_TILE_M - _gl_v_off)
			var gl_arrays: Array = []
			gl_arrays.resize(Mesh.ARRAY_MAX)
			gl_arrays[Mesh.ARRAY_VERTEX]  = vertices
			gl_arrays[Mesh.ARRAY_NORMAL]  = normals
			gl_arrays[Mesh.ARRAY_TEX_UV]  = gl_uvs
			gl_arrays[Mesh.ARRAY_INDEX]   = _overlay_front_up(meadow_indices, vertices, normals)
			var gl_surface_idx := mesh.get_surface_count()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, gl_arrays)
			mesh.surface_set_material(gl_surface_idx, gl_mat)

	# --- forest_ground: leaf-litter texture overlay on temperate forest ------
	# Same pattern as the meadow grass overlay — tiled lon/lat UVs on a shared
	# vertex buffer, drawn as an extra surface replacing the base terrain.
	if forest_ground_indices.size() > 0:
		var fg_mat: Material = data.get_forest_ground_material()
		if fg_mat:
			fg_mat = own_overlay(fg_mat)
			if fg_mat is BaseMaterial3D:
				(fg_mat as BaseMaterial3D).heightmap_enabled = false
				(fg_mat as BaseMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED
			var _fg_tile_m: float = ForestTemperateForestTerrain.TILE_M
			var _fg_cd := chunk_center.normalized()
			var _fg_clon := atan2(-_fg_cd.z, _fg_cd.x)
			var _fg_clat := asin(clampf(_fg_cd.y, -1.0, 1.0))
			var _fg_u_off := floorf(_fg_clon * data.radius / _fg_tile_m)
			var _fg_v_off := floorf(_fg_clat * data.radius / _fg_tile_m)
			var fg_uvs := PackedVector2Array()
			fg_uvs.resize(vertices.size())
			for vi in vertices.size():
				var world_pos := vertices[vi] + chunk_center
				var d := world_pos.normalized()
				var lon := atan2(-d.z, d.x)
				var lat := asin(clampf(d.y, -1.0, 1.0))
				var x_m := lon * data.radius
				var y_m := lat * data.radius
				fg_uvs[vi] = Vector2(x_m / _fg_tile_m - _fg_u_off, y_m / _fg_tile_m - _fg_v_off)
			var fg_arrays: Array = []
			fg_arrays.resize(Mesh.ARRAY_MAX)
			fg_arrays[Mesh.ARRAY_VERTEX]  = vertices
			fg_arrays[Mesh.ARRAY_NORMAL]  = normals
			fg_arrays[Mesh.ARRAY_TEX_UV]  = fg_uvs
			fg_arrays[Mesh.ARRAY_INDEX]   = _overlay_front_up(forest_ground_indices, vertices, normals)
			var fg_surface_idx := mesh.get_surface_count()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, fg_arrays)
			mesh.surface_set_material(fg_surface_idx, fg_mat)

	# --- cliff: ORMMaterial3D overlay on steep cliff faces -------------------
	# Only triangles within the cliff biome whose face normal is nearly
	# vertical get this overlay.  Tiled UVs use the same lon/lat projection
	# as lunar ground / meadow.
	if cliff_indices.size() > 0:
		var cl_mat: Material = data.get_cliff_material()
		if cl_mat:
			cl_mat = own_overlay(cl_mat)
			if cl_mat is BaseMaterial3D:
				(cl_mat as BaseMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED
				# Disable heightmap/parallax — deep parallax displaces pixels
				# independently per chunk, creating visible seams at boundaries.
				(cl_mat as BaseMaterial3D).heightmap_enabled = false
			var _cl_tile_m := RockyLandformCliffTerrain.TILE_M
			var _cl_cd := chunk_center.normalized()
			var _cl_clon := atan2(-_cl_cd.z, _cl_cd.x)
			var _cl_clat := asin(clampf(_cl_cd.y, -1.0, 1.0))
			var _cl_u_off := floorf(_cl_clon * data.radius / _cl_tile_m)
			var _cl_v_off := floorf(_cl_clat * data.radius / _cl_tile_m)
			var cl_uvs := PackedVector2Array()
			cl_uvs.resize(vertices.size())
			for vi in vertices.size():
				var world_pos := vertices[vi] + chunk_center
				var d := world_pos.normalized()
				var lon := atan2(-d.z, d.x)
				var lat := asin(clampf(d.y, -1.0, 1.0))
				var x_m := lon * data.radius
				var y_m := lat * data.radius
				cl_uvs[vi] = Vector2(x_m / _cl_tile_m - _cl_u_off, y_m / _cl_tile_m - _cl_v_off)
			var cl_arrays: Array = []
			cl_arrays.resize(Mesh.ARRAY_MAX)
			cl_arrays[Mesh.ARRAY_VERTEX]  = vertices
			cl_arrays[Mesh.ARRAY_NORMAL]  = normals
			cl_arrays[Mesh.ARRAY_TEX_UV]  = cl_uvs
			cl_arrays[Mesh.ARRAY_INDEX]   = _overlay_front_up(cliff_indices, vertices, normals)
			var cl_surface_idx := mesh.get_surface_count()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, cl_arrays)
			mesh.surface_set_material(cl_surface_idx, cl_mat)

	if _ph: _ot = _lap(prof, "s_base", _ot)
	# --- road: biome-adaptive texture overlay on terrain --------------------
	# Roads are independent strip meshes extruded from centerline data,
	# not derived from terrain grid quads.  This gives pixel-accurate width
	# regardless of terrain mesh resolution.
	#
	# UVs are flow-aligned (U = along road, V = across road) so the
	# texture follows the road direction.
	#
	# Material selection: highways/roads → fixed asphalt; paths/trails →
	# biome-adaptive (e.g. path_grass in meadow, path_dirt in forest).
	if has_road_overlap and _road_overlay_wanted:
		# Every slab and bed of the mesh: local to the chunk centre, visual too, wound outward.
		var _rd_target := RoadRibbon.Target.new(data.radius * PI / 180.0, data.radius, cc_f32, true, true)
		var _rd_cbb: Array[Vector2]
		if hp_mode:
			_rd_cbb = _cbb  # Reuse HEALPix bbox computed earlier.
		# Group slab geometry by material path — see _road_group().
		var road_groups: Dictionary = {}

		# _road_arr holds this chunk's own pieces from the pack, already clipped.
		var _rd_sources: Array = _road_arr

		# Profiled lines — railways and graded roads — leave the ribbon path:
		# their bed is built at the profile's altitude by GradeBed below. One
		# WITHOUT a profile (tiles not available at warm-up) stays here and
		# gets the terrain-hugging slab on its material — the degraded mode.
		var _rw_zones: Array = []

		# The slab's height sampler — the one the collision builder uses too,
		# so the slab the client draws is the slab the server collides with.
		var _rd_height_at := func(d: Vector3) -> float:
			return data.sample_height_boundary(d, _export_ipix,
					-1, Vector2i(-1, -1), null, _sample_nside, _frame, _crack_vtx_spacing, CrackCarve.NONE)
		var _max_seg_deg := _ribbon_pitch_deg(_rd_cbb, res)
		# A village road (VillageRoad) lies on the village's ground: the plane of its bed and the pads
		# on it, which the raw relief knows nothing of — on a slope the ribbon floated metres above.
		var _rd_village_at: Callable = _rd_height_at
		if PlanetChunk.has_village_zone(_rd_sources):
			_rd_village_at = PlanetChunk.village_ground_sampler(_rw_ctx if not _rw_ctx.is_empty() else _rw_shave,
					_rd_height_at)

		for _rd_zone in _rd_sources:
			var _rd_rt := RoadTerrain.get_road_type(_rd_zone)
			if GradeSettings.is_profiled(_rd_zone):
				var _rw_prof: Dictionary = data.get_grade_profile(
					int(_rd_zone.get("feature_id", -1)), hp_nside)
				if not _rw_prof.is_empty():
					_rw_zones.append([_rd_zone, _rw_prof])
					continue
			# Half-width in metres, then degrees. The pack pre-computes both
			# (width_m is the total width, halved once by the decoder); the
			# legacy path gets them from RoadTerrain.prepare_zone(). This is
			# where `half_width_deg` used to be ambiguous: BiomeQuery filled it
			# with width/2 in METRES and prepare_zone() overwrote it in degrees.
			var _rd_hw_m: float = float(_rd_zone.get(
				"half_width_m", RoadTerrain.get_half_width_m(_rd_zone)))
			var _rd_tile_m: float = RoadTerrain.get_tile_size(_rd_rt)
			var _rd_cl_full: PackedVector2Array = _rd_zone.get(
				"centerline", PackedVector2Array())
			if _rd_cl_full.size() < 2:
				continue
			# Distance from the road's TRUE start for each stored point. The
			# pack carries it so the asphalt UVs stay continuous where one
			# chunk's piece meets the next; without it every chunk would restart
			# at 0 and the texture would jump at every boundary.
			var _rd_cum_full: PackedFloat64Array = _rd_zone.get(
				"_cum_lengths", PackedFloat64Array())

			var _rd_surf := _road_surface_for(data, _rd_cl_full, _rd_rt,
					_pz_zones, _corundum_bd)
			var grp := _road_group(road_groups, _rd_surf["mat_path"], _rd_tile_m,
					_rd_surf["uv_mode"], _rd_surf["tinted"])

			# Take the ribbon out from under the bridges. Only the pack path can
			# be cut: the exclusion intervals are stated in absolute along-road
			# distances, which the legacy BiomeQuery path does not carry — and
			# which has no bridges either, since detection needs whole roads
			# from the pack.
			#
			# The result is a LIST of pieces, each of which gets its own strip
			# base and its own index run below. Dropping the vertices instead
			# would not open a hole: the strip builder joins consecutive pairs,
			# so it would stretch one quad straight over the gorge.
			var _rd_pieces: Array = [[_rd_cl_full, _rd_cum_full]]
			if _rd_cum_full.size() == _rd_cl_full.size():
				# Decks AND building pads: a ribbon stops under both.
				var _rd_excl: Array = data.road_exclusions_for_feature(
					int(_rd_zone.get("feature_id", -1)))
				if not _rd_excl.is_empty():
					_rd_pieces = RoadCut.split(
						_rd_cl_full, _rd_cum_full, _rd_excl)

			# One slab per carriageway: a highway's two strips leave the median
			# gap open (the ground shows through), any other road is one strip.
			var _rd_layout := RoadTerrain.lane_layout(
					_rd_rt, RoadTerrain.lanes_of(_rd_zone), _rd_hw_m)
			# The whole road: where this piece meets the next tile's, both end on its perpendicular.
			var _rd_whole := PlanetChunk.whole_line_of(data, int(_rd_zone.get("feature_id", -1)))
			for _rd_piece in _rd_pieces:
				for _rd_strip in _rd_layout["strips"]:
					_road_group_append_slab(road_groups, grp, _rd_surf, _rd_tile_m,
							RoadRibbon.emit_strip(
									_rd_piece[0], _rd_piece[1], _rd_strip, _rd_target, _max_seg_deg,
									PlanetChunk.sunk(_rd_village_at, _rd_zone) if bool(_rd_zone.get("village", false))
											else _rd_height_at,
									_rd_surf["uv_mode"], _rd_tile_m, _rd_surf["tint"],
									RoadRibbon.Edges.new(RoadTerrain.edge_bevels(_rd_strip, _rd_layout), _rd_whole)))

		# --- profiled bed: level top on the profile, skirts to the ground -----
		# Railways (ballast) and graded roads (asphalt, or melted corundum on
		# the plateau) share this builder; each zone goes to the road_groups
		# entry of its own bed material, so the UV recentring and the surface
		# emission below serve them unchanged. A highway bed's median strip
		# goes to the structure group instead of being left open.
		# The stations are spaced on the chunk's own vertex pitch, the same
		# rule the collision builder applies, so the two beds are one geometry.
		if not _rw_zones.is_empty() and hp_mode:
			var _rw_step_m := HEALPix.pixel_side_length(hp_nside, data.radius) \
					/ float(res) * 0.5
			var _rw_sampler := func(d: Vector3) -> float:
				return data.sample_height_boundary(d, _export_ipix, -1,
						Vector2i(-1, -1), null, _sample_nside, _frame, _crack_vtx_spacing, CrackCarve.NONE)
			var _rw_smat := GradeSettings.STRUCTURE_MATERIAL_PATH
			var _rw_stile := RoadTerrain.get_tile_size("railway")
			for _rw_pair in _rw_zones:
				var _rw_zone: Dictionary = _rw_pair[0]
				var _rw_prof: Dictionary = _rw_pair[1]
				var _rw_fid := int(_rw_zone.get("feature_id", -1))
				var _rw_rt := RoadTerrain.get_road_type(_rw_zone)
				var _rw_cl: PackedVector2Array = _rw_zone.get("centerline", PackedVector2Array())
				var _rw_cum: PackedFloat64Array = _rw_zone.get("_cum_lengths", PackedFloat64Array())
				# The bed material: ballast / asphalt from the profile, or the
				# corundum surface when this highway crosses the plateau.
				var _rw_surf := _road_surface_for(data, _rw_cl, _rw_rt,
						_pz_zones, _corundum_bd)
				var _rw_mat: String = _rw_surf["mat_path"] if _rw_surf["tinted"] \
						else GradeSettings.bed_material_of(_rw_zone)
				var _rw_grp := _road_group(road_groups, _rw_mat,
						RoadTerrain.get_tile_size(_rw_rt), _rw_surf["uv_mode"],
						_rw_surf["tinted"])
				var _rw_bed := GradeBed.build_piece(_rw_cl, _rw_cum,
					_rw_prof, data.get_grade_exclusions_for_feature(_rw_fid),
					_rd_target, _rw_sampler, _rw_step_m, _rw_surf["uv_mode"], _rw_surf["tint"],
					PlanetChunk.whole_line_of(data, _rw_fid))
				_road_group_append_slab(road_groups, _rw_grp, _rw_surf,
						RoadTerrain.get_tile_size(_rw_rt), _rw_bed)
				var _rw_median: Dictionary = _rw_bed["median"]
				if not (_rw_median["verts"] as PackedVector3Array).is_empty():
					_road_group_append(_road_group(road_groups, _rw_smat, _rw_stile,
							RoadRibbon.UvMode.FLOW, false), _rw_median)
				# Tunnels (tube + headwalls) only where the grid is fine enough to
				# be carved — the same gate as the cuttings, so a coarse LOD shows
				# the mountain whole rather than a tube buried in it.
				if not _rw_ctx.is_empty():
					_road_group_append(_road_group(road_groups, _rw_smat, _rw_stile,
							RoadRibbon.UvMode.FLOW, false),
							GradeTunnel.build_piece(_rw_cl, _rw_cum, _rw_prof,
									data.radius, cc_f32, true, true, PlanetChunk.whole_line_of(data, _rw_fid)))

		# --- lava flows: the crust on the flow's DESCENT profile -------------
		# A flow with a profile is a bed like a graded road's (its channel is
		# carved by GradeBed.apply in the vertex loop, the crust sits at the
		# profile, which never rises); without one yet, a terrain-hugging slab.
		# Its colour is the GROUND's rock under each vertex, darkened by state
		# — blue crust on blue corundum. Same stations and sampler as the
		# collision builder, so the crust drawn is the crust walked on.
		if not _lava_arr.is_empty() and hp_mode:
			var _lv_step_m := HEALPix.pixel_side_length(hp_nside, data.radius) \
					/ float(res) * 0.5
			var _lv_sampler := func(d: Vector3) -> float:
				return data.sample_height_boundary(d, _export_ipix, -1,
						Vector2i(-1, -1), null, _sample_nside, _frame, _crack_vtx_spacing, CrackCarve.NONE)
			for _lv_zone in _lava_arr:
				var _lv_cl: PackedVector2Array = _lv_zone.get("centerline", PackedVector2Array())
				var _lv_cum: PackedFloat64Array = _lv_zone.get("_cum_lengths", PackedFloat64Array())
				if _lv_cl.size() < 2 or _lv_cum.size() != _lv_cl.size():
					continue
				var _lv_mat := LavaSettings.material_path_of(_lv_zone)
				var _lv_k := LavaSettings.darken_of(_lv_zone)
				var _lv_tint := func(d: Vector3, h: float = NAN) -> Color:
					var here := _query_zones_at_direction(d, _pz_zones)
					var c := road_ground_tint(data, d, here[0] if not here.is_empty() else {},
							_corundum_bd, h)
					return Color(c.r * _lv_k, c.g * _lv_k, c.b * _lv_k, 1.0)
				var _lv_surf := {"mat_path": _lv_mat, "uv_mode": RoadRibbon.UvMode.FLOW,
						"tint": _lv_tint, "tinted": true}
				var _lv_grp := _road_group(road_groups, _lv_mat, LavaSettings.TILE_M,
						RoadRibbon.UvMode.FLOW, true)
				var _lv_prof := data.get_grade_profile(int(_lv_zone.get("feature_id", -1)), hp_nside)
				if not _lv_prof.is_empty():
					_road_group_append_slab(road_groups, _lv_grp, _lv_surf, LavaSettings.TILE_M,
							GradeBed.build_piece(_lv_cl, _lv_cum, _lv_prof, [], _rd_target,
									_lv_sampler, _lv_step_m, RoadRibbon.UvMode.FLOW, _lv_tint))
				else:
					var _lv_hw := float(_lv_zone.get("half_width_m", 10.0))
					_road_group_append_slab(road_groups, _lv_grp, _lv_surf, LavaSettings.TILE_M,
							RoadRibbon.emit_strip(_lv_cl, _lv_cum, Vector2(-_lv_hw, _lv_hw),
									_rd_target, _max_seg_deg, _rd_height_at,
									RoadRibbon.UvMode.FLOW, LavaSettings.TILE_M, _lv_tint))

		# Offset flow-aligned UVs per group so values stay near zero
		# (prevents GPU float32 precision artifacts on large planets). Both
		# UV modes survive a whole-tile shift.
		for _grp_key in road_groups:
			var _off_uvs: PackedVector2Array = road_groups[_grp_key]["uvs"]
			if _off_uvs.size() == 0:
				continue
			var _min_u := _off_uvs[0].x
			var _min_v := _off_uvs[0].y
			for _ui in range(1, _off_uvs.size()):
				if _off_uvs[_ui].x < _min_u: _min_u = _off_uvs[_ui].x
				if _off_uvs[_ui].y < _min_v: _min_v = _off_uvs[_ui].y
			var _uv_off := Vector2(floorf(_min_u), floorf(_min_v))
			for _ui in _off_uvs.size():
				_off_uvs[_ui] -= _uv_off
			road_groups[_grp_key]["uvs"] = _off_uvs

		# Emit one surface per material group using SurfaceTool for
		# tangent generation (needed by normal-mapped road materials).
		for mat_path in road_groups:
			var grp: Dictionary = road_groups[mat_path]
			var rv: PackedVector3Array = grp["verts"]
			var rn: PackedVector3Array = grp["norms"]
			var ru: PackedVector2Array = grp["uvs"]
			var rc: PackedColorArray = grp["colors"]
			var ri: PackedInt32Array = grp["indices"]
			var _tinted: bool = grp["tinted"]
			if rv.size() == 0:
				continue
			# Load the road material. This runs on a WorkerThreadPool task, so
			# the cache lookup + ResourceLoader.load + insert must be
			# serialised — an unsynchronised Dictionary write from several mesh
			# tasks at once is a live heap-corruption risk.
			var rd_mat: Material = data.get_road_material_cached(mat_path)
			if rd_mat == null:
				# Loud on purpose: a missing .tres silently dropped every road
				# surface for a long time (the old res://assets/materials/planet/
				# paths in RoadTerrain no longer existed).
				push_warning("[PlanetChunk] Road material not found: '%s' — "
					% mat_path + "road surface skipped.")
				continue
			rd_mat = road_overlay(rd_mat, mat_path)
			# Build surface via SurfaceTool so tangents are generated
			# (required for correct normal mapping on road materials).
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			for _vi in rv.size():
				st.set_normal(rn[_vi])
				st.set_uv(ru[_vi])
				if _tinted:
					st.set_color(rc[_vi])
				st.add_vertex(rv[_vi])
			for _idx in ri:
				st.add_index(_idx)
			st.generate_tangents()
			var rd_si := mesh.get_surface_count()
			st.commit(mesh)
			mesh.surface_set_material(rd_si, rd_mat)
			# Told to the assembler (meta "road_surfaces"): the road slabs and
			# beds go on their own node, hidden while a finer chunk covers
			# part of this one — see PlanetTerrain._split_road_surfaces.
			var _rd_list: PackedInt32Array = mesh.get_meta("road_surfaces", PackedInt32Array())
			_rd_list.append(rd_si)
			mesh.set_meta("road_surfaces", _rd_list)
			# And the same surface, already on its own mesh (meta "roads_mesh"),
			# built here on the worker: splitting it off on the main thread
			# meant reading every road surface back from the RenderingServer
			# and uploading it again, ~9 ms a chunk (ClientPerf asm:roads,
			# 2026-09-24). The disk cache stores it along with the mesh, so a
			# cache load skips the readback too.
			# has_meta, not get_meta(key, null): a null default counts as NO
			# default in Godot 4 and raises an error on the first surface.
			var _rd_mesh: ArrayMesh
			if mesh.has_meta("roads_mesh"):
				_rd_mesh = mesh.get_meta("roads_mesh")
			else:
				_rd_mesh = ArrayMesh.new()
				mesh.set_meta("roads_mesh", _rd_mesh)
			var _rd_out := _rd_mesh.get_surface_count()
			st.commit(_rd_mesh)
			_rd_mesh.surface_set_material(_rd_out, rd_mat)

	if _ph: _ot = _lap(prof, "s_roads", _ot)
	# --- dry_river_bed: pebble texture overlay on the carved riverbed floor ---
	# The pebble material sits directly ON the depressed terrain surface
	# UVs are FLOW-ALIGNED — U along the centerline, V across — so the
	# riverbed pebble texture follows the natural channel direction.
	if has_dry_river_bed_overlap:
		var drb_mat: Material = data.get_riverbed_material()
		if drb_mat:
			drb_mat = drb_mat.duplicate() as Material
			drb_mat.render_priority = 1
			if drb_mat is BaseMaterial3D:
				(drb_mat as BaseMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED
				# Disable heightmap deep parallax per-chunk — seams at chunk
				# boundaries from independent POM ray-marching.
				(drb_mat as BaseMaterial3D).heightmap_enabled = false

			var drb_verts := PackedVector3Array()
			var drb_norms := PackedVector3Array()
			var drb_uvs := PackedVector2Array()
			var drb_indices := PackedInt32Array()
			var drb_remap: Dictionary = {}
			var _drb_tile_m: float = ArideDesertDryRiverBedTerrain.TILE_M

			for yi in res:
				for xi in res:
					var i00 := yi * (res + 1) + xi
					var i10 := i00 + 1
					var i01 := i00 + (res + 1)
					var i11 := i01 + 1
					# Include quad if ANY corner is a dry riverbed vertex.
					if is_dry_river_bed_vertex[i00] == 0 \
							and is_dry_river_bed_vertex[i10] == 0 \
							and is_dry_river_bed_vertex[i01] == 0 \
							and is_dry_river_bed_vertex[i11] == 0:
						continue
					for orig_idx in [i00, i10, i01, i11]:
						if not drb_remap.has(orig_idx):
							var new_idx: int = drb_verts.size()
							drb_remap[orig_idx] = new_idx
							drb_verts.append(vertices[orig_idx])
							drb_norms.append(normals[orig_idx])
							var fuv: Vector2
							if is_dry_river_bed_vertex[orig_idx] == 1:
								fuv = dry_river_bed_flow_uv[orig_idx]
							else:
								# Boundary vertex — approximate with lon/lat projection.
								var _planet_pos := vertices[orig_idx] + chunk_center
								var _d := _planet_pos.normalized()
								var _lon := atan2(-_d.z, _d.x)
								var _lat := asin(clampf(_d.y, -1.0, 1.0))
								fuv = Vector2(_lon * data.radius, _lat * data.radius)
							drb_uvs.append(fuv / _drb_tile_m)
					# Two triangles for this quad.
					drb_indices.append(drb_remap[i00])
					drb_indices.append(drb_remap[i01])
					drb_indices.append(drb_remap[i10])
					drb_indices.append(drb_remap[i10])
					drb_indices.append(drb_remap[i01])
					drb_indices.append(drb_remap[i11])

			if drb_verts.size() > 0:
				var drb_arrays: Array = []
				drb_arrays.resize(Mesh.ARRAY_MAX)
				drb_arrays[Mesh.ARRAY_VERTEX]  = drb_verts
				drb_arrays[Mesh.ARRAY_NORMAL]  = drb_norms
				drb_arrays[Mesh.ARRAY_TEX_UV]  = drb_uvs
				drb_arrays[Mesh.ARRAY_INDEX]   = _overlay_front_up(drb_indices, drb_verts, drb_norms)
				var drb_surface_idx := mesh.get_surface_count()
				mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, drb_arrays)
				mesh.surface_set_material(drb_surface_idx, drb_mat)

	# --- per-chunk water overlay --------------------------------------------
	# If this chunk overlaps a liquid zone, build a mesh surface whose
	# vertices sit at the original terrain height + WATER_OFFSET.  This makes
	# the water follow the landscape contour regardless of heightmap values.
	if has_liquid_overlap:
		var liquid_mat: Material = data.get_liquid_material()
		if liquid_mat:
			# Duplicate so we can set per-planet shader parameters.
			liquid_mat = liquid_mat.duplicate() as Material

			# Collect quads that have at least one liquid vertex.
			var w_verts := PackedVector3Array()
			var w_normals := PackedVector3Array()
			var w_uvs := PackedVector2Array()
			var w_indices := PackedInt32Array()
			# Map from original vertex index → water vertex index.
			var remap: Dictionary = {}

			for yi in res:
				for xi in res:
					var i00 := yi * (res + 1) + xi
					var i10 := i00 + 1
					var i01 := i00 + (res + 1)
					var i11 := i01 + 1
					# Include the quad if ANY corner is liquid.
					if is_liquid_vertex[i00] == 0 and is_liquid_vertex[i10] == 0 \
							and is_liquid_vertex[i01] == 0 and is_liquid_vertex[i11] == 0:
						continue
					# Ensure all 4 corners are in the water vertex list.
					for orig_idx in [i00, i10, i01, i11]:
						if not remap.has(orig_idx):
							var new_idx: int = w_verts.size()
							remap[orig_idx] = new_idx
							var planet_pos := vertices[orig_idx] + chunk_center
							var dir := planet_pos.normalized()
							# Place water at original terrain height + small
							# offset so it sits right at the landscape level.
							var h: float
							if is_liquid_vertex[orig_idx] == 1:
								h = original_height[orig_idx]
							elif orig_idx < original_height.size():
								h = original_height[orig_idx]
							else:
								h = 0.0
							# Non-liquid corners of boundary quads: use the
							# terrain height from the vertex directly.
							if is_liquid_vertex[orig_idx] == 0:
								h = planet_pos.length() - data.radius
							w_verts.append(_world_to_local(dir * (data.radius + h + WATER_OFFSET), cc_f32, _wp_f32))
							w_normals.append(dir)
							w_uvs.append(uvs[orig_idx])
					# Two triangles for this quad.
					w_indices.append(remap[i00])
					w_indices.append(remap[i01])
					w_indices.append(remap[i10])
					w_indices.append(remap[i10])
					w_indices.append(remap[i01])
					w_indices.append(remap[i11])

			if w_verts.size() > 0:
				# Set shader params using average water radius for wave calc.
				var avg_water_r: float = 0.0
				for wv in w_verts:
					avg_water_r += (wv + chunk_center).length()
				avg_water_r /= float(w_verts.size())
				if liquid_mat is ShaderMaterial:
					var sm := liquid_mat as ShaderMaterial
					sm.set_shader_parameter("planet_radius", avg_water_r)
					sm.set_shader_parameter("water_level_offset", 0.0)

				var w_arrays: Array = []
				w_arrays.resize(Mesh.ARRAY_MAX)
				w_arrays[Mesh.ARRAY_VERTEX] = w_verts
				w_arrays[Mesh.ARRAY_NORMAL] = w_normals
				w_arrays[Mesh.ARRAY_TEX_UV] = w_uvs
				w_arrays[Mesh.ARRAY_INDEX]  = w_indices
				var liquid_surface_idx := mesh.get_surface_count()
				mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, w_arrays)
				mesh.surface_set_material(liquid_surface_idx, liquid_mat)

	# --- shallow water overlay (swamp, bog, marsh) --------------------------
	# Thin translucent water sheet at terrain level — no depression.
	# Placed as the next available surface after terrain (+ liquid if present).
	const SHALLOW_WATER_OFFSET := 0.3  # metres above terrain
	if has_shallow_water_overlap:
		var sw_mat: Material = data.get_shallow_water_material()
		if sw_mat:
			sw_mat = sw_mat.duplicate() as Material

			var sw_verts := PackedVector3Array()
			var sw_normals := PackedVector3Array()
			var sw_uvs := PackedVector2Array()
			var sw_colors := PackedColorArray()  # .r = edge_fade (0=edge, 1=interior)
			var sw_indices := PackedInt32Array()
			var sw_remap: Dictionary = {}
			# Fade band in metres — over this distance alpha ramps from 0 to full.
			var sw_fade_m := 20.0
			var sw_m_per_deg := data.radius * PI / 180.0

			for yi in res:
				for xi in res:
					var i00 := yi * (res + 1) + xi
					var i10 := i00 + 1
					var i01 := i00 + (res + 1)
					var i11 := i01 + 1
					# Include quad if ANY corner is shallow_water.
					if is_shallow_water_vertex[i00] == 0 \
							and is_shallow_water_vertex[i10] == 0 \
							and is_shallow_water_vertex[i01] == 0 \
							and is_shallow_water_vertex[i11] == 0:
						continue
					for orig_idx in [i00, i10, i01, i11]:
						if not sw_remap.has(orig_idx):
							var new_idx: int = sw_verts.size()
							sw_remap[orig_idx] = new_idx
							var planet_pos := vertices[orig_idx] + chunk_center
							var sdir := planet_pos.normalized()
							var h: float = planet_pos.length() - data.radius
							sw_verts.append(_world_to_local(sdir * (data.radius + h + SHALLOW_WATER_OFFSET), cc_f32, _wp_f32))
							sw_normals.append(sdir)
							sw_uvs.append(uvs[orig_idx])
							# Edge fade: distance to polygon boundary → 0..1 ramp.
							var edge_f := 1.0
							if is_shallow_water_vertex[orig_idx] == 1 and not _pz_zones.is_empty():
								var sw_lonlat := BiomeQuery._dir_to_lonlat(sdir)
								var sw_zones := _query_zones_at_direction(sdir, _pz_zones)
								for sw_z in sw_zones:
									var sw_bd := data.get_biome_by_type(sw_z.get("biome_type", ""))
									if sw_bd and sw_bd.has_shallow_water:
										var _sw_verts: Array = sw_z.get("vertices", [])
										if _sw_verts.size() >= 3:
											var _sw_poly := PackedVector2Array()
											for _sv in _sw_verts:
												_sw_poly.append(Vector2(_sv[0], _sv[1]))
											var d_deg := BiomeQuery._dist_to_polygon_edge(sw_lonlat, _sw_poly)
											var d_m := d_deg * sw_m_per_deg
											edge_f = clampf(d_m / sw_fade_m, 0.0, 1.0)
										elif sw_z.get("coverage", "") == "full":
											edge_f = 1.0
										break
							else:
								edge_f = 0.0  # non-shallow boundary vertex
							sw_colors.append(Color(edge_f, 0.0, 0.0, 1.0))
					sw_indices.append(sw_remap[i00])
					sw_indices.append(sw_remap[i01])
					sw_indices.append(sw_remap[i10])
					sw_indices.append(sw_remap[i10])
					sw_indices.append(sw_remap[i01])
					sw_indices.append(sw_remap[i11])

			if sw_verts.size() > 0:
				var avg_sw_r: float = 0.0
				for sv in sw_verts:
					avg_sw_r += (sv + chunk_center).length()
				avg_sw_r /= float(sw_verts.size())
				if sw_mat is ShaderMaterial:
					var sm := sw_mat as ShaderMaterial
					sm.set_shader_parameter("planet_radius", avg_sw_r)
					sm.set_shader_parameter("water_level_offset", 0.0)

				var sw_arrays: Array = []
				sw_arrays.resize(Mesh.ARRAY_MAX)
				sw_arrays[Mesh.ARRAY_VERTEX] = sw_verts
				sw_arrays[Mesh.ARRAY_NORMAL] = sw_normals
				sw_arrays[Mesh.ARRAY_TEX_UV] = sw_uvs
				sw_arrays[Mesh.ARRAY_COLOR]  = sw_colors
				sw_arrays[Mesh.ARRAY_INDEX]  = sw_indices
				var sw_surface_idx := mesh.get_surface_count()
				mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sw_arrays)
				mesh.surface_set_material(sw_surface_idx, sw_mat)

	# --- river water overlay ------------------------------------------------
	# Flowing water surface for river biomes.  Built as a ribbon mesh that
	# follows the centerline geometry, giving smooth edges independent of
	# the terrain grid resolution.  Each cross-section has N_ACROSS+1
	# vertices with cross_t evenly spaced from 0 (center) to 1 (edge).
	# The ribbon is clipped to the chunk lon/lat bounding box to avoid
	# double-rendering across adjacent chunks.
	if has_river_overlap:
		var rw_mat: Material = data.get_river_material()
		if rw_mat:
			rw_mat = rw_mat.duplicate() as Material

			var rw_verts := PackedVector3Array()
			var rw_normals := PackedVector3Array()
			var rw_uvs := PackedVector2Array()
			var rw_colors := PackedColorArray()  # .r = cross_t, .g = along_t
			var rw_indices := PackedInt32Array()

			# Number of vertex pairs across the half-width (center to edge).
			# Full cross-section has 2*N_HALF+1 vertices (mirrored).
			const N_HALF := 4
			const N_ACROSS := 2 * N_HALF  # divisions across full width

			# Chunk bounding box in lon/lat for clipping (already computed).
			var _rw_bb_min: Vector2 = _cbb[0] if _cbb.size() >= 2 else Vector2(-180, -90)
			var _rw_bb_max: Vector2 = _cbb[1] if _cbb.size() >= 2 else Vector2(180, 90)

			var m_per_deg := data.radius * PI / 180.0

			for _rz in _river_zones:
				var cl: PackedVector2Array = _rz.get("centerline", PackedVector2Array())
				if cl.size() < 2:
					continue
				var cum: PackedFloat64Array = _rz.get("_cum_lengths", PackedFloat64Array())
				var total_len: float = _rz.get("_total_length", 0.0)
				if total_len <= 0.0:
					continue

				# Progressive width in metres.
				var ws_m: float = _rz.get("width_start_m", 0.0)
				var we_m: float = _rz.get("width_end_m", 0.0)
				if ws_m <= 0.0 and we_m <= 0.0:
					var w: float = _rz.get("width", 10.0)
					ws_m = w
					we_m = w
				var max_hw_m: float = maxf(ws_m, we_m) * 0.5

				# Along-river step: ~1/4 of average width, clamped to [2m, 30m].
				var avg_w := (ws_m + we_m) * 0.5
				var step_m: float = clampf(avg_w * 0.25, 2.0, 30.0)

				# Resample the centerline at uniform spacing + original vertices.
				# Each sample: Vector3(lon, lat, along_m).
				var samples: Array[Vector3] = []
				samples.append(Vector3(cl[0].x, cl[0].y, 0.0))
				var accum_m := 0.0
				var next_stop := step_m
				for si in cl.size() - 1:
					var a := cl[si]
					var b := cl[si + 1]
					var seg_len: float = cum[si + 1] - cum[si] if si + 1 < cum.size() else 0.0
					if seg_len <= 0.0:
						continue
					# Emit intermediate samples within this segment.
					while next_stop < cum[si + 1]:
						var frac := (next_stop - cum[si]) / seg_len
						var pt := a.lerp(b, frac)
						samples.append(Vector3(pt.x, pt.y, next_stop))
						next_stop += step_m
					# Always emit the segment endpoint.
					accum_m = cum[si + 1]
					# Avoid duplicate if very close to last sample.
					if samples.size() == 0 or (Vector2(samples[samples.size() - 1].x, samples[samples.size() - 1].y) - b).length() * m_per_deg > 0.5:
						samples.append(Vector3(b.x, b.y, accum_m))

				if samples.size() < 2:
					continue

				# Margin in degrees for chunk clipping (half-width + one step).
				var margin_deg := (max_hw_m + step_m) / m_per_deg

				# Build ribbon cross-sections.  Each row has (N_ACROSS + 1) verts.
				var row_size := N_ACROSS + 1  # verts per cross-section
				# prev_row_start tracks the vertex index of the previous
				# in-bounds row so we only connect consecutive rows with
				# triangles (a clipped-out sample creates a gap).
				var prev_row_start: int = -1

				for si in samples.size():
					var sp := samples[si]
					var s_lon: float = sp.x
					var s_lat: float = sp.y
					var s_along_m: float = sp.z

					# Clip: skip centerline points outside chunk bounds (with margin).
					if s_lon < _rw_bb_min.x - margin_deg or s_lon > _rw_bb_max.x + margin_deg:
						prev_row_start = -1
						continue
					if s_lat < _rw_bb_min.y - margin_deg or s_lat > _rw_bb_max.y + margin_deg:
						prev_row_start = -1
						continue

					# along_t: 0 at start, 1 at end.
					var along_t: float = clampf(s_along_m / total_len, 0.0, 1.0)
					# Half-width at this position (metres).
					var hw_m: float = lerpf(ws_m, we_m, along_t) * 0.5
					var hw_deg: float = hw_m / m_per_deg

					# Tangent direction (lon/lat space) for perpendicular computation.
					var tangent: Vector2
					if si == 0:
						tangent = Vector2(samples[1].x - sp.x, samples[1].y - sp.y)
					elif si == samples.size() - 1:
						var prev_sp := samples[si - 1]
						tangent = Vector2(sp.x - prev_sp.x, sp.y - prev_sp.y)
					else:
						var prev_sp := samples[si - 1]
						var next_sp := samples[si + 1]
						tangent = Vector2(next_sp.x - prev_sp.x, next_sp.y - prev_sp.y)
					if tangent.length_squared() < 1e-20:
						tangent = Vector2(1, 0)
					tangent = tangent.normalized()
					# Perpendicular (rotate 90° counter-clockwise in lon/lat: the left).
					var perp := Vector2(-tangent.y, tangent.x)

					var this_row_start: int = rw_verts.size()

					# Generate cross-section vertices: from left edge → center → right edge.
					for ci in row_size:
						# cross_frac: -1 (left edge) → 0 (center) → +1 (right edge)
						var cross_frac: float = -1.0 + 2.0 * float(ci) / float(N_ACROSS)
						var cross_t_val: float = absf(cross_frac)  # 0=center, 1=edge
						# Position offset in lon/lat.
						var offset := perp * (cross_frac * hw_deg)
						var v_lon: float = s_lon + offset.x
						var v_lat: float = s_lat + offset.y

						var rdir := HEALPix.lonlat2vec(v_lon, v_lat)
						var h: float = data.sample_height_for_direction(rdir, -1, -1, Vector2i(-1, -1),
								null, -1, null, 0.0, CrackCarve.NONE)
						rw_verts.append(_world_to_local(
								rdir * (data.radius + h + MaritimeRiverRiverTerrain.WATER_OFFSET),
								cc_f32, _wp_f32))
						rw_normals.append(rdir)
						rw_uvs.append(PlanetData.direction_to_uv(rdir))
						rw_colors.append(Color(cross_t_val, along_t, 0.0, 1.0))

					# Connect to previous row if it was in-bounds (no gap).
					# Clockwise seen from above (Godot's front face): the row
					# runs toward +perp, on the LEFT of +along in the
					# planet's right-handed (east, north, up) frame.
					if prev_row_start >= 0:
						var r0 := prev_row_start
						var r1 := this_row_start
						for ci in N_ACROSS:
							rw_indices.append(r0 + ci)
							rw_indices.append(r0 + ci + 1)
							rw_indices.append(r1 + ci)
							rw_indices.append(r0 + ci + 1)
							rw_indices.append(r1 + ci + 1)
							rw_indices.append(r1 + ci)
					prev_row_start = this_row_start

			if rw_verts.size() > 0:
				var avg_rw_r: float = 0.0
				for rv in rw_verts:
					avg_rw_r += (rv + chunk_center).length()
				avg_rw_r /= float(rw_verts.size())

				if rw_mat is ShaderMaterial:
					var sm := rw_mat as ShaderMaterial
					sm.set_shader_parameter("planet_radius", avg_rw_r)
					sm.set_shader_parameter("water_level_offset", 0.0)
					# Set flow direction from the first river zone found.
					if not river_zone_for_flow.is_empty():
						var center_dir := chunk_center.normalized()
						if center_dir.length_squared() < 0.5:
							center_dir = Vector3.UP
						var center_lonlat := BiomeQuery._dir_to_lonlat(center_dir)
						var flow_vec := BiomeQuery.get_flow_vector(
								river_zone_for_flow, center_lonlat)
						sm.set_shader_parameter("flow_dir", flow_vec)

				var rw_arrays: Array = []
				rw_arrays.resize(Mesh.ARRAY_MAX)
				rw_arrays[Mesh.ARRAY_VERTEX] = rw_verts
				rw_arrays[Mesh.ARRAY_NORMAL] = rw_normals
				rw_arrays[Mesh.ARRAY_TEX_UV] = rw_uvs
				rw_arrays[Mesh.ARRAY_COLOR]  = rw_colors
				rw_arrays[Mesh.ARRAY_INDEX]  = rw_indices
				var rw_surface_idx := mesh.get_surface_count()
				mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, rw_arrays)
				mesh.surface_set_material(rw_surface_idx, rw_mat)

	# --- level sea (PlanetData.sea_surface) ---------------------------------
	# From the FINAL ground vertices (the C# vertex loop's or the GDScript one's, every carve and relief done):
	# the depth it bakes is measured against the ground as drawn. Last surface, after the roads.
	if hp_mode and data.sea_surface:
		var _t_sea := Time.get_ticks_usec()
		var _sea_built := add_sea_surface(mesh, data, vertices, _morph_steps, indices, res, grid_dirs, cc_f32,
				stitch if edge_stitch_applies(data, hp_nside) else 0)
		prof["sea"] = Time.get_ticks_usec() - _t_sea  # what the sea costs a chunk, dry ones included
		prof["sea_built"] = 1 if _sea_built else 0

	if _ph:
		var _now := Time.get_ticks_usec()
		prof["surface"] = _now - _t_phase
		prof["total"] = _now - _t_start
		if _pf:
			prof["tile"] = PlanetData.prof_thread_tile_usec() - _t_tile0

	# Zéro = tous les sommets ont lu leur propre tuile ; le mesh est persistable.
	mesh.set_meta("provisional_climbs", data.climb_count())
	return CaveTerrainCut.mesh(mesh, chunk_center, data.stargrot_placements_for_chunk(hp_nside), data,
			_cell_m(data, hp_nside, resolution))


## Side (m) of a HEALPix chunk's grid cell, INF off the HEALPix path (a cave cut then keeps the clipped heights).
static func _cell_m(data: PlanetData, hp_nside: int, resolution: int) -> float:
	if hp_nside <= 0 or resolution <= 0:
		return INF
	return data.radius * sqrt(PI / 3.0) / float(hp_nside) / float(resolution)


## Generate a [ConcavePolygonShape3D] for server-side collision.
## Uses the same cube-sphere + heightmap projection at a (usually lower)
## resolution to keep collision cheap.
static func generate_collision_shape(
		data: PlanetData,
		face: int,
		u_min: float, u_max: float,
		v_min: float, v_max: float,
		resolution: int,
		hp_nside: int = 0,
		hp_ipix: int = -1) -> ConcavePolygonShape3D:

	var hp_mode := hp_nside > 0
	var res := resolution
	var u_step := (u_max - u_min) / float(res) if not hp_mode else 0.0
	var v_step := (v_max - v_min) / float(res) if not hp_mode else 0.0
	# Combien de sommets vont lire un ancêtre faute d'avoir leur tuile ? La réponse
	# voyage avec la forme (méta "provisional_climbs") et décide si elle a le droit
	# d'aller dans le cache disque. Voir PlanetData.climb_mark().
	data.climb_reset()

	var grid_dirs: Array[PackedVector3Array] = []
	var _export_ipix: int = -1
	# Collision-grid vertex spacing (m) — feeds the crack LOD fade.  The server
	# collision grid is ~397 m/vertex, far coarser than a ~500 m crack, so the
	# fade zeroes the carve here (and skips the expensive Voronoi), which is what
	# keeps the server framerate up.  Cracks are carved only where the grid is
	# fine enough to actually represent them.
	var _col_crack_spacing := 0.0
	# The POI spheres kept whole, same subset rule as the mesh; and whether
	# any mask (POI or mountain) applies at all.
	var _col_crack_pois: Array = []
	var _col_crack_masked := false
	# Height tile is separate from _export_ipix: _export_ipix stays at export_nside
	# for recipe lookups (craters/zones/features), while heights read the pyramid
	# level matching this chunk's own nside so collision matches the rendered mesh.
	var _height_nside := data.sample_nside_for(hp_nside)
	var _height_ipix: int = -1
	if hp_mode:
		grid_dirs = HEALPix.get_pixel_grid(hp_nside, hp_ipix, res)
		if res > 0:
			_col_crack_spacing = HEALPix.pixel_side_length(hp_nside, 1.0) \
					* data.radius / float(res)
		if hp_nside >= data.export_nside:
			_export_ipix = hp_ipix
			var _ns := hp_nside
			while _ns > data.export_nside:
				_export_ipix >>= 2
				_ns /= 2
			_height_ipix = _export_ipix
		elif hp_nside == _height_nside:
			# Pyramid coarse chunk: one baked tile at the chunk's own level.
			_height_ipix = hp_ipix
		# else: coarser than coarsest baked level (or legacy flat) → leave -1
		# so each vertex resolves via vec2pix at _height_nside (matches builder 1).

	# ── Fetch recipe data for collision overlap detection ─────────
	var _col_pz_zones: Array = []
	var _col_lf_arr: Array = []
	var _col_cr_arr: Array = []
	# Profiled beds ride their own profile, not the terrain, so unlike the road
	# ribbon they DO get collision — built into this very shape (same origin,
	# same lifetime) from the chunk's own clipped pieces.
	var _col_rw: Array = []
	# Terrain-hugging roads are slabs with their own collision too (RoadRibbon):
	# every road piece of the chunk that is NOT built on a profile — a
	# profiled line whose profile is missing falls back here like the mesh.
	var _col_rd: Array = []
	if hp_mode:
		var _col_eipix := _export_ipix
		_col_pz_zones = data.get_chunk_populate_zones(_col_eipix)
		_col_lf_arr = data.get_chunk_linear_features(_col_eipix)
		_col_cr_arr = data.get_chunk_craters(_col_eipix)
		for _rd_r in data.get_roads_for_chunk(hp_nside, hp_ipix):
			if not RoadTerrain.is_road_zone(_rd_r):
				continue
			if GradeSettings.is_profiled(_rd_r):
				var _rw_p: Dictionary = data.get_grade_profile(int(_rd_r.get("feature_id", -1)))
				if not _rw_p.is_empty():
					_col_rw.append([_rd_r, _rw_p])
					continue
			_col_rd.append(_rd_r)
		# Lava flows: a crust with collision like a profiled bed (the channel
		# is carved in the vertex loop below), or a terrain-hugging slab.
		if data.has_lava():
			for _lv_r in data.get_lava_for_chunk(hp_nside, hp_ipix):
				var _lv_p: Dictionary = data.get_grade_profile(int(_lv_r.get("feature_id", -1)))
				if not _lv_p.is_empty():
					_col_rw.append([_lv_r, _lv_p])
				else:
					_col_rd.append(_lv_r)
	# Profiled-line cuttings and building pads, on the same finest-grid gate as
	# the visual mesh.
	var _col_rw_ctx: Dictionary = {}
	var _col_rw_band := PackedByteArray()
	var _col_rw_h := PackedFloat64Array()
	if hp_mode and GradeBed.has_work(data):
		_col_rw_ctx = GradeBed.make_ctx(data, hp_nside, hp_ipix, _col_crack_spacing)
		if not _col_rw_ctx.is_empty():
			_col_rw_band.resize((res + 1) * (res + 1))
			_col_rw_h.resize((res + 1) * (res + 1))
	# Cave openings, as the mesh's (CaveRefine).
	if hp_mode and res > 0:
		var _cv_zones := CaveRefine.zones(data, hp_nside, hp_ipix, _col_crack_spacing)
		if not _cv_zones.is_empty():
			if _col_rw_ctx.is_empty():
				_col_rw_ctx = {"m_per_deg": data.radius * PI / 180.0,
						"floor_margin": GradeBed.floor_margin_m(_col_crack_spacing)}
				_col_rw_band.resize((res + 1) * (res + 1))
				_col_rw_h.resize((res + 1) * (res + 1))
			_col_rw_ctx["caves"] = _cv_zones

	var has_liquid_overlap := false
	var has_linear_overlap := false
	var has_point_overlap := false
	var has_crater_overlap := false
	var has_cliff_overlap := false
	var has_river_overlap := false
	var _col_river_zones: Array[Dictionary] = []
	# Biome relief (same gate, same roads, same call as generate_mesh_healpix).
	var has_relief_overlap := false
	var _col_relief_bds: Array = []

	# Populate zones (polygon/point biomes).
	for _pz in _col_pz_zones:
		var _bt: String = _pz.get("biome_type", "")
		var _bd = data.biome_of_zone(_pz)
		if _bd == null:
			continue
		if _bd.has_relief():
			has_relief_overlap = true
			_col_relief_bds.append(_bd)
		if _bd.is_liquid and data.has_ocean:
			has_liquid_overlap = true
		if CaveTerrain.is_cave_biome(_bd) \
				or VolcanicGeothermalIceGeyserTerrain.matches_zone(_bd) \
				or VolcanicGeothermalMineralThermalSourceTerrain.matches_zone(_bd):
			has_point_overlap = true
		if SpatialCraterTerrain.is_crater_biome(_bd):
			has_crater_overlap = true
		if RockyLandformCliffTerrain.matches_zone(_bd):
			has_cliff_overlap = true
	var _col_relief_roads: Array = []
	var _col_relief_fade := PackedFloat32Array()
	var _col_relief_mpd := data.radius * PI / 180.0
	if has_relief_overlap and hp_mode:
		_col_relief_roads = BiomeRelief.gather_roads(data, hp_nside, hp_ipix)
		_col_relief_fade = relief_fades(data, _col_relief_bds, grid_dirs, res, _col_crack_spacing, hp_nside, hp_ipix)

	# Linear features.
	for _lf in _col_lf_arr:
		var _lt: String = _lf.get("type", "")
		var _lcl: Array = _lf.get("centerline", [])
		if _lcl.size() < 2:
			continue
		if _lt == "maritime_river-river":
			has_river_overlap = true
			_col_river_zones.append(_lf)
		elif _lt == "rocky_landform-canyon" or _lt == "icy-ice_crevasse" \
				or _lt == "aride_desert-dry_river_bed" \
				or _lt == "rocky_landform-pressure_canyon":
			has_linear_overlap = true

	# Craters.
	if not _col_cr_arr.is_empty():
		has_crater_overlap = true

	# Pre-prepare river zones.
	if has_river_overlap:
		for _rz in _col_river_zones:
			var _rcl: Array = _rz.get("centerline", [])
			if _rcl.size() >= 2:
				MaritimeRiverRiverTerrain.prepare_zone(_rz, data.radius)

	# ── Recipe crater data (collision) ─────────────────────────────
	var _col_recipe_craters: Array = _col_cr_arr

	# ── Pre-query compact craters from recipe ──────────────────────
	var _col_compact_craters: Array = _col_cr_arr

	# Build vertex grid
	var grid: Array[Vector3] = []
	grid.resize((res + 1) * (res + 1))
	# Vertices the crack network carved: the quad diagonal follows them, as in the mesh.
	var _col_carved := PackedByteArray()
	_col_carved.resize((res + 1) * (res + 1))

	# Même cadre que le constructeur visuel (voir generate_mesh_healpix). Il remplace les trois
	# précalculs passés à la main : ceux-ci décrivaient la tuile DEMANDÉE, et restaient en
	# place quand un pack creux faisait remonter l'échantillonnage à un ancêtre — la
	# collision lisait alors le terrain à côté du rendu. Le cadre est indexé par tuile,
	# donc il ne peut pas se désynchroniser.
	var _frame: PlanetData.TileFrame = data.make_tile_frame() if hp_mode else null
	if _frame != null:
		data.prepare_mountain_frame(_frame, hp_nside, hp_ipix)
		# The POI subset of the mesh builder (CrackCarve.prepare_frame, one formula).
		CrackCarve.prepare_frame(data, _frame, hp_nside, hp_ipix)
		if data.corundum_default_biome:
			_col_crack_pois = _frame.crack_pois
			_col_crack_masked = not _col_crack_pois.is_empty() or data.mountains_active() or data.has_pack_canyons()

	# The whole loop in C#, by the pass the drawn mesh takes: the same values as the loop below, which then only
	# does the vertices left to it. Not where a feature is looked for in every zone holding the vertex.
	var _col_state := PackedByteArray()
	if native_verts_refusal(false, hp_mode, _frame, has_river_overlap or has_liquid_overlap, false,
			has_linear_overlap or has_point_overlap or has_cliff_overlap, not _col_recipe_craters.is_empty()) == "":
		var _col_v := _native_collision_verts(data, _frame, grid_dirs, res,
				{"ipix": _height_ipix, "nside": _height_nside, "spacing": _col_crack_spacing}, _col_pz_zones,
				[_col_relief_roads, _col_relief_fade], _col_rw_ctx, _col_crack_masked)
		if not _col_v.is_empty():
			_col_state = _col_v[0]
			grid.assign(Array(_col_v[1] as PackedVector3Array))
			_col_carved = _col_v[2]
			if not _col_rw_ctx.is_empty():
				_col_rw_band = _col_v[3]
				_col_rw_h = _col_v[4]
	for yi in res + 1:
		for xi in res + 1:
			if not _col_state.is_empty() and _col_state[yi * (res + 1) + xi] == 1:
				continue
			var dir: Vector3
			var height: float
			# The crack zone rule and the rim snap, BEFORE the height is read:
			# the same snap as the mesh (crack_rim_snap, every vertex, border
			# included — the neighbouring collision chunk on the same grid
			# moves it the same way — RIM_SNAP_PITCHES of this grid's pitch),
			# so on the fine collision grid the physics rim is the rendered
			# rim. The edge distance it returns feeds the carve below — one
			# Voronoi per vertex.
			var _cor_here := data.corundum_default_biome
			var _col_crack_d := INF
			# The zone of a vertex is read at its GRID direction, as the mesh does
			# (first_zone, before the snap): the zone lists are clipped to this
			# chunk's export tile, and a vertex the snap slid into the next tile
			# found none there — no relief, a 14 cm step against the chunks of
			# that tile (tarsis_3, 39.551 W 24.789 N, crack floor). Distances
			# (relief, cliff edge, point centre) still use the snapped dir.
			var _zone_dir: Vector3
			if hp_mode:
				dir = grid_dirs[yi][xi]
				_zone_dir = dir
				var _is_border := xi == 0 or xi == res or yi == 0 or yi == res
				if _cor_here and not _col_pz_zones.is_empty():
					var _cor_zones := _query_zones_at_direction(_zone_dir, _col_pz_zones)
					_cor_here = data.cracks_apply_to_zone(
							_cor_zones[0] if not _cor_zones.is_empty() else {})
				if _cor_here:
					var _snap := ArideDesertCorundumPlateauTerrain.crack_rim_snap(
						dir, data.radius, data.crack_spacing_m, data.crack_width_m,
						_col_crack_spacing, _col_crack_spacing * RIM_SNAP_PITCHES, data.crack_noise())
					if not _snap_lands_on_wall(data, dir, _snap, _col_crack_masked,
							_col_crack_pois, _frame):
						_snap = Vector4(dir.x, dir.y, dir.z, INF)
					dir = Vector3(_snap.x, _snap.y, _snap.z)
					_col_crack_d = _snap.w
				if _is_border:
					height = data.sample_height_boundary(dir, _height_ipix,
							-1, Vector2i(-1, -1), null, _height_nside, _frame, _col_crack_spacing, CrackCarve.NONE)
				else:
					height = data.sample_height_for_direction(dir, _height_ipix,
							-1, Vector2i(-1, -1), null, _height_nside, _frame, _col_crack_spacing, CrackCarve.NONE)
			else:
				var u: float
				if xi == 0:
					u = u_min
				elif xi == res:
					u = u_max
				else:
					u = u_min + xi * u_step
				var v: float
				if yi == 0:
					v = v_min
				elif yi == res:
					v = v_max
				else:
					v = v_min + yi * v_step
				dir = PlanetData.cube_to_sphere(face, u, v)
				_zone_dir = dir
				height = data.sample_height_for_chunk(
						face, u, v, u_min, u_max, v_min, v_max)
			# Depress liquid biome zones below the water surface.
			# Rivers are carved at runtime (recipe too coarse), then
			# non-river liquids get a flat depression.
			if has_river_overlap:
				var lonlat := BiomeQuery._dir_to_lonlat(dir)
				var best_t: float = 1.0
				var best_along: float = 0.0
				var best_rzone: Dictionary = {}
				for _rz in _col_river_zones:
					var _rcl: PackedVector2Array = _rz.get("centerline", PackedVector2Array())
					if _rcl.size() < 2:
						continue
					var cs := BiomeQuery.get_cross_section_t(_rz, lonlat)
					var t: float = cs.t
					if t < best_t:
						best_t = t
						best_along = cs.along_t
						best_rzone = _rz
				if best_t < 1.0 and not best_rzone.is_empty():
					var ws: float = best_rzone.get("width_start_m", 0.0)
					var we: float = best_rzone.get("width_end_m", 0.0)
					var width_here: float
					if ws > 0.0 or we > 0.0:
						width_here = lerpf(ws, we, best_along)
					else:
						width_here = best_rzone.get("width", 10.0)
					var zdepth: float = width_here * MaritimeRiverRiverTerrain.DEPTH_RATIO
					if zdepth < 0.5:
						zdepth = 0.5
					height -= zdepth * (1.0 - best_t * best_t)
				elif has_liquid_overlap:
					# Not inside a river — check populate zones for liquid.
					var _lq_zones := _query_zones_at_direction(_zone_dir, _col_pz_zones)
					for _lq_z in _lq_zones:
						var _lq_bd := data.get_biome_by_type(_lq_z.get("biome_type", ""))
						if _lq_bd and _lq_bd.is_liquid:
							height -= 10.0
							break
			elif has_liquid_overlap:
				var _lq_zones := _query_zones_at_direction(_zone_dir, _col_pz_zones)
				for _lq_z in _lq_zones:
					var _lq_bd := data.get_biome_by_type(_lq_z.get("biome_type", ""))
					if _lq_bd and _lq_bd.is_liquid:
						height -= 10.0
						break
			# Linear depression — iterate recipe linear features.
			if has_linear_overlap:
				var _lin_lonlat := BiomeQuery._dir_to_lonlat(dir)
				for _lin_z in _col_lf_arr:
					var _lin_type: String = _lin_z.get("type", "")
					if _lin_type == "volcanic_geothermal-lava_river" \
							or _lin_type == "maritime_river-river":
						continue
					var _lin_cl: PackedVector2Array = _lin_z.get("centerline", PackedVector2Array())
					if _lin_cl.size() < 2:
						continue
					var _lin_depth_m: float = RockyLandformCanyonTerrain.DEFAULT_DEPTH_M
					match _lin_type:
						"rocky_landform-canyon":
							RockyLandformCanyonTerrain.prepare_zone(_lin_z, data.radius)
							_lin_depth_m = RockyLandformCanyonTerrain.DEFAULT_DEPTH_M
						"icy-ice_crevasse":
							IcyIceCrevasseTerrain.prepare_zone(_lin_z, data.radius)
							_lin_depth_m = IcyIceCrevasseTerrain.DEFAULT_DEPTH_M
						"aride_desert-dry_river_bed":
							ArideDesertDryRiverBedTerrain.prepare_zone(_lin_z, data.radius)
							_lin_depth_m = ArideDesertDryRiverBedTerrain.DEFAULT_DEPTH_M
						"rocky_landform-pressure_canyon":
							RockyLandformPressureCanyonTerrain.prepare_zone(_lin_z, data.radius)
							_lin_depth_m = RockyLandformPressureCanyonTerrain.DEFAULT_DEPTH_M
						_:
							RockyLandformCanyonTerrain.prepare_zone(_lin_z, data.radius)
					var _lin_cs := BiomeQuery.get_cross_section_t(_lin_z, _lin_lonlat)
					var ct: float = _lin_cs.t
					if ct < 1.0:
						var cdepth: float = _lin_z.get("depth_override", 0.0)
						if cdepth <= 0.0:
							cdepth = _lin_depth_m
						var ct2 := ct * ct
						height -= cdepth * (1.0 - ct2 * ct2)
						break
			# Point depression — query populate zones for point biomes.
			var _is_hole_vertex := false
			if has_point_overlap:
				var _pt_zones := _query_zones_at_direction(_zone_dir, _col_pz_zones)
				for pz in _pt_zones:
					var pbd := data.get_biome_by_type(pz.get("biome_type", ""))
					if pbd == null:
						continue
					var _pt_radius: float = 0.0
					var _pt_depth: float = 0.0
					var _pt_hole_radius: float = 0.0
					var _pt_has_hole := false
					if CaveTerrain.is_cave_biome(pbd):
						_pt_radius = CaveTerrain.ENTRANCE_RADIUS_M
						_pt_depth = CaveTerrain.ENTRANCE_DEPTH_M
						_pt_hole_radius = CaveTerrain.HOLE_RADIUS_M
						_pt_has_hole = true
					elif VolcanicGeothermalIceGeyserTerrain.matches_zone(pbd):
						_pt_radius = VolcanicGeothermalIceGeyserTerrain.DEPRESSION_RADIUS_M
						_pt_depth = VolcanicGeothermalIceGeyserTerrain.DEPRESSION_DEPTH_M
					elif VolcanicGeothermalMineralThermalSourceTerrain.matches_zone(pbd):
						_pt_radius = VolcanicGeothermalMineralThermalSourceTerrain.DEPRESSION_RADIUS_M
						_pt_depth = VolcanicGeothermalMineralThermalSourceTerrain.DEPRESSION_DEPTH_M
					if _pt_radius > 0.0:
						var ccentroid := Vector2.ZERO
						var _pz_cov: String = pz.get("coverage", "")
						var _has_cen := false
						if _pz_cov == "point":
							ccentroid = Vector2(pz.get("lon", 0.0), pz.get("lat", 0.0))
							_has_cen = true
						else:
							var _pzverts: Array = pz.get("vertices", [])
							if _pzverts.size() >= 3:
								for _pvt in _pzverts:
									ccentroid += Vector2(_pvt[0], _pvt[1])
								ccentroid /= float(_pzverts.size())
								_has_cen = true
						if _has_cen:
							var clonlat := BiomeQuery._dir_to_lonlat(dir)
							var cm_per_deg := data.radius * PI / 180.0
							var cdist_m := (clonlat - ccentroid).length() * cm_per_deg
							if cdist_m < _pt_radius:
								if _pt_has_hole and cdist_m < _pt_hole_radius:
									var hole_dir := CaveTerrain.lonlat_to_dir(ccentroid)
									grid[yi * (res + 1) + xi] = hole_dir * (data.radius + height - _pt_depth)
									_is_hole_vertex = true
									break
								else:
									var tc: float
									if _pt_has_hole:
										tc = (cdist_m - _pt_hole_radius) / (_pt_radius - _pt_hole_radius)
									else:
										tc = cdist_m / _pt_radius
									height -= _pt_depth * (1.0 - tc * tc)
					break
			# ── Recipe crater displacement (collision) ─────────────
			if not _col_recipe_craters.is_empty():
				height += SpatialCraterTerrain.apply_craters(
					dir, _col_recipe_craters, data.radius)

			# ── Cliff displacement (collision) ─────────────────────
			if has_cliff_overlap:
				var _cl_zones := _query_zones_at_direction(_zone_dir, _col_pz_zones)
				for _clz in _cl_zones:
					var _clbd := data.get_biome_by_type(_clz.get("biome_type", ""))
					if _clbd and RockyLandformCliffTerrain.matches_zone(_clbd):
						var _cl_poly := _zone_outline(_clz)
						if _cl_poly.size() >= 3:
							var _cl_ll := BiomeQuery._dir_to_lonlat(dir)
							var _cl_mpd := data.radius * PI / 180.0
							var _cl_dist := BiomeQuery._dist_to_polygon_edge(_cl_ll, _cl_poly) * _cl_mpd
							var _cl_drop: float = _clz.get("depth", 0.0)
							if _cl_drop <= 0.0:
								_cl_drop = RockyLandformCliffTerrain.DROP_M
							height -= RockyLandformCliffTerrain.height_offset(_cl_dist, _cl_drop)
						break

			# ── Biome relief (collision) ───────────────────────────
			# The mesh takes the FIRST zone containing the vertex and its biome;
			# same rule here, same pure offset, same road flattening.
			if has_relief_overlap:
				var _rl_zones := _query_zones_at_direction(_zone_dir, _col_pz_zones)
				if not _rl_zones.is_empty():
					var _rl_bd := data.biome_of_zone(_rl_zones[0])
					if BiomeRelief.visible_at(_rl_bd, _col_crack_spacing):
						var _rl_w := BiomeRelief.road_weight(HEALPix.vec2lonlat(dir),
								_col_relief_roads, _col_relief_mpd, _col_crack_spacing) * data.relief_left(dir)
						if not _col_relief_fade.is_empty():
							_rl_w *= _col_relief_fade[yi * (res + 1) + xi]
						if _rl_w > 0.0:
							height += _rl_w * BiomeRelief.offset(dir, data.radius, _rl_bd, _col_crack_spacing)

			# ── Corundum crack network (collision) ─────────────────
			# Same pure crack_offset() and params as the visual mesh, with the
			# same LOD fade keyed on this grid's spacing — so where the collision
			# grid is fine enough it matches the client, and where it's too coarse
			# it fades to flat (and skips the Voronoi → server stays fast).
			# Same zone rule too: the mesh carves only where the FIRST zone
			# containing the vertex leaves the ground corundum
			# (PlanetData.cracks_apply_to_zone).
			if _cor_here and not hp_mode and not _col_pz_zones.is_empty():
				var _cor_zones := _query_zones_at_direction(_zone_dir, _col_pz_zones)
				_cor_here = data.cracks_apply_to_zone(
						_cor_zones[0] if not _cor_zones.is_empty() else {})
			if _cor_here:
				var _col_w := 1.0
				if _col_crack_masked:
					_col_w = data.crack_factor(dir, _col_crack_pois, _frame)
				if _col_w > 0.0:
					if not hp_mode:
						_col_crack_d = ArideDesertCorundumPlateauTerrain.crack_edge_distance_m(
							dir, data.radius, data.crack_spacing_m,
							data.crack_width_m, _col_crack_spacing, data.crack_noise())
					var _col_off := ArideDesertCorundumPlateauTerrain.crack_offset_from_edge(
						_col_crack_d, data.crack_width_m, data.crack_depth_m) * _col_w
					height += _col_off
					if _col_off < 0.0:
						_col_carved[yi * (res + 1) + xi] = 1

			# ── Profiled-line cutting, then building pad (collision) ─
			if not _col_rw_ctx.is_empty():
				var _rw_carved := GradeBed.apply(height, HEALPix.vec2lonlat(dir), _col_rw_ctx)
				if _rw_carved != height:
					height = _rw_carved
					_col_rw_band[yi * (res + 1) + xi] = 1
				_col_rw_h[yi * (res + 1) + xi] = height

			# ── Write final vertex position ────────────────────────
			if not _is_hole_vertex:
				grid[yi * (res + 1) + xi] = dir * (data.radius + height)

	# Build triangle face array (3 vertices per triangle, packed sequentially).
	# Rebase vertices onto a chunk-local origin BEFORE packing into the
	# float32 PackedVector3Array.  At absolute planet scale (~6,000,000 m)
	# float32 has ~0.5 m ULP, which quantises the collision triangles and
	# displaces them from the client visual mesh — the mesh is likewise built
	# relative to this same snapped origin.  grid[] holds double-precision
	# Vector3s, so the subtraction is exact and only the small local offset is
	# stored as float32.  The caller offsets the CollisionShape3D by col_origin
	# in double precision (see PlanetTerrain._chunk_collision_origin).
	var col_origin := snap_to_f32(HEALPix.pix2vec_nest(hp_nside, hp_ipix) * data.radius) \
			if hp_mode else Vector3.ZERO
	var faces := PackedVector3Array()
	faces.resize(res * res * 6)
	var fi := 0
	# The mesh's pack-canyon diagonals (GradeRefine.pack_flips), from the same samples.
	var _col_pk_samples := PackedFloat64Array()
	if hp_mode and res > 0 and _frame != null:
		_col_pk_samples = GradeRefine.pack_samples(data, hp_nside, hp_ipix, res, grid_dirs,
				{"frame": _frame, "ipix": _height_ipix, "nside": _height_nside, "spacing": _col_crack_spacing})
	var _col_pk_flips := GradeRefine.pack_flips(res, _col_pk_samples)
	# The dunes as the drawn mesh cuts them (DuneMesh, _cut_faces).
	var _col_dune: RefCounted = null
	if hp_mode and res > 0:
		var _col_heights := PackedFloat32Array()
		_col_heights.resize(grid.size())
		for _gi in grid.size():
			_col_heights[_gi] = grid[_gi].length() - data.radius
		var _col_at := PackedVector3Array(grid)
		_col_dune = DuneMesh.begin(data, flat_dirs(grid_dirs), res, _col_crack_spacing, _col_heights, _col_at,
				{"band": _col_rw_band, "carved": _col_carved})
		if _col_dune != null:
			grid.assign(Array(_col_dune.Grid(_col_at) as PackedVector3Array))
	for yi in res:
		for xi in res:
			var i := yi * (res + 1) + xi
			# The mesh's diagonal, by the same rule on the same carve.
			if _quad_flips(_col_carved, i, res, _col_pk_flips, yi * res + xi):
				faces[fi]     = grid[i + 1]       - col_origin
				faces[fi + 1] = grid[i]           - col_origin
				faces[fi + 2] = grid[i + res + 2] - col_origin
				faces[fi + 3] = grid[i + res + 2] - col_origin
				faces[fi + 4] = grid[i]           - col_origin
				faces[fi + 5] = grid[i + res + 1] - col_origin
			else:
				faces[fi]     = grid[i]           - col_origin
				faces[fi + 1] = grid[i + res + 1] - col_origin
				faces[fi + 2] = grid[i + 1]       - col_origin
				faces[fi + 3] = grid[i + 1]       - col_origin
				faces[fi + 4] = grid[i + res + 1] - col_origin
				faces[fi + 5] = grid[i + res + 2] - col_origin
			fi += 6
	# The ground alone, for the broken rock of the canyons' walls (CanyonBlocks): the grid, then the refinement patch.
	var _cy_ground := faces.duplicate() if hp_mode and data.has_pack_canyons() else PackedVector3Array()
	var _cy_quads := PackedByteArray()
	if hp_mode and _cor_col_walls(data, _col_crack_spacing):
		faces.append_array(_canal_wall_faces(data, grid, _col_carved, res, _col_pk_flips, col_origin, _col_crack_spacing))
		faces.append_array(PlateauBlocks.collision_faces(data, hp_nside, hp_ipix, grid, grid_dirs, col_origin, _col_pz_zones,
				_col_crack_masked, _col_crack_pois, _frame))

	if _col_dune != null and _col_rw_ctx.is_empty():
		faces = _cut_faces(faces, res, PackedByteArray(), _col_dune, _faces_outward(faces, hp_nside, hp_ipix), col_origin)

	# ── Profiled lines: refinement patch, bed, tunnels (collision) ───
	# Wound with the grid's own sign, so the one-shot flip in
	# PlanetTerrain._make_chunk_collision_body (navmesh CW-front) treats bed
	# and ground alike. Stations on the collision grid's pitch, like the mesh.
	var _nova_fine: Array = []
	var _col_gone := PackedByteArray()  # the cells the refinement draws
	if not _col_rw.is_empty() or not _col_rw_ctx.is_empty() or not _col_rd.is_empty():
		var _rw_outward := _faces_outward(faces, hp_nside, hp_ipix)
		var _rw_step_m := HEALPix.pixel_side_length(hp_nside, data.radius) \
				/ float(res) * 0.5
		# The collision's slabs and beds: faces only, local to its origin, wound like its grid.
		var _col_target := RoadRibbon.Target.new(data.radius * PI / 180.0, data.radius, col_origin, false,
				_rw_outward)
		# The canonical tile on an export-tile border, as the mesh's samplers.
		# Crack carved for the refinement patch only (CrackCarve.AUTO, see
		# generate_mesh_healpix); the bed's skirts and the road slabs read the plateau
		# (NONE) like the mesh's: with the canyon floor, a bed running under a
		# deck dropped two 180 m skirts into the gorge — invisible walls under
		# the bridge (tarsis_3, 39.561 W 24.842 N).
		var _rw_ref_sampler := func(d: Vector3) -> float:
			return data.sample_height_boundary(d, _height_ipix, -1,
					Vector2i(-1, -1), null, _height_nside, _frame, _col_crack_spacing, CrackCarve.AUTO)
		var _rw_sampler := func(d: Vector3) -> float:
			return data.sample_height_boundary(d, _height_ipix, -1,
					Vector2i(-1, -1), null, _height_nside, _frame, _col_crack_spacing, CrackCarve.NONE)
		# The same patch the mesh builder gets (same grid, same inputs): the
		# refined cells' coarse faces are dropped and the patch's appended.
		if not _col_rw_ctx.is_empty():
			var _rw_ref := GradeRefine.build(data, hp_nside, hp_ipix,
					GradeRefine.Grid.new(res, grid_dirs, _col_rw_h, _col_rw_band, PackedByteArray(), grid),
					_col_rw_ctx, _rw_ref_sampler, _rw_outward, {},
					{"frame": _frame, "ipix": _height_ipix, "nside": _height_nside, "spacing": _col_crack_spacing},
					_col_pk_samples)
			faces = _cut_faces(faces, res, _rw_ref.get("quads", PackedByteArray()), _col_dune, _rw_outward, col_origin)
			if not _rw_ref.is_empty():
				_nova_fine = _rw_ref.get("fine", [])
				_col_gone = _rw_ref["quads"]
				var _rf_pos: Array = _rw_ref["pos"]
				var _rf_n := (res + 1) * (res + 1)
				var _rf_from := faces.size()
				for _ti in (_rw_ref["tris"] as PackedInt32Array):
					if _ti < _rf_n:
						faces.append(grid[_ti] - col_origin)
					else:
						faces.append((_rf_pos[_ti - _rf_n] as Vector3) - col_origin)
				if not _cy_ground.is_empty():
					_cy_ground.append_array(faces.slice(_rf_from))
					_cy_quads = _rw_ref["quads"]
		for _rw_pair in _col_rw:
			var _rw_zone: Dictionary = _rw_pair[0]
			var _rw_cl: PackedVector2Array = _rw_zone.get("centerline", PackedVector2Array())
			var _rw_cum: PackedFloat64Array = _rw_zone.get("_cum_lengths", PackedFloat64Array())
			var _rw_cfid := int(_rw_zone.get("feature_id", -1))
			var _rw_bed := GradeBed.build_piece(_rw_cl, _rw_cum, _rw_pair[1],
				data.get_grade_exclusions_for_feature(_rw_cfid),
				_col_target, _rw_sampler, _rw_step_m, RoadRibbon.UvMode.FLOW, Callable(),
				PlanetChunk.whole_line_of(data, _rw_cfid))
			faces.append_array(_rw_bed["faces"])
			if not _col_rw_ctx.is_empty():
				var _rw_tun := GradeTunnel.build_piece(_rw_cl, _rw_cum, _rw_pair[1],
					data.radius, col_origin, false, _rw_outward, PlanetChunk.whole_line_of(data, _rw_cfid))
				faces.append_array(_rw_tun["faces"])
		# Road slabs: the same strips, stations and sampler as the mesh's
		# RoadRibbon.emit_strip calls, minus the visual arrays.
		if not _col_rd.is_empty():
			var _rd_pitch := _ribbon_pitch_deg(_healpix_lonlat_bbox(hp_nside, hp_ipix), res)
			var _rd_village_col: Callable = _rw_sampler
			if PlanetChunk.has_village_zone(_col_rd):
				_rd_village_col = PlanetChunk.village_ground_sampler(_col_rw_ctx, _rw_sampler)
			for _rd_zone in _col_rd:
				var _rd_cl: PackedVector2Array = _rd_zone.get("centerline", PackedVector2Array())
				var _rd_cum: PackedFloat64Array = _rd_zone.get("_cum_lengths", PackedFloat64Array())
				var _rd_hw_m: float = float(_rd_zone.get(
					"half_width_m", RoadTerrain.get_half_width_m(_rd_zone)))
				var _rd_pieces: Array = [[_rd_cl, _rd_cum]]
				if _rd_cum.size() == _rd_cl.size():
					var _rd_excl: Array = data.road_exclusions_for_feature(
						int(_rd_zone.get("feature_id", -1)))
					if not _rd_excl.is_empty():
						_rd_pieces = RoadCut.split(_rd_cl, _rd_cum, _rd_excl)
				var _rd_layout := RoadTerrain.lane_layout(
						RoadTerrain.get_road_type(_rd_zone),
						RoadTerrain.lanes_of(_rd_zone), _rd_hw_m)
				var _rd_whole := PlanetChunk.whole_line_of(data, int(_rd_zone.get("feature_id", -1)))
				for _rd_piece in _rd_pieces:
					for _rd_strip in _rd_layout["strips"]:
						faces.append_array(RoadRibbon.emit_strip(
								_rd_piece[0], _rd_piece[1], _rd_strip, _col_target, _rd_pitch,
								PlanetChunk.sunk(_rd_village_col, _rd_zone) if bool(_rd_zone.get("village", false))
										else _rw_sampler,
								RoadRibbon.UvMode.FLOW, 8.0, Callable(),
								RoadRibbon.Edges.new(RoadTerrain.edge_bevels(_rd_strip, _rd_layout), _rd_whole))["faces"])
	if not _cy_ground.is_empty():
		faces.append_array(CanyonBlocks.collision_faces(data, hp_nside, hp_ipix, _cy_ground, _cy_quads, col_origin))
	if hp_mode and _cor_col_walls(data, _col_crack_spacing) and _col_carved.has(1):
		# The heap at the foot of the canals' walls, on the mesh's floor (CanalTalus).
		var _heap := CanalTalus.native_for(data, col_origin, _col_crack_spacing)
		var _points := PackedVector3Array()
		for _p: Vector3 in grid:
			_points.append(_p - col_origin)
		faces.append_array(CanalTalus.faces(_heap, CanalTalus.floor_of(_heap, col_origin, _points, res, _col_carved, _col_rw_band,
				_col_gone, func(d: Vector3) -> float:
					return data.crack_factor(d, _col_crack_pois, _frame) if _col_crack_masked else 1.0)))

	var shape := ConcavePolygonShape3D.new()
	# Zéro = tous les sommets ont lu leur propre tuile ; la forme est persistable.
	shape.set_meta("provisional_climbs", data.climb_count())
	shape.set_meta("verts_served", _col_state.count(1))  # by the C# pass, for the tests
	# The grid itself on a Nova body's finest chunks, as the client's mesh keeps it ("nova_grid", chunk-local):
	# the scattered rocks stand on these triangles, and the server lays their colliders from it (NovaRockCollision).
	if hp_mode and data.nova_relief != null and hp_nside >= (1 << data.max_quadtree_depth):
		var _nova_grid := PackedVector3Array()
		_nova_grid.resize(grid.size())
		for _gi in grid.size():
			_nova_grid[_gi] = grid[_gi] - col_origin
		shape.set_meta("nova_grid", _nova_grid)
		_nova_fine = DuneMesh.ground_of(_col_dune, data.radius, _nova_fine)
		if not _cy_ground.is_empty():
			_nova_fine = CanyonBlocks.ground_of(_nova_fine, data, col_origin,
					[_cy_ground, PackedInt32Array(range(_cy_ground.size())), _cy_quads],
					PackedVector3Array() if _col_pk_flips.is_empty() else _nova_grid)
		shape.set_meta("nova_fine", _nova_fine)
	# Collide from BOTH sides. Unlike the visual mesh, the collision faces get
	# no winding correction, so their one-sided front can end up facing inward
	# (toward the planet centre) — leaving bodies to fall straight through the
	# surface from above. Double-sided collision makes the terrain solid
	# regardless of triangle winding.
	shape.backface_collision = true
	shape.set_faces(CaveTerrainCut.collision_faces(faces, col_origin, data.stargrot_placements(), data,
			_cell_m(data, hp_nside, res)))
	return shape


# ------------------------------------------------------------------
# Level sea (PlanetData.sea_surface)
# ------------------------------------------------------------------

## Name of the level sea's surface in a chunk mesh: PlanetTerrain finds it by it (its material, the stand-ins).
const SEA_SURFACE := "sea"
## Bump when what a chunk bakes for its sea changes: PlanetTerrain folds it into the chunk cache key.
## 3: the sea's own mesh rides along (SEA_MESH_META).
const SEA_BAKE_VERSION := 3
## Meta of a chunk mesh holding its sea surface again, on an ArrayMesh of its own (built by the worker, saved with
## the chunk in the disk cache): PlanetTerrain draws it with a MeshInstance3D of its own (no shadow, its own
## material) without reading the surface back from the RenderingServer.
const SEA_MESH_META := &"sea_mesh"


## The add_surface_from_arrays flags that rebuild a sea surface of format [param format]: its custom channels.
static func sea_surface_flags(format: int) -> int:
	var flags := 0
	for shift: int in [Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT, Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT]:
		flags |= format & (Mesh.ARRAY_FORMAT_CUSTOM_MASK << shift)
	return flags


## Adds the level sea to [param mesh] when the chunk's drawn ground goes below the body's sea level
## (PlanetData.sea_level; up to PlanetData.sea_shore_band_m above it, for a swash band): the chunk's own grid of
## (res + 1)² vertices, each at radius + sea level on its grid direction (chunk-local, float32, as the ground's),
## split on the ground's own diagonals ([param tris], whose first res² × 6 entries are the grid quads), keeping the
## quads with a corner under water or less than the band above it. The shore is where the drawn ground crosses
## the level: the depth test draws it, and the material can cut it from the depth each vertex carries.
##
## Per vertex: UV = (depth, depth on the parent's shape), m — sea level minus the drawn ground's altitude, negative
## on land; the LOD morph eases from the second to the first, as it eases the ground ([param ground_steps], the
## ground's morph steps unpacked; the sea's own, CUSTOM2, follow the same rule). CUSTOM1.xyz = the horizontal
## gradient of the depth in the chunk frame (m per m: it points out to sea, its length is the bed's slope; one-sided
## on the chunk's border), w unused. NORMAL = the radial. An edge stitched to a coarser neighbour ([param stitch])
## puts its odd vertices on the coarse chord, where that neighbour's sea runs. No skirts: the grid edges meet
## their neighbours' (same directions, same level). Returns whether a surface was added.
static func add_sea_surface(mesh: ArrayMesh, data: PlanetData, ground: PackedVector3Array,
		ground_steps: PackedFloat32Array, tris: PackedInt32Array, res: int, grid_dirs: Array[PackedVector3Array],
		cc_f32: Vector3, stitch: int) -> bool:
	var stride := res + 1
	var n := stride * stride
	if res < 1 or ground.size() < n or tris.size() < res * res * 6 or grid_dirs.size() < stride:
		return false
	var r := data.radius
	var sea := data.sea_level()
	var band := maxf(data.sea_shore_band_m, 0.0)
	var stepped := ground_steps.size() >= n * 4
	# The drawn ground's altitude at every grid vertex, and on its parent's shape (doubles).
	var alt := PackedFloat64Array()
	alt.resize(n)
	var alt_parent := PackedFloat64Array()
	alt_parent.resize(n)
	var low := INF
	for i in n:
		var g := cc_f32 + ground[i]
		alt[i] = g.length() - r
		alt_parent[i] = alt[i]
		if stepped:
			alt_parent[i] = (g + Vector3(ground_steps[i * 4], ground_steps[i * 4 + 1], ground_steps[i * 4 + 2])).length() - r
		low = minf(low, minf(alt[i], alt_parent[i]))
	if low >= sea + band:
		return false  # dry chunk: no surface at all
	var wp := PackedFloat32Array([0.0, 0.0, 0.0])
	var verts := PackedVector3Array()
	verts.resize(n)
	var normals := PackedVector3Array()
	normals.resize(n)
	for yi in stride:
		var row: PackedVector3Array = grid_dirs[yi]
		for xi in stride:
			var d: Vector3 = row[xi]
			verts[yi * stride + xi] = _world_to_local(d * (r + sea), cc_f32, wp)
			normals[yi * stride + xi] = d
	if stitch != 0 and res % 2 == 0:
		for bit: int in [STITCH_LEFT, STITCH_RIGHT, STITCH_BOTTOM, STITCH_TOP]:
			if stitch & bit == 0:
				continue
			for k in range(1, stride, 2):
				var a := verts[_sea_edge_index(bit, k - 1, res)]
				var b := verts[_sea_edge_index(bit, k + 1, res)]
				verts[_sea_edge_index(bit, k, res)] = snap_to_f32((a + b) * 0.5)
	var steps := lod_morph_offsets_for(verts, res) if stepped else PackedFloat32Array()
	var depth := PackedVector2Array()
	depth.resize(n)
	for i in n:
		var w := cc_f32 + verts[i]
		var d_own := w.length() - r - alt[i]
		var d_parent := d_own
		if not steps.is_empty():
			d_parent = (w + Vector3(steps[i * 4], steps[i * 4 + 1], steps[i * 4 + 2])).length() - r - alt_parent[i]
		depth[i] = Vector2(d_own, d_parent)
	# The ground's triangles turn counter-clockwise seen from outside (its materials are two-sided); Godot's front
	# faces are clockwise, and the sea is drawn one-sided: each triangle is taken the other way round.
	var flip := true
	if tris.size() >= 3:
		var t0 := verts[tris[1]] - verts[tris[0]]
		flip = t0.cross(verts[tris[2]] - verts[tris[0]]).dot(normals[tris[0]]) > 0.0
	# Ocean step 6b, a computed beach (PlanetData.shore_profile): no sea behind the berm's crest above the still water.
	# The band (1.8 m for the swash up the face) also covered the back-beach hollow (+0.6 m), which the run-up filled
	# like a bathtub (its front is a height, it knows no crest). A vertex is "behind" when above the still water and
	# farther inland than the crest (the profile's own distance, ShoreProfile.crest_x); a quad all of whose corners are
	# behind keeps no sea.
	var behind := PackedByteArray()
	if data.shore_on():
		behind.resize(n)
		var crest := ShoreProfile.crest_x(data.shore_constants())
		for yi in stride:
			var row: PackedVector3Array = grid_dirs[yi]
			for xi in stride:
				var i := yi * stride + xi
				if depth[i].x <= 0.0 and depth[i].y <= 0.0:
					# Over the band it holds no sea anyway: counted behind, so it does not keep its quad alive.
					var high := depth[i].x <= -band and depth[i].y <= -band
					behind[i] = 1 if high or data.shore_at(row[xi]).y > crest else 0
	# No sea under a river that comes down to it: its own water stands there (RiverWater), the waves would come through.
	if data.has_rivers():
		if behind.is_empty():
			behind.resize(n)
		for i in n:
			if behind[i] == 0:
				@warning_ignore("integer_division")
				behind[i] = 1 if data._river_native.Covers(grid_dirs[i / stride][i % stride]) else 0
	var idx := PackedInt32Array()
	for q in res * res:
		@warning_ignore("integer_division")
		var i00 := (q / res) * stride + q % res
		if not behind.is_empty() and behind[i00] == 1 and behind[i00 + 1] == 1 and behind[i00 + stride] == 1 \
				and behind[i00 + stride + 1] == 1:
			continue
		for c: int in [i00, i00 + 1, i00 + stride, i00 + stride + 1]:
			if depth[c].x > -band or depth[c].y > -band:
				for t in range(q * 6, q * 6 + 6, 3):
					idx.append(tris[t])
					idx.append(tris[t + 2] if flip else tris[t + 1])
					idx.append(tris[t + 1] if flip else tris[t + 2])
				break
	if idx.is_empty():
		return false
	# The depth's gradient along the surface: from the grid neighbours (central inside, one-sided on the border),
	# the vector g with g . ex = depth step along x and g . ey = depth step along y.
	var grad := PackedFloat32Array()
	grad.resize(n * 4)
	for yi in stride:
		for xi in stride:
			var i := yi * stride + xi
			var ia := i - 1 if xi > 0 else i
			var ib := i + 1 if xi < res else i
			var ja := i - stride if yi > 0 else i
			var jb := i + stride if yi < res else i
			var ex := verts[ib] - verts[ia]
			var ey := verts[jb] - verts[ja]
			var dx := depth[ib].x - depth[ia].x
			var dy := depth[jb].x - depth[ja].x
			var xx := ex.dot(ex)
			var xy := ex.dot(ey)
			var yy := ey.dot(ey)
			var det := xx * yy - xy * xy
			if det <= 0.0:
				continue
			var g := ex * ((dx * yy - dy * xy) / det) + ey * ((dy * xx - dx * xy) / det)
			grad[i * 4] = g.x
			grad[i * 4 + 1] = g.y
			grad[i * 4 + 2] = g.z
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = depth
	arrays[Mesh.ARRAY_CUSTOM1] = grad
	arrays[Mesh.ARRAY_INDEX] = idx
	var fmt := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT
	if not steps.is_empty():
		arrays[Mesh.ARRAY_CUSTOM2] = pack_half4(steps)
		fmt |= Mesh.ARRAY_CUSTOM_RGBA_HALF << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT
	var s := mesh.get_surface_count()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, fmt)
	mesh.surface_set_name(s, SEA_SURFACE)
	mesh.surface_set_material(s, data.sea_surface_material())
	var own := ArrayMesh.new()
	own.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, fmt)
	own.surface_set_name(0, SEA_SURFACE)
	mesh.set_meta(SEA_MESH_META, own)
	return true


## Vertex index of the [param k]-th vertex along the grid edge [param bit] (STITCH_*) of a (res + 1)² grid.
static func _sea_edge_index(bit: int, k: int, res: int) -> int:
	match bit:
		STITCH_LEFT:
			return k * (res + 1)
		STITCH_RIGHT:
			return k * (res + 1) + res
		STITCH_BOTTOM:
			return k
	return res * (res + 1) + k


# ------------------------------------------------------------------
# LOD-seam stitch
# ------------------------------------------------------------------

## True when a chunk at [param hp_nside] must honour a stitch mask.
##
## Two adjacent chunks one quadtree level apart only share their border when
## the finer one's odd border vertices sit on the coarser one's chords. Both
## read the same tile whenever the PARENT is finer than export_nside, and
## that tile's bilinear knots (texel centres) then fall ON parent grid points,
## never strictly between two of them — so the finer chunk's own samples
## already lie on the chords, bit-exact, and no stitch is needed. From the
## parent == export_nside level down, either the knots sit at the parent's
## cell midpoints (the seam is off by the local slope change × half a cell)
## or the parent reads a coarser pyramid tile altogether (a whole other
## relief, tens of metres on a dune crest): those levels stitch.
static func edge_stitch_applies(data: PlanetData, hp_nside: int) -> bool:
	# Finer than 2 x export_nside a chunk's edge lies on the tiles' texel lines, along which the bilinear relief is
	# straight: the coarser neighbour's chord. The shore profile bends it (PlanetData.shore_profile): stitched too.
	if data.shore_on() and hp_nside >= 2:
		return true
	return hp_nside >= 2 and hp_nside <= 2 * data.export_nside


## Fill [param edge_out] (vertex index → base height) for every edge of the
## [param stitch] mask, and [param blend_out] (vertex index → Vector2(weight,
## parent-level height)) for the rows behind them.
##
## Stitched edge: even vertices along the edge ARE parent grid points — they
## take the parent level's own sample (sample_height_boundary at the parent's
## pyramid level, the very call the coarser neighbour makes for that point);
## odd vertices take the CHORD midpoint of their two even neighbours, i.e.
## exactly where the coarser mesh draws its straight edge. Corners are even
## on both of their edges, so a corner is parent-sampled whenever either
## edge is stitched — and its mate across the unstitched edge, which faces
## the same coarse neighbour diagonally, resolves it the same way.
##
## Blend rows exist only when the parent reads a different pyramid tile than
## the chunk: they ramp the interior from the parent's relief (row 0) to the
## chunk's own over STITCH_BLEND_ROWS cells. Same tile → the interior already
## agrees with the edge and the ramp is skipped.
static func _stitch_edge_heights(data: PlanetData, hp_nside: int, hp_ipix: int,
		res: int, grid_dirs: Array[PackedVector3Array], stitch: int,
		frame: PlanetData.TileFrame, edge_out: Dictionary, blend_out: Dictionary,
		vtx_spacing_m: float = 0.0) -> void:
	if res < 2 or res % 2 != 0:
		return
	# The coarser neighbour builds those border points on a grid of TWICE this
	# pitch: the mountain octaves it carries are the ones of that pitch, so the
	# parent rows — and the cliff check against them — must be evaluated there,
	# or an octave the parent drops would open the seam / refuse every stitch
	# inside a massif.
	var p_spacing := vtx_spacing_m * 2.0
	@warning_ignore("integer_division")
	var p_nside: int = hp_nside / 2
	var p_sample := data.sample_nside_for(p_nside)
	# Chain ipix at the parent's sample level — same resolution rule as the
	# chunk's own _export_ipix in generate_mesh_healpix, one level up.
	var p_chain: int = -1
	if p_nside >= data.export_nside:
		p_chain = hp_ipix >> 2
		var _ns := p_nside
		while _ns > data.export_nside:
			p_chain >>= 2
			_ns /= 2
	elif p_nside == p_sample:
		p_chain = hp_ipix >> 2
	var stride := res + 1
	var r := data.radius

	# Vertex indices of each stitched edge, in order along the edge.
	var edges: Array[PackedInt32Array] = []
	var edge_bit_list: Array[int] = []
	if stitch & STITCH_LEFT:
		var e := PackedInt32Array()
		for yi in stride:
			e.append(yi * stride)
		edges.append(e)
		edge_bit_list.append(STITCH_LEFT)
	if stitch & STITCH_RIGHT:
		var e := PackedInt32Array()
		for yi in stride:
			e.append(yi * stride + res)
		edges.append(e)
		edge_bit_list.append(STITCH_RIGHT)
	if stitch & STITCH_BOTTOM:
		var e := PackedInt32Array()
		for xi in stride:
			e.append(xi)
		edges.append(e)
		edge_bit_list.append(STITCH_BOTTOM)
	if stitch & STITCH_TOP:
		var e := PackedInt32Array()
		for xi in stride:
			e.append(res * stride + xi)
		edges.append(e)
		edge_bit_list.append(STITCH_TOP)

	var own_sample := data.sample_nside_for(hp_nside)
	var same_level := p_sample == own_sample
	var cell_m: float = (grid_dirs[0][0] as Vector3).angle_to(grid_dirs[0][1]) * r
	# Rows the bend is spread over: the blend band when the parent reads
	# another tile level, the single border cell when it reads the same one.
	var bend_rows: int = 1 if same_level or STITCH_BLEND_ROWS < 2 else STITCH_BLEND_ROWS
	var max_step: float = STITCH_MAX_SLOPE * float(bend_rows) * cell_m
	var kept := 0  # edges actually stitched, as STITCH_* bits
	var ei := 0
	for e in edges:
		var bit: int = edge_bit_list[ei]
		ei += 1
		var hs := PackedFloat64Array()
		hs.resize(stride)
		for k in range(0, stride, 2):
			var idx := e[k]
			if edge_out.has(idx):  # corner already resolved by the other edge
				hs[k] = edge_out[idx]
				continue
			@warning_ignore("integer_division")
			var d: Vector3 = grid_dirs[idx / stride][idx % stride]
			hs[k] = data.sample_height_boundary(d, p_chain, -1, Vector2i(-1, -1),
					null, p_sample, frame, p_spacing, CrackCarve.NONE)
		for k in range(1, stride, 2):
			var ia := e[k - 1]
			var ib := e[k + 1]
			@warning_ignore("integer_division")
			var pa: Vector3 = grid_dirs[ia / stride][ia % stride] * (r + hs[k - 1])
			@warning_ignore("integer_division")
			var pb: Vector3 = grid_dirs[ib / stride][ib % stride] * (r + hs[k + 1])
			hs[k] = ((pa + pb) * 0.5).length() - r
		# How far the parent's border is from the chunk's own surface there.
		var worst := 0.0
		for k in stride:
			var idx := e[k]
			@warning_ignore("integer_division")
			var d: Vector3 = grid_dirs[idx / stride][idx % stride]
			var own := data.sample_height_boundary(d, -1, -1, Vector2i(-1, -1),
					null, own_sample, frame, p_spacing, CrackCarve.NONE)
			worst = maxf(worst, absf(hs[k] - own))
		if worst > max_step:
			continue  # cliff under the seam: skirt, not stitch
		for k in stride:
			edge_out[e[k]] = hs[k]
		kept |= bit

	if same_level or STITCH_BLEND_ROWS < 2 or kept == 0:
		return
	# Ramp rows 1 .. STITCH_BLEND_ROWS-1 behind each stitched edge. A vertex in
	# the band of two stitched edges keeps the stronger (nearer-edge) weight.
	for yi in range(1, res):
		for xi in range(1, res):
			var d_min := STITCH_BLEND_ROWS
			if kept & STITCH_LEFT:
				d_min = mini(d_min, xi)
			if kept & STITCH_RIGHT:
				d_min = mini(d_min, res - xi)
			if kept & STITCH_BOTTOM:
				d_min = mini(d_min, yi)
			if kept & STITCH_TOP:
				d_min = mini(d_min, res - yi)
			if d_min >= STITCH_BLEND_ROWS:
				continue
			var w := float(STITCH_BLEND_ROWS - d_min) / float(STITCH_BLEND_ROWS)
			var hp := data.sample_height_for_direction(grid_dirs[yi][xi], p_chain,
					-1, Vector2i(-1, -1), null, p_sample, frame, p_spacing, CrackCarve.NONE)
			blend_out[yi * stride + xi] = Vector2(w, hp)


## Generate a [ConcavePolygonShape3D] for one HEALPix terrain chunk.
## Delegates to [method generate_collision_shape] with HEALPix mode enabled.
static func generate_collision_shape_healpix(
		data: PlanetData,
		nside: int,
		ipix: int,
		resolution: int) -> ConcavePolygonShape3D:
	# The shore profile's fine part (PlanetData.shore_holds_waterline): the visual ground there is one quadtree level
	# finer than the finest (PlanetTerrain._traverse), so the collision of that finest chunk takes twice its grid —
	# the same vertices as the four visual chunks drawn over it.
	if nside >= (1 << data.max_quadtree_depth) and data.shore_fine_mesh_on() \
			and data.shore_holds_waterline(nside, ipix) == 1:
		resolution *= 2
	# Along a river's bank the visual ground is RIVER_LEVELS finer (PlanetTerrain._traverse): the same points here.
	if nside == (1 << data.max_quadtree_depth) and data.river_banks_in(nside, ipix):
		resolution = maxi(resolution, data.chunk_resolution << PlanetData.RIVER_LEVELS)
	var shape := generate_collision_shape(data, 0, 0.0, 0.0, 0.0, 0.0, resolution,
			nside, ipix)
	if shape != null and nside == (1 << data.max_quadtree_depth) and data.marsh_in(nside, ipix):
		_marsh_faces(data, shape, nside, ipix)
	return shape


## The ground of chunk ([param nside], [param ipix]), which a marsh reaches, gets the very faces that are drawn there from close by: those
## of the smallest chunks the quadtree comes down to (PlanetTerrain._traverse), 0.75 m between two points along the marsh's shores.
static func _marsh_faces(data: PlanetData, shape: ConcavePolygonShape3D, nside: int, ipix: int) -> void:
	var origin := snap_to_f32(HEALPix.pix2vec_nest(nside, ipix) * data.radius)
	var finest := nside << PlanetData.MARSH_LEVELS
	var faces := PackedVector3Array()
	var climbs := int(shape.get_meta("provisional_climbs", 0))
	var todo: Array[PackedInt64Array] = [PackedInt64Array([nside, ipix])]  # (past 32 bits)
	while not todo.is_empty():
		var at: PackedInt64Array = todo.pop_back()
		if at[0] < finest and data.river_banks_in(at[0], at[1]):
			for child: int in HEALPix.child_pixels(at[1]):
				todo.append(PackedInt64Array([at[0] * 2, child]))
			continue
		var part := generate_collision_shape(data, 0, 0.0, 0.0, 0.0, 0.0, data.chunk_resolution, at[0], at[1])
		if part == null:
			return
		climbs += int(part.get_meta("provisional_climbs", 0))
		faces.append_array(Transform3D(Basis.IDENTITY, snap_to_f32(HEALPix.pix2vec_nest(at[0], at[1]) * data.radius) - origin) * part.get_faces())
	shape.set_meta("provisional_climbs", climbs)
	shape.set_faces(faces)


# ------------------------------------------------------------------
# Internal
# ------------------------------------------------------------------

## Convert a world position to chunk-local space.
## Subtracts cc_f32 in float64 to preserve height precision, then snaps
## the small local offset to float32 for the GPU vertex buffer.
## At ±500 m local range the float32 ULP is ~60 µm — far below any
## visible seam threshold (skirt geometry covers the rest).
static func _world_to_local(world_pos: Vector3, cc_f32: Vector3,
		buf: PackedFloat32Array) -> Vector3:
	var local := world_pos - cc_f32
	buf[0] = local.x; buf[1] = local.y; buf[2] = local.z
	return Vector3(buf[0], buf[1], buf[2])


## Lon/lat bounding box (degrees) of a HEALPix chunk: its corners, edge
## midpoints and centre. Shared by the mesh and the collision builders so
## the road slab's stations fall on the same pitch on both sides.
static func _healpix_lonlat_bbox(hp_nside: int, hp_ipix: int) -> Array[Vector2]:
	var corners: Array = HEALPix.get_pixel_corners(hp_nside, hp_ipix)
	var cdir := HEALPix.pix2vec_nest(hp_nside, hp_ipix)
	var mn := Vector2(INF, INF)
	var mx := Vector2(-INF, -INF)
	var dirs: Array[Vector3] = []
	for ci in corners.size():
		dirs.append(corners[ci])
		dirs.append((corners[ci] + corners[(ci + 1) % corners.size()]).normalized())
	dirs.append(cdir)
	for d in dirs:
		var ll := HEALPix.vec2lonlat(d)
		mn.x = minf(mn.x, ll.x)
		mn.y = minf(mn.y, ll.y)
		mx.x = maxf(mx.x, ll.x)
		mx.y = maxf(mx.y, ll.y)
	return [mn, mx]


## Station pitch of the road slab, in degrees along the centerline: half the
## chunk's vertex pitch. Chunk degree span (not cube-face UV span) so the
## subdivision matches the centerline's coordinate system.
static func _ribbon_pitch_deg(cbb: Array[Vector2], res: int) -> float:
	return maxf(cbb[1].x - cbb[0].x, cbb[1].y - cbb[0].y) / float(maxi(res, 1)) * 0.5


# ------------------------------------------------------------------
# Road surface groups (generate_mesh_healpix)
# ------------------------------------------------------------------

## The chunk's own copy of an overlay's material [param source] (ground, road), to set its options on. A
## ShaderMaterial has none set here: shared as it is. Copied on a worker, it asks the main thread for its shader's
## parameters; while that one waits for a shader that every worker is too busy to compile, the game hangs for good
## (2 CPUs, in the intro, 2026-12-17).
static func own_overlay(source: Material) -> Material:
	return source.duplicate() as Material if source is BaseMaterial3D else source


## The material a chunk's road surface wears: its own copy of [param source] (the one at [param mat_path]), as an
## overlay. PlanetData.warm_road_materials makes one of each ahead, for its shader.
static func road_overlay(source: Material, mat_path: String) -> Material:
	var mat := own_overlay(source)
	if mat is BaseMaterial3D:
		var bm := mat as BaseMaterial3D
		bm.render_priority = 2
		# Disable deep parallax — auto-generated tangents are sufficient for normal mapping but parallax on a
		# flat overlay adds cost without visual benefit. The engraved corundum surface is the exception: its
		# 5 cm grooves ARE the parallax.
		bm.heightmap_enabled = bm.heightmap_enabled and RoadTerrain.keeps_parallax(mat_path)
		# Render both faces to avoid winding-order issues.
		bm.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat


## The road_groups entry for [param mat_path], created on first use: one
## surface per material, with the UV mode and vertex-tint rule of that
## material. Every group carries `colors` (padded WHITE by
## [method _road_group_append]) so the emitter can index them blindly.
static func _road_group(groups: Dictionary, mat_path: String, tile_m: float,
		uv_mode: int, tinted: bool) -> Dictionary:
	if not groups.has(mat_path):
		groups[mat_path] = {
			"verts": PackedVector3Array(),
			"norms": PackedVector3Array(),
			"uvs": PackedVector2Array(),
			"colors": PackedColorArray(),
			"indices": PackedInt32Array(),
			"tile_m": tile_m,
			"uv_mode": uv_mode,
			"tinted": tinted,
		}
	return groups[mat_path]


## Append a builder's {verts, norms, uvs, indices[, colors]} to a group,
## rebasing the indices. PackedArrays are copy-on-write, so the arrays are
## written back to the dictionary explicitly.
static func _road_group_append(grp: Dictionary, part: Dictionary) -> void:
	var pv: PackedVector3Array = part["verts"]
	if pv.is_empty():
		return
	var verts: PackedVector3Array = grp["verts"]
	var norms: PackedVector3Array = grp["norms"]
	var uvs: PackedVector2Array = grp["uvs"]
	var colors: PackedColorArray = grp["colors"]
	var indices: PackedInt32Array = grp["indices"]
	var base := verts.size()
	verts.append_array(pv)
	norms.append_array(part["norms"])
	uvs.append_array(part["uvs"])
	var pc: PackedColorArray = part.get("colors", PackedColorArray())
	if pc.size() == pv.size():
		colors.append_array(pc)
	else:
		for _i in pv.size():
			colors.append(Color.WHITE)
	for _i in (part["indices"] as PackedInt32Array):
		indices.append(base + _i)
	grp["verts"] = verts
	grp["norms"] = norms
	grp["uvs"] = uvs
	grp["colors"] = colors
	grp["indices"] = indices


## Append a slab builder's part — {…, indices, side_indices} — to its top
## group [param grp], and its sides to the group of
## RoadTerrain.side_material_path(): the engraved corundum's flanks and
## skirts go to the plain melted corundum, any other material keeps its
## sides with its top (one append, indices merged).
## [centerline, cum] of the WHOLE road [param fid] (PlanetData.get_whole_road, the stitched coarsest
## level), or [] when the pack has no such road: what the ribbon and bed builders cut a piece's ends on,
## so two tiles' pieces meet on one section (RoadTerrain.perp_on_line).
static func whole_line_of(data: PlanetData, fid: int) -> Array:
	if data == null or fid < 0:
		return []
	var road := data.get_whole_road(fid)
	var cl: PackedVector2Array = road.get("centerline", PackedVector2Array())
	var cum: PackedFloat64Array = road.get("_cum_lengths", PackedFloat64Array())
	if cl.size() < 2 or cum.size() != cl.size():
		return []
	return [cl, cum]


static func _road_group_append_slab(groups: Dictionary, grp: Dictionary,
		surf: Dictionary, tile_m: float, part: Dictionary) -> void:
	var side_idx: PackedInt32Array = part.get("side_indices", PackedInt32Array())
	var mat_path: String = surf["mat_path"]
	var side_mat := RoadTerrain.side_material_path(mat_path)
	if side_mat == mat_path or side_idx.is_empty():
		if not side_idx.is_empty():
			var merged := part.duplicate()
			var idx: PackedInt32Array = (part["indices"] as PackedInt32Array).duplicate()
			idx.append_array(side_idx)
			merged["indices"] = idx
			_road_group_append(grp, merged)
		else:
			_road_group_append(grp, part)
		return
	_road_group_append(grp, part)
	var sides := part.duplicate()
	sides["indices"] = side_idx
	_road_group_append(_road_group(groups, side_mat, tile_m,
			RoadRibbon.UvMode.FLOW, surf["tinted"]), sides)


## Which surface a road piece gets: {mat_path, uv_mode, tint, tinted}.
##
## The MATERIAL is decided once per piece, from the first populate zone at
## its midpoint; the TINT is resolved per vertex from [param pz_zones], the
## chunk's populate zones — a coarse chunk's piece can run for kilometres
## and cross a rock outcrop that its midpoint is nowhere near. See
## [method road_surface_for_zone].
static func _road_surface_for(data: PlanetData, cl: PackedVector2Array,
		road_type: String, pz_zones: Array,
		corundum_bd: BiomeDefinition) -> Dictionary:
	var mid_ll := (cl[0] + cl[cl.size() - 1]) * 0.5
	var mid_dir := RoadBridge.lonlat_to_dir(mid_ll.x, mid_ll.y)
	var first_mid: Dictionary = {}
	if not pz_zones.is_empty():
		var mid_zones := _query_zones_at_direction(mid_dir, pz_zones)
		if not mid_zones.is_empty():
			first_mid = mid_zones[0]
	return road_surface_for_zone(data, road_type, first_mid, corundum_bd, pz_zones)


## The surface of a road piece whose ground is [param first_zone] (the first
## populate zone containing its midpoint, {} when none does): {mat_path,
## uv_mode, tint, tinted}.
##
## A highway on corundum ground — the planet's DEFAULT biome (typically NO
## zone contains the point), a corundum biome, or an outcrop zone whose rock
## is a corundum variety (RoadTerrain.is_corundum_ground) — gets the melted
## corundum surface: lane UVs and the GROUND'S OWN colour baked into the
## vertex colour ([method road_ground_tint]), so the road matches the ground
## around it. With [param pz_zones] the tint looks the zone up per vertex;
## without, every vertex takes [param first_zone]'s. Shared with
## BridgeSpawner (a deck is the same road).
static func road_surface_for_zone(data: PlanetData, road_type: String,
		first_zone: Dictionary, corundum_bd: BiomeDefinition = null,
		pz_zones: Array = []) -> Dictionary:
	var biome_type := ""
	var zone_bd: BiomeDefinition = null
	if not first_zone.is_empty():
		zone_bd = data.get_biome_by_type(String(first_zone.get("biome_type", "")))
		if zone_bd:
			biome_type = zone_bd.biome_type
	var rock_type := str(first_zone.get("rock_type", ""))
	var on_cor := road_type == "highway" and RoadTerrain.is_corundum_ground(
			biome_type, rock_type, data.corundum_applies_to_zone(first_zone))
	var mat_path := RoadTerrain.get_material_path(road_type, biome_type, on_cor)
	var out := {
		"mat_path": mat_path,
		"uv_mode": RoadRibbon.UvMode.FLOW,
		"tint": Callable(),
		"tinted": false,
	}
	if not RoadTerrain.is_corundum_surface(mat_path):
		return out
	var cor_bd: BiomeDefinition = corundum_bd if corundum_bd \
			else data.get_biome_by_type(RoadTerrain.CORUNDUM_BIOME_TYPE)
	out["uv_mode"] = RoadRibbon.UvMode.LANE
	out["tinted"] = true
	# tint(d, h): the ground colour at d; h = the surface height there when
	# the caller has it (RoadRibbon does), else sampled.
	if pz_zones.is_empty():
		out["tint"] = func(d: Vector3, h: float = NAN) -> Color:
			return road_ground_tint(data, d, first_zone, cor_bd, h)
	else:
		out["tint"] = func(d: Vector3, h: float = NAN) -> Color:
			var here := _query_zones_at_direction(d, pz_zones)
			return road_ground_tint(data, d,
					here[0] if not here.is_empty() else {}, cor_bd, h)
	return out


## The ground's colour at [param d] under [param zone] (its first populate
## zone, {} for none) — the three cases of the terrain's biome colour pass,
## in its order: the planet's default rock where corundum is the default, the
## zone's rock where it names one (both shaded by RockImpurity at the surface,
## level, uncarved), the biome colour else. [param height_m] is the surface
## height when the caller has it; NAN samples it. [param carve_m], [param wall_m]: how deep it is cut there, and how far from
## a canal's wall it is.
static func road_ground_tint(data: PlanetData, d: Vector3, zone: Dictionary,
		cor_bd: BiomeDefinition, height_m: float = NAN, carve_m: float = 0.0, wall_m: float = INF) -> Color:
	var zone_bd: BiomeDefinition = null
	if not zone.is_empty():
		zone_bd = data.get_biome_by_type(String(zone.get("biome_type", "")))
	var base: Color = zone_bd.color if zone_bd else (
			cor_bd.color if cor_bd else Color(0.823, 0.784, 0.69))
	if data.corundum_applies_to_zone(zone):
		return RockImpurity.ground_tint(data, d, data.corundum_default_rock, base, height_m, carve_m, wall_m)
	var rock_type := str(zone.get("rock_type", ""))
	if not rock_type.is_empty() and RockCatalogue.has(rock_type):
		return RockImpurity.ground_tint(data, d, rock_type, base, height_m, carve_m, wall_m)
	return base


## Snap a Vector3 to float32 precision.
## Use this to ensure mi.position matches the cc_f32 used internally
## by generate_mesh_healpix, eliminating the float64↔float32 chunk-center
## mismatch that causes sub-metre vertex seams between adjacent chunks.
## For each vertex of a (res + 1)² grid: xyz the step from where it stands to where the next coarser grid
## draws that point, w the STITCH_* bits of the edges it lies on; empty if the grid is not one. The coarser chunk
## keeps every second row and column, so the even vertices are already on it: an odd one lies on the coarse edge
## between its two even neighbours, and a cell centre on the coarse quad's diagonal, from the corner at +x -y to
## the one at -x +y (the split of the index loop above; a carved quad's other split is not followed). A border
## vertex moves only when the terrain lets that edge move (its neighbour is not settled there, see
## PlanetTerrain._lod_morph_edges): w says which. Vertices past the grid (the skirts) stay. The parent may also
## read another tile level: that part of the jump is not covered.
static func lod_morph_offsets_for(vertices: PackedVector3Array, res: int) -> PackedFloat32Array:
	var stride := res + 1
	if res < 2 or res % 2 != 0 or vertices.size() < stride * stride:
		return PackedFloat32Array()
	var out := PackedFloat32Array()
	out.resize(vertices.size() * 4)
	for y in stride:
		for x in stride:
			var edges := 0
			if x == 0:
				edges |= STITCH_LEFT
			elif x == res:
				edges |= STITCH_RIGHT
			if y == 0:
				edges |= STITCH_BOTTOM
			elif y == res:
				edges |= STITCH_TOP
			var i := (y * stride + x) * 4
			out[i + 3] = edges
			if x % 2 == 0 and y % 2 == 0:
				continue
			var coarse: Vector3
			if y % 2 == 0:
				coarse = (vertices[y * stride + x - 1] + vertices[y * stride + x + 1]) * 0.5
			elif x % 2 == 0:
				coarse = (vertices[(y - 1) * stride + x] + vertices[(y + 1) * stride + x]) * 0.5
			else:
				coarse = (vertices[(y - 1) * stride + x + 1] + vertices[(y + 1) * stride + x - 1]) * 0.5
			var step := coarse - vertices[y * stride + x]
			out[i] = step.x
			out[i + 1] = step.y
			out[i + 2] = step.z
	return out


## [param vertices] with those in a canal ([param carved]) back at the level of the plateau.
static func lifted_from_cracks(vertices: PackedVector3Array, carved: PackedByteArray, centre: Vector3,
		depth_m: float) -> PackedVector3Array:
	var out := vertices.duplicate()
	for i in mini(carved.size(), out.size()):
		if carved[i] == 1:
			out[i] += (centre + out[i]).normalized() * depth_m
	return out


## Keeps only the height of the steps of [method lod_morph_offsets_for]: the rims were moved sideways onto the canals' edge,
## and sliding them back would saw the walls. [param doubles]: a wall's own corner -> the vertex it doubles, whose step it takes.
static func keep_upright(steps: PackedFloat32Array, vertices: PackedVector3Array, centre: Vector3, doubles: Dictionary) -> void:
	@warning_ignore("integer_division")
	for i in steps.size() / 4:
		var step := Vector3(steps[4 * i], steps[4 * i + 1], steps[4 * i + 2])
		if step == Vector3.ZERO:
			continue
		var up := (centre + vertices[i]).normalized()
		step = up * step.dot(up)
		steps[4 * i] = step.x
		steps[4 * i + 1] = step.y
		steps[4 * i + 2] = step.z
	for i: int in doubles:
		for k in 4:
			steps[4 * i + k] = steps[4 * int(doubles[i]) + k]


## [param values] as half floats, the layout of a CUSTOM*_RGBA_HALF mesh array. Enough for the morph offsets: a
## step of a few hundred metres keeps ~0.25 m, far below a pixel where such steps are drawn, and the edge bits
## are small integers, exact.
static func pack_half4(values: PackedFloat32Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(values.size() * 2)
	for i in values.size():
		out.encode_half(i * 2, values[i])
	return out


static func snap_to_f32(v: Vector3) -> Vector3:
	var buf := PackedFloat32Array([v.x, v.y, v.z])
	return Vector3(buf[0], buf[1], buf[2])


# ------------------------------------------------------------------
# Recipe-based biome helpers (replaces BiomeQuery for biome data)
# ------------------------------------------------------------------

## Resolve the export-level ipix for a given chunk nside/ipix.
## Returns -1 when the chunk is COARSER than the export level (a single
## chunk then spans many export tiles, so there is no canonical export
## ipix and callers should fall back to per-vertex vec2pix_nest).
static func _resolve_export_ipix(hp_nside: int, hp_ipix: int,
		export_nside: int) -> int:
	if hp_nside < export_nside:
		return -1
	var cur_nside := hp_nside
	var ipix := hp_ipix
	while cur_nside > export_nside:
		ipix = HEALPix.parent_pixel(ipix)
		cur_nside /= 2
	return ipix


## Get per-chunk modifier data: [populate_zones, linear_features,
## radial_features, craters, roads].  Falls back to empty arrays gracefully.
##
## The first four are read at export_nside via the ancestor ipix, exactly as
## before. Roads are read at THIS chunk's own level, so the record it gets is
## already clipped to this chunk — which is what stops a neighbouring chunk at a
## coarser LOD from extruding the same stretch of road at a different altitude.
##
## A chunk COARSER than the export level has no export ancestor; it reads the
## pack tile of its own level instead (the linker writes every kind at every
## level, decimated and clipped for it, exactly like prepare_mountain_frame
## does for the mountains). Reading nothing there is how a distant massif lost
## its biome: with no zone at all, the corundum default painted it white while
## the same relief was red from the finest LOD.
static func _get_recipe_biome_data(data: PlanetData,
		hp_nside: int, hp_ipix: int) -> Array:
	if hp_nside <= 0:
		return [[], [], [], [], []]
	var roads: Array = data.get_roads_for_chunk(hp_nside, hp_ipix)
	var eip := _resolve_export_ipix(hp_nside, hp_ipix, data.export_nside)
	if eip < 0:
		# {} without a pack: a legacy (recipe-only) planet keeps its old
		# behaviour, no modifier at all on the coarse levels.
		var own: Dictionary = data.get_chunk_modifiers(hp_nside, hp_ipix)
		return [
			data.populate_zones_at(hp_nside, hp_ipix),
			own.get("linear_features", []),
			own.get("radial_features", []),
			own.get("craters", []),
			roads,
		]
	return [
		data.get_chunk_populate_zones(eip),
		data.get_chunk_linear_features(eip),
		data.get_chunk_radial_features(eip),
		data.get_chunk_craters(eip),
		roads,
	]


## Ray-casting point-in-polygon test (lon/lat space).
## [param vertices] is an Array of 2-element arrays [[lon,lat], ...].
static func _point_in_polygon_lonlat(lon: float, lat: float,
		vertices: Array) -> bool:
	var n := vertices.size()
	if n < 3:
		return false
	var inside := false
	var j := n - 1
	for i in n:
		var vi = vertices[i]
		var vj = vertices[j]
		var viy: float = vi[1]
		var vjy: float = vj[1]
		if ((viy > lat) != (vjy > lat)) and \
				(lon < (float(vj[0]) - float(vi[0])) * (lat - viy) / (vjy - viy) + float(vi[0])):
			inside = not inside
		j = i
	return inside


## Check if a direction vector lies inside a populate zone.
## Returns true for "full" coverage, false for "point" coverage (no polygon),
## runs point-in-polygon for "partial" coverage.
static func _dir_in_populate_zone(dir: Vector3, zone: Dictionary) -> bool:
	var coverage: String = zone.get("coverage", "")
	if coverage == "full":
		return true
	if coverage == "point":
		return false
	var index: Variant = zone.get(ZONE_INDEX_KEY)
	if index != null:
		var at := BiomeQuery._dir_to_lonlat(dir)
		return _outline_holds(index, at.x, at.y)
	var vertices: Array = zone.get("vertices", [])
	if vertices.size() < 3:
		return false
	var lonlat := BiomeQuery._dir_to_lonlat(dir)
	return _point_in_polygon_lonlat(lonlat.x, lonlat.y, vertices) \
			or _on_clip_edge(lonlat.x, lonlat.y, vertices)


## Indexes a populate zone's outline for _dir_in_populate_zone (under ZONE_INDEX_KEY): asked once a vertex
## by the chunk builders, many times a vertex by the collision, through the whole outline twice
## (_point_in_polygon_lonlat, then _on_clip_edge) — 150 µs a vertex on an outline of 200 points.
## Called where a zone is made, BEFORE it is shared (PlanetData.get_chunk_modifiers, store_chunk_image,
## inject_biome_feature): it inserts a key, and two threads inserting into one Dictionary corrupt it (see
## prepare_linear_zone). A zone made elsewhere is answered from its whole outline, the same answer.
static func index_populate_zone(zone: Dictionary) -> void:
	var vertices: Array = zone.get("vertices", [])
	if vertices.size() >= 3 and not zone.has(ZONE_INDEX_KEY):
		zone[ZONE_INDEX_KEY] = _outline_index(vertices)


## An outline ([lon, lat] points) indexed for _outline_holds: [lons, lats (PackedFloat64Array), the bands'
## bounds (latitudes, sorted), the edges by band (Array of PackedInt32Array: edge k runs from point k - 1 to
## point k), the edges along a meridian or a parallel (PackedFloat64Array, ax ay bx by each: the only ones
## _on_clip_edge can match)]. The bounds are every OUTLINE_BAND_POINTS-th latitude of the points, sorted: as
## many points in each band wherever the outline winds.
static func _outline_index(outline: Array) -> Array:
	var n := outline.size()
	var lons := PackedFloat64Array()
	var lats := PackedFloat64Array()
	lons.resize(n)
	lats.resize(n)
	for i in n:
		lons[i] = float(outline[i][0])
		lats[i] = float(outline[i][1])
	var sorted := lats.duplicate()
	sorted.sort()
	var bounds := PackedFloat64Array()
	for k in range(OUTLINE_BAND_POINTS, n, OUTLINE_BAND_POINTS):
		if bounds.is_empty() or sorted[k] > bounds[bounds.size() - 1]:
			bounds.append(sorted[k])
	var bands: Array[PackedInt32Array] = []
	bands.resize(bounds.size() + 1)
	for b in bands.size():
		bands[b] = PackedInt32Array()
	var clips := PackedFloat64Array()
	var j := n - 1
	for i in n:
		for b in range(bounds.bsearch(minf(lats[i], lats[j])), bounds.bsearch(maxf(lats[i], lats[j])) + 1):
			bands[b].append(i)
		if absf(lons[j] - lons[i]) <= CLIP_EDGE_TOL_DEG or absf(lats[j] - lats[i]) <= CLIP_EDGE_TOL_DEG:
			clips.append_array(PackedFloat64Array([lons[j], lats[j], lons[i], lats[i]]))
		j = i
	return [lons, lats, bounds, bands, clips]


## True when (lon, lat) is in an indexed outline (_outline_index), as _point_in_polygon_lonlat or
## _on_clip_edge say on the whole outline, bit for bit: the even-odd crossings of the edges in the
## latitude's band (bsearch is monotonic: an edge is listed in every band from its lowest point's to its
## highest's, so every edge crossing that latitude is in its band; the others leave the parity as it is),
## then the edges along a meridian or a parallel alone.
static func _outline_holds(index: Array, lon: float, lat: float) -> bool:
	var lons: PackedFloat64Array = index[0]
	var lats: PackedFloat64Array = index[1]
	var n := lons.size()
	var inside := false
	var band: PackedInt32Array = index[3][(index[2] as PackedFloat64Array).bsearch(lat)]
	for i in band:
		var j := i - 1 if i > 0 else n - 1
		var viy := lats[i]
		var vjy := lats[j]
		if ((viy > lat) != (vjy > lat)) and (lon < (lons[j] - lons[i]) * (lat - viy) / (vjy - viy) + lons[i]):
			inside = not inside
	if inside:
		return true
	var clips: PackedFloat64Array = index[4]
	for k in range(0, clips.size(), 4):
		var ax := clips[k]
		var ay := clips[k + 1]
		var bx := clips[k + 2]
		var by := clips[k + 3]
		if absf(ax - bx) <= CLIP_EDGE_TOL_DEG:
			if absf(lon - ax) <= CLIP_EDGE_TOL_DEG \
					and lat >= minf(ay, by) - CLIP_EDGE_TOL_DEG and lat <= maxf(ay, by) + CLIP_EDGE_TOL_DEG:
				return true
		elif absf(ay - by) <= CLIP_EDGE_TOL_DEG:
			if absf(lat - ay) <= CLIP_EDGE_TOL_DEG \
					and lon >= minf(ax, bx) - CLIP_EDGE_TOL_DEG and lon <= maxf(ax, bx) + CLIP_EDGE_TOL_DEG:
				return true
	return false


## Does ([param lon], [param lat]) lie on an edge of [param vertices] that runs
## along a meridian or a parallel — the export tile's lon/lat box a zone is
## clipped to (biomes.py)? The point-in-polygon test is half-open, and the
## extreme corner of a tile's diamond sits ON that box: the four export tiles
## meeting there answered in, in, out, out for the same zone, so their chunks
## gave the shared vertex different reliefs (14 cm, tarsis_3 39.551 W 24.789 N).
## Inclusive within [constant CLIP_EDGE_TOL_DEG] on those edges, every tile
## holding the zone says in.
static func _on_clip_edge(lon: float, lat: float, vertices: Array) -> bool:
	var n := vertices.size()
	var j := n - 1
	for i in n:
		var ax: float = vertices[j][0]
		var ay: float = vertices[j][1]
		var bx: float = vertices[i][0]
		var by: float = vertices[i][1]
		j = i
		if absf(ax - bx) <= CLIP_EDGE_TOL_DEG:
			if absf(lon - ax) <= CLIP_EDGE_TOL_DEG \
					and lat >= minf(ay, by) - CLIP_EDGE_TOL_DEG and lat <= maxf(ay, by) + CLIP_EDGE_TOL_DEG:
				return true
		elif absf(ay - by) <= CLIP_EDGE_TOL_DEG:
			if absf(lat - ay) <= CLIP_EDGE_TOL_DEG \
					and lon >= minf(ax, bx) - CLIP_EDGE_TOL_DEG and lon <= maxf(ax, bx) + CLIP_EDGE_TOL_DEG:
				return true
	return false


## Outline of a populate zone as a PackedVector2Array of lon/lat points.
##
## Producers disagree on the key: recipe exports write `vertices` (an Array of
## [lon, lat] pairs, see tools/planettech/qgis/export/planet/recipe.py), while
## PlanetData.inject_biome_feature() writes `polygon` (a PackedVector2Array).
## Reading only one of them silently yields an empty outline for zones from the
## other producer — that is how the client mesh lost its cliff drop while the
## server collision kept it, diverging by up to DROP_M (50 m).
## Returns an empty array when the zone has no usable outline (< 3 points).
static func _zone_outline(zone: Dictionary) -> PackedVector2Array:
	var verts: Array = zone.get("vertices", [])
	if verts.size() >= 3:
		var poly := PackedVector2Array()
		poly.resize(verts.size())
		for i in verts.size():
			var v = verts[i]
			poly[i] = Vector2(float(v[0]), float(v[1]))
		return poly
	var packed: PackedVector2Array = zone.get("polygon", PackedVector2Array())
	if packed.size() >= 3:
		return packed
	return PackedVector2Array()


## Find all populate zones containing the given direction.
## Returns an array of zone Dictionaries (may be empty).
static func _query_zones_at_direction(dir: Vector3,
		populate_zones: Array) -> Array:
	var result: Array = []
	for z in populate_zones:
		if _dir_in_populate_zone(dir, z):
			result.append(z)
	return result


## Check if any populate zone has the given biome_type.
static func _zones_have_biome_type(zones: Array, btype: String) -> bool:
	for z in zones:
		if z.get("biome_type", "") == btype:
			return true
	return false


## Check if any populate zone has a biome matching the predicate (is_liquid, etc).
## Uses PlanetData.get_biome_by_type() for the lookup.
static func _zones_have_biome_property(data: PlanetData,
		zones: Array, prop: String) -> bool:
	for z in zones:
		var bd = data.get_biome_by_type(z.get("biome_type", ""))
		if bd and bd.get(prop):
			return true
	return false


## Check if any linear feature has the given biome type.
static func _linear_has_type(linear_features: Array, btype: String) -> bool:
	for lf in linear_features:
		if lf.get("type", "") == btype:
			return true
	return false


## Check if any radial feature has the given biome type.
static func _radial_has_type(radial_features: Array, btype: String) -> bool:
	for rf in radial_features:
		if rf.get("type", "") == btype:
			return true
	return false


## Compute per-vertex tangents from positions, normals, UVs and triangle indices.
## Returns a PackedFloat32Array suitable for Mesh.ARRAY_TANGENT
## (4 floats per vertex: tangent.xyz + bitangent sign).
## Uses the standard per-triangle accumulation method, then ortho-normalizes
## the tangent against the vertex normal (Gram-Schmidt) and computes the
## handedness sign so normal maps render correctly.
## Does the rim snap [param snap] of grid direction [param grid_dir] land where
## the crack is actually carved? Where a POI or a massif keeps the ground whole
## (PlanetData.crack_factor 0) there is no wall to make vertical, and a vertex
## slid up to RIM_SNAP_PITCHES off the grid only breaks what assumes the grid:
## GradeRefine re-meshes a building pad's cells from the grid, so where a
## (flat, uncarved) rim crossed a village the refined cells and their snapped
## neighbours stopped meeting — two open cells a pad's width from the
## teleporter on tarsis_3, in the mesh and the collision alike, and players
## fell through. Decided on the LANDED direction, from the same POI subset and
## frame in both builders: pure, so the mesh, the collision and the neighbour
## chunk sharing a border vertex keep or undo the same snaps.
static func _snap_lands_on_wall(data: PlanetData, grid_dir: Vector3, snap: Vector4,
		masked: bool, pois: Array, frame: PlanetData.TileFrame) -> bool:
	if not masked or (snap.x == grid_dir.x and snap.y == grid_dir.y and snap.z == grid_dir.z):
		return true
	return data.crack_factor(Vector3(snap.x, snap.y, snap.z), pois, frame) > 0.0


## Does the grid quad whose (0,0) corner is vertex [param i] split along
## i00–i11 instead of the default i10–i01? Where the crack wall crosses it with
## ONE corner on its own side — the plateau corner of a quad the wall cuts
## diagonally, or a floor corner — and that corner is i10 or i01: the default
## diagonal would run from it to the opposite corner, across the wall, and
## draw a facet leaning from the rim down to the floor (up to two pitches,
## measured 50-190 m at n4096/n2048 on tarsis_3). The other diagonal joins
## the two corners beside it — foot to foot, or rim to rim — and the wall
## stays vertical. Pure in [param carved]: the mesh and the collision decide
## alike. A flipped quad is written [i10, i00, i11, i11, i00, i01], so slots
## 0, 1, 2 and 5 still hold its four corners (the overlay passes read them)
## and both triangles keep the default's winding.
## The diagonal of grid cell [param qi] (corner [param i]): the crack rule where the crack network carved one of its
## corners, else a pack canyon's break-of-slope rule ([param pk_flips], GradeRefine.pack_flips; empty: none), else
## the grid's own. The mesh and the collision builders ask it alike.
static func _quad_flips(carved: PackedByteArray, i: int, res: int, pk_flips: PackedByteArray, qi: int) -> bool:
	if pk_flips.is_empty() or carved[i] + carved[i + 1] + carved[i + res + 1] + carved[i + res + 2] != 0:
		return _quad_takes_other_diagonal(carved, i, res)
	return pk_flips[qi] == 1


static func _quad_takes_other_diagonal(carved: PackedByteArray, i: int, res: int) -> bool:
	var c00 := carved[i]
	var c10 := carved[i + 1]
	var c01 := carved[i + res + 1]
	var c11 := carved[i + res + 2]
	var n := c00 + c10 + c01 + c11
	if n != 1 and n != 3:
		return false
	# The lone corner is the one that differs from the other three.
	var lone := 1 if n == 1 else 0
	return c10 == lone or c01 == lone


## The grid cell of the quad written at [param oi] in [param tris] (six
## indices, either diagonal, either winding): its (0,0) corner is its SMALLEST
## index, the grid being row-major. Not its first index: a quad flipped by
## _quad_takes_other_diagonal starts with i10, which named the cell to its
## right — where that one was refined, a crack-wall quad of the road's
## corundum surface was dropped as "drawn by the patch" and drawn by nothing
## (a 180 m triangular hole in the canyon wall, tarsis_3, 39.521 W 24.746 N).
static func _quad_of_indices(tris: PackedInt32Array, oi: int, res: int) -> int:
	var v00 := tris[oi]
	for j in range(1, 6):
		v00 = mini(v00, tris[oi + j])
	@warning_ignore("integer_division")
	return (v00 / (res + 1)) * res + (v00 % (res + 1))


## A facet whose normal stands closer to the vertical than this (cos 45°) is
## ground, not a wall, whatever its corners say: see [method _split_crack_walls].
const WALL_FLAT_COS := 0.7071
## How far (m) a canal's wall goes on past its chunk's border, and how far into the rock there (canal_wall_ends).
const WALL_END_M := 15.0
const WALL_END_IN_M := 0.4


## Only the finest chunks (m between two vertices) keep their canals' rims for CanalWalls.
const CANAL_WALL_PITCH_M := 30.0


## How far (m) inside a plateau its blocks stand at their whole height: they come down towards its edge, where a wall 25 to
## 45 m high ran along the zone's outline, and none stands on the sliver two zones drawn side by side leave between them.
const BLOCK_FADE_M := 600.0


## The share of its height a plateau block (PlateauBlocks) stands at over each vertex of a chunk's grid, 0 to 1; empty when the
## chunk is far from the plateau's edge: whole everywhere. The plateau's variants are one ground.
static func block_heights(data: PlanetData, grid_dirs: Array, res: int, hp_nside: int, hp_ipix: int) -> PackedFloat32Array:
	var body := frontier_body(data)
	var out := own_shares(data, grid_dirs, res, hp_nside, hp_ipix, BLOCK_FADE_M, _variant_families(data,
			func(v: Dictionary) -> int: return 0 if NovaScatter.wears_corundum(body, v.id, data.corundum_default_rock) else v.id))
	for i in out.size():
		out[i] = clampf(2.0 * out[i] - 1.0, 0.0, 1.0)
	return out


## Where the plateau's great blocks may stand (PlateauBlocks), a byte per grid vertex: on a ground that wears the
## corundum's own rock, where nothing keeps the canals off (a POI's sphere, a mountain, a canyon). A massif of the plateau's
## own rock ([param massifs], MassifCrystals.near) keeps them off too, but the blocks climb its foot, to where its crystals begin.
static func plateau_free(data: PlanetData, body: NovaBody, dirs: PackedVector3Array, vids: Variant, masked: bool, pois: Array,
		frame: PlanetData.TileFrame, massifs: Array[RefCounted] = []) -> PackedByteArray:
	var out := PackedByteArray()
	if body == null or vids.is_empty():
		return out
	var wears := {}
	var any := false
	out.resize(dirs.size())
	for i in dirs.size():
		var id: int = vids[i]
		if not wears.has(id):
			wears[id] = NovaScatter.wears_corundum(body, id, data.corundum_default_rock)
		if wears[id]:
			out[i] = 1
			any = true
	if not any:
		return PackedByteArray()
	if masked:
		var w := PackedFloat32Array()
		if frame != null and frame.native_ok:
			w = frame.native.CrackFactors(dirs)
		for i in dirs.size():
			if out[i] == 1 and (w[i] if not w.is_empty() and not is_nan(w[i]) else data.crack_factor(dirs[i], pois, frame)) < 0.98:
				out[i] = 0
				if massifs.is_empty() or data.crack_clearance(dirs[i], pois) * (1.0 - data.pack_canyon_crack_mask(dirs[i])) < 0.98:
					continue
				var mountain := data.mountain_mask(dirs[i], frame)
				for m: RefCounted in massifs:
					if m.native.Climbs(dirs[i], mountain):
						out[i] = 1
						break
	return out


## [param faces] of a collision (the grid's [param res]² quads first, six corners each, then the canals' walls and the blocks)
## less the quads a refinement patch takes the place of (1 in [param gone]). What comes after the grid stays: it was lost with
## them, and nothing drawn on the plateau was solid on a chunk a road crosses.
static func _without_quads(faces: PackedVector3Array, gone: PackedByteArray, res: int) -> PackedVector3Array:
	var kept := PackedVector3Array()
	for q in res * res:
		if gone[q] == 0:
			kept.append_array(faces.slice(q * 6, q * 6 + 6))
	kept.append_array(faces.slice(res * res * 6))
	return kept


## The collision's [param faces] without the grid cells drawn finer: those of [param refined] (GradeRefine's; may be empty),
## whose patch the caller adds, and those [param dune] (DuneMesh.begin, or null) cuts, with its triangles added.
static func _cut_faces(faces: PackedVector3Array, res: int, refined: PackedByteArray, dune: RefCounted, outward: bool,
		origin: Vector3) -> PackedVector3Array:
	var gone := refined.duplicate()
	gone.resize(res * res)
	var cut := PackedVector3Array()
	if dune != null:
		dune.Build(refined, outward, 0.0)
		var quads: PackedByteArray = dune.Quads()
		for q in quads.size():
			gone[q] |= quads[q]
		cut = dune.Faces(origin)
	if not gone.has(1):
		return faces
	var out := _without_quads(faces, gone, res)
	out.append_array(cut)
	return out


## Is a chunk's collision wound to face away from the planet?
static func _faces_outward(faces: PackedVector3Array, hp_nside: int, hp_ipix: int) -> bool:
	if faces.size() < 3:
		return true
	return (faces[1] - faces[0]).cross(faces[2] - faces[0]).dot(HEALPix.pix2vec_nest(hp_nside, hp_ipix)) > 0.0


## [param rows] of directions end to end.
static func flat_dirs(rows: Array[PackedVector3Array]) -> PackedVector3Array:
	var out := PackedVector3Array()
	for row: PackedVector3Array in rows:
		out.append_array(row)
	return out


## Do this grid's canal walls carry their relief (CanalWallNative) in the collision: the finest chunks', as they are drawn.
static func _cor_col_walls(data: PlanetData, pitch_m: float) -> bool:
	return data.corundum_default_biome and data.crack_width_m > 0.0 and pitch_m <= CANAL_WALL_PITCH_M \
			and data.crack_noise().native != null and CanalWalls.native_script() != null


## The faces of the relief standing out of the canals' flat walls, at CanalWalls.COLLISION_PITCH_M: what a player meets
## is what CanalWalls draws. The flat walls stay behind it. Corners local to [param origin], as the builder's faces.
static func _canal_wall_faces(data: PlanetData, grid: Array, carved: PackedByteArray, res: int, flips: PackedByteArray,
		origin: Vector3, pitch_m: float) -> PackedVector3Array:
	var walls := PackedVector3Array()
	for yi in res:
		for xi in res:
			var i := yi * (res + 1) + xi
			var n := carved[i] + carved[i + 1] + carved[i + res + 1] + carved[i + res + 2]
			if n == 0 or n == 4:
				continue
			var tris := [i + 1, i, i + res + 2, i + res + 2, i, i + res + 1] if _quad_flips(carved, i, res, flips, yi * res + xi) \
					else [i, i + res + 1, i + 1, i + 1, i + res + 1, i + res + 2]
			for t in [0, 3]:
				var rims: Array[int] = []
				var foot := -1
				for k in 3:
					var v: int = tris[t + k]
					if carved[v] == 0:
						rims.append(v)
					else:
						foot = v
				if rims.size() == 2 and foot >= 0:
					walls.append_array([grid[rims[0]] - origin, grid[rims[1]] - origin, grid[foot] - origin])
	if walls.is_empty():
		return walls
	return CanalWalls.native_script().new().Faces(walls, origin, CanalWalls.COLLISION_PITCH_M, data.radius, data.crack_noise().native,
			data.crack_spacing_m, pitch_m)


## Every triangle of [param tris] that stands between a carved and an uncarved
## grid vertex is a crack wall: it gets vertices of its own, copies of its
## corners with the wall's flat normal, so the wall is lit as the vertical face
## it is and the rim and foot keep the ground's normal (a hard edge at both).
##
## Unless it lies flat ([constant WALL_FLAT_COS]). A canyon comes up to nothing
## at a massif's foot and beside a town (PlanetData.crack_factor): across the
## line where its depth reaches zero, a vertex carved by a few millimetres
## stands next to one that is not carved at all, and the cells between them
## are ground, as flat as the ground around. Taken for walls, they were given
## a wall's flat normal and turned by the rule below, which reads a horizontal
## direction a flat facet does not have: half of them faced DOWN, a black band
## one cell wide across the top of every slope into a canyon (playtest
## 2026-11-20, tarsis_3 39.485 W 24.789 N). They keep their own vertices and
## the ground's normals.
## Returns [re-indexed tris, source vertex of each copy, normal of each copy]:
## the caller appends the copies to every per-vertex array (as the refinement
## patch does), numbered from [param first_new]. Skirt and patch vertices
## (index past the carve flags) are never walls. [param vdirs] (the snapped
## grid directions) and the crack parameters orient each normal.
static func _split_crack_walls(tris: PackedInt32Array, carved: PackedByteArray,
		verts: PackedVector3Array, first_new: int, vdirs: PackedVector3Array, data: PlanetData,
		pitch_m: float) -> Array:
	var n_grid := carved.size()
	var out := tris.duplicate()
	var src := PackedInt32Array()
	var wall_n := PackedVector3Array()
	for t in range(0, tris.size() - 2, 3):
		var a := tris[t]
		var b := tris[t + 1]
		var c := tris[t + 2]
		if a >= n_grid or b >= n_grid or c >= n_grid:
			continue
		var k := carved[a] + carved[b] + carved[c]
		if k == 0 or k == 3:
			continue
		# The face's normal, turned out of the rock into the crack: toward where
		# the rim distance DECREASES, read 2 m either side of the facet. Neither
		# the winding nor the carved corners can tell: the foot sits 5 cm inside
		# the rim, and on a curved (organic) wall the chord between two vertices
		# a pitch apart bows farther than that, so the facet's plan orientation
		# flips with the bend — whole chunks of walls came out lit from the rock.
		var face := (verts[b] - verts[a]).cross(verts[c] - verts[a])
		if face.length_squared() <= 0.0:
			continue
		var n := face.normalized()
		var mid := (vdirs[a] + vdirs[b] + vdirs[c]).normalized()
		if absf(n.dot(mid)) > WALL_FLAT_COS:
			continue  # ground where the carve starts, not a wall
		var across := n - mid * n.dot(mid)
		if across.length_squared() > 0.0:
			var hs := across.normalized() * (2.0 / data.radius)
			var ahead := ArideDesertCorundumPlateauTerrain.crack_edge_distance_m((mid + hs).normalized(),
					data.radius, data.crack_spacing_m, data.crack_width_m, pitch_m, data.crack_noise())
			var behind := ArideDesertCorundumPlateauTerrain.crack_edge_distance_m((mid - hs).normalized(),
					data.radius, data.crack_spacing_m, data.crack_width_m, pitch_m, data.crack_noise())
			if ahead > behind:
				n = -n
		for j in 3:
			out[t + j] = first_new + src.size()
			src.append(tris[t + j])
			wall_n.append(n)
	return [out, src, wall_n]


## The wall a canal ends on, where its rock gives way to another zone's ground: one of the facet's corners ([param ids]) is
## ground the network does not reach ([param edge], the distance to a canal's edge, INF). Returns the carved corner, whose
## rock the whole wall is made of; -1 for any other facet. Dressed corner by corner, 180 m of the neighbour's sand hung
## there like a sheet.
static func end_wall_rock(ids: PackedInt32Array, carved: PackedByteArray, edge: PackedFloat32Array) -> int:
	var rock := -1
	var outside := false
	for v in ids:
		if carved[v] == 1:
			rock = v
		elif is_inf(edge[v]):
			outside = true
	return rock if outside else -1


## The walls that reach the chunk's border, carried on past it by WALL_END_M along their own line: their rim was moved onto
## the canal's edge, off the border a coarser neighbour keeps straight, and the sky and the sun came through the wedge
## between the two (2026-12-22). [param src], [param wall_n]: _split_crack_walls' copies, three a facet. Returns triangles
## [source vertices, places, normal], a little into the rock, where the next chunk's own wall hides them,
## and the ground on either side.
static func canal_wall_ends(src: PackedInt32Array, wall_n: PackedVector3Array, carved: PackedByteArray,
		verts: PackedVector3Array, centre: Vector3, res: int) -> Array:
	var out := []
	for t in range(0, src.size() - 2, 3):
		for j in 3:
			var a := src[t + j]
			var b := src[t + (j + 1) % 3]
			if carved[a] == carved[b]:
				continue
			var in_a := _off_border(a, b, res)
			if in_a < 0:
				continue
			var n := wall_n[t]
			var up := (centre + verts[a]).normalized()
			var away := verts[a] - verts[in_a]
			var along := up.cross(n).normalized()
			if along.dot(away) < 0.0:
				along = -along
			away -= up * away.dot(up)
			if along.dot(away.normalized()) < 0.3:
				continue  # the canal runs along the border: its wall has no end here
			var on := along * WALL_END_M - n * WALL_END_IN_M
			# Wound as its facet is.
			var turned := (verts[src[t + 1]] - verts[src[t]]).cross(verts[src[t + 2]] - verts[src[t]]).dot(n) < 0.0
			for tri: Array in [[a, b, b], [a, b, a]]:
				var at := PackedVector3Array([verts[tri[0]], verts[tri[1]], verts[tri[2]] + on])
				if tri[2] == a:
					at[1] += on
				var ids := PackedInt32Array(tri)
				if ((at[1] - at[0]).cross(at[2] - at[0]).dot(n) < 0.0) != turned:
					at = PackedVector3Array([at[0], at[2], at[1]])
					ids = PackedInt32Array([ids[0], ids[2], ids[1]])
				out.append([ids, at, n])
			# The ground beside its rim and the canal's floor beside its foot, short of the border as well: the sky
			# showed through the floor's wedge, and the sun through the other.
			for side: Array in [[a, b], [b, a]]:
				var at_wall: int = side[0]
				var next: int = 2 * at_wall - side[1]
				if next < 0 or _off_border(at_wall, next, res) < 0 or carved[next] != carved[at_wall]:
					continue
				var top := PackedVector3Array([verts[next], verts[at_wall], verts[at_wall] + on - up * WALL_END_IN_M])
				if ((top[1] - top[0]).cross(top[2] - top[0]).dot(up) < 0.0) != turned:
					top = PackedVector3Array([top[0], top[2], top[1]])
				out.append([PackedInt32Array([next, at_wall, at_wall]), top, up])
	return out


## The ground between the chunk's border and its own edge, where the rim snap drew that edge in: a grid twice coarser
## slides its vertices twice as far, and next to a finer chunk, which leaves its own on the border, a hole 28 m wide
## stayed open in the canal's floor (2026-12-22). [param tris]: triangles of the ground, for the side they are seen from.
## Returns triangles as canal_wall_ends does, WALL_END_IN_M under the ground: where the neighbour has its own, it hides them.
static func border_fill(grid_dirs: Array[PackedVector3Array], dirs: PackedVector3Array, carved: PackedByteArray,
		verts: PackedVector3Array, centre: Vector3, res: int, tris: PackedInt32Array) -> Array:
	var out := []
	var up := (centre + verts[0]).normalized()
	var front := 0.0
	for t in range(0, tris.size() - 2, 3):
		var c := (verts[tris[t + 1]] - verts[tris[t]]).cross(verts[tris[t + 2]] - verts[tris[t]])
		if absf(c.normalized().dot(up)) > 0.7:
			front = signf(c.dot(up))
			break
	if front == 0.0:
		return out
	var row := res + 1
	for side: Vector2i in [Vector2i(0, 1), Vector2i(res * row, 1), Vector2i(0, row), Vector2i(res, row)]:
		for k in res:
			var a := side.x + k * side.y
			var b := a + side.y
			@warning_ignore("integer_division")
			var home_a: Vector3 = grid_dirs[a / row][a % row]
			@warning_ignore("integer_division")
			var home_b: Vector3 = grid_dirs[b / row][b % row]
			if carved[a] != carved[b] or (dirs[a] == home_a and dirs[b] == home_b):
				continue  # a wall goes down between the two (canal_wall_ends), or neither moved
			var low := up * WALL_END_IN_M
			var at_a := home_a * (centre + verts[a]).length() - centre - low
			var at_b := home_b * (centre + verts[b]).length() - centre - low
			for tri: Array in [[a, b, b, verts[a], verts[b], at_b], [a, b, a, verts[a], at_b, at_a]]:
				var at := PackedVector3Array([tri[3], tri[4], tri[5]])
				var c := (at[1] - at[0]).cross(at[2] - at[0]).dot(up)
				if absf(c) < 1.0:
					continue
				if signf(c) == front:
					out.append([PackedInt32Array([tri[0], tri[1], tri[2]]), at, up])
				else:
					out.append([PackedInt32Array([tri[0], tri[2], tri[1]]), PackedVector3Array([at[0], at[2], at[1]]), up])
	return out


## The vertex next to [param a] inside the chunk when [param a] and [param b] lie on one same side of its border, or -1.
static func _off_border(a: int, b: int, res: int) -> int:
	var row := res + 1
	if a >= row * row or b >= row * row:
		return -1
	@warning_ignore("integer_division")
	var ya := a / row
	@warning_ignore("integer_division")
	var yb := b / row
	var xa := a % row
	var xb := b % row
	if xa == xb and xa == 0:
		return a + 1
	if xa == xb and xa == res:
		return a - 1
	if ya == yb and ya == 0:
		return a + row
	if ya == yb and ya == res:
		return a - row
	return -1


static func _compute_tangents(verts: PackedVector3Array,
		norms: PackedVector3Array,
		uv_arr: PackedVector2Array,
		idx: PackedInt32Array) -> PackedFloat32Array:
	var vcount := verts.size()
	var t_accum := PackedVector3Array()
	var b_accum := PackedVector3Array()
	t_accum.resize(vcount)
	b_accum.resize(vcount)
	var zero := Vector3.ZERO
	for vi in vcount:
		t_accum[vi] = zero
		b_accum[vi] = zero

	var tri_count := idx.size() / 3
	for ti in tri_count:
		var i0 := idx[ti * 3 + 0]
		var i1 := idx[ti * 3 + 1]
		var i2 := idx[ti * 3 + 2]
		var v0 := verts[i0]
		var v1 := verts[i1]
		var v2 := verts[i2]
		var w0 := uv_arr[i0]
		var w1 := uv_arr[i1]
		var w2 := uv_arr[i2]
		var e1 := v1 - v0
		var e2 := v2 - v0
		var x1 := w1.x - w0.x
		var y1 := w1.y - w0.y
		var x2 := w2.x - w0.x
		var y2 := w2.y - w0.y
		var det := x1 * y2 - x2 * y1
		if absf(det) < 1e-12:
			continue
		var r := 1.0 / det
		var t := (e1 * y2 - e2 * y1) * r
		var b := (e2 * x1 - e1 * x2) * r
		t_accum[i0] += t
		t_accum[i1] += t
		t_accum[i2] += t
		b_accum[i0] += b
		b_accum[i1] += b
		b_accum[i2] += b

	var out := PackedFloat32Array()
	out.resize(vcount * 4)
	for vi in vcount:
		var n := norms[vi]
		var t := t_accum[vi]
		# Gram-Schmidt ortho-normalize against the normal.
		t = t - n * n.dot(t)
		if t.length_squared() < 1e-12:
			# Degenerate (no UV variation hit this vertex). Pick an
			# arbitrary tangent perpendicular to the normal.
			var ax := Vector3.RIGHT if absf(n.x) < 0.9 else Vector3.UP
			t = ax - n * n.dot(ax)
		t = t.normalized()
		var sign_w := 1.0
		if n.cross(t).dot(b_accum[vi]) < 0.0:
			sign_w = -1.0
		out[vi * 4 + 0] = t.x
		out[vi * 4 + 1] = t.y
		out[vi * 4 + 2] = t.z
		out[vi * 4 + 3] = sign_w
	return out


## The ground a village road (VillageRoad) lies on: [param relief] (the chunk's own
## `func(dir) -> altitude`) shaped by the chunk's ground rules, GradeBed.apply with [param ctx] — the
## context the chunk built for its own vertices (GradeBed.make_ctx, or make_coarse_ctx on a coarse
## LOD), so the ribbon lies on the very ground drawn under it: railway cutting, village bed, pads,
## village roads, in that order. [param relief] alone when [param ctx] is empty. Thread-safe: the
## context holds the published copies, read once for the chunk.
static func village_ground_sampler(ctx: Dictionary, relief: Callable) -> Callable:
	if ctx.is_empty():
		return relief
	return func(d: Vector3) -> float:
		return GradeBed.apply(float(relief.call(d)), HEALPix.vec2lonlat(d), ctx)


## Does one of the road zones [param zones] come from a village layout (VillageRoad)? Only then is
## [method village_ground_sampler] needed.
static func has_village_zone(zones: Array) -> bool:
	for z in zones:
		if bool((z as Dictionary).get("village", false)):
			return true
	return false


## [param sampler] lowered by the road [param zone]'s `_sink_m`: a village road that gives way to
## another one it overlaps passes under it (LayoutRoads.SINK_M).
static func sunk(sampler: Callable, zone: Dictionary) -> Callable:
	var sink := float(zone.get("_sink_m", 0.0))
	if sink <= 0.0:
		return sampler
	return func(d: Vector3) -> float:
		return float(sampler.call(d)) - sink


## Profiling rig: [param key] of [param prof] gets the µs since [param since]; returns now (the next lap's start).
static func _lap(prof: Dictionary, key: String, since: int) -> int:
	var now := Time.get_ticks_usec()
	prof[key] = int(prof.get(key, 0)) + now - since
	return now


## Why a chunk's vertices cannot take the C# loop (TileFrameNative.Verts), "" when they can: "off"
## (use_native_verts), "profiling" (the rig counts in the GDScript loop), "frame" (no native frame for its
## tile), "river", "dry_river", "linear" (a road, rail, canyon or crevasse through it), "crater".
static func native_verts_refusal(profiling: bool, hp: bool, frame: Variant, river: bool, dry_river: bool,
		linear: bool, craters: bool) -> String:
	if not hp:
		return "legacy"
	if not use_native_verts:
		return "off"
	if profiling:
		return "profiling"
	if frame == null or not bool(frame.get("native_ok")):
		return "frame"
	if river:
		return "river"
	if dry_river:
		return "dry_river"
	if linear:
		return "linear"
	if craters:
		return "crater"
	return ""
