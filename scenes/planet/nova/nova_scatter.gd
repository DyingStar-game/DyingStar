@tool
class_name NovaScatter
## Nova scatter: rocks and props laid on a variant, the same for every player.
##
## Each layer owns a fixed HEALPix grid of the planet (level chosen from its spacing, see scatter_nside).
## A cell holds at most one object, and everything about it — present or not, where inside the cell, which
## model, yaw, scale — is an integer hash of (layer seed, face, ix, iy). No random generator, no order of
## generation: any machine, any chunk, any LOD that covers the cell computes the same object.
##
## A chunk's cells are exactly the sub-pixels of its tile (NESTED ordering), so a fine chunk and its
## coarser parent lay the same rocks. A layer is laid only on chunks fine enough to hold at most
## 4^MAX_DEPTH of its cells: the small stones appear close by, the boulders from farther away.
## The height comes from the chunk's own grid, so an object sits on the ground the player sees.

## A chunk carries at most 4^MAX_DEPTH cells of one layer.
const MAX_DEPTH := 8
## Finest grid a layer may use (HEALPix level).
const MAX_NSIDE := 1 << 24

const _M32 := 0xFFFFFFFF
## Clumps: what tells their pattern from the layer's own, and how soft their rim is (share of the noise).
const CLUMP_SALT := 0x5BD1E995
const CLUMP_SOFT := 0.07
## The terrain material's albedo multiplier (terrain_biome), applied to the rocks' colour as to the ground's.
const ROCK_ALBEDO_MULT := 0.4
const ROCK_TRIPLANAR_SHARPNESS := 14.0
const ROCK_SHADER := preload("res://scenes/planet/nova/nova_rock.gdshader")
## Settings > Debug > scatter rock collisions: the rocks that collide, drawn as their shapes (client only).
const COLLISION_DEBUG := preload("res://scenes/planet/nova/nova_scatter_collision_debug.gd")
## The landforms that cross the biomes, and their zones a layer can be kept to (a layer's "site").
const NovaSites := preload("res://scenes/planet/nova/nova_sites.gd")
const NovaLay := preload("res://scenes/planet/nova/nova_lay.gd")
const NovaWind := preload("res://scenes/planet/nova/nova_wind.gd")
## The jungle's plants (Tarsis 4): a model with its figures beside it (the workshop's flore.py) is laid like any other, and
## drawn by the graphics card's own sorting (FoliageField) instead of a MultiMesh a block (build_node).
const Foliage := preload("res://scenes/planet/nova/foliage/foliage_library.gd")
const Cyclone := preload("res://scenes/planet/weather/cyclone.gd")
const FoliageField := preload("res://scenes/planet/nova/foliage/foliage_field.gd")
const FoliageBlock := preload("res://scenes/planet/nova/foliage/foliage_block.gd")
## A plant keeps clear of a road or a wall by its trunk, not by its crown (m, at most).
const PLANT_REACH_M := 2.0
## The plants that grow on a great model, its cliffs and its top (KarstTower): laid with it, on the server too.
const KarstTower := preload("res://scenes/planet/nova/karst_tower.gd")
## A layer of a canyon (sites "canyon…"): its rubble is the rock of its walls (canyon_rock.gdshaderinc), in the tone of the
## ground they are cut in.
const CANYON_TINT_META := &"nova_canyon_tint"
## A layer of a plateau's canals (sites "crack…"): its rocks fell from the walls, they wear the rock of that depth.
const CANAL_TINT_META := &"nova_canal_tint"
## Fifth in the key of a block whose objects all stand in a canal (split_canals), and on its node.
const IN_CANAL := &"nova_in_canal"
## A massif layer's dressed model (sites "massif…"): made in the massif's rock colour (MASSIF_ROCK), each block then
## takes only part of the ground's hue, as the massif's rock does (dm_massif.gdshader), and a hue of its own.
const MASSIF_TINT_META := &"nova_massif_tint"
## A plant seen from farther than this (m) stands on no top or crest of a massif, that is where the rock this far (m) around it
## lies lower, on the average, by more than this (m): its trunk too thin to be drawn, its crown hung in the air.
const AFAR_VIEW_M := 4000.0
const AFAR_GROUND_M := 120.0
const AFAR_FALL_M := 6.0
## A plant reaching farther than this (m) from its middle is a grove: it lies on the plane of the slope, which the rock leaves by
## no more than this share of that reach.
const GROVE_REACH_M := 40.0
const GROVE_GAP_SHARE := 0.12
## A piece of the far carpet on a massif: its crowns may stand so far (a share of half its side) over the rock, no more, and it
## lies this much (m) lower than on the plain, and lower still once cut: its edge shows that its trees have no trunks.
const SHEET_GAP_SHARE := 0.13
const SHEET_SINK_M := 12.0
const SHEET_CUT_SINK_M := 22.0
## A massif layer's block: where its first object stands (m, planet frame).
const MASSIF_AT_META := &"nova_massif_at"
## The massif's rock as its fine mesh draws it at mid-height (dm_massif.gdshader, linear).
const MASSIF_ROCK := Color(0.30, 0.20, 0.13)
## How much of the ground's hue a massif block takes (about the rock's own at its foot, dm_massif.gdshader "share").
const MASSIF_GROUND_SHARE := 0.65
## How far a massif block's hue strays from its neighbours', per channel.
const MASSIF_HUE_SPREAD := 0.12
## The share of its length a piece on a massif's slope reaches into the rock, up the slope.
const MASSIF_INTO_SLOPE := 0.35
## A piece of cliff ("min_slope_deg") is laid on a wall at least this high over the plain (m), and whose rock lies behind
## the plane of the piece by no more than this share of its reach: its buried part covers that much.
const WALL_MIN_M := 60.0
const WALL_GAP_SHARE := 0.2
## How far (rad, in all) a massif piece's heading strays from straight up the slope.
const MASSIF_YAW_SPREAD := 0.5
## The same for what faces a marsh's water ("bank_face"), rad.
const BANK_YAW_SPREAD := 0.4
## The same for a piece of cliff: neighbours of one wall line up into one band.
const WALL_YAW_SPREAD := 0.2
## load_mesh's meshes by path, in the game ([mesh or null]); guarded: the scatter's layers are read on a worker.
static var _meshes_read: Dictionary = {}
static var _meshes_mutex := Mutex.new()
## solid_shapes' answers by model file (or mesh id), guarded like _meshes_read: the server lays on workers.
static var _shapes_made: Dictionary = {}
static var _shapes_mutex := Mutex.new()
## How far an object is drawn, in times its own size: a 2 m stone to 240 m, a 15 m outcrop to 1.8 km. Beyond,
## it is a few pixels and only costs. Measured on tarsis_3 without it: 1.2 million objects drawn, 13 fps.
const VIEW_PER_SIZE := 120.0
## A chunk's objects are drawn in blocks, so the distance above cuts close to the object and not to the
## middle of a chunk hundreds of metres wide: blocks of half the layer's view distance, never under BLOCK_M.
## Each block of each model is a node: at 100 m a flight over scatter on every biome made 2 200 nodes of 4
## objects each and lost images making them (2026-11-20); at 200 m, a quarter of the nodes.
const BLOCK_M := 200.0
## A layer seen from less than SHORT_VIEW_M is cut in blocks of SHORT_BLOCK_M: a block is drawn whole as soon as its middle
## is near enough, and round a small carpet seen from 45 m blocks of 200 m drew five times the ground it needs (the
## crystal fields' shards: 19 500 pieces drawn, 15 ms of graphics card, 2026-12-23).
const SHORT_VIEW_M := 100.0
const SHORT_BLOCK_M := 100.0
const MAX_BLOCKS := 8
## The engine gives a whole MultiMesh one level of detail, that of its nearest side: the block of the stones' carpets the camera
## stands on (Tarsis 4's screes, 475 carpets of 10 000 triangles) was drawn at its finest to its far end. A block of more
## triangles than this at its finest is cut in cells this wide (m), each with its own level and its own place in the view.
const HEAVY_TRIANGLES := 500000
const HEAVY_CELL_M := 46.0
## The rocks' fade in (nova_rock.gdshader) measures distances in the planet's frame, positions split in whole
## cells of this size and a rest: both parts are exact in the shader's single floats.
const FADE_CELL_M := 1024.0
## The rocks laid late, where the camera sees the ground already, come up out of it in this long (ms) instead of being
## there at once.
const GROW_MS := 700.0
## The rocks' ground fringe (set_fringe): the band climbs this share of a rock's height above the ground, and
## never more than FRINGE_MAX_M metres — TerrainBlend's max_height_ratio and height, for placed objects.
const FRINGE_RATIO := 0.3
const FRINGE_MAX_M := 0.4
## Floats per laid object: a MultiMesh transform (12) and its custom data (4) — the object's place in the
## chunk again, which the fade in needs and a shader cannot read back from the transform — and, last, the
## object's layer slot (1, 2…), positive when the object collides ([method is_solid]), negative when not.
const ROW := 16
## A dressed model's meta: the ground colour its material was tinted for (NovaBody.biome_tint of its variant's
## catalogue rock, rock_tint). Each block of rocks is tinted again for the ground it stands on (_tint_block).
const BASE_TINT_META := &"nova_base_tint"
## How far a block's tint may stray from its material's, per channel (ground_ratio).
const GROUND_RATIO_RANGE := Vector2(0.2, 4.0)
## Which laid objects collide (the server lays them as boxes, NovaRockCollision): those at least
## SOLID_MIN_SIZE_M long (largest side) AND standing at least SOLID_MIN_PROUD_M above the ground — a 4 m wide
## gravel patch 6 cm thick is long, and nothing anyone bumps into.
const SOLID_MIN_SIZE_M := 1.0
const SOLID_MIN_PROUD_M := 0.5
## Which laid objects cast a shadow: those standing at least this high above the ground at their layer's
## largest scale (proud_height). Every block of a model is one more draw in each shadow pass; gravel, pebbles
## and flat rubble cast a shadow no one sees, and with them a drive drew 4 200 draws a frame instead of
## 2 500 (16 fps instead of 30, 2026-11-28).
const SHADOW_MIN_PROUD_M := 0.3
## A wide object (a dune, a slab, a big outcrop) is laid on the ground under its whole footprint, not on the one
## grid cell under its middle: from this reach (m, the model's half width at its scale) the ground is sampled round
## it (footprint_fit), the object is tilted to the plane of those samples, its layer's "max_slope_deg" is asked of
## that plane, and it is left out where the ground falls away under its edge (a ridge, a mountain flank, a rim) —
## where it showed as a flat sheet hanging in the air.
const FOOTPRINT_MIN_REACH_M := 12.0
## The two rings of footprint samples, as shares of the object's reach, and how many on each.
const FOOTPRINT_RINGS := [0.9, 0.5]
const FOOTPRINT_RING_SAMPLES := [8, 4]
## How far the ground may lie under the plane of a wide object's footprint before the object is left out: this
## share of its reach (the rolling of an open ground) plus FOOTPRINT_GAP_M, on top of the depth it is sunk by.
const FOOTPRINT_GAP_SHARE := 0.035
const FOOTPRINT_GAP_M := 1.0
## Beside the cutting of a road or a railway, an object's footprint is looked at from this reach (m): the ground falls
## away 2 to 10 m there, and half a boulder hung over the road. The gap allowed is at most this share of its reach.
const CUT_FOOTPRINT_MIN_REACH_M := 2.0
const CUT_FOOTPRINT_GAP_SHARE := 0.1


## How far a model of bounds [param aabb], scaled by [param scale] and sunk by [param sink] of its height
## (lay_chunk), stands above the ground: from the ground line to its top, along its own up.
static func proud_height(aabb: AABB, scale: float, sink: float) -> float:
	return (aabb.end.y - sink * maxf(aabb.size.y, 0.01)) * scale


## True when an object of bounds [param aabb] at [param scale], sunk by [param sink], collides.
static func is_solid(aabb: AABB, scale: float, sink: float) -> bool:
	return aabb.get_longest_axis_size() * scale >= SOLID_MIN_SIZE_M \
			and proud_height(aabb, scale, sink) >= SOLID_MIN_PROUD_M


## The smallest scale at which a model of bounds [param aabb] sunk by [param sink] collides (both sides of
## [method is_solid] grow with the scale), INF when none does.
static func solid_scale(aabb: AABB, sink: float) -> float:
	var longest := aabb.get_longest_axis_size()
	var proud := proud_height(aabb, 1.0, sink)
	if longest <= 0.0 or proud <= 0.0:
		return INF
	return maxf(SOLID_MIN_SIZE_M / longest, SOLID_MIN_PROUD_M / proud)


## True when some object of layer [param d] (an entry of layer_descs) can collide.
static func layer_can_collide(d: Dictionary) -> bool:
	for s: float in d.get("solid_scales", PackedFloat32Array()):
		if s <= float(d.scale_max):
			return true
	return false


## HEALPix level whose cells are closest to [param cell_m] metres on a body of [param radius] metres.
static func scatter_nside(radius: float, cell_m: float) -> int:
	var side_at_1 := radius * sqrt(PI / 3.0)  # side of an nside-1 pixel
	var want := side_at_1 / maxf(cell_m, 0.01)
	var n := 1
	while n < MAX_NSIDE and float(n) * 1.41421356 < want:
		n <<= 1
	return n


## 32-bit integer mix (lowbias32). Products stay under 2^63: no overflow anywhere.
static func mix32(x: int) -> int:
	x &= _M32
	x = ((x ^ (x >> 16)) * 0x7feb352d) & _M32
	x = ((x ^ (x >> 15)) * 0x2c1b3c6d) & _M32
	return (x ^ (x >> 16)) & _M32


## Hash of a cell of a layer: depends on nothing but these integers.
static func cell_hash(layer_seed: int, face: int, ix: int, iy: int) -> int:
	var h := mix32(layer_seed ^ 0x9e3779b9)
	h = mix32(h ^ face)
	h = mix32(h ^ (ix & _M32))
	h = mix32(h ^ ((ix >> 32) & _M32))
	h = mix32(h ^ (iy & _M32))
	return mix32(h ^ ((iy >> 32) & _M32))


## The [param k]-th uniform number in [0, 1) drawn from a cell hash.
static func unit(h: int, k: int) -> float:
	return float(mix32(h + k * 0x632be5ab)) / 4294967296.0


