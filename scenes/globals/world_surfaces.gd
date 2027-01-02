extends RefCounted
## Every other shader of the game, for the warm-up (Warmup) to compile ahead: those no scene it loads names, because a
## script makes their material when the thing comes into sight -- the sea, the rivers, the clouds, the plants, the rocks of a
## planet, a village's crowd, a wreck. Left out, each compiles the first time it is seen, and holds the picture then.
##
## A NEW SHADER GOES HERE, unless a scene of the warm-up already draws it (tools/ci/shader_warmup_check.gd says so, and
## fails the pull request otherwise). Where depends on what it is:
##   drawn on a mesh our code or a model makes   BY_FORMAT, with every vertex format it is drawn in
##   drawn on one of Godot's own meshes          BY_PRIMITIVE, with the mesh's class
##   a particles, sky or canvas_item shader      BY_USE
##   written in a script's text                  IN_CODE
##   a compute shader (.glsl)                    COMPUTE, or COMPUTE_IN_CODE for one in a script's text
##
## A pipeline belongs to a shader AND a vertex format AND a primitive (surface_formats.gd): with a format off, another pipeline is
## compiled, in the game. test_world_surfaces.gd compares them with the real meshes.
##
## Paths, not preloads: the warm-up loads them one at a time on a worker, and no picture comes with them.

const Formats := preload("res://scenes/globals/surface_formats.gd")