## The object of one cell, or {} when the cell is empty. Pure function: see the class comment.
## Returns {fx, fy} (cell position in face coordinates at the layer's level) and uniform numbers u_*.
static func cell_object(layer_seed: int, density: float, face: int, ix: int, iy: int) -> Dictionary:
	var h := cell_hash(layer_seed, face, ix, iy)
	if unit(h, 0) >= density:
		return {}
	return {
		"fx": float(ix) + unit(h, 1),
		"fy": float(iy) + unit(h, 2),
		"u_mesh": unit(h, 3),
		"u_yaw": unit(h, 4),
		"u_scale": unit(h, 5),
		"u_edge": unit(h, 6),
		"u_spill_turn": unit(h, 7),
		"u_spill_far": unit(h, 8),
		"u_keep": unit(h, 9),
	}


## How likely a layer laid in clumps keeps an object at face position ([param fx], [param fy]): 1 inside a
## clump, 0 on the open ground between them, a short ramp at the rim. A smooth noise over a grid of
## [param cells] × [param cells] object cells, read at the object's own place: like the objects themselves it
## depends on nothing but integers of the planet's grid, so every machine and every LOD sees the same clumps.
static func clump_weight(layer_seed: int, face: int, fx: float, fy: float, cells: int, share: float) -> float:
	var gx := fx / cells
	var gy := fy / cells
	var x0 := floori(gx)
	var y0 := floori(gy)
	var tx := smoothstep(0.0, 1.0, gx - x0)
	var ty := smoothstep(0.0, 1.0, gy - y0)
	var s := layer_seed ^ CLUMP_SALT
	var noise := lerpf(
			lerpf(unit(cell_hash(s, face, x0, y0), 0), unit(cell_hash(s, face, x0 + 1, y0), 0), tx),
			lerpf(unit(cell_hash(s, face, x0, y0 + 1), 0), unit(cell_hash(s, face, x0 + 1, y0 + 1), 0), tx), ty)
	# A blend of four uniform numbers gathers around 0.5: stretch it back so [param share] is about the
	# share of ground the clumps hold.
	noise = clampf((noise - 0.5) * 1.8 + 0.5, 0.0, 1.0)
	return smoothstep(1.0 - share - CLUMP_SOFT, 1.0 - share + CLUMP_SOFT, noise)


## Which of the nine points of a piece of the far carpet (sheet_cover's) lie in the clumps its layer follows: the clearings of a forest
## are open from afar too. It stands at unit [param up], cell position ([param fx], [param fy]) of [param face] at level [param nside],
## turned by [param yaw]; [param half]: half its side, as an angle; the clumps as clump_weight takes them.
static func clump_cover(d: Dictionary, face: int, fx: float, fy: float, up: Vector3, yaw: float, half: float) -> int:
	var nside: int = d.nside
	# The cells' own axes on the ground there, and the piece's among them.
	var ex := HEALPix._face_xy_to_vec(face, fx + 0.5, fy, nside) - HEALPix._face_xy_to_vec(face, fx - 0.5, fy, nside)
	var ey := HEALPix._face_xy_to_vec(face, fx, fy + 0.5, nside) - HEALPix._face_xy_to_vec(face, fx, fy - 0.5, nside)
	var xx := ex.dot(ex)
	var yy := ey.dot(ey)
	var xy := ex.dot(ey)
	var det := xx * yy - xy * xy
	var frame := _basis_on(up, yaw)
	var ax := (frame.x.dot(ex) * yy - frame.x.dot(ey) * xy) / det * half
	var ay := (frame.x.dot(ey) * xx - frame.x.dot(ex) * xy) / det * half
	var bx := (frame.z.dot(ex) * yy - frame.z.dot(ey) * xy) / det * half
	var by := (frame.z.dot(ey) * xx - frame.z.dot(ex) * xy) / det * half
	var out := 0
	for i in 9:
		@warning_ignore("integer_division")
		var v := i / 3 - 1
		var u := i % 3 - 1
		out |= int(clump_weight(d.clump_seed, face, fx + u * ax + v * bx, fy + u * ay + v * by, d.clump_cells, d.clump_share) >= 0.5) << i
	return out


## The clumps layer [param slot] of variant [param v] stands in, for what grows between them (GrassField): {seed, share, m: their size,
## cell_m: its cells'}. Empty when it has none.
static func clumps_of(body: NovaBody, v: Dictionary, slot: int) -> Dictionary:
	var id: int = v.id
	var size := float(body.resolve(id, NovaSchema.scatter_key(slot, "clump_m"))) if slot > 0 else 0.0
	if size <= 0.0 or not bool(body.resolve(id, NovaSchema.scatter_key(slot, "enabled"))):
		return {}
	var follows := int(body.resolve(id, NovaSchema.scatter_key(slot, "clump_of")))
	var of := follows if follows > 0 else slot
	return {"seed": _layer_seed(str(v.key), int(body.resolve(id, NovaSchema.scatter_key(of, "seed"))), of), "m": size,
			"share": float(body.resolve(id, NovaSchema.scatter_key(slot, "clump_share"))),
			"cell_m": float(body.resolve(id, NovaSchema.scatter_key(slot, "cell_m")))}


## The Graphics option a scatter layer's view distance follows (DrawRange): its blocks are drawn, and laid
## (PlanetTerrain), that much farther or nearer.
const VIEW_OPTION := "terrain_distance"
## Every block of a layer (masks of lay_chunk, cell_survivors): at most MAX_BLOCKS² = 64 bits.
const ALL_BLOCKS := -1
## Doubles per cell in cell_survivors' answer: [cx, cy, fx, fy, u_mesh, u_yaw, u_scale, u_edge, u_spill_turn,
## u_spill_far, u_keep].
const CELL_ROW := 11
## False: lay_chunk asks the GDScript twin even when the C# one is there (tests compare the two).
static var native_cells := true
static var _cells_native: Object = null
static var _cells_native_tried := false
static var _cells_native_mutex := Mutex.new()


## The cells (cx, cy) of the [param r] × [param r] block at face position ([param x0], [param y0]) that hold
## an object of the layer — cell_object, then clump_weight when [param clump_cells] > 1 — row by row,
## CELL_ROW doubles each, within the blocks of [param mask] ([param blocks] × [param blocks] of them, bit
## bx + by × blocks; ALL_BLOCKS: all). The reference of NovaCellsNative.CellsInBlocks, which returns the same numbers
## bit for bit.
## [param clump_seed]: the layer whose clumps are followed (-1: the layer's own).
static func cell_survivors(layer_seed: int, density: float, face: int, x0: int, y0: int, r: int,  # gdlint: ignore=function-arguments-number
		clump_cells: int, clump_share: float, blocks: int = 1, mask: int = ALL_BLOCKS, clump_seed: int = -1) -> PackedFloat64Array:
	var clumps := clump_seed if clump_seed >= 0 else layer_seed
	var out := PackedFloat64Array()
	for cy in r:
		@warning_ignore("integer_division")
		var row_block := (cy * blocks / r) * blocks
		for cx in r:
			@warning_ignore("integer_division")
			var bit := row_block + cx * blocks / r
			if (mask >> bit) & 1 == 0:
				continue
			var ix := x0 + cx
			var iy := y0 + cy
			var h := cell_hash(layer_seed, face, ix, iy)
			if unit(h, 0) >= density:
				continue
			var fx := float(ix) + unit(h, 1)
			var fy := float(iy) + unit(h, 2)
			var u_edge := unit(h, 6)
			if clump_cells > 1 and u_edge >= clump_weight(clumps, face, fx, fy, clump_cells, clump_share):
				continue
			out.append_array([cx, cy, fx, fy, unit(h, 3), unit(h, 4), unit(h, 5), u_edge, unit(h, 7), unit(h, 8),
					unit(h, 9)])
	return out


## cell_survivors, from the C# twin when it is there (NativeScript: a stale assembly falls back).
static func _survivors(layer_seed: int, density: float, face: int, x0: int, y0: int, r: int,  # gdlint: ignore=function-arguments-number
		clump_cells: int, clump_share: float, blocks: int = 1, mask: int = ALL_BLOCKS, clump_seed: int = -1) -> PackedFloat64Array:
	if native_cells:
		_cells_native_mutex.lock()
		if not _cells_native_tried:
			_cells_native_tried = true
			var script := NativeScript.load_usable("res://scenes/planet/native/NovaCellsNative.cs", ["CellsInBlocks", "CellsInClumps"])
			_cells_native = script.new() if script != null else null
		var native: Object = _cells_native
		_cells_native_mutex.unlock()
		if native != null:
			return native.CellsInClumps(layer_seed, clump_seed if clump_seed >= 0 else layer_seed, density, face, x0, y0, r, clump_cells,
					clump_share, blocks, mask)
	return cell_survivors(layer_seed, density, face, x0, y0, r, clump_cells, clump_share, blocks, mask, clump_seed)


## The colour of variant [param id]'s rock as the ground wears it: towards the light tint of the rock
## catalogue, as most of the ground is (the dark one is its impurities, RockImpurity).
## [param default_rock]: the rock of the ground outside any zone (see NovaBody.rock_of).
static func rock_tint(body: NovaBody, id: int, default_rock := "", with_own := true) -> Color:
	var rock := body.rock_of(id, default_rock)
	var pair: Array = RockCatalogue.colors_of(rock) if rock != "" else []
	var c: Color = (pair[0] as Color).lerp(pair[1], 0.15) if not pair.is_empty() else Color(0.6, 0.6, 0.6)
	# A ground with its own colour (ground/own_color) is that colour whatever the rock: its rocks wear it too.
	var own := clampf(float(body.resolve(id, "ground/own_color")), 0.0, 1.0)
	if own > 0.0 and with_own:
		var t: Color = body.resolve(id, "ground/tint")
		c = c.lerp(Color(t.r, t.g, t.b), own)
	return c


## Whether variant [param id]'s ground is the corundum plateau's own rock (ground/corundum).
static func wears_corundum(body: NovaBody, id: int, default_rock := "") -> bool:
	return bool(body.resolve(id, "ground/corundum")) and RockCatalogue.colors_of(body.rock_of(id, default_rock)).size() >= 2


static var _massif_rocks := {}
static var _massif_turn := Basis.IDENTITY


## The massif's rock (DmFineMeshNode.massif_material) for the untextured pieces laid on it, one per massif [param zone]
## of [param data], in the massif's own frame: the stone runs on from its fine mesh. Without one: what a piece's model
## is made with, until its block is laid on a massif.
static func massif_rock_material(data: RefCounted = null, zone: MountainRelief.Zone = null) -> Material:
	var id := zone.dm_key if zone != null else ""
	if not _massif_rocks.has(id):
		var field: GDScript = load("res://scenes/planet/volcano/dm_fine_mesh.gd")
		var dust := Color(0.45, 0.42, 0.40)
		var m: ShaderMaterial
		if zone == null:
			m = field.massif_material(Vector3.RIGHT, Vector3.UP, Vector3.FORWARD, dust, 0)
		else:
			m = field.massif_material(zone.dm.East(), zone.dm.Centre(), zone.dm.North(), dust, zone.prm.seed)
			m.set_shader_parameter("planet_radius", data.radius)
		m.set_shader_parameter("monde_vers_planete", _massif_turn)
		_massif_rocks[id] = m
	return _massif_rocks[id]


## The planet turns: [param to_planet], world axes to the planet's, for the pieces' rock (dm_massif.gdshader reads it
## where they stand). Every frame, from PlanetTerrain; written only when it moved.
static func turn_massif_rocks(to_planet: Basis) -> void:
	if to_planet.is_equal_approx(_massif_turn):
		return
	_massif_turn = to_planet
	for m: ShaderMaterial in _massif_rocks.values():
		m.set_shader_parameter("monde_vers_planete", to_planet)


## The pieces of [param mmi] (a chunk centred at [param center], planet frame) take the rock of the massif they stand on
## (MASSIF_AT_META: where the first of them is).
static func _wear_massif_rock(mmi: MultiMeshInstance3D, data: RefCounted, center: Vector3) -> void:
	var mesh := mmi.multimesh.mesh
	for surface in mesh.get_surface_count():
		if mesh.surface_get_material(surface) != massif_rock_material():
			return
	var first: Vector3 = mmi.get_meta(MASSIF_AT_META)
	var zone: MountainRelief.Zone = MountainRelief.dm_massif_at(data, first.normalized())[1]
	if zone == null:
		return
	mmi.material_override = massif_rock_material(data, zone)
	mmi.set_instance_shader_parameter("dm_tile_origin", center - zone.dm.Centre() * data.radius)
	mmi.set_instance_shader_parameter("plaine_instance",
			first.length() - data.radius - MountainRelief.dm_massif_surface(data, first.normalized()).x)


## The blocks of [param mmi], models with a rock of their own to colour, take that of the Earth-like massif they lie on.
static func _wear_earth_rock(mmi: MultiMeshInstance3D) -> void:
	var planet := Planet.of(mmi)
	if planet == null or planet.planet_data == null:
		return
	var first: Vector3 = mmi.get_meta(MASSIF_AT_META)
	var zone: MountainRelief.Zone = MountainRelief.dm_massif_at(planet.planet_data, first.normalized())[1]
	if zone != null and not zone.earth.is_empty():
		MountainRelief.DM_EARTH.dress(mmi, zone.earth, zone.prm.seed)


## Dressed mesh [param m] of a massif layer: its rock surfaces take the massif's rock colour (MASSIF_ROCK) at variant
## [param id]'s ground gain; _tint_block then gives each block part of the ground's hue and a hue of its own.
static func _massif_tint(m: Mesh, body: NovaBody, id: int) -> void:
	var colour := tint_colour(MASSIF_ROCK, float(body.resolve(id, "ground/texture_gain")) * ROCK_ALBEDO_MULT)
	for surface in m.get_surface_count():
		var mat := m.surface_get_material(surface) as ShaderMaterial
		if mat != null and mat.shader == ROCK_SHADER:
			mat.set_shader_parameter("tint", colour)
	m.set_meta(MASSIF_TINT_META, true)


## A material's colour for [param tint] × [param gain]. The ground's tint reaches its shader as a vertex
## colour, read as it is (no sRGB decoding); a material's colour is decoded. Encoded first, both end up with
## the same numbers — without this the rocks came out darker and redder than the ground they stand on.
static func tint_colour(tint: Color, gain: float) -> Color:
	return Color(minf(tint.r * gain, 1.0), minf(tint.g * gain, 1.0), minf(tint.b * gain, 1.0)).linear_to_srgb()


## What a rock takes from the ground of variant [param id], for the two materials below: its colour (as
## the terrain shader: tint × gain × the material's albedo multiplier), its tile and its textures (null
## when the variant names none).
static func _ground_look(body: NovaBody, id: int, default_rock: String) -> Dictionary:
	# The ground's close-up tile: a rock is looked at from near. The large tile, 13 times the size of a 1 m
	# boulder, showed a blurred thirteenth of the texture on it.
	var fine := float(body.resolve(id, "ground/detail_tile_m"))
	return {
		"colour": tint_colour(rock_tint(body, id, default_rock),
				float(body.resolve(id, "ground/texture_gain")) * ROCK_ALBEDO_MULT),
		"tile_m": maxf(fine if fine > 0.0 else float(body.resolve(id, "ground/tile_m")), 0.1),
		"albedo": _texture_of(body, id, "ground/albedo_texture"),
		"normal": _texture_of(body, id, "ground/normal_texture"),
		"normal_strength": float(body.resolve(id, "ground/normal_strength")),
	}


## The texture variant [param id] names at [param key], null when it names none or the file is gone.
static func _texture_of(body: NovaBody, id: int, key: String) -> Texture2D:
	var path := str(body.resolve(id, key))
	return load(path) as Texture2D if path != "" and ResourceLoader.exists(path) else null


## [param mesh] dressed for variant [param id]: a copy whose textured surfaces (a scanned or sculpted rock)
## wear [method rock_material] — the ground's rock grain over the model's own textures, [param own_share]
## of its base colour kept — and whose bare surfaces wear [param ground] ([method ground_material]).
## [param sink]: the share of its height the model is sunk into the ground (lay_chunk), where its fringe starts.
## [param raw]: its bare surfaces are broken rock (raw_material) on any ground, as on a corundum plateau.
static func dressed(mesh: Mesh, body: NovaBody, id: int, ground: Material, own_share: float = 1.0,
		default_rock := "", sink: float = 0.0, raw := false) -> Mesh:
	var copy: Mesh = mesh.duplicate()
	raw = raw or wears_corundum(body, id, default_rock)
	for surface in copy.get_surface_count():
		var own := copy.surface_get_material(surface) as BaseMaterial3D
		if own != null and own.resource_name.ends_with(CRYSTAL_SUFFIX) and wears_corundum(body, id, default_rock):
			copy.surface_set_material(surface, crystal_material(body, id, default_rock))
		elif own != null and own.albedo_texture != null:
			var m := rock_material(own, body, id, own_share, default_rock)
			set_fringe(m, body, id, mesh.get_aabb(), sink, default_rock)
			copy.surface_set_material(surface, m)
		elif raw:
			var broken := raw_material(body, id, default_rock)
			broken.set_shader_parameter("raw_stones", own != null and own.resource_name.ends_with(STONES_SUFFIX))
			copy.surface_set_material(surface, broken)
		else:
			copy.surface_set_material(surface, ground)
	return copy


## The end of the name of the material of a clear crystal: its model wears the plateau's rock (crystal_material).
const CRYSTAL_SUFFIX := "_crystal"
## The end of the name of the material of fallen stones: their vertex colours tell their edges (nova_rock.gdshader, raw_stones).
const STONES_SUFFIX := "_rock"
## How rough raw corundum is.
const RAW_ROUGHNESS := 0.62
const CRYSTAL_SHADER := preload("res://scenes/planet/nova/corundum_crystal.gdshader")


## A clear crystal of variant [param id]'s corundum: its tints, as the ground wears them (NovaBody.corundum_look).
static func crystal_material(body: NovaBody, id: int, default_rock := "") -> ShaderMaterial:
	var pair := RockCatalogue.colors_of(body.rock_of(id, default_rock))
	var core := RockCatalogue.core_colors_of(body.rock_of(id, default_rock))
	var m := ShaderMaterial.new()
	m.shader = CRYSTAL_SHADER
	var tints := [pair[0], pair[1], core[1] if core.size() >= 2 else pair[1]]
	for k in 3:
		var c := (tints[k] as Color).srgb_to_linear()
		m.set_shader_parameter(["c_light", "c_dark", "c_core"][k], Vector3(c.r, c.g, c.b) * [0.9, 0.85, 0.85][k])
	return m


## A broken piece of variant [param id]'s corundum, a model with no texture of its own: the ground's grain in the
## tints the walls it fell from make of the ground's colour (_tint_block).
static func raw_material(body: NovaBody, id: int, default_rock := "") -> ShaderMaterial:
	var look := _ground_look(body, id, default_rock)
	var m := ShaderMaterial.new()
	m.shader = ROCK_SHADER
	m.set_shader_parameter("own_share", 0.0)
	m.set_shader_parameter("roughness_scale", RAW_ROUGHNESS)
	m.set_shader_parameter("raw_corundum", true)
	# The catalogue rock's, which _tint_block turns into the ground's: a ground's own colour is in what it is turned into.
	m.set_shader_parameter("tint", tint_colour(rock_tint(body, id, default_rock, false), 1.0))
	if look.albedo != null:
		var mean := NovaBody.texture_mean(look.albedo, true)
		m.set_shader_parameter("detail_mean", Vector3(mean.r, mean.g, mean.b).max(Vector3.ONE * 0.02))
	m.set_shader_parameter("detail_tile_m", look.tile_m)
	m.set_shader_parameter("detail_albedo", look.albedo)
	m.set_shader_parameter("detail_normal", look.normal)
	m.set_shader_parameter("detail_normal_strength", look.normal_strength)
	return m


## The material of a textured rock on variant [param id]'s ground (nova_rock.gdshader): the textures of
## [param own], the model's material, under the ground's rock texture at its close-up tile.
static func rock_material(own: BaseMaterial3D, body: NovaBody, id: int, own_share: float,
		default_rock := "") -> ShaderMaterial:
	var look := _ground_look(body, id, default_rock)
	var m := ShaderMaterial.new()
	m.shader = ROCK_SHADER
	m.set_shader_parameter("own_albedo", own.albedo_texture)
	m.set_shader_parameter("own_normal", own.normal_texture)
	var orm := own.ao_texture if own.ao_texture != null else own.roughness_texture
	m.set_shader_parameter("own_orm", orm)
	m.set_shader_parameter("roughness_scale", 1.0 if orm != null else float(body.resolve(id, "ground/roughness")))
	m.set_shader_parameter("own_share", own_share)
	m.set_shader_parameter("tint", look.colour)
	m.set_shader_parameter("detail_tile_m", look.tile_m)
	m.set_shader_parameter("detail_albedo", look.albedo)
	m.set_shader_parameter("detail_normal", look.normal)
	m.set_shader_parameter("detail_normal_strength", look.normal_strength)
	return m


## Gives rock material [param m] (nova_rock.gdshader) its ground fringe: the foot of the rock in the look of
## variant [param id]'s ground (NovaBody.ground_look: its materials, tiles, gains, strength, contrast,
## occlusion), the band starting where the ground meets a model of bounds [param aabb] sunk by [param sink] of its
## height (lay_chunk), or at its lowest point when that is higher. The patches the rock stands in are read by the
## shader at the rock's place, as the ground reads them. Left off when the variant's ground has no texture.
static func set_fringe(m: ShaderMaterial, body: NovaBody, id: int, aabb: AABB, sink: float, default_rock := "") -> void:
	var look := body.ground_look(id)
	if look.is_empty():
		m.set_shader_parameter("fringe_on", false)
		return
	var layers: Array = look.layers
	var ground_y := maxf(aabb.position.y, sink * aabb.size.y)
	m.set_shader_parameter("fringe_on", true)
	m.set_shader_parameter("fringe_ground_y", ground_y)
	m.set_shader_parameter("fringe_top_y", aabb.end.y)
	m.set_shader_parameter("fringe_ratio", FRINGE_RATIO)
	m.set_shader_parameter("fringe_max_m", FRINGE_MAX_M)
	var scale := Vector3.ZERO
	var gain := Vector3.ONE
	var share := Vector3(1.0, 0.0, 0.0)
	var patch := Vector3.ZERO
	var offset := Vector3(0.0, 0.0, 1.0)
	var ao := Vector3.ONE
	for i in 3:
		var l: Dictionary = layers[i] if i < layers.size() else layers[0]
		var mean := NovaBody.texture_mean(l.tex, true)
		m.set_shader_parameter("ground_albedo_%d" % i, l.tex)
		m.set_shader_parameter("ground_mean_%d" % i, Vector3(mean.r, mean.g, mean.b))
		scale[i] = float(l.scale)
		gain[i] = float(l.gain)
		ao[i] = NovaBody.ao_factor(l)
		if i > 0 and i < layers.size():
			share[i] = float(l.share)
			patch[i] = float(l.patch_scale)
			offset[i] = float(l.offset)
	m.set_shader_parameter("ground_scale", scale)
	m.set_shader_parameter("ground_gain", gain)
	m.set_shader_parameter("ground_share", share)
	m.set_shader_parameter("ground_patch_scale", patch)
	m.set_shader_parameter("ground_offset_k", offset)
	m.set_shader_parameter("ground_ao", ao)
	m.set_shader_parameter("ground_fine_scale", float(look.fine_scale))
	m.set_shader_parameter("ground_fine_range", Vector2(float(look.fine_near), float(look.fine_far)))
	m.set_shader_parameter("ground_strength", float(look.strength))
	m.set_shader_parameter("ground_contrast", float(look.contrast))
	m.set_shader_parameter("ground_macro", Vector2(float(look.macro_strength), float(look.macro_scale)))
	# The vertex colour the ground wears there: the rock's tint, as the rocks themselves take it (rock_tint).
	var t := body.biome_tint(rock_tint(body, id, default_rock))
	m.set_shader_parameter("ground_tint", Vector3(t.r, t.g, t.b))


## The ground's look for a model without textures of its own, standing on variant [param id]: the ground's
## textures laid by position over the object (no UVs needed), its rock's colour, and the light the model's
## own shape lets in (vertex colour). So a rock is made of the ground it stands on, whatever the corundum.
static func ground_material(body: NovaBody, id: int, default_rock := "") -> StandardMaterial3D:
	var look := _ground_look(body, id, default_rock)
	var m := StandardMaterial3D.new()
	m.albedo_color = look.colour
	m.vertex_color_use_as_albedo = true
	m.roughness = float(body.resolve(id, "ground/roughness"))
	m.uv1_triplanar = true
	# A sharp choice between the three projections: blended wide, the one that sees a face edge-on smears
	# long streaks over it.
	m.uv1_triplanar_sharpness = ROCK_TRIPLANAR_SHARPNESS
	m.uv1_scale = Vector3.ONE / float(look.tile_m)
	m.albedo_texture = look.albedo
	if look.normal != null:
		m.normal_enabled = true
		m.normal_texture = look.normal
		m.normal_scale = look.normal_strength
	# Occlusion (red) and roughness (green) from the ground's own image, when it has one.
	var orh := _texture_of(body, id, "ground/orh_texture")
	if orh != null:
		m.ao_enabled = true
		m.ao_texture = orh
		m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		m.roughness_texture = orh
		m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	return m


## The cells of a layer at level [param sn] inside chunk ([param nside], [param ipix]): the r × r block
## of face coordinates starting at (x0, y0) on [param face]. {} when the layer is coarser than the chunk
## or would put more than 4^MAX_DEPTH cells on it.
static func chunk_cells(nside: int, ipix: int, sn: int) -> Dictionary:
	if sn < nside or sn > nside << MAX_DEPTH:
		return {}
	var fxy := HEALPix.pix2face_xy(nside, ipix)
	@warning_ignore("integer_division")
	var r := sn / nside
	return {"face": int(fxy.face), "x0": int(fxy.ix) * r, "y0": int(fxy.iy) * r, "r": r}


## The exact zone lookup for lay_chunk on [param data]'s body: {variant_at: dir → variant id (the first
## zone holding dir, as the ground's vertices use), candidates: the variants whose objects can stand on the
## chunk — those of its export tile, and of the tiles around it when a neighbour's objects can spill onto
## it (PlanetChunk.nova_tiles_within), clearance: the ground the scatter keeps clear of on this chunk (roads,
## buildings, villages: NovaClearance) — absent when the chunk meets none}.
## Thread-safe like the chunk builders (PlanetData's zone cache is locked).
## [param body]: the Nova body to read, when it is not [param data]'s dressed one (the server's, data.nova_relief).
static func zone_context(data: PlanetData, nside: int, ipix: int, body: NovaBody = null) -> Dictionary:
	var nova := body if body != null else data.nova
	if nova == null or data.export_nside <= 0:
		return {}
	var en := data.export_nside
	var tiles := {}  # export tile → its zones ready for lookups, for this chunk's objects (one worker)
	var variant_at := func(dir: Vector3) -> int:
		var tile := HEALPix.vec2pix_nest(en, dir)
		if not tiles.has(tile):
			tiles[tile] = PlanetChunk.nova_entries(nova, PlanetChunk.nova_zones_of(data, en, tile))
		return PlanetChunk.nova_variant_in(tiles[tile], dir)
	var candidates := {}
	if nside >= en:
		for tile in PlanetChunk.nova_tiles_within(data, nside, ipix, nova.max_spill_m()):
			var covered := false
			for z: Dictionary in PlanetChunk.nova_zones_of(data, en, tile):
				candidates[nova.variant_id_for_zone(z)] = true
				covered = covered or str(z.get("coverage", "")) == "full"
			if not covered:
				candidates[1] = true
	var out := {"variant_at": variant_at, "candidates": candidates}
	# The ground under a wide object's footprint (footprint_fit): the body's relief at full detail, the same answer
	# at every level of detail and on the server. One sampler per chunk laying (its tile frames are its own). The
	# cuttings of the roads and railways are in it (GradeBed.CutGround, kept here: a Callable does not hold it).
	var cut := GradeBed.CutGround.new(data, nside, ipix, data.relief_sampler())
	out["cut"] = cut
	out["ground_at"] = cut.height
	out["ground_radius"] = data.radius
	if data.sea_surface:
		out["sea_radius"] = data.radius + data.sea_level()
	var clearance := NovaClearance.for_chunk(data, nside, ipix)
	if clearance != null:
		out["clearance"] = clearance
	# The landforms that cross the biomes (NovaSites: the pack's canyons, …) reaching the chunk: the layers kept to one
	# of their zones ask them where each object stands. Absent without any.
	# The shore cliffs (Dying Cliffs) reaching the chunk: nothing is laid on their wall, sea side or fine edge (the
	# chunk's grid, which the objects stand on, is not the ground drawn there).
	if data.has_shores():
		var c_dir := HEALPix.pix2vec_nest(nside, ipix)
		if not data.shores_near(c_dir, 0.75 * data.radius * sqrt(PI / 3.0) / float(nside)).is_empty():
			out["shore"] = data._shore_native
	if data.shore_on():
		out["shore_x"] = data.shore_distance_sampler()
	if data.river_banks_near(nside, ipix):
		out["river"] = data._river_native
	var sites := NovaSites.chunk_context(data, nside, ipix)
	if not sites.is_empty():
		out["sites"] = sites
		out["radius"] = data.radius
	var said: Variant = NovaLay.said_of(data, nova, en, candidates, nside >= en)
	if said != null:
		out["lay"] = said
	return out