const V := Formats.V
const VU := Formats.VU
const VC := Formats.VC
const VUC := Formats.VUC
const PACKED := Formats.COMPRESSED
const UV2 := Mesh.ARRAY_FORMAT_TEX_UV2
const C0_FLOAT4 := Formats.SKIRT_CRACKS
const C1_FLOAT4 := Formats.ROCKS
const C0_BYTE4 := Mesh.ARRAY_FORMAT_CUSTOM0 | (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
const C1_BYTE4 := Mesh.ARRAY_FORMAT_CUSTOM1 | (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
const C2_BYTE4 := Mesh.ARRAY_FORMAT_CUSTOM2 | (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT)
const C3_BYTE4 := Mesh.ARRAY_FORMAT_CUSTOM3 | (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)
const C1_HALF4 := Mesh.ARRAY_FORMAT_CUSTOM1 | (Mesh.ARRAY_CUSTOM_RGBA_HALF << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
const C2_HALF4 := Mesh.ARRAY_FORMAT_CUSTOM2 | (Mesh.ARRAY_CUSTOM_RGBA_HALF << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT)

## A model as the importer packs it, or not (a model too wide for it, or put together again by a script).
const MODEL: Array = [VU, VU | PACKED]
## A chunk of a body that Nova does not dress (PlanetChunk): Formats.CHUNK without Nova's weights.
const PLAIN_CHUNK := VUC | UV2 | C2_HALF4
const PLAIN_CHUNKS: Array = [PLAIN_CHUNK | Formats.SKIRT, PLAIN_CHUNK | C0_FLOAT4, PLAIN_CHUNK | Formats.SKIRT | C1_FLOAT4]
const NOVA_CHUNKS: Array = [Formats.CHUNK | Formats.SKIRT, Formats.CHUNK | C0_FLOAT4,
		Formats.CHUNK | Formats.SKIRT | C1_FLOAT4, Formats.CHUNK | C0_FLOAT4 | C1_FLOAT4]
## A block that stands on the ground in its look, or hangs in a canyon (HungRock, PlateauBlocks, CanyonBlocks): no second UV.
const BLOCK := VUC | C0_FLOAT4 | C2_HALF4 | C3_BYTE4
const CUT_CHUNK := VUC | UV2 | Formats.SKIRT | C3_BYTE4
## A massif's tile: with its look, without it, and the strip that joins two of those.
const TILE: Array = [VC | C0_FLOAT4, VC, V]
## A chunk's level sea (PlanetChunk), with or without its LOD morph, and the fine patch of it round the eye (SeaNearPatch).
const SEA: Array = [VU | C1_FLOAT4 | C2_HALF4, VU | C1_FLOAT4, V | UV2]
## A river's water, its falls and their mist (RiverNetNative); the rock behind them.
const RIVER := VU | UV2 | C0_FLOAT4 | C1_FLOAT4
## A plant's model (FoliageLibrary).
const PLANT: Array = [VUC | UV2, VUC | UV2 | PACKED]
## A cave's wall and floor, its entrance's (CavePreviewBuilder), the rocks that decorate it.
const CAVE: Array = [VU, VUC, VC | PACKED]
## The metal a blow bent (CharpyMetalNative), and what it may be bent from: any vehicle's model.
const BENT := C0_BYTE4 | C1_HALF4
const VEHICLE: Array = [VU, VU | PACKED, VU | UV2, V | PACKED, VUC | PACKED, VU | BENT, VU | PACKED | BENT]
## The crowd's far bodies, and a near one's garments and skin (CrowdBody).
const CROWD := V | C0_BYTE4 | C1_BYTE4 | C2_BYTE4 | C3_BYTE4
const CROWD_WORN := VU | C0_BYTE4 | C1_BYTE4 | C2_BYTE4 | C3_BYTE4

const TERRAIN := "res://assets/_universe/environment/terrain/"
const LIBRARY := "res://assets/_universe/_shared/materials/"
const CAVES := "res://scenes/planet/cave/"
const CHARPY := "res://scenes/common/charpy/"
const CLOUDS := "res://scenes/planet/clouds/"
const CROWDS := "res://scenes/_universe/characters/crowd/"
const NOVA := "res://scenes/planet/nova/"
const RAYS := "res://scenes/planet/rays/"
const RIVERS := "res://scenes/planet/rivers/"
const SEAS := "res://scenes/planet/sea/"
const WATER := "res://scenes/planet/water/"
const TARSIS_3 := "res://assets/planets/tarsis_3/_shared/materials/"
const TARSIS_4 := "res://assets/planets/tarsis_4/environment/"

## Shader -> the vertex formats it is drawn in.
const BY_FORMAT: Dictionary = {
	# Nova's ground elsewhere than on a whole chunk (ArrivalSurfaces has those): a block that stands on it, a crystal's facets,
	# a chunk a cave's mouth is cut out of (cave_terrain_cut.gd).
	NOVA_GROUND: [BLOCK, VUC | C0_FLOAT4 | C3_BYTE4, CUT_CHUNK, CUT_CHUNK | C1_FLOAT4],
	# The ground of a body without Nova, and what a chunk wears from afar over what does not light itself (FarGround).
	TERRAIN + "terrain_biome.gdshader": PLAIN_CHUNKS,
	"res://scenes/planet/planet_surface.gdshader": PLAIN_CHUNKS,
	TERRAIN + "terrain_far_flat.gdshader": [VU, VUC],
	# A canyon's shadows, cast by plain twins of its chunks and of its blocks.
	"res://scenes/planet/canyon/canyon_shadow.gdshader": NOVA_CHUNKS + [BLOCK],
	# The waters and lavas laid over a biome by its chunks.
	TERRAIN + "ocean_surface.gdshader": [VU, VUC] + SEA,
	TERRAIN + "river_water.gdshader": [VUC],
	TERRAIN + "swamp_water.gdshader": [VU, VUC],
	TERRAIN + "lava_surface.gdshader": [V, VU],
	TERRAIN + "lava_flow.gdshader": [VU, VUC],
	TERRAIN + "viscous_lava.gdshader": [VU | UV2],
	TERRAIN + "viscous_lava_ground.gdshader": [VU | UV2],
	TERRAIN + "fumarole_vent.gdshader": [VUC & ~Mesh.ARRAY_FORMAT_INDEX],
	# The level sea.
	TERRAIN + "sea_surface.gdshader": SEA,
	TERRAIN + "sea_coverage.gdshader": SEA,
	TERRAIN + "sea_refraction.gdshader": SEA,
	TERRAIN + "sea_underside.gdshader": [V | UV2],
	# The rivers.
	RIVERS + "river_water.gdshader": [RIVER],
	RIVERS + "river_fall.gdshader": [RIVER],
	RIVERS + "river_mist.gdshader": [RIVER],
	RIVERS + "river_crag.gdshader": [VU | C0_FLOAT4],
	RIVERS + "river_shaft.gdshader": [Formats.RIBBON | UV2],
	RIVERS + "river_grotto.gdshader": CAVE,
	# The massifs and the shore's cliffs (DmFineField._build_tile: a tile has colours, and its look with them; _mesh).
	"res://scenes/planet/volcano/dm_massif.gdshader": TILE,
	"res://scenes/planet/volcano/dm_earth.gdshader": [VC | C0_FLOAT4 | C1_HALF4 | C2_HALF4, VC | C0_FLOAT4],
	"res://scenes/planet/volcano/shore_cliff.gdshader": TILE,
	"res://scenes/planet/volcano/shore_wall.gdshader": TILE,
	# What Nova strews: the crystals, each planet's rocks.
	NOVA + "corundum_crystal.gdshader": [V, V | PACKED],
	TARSIS_3 + "mat_corundum_rock_chameleon/corundum_rock_chameleon.gdshader": MODEL,
	TARSIS_3 + "mat_corundum_sand_iridescent/corundum_sand_iridescent.gdshader": MODEL,
	TARSIS_3 + "mat_crystal_field/crystal_field.gdshader": [VC, VC | PACKED],
	TARSIS_4 + "karst/karst_rock.gdshader": MODEL,
	TARSIS_4 + "kopjes/kopje_rock.gdshader": MODEL,
	TARSIS_4 + "scree/scree_rock.gdshader": [VC, VC | PACKED],
	# The plants and the grass.
	NOVA + "foliage/foliage.gdshader": PLANT,
	NOVA + "foliage/foliage_card.gdshader": [VU],
	NOVA + "foliage/foliage_shade.gdshader": [VU],
	NOVA + "grass/grass_blade.gdshader": [V | C0_FLOAT4],
	# A ship that comes down.
	NOVA + "crash_earth.gdshader": [VU],
	NOVA + "crash_trench.gdshader": [VUC, VU],
	NOVA + "nova_crash_hull.gdshader": [VU | BENT, VU | PACKED | BENT],
	# The caves.
	CAVES + "cave_corundum_rock.gdshader": CAVE,
	CAVES + "cave_crystal.gdshader": [VC & ~Mesh.ARRAY_FORMAT_INDEX],
	CAVES + "cave_crystal_opaque.gdshader": [VC & ~Mesh.ARRAY_FORMAT_INDEX],
	CAVES + "cave_ground_cover.gdshader": [VUC],
	# A village's crowd.
	CROWDS + "crowd_body.gdshader": [CROWD],
	CROWDS + "crowd_cloth.gdshader": [CROWD_WORN],
	CROWDS + "crowd_skin.gdshader": [CROWD_WORN],
	CROWDS + "crowd_wig.gdshader": [VC],
	# The wear of a vehicle: a second pass or an overlay on its own model.
	CHARPY + "charpy_scrape.gdshader": VEHICLE,
	CHARPY + "charpy_cracks.gdshader": VEHICLE,
	CHARPY + "charpy_sand.gdshader": VEHICLE,
	# Materials of the library, on whatever model wears them.
	LIBRARY + "mat_metal_ares_decals/animated_panel_trim.gdshader": MODEL,
	LIBRARY + "mat_stone_marble_white/stone_marble.gdshader": MODEL,
	"res://scenes/level_design/materials/ld_grid.gdshader": [VU, V],
	# The star chart's lines and strips (StarMapTileLines, StarMapWeather).
	"res://scenes/ui/star_map/star_map_canyons.gdshader": [POINTS_COLOURED],
	"res://scenes/ui/star_map/star_map_weather.gdshader": [Mesh.ARRAY_FORMAT_VERTEX],
}
const POINTS_COLOURED := Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_COLOR
## Those drawn in lines too: another primitive, another pipeline.
const IN_LINES: Array[String] = [
	"res://scenes/ui/star_map/star_map_canyons.gdshader",
	"res://scenes/ui/star_map/star_map_weather.gdshader",
]

## Shader -> the classes of Godot's own meshes it is drawn on.
const BY_PRIMITIVE: Dictionary = {
	TERRAIN + "fumarole_smoke.gdshader": [&"QuadMesh"],
	TERRAIN + "lava_edge_smoke.gdshader": [&"QuadMesh"],
	"res://assets/_universe/vfx/ground_dust.gdshader": [&"QuadMesh"],
	"res://scenes/_universe/vehicles/vehicle_smoke.gdshader": [&"QuadMesh"],
	"res://scenes/_universe/environment/space/star.gdshader": [&"QuadMesh"],
	"res://scenes/_universe/environment/space/star_glare.gdshader": [&"QuadMesh"],
	CLOUDS + "cloud_composite.gdshader": [&"QuadMesh"],
	CLOUDS + "rain_drop.gdshader": [&"QuadMesh"],
	WATER + "underwater.gdshader": [&"QuadMesh"],
	WATER + "water_spray.gdshader": [&"QuadMesh"],
	NOVA + "foliage/foliage_beams.gdshader": [&"QuadMesh"],
	NOVA + "crash_puff.gdshader": [&"QuadMesh"],
	NOVA + "crash_bits.gdshader": [&"QuadMesh", &"BoxMesh"],
	NOVA + "crash_log.gdshader": [&"CylinderMesh"],
}

## Shaders no mesh is drawn with: compiled by a first material's use of them (Warmup._use).
const BY_USE: Array[String] = [
	"res://assets/_universe/vfx/ground_dust_process.gdshader",
	"res://assets/_universe/vfx/rock_chip_process.gdshader",
	TERRAIN + "volcano/ash_fall.gdshader",
	TERRAIN + "volcano/shock_wave.gdshader",
	TERRAIN + "sea_sky_lut_raw.gdshader",
	TERRAIN + "sea_sky_lut_blur.gdshader",
	SEAS + "sea_spray_process.gdshader",
	WATER + "water_spray_process.gdshader",
	NOVA + "crash_bits_process.gdshader",
	"res://ui/direct_chat/subtitle_back.gdshader",
]

## Script -> [[the constant its shader's text is in, a mesh's class, or its vertex formats, or null: by its use]].
const IN_CODE: Dictionary = {
	"res://scenes/_universe/characters/crowd/crowd_capsules.gd": [["SHADER_CODE", &"CapsuleMesh"]],
	"res://scenes/_universe/props/furniture/hygene/planar_mirror.gd": [["SHADER_CODE", &"QuadMesh"]],
	"res://scenes/player/vr/vr_vignette.gd": [["SHADER", &"QuadMesh"]],
	"res://scenes/weather/dust_sea_flow.gd": [["RELIEF_SHADER", NOVA_CHUNKS]],
	"res://levels/intro_shuttle/intro_shuttle.gd": [["FILM_SHADER", null]],
	"res://scenes/globals/screen_readback.gd": [["SHADER", null]],
	"res://ui/hud/prompt_shade.gd": [["SHADER_CODE", null]],
}

## Compute shaders: each gets its pipeline made once, and let go of (Warmup._compile_compute); the driver keeps what it compiled.
const COMPUTE: Array[String] = [
	CLOUDS + "cloud_noise.glsl", CLOUDS + "cloud_table.glsl", CLOUDS + "cloud_map.glsl", CLOUDS + "cloud_march.glsl",
	CLOUDS + "cloud_resolve.glsl", CLOUDS + "cloud_shade.glsl", CLOUDS + "cloud_dome.glsl", CLOUDS + "cloud_probe.glsl",
	CLOUDS + "cloud_cover.glsl", CLOUDS + "cloud_rays.glsl",
	SEAS + "sea_sheet.glsl", SEAS + "sea_ripples.glsl", SEAS + "sea_ripples_sum.glsl", SEAS + "sea_ripples_pack.glsl",
	SEAS + "sea_smaller.glsl", SEAS + "sea_lace.glsl",
	RIVERS + "river_flow_step.glsl",
	NOVA + "foliage/foliage_cull.glsl",
	NOVA + "grass/grass_grow.glsl",
	RAYS + "ray_unpack.glsl", RAYS + "ray_look.glsl", RAYS + "ray_trace.glsl", RAYS + "ray_remember.glsl", RAYS + "ray_smooth.glsl",
]
## Those that throw rays: a card that cannot (RenderSettings.caps, ray_query) has no pipeline to make of them.
const WITH_RAYS: Array[String] = [RAYS + "ray_trace.glsl"]
## Scripts with compute shaders in their text: each gives them, put together as it compiles them, by its static
## compute_shaders() (name -> GLSL).
const COMPUTE_IN_CODE: Array[String] = [
	"res://scenes/weather/dust_sea_flow.gd",
]

## The ground with a trench to cut out of it (NovaCrashPlain.CUT): the Nova ground's shader, less what is in the trench.
const NOVA_GROUND := TERRAIN + "terrain_biome_nova.gdshader"
const TRENCH_SCRIPT := "res://scenes/planet/nova/nova_crash_plain.gd"


## What the warm-up loads for all this, each once.
static func paths() -> Array[String]:
	var out: Array[String] = []
	for list: Array in [BY_FORMAT.keys(), BY_PRIMITIVE.keys(), BY_USE, IN_CODE.keys(), COMPUTE, COMPUTE_IN_CODE, [TRENCH_SCRIPT]]:
		for path: String in list:
			if not path in out and ResourceLoader.exists(path):  # the intro's folder may be taken out of the game
				out.append(path)
	return out


## [mesh, [shader]] of each surface of [param loaded], read from [param path]: one of [method paths]. The shaders, not
## their materials: the warm-up makes each when it puts it out, within its time for a frame.
static func surfaces_of(path: String, loaded: Resource) -> Array:
	var out: Array = []
	if loaded is Shader:
		for format: int in BY_FORMAT.get(path, []):
			out.append([Formats.mesh_of(format), [loaded]])
			if path in IN_LINES:
				out.append([Formats.mesh_of(format, Mesh.PRIMITIVE_LINES), [loaded]])
		for primitive: StringName in BY_PRIMITIVE.get(path, []):
			out.append([ClassDB.instantiate(primitive) as Mesh, [loaded]])
	for entry: Array in IN_CODE.get(path, []):
		if entry[1] is StringName:
			out.append([ClassDB.instantiate(entry[1]) as Mesh, [Formats.shader_in(loaded, entry[0])]])
		elif entry[1] is Array:
			var written := Formats.shader_in(loaded, entry[0])
			for format: int in entry[1]:
				out.append([Formats.mesh_of(format), [written]])
	if path == TRENCH_SCRIPT:
		var ground: Shader = load("res://scenes/planet/stand_in_ground.gd").shader_of(load(NOVA_GROUND),
				(loaded as GDScript).get_script_constant_map()["CUT"])
		for format: int in NOVA_CHUNKS:
			out.append([Formats.mesh_of(format), [ground]])
	return out


## The shaders of [param loaded], read from [param path], that a first use alone compiles.
static func by_use_of(path: String, loaded: Resource) -> Array[Shader]:
	var out: Array[Shader] = []
	if path in BY_USE:
		out.append(loaded as Shader)
	for entry: Array in IN_CODE.get(path, []):
		if entry[1] == null:
			out.append(Formats.shader_in(loaded, entry[0]))
	return out


## The compute shaders of [param loaded], read from [param path]: [[name, an RDShaderFile or its GLSL]].
static func compute_of(path: String, loaded: Resource) -> Array:
	if path in COMPUTE:
		return [[path.get_file(), loaded]]
	if path in COMPUTE_IN_CODE:
		var written: Dictionary = (loaded as Script).call("compute_shaders")
		return written.keys().map(func(called: String) -> Array: return [called, written[called]])
	return []