## sheet_cover: all nine points, its corners and its middle; and what tells a piece's row from a plant's (its 13th number,
## foliage_cull.glsl: no plant stands so far, m, from its chunk's middle).
const SHEET_WHOLE := 511
const SHEET_CROSS := 341
const SHEET_MARK := 1.0e6


## No plant stands nearer the sea than this (m), but those a layer keeps to the shore's belt; asked of those that stand on the drawn ground
## lower than SEA_ASK_M over the sea. Without a shore profile: lower than PLANT_OVER_SEA_M over it.
const PLANT_INLAND_M := 2.0
const SEA_ASK_M := 30.0
const PLANT_OVER_SEA_M := 0.3


## Everything a worker needs to lay one layer: plain values and loaded meshes, read-only.
## [param body] gives the settings; meshes are loaded here (main thread). [param default_rock]: the rock of
## the ground outside any zone (see NovaBody.rock_of). [param bare]: the models as they are, without the
## ground's look (the server, which only needs their bounds). [param stop]: [true] ends it between two models, the
## answer then empty (the game is quitting).
static func layer_descs(body: NovaBody, radius: float, default_rock := "", bare := false, stop: Array = [false]) -> Array:
	var out: Array = []
	for v in body.variants:
		var id: int = v.id
		for s in NovaSchema.SCATTER_SLOTS:
			var slot := s + 1
			var of := func(field: String) -> Variant:
				return body.resolve(id, NovaSchema.scatter_key(slot, field))
			if not bool(of.call("enabled")):
				continue
			var view_limit := float(of.call("view_m"))
			var meshes: Array = []
			var heights := PackedFloat32Array()
			var reaches := PackedFloat32Array()  # how far each model reaches from its middle, along the ground
			var spans := PackedFloat32Array()  # how far from its cell's point: off-centre models, pieces moved up a slope
			var up_slope := MASSIF_INTO_SLOPE if NovaSites.id_of(int(of.call("site"))).begins_with("massif") else 0.0
			var solid_scales := PackedFloat32Array()  # from which scale each model collides (solid_scale)
			var riders: Array = []  # what grows on each model (KarstTower.riders)
			var sheets := PackedFloat32Array()  # half the side of a piece of the far carpet (m), 0 for all else
			var shadows := PackedByteArray()  # whether each model casts a shadow (SHADOW_MIN_PROUD_M)
			var view := 0.0
			# Dressed in the ground's look: this variant's own copy of each model, so the same model stands
			# on two corundums in two colours.
			var look: Material = ground_material(body, id, default_rock) \
					if bool(of.call("like_ground")) and not bare else null
			for p in of.call("meshes"):
				if stop[0]:
					return []
				var m := load_mesh(str(p))
				if m == null:
					continue
				if look != null:
					var in_canyon := NovaSites.id_of(int(of.call("site"))).begins_with("canyon")
					m = dressed(m, body, id, look, float(of.call("own_texture")), default_rock, float(of.call("sink")), in_canyon)
					if in_canyon:
						m.set_meta(CANYON_TINT_META, true)
					m.set_meta(BASE_TINT_META, body.biome_tint(rock_tint(body, id, default_rock, false)))
					if NovaSites.id_of(int(of.call("site"))).begins_with("crack"):
						m.set_meta(CANAL_TINT_META, true)
					# A massif layer's rocks are the massif's: its rock colour, not the plain's.
					if NovaSites.id_of(int(of.call("site"))).begins_with("massif"):
						_massif_tint(m, body, id)
						# An untextured piece (the massif's buttresses and pillars, made by Dying Mountain) wears the
						# massif's own rock (dm_massif.gdshader), not the plain's ground.
						for surface in m.get_surface_count():
							if m.surface_get_material(surface) == look:
								m.surface_set_material(surface, massif_rock_material())
				meshes.append(m)
				riders.append(KarstTower.riders(str(p), m))
				heights.append(maxf(m.get_aabb().size.y, 0.01))
				var plant := m.has_meta(Foliage.PLANT_META)
				var reach := maxf(m.get_aabb().size.x, m.get_aabb().size.z) * 0.5
				reaches.append(minf(reach, PLANT_REACH_M) if plant else reach)
				spans.append(reaches[-1] if plant else span_of(m.get_aabb()) + reaches[-1] * up_slope)
				var trunkless := plant and not Foliage.stops(m.get_meta(Foliage.PLANT_META))
				var walked := plant and Foliage.walked_on(m.get_meta(Foliage.PLANT_META))
				var loose := trunkless or not bool(of.call("solid"))
				solid_scales.append(INF if loose else 0.0 if walked else solid_scale(m.get_aabb(), float(of.call("sink"))))
				sheets.append(m.get_aabb().size.x * 0.5 if trunkless and Foliage.is_sheet(m.get_meta(Foliage.PLANT_META)) else 0.0)
				shadows.append(int(proud_height(m.get_aabb(), float(of.call("scale_max")), float(of.call("sink")))
						>= SHADOW_MIN_PROUD_M))
				if not Engine.is_editor_hint():
					m.set_meta("nova_path", str(p))  # its file, named by the collision debug view's legend
				view = maxf(view, view_of(m, view_limit))
			if meshes.is_empty():
				continue
			var nside := scatter_nside(radius, float(of.call("cell_m")))
			var cell_side := HEALPix.pixel_side_length(nside, radius)
			var clumps_of := int(of.call("clump_of")) if int(of.call("clump_of")) > 0 else slot
			out.append({
				"variant": id,
				"slot": slot,
				"seed": _layer_seed(str(v.key), int(of.call("seed")), slot),
				"nside": nside,
				# Clumps, in object cells a side (1 = no clumps).
				"clump_cells": maxi(roundi(float(of.call("clump_m")) / cell_side), 1),
				"clump_share": float(of.call("clump_share")),
				# Whose clumps: its own, or another layer's of the variant -- the storeys of one forest share its clearings.
				"clump_seed": _layer_seed(str(v.key), int(body.resolve(id, NovaSchema.scatter_key(clumps_of, "seed"))), clumps_of),
				"cell_side_m": cell_side,
				# How far the layer's farthest-seen model is drawn: beyond it the layer is not laid at all
				# (PlanetTerrain lays a chunk's layers by its distance to the camera).
				"view_m": view,
				# The layer's own limit on how far it is drawn, 0 when its objects' sizes decide.
				"view_limit": view_limit,
				# Pieces of the far carpet that follow clumps: laid whole or cut along them (clump_cover), not drawn at random.
				"carpet": float(of.call("clump_m")) > 0.0 and not sheets.has(0.0),
				# How far the layer's objects spill over their variant's frontier, as an angle from the
				# planet's centre: the width of the ground's own transition, or its own.
				"spill": (float(of.call("spill_m")) if float(of.call("spill_m")) > 0.0
						else float(body.resolve(id, "ground/transition_m"))) / radius,
				"density": float(of.call("density")),
				"scale_min": float(of.call("scale_min")),
				"scale_max": float(of.call("scale_max")),
				"sink": float(of.call("sink")),
				"align": float(of.call("align")),
				# How much the objects face the prevailing wind (0 = random yaw) and how regularly they are
				# spaced (0 = anywhere in their cell, 1 = at its middle).
				"wind_align": float(of.call("wind_align")),
				"regular": float(of.call("regular")),
				# Its distances to the sea, m (0 = no limit): PlanetData.shore_distance_sampler, asked by lay_chunk.
				"shore_min": float(of.call("shore_min_m")),
				"shore_max": float(of.call("shore_max_m")),
				# Its distances to a river's edge, m (0 to 0: no such belt), and the banks it lies on (NovaSchema.SCATTER).
				"bank_min": float(of.call("bank_min_m")),
				"bank_max": float(of.call("bank_max_m")),
				"bank_coarse": float(of.call("bank_coarse")),
				"bank_face": float(of.call("bank_face_m")),
				"cos_slope": cos(deg_to_rad(float(of.call("max_slope_deg")))),
				# Over 0: pieces of cliff, laid against a massif's walls steeper than that only.
				"wall_cos": cos(deg_to_rad(float(of.call("min_slope_deg")))) if float(of.call("min_slope_deg")) > 0.0 else 0.0,
				"meshes": meshes,
				"heights": heights,
				"reaches": reaches,
				"spans": spans,
				"solid_scales": solid_scales,
				"riders": riders,
				"sheets": sheets,
				"shadows": shadows,
				# The landform zone the layer is kept to (NovaSites.SITES' index; 0 = everywhere).
				"site": int(of.call("site")),
				# Kept to a massif or one of its zones: the only layers laid on the massif's rock (lay_chunk).
				"on_massif": NovaSites.climbs(int(of.call("site"))),
				# Kept to a landform in the body's own file (the ground outside any zone): the landform's layer
				# on the whole body, whatever biome it crosses — set once, not in every biome.
				# A layer of the rivers' banks set there likewise: every river of the body, on every ground.
				"body_wide": ((int(of.call("site")) != 0 and not NovaSites.is_exclusion(int(of.call("site"))))
						or float(of.call("bank_max_m")) != 0.0) and str(v.key) == NovaBody.DEFAULT_KEY,
			})
			out.append_array(KarstTower.tiers(out[-1]))
	return out


## The seed of layer [param slot] of variant [param key], from its setting [param seed_setting].
static func _layer_seed(key: String, seed_setting: int, slot: int) -> int:
	return mix32(seed_setting * 131 + slot) ^ (key.hash() & _M32)


## How far [param mesh] is drawn: the layer's own [param limit] when it sets one, else by the model's size.
## The one rule for laying a layer, culling its nodes and fading its rocks in.
static func view_of(mesh: Mesh, limit: float) -> float:
	return limit if limit > 0.0 else mesh.get_aabb().get_longest_axis_size() * VIEW_PER_SIZE


## How far (m) a model of box [param box] reaches from its origin along the ground, turned any way: its farthest corner.
## Half its longest side fell short by up to 1.41 (a whaleback fills its box), and a corner still lay on the road.
static func span_of(box: AABB) -> float:
	return Vector2(maxf(absf(box.position.x), absf(box.end.x)), maxf(absf(box.position.z), absf(box.end.z))).length()


## A Mesh from a .tres/.res/.mesh, or the merged meshes of a scene (.glb, .tscn). Null when unusable. In the
## game, read once per path (_meshes_read): the scene a model is taken from is freed here, so it leaves the
## resource cache, and every variant naming the model read it again — 12 variants, ~200 loads of the same
## twenty models as the player's planet arrived (2026-11-24). The editor reads it again, a model re-imported.
static func load_mesh(path: String) -> Mesh:
	if path == "" or not ResourceLoader.exists(path):
		return null
	if Engine.is_editor_hint():
		return _read_mesh(path)
	_meshes_mutex.lock()
	var known: Variant = _meshes_read.get(path)
	_meshes_mutex.unlock()
	if known != null:
		return (known as Array)[0]
	var mesh := _read_mesh(path)
	_meshes_mutex.lock()
	_meshes_read[path] = [mesh]
	_meshes_mutex.unlock()
	return mesh


## The files of the models [param descs] (layer_descs) lay, and of the plants that grow on them: path -> true.
static func models_of(descs: Array) -> Dictionary:
	var out := {}
	for d: Dictionary in descs:
		var laid: Array = (d.meshes as Array).duplicate()
		for on: Array in d.get("riders", []):
			for rider: Array in on:
				laid.append(rider[0])
		for mesh: Mesh in laid:
			for meta: StringName in [&"nova_path", Foliage.PLANT_META]:
				if mesh.has_meta(meta):
					out[str(mesh.get_meta(meta))] = true
	return out


## Lets go of the models read, with their materials and textures: read again when named. [param left]: those of a body that is left
## only (path -> true, models_of); empty, every one.
static func forget_models(left := {}) -> void:
	Foliage.forget(left)
	KarstTower.forget(left)
	for kept: Array in [[_meshes_read, _meshes_mutex], [_shapes_made, _shapes_mutex]]:
		(kept[1] as Mutex).lock()
		for of: Variant in (kept[0] as Dictionary).keys():
			if left.is_empty() or left.has(of):
				(kept[0] as Dictionary).erase(of)
		(kept[1] as Mutex).unlock()


static func _read_mesh(path: String) -> Mesh:
	# A plant is laid by its finest level alone, on the server as here: the same bounds, so the same places.
	if Foliage.is_plant(path):
		var plant := Foliage.plant(path)
		if not plant.is_empty():
			return plant.meshes[0]
	var res := load(path)
	if res is Mesh:
		return res
	if res is PackedScene:
		# A model made of one mesh at the scene's origin (a GLB exported for the scatter) is taken as it is:
		# its normals, the tangents its normal map needs and its levels of detail. Rebuilding it surface by
		# surface (mesh_from_scene, for scenes of several meshes) regenerates the normals and drops the rest.
		var scene := (res as PackedScene).instantiate()
		var found := scene.find_children("*", "MeshInstance3D", true, false)
		var whole: Mesh = null
		# A model with the art guide's levels of detail (_LOD0 … _LOD3, docs creativeConcept/3d_models.md):
		# one mesh, LOD0, carrying the others as its own levels, so one MultiMesh draws each rock at the level
		# its distance asks for. Merged surface by surface, the four levels would be drawn on top of each other.
		var levels := lod_levels(found)
		if levels.size() >= 2 and levels.values().all(_at_origin):
			whole = with_lods(levels)
		elif found.size() == 1 and _at_origin(found[0]):
			whole = (found[0] as MeshInstance3D).mesh
		scene.free()
		return whole if whole != null else PlanetVegetation.mesh_from_scene(res)
	return null


static func _at_origin(node: Node) -> bool:
	var n := node as Node3D
	while n != null:
		if not n.transform.is_equal_approx(Transform3D.IDENTITY):
			return false
		n = n.get_parent() as Node3D
	return true


## The levels of detail among [param found] (MeshInstance3D nodes), by the art guide's names <model>_LOD<n>:
## {n: node}. Empty when there is no _LOD0 or a level has no mesh.
static func lod_levels(found: Array) -> Dictionary:
	var pattern := RegEx.create_from_string("(?i)_lod(\\d+)$")
	var levels := {}
	for node: Node in found:
		var hit := pattern.search(node.name)
		var mi := node as MeshInstance3D
		if hit == null or mi == null or mi.mesh == null:
			continue
		levels[int(hit.get_string(1))] = mi
	return levels if levels.has(0) else {}


## How far a level of detail strays from LOD0 (m): the "lod_error_m" its exporter wrote (a glTF extra, on the
## node or its mesh), else a guess from its triangles (half the side of a mean triangle).
static func lod_error(level: MeshInstance3D) -> float:
	for holder: Object in [level, level.mesh]:
		var extras: Variant = holder.get_meta(&"extras") if holder.has_meta(&"extras") else null
		if extras is Dictionary and (extras as Dictionary).has("lod_error_m"):
			return float(extras["lod_error_m"])
	var tris := 0
	for s in level.mesh.get_surface_count():
		var idx: Variant = level.mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX]
		tris += (idx as PackedInt32Array).size() / 3 if idx != null else 0
	return level.mesh.get_aabb().get_longest_axis_size() * 0.5 / sqrt(maxf(tris, 1.0))


## LOD0's mesh of [param levels] (lod_levels) with the coarser levels as its surfaces' own levels of detail:
## each level's vertices appended to LOD0's, its triangles kept as an index array that Godot picks by distance
## (keyed by lod_error, in metres, as the importer's generated levels are). Its materials are LOD0's. A level
## whose surfaces do not match LOD0's (count, vertex format) is left out.
static func with_lods(levels: Dictionary) -> Mesh:
	var order: Array = levels.keys()
	order.sort()
	var base: Mesh = (levels[0] as MeshInstance3D).mesh
	var out := ArrayMesh.new()
	for s in base.get_surface_count():
		var arrays := base.surface_get_arrays(s)
		var lods := {}
		var last := 0.0
		for n: int in order.slice(1):
			var level := levels[n] as MeshInstance3D
			if level.mesh.get_surface_count() != base.get_surface_count():
				continue
			var extra := level.mesh.surface_get_arrays(s)
			if not _same_format(arrays, extra):
				continue
			var offset := (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			var idx := PackedInt32Array(extra[Mesh.ARRAY_INDEX]) if extra[Mesh.ARRAY_INDEX] != null \
					else PackedInt32Array(range((extra[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()))
			for i in idx.size():
				idx[i] += offset
			for a in Mesh.ARRAY_MAX:
				if a != Mesh.ARRAY_INDEX and arrays[a] != null:
					arrays[a] = arrays[a] + extra[a]
			# Coarser and coarser: a level never comes in before the one above it.
			last = maxf(lod_error(level), last + 0.001)
			lods[last] = idx
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], lods)
		out.surface_set_material(s, base.surface_get_material(s))
	out.resource_name = base.resource_name
	return out


static func _same_format(a: Array, b: Array) -> bool:
	for i in Mesh.ARRAY_MAX:
		if i != Mesh.ARRAY_INDEX and (a[i] == null) != (b[i] == null):
			return false
	return true


## The ground of one chunk the layers are laid on (lay_chunk): what its mesh carries in the metas nova_res,
## nova_grid, nova_vid and nova_fine, and where it stands.
class Ground extends RefCounted:
	## The chunk's grid resolution: (res+1)² vertices.
	var res: int
	## The chunk-local surface positions of its grid, row-major (yi * (res+1) + xi).
	var grid: PackedVector3Array
	## The variant id of each grid vertex.
	var vid: PackedInt32Array
	## The chunk's centre, planet-local.
	var center: Vector3
	## The cells drawn finer than the grid, a road's cutting or a building's pad (GradeRefine.build), dunes
	## (DuneMesh.ground_of), a canyon's walls (CanyonBlocks.ground_of): [times halved per cell (0: not cut finer,
	## GradeRefine.FINE_LEFT_OUT: cut finer, but the grid answers for it), where its points start, their heights over the
	## body's radius (m), the quads' diagonals, that radius]. Empty: none.
	var fine: Array

	func _init(p_res: int, p_grid: PackedVector3Array, p_vid: PackedInt32Array, p_center: Vector3, p_fine: Array = []) -> void:
		res = p_res
		grid = p_grid
		vid = p_vid
		center = p_center
		fine = p_fine

	## The ground of cell ([param xi], [param yi]) at ([param tx], [param ty]) of it when it is cut finer: [distance to the
	## body's centre (m), slope along the cell's x, along its y (m a cell), the lowest corner drawn there (m from the
	## centre)]. Empty when it is not.
	func fine_at(xi: int, yi: int, tx: float, ty: float) -> PackedFloat64Array:
		if fine.is_empty():
			return PackedFloat64Array()
		var q := yi * res + xi
		var level: int = (fine[0] as PackedByteArray)[q]
		if level == 0 or level == GradeRefine.FINE_LEFT_OUT:
			return PackedFloat64Array()
		var m := 1 << level
		var a := clampi(int(tx * m), 0, m - 1)
		var b := clampi(int(ty * m), 0, m - 1)
		var u := tx * m - a
		var v := ty * m - b
		var start: int = (fine[1] as PackedInt32Array)[q]
		var heights: PackedFloat32Array = fine[2]
		var h00 := heights[start + b * (m + 1) + a]
		var h10 := heights[start + b * (m + 1) + a + 1]
		var h01 := heights[start + (b + 1) * (m + 1) + a]
		var h11 := heights[start + (b + 1) * (m + 1) + a + 1]
		var du: float
		var dv: float
		var h: float
		if (fine[3] as PackedByteArray)[start + b * m + a] == 1:
			# Cut from the first corner to the last.
			du = h11 - h01 if v >= u else h10 - h00
			dv = h01 - h00 if v >= u else h11 - h10
			h = h00 + u * du + v * dv
		elif u + v <= 1.0:
			du = h10 - h00
			dv = h01 - h00
			h = h00 + u * du + v * dv
		else:
			du = h11 - h01
			dv = h11 - h10
			h = h11 - (1.0 - u) * du - (1.0 - v) * dv
		var low := minf(minf(h00, h10), minf(h01, h11))
		if level == 1:
			# A cell of the grid itself, its two triangles cut in four (CanyonBlocks.ground_of): its own corners.
			low = minf(minf(heights[start], heights[start + 2]), minf(heights[start + 6], heights[start + 8]))
		return PackedFloat64Array([float(fine[4]) + h, du * m, dv * m, float(fine[4]) + low])


## Lays every layer on one chunk. Pure, thread-safe: returns {[mesh, block of the chunk, the layer's view
## limit, the layer's index in [param descs]]: PackedFloat32Array of MultiMesh rows (ROW floats each)}.
## [param ground]: the chunk's grid, its variants and its centre (Ground).
## [param zones]: from zone_context — the variant at an exact direction and the variants the chunk's
## export tile can hold. Without it the grid answers, which depends on the LOD (tests only).
## [param cancel]: [false] the caller sets to true to stop the laying where it is (an empty answer then).
## [param solid_only]: only the objects that collide (the server's colliders), the same rows as the full laying.
## [param masks]: per layer, the blocks to lay (bit bx + by × blocks, layer_blocks): the client lays the blocks
## it draws, and more as the camera nears the others; 0 lays nothing of the layer. Empty: every block. A block
## comes out the same whether laid alone or with the whole chunk.
static func lay_chunk(descs: Array, nside: int, ipix: int, ground: Ground, zones: Dictionary = {}, cancel: Array = [],
		solid_only := false, masks := PackedInt64Array()) -> Dictionary:
	var res := ground.res
	var grid := ground.grid
	var vid := ground.vid
	var center := ground.center
	var out := {}
	if grid.size() != (res + 1) * (res + 1) or vid.size() != grid.size():
		return out
	var fxy := HEALPix.pix2face_xy(nside, ipix)
	var face: int = fxy.face
	var variant_at: Callable = zones.get("variant_at", Callable())
	var clearance: NovaClearance = zones.get("clearance")
	var present: Dictionary = zones.get("candidates", {})
	if present.is_empty():
		for i in vid.size():
			present[vid[i]] = true
	# The landforms reaching the chunk (NovaSites), for the layers kept to one of their zones.
	var sites: Array = zones.get("sites", [])
	var sites_radius := float(zones.get("radius", 0.0))
	var canal_depth_m := NovaSites.canal_depth_m(sites)
	# The ground round a wide object (zone_context's "ground_at"; absent in the tests' bare layings).
	var ground_at: Callable = zones.get("ground_at", Callable())
	var ground_radius := float(zones.get("ground_radius", 0.0))
	var cut: GradeBed.CutGround = zones.get("cut")
	var shore: RefCounted = zones.get("shore")
	var sea_radius := float(zones.get("sea_radius", 0.0))
	var river: RefCounted = zones.get("river")
	var shore_x: Callable = zones.get("shore_x", Callable())
	var fast := NovaLay.begin(zones, fxy, ground)
	for layer in descs.size():
		var d: Dictionary = descs[layer]
		var mask: int = masks[layer] if layer < masks.size() else ALL_BLOCKS
		if mask == 0 or not (present.has(d.variant) or bool(d.get("body_wide", false))):
			continue
		# A layer of the rivers' banks: only where there is a river.
		var bank_min := float(d.get("bank_min", 0.0))
		var bank_max := float(d.get("bank_max", 0.0))
		var bank_coarse := float(d.get("bank_coarse", 0.0))
		if bank_max != 0.0 and river == null:
			continue
		if int(d.get("site", 0)) in [NovaSites.SCREE, NovaSites.TOWER] and sites.is_empty():
			continue
		var cells := chunk_cells(nside, ipix, d.nside)
		if cells.is_empty():
			continue
		var r: int = cells.r
		var x0: int = cells.x0
		var y0: int = cells.y0
		var blocks := layer_blocks(d, nside, ipix)
		var slot := float(d.get("slot", 0))
		var spans: PackedFloat32Array = d.get("spans", d.get("reaches", PackedFloat32Array()))
		var carpet := bool(d.get("carpet", false)) and ground_radius > 0.0
		var sheets: PackedFloat32Array = d.get("sheets", PackedFloat32Array())
		var solid_from: PackedFloat32Array = d.get("solid_scales", PackedFloat32Array())
		var model_count := (d.get("meshes", []) as Array).size()
		if solid_from.size() != model_count:
			solid_from.resize(model_count)
			solid_from.fill(INF)
		if not cancel.is_empty() and cancel[0]:
			return {}
		# The cells that hold an object at all (the layer's density, then its clumps: the open ground between
		# two clumps is empty), in C# when it is there — the hash of every cell was most of the laying.
		# NovaLay lays most layers whole in C#, and leaves here the cells it cannot answer for.
		var cell_rows := PackedFloat64Array()
		if fast != null:
			var left: Variant = fast.layer(d, layer, cells, blocks, mask, solid_only, out)
			if left == null:
				continue
			cell_rows = left
		else:
			cell_rows = _survivors(d.seed, d.density, face, x0, y0, r, 1 if carpet else int(d.clump_cells), float(d.clump_share),
					blocks, mask, int(d.get("clump_seed", -1)))
		var last_cy := -1
		for at in range(0, cell_rows.size(), CELL_ROW):
			var cx := int(cell_rows[at])
			var cy := int(cell_rows[at + 1])
			if cy != last_cy:
				last_cy = cy
				if not cancel.is_empty() and cancel[0]:
					return {}
			var fx := cell_rows[at + 2]
			var fy := cell_rows[at + 3]
			# A regularly spaced layer pulls each object towards the middle of its cell.
			var regular := float(d.get("regular", 0.0))
			if regular > 0.0:
				var mx := float(x0 + cx) + 0.5
				var my := float(y0 + cy) + 0.5
				fx = mx + (fx - mx) * (1.0 - regular)
				fy = my + (fy - my) * (1.0 - regular)
			var u_mesh := cell_rows[at + 4]
			var u_scale := cell_rows[at + 6]
			var u_edge := cell_rows[at + 7]
			var u_keep := cell_rows[at + 10]
			# In a solid-only laying, the model and its scale: most cells end here, before the clearance
			# and the zones are asked.
			if solid_only and lerpf(d.scale_min, d.scale_max, u_scale) \
					< solid_from[mini(int(u_mesh * d.meshes.size()), d.meshes.size() - 1)]:
				continue
			# Grid coordinates of the object inside this chunk.
			var gx: float = (fx / float(r) - float(fxy.ix)) * res
			var gy: float = (fy / float(r) - float(fxy.iy)) * res
			var xi := clampi(int(gx), 0, res - 1)
			var yi := clampi(int(gy), 0, res - 1)
			var tx := gx - xi
			var ty := gy - yi
			var i00 := yi * (res + 1) + xi
			var i10 := i00 + 1
			var i01 := i00 + res + 1
			var i11 := i01 + 1
			# Where: the cell's direction, a pure function of the cell (never the grid, whose vertices
			# the crack rims slide sideways). How high: the ground the chunk shows, its radial
			# distance interpolated on the grid. Both in doubles; only the small local result is float32.
			var up := HEALPix._face_xy_to_vec(face, fx, fy, d.nside)
			var mi := mini(int(u_mesh * d.meshes.size()), d.meshes.size() - 1)
			var sc: float = lerpf(d.scale_min, d.scale_max, u_scale)
			# A layer kept to a landform's zone lies nowhere on a chunk no landform reaches (the zone of the point is
			# told below, at the object's ground); one kept OFF the landforms ("Hors des canyons") lies there.
			if int(d.get("site", 0)) != 0 and sites.is_empty() and not NovaSites.is_exclusion(int(d.get("site", 0))):
				continue
			# Too steep: the grid's slope there, first — a few vector operations, where the clearance and the
			# zone below are the dear part of an object (the same objects come out in any order of the tests).
			var ex := grid[i10] - grid[i00] + grid[i11] - grid[i01]
			var ey := grid[i01] - grid[i00] + grid[i11] - grid[i10]
			# A cell cut finer: the slope and the height of the triangle under the object.
			var finer := ground.fine_at(xi, yi, tx, ty)
			if not finer.is_empty():
				ex += up * (2.0 * finer[1] - ex.dot(up))
				ey += up * (2.0 * finer[2] - ey.dot(up))
			var n := ex.cross(ey).normalized()
			if n.dot(up) < 0.0:
				n = -n
			# In a plateau's canal the ground is its flat floor, right up to the wall, though the grid's cell there spans it.
			var on_floor := NovaSites.id_of(int(d.get("site", 0))).begins_with("crack")
			if on_floor:
				n = up
			if n.dot(up) < d.cos_slope:
				continue
			# Kept to a belt along the sea (metres from the waterline, not from the grid: the same at every level of detail
			# and on the server), its two edges loosened object by object.
			var belt_min := float(d.get("shore_min", 0.0))
			var belt_max := float(d.get("shore_max", 0.0))
			if belt_min > 0.0 or belt_max > 0.0:
				var inland: float = shore_x.call(up) if shore_x.is_valid() else INF
				if inland < belt_min * (0.8 + 0.4 * u_edge) or (belt_max > 0.0 and inland > belt_max * (0.7 + 0.6 * u_edge)):
					continue
			# Off a shore cliff's wall, sea side and fine edge (ShoreCliffNative.KeepOut).
			if shore != null and bool(shore.KeepOut(up, float(d.reaches[mi]) * sc)):
				continue
			if bank_max != 0.0:
				# Kept to a belt along the rivers (m from the water's edge, under 0 in the bed), its edges loosened object by
				# object, and to the banks of cobbles or of silt.
				var bank: Vector2 = river.Bank(up)
				if bank.x < bank_min * (0.8 + 0.4 * u_edge) or bank.x > bank_max * (0.5 + 0.7 * u_edge) \
						or bank.y < bank_coarse or (bank_coarse < 0.0 and bank.y > -bank_coarse) or (bank.y > 1.5 and absf(bank.y - bank_coarse) > 0.5):
					continue
			# Nothing else stands in a river: a plant by its foot, a rock by its whole width (RiverNetNative.Wet).
			elif river != null and bool(river.Wet(up, minf(float(d.reaches[mi]) * sc, 6.0) + 0.6 + 2.0 * u_edge)):
				continue
			# A wide object: the ground under its whole footprint decides (asked last: a dozen samples).
			var wide := not on_floor and ground_at.is_valid() and float(d.reaches[mi]) * sc >= FOOTPRINT_MIN_REACH_M
			# Nothing on a road, under a building or in a village, and fewer and fewer objects toward them.
			if clearance != null and u_keep >= clearance.share_for(up, spans[mi] * sc, u_keep):
				continue
			var sheet := sheets[mi] if mi < sheets.size() and ground_radius > 0.0 else 0.0
			var cover := SHEET_WHOLE
			if carpet:
				cover = clump_cover(d, face, fx, fy, up, cell_rows[at + 5] * TAU, sheet * sc / ground_radius)
				if cover == 0:
					continue
			if bool(d.get("body_wide", false)):
				pass  # A landform's layer of the body's own file: on every ground the landform crosses.
			elif variant_at.is_valid() and sheet > 0.0:
				# A piece of the far carpet: laid as soon as a part of it lies in its variant, and cut along the frontier.
				if present.size() > 1:
					cover &= sheet_cover(variant_at, int(d.variant), up, cell_rows[at + 5] * TAU, sheet * sc / ground_radius)
					if cover == 0:
						continue
			elif variant_at.is_valid():
				# The zone at a point drawn within the layer's spill of the object: the same answer at
				# every LOD, and the share of objects kept is the share of their variant around them —
				# the layer thins out across the frontier as the ground's textures do, instead of
				# stopping on the line.
				if int(variant_at.call(_spilled(up, cell_rows[at + 8], cell_rows[at + 9], d.spill))) != d.variant:
					continue
			else:
				# Soft variant edge: the share of the cell's corners in this variant.
				var w := (1.0 - tx) * (1.0 - ty) * float(vid[i00] == d.variant) \
						+ tx * (1.0 - ty) * float(vid[i10] == d.variant) \
						+ (1.0 - tx) * ty * float(vid[i01] == d.variant) \
						+ tx * ty * float(vid[i11] == d.variant)
				if w <= 0.0 or u_edge >= w:
					continue
			# On the triangle the mesh draws there (a cell is two flat triangles split along its
			# i10 - i01 diagonal), not a smooth blend of the four corners: over a rolling ground the two
			# differ by the cell's twist — 0.6 m on a 25 m cell of the red corundum's relief, more on
			# the coarser levels — and the rocks stood in the air or in the ground.
			var bank_face := float(d.get("bank_face", 0.0))
			var on_marsh := bank_coarse > 1.0
			var stand := PackedFloat64Array()  # on a marsh's own ground, or on its shore facing the water (RiverNetNative.Stand)
			if on_marsh:
				stand = river.Stand(up, bank_face)
				if stand.is_empty():
					continue
				up = Vector3(stand[0], stand[1], stand[2])
			var r00 := _radial(center, grid[i00])
			var r10 := _radial(center, grid[i10])
			var r01 := _radial(center, grid[i01])
			var r11 := _radial(center, grid[i11])
			var rad: float = r00 + tx * (r10 - r00) + ty * (r01 - r00) if tx + ty <= 1.0 \
					else r11 + (1.0 - tx) * (r01 - r11) + (1.0 - ty) * (r10 - r11)
			# On the grid's two triangles the rocks stood up to 3 m in the air at the foot of a road cutting's wall.
			if not finer.is_empty():
				rad = finer[0]
			if on_floor:
				rad = finer[3] if not finer.is_empty() else canal_floor_radial(center, up,
						PackedVector3Array([grid[i00], grid[i10], grid[i01], grid[i11]]), tx + ty <= 1.0, canal_depth_m)
			var site := int(d.get("site", 0))
			var uphill := Vector3.ZERO  # on a massif's rock: the way up its slope (the piece's +X turns to it)
			var on_rock := false  # on a massif's rock: a block of its own (MASSIF_AT_META)
			var along := Vector3.ZERO  # a limestone tower's long side
			var wall_cos := float(d.get("wall_cos", 0.0))
			if site != 0:
				# Fallen rock: asked first, most points have none; fewer and fewer blocks towards its edges.
				if site == NovaSites.SCREE and NovaSites.scree_at(sites, up, rad - sites_radius) <= u_edge:
					continue
				if site == NovaSites.TOWER and NovaSites.towers_at(sites, up) <= u_edge:
					continue
				var here := NovaSites.site_at(sites, up, rad - sites_radius)
				if not NovaSites.keeps(site, here):
					continue
				# On a massif's slopes and crests the rock is its fine mesh, high over this ground: the object goes onto it.
				var lift := NovaSites.lift_at(sites, up, here)
				if wall_cos > 0.0:
					# A piece of cliff: on the plane of the wall under all of it, none where the wall is too gentle, or so
					# broken that a side of the piece would stand off the rock.
					var wall := NovaSites.wall_at(sites, up, float(d.reaches[mi]) * sc, lift) if lift.x > WALL_MIN_M else []
					if wall.is_empty():
						continue
					n = wall[1]
					if n.dot(up) > wall_cos or n.dot(up) < d.cos_slope \
							or float(wall[2]) > WALL_GAP_SHARE * float(d.reaches[mi]) * sc:
						continue
					rad += float(wall[0])
					wide = false
					on_rock = true
					uphill = (up * n.dot(up) - n).normalized()
				elif lift.x > 0.0 and on_floor:
					# On the heap at the foot of a canal's wall (CanalTalus); none by a road, whose ground has no heap.
					n = Vector3(lift.y, lift.z, lift.w)
					if n.dot(up) < d.cos_slope or not finer.is_empty() or (cut != null and cut.near(up, float(d.reaches[mi]) * sc)):
						continue
					rad += lift.x
				elif lift.x > 0.0:
					# Only a layer kept to the massif climbs onto it: a biome's own rocks ("!canyon" keeps the massif
					# too) would stand on its slopes in the plain's colour, and under its rock they are never seen.
					if not bool(d.get("on_massif", false)):
						continue
					var ln := Vector3(lift.y, lift.z, lift.w)
					if ln.dot(up) < d.cos_slope and sheet <= 0.0:
						continue
					rad += lift.x
					n = ln
					wide = false
					var mesh_on: Mesh = d.meshes[mi]
					if mesh_on.has_meta(Foliage.PLANT_META):
						# A plant: as on the plain, its foot where it stands. A piece of the far carpet lies on the slope, cut where
						# the rock falls from under it; so does a grove, whole or not at all.
						if sheet > 0.0:
							var lies := sheet_on_rock(sites, up, ground_radius, cell_rows[at + 5] * TAU, sheet * sc)
							cover &= int(lies[2])
							n = lies[1]
							if cover == 0 or n.dot(up) < d.cos_slope:
								continue
							rad += float(lies[0]) - lift.x - (SHEET_SINK_M if int(lies[2]) == SHEET_WHOLE else SHEET_CUT_SINK_M)
						elif float(d.view_m) >= AFAR_VIEW_M:
							var half := 0.5 * maxf(mesh_on.get_aabb().size.x, mesh_on.get_aabb().size.z) * sc
							if half > GROVE_REACH_M:
								var under := NovaSites.wall_at(sites, up, half, lift)
								if not under.is_empty():
									if float(under[2]) > GROVE_GAP_SHARE * half:
										continue
									rad += float(under[0]) - lift.x
									n = under[1]
							elif stands_out(sites, up, ground_radius, lift.x):
								continue
					elif site == NovaSites.TOWER:  # upright, along the slope, its foot under the lowest ground round it
						var foot := KarstTower.foot(sites, up, ground_radius, ln, mesh_on.get_aabb(), sc, cell_rows[at + 5])
						if foot.is_empty():
							continue
						rad -= float(foot[0])
						along = foot[1]
					else:
						# Its pieces reach into the slope; a block that fell there lies any way round.
						if site != NovaSites.SCREE:
							uphill = -(ln - up * ln.dot(up))
							if uphill.length_squared() > 1e-10:
								uphill = uphill.normalized()
						on_rock = true
			var reach := float(d.reaches[mi]) * sc
			if not wide and not on_rock and not on_floor and cut != null and reach >= CUT_FOOTPRINT_MIN_REACH_M:
				wide = cut.near(up, reach)
			if on_marsh:
				rad = stand[3]
				n = up
				wide = false
			if wide:
				var sunk := float(d.sink) * float(d.heights[mi]) * sc
				var fit := footprint_fit(ground_at, up, ground_radius, reach)
				if fit.is_empty() or (fit.normal as Vector3).dot(up) < d.cos_slope or float(fit.gap) > sunk \
						+ FOOTPRINT_GAP_SHARE * reach + minf(FOOTPRINT_GAP_M, CUT_FOOTPRINT_GAP_SHARE * reach):
					continue
				n = fit.normal
				# On a hump the middle stands over the footprint's mean ground: the object goes down with it
				# (never up: in a hollow its middle is what hides the gap).
				rad += minf(float(fit.drop), 0.0)
			# No plant with its foot in the sea, told by the exported heights: the same at every level of detail and on the server.
			if rad < sea_radius + SEA_ASK_M and belt_max <= 0.0 and (d.meshes[mi] as Mesh).has_meta(Foliage.PLANT_META):
				var drowned: bool = shore_x.call(up) < PLANT_INLAND_M if shore_x.is_valid() else rad < sea_radius + PLANT_OVER_SEA_M
				if drowned:
					continue
			var p := Vector3(float(up.x) * rad - float(center.x), float(up.y) * rad - float(center.y),
					float(up.z) * rad - float(center.z))
			# A piece on a massif's slope reaches into the mountain: a share of its length up the slope, so its high end
			# grows out of the rock instead of standing on it (Hugo, 13/12).
			if uphill != Vector3.ZERO and wall_cos <= 0.0:
				p += uphill * (MASSIF_INTO_SLOPE * float(d.reaches[mi]) * sc)
			var axis := up.slerp(n, d.align).normalized()
			var mesh: Mesh = d.meshes[mi]
			var wind_align := float(d.get("wind_align", 0.0))
			var basis: Basis
			if bank_face > 0.0:
				basis = _basis_to_wind(axis, Vector3(stand[4], stand[5], stand[6]), (cell_rows[at + 5] - 0.5) * BANK_YAW_SPREAD) \
						.scaled(Vector3.ONE * sc)
			elif uphill != Vector3.ZERO:
				# Its high end (+X, as Dying Mountain exports its pieces) up the mountain, within a few degrees.
				var spread := MASSIF_YAW_SPREAD if wall_cos <= 0.0 else WALL_YAW_SPREAD
				basis = _basis_to_wind(axis, uphill, (cell_rows[at + 5] - 0.5) * spread).scaled(Vector3.ONE * sc)
			elif along != Vector3.ZERO:
				basis = _basis_to_wind(axis, along, 0.0).scaled(Vector3.ONE * sc)
			elif wind_align > 0.0:
				basis = _basis_to_wind(axis, NovaWind.prevailing(up),
						(cell_rows[at + 5] - 0.5) * TAU * (1.0 - wind_align)).scaled(Vector3.ONE * sc)
			else:
				basis = _basis_on(axis, cell_rows[at + 5] * TAU).scaled(Vector3.ONE * sc)
			var origin: Vector3 = p - axis * (float(d.sink) * float(d.heights[mi]) * sc)
			@warning_ignore("integer_division")
			var key := [mesh, cx * blocks / r + (cy * blocks / r) * blocks, float(d.view_limit), layer]
			if on_rock:
				key.append(true)
			var riders: Array = d.get("riders", [])
			if mi < riders.size() and not (riders[mi] as Array).is_empty():
				KarstTower.lay(riders[mi], Transform3D(basis, origin), up, key, slot, int(d.get("tier", -1)), solid_only, out)
			if d.has("tier"):  # the plants of a piece another layer draws
				continue
			var rows: PackedFloat32Array = out.get(key, PackedFloat32Array())
			rows.append_array([basis.x.x, basis.y.x, basis.z.x, origin.x,
					basis.x.y, basis.y.y, basis.z.y, origin.y,
					basis.x.z, basis.y.z, basis.z.z, origin.z,
					SHEET_MARK + cover if sheet > 0.0 else origin.x, origin.y, origin.z, slot if sc >= solid_from[mi] else -slot])
			out[key] = rows
	return out


## The ground under the footprint of a wide object standing at unit [param up]: [param ground_at] (direction →
## height, m) asked at its middle and on FOOTPRINT_RINGS of its [param reach] (m), on a body of [param radius].
## {normal: the unit normal of the plane fitted to the samples (least squares), gap: how far the ground lies under
## that plane at the worst sample (m, >= 0), drop: the plane's height at the middle minus the ground's there (m)}.
## Empty when a sample has no answer. A pure function of the direction and the reach.
static func footprint_fit(ground_at: Callable, up: Vector3, radius: float, reach: float) -> Dictionary:
	if radius <= 0.0 or reach <= 0.0:
		return {}
	var ref := Vector3.UP if absf(up.y) < 0.9 else Vector3.RIGHT
	var east := ref.cross(up).normalized()
	var north := up.cross(east).normalized()
	var h0 := float(ground_at.call(up))
	if is_nan(h0):
		return {}
	var xs := PackedFloat64Array([0.0])
	var ys := PackedFloat64Array([0.0])
	var hs := PackedFloat64Array([h0])
	for ring in FOOTPRINT_RINGS.size():
		var rho := float(FOOTPRINT_RINGS[ring]) * reach
		var count := int(FOOTPRINT_RING_SAMPLES[ring])
		for k in count:
			var turn := TAU * (float(k) + 0.5 * float(ring)) / float(count)
			var x := rho * PortableMath.cosine(turn)
			var y := rho * PortableMath.sine(turn)
			var h := float(ground_at.call((up + (east * x + north * y) / radius).normalized()))
			if is_nan(h):
				return {}
			xs.append(x)
			ys.append(y)
			hs.append(h)
	# The samples are symmetric about the middle: the plane's two slopes and its height separate.
	var sxx := 0.0
	var syy := 0.0
	var shx := 0.0
	var shy := 0.0
	var mean := 0.0
	for i in hs.size():
		sxx += xs[i] * xs[i]
		syy += ys[i] * ys[i]
		shx += hs[i] * xs[i]
		shy += hs[i] * ys[i]
		mean += hs[i]
	mean /= float(hs.size())
	var ax := shx / sxx
	var ay := shy / syy
	var gap := 0.0
	for i in hs.size():
		gap = maxf(gap, mean + ax * xs[i] + ay * ys[i] - hs[i])
	return {"normal": (up - east * ax - north * ay).normalized(), "gap": gap, "drop": mean - h0}


## The transform of the object at float [param at] of [param rows] (lay_chunk's), in the chunk's frame.
static func row_transform(rows: PackedFloat32Array, at: int) -> Transform3D:
	return Transform3D(Basis(Vector3(rows[at], rows[at + 4], rows[at + 8]), Vector3(rows[at + 1], rows[at + 5], rows[at + 9]),
			Vector3(rows[at + 2], rows[at + 6], rows[at + 10])), Vector3(rows[at + 3], rows[at + 7], rows[at + 11]))


## [param laid] (lay_chunk's, of layers [param descs]) with the objects that stand in a canal of [param data]'s plateau in blocks
## of their own (IN_CANAL): a block has one tint (_tint_block), and the big ledges' reach over the canal and the plateau.
## A layer seen from close only is left as it is, its blocks are small. [param center]: the chunk's, planet frame;
## [param zones]: its zone_context.
static func split_canals(laid: Dictionary, descs: Array, zones: Dictionary, data: PlanetData, center: Vector3) -> Dictionary:
	if not NovaSites.has_canal(zones.get("sites", [])):
		return laid
	var out := {}
	for key: Array in laid:
		var mesh: Mesh = key[0]
		var rows: PackedFloat32Array = laid[key]
		if key.size() > 4 or float(descs[key[3]].view_m) < SHORT_VIEW_M or mesh.has_meta(CANAL_TINT_META) \
				or not mesh.has_meta(BASE_TINT_META):
			out[key] = rows
			continue
		var within := PackedFloat32Array()
		var beside := PackedFloat32Array()
		for at in range(0, rows.size(), ROW):
			if data.in_canal((center + Vector3(rows[at + 3], rows[at + 7], rows[at + 11])).normalized()):
				within.append_array(rows.slice(at, at + ROW))
			else:
				beside.append_array(rows.slice(at, at + ROW))
		if not beside.is_empty():
			out[key] = beside
		if not within.is_empty():
			out[key + [IN_CANAL]] = within
	return out


## What a colliding object of [param mesh] collides with: [[shape, its transform in the model's frame], …].
## The shapes its scene carries when it has some — CollisionShape3D nodes, from the import's Physics (Advanced
## Import Settings: the mesh node, Physics > Generate) or from Blender objects named "-colonly" / "-convcolonly"
## — else one convex hull of the model, simplified (Mesh.create_convex_shape, at most 32 points). The box of
## the model's bounds it replaces was mostly air: a terrace fills a fifth of its box above the ground, a slab
## an eighth, and a truck ran into the empty corners (2026-11-28). Made once per model file (a hull is a
## convex decomposition, 20 to 150 ms) and shared by every rock of it; thread-safe. The bounds' box when the
## model has no geometry to hull.
static func solid_shapes(mesh: Mesh) -> Array:
	var path := str(mesh.get_meta("nova_path", ""))
	var id: Variant = path if path != "" else mesh.get_instance_id()
	_shapes_mutex.lock()
	var known: Variant = _shapes_made.get(id)
	_shapes_mutex.unlock()
	if known != null:
		return known
	var made := scene_shapes(path) if path != "" else []
	if made.is_empty():
		var hull := mesh.create_convex_shape(true, true) as ConvexPolygonShape3D
		if hull != null and hull.points.size() >= 4:
			made = [[hull, Transform3D.IDENTITY]]
		else:
			var box := BoxShape3D.new()
			box.size = mesh.get_aabb().size
			made = [[box, Transform3D(Basis.IDENTITY, mesh.get_aabb().get_center())]]
	_shapes_mutex.lock()
	if _shapes_made.has(id):
		made = _shapes_made[id]
	else:
		_shapes_made[id] = made
	_shapes_mutex.unlock()
	return made


## The collision shapes the scene at [param path] carries (CollisionShape3D nodes, enabled, with a shape), each
## with its transform from the scene's root — the frame its model is read in (load_mesh). [] for a mesh file
## or a scene without any.
static func scene_shapes(path: String) -> Array:
	if path == "" or not ResourceLoader.exists(path):
		return []
	var scene := load(path) as PackedScene
	if scene == null:
		return []
	var root := scene.instantiate()
	var out: Array = []
	for node in root.find_children("*", "CollisionShape3D", true, false):
		var cs := node as CollisionShape3D
		if cs.disabled or cs.shape == null:
			continue
		var xform := cs.transform
		var up := cs.get_parent() as Node3D
		while up != null and up != root:
			xform = up.transform * xform
			up = up.get_parent() as Node3D
		out.append([cs.shape, xform])
	root.free()
	return out


## The colliding objects of a lay_chunk result, in the chunk's frame: one entry a shape of each
## ([method solid_shapes]): [[transform (the object's, scaled like it, times the shape's), shape, slot of its
## layer, model, the wind it stands up to], …].
static func solid_parts(laid: Dictionary) -> Array:
	var out: Array = []
	for key: Array in laid:
		var mesh: Mesh = key[0]
		var rows: PackedFloat32Array = laid[key]
		var shapes: Array = []
		for at in range(0, rows.size(), ROW):
			if rows[at + 15] <= 0.0:
				continue
			if shapes.is_empty():
				shapes = solid_shapes(mesh)
			var xform := row_transform(rows, at)
			for part: Array in shapes:
				out.append([xform * (part[1] as Transform3D), part[0], int(rows[at + 15]), mesh, holds(mesh, xform.basis)])
	return out


## The sustained wind (m/s) the object of [param mesh] laid with [param axes] stands up to: a tree's own (Cyclone.hold), a rock any.
static func holds(mesh: Mesh, axes: Basis) -> float:
	return Cyclone.hold(axes) if mesh.has_meta(Foliage.PLANT_META) else INF


## The direction a cell's object at [param up] asks its variant at: a point of the disc of
## [param spill] (an angle) around it, drawn evenly from the cell's hash.
static func _spilled(up: Vector3, u_spill_turn: float, u_spill_far: float, spill: float) -> Vector3:
	if spill <= 0.0:
		return up
	var t1 := up.cross(Vector3.UP if absf(up.y) < 0.9 else Vector3.RIGHT).normalized()
	var turn := u_spill_turn * TAU
	return (up + (t1 * PortableMath.cosine(turn) + up.cross(t1) * PortableMath.sine(turn)) * (spill * sqrt(u_spill_far))).normalized()


## How far from the body's centre a canal's floor is under unit [param up], in a cell of the grid with these [param corners] (from
## [param center]: +0, +x, +y, +x+y), [param near]: on the first of its two triangles. On the triangle the floor has there: of its
## three corners down there in a cell a wall cuts through, level with those where there are fewer.
static func canal_floor_radial(center: Vector3, up: Vector3, corners: PackedVector3Array, near: bool, depth_m: float) -> float:
	var far := PackedFloat64Array([_radial(center, corners[0]), _radial(center, corners[1]), _radial(center, corners[2]),
			_radial(center, corners[3])])
	var rim := minf(minf(far[0], far[1]), minf(far[2], far[3])) + 0.5 * depth_m
	var down: Array[int] = []
	for k in 4:
		if far[k] <= rim:
			down.append(k)
	if down.size() == 4:
		down.remove_at(3 if near else 0)
	var low := INF
	var high := 0.0
	for k in down:
		low = minf(low, far[k])
		high = maxf(high, far[k])
	if down.size() < 3:
		return low
	var a := corners[down[0]]
	var n := (corners[down[1]] - a).cross(corners[down[2]] - a)
	var rise := n.dot(up)
	if absf(rise) < 1e-3 * n.length() or n == Vector3.ZERO:
		return low
	var first := far[down[0]]
	var off := Vector3(up.x * first - center.x, up.y * first - center.y, up.z * first - center.z) - a
	# The rims slid sideways: the point can be a little out of its triangle, whose plane is not followed past its corners.
	return clampf(first - off.dot(n) / rise, low, high)


## Which of nine points of a piece of the far carpet (its corners, the middles of its sides, its own middle) lie in
## [param variant]: a bit each, row by row along its own axes, x then z (foliage.gdshader cuts it between them). It stands
## at unit [param up], turned by [param yaw]; [param half]: half its side, as an angle from the planet's centre.
static func sheet_cover(variant_at: Callable, variant: int, up: Vector3, yaw: float, half: float) -> int:
	var frame := _basis_on(up, yaw)
	var inside := func(i: int) -> int:
		@warning_ignore("integer_division")
		var dir := (up + (frame.x * (i % 3 - 1) + frame.z * (i / 3 - 1)) * half).normalized()
		return int(int(variant_at.call(dir)) == variant) << i
	var out := 0
	for i: int in [0, 2, 4, 6, 8]:
		out |= int(inside.call(i))
	if out == 0 or out == SHEET_CROSS:
		return SHEET_WHOLE if out != 0 else 0
	for i: int in [1, 3, 5, 7]:
		out |= int(inside.call(i))
	return out


## Is unit [param up], where a massif's rock stands [param height] (m) over the plain, on a top or a crest of it (AFAR_FALL_M)?
static func stands_out(sites: Array, up: Vector3, radius: float, height: float) -> bool:
	var frame := _basis_on(up, 0.0)
	var ring := 0.0
	for i in 6:
		var to := (frame.x * PortableMath.cosine(i * TAU / 6.0) + frame.z * PortableMath.sine(i * TAU / 6.0)) * (AFAR_GROUND_M / radius)
		ring += NovaSites.rock_at(sites, (up + to).normalized(), AFAR_GROUND_M / 8.0) / 6.0
	return ring < height - AFAR_FALL_M


## How a piece of the far carpet lies on a massif's rock: [its middle's height over the plain (m), its normal, which of its nine
## points have the rock close under them (sheet_cover's bits)]. It stands at unit [param up], turned by [param yaw]; [param half]:
## half its side (m). The plane follows the slope, at the height that leaves the fewest points in the air or under the rock.
static func sheet_on_rock(sites: Array, up: Vector3, radius: float, yaw: float, half: float) -> Array:
	var pitch := half / 8.0
	var frame := _basis_on(up, yaw)
	var far := 0.6 * half
	var fall := Vector3.ZERO
	for way: Vector3 in [frame.x, frame.z]:
		var to := way * (far / radius)
		fall += way * ((NovaSites.rock_at(sites, (up + to).normalized(), pitch)
				- NovaSites.rock_at(sites, (up - to).normalized(), pitch)) / (2.0 * far))
	var normal := (up - fall).normalized()
	frame = _basis_on(normal, yaw)
	var over := PackedFloat64Array()  # each point: the rock over the plane laid at the plain's height
	for i in 9:
		@warning_ignore("integer_division")
		var to := (frame.x * (i % 3 - 1) + frame.z * (i / 3 - 1)) * half
		over.append(NovaSites.rock_at(sites, (up + to / radius).normalized(), pitch) - to.dot(up))
	var gap := SHEET_GAP_SHARE * half
	var most := 0
	var height := over[4]
	for j: int in [4, 0, 1, 2, 3, 5, 6, 7, 8]:
		var near := 0
		for h in over:
			near += int(absf(over[j] - h) <= gap)
		if near > most:
			most = near
			height = over[j]
	var cover := 0
	for i in 9:
		cover |= int(height - over[i] <= gap) << i
	return [height, normal, cover]


## Distance from the planet centre of a chunk-local vertex, in doubles (a float32 sum would be 0.5 m off).
static func _radial(center: Vector3, v: Vector3) -> float:
	var x := float(center.x) + float(v.x)
	var y := float(center.y) + float(v.y)
	var z := float(center.z) + float(v.z)
	return sqrt(x * x + y * y + z * z)


## An orthonormal basis whose Y is [param up], turned by [param yaw] around it.
static func _basis_on(up: Vector3, yaw: float) -> Basis:
	var ref := Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x := ref.cross(up).normalized()
	var z := x.cross(up).normalized()
	return Basis(x, up, z) * Basis(Vector3.UP, yaw)


## The basis standing on [param up] whose +X points where [param wind] blows (its part along the ground), turned
## [param off] radians away from it about [param up].
static func _basis_to_wind(up: Vector3, wind: Vector3, off: float) -> Basis:
	var x := wind - up * wind.dot(up)
	if x.length_squared() < 1e-8:
		return _basis_on(up, off)
	x = x.normalized()
	return Basis(x, up, x.cross(up).normalized()) * Basis(Vector3.UP, off)


## The MultiMesh node of one entry of lay_chunk's result (one model on one block of the chunk), to add under
## the chunk's MeshInstance3D. [param center]: the chunk's centre in the planet's frame, for the rocks' fade in.
## Drawn as far as Graphics > Terrain distance says (DrawRange, VIEW_OPTION): [param mult] is its multiplier
## now, for the fade in, which set_view_mult moves when the option does.
static func build_node(key: Array, rows: PackedFloat32Array, layers: int, center := Vector3.ZERO,
		mult := 1.0, shadow := true) -> MultiMeshInstance3D:
	if (key[0] as Mesh).has_meta(Foliage.PLANT_META) and not Engine.is_editor_hint() and FoliageField.usable():
		return FoliageBlock.make((key[0] as Mesh).get_meta(Foliage.PLANT_META), rows, view_of(key[0], key[2]), layers, mult)
	if (key[0] as Mesh).has_meta(Foliage.PLANT_META):
		Foliage.dressed(Foliage.plant((key[0] as Mesh).get_meta(Foliage.PLANT_META)), true)
	if ((key.size() > 4 and key[4] is bool) or (key[0] as Mesh).has_meta(KarstTower.TOWER_META)) and not Engine.is_editor_hint():
		var cells := heavy_cells(key[0], rows, center)
		if cells.size() > 1:
			var whole := MultiMeshInstance3D.new()  # draws nothing itself
			for cell in cells:
				whole.add_child(build_node(key, cell, layers, center, mult, shadow))
			return whole
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = key[0]
	mm.instance_count = rows.size() / ROW
	mm.buffer = rows
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.layers = layers
	# Drawn while it is worth it, measured from the block's middle.
	var view := view_of(key[0], key[2])
	if Engine.is_editor_hint():
		mmi.visibility_range_end = view + mm.get_aabb().size.length() * 0.5
	else:
		DrawRange.track(mmi, VIEW_OPTION, 0.0, view + mm.get_aabb().size.length() * 0.5)
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var parts := fade_parts(center)
	mmi.set_instance_shader_parameter("fade_cell", parts[0])
	mmi.set_instance_shader_parameter("fade_rest", parts[1])
	mmi.set_meta(&"nova_view", view)
	set_view_mult(mmi, mult)
	if not Engine.is_editor_hint():
		COLLISION_DEBUG.on_block(mmi, rows)
	# The great stones of the rivers: the water runs round them (RiverWater).
	if str((key[0] as Mesh).get_meta(&"nova_path", "")).get_file().begins_with("river_boulder"):
		mmi.add_to_group(&"river_stones")
		mmi.set_meta(&"river_stones", _river_stones((key[0] as Mesh).get_aabb(), rows, center))
	if (key[0] as Mesh).has_meta(BASE_TINT_META):
		mmi.ready.connect(_tint_block.bind(mmi, center), CONNECT_ONE_SHOT)
	if key.size() > 4 and key[4] is StringName:
		mmi.set_meta(IN_CANAL, true)
	elif key.size() > 4:
		mmi.set_meta(MASSIF_AT_META, center + Vector3(rows[3], rows[7], rows[11]))
		if not (key[0] as Mesh).has_meta(BASE_TINT_META):
			mmi.ready.connect(_wear_earth_rock.bind(mmi), CONNECT_ONE_SHOT)
	return mmi


## [param rows] of a block of [param mesh] cut in cells HEAVY_CELL_M wide on the ground of a chunk centred at [param center], if
## the block is heavy (HEAVY_TRIANGLES); else, or if it is no wider than one, [param rows] alone.
static func heavy_cells(mesh: Mesh, rows: PackedFloat32Array, center: Vector3) -> Array[PackedFloat32Array]:
	var out: Array[PackedFloat32Array] = [rows]
	if mesh.has_meta(KarstTower.TOWER_META):  # each tower a node: its own level of detail, its own culling
		out.clear()
		for at in range(0, rows.size(), ROW):
			out.append(rows.slice(at, at + ROW))
		return out
	var solid := mesh as ArrayMesh
	if solid == null or solid.get_surface_count() == 0 \
			or solid.surface_get_array_index_len(0) / 3.0 * rows.size() / ROW < HEAVY_TRIANGLES:
		return out
	var up := center.normalized() if not center.is_zero_approx() else Vector3.UP
	var east := up.cross(Vector3.UP if absf(up.y) < 0.9 else Vector3.RIGHT).normalized() / HEAVY_CELL_M
	var north := up.cross(east)
	var cells := {}
	for at in range(0, rows.size(), ROW):
		var p := Vector3(rows[at + 3], rows[at + 7], rows[at + 11])
		var cell := Vector2i(floori(p.dot(east)), floori(p.dot(north)))
		if not cells.has(cell):
			cells[cell] = PackedInt32Array()
		cells[cell].append(at)
	out.clear()
	for places: PackedInt32Array in cells.values():
		var some := PackedFloat32Array()
		for at in places:
			some.append_array(rows.slice(at, at + ROW))
		out.append(some)
	return out


## The stones of a block for the water's simulation (RiverFlow.stones): where they stand, their radius, their top.
static func _river_stones(aabb: AABB, rows: PackedFloat32Array, center: Vector3) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for at in range(0, rows.size(), ROW):
		var t := row_transform(rows, at)
		var pos := center + t.origin
		var top := (center + t * (aabb.get_center() + Vector3(0.0, aabb.size.y * 0.5, 0.0))).length()
		out.append_array([pos.x, pos.y, pos.z, (aabb.size.x + aabb.size.z) * 0.25 * t.basis.x.length(), top])
	return out


## The rocks of block [param mmi] (a chunk centred at [param center], planet frame) in the colour of the ground
## they stand on: the ground's vertex colour there through the ground shader's start (NovaBody.biome_tint, as
## nova_ground_at colours the ground), over the colour their material was made for (its variant's catalogue
## rock). Made for the catalogue rock alone, the rocks stood beige on a dark green-grey corundum (2026-11-25).
static func _tint_block(mmi: MultiMeshInstance3D, center: Vector3) -> void:
	var planet := Planet.of(mmi)
	if planet == null or planet.planet_data == null or planet.planet_data.nova == null or center.is_zero_approx():
		return
	var here := center.normalized()
	# In a canal the ground has its walls' colour, not the plateau's: asked where the block's stones lie.
	var spot := (center + mmi.multimesh.get_aabb().get_center()).normalized()
	var in_canal := mmi.multimesh.mesh.has_meta(CANAL_TINT_META) or mmi.has_meta(IN_CANAL) or planet.planet_data.in_canal(spot)
	var vertex := planet.planet_data.canal_rock_tint_at(spot) if in_canal else planet.planet_data.ground_vertex_tint_at(here)
	if vertex == Color(0, 0, 0, 0):  # nothing sampled there (GroundLook.NO_SAMPLE)
		return
	var base: Color = mmi.multimesh.mesh.get_meta(BASE_TINT_META)
	if mmi.multimesh.mesh.has_meta(CANYON_TINT_META):
		vertex = planet.planet_data.bare_rock_tone_at(here, vertex)
	var tone := planet.planet_data.nova.biome_tint(vertex)
	var ratio := ground_ratio(tone, base, 0.0 if in_canal else GROUND_RATIO_RANGE.x)
	if mmi.multimesh.mesh.has_meta(MASSIF_TINT_META):
		ratio = massif_ratio(ratio, center)
		# The massif's own rock on its untextured pieces (dm_massif): the plain's colour and a hue of the block's own.
		var hue := massif_ratio(Vector3.ONE, center)
		mmi.set_instance_shader_parameter("teinte_instance", Vector3(tone.r * hue.x, tone.g * hue.y, tone.b * hue.z))
		if mmi.has_meta(MASSIF_AT_META):
			_wear_massif_rock(mmi, planet.planet_data, center)
	mmi.set_instance_shader_parameter("ground_ratio", ratio)


## A massif block's tint: part of the ground's [param ratio] (MASSIF_GROUND_SHARE) and a hue of its own, from the
## block's centre [param center] (the same on every machine).
static func massif_ratio(ratio: Vector3, center: Vector3) -> Vector3:
	var h := hash(Vector3i(roundi(center.x / 97.0), roundi(center.y / 97.0), roundi(center.z / 97.0)))
	var spread := Vector3(float(h & 255), float((h >> 8) & 255), float((h >> 16) & 255)) / 255.0 * 2.0 - Vector3.ONE
	var warm := float((h >> 24) & 127) / 127.0 * 2.0 - 1.0
	return Vector3.ONE.lerp(ratio, MASSIF_GROUND_SHARE) * (Vector3.ONE + spread * (0.4 * MASSIF_HUE_SPREAD)
			+ Vector3(1.0, 0.2, -0.8) * (warm * MASSIF_HUE_SPREAD))


## The tint that takes a material made for ground colour [param base] to ground colour [param here], per
## channel, within GROUND_RATIO_RANGE (from [param least]: 0 for the rock itself, whose blue can be none).
static func ground_ratio(here: Color, base: Color, least := GROUND_RATIO_RANGE.x) -> Vector3:
	return Vector3(clampf(here.r / maxf(base.r, 1e-4), least, GROUND_RATIO_RANGE.y),
			clampf(here.g / maxf(base.g, 1e-4), least, GROUND_RATIO_RANGE.y),
			clampf(here.b / maxf(base.b, 1e-4), least, GROUND_RATIO_RANGE.y))


## How many blocks a side layer [param d] cuts chunk ([param nside], [param ipix]) into (lay_chunk's keys and
## masks): about half its view distance each, at least BLOCK_M (SHORT_BLOCK_M for a layer seen from close only), at
## most MAX_BLOCKS a side.
static func layer_blocks(d: Dictionary, nside: int, ipix: int) -> int:
	var cells := chunk_cells(nside, ipix, int(d.nside))
	if cells.is_empty():
		return 1
	var least := SHORT_BLOCK_M if float(d.view_m) < SHORT_VIEW_M else BLOCK_M
	return clampi(ceili(int(cells.r) * float(d.cell_side_m) / maxf(float(d.view_m) * 0.5, least)), 1, MAX_BLOCKS)


## The box (chunk frame) of each of the [param blocks] × [param blocks] blocks of a chunk: its
## [param grid]'s vertices ((res+1)², row-major) over the block's span, index bx + by × blocks. What a block
## of objects can be measured by before it is laid: the objects stand on that ground.
static func block_boxes(grid: PackedVector3Array, res: int, blocks: int) -> Array[AABB]:
	var out: Array[AABB] = []
	for by in blocks:
		for bx in blocks:
			@warning_ignore("integer_division")
			var x_from := bx * res / blocks
			@warning_ignore("integer_division")
			var y_from := by * res / blocks
			var x_to := ceili(float((bx + 1) * res) / blocks)
			var y_to := ceili(float((by + 1) * res) / blocks)
			var box := AABB(grid[y_from * (res + 1) + x_from], Vector3.ZERO)
			for yi in range(y_from, y_to + 1):
				for xi in range(x_from, x_to + 1):
					box = box.expand(grid[yi * (res + 1) + xi])
			out.append(box)
	return out


## The middle of the block of [param mask] (bits of [param boxes], block_boxes) nearest [param cam] (chunk frame).
static func nearest_block(boxes: Array[AABB], mask: int, cam: Vector3) -> Vector3:
	var best := Vector3.ZERO
	var best_d := INF
	for b in boxes.size():
		if (mask >> b) & 1 == 0:
			continue
		var box: AABB = boxes[b]
		var d := cam.distance_to(cam.clamp(box.position, box.end))
		if d < best_d:
			best_d = d
			best = box.get_center()
	return best


## The blocks among [param boxes] (block_boxes) with ground within [param reach] metres of [param cam] (chunk
## frame), as a mask (bit = index).
static func blocks_within(boxes: Array[AABB], cam: Vector3, reach: float) -> int:
	var mask := 0
	for b in boxes.size():
		var box: AABB = boxes[b]
		if cam.distance_to(cam.clamp(box.position, box.end)) <= reach:
			mask |= 1 << b
	return mask


## How much of itself a rock laid [param ms] ago in plain view shows.
static func grown_at(ms: float) -> float:
	return smoothstep(0.0, 1.0, clampf(ms / GROW_MS, 0.0, 1.0))


## The fade in of block node [param mmi] (build_node) for the view distance option's multiplier [param mult]:
## the rocks grow in over the same distance their node is drawn to.
static func set_view_mult(mmi: GeometryInstance3D, mult: float) -> void:
	if mmi.has_method(&"set_view_mult"):  # a block of plants (FoliageBlock)
		mmi.call(&"set_view_mult", mult)
		return
	for cell in mmi.get_children():  # a heavy block's cells (heavy_cells)
		if cell is GeometryInstance3D and cell.has_meta(&"nova_view"):
			set_view_mult(cell, mult)
	mmi.set_instance_shader_parameter("fade_end_m", float(mmi.get_meta(&"nova_view", 0.0)) * mult)


## [param at] (planet frame) as [whole cells of FADE_CELL_M, the rest]: see FADE_CELL_M.
static func fade_parts(at: Vector3) -> Array[Vector3]:
	var cell := (at / FADE_CELL_M).floor() * FADE_CELL_M
	return [cell, at - cell]

