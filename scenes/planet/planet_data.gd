# gdlint: disable=max-public-methods
@tool
class_name PlanetData
extends Resource
# gdlint: disable=class-definitions-order
## Planet configuration resource.
## Stores radius, textures, LOD distances, and provides coordinate conversion
## between sphere surface and equirectangular UV (matching QGIS EPSG:4326).

const PlanetPackScript = preload("res://scenes/planet/planet_pack.gd")
const ModifierPackScript = preload("res://scenes/planet/modifier_pack.gd")
const LavaTerrainCacheScript = preload("res://scenes/planet/lava/lava_terrain_cache.gd")

@export_group("General")
## for example "tarsis_3" correspond to the QGIS file name
@export var planet_name: String = ""
@export_group("Stargrot")
## Persisted authored placements, independent of HEALPix chunks and visual LOD.
@export var cave_placements: Array[CavePlacement] = []
## When supplied, this catalog is the source of placements at terrain initialization.
@export var cave_catalog: CaveSiteCatalog
## Main-thread prepared plans, immutable while chunk workers consume them. Read by the chunk builders on workers
## (stargrot_placements, when no cut site is published) and replaced on the main thread at every residency change:
## the reference is swapped and copied under one lock, like stargrot_cut_sites, and a published list is never
## edited in place (assign a new one). Unlocked, a worker could ref the Array the main thread was freeing — the
## heap corruption of 2026-11-01.
var stargrot_plans: Array[Dictionary]:
	set(value):
		_stargrot_mutex.lock()
		_stargrot_plans = value
		_stargrot_mutex.unlock()
	get:
		_stargrot_mutex.lock()
		var out := _stargrot_plans
		_stargrot_mutex.unlock()
		return out
var _stargrot_plans: Array[Dictionary] = []
## The sites the terrain cuts: the catalog's, fixed before terrain workers start, plus the caves registered at
## run time (networked caves, CavePlanetRegistry.set_site). Surface cuts do not depend on cave mesh residency.
## Read by the chunk builders on workers and replaced on the main thread: as for CrackPoiSet, the reference is
## swapped and copied under one lock, and a published list is never edited.
var stargrot_cut_sites: Array[CavePlacement]:
	set(value):
		_stargrot_mutex.lock()
		_stargrot_cut_sites = value
		_stargrot_mutex.unlock()
	get:
		_stargrot_mutex.lock()
		var out := _stargrot_cut_sites
		_stargrot_mutex.unlock()
		return out
var _stargrot_cut_sites: Array[CavePlacement] = []
## The holes village mines open in the ground (MinePlacement, PlanetTerrain.register_mine_hole), cut with the caves'
## openings. Same publication rule as stargrot_cut_sites: swapped under the lock, never edited in place.
var mine_holes: Array[CavePlacement]:
	set(value):
		_stargrot_mutex.lock()
		_mine_holes = value
		_stargrot_mutex.unlock()
	get:
		_stargrot_mutex.lock()
		var out := _mine_holes
		_stargrot_mutex.unlock()
		return out
var _mine_holes: Array[CavePlacement] = []
## Finest-level pixels reached by the caves registered at run time ({ipix: {cave id: signature}}), and those
## pixels lifted to coarser levels on demand (nside -> {ipix: {cave id: signature}}): such caves are in no cache
## key, so a cached chunk lists the ones it was cut with (runtime_ground_of_chunk).
var _stargrot_runtime_pixels: Dictionary = {}
var _stargrot_runtime_levels: Dictionary = {}
var _stargrot_mutex := Mutex.new()
@export_group("General")


## The cave cuts a chunk at [param hp_nside] takes: none on a chunk that takes no ground laid at run time
## (runtime_ground_applies) -- an opening is metres wide, such a chunk's quads tens of km.
func stargrot_placements_for_chunk(hp_nside: int) -> Array[CavePlacement]:
	if not runtime_ground_applies(hp_nside):
		return [] as Array[CavePlacement]
	return stargrot_placements()


func stargrot_placements() -> Array[CavePlacement]:
	var holes := mine_holes
	var sites := stargrot_cut_sites
	if not sites.is_empty():
		if holes.is_empty():
			return sites
		var both: Array[CavePlacement] = sites.duplicate()
		both.append_array(holes)
		return both
	var result: Array[CavePlacement] = []
	for plan: Dictionary in stargrot_plans:
		result.append(plan.placement)
	result.append_array(holes)
	return result


## Publish the finest-level pixels the runtime caves reach (main thread): {ipix: {cave id: signature}}.
func set_stargrot_runtime_pixels(pixels: Dictionary) -> void:
	_stargrot_mutex.lock()
	_stargrot_runtime_pixels = pixels
	_stargrot_runtime_levels = {}
	_stargrot_mutex.unlock()
	_runtime_ground_moved()


## Does a cave registered at run time reach the chunk (nside, ipix)? From any thread.
func stargrot_runtime_touches(nside: int, ipix: int) -> bool:
	return not stargrot_runtime_of(nside, ipix).is_empty()


## The caves registered at run time that reach the chunk (nside, ipix): {cave id: signature}, {} for none.
## From any thread; the result is shared, never edit it.
func stargrot_runtime_of(nside: int, ipix: int) -> Dictionary:
	var finest := 1 << max_quadtree_depth
	_stargrot_mutex.lock()
	var pixels := _stargrot_runtime_pixels
	var hit: Dictionary = {}
	if not pixels.is_empty() and nside > 0 and ipix >= 0:
		if nside >= finest:
			var p := ipix
			var ns := nside
			while ns > finest:
				p >>= 2
				ns >>= 1
			hit = pixels.get(p, {})
		else:
			if not _stargrot_runtime_levels.has(nside):
				var shift := 0
				var ns := nside
				while ns < finest:
					shift += 2
					ns <<= 1
				var level := {}
				for p: int in pixels:
					var caves: Dictionary = level.get_or_add(p >> shift, {})
					caves.merge(pixels[p])
				_stargrot_runtime_levels[nside] = level
			hit = (_stargrot_runtime_levels[nside] as Dictionary).get(ipix, {})
	_stargrot_mutex.unlock()
	return hit


## Cache suffix of the cave cuts. Its tag changes with the cut's geometry (sg5: version 9 approach hollows and notches),
## so chunks cut by older code are never read back.
func stargrot_signature() -> String:
	var parts := PackedStringArray()
	for placement in cave_placements:
		if placement != null:
			parts.append(placement.signature())
	# _sg6_: cut edges on the relief (CaveTerrainCut._snap); _sg7_: ground refined round the openings
	# (CaveRefine), 2026-10-31.
	return "" if parts.is_empty() else "_sg7_" + str(parts).sha256_text().substr(0, 16)

## Radius in meters (distance from center to sea-level surface).
var radius: float = 1000.0
## Maximum terrain elevation above sea-level radius, in meters.
var max_height: float = 1000.0
## Elevation offset in meters (negative when craters dig below sea-level).
var height_offset: float = 0.0
## DEBUG: counts height samples that fell back to the equirect global heightmap
## because the per-chunk .r32 tile was missing/unreadable AT SAMPLE TIME. A
## non-zero count at runtime means chunks are being built from the fallback map
## instead of the real elevation tiles → high plateaus collapse toward sea level
## (the tarsis_3 "terrain 3-6 km below the props" symptom).
var _height_fallback_hits: int = 0
## Vertical exaggeration applied to sampled elevation. Real planetary relief is
## ~0.1% of the radius (Earth-like) and reads as flat at true 1:1 scale; raise
## this (e.g. 3–8) to make terrain visually dramatic. Applies to both the visual
## mesh and collision, so they stay consistent. 1.0 = true scale.
@export var terrain_exaggeration: float = 1.0
## Physical atmosphere of this body (null = airless). Owns the shell thickness,
## the scattering coefficients and the star constants seen from here. Generated
## by addons/dyingstar/build_atmosphere_profiles.gd from the system JSON.
@export var atmosphere_profile: AtmosphereProfile = null
## Surface gravity in m/s² (Earth = 9.8).
@export var surface_gravity: float = 9.8
## Radius of the gravity influence zone above the surface, in meters.
## Independent of atmosphere: a moon with no atmosphere still has gravity here.
## Default 100 000 m (100 km). Gravity falls off with inverse-square law beyond the surface.
@export var gravity_reach: float = 100000.0

## Optional path to the planet JSON file exported from QGIS
## (e.g. "assets/qgis/export/tarsis_3/planet.json").
## When set, load_from_planet_json() is called automatically on _ready
## and overwrites radius, max_height, chunk_export_depth, etc.
var planet_json: String = str("assets/qgis/export/", planet_name, "/planet.json")

@export_group("Water")
## Show a water sphere at water_level around the planet and let liquid biomes render as water on the
## chunks. Off = no ocean anywhere, even where a liquid biome is mapped.
@export var has_ocean: bool = false
## Water surface elevation relative to sea-level radius, in meters. The datum of the body's sea, for has_ocean
## and sea_surface alike ([method sea_level]: a Nova body that sets body/sea_level_m replaces it for the session).
@export var water_level: float = 0.0
## Draw a LEVEL sea: on every chunk whose drawn ground goes below [method sea_level], a surface of the chunk's own
## grid at that level (PlanetChunk.add_sea_surface), the shore drawn where the ground crosses it. For a body whose
## heights carry their sea bed (coast at water_level, bed below). Independent of has_ocean (water sphere, liquid
## zones carved and draped), which such a body leaves off. Visual only: no collision, no buoyancy, no lakes.
@export var sea_surface: bool = false
## Material of the level sea. Empty = [constant SEA_MATERIAL]. A Nova body's body/sea_material replaces it for the
## session (docs/SEA.md, Optics).
@export var sea_material: Material
## Material of the level sea on chunks seen from afar (past PlanetTerrain's sea far distance, and the celestial
## layer, where no Godot light reaches them): opaque and self-lit. Empty = [constant SEA_MATERIAL], the opaque
## baseline: a near technique may be transparent and screen-reading, which cannot be drawn from afar.
@export var sea_material_far: Material
## How far above the sea (m) the sea surface still covers the ground's cells: geometry for a swash band drawn
## by the sea's material (the baseline cuts at the waterline, from the per-vertex depth).
@export var sea_shore_band_m: float = 1.0
## A sandy shore computed in the game (ShoreProfile, docs/SEA.md, Computed beach): the exported ground within a
## band of the still water's shoreline is corrected into a beach — a Dean profile seaward, a beach face, a berm and a
## back-beach landward — wherever the exported coast is gentle. For a body with a level sea (sea_surface) whose tiles
## are too coarse to hold a foreshore. Baked geometry (mesh, collision, every height query): in the chunk cache key of
## the bodies that use it only. A Nova body's body/shore_* settings replace the values below for the session.
@export var shore_profile: bool = false
## Slope of the beach face between the waterline and the berm (tan: 0.05 = 5 %).
@export var shore_face_slope: float = 0.05
## Height of the berm's crest over the still water (m).
@export var shore_berm_m: float = 1.8
## Slope of the back-beach behind the berm, going down landward until it meets the exported ground (tan).
@export var shore_back_slope: float = 0.005
## Dean's A of the foreshore (m^(1/3)): 0.10 to 0.12 for a fine to medium sand (1 m deep 30 m out, 2.2 m at 100 m).
@export var shore_dean_a: float = 0.11
## Depth the Dean profile is held under (m): seaward of it the exported bed takes over where it is deeper.
@export var shore_closure_m: float = 3.0
## How far inland (m) the profile may reach, faded over its last 30 %.
@export var shore_land_band_m: float = 400.0
## How far out to sea (m) the profile may reach, faded over its last 30 %.
@export var shore_sea_band_m: float = 3000.0
## Exported slope (tan) over which the coast is left as exported (cliffs, rocky coasts), faded from 0.7x to 1.3x.
@export var shore_steep_slope: float = 0.015
## Coastal dunes behind the computed beach (ShoreProfile.dunes): about their tallest height (m); 0 = none.
@export var shore_dune_m: float = 0.0
## How far inland they reach (m).
@export var shore_dune_band_m: float = 700.0
## The shore's distance is the height over the exported slope, taken by a central difference this far each side
## (m). 0 = one texel of the finest tiles.
@export var shore_probe_m: float = 0.0
## One more quadtree level (half the vertex spacing) on the visual chunks of the finest level that hold the shoreline,
## and the collision of those chunks at twice the grid: a foreshore of tens of metres is a few vertices otherwise.
@export var shore_fine_mesh: bool = true

@export_group("Textures")
## Depth at which the chunk heightmaps were exported (matches export_depth
## in the QGIS chunk_manifest.json).  Chunks at runtime are mapped back to
## the nearest exported ancestor chunk.
@export var chunk_export_depth: int = 5:
	set(value):
		chunk_export_depth = value
		export_nside = 1 << value
## HEALPix export N_side parameter. Derived from chunk_export_depth: nside = 2^depth.
## Total export tiles = 12 × nside². This is the FINEST pyramid level (nside_max).
var export_nside: int = 32
## Coarsest baked pyramid level (nside_min). When a chunk is coarser than
## export_nside, it reads the tile at its own nside from n{nside}/ instead of
## point-sampling many nside_max tiles. == export_nside for legacy single-level
## (flat-layout) exports, so those behave exactly as before.
var export_nside_min: int = 0
## True when the chunk dir is a pyramid (n{nside}/face_{face}/f{ipix}.r32).
## False for legacy flat layout (face_{face}/f{ipix}.r32).
var chunk_is_pyramid: bool = false
## Fingerprint of the exported elevation data, from manifest["data_version"]
## (tools/planettech/qgis/export_elevation.py compute_data_version). PlanetTerrain folds it
## into its chunk disk-cache key so a re-export automatically invalidates cached
## meshes and collision shapes: radius / max_height / height_offset / tile_res can
## all stay identical while every elevation changes, which used to leave the cache
## reporting "valid" and serving pre-export terrain. Empty for manifests written
## before the field existed — those keep exactly the key they had, so caches for
## planets that have not been re-exported stay valid.
var chunk_data_version: String = ""
## Equirectangular heightmap — kept as fallback only (editor preview, etc.).
@export var heightmap: Texture2D
## Equirectangular biome map — colour encodes biome type / vegetation.
@export var biomemap: Texture2D

## Taxonomy family for footsteps and impacts on this body's bare ground — one of the "family" values
## in tools/schema/tags.json ("sand", "rock", "ice"…).
##
## Needed because a biome cannot answer for most of a planet: populate zones are SPARSE by design,
## they say where things are placed rather than covering the surface, and no planet ships a biomemap.
## Outside a zone, sample_biome_at() itself falls through to a hardcoded colour. So the honest answer
## for open ground is a per-body default, stated once here, rather than a guess made per step.
## A biome that does cover the ground still wins (see BiomeDefinition.surface_family).
@export var surface_family: String = ""
## Equirectangular colour map that was the ultra-far LOD sphere's albedo. The sphere is removed, so this
## is currently unused — kept as an @export so existing scenes don't churn (may feed a future far map).
@export var colormap: Texture2D

@export_group("LOD Distances")
## Distance thresholds from the planet surface (in meters) for each LOD tier.
@export var lod0_distance: float = 5000.0
## Distance from the surface (m) below which a chunk is LOD tier 1; past it, tier 2.
@export var lod1_distance: float = 50000.0
## Distance from the surface (m) below which a chunk is LOD tier 2; past it, tier 3 (the coarsest).
@export var lod2_distance: float = 200000.0

@export_group("Terrain")
## Material applied to every terrain chunk mesh.  If not set, a default
## material using vertex colours as albedo is created automatically.
@export var terrain_material: Material
## Number of vertices per chunk edge at LOD 0 (finest detail).
@export var chunk_resolution: int = 32
## Maximum quadtree subdivision depth. Higher = smaller finest chunks.
@export var max_quadtree_depth: int = 13

@export_group("Corundum default biome")
## Makes aride_desert-corundum_plateau the planet's DEFAULT biome: the "milky
## corundum with iron" look + the procedural blocky crack network, wherever no
## populate zone names a biome. A zone whose biome_type resolves to a
## BiomeDefinition wins over it — its colour, its detail texture, its own
## material, and NO crack (the cracks are corundum geology, they stop at the
## zone edge, in the mesh and in the collision alike). A zone that names no
## biome (rock_type or colour only) does not count: corundum stays underneath.
## See [method corundum_applies_at] for the one rule every path shares.
@export var corundum_default_biome: bool = false
## The rock the corundum default ground is made of — a RockCatalogue slug
## (rocks.json). Its light ↔ dark tints, shaded by RockImpurity (deeper toward
## the crests and the crevasse floors, banded by the strata), are what the
## default ground bakes into its vertex colours; a zone with its own rock_type
## keeps its own rock. "corundum_milky" is the milky white ↔ iron yellow the
## plateau always had.
@export var corundum_default_rock: String = "corundum_milky"


## The rock (rocks.json slug) of the ground outside any zone, "" when the body's default ground is no rock.
func default_rock() -> String:
	return corundum_default_rock if corundum_default_biome else ""
## Approximate size of a monolithic block between cracks, in metres.
@export var crack_spacing_m: float = 90.0
## Width of each carved crack at the surface, in metres.
@export var crack_width_m: float = 14.0
## Depth each crack is carved below the plateau surface, in metres.
@export var crack_depth_m: float = 22.0
## Organic cracks (CrackNoise): seed, meander and rim noise (amplitude, wavelength, m).
@export var crack_noise_seed: int = 0
## How far (m) each crack wanders sideways (domain-warp amplitude). 0 = straight Voronoi edges. Clamped
## so the warp never folds the network over itself.
@export var crack_meander_amp_m: float = 0.0
## Length (m) of one meander wave along a crack. Shorter = tighter wiggles.
@export var crack_meander_wavelength_m: float = 1500.0
## How deep (m) the rim noise eats into each crack wall (alcoves and narrows). 0 = clean walls. Clamped
## to crack_width_m so a crack never closes.
@export var crack_rim_amp_m: float = 0.0
## Size (m) of the rim noise features along a wall. Shorter = more frequent alcoves.
@export var crack_rim_wavelength_m: float = 400.0
## A POI's influence sphere is kept whole: no crack inside it, and over this
## many metres outside it the crack depth ramps back to full (a ramp, not a
## step: walkable). The spheres are the planet's POIs: the ones listed in its
## <planet>_poi.json (baked, [method set_crack_exclusions]) and the networked
## POI villages ([method set_dynamic_crack_exclusions], as they arrive).
@export var crack_poi_margin_m: float = 300.0
## The crack network stops under the mountains: full depth on a range's
## outline (a ridge's foot), none this many metres inside — a ramp of its
## own, not the relief's feather, which can be kilometres and would run a
## canyon up to the crest.
@export var crack_mountain_fade_m: float = 600.0
## DEBUG: paint chunk skirt curtains bright magenta to distinguish them from
## real terrain / crack interiors when diagnosing dark-band artifacts.
@export var debug_color_skirts: bool = false

@export_group("Debug mountain")
## DEV: a synthetic mountain_range polygon + one ridge, injected as if the
## modifier pack carried them — to iterate on MountainRelief before the QGIS
## layer exists. Ignored once the pack has a mountain part. Every field below
## is baked into the chunk cache key.
@export var debug_mountain_enabled: bool = false
## Centre of the debug massif (lon, lat in degrees) and its radius (km).
@export var debug_mountain_lonlat: Vector2 = Vector2.ZERO
## Radius (km) of the debug massif's circular outline. 0 = no massif (only the ridge, if any).
@export var debug_mountain_radius_km: float = 15.0
## Style keys of MountainNoise.Params (amplitude_m, wavelength_m, octaves,
## persistence, ridge, exponent, terrace_step_m, terrace_width, warp, lift_m,
## feather_m, seed). Missing keys take the defaults.
@export var debug_mountain_style: Dictionary = {"amplitude_m": 600.0, "wavelength_m": 6000.0, "octaves": 7, "ridge": 0.6, "exponent": 1.5}
## Debug ridge: crest points (lon, lat) — empty = no ridge — and its style
## keys (height_m, width_m, sharpness, roughness, warp_m, asymmetry,
## terrace_step_m, terrace_width, seed).
@export var debug_ridge_points: PackedVector2Array = PackedVector2Array()
## Style keys of the debug ridge (see debug_ridge_points above). Missing keys take the defaults.
@export var debug_ridge_style: Dictionary = {"height_m": 400.0, "width_m": 1200.0, "sharpness": 0.7, "asymmetry": 0.5}

@export_group("Debug volcano")
## DEV: a synthetic volcano (VolcanoRelief), injected with the debug mountain
## as if the pack carried it — to iterate before the QGIS layer is exported.
## Ignored once the pack has a mountain / ridge / volcano part. Baked into the
## chunk cache key like the debug mountain.
@export var debug_volcano_enabled: bool = false
## Summit (lon, lat in degrees).
@export var debug_volcano_lonlat: Vector2 = Vector2.ZERO
## Volcano preset (VolcanoRelief.PRESETS) the debug volcano starts from; debug_volcano_style overrides it.
@export_enum("stratovolcano", "shield", "caldera", "cinder_cone", "lava_dome") var debug_volcano_type: String = "stratovolcano"
## Keys overriding the type preset (VolcanoRelief.PRESETS): base_diameter_m,
## height_m, crater_diameter_m, crater_depth_m, floor_frac, flank_exponent,
## roughness, gullies, irregularity, has_lava_lake, lake_fill_m, activity,
## seed, impurity_intensity.
@export var debug_volcano_style: Dictionary = {"has_lava_lake": 1, "activity": "active"}

@export_group("Debug rocky terrain")
## DEV: five synthetic rocky_terrain discs (RockFieldRelief), one per
## ruggedness level from flat to very rugged, laid eastward from
## debug_rock_lonlat — as if the pack's rocky part carried them. Ignored once
## the pack has a rocky part. Baked into the chunk cache key.
@export var debug_rock_enabled: bool = false
## Centre (lon, lat in degrees) of the first (flat) disc; the next ones follow eastward.
@export var debug_rock_lonlat: Vector2 = Vector2.ZERO
## Radius (km) of each disc; the discs are 2.5 radii apart.
@export var debug_rock_radius_km: float = 1.5
## Rock form of the five discs (layers/rocky_terrain.py styles).
@export_enum("slabs", "columnar", "yardang", "strata", "chalk") var debug_rock_style: String = "slabs"
## Keys overriding every disc's preset (cell_m, step_m, riser, joint_depth_m,
## joint_width_m, butte_rate, butte_height_m, butte_cell_m, butte_wall_m,
## dip_deg, dip_azimuth_deg, wind_azimuth_deg, elongation, detail_m,
## feather_m, seed).
@export var debug_rock_overrides: Dictionary = {}

@export_group("Debug lava")
## DEV: a synthetic lava flow (LavaSettings), as if the pack's lava part
## carried it. Points (lon, lat) FROM THE SOURCE DOWNHILL. Ignored once the
## pack has a lava part.
@export var debug_lava_enabled: bool = false
## The flow's centre line, (lon, lat) in degrees from the source downhill. Needs at least 2 points.
@export var debug_lava_points: PackedVector2Array = PackedVector2Array()
## Keys: state (active / cooling / solid), width_start_m, width_end_m, depth_m.
@export var debug_lava_style: Dictionary = {"state": "active", "width_start_m": 20.0, "width_end_m": 40.0, "depth_m": 3.0}

@export_group("Debug fumaroles")
## DEV: a synthetic fumarole field (FumaroleField), a circle around the
## lon/lat, as if the pack's fumarole part carried it. Ignored once the pack
## has a fumarole part.
@export var debug_fumarole_enabled: bool = false
## Centre of the debug fumarole field (lon, lat in degrees).
@export var debug_fumarole_lonlat: Vector2 = Vector2.ZERO
## Radius (km) of the debug fumarole field. 0 = no field.
@export var debug_fumarole_radius_km: float = 1.5
## Keys: density (vents/km²), radius, intensity, gas (steam / sulfur / co2 /
## chlorine), plume_height_m, stain, seed.
@export var debug_fumarole_style: Dictionary = {"gas": "sulfur", "density": 25.0}

## Directory of per-chunk elevation data exported by tools/planettech/qgis/export_elevation.py.
## When non-empty, load_chunk_heightmap() reads raw float32 tiles from the dense
## heights.pack archive inside this dir instead of generating heightmaps from
## recipes. Path is relative to res://, e.g. "assets/qgis/export/tarsis_5_chunks".
@export var chunk_heightmaps_dir: String = ""
## Samples per edge of each exported .r32 tile (matches TILE_RES in the exporter).
@export var chunk_heightmap_res: int = 25
## Read roads, craters, rivers, caves and biome zones from the modifier pack (streamed as
## <planet>.mod). Turn off to run the planet without any modifier: an A/B switch for comparing.
@export var use_modifier_pack: bool = true
## Carve the canyon lines of the modifier pack (kind 13, CanyonLines: the regional staircase canyons for now) into the
## ground, mesh and collision alike. Only where the pack has a canyon part: elsewhere nothing changes, keys included.
@export var pack_canyons: bool = true

@export_group("Mining zones")
## Let the server seed mining zones across this planet on its own (MiningZonePlanner). OFF by
## default: a planet only grows deposits once a designer opts it in, so enabling the feature never
## silently populates every world in the universe.
@export var mining_zones_enabled: bool = false
## Share of candidate cells that actually carry a deposit, 0..1. The verdict is a hash of
## (planet uuid, chunk key), so it is stable across restarts and identical on every server — a
## barren cell costs nothing because it is never written to the database.
@export_range(0.0, 1.0) var mining_zone_deposit_rate: float = 0.15
## How much of its collision chunk a generated zone's square rock field spans, 0..1. The size in
## metres is derived from the chunk itself (HEALPix.pixel_side_length — ~794 m on tarsis_4), so it
## follows max_quadtree_depth automatically instead of having to be re-tuned by hand whenever the
## terrain LOD changes.
##
## 1.0 does NOT pave the chunk exactly: a HEALPix pixel is a curvilinear quad and the field is a
## square in the tangent plane with an arbitrary yaw, so at full fill it spills into the neighbouring
## chunks at the corners while still leaving gaps along the edges. Overlapping fields also confuse
## MiningZone._has_rocks_in_field, which would then see a neighbour's rocks as its own and skip
## generating. Stay a little under: 0.88 leaves a ~95 m breathing space between deposits.
@export_range(0.0, 1.0) var mining_zone_chunk_fill: float = 0.88
## Rocks per square kilometre inside a zone's field. A DENSITY rather than a count, so changing
## mining_zone_chunk_fill re-sizes the field without silently making every deposit look poorer.
## 120/km² is one rock per ~91 m, the historical 30-rocks-in-a-500 m-field look.
@export var mining_zone_rock_density: float = 120.0
## Minimum spacing (m) between two rocks of the same field.
@export var mining_zone_min_spacing: float = 8.0
## Relative share of each rock size in the mix (small, medium, large). Mirrors MiningZone's own
## weight_small/medium/large; any positive ratio works.
@export_range(0.0, 1.0) var mining_zone_weight_small: float = 0.6
## Relative share of MEDIUM rocks in a zone's mix (see mining_zone_weight_small).
@export_range(0.0, 1.0) var mining_zone_weight_medium: float = 0.3
## Relative share of LARGE rocks in a zone's mix (see mining_zone_weight_small).
@export_range(0.0, 1.0) var mining_zone_weight_large: float = 0.1
## Which minerals this planet yields, and their relative frequency. Ids must exist in
## MineralRegistry.ALL; unknown ones are dropped with a warning at planning time. The two arrays are
## read in parallel — a missing weight counts as 1.0.
@export var mining_zone_minerals: PackedStringArray = PackedStringArray(
	["iron", "gold", "cryptonite"])
## Relative frequency of each entry of mining_zone_minerals, read in parallel (missing = 1.0).
## Higher = that mineral is picked more often.
@export var mining_zone_mineral_weights: PackedFloat32Array = PackedFloat32Array([0.6, 0.3, 0.1])
## The BARREN rock the ore sits in on THIS planet — the local geology. Every zone the planner
## seeds here weighs its rocks' gangue with this mineral's density (MiningZone._host_rock_density),
## so a vein in corundum weighs more than the same vein in sandstone. A hand-placed MiningZone can
## still override it per zone; leave that field empty and it inherits this one.
## Dropdown fed by MineralRegistry, restricted to the inert minerals (see _validate_property).
@export var mining_zone_host_rock: String = "granite"
## Range the per-zone ore richness is drawn from (0 = poor, 1 = rich).
@export_range(0.0, 1.0) var mining_zone_richness_min: float = 0.25
## Upper bound of the per-zone ore richness range (0 = poor, 1 = rich). See mining_zone_richness_min.
@export_range(0.0, 1.0) var mining_zone_richness_max: float = 0.75
## Clearance (m) kept OUTSIDE a POI's own influence sphere. tarsis_4's POIs range from 1 km
## (mining villages) to 40 km (major cities), and a deposit must not creep into any of them.
@export var mining_zone_poi_margin: float = 200.0
## Clearance (m) kept outside a road's own half-width, so a field never swallows the carriageway.
@export var mining_zone_road_margin: float = 50.0

@export_group("Bridges")
## Deck, ramp and abutment settings for the bridges carrying roads over the
## procedural chasms. Leave null to use the defaults; a profile is only worth
## authoring when a planet's terrain needs different ramps.
##
## Its signature() feeds the chunk disk-cache key: the ribbon is CUT to make
## room for the ramps, so changing a ramp changes baked chunk meshes.
@export var bridge_profile: BridgeProfile = null

@export_group("Roads")
## When true, crater profiles are already baked into chunk heightmaps
## by the QGIS export pipeline — skip runtime crater displacement.
var craters_baked: bool = false

## Per-planet biome overrides.  Any BiomeDefinition listed here takes
## priority over the auto-loaded defaults from res://scenes/planet/biomes/.
## Leave empty to use the shared set as-is.
var biome_definitions: Array[BiomeDefinition] = []

## Rules that map biome colours to vegetation meshes.
## Empty array = no vegetation on this planet.
var vegetation_rules: Array[VegetationRule] = []
## Path to a GeoJSON file with biome polygons (exported from QGIS).
## When provided, vegetation rules can match by biome_type against polygon
## zones instead of — or in addition to — sampling the biomemap colour.
## Path is relative to res://, e.g. "assets/qgis/export/tarsis_3/biomes.geojson".
var biomes_geojson: String = str("assets/qgis/export/", planet_name, "/biomes.json")

# ---------------------------------------------------------------------------
# Cached CPU-side images for height / biome sampling
# ---------------------------------------------------------------------------
var _heightmap_image: Image = null
var _biomemap_image: Image = null
var _biome_query = null  # BiomeQuery (null = not tried, false = tried & failed)
var _biome_query_tried: bool = false

## Road query — separate BiomeQuery for road polygons.

## Cache of loaded road materials: path → Material.
var _road_material_cache: Dictionary = {}
## Serialises get_road_material_cached(): mesh generation runs on
## WorkerThreadPool tasks and several can want the same material at once.
var _road_material_mutex: Mutex = Mutex.new()

## Cache of loaded chunk heightmap images.  Clé = id de tuile (voir [method _tile_id]) → Image.
var _chunk_images: Dictionary = {}
## Mêmes tuiles que _chunk_images, décodées en PackedFloat32Array.
##
## Les tuiles sont créées en FORMAT_RF depuis les octets bruts du pack : la donnée SOUS-JACENTE
## est déjà du float32, et `img.get_pixel(x, y).r` ne fait que la relire en construisant une
## Color (quatre floats) à chaque texel. Le noyau bilinéaire en demande quatre, le calcul des
## normales quatre échantillons par sommet, et la bande de mélange en ajoute encore : mesuré à
## ~17 400 get_pixel par chunk, pour 45 % du temps de génération passé dans l'échantillonnage.
## Indexer un PackedFloat32Array rend exactement la même valeur, sans l'allocation.
##
## Peuplé et purgé aux mêmes endroits que _chunk_images, sous le même _cache_mutex.
var _chunk_floats: Dictionary = {}
## Source HTTP optionnelle. Quand elle est posée, une tuile absente du pack local est
## cherchée dans son cache disque — jamais sur le réseau depuis le chemin chaud : c'est
## PlanetTerrain qui met en file et diffère le chunk (voir request_chunk_tiles).
var remote_source: RemoteTileSource = null:
	set(value):
		remote_source = value
		if value != null and chunk_data_version not in ["", value.version] \
				and manifest_path(_chunk_base_path(), value.version).get_file() != MANIFEST_FILE:
			apply_chunk_manifest()  # the map served is an older one, with a scale of its own
## Nova data of this body (its variants, settings and ground material), or null when the body has
## none or when this is the server (Nova paints the client's ground). Set by PlanetTerrain.initialize.
var nova: NovaBody = null
## [member nova] of the terrain before, kept for the next one of the game (PlanetTerrain._nova_setup): the same planet
## is made for the menu, the intro and the game, and this data is the same for all three.
var nova_kept: NovaBody = null
## The body's Nova settings as far as the GROUND'S SHAPE goes (the relief of its zone types): [member nova]
## on a client, a body of its own on a server, which paints nothing but must collide with the same ground.
var nova_relief: NovaBody = null
## The massifs standing on a corundum plateau, by their key (MassifCrystals.of).
var massif_crystals: Dictionary = {}
## The streamed modifier pack, set by [method attach_remote_modifiers]: the ONLY source of this
## planet's modifiers ([method _ensure_modifier_pack]) — a terrainmodifier.pack on disk is never
## read. Null when no tile service serves it, and in every unit test that does not attach one, so
## none talks to the network.
var remote_modifiers: RemoteModifierPack = null
var _empty_chunk_logged: bool = false
var _chunk_format_logged: bool = false

## ── Planet pack (runtime data source) ────────────────────────────
## All per-tile recipe binaries + chunk manifest are packed into a single
## .planetpack file per planet, produced by tools/planettech/qgis/pack_planet.py.
## Recipes are loaded exclusively from the pack at runtime — the old
## loose-file layout under assets/qgis/.export/ is no longer read.
var _pack = null  # PlanetPackScript instance
var _pack_tried: bool = false
var _pack_open_mutex: Mutex = Mutex.new()


## ── Modifier pack (sparse per-chunk vector archive) ──────────────
## terrainmodifier.pack: roads, craters, linear features, radial features and
## biome populate zones, already clipped to their HEALPix tile and decimated
## per LOD level (written by tools/planettech/qgis/link_modifiers.py from the per-kind
## parts each exporter produces).
##
## Roads in particular are PARTITIONED across tiles, so a chunk draws only its
## own stretch. Before this, every chunk whose bbox touched a road re-extruded
## the whole centerline, and neighbouring chunks at different LODs sampled
## height at different pyramid levels — which is how one road ended up rendered
## twice, ~2 m apart.
var _modifier_pack = null  # ModifierPackScript instance
var _modifier_pack_tried: bool = false
var _modifier_pack_mutex: Mutex = Mutex.new()

## Decoded modifier tiles, keyed "mp_nN_pP". Kept separate from _chunk_images so
## road/feature reads never contend with heightmap reads on the same mutex.
var _modifier_tiles: Dictionary = {}
## LRU order of the keys, least recently read FIRST: a read moves its key to the end (erase + insert,
## a Dictionary keeps insertion order), an eviction takes the first key. Both O(1). It was an ordered
## Array touched with find() + remove_at() on every HIT, under _modifier_mutex — the mountain relief
## reads this on every height sample, so the cost grew with the tiles decoded and every worker queued on
## the lock (a 42 000 km line profile slowed 5× as it ran). Then a counter per key, which made every
## EVICTION a scan of the whole cache under the lock, once per tile evicted: when the dust sea map's
## planet-wide sweep filled the cache, the main thread's ground queries waited up to 2.6 s on the lock
## (preprod 2026-11-30, 1 fps in the village; test/perf/dust_sea_contention_probe.tscn).
var _modifier_tick: Dictionary = {}
var _modifier_seq: int = 0
var _modifier_bytes: int = 0
var _modifier_mutex: Mutex = Mutex.new()
## 256 MiB, not 64 (2026-12-09): on tarsis_3's canyon map an n1 tile alone is 2 MB packed, 12 MiB counted, and the
## tiles a view from orbit reads (6 n1, 24 n2, their n4...) come to ~200 MiB counted. Under 64 MiB the n1 tiles were
## evicted and decoded again 387 times in 3 minutes of flight, 242 ms each, 30 s of it on the main thread (the
## assembly's zones, the volcano nodes): stalls of 0.3 to 1 s at every climb, descent and fast flight.
const MAX_MODIFIER_CACHE_BYTES: int = 256 * 1024 * 1024
## Tiles of this level or coarser stay decoded once read, outside the budget above (at most 60: 12 n1, 48 n2).
## The populate merge of a tile not seen yet reads its ancestors up to the coarsest ([method populate_zones_at]),
## and a merge remembered does not read them again, so the LRU took them for unused: with the budget at 256 MiB an
## n1 tile still came back 26 times on the main thread in 3 minutes of flight, 210 ms each (2026-12-09).
const MODIFIER_PIN_NSIDE: int = 2
## Populate zones of a tile merged with its ancestors' FULL zones ([method populate_zones_at]),
## keyed "pz_nN_pP", under [member _modifier_mutex]. Arrays of references to zones the decoded tiles
## already hold, so cheap; wiped whole past [constant MAX_POPULATE_MERGED] rather than ranked.
var _populate_merged: Dictionary = {}
const MAX_POPULATE_MERGED: int = 16384
## Rough Variant overhead of a decoded tile over its packed payload. Estimating
## from the payload size is far cheaper and more stable than trying to measure
## Dictionary/Array memory.
const MODIFIER_DECODE_BLOAT: int = 6

## Runtime feature injections (Horizon biome updates). The pack is immutable and
## decoded tiles are LRU-evicted, so an injection cannot be written into them —
## it would vanish on the next eviction. It lives here instead and is applied on
## every read. Entries: {kind_key, biome_type, bbox_min, bbox_max, record}.
var _mod_overlay_add: Array[Dictionary] = []
var _mod_overlay_remove: Array[Dictionary] = []
var _mod_overlay_mutex: Mutex = Mutex.new()

## Where the roads fly over a procedural chasm (see RoadBridge). Computed once
## per planet by walking the roads against the crack field — deterministic, so
## the client and the server agree without replicating anything.
var _bridge_spans: Array = []
var _bridge_spans_built: bool = false
var _bridge_spans_mutex: Mutex = Mutex.new()

## Deck/ramp plans, and the stretches of ribbon they displace.
##
## Built ONCE, on the main thread, for every span at the same time. That is not
## an optimisation: the ribbon cutter runs on a mesh worker thread while the
## deck builder runs on the main one, and the two must use the same numbers or
## the road is cut open where nothing spans it. One shared table, filled before
## either of them runs, is what makes that impossible.
var _bridge_plans: Dictionary = {}            # span key → plan
var _bridge_excl: Dictionary = {}             # feature_id → Array[Vector2] merged
## feature_id → Array[Vector2] BRUTS, avant fusion. Gardés parce qu'un plan qui arrive en
## retard doit refusionner les intervalles de SA route, et refusionner exige les originaux.
var _bridge_excl_raw: Dictionary = {}
## Travées refusées faute de tuile d'élévation — et elles seules. Une travée dont le plan a
## échoué pour de bon (BridgePlan.ok == false) est un verdict déterministe, elle n'est PAS
## là-dedans : la rejouer redonnerait le même non.
##
## Sur un serveur, ce cas est la règle et non l'exception : le pod redémarre avec un cache
## de tuiles vide, et warm_bridge_plans() tourne dans initialize(), avant que le streaming
## n'ait livre quoi que ce soit. Sans rattrapage, la planète perd ses 37 ponts pour toute
## la session — or le tablier porte la SEULE collision au-dessus d'un gouffre, donc le
## joueur traverse un pont que son client, lui, affiche (son cache à lui est chaud).
var _bridge_spans_starved: Array[Dictionary] = []
## The roads whose crossings are still to be found, no bake telling them: {road, tiles, task_id (-1: a zone tile under
## the road is on its way), result_ref}. Read without its zones the crack network runs everywhere: a machine with
## nothing downloaded yet found 14 470 crossings on tarsis_3 for 2 484, and laid its bridges over whole ground.
var _span_roads: Array[Dictionary] = []
## The export tiles of those roads, and those round the crossings in _bridge_spans_starved (sets): what is built there has
## the road uncut, and is not kept on disk (grade_chunk_provisional).
var _span_road_tiles: Dictionary = {}
var _starved_span_tiles: Dictionary = {}
## The plans born since the first ones (retry_starved_bridge_plans).
var _bridges_caught_up := 0
## Roads searched at once, and zone tiles a road asks for at once.
const SPAN_SEARCHES := 2
const SPAN_ZONES_ASKED := 16
## Budget total du préchargement des tuiles de travée, en millisecondes.
const BRIDGE_PREFETCH_BUDGET_MS := 5000
var _bridge_plans_built: bool = false
var _bridge_plans_mutex: Mutex = Mutex.new()
## _bridge_plans and _bridge_excl, the two tables the chunk builders read, are copy-on-write once
## built: a span planned late (retry_starved_bridge_plans, main thread) goes into copies and the
## references are swapped under this lock, which a reader takes only to copy a reference — never
## _bridge_plans_mutex, held through a whole catch-up. Edited in place, a worker read a Dictionary
## mid-rehash and exclusion Arrays freed under it (heap corruption, 2026-11-01).
var _bridge_pub_mutex: Mutex = Mutex.new()
var _whole_roads_by_fid: Dictionary = {}
var _bridge_profile_cache: BridgeProfile = null

## Grade-limited lines — railways and highways / roads with a
## `max_slope_degrees`: one longitudinal profile per feature (see
## GradeProfile), the viaduct spans it implies, their deck plans and the bed
## exclusions under the decks. Same discipline as the bridge tables above:
## built ONCE on the main thread (warm_grade_profiles) before any mesh worker
## needs them, because the bed builder on a worker and the viaduct spawner on
## the main thread must read the same numbers.
var _grade_profiles: Dictionary = {}          # feature_id → profile
var _grade_spans: Array = []                  # viaduct spans, kind railway / profiled_road
## Export pixel → the spans (road bridges AND viaducts) whose midpoint falls
## in it: what a chunk asks for on every assembly. Built on demand, dropped
## whenever either span list changes (see spans_owned_by_export_pixel).
var _span_owner_index: Dictionary = {}
var _span_owner_index_ok := false
var _grade_plans: Dictionary = {}             # span key → deck plan
var _grade_excl: Dictionary = {}              # feature_id → Array[Vector2] merged
var _grade_built: bool = false
var _grade_mutex: Mutex = Mutex.new()
## The four published tables above (_grade_profiles, _grade_spans, _grade_plans, _grade_excl) are
## copy-on-write once built: a line profiled late (retry_starved_grade_profiles, main thread) is
## registered into copies and the references swapped under this lock, which the chunk builders take
## only to copy a reference — never _grade_mutex, held through a whole catch-up. Edited in place, a
## worker read a Dictionary mid-rehash and an Array freed under it (heap corruption, 2026-11-01).
var _grade_pub_mutex: Mutex = Mutex.new()
## Lines refused at warm-up for a tile not yet downloaded: {road, tiles}.
## Same discipline as _bridge_spans_starved — the tiles are queued on the
## streaming source and retry_starved_grade_profiles() replays the line once
## they are all on disk. Measured on tarsis_3: the 600 km railway crosses
## ~190 export tiles at ~150 ms each over the network, so the 5 s prefetch
## below could never build it and, without this, the session kept the
## verdict "0 profile(s)" for ever — the track ran into the hills.
var _grade_starved: Array[Dictionary] = []
## Export ipix (at export_nside) under a starved line and their neighbours:
## a chunk there bakes a bed that will change the moment the profile is
## born, so its geometry must not be persisted meanwhile.
var _grade_starved_tiles: Dictionary = {}
## feature_id → the export tiles under that line — the 5 m walk of a 600 km
## line costs seconds, so it is done once, not on every retry.
var _grade_tiles_by_fid: Dictionary = {}
## Profiles being computed on the WorkerThreadPool: feature_id →
## {task_id, result_ref, road, tiles}. GradeProfile.compute samples the
## terrain every 5 m: 12 s for tarsis_3's 556 km railway and ~35 s for its
## graded road, measured — far too long for the main thread at planet load,
## where warm_grade_profiles() used to run it. A line being profiled is
## handled exactly like a starved one: its chunks are provisional, and they
## are rebuilt by PlanetTerrain when the profile is born.
var _grade_pending: Dictionary = {}
## Raised while join_grade_jobs waits: the profiles being computed stop reading the terrain (their sampler
## answers 0 at once) and end in a moment, their result thrown away.
var _grade_stop: bool = false
## The baked profiles (grade_profiles.pack next to the modifier pack, written
## by tools/bake_grade_profiles.tscn): feature_id → {hash, profile}, only when
## the file's key matches this planet — see grade_bake_key(). Loaded once.
var _grade_baked: Dictionary = {}
var _grade_bake_tried: bool = false
var _lava_bake_exclusions: Variant = null
## The whole bake file as read (lines + bridges), {} when absent/unreadable.
var _grade_bake_doc: Dictionary = {}
var _grade_bake_doc_read: bool = false
var _grade_bake_doc_mutex := Mutex.new()
## The worker reading the line bake ahead (start_reading_line_bake), -1 when none was started or it is joined.
var _bake_read_task: int = -1
## The baked chasm crossings {spans, plans} when their key matches this
## planet (see bridge_bake_key), else {}. Decided once.
var _bridge_baked: Dictionary = {}
var _bridge_bake_checked: bool = false
## The regional line bake (LineBake), when the bake read is one: its container — the local file
## (the bake tool, the tests: every region merged at once) or the streamed body <planet>.lines
## (the game: a region merged when a chunk first needs it, see line_regions_ready) — and its
## header. Null / {} for a whole-file bake or none.
var _line_pack: ModifierPack = null
var _line_header: Dictionary = {}
## feature_id → the line's segments, unpacked once from the header and shared by every merge.
var _line_segments: Dictionary = {}
## feature_id → the exact knot stretches received so far (LineBake.coalesce).
var _line_parts: Dictionary = {}
## feature_id → the line's profile on the header's decimated knots alone, never refined: what a chunk
## coarser than the regions draws (get_grade_profile), the same whichever regions this session merged.
var _line_head_profiles: Dictionary = {}
## Region ipix (LineBake.REGION_NSIDE) → true once merged, or known to hold nothing.
var _line_regions_done: Dictionary = {}
## Crossing keys already taken from a region: a crossing near a border is in several.
var _line_span_keys: Dictionary = {}
## feature_id → true for the lines registered from the bake: a region merged later re-registers
## them on their finer knots. A line profiled at run time (stale hash) is not touched.
var _line_from_bake: Dictionary = {}
var _profiled_by_fid: Dictionary = {}
var _line_star_spans: Array = []
## -1 unknown, 0 no, 1 yes — memoised because collision_detail_nside() asks
## on every residency pass.
var _has_railways: int = -1
var _has_profiled_lines: int = -1
var _has_relief_biomes: int = -1
var _has_roads: int = -1
var _has_lava: int = -1
var _has_fumaroles: int = -1
## The prepared debug fumarole field (main thread, warm_fumaroles).
var _dbg_fumaroles: Array = []
## Debug lava flow: the whole record, and its per-pixel pieces memoised per
## (nside, ipix) — built lazily from the mesh workers, hence the mutex.
var _dbg_lava_whole: Dictionary = {}
var _dbg_lava_pieces: Dictionary = {}
var _dbg_lava_mutex := Mutex.new()
## feature_id of the debug lava flow (the exporter numbers from 1 << 30).
const DEBUG_LAVA_FID := (1 << 30) + 999999
## The debug flow is cut per pixel from a copy densified to this step (m).
const DEBUG_LAVA_STEP_M := 10.0
## -1 unknown, 0 no, 1 yes — the planet has procedural mountains (pack
## mountain / ridge parts, or the debug injection). Warmed on the main thread
## by warm_mountains(); the sampler only compares it.
var _has_mountains: int = -1
## Finest vertex pitch of this planet (terrain_vertex_spacing_m()), memoised
## by warm_mountains(): the floor of every mountain LOD gate, so a gameplay
## query (pitch 0 = "full detail") drops exactly the octaves the finest chunk
## drops.
var _mtn_finest_spacing: float = 0.0
## Prepared MountainRelief.Zone / Ridge lists that stand in for the pack
## (debug injection, tests). Built on the main thread, read-only afterwards.
var _mtn_override_zones: Array = []
var _mtn_override_ridges: Array = []
## Prepared VolcanoRelief.Volcano list, same rule.
var _mtn_override_volcanoes: Array = []
## Prepared RockFieldRelief.Field list, same rule.
var _mtn_override_rocks: Array = []
var _mtn_override_set: RefCounted = null
## Budget of the blocking tile prefetch under the profiled lines, in milliseconds.
const GRADE_PREFETCH_BUDGET_MS := 5000
## The baked profiles, next to terrainmodifier.pack (".pack": the export
## presets already ship that extension).
const GRADE_BAKE_FILE := "grade_profiles.pack"
## Body the line bake is published under on the tile service: its own versions, so a re-bake
## republishes it alone, not the modifier tiles it was computed from. Cut per region (LineBake,
## dataset "lines"), streamed a region at a time; an older bake is still read whole (dataset "file").
const GRADE_BAKE_BODY_SUFFIX := ".lines"
## A bake read from THIS file instead of the published one: set by tools/bake_grade_profiles.gd to
## check the file it has just written. Empty in the game, which reads only what the service serves.
var grade_bake_local_path: String = ""
## Bump when GradeProfile.compute or the height sampler changes in a way no
## fingerprint of grade_bake_key() captures: every bake is then refused.
const GRADE_BAKE_VERSION := 1

## Cached safety-net collision faces (triangle vertex array). Built once on
## first call to load_safety_mesh_faces(). See _server_load_prebaked_collision
## in PlanetTerrain — this is the always-resident backstop mesh used when a
## body sits over a chunk that isn't loaded.
var _safety_mesh_faces: PackedVector3Array = PackedVector3Array()
var _safety_mesh_tried: bool = false

## Cache of crater data extracted from recipes.  Key = "hp_nN_pP" → Array.
## Each entry is a Dictionary with keys: lon, lat, radius_m, depth_m.
var _chunk_craters: Dictionary = {}

## Cache of populate zone data from v7+ recipes.  Key = "hp_nN_pP" → Array.
## Each zone is a Dictionary with keys: biome_type, coverage, vertices, etc.
var _chunk_populate_zones: Dictionary = {}

## Cache of linear feature data from recipes.  Key = "hp_nN_pP" → Array.
## Each entry has: type, centerline, width_start_m, width_end_m, profile, etc.
var _chunk_linear_features: Dictionary = {}

## Cache of radial feature data from recipes.  Key = "hp_nN_pP" → Array.
## Each entry has: type, lon, lat, radius_m, depth_m, profile.
var _chunk_radial_features: Dictionary = {}

## ── Recipe-based terrain generation ──────────────────────────────
## Pixel resolution per edge for recipe-generated heightmaps.
var _recipe_resolution: int = 256
## Suivi LRU : id de tuile → rang d'utilisation, la tuile la moins récemment lue EN PREMIER.
##
## Remplace la liste ordonnée : son « touch » faisait un Array.find() LINÉAIRE puis un
## remove_at()/append() à chaque lecture de tuile. Inoffensif à deux tuiles ; mais le chemin
## d'échantillonnage demande une tuile par échantillon de hauteur — 1,29 million de demandes
## pour 29 tuiles distinctes sur un relevé de génération (docs/PLANET_CHUNK_STREAMING.md).
## Le dictionnaire garde l'ordre d'insertion : une lecture retire puis remet sa clé (elle passe en
## dernier), l'éviction prend la première clé. Les deux en O(1). L'éviction cherchait le rang minimum
## en parcourant tout le cache sous _cache_mutex, une fois par tuile évincée — ce qui a bloqué le
## thread principal côté tuiles modifier (_modifier_tick, preprod 2026-11-30).
var _cache_tick: Dictionary = {}
## Compteur monotone alimentant _cache_tick. Protégé par _cache_mutex comme le reste.
var _cache_seq: int = 0
## Current total cache size in bytes (for LRU eviction budget).
var _cache_bytes: int = 0
## Maximum cache budget in bytes.  1024 MB for client.
const MAX_CACHE_BYTES: int = 1024 * 1024 * 1024
## When true, never evict cached chunks (server keeps everything).
var _server_no_evict: bool = false
## When true, skip loading 8 neighbor recipes to merge craters in
## _load_recipe_heightmap.  Set when the planet has no craters at all.
var skip_neighbor_crater_merge: bool = false
## Mutex protecting _chunk_images, _cache_tick, and _cache_bytes so that
## mesh generation (WorkerThreadPool tasks) can safely read the image cache
## at the same time the main thread stores new recipe results.
var _cache_mutex: Mutex = Mutex.new()


## Altitude of the top of the atmosphere above the surface, in meters, or 0 for an
## airless body. Single reader of the profile's shell thickness, so nothing else
## has to know whether this body carries a profile at all.
func get_atmosphere_top() -> float:
	if atmosphere_profile == null:
		return 0.0
	return atmosphere_profile.atmosphere_top

## Inspector: `mining_zone_host_rock` is a plain String (that id is what MiningZone looks up in
## MineralRegistry), but a designer should pick it from the registered inert minerals rather than
## type an id whose only symptom is a silent fall back to granite's density.
func _validate_property(property: Dictionary) -> void:
	if property["name"] == "mining_zone_host_rock":
		property["hint"] = PROPERTY_HINT_ENUM
		property["hint_string"] = MineralRegistry.enum_hint(MineralRegistry.Kind.INERT)


func _get_heightmap_image() -> Image:
	if _heightmap_image == null and heightmap:
		_heightmap_image = heightmap.get_image()
	return _heightmap_image


## Enable server mode: keep all generated chunks in cache (no eviction).
func set_server_mode(enabled: bool) -> void:
	_server_no_evict = enabled


## DEPRECATED: No runtime code calls this any more.  Biome queries are now
## served from populate_zones in the v7 recipe.  Kept only for the
## has_ocean auto-detect side-effect and potential future road-adjacent use.
func _get_biome_query():
	if _biome_query == null and not _biome_query_tried and not biomes_geojson.is_empty():
		_biome_query_tried = true
		# Reconstruct path from planet_name if the default initializer produced
		# a broken path (planet_name was still "" when the var was evaluated).
		if biomes_geojson.ends_with("/_biomes.json") and not planet_name.is_empty():
			biomes_geojson = "assets/qgis/export/%s/biomes.json" % planet_name
		var bq = BiomeQuery.new()
		var path := "res://" + biomes_geojson if not biomes_geojson.begins_with("res://") else biomes_geojson
		if bq.load_geojson(path):
			_biome_query = bq
			# Auto-detect has_ocean from biome indices (works without loading tiles).
			if not has_ocean:
				for bi in bq.get_all_biome_indices():
					var bd := get_biome_by_index(bi)
					if bd and bd.is_liquid:
						has_ocean = true
						print("PlanetData: auto-set has_ocean=true (found liquid biome '%s')" % bd.biome_type)
						break
		else:
			push_warning("PlanetData: failed to load biome geojson '%s'" % path)
	return _biome_query


func get_biomemap_image() -> Image:
	if _biomemap_image == null and biomemap:
		_biomemap_image = biomemap.get_image()
		if _biomemap_image == null:
			push_warning("PlanetData: biomemap.get_image() returned null for '%s'" % planet_name)
	return _biomemap_image


# ---------------------------------------------------------------------------
# Planet JSON loader
# ---------------------------------------------------------------------------

## Load planet metadata from an exported QGIS planet JSON file.
## Overwrites radius, max_height, chunk_export_depth, and max_quadtree_depth
## with the values from the JSON so they stay in sync with the export pipeline.
## Returns true on success.
func load_from_planet_json(path: String = "") -> bool:
	if path.is_empty():
		path = planet_json
	# Fallback: if planet_json was lost or broken (e.g. format=4 serialization
	# drops non-@export vars, producing a broken default path with an empty
	# planet_name segment) but planet_name is now set, reconstruct the path.
	var broken := path.is_empty() or path.ends_with("/_planet.json") or path.find("//") >= 0
	if broken and not planet_name.is_empty():
		path = "assets/qgis/export/%s/planet.json" % planet_name
		planet_json = path
	if path.is_empty():
		return false

	var full_path := path
	if not full_path.begins_with("res://"):
		full_path = "res://" + full_path

	var fa := FileAccess.open(full_path, FileAccess.READ)
	if fa == null:
		# planet.json is the retired per-planet metadata file. Its terrain values
		# (radius / height range / nside / tile_res) now live in the chunk
		# manifest.json, applied by apply_chunk_manifest() right after this call;
		# the rest (lod distances, has_ocean, geojson paths) come from the .tscn
		# PlanetData resource. A missing file is therefore the normal case — return
		# quietly. (A present-but-broken file still warns below.)
		return false

	var json_text := fa.get_as_text()
	fa.close()

	var json := JSON.new()
	var err := json.parse(json_text)
	if err != OK:
		push_warning("PlanetData: failed to parse planet JSON '%s': %s" % [
			full_path, json.get_error_message()])
		return false

	var data: Dictionary = json.data
	if data == null or data.is_empty():
		push_warning("PlanetData: planet JSON '%s' is empty" % full_path)
		return false

	# Overwrite exported properties from JSON
	if data.has("has_ocean"):
		has_ocean = bool(data["has_ocean"])
	elif data.has("has_water"):  # legacy key
		has_ocean = bool(data["has_water"])
	if data.has("planet_name"):
		planet_name = str(data["planet_name"])
	if data.has("radius"):
		radius = float(data["radius"])
	if data.has("max_height"):
		max_height = float(data["max_height"])
	elif data.has("elevation_max"):
		# Fallback: use elevation_max directly
		max_height = float(data["elevation_max"])
	if data.has("height_offset"):
		height_offset = float(data["height_offset"])
	if data.has("chunk_export_depth"):
		chunk_export_depth = int(data["chunk_export_depth"])
	if data.has("nside"):
		export_nside = int(data["nside"])
	elif data.has("chunk_export_depth"):
		export_nside = 1 << int(data["chunk_export_depth"])
	if data.has("max_quadtree_depth"):
		max_quadtree_depth = int(data["max_quadtree_depth"])

	# LOD distances from JSON (if present)
	if data.has("lod"):
		var lod_cfg: Dictionary = data["lod"]
		if lod_cfg.has("lod0_distance"):
			lod0_distance = float(lod_cfg["lod0_distance"])
		if lod_cfg.has("lod1_distance"):
			lod1_distance = float(lod_cfg["lod1_distance"])
		if lod_cfg.has("lod2_distance"):
			lod2_distance = float(lod_cfg["lod2_distance"])

	# Auto-populate GeoJSON paths from the "files" dict if not already set.
	if data.has("files"):
		var files: Dictionary = data["files"]
		# Derive the export directory from the planet JSON path itself.
		var export_dir := full_path.get_base_dir()
		if not export_dir.ends_with("/"):
			export_dir += "/"
		# Strip the "res://" prefix so the stored path is relative like biomes_geojson.
		var rel_dir := export_dir
		if rel_dir.begins_with("res://"):
			rel_dir = rel_dir.substr(6)
		if (biomes_geojson.is_empty() or biomes_geojson.ends_with("/_biomes.json")) and files.has("biomes"):
			biomes_geojson = rel_dir + str(files["biomes"])
			print("PlanetData: auto-set biomes_geojson = '%s'" % biomes_geojson)
		# Spatial tile index: the QGIS pipeline exports "biomes_index" instead
		# of "biomes" when using tiled biome data.  Construct the expected
		# base path so BiomeQuery.load_geojson() finds the _index.json companion.
		if (biomes_geojson.is_empty() or biomes_geojson.ends_with("/_biomes.json")) \
				and files.has("biomes_index"):
			# biomes_index value is e.g. "tarsis_5_1_biomes_index.json"
			# Derive the base biomes path by stripping the "_index" suffix.
			var idx_file: String = str(files["biomes_index"])
			var base_file := idx_file.replace("_index.json", ".json")
			biomes_geojson = rel_dir + base_file
			print("PlanetData: auto-set biomes_geojson = '%s' (from biomes_index)" % biomes_geojson)

	if data.has("craters_baked") and data["craters_baked"]:
		craters_baked = true
		print("PlanetData: craters_baked = true (skip runtime crater displacement)")

	print("PlanetData: loaded planet JSON '%s' — radius=%.0f  max_height=%.1f  "
		% [full_path, radius, max_height]
		+ "chunk_export_depth=%d  export_nside=%d" % [chunk_export_depth, export_nside])
	return true
## Returns null if the recipe file doesn't exist or the chunk is empty.
## When null is returned, callers should fall back to the global heightmap.
## Recipe heightmap generation is handled asynchronously by the terrain
## system.  This method only returns already-cached Images.
## Thread-safe: may be called from WorkerThreadPool mesh tasks.
## Pyramid level a chunk of [param hp_nside] should sample: its own nside,
## clamped to the baked range [nside_min, nside_max]. For non-pyramid (legacy
## flat) exports this collapses to export_nside, preserving old behavior.
func sample_nside_for(hp_nside: int) -> int:
	if not chunk_is_pyramid:
		return export_nside
	return clampi(hp_nside, export_nside_min, export_nside)


# ── Recensement des tuiles d'élévation (phase 0 de docs/PLANET_CHUNK_STREAMING.md) ──────────────
# Combien de tuiles DISTINCTES une vraie session touche-t-elle, et à quels niveaux ? La section 3 du
# doc répond 273 tuiles / 1,07 MiB, mais par SIMULATION de _traverse et par reconstitution depuis le
# cache de meshes — jamais par mesure directe. Ce compteur est la mesure directe : c'est lui qui
# dimensionne le bundle, le budget de cache et l'egress si on passe au streaming.
#
# Écrit depuis les tâches WorkerThreadPool (load_chunk_heightmap est appelé dans generate_mesh_healpix), donc
# protégé par son propre mutex — surtout pas _cache_mutex, dont le chemin serveur (_server_no_evict)
# se passe délibérément.
static var prof_tile_requests: int = 0
## Lectures disque réelles (cache d'Images manqué) — à comparer à prof_tile_requests.
static var prof_tile_disk_reads: int = 0
## Temps total passé dans load_chunk_heightmap, imbriqué dans la phase "verts" du chunk.
static var prof_tile_usec: int = 0
## "hp_n<nside>_p<ipix>" -> nombre de demandes. Sa TAILLE est le chiffre recherché.
static var prof_tiles_seen: Dictionary = {}
## Temps de lecture de tuile CUMULÉ PAR THREAD, pour que generate_mesh_healpix puisse mesurer sa PROPRE
## part plutôt que le total global.
##
## Sans ça, la ligne clé de la phase 0 est fausse : le premier relevé client affichait
## [code]tuiles=144.4% du temps mesh[/code]. Le total global comptait aussi les lectures faites hors
## génération — 488 chunks assemblés depuis le cache disque, les requêtes de gameplay, les
## spawners — pendant que le dénominateur ne couvrait que les 3 meshes réellement générés.
## Une part relative n'a de sens que si numérateur et dénominateur parlent du même travail.
##
## generate_mesh_healpix lit ce compteur au début et à la fin de son propre thread et prend la différence :
## chaque tâche worker a son entrée, personne ne partage rien. Même modèle que les FileAccess
## par thread de [HeightPack].
static var _prof_tile_usec_by_thread: Dictionary = {}
## Nom du point d'entrée public -> nombre d'appels. Attribue les demandes de tuiles à ce qui les
## provoque : le premier run serveur a montré ~80 demandes/s ALORS QU'AUCUN chunk n'était construit,
## et sans cette ventilation on ne peut pas dire d'où elles viennent.
static var prof_sampler_calls: Dictionary = {}
static var prof_tile_mutex: Mutex = Mutex.new()


static func prof_tiles_reset() -> void:
	prof_tile_mutex.lock()
	prof_tile_requests = 0
	prof_tile_disk_reads = 0
	prof_tile_usec = 0
	prof_tiles_seen.clear()
	prof_sampler_calls.clear()
	_prof_tile_usec_by_thread.clear()
	prof_tile_mutex.unlock()


## Temps de lecture de tuile cumulé par le thread appelant. Deux relevés encadrant un travail en
## donnent le coût de tuile propre, sans compter celui des autres threads.
## Remontées d'ancêtre PROVISOIRES, par thread appelant.
##
## Une remontée n'est pas anodine de la même façon selon la raison de l'absence :
##   - tuile réellement élaguée du pack → l'ancêtre est la tuile, à SPARSE_EPSILON_M (1 m) ;
##   - tuile publiée mais pas encore téléchargée → l'ancêtre est un parent plus lisse, et
##     l'écart n'est borné par rien (35,4 m mesurés sur tarsis_3).
## Seul le second cas est compté ici. Il sert à REFUSER la mise en cache disque de la
## géométrie qui en découle : sans ce refus, une surface bâtie sur une supposition devient
## indiscernable d'une surface correcte, et le fait pour toujours.
## Par thread parce que les chunks se construisent sur WorkerThreadPool, un par tâche.
## Volontairement des membres D'INSTANCE, pas des statiques : planet_data.gd appelle déjà
## PlanetChunk._query_zones_at_direction(), donc un appel statique en sens inverse ferme un
## cycle de résolution entre les deux classes — l'éditeur rend alors un PlanetChunk réduit à
## un GDScript nu ("Nonexistent function 'snap_to_f32' in base 'GDScript'"). Passer par
## l'instance `data`, que les deux générateurs reçoivent déjà, n'a pas ce problème.
var _climb_by_thread: Dictionary = {}
var _climb_mutex: Mutex = Mutex.new()
## "nside/ipix" -> la remontée depuis cette tuile est-elle une supposition ? Voir
## [method _climb_is_guess]. Par instance : la carte de présence appartient au corps.
var _presence_guess: Dictionary = {}


## La remontée depuis (nside, ipix) est-elle une SUPPOSITION plutôt qu'un élagage voulu ?
##
## Mémoïsé : sur un pack creux à 69,5 % la remontée est le cas NORMAL, donc ce test tombe
## sur le chemin chaud, une fois par sommet. Or la carte de présence est immuable pour une
## version de données — un tuple (nside, ipix) donne toujours la même réponse. Le memo
## ramène des milliers d'appels par chunk à un par tuile, soit ~9.
func _climb_is_guess(nside: int, ipix: int) -> bool:
	if remote_source == null:
		return false
	var key := "%d/%d" % [nside, ipix]
	_climb_mutex.lock()
	var hit: Variant = _presence_guess.get(key)
	_climb_mutex.unlock()
	if hit != null:
		return bool(hit)
	# Hors du verrou : presence_of prend le sien, et peut mettre une carte de shard en
	# file. Deux threads qui se croisent ici calculent la même valeur — sans conséquence.
	#
	# Toute la chaîne, pas le seul niveau demandé : une tuile élaguée dont le parent
	# publié n'est pas encore téléchargé fait remonter le sampler jusqu'au plancher, et
	# ce relief-là n'a rien d'une reconstruction au mètre (voir
	# TileResidency.tile_available). La remontée n'est légitime que si le plus fin
	# ancêtre PUBLIÉ est celui qu'on lit, c'est-à-dire s'il est sur disque.
	var state: int = TileResidency.finest_published_ancestor_state(self, ipix, nside)
	if state == TileResidency.PUBLISHED_UNKNOWN or state == TileResidency.PUBLISHED_ABSENT:
		# On ne SAIT pas encore (carte de shard en route) ou la tuile arrive : on suppose
		# le pire pour cette géométrie-ci — mais on ne le mémoïse SURTOUT pas. Figer un
		# « inconnu » interdirait pour toujours de cacher les tuiles réellement élaguées
		# de ce shard, c'est-à-dire la majorité d'un pack creux.
		return true
	var guess: bool = state != TileResidency.PUBLISHED_PRESENT
	_climb_mutex.lock()
	_presence_guess[key] = guess
	_climb_mutex.unlock()
	return guess


## Compte une remontée provisoire pour le thread courant.
func climb_mark() -> void:
	var tid := OS.get_thread_caller_id()
	_climb_mutex.lock()
	_climb_by_thread[tid] = int(_climb_by_thread.get(tid, 0)) + 1
	_climb_mutex.unlock()


## Remontées provisoires comptées pour le thread courant depuis le dernier climb_reset().
func climb_count() -> int:
	_climb_mutex.lock()
	var v: int = int(_climb_by_thread.get(OS.get_thread_caller_id(), 0))
	_climb_mutex.unlock()
	return v


## Remet à zéro le compteur du thread courant. À appeler avant de bâtir une géométrie.
func climb_reset() -> void:
	_climb_mutex.lock()
	_climb_by_thread[OS.get_thread_caller_id()] = 0
	_climb_mutex.unlock()


static func prof_thread_tile_usec() -> int:
	prof_tile_mutex.lock()
	var v: int = int(_prof_tile_usec_by_thread.get(OS.get_thread_caller_id(), 0))
	prof_tile_mutex.unlock()
	return v


## Compte un appel à un point d'entrée d'échantillonnage. Appelé depuis des tâches worker,
## donc sous le même mutex que le recensement de tuiles.
static func _prof_count_sampler(entry: String) -> void:
	prof_tile_mutex.lock()
	prof_sampler_calls[entry] = int(prof_sampler_calls.get(entry, 0)) + 1
	prof_tile_mutex.unlock()


## Cadre d'échantillonnage d'un chunk : tout ce qui ne dépend que de la TUILE, résolu au
## premier accès et gardé jusqu'à la fin du chunk.
##
## Un chunk lit sa propre tuile, et par ses sommets de bord celles qui la touchent : neuf au
## plus, contre 5 445 échantillons. Sans ce cadre, chaque échantillon refaisait la position
## dans la face et surtout get_neighbors_nest(), et un sommet de bord qui bascule sur la
## tuile voisine repartait SANS aucun précalcul — mesuré à 120 µs contre 32 pour un sommet
## intérieur, soit 31 % du coût d'échantillonnage du chunk pour 12 % des échantillons.
##
## Le cadre mémorise aussi les tableaux de floats. Il fige donc les tuiles pour la durée du
## chunk : si une autre tâche recharge une tuile pendant la construction, ce chunk termine
## sur celle qu'il a commencé à lire. C'est voulu — un chunk bâti moitié sur l'ancienne
## tuile, moitié sur la nouvelle, aurait une couture au milieu.
class TileFrame:
	extends RefCounted

	## Positions dans une entrée. Un Array indexé par des littéraux, pas un Dictionary ni des
	## constantes nommées : ce chemin est parcouru des dizaines de milliers de fois par chunk
	## et chaque résolution de nom s'y voit.
	##   0 floats · 1 face · 2 position dans la face · 3 voisines
	var _data: Resource
	## id de tuile -> entrée
	var _entries: Dictionary = {}
	## Mountain features of the chunk this frame serves (prepare_mountain_frame):
	## MountainRelief.Zone and Ridge lists. While mtn_ready is false the sampler
	## looks them up per direction instead.
	var mtn: Array = []
	var rdg: Array = []
	## VolcanoRelief.Volcano list, summed after the zones and ridges.
	var vol: Array = []
	## RockFieldRelief.Field list, laid over the three above (Rock()).
	var rck: Array = []
	## MountainSetNative of the lists (null → GDScript path).
	var mtn_set: RefCounted = null
	var mtn_ready := false
	## TileFrameNative (the sampler's hot path in C#), null without a usable assembly or with use_native
	## off. native_ok: decided once per frame, not per sample (rule: PlanetData._native_frame_ok).
	var native: RefCounted = null
	var native_ok := false
	## Pruned tile -> [ancestor Vector2i(ipix, nside), guess], once per frame: a climb probes the disk at
	## every level (misses are not cached) — 0.6 to 1 s of tile reads a chunk when done per sample.
	var climbs: Dictionary = {}
	## The tiles met here with no data though they are on their way (TileResidency.on_its_way), as Vector2i(ipix, nside):
	## what was read beside them is provisional.
	var awaited: Array[Vector2i] = []
	## The crack carve of this chunk (CrackCarve.prepare_frame): POI subset, and the zone
	## rule over export tile crack_zone_ipix — 1 carved, -1 looked up per direction (C#: SetCrackZones).
	var crack_pois: Array = []
	var crack_zone := -1
	var crack_zone_ipix := -1
	var crack_zone_nside := 0
	var crack_ready := false
	static var use_native := true
	static var _native_tried := false
	static var _native_script: Script = null
	## The order TileFrameNative reads a tile's neighbours in.
	const NEIGHBOUR_ORDER: Array[String] = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]

	func _init(data: Resource) -> void:
		_data = data
		if use_native and native_available():
			native = _native_script.new()
			native.Configure(data.max_height, data.height_offset, data.terrain_exaggeration,
					data.radius)
			native.SetCracks(data.corundum_default_biome, data.crack_spacing_m, data.crack_width_m,
					data.crack_depth_m, data._has_mountains == 1, data.crack_mountain_fade_m,
					data.crack_noise().native)
			if data._dune_native != null:
				native.SetDunes(data._dune_native)
			if data._shore_native != null:
				native.SetShores(data._shore_native)
			if data._shore_on:
				native.SetShore(data._shore_k, data._shore_sea)
			if data._cy_tiles != null:
				native.SetCanyonTiles(data._cy_tiles)
			if data._river_native != null:
				native.SetRivers(data._river_native)
			native_ok = data._native_frame_ok(self)

	## Loaded lazily: without the assembly, the GDScript path (as MountainRelief's twins do).
	static func native_available() -> bool:
		if not _native_tried:
			_native_tried = true
			_native_script = NativeScript.load_usable("res://scenes/planet/native/TileFrameNative.cs",
					["Configure", "SetMountains", "SetCracks", "SetCrackFrame", "SetCrackZones", "AddTile",
					"Redirect", "Sample", "SampleBoundary", "Sample4", "SetNormalRelief", "SetNormalGrade", "Normals",
					"NormalsServed", "SetVertZones", "SetVertRoads", "SetVertStitch", "SetVertGrade", "SetVertPads",
					"VertsBegin", "VertsRun", "VertsDir", "VertsResult", "VertsForCollision", "VertsCollision",
					"SetDunes",
					"SetCanyonTiles", "SetShores", "SetShore", "ShoreDistance", "SetRivers"])
		return _native_script != null

	## Tout ce qui ne dépend que de la tuile, calculé au premier accès.
	##
	## Les voisines sont calculées ici même pour une tuile lue seulement par le mélange de
	## bord, qui n'en a pas besoin : neuf tuiles par chunk au plus, contre un test par
	## échantillon si on les rendait paresseuses.
	func entry(ipix: int, nside: int) -> Array:
		# Même identifiant que le cache de PlanetData (_tile_id), écrit ici plutôt qu'appelé :
		# un appel statique par échantillon pour un décalage et un « ou ».
		var id := (nside << 32) | ipix
		var hit: Variant = _entries.get(id)
		if hit != null:
			return hit
		var npface := nside * nside
		@warning_ignore("integer_division")
		var made := [_data.load_chunk_floats(ipix, nside), ipix / npface,
				HEALPix.nest2xy(ipix % npface), HEALPix.get_neighbors_nest(nside, ipix)]
		_entries[id] = made
		if (made[0] as PackedFloat32Array).is_empty() and TileResidency.on_its_way(_data, ipix, nside):
			# Within half a texel of its border a tile is blended with the one across: missing, its own edge stood in
			# for it without a word, up to 1.3 m off on tarsis_3's railways, and not the same on each machine.
			awaited.append(Vector2i(ipix, nside))
			_data.climb_mark()
		if native != null:
			var neighbours := PackedInt64Array()
			var by_side: Dictionary = made[3]
			for side: String in NEIGHBOUR_ORDER:
				neighbours.append(int(by_side.get(side, -1)))
			var xy: Vector2i = made[2]
			native.AddTile(id, made[0], made[1], xy.x, xy.y, neighbours)
		return made

	func floats(ipix: int, nside: int) -> PackedFloat32Array:
		return entry(ipix, nside)[0]


## Cadre d'échantillonnage neuf, à garder le temps d'un chunk et à jeter avec lui.
func make_tile_frame() -> TileFrame:
	return TileFrame.new(self)


## May the frame's C# half answer? Only with the mountains it holds — summed in C#, or none. (Nor under
## the profiling rig, which counts in the GDScript path: the callers check that, it changes at run time.)
func _native_frame_ok(frame: TileFrame) -> bool:
	if frame.native == null:
		return false
	if _dunes_on and _dune_native == null:
		return false  # dunes without their C# twin (DuneRelief.use_native off): the GDScript adds them
	if _has_mountains != 1:
		return true
	return frame.mtn_ready and (frame.mtn_set != null
			or (frame.mtn.is_empty() and frame.rdg.is_empty() and frame.vol.is_empty()
			and frame.rck.is_empty()))


## Identifiant de tuile, pour les dictionnaires du cache.
##
## Les caches étaient indexés par la chaîne "hp_n<nside>_p<ipix>", reformatée à CHAQUE
## demande de tuile — soit une allocation et un formatage par échantillon de hauteur.
## Un entier porte la même information sans rien allouer : ipix tient sur 30 bits au plus
## (12·nside², nside ≤ 8192) et nside sur les bits hauts.
static func _tile_id(ipix: int, nside: int) -> int:
	return (nside << 32) | ipix


## Même identifiant, depuis la clé textuelle de l'API publique ("hp_n<nside>_p<ipix>").
## Les points d'entrée par clé (store_chunk_image, is_chunk_cached, invalidate_chunk_cache)
## sont froids — une fois par tuile, pas une fois par échantillon — donc l'analyse y est
## sans conséquence.
static func _tile_id_from_key(key: String) -> int:
	var p := key.find("_p")
	if not key.begins_with("hp_n") or p < 0:
		push_error("[PlanetData] clé de tuile inattendue: '%s'" % key)
		# Espace d'identifiants disjoint : jamais confondu avec un (ipix, nside) réel.
		return -absi(key.hash())
	return _tile_id(key.substr(p + 2).to_int(), key.substr(4, p - 4).to_int())


## Load the .r32 tile (ipix) at pyramid level [param nside]. nside <= 0 means
## "finest" (export_nside), which is what every legacy caller gets by default.
##
## Enveloppe de mesure : quand le rig est éteint (le cas normal) c'est un test booléen puis
## l'appel direct, donc le chemin chaud est inchangé.
func load_chunk_heightmap(ipix: int, nside: int = -1) -> Image:
	if not PropNet.prof_on:
		return _load_chunk_heightmap_impl(ipix, nside)
	var _t0 := Time.get_ticks_usec()
	var img := _load_chunk_heightmap_impl(ipix, nside)
	var _spent := Time.get_ticks_usec() - _t0
	var _key := "hp_n%d_p%d" % [nside if nside > 0 else export_nside, ipix]
	prof_tile_mutex.lock()
	prof_tile_requests += 1
	prof_tile_usec += _spent
	prof_tiles_seen[_key] = int(prof_tiles_seen.get(_key, 0)) + 1
	var _tid := OS.get_thread_caller_id()
	_prof_tile_usec_by_thread[_tid] = int(_prof_tile_usec_by_thread.get(_tid, 0)) + _spent
	prof_tile_mutex.unlock()
	return img


## Le pack d'élévation omet-il des tuiles ? Faux pour tout pack dense (v1, ou v2 non
## creux), auquel cas aucun appelant ne paie la remontée de niveau.
func pack_is_sparse() -> bool:
	# Une source distante implique la remontée de niveau : l'arborescence publiée vient
	# d'un pack qui peut être creux, et sans pack local il n'y a personne pour le dire.
	# Sans source, aucune tuile du tout : rien à remonter. Le jeu ne lit plus de heights.pack
	# local (HTTP uniquement, cache disque compris).
	return remote_source != null


## Plus fin ancêtre de (ipix, nside) dont la tuile est réellement stockée, en
## Vector2i(ipix, nside) ; (-1, -1) si aucun. En NESTED, le parent d'une tuile est
## simplement ipix >> 2 au niveau nside >> 1.
func _finest_present_ancestor(ipix: int, nside: int) -> Vector2i:
	var cur_ip := ipix
	var cur_ns := nside
	while cur_ns > export_nside_min:
		cur_ns >>= 1
		cur_ip >>= 2
		if not load_chunk_floats(cur_ip, cur_ns).is_empty():
			return Vector2i(cur_ip, cur_ns)
	return Vector2i(-1, -1)


## Une hauteur est-elle disponible pour cette tuile, directement ou via un ancêtre ?
##
## Sur un pack creux, une tuile absente est normale et non une anomalie : le garde qui
## refuse de mettre un mesh en cache quand sa tuile manquait doit donc accepter ce cas,
## sinon plus aucun chunk ne serait jamais mis en cache.
func has_usable_tile(ipix: int, nside: int = -1) -> bool:
	var ns := nside if nside > 0 else export_nside
	if not load_chunk_floats(ipix, ns).is_empty():
		return true
	return pack_is_sparse() and _finest_present_ancestor(ipix, ns).y > 0


## Tuile décodée en float32, pour le chemin d'échantillonnage chaud.
##
## Miroir exact de load_chunk_heightmap (même clé, même verrou, même « touch » LRU, même
## chargement paresseux) mais rendant les floats plutôt que l'Image : le noyau bilinéaire les
## indexe directement au lieu d'appeler get_pixel(), qui construit une Color par texel.
## Une seule prise de verrou sur le chemin chaud, comme avant.
## Décode une tuile en float32, quel que soit son format d'Image.
##
## Les tuiles du pack sont en FORMAT_RF et leurs octets SONT déjà les float32 : la
## conversion est alors une simple réinterprétation. Mais le chemin recipe
## (store_chunk_image) et les tuiles synthétiques des tests peuvent arriver dans un autre
## format, où get_data() n'est pas un multiple de 4 octets — `to_float32_array()` échoue
## alors en silence sur « size % sizeof(float) » et rend un tableau vide, c'est-à-dire un
## terrain plat. Ces formats-là sont décodés texel par texel, UNE fois à l'insertion,
## plutôt qu'à chaque échantillon comme avant.
## Côté d'une tuile carrée à partir du nombre de texels, ou -1 si elle ne l'est pas.
## Les tuiles HEALPix sont carrées par construction (_read_r32_tile en produit res × res) ;
## le contrôle est là pour que le cas contraire retombe sur la carte globale plutôt que de
## lire hors des bornes.
static func _tile_side(floats: PackedFloat32Array) -> int:
	var n := floats.size()
	if n <= 0:
		return -1
	var side := int(round(sqrt(float(n))))
	return side if side * side == n else -1


static func _decode_tile_floats(img: Image) -> PackedFloat32Array:
	if img.get_format() == Image.FORMAT_RF:
		return img.get_data().to_float32_array()
	var w := img.get_width()
	var h := img.get_height()
	var out := PackedFloat32Array()
	out.resize(w * h)
	for y in h:
		for x in w:
			out[y * w + x] = img.get_pixel(x, y).r
	return out


func load_chunk_floats(ipix: int, nside: int = -1) -> PackedFloat32Array:
	if not PropNet.prof_on:
		return _load_chunk_floats_impl(ipix, nside)
	# Même enveloppe de mesure que load_chunk_heightmap. La première version ne recopiait
	# que les COMPTEURS et pas le chronomètre : déplacer le chemin chaud ici faisait
	# tomber la ligne "tuiles=" à 0,2 % du temps mesh, ce qui ressemblait à un gain alors
	# que le temps était seulement devenu invisible (fondu dans "échantillons").
	var t0 := Time.get_ticks_usec()
	var out := _load_chunk_floats_impl(ipix, nside)
	var spent := Time.get_ticks_usec() - t0
	var key := "hp_n%d_p%d" % [nside if nside > 0 else export_nside, ipix]
	prof_tile_mutex.lock()
	prof_tile_requests += 1
	prof_tile_usec += spent
	prof_tiles_seen[key] = int(prof_tiles_seen.get(key, 0)) + 1
	var tid := OS.get_thread_caller_id()
	_prof_tile_usec_by_thread[tid] = int(_prof_tile_usec_by_thread.get(tid, 0)) + spent
	prof_tile_mutex.unlock()
	return out


## Is this tile here, in memory or in the disk cache? Unlike [method load_chunk_floats] it reads no file: opening,
## checking and unpacking one takes milliseconds, which the build's worker can pay and the main thread cannot.
func tile_on_hand(ipix: int, nside: int) -> bool:
	_cache_mutex.lock()
	var held := _chunk_floats.has(_tile_id(ipix, nside))
	_cache_mutex.unlock()
	return held or (chunk_heightmaps_dir != "" and remote_source != null and remote_source.on_disk(nside, ipix))


func _load_chunk_floats_impl(ipix: int, nside: int = -1) -> PackedFloat32Array:
	var ns := nside if nside > 0 else export_nside
	var id := _tile_id(ipix, ns)

	# The server reads under the lock too: with streamed tiles its cache fills while other threads read it.
	_cache_mutex.lock()
	var cached: Variant = _chunk_floats.get(id)
	if cached != null:
		if not _server_no_evict:
			_cache_seq += 1
			_cache_tick.erase(id)  # to the end of the order: the most recently read
			_cache_tick[id] = _cache_seq
		_cache_mutex.unlock()
		return cached
	_cache_mutex.unlock()

	if chunk_heightmaps_dir != "" and _file_load_and_cache(ipix, ns) != null:
		_cache_mutex.lock()
		var loaded: PackedFloat32Array = _chunk_floats.get(id, PackedFloat32Array())
		_cache_mutex.unlock()
		return loaded
	return PackedFloat32Array()


func _load_chunk_heightmap_impl(ipix: int, nside: int = -1) -> Image:
	var ns := nside if nside > 0 else export_nside
	var id := _tile_id(ipix, ns)
	# Server fast path: nothing is evicted, skip the LRU.
	if _server_no_evict:
		_cache_mutex.lock()
		var cached := _chunk_images.get(id) as Image
		_cache_mutex.unlock()
		if cached != null:
			return cached
		# File mode: lazily load the exported tile (thread-safe via mutex).
		if chunk_heightmaps_dir != "":
			return _file_load_and_cache(ipix, ns)
		return null
	_cache_mutex.lock()
	var result := _chunk_images.get(id) as Image
	if result != null:
		# LRU touch: la clé repasse en dernier, pas de parcours de liste.
		_cache_seq += 1
		_cache_tick.erase(id)  # to the end of the order: the most recently read
		_cache_tick[id] = _cache_seq
		_cache_mutex.unlock()
		return result
	_cache_mutex.unlock()
	# File mode: load the per-chunk elevation tile (.r32) directly from disk.
	if chunk_heightmaps_dir != "":
		return _file_load_and_cache(ipix, ns)
	# Not cached yet — return null so callers fall back to global heightmap.
	# The async recipe pipeline in PlanetTerrain will generate and cache it.
	return null


## Load a per-chunk elevation tile (.r32) and insert it into the image cache.
## Thread-safe; safe to call from WorkerThreadPool mesh/collision tasks.
## Returns null if the tile is missing/malformed (caller falls back to global).
func _file_load_and_cache(ipix: int, nside: int) -> Image:
	var img := _read_r32_tile(ipix, nside)
	if img == null:
		return null
	# Compté APRÈS la réussite : placé avant, il comptait aussi les tentatives sur une
	# tuile inexistante, et un serveur sans pack affichait « 28 937 lectures disque »
	# alors qu'aucune I/O n'avait eu lieu.
	if PropNet.prof_on:
		prof_tile_mutex.lock()
		prof_tile_disk_reads += 1
		prof_tile_mutex.unlock()
	var id := _tile_id(ipix, nside)
	_cache_mutex.lock()
	# Another thread may have loaded the same tile while we read from disk.
	var existing := _chunk_images.get(id) as Image
	if existing != null:
		_cache_mutex.unlock()
		return existing
	_chunk_images[id] = img
	_chunk_floats[id] = _decode_tile_floats(img)
	_cache_seq += 1
	_cache_tick.erase(id)  # to the end of the order: the most recently read
	_cache_tick[id] = _cache_seq
	_cache_bytes += img.get_width() * img.get_height() * 4
	_cache_mutex.unlock()
	if not _server_no_evict:
		_evict_lru()
	return img


## The chunk manifest, as applied by apply_chunk_manifest(). Kept so the pack
## openers can honour the file-name fields it carries.
var _chunk_manifest: Dictionary = {}
var _loose_manifest_tried: bool = false
var _loose_manifest_cache: Dictionary = {}


## The LOOSE manifest.json, read at most once.
##
## Separate from _chunk_manifest because of an ordering knot: heights.pack
## embeds a copy of the manifest and is opened BEFORE apply_chunk_manifest()
## parses it (that copy is the fallback when the loose file is missing). So the
## name of the pack cannot come from the embedded manifest — that would require
## opening the pack to learn what to open. Only the loose file can break the
## cycle; without it the default name is the only way to bootstrap.
func _loose_manifest() -> Dictionary:
	if _loose_manifest_tried:
		return _loose_manifest_cache
	_loose_manifest_tried = true
	var path := _chunk_base_path() + "/manifest.json"
	if FileAccess.file_exists(path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if typeof(parsed) == TYPE_DICTIONARY:
			_loose_manifest_cache = parsed
	return _loose_manifest_cache


## Name of a pack file declared by the manifest, or [param fallback].
func _manifest_file(key: String, fallback: String) -> String:
	var name: String = _chunk_manifest.get(key, "")
	if name == "":
		name = _loose_manifest().get(key, "")
	return name if name != "" else fallback


## chunk_heightmaps_dir resolved to an absolute res://-style base path.
func _chunk_base_path() -> String:
	var base := chunk_heightmaps_dir
	if not base.begins_with("res://") and not base.begins_with("user://") \
			and not base.begins_with("/"):
		base = "res://" + base
	return base


## Open chunk_heightmaps_dir/terrainmodifier.pack once (thread-safe, idempotent).
## Returns the open pack, or null when the planet has no modifier data — in
## which case every accessor below degrades to the pre-pack behaviour.
## Hook this planet to the tile service, the only place its tiles come from: the elevation source
## (unless one is set already — a probe's own, a test's fake) and the streamed modifiers. For
## everything that prepares a PlanetData outside PlanetTerrain (star map, tools, probes); a
## blocking first call, never from a unit test that must stay off the network. True with a source.
func connect_tile_service() -> bool:
	if remote_source == null and chunk_heightmaps_dir != "":
		remote_source = RemoteTileSource.for_planet(planet_name)
	attach_remote_modifiers()
	return remote_source != null


## Stream the modifiers from the tile service — the only place they are read from: a local
## terrainmodifier.pack (a developer who just exported) is ignored, publish it to see it
## (publish_tiles.py, channel unstable). Called by PlanetTerrain BEFORE anything reads the pack (its
## cache key does); blocking the first time (RemoteModifierPack.shared_for).
func attach_remote_modifiers() -> void:
	if not use_modifier_pack or chunk_heightmaps_dir == "" or _modifier_pack_tried:
		return
	remote_modifiers = RemoteModifierPack.shared_for(planet_name)


func _ensure_modifier_pack():
	if _modifier_pack_tried:
		return _modifier_pack
	_modifier_pack_mutex.lock()
	if not _modifier_pack_tried:
		if use_modifier_pack and chunk_heightmaps_dir != "":
			var pack = remote_modifiers
			var path := ""
			if pack != null:
				path = pack.get_path()
			else:
				push_warning("[PlanetData] '%s': no tile service serves its modifiers " % planet_name
						+ "(body %s%s) — roads, craters, rivers and biome overlays will be "
						% [planet_name, RemoteModifierPack.SUFFIX]
						+ "absent. Publish the linked pack with tools/planettech/publish/publish_tiles.py.")
			if pack != null:
				prepare_rivers()  # the dry plains of its tiles give way to them
				pack.water = _river_native
				_modifier_pack = pack
				var caps: Dictionary = pack.get_manifest().get("kind_max_nside", {})
				var road_cap := int(caps.get("road", 0))
				var quadtree_nside := 1 << max_quadtree_depth
				# The invariant the partitioning rests on: chunks finer than the
				# deepest baked road level would share an ancestor tile, and a
				# shared tile means two chunks extruding the same road.
				if road_cap > 0 and road_cap < quadtree_nside:
					push_warning("[PlanetData] %s bakes roads only to n%d but "
							% [path, road_cap]
							+ "max_quadtree_depth=%d needs n%d — deep chunks will "
							% [max_quadtree_depth, quadtree_nside]
							+ "clip at runtime. Re-export roads.")
				# The pack's along-metres, degree half-widths and buffers were
				# all measured with the radius its exporter had — the QGIS
				# project variable `planet_radius_m`. Against another radius
				# every length along a line is off by the ratio (tarsis_3: a
				# road part at 5 875 km on a 6 356 km planet, 7.6 %). The
				# rail modules size themselves by the true metric (see
				# GradeGeom.frame_at), the rest does not: re-export.
				var pack_radius := float(pack.get_manifest().get("radius", 0.0))
				if pack_radius > 0.0 and radius > 0.0 \
						and absf(pack_radius - radius) > 0.001 * radius:
					push_error("[PlanetData] '%s': terrainmodifier.pack was exported for a "
							% planet_name
							+ "planet radius of %.0f m but this planet's radius is %.0f m "
							% [pack_radius, radius]
							+ "(%.1f %% off): every along-line length in it is wrong. Set the "
							% (100.0 * absf(pack_radius - radius) / radius)
							+ "QGIS project variable planet_radius_m to %.0f and re-run "
							% radius
							+ "export_roads.py / export_biomes.py (they relink the pack).")
				print("[PlanetData] terrainmodifier.pack opened: %s (levels %s)"
						% [path, str(pack.get_levels())])
		# Last, the pack already in place: the test above the lock is read without it, and a thread that
		# found this true before the pack was set took null for "this planet has none" -- a chunk built
		# without its roads, craters and caves.
		_modifier_pack_tried = true
	_modifier_pack_mutex.unlock()
	return _modifier_pack


## The open modifier pack, or null when this planet has none.
func get_modifier_pack():
	return _ensure_modifier_pack()


## Deepest baked nside for [param kind] (a ModifierPack.KIND_* constant).
## Falls back to export_nside so callers behave sanely without a pack.
func modifier_max_nside_for(kind: int) -> int:
	var pack = _ensure_modifier_pack()
	if pack == null:
		return export_nside
	var cap: int = pack.max_nside_for_kind(kind)
	return cap if cap > 0 else export_nside


## Decoded modifier tile for [param ipix] at pyramid level [param nside].
## Returns {} when the pack is absent or the tile holds nothing.
##
## Follows _file_load_and_cache()'s pattern: check the cache under the lock,
## DECODE OUTSIDE IT (decoding is the expensive part and decode_tile() is pure),
## then re-check and insert — another worker thread may have decoded the same
## tile meanwhile.
## Is the modifier-pack tile (nside, ipix) decoded already (get_chunk_modifiers answers at once)? From any thread.
func has_decoded_modifier_tile(nside: int, ipix: int) -> bool:
	_modifier_mutex.lock()
	var hit := _modifier_tiles.has("mp_n%d_p%d" % [nside, ipix])
	_modifier_mutex.unlock()
	return hit


## The pinned tiles ([constant MODIFIER_PIN_NSIDE]) of a pack on this machine that are not decoded yet, as
## Vector2i(nside, ipix): what a terrain decodes on workers when it starts, so that the first chunk needing one
## does not decode it on the main thread. Of a streamed pack, only the floor levels, which are downloaded whole
## before the planet shows: asking for another tile would queue its download.
func pinned_modifier_tiles_to_warm() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var pack = _ensure_modifier_pack()
	if pack == null:
		return out
	var streamed_max: int = int(pack.source.floor_nside_max) if pack.is_streamed() and pack.source != null else -1
	for level: int in pack.get_levels():
		if level > MODIFIER_PIN_NSIDE or (pack.is_streamed() and level > streamed_max):
			continue
		for ip in 12 * level * level:
			if pack.has_tile(level, ip) and not has_decoded_modifier_tile(level, ip):
				out.append(Vector2i(level, ip))
	return out


func get_chunk_modifiers(nside: int, ipix: int) -> Dictionary:
	var pack = _ensure_modifier_pack()
	if pack == null:
		return {}
	var key := "mp_n%d_p%d" % [nside, ipix]
	_modifier_mutex.lock()
	var hit: Variant = _modifier_tiles.get(key)
	if hit != null:
		if not _server_no_evict and nside > MODIFIER_PIN_NSIDE:
			_modifier_seq += 1
			_modifier_tick.erase(key)  # to the end of the order: the most recently read
			_modifier_tick[key] = _modifier_seq
		_modifier_mutex.unlock()
		return hit
	_modifier_mutex.unlock()

	var raw: PackedByteArray = pack.read_tile(nside, ipix)
	if raw.is_empty():
		if pack.is_to_come(nside, ipix):
			climb_mark()  # what is made without it is not kept, as beside a missing elevation tile
		return {}
	# The canyon lines only for a body that carves them (prepare_pack_canyons): the mask is set before any chunk.
	var mask: int = ModifierPack.MASK_ALL | (ModifierPack.MASK_CANYON | ModifierPack.MASK_CLIFF if _cy_tiles != null else 0)
	var decoded: Dictionary = pack.decode_tile(raw, radius * PI / 180.0, mask)
	# Still this thread's alone: the derived fields the mesh tasks would otherwise insert
	# into the shared copy (see PlanetChunk.prepare_linear_zone).
	for zone: Dictionary in decoded.get("linear_features", []):
		PlanetChunk.prepare_linear_zone(zone, radius)
	for zone: Dictionary in decoded.get("populate_zones", []):
		PlanetChunk.index_populate_zone(zone)

	_modifier_mutex.lock()
	var again: Variant = _modifier_tiles.get(key)
	if again != null:
		_modifier_mutex.unlock()
		return again
	_modifier_tiles[key] = decoded
	if nside > MODIFIER_PIN_NSIDE:  # a pinned tile is in no eviction order and in no budget
		_modifier_seq += 1
		_modifier_tick[key] = _modifier_seq
		_modifier_bytes += int(decoded.get("_raw_bytes", 0)) * MODIFIER_DECODE_BLOAT
	_modifier_mutex.unlock()
	if not _server_no_evict:
		_evict_modifier_lru()
	return decoded


func _evict_modifier_lru() -> void:
	if _server_no_evict:
		return
	_modifier_mutex.lock()
	while _modifier_bytes > MAX_MODIFIER_CACHE_BYTES and not _modifier_tick.is_empty():
		# The first key is the least recently read tile (a read moves its key to the end).
		var oldest := ""
		for k: String in _modifier_tick:
			oldest = k
			break
		_modifier_tick.erase(oldest)
		var gone: Variant = _modifier_tiles.get(oldest)
		if gone != null:
			_modifier_bytes -= int((gone as Dictionary).get("_raw_bytes", 0)) \
					* MODIFIER_DECODE_BLOAT
			_modifier_tiles.erase(oldest)
	if _modifier_bytes < 0:
		_modifier_bytes = 0
	_modifier_mutex.unlock()


func clear_modifier_cache() -> void:
	_modifier_mutex.lock()
	_modifier_tiles.clear()
	_populate_merged.clear()
	_modifier_tick.clear()
	_modifier_bytes = 0
	_modifier_mutex.unlock()


## Read and decode a raw float32 (.r32) tile for [param ipix] into a FORMAT_RF
## Image. Tiles are normalized [0,1]; sample_height_for_direction() converts the
## sample to metres via height_offset + value*max_height.
## Tiles come ONLY from the tile service, through its disk cache
## (remote_source.take(), never the network): no local heights.pack is read, even
## when one sits in chunk_heightmaps_dir. Without a source a planet has no
## elevation tiles and callers fall back to the global heightmap.
func _read_r32_tile(ipix: int, nside: int = -1) -> Image:
	var ns := nside if nside > 0 else export_nside
	var res := chunk_heightmap_res
	var expected := res * res * 4
	var bytes := PackedByteArray()
	if remote_source != null:
		# Repli sur ce qui a déjà été téléchargé. take() ne touche pas au réseau.
		var raw := remote_source.take(ns, ipix)
		if not raw.is_empty():
			# L'encodage se déduit de la taille : la charge utile publiée est la copie
			# exacte des octets du pack source, donc u16 ou float32 selon ce dernier.
			bytes = HeightPack.widen_u16(raw, res) if raw.size() == res * res * 2 else raw
	if bytes.is_empty():
		return null
	if bytes.size() != expected:
		if not _chunk_format_logged:
			push_warning("[PlanetData] r32 tile n%d/f%d: size %d != expected %d (res=%d)"
					% [ns, ipix, bytes.size(), expected, res])
			_chunk_format_logged = true
		return null
	return Image.create_from_data(res, res, false, Image.FORMAT_RF, bytes)


const MANIFEST_FILE := "manifest.json"


## The manifest of map [param version] in [param dir]: its own, manifest_<data_version>.json, kept beside the newest for as
## long as a channel serves a map of another scale; else manifest.json. Read with the wrong one, heights of 0 to 1 000 m
## came out 17 km high.
static func manifest_path(dir: String, version: String) -> String:
	var own := "%s/manifest_%s.json" % [dir, version]
	return own if version != "" and FileAccess.file_exists(own) else dir + "/" + MANIFEST_FILE


## Load chunk_heightmaps_dir/manifest.json (written by export_elevation.py; [method manifest_path]) and
## apply radius, export N_side, tile resolution, and the height normalization
## range (height_offset / max_height) so they match the exporter exactly.
## Call once after chunk_heightmaps_dir is set (PlanetTerrain.initialize does).
## Returns true on success; false if file-mode is off or the manifest is missing.
func apply_chunk_manifest() -> bool:
	if chunk_heightmaps_dir == "":
		return false
	# The manifest is the ONE local file still read: a small versioned descriptor (radius,
	# nside, tile_res) needed before the tile service is even contacted. The tiles
	# themselves only come from the service (see _read_r32_tile).
	var path := manifest_path(_chunk_base_path(), remote_source.version if remote_source != null else "")
	var data: Variant
	if FileAccess.file_exists(path):
		data = JSON.parse_string(FileAccess.get_file_as_string(path))
	else:
		push_warning("[PlanetData] chunk manifest not found: %s" % path)
		return false
	if typeof(data) != TYPE_DICTIONARY or (data as Dictionary).is_empty():
		push_warning("[PlanetData] invalid chunk manifest: %s" % path)
		return false
	_chunk_manifest = data
	if data.has("radius"):
		radius = float(data["radius"])
	if data.has("chunk_export_depth"):
		chunk_export_depth = int(data["chunk_export_depth"])  # setter sets export_nside
	elif data.has("nside"):
		export_nside = int(data["nside"])
	if data.has("nside_max"):
		export_nside = int(data["nside_max"])
	if data.has("tile_res"):
		chunk_heightmap_res = int(data["tile_res"])
	if data.has("height_offset"):
		height_offset = float(data["height_offset"])
	if data.has("max_height"):
		max_height = float(data["max_height"])
	# Pyramid descriptor. Legacy flat exports omit these → single level, so the
	# coarsest level equals the finest (clamp is a no-op) and paths stay flat.
	chunk_is_pyramid = bool(data.get("pyramid", false))
	chunk_data_version = str(data.get("data_version", ""))
	if data.has("nside_min"):
		export_nside_min = int(data["nside_min"])
	else:
		export_nside_min = export_nside
	print("[PlanetData] chunk manifest applied: radius=%.0f export_nside=%d "
			% [radius, export_nside]
			+ "nside_min=%d pyramid=%s tile_res=%d height_offset=%.1f max_height=%.1f"
			% [export_nside_min, chunk_is_pyramid, chunk_heightmap_res, height_offset, max_height]
			+ " data_version=%s" % ("(none)" if chunk_data_version == "" else chunk_data_version))
	if path.get_file() != MANIFEST_FILE and height_offset >= water_level and not Engine.is_editor_hint():
		# An older map with no ground under the sea: the sea and the rivers were made for the newest.
		sea_surface = false
		_river_tried = true
	return true


## Returns true if the recipe image for [param export_key] is cached.
## [param export_key] has the form "hp_nN_pP".  Thread-safe.
func is_chunk_cached(export_key: String) -> bool:
	_cache_mutex.lock()
	var result := _chunk_images.has(_tile_id_from_key(export_key))
	_cache_mutex.unlock()
	return result


## Store a recipe-generated heightmap [param img] and optional sub-pixel
## [param craters] in the cache.  Must be called from the main thread.
func store_chunk_image(key: String, img: Image, craters: Array,
		populate_zones: Array = [], linear_features: Array = [],
		radial_features: Array = []) -> void:
	var id := _tile_id_from_key(key)
	_cache_mutex.lock()
	_chunk_images[id] = img
	_chunk_floats[id] = _decode_tile_floats(img)
	_cache_seq += 1
	_cache_tick.erase(id)  # to the end of the order: the most recently read
	_cache_tick[id] = _cache_seq
	_cache_bytes += img.get_width() * img.get_height() * 4
	_cache_mutex.unlock()
	_evict_lru()
	if not craters.is_empty():
		_chunk_craters[key] = craters
	if not populate_zones.is_empty():
		for zone: Dictionary in populate_zones:
			PlanetChunk.index_populate_zone(zone)
		_chunk_populate_zones[key] = populate_zones
	if not linear_features.is_empty():
		_chunk_linear_features[key] = linear_features
	if not radial_features.is_empty():
		_chunk_radial_features[key] = radial_features


## The thread of [method start_preparing], null before it and once joined.
var _preparing: Thread = null
## Its stop flag: [true] when the game quits.
var _preparing_stop: Array = [false]
## [method start_preparing] was asked for: a second asker (the intro, after the menu) gets the same preparation.
var _preparation_asked := false
## The tile source opened by the preparation, until a terrain takes it ([method take_prepared_source]).
var _prepared_source: RemoteTileSource = null


## What making the planet reads, made ahead on a thread of its own while the frames go on -- before its planet enters
## the tree: PlanetTerrain.initialize then finds it all done. Made there, it held the main thread 18 s at a first
## launch and 5 s at the next ones (tarsis_3, 2026-12-17), long enough for Windows to call the game "not responding".
## Once per PlanetData. Main thread; poll [method is_preparing], or [method join_preparation].
func start_preparing() -> void:
	if _preparation_asked:
		return
	_preparation_asked = true
	join_preparation()  # one that failed (no tile service), over since
	var data := self  # held by the work: a Callable on a method does not hold a Resource
	_preparing = PerfTasks.start_lasting_thread("planet:prepare", func() -> void: data.prepare_off_main_thread(),
			_preparing_stop)
	if _preparing == null:
		prepare_off_main_thread()


func is_preparing() -> bool:
	return _preparing != null and _preparing.is_alive()


## Main thread: wait for the preparation, if one runs. PlanetTerrain.initialize does before it reads anything here.
func join_preparation() -> void:
	if _preparing != null:
		PerfTasks.wait_thread(_preparing, "planet_prepare")
		_preparing = null


## The tile source the preparation opened, given once (a terrain stops its source on leaving the tree). Null without.
func take_prepared_source() -> RemoteTileSource:
	var source := _prepared_source
	_prepared_source = null
	return source


## The work of [method start_preparing], in the order of PlanetTerrain.initialize, which asks for each of these again
## and finds it made: an order changed there is changed here (test_planet_preparation compares the two). Nothing here
## touches a node, a material or a shader's globals.
func prepare_off_main_thread() -> void:
	warm_biome_cache()
	if chunk_heightmaps_dir == "" or Engine.is_editor_hint():
		return
	load_from_planet_json()
	if not apply_chunk_manifest():
		return
	if remote_source == null:
		_prepared_source = RemoteTileSource.for_planet(planet_name)
		remote_source = _prepared_source
	if _preparing_stop[0]:
		return
	attach_remote_modifiers()
	if remote_modifiers == null and not _modifier_pack_tried:
		# The tile service does not answer: nothing is settled, the next scene asks again.
		_preparation_asked = false
		return
	if _preparing_stop[0] or _ensure_modifier_pack() == null:
		return
	if NovaBody.is_enabled_for(planet_name):
		NovaBody.discover(remote_modifiers)
	if _preparing_stop[0]:
		return
	# The C# scripts and the tables the decoding reads: loaded here, by one thread, before the workers ask for them.
	warm_mountains()
	prepare_pack_canyons()  # before any tile is read: it says which of its records are decoded
	set_crack_exclusions(PlanetTerrain.poi_crack_exclusions(planet_name))
	prepare_dunes()
	prepare_shores()  # before the bridges and the line profiles: they stand on the ground it makes
	prepare_rivers()
	_warm_whole_lines()
	if _preparing_stop[0]:
		return
	biome_signature()
	warm_fumaroles()
	has_lava()
	_load_grade_bake_doc()
	get_bridge_spans()
	if _preparing_stop[0]:
		return
	warm_bridge_plans()
	warm_grade_profiles()
	if not _preparing_stop[0]:
		warm_road_materials()


## One of each material a chunk may wear on this body's roads and lava flows, with its options set: what keeps their
## shaders compiled.
var _road_overlays_kept: Array[Material] = []


## Load the roads' and the lava's materials, and have their shaders compiled, before any chunk wears them. Left to the
## chunks' tasks, the first three roads met, at the end of the intro, held the three workers of a 4-CPU machine: each
## waited for a shader none was left to compile, and the game froze for good (2026-12-17).
func warm_road_materials() -> void:
	var paths: PackedStringArray = [RoadTerrain.ASPHALT_MATERIAL_PATH, RoadTerrain.FALLBACK_MATERIAL_PATH,
			RoadTerrain.CORUNDUM_HIGHWAY_MATERIAL_PATH, RoadTerrain.CORUNDUM_HIGHWAY_SIDE_MATERIAL_PATH]
	var pack = _ensure_modifier_pack()
	for biome: Variant in (pack.get_manifest().get("strings", []) if pack != null else []):
		var path: String = RoadTerrain.ADAPTIVE_MATERIAL_MAP.get(str(biome), "")
		if path != "" and not paths.has(path):
			paths.append(path)
	if has_lava():
		for path: String in LavaSettings.MATERIAL_BY_STATE.values():
			paths.append(path)
	for path in paths:
		var mat := PerfTasks.load_waitable(path) as Material if ResourceLoader.exists(path) else null
		if mat == null:
			continue  # the chunk that asks for it says so
		_road_material_mutex.lock()
		_road_material_cache[path] = mat
		_road_material_mutex.unlock()
		_road_overlays_kept.append(PlanetChunk.road_overlay(mat, path))


## Decode the pack's coarsest tiles on the workers, all at once. They carry the WHOLE roads, lava flows and massifs,
## which the cache key and the bridges read tile after tile: 0.2 to 0.6 s each, 4.3 s in all on tarsis_3.
func _warm_whole_lines() -> void:
	var pack = _ensure_modifier_pack()
	if pack == null or pack.get_levels().is_empty():
		return
	var nside := int(pack.get_levels()[0])
	var tiles: PackedInt64Array = pack.get_tile_ipix(nside)
	if tiles.is_empty():
		return
	PerfTasks.wait_group(PerfTasks.add_group_task("planet:whole_lines", func(i: int) -> void:
		get_chunk_modifiers(nside, int(tiles[i])), tiles.size()), "planet_data")


## Invalidate the cached recipe data for a single export-level chunk.
## Call this before re-loading a recipe that has been modified by a biome
## injection so the next _load_recipe_heightmap picks up fresh data.
func invalidate_chunk_cache(export_key: String) -> void:
	var id := _tile_id_from_key(export_key)
	_cache_mutex.lock()
	if _chunk_images.has(id):
		var old_img: Image = _chunk_images[id]
		if old_img:
			_cache_bytes -= old_img.get_width() * old_img.get_height() * 4
		_chunk_images.erase(id)
		_chunk_floats.erase(id)
		_cache_tick.erase(id)
	_cache_mutex.unlock()
	_chunk_craters.erase(export_key)
	_chunk_populate_zones.erase(export_key)
	_chunk_linear_features.erase(export_key)
	_chunk_radial_features.erase(export_key)


## Inject a biome feature into the cached populate_zones or linear_features
## for an export-level chunk.  Used by the server when Horizon sends a
## biome update (e.g. a new cave or road).
## [param nside] — export nside.
## [param ipix] — export-level pixel index.
## [param biome_update] — Dictionary with keys:
##     biome_type: String, action: "add"/"remove",
##     geometry: { type: "linear"/"polygon"/"point", vertices: [[lon,lat],...],
##                 width: float, depth: float }
func inject_biome_feature(nside: int, ipix: int, biome_update: Dictionary) -> void:
	var key := "hp_n%d_p%d" % [nside, ipix]
	var action: String = biome_update.get("action", "add")
	var biome_type: String = biome_update.get("biome_type", "")
	var geometry: Dictionary = biome_update.get("geometry", {})
	var geom_type: String = geometry.get("type", "")

	if action == "add":
		if geom_type == "linear":
			# Add as a linear feature.
			var feature := {
				"type": biome_type,
				"centerline": geometry.get("vertices", []),
				"width_start_m": geometry.get("width", 10.0),
				"width_end_m": geometry.get("width", 10.0),
				"depth_m": geometry.get("depth", 5.0),
				"profile": "v",
			}
			# Prepared here, on the main thread, while it is still ours alone: the overlay hands this
			# same Dictionary to every mesh task under the tile, whose prepare_zone() would otherwise
			# INSERT the derived fields into it from two workers at once (see PlanetChunk.prepare_linear_zone).
			PlanetChunk.prepare_linear_zone(feature, radius)
			if biome_type == "maritime_river-river":
				MaritimeRiverRiverTerrain.prepare_zone(feature, radius)
			if not _chunk_linear_features.has(key):
				_chunk_linear_features[key] = []
			_chunk_linear_features[key].append(feature)
			_overlay_add(ipix, "linear_features", feature)
		elif geom_type == "polygon" or geom_type == "point":
			# Add as a populate zone.
			var verts: Array = geometry.get("vertices", [])
			# "partial", not "polygon": PlanetChunk._dir_in_populate_zone() only
			# special-cases "full" and "point", and every recipe/pack producer
			# writes "partial" for an outlined zone.
			var zone := {
				"biome_type": biome_type,
				"coverage": "point" if geom_type == "point" else "partial",
			}
			# The zone's ground props, when the update carries them — the
			# rock rules (cracks_apply_to_zone, the rock tint) read them.
			for prop in ["rock_type", "clarity", "color_hex"]:
				if biome_update.has(prop):
					zone[prop] = biome_update[prop]
			if geom_type == "point" and verts.size() >= 1:
				zone["lon"] = verts[0][0] if verts[0] is Array else verts[0].x
				zone["lat"] = verts[0][1] if verts[0] is Array else verts[0].y
			elif verts.size() >= 3:
				# Write BOTH outline keys. Consumers are split: the per-vertex
				# containment test and the recipe/pack exports use `vertices`
				# (Array of [lon, lat]), older cliff code read `polygon`
				# (PackedVector2Array). Writing only `polygon` made injected
				# zones invisible to _dir_in_populate_zone() entirely.
				var packed := PackedVector2Array()
				packed.resize(verts.size())
				var norm: Array = []
				norm.resize(verts.size())
				for i in verts.size():
					var v = verts[i]
					var lon_v: float = float(v[0]) if v is Array else float(v.x)
					var lat_v: float = float(v[1]) if v is Array else float(v.y)
					packed[i] = Vector2(lon_v, lat_v)
					norm[i] = [lon_v, lat_v]
				zone["vertices"] = norm
				zone["polygon"] = packed
			PlanetChunk.index_populate_zone(zone)
			if not _chunk_populate_zones.has(key):
				_chunk_populate_zones[key] = []
			_chunk_populate_zones[key].append(zone)
			_overlay_add(ipix, "populate_zones", zone)

	elif action == "remove":
		# Remove matching biome_type entries.
		if _chunk_populate_zones.has(key):
			var filtered: Array = []
			for z in _chunk_populate_zones[key]:
				if z.get("biome_type", "") != biome_type:
					filtered.append(z)
			_chunk_populate_zones[key] = filtered
		if _chunk_linear_features.has(key):
			var filtered: Array = []
			for lf in _chunk_linear_features[key]:
				if lf.get("type", "") != biome_type:
					filtered.append(lf)
			_chunk_linear_features[key] = filtered
		_overlay_remove(ipix, "populate_zones", "biome_type", biome_type)
		_overlay_remove(ipix, "linear_features", "type", biome_type)


## Record a runtime injection so it survives modifier-tile LRU eviction.
##
## The pack is immutable and get_chunk_modifiers() hands out cached decoded
## tiles that are evicted under memory pressure, so writing an injection into
## one would make it disappear at an arbitrary later moment. The overlay is
## consulted on every read instead, and holds only Horizon-driven updates.
func _overlay_add(ipix: int, list_key: String, record: Dictionary) -> void:
	_mod_overlay_mutex.lock()
	_mod_overlay_add.append({
		"ipix": ipix, "list_key": list_key, "record": record,
	})
	_mod_overlay_mutex.unlock()


func _overlay_remove(ipix: int, list_key: String, type_key: String,
		biome_type: String) -> void:
	if biome_type == "":
		return
	_mod_overlay_mutex.lock()
	# Drop any pending add of the same type first, so add-then-remove nets out
	# instead of leaving a record the remove filter has to chase forever.
	var kept: Array[Dictionary] = []
	for a in _mod_overlay_add:
		if int(a["ipix"]) == ipix and a["list_key"] == list_key \
				and (a["record"] as Dictionary).get(type_key, "") == biome_type:
			continue
		kept.append(a)
	_mod_overlay_add = kept
	_mod_overlay_remove.append({
		"ipix": ipix, "list_key": list_key,
		"type_key": type_key, "biome_type": biome_type,
	})
	_mod_overlay_mutex.unlock()


## Load a recipe Dictionary from the planet pack.
## Entry names inside the pack follow "base_<N>/<key>.bin" where <key> is
## e.g. "hp_n64_p1234".  Binary uses Godot native variant format
## (store_var/get_var) matching tools/convert_recipes_binary.gd.
## Returns {"recipe": Dictionary, "format": "bin", "size": int} or {}.
func _load_recipe_dict(base_pixel: int, key: String) -> Dictionary:
	var pack = _get_pack()
	if pack == null:
		return {}
	var entry := "base_%d/%s.bin" % [base_pixel, key]
	if not pack.has_entry(entry):
		return {}
	var data: Variant = pack.read_entry_var(entry)
	if not (data is Dictionary) or (data as Dictionary).is_empty():
		return {}
	var size: int = pack.get_entry_size(entry)
	return {"recipe": data, "format": "bin", "size": size}


## Resolve the .planetpack for this planet (lazy).
## Returns null if the pack is missing.
func _get_pack():
	# File mode (.r32 chunk tiles) has no .planetpack — the recipe/pack pipeline is
	# retired for these planets (heightmaps come from chunk_heightmaps_dir). Short-
	# circuit so callers (recipe loads, the safety-mesh reader) get a clean null
	# instead of attempting to open a file that isn't produced anymore, which spams
	# "PlanetPack: cannot open ... (err 7)" + "failed to open planet pack" every run.
	if chunk_heightmaps_dir != "":
		return null
	if _pack != null:
		return _pack
	_pack_open_mutex.lock()
	# Re-check after acquiring the lock (double-checked init).
	if _pack != null:
		_pack_open_mutex.unlock()
		return _pack
	if _pack_tried:
		_pack_open_mutex.unlock()
		return null
	_pack_tried = true
	if planet_name.is_empty():
		_pack_open_mutex.unlock()
		push_warning("PlanetData: cannot open pack — planet_name is empty")
		return null
	var path := "res://assets/qgis/export/%s.planetpack" % planet_name
	var pack = PlanetPackScript.new()
	if not pack.open(path):
		_pack_open_mutex.unlock()
		push_error("PlanetData: failed to open planet pack '%s'" % path)
		return null
	_pack = pack
	print("PlanetData: opened planet pack '%s' (%d entries)" % [path, pack.entry_count()])
	_pack_open_mutex.unlock()
	return _pack


## Build (or return cached) safety-net collision triangle face array.
## Reads the small "safety_mesh.json" entry from the planet pack
## (written by tools/planettech/qgis/export_planet.py::pack_planet_recipes()) and
## generates a coarse triangulated sphere at nside=4 (192 HEALPix pixels →
## 384 triangles) whose vertices sit at radius + elev_min - safety_margin.
## Returns an empty array when the pack/entry is unavailable; callers
## should treat that as "no safety net for this planet" and continue.
func load_safety_mesh_faces() -> PackedVector3Array:
	if _safety_mesh_tried:
		return _safety_mesh_faces
	_safety_mesh_tried = true

	var pack = _get_pack()
	if pack == null:
		return _safety_mesh_faces
	if not pack.has_entry("safety_mesh.json"):
		# Pack predates safety-mesh support — fall back to planet's own
		# radius / max_height fields.
		var fallback_meta := {
			"nside": 4,
			"radius_m": radius,
			"elev_min_m": -max_height + height_offset,
			"safety_margin_m": 200.0,
		}
		_safety_mesh_faces = _build_safety_mesh_faces(fallback_meta)
		return _safety_mesh_faces

	var meta: Variant = pack.read_entry_json("safety_mesh.json")
	if not (meta is Dictionary):
		push_warning("PlanetData: safety_mesh.json is not a Dictionary in '%s'" % planet_name)
		return _safety_mesh_faces
	_safety_mesh_faces = _build_safety_mesh_faces(meta as Dictionary)
	return _safety_mesh_faces


## Triangulate a coarse HEALPix sphere at meta.nside (typically 4 → 192 pixels).
## For each pixel, sample the 4 corners via HEALPix.get_pixel_grid(.., 1) and
## emit 2 triangles. All vertices are placed at meta.radius_m +
## meta.elev_min_m - meta.safety_margin_m so nothing can clip below.
func _build_safety_mesh_faces(meta: Dictionary) -> PackedVector3Array:
	var sm_nside: int = int(meta.get("nside", 4))
	var sm_radius: float = float(meta.get("radius_m", radius))
	var sm_elev_min: float = float(meta.get("elev_min_m", -max_height + height_offset))
	var sm_margin: float = float(meta.get("safety_margin_m", 200.0))
	# Final shell radius: below the deepest valley, with a margin so
	# nothing can ever rest underneath the visible terrain.
	var shell_r: float = sm_radius + sm_elev_min - sm_margin
	if shell_r <= 0.0:
		push_warning("PlanetData: safety_mesh shell radius <= 0 for '%s' (radius=%.1f elev_min=%.1f margin=%.1f); clamping" % [
			planet_name, sm_radius, sm_elev_min, sm_margin])
		shell_r = maxf(sm_radius * 0.5, 1.0)

	var npix: int = 12 * sm_nside * sm_nside
	var faces := PackedVector3Array()
	faces.resize(npix * 6)  # 2 triangles × 3 verts per pixel

	var fi := 0
	for ipix in npix:
		# 1×1 subdivision → 2 rows × 2 verts (the 4 pixel corners).
		var grid: Array[PackedVector3Array] = HEALPix.get_pixel_grid(sm_nside, ipix, 1)
		var v00 := grid[0][0] * shell_r
		var v10 := grid[0][1] * shell_r
		var v01 := grid[1][0] * shell_r
		var v11 := grid[1][1] * shell_r
		# Two triangles, outward-facing (normals point away from planet centre).
		faces[fi]     = v00
		faces[fi + 1] = v01
		faces[fi + 2] = v10
		faces[fi + 3] = v10
		faces[fi + 4] = v01
		faces[fi + 5] = v11
		fi += 6

	print("PlanetData: built safety-net mesh for '%s' nside=%d shell_r=%.1f tris=%d" % [
		planet_name, sm_nside, shell_r, npix * 2])
	return faces


## Compute the set of export-nside HEALPix chunk keys whose surface
## footprint touches [param aabb_local] (an AABB expressed in this planet's
## local space, i.e. world AABB minus the planet's global position).
##
## Used by the server to decide which chunks need collision residency for
## its authoritative zone.  Samples the AABB corners + face centres + edge
## midpoints, projects each onto the planet sphere, looks up the touched
## HEALPix pixel, then optionally expands by [param ring_skirt] HEALPix
## neighbour rings (default 1) to cover boundary cases.
##
## Returns a deduplicated [PackedStringArray] of "hp_nN_pP" keys.  May be
## empty when the AABB lies entirely outside the planet (no chunk touched).
func chunks_in_aabb_world(aabb_local: AABB, ring_skirt: int = 1) -> PackedStringArray:
	var nside: int = export_nside
	var ns_pix_count: int = 12 * nside * nside

	# Reject AABBs that are clearly outside the planet shell.
	# Furthest point on AABB from origin (one of the 8 corners).
	var furthest := 0.0
	var corners := _aabb_corners(aabb_local)
	for c in corners:
		var d := c.length()
		if d > furthest:
			furthest = d
	# AABB is below planet surface entirely → no chunks intersect.
	if furthest < radius * 0.5:
		return PackedStringArray()

	var seen: Dictionary = {}

	# Helper to add an ipix and its ring expansion.
	var add_ipix := func(ipix: int):
		if ipix < 0 or ipix >= ns_pix_count:
			return
		var key := "hp_n%d_p%d" % [nside, ipix]
		seen[key] = ipix

	# Sample corners (8) + face centres (6) + edge midpoints (12).
	var samples := corners
	var size_v := aabb_local.size
	var pos_v := aabb_local.position
	var c0 := pos_v + size_v * 0.5
	# Face centres
	samples.append(Vector3(pos_v.x, c0.y, c0.z))
	samples.append(Vector3(pos_v.x + size_v.x, c0.y, c0.z))
	samples.append(Vector3(c0.x, pos_v.y, c0.z))
	samples.append(Vector3(c0.x, pos_v.y + size_v.y, c0.z))
	samples.append(Vector3(c0.x, c0.y, pos_v.z))
	samples.append(Vector3(c0.x, c0.y, pos_v.z + size_v.z))

	for sample in samples:
		# Skip degenerate (zero-length) projection vectors.
		var len_sq := sample.length_squared()
		if len_sq < 1.0e-6:
			continue
		var dir := sample / sqrt(len_sq)
		var ipix := HEALPix.vec2pix_nest(nside, dir)
		add_ipix.call(ipix)

	# Expand each seen ipix by [ring_skirt] HEALPix neighbour rings.
	for _r in ring_skirt:
		var to_add: Array[int] = []
		for k in seen.keys():
			var ip: int = seen[k]
			var nbrs: Dictionary = HEALPix.get_neighbors_nest(nside, ip)
			for v in nbrs.values():
				to_add.append(int(v))
		for ip2 in to_add:
			add_ipix.call(ip2)

	var out := PackedStringArray()
	for k in seen.keys():
		out.append(k as String)
	return out


## Return the 8 corners of an AABB as Array[Vector3].
static func _aabb_corners(b: AABB) -> Array[Vector3]:
	var p := b.position
	var s := b.size
	return [
		p,
		p + Vector3(s.x, 0, 0),
		p + Vector3(0, s.y, 0),
		p + Vector3(0, 0, s.z),
		p + Vector3(s.x, s.y, 0),
		p + Vector3(s.x, 0, s.z),
		p + Vector3(0, s.y, s.z),
		p + s,
	]


## Load only the recipe dict and merged crater data for [param ipix].
## Intended to be called **from the main thread** before submitting
## [method ChunkRecipeGenerator.generate_heightmap] to WorkerThreadPool.
## Keeping the file I/O on the main thread avoids acquiring this object's
## GDScript instance lock from worker threads, which would otherwise
## serialize all concurrent recipe tasks.
## Returns a Dictionary with keys "recipe", "format", "size", or empty on
## failure.
func _load_recipe_data_sync(ipix: int, key: String) -> Dictionary:
	var base_pixel := ipix / (export_nside * export_nside)
	var loaded := _load_recipe_dict(base_pixel, key)
	if loaded.is_empty():
		return {}
	var recipe: Dictionary = loaded["recipe"]
	if not skip_neighbor_crater_merge:
		var nb_nside: int = recipe.get("nside", export_nside)
		var neighbors := HEALPix.get_neighbors_nest(nb_nside, ipix)
		var extra_craters: Array = []
		for dir_name: String in neighbors:
			var nb_ipix: int = neighbors[dir_name]
			if nb_ipix < 0:
				continue
			extra_craters.append_array(_load_neighbor_recipe_craters(nb_ipix))
		if not extra_craters.is_empty():
			var existing: Array = recipe.get("craters", [])
			existing.append_array(extra_craters)
			recipe["craters"] = existing
	loaded["recipe"] = recipe
	return loaded


## Load a recipe file and generate a heightmap Image from it.
## Large craters are baked into the heightmap by the recipe generator;
## sub-pixel craters are returned for per-vertex displacement.
## Returns [Image_or_null, Array_of_subpixel_craters].
func _load_recipe_heightmap(ipix: int, key: String) -> Array:
	var t_total := Time.get_ticks_usec()
	var base_pixel := ipix / (export_nside * export_nside)

	var t0 := Time.get_ticks_usec()
	var loaded := _load_recipe_dict(base_pixel, key)
	if loaded.is_empty():
		return [null, []]
	var t_read_parse := Time.get_ticks_usec() - t0

	var recipe: Dictionary = loaded["recipe"]
	var fmt: String = loaded["format"]
	var file_size: int = loaded["size"]

	# ── Merge craters from neighbor chunk recipes ──────────────────
	# The export pipeline assigns craters to chunks via an equirectangular
	# AABB check which can miss craters near HEALPix face boundaries and
	# high latitudes.  Load the 8 neighbor recipes and merge their craters
	# so cross-boundary craters are correctly baked into this heightmap.
	# Skip entirely when the planet has no craters (avoids 8 reads per chunk).
	var t_neighbors: int = 0
	if not skip_neighbor_crater_merge:
		t0 = Time.get_ticks_usec()
		var nb_nside: int = recipe.get("nside", export_nside)
		var neighbors := HEALPix.get_neighbors_nest(nb_nside, ipix)
		var extra_craters: Array = []
		for dir_name: String in neighbors:
			var nb_ipix: int = neighbors[dir_name]
			if nb_ipix < 0:
				continue
			extra_craters.append_array(
				_load_neighbor_recipe_craters(nb_ipix))

		if not extra_craters.is_empty():
			var existing: Array = recipe.get("craters", [])
			existing.append_array(extra_craters)
			recipe["craters"] = existing
		t_neighbors = Time.get_ticks_usec() - t0

	# generate_heightmap returns [Image, Array_of_subpixel_craters].
	t0 = Time.get_ticks_usec()
	var gen_result := ChunkRecipeGenerator.generate_heightmap(
		recipe, _recipe_resolution, radius, height_offset, max_height)
	var t_generate := Time.get_ticks_usec() - t0

	var t_elapsed := Time.get_ticks_usec() - t_total
	if t_elapsed > 500_000:  # Log chunks taking > 500 ms
		print("[RecipeTiming] %s [%s]: total=%.1fms  read+parse=%.1fms  neighbors=%.1fms  generate=%.1fms  file_size=%d" % [
			key, fmt, t_elapsed / 1000.0, t_read_parse / 1000.0,
			t_neighbors / 1000.0, t_generate / 1000.0, file_size])

	var populate_zones := ChunkRecipeGenerator.get_populate_zones(recipe)
	var linear_feats: Array = recipe.get("linear_features", [])
	var radial_feats: Array = recipe.get("radial_features", [])
	if gen_result.size() >= 2:
		return [gen_result[0], gen_result[1], populate_zones, linear_feats, radial_feats]
	return [gen_result[0] if gen_result.size() > 0 else null, [], populate_zones, linear_feats, radial_feats]


## Load only the craters array from a neighbor recipe file.
## Returns [] if the file doesn't exist or has no craters.
func _load_neighbor_recipe_craters(ipix: int) -> Array:
	var nb_base := ipix / (export_nside * export_nside)
	var nb_key := "hp_n%d_p%d" % [export_nside, ipix]
	var loaded := _load_recipe_dict(nb_base, nb_key)
	if loaded.is_empty():
		return []
	var data: Dictionary = loaded["recipe"]
	return data.get("craters", [])


## Populate zones of the pack tile ([param nside], [param ipix]) in first-match order.
##
## A pack whose populate part says [code]full_inherit[/code] writes a zone FULL only on the coarsest
## tile it entirely covers, and nothing below it (tools/planettech/qgis/export/planet/biomes.py): the
## zones of a tile are then its own records plus the FULL records of each of its ancestors, re-sorted
## by the records' rank. Without the flag (older packs) the tile's own list is the answer, as before.
## Thread-safe; the merge is remembered per tile.
func populate_zones_at(nside: int, ipix: int) -> Array:
	var own_tile := get_chunk_modifiers(nside, ipix)
	var own: Array = own_tile.get("populate_zones", [])
	var pack = _ensure_modifier_pack()
	if pack == null or not pack.populate_inherits():
		return own
	var key := "pz_n%d_p%d" % [nside, ipix]
	_modifier_mutex.lock()
	var hit: Variant = _populate_merged.get(key)
	_modifier_mutex.unlock()
	if hit != null:
		return hit
	var levels: PackedInt64Array = pack.get_levels()
	var coarsest: int = int(levels[0]) if not levels.is_empty() else 1
	var ancestors: Array = []
	# A streamed tile still on its way reads as empty: the merge is then provisional and is not
	# remembered (TileResidency keeps the chunks that need it waiting meanwhile).
	var state: int = pack.tile_state(nside, ipix)
	var complete := state != ModifierPack.TILE_PENDING
	# A tile that is there and could not be read (locked, damaged) reads as empty too: its ground came out as bare
	# ground, outside any zone, in every chunk of a 23 km tile, and was cached so for good (2026-12-23).
	var unread := state == ModifierPack.TILE_READY and own_tile.is_empty()
	@warning_ignore("integer_division")
	var ns: int = nside / 2
	var ip: int = ipix >> 2
	while ns >= coarsest:
		state = pack.tile_state(ns, ip)
		if state == ModifierPack.TILE_PENDING:
			complete = false
		var tile := get_chunk_modifiers(ns, ip)
		if state == ModifierPack.TILE_READY and tile.is_empty():
			unread = true
		ancestors.append(tile.get("populate_zones", []))
		@warning_ignore("integer_division")
		ns = ns / 2
		ip = ip >> 2
	var out: Array = ModifierPack.merge_inherited_zones(own, ancestors)
	if unread:
		climb_mark()  # the mesh built with it is shown, never cached
	if unread or not complete:
		return out
	_modifier_mutex.lock()
	if _populate_merged.size() >= MAX_POPULATE_MERGED:
		_populate_merged.clear()
	_populate_merged[key] = out
	_modifier_mutex.unlock()
	return out


## Is the modifier tile that shapes the ground of tile ([param ipix], [param nside]) still on its
## way? True only with a streamed pack: its export-level ancestor (the mountains, volcanoes and
## rock fields displace the relief from there; a coarser tile reads its own level) is published
## but not downloaded yet. Sampling a height now would leave the relief out, silently — callers
## treat it like a missing elevation tile (TileResidency.tile_available). Queues the tile.
func modifiers_pending_at(ipix: int, nside: int) -> bool:
	if remote_modifiers == null:
		return false
	var pack = _ensure_modifier_pack()
	if pack == null or not pack.is_streamed():
		return false
	var ns := nside
	var ip := ipix
	while ns > export_nside:
		ns >>= 1
		ip >>= 2
	if pack.tile_state(ns, ip) == ModifierPack.TILE_PENDING:
		return true
	# A tile with canyon lines also needs the tiles across its borders: its border vertices are answered by them
	# (CanyonTilesNative). One without any needs nothing more — a line that carves near its border is in its records.
	if _cy_tiles != null and _has_pack_lines(get_chunk_modifiers(ns, ip)):
		for side: Variant in HEALPix.get_neighbors_nest(ns, ip).values():
			if int(side) >= 0 and pack.tile_state(ns, int(side)) == ModifierPack.TILE_PENDING:
				return true
	# A tile with dunes reads the zones and roads of the tiles round it for its mask (DuneRelief.build_mask).
	if _dunes_on and ns == export_nside and _dune_tile_has_zone(ip) and _dune_tiles_pending(ip):
		return true
	return false


## Modifier records of one kind for an export-level chunk: the pack's tile,
## plus runtime injections, minus runtime removals.
##
## Falls back to the legacy recipe caches when there is no pack, so every
## existing caller keeps working on a planet that has not been re-exported.
func _modifiers_of(ipix: int, list_key: String, legacy: Dictionary) -> Array:
	if _ensure_modifier_pack() == null:
		# No pack: the legacy caches ARE mutable, so inject_biome_feature() has
		# already written into them. Applying the overlay too would return every
		# injected feature twice.
		return legacy.get("hp_n%d_p%d" % [export_nside, ipix], [])
	if list_key == "populate_zones":
		return _apply_overlay(populate_zones_at(export_nside, ipix), list_key, ipix)
	return _apply_overlay(
		get_chunk_modifiers(export_nside, ipix).get(list_key, []), list_key, ipix)


## Apply the runtime injection overlay to [param base].
## Cheap by construction: the overlay only holds Horizon-driven injections, so
## it is empty in the overwhelmingly common case and this is one is_empty().
func _apply_overlay(base: Array, list_key: String, ipix: int) -> Array:
	_mod_overlay_mutex.lock()
	var has_add := not _mod_overlay_add.is_empty()
	var has_remove := not _mod_overlay_remove.is_empty()
	if not has_add and not has_remove:
		_mod_overlay_mutex.unlock()
		return base
	var adds := _mod_overlay_add.duplicate()
	var removes := _mod_overlay_remove.duplicate()
	_mod_overlay_mutex.unlock()

	var out: Array = []
	for rec in base:
		var drop := false
		for r in removes:
			if r["list_key"] == list_key and int(r["ipix"]) == ipix \
					and (rec as Dictionary).get(r["type_key"], "") == r["biome_type"]:
				drop = true
				break
		if not drop:
			out.append(rec)
	for a in adds:
		if a["list_key"] == list_key and int(a["ipix"]) == ipix:
			out.append(a["record"])
	return out


## Return the crater list for an export-level chunk.
##
## The 8-neighbour merge below only exists for RECIPE-sourced craters, whose
## export assigned each crater to a single chunk by an equirectangular AABB test
## that misses HEALPix face boundaries and high latitudes. The modifier pack has
## no such gap: tools/planettech/qgis/export/planet/modifier_geom.py writes a crater into
## every tile its influence radius reaches, so a pack-sourced list is already
## complete and the merge is skipped.
func get_chunk_craters(ipix: int) -> Array:
	if _ensure_modifier_pack() != null:
		return _modifiers_of(ipix, "craters", _chunk_craters)
	var key := "hp_n%d_p%d" % [export_nside, ipix]
	var own: Array = _chunk_craters.get(key, [])
	# Merge sub-pixel craters from cached neighbor export tiles.
	var neighbors := HEALPix.get_neighbors_nest(export_nside, ipix)
	var merged: Array = own.duplicate()
	for dir_name: String in neighbors:
		var nb_ipix: int = neighbors[dir_name]
		if nb_ipix < 0:
			continue
		var nb_key := "hp_n%d_p%d" % [export_nside, nb_ipix]
		var nb_arr: Array = _chunk_craters.get(nb_key, [])
		if not nb_arr.is_empty():
			merged.append_array(nb_arr)
	if merged.size() == own.size():
		return own
	# Deduplicate by (lon, lat, radius_m).
	var seen := {}
	var deduped: Array = []
	for cr in merged:
		var ck := "%.6f_%.6f_%.1f" % [float(cr["lon"]), float(cr["lat"]), float(cr["radius_m"])]
		if not seen.has(ck):
			seen[ck] = true
			deduped.append(cr)
	return deduped


## Return populate zones for an export-level chunk (from v7+ recipes).
## Each zone is a Dictionary with: biome_type, coverage, vertices (or lon/lat).
func get_chunk_populate_zones(ipix: int) -> Array:
	return _modifiers_of(ipix, "populate_zones", _chunk_populate_zones)


## Return all populate zones across every loaded export chunk, flattened.
func get_all_populate_zones() -> Array:
	var result: Array = []
	for zones in _chunk_populate_zones.values():
		result.append_array(zones)
	return result


## Return cached linear features for an export-level chunk.
## Each entry has: type, centerline, width_start_m, width_end_m, profile, etc.
func get_chunk_linear_features(ipix: int) -> Array:
	return _modifiers_of(ipix, "linear_features", _chunk_linear_features)


## Return cached radial features for an export-level chunk.
## Each entry has: type, lon, lat, radius_m, depth_m, profile.
func get_chunk_radial_features(ipix: int) -> Array:
	return _modifiers_of(ipix, "radial_features", _chunk_radial_features)


## Road records for a chunk, at the level [param nside] (roads are baked all the
## way down to the quadtree depth, unlike the other kinds which stop at
## export_nside). Each record is already clipped to this tile.
func get_chunk_roads(nside: int, ipix: int) -> Array:
	return get_chunk_modifiers(nside, ipix).get("roads", [])


## Every road on the planet, stitched back into WHOLE features.
##
## Read from the pack's COARSEST level, where one record normally covers an
## entire road: bridge detection must see a whole road, because a chasm span can
## be longer than a fine tile and a clipped record would report a truncated gap.
## Roads survive decimation almost intact at every level (the tolerance is
## clamped to half the road's own width, ~1.5 m), so the coarse copy is faithful.
##
## Pieces sharing a feature_id are concatenated in along-road order, which the
## absolute `_cum_lengths` make unambiguous.
func get_whole_roads() -> Array:
	return _whole_lines(get_chunk_roads)


## Every lava flow, stitched back into WHOLE features like the roads (or the
## debug flow).
func get_whole_lava() -> Array:
	if _debug_lava_active():
		return [_debug_lava_whole()]
	return _whole_lines(get_chunk_lava) if LavaSettings.authored_flows_enabled else []


## Lava flow records of the pack tile (nside, ipix).
func get_chunk_lava(nside: int, ipix: int) -> Array:
	if not LavaSettings.authored_flows_enabled:
		return []
	return get_chunk_modifiers(nside, ipix).get("lava_flows", [])


## Lava records for the HEALPix chunk (hp_nside, hp_ipix) — the lava twin of
## get_roads_for_chunk (baked down to the quadtree depth, partitioned per pixel).
func get_lava_for_chunk(hp_nside: int, hp_ipix: int) -> Array:
	if hp_nside <= 0 or not has_lava():
		return []
	if _debug_lava_active():
		return _debug_lava_for(hp_nside, hp_ipix)
	if _ensure_modifier_pack() == null:
		return []
	var cap := modifier_max_nside_for(ModifierPackScript.KIND_LAVA)
	var nside: int = clampi(hp_nside, 1, cap)
	var ipix := hp_ipix
	var cur := hp_nside
	while cur > nside:
		ipix = HEALPix.parent_pixel(ipix)
		cur /= 2
	return get_chunk_lava(nside, ipix)


## Does this planet carry a lava flow (the pack's lava part, or the debug one)?
func has_lava() -> bool:
	if not LavaSettings.authored_flows_enabled and not _debug_lava_active():
		return false
	if _has_lava >= 0:
		return _has_lava == 1
	var found := _debug_lava_active()
	var pack = _ensure_modifier_pack()
	if not found and pack != null:
		var parts: Dictionary = pack.get_manifest().get("parts", {})
		var counts: Dictionary = (parts.get("lava", {}) as Dictionary).get("counts", {})
		found = int(counts.get("features", 0)) > 0
	_has_lava = 1 if found else 0
	return found


## Does this planet carry fumarole fields or vents (pack part, or debug)?
## Resolved on the main thread by warm_fumaroles(); a worker only compares.
func has_fumaroles() -> bool:
	if _has_fumaroles < 0:
		warm_fumaroles()
	return _has_fumaroles == 1


## Resolve has_fumaroles() and build the debug field. MAIN THREAD, before the
## first chunk (PlanetTerrain calls it next to warm_mountains).
func warm_fumaroles() -> void:
	_dbg_fumaroles.clear()
	var found := false
	var pack = _ensure_modifier_pack()
	if pack != null:
		var parts: Dictionary = pack.get_manifest().get("parts", {})
		var counts: Dictionary = (parts.get("fumarole", {}) as Dictionary).get("counts", {})
		found = int(counts.get("features", 0)) > 0
	if not found and debug_fumarole_enabled and debug_fumarole_radius_km > 0.0:
		_dbg_fumaroles.append(FumaroleField.prepare(FumaroleField.debug_record(
				debug_fumarole_lonlat, debug_fumarole_radius_km, debug_fumarole_style,
				radius * PI / 180.0)))
		found = true
	_has_fumaroles = 1 if found else 0


## The fumarole fields / vents reaching chunk (hp_nside, hp_ipix): the
## records of its export-level ancestor tile (its own level when coarser),
## like prepare_mountain_frame. Worker-thread safe once warmed.
func fumaroles_for_chunk(hp_nside: int, hp_ipix: int) -> Array:
	if _has_fumaroles != 1 or hp_nside <= 0 or hp_ipix < 0:
		return []
	if not _dbg_fumaroles.is_empty():
		return _dbg_fumaroles
	var level := hp_nside
	var ip := hp_ipix
	while level > export_nside:
		ip >>= 2
		level >>= 1
	return get_chunk_modifiers(level, ip).get("fumaroles", [])


## Fingerprint of the fumaroles ("" without any) — the chunk cache key (the
## deposit stain is baked into the vertex colours).
func fumarole_fingerprint() -> String:
	if not _dbg_fumaroles.is_empty():
		return "dbg%08x" % (hash(str([debug_fumarole_lonlat, debug_fumarole_radius_km,
				debug_fumarole_style])) & 0xFFFFFFFF)
	var pack = _ensure_modifier_pack()
	if pack == null:
		return ""
	var parts: Dictionary = pack.get_manifest().get("parts", {})
	return str((parts.get("fumarole", {}) as Dictionary).get("fingerprint", ""))


## Fingerprint of the lava flows ("" without any) — the chunk cache key.
func lava_fingerprint() -> String:
	if not LavaSettings.authored_flows_enabled and not _debug_lava_active():
		return ""
	if _debug_lava_active():
		return "dbg%08x" % (hash(str([debug_lava_points, debug_lava_style])) & 0xFFFFFFFF)
	var pack = _ensure_modifier_pack()
	if pack == null:
		return ""
	var parts: Dictionary = pack.get_manifest().get("parts", {})
	return str((parts.get("lava", {}) as Dictionary).get("fingerprint", ""))


func _debug_lava_active() -> bool:
	if not debug_lava_enabled or debug_lava_points.size() < 2:
		return false
	var pack = _ensure_modifier_pack()
	if pack == null:
		return true
	var parts: Dictionary = pack.get_manifest().get("parts", {})
	var counts: Dictionary = (parts.get("lava", {}) as Dictionary).get("counts", {})
	return int(counts.get("features", 0)) == 0


## The debug flow as a decoded LAVA record (ModifierPack._decode_lava's shape).
func _debug_lava_whole() -> Dictionary:
	_dbg_lava_mutex.lock()
	if _dbg_lava_whole.is_empty():
		var mpd := radius * PI / 180.0
		# A source in or next to a lava lake starts on its shore (the exporter's rule).
		var pts := VolcanoRelief.snap_flow_to_lakes(debug_lava_points, _mtn_override_volcanoes, radius)
		var cl := PackedVector2Array()
		var cum := PackedFloat64Array()
		var acc := 0.0
		for i in pts.size():
			if i > 0:
				var a := pts[i - 1]
				var b := pts[i]
				var seg := MountainRelief._seg_len_m(a, b, mpd)
				var n := maxi(1, ceili(seg / DEBUG_LAVA_STEP_M))
				for k in range(1, n + 1):
					cl.append(a.lerp(b, float(k) / float(n)))
					cum.append(acc + seg * float(k) / float(n))
				acc += seg
			else:
				cl.append(pts[0])
				cum.append(0.0)
		var w0 := float(debug_lava_style.get("width_start_m", 20.0))
		var w1 := float(debug_lava_style.get("width_end_m", 40.0))
		var hw := 0.5 * maxf(w0, w1)
		_dbg_lava_whole = {
			"road_type": LavaSettings.LAVA_TYPE, "lava_type": LavaSettings.LAVA_TYPE,
			"state": str(debug_lava_style.get("state", "active")), "name": "debug",
			"feature_id": DEBUG_LAVA_FID, "width_start_m": w0, "width_end_m": w1,
			"width": 2.0 * hw, "width_m": 2.0 * hw, "half_width_m": hw,
			"half_width_deg": hw / mpd, "_road_hw_converted": true,
			"depth_m": float(debug_lava_style.get("depth_m", 3.0)),
			"centerline": cl, "_cum_lengths": cum, "_total_length": acc,
		}
	var out := _dbg_lava_whole
	_dbg_lava_mutex.unlock()
	return out


## The debug flow's pieces in pixel (nside, ipix): the dense line's runs of
## points inside it, cut at the midpoints toward the neighbouring pixels so
## two adjacent pieces meet exactly — the exporter's partition, approximated.
func _debug_lava_for(nside: int, ipix: int) -> Array:
	var whole := _debug_lava_whole()
	var key := (nside << 32) | ipix
	_dbg_lava_mutex.lock()
	var hit: Variant = _dbg_lava_pieces.get(key)
	_dbg_lava_mutex.unlock()
	if hit != null:
		return hit
	var cl: PackedVector2Array = whole["centerline"]
	var cum: PackedFloat64Array = whole["_cum_lengths"]
	var inside := PackedByteArray()
	inside.resize(cl.size())
	for i in cl.size():
		inside[i] = 1 if HEALPix.vec2pix_nest(nside, HEALPix.lonlat2vec(cl[i].x, cl[i].y)) == ipix else 0
	var out: Array = []
	var i := 0
	while i < cl.size():
		if inside[i] == 0:
			i += 1
			continue
		var j := i
		while j + 1 < cl.size() and inside[j + 1] == 1:
			j += 1
		var pcl := PackedVector2Array()
		var pcum := PackedFloat64Array()
		if i > 0:
			pcl.append(cl[i - 1].lerp(cl[i], 0.5))
			pcum.append(0.5 * (cum[i - 1] + cum[i]))
		for k in range(i, j + 1):
			pcl.append(cl[k])
			pcum.append(cum[k])
		if j + 1 < cl.size():
			pcl.append(cl[j].lerp(cl[j + 1], 0.5))
			pcum.append(0.5 * (cum[j] + cum[j + 1]))
		if pcl.size() >= 2:
			var piece: Dictionary = whole.duplicate()
			piece["centerline"] = pcl
			piece["_cum_lengths"] = pcum
			out.append(piece)
		i = j + 1
	_dbg_lava_mutex.lock()
	if _dbg_lava_pieces.size() > 4096:
		_dbg_lava_pieces.clear()
	_dbg_lava_pieces[key] = out
	_dbg_lava_mutex.unlock()
	return out


## Pieces sharing a feature_id, from the pack's coarsest level, concatenated
## in along order — [param getter] is get_chunk_roads or get_chunk_lava.
func _whole_lines(getter: Callable) -> Array:
	var pack = _ensure_modifier_pack()
	if pack == null:
		return []
	var levels: PackedInt64Array = pack.get_levels()
	if levels.is_empty():
		return []
	var nside := int(levels[0])
	var by_feature: Dictionary = {}
	for ipix in pack.get_tile_ipix(nside):
		for r in getter.call(nside, int(ipix)):
			var fid: int = int(r.get("feature_id", -1))
			if not by_feature.has(fid):
				by_feature[fid] = []
			by_feature[fid].append(r)

	var out: Array = []
	for fid in by_feature:
		var pieces: Array = by_feature[fid]
		if pieces.size() == 1:
			out.append(pieces[0])
			continue
		pieces.sort_custom(func(a, b):
			return float((a["_cum_lengths"] as PackedFloat64Array)[0]) \
					< float((b["_cum_lengths"] as PackedFloat64Array)[0]))
		var cl := PackedVector2Array()
		var cum := PackedFloat64Array()
		for p in pieces:
			var pcl: PackedVector2Array = p["centerline"]
			var pcum: PackedFloat64Array = p["_cum_lengths"]
			for i in pcl.size():
				# Skip a duplicated joint vertex where two pieces meet.
				if cum.size() > 0 and absf(pcum[i] - cum[cum.size() - 1]) < 1e-6:
					continue
				cl.append(pcl[i])
				cum.append(pcum[i])
		var merged: Dictionary = (pieces[0] as Dictionary).duplicate()
		merged["centerline"] = cl
		merged["_cum_lengths"] = cum
		out.append(merged)
	return out


## Every chasm span the roads fly over, computed once and memoised.
##
## Deterministic: a pure walk of the roads against the procedural crack field,
## so the client and the server produce identical spans with no replication.
## See RoadBridge for why this cannot be baked at export time.
func get_bridge_spans() -> Array:
	if _bridge_spans_built:
		return _bridge_spans
	_bridge_spans_mutex.lock()
	if not _bridge_spans_built:
		# Baked: the walk of every road against the crack field (38 s on
		# tarsis_3's ring railway, 14 000 crossings) read from disk instead.
		var baked := _baked_bridges()
		var t0 := Time.get_ticks_msec()
		var spans: Array = baked["spans"] if not baked.is_empty() \
				else _find_spans_at_hand()
		if baked.is_empty() and not spans.is_empty():
			_warn_no_line_bake("%d road/chasm crossing(s) found at run time in %d ms"
					% [spans.size(), Time.get_ticks_msec() - t0])
		_bridge_spans = spans
		_bridge_spans_built = true
		_span_owner_index_ok = false
		if not spans.is_empty():
			var truncated := 0
			for s in spans:
				if s.get("truncated", false):
					truncated += 1
			print("[PlanetData] %d road/chasm crossing(s) found on '%s'"
					% [spans.size(), planet_name]
					+ (" — %d too oblique for a bridge" % truncated if truncated else ""))
	_bridge_spans_mutex.unlock()
	return _bridge_spans


## The crossings of the roads whose zones are all here; the others are set aside for [method retry_starved_bridge_plans].
func _find_spans_at_hand() -> Array:
	var spans: Array = []
	if not corundum_default_biome:
		return spans
	for road: Dictionary in get_whole_roads():
		var waits := _zones_on_their_way(PackedInt64Array(_grade_tiles(road).keys()))
		if waits.is_empty():
			spans.append_array(RoadBridge.find_spans_in_road(self, road))
		else:
			_span_roads.append({"road": road, "tiles": waits, "task_id": -1, "result_ref": [[]]})
	_mark_span_roads()
	return spans


## Those of the export tiles [param tiles] whose zones — theirs, or an ancestor's, written once for all it covers — are
## still on their way, each queued. [param most]: that many are enough, what follows them is kept unseen (0: all seen).
func _zones_on_their_way(tiles: PackedInt64Array, most: int = 0) -> PackedInt64Array:
	var pack = _ensure_modifier_pack()
	if remote_modifiers == null or pack == null or not pack.is_streamed():
		return PackedInt64Array()
	var levels: PackedInt64Array = pack.get_levels()
	var coarsest: int = int(levels[0]) if not levels.is_empty() else 1
	var out := PackedInt64Array()
	for i in tiles.size():
		var waits := modifiers_pending_at(tiles[i], export_nside)
		var ns := export_nside >> 1
		var ip := tiles[i] >> 2
		while ns >= coarsest:
			waits = pack.tile_state(ns, ip) == ModifierPack.TILE_PENDING or waits
			ns >>= 1
			ip >>= 2
		if waits:
			out.append(tiles[i])
			if out.size() == most:
				out.append_array(tiles.slice(i + 1))
				return out
	return out


func _mark_span_roads() -> void:
	var tiles := {}
	for entry: Dictionary in _span_roads:
		tiles.merge(_grade_tiles(entry["road"]))
	_span_road_tiles = tiles


## The crossings of the roads set aside, found on a worker once their zones are here and handed over to be planned. Main
## thread. [param budget_usec]: as [method retry_starved_bridge_plans].
func _collect_late_spans(budget_usec: int) -> void:
	var until := Time.get_ticks_usec() + budget_usec
	var searching := 0
	var looked := false  # at one road a call, whatever the budget
	for entry: Dictionary in _span_roads:
		searching += int(int(entry["task_id"]) >= 0)
	var unseen: Array[Dictionary] = []  # first in line for the next call
	var seen: Array[Dictionary] = []
	var found: Array = []
	for entry: Dictionary in _span_roads:
		if int(entry["task_id"]) >= 0:
			if WorkerThreadPool.is_task_completed(int(entry["task_id"])):
				PerfTasks.wait(int(entry["task_id"]), "planet_data")
				found.append_array(entry["result_ref"][0])
			else:
				seen.append(entry)
			continue
		if searching >= SPAN_SEARCHES or (looked and budget_usec > 0 and Time.get_ticks_usec() > until):
			unseen.append(entry)
			continue
		looked = true
		entry["tiles"] = _zones_on_their_way(entry["tiles"], SPAN_ZONES_ASKED)
		if (entry["tiles"] as PackedInt64Array).is_empty():
			var road: Dictionary = entry["road"]
			var result: Array = entry["result_ref"]
			entry["task_id"] = PerfTasks.add_task("terrain:crossings", func() -> void:
				result[0] = RoadBridge.find_spans_in_road(self, road), false, "crossings %s" % planet_name)
			searching += 1
		seen.append(entry)
	var ended := unseen.size() + seen.size() < _span_roads.size()
	unseen.append_array(seen)
	_span_roads = unseen
	if not ended:
		return
	for s: Dictionary in found:
		if not s.get("truncated", false):
			_starve_span(s, HEALPix.vec2pix_nest(export_nside, s["mid_dir"]))
	_mark_span_roads()
	_bridge_spans_mutex.lock()
	_bridge_spans = _bridge_spans + found
	_span_owner_index_ok = false
	_bridge_spans_mutex.unlock()


## Sets crossing [param s], in the middle of export tile [param ipix], aside to be planned later.
func _starve_span(s: Dictionary, ipix: int) -> void:
	_bridge_spans_starved.append(s)
	if _starved_span_tiles.has(ipix):
		return
	_starved_span_tiles[ipix] = true
	for nb: int in HEALPix.get_neighbors_nest(export_nside, ipix).values():
		if nb >= 0:
			_starved_span_tiles[nb] = true


## Waits for the crossings being searched and sets their roads aside again (their search answers at once: _grade_stop).
func _join_span_roads() -> void:
	for entry: Dictionary in _span_roads:
		if int(entry["task_id"]) >= 0:
			PerfTasks.wait(int(entry["task_id"]), "planet_data")
			entry["task_id"] = -1


func clear_bridge_spans() -> void:
	_grade_stop = true
	_join_span_roads()
	_grade_stop = false
	_span_roads.clear()
	_span_road_tiles = {}
	_bridge_spans_mutex.lock()
	_bridge_spans.clear()
	_bridge_spans_built = false
	_span_owner_index_ok = false
	_bridge_baked = {}
	_bridge_bake_checked = false
	_bridge_spans_mutex.unlock()
	clear_bridge_plans()
	clear_grade_profiles()


## The bridge settings for this planet, defaulting to a stock profile.
func get_bridge_profile() -> BridgeProfile:
	if bridge_profile != null:
		return bridge_profile
	if _bridge_profile_cache == null:
		_bridge_profile_cache = BridgeProfile.new()
	return _bridge_profile_cache


## Stable identity of a span. Mirrors PlanetTerrain's bridge-node key.
static func bridge_span_key(span: Dictionary) -> String:
	# Profile spans (railway / graded road) never collide with crack spans of
	# the same feature: they get a kind prefix.
	var kind := str(span.get("kind", ""))
	var prefix := ""
	if kind == GradeSettings.SPAN_KIND_RAILWAY:
		prefix = "rw_"
	elif kind == GradeSettings.SPAN_KIND_ROAD:
		prefix = "rp_"
	return "%sf%d_%d" % [prefix, int(span.get("feature_id", -1)),
			int(span.get("along_start", 0.0))]


## One whole road by feature id, from the same stitched set bridge detection
## walked — so a plan and its span describe the same polyline.
func get_whole_road(fid: int) -> Dictionary:
	_ensure_bridge_plans()
	return _whole_roads_by_fid.get(fid, {})


## The deck/ramp plan for [param span], or an empty dictionary when it has none.
func get_bridge_plan(span: Dictionary) -> Dictionary:
	_ensure_bridge_plans()
	_bridge_pub_mutex.lock()
	var plans := _bridge_plans
	_bridge_pub_mutex.unlock()
	return plans.get(bridge_span_key(span), {})


## Stretches of road [param fid] that a bridge occupies, as merged, sorted,
## non-overlapping [lo, hi] along-road intervals. The ribbon must not be drawn
## there: it would lie across the ramps and hang over the gorge.
func get_bridge_exclusions_for_feature(fid: int) -> Array:
	if not corundum_default_biome:
		return []
	_ensure_bridge_plans()
	_bridge_pub_mutex.lock()
	var excl := _bridge_excl
	_bridge_pub_mutex.unlock()
	return excl.get(fid, [])


## Build every deck/ramp plan now, on the calling thread.
##
## Call this on the MAIN thread at load time. The mesh workers cut the road
## ribbon out from under the ramps, and PlanetData's lazy caches are not
## thread-safe to populate — a worker filling this table while another reads it
## is the same race that once left patches of terrain untextured.
func warm_bridge_plans() -> void:
	# Rapatrier d'abord les tuiles des travées : elles sont peu nombreuses (37 sur
	# tarsis_3, une par gouffre, au niveau export) et sans elles la planification ne peut
	# que refuser. Sur un serveur fraîchement démarré c'est LA différence entre 21 ponts
	# et zéro tablier — donc entre un pont et un trou.
	#
	# AVANT _ensure_bridge_plans, donc hors du verrou : fetch_now bloque, et le tenir sous
	# _bridge_plans_mutex ferait attendre là tout worker demandant un plan.
	# Baked plans need no tile: nothing to fetch.
	var baked := _baked_bridges()
	if baked.is_empty():
		_prefetch_bridge_span_tiles(get_bridge_spans())
	elif not (baked.get("rebuild", {}) as Dictionary).is_empty():
		var changed: Array = []
		for span: Dictionary in baked.get("spans", []):
			if (baked.rebuild as Dictionary).has(bridge_span_key(span)):
				changed.append(span)
		_prefetch_bridge_span_tiles(changed)
	_ensure_bridge_plans()


func clear_bridge_plans() -> void:
	_bridge_plans_mutex.lock()
	# New tables, not cleared ones: a worker may still hold the published references.
	_bridge_pub_mutex.lock()
	_bridge_plans = {}
	_bridge_excl = {}
	_bridge_pub_mutex.unlock()
	_bridge_excl_raw.clear()
	_bridge_spans_starved.clear()
	_starved_span_tiles.clear()
	_whole_roads_by_fid.clear()
	_bridge_plans_built = false
	_bridge_plans_mutex.unlock()


## Plan every span in one pass. Call it from the main thread at load time
## (PlanetTerrain does); a worker thread reaching it first still works, but pays
## the tile reads inside the mutex.
func _ensure_bridge_plans() -> void:
	if _bridge_plans_built:
		return
	_bridge_plans_mutex.lock()
	if not _bridge_plans_built:
		_build_bridge_plans()
		_bridge_plans_built = true
	_bridge_plans_mutex.unlock()


## Rapatrie, en bloquant mais sous budget, les tuiles d'élévation dont la planification des
## travées a besoin. Appelé au chargement, sur le thread principal, hors du chemin critique
## — c'est exactement l'usage prévu de RemoteTileSource.fetch_now().
##
## Le budget existe pour une raison précise : fetch_now attend jusqu'à request_timeout_ms
## (10 s) par tuile. Sans borne, un service de tuiles en panne transformerait 37 travées en
## six minutes de démarrage bloqué. Ce qui n'est pas arrivé à temps n'est pas perdu : la
## travée part dans _bridge_spans_starved et le rattrapage la reprendra.
func _prefetch_bridge_span_tiles(spans: Array) -> void:
	if remote_source == null or spans.is_empty():
		return
	var deadline := Time.get_ticks_msec() + BRIDGE_PREFETCH_BUDGET_MS
	var wanted := {}
	for s in spans:
		if s.get("truncated", false):
			continue
		var ipix: int = HEALPix.vec2pix_nest(export_nside, s["mid_dir"])
		wanted[ipix] = true
	var got := 0
	for ipix: int in wanted:
		if Time.get_ticks_msec() > deadline:
			break
		if remote_source.fetch_now(export_nside, ipix):
			got += 1
	print("[PlanetData] préchargement des travées de '%s' : %d/%d tuile(s) n%d en %d ms max"
			% [planet_name, got, wanted.size(), export_nside, BRIDGE_PREFETCH_BUDGET_MS])


## Planifie UNE travée. Rend true si un plan en est sorti.
##
## Une travée refusée faute de tuile est mémorisée pour rattrapage ; une travée dont
## BridgePlan dit non est un refus définitif et n'est pas mémorisée.
## [param plans] is the table the plan goes into: the published one while it is first built, a copy
## during a catch-up (see _bridge_pub_mutex). _bridge_excl_raw is the writer's own and edited in place.
func _plan_one_span(s: Dictionary, profile: BridgeProfile, plans: Dictionary) -> bool:
	if s.get("truncated", false):
		return true      # Hors sujet, pas un échec : ne pas la compter comme sautée.
	var fid: int = int(s.get("feature_id", -1))
	var road: Dictionary = _whole_roads_by_fid.get(fid, {})
	if road.is_empty():
		return true
	# The tile is pinned to the span's own midpoint at export_nside, so the
	# plan cannot depend on which chunk asked for it — that dependency is
	# what let the client and the server disagree about a deck's altitude.
	var ipix: int = HEALPix.vec2pix_nest(export_nside, s["mid_dir"])
	# The terrain's own rule (TileResidency.tile_available): the tile, or — the
	# service pruned it, ~70 % of tarsis_3's n1024 tiles — its finest PUBLISHED
	# ancestor, which the sampler climbs to by itself. Demanding the export
	# tile itself refused every crossing on a pruned tile FOR GOOD (PRESENCE_NO):
	# ~8 700 of tarsis_3's 12 300 crossings left without a deck, the ribbon
	# running straight over the chasm.
	if not TileResidency.tile_available(self, ipix, export_nside):
		# No tile means sample_height_for_direction would silently fall back
		# to the global equirect map — a flatter, different surface, the one
		# that once put props kilometres above the terrain. Refusing here
		# keeps deck and ribbon consistent: no plan, no deck, and no cut.
		# Mais refuser DÉFINITIVEMENT laisserait le gouffre sans tablier, donc sans
		# collision : on met la travée de côté (et on demande la tuile qui manque,
		# elle ou son ancêtre publié) au lieu de l'abandonner — sauf si rien n'est
		# publié jusqu'en haut de la pyramide, auquel cas attendre serait attendre
		# pour rien et la file de rattrapage ne se viderait jamais.
		if modifiers_pending_at(ipix, export_nside):
			_starve_span(s, ipix)
			return false
		if remote_source == null:
			return false
		if TileResidency.finest_published_ancestor_state(self, ipix, export_nside, true) \
				== TileResidency.PUBLISHED_NONE:
			return false
		_starve_span(s, ipix)
		return false
	var before := climb_count()
	var plan := BridgePlan.compute(profile, s, road, radius,
			bridge_height_sampler(ipix), terrain_vertex_spacing_m())
	if climb_count() != before:
		_starve_span(s, ipix)  # it reaches the tile's border, and the one across is on its way
		return false
	if not bool(plan.get("ok", false)):
		return false
	plans[bridge_span_key(s)] = plan
	if not _bridge_excl_raw.has(fid):
		_bridge_excl_raw[fid] = []
	(_bridge_excl_raw[fid] as Array).append(
			Vector2(float(plan["excl_lo_along"]), float(plan["excl_hi_along"])))
	return true


## Refusionne les intervalles d'exclusion de chaque route.
##
## Fusionnés avant que quiconque les voie : deux gorges assez proches pour que leurs rampes
## se recouvrent laisseraient sinon un ruban en écharpe entre deux tabliers, c'est-à-dire un
## trou dans lequel on roule.
## [param fids]: only those roads (the rest is copied as published); every road when empty.
func _remerge_bridge_exclusions(fids: Dictionary = {}) -> void:
	var excl := {}
	if fids.is_empty():
		for fid: int in _bridge_excl_raw:
			excl[fid] = RoadCut.merge_intervals(_bridge_excl_raw[fid])
	else:
		excl = _bridge_excl.duplicate()
		for fid: int in fids:
			excl[fid] = RoadCut.merge_intervals(_bridge_excl_raw.get(fid, []))
	_bridge_pub_mutex.lock()
	_bridge_excl = excl
	_bridge_pub_mutex.unlock()


## Y a-t-il des travées en attente de leur tuile ?
func bridge_plans_incomplete() -> bool:
	return not _bridge_spans_starved.is_empty() or not _span_roads.is_empty()


## Rejoue les travées affamées, et elles seules. Rend la liste des clés de travées dont un
## plan vient de naître — vide si rien n'a bougé.
##
## Appelé périodiquement par PlanetTerrain tant que bridge_plans_incomplete() : ne parcourt
## que la poignée en attente, jamais les 37, donc le tick n'en souffre pas.
## [param budget_usec]: stops there, the crossings not looked at yet first in line for the next call (0: all of them).
func retry_starved_bridge_plans(budget_usec: int = 0) -> PackedStringArray:
	var born := PackedStringArray()
	_collect_late_spans(budget_usec)
	if _bridge_spans_starved.is_empty():
		_say_bridges_caught_up()
		return born
	_bridge_plans_mutex.lock()
	var pending := _bridge_spans_starved.duplicate()
	_bridge_spans_starved.clear()
	var profile := get_bridge_profile()
	var plans := _bridge_plans.duplicate()
	var fids := {}
	var until := Time.get_ticks_usec() + budget_usec
	for i in pending.size():
		if budget_usec > 0 and i > 0 and Time.get_ticks_usec() > until:
			var unseen := pending.slice(i)
			unseen.append_array(_bridge_spans_starved)
			_bridge_spans_starved = unseen
			break
		if _plan_one_span(pending[i], profile, plans):
			born.append(bridge_span_key(pending[i]))
			fids[int(pending[i].get("feature_id", -1))] = true
	_bridges_caught_up += born.size()
	if not born.is_empty():
		_bridge_pub_mutex.lock()
		_bridge_plans = plans
		_bridge_pub_mutex.unlock()
		_remerge_bridge_exclusions(fids)
	_bridge_plans_mutex.unlock()
	_say_bridges_caught_up()
	return born


## Once nothing is left to catch up: said once, and what is built from now on is kept on disk again.
func _say_bridges_caught_up() -> void:
	if bridge_plans_incomplete():
		return
	_starved_span_tiles.clear()
	print("[PlanetData] %d pont(s) planifié(s) en rattrapage sur '%s', aucune travée en attente" % [_bridges_caught_up, planet_name])
	_bridges_caught_up = 0


## The export tiles that the crossings [param keys] cut the road over, from one ramp's foot to the other's, and those that
## own their decks (a set).
func bridge_plan_tiles(keys: PackedStringArray) -> Dictionary:
	var out := {}
	for key in keys:
		var plan: Dictionary = _bridge_plans.get(key, {})
		var road: Dictionary = _whole_roads_by_fid.get(int(key.get_slice("_", 0).trim_prefix("f")), {})
		if plan.is_empty() or road.is_empty():
			continue
		out[HEALPix.vec2pix_nest(export_nside, plan["mid_dir"])] = true
		for t: float in [0.0, 0.5, 1.0]:
			var along := lerpf(float(plan["excl_lo_along"]), float(plan["excl_hi_along"]), t)
			out[HEALPix.vec2pix_nest(export_nside, GradeGeom.dir_at(road["centerline"], road["_cum_lengths"], along))] = true
	return out


func _build_bridge_plans() -> void:
	var spans := get_bridge_spans()
	for r in get_whole_roads():
		_whole_roads_by_fid[int(r.get("feature_id", -1))] = r
	if spans.is_empty():
		return
	var profile := get_bridge_profile()
	var skipped := 0
	var baked := _baked_bridges()
	# Built aside and published at the end (see _bridge_pub_mutex).
	var built := {}
	if not baked.is_empty():
		# Baked with every tile at hand: no span waits for one here.
		var plans: Dictionary = baked.get("plans", {})
		# Read once, the key made once a span: 14 107 crossings on tarsis_3, each key formatted three times
		# and the rebuild set looked up again, were 224 ms of the frame the planet was made in (2026-11-28).
		var rebuild: Dictionary = baked.get("rebuild", {})
		var any_rebuild := not rebuild.is_empty()
		for s in spans:
			if s.get("truncated", false):
				continue
			var key := bridge_span_key(s)
			if any_rebuild and rebuild.has(key):
				if not _plan_one_span(s, profile, built):
					skipped += 1
				continue
			var plan: Dictionary = plans.get(key, {})
			if plan.is_empty():
				skipped += 1
				continue
			built[key] = plan
			var fid: int = int(s.get("feature_id", -1))
			var raw: Variant = _bridge_excl_raw.get(fid)
			if raw == null:
				raw = []
				_bridge_excl_raw[fid] = raw
			(raw as Array).append(Vector2(float(plan["excl_lo_along"]), float(plan["excl_hi_along"])))
	else:
		for s in spans:
			if not _plan_one_span(s, profile, built):
				skipped += 1
	_bridge_pub_mutex.lock()
	_bridge_plans = built
	_bridge_pub_mutex.unlock()
	_remerge_bridge_exclusions()
	var stranded: PackedStringArray = []
	var steepened := 0
	for k in _bridge_plans:
		var pl: Dictionary = _bridge_plans[k]
		if bool(pl.get("clamped", false)):
			stranded.append("%s (rims differ by %.0f m)"
					% [k, absf(float(pl["start_alt_m"]) - float(pl["end_alt_m"]))])
		if bool(pl.get("steepened", false)):
			steepened += 1
	print("[PlanetData] %d bridge plan(s) on '%s'" % [_bridge_plans.size(), planet_name]
			+ (" — %d skipped" % skipped if skipped else "")
			+ (" — %d ramp(s) steepened to reach falling ground" % steepened if steepened else "")
			+ (" — %d abutment(s) left on a step" % stranded.size() if stranded.size() else ""))
	if stranded.size() > 0:
		# Named, not counted: these crossings need re-routing in QGIS, and a
		# bare number gives nobody anything to act on.
		push_warning("[PlanetData] '%s': no ramp can reach the ground at %s. "
				% [planet_name, ", ".join(stranded)]
				+ "Even sloping the deck to its cap leaves more height than a "
				+ "ramp can make up — the road crosses a cliff rather than a "
				+ "gorge, or ends at one. Re-route it or move the crossing.")


# ── Grade-limited lines (railways, graded roads) ──────────────────────────

## Does this planet's modifier pack carry at least one railway? Cheap and
## available before the profiles are built: the pack's string table lists
## every road_type it interns. Gates the RAIL-only work (modules, rail
## collision); the profile machinery asks has_profiled_lines() instead.
func has_railways() -> bool:
	if _has_railways >= 0:
		return _has_railways == 1
	var pack = _ensure_modifier_pack()
	if pack == null:
		# Not memoised: the pack may simply not be configured yet.
		return false
	var strings: Array = pack.get_manifest().get("strings", [])
	var found := strings.has("railway")
	_has_railways = 1 if found else 0
	return found


## Does this planet carry a region of a biome with a relief noise
## (BiomeDefinition.relief_*)? The pack's string table interns every zone's
## biome_type, so this is known before any tile is read. Gates the fine server
## collision: the relief exists in the mesh only where the grid can carry it,
## and the collision must be on that same grid.
func has_relief_biomes() -> bool:
	if _has_relief_biomes >= 0:
		return _has_relief_biomes == 1
	var pack = _ensure_modifier_pack()
	if pack == null:
		return false
	var strings: Array = pack.get_manifest().get("strings", [])
	var found := false
	_auto_load_all_biomes()
	for bd in _all_biomes:
		if bd != null and bd.has_relief() and strings.has(bd.biome_type):
			found = true
			break
	_has_relief_biomes = 1 if found else 0
	return found


## Fingerprint of the biome regions part (parts/biomes.dsmpart) as echoed into
## the pack manifest, "" when the pack has no regions. PlanetTerrain folds it
## into the chunk cache key.
func populate_fingerprint() -> String:
	var pack = _ensure_modifier_pack()
	if pack == null:
		return ""
	var parts: Dictionary = pack.get_manifest().get("parts", {})
	return str((parts.get("populate", {}) as Dictionary).get("fingerprint", ""))


## Does this planet carry procedural relief — a mountain, ridge, volcano or
## rocky terrain part in the pack, or the debug / test injection? (Volcanoes
## and rock fields ride the mountain machinery: "mountains" below means all
## four.) Gates the fine server collision
## like the relief biomes: the mountains exist in the mesh only where the
## grid carries their octaves, and the collision must be on that same grid.
func has_mountains() -> bool:
	if _has_mountains >= 0:
		return _has_mountains == 1
	warm_mountains()
	return _has_mountains == 1


## [method has_mountains] without the resolve: true only once warm_mountains
## has run (main thread) and found features. What a chunk worker may ask —
## resolving from a worker would warm the mountains under the profiles and
## bridge plans already built without them.
func mountains_active() -> bool:
	return _has_mountains == 1


## Resolve has_mountains() and the finest pitch, and build the debug features.
## MAIN THREAD, before the first chunk task (PlanetTerrain.initialize does it
## before the bridge spans, whose profiles must already see the relief).
func warm_mountains() -> void:
	NativeScript.warm()
	_mtn_finest_spacing = terrain_vertex_spacing_m()
	crack_noise()  # built here, on the main thread, before any chunk worker asks
	# The same for every lazy static a mesh task reaches. Each marks itself tried, then
	# loads a C# script (ResourceLoader, off the main thread) and assigns a static the
	# other tasks are reading; the HEALPix tables resize two static arrays. The first ~10
	# tasks of a cold start all got there at once: native crashes ~5 s into the menu
	# (2026-10-01).
	TileFrame.native_available()
	MountainRelief.native_available()
	VolcanoRelief.native_available()
	RockFieldRelief.native_available()
	GradeBed.native_available()
	HEALPix._build_tables()
	RockImpurity.warm()  # rule_of is read lock-free by every task: filled now, never written again
	warm_biome_cache()  # the crack and corundum rules ask for biomes; the star map's offline copy came here cold
	var found := false
	var pack = _ensure_modifier_pack()
	if pack != null:
		var parts: Dictionary = pack.get_manifest().get("parts", {})
		for kind in ["mountain", "ridge", "volcano", "rocky"]:
			var counts: Dictionary = (parts.get(kind, {}) as Dictionary).get("counts", {})
			if int(counts.get("features", 0)) > 0:
				found = true
	if not found and (debug_mountain_enabled or debug_volcano_enabled or debug_rock_enabled) \
			and not _has_mtn_overrides():
		_build_debug_mountains()
	if _has_mtn_overrides():
		found = true
	_has_mountains = 1 if found else 0


## Tests / tools: stand-in features for the whole planet (every tile returns
## them). [param zones] / [param ridges] / [param volcanoes] / [param rocks] are
## record Dictionaries in the pack's decoded shape (see
## ModifierPack._decode_populate + MountainRelief.prepare_* /
## VolcanoRelief.prepare / RockFieldRelief.prepare).
## Main thread only; call before any chunk is built.
func set_mountain_overrides(zones: Array, ridges: Array, volcanoes: Array = [],
		rocks: Array = []) -> void:
	_mtn_override_zones.clear()
	_mtn_override_ridges.clear()
	_mtn_override_volcanoes.clear()
	_mtn_override_rocks.clear()
	var mpd := radius * PI / 180.0
	for z in zones:
		_mtn_override_zones.append(MountainRelief.prepare_zone(z, mpd))
	for r in ridges:
		_mtn_override_ridges.append(MountainRelief.prepare_ridge(r, mpd))
	for v in volcanoes:
		_mtn_override_volcanoes.append(VolcanoRelief.prepare(v))
	for r in rocks:
		_mtn_override_rocks.append(RockFieldRelief.prepare(r))
	_mtn_override_set = MountainRelief.build_set(_mtn_override_zones, _mtn_override_ridges,
			_mtn_override_volcanoes, _mtn_override_rocks)
	_has_mountains = -1
	warm_mountains()


func _has_mtn_overrides() -> bool:
	return not _mtn_override_zones.is_empty() or not _mtn_override_ridges.is_empty() \
			or not _mtn_override_volcanoes.is_empty() or not _mtn_override_rocks.is_empty()


func _build_debug_mountains() -> void:
	var zones: Array = []
	var ridges: Array = []
	var volcanoes: Array = []
	if debug_volcano_enabled:
		var rec := VolcanoRelief.debug_record(debug_volcano_type, debug_volcano_lonlat,
				debug_volcano_style)
		# A debug flow leaving its lava lake tilts the rim toward it (the exporter's rule).
		if debug_lava_enabled:
			rec.merge(VolcanoRelief.lake_breach(rec, [debug_lava_points], radius), true)
		volcanoes.append(rec)
	var rocks: Array = _debug_rock_records() if debug_rock_enabled else []
	if not debug_mountain_enabled:
		set_mountain_overrides(zones, ridges, volcanoes, rocks)
		return
	if debug_mountain_radius_km > 0.0:
		var mpd := radius * PI / 180.0
		var r_deg := debug_mountain_radius_km * 1000.0 / mpd
		var lat_c := PortableMath.cosine(deg_to_rad(clampf(debug_mountain_lonlat.y, -89.5, 89.5)))
		var poly := PackedVector2Array()
		for i in 32:
			var a := TAU * float(i) / 32.0
			poly.append(debug_mountain_lonlat + Vector2(PortableMath.cosine(a) * r_deg / maxf(lat_c, 0.05), PortableMath.sine(a) * r_deg))
		var z := debug_mountain_style.duplicate()
		z["coverage"] = "partial"
		z["polygon"] = poly
		z["name"] = "debug"
		zones.append(z)
	if debug_ridge_points.size() >= 2:
		var rd := debug_ridge_style.duplicate()
		rd["polygon"] = debug_ridge_points
		rd["name"] = "debug"
		ridges.append(rd)
	set_mountain_overrides(zones, ridges, volcanoes, rocks)


## The five debug rocky_terrain records (see debug_rock_enabled): one disc
## per ruggedness level, eastward, each with its joint / butte means measured
## the way the exporter does.
func _debug_rock_records() -> Array:
	var out: Array = []
	var mpd := radius * PI / 180.0
	var lat_c := maxf(PortableMath.cosine(deg_to_rad(clampf(debug_rock_lonlat.y, -89.5, 89.5))), 0.05)
	var step_deg := 2.5 * debug_rock_radius_km * 1000.0 / mpd / lat_c
	for i in RockFieldRelief.LEVELS.size():
		var props := RockFieldRelief.resolve_debug(RockFieldRelief.LEVELS[i], debug_rock_style,
				debug_rock_overrides)
		var rec := RockFieldRelief.debug_record(debug_rock_lonlat + Vector2(step_deg * i, 0.0),
				debug_rock_radius_km, radius, props)
		rec["name"] = "debug_" + RockFieldRelief.LEVELS[i]
		var means := RockFieldRelief.term_means(RockFieldRelief.prepare(rec), radius)
		rec["joint_mean_m"] = means.x
		rec["butte_mean_m"] = means.y
		out.append(rec)
	return out


## Fingerprint of the mountain and ridge parts as echoed into the pack
## manifest ("" without them) — PlanetTerrain folds it into the cache key.
func mountain_fingerprint() -> String:
	var pack = _ensure_modifier_pack()
	if pack == null:
		return ""
	var parts: Dictionary = pack.get_manifest().get("parts", {})
	var a := str((parts.get("mountain", {}) as Dictionary).get("fingerprint", ""))
	var b := str((parts.get("ridge", {}) as Dictionary).get("fingerprint", ""))
	var c := str((parts.get("volcano", {}) as Dictionary).get("fingerprint", ""))
	var d := str((parts.get("rocky", {}) as Dictionary).get("fingerprint", ""))
	if a == "" and b == "" and c == "" and d == "":
		return ""
	# Without a volcano / rocky part the key is the one planets had before
	# those existed — their chunk caches stay valid.
	if d != "":
		return (a + "-" + b + "-" + c + "-rk" + d).sha1_text().substr(0, 12)
	if c == "":
		return (a + "-" + b).sha1_text().substr(0, 12)
	return (a + "-" + b + "-" + c).sha1_text().substr(0, 12)


## Identity of the road part ("" without one) — PlanetTerrain folds it into the chunk cache
## key: the road ribbons, beds and cuttings are baked into a chunk's mesh and collision, and a
## cached chunk from before a road re-export showed the road stopping at its edge (tarsis_3,
## 39.49 W 24.73 N, 2026-11-26). The part's own fingerprint (export_roads.py), else its whole
## manifest entry: generated_at changes at every export, so an older pack re-keys too.
## The modifier pack's own digest of everything in it (manifest "data_version", link_modifiers.py), "" without
## a pack or for a pack written before it: craters, rivers, radial features and every part no fingerprint of
## its own keys reach the chunk cache through it.
func modifier_data_version() -> String:
	var pack = _ensure_modifier_pack()
	if pack == null:
		return ""
	return str(pack.get_manifest().get("data_version", ""))


func road_fingerprint() -> String:
	var pack = _ensure_modifier_pack()
	if pack == null:
		return ""
	var parts: Dictionary = pack.get_manifest().get("parts", {})
	var road: Dictionary = parts.get("road", {})
	if road.is_empty():
		return ""
	var fp := str(road.get("fingerprint", ""))
	if fp == "":
		fp = JSON.stringify(road, "", true).sha1_text()
	return fp.substr(0, 12)


## Fingerprint of the pack's rocky terrain part ("" without one).
func rocky_fingerprint() -> String:
	var pack = _ensure_modifier_pack()
	if pack == null:
		return ""
	var parts: Dictionary = pack.get_manifest().get("parts", {})
	return str((parts.get("rocky", {}) as Dictionary).get("fingerprint", ""))


## Fingerprint of the pack's volcano part ("" without one).
func volcano_fingerprint() -> String:
	var pack = _ensure_modifier_pack()
	if pack == null:
		return ""
	var parts: Dictionary = pack.get_manifest().get("parts", {})
	return str((parts.get("volcano", {}) as Dictionary).get("fingerprint", ""))


## What the Dying Mountain massifs add to the chunk cache key: "" on a planet without any (its key stays byte for
## byte), MountainRelief.DM_MASSIF_VERSION otherwise. The coarsest level of the pack holds every massif.
func dm_massif_signature() -> String:
	if mountain_fingerprint() == "":
		return ""
	for ip in 12:
		for z: MountainRelief.Zone in get_chunk_mountain_zones(1, ip):
			if z.dm != null:
				return "_dmm%d" % MountainRelief.DM_MASSIF_VERSION
	return ""


## What the Dying Mountain volcanoes add to the chunk cache key and to the line bake's: "" on a planet without
## any (its keys stay byte for byte), VolcanoRelief.DM_VERSION otherwise.
func dm_volcano_signature() -> String:
	if volcano_fingerprint() == "":
		return ""
	for ip in 12:
		for v: VolcanoRelief.Volcano in get_chunk_volcanoes(1, ip):
			if v.dm != null:
				return "_dmv%d" % VolcanoRelief.DM_VERSION
	return ""


## Identity of the ridge part ("" without one): PlanetTerrain keys the Dying Mountain chains' terrain on it.
func ridge_fingerprint() -> String:
	var pack = _ensure_modifier_pack()
	if pack == null:
		return ""
	var parts: Dictionary = pack.get_manifest().get("parts", {})
	return str((parts.get("ridge", {}) as Dictionary).get("fingerprint", ""))


## Prepared mountain_range zones for the pack tile ([param level], [param ipix])
## — `level` ≤ export_nside, the kind is baked n1..export_nside. Overrides
## replace the pack wholesale (debug / tests).
func get_chunk_mountain_zones(level: int, ipix: int) -> Array:
	if _has_mtn_overrides():
		return _mtn_override_zones
	return get_chunk_modifiers(level, ipix).get("mountain_zones", [])


func get_chunk_ridges(level: int, ipix: int) -> Array:
	if _has_mtn_overrides():
		return _mtn_override_ridges
	return get_chunk_modifiers(level, ipix).get("ridge_lines", [])


## Prepared volcanoes (VolcanoRelief.Volcano) of the pack tile — same levels
## and override rule as the zones.
func get_chunk_volcanoes(level: int, ipix: int) -> Array:
	if _has_mtn_overrides():
		return _mtn_override_volcanoes
	return get_chunk_modifiers(level, ipix).get("volcanoes", [])


## Prepared rocky_terrain fields (RockFieldRelief.Field) of the pack tile —
## same levels and override rule as the zones.
func get_chunk_rock_fields(level: int, ipix: int) -> Array:
	if _has_mtn_overrides():
		return _mtn_override_rocks
	return get_chunk_modifiers(level, ipix).get("rock_fields", [])


## The MountainSetNative of that tile (null → GDScript path over the lists).
func get_chunk_mountain_set(level: int, ipix: int) -> RefCounted:
	if _has_mtn_overrides():
		return _mtn_override_set
	return get_chunk_modifiers(level, ipix).get("mountain_set", null)


## Give [param frame] the mountain features of chunk (hp_nside, hp_ipix): the
## records of its export-level tile — or, for a chunk coarser than that, of
## its own level (a 3 km massif must show from LOD 3). Called right after
## make_tile_frame() by both chunk builders; the stitch shares the frame.
func prepare_mountain_frame(frame: TileFrame, hp_nside: int, hp_ipix: int) -> void:
	if frame == null:
		return
	if _cy_tiles != null and hp_nside > 0 and hp_ipix >= 0:
		# The pack's canyon lines of this chunk's tile and of the tiles across its borders (the canonical tile of a
		# border vertex, the normals' probes): registered now, the C# half answers every sample without a miss.
		prepare_pack_canyons_around(hp_ipix, hp_nside)
	if _dunes_on and hp_nside >= export_nside and hp_ipix >= 0:
		# The dune mask of this chunk's export tile, registered now: the C# half answers without a miss (the tiles
		# across its borders register on their first sample).
		var dune_ip := hp_ipix
		var dune_ns := hp_nside
		while dune_ns > export_nside:
			dune_ip >>= 2
			dune_ns >>= 1
		dune_mask(dune_ip)
	if _has_mountains != 1 or hp_nside <= 0 or hp_ipix < 0:
		frame.mtn_ready = true
		return
	var level := hp_nside
	var ip := hp_ipix
	while level > export_nside:
		ip >>= 2
		level >>= 1
	frame.mtn = get_chunk_mountain_zones(level, ip)
	frame.rdg = get_chunk_ridges(level, ip)
	frame.vol = get_chunk_volcanoes(level, ip)
	frame.rck = get_chunk_rock_fields(level, ip)
	frame.mtn_set = get_chunk_mountain_set(level, ip)
	frame.mtn_ready = true
	if frame.native != null:
		# A null set with no feature is a mountain planet's plain tile: the sampler adds 0.0, and the
		# C# half has to add it too.
		frame.native.SetMountains(frame.mtn_set, _mtn_finest_spacing)
		frame.native_ok = _native_frame_ok(frame)


## The mountain offset (m) at [param dir] — see sample_height_for_direction.
## Worker-thread safe: the frame is the caller's own, get_chunk_modifiers has
## its mutex, and MountainRelief is pure.
func _mountain_offset(dir: Vector3, frame: TileFrame, vtx_spacing_m: float) -> float:
	var zones: Array
	var ridges: Array
	var volcanoes: Array
	var mset: RefCounted
	if frame != null and frame.mtn_ready:
		zones = frame.mtn
		ridges = frame.rdg
		volcanoes = frame.vol
		mset = frame.mtn_set
	else:
		var ip := HEALPix.vec2pix_nest(export_nside, dir)
		mset = get_chunk_mountain_set(export_nside, ip)
		if mset == null:
			zones = get_chunk_mountain_zones(export_nside, ip)
			ridges = get_chunk_ridges(export_nside, ip)
			volcanoes = get_chunk_volcanoes(export_nside, ip)
	var eff := maxf(vtx_spacing_m, _mtn_finest_spacing)
	if mset != null:
		return mset.Offset(dir, radius, eff)
	if zones.is_empty() and ridges.is_empty() and volcanoes.is_empty():
		return 0.0
	return MountainRelief.offset(dir, radius, zones, ridges, eff, volcanoes)


## The rocky terrain's offset (m) at [param dir] over a ground at
## [param h_below] (heightmap + mountains) — see sample_height_for_direction.
## Same frame / tile resolution and thread rules as [method _mountain_offset].
func _rock_offset(dir: Vector3, frame: TileFrame, vtx_spacing_m: float, h_below: float) -> float:
	var fields: Array
	var mset: RefCounted
	if frame != null and frame.mtn_ready:
		fields = frame.rck
		mset = frame.mtn_set
	else:
		var ip := HEALPix.vec2pix_nest(export_nside, dir)
		fields = get_chunk_rock_fields(export_nside, ip)
		mset = get_chunk_mountain_set(export_nside, ip)
	if fields.is_empty():
		return 0.0
	var eff := maxf(vtx_spacing_m, _mtn_finest_spacing)
	if mset != null:
		return mset.Rock(dir, radius, eff, h_below)
	return RockFieldRelief.offset(dir, radius, fields, eff, h_below)


## What the terrain shader draws of the rocky terrain at [param dir]:
## (intensity × envelope, small-block size in metres, level) of the strongest
## field there — Vector3.ZERO outside every field (RockFieldRelief.surface).
## Pitch-free; the chunk builders bake it into CUSTOM1.
func rock_surface(dir: Vector3, frame: TileFrame = null) -> Vector3:
	if _has_mountains != 1:
		return Vector3.ZERO
	var fields: Array
	var mset: RefCounted
	if frame != null and frame.mtn_ready:
		fields = frame.rck
		mset = frame.mtn_set
	else:
		var ip := HEALPix.vec2pix_nest(export_nside, dir)
		fields = get_chunk_rock_fields(export_nside, ip)
		mset = get_chunk_mountain_set(export_nside, ip)
	if fields.is_empty():
		return Vector3.ZERO
	if mset != null:
		return mset.RockSurface(dir, radius)
	return RockFieldRelief.surface(dir, radius, fields)


## How deep inside a massif [param dir] is — MountainRelief.core over the
## same features [method _mountain_offset] sums, 0 without mountains. Feeds
## the rock impurity fields (RockImpurity): the chunk builders bake it into
## the vertex colours, the server reads it at a mined point. Worker-thread
## safe for the same reasons as the offset.
func mountain_core(dir: Vector3, frame: TileFrame = null) -> float:
	if _has_mountains != 1:
		return 0.0
	var zones: Array
	var ridges: Array
	var volcanoes: Array
	var mset: RefCounted
	if frame != null and frame.mtn_ready:
		zones = frame.mtn
		ridges = frame.rdg
		volcanoes = frame.vol
		mset = frame.mtn_set
	else:
		var ip := HEALPix.vec2pix_nest(export_nside, dir)
		mset = get_chunk_mountain_set(export_nside, ip)
		if mset == null:
			zones = get_chunk_mountain_zones(export_nside, ip)
			ridges = get_chunk_ridges(export_nside, ip)
			volcanoes = get_chunk_volcanoes(export_nside, ip)
	if mset != null:
		return mset.Core(dir, radius)
	if zones.is_empty() and ridges.is_empty() and volcanoes.is_empty():
		return 0.0
	return MountainRelief.core(dir, radius, zones, ridges, volcanoes)


## How much the ground along [param dir] belongs to a mountain feature
## (MountainRelief.mask over crack_mountain_fade_m, in [0, 1]) — 0 without
## mountains. Same frame / tile resolution as [method mountain_core].
func mountain_mask(dir: Vector3, frame: TileFrame = null) -> float:
	if _has_mountains != 1:
		return 0.0
	var zones: Array
	var ridges: Array
	var volcanoes: Array
	var mset: RefCounted
	if frame != null and frame.mtn_ready:
		zones = frame.mtn
		ridges = frame.rdg
		volcanoes = frame.vol
		mset = frame.mtn_set
	else:
		var ip := HEALPix.vec2pix_nest(export_nside, dir)
		mset = get_chunk_mountain_set(export_nside, ip)
		if mset == null:
			zones = get_chunk_mountain_zones(export_nside, ip)
			ridges = get_chunk_ridges(export_nside, ip)
			volcanoes = get_chunk_volcanoes(export_nside, ip)
	if mset != null:
		return mset.Mask(dir, radius, crack_mountain_fade_m)
	if zones.is_empty() and ridges.is_empty() and volcanoes.is_empty():
		return 0.0
	return MountainRelief.mask(dir, radius, zones, ridges, crack_mountain_fade_m, volcanoes)


## The volcanoes whose SUMMIT lies in chunk (hp_nside, hp_ipix) — each one
## owned by exactly one chunk per level, for the per-volcano nodes (lava lake,
## plume). Reads the chunk's export-level ancestor tile (its own level when
## coarser), like prepare_mountain_frame.
func volcanoes_owned_by(hp_nside: int, hp_ipix: int) -> Array:
	if _has_mountains != 1 or hp_nside <= 0 or hp_ipix < 0:
		return []
	var level := hp_nside
	var ip := hp_ipix
	while level > export_nside:
		ip >>= 2
		level >>= 1
	var out: Array = []
	for v in get_chunk_volcanoes(level, ip):
		if HEALPix.vec2pix_nest(hp_nside, (v as VolcanoRelief.Volcano).c) == hp_ipix:
			out.append(v)
	return out


## Surface of [param v]'s lava lake (m, same unit as sample_height_for_direction):
## the ground at the crater's centre — the crater floor — plus lake_fill_m.
## Relief only (no crack), full detail: the same number on every machine.
func volcano_lake_level(v: VolcanoRelief.Volcano) -> float:
	# A Dying Mountain volcano's terrain lies sink() under its crater floor (the fine mesh is the surface).
	var sunk := v.dm.sink() if v.dm != null else 0.0
	return sample_height_for_direction(v.c, -1, -1, Vector2i(-1, -1), null, -1, null, 0.0,
			CrackCarve.NONE) + sunk + v.fill


## Does this planet carry any road at all (the pack's road part has features)?
## Gates the fine server collision: a road is an 8 cm slab with its own
## collision (RoadRibbon), which only makes sense on the grid the mesh uses.
func has_roads() -> bool:
	if not _village_roads.is_empty():
		return true
	if _has_roads >= 0:
		return _has_roads == 1
	var pack = _ensure_modifier_pack()
	if pack == null:
		return false
	var parts: Dictionary = pack.get_manifest().get("parts", {})
	var road_part: Dictionary = parts.get("road", {})
	var counts: Dictionary = road_part.get("counts", {})
	var found := int(counts.get("features", 0)) > 0
	_has_roads = 1 if found else 0
	return found


## Does this planet carry any line that rides a grade-limited profile — a
## railway, or a highway / road exported with a max slope? The road part
## manifest counts the latter ("profiled_roads", written by export_roads.py),
## so the answer is known before any tile is read.
func has_profiled_lines() -> bool:
	if _has_profiled_lines >= 0:
		return _has_profiled_lines == 1
	var pack = _ensure_modifier_pack()
	if pack == null:
		return false
	var found := has_railways() or has_lava()
	if not found:
		var parts: Dictionary = pack.get_manifest().get("parts", {})
		var road_part: Dictionary = parts.get("road", {})
		found = int(road_part.get("profiled_roads", 0)) > 0
	_has_profiled_lines = 1 if found else 0
	return found


## Build every profile now, on the calling thread. Call it on the MAIN
## thread at load time, right after warm_bridge_plans(): the bed builders on
## the mesh workers read these tables, and PlanetData's lazy caches are not
## thread-safe to populate.
func warm_grade_profiles() -> void:
	if not has_profiled_lines():
		return
	# Outside the lock, like the bridge prefetch: fetch_now blocks.
	_prefetch_grade_tiles()
	_ensure_grade_profiles()


## Wait for the profiles being computed and the line bake being read, before the planet goes
## (PlanetTerrain._join_worker_tasks). They run on this object: left running while it is freed, they read
## freed memory, and nothing ever waited for them. A profile is seconds of terrain reading: it is cut short
## (_grade_stop), thrown away, and its line set aside again as starved -- profiled anew if a terrain comes
## back to this planet.
func join_grade_jobs() -> void:
	if _bake_read_task >= 0:
		_wait_line_bake()
	if _grade_pending.is_empty() and _span_roads.is_empty():
		return
	_grade_stop = true
	_join_span_roads()
	for fid: int in _grade_pending.keys():
		var entry: Dictionary = _grade_pending[fid]
		PerfTasks.wait(int(entry["task_id"]), "planet_data")
		_grade_starved.append({"road": entry["road"], "tiles": entry["tiles"]})
	_grade_pending.clear()
	_grade_stop = false


func clear_grade_profiles() -> void:
	# A task in flight cannot be cancelled: let it finish, then forget it.
	for fid: int in _grade_pending.keys():
		PerfTasks.wait(int((_grade_pending[fid] as Dictionary)["task_id"]), "planet_data")
	_grade_pending.clear()
	_grade_mutex.lock()
	# New tables, not cleared ones: a worker may still hold the published references.
	_grade_pub_mutex.lock()
	_grade_profiles = {}
	_grade_spans = []
	_grade_plans = {}
	_grade_excl = {}
	_grade_pub_mutex.unlock()
	_span_owner_index_ok = false
	_grade_starved.clear()
	_grade_starved_tiles.clear()
	_grade_tiles_by_fid.clear()
	_carve_pieces_cache.clear()
	_grade_baked.clear()
	_grade_bake_tried = false
	_line_from_bake.clear()
	_profiled_by_fid.clear()
	_lava_bake_exclusions = null
	_grade_built = false
	_has_railways = -1
	_has_profiled_lines = -1
	_has_relief_biomes = -1
	_has_lava = -1
	_dbg_lava_mutex.lock()
	_dbg_lava_whole.clear()
	_dbg_lava_pieces.clear()
	_dbg_lava_mutex.unlock()
	_grade_mutex.unlock()


## The profile of line [param fid], or {} when it has none (not profiled, or
## its terrain tiles were not available when the profiles were built).
##
## [param hp_nside], for a chunk builder: a chunk coarser than the line-bake regions (LineBake.REGION_NSIDE)
## of a streamed bake gets the line on the header's knots alone (one every few km), never refined by the
## regions merged since. It covers dozens of regions and cannot wait for them all, so on the merged knots
## its ground changed with where the player had been, and it was kept out of the disk cache, rebuilt
## 1-27 s at every arrival. At that scale (quads of tens of km) the two profiles look the same.
func get_grade_profile(fid: int, hp_nside: int = 0) -> Dictionary:
	if not has_profiled_lines():
		return {}
	if hp_nside > 0 and hp_nside < LineBake.REGION_NSIDE and _line_streamed() and _line_from_bake.has(fid):
		var head: Dictionary = _line_head_profiles.get(fid, {})
		if not head.is_empty():
			return head
	_ensure_grade_profiles()
	_grade_pub_mutex.lock()
	var profiles := _grade_profiles
	_grade_pub_mutex.unlock()
	return profiles.get(fid, {})


## Every line profile that is KNOWN without working for one, feature_id →
## profile: the ones built when the planet has built them, the baked ones
## otherwise. Never starts a profile and never waits for a tile — for a reader
## that only draws what there is (the star chart marking the tunnels), on a
## planet that may not even be loaded. A baked profile is taken as it is: its
## line is not re-hashed against the pack. Main thread (reads the bake once).
func known_grade_profiles() -> Dictionary:
	if not has_profiled_lines():
		return {}
	if _grade_built:
		return _grade_profiles
	_ensure_grade_bake()
	var out := {}
	for fid: Variant in _grade_baked:
		out[int(fid)] = (_grade_baked[fid] as Dictionary).get("profile", {})
	return out


## Every chasm crossing that is KNOWN without walking a road for it, in
## RoadBridge's shape: the ones found when the planet has found them, the
## baked ones otherwise — see [method known_grade_profiles], same reader.
func known_bridge_spans() -> Array:
	# A streamed regional bake holds the crossings of the regions merged so far only: the chart
	# reads every one from its header.
	if _bridge_spans_built and not (_line_streamed() and not _bridge_baked.is_empty()):
		return _bridge_spans
	var baked := _baked_bridges()
	if baked.is_empty():
		return []
	if _line_streamed():
		if _line_star_spans.is_empty():
			_line_star_spans = LineBake.star_spans(_line_header)
		return _line_star_spans
	return baked.get("spans", [])


## Every viaduct span of every profiled line (kind railway / profiled_road),
## in RoadBridge's shape.
func get_grade_spans() -> Array:
	if not has_profiled_lines():
		return []
	_ensure_grade_profiles()
	_grade_pub_mutex.lock()
	var spans := _grade_spans
	_grade_pub_mutex.unlock()
	return spans


## The spans a chunk on export pixel [param eipix] owns — same answer as
## RoadBridge.spans_owned_by(get_bridge_spans() + get_grade_spans(),
## export_nside, eipix), from an index instead of a walk over every span of
## the body: that walk was 3-5 ms per chunk assembled on tarsis_3 (~830 spans,
## ClientPerf asm:bridges, 2026-09-24). Main thread only, like its callers.
func spans_owned_by_export_pixel(eipix: int) -> Array:
	if not _span_owner_index_ok:
		var idx := {}
		var streamed := _line_streamed()
		for s in get_bridge_spans() + get_grade_spans():
			# A viaduct whose region is not merged stands on the header's decimated knots: its
			# deck waits for the exact ones (the chunk that owns it waits for that region).
			if streamed and not _line_regions_done.has(
					HEALPix.vec2pix_nest(LineBake.REGION_NSIDE, s["mid_dir"])):
				continue
			var p := HEALPix.vec2pix_nest(export_nside, s["mid_dir"])
			if not idx.has(p):
				idx[p] = []
			(idx[p] as Array).append(s)
		_span_owner_index = idx
		_span_owner_index_ok = true
	return _span_owner_index.get(eipix, [])


## The deck plan of a viaduct [param span], or {} when it has none.
func get_grade_plan(span: Dictionary) -> Dictionary:
	if not has_profiled_lines():
		return {}
	_ensure_grade_profiles()
	_grade_pub_mutex.lock()
	var plans := _grade_plans
	_grade_pub_mutex.unlock()
	return plans.get(bridge_span_key(span), {})


## Stretches of line [param fid] a viaduct deck occupies, as merged, sorted
## [lo, hi] along-intervals. The bed must not be built there.
func get_grade_exclusions_for_feature(fid: int) -> Array:
	if not has_profiled_lines():
		return []
	_ensure_grade_profiles()
	_grade_pub_mutex.lock()
	var excl := _grade_excl
	_grade_pub_mutex.unlock()
	return excl.get(fid, [])


func _ensure_grade_profiles() -> void:
	if _grade_built:
		return
	_grade_mutex.lock()
	if not _grade_built:
		_build_grade_profiles()
		_grade_built = true
	_grade_mutex.unlock()


## The whole profiled-line records, from the pack's coarsest level — roads,
## railways and lava flows.
func _whole_profiled_lines() -> Array:
	var out: Array = []
	for r in get_whole_roads():
		if GradeSettings.is_profiled(r):
			out.append(r)
	if has_lava():
		out.append_array(get_whole_lava())
	return out


## Export tiles under the stations of [param road], every STATION_STEP_M —
## exactly the directions GradeProfile.compute samples. Memoised per feature.
func _grade_tiles(road: Dictionary) -> Dictionary:
	var fid := int(road.get("feature_id", -1))
	if _grade_tiles_by_fid.has(fid):
		return _grade_tiles_by_fid[fid]
	var cl: PackedVector2Array = road.get("centerline", PackedVector2Array())
	var cum: PackedFloat64Array = road.get("_cum_lengths", PackedFloat64Array())
	var tiles := {}
	if cl.size() < 2 or cum.size() != cl.size():
		return tiles
	var s: float = cum[0]
	var last: float = cum[cum.size() - 1]
	while s <= last:
		tiles[HEALPix.vec2pix_nest(export_nside, GradeGeom.dir_at(cl, cum, s))] = true
		s += GradeSettings.STATION_STEP_M
	tiles[HEALPix.vec2pix_nest(export_nside, GradeGeom.dir_at(cl, cum, last))] = true
	_grade_tiles_by_fid[fid] = tiles
	return tiles


## The export tiles under line [param fid] AND their eight neighbours: the
## bed's skirts and a cutting's walls reach a few tens of metres past the
## centreline, so a chunk in the tile next door can carry them too. This is
## the set of chunks whose geometry depends on the line's profile.
func grade_line_export_tiles(fid: int) -> Dictionary:
	var out := {}
	var tiles: Dictionary = _grade_tiles_by_fid.get(fid, {})
	for ipix: int in tiles:
		out[ipix] = true
		for nb: int in HEALPix.get_neighbors_nest(export_nside, ipix).values():
			if nb >= 0:
				out[nb] = true
	return out


## Are the tiles of a line all readable? Returns
## { missing: int, hopeless: bool } — hopeless when at least one missing tile
## can never arrive (no streaming source, or the service publishes no tile
## there and the pack has nothing to climb to), so waiting would be for
## nothing. Queues every missing tile on the streaming source otherwise.
## Is the relief at [param dir] readable for real, not the flat global map a
## missing tile falls back to? 1 = yes; 0 = not yet, its tile is asked for;
## -1 = never (nothing will ever be published there). For one-off placements
## (a POI village standing itself on the ground) that must not read a fallback.
func height_ready_at(dir: Vector3) -> int:
	if chunk_heightmaps_dir == "":
		return 1
	var st := _grade_tiles_missing({HEALPix.vec2pix_nest(export_nside, dir.normalized()): true})
	if int(st["missing"]) == 0:
		# And the tile across the border, when that is what the reading blends.
		var before := climb_count()
		_base_height_for_direction(dir)
		return 1 if climb_count() == before else 0
	return -1 if bool(st["hopeless"]) else 0


func _grade_tiles_missing(tiles: Dictionary) -> Dictionary:
	var missing := 0
	var hopeless := false
	for ipix: int in tiles:
		if _grade_tile_available(ipix):
			continue
		missing += 1
		if modifiers_pending_at(ipix, export_nside):
			continue  # its relief is on its way: starved, not hopeless
		if remote_source == null:
			hopeless = true
			continue
		# The finest PUBLISHED ancestor is what the profile must read (see
		# TileResidency.tile_available): ask for it; nothing published at
		# all down the chain is the hopeless case.
		if TileResidency.finest_published_ancestor_state(self, ipix, export_nside, true) \
				== TileResidency.PUBLISHED_NONE:
			hopeless = true
	return {"missing": missing, "hopeless": hopeless}


## Is the export tile [param ipix] readable for the profile sampler — stored,
## or pruned from a sparse pack with its finest PUBLISHED ancestor here to
## climb to? The same rule as the chunk builders (TileResidency), so the
## profile and the terrain it lays the bed on come from the same tiles —
## on the client AND on the server.
func _grade_tile_available(ipix: int) -> bool:
	return TileResidency.tile_available(self, ipix, export_nside)


## Blocking, budgeted fetch of the tiles under every profiled line (remote packs).
func _prefetch_grade_tiles() -> void:
	if remote_source == null:
		return
	var wanted := {}
	for r in _whole_profiled_lines():
		# A baked line reads no terrain: no 5 m walk, no tile to fetch.
		if not _grade_baked_profile(r).is_empty():
			continue
		wanted.merge(_grade_tiles(r))
	if wanted.is_empty():
		return
	var deadline := Time.get_ticks_msec() + GRADE_PREFETCH_BUDGET_MS
	var got := 0
	for ipix: int in wanted:
		if Time.get_ticks_msec() > deadline:
			break
		if remote_source.fetch_now(export_nside, ipix):
			got += 1
	print("[PlanetData] préchargement des voies ferrées de '%s' : %d/%d tuile(s) n%d en %d ms max"
			% [planet_name, got, wanted.size(), export_nside, GRADE_PREFETCH_BUDGET_MS])


## The profile sampler: the finest tile under each direction, resolved per
## call (a line crosses hundreds of export tiles, unlike a bridge span).
## Identical on the client and the server, which is the whole point.
## [param frame]: the caller's, to know what it met (TileFrame.awaited).
func grade_height_sampler(frame: TileFrame = null) -> Callable:
	var ns := export_nside
	# One frame for the whole walk: the per-tile precomputations (floats,
	# face, neighbours) are then paid once per tile crossed, not per station.
	if frame == null:
		frame = make_tile_frame()
	return func(dir: Vector3) -> float:
		return sample_height_for_direction(dir, -1, -1, Vector2i(-1, -1), null, ns, frame, 0.0,
				CrackCarve.NONE)


func _build_grade_profiles() -> void:
	var lines := _whole_profiled_lines()
	if lines.is_empty():
		return
	var skipped := 0
	var baked := 0
	var t0 := Time.get_ticks_msec()
	# Baked: the profile the game would compute, read from disk — no tile under the line to wait for, no chunk
	# left provisional. Their spans and plans made on the workers, side by side (_grade_parts, pure: 281 ms for
	# tarsis_3's 133 lines on the main thread, 2026-11-28), then published at once (_grade_register_all).
	var to_lay: Array = []
	var entries: Array = []
	for road in lines:
		var bp := _grade_baked_profile(road)
		if bp.is_empty():
			to_lay.append(road)
			continue
		_grade_trim(bp)
		entries.append([road, bp, {}])
	if not entries.is_empty():
		var slots: Array = []
		for e: Array in entries:
			slots.append([])  # one per line: each worker writes its own
		var r := radius
		var group := PerfTasks.add_group_task("terrain:grade_parts", func(i: int) -> void:
			(slots[i] as Array).append(_grade_parts(entries[i][0], entries[i][1], r)), entries.size(), -1, true,
			"grade parts %s" % planet_name)
		PerfTasks.wait_group(group, "planet_data")
		for i in entries.size():
			entries[i][2] = (slots[i] as Array)[0] if not (slots[i] as Array).is_empty() else {}
		baked = _grade_register_all(entries)
		for e: Array in entries:
			if (e[2] as Dictionary).is_empty():
				to_lay.append(e[0])  # not usable as baked: laid as an unbaked line, as before
			else:
				_line_from_bake[int((e[0] as Dictionary).get("feature_id", -1))] = true
	for road in to_lay:
		# Every tile under the line must be readable: one missing tile would
		# make sample_height_for_direction fall back to the flat global map
		# for that stretch, and the client and the server would then lay the
		# track at different altitudes. No profile, no bed on the profile —
		# the chunk falls back to the terrain-hugging ribbon instead. A line
		# whose tiles are merely not downloaded yet is set aside for the
		# catch-up, not abandoned (see retry_starved_grade_profiles); one
		# whose tiles are all here is profiled on a worker thread.
		var tiles := _grade_tiles(road)
		var state := _grade_tiles_missing(tiles)
		if int(state["missing"]) > 0:
			if not bool(state["hopeless"]):
				_grade_starve(road, tiles)
			else:
				skipped += 1
			continue
		_grade_submit(road, tiles)
	if baked < lines.size():
		_warn_no_line_bake("%d of %d profiled line(s) computed at run time" % [lines.size() - baked, lines.size()])
	print("[PlanetData] %s — %d ms" % [_grade_summary(), Time.get_ticks_msec() - t0]
			+ (" — %d baked" % baked if baked else "")
			+ (" — %d skipped (terrain tiles not available)" % skipped if skipped else "")
			+ (" — %d awaiting tiles" % _grade_starved.size() if not _grade_starved.is_empty() else "")
			+ (" — %d profiling in the background" % _grade_pending.size() if not _grade_pending.is_empty() else ""))
	if skipped:
		push_warning("[PlanetData] '%s': %d line(s) left without a profile; their bed "
				% [planet_name, skipped]
				+ "follows the terrain until the elevation tiles under them are available.")


## Set [param road] aside until its [param tiles] are all on disk.
func _grade_starve(road: Dictionary, tiles: Dictionary) -> void:
	_grade_starved.append({"road": road, "tiles": tiles})
	_grade_starve_tiles_only(tiles)


## Reads the elevation alone under every station of [param road], for [param frame] to meet the tiles its profile
## blends: a hundredth of the profile's own cost, which a missing one would throw away.
func _grade_walk(road: Dictionary, frame: TileFrame) -> void:
	var cl: PackedVector2Array = road.get("centerline", PackedVector2Array())
	var cum: PackedFloat64Array = road.get("_cum_lengths", PackedFloat64Array())
	if cl.size() < 2 or cum.size() != cl.size():
		return
	for along in GradeProfile.station_alongs(cum[0], cum[-1]):
		if _grade_stop:
			return
		_base_height_for_direction(GradeGeom.dir_at(cl, cum, along), -1, -1, Vector2i(-1, -1), null, export_nside, frame)


## Profile [param road] on a worker thread; its chunks stay provisional
## until retry_starved_grade_profiles() collects the result. The sampler and
## its TileFrame are created INSIDE the task: a frame is a per-thread cache,
## like the one every mesh task makes for itself.
func _grade_submit(road: Dictionary, tiles: Dictionary) -> void:
	var fid := int(road.get("feature_id", -1))
	if _grade_pending.has(fid):
		return
	# [profile, compute time in ms, the tiles it still waits for], the time printed once when the profile is born.
	var result_ref: Array = [null, 0, []]
	var task_id := PerfTasks.add_task("terrain:grade",
		func():
			var t0 := Time.get_ticks_msec()
			var frame := make_tile_frame()
			var sampler := grade_height_sampler(frame)
			_grade_walk(road, frame)
			if frame.awaited.is_empty():
				result_ref[0] = GradeProfile.compute(road, func(dir: Vector3) -> float:
					return 0.0 if _grade_stop else float(sampler.call(dir)))
			result_ref[2] = frame.awaited
			result_ref[1] = Time.get_ticks_msec() - t0,
		false, "grade profile %s fid %d" % [planet_name, fid])
	_grade_pending[fid] = {"task_id": task_id, "result_ref": result_ref,
			"road": road, "tiles": tiles}
	_grade_starve_tiles_only(tiles)


## What a baked profile was computed from. Everything the profile sampler
## (grade_height_sampler) reads, plus the rules of GradeProfile: the elevation
## (its version — the streamed one when there is a service — and the manifest
## that scales it), the procedural relief laid on it (mountains, ridges,
## volcanoes, rocky terrain, relief biomes) and GradeSettings. The lines themselves are keyed
## one by one (grade_line_hash). A bake made under another key is ignored:
## the lines are then profiled at run time, as before the bake existed.
func grade_bake_key() -> String:
	var elev := chunk_data_version
	if remote_source != null and str(remote_source.version) != "":
		elev = str(remote_source.version)
	var key := "v%d|%s|n%d|r%.3f|mh%.4f|ho%.4f|ex%.4f|tr%d|dv%s|mt%s|vr%s|pz%s|dbg%d|gs%s" % [
		GRADE_BAKE_VERSION, planet_name, export_nside, radius, max_height, height_offset,
		terrain_exaggeration, chunk_heightmap_res, elev, mountain_fingerprint(),
		str(VolcanoRelief.ALGO_VERSION) + LavaSettings.runtime_policy, populate_fingerprint(),
		int(debug_mountain_enabled or debug_volcano_enabled or debug_rock_enabled),
		GradeSettings.signature()]
	# Rocky terrain's algorithm, only where there is some: the bakes of the
	# other planets keep their key.
	if rocky_fingerprint() != "" or debug_rock_enabled:
		key += "|rk%d" % RockFieldRelief.ALGO_VERSION
	# Dying Mountain volcanoes, only where there is one.
	key += dm_volcano_signature().replace("_", "|")
	# The Dying Mountain massifs' algorithm, the pack's canyon lines and the dune fields, each only where there is
	# some (prepare_pack_canyons / prepare_dunes run before the key, as for the chunk cache's): the sampler lays
	# them all. No dune reaches a line: its shapes may change, not the version of what a line meets of it.
	var dunes := "_dn%d" % DuneRelief.LINE_VERSION if _dunes_on else ""
	key += (dm_massif_signature() + pack_canyon_signature() + dunes + shore_signature()).replace("_", "|")
	return key


## Identity of one whole profiled line: its geometry and every exported
## property, in key order — not the "_" caches other code may add at run time
## (but _cum_lengths, which is data).
static func grade_line_hash(road: Dictionary) -> String:
	var keys: Array = road.keys()
	keys.sort()
	var parts: Array = []
	for k in keys:
		var ks := str(k)
		if ks.begins_with("_") and ks != "_cum_lengths":
			continue
		parts.append([ks, road[k]])
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA1)
	ctx.update(var_to_bytes(parts))
	return ctx.finish().hex_encode()


func grade_bake_path() -> String:
	return _chunk_base_path() + "/" + GRADE_BAKE_FILE


## Load grade_profiles.pack once. Keeps nothing when its key is not this
## planet's, and says so: a re-export without a re-bake is slow, not broken.
func _ensure_grade_bake() -> void:
	if _grade_bake_tried:
		return
	_grade_bake_tried = true
	var doc := _load_grade_bake_doc()
	if doc.is_empty():
		return
	var key := grade_bake_key()
	if str(doc.get("key", "")) != key:
		if LavaTerrainCacheScript.legacy_matches(str(doc.get("key", "")), key):
			_grade_baked = (doc.get("lines", {}) as Dictionary).duplicate()
			for fid: int in _lava_cache_exclusions().lines:
				_grade_baked.erase(fid)
			print("[LAVA CACHE] reusing ", _grade_baked.size(), " unaffected line profiles; local invalidations=",
				_lava_cache_exclusions().lines.size())
			return
		push_warning("[PlanetData] '%s': the baked line profiles (%s) were made for other data — "
				% [planet_name, GRADE_BAKE_FILE]
				+ "every railway and graded road is profiled at run time (minutes on a long line). "
				+ "Re-bake: godot --headless --path . res://tools/bake_grade_profiles.tscn -- --planet=%s\n"
				% planet_name
				+ "  bake:    %s\n  planet:  %s" % [str(doc.get("key", "")), key])
		return
	_grade_baked = doc.get("lines", {})
	print("[PlanetData] %d profil(s) de ligne précalculé(s) chargé(s) pour '%s'"
			% [_grade_baked.size(), planet_name])


## Say that the line bake was not read, when work it would have saved runs instead.
## Only when NO bake was read: a stale one already said so (_ensure_grade_bake,
## _baked_bridges), and a body without lines (a moon) never gets here. Silent when the
## bake was never even looked for: the bake tool skips it on purpose to compute afresh.
func _warn_no_line_bake(what: String) -> void:
	if not _grade_bake_doc_read or not _grade_bake_doc.is_empty():
		return
	push_warning("[PlanetData] '%s': %s — no line bake was read (body %s%s, %s). "
			% [planet_name, what, planet_name, GRADE_BAKE_BODY_SUFFIX, GRADE_BAKE_FILE]
			+ "Look above for the reason (download failed, body not on the channel); "
			+ "on a slow machine this is minutes of start-up and chunks rebuilt as lines land.")


## grade_profiles.pack as read, once — {} when absent or unreadable.
## Starts reading the line bake (<planet>.lines: the baked railway profiles and chasm crossings) on a worker,
## as the body enters: decompressed and decoded at once by the first bridge asked for, it was ~500 ms of the
## frame a planet was made in (tarsis_3, 2026-11-28), while the body has ~700 ms of other work before that.
## Nothing else changes: the first reader on the main thread waits for it, then finds it read.
func start_reading_line_bake() -> void:
	if _bake_read_task >= 0 or _grade_bake_doc_read or chunk_heightmaps_dir == "":
		return
	_bake_read_task = PerfTasks.add_claimable_task("planet:line_bake", func() -> void: _load_grade_bake_doc(),
			"line bake")


## Main thread: the reading over, done here if no worker had started it. It is forgotten first: _load_grade_bake_doc,
## which the reading runs, waits on this thread for a reading it knows of.
func _wait_line_bake() -> void:
	var task := _bake_read_task
	_bake_read_task = -1
	PerfTasks.wait(task, "planet_data")


func _load_grade_bake_doc() -> Dictionary:
	if _bake_read_task >= 0 and OS.get_thread_caller_id() == OS.get_main_thread_id():
		_wait_line_bake()
	_grade_bake_doc_mutex.lock()
	if not _grade_bake_doc_read:
		_grade_bake_doc_read = true
		# The published bake (body <planet>.lines), through the tile cache — never the
		# grade_profiles.pack beside the export. Its key is checked below like any bake's: a stale
		# one is only slow, never wrong.
		var path := grade_bake_local_path
		if path != "" and LineBake.is_container(path):
			var local := ModifierPack.new()
			if local.open(path):
				_open_line_bake(local)
			else:
				push_warning("[PlanetData] '%s': %s unreadable as a line bake" % [planet_name, path])
			path = ""
		elif path == "" and chunk_heightmaps_dir != "":
			var streamed := RemoteModifierPack.shared_body(planet_name, GRADE_BAKE_BODY_SUFFIX,
					LineBake.DATASET)
			if streamed != null:
				_open_line_bake(streamed)
			else:
				# A body still served whole (the bake before LineBake), or none at all.
				path = RemoteTileSource.fetch_file(planet_name + GRADE_BAKE_BODY_SUFFIX,
						GRADE_BAKE_FILE)
		if path != "" and FileAccess.file_exists(path):
			var t0 := Time.get_ticks_msec()
			var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
			if f == null:
				push_warning("[PlanetData] '%s': %s unreadable (%s)"
						% [planet_name, path, error_string(FileAccess.get_open_error())])
			else:
				var doc: Variant = f.get_var(false)
				f.close()
				if doc is Dictionary and (doc as Dictionary).has("key"):
					_grade_bake_doc = doc
					print("[PlanetData] %s lu pour '%s' en %d ms"
							% [GRADE_BAKE_FILE, planet_name, Time.get_ticks_msec() - t0])
				else:
					push_warning("[PlanetData] '%s': %s is not a line bake" % [planet_name, path])
	_grade_bake_doc_mutex.unlock()
	return _grade_bake_doc


## Take the regional bake of [param pack]: its header becomes the bake document the warm-up
## reads, each line on its decimated knots; a local pack has every region merged into it at once.
## Under _grade_bake_doc_mutex (from _load_grade_bake_doc).
func _open_line_bake(pack: ModifierPack) -> void:
	var t0 := Time.get_ticks_msec()
	var head := LineBake.decode(pack.read_tile(LineBake.HEADER_NSIDE, LineBake.HEADER_IPIX))
	if head.is_empty():
		push_warning("[PlanetData] '%s': the line bake (%s) has no readable header — "
				% [planet_name, pack.get_path()] + "lines and crossings computed at run time")
		return
	_line_pack = pack
	_line_header = head
	_line_segments.clear()
	_line_parts.clear()
	_line_regions_done.clear()
	_line_span_keys.clear()
	_line_star_spans = []
	var lines := {}
	var head_profiles := {}
	for fid: Variant in head.get("lines", {}):
		var hl: Dictionary = head["lines"][fid]
		_line_segments[int(fid)] = LineBake.unpack_rows(hl.get("seg", {}))
		head_profiles[int(fid)] = LineBake.merged_profile(hl, _line_segments[int(fid)], [])
		lines[int(fid)] = {"hash": str(hl.get("hash", "")), "profile": head_profiles[int(fid)]}
	_line_head_profiles = head_profiles
	var doc := {"key": str(head.get("key", "")), "lines": lines}
	if head.has("bridges"):
		doc["bridges"] = {"key": str((head["bridges"] as Dictionary).get("key", "")),
			"spans": [], "plans": {}}
	_grade_bake_doc = doc
	var merged := 0
	if not pack.is_streamed():
		var all_regions: Array = Array(pack.get_tile_ipix(LineBake.REGION_NSIDE))
		_merge_line_regions(all_regions)
		merged = all_regions.size()
	print("[PlanetData] line bake of '%s' by region: %d line(s), %d crossing(s), %s — %d ms"
			% [planet_name, lines.size(), LineBake.star_spans(head).size(),
			"streamed per region" if pack.is_streamed() else "%d region(s) merged" % merged,
			Time.get_ticks_msec() - t0])


func _line_streamed() -> bool:
	return _line_pack != null and _line_pack.is_streamed()


## Are the line-bake regions a chunk (nside, ipix) reads merged — its own and its eight
## neighbours? Starts the merge of those just downloaded on a worker (_start_line_merge: false until it
## is published); queues the missing ones. Always true without a
## streamed regional bake, and for a chunk coarser than the regions (it reads the header's
## decimated knots alone, see get_grade_profile).
##
## Main thread: a merge republishes the tables the mesh workers read (copy-on-write). From any
## other thread it only answers.
func line_regions_ready(hp_nside: int, hp_ipix: int) -> bool:
	if not _line_streamed() or hp_nside < LineBake.REGION_NSIDE or hp_ipix < 0:
		return true
	var ns := hp_nside
	var ip := hp_ipix
	while ns > LineBake.REGION_NSIDE:
		ns >>= 1
		ip >>= 2
	var wanted: Array[int] = [ip]
	for nb: int in HEALPix.get_neighbors_nest(LineBake.REGION_NSIDE, ip).values():
		if nb >= 0:
			wanted.append(nb)
	var main := OS.get_thread_caller_id() == OS.get_main_thread_id()
	if main:
		poll_line_merge()
	var ready := true
	for r: int in wanted:
		if _line_regions_done.has(r):
			if _line_merge_regions.has(r):
				ready = false  # in the merge running on a worker
			continue
		var st := _line_pack.tile_state(LineBake.REGION_NSIDE, r)
		if st == ModifierPack.TILE_ABSENT:
			if main:
				_line_regions_done[r] = true
			continue
		ready = false
		if st == ModifierPack.TILE_READY and main:
			_line_merge_queued[r] = true
	if main:
		_start_line_merge()
	return ready


## Merge the regions [param rs] of the regional bake at once (the local bake, the tests): see
## [method _compute_line_merge] and [method _publish_line_merge]. Main thread.
func _merge_line_regions(rs: Array) -> void:
	if _line_pack == null:
		return
	var todo := _line_merge_take(rs)
	if not todo.is_empty():
		_publish_line_merge(_compute_line_merge(_line_merge_raw(todo), _line_parts.duplicate()))


## The regions of [param rs] not merged yet, marked so (main thread): a region is merged once.
func _line_merge_take(rs: Array) -> Array:
	var out: Array = []
	for r: int in rs:
		if not _line_regions_done.has(r):
			_line_regions_done[r] = true
			out.append(r)
	return out


## The bytes of the regions [param rs] (main thread: the tile source is read where it always was).
func _line_merge_raw(rs: Array) -> Array:
	var out: Array = []
	for r: int in rs:
		out.append(_line_pack.read_tile(LineBake.REGION_NSIDE, r))
	return out


## The work of a merge, from any thread: decode the regions' bytes [param raws], add their exact knots to the
## parts received so far ([param parts], feature_id → LineBake.coalesce parts, a copy the caller no longer
## edits) and rebuild each line touched once (merged_profile: the line whole, the 42 000 km ring railway among
## them). Reads only what the header set up (_line_header, _line_segments), never edited after.
## {payloads, parts: {f: parts}, profiles: {f: profile}, ranges: {f: along-range received}}.
func _compute_line_merge(raws: Array, parts: Dictionary, replan: Dictionary = {}) -> Dictionary:
	var head_lines: Dictionary = _line_header.get("lines", {})
	var received := {}
	var ranges := {}
	var payloads: Array = []
	for raw: PackedByteArray in raws:
		var payload := LineBake.decode(raw)
		if payload.is_empty():
			continue
		payloads.append(payload)
		var lines_in: Dictionary = payload.get("lines", {})
		for fid: Variant in lines_in:
			var f := int(fid)
			if not head_lines.has(f):
				continue
			(received.get_or_add(f, []) as Array).append_array(lines_in[fid] as Array)
			var rng: Vector2 = ranges.get(f, Vector2(INF, -INF))
			for p: Array in lines_in[fid]:
				var ka: PackedFloat64Array = p[1]
				if not ka.is_empty():
					rng = Vector2(minf(rng.x, ka[0]), maxf(rng.y, ka[ka.size() - 1]))
			ranges[f] = rng
	var out_parts := {}
	var profiles := {}
	for f: int in received:
		var merged := LineBake.coalesce((parts.get(f, []) as Array) + (received[f] as Array))
		out_parts[f] = merged
		profiles[f] = LineBake.merged_profile(head_lines[f], _line_segments[f], merged)
	var out := {"payloads": payloads, "parts": out_parts, "profiles": profiles, "ranges": ranges}
	# [param replan]: what the deck plans are re-planned with, taken on the main thread ({} leaves it to the
	# publication): {from_bake, spans, plans, profiled, radius}.
	if not replan.is_empty():
		var refined := {}
		for f: int in profiles:
			if (replan["from_bake"] as Dictionary).has(f):
				refined[f] = [profiles[f], ranges[f]]
		out["replanned"] = _replan_spans(refined, replan["spans"], replan["plans"], replan["profiled"],
				float(replan["radius"]))
	return out


## Publish a merge ([method _compute_line_merge]'s [param result]): the parts and
## profiles of its lines, each line re-registered when it came from the bake, then the regions' crossings with
## their deck plans. Before the warm-up it only feeds the bake document the warm-up reads. Main thread.
func _publish_line_merge(result: Dictionary) -> void:
	var doc_lines: Dictionary = _grade_bake_doc.get("lines", {})
	var profiles: Dictionary = result.get("profiles", {})
	var parts: Dictionary = result.get("parts", {})
	# feature_id → [merged profile, along-range of the knots just received]
	var refined := {}
	for f: int in profiles:
		_line_parts[f] = parts[f]
		var entry: Dictionary = doc_lines.get(f, {})
		if not entry.is_empty():
			# _grade_baked holds these very entries (or a shallow copy of their table).
			entry["profile"] = profiles[f]
		if _line_from_bake.has(f):
			refined[f] = [profiles[f], (result["ranges"] as Dictionary)[f]]
	var t0 := Time.get_ticks_usec()
	if not refined.is_empty():
		_grade_refine(refined, result.get("replanned"))
	var t1 := Time.get_ticks_usec()
	for payload: Dictionary in result.get("payloads", []):
		_merge_line_crossings(payload)
	_line_publish_usec = [t1 - t0, Time.get_ticks_usec() - t1]


## A streamed bake's regions are merged on a worker, one merge at a time: a merge rebuilds each line it touches
## whole, and one region of the ring railway cost 40-70 ms of a world entry's main thread (2026-12-04). Regions
## downloaded meanwhile wait for the next merge (_line_merge_queued); the chunks that read them wait in the mesh
## backlog ("lignes").
var _line_merge_task := -1
var _line_merge_regions: Array = []
var _line_merge_result: Array = [{}]
var _line_merge_queued: Dictionary = {}
## How long the last publication spent re-planning the decks (_grade_refine) and taking the crossings (us).
var _line_publish_usec: Array = [0, 0]


## Start a merge of the queued regions on a worker, if none runs. Main thread.
func _start_line_merge() -> void:
	if _line_merge_task >= 0 or _line_merge_queued.is_empty():
		return
	var rs := _line_merge_take(_line_merge_queued.keys())
	_line_merge_queued.clear()
	if rs.is_empty():
		return
	var raws := _line_merge_raw(rs)
	var parts := _line_parts.duplicate()
	# The deck plans are re-planned on the worker too, on the spans and plans published now (both replaced
	# whole, never edited in place) and a copy of the line table (cleared in place when the lines are rebuilt).
	_ensure_profiled_by_fid()
	var replan := {"from_bake": _line_from_bake.duplicate(), "spans": _grade_spans, "plans": _grade_plans,
			"profiled": _profiled_by_fid.duplicate(), "radius": radius}
	var result := _line_merge_result
	result[0] = {}
	_line_merge_regions = rs
	_line_merge_task = PerfTasks.add_task("planet:line_merge",
			func() -> void: result[0] = _compute_line_merge(raws, parts, replan), false, "line regions")


## Publish the merge running on a worker once it is done ([param block]: wait for it), then start the next one.
## Main thread; the terrain calls it every frame. True when a merge was published.
func poll_line_merge(block: bool = false) -> bool:
	if _line_merge_task < 0:
		return false
	if not block and not WorkerThreadPool.is_task_completed(_line_merge_task):
		return false
	PerfTasks.wait(_line_merge_task, "planet_data")
	_line_merge_task = -1
	var n := _line_merge_regions.size()
	_line_merge_regions = []
	var t0 := Time.get_ticks_usec()
	_publish_line_merge(_line_merge_result[0])
	var t1 := Time.get_ticks_usec()
	_line_merge_result[0] = {}
	_start_line_merge()
	var t2 := Time.get_ticks_usec()
	# What is left of a merge on the main thread, when it shows in a frame.
	if t2 - t0 >= 5000:
		print("[LineBake] %d region(s) published in %.1f ms (refine %.1f, crossings %.1f), next merge started in %.1f ms"
				% [n, (t1 - t0) / 1000.0, _line_publish_usec[0] / 1000.0, _line_publish_usec[1] / 1000.0,
				(t2 - t1) / 1000.0])
	return true


## Wait for every line merge queued or running (the terrain leaving the tree, the tests).
func join_line_merge() -> void:
	while poll_line_merge(true):
		pass


## The crossings of a region payload, the ones not taken yet.
func _merge_line_crossings(payload: Dictionary) -> void:
	var spans_in: Array = payload.get("spans", [])
	var doc_b: Dictionary = _grade_bake_doc.get("bridges", {})
	if spans_in.is_empty() or doc_b.is_empty():
		return
	# A stale bake, once the warm-up has judged it: the crossings were found and planned at run
	# time, whole. (Before, the document is fed regardless: _baked_bridges judges it as a whole.)
	if _bridge_plans_built and _bridge_baked.is_empty():
		return
	var plans_in: Dictionary = payload.get("plans", {})
	var fresh: Array = []
	for sp: Dictionary in spans_in:
		var k := bridge_span_key(sp)
		if not _line_span_keys.has(k):
			_line_span_keys[k] = true
			fresh.append(sp)
	if fresh.is_empty():
		return
	if not _bridge_plans_built:
		# Into the bake the warm-up reads — new Arrays, never edited in place: get_bridge_spans
		# keeps a reference to the one it read.
		var targets: Array = [doc_b]
		if not _bridge_baked.is_empty() and not is_same(_bridge_baked, doc_b):
			targets.append(_bridge_baked)
		for b: Dictionary in targets:
			b["spans"] = (b.get("spans", []) as Array) + fresh
			var pl: Dictionary = (b.get("plans", {}) as Dictionary).duplicate()
			for sp: Dictionary in fresh:
				var k := bridge_span_key(sp)
				if plans_in.has(k):
					pl[k] = plans_in[k]
			b["plans"] = pl
		return
	# Live: copies published like a late plan (retry_starved_bridge_plans).
	_bridge_plans_mutex.lock()
	var profile := get_bridge_profile()
	var plans := _bridge_plans.duplicate()
	var lava_rebuild := bool(_bridge_baked.get("lava_rebuild", false))
	var touched := {}
	for sp: Dictionary in fresh:
		if sp.get("truncated", false):
			continue
		touched[int(sp.get("feature_id", -1))] = true
		var k := bridge_span_key(sp)
		if lava_rebuild and LavaTerrainCacheScript.span_affected(
				sp, _lava_cache_exclusions().volcanoes, radius):
			_plan_one_span(sp, profile, plans)
			continue
		var plan: Dictionary = plans_in.get(k, {})
		if plan.is_empty():
			continue
		plans[k] = plan
		var fid: int = int(sp.get("feature_id", -1))
		if not _bridge_excl_raw.has(fid):
			_bridge_excl_raw[fid] = []
		(_bridge_excl_raw[fid] as Array).append(
				Vector2(float(plan["excl_lo_along"]), float(plan["excl_hi_along"])))
	_bridge_spans = _bridge_spans + fresh
	_bridge_pub_mutex.lock()
	_bridge_plans = plans
	_bridge_pub_mutex.unlock()
	_remerge_bridge_exclusions(touched)
	_span_owner_index_ok = false
	_bridge_plans_mutex.unlock()


## Put the profiles of [param refined] (feature_id → [profile, along-range of the knots just
## merged]) in place, and re-plan the viaduct decks over that range. Nothing else of a line
## depends on its knots: its viaduct spans and their bed exclusions come from its segments and its
## course, both whole in the header from the start, so they are already the bake's. One
## copy-on-write publish for the whole region. Main thread.
##
## [param replanned]: the deck plans already worked out for them ([method _replan_spans], on the merge's worker);
## null works them out here.
func _grade_refine(refined: Dictionary, replanned: Variant = null) -> void:
	_ensure_profiled_by_fid()
	if replanned == null:
		replanned = _replan_spans(refined, _grade_spans, _grade_plans, _profiled_by_fid, radius)
	_grade_mutex.lock()
	var profiles := _grade_profiles.duplicate()
	var plans := _grade_plans.duplicate()
	for f: int in refined:
		profiles[f] = refined[f][0]
	for key: String in replanned:
		# A span without a plan was refused on its length, never on its knots: still refused.
		if plans.has(key):
			plans[key] = replanned[key]
	_grade_pub_mutex.lock()
	_grade_profiles = profiles
	_grade_plans = plans
	_grade_pub_mutex.unlock()
	_grade_mutex.unlock()


func _ensure_profiled_by_fid() -> void:
	if _profiled_by_fid.is_empty():
		for r: Dictionary in _whole_profiled_lines():
			_profiled_by_fid[int(r.get("feature_id", -1))] = r


## The deck plans of the viaduct spans [param spans] that the knots of [param refined] (feature_id → [profile,
## along-range received]) reach, re-planned on those profiles: span key → plan. Only the spans [param planned]
## has a plan for. Pure, from any thread: the 14 000 crossings of tarsis_3 walked and their decks re-planned
## cost 9-100 ms of each merge on the main thread (2026-12-04).
static func _replan_spans(refined: Dictionary, spans: Array, planned: Dictionary, profiled: Dictionary,
		planet_radius: float) -> Dictionary:
	var out := {}
	var reach := GradeSettings.VIADUCT_ABUTMENT_M + 1.0
	for sp: Dictionary in spans:
		var f := int(sp.get("feature_id", -1))
		if not refined.has(f):
			continue
		var rng: Vector2 = refined[f][1]
		if float(sp.get("along_end", 0.0)) + reach < rng.x \
				or float(sp.get("along_start", 0.0)) - reach > rng.y:
			continue
		var key := bridge_span_key(sp)
		if not planned.has(key):
			continue
		out[key] = GradeProfile.plan_of(refined[f][0], sp, profiled.get(f, {}), planet_radius)
	return out


## What the baked chasm crossings were computed from: everything the grade
## key holds (the relief under the ramps), the crack network (its parameters,
## its noise, the POI spheres it spares — set by PlanetTerrain BEFORE this is
## first asked), the bridge settings, the finest vertex pitch the abutments
## are sized on, and every road of the pack (a span can sit on any road).
func bridge_bake_key() -> String:
	var hs := PackedStringArray()
	for r in get_whole_roads():
		hs.append("%d:%s" % [int(r.get("feature_id", -1)), grade_line_hash(r)])
	hs.sort()
	return "%s|cor%d_%.2f_%.2f_%.2f_%s_%s|bp%s|vs%.4f|rd%s" % [grade_bake_key(),
		int(corundum_default_biome), crack_spacing_m, crack_width_m, crack_depth_m,
		crack_noise().fingerprint(), crack_exclusion_fingerprint(),
		get_bridge_profile().signature(), terrain_vertex_spacing_m(),
		"|".join(hs).sha1_text()]


## The baked crossings {spans, plans}, or {} when there are none for this
## planet as it is now — the crossings are then found and planned at run time.
func _baked_bridges() -> Dictionary:
	if _bridge_bake_checked:
		return _bridge_baked
	_bridge_bake_checked = true
	var doc := _load_grade_bake_doc()
	var b: Dictionary = doc.get("bridges", {})
	if b.is_empty():
		return _bridge_baked
	var key := bridge_bake_key()
	if str(b.get("key", "")) != key:
		if LavaTerrainCacheScript.legacy_matches(str(b.get("key", "")), key):
			# Crossing positions depend on cracks/footprints, not rim tilt. Only
			# deck/ramp elevations near a changed cone need fresh terrain samples.
			_bridge_baked = b.duplicate()
			var rebuild := {}
			for span: Dictionary in b.get("spans", []):
				if LavaTerrainCacheScript.span_affected(span, _lava_cache_exclusions().volcanoes, radius):
					rebuild[bridge_span_key(span)] = true
			_bridge_baked["rebuild"] = rebuild
			# A region merged later is tested crossing by crossing (_merge_line_crossings).
			_bridge_baked["lava_rebuild"] = true
			print("[LAVA CACHE] reusing bridge crossings; local deck invalidations=", rebuild.size())
			return _bridge_baked
		push_warning("[PlanetData] '%s': the baked chasm crossings (%s) were made for other data — "
				% [planet_name, GRADE_BAKE_FILE]
				+ "they are found and planned at run time (a minute on a line round the planet). "
				+ "Re-bake: godot --headless --path . res://tools/bake_grade_profiles.tscn -- --planet=%s\n"
				% planet_name
				+ "  bake:    %s\n  planet:  %s" % [str(b.get("key", "")), key])
		return _bridge_baked
	_bridge_baked = b
	return _bridge_baked


func _lava_cache_exclusions() -> Dictionary:
	if _lava_bake_exclusions == null:
		_lava_bake_exclusions = LavaTerrainCacheScript.exclusions(self)
	return _lava_bake_exclusions


## The baked profile of [param road], or {} when the bake has none for this
## very line (absent, or the line changed since). A fresh copy: registration
## drops keys from it.
func _grade_baked_profile(road: Dictionary) -> Dictionary:
	_ensure_grade_bake()
	var entry: Dictionary = _grade_baked.get(int(road.get("feature_id", -1)), {})
	if entry.is_empty() or str(entry.get("hash", "")) != grade_line_hash(road):
		return {}
	return (entry["profile"] as Dictionary).duplicate(false)


## Write [param profiles] (feature_id → profile of the whole line in
## [param roads]) as this planet's bake. The bake tool's last step; returns
## the error code.
func write_grade_bake(roads: Array, profiles: Dictionary, bridges: Dictionary = {}) -> Error:
	var lines := {}
	for road in roads:
		var fid := int(road.get("feature_id", -1))
		var prof: Dictionary = profiles.get(fid, {})
		if not bool(prof.get("ok", false)):
			continue
		var kept := prof.duplicate(false)
		kept.erase("stations_along")
		kept.erase("stations_terrain")
		lines[fid] = {"hash": grade_line_hash(road), "profile": kept}
	var doc := {"key": grade_bake_key(), "lines": lines}
	if not bridges.is_empty():
		doc["bridges"] = {"key": bridge_bake_key(), "spans": bridges.get("spans", []),
				"plans": bridges.get("plans", {})}
	# Cut per region (LineBake): a client downloads the header and the regions it stands in.
	var by_fid := {}
	for road in roads:
		by_fid[int(road.get("feature_id", -1))] = road
	return LineBake.write(grade_bake_path(), planet_name, LineBake.split(doc, by_fid, radius))


## Register a computed profile: the profile itself, its viaduct spans and
## deck plans, and the bed exclusions under the decks. Returns false when
## GradeProfile itself said no (a definitive refusal).
func _grade_register(road: Dictionary, profile: Dictionary) -> bool:
	_grade_trim(profile)
	return _grade_register_all([[road, profile, _grade_parts(road, profile, radius)]]) == 1


## The terrain read every 5 m only served to classify the segments: 8.5 M stations × 2 doubles on a line round
## the planet (~140 MB) nobody reads. Dropped from [param profile] before it is kept.
static func _grade_trim(profile: Dictionary) -> void:
	profile.erase("stations_along")
	profile.erase("stations_terrain")


## What registering [param profile] of [param road] adds: {spans, plans (by bridge_span_key), excl}, from them
## alone -- pure, so on any thread; {} when the profile is not usable.
static func _grade_parts(road: Dictionary, profile: Dictionary, radius_m: float) -> Dictionary:
	if not bool(profile.get("ok", false)):
		return {}
	var spans: Array = []
	var plans_by_key := {}
	var plans: Array = []
	for span in GradeProfile.spans_of(profile, road):
		var plan := GradeProfile.plan_of(profile, span, road, radius_m)
		if not bool(plan.get("ok", false)):
			continue
		spans.append(span)
		plans_by_key[bridge_span_key(span)] = plan
		plans.append(plan)
	return {"spans": spans, "plans": plans_by_key, "excl": GradeProfile.exclusions_of(plans)}


## Publishes [param entries] ([road, profile, _grade_parts]) together, in one copy-on-write (see
## _grade_pub_mutex): copied once per line, the tables grew with every line -- 102 ms of copies for tarsis_3's
## 133 lines (2026-11-28). Returns how many were registered (those whose parts are not empty).
func _grade_register_all(entries: Array) -> int:
	var profiles := _grade_profiles.duplicate()
	var spans := _grade_spans.duplicate()
	var plans_by_key := _grade_plans.duplicate()
	var excl := _grade_excl.duplicate()
	var n := 0
	for e: Array in entries:
		var parts: Dictionary = e[2]
		if parts.is_empty():
			continue
		var road: Dictionary = e[0]
		var profile: Dictionary = e[1]
		var fid := int(road.get("feature_id", -1))
		profiles[fid] = profile
		# The authoritative "lava never climbs" report, from the real relief (the
		# exporter only guessed it): the flow is built anyway, its channel cut.
		if float(profile.get("uphill_m", 0.0)) > 0.0:
			push_warning("[PlanetData] '%s': lava flow '%s' (fid %d) ends %.0f m ABOVE its source — "
					% [planet_name, str(road.get("name", "")), fid, float(profile["uphill_m"])]
					+ "lava never flows uphill: its channel is cut through the rise. "
					+ "Draw it from the source downhill in QGIS.")
		spans.append_array(parts["spans"])
		plans_by_key.merge(parts["plans"], true)
		excl[fid] = parts["excl"]
		n += 1
	if n == 0:
		return 0
	_span_owner_index_ok = false
	_grade_pub_mutex.lock()
	_grade_profiles = profiles
	_grade_spans = spans
	_grade_plans = plans_by_key
	_grade_excl = excl
	_grade_pub_mutex.unlock()
	return n


func _grade_summary() -> String:
	var n_gorge := 0
	var n_tunnel := 0
	var n_bridge := 0
	for fid: int in _grade_profiles:
		for seg in (_grade_profiles[fid] as Dictionary)["segments"]:
			match int(seg["kind"]):
				GradeSettings.Kind.GORGE: n_gorge += 1
				GradeSettings.Kind.TUNNEL: n_tunnel += 1
				GradeSettings.Kind.BRIDGE: n_bridge += 1
	return "%d line profile(s) on '%s' — %d cutting(s), %d tunnel(s), %d viaduct(s)" % [
			_grade_profiles.size(), planet_name, n_gorge, n_tunnel, n_bridge]


## Is at least one profiled line still without its profile — waiting for
## its tiles, or being computed?
func grade_profiles_incomplete() -> bool:
	return not _grade_starved.is_empty() or not _grade_pending.is_empty()


## Does the geometry of chunk (nside, ipix) depend on a profile that is not
## born yet? True inside the tiles of a starved or pending line (and their
## neighbours): such a chunk carries the terrain-hugging ribbon now and the
## bed, the cutting or the tunnel later, so PlanetTerrain must not persist it.
func grade_chunk_provisional(nside: int, ipix: int) -> bool:
	return _on_tiles(_grade_starved_tiles, nside, ipix) or _on_tiles(_span_road_tiles, nside, ipix) \
			or _on_tiles(_starved_span_tiles, nside, ipix)


## Is chunk (nside, ipix) on one of the export tiles [param tiles], or over one?
func _on_tiles(tiles: Dictionary, nside: int, ipix: int) -> bool:
	if tiles.is_empty() or nside <= 0 or ipix < 0:
		return false
	if nside >= export_nside:
		var e := ipix
		var ns := nside
		while ns > export_nside:
			e >>= 2
			ns >>= 1
		return tiles.has(e)
	# A chunk coarser than the export level covers several export tiles:
	# provisional if any of them descends from it.
	var shift := 0
	var ns := nside
	while ns < export_nside:
		shift += 2
		ns <<= 1
	for t: int in tiles:
		if (t >> shift) == ipix:
			return true
	return false


## May the chunk (nside, ipix) be read from, or written to, the geometry disk
## cache?
##
## A profiled line under it with no profile yet keeps it out: the geometry WILL change
## (grade_chunk_provisional).
##
## The ground laid at run time — terrain pads, village grounds and roads, the POI spheres the cracks
## spare, networked caves and mine holes — is no baked data: folding it into the planet-wide key would
## throw the whole cache away on every spawn. The client's visual cache keys a file on it instead
## ([param runtime_ground_keyed]: each mesh carries the list it was built with, see
## [method runtime_ground_of_chunk]); the server's collision cache does not, and keeps a chunk it
## reaches out of the cache.
func chunk_cache_ineligible(nside: int, ipix: int, runtime_ground_keyed: bool = false) -> bool:
	return chunk_cache_ineligible_reason(nside, ipix, runtime_ground_keyed) != ""


## Why [method chunk_cache_ineligible] keeps the chunk out of the cache, "" when it does not: the first
## rule that holds, in the order they are checked (ChunkArrival reports it).
func chunk_cache_ineligible_reason(nside: int, ipix: int, runtime_ground_keyed: bool = false) -> String:
	if grade_chunk_provisional(nside, ipix):
		return "ligne_provisoire"
	if runtime_ground_keyed:
		return ""
	# A networked POI zone (a village) is not baked data either: it arrives at run time, so a chunk
	# its crack exclusion reaches is never served from, nor written to, the planet-wide cache.
	var villages: Array = _crack_set.networked()
	if not villages.is_empty() and not crack_pois_near(HEALPix.pix2vec_nest(nside, ipix),
			HEALPix.pixel_side_length(nside, radius), villages).is_empty():
		return "village_poi"
	# Nor is a village's ground (VillageBed) or the roads drawn in its layout (VillageRoadBed): laid
	# at run time from the village's pose, it reaches further than the crack exclusion may.
	if not village_beds_for_chunk(nside, ipix).is_empty() or not village_roads_for_chunk(nside, ipix).is_empty():
		return "village_sol"
	# A cave registered at run time (a networked cave) is no baked data either.
	if stargrot_runtime_touches(nside, ipix):
		return "grotte_reseau"
	var pads := _pad_index()
	if pads != null and not pads.is_empty() and not pads.gather(nside, ipix).is_empty():
		return "pad"
	return ""


## The coarsest chunk that takes the ground laid at run time (pads, village grounds and roads, the
## networked POI spheres of the cracks, networked caves, mine holes). Coarser ones — hundreds of km a
## side, quads of tens of km — would show none of it, yet took every pad of their area: each building
## coming within 800 km rebuilt them (1-27 s each with Nova), and they never matched a cache file.
const RUNTIME_GROUND_MIN_NSIDE := 16


## Does a chunk at [param nside] take the ground laid at run time? (See RUNTIME_GROUND_MIN_NSIDE.)
## Off the HEALPix path (nside <= 0) it does.
static func runtime_ground_applies(nside: int) -> bool:
	return nside <= 0 or nside >= RUNTIME_GROUND_MIN_NSIDE


## What the chunk ([param nside], [param ipix]) is built with of the ground laid at run time: id →
## signature of its record as the builders read it ([method ground_sig]). Ids: "pad:<uuid>" (pads and
## notches, with their settled level), "bed:<uuid>" (a village's ground), "vroads:<bed uuid>" (the
## roads drawn in a village), "poi:<uuid>" (a networked POI sphere the cracks spare), "cave:<id>" and
## "cave:mine:<id>". {} for a chunk that takes none ([method runtime_ground_applies]).
##
## A mesh carries it into the disk cache (PlanetTerrain.RUNTIME_GROUND_META): a file stands while every
## element known now is in it with the same signature. One the file has and this session never heard of
## (a building not received yet) is no reason to rebuild. From any thread.
func runtime_ground_of_chunk(nside: int, ipix: int) -> Dictionary:
	var out := {}
	if nside <= 0 or ipix < 0 or not runtime_ground_applies(nside):
		return out
	# Asked at the read, the build and the assembly of a chunk, and over every chunk on screen when the ground
	# moves: ~0.8 ms for a city chunk (150 pads, 118 villages), so answered once per chunk between two moves.
	var memo_key := "%d/%d" % [nside, ipix]
	_ground_sig_mutex.lock()
	if _ground_chunk_memo_gen != _runtime_ground_gen or _ground_chunk_memo.size() > GROUND_CHUNK_MEMO_MAX:
		_ground_chunk_memo.clear()
		_ground_chunk_memo_gen = _runtime_ground_gen
	var known: Variant = _ground_chunk_memo.get(memo_key)
	if known != null:
		_ground_sig_mutex.unlock()
		return known
	var gen := _runtime_ground_gen
	if has_pads():
		for rec: Dictionary in pads_for_chunk(nside, ipix):
			var id := "pad:" + str(rec.get("uuid", ""))
			out[id] = _memo_ground_sig(id, rec, SIG_PAD)
	if has_village_beds():
		for rec: Dictionary in village_beds_for_chunk(nside, ipix):
			var id := "bed:" + str(rec.get("uuid", ""))
			out[id] = _memo_ground_sig(id, rec)
		var by_bed := {}
		for z: Dictionary in village_roads_for_chunk(nside, ipix):
			var bed := str(z.get("bed", ""))
			var sigs: PackedStringArray = by_bed.get(bed, PackedStringArray())
			sigs.append(_memo_ground_sig("vroad:%s:%d" % [bed, sigs.size()], z))
			by_bed[bed] = sigs
		for bed: String in by_bed:
			out["vroads:" + bed] = ground_sig(by_bed[bed])
	var pois: Array = _crack_set.networked()
	if not pois.is_empty():
		for p: Dictionary in crack_pois_near(HEALPix.pix2vec_nest(nside, ipix),
				HEALPix.pixel_side_length(nside, radius), pois):
			var id := "poi:" + str(p.get("id", ""))
			out[id] = _memo_ground_sig(id, p, SIG_POI)
	var caves := stargrot_runtime_of(nside, ipix)
	for id: String in caves:
		out["cave:" + id] = str(caves[id])
	if gen == _runtime_ground_gen:
		_ground_chunk_memo[memo_key] = out
	_ground_sig_mutex.unlock()
	return out


## Count a change of the ground laid at run time (a publication of the pads, the village grounds or roads, the
## networked POI spheres or caves): what [method runtime_ground_of_chunk] answered before is forgotten.
## No lock: it is called with the pads' own held, and a reader that races it answers for the ground before.
func _runtime_ground_moved() -> void:
	_runtime_ground_gen += 1


## id → [the record last signed under it, its signature]: a published record is never edited, only
## replaced, so the same instance (is_same) has the same signature. A city chunk lists ~150 pads, and is
## asked at every read, build and assembly of each of its LODs.
var _ground_sig_memo: Dictionary = {}
var _ground_sig_mutex := Mutex.new()
## "nside/ipix" → what runtime_ground_of_chunk answered, while _runtime_ground_gen is _ground_chunk_memo_gen.
## Shared with the callers: never edited.
var _ground_chunk_memo: Dictionary = {}
var _ground_chunk_memo_gen := -1
var _runtime_ground_gen := 0
const GROUND_CHUNK_MEMO_MAX := 8192


## How [method _memo_ground_sig] signs a record: as it is, a pad ([method pad_ground_sig]), a POI sphere
## ([method poi_ground_sig]).
enum { SIG_PLAIN, SIG_PAD, SIG_POI }


## The signature of [param rec] ([param how]: SIG_*), remembered under [param id] while it is the same instance.
## Call with _ground_sig_mutex held.
func _memo_ground_sig(id: String, rec: Dictionary, how: int = SIG_PLAIN) -> String:
	var known: Array = _ground_sig_memo.get(id, [])
	if not known.is_empty() and is_same(known[0], rec):
		return known[1]
	var sig: String
	match how:
		SIG_PAD:
			sig = pad_ground_sig(rec)
		SIG_POI:
			sig = poi_ground_sig(rec)
		_:
			sig = ground_sig(rec)
	_ground_sig_memo[id] = [rec, sig]
	return sig


## A pad's signature in two halves, "<where and what>/<level>": its record without its settled level (z,
## talus_m), then that level. The level comes from the pads it leans on (PadLevels): while some of them are not
## received yet it differs from the one a cache file was built with, and only that half does
## (PlanetTerrain._runtime_ground_fits).
static func pad_ground_sig(rec: Dictionary) -> String:
	var shape := rec.duplicate()
	shape.erase("z")
	shape.erase("talus_m")
	return ground_sig(shape) + "/" + ground_sig([rec.get("z", 0.0), rec.get("talus_m", 0.0)])


## The signature of a networked POI sphere ({dir, radius, id}): its centre to 1e-6 degree (11 cm) and its radius
## to the centimetre. The centre is the village's position brought into the planet's frame at each session, and
## its last bits were never the same twice (2026-12-04 flight: every chunk of a village rejected).
static func poi_ground_sig(p: Dictionary) -> String:
	var ll := HEALPix.vec2lonlat(p.get("dir", Vector3.UP))
	return ground_sig([str(p.get("id", "")), snappedf(ll.x, 1e-6), snappedf(ll.y, 1e-6),
			snappedf(float(p.get("radius", 0.0)), 0.01)])


## A short, stable signature of [param v] (a record, or a list of them): Godot's hash of its content, which has
## no seed, so the same record gives the same string in every session. Records hold plain values only (the
## derived "_" fields of a village road included, worked out the same way each time). Two records equal but for
## the order their keys were written in sign differently: one rebuild too many, never a wrong ground.
static func ground_sig(v: Variant) -> String:
	return "%08x" % (hash(v) & 0xFFFFFFFF)


## Collect the profiles whose computation has finished, and submit the
## starved lines whose tiles have all arrived. Returns the feature ids whose
## profile was just born — empty when nothing moved. Called periodically by
## PlanetTerrain while grade_profiles_incomplete(); the tile walk is
## memoised, so a retry costs one availability check per tile.
## [param block] waits for the computations instead of skipping the ones
## still running — tools only; a task once waited for is gone from the pool,
## so is_task_completed() cannot be asked about it afterwards.
func retry_starved_grade_profiles(block: bool = false) -> PackedInt32Array:
	var born := PackedInt32Array()
	if _grade_starved.is_empty() and _grade_pending.is_empty():
		return born
	_grade_mutex.lock()
	var settled := false
	for fid: int in _grade_pending.keys():
		var entry: Dictionary = _grade_pending[fid]
		if not block and not WorkerThreadPool.is_task_completed(int(entry["task_id"])):
			continue
		PerfTasks.wait(int(entry["task_id"]), "planet_data")
		_grade_pending.erase(fid)
		var awaited: Array = entry["result_ref"][2]
		if not awaited.is_empty():
			# Read beside a tile that is still coming: laid again once it is here.
			_grade_starved.append({"road": entry["road"], "tiles": entry["tiles"], "awaited": awaited})
			continue
		settled = true
		var profile: Dictionary = entry["result_ref"][0] if entry["result_ref"][0] != null else {}
		var tr := Time.get_ticks_msec()
		if _grade_register(entry["road"], profile):
			born.append(fid)
			print("[PlanetData] profil fid %d de '%s' : %.0f km, %d nœud(s), %d segment(s) — calcul %d ms, enregistrement %d ms"
					% [fid, planet_name,
					(float(profile["along1"]) - float(profile["along0"])) / 1000.0,
					(profile["knots_along"] as PackedFloat64Array).size(),
					(profile["segments"] as Array).size(),
					int(entry["result_ref"][1]), Time.get_ticks_msec() - tr])
	var pending := _grade_starved.duplicate()
	_grade_starved.clear()
	for entry: Dictionary in pending:
		var tiles: Dictionary = entry["tiles"]
		var state := _grade_tiles_missing(tiles)
		if int(state["missing"]) > 0:
			if not bool(state["hopeless"]):
				_grade_starved.append(entry)
			else:
				settled = true
			continue
		var awaited: Array = entry.get("awaited", []).filter(func(t: Vector2i) -> bool:
			return not tile_on_hand(t.x, t.y) and TileResidency.on_its_way(self, t.x, t.y))
		if not awaited.is_empty():
			entry["awaited"] = awaited
			_grade_starved.append(entry)
			continue
		_grade_submit(entry["road"], tiles)
	# The provisional set shrinks to what is still waiting or computing — only when a line left
	# both queues: the rebuild walks 8 neighbours of every tile of every waiting line, ~400 ms on
	# the client for a line round the planet, and it ran on every 2 s retry while one computed.
	if settled:
		_grade_starved_tiles.clear()
		for entry: Dictionary in _grade_starved:
			_grade_starve_tiles_only(entry["tiles"])
		for fid: int in _grade_pending:
			_grade_starve_tiles_only((_grade_pending[fid] as Dictionary)["tiles"])
	_grade_mutex.unlock()
	if not born.is_empty():
		print("[PlanetData] %d profil(s) de ligne né(s) sur '%s' — %s — %d ligne(s) en attente de tuile, %d en calcul"
				% [born.size(), planet_name, _grade_summary(), _grade_starved.size(), _grade_pending.size()])
	return born


## BLOCKING: bring every profile to birth now — fetch the tiles of the
## starved lines (streaming source), wait for the worker tasks, register.
## For tools and tests (the railway probe); the game never waits, it polls.
## Returns the feature ids born. [param max_rounds] bounds the fetch loops.
func flush_grade_profiles(max_rounds: int = 4) -> PackedInt32Array:
	var born := PackedInt32Array()
	if not has_profiled_lines():
		return born
	_ensure_grade_profiles()
	for _round in max_rounds:
		if not grade_profiles_incomplete():
			break
		if remote_source != null:
			for entry: Dictionary in _grade_starved:
				for ipix: int in (entry["tiles"] as Dictionary):
					remote_source.fetch_now(export_nside, ipix)
				for t: Vector2i in entry.get("awaited", []):
					remote_source.fetch_now(t.y, t.x)
		born.append_array(retry_starved_grade_profiles(true))
	# Tasks submitted by the last retry.
	born.append_array(retry_starved_grade_profiles(true))
	return born


func _grade_starve_tiles_only(tiles: Dictionary) -> void:
	for ipix: int in tiles:
		_grade_starved_tiles[ipix] = true
		for nb: int in HEALPix.get_neighbors_nest(export_nside, ipix).values():
			if nb >= 0:
				_grade_starved_tiles[nb] = true


## Vertex spacing, in metres, of the FINEST terrain mesh this planet builds.
##
## Mirrors PlanetChunk's own `_crack_vtx_spacing` (HEALPix pixel side over the
## chunk resolution), because that grid is what decides where the rendered and
## collided chasm rim actually is: the mesh samples crack_offset at its
## vertices, so the last solid vertex can be a whole spacing outside the
## analytic rim. Bridge abutments are sized on this.
func terrain_vertex_spacing_m() -> float:
	var finest_nside: int = 1 << maxi(max_quadtree_depth, 0)
	var res: int = maxi(chunk_resolution, 1)
	return HEALPix.pixel_side_length(finest_nside, radius) / float(res)


## Terrain sampler for the bridge builders: altitude for a direction, read from
## ONE pinned export tile so every sample of one bridge comes off the same
## bilinear surface with no seam inside the deck.
func bridge_height_sampler(ipix: int) -> Callable:
	var ns := export_nside
	return func(dir: Vector3) -> float:
		return sample_height_for_direction(dir, ipix, -1, Vector2i(-1, -1), null, ns, null, 0.0,
				CrackCarve.NONE)


## Road records for the HEALPix chunk (hp_nside, hp_ipix), resolving the pyramid
## level for you. Empty when the planet has no pack.
##
## Roads are baked down to the quadtree depth so a chunk normally gets its own
## tile and the records are exactly its stretch. A chunk finer than the deepest
## baked level falls back to the ancestor tile, whose pieces reach beyond this
## chunk — callers that emit geometry must clip; callers that test a point
## (prop spawners) do not care.
func get_roads_for_chunk(hp_nside: int, hp_ipix: int) -> Array:
	if hp_nside <= 0:
		return []
	var village := _village_road_pieces(hp_nside, hp_ipix)
	var pack_roads := _pack_roads_for_chunk(hp_nside, hp_ipix)
	return pack_roads if village.is_empty() else pack_roads + village


## The roads of the pack under the chunk, without the villages' own.
func _pack_roads_for_chunk(hp_nside: int, hp_ipix: int) -> Array:
	if _ensure_modifier_pack() == null:
		return []
	var cap := modifier_max_nside_for(ModifierPackScript.KIND_ROAD)
	var nside: int = clampi(hp_nside, 1, cap)
	var ipix := hp_ipix
	var cur := hp_nside
	while cur > nside:
		ipix = HEALPix.parent_pixel(ipix)
		cur /= 2
	return get_chunk_roads(nside, ipix)


# ── Village roads (VillageRoad, LayoutRoads) ─────────────────────────────

## The roads drawn inside the village and city layouts, as road zones (LayoutRoads.to_zones), each
## with its reach for the chunk filter: published whole (copy-on-write) for the mesh workers.
var _village_roads: Array = []


## Register (or replace) the roads of the village bed [param bed_uuid]: [param zones] as
## LayoutRoads.to_zones gives them. Returns the finest-level pixels whose chunks are now stale ({}
## when nothing changed).
func register_village_roads(bed_uuid: String, zones: Array) -> Dictionary:
	var old: Array = village_roads_of(bed_uuid)
	if _same_roads(old, zones):
		return {}
	var next: Array = _village_roads.filter(func(z: Dictionary) -> bool: return str(z["bed"]) != bed_uuid)
	for z: Dictionary in zones:
		var r := z.duplicate()
		var cl: PackedVector2Array = r["centerline"]
		var c := Vector3.ZERO
		for p: Vector2 in cl:
			c += HEALPix.lonlat2vec(p.x, p.y)
		r["_dir"] = c.normalized()
		var reach := 0.0
		for p: Vector2 in cl:
			reach = maxf(reach, (r["_dir"] as Vector3).angle_to(HEALPix.lonlat2vec(p.x, p.y)) * radius)
		r["_reach_m"] = reach + float(r["width"])
		r["_bbox"] = VillageRoadBed.bbox_of(r, radius * PI / 180.0)
		next.append(r)
	_village_roads = next
	_runtime_ground_moved()
	var dirty := {}
	var finest: int = 1 << maxi(max_quadtree_depth, 0)
	for z: Dictionary in old + zones:
		dirty.merge(_pixels_along(z["centerline"],
				float(z["width"]) * 0.5 + VillageRoadBed.EDGE_M + VillageRoadBed.BAND_M, finest))
	return dirty


## The [param nside] pixels the band [param reach_m] metres wide each side of the line [param cl]
## (lon/lat degrees) touches: the ground a village road moves reaches past its vertices' pixels. Each
## segment is walked at most half a pixel (and at most [param reach_m]) at a time, and each sample
## adds its own pixel and the eight points [param reach_m] around it — PadIndex.pixels_of's sampling.
func _pixels_along(cl: PackedVector2Array, reach_m: float, nside: int) -> Dictionary:
	var out := {}
	var mpd := radius * PI / 180.0
	var step := maxf(minf(HEALPix.pixel_side_length(nside, radius) * 0.5, reach_m), 1.0)
	for i in cl.size():
		var a := cl[i]
		var b := cl[mini(i + 1, cl.size() - 1)]
		var ls := maxf(PortableMath.cosine(deg_to_rad(clampf(a.y, -89.5, 89.5))), 1e-6)
		var seg := Vector2((b.x - a.x) * ls, b.y - a.y).length() * mpd
		var n := maxi(1, ceili(seg / step))
		for s in n:
			var p := a.lerp(b, float(s) / float(n))
			out[HEALPix.vec2pix_nest(nside, HEALPix.lonlat2vec(p.x, p.y))] = true
			for k in 8:
				var ang := TAU * float(k) / 8.0
				var q := p + Vector2(PortableMath.cosine(ang) * reach_m / (ls * mpd), PortableMath.sine(ang) * reach_m / mpd)
				out[HEALPix.vec2pix_nest(nside, HEALPix.lonlat2vec(q.x, q.y))] = true
	return out


## The road zones registered for the village bed [param bed_uuid].
## Every village road registered so far, as register_village_roads keeps them (each with its "_dir",
## the middle of its line). The array is replaced whole at each change, never written in place: a
## reader may keep it, hand it to a worker, and tell a change by its identity (the chart's roads do).
func village_roads() -> Array:
	return _village_roads


func village_roads_of(bed_uuid: String) -> Array:
	return _village_roads.filter(func(z: Dictionary) -> bool: return str(z["bed"]) == bed_uuid)


## Is the village bed [param bed_uuid] registered (its plane fitted)?
func has_village_bed(bed_uuid: String) -> bool:
	return not _village_bed_of(bed_uuid).is_empty()


## The whole village roads whose ground (VillageRoadBed) can move a vertex of the chunk
## ([param nside], [param ipix]).
func village_roads_for_chunk(nside: int, ipix: int) -> Array:
	var roads: Array = _village_roads
	if roads.is_empty() or not runtime_ground_applies(nside):
		return []
	var out: Array = []
	var c := HEALPix.pix2vec_nest(nside, ipix)
	var half_diag := _chunk_half_diag(nside)
	for z: Dictionary in roads:
		if _near(z["_dir"], float(z["_reach_m"]) + VillageRoadBed.BAND_M, c, half_diag):
			out.append(z)
	return out


## Could something centred on [param dir] (planet-local unit) and moving the ground up to
## [param reach_m] metres from it reach the chunk of centre [param chunk_dir] (HEALPix.pix2vec_nest)
## and half diagonal [param half_diag] ([method _chunk_half_diag])? Measured from the chunk's centre:
## the filter of the village beds and roads, per chunk. The caller works the chunk out ONCE for all
## the beds or roads it tests: pix2vec_nest per road was most of the 6-10 ms a chunk load spent in
## get_roads_for_chunk on the server, with no road at all (2026-11-07 measure, 118 villages).
func _near(dir: Vector3, reach_m: float, chunk_dir: Vector3, half_diag: float) -> bool:
	return chunk_dir.angle_to(dir) * radius <= reach_m + half_diag


## Three quarters of the side of an [param nside] chunk: its half diagonal, for [method _near].
func _chunk_half_diag(nside: int) -> float:
	return HEALPix.pixel_side_length(nside, radius) * 0.75


## Are the road zones [param a] (registered: with their derived `_` fields) the zones [param b] (as
## LayoutRoads.to_zones gives them), in the same order? Every field of [param b] is compared — the
## centreline and the width, but also the feature id and the sink of a road that gives way — so a
## change of any of them re-registers the roads.
static func _same_roads(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		var za: Dictionary = a[i]
		var zb: Dictionary = b[i]
		for k in zb:
			if not za.has(k) or za[k] != zb[k]:
				return false
	return true


## The pieces of the village roads the chunk ([param nside], [param ipix]) draws: a segment belongs
## to the pixel that holds its midpoint, so two neighbouring chunks never draw the same stretch and
## their pieces meet end to end.
func _village_road_pieces(nside: int, ipix: int) -> Array:
	var roads: Array = _village_roads
	if roads.is_empty() or not runtime_ground_applies(nside):
		return []
	var out: Array = []
	var c := HEALPix.pix2vec_nest(nside, ipix)
	var half_diag := _chunk_half_diag(nside)
	for z: Dictionary in roads:
		if not _near(z["_dir"], float(z["_reach_m"]), c, half_diag):
			continue
		var cl: PackedVector2Array = z["centerline"]
		var cum: PackedFloat64Array = z["_cum_lengths"]
		var run_cl := PackedVector2Array()
		var run_cum := PackedFloat64Array()
		for i in cl.size() - 1:
			var mid := (cl[i] + cl[i + 1]) * 0.5
			if HEALPix.vec2pix_nest(nside, HEALPix.lonlat2vec(mid.x, mid.y)) == ipix:
				if run_cl.is_empty():
					run_cl.append(cl[i])
					run_cum.append(cum[i])
				run_cl.append(cl[i + 1])
				run_cum.append(cum[i + 1])
			elif not run_cl.is_empty():
				out.append(_road_piece(z, run_cl, run_cum))
				run_cl = PackedVector2Array()
				run_cum = PackedFloat64Array()
		if not run_cl.is_empty():
			out.append(_road_piece(z, run_cl, run_cum))
	return out


## One road record (RoadTerrain's format) for the stretch [param cl] / [param cum] of the village
## road [param zone]: what get_roads_for_chunk hands the chunk builders, flagged `village` so they lay
## it on the village's ground (PlanetChunk.village_ground_sampler) and sink it by its `_sink_m`.
static func _road_piece(zone: Dictionary, cl: PackedVector2Array, cum: PackedFloat64Array) -> Dictionary:
	return {"road_type": zone["road_type"], "width": zone["width"], "centerline": cl, "_cum_lengths": cum,
			"feature_id": zone["feature_id"], "village": true, "_sink_m": float(zone.get("_sink_m", 0.0))}


const BASE_PIXEL_COUNT := 12


## Evict oldest cached chunk images when the cache exceeds the budget.
## Server mode (_server_no_evict) skips eviction entirely.
func _evict_lru() -> void:
	if _server_no_evict:
		return
	_cache_mutex.lock()
	while _cache_bytes > MAX_CACHE_BYTES and _cache_tick.size() > 0:
		# La première clé est la tuile la moins récemment lue (une lecture remet sa clé en dernier).
		var oldest_id: int = -1
		for id: int in _cache_tick:
			oldest_id = id
			break
		_cache_tick.erase(oldest_id)
		var old_img: Image = _chunk_images.get(oldest_id)
		if old_img != null:
			_cache_bytes -= old_img.get_width() * old_img.get_height() * 4
		_chunk_images.erase(oldest_id)
		_chunk_floats.erase(oldest_id)
	_cache_mutex.unlock()


## The ground height (m) along unit [param dir]: the export tile holding it,
## sampled bilinearly, plus the procedural mountains and the corundum cracks.
## [param known_export_ipix] >= 0 skips vec2pix_nest (cap-boundary misclassification).
## [param frame] — cadre du chunk appelant ([method make_tile_frame]) : il donne face,
## position et voisines de la tuile réellement lue, remontée de niveau comprise, et rend
## les trois paramètres précédents inutiles.
## [param vtx_spacing_m] — pitch of the grid being built, the LOD gate of the
## mountains and of the cracks: 0 = full detail, what gameplay queries want.
## [param cracks] — CrackCarve.NONE / AUTO (default: the ground as it stands) / CARVE.
func sample_height_for_direction(dir: Vector3, known_export_ipix: int = -1,
		_precomp_face: int = -1, _precomp_xy: Vector2i = Vector2i(-1, -1),
		_cached_neighbors = null, nside: int = -1, frame: TileFrame = null,
		vtx_spacing_m: float = 0.0, cracks: int = CrackCarve.AUTO) -> float:
	if frame != null and frame.native_ok and not PropNet.prof_on:
		var fast: float = frame.native.Sample(dir, known_export_ipix,
				nside if nside > 0 else export_nside, vtx_spacing_m, cracks)
		if not is_nan(fast):
			return fast
	var h := _base_height_for_direction(dir, known_export_ipix,
			_precomp_face, _precomp_xy, _cached_neighbors, nside, frame)
	if _shore_on:
		# The shore profile (ShoreProfile), on the exported height, before the mountains: TileFrameNative's order.
		h = h + _shore_offset(dir, h, nside if nside > 0 else export_nside, frame)
	if _has_mountains == 1:
		# Hot path of every mountain chunk (5 samples a vertex): the frame's C#
		# set is answered right here, one call; everything else goes through
		# _mountain_offset. The rocky terrain is laid over the result (it
		# terraces the ground below it), in the order TileFrameNative.Sample keeps.
		if frame != null and frame.mtn_ready and frame.mtn_set != null:
			var eff := maxf(vtx_spacing_m, _mtn_finest_spacing)
			h = h + frame.mtn_set.Offset(dir, radius, eff)
			if not frame.rck.is_empty():
				h = h + frame.mtn_set.Rock(dir, radius, eff, h)
		else:
			h = h + _mountain_offset(dir, frame, vtx_spacing_m)
			h = h + _rock_offset(dir, frame, vtx_spacing_m, h)
	if _dunes_on:
		# The dune fields (DuneRelief), laid on the relief before the canyons cut it: TileFrameNative.Sample's order.
		h = h + _dune_offset(dir, vtx_spacing_m)
	if _shore_native != null:
		# The shore cliffs (ShoreCliffNative), before the canyons cut the ground: TileFrameNative.Sample's order.
		h = h + _shore_native.Offset(dir, h, vtx_spacing_m)
	if _cy_tiles != null:
		# The pack's canyon lines, answered by the tile this sample reads (TileFrameNative.Sample's order and tile).
		var cy_ns := nside if nside > 0 else export_nside
		var cy_ip := known_export_ipix if known_export_ipix >= 0 else HEALPix.vec2pix_nest(cy_ns, dir)
		var simple: float = _cy_tiles.SimpleHeight(cy_ip, cy_ns, dir, h, vtx_spacing_m)
		if not is_nan(simple):
			h = simple
		else:
			var cy_key: int = _cy_tiles.Key(cy_ip, cy_ns)
			if not _cy_tiles.Has(cy_key):
				pack_canyon_set(cy_ip, cy_ns)
			var feet: PackedVector3Array = _cy_tiles.FeetAt(cy_key, dir)
			var hf := PackedFloat64Array()
			for f: Vector3 in feet:
				var fb := _base_height_for_direction(f, -1, -1, Vector2i(-1, -1), null, cy_ns, frame)
				if _shore_on:
					fb = fb + _shore_offset(f, fb, cy_ns, frame)
				hf.append(fb)
			var carved: float = _cy_tiles.CarveAt(cy_key, dir, h, vtx_spacing_m, hf)
			if not is_nan(carved):
				h = carved
			else:
				# A still streaming tile or concurrent registry reset.
				var cy_set: RefCounted = pack_canyon_set(cy_ip, cy_ns)
				# Its cliffs first: they sharpen the step the ground has between their feet (elevation there).
				if cy_set != null and bool(cy_set.HasCliffs()):
					var temp_feet: PackedVector3Array = cy_set.CliffFeet(dir)
					if not temp_feet.is_empty():
						var temp_hf := PackedFloat64Array()
						for f: Vector3 in temp_feet:
							var fb := _base_height_for_direction(f, -1, -1, Vector2i(-1, -1), null, cy_ns, frame)
							if _shore_on:
								fb = fb + _shore_offset(f, fb, cy_ns, frame)
							temp_hf.append(fb)
						h = h + float(cy_set.CliffOffset(dir, temp_hf, vtx_spacing_m))
				h = h + (float(cy_set.Offset(dir, h, vtx_spacing_m)) if cy_set != null else 0.0)
	if _river_native != null:
		# The rivers (RiverNetNative), over all the relief: TileFrameNative.Sample's order.
		h = _river_native.Ground(dir, h, vtx_spacing_m)
	if cracks != CrackCarve.NONE and corundum_default_biome:
		h = h + CrackCarve.offset(self, dir, frame, vtx_spacing_m, cracks)
	return h


## The shore profile of this session (prepare_shore): on, its packed constants (ShoreProfile.make), the still water.
var _shore_on := false
var _shore_k := PackedFloat64Array()
var _shore_sea := 0.0
## Nova's body/shore_* settings for this session (set by PlanetTerrain._nova_setup when the body's file sets them):
## the PlanetData property name → value. Not saved with the planet.
var shore_overrides: Dictionary = {}


## Settles the shore profile of the session: on when [member shore_profile] (or Nova's override) is set and the body
## draws a level sea; its constants. Called by PlanetTerrain once Nova's settings are read, before the cache is keyed
## and before any chunk is built (main thread). A PlanetData never prepared has no shore profile.
func prepare_shore() -> void:
	var on := bool(shore_overrides.get("shore_profile", shore_profile)) and sea_surface
	_shore_k = PackedFloat64Array()
	_shore_sea = sea_level()
	if on:
		var probe := float(shore_overrides.get("shore_probe_m", shore_probe_m))
		if probe <= 0.0:
			probe = HEALPix.pixel_side_length(maxi(export_nside, 1), radius) / float(maxi(chunk_heightmap_res, 1))
		_shore_k = ShoreProfile.make(float(shore_overrides.get("shore_face_slope", shore_face_slope)),
				float(shore_overrides.get("shore_berm_m", shore_berm_m)),
				float(shore_overrides.get("shore_back_slope", shore_back_slope)),
				float(shore_overrides.get("shore_dean_a", shore_dean_a)),
				float(shore_overrides.get("shore_closure_m", shore_closure_m)),
				float(shore_overrides.get("shore_land_band_m", shore_land_band_m)),
				float(shore_overrides.get("shore_sea_band_m", shore_sea_band_m)),
				float(shore_overrides.get("shore_steep_slope", shore_steep_slope)), probe, shore_dune_m, shore_dune_band_m)
	_shore_on = on


## Is the shore profile on for this session ([method prepare_shore])?
func shore_on() -> bool:
	return _shore_on


## The packed constants of the session's shore profile (empty when off).
func shore_constants() -> PackedFloat64Array:
	return _shore_k


## Does the visual quadtree split once more over the shoreline (shore_fine_mesh with the profile on)?
func shore_fine_mesh_on() -> bool:
	return _shore_on and bool(shore_overrides.get("shore_fine_mesh", shore_fine_mesh))


## What the shore profile (the computed beach) adds to the chunk cache key: "" when off (every other body keeps its
## key byte for byte). Not shore_signature(): that one is the shore cliffs' (Dying Cliffs).
func beach_signature() -> String:
	if not _shore_on:
		return ""
	var parts := PackedStringArray()
	for v: float in _shore_k:
		parts.append(String.num(v, 8))
	parts.append("%.3f" % _shore_sea)
	parts.append(str(shore_fine_mesh_on()))
	return "_bh%d_%s" % [ShoreProfile.ALGO_VERSION, ",".join(parts).md5_text().substr(0, 10)]


# ── Canyon lines of the modifier pack (CanyonLines) ─────────────────────

## The canyon lines of the modifier pack (kind 13, CanyonLines): the registry of
## their per-tile sets (CanyonTilesNative), null when this body carves none — no pack canyon part, pack_canyons off,
## or no C# assembly. Set once by [method prepare_pack_canyons], read-only afterwards (the registry is thread-safe).
var _cy_tiles: RefCounted = null
var _cy_signature := ""
## The fine sub-grid (GradeRefine) on the pack canyons' walls (CaveRefine.zones): on; off only to measure what it costs.
var pack_canyon_refine := true
## How steep a cell near a pack canyon's wall must be to be refined (CaveRefine.PACK_STEEP_TAN; probes may vary it).
var pack_canyon_steep_tan := CaveRefine.PACK_STEEP_TAN
## The relief of the pack canyons (CanyonLines.RELIEF): on; off only to compare with the plain staircase (probes).
var pack_canyon_relief := true
const CanyonLinesScript := preload("res://scenes/planet/canyon/canyon_lines.gd")


## Turns the pack's canyon lines on when [member pack_canyons] is set and the pack has a canyon part. Main thread,
## before the cache key and the first chunk (PlanetTerrain.initialize).
func prepare_pack_canyons() -> void:
	_cy_tiles = null
	_cy_signature = ""
	if not pack_canyons:
		return
	var pack = _ensure_modifier_pack()
	if pack == null:
		return
	var parts: Variant = pack.get_manifest().get("parts", {})
	var part: Variant = (parts as Dictionary).get("canyon", null) if parts is Dictionary else null
	var cliff_part: Variant = (parts as Dictionary).get("cliff", null) if parts is Dictionary else null
	if not (part is Dictionary) and not (cliff_part is Dictionary):
		return
	var reg: RefCounted = CanyonLinesScript.make_registry(export_nside)
	if reg == null:
		push_warning("[PlanetData] %s: the C# assembly is not usable, the pack's canyons are not carved" % planet_name)
		return
	_cy_tiles = reg
	var fp := ""
	if part is Dictionary:
		fp = str((part as Dictionary).get("fingerprint", ""))
		if fp == "":
			fp = JSON.stringify(part, "", true).sha1_text()
	_cy_signature = "_pc%d_%s" % [CanyonLinesScript.ALGO_VERSION, fp.substr(0, 12)]
	# The relief's constants and the C# revision of its code: a tuning changes the ground, so the chunk cache must see it.
	if pack_canyon_relief:
		_cy_signature += "_r%s" % CanyonLinesScript.relief_signature()
	# The cliffs (kind 14): their part's fingerprint too.
	if cliff_part is Dictionary:
		var cf := str((cliff_part as Dictionary).get("fingerprint", ""))
		if cf == "":
			cf = JSON.stringify(cliff_part, "", true).sha1_text()
		_cy_signature += "_cl%s" % cf.substr(0, 12)


## Does this body carve the pack's canyon lines?
func has_pack_canyons() -> bool:
	return _cy_tiles != null


## What the pack's canyon lines add to the chunk cache key and relief_signature: "" without any.
func pack_canyon_signature() -> String:
	return _cy_signature


## What the pack's canyon lines take off the ground (≤ 0, m) at unit [param dir] sampled from elevation tile
## ([param ipix], [param nside]) on a grid of pitch [param vtx_spacing_m]: the C# registry's answer
## (TileFrameNative.Sample asks the same), or, for a tile not registered yet, the same set's once built. Any thread.
func pack_canyon_offset(dir: Vector3, h: float, ipix: int, nside: int, vtx_spacing_m: float) -> float:
	if _cy_tiles == null:
		return 0.0
	var c: float = _cy_tiles.Offset(dir, h, ipix, nside, vtx_spacing_m)
	if not is_nan(c):
		return c
	var cset: RefCounted = pack_canyon_set(ipix, nside)
	return float(cset.Offset(dir, h, vtx_spacing_m)) if cset != null else 0.0


## How much the pack's canyons keep the crack network off at unit [param dir] (0..1; 0 without any): the C# registry's
## answer (TileFrameNative.Factor asks the same), or the same set's once built. The export-level tile holding dir
## answers, whoever asks. Any thread.
func pack_canyon_crack_mask(dir: Vector3) -> float:
	if _cy_tiles == null:
		return 0.0
	var c: float = _cy_tiles.CrackMask(dir)
	if not is_nan(c):
		return c
	var cset: RefCounted = pack_canyon_set(HEALPix.vec2pix_nest(export_nside, dir), export_nside)
	return float(_cy_tiles.MaskOf(cset, dir)) if cset != null else 0.0


## The pack canyon set of chunk ([param hp_nside], [param hp_ipix]) when one of its lines' WALLS comes within
## [param reach_m] of the chunk's centre (the colour pass, the refinement, the LOD split), else null.
func pack_canyon_chunk_set(hp_nside: int, hp_ipix: int, reach_m: float) -> RefCounted:
	if _cy_tiles == null or hp_nside <= 0 or hp_ipix < 0:
		return null
	var cset: RefCounted = pack_canyon_set(hp_ipix, hp_nside)
	if cset == null:
		return null
	# Near asked of the registry (CanyonTilesNative.NearOf), not of the tile's set: that call from the scatter's worker
	# tasks threw "Handle is not initialized" (Nova's game view by a canyon, 2026-12-05). A tile still streaming is not
	# registered (-1): its set answers, any failure counting as "not near".
	var dir := HEALPix.pix2vec_nest(hp_nside, hp_ipix)
	var near_i: int = int(_cy_tiles.NearOf(hp_ipix, hp_nside, dir, reach_m))
	if near_i == 0:
		return null
	if near_i < 0:
		var near: Variant = cset.Near(dir, reach_m)
		if not (near is bool and near):
			return null
	return cset


## The strata LUT of the pack canyons (CanyonLines.build_lut over this body's altitudes) as shader globals
## (canyon_strata.gdshaderinc: canyon_pack_lut, canyon_pack_range). Main thread, client only, once.
func apply_pack_canyon_globals() -> void:
	if _cy_tiles == null:
		return
	var cset: RefCounted = CanyonLinesScript.stack_set(CanyonLinesScript.DEFAULT_STACK)
	if cset == null:
		return
	var lo := height_offset * terrain_exaggeration - 200.0
	var hi := (height_offset + max_height) * terrain_exaggeration + 200.0
	var lut: Array = CanyonLinesScript.build_lut(CanyonLinesScript.stack(CanyonLinesScript.LUT_STACK), cset, lo, hi)
	RenderingServer.global_shader_parameter_set(&"canyon_pack_lut", lut[0])
	RenderingServer.global_shader_parameter_set(&"canyon_pack_range", Vector4(float(lut[1]), float(lut[2]), 1.0,
			CanyonLinesScript.stack_rubble_color().srgb_to_linear().get_luminance()))


## The set carving the pack tile that answers for elevation tile ([param ipix], [param nside]) (null: no line there),
## built from that tile's records (and registered when it is not yet). Any thread.
func pack_canyon_set(ipix: int, nside: int) -> RefCounted:
	if _cy_tiles == null:
		return null
	var level := nside
	var ip := ipix
	while level > export_nside:
		level >>= 1
		ip >>= 2
	var key: int = (level << 32) | ip
	if _cy_tiles.Has(key):
		return _cy_tiles.Get(key)
	return _pack_canyon_tile(ip, level)


## Does a decoded modifier tile hold canyon or cliff lines?
static func _has_pack_lines(mods: Dictionary) -> bool:
	return not (mods.get("canyon_lines", []) as Array).is_empty() or not (mods.get("cliff_lines", []) as Array).is_empty()


func _pack_canyon_tile(ip: int, level: int) -> RefCounted:
	var tok := _main_scope()
	var out := _pack_canyon_tile_built(ip, level)
	_main_scope_end("canyon:tile", tok)
	return out


## A ClientPerf scope (debug_perf) opened on the main thread only, 0 elsewhere and in the editor: what a ground
## reading builds there (a tile's dune mask, canyon set) shows on the hitch lines; the workers build them too.
static func _main_scope() -> int:
	if Engine.is_editor_hint() or OS.get_thread_caller_id() != OS.get_main_thread_id():
		return 0
	return ClientPerf.scope_begin()


static func _main_scope_end(scope_name: String, token: int) -> void:
	if token != 0:
		ClientPerf.scope_end(scope_name, token)


func _pack_canyon_tile_built(ip: int, level: int) -> RefCounted:
	var key: int = (level << 32) | ip
	# A streamed tile still on its way reads as empty: answer without it, but do not remember that answer (the chunks
	# that need it wait meanwhile, modifiers_pending_at).
	var pack = _ensure_modifier_pack()
	var pending: bool = pack != null and pack.tile_state(level, ip) == ModifierPack.TILE_PENDING
	var mods: Dictionary = get_chunk_modifiers(level, ip)
	var recs: Array = mods.get("canyon_lines", [])
	var cliffs: Array = mods.get("cliff_lines", [])
	var cset: RefCounted = null
	if not recs.is_empty() or not cliffs.is_empty():
		var mpd := radius * PI / 180.0
		cset = CanyonLinesScript.build_set(CanyonLinesScript.lines_from_records(recs, mpd, PackedFloat64Array()), mpd,
				CanyonLinesScript.cliffs_from_records(cliffs, mpd, PackedFloat64Array()),
				CanyonLinesScript.RELIEF if pack_canyon_relief else {})
	if not pending and not _cy_tiles.Has(key):
		_cy_tiles.Put(key, cset)
	elif not pending:
		# Another thread registered this tile meanwhile: answer with ITS set (the same lines, the same answers).
		_cy_tiles.Hold(cset)
		return _cy_tiles.Get(key)
	elif cset != null:
		# A tile still streaming: this set is answered with but not registered. Held by the C# side a while, or its
		# managed instance goes to the collector while chunk tasks still call it (CanyonTilesNative.Hold).
		_cy_tiles.Hold(cset)
	return cset


## Registers the canyon tile of chunk ([param ipix], [param nside]) and, when it has lines, its neighbours
## (prepare_mountain_frame): what the chunk's samples, border vertices and probes will ask.
func prepare_pack_canyons_around(ipix: int, nside: int) -> void:
	var level := nside
	var ip := ipix
	while level > export_nside:
		level >>= 1
		ip >>= 2
	if not _cy_tiles.Has((level << 32) | ip):
		_pack_canyon_tile(ip, level)
	if not _has_pack_lines(get_chunk_modifiers(level, ip)):
		return
	for side: Variant in HEALPix.get_neighbors_nest(level, ip).values():
		var n := int(side)
		if n >= 0 and not _cy_tiles.Has((level << 32) | n):
			_pack_canyon_tile(n, level)

# ── Shore cliffs (Dying Cliffs) ──────────────────────────────────────────

## The shore cliffs' lines of a body: the plateau ends in a wall over the dust sea along them. They travel in the map,
## as the SHORE_CLIFF part of the modifier pack (kind 15, export_canyons.py from the QGIS layer shore_cliff; whole
## lines at level n1, which the client receives with the pack's floor before the key). A pack without that part: no
## shore cliff, and nothing changes, the cache key included (shore_signature).
## In the chunk cache key with the part's fingerprint (shore_signature): bump on any change of what ShoreCliffShape builds.
## 14: the fine edge's snapping reads the cracks and the core only within 3 pitches of the edge (a vertex farther than
## that could, at a block joint, have counted as a moved vertex's wall neighbour before).
const SHORE_ALGO_VERSION := 14
## The prop keys of a SHORE_CLIFF record, in the order ShoreCliffNative.AddLinesPack takes their string ids.
const SHORE_PACK_KEYS: Array[String] = ["lip_mm", "drop_mm", "land_flat_mm", "land_blend_mm", "sea_flat_mm",
		"sea_blend_mm", "end_taper_mm", "seed", "open_start", "open_end"]
## The level the SHORE_CLIFF part is stored at (export/planet/shore_cliffs.py LEVEL).
const SHORE_PACK_NSIDE := 1
## The body's ShoreCliffNative (the terrain layer and the fine reliefs), or without the assembly its GDScript reference
## ShoreCliffRelief (the terrain layer only, ADR 0016); null without lines.
var _shore_native: RefCounted = null
var _shore_sig := ""


## Loads the body's shore lines from the modifier pack's SHORE_CLIFF part into a ShoreCliffNative. After
## attach_remote_modifiers, before the bridges, the line profiles, the cache key and the first chunk: on the preparation's
## thread (prepare_off_main_thread), then by PlanetTerrain.initialize, which finds the same part read. Without the C#
## assembly, into its GDScript reference ShoreCliffRelief: the same terrain layer bit for bit (test_shore_cliff.gd), so
## the same cache key; only the fine relief and the wall's own mesh (drawing, fine collision) are left out.
func prepare_shores() -> void:
	var pack = _ensure_modifier_pack()
	var parts: Variant = pack.get_manifest().get("parts", {}) if pack != null else null
	var part: Variant = (parts as Dictionary).get("shore_cliff") if parts is Dictionary else null
	if not (part is Dictionary):
		_shore_native = null
		_shore_sig = ""
		return
	# Read already (about 1 s for a planet's lines, which would hold the main thread).
	if _shore_native != null and _shore_sig == _shore_part_signature(part as Dictionary):
		return
	prepare_shores_from_pack(pack, part as Dictionary)


## What the SHORE_CLIFF part [param part] of a pack's manifest adds to the chunk cache key.
func _shore_part_signature(part: Dictionary) -> String:
	var fp := str(part.get("fingerprint", ""))
	if fp == "":
		fp = JSON.stringify(part, "", true).sha1_text()
	return "_sh%d_m%s" % [SHORE_ALGO_VERSION, fp.substr(0, 12)]


## [method prepare_shores] from an open modifier pack [param pack] whose manifest lists the SHORE_CLIFF part
## [param part] (its "fingerprint" goes into the key).
func prepare_shores_from_pack(pack, part: Dictionary) -> void:
	_shore_native = null
	_shore_sig = ""
	var made := _new_shore_native()
	var native: RefCounted = made[0]
	var key_sids := PackedInt32Array()
	for k: String in SHORE_PACK_KEYS:
		key_sids.append(int(pack.string_id(k)))
	var t0 := Time.get_ticks_msec()
	var added := 0
	var read := 0
	for ipix in pack.get_tile_ipix(SHORE_PACK_NSIDE):
		var tile: PackedByteArray = pack.read_tile(SHORE_PACK_NSIDE, int(ipix))
		var blk := ModifierPack.kind_block(tile, ModifierPack.KIND_SHORE_CLIFF)
		if blk.x < 0:
			continue
		read += blk.z
		added += int(native.AddLinesPack(tile.slice(blk.x, blk.x + blk.z), blk.y, key_sids))
	if added <= 0:
		return
	_finish_shores(native, made[1] != null, "the map (%d KiB)" % (read / 1024), t0, _shore_part_signature(part))


## The shore lines of a lines file's text (format 5, the generator's: tools/planettech/shore_cliffs), for the tests
## and tools; the game reads them from the map ([method prepare_shores]). [param source] names it in the log.
func prepare_shores_from(text: String, source: String) -> void:
	_shore_native = null
	_shore_sig = ""
	var made := _new_shore_native()
	var native: RefCounted = made[0]
	# Parsed in C#: a planet's file holds a million vertices.
	var t0 := Time.get_ticks_msec()
	if int(native.AddLinesJson(text)) <= 0:
		return
	_finish_shores(native, made[1] != null, "%s (%d KiB)" % [source, text.length() / 1024], t0,
			"_sh%d_%08x" % [SHORE_ALGO_VERSION, hash(text) & 0xFFFFFFFF])


## [ShoreCliffNative or ShoreCliffRelief, the C# script or null], configured for this body.
func _new_shore_native() -> Array:
	var script := NativeScript.load_usable("res://scenes/planet/native/ShoreCliffNative.cs",
			["Configure", "AddLinesJson", "AddLinesPack", "Finish", "Offset", "LinesNear", "NearEdge", "KeepOut",
			"SetCracks", "Fine", "LineId", "LineSeed"])
	var native: RefCounted
	if script == null:
		push_warning("[shores] %s: no C# assembly, the shore cliffs' terrain layer from its GDScript reference" % planet_name)
		native = ShoreCliffRelief.new()
	else:
		native = script.new()
	native.Configure(radius)
	return [native, script]


func _finish_shores(native: RefCounted, has_assembly: bool, source: String, t0: int, signature: String) -> void:
	native.Finish()
	print("[shores] %s: %d lines from %s ready in %d ms" % [planet_name, int(native.LineCount()), source,
			Time.get_ticks_msec() - t0])
	if not bool(native.HasLines()):
		return
	# The plateau's crack network notches the lip where it meets a line (the fine mesh goes down into the crack with the
	# terrain), at the finest chunk grid's vertex spacing, as the terrain carves it.
	if has_assembly and corundum_default_biome and crack_width_m > 0.0 and crack_spacing_m > 0.0 \
			and crack_noise().native != null:
		var finest := HEALPix.pixel_side_length(1 << maxi(max_quadtree_depth, 0), radius) / float(maxi(chunk_resolution, 1))
		native.SetCracks(crack_noise().native, crack_spacing_m, crack_width_m, crack_depth_m, finest)
	_shore_native = native
	_shore_sig = signature


func has_shores() -> bool:
	return _shore_native != null


## What the shore cliffs add to the chunk cache key: "" without any (every other body keeps its key byte for byte).
func shore_signature() -> String:
	return _shore_sig


## Indices (in ShoreCliffNative) of the shore lines whose band comes within [param reach_m] of unit [param dir].
func shores_near(dir: Vector3, reach_m: float) -> PackedInt32Array:
	if _shore_native == null:
		return PackedInt32Array()
	return PackedInt32Array(_shore_native.LinesNear(dir, reach_m))


# ── Rivers (RiverNetNative) ─────────────────────────────────────────────

## The body's rivers file, made from its map; none: a body without rivers.
const RIVERS_PATH := "res://assets/planets/%s/rivers/%s_rivers.bin"
const RIVER_CAVES_PATH := "res://assets/planets/%s/rivers/%s_caves.tres"
## How much finer than the finest level the ground is drawn along a bank: 2^3 times, some 3 m between two points on tarsis_4.
const RIVER_LEVELS := 3
## The body's marshes (MarshCore), beside its rivers; and how much finer their ground is drawn: some 0.75 m between two points on tarsis_4,
## for shores a stride wide.
const MARSHES_PATH := "res://assets/planets/%s/rivers/%s_marshes.json"
const MARSH_LEVELS := 5
## The body's small lakes (LakeFile), thousands of them, found once for the whole body in the hollows of its ground.
const LAKES_PATH := "res://assets/planets/%s/rivers/%s_lakes.bin"
## How far from the water the banks' own scatter layers may reach (NovaSchema "bank_max_m"), m.
const RIVER_BELT_M := 60.0
## The body's RiverNetNative: the one object the server's and the players' ground both ask; null without rivers.
var _river_native: RefCounted = null
var _river_tried := false
var _river_mutex := Mutex.new()


## Opens the body's rivers. Before the modifier pack's first tile, the bridges, the line profiles, the cache key and the first chunk. Any
## thread.
func prepare_rivers() -> void:
	if _river_tried:
		return
	_river_mutex.lock()
	if not _river_tried:
		_open_rivers()
		_river_tried = true
	_river_mutex.unlock()


func _open_rivers() -> void:
	var path := RIVERS_PATH % [planet_name, planet_name]
	if not FileAccess.file_exists(path):
		return
	var script := NativeScript.load_usable("res://scenes/planet/native/RiverNetNative.cs",
			["Load", "Signature", "Covers", "Ground", "Edge", "At", "Banks", "Near", "Drop", "Water", "Bed", "BankMap", "OpenMap", "Wet",
			"Bank", "BankSteps", "Falls", "CliffsToAsk", "Cliff", "Crags", "LoadMarshes", "LoadLakes", "MarshCount", "Shores", "Channels",
			"UnderRock"])
	if script == null:
		push_warning("[rivers] %s: no C# assembly, no river" % planet_name)
		return
	var native: RefCounted = script.new()
	if not bool(native.Load(path)):
		return
	var marshes := MARSHES_PATH % [planet_name, planet_name]
	if FileAccess.file_exists(marshes):
		native.LoadMarshes(marshes)
	var lakes := LAKES_PATH % [planet_name, planet_name]
	if FileAccess.file_exists(lakes):
		native.LoadLakes(lakes)
	_river_native = native
	print("[rivers] %s: %d blocks (%s)" % [planet_name, int(native.BlockCount()), river_signature()])


func has_rivers() -> bool:
	return _river_native != null


## The caves behind the body's falls, each fitted to this very ground; null without any.
func river_caves() -> CaveSiteCatalog:
	var path := RIVER_CAVES_PATH % [planet_name, planet_name]
	if _river_tried and _river_native == null or not ResourceLoader.exists(path):
		return null
	return load(path) as CaveSiteCatalog


## What the rivers add to the chunk cache key: "" without any (every other body keeps its key byte for byte).
func river_signature() -> String:
	return "_river%s" % _river_native.Signature() if _river_native != null else ""


## May the water of a river come within HEALPix pixel ([param nside], [param ipix])? Any thread.
func river_banks_near(nside: int, ipix: int) -> bool:
	return _river_native != null and bool(_river_native.Wet(HEALPix.pix2vec_nest(nside, ipix),
			HEALPix.pixel_side_length(nside, radius) * 0.75 + RIVER_BELT_M))


## Does a river's bank cross HEALPix pixel ([param nside], [param ipix])? Its ground is then drawn finer; past RIVER_LEVELS, only a marsh's.
## Any thread.
func river_banks_in(nside: int, ipix: int) -> bool:
	if _river_native == null:
		return false
	if nside >= 1 << (max_quadtree_depth + RIVER_LEVELS):
		return marsh_in(nside, ipix)
	return bool(_river_native.Banks(HEALPix.pix2vec_nest(nside, ipix), HEALPix.pixel_side_length(nside, radius) * 0.75))


## How much of its biome's small relief (BiomeRelief) the ground keeps at unit [param dir], 0..1: none in a marsh. Any thread.
func relief_left(dir: Vector3) -> float:
	return 1.0 if _river_native == null else float(_river_native.Relief(dir))


## Do the shores of a marsh, not a lake's, cross HEALPix pixel ([param nside], [param ipix])? Any thread.
func marsh_in(nside: int, ipix: int) -> bool:
	return _river_native != null \
			and bool(_river_native.Channels(HEALPix.pix2vec_nest(nside, ipix), HEALPix.pixel_side_length(nside, radius) * 0.75))


## How much finer than the finest level the ground is drawn at most along the water of the land.
func bank_levels() -> int:
	return 0 if _river_native == null else MARSH_LEVELS if int(_river_native.MarshCount()) > 0 else RIVER_LEVELS


## The ground (m) a massif's mesh stands on at unit [param dir]: the terrain's, but under a marsh, which lies in a hole of its rock.
## [param frame] as in [method sample_height_for_direction]. Any thread.
func ground_under_massif(dir: Vector3, frame: TileFrame = null) -> float:
	var h := sample_height_for_direction(dir, -1, -1, Vector2i(-1, -1), null, -1, frame)
	return h if _river_native == null else float(_river_native.UnderRock(dir, h))


## How high (m) the ground of a marsh stands over the one its massif's mesh takes there, 0 elsewhere. Any thread.
func marsh_over_rock(dir: Vector3) -> float:
	if _river_native == null or not bool(_river_native.Shores(dir, 200.0)):
		return 0.0
	var h := sample_height_for_direction(dir)
	return h - float(_river_native.UnderRock(dir, h))


# ── Dune fields (DuneRelief) ─────────────────────────────────────────────

## Does this body carry dune fields ([method prepare_dunes])? Read by the samplers on every thread.
var _dunes_on := false
## Its DuneFieldNative: the C# field and the registry of the mask tiles, shared by every frame; null without the
## assembly (the GDScript then answers everything).
var _dune_native: RefCounted = null
## Export ipix → mask (DuneRelief.build_mask), under _dune_mutex.
var _dune_masks: Dictionary = {}
## Export ipix → [the tiles still streaming it read (_dune_pending_sig), the mask built without them], under
## _dune_mutex: kept while those same tiles are on their way, the mask is built again only when one of them lands.
## Built again at every reading before, a ground reading on the main thread under the intro's streaming took
## 0.3-0.7 s (dust:eye, atmo:sea, 2026-12-14).
var _dune_provisional: Dictionary = {}
## Export ipix → the pool task building its mask (_dune_build_later), under _dune_mutex; joined by the main thread.
var _dune_building: Dictionary = {}
## Main thread: > 0 while a reader that may do without the dunes reads the ground ([method begin_dune_lag]).
var _dune_lag := 0
## Main thread: how many masks were answered as "no dunes" under [method begin_dune_lag] because none was built
## yet. A cache of what was read compares it before and after its reading, and keeps nothing when it moved
## (ClimateWeather.relief_at).
var dune_lagged := 0
const _NO_DUNES := [0.0]
var _dune_mutex := Mutex.new()
## Floor of the dunes' LOD gate: the finest vertex pitch of the body.
var _dune_finest := 0.0
## Stand-in zones per export tile (set_dune_overrides), empty in the game.
var _dune_zone_overrides: Dictionary = {}


## Turns the dune fields on when a biome with BiomeDefinition.dune_fields has zones in the pack. Main thread, after
## set_crack_exclusions (the mask keeps off the baked POIs) and before the cache key and the first chunk
## (PlanetTerrain.initialize). A PlanetData never prepared has no dunes.
func prepare_dunes() -> void:
	_dunes_on = false
	_dune_native = null
	_join_dune_builds()
	_dune_mutex.lock()
	_dune_masks = {}
	_dune_provisional = {}
	_dune_mutex.unlock()
	var pack = _ensure_modifier_pack()
	if pack == null or export_nside <= 0:
		return
	var strings: Array = pack.get_manifest().get("strings", [])
	_auto_load_all_biomes()
	var found := false
	for bd in _all_biomes:
		if bd != null and bd.dune_fields and strings.has(bd.biome_type):
			found = true
			break
	if not found:
		return
	_dune_finest = terrain_vertex_spacing_m()
	_dune_native = DuneRelief.make_native(export_nside, radius, _dune_finest)
	_dunes_on = true


func has_dunes() -> bool:
	return _dunes_on


## Tests / tools: dune fields on a body without a pack, over stand-in zones — {export ipix: [zone, …]} in
## first-match order (a tile left out has none). Main thread only; call before any chunk is built.
func set_dune_overrides(zones_by_tile: Dictionary) -> void:
	_dune_zone_overrides = zones_by_tile
	for zones: Array in zones_by_tile.values():
		for zone: Dictionary in zones:
			PlanetChunk.index_populate_zone(zone)
	_join_dune_builds()
	_dune_mutex.lock()
	_dune_masks = {}
	_dune_provisional = {}
	_dune_mutex.unlock()
	_dune_finest = terrain_vertex_spacing_m()
	_dune_native = DuneRelief.make_native(export_nside, radius, _dune_finest)
	_dunes_on = not zones_by_tile.is_empty()


## The zones the dune mask reads for export tile [param ipix], in first-match order.
func dune_zones_at(ipix: int) -> Array:
	if not _dune_zone_overrides.is_empty():
		return _dune_zone_overrides.get(ipix, [])
	return populate_zones_at(export_nside, ipix)


## What the dune fields add to the chunk cache key and relief_signature: "" without any (every other body keeps its
## key byte for byte). The biomes' dune_fields flag reaches the key through biome_signature, the zones through the
## populate fingerprint, the roads through theirs.
func dune_signature() -> String:
	return "_dn%d" % DuneRelief.ALGO_VERSION if _dunes_on else ""


## The POI spheres the dunes keep off: the baked ones (never the networked: the mask is built once).
func dune_pois() -> Array:
	return _crack_set.baked()


## The dune mask of export tile [param ipix] (DuneRelief.build_mask), built on first ask and remembered — unless a
## streamed tile it reads is still on its way: the answer is then provisional, kept only until one of them lands.
## Any thread. The main thread never builds a mask a worker can: when the tiles it read have landed since, it keeps
## the last provisional answer while a worker builds the new one ([method _dune_build_later]), it waits for a build
## already running (one still queued it does itself: PerfTasks.add_claimable_task), and the first mask of a tile
## sends the eight round it to the workers. Built there each time a tile landed, the weather and the dust read
## 0.8-1.9 s of masks a frame in the intro's descent (2026-12-14).
## The chunks (workers) still build every mask they read: only the main thread's readings may lag a landing.
func dune_mask(ipix: int) -> PackedFloat32Array:
	_dune_mutex.lock()
	var hit: Variant = _dune_masks.get(ipix)
	var held: Variant = _dune_provisional.get(ipix)
	_dune_mutex.unlock()
	if hit != null:
		return hit
	var sig := _dune_pending_sig(ipix)
	if sig != 0 and held != null and int(held[0]) == sig:
		return held[1]
	var main := OS.get_thread_caller_id() == OS.get_main_thread_id()
	if main:
		_reap_dune_builds()
		if held != null:
			_dune_build_later(ipix)
			return held[1]
		if _dune_lag > 0:
			_dune_build_later(ipix)
			dune_lagged += 1
			return PackedFloat32Array(_NO_DUNES)
		_dune_mutex.lock()
		var running: Variant = _dune_building.get(ipix)
		_dune_building.erase(ipix)
		_dune_mutex.unlock()
		if running != null:
			PerfTasks.wait(int(running), "planet_data.gd")
			_dune_mutex.lock()
			hit = _dune_masks.get(ipix)
			held = _dune_provisional.get(ipix)
			_dune_mutex.unlock()
			if hit != null:
				return hit
			if held != null:
				return held[1]
	var tok := _main_scope()
	var mask := _dune_store(ipix, sig, DuneRelief.build_mask(self, ipix))
	_main_scope_end("dune:mask", tok)
	if main:
		for nb: Variant in HEALPix.get_neighbors_nest(export_nside, ipix).values():
			if int(nb) >= 0:
				_dune_build_later(int(nb))
	return mask


## Main thread: the ground readings until [method end_dune_lag] may do without the dunes of a tile whose mask is not
## built yet — read as none while a worker builds it, rather than built here. For what only the client draws from
## the ground around the eye (the weather, the dust, the dust sea): their first readings of a tile whose modifier
## tiles just landed (decoded on first reading) took 0.3-1.9 s a frame at the intro's village (2026-12-14). Never
## around a reading that places anything, nor on the server.
func begin_dune_lag() -> void:
	if OS.get_thread_caller_id() == OS.get_main_thread_id():
		_dune_lag += 1


func end_dune_lag() -> void:
	if OS.get_thread_caller_id() == OS.get_main_thread_id():
		_dune_lag = maxi(_dune_lag - 1, 0)


## Keeps [param mask], built for export tile [param ipix] while the tiles of signature [param sig] were streaming
## (_dune_pending_sig, 0: none), and returns the mask to answer with (one a racing thread kept first wins).
func _dune_store(ipix: int, sig: int, mask: PackedFloat32Array) -> PackedFloat32Array:
	_dune_mutex.lock()
	var raced: Variant = _dune_masks.get(ipix)
	if raced != null:
		mask = raced
	elif sig != 0:
		_dune_provisional[ipix] = [sig, mask]
	else:
		_dune_provisional.erase(ipix)
		_dune_masks[ipix] = mask
	_dune_mutex.unlock()
	if sig == 0 and _dune_native != null and not bool(_dune_native.Has(ipix)):
		_dune_native.Put(ipix, mask)
	return mask


## Builds the mask of export tile [param ipix] on a worker, once at a time, unless it is known for good or for the
## tiles streaming now. Main thread.
func _dune_build_later(ipix: int) -> void:
	_dune_mutex.lock()
	var known: bool = _dune_masks.has(ipix) or _dune_building.has(ipix)
	var held: Variant = _dune_provisional.get(ipix)
	_dune_mutex.unlock()
	if known:
		return
	if held != null:
		var sig := _dune_pending_sig(ipix)
		if sig != 0 and int(held[0]) == sig:
			return
	var task := PerfTasks.add_claimable_task("dune:mask", _dune_build_task.bind(self, ipix), "dune:mask")
	_dune_mutex.lock()
	_dune_building[ipix] = task
	_dune_mutex.unlock()


## A worker's [method _dune_build_later]: bound to [param data] itself (a method Callable would not hold it).
static func _dune_build_task(data: PlanetData, ipix: int) -> void:
	var sig := data._dune_pending_sig(ipix)
	data._dune_store(ipix, sig, DuneRelief.build_mask(data, ipix))


## Joins every mask build, done or not: what they build is about to be thrown away. Main thread.
func _join_dune_builds() -> void:
	_dune_mutex.lock()
	var tasks: Array = _dune_building.values()
	_dune_building = {}
	_dune_mutex.unlock()
	for task: Variant in tasks:
		PerfTasks.wait(int(task), "planet_data")


## Joins the mask builds that are done (each task is waited on once). Main thread.
func _reap_dune_builds() -> void:
	_dune_mutex.lock()
	var done: Array = []
	for ipix: Variant in _dune_building.keys():
		if WorkerThreadPool.is_task_completed(int(_dune_building[ipix])):
			done.append(_dune_building[ipix])
			_dune_building.erase(ipix)
	_dune_mutex.unlock()
	for task: Variant in done:
		PerfTasks.wait(int(task), "planet_data")


## Has export tile [param ipix] a zone of a dune biome?
func _dune_tile_has_zone(ipix: int) -> bool:
	for z: Dictionary in dune_zones_at(ipix):
		if DuneRelief.zone_has_dunes(self, z):
			return true
	return false


## Is a streamed modifier tile the mask of export tile [param ipix] reads (itself, the eight round it, their
## ancestors: the zones inherit) still on its way?
func _dune_tiles_pending(ipix: int) -> bool:
	return _dune_pending_sig(ipix) != 0


## Which of the modifier tiles the dune mask of export tile [param ipix] reads are still streaming (_dune_tiles_pending),
## as a hash of their levels and indices: 0 when none is.
func _dune_pending_sig(ipix: int) -> int:
	var pack = _ensure_modifier_pack()
	if pack == null or not pack.is_streamed():
		return 0
	var levels: PackedInt64Array = pack.get_levels()
	var coarsest: int = int(levels[0]) if not levels.is_empty() else 1
	var sig := 0
	var tiles: Array = [ipix]
	tiles.append_array(HEALPix.get_neighbors_nest(export_nside, ipix).values())
	for t: Variant in tiles:
		var ip := int(t)
		if ip < 0:
			continue
		var ns := export_nside
		while ns >= coarsest:
			if pack.tile_state(ns, ip) == ModifierPack.TILE_PENDING:
				sig = hash([sig, ns, ip]) | 1  # never 0 once a tile is pending
			ns >>= 1
			ip >>= 2
	return sig


## What the dune fields add (m, ≥ 0) at unit [param dir] on a grid of pitch [param vtx_spacing_m]: the mask of
## dir's export tile × DuneRelief.field. The C# twin answers when it holds the mask (TileFrameNative.Sample asks
## the same object); else the mask is built here, registered, and the twin asked again. Any thread.
func _dune_offset(dir: Vector3, vtx_spacing_m: float) -> float:
	var eff := maxf(vtx_spacing_m, _dune_finest)
	if eff >= DuneRelief.GATE_ALL_M:
		return 0.0
	if _dune_native != null:
		var fast: float = _dune_native.Offset(dir, vtx_spacing_m)
		if not is_nan(fast):
			return fast
	var ipix := HEALPix.vec2pix_nest(export_nside, dir)
	var mask := dune_mask(ipix)
	if _dune_native != null and bool(_dune_native.Has(ipix)):
		return _dune_native.Offset(dir, vtx_spacing_m)
	var w: float
	if mask.size() == 1:
		w = mask[0]
	else:
		var uv := _direction_to_pixel_uv(dir, ipix, export_nside)
		w = DuneRelief.mask_at(mask, uv.x, uv.y)
	if w <= 0.0:
		return 0.0
	return w * DuneRelief.field(dir.x, dir.y, dir.z, radius, eff)


## The dunes (m, ≥ 0) at unit [param dir] for a mesh FINER than the terrain, of pitch [param pitch_m]: the same
## surface as [method _dune_offset], read between the terrain's vertices (the terrain's finest pitch is no floor
## here). The GDScript reference of DuneFieldNative.Fine, which a fine mesh laid over the terrain reads through
## DuneFineHeightNative ([method make_dune_fine_height]). 0 on a body without dunes. Any thread.
func dune_fine_offset(dir: Vector3, pitch_m: float) -> float:
	if not _dunes_on or pitch_m >= DuneRelief.GATE_ALL_M:
		return 0.0
	var ipix := HEALPix.vec2pix_nest(export_nside, dir)
	var mask := dune_mask(ipix)
	var w: float
	if mask.size() == 1:
		w = mask[0]
	else:
		var uv := _direction_to_pixel_uv(dir, ipix, export_nside)
		w = DuneRelief.mask_at(mask, uv.x, uv.y)
	if w <= 0.0:
		return 0.0
	return w * DuneRelief.field(dir.x, dir.y, dir.z, radius, pitch_m)


## East and north unit vectors of the tangent plane at unit [param centre] (the frame of DuneFineHeightNative and of
## the Dying Mountain reliefs): east = normalise(Y × centre), north = centre × east.
static func dune_plane_axes(centre: Vector3) -> Array[Vector3]:
	var l := sqrt(centre.z * centre.z + centre.x * centre.x)
	var east := Vector3(1.0, 0.0, 0.0) if l < 1e-12 else Vector3(centre.z / l, 0.0, -centre.x / l)
	return [east, centre.cross(east)]


## Unit direction of the point ([param x] east, [param y] north, m) of the tangent plane at [param centre].
func dune_plane_dir(centre: Vector3, x: float, y: float) -> Vector3:
	var axes := dune_plane_axes(centre)
	return (centre + (axes[0] * x + axes[1] * y) / radius).normalized()


## Registers the dune masks of every export tile within [param reach_m] of unit [param centre], so the C# half
## answers there without a miss. Call before reading a patch ([method make_dune_fine_height]). Any thread.
func prepare_dune_patch(centre: Vector3, reach_m: float) -> void:
	if not _dunes_on:
		return
	# Half a tile's side between probes: no tile the square touches is skipped.
	var step := 0.5 * HEALPix.pixel_side_length(export_nside, radius)
	var n := int(ceil(reach_m / step))
	var seen := {}
	for iy in range(-n, n + 1):
		for ix in range(-n, n + 1):
			var ipix := HEALPix.vec2pix_nest(export_nside, dune_plane_dir(centre, ix * step, iy * step))
			if not seen.has(ipix):
				seen[ipix] = true
				dune_mask(ipix)


## The dunes within [param reach_m] of unit [param centre] as a relief a fine mesh reads (DuneFineHeightNative:
## Reach, Height(x east, y north, pitch)), its mask tiles registered; null without dunes or without the C# half.
func make_dune_fine_height(centre: Vector3, reach_m: float) -> RefCounted:
	if not _dunes_on or _dune_native == null:
		return null
	var script := NativeScript.load_usable("res://scenes/planet/native/DuneFineHeightNative.cs",
			["Configure", "Height", "Dir", "East", "North"])
	if script == null:
		return null
	var patch: RefCounted = script.new()
	prepare_dune_patch(centre, reach_m)
	patch.Configure(_dune_native, centre, reach_m)
	return patch


## The shore profile's correction (m) at unit [param dir] over the exported height [param h] (the tiles alone, at
## pyramid level [param ns]); the slope a central difference of the same exported surface, each probe on its own tile.
func _shore_offset(dir: Vector3, h: float, ns: int, frame: TileFrame) -> float:
	var z := h - _shore_sea
	if z <= _shore_k[ShoreProfile.K_LO] or z >= _shore_k[ShoreProfile.K_TOP]:
		return 0.0
	var g := _shore_slope(dir, ns, frame)
	var beach := ShoreProfile.offset(z, g, _shore_k)
	if _shore_k[ShoreProfile.K_DUNE] <= 0.0:
		return beach
	return beach + ShoreProfile.dunes(dir.x * radius, dir.y * radius, dir.z * radius, z, g, _shore_k)


## The exported slope (tan) at [param dir], level [param ns]: INF at the poles (no shore drawn there).
func _shore_slope(dir: Vector3, ns: int, frame: TileFrame) -> float:
	var probe := _shore_k[ShoreProfile.K_PROBE]
	var pr := ShoreProfile.probes(dir, probe / radius)
	if pr.is_empty():
		return INF
	var he := _base_height_for_direction(pr[0], -1, -1, Vector2i(-1, -1), null, ns, frame)
	var hw := _base_height_for_direction(pr[1], -1, -1, Vector2i(-1, -1), null, ns, frame)
	var hn := _base_height_for_direction(pr[2], -1, -1, Vector2i(-1, -1), null, ns, frame)
	var hs := _base_height_for_direction(pr[3], -1, -1, Vector2i(-1, -1), null, ns, frame)
	return ShoreProfile.slope_of(he, hw, hn, hs, probe)


## The shore profile at unit [param dir] (finest tiles): Vector3(correction m, signed distance to the shoreline m
## (positive inland), exported slope tan). Zero (and INF distance) when the profile is off. For the sea's bathymetry
## and the probes.
func shore_at(dir: Vector3) -> Vector3:
	if not _shore_on:
		return Vector3(0.0, INF, 0.0)
	var h := _base_height_for_direction(dir)
	var g := _shore_slope(dir, export_nside, null)
	var z := h - _shore_sea
	var off := 0.0
	if z > _shore_k[ShoreProfile.K_LO] and z < _shore_k[ShoreProfile.K_HI]:
		off = ShoreProfile.offset(z, g, _shore_k)
	return Vector3(off, ShoreProfile.distance(z, g, _shore_k), g)


## The signed distance to the shoreline (m, positive inland) as a Callable of a unit direction, for one worker's laying
## (NovaScatter): the exported surface alone, so the same answer at every level of detail and on the server.
func shore_distance_sampler() -> Callable:
	var held: Array = []  # its tile frame, made at the first question: most chunks never ask
	return func(dir: Vector3) -> float:
		if held.is_empty():
			held.append(make_tile_frame())
		var frame: TileFrame = held[0]
		if frame.native != null:
			var fast: float = frame.native.ShoreDistance(dir, export_nside)
			if not is_nan(fast):
				return fast
		var h := _base_height_for_direction(dir, -1, -1, Vector2i(-1, -1), null, export_nside, frame)
		return ShoreProfile.distance(h - _shore_sea, _shore_slope(dir, export_nside, frame), _shore_k)


## The exported heights (m over the still water) a chunk must span to hold the shore's fine part (beach face, berm,
## inner foreshore): the finer quadtree level and the doubled collision grid go to such chunks.
const SHORE_FINE_Z_LO := -1.0
const SHORE_FINE_Z_HI := 0.6


## Does HEALPix pixel ([param nside], [param ipix]) hold the shore's fine part (shore_fine_mesh_on)? 1 yes, 0 no, -1
## not known yet (a tile of it not loaded). From the exported heights on its 3 x 3 grid (corners, edge middles, centre):
## their range meets [SHORE_FINE_Z_LO, SHORE_FINE_Z_HI] and the coast there is not steep. Any thread.
func shore_holds_waterline(nside: int, ipix: int) -> int:
	if not shore_fine_mesh_on():
		return 0
	var lo := INF
	var hi := -INF
	var g_lo := INF
	for row: PackedVector3Array in HEALPix.get_pixel_grid(nside, ipix, 2):
		for d: Vector3 in row:
			if not has_usable_tile(HEALPix.vec2pix_nest(export_nside, d), export_nside):
				return -1
			var z := _base_height_for_direction(d) - _shore_sea
			lo = minf(lo, z)
			hi = maxf(hi, z)
	if hi < SHORE_FINE_Z_LO or lo > maxf(SHORE_FINE_Z_HI, _shore_k[ShoreProfile.K_TOP]):
		return 0
	var c: Vector3 = HEALPix.pix2vec_nest(nside, ipix)
	g_lo = _shore_slope(c, export_nside, null)
	# The coastal dunes are as fine as the beach: their whole belt is held too.
	if lo > (maxf(SHORE_FINE_Z_HI, _shore_k[ShoreProfile.K_BAND] * g_lo) if _shore_k[ShoreProfile.K_DUNE] > 0.0 else SHORE_FINE_Z_HI):
		return 0
	return 0 if g_lo >= _shore_k[ShoreProfile.K_S1] else 1


## The heightmap alone (pack tiles, pyramid climb, equirect fallback) — the
## body sample_height_for_direction wraps. Both fallback returns live here, so
## the mountain offset applies to every path.
func _base_height_for_direction(dir: Vector3, known_export_ipix: int = -1,
		_precomp_face: int = -1, _precomp_xy: Vector2i = Vector2i(-1, -1),
		_cached_neighbors = null, nside: int = -1, frame: TileFrame = null) -> float:
	if PropNet.prof_on:
		# Les constructeurs de chunks passent TOUJOURS known_export_ipix (ils savent dans
		# quelle tuile ils travaillent) ; une requête de gameplay ne le connaît pas et le
		# fait déduire de la direction. Ce seul bit sépare "génération de terrain" de
		# "quelqu'un demande l'altitude du sol", et ne coûte rien.
		_prof_count_sampler("dir_chunk" if known_export_ipix >= 0 else "dir_query")
	# nside <= 0 → finest level (export_nside). Chunk builders pass the chunk's
	# own pyramid level so a coarse chunk reads its coarse tile, not many fine ones.
	var ns := nside if nside > 0 else export_nside
	var ipix: int
	if known_export_ipix >= 0:
		ipix = known_export_ipix
	else:
		ipix = HEALPix.vec2pix_nest(ns, dir)
	var floats := frame.floats(ipix, ns) if frame != null else load_chunk_floats(ipix, ns)
	if floats.is_empty() and pack_is_sparse():
		# Pack creux : cette tuile n'a pas été stockée parce que l'upsample de son parent
		# la reproduit à epsilon près. On remonte donc au plus fin ancêtre présent — et
		# l'UV doit être recalculé pour LUI, ce qui est la raison pour laquelle la
		# remontée vit ici et non dans le chargement de tuile.
		# Once per tile and frame (TileFrame.climbs). A guess is still COUNTED per sample below.
		var memo: Variant = frame.climbs.get(_tile_id(ipix, ns)) if frame != null else null
		var up: Vector2i
		var guess := false
		if memo != null:
			up = memo[0]
			guess = memo[1]
		else:
			up = _finest_present_ancestor(ipix, ns)
			# Élaguée pour de bon, ou simplement pas encore arrivée ? La carte de présence
			# tranche, et sans jamais bloquer. Dans le doute (carte du shard pas encore
			# là), on compte la remontée comme provisoire : la géométrie reste utilisable
			# tout de suite, elle n'est simplement pas persistée.
			if up.y > 0:
				guess = _climb_is_guess(ns, ipix)
			if frame != null:
				frame.climbs[_tile_id(ipix, ns)] = [up, guess]
		if up.y > 0:
			if guess:
				climb_mark()
			elif frame != null and frame.native != null:
				# Pruned for good: the C# may go straight to the ancestor. A guess stays here.
				frame.native.Redirect(_tile_id(ipix, ns), _tile_id(up.x, up.y))
			ipix = up.x
			ns = up.y
			floats = frame.floats(ipix, ns) if frame != null else load_chunk_floats(ipix, ns)
			# Tout ce que l'appelant a précalculé décrit la tuile DEMANDÉE et ne décrit
			# plus celle qu'on vient de choisir. Les voisins désigneraient un autre pixel
			# dans la marge de mélange ; et _precomp_xy, surtout, est la position ENTIÈRE
			# du pixel à son niveau — elle est divisée par deux à chaque remontée, donc la
			# garder décale l'UV local et lit le terrain ailleurs. (La face, elle, est
			# invariante par la remontée : le parent d'un pixel est sur la même face.)
			# Le constructeur de collision remplit ces deux paramètres depuis longtemps :
			# sur un pack creux — celui de tarsis_3 l'est à 69,5 % — la collision
			# échantillonnait donc un autre endroit que le rendu partout où la tuile fine
			# est élaguée.
			_cached_neighbors = null
			_precomp_face = -1
			_precomp_xy = Vector2i(-1, -1)
	# Le cadre, lui, est indexé par tuile : il donne les précalculs de celle qu'on lit
	# vraiment, y compris après la remontée ci-dessus. C'est pour ça qu'il est renseigné
	# ICI et non chez l'appelant.
	if frame != null:
		var pc: Array = frame.entry(ipix, ns)
		_precomp_face = pc[1]
		_precomp_xy = pc[2]
		_cached_neighbors = pc[3]
	if floats.is_empty():
		# DEBUG: the per-chunk tile is not available at sample time — this vertex
		# gets its elevation from the equirect global map, which is a different
		# (usually flatter) surface. If this fires while building the plateau
		# chunks, that is why the runtime terrain sits kilometres below the props.
		_height_fallback_hits += 1
		if _height_fallback_hits <= 8 or _height_fallback_hits % 4096 == 0:
			print("[PlanetData][DBG] height fallback → equirect map: export_ipix=%d hits=%d (per-chunk .r32 missing/unreadable at sample time)" % [
				ipix, _height_fallback_hits])
		return sample_height_at(dir)

	# Get local UV within the pixel
	var local_uv := _direction_to_pixel_uv(dir, ipix, ns,
			_precomp_face, _precomp_xy)
	# Côté de la tuile déduit du tableau, PAS de chunk_heightmap_res : les deux coïncident
	# pour les tuiles du pack, mais le chemin recipe et les tuiles synthétiques des tests
	# stockent d'autres tailles — les supposer égales lisait hors des bornes.
	var res := _tile_side(floats)
	if res <= 0:
		return sample_height_at(dir)
	var h := _sample_image_bilinear_healpix(floats, res,
			local_uv.x, local_uv.y, ipix, _cached_neighbors, ns, frame)
	return (h * max_height + height_offset) * terrain_exaggeration


## Sample height at a tile boundary vertex: the tile vec2pix_nest gives the
## direction (symmetric — both adjacent chunks resolve the same tile), or
## [param chain_ipix]'s, always loaded, when that one is not (avoids the
## catastrophic 0.0 m fallback of a missing global heightmap).
## [param frame] — voir [method sample_height_for_direction]. Il vaut surtout ici : un
## sommet de bord qui bascule sur la tuile voisine repartait sans aucun précalcul.
func sample_height_boundary(dir: Vector3, chain_ipix: int,
		_precomp_face: int = -1, _precomp_xy: Vector2i = Vector2i(-1, -1),
		_cached_neighbors = null, nside: int = -1, frame: TileFrame = null,
		vtx_spacing_m: float = 0.0, cracks: int = CrackCarve.AUTO) -> float:
	if PropNet.prof_on:
		_prof_count_sampler("boundary")
	var ns := nside if nside > 0 else export_nside
	if frame != null and frame.native_ok and not PropNet.prof_on:
		var fast: float = frame.native.SampleBoundary(dir, chain_ipix, ns, vtx_spacing_m, cracks)
		if not is_nan(fast):
			return fast
	var vec_ipix := HEALPix.vec2pix_nest(ns, dir)
	if vec_ipix == chain_ipix:
		return sample_height_for_direction(dir, chain_ipix,
				_precomp_face, _precomp_xy, _cached_neighbors, ns, frame, vtx_spacing_m, cracks)
	# Prefer the canonical tile (vec_ipix) when loaded — it is symmetric:
	# both sides of the boundary resolve to the same tile via vec2pix_nest.
	# Through the frame: a missing tile misses the cache on every ask, hundreds per chunk rim.
	var canonical_loaded: bool = not frame.floats(vec_ipix, ns).is_empty() if frame != null \
			else load_chunk_heightmap(vec_ipix, ns) != null
	# A PRUNED canonical tile has no floats of its own but reads from its published ancestor
	# (_base_height_for_direction climbs): it is there for both sides. Counted as missing, each
	# side fell back to its own tile and the two chunks met with a step at every border where the
	# tile across was pruned (24.5 cm on tarsis_3 at 39.519 W 24.736 N, mesh and collision alike).
	if not canonical_loaded and frame != null:
		canonical_loaded = _pruned_tile_climbs(vec_ipix, ns, frame)
	if canonical_loaded:
		return sample_height_for_direction(dir, vec_ipix, -1, Vector2i(-1, -1), null, ns, frame,
				vtx_spacing_m, cracks)
	# Canonical tile not loaded — fall back to chain_ipix's tile (known-loaded).
	# UV is clamped to [0,1] by _direction_to_pixel_uv, so the edge pixels are
	# used rather than the catastrophic 0.0m from a missing global heightmap.
	return sample_height_for_direction(dir, chain_ipix,
			_precomp_face, _precomp_xy, _cached_neighbors, ns, frame, vtx_spacing_m, cracks)


## Is tile (ipix, ns) one a sparse pack pruned, with a published ancestor to climb to? The same
## climb as _base_height_for_direction, memoised in the same frame.climbs entry.
func _pruned_tile_climbs(ipix: int, ns: int, frame: TileFrame) -> bool:
	if not pack_is_sparse():
		return false
	var memo: Variant = frame.climbs.get(_tile_id(ipix, ns))
	if memo != null:
		return (memo[0] as Vector2i).y > 0
	var up := _finest_present_ancestor(ipix, ns)
	frame.climbs[_tile_id(ipix, ns)] = [up, up.y > 0 and _climb_is_guess(ns, ipix)]
	return up.y > 0


## Sample height for a cube-sphere chunk vertex (bounds kept for API
## compatibility, unused). No crack: the builder carves its vertices itself.
func sample_height_for_chunk(
		face: int, u: float, v: float,
		_u_min: float, _u_max: float,
		_v_min: float, _v_max: float) -> float:
	var dir := cube_to_sphere(face, u, v)
	return sample_height_for_direction(dir, -1, -1, Vector2i(-1, -1), null, -1, null, 0.0,
			CrackCarve.NONE)


## Compute the local UV [0,1]² of a direction within a HEALPix pixel.
## Uses the analytical inverse of _face_xy_to_vec to get continuous face
## coordinates, then subtracts the pixel's integer (ix, iy) to get the
## fractional position within the pixel.
## This replaces the old vec2pix_nest round-trip which quantised UVs to
## integer sub-pixel centres, causing terracing at high LOD and wrong
## values at pixel boundaries.
func _direction_to_pixel_uv(dir: Vector3, ipix: int, nside: int,
		_precomp_face: int = -1, _precomp_xy: Vector2i = Vector2i(-1, -1)) -> Vector2:
	var face: int
	var xy: Vector2i
	if _precomp_face >= 0:
		face = _precomp_face
		xy = _precomp_xy
	else:
		@warning_ignore("integer_division")
		face = ipix / (nside * nside)
		var local := ipix % (nside * nside)
		xy = HEALPix.nest2xy(local)

	var fc := HEALPix._vec_to_face_xy(dir, face, nside)
	var u := fc.x - float(xy.x)
	var v := fc.y - float(xy.y)
	return Vector2(clampf(u, 0.0, 1.0), clampf(v, 0.0, 1.0))


# ---------------------------------------------------------------------------
# Chunk helpers
# ---------------------------------------------------------------------------

## Check if an image is entirely black (all zeros) by sampling a grid
## of pixels.  This is used to detect empty chunk heightmaps so the
## caller can fall back to the global heightmap.
static func _is_image_empty(img: Image) -> bool:
	var w := img.get_width()
	var h := img.get_height()
	# Sample a 9×9 grid plus corners and centre
	var step_x := maxi(w / 8, 1)
	var step_y := maxi(h / 8, 1)
	for y in range(0, h, step_y):
		for x in range(0, w, step_x):
			if img.get_pixel(x, y).r > 0.0:
				return false
	return true


## Human-readable name for Image.Format enum values.
static func _format_name(fmt: int) -> String:
	match fmt:
		0: return "L8"
		1: return "LA8"
		2: return "R8"
		4: return "RGB8"
		5: return "RGBA8"
		8: return "RF"
		12: return "RH"
		_: return "fmt_%d" % fmt


# ---------------------------------------------------------------------------
# Bilinear image sampling
# ---------------------------------------------------------------------------

## Sample an image with bilinear interpolation.  u_norm and v_norm are in
## [0, 1] (normalised texture coordinates).  Returns the interpolated red
## channel value — used for heightmaps stored as 16-bit greyscale PNGs
## where the height lives in the R channel.
## Jumeau de [method _sample_image_bilinear] lisant un PackedFloat32Array. Mêmes bornes,
## mêmes poids, mêmes opérations dans le même ordre : la tuile étant en FORMAT_RF, indexer
## les floats rend exactement ce que get_pixel().r rendait, sans construire de Color.
static func _sample_floats_bilinear(floats: PackedFloat32Array, w: int, h: int,
		u_norm: float, v_norm: float) -> float:
	var fpx := u_norm * w - 0.5
	var fpy := v_norm * h - 0.5
	var x0 := clampi(int(floorf(fpx)), 0, w - 1)
	var y0 := clampi(int(floorf(fpy)), 0, h - 1)
	var x1 := mini(x0 + 1, w - 1)
	var y1 := mini(y0 + 1, h - 1)
	var fx := clampf(fpx - floorf(fpx), 0.0, 1.0)
	var fy := clampf(fpy - floorf(fpy), 0.0, 1.0)
	var v00 := floats[y0 * w + x0]
	var v10 := floats[y0 * w + x1]
	var v01 := floats[y1 * w + x0]
	var v11 := floats[y1 * w + x1]
	return (v00 * (1.0 - fx) * (1.0 - fy)
			+ v10 * fx * (1.0 - fy)
			+ v01 * (1.0 - fx) * fy
			+ v11 * fx * fy)


static func _sample_image_bilinear(img: Image, u_norm: float, v_norm: float) -> float:
	var w := img.get_width()
	var h := img.get_height()

	# Continuous pixel position (pixel centres are at +0.5)
	var fpx := u_norm * w - 0.5
	var fpy := v_norm * h - 0.5

	# Integer coordinates of the four surrounding pixels
	var x0 := clampi(int(floorf(fpx)), 0, w - 1)
	var y0 := clampi(int(floorf(fpy)), 0, h - 1)
	var x1 := mini(x0 + 1, w - 1)
	var y1 := mini(y0 + 1, h - 1)

	# Fractional blend weights
	var fx := clampf(fpx - floorf(fpx), 0.0, 1.0)
	var fy := clampf(fpy - floorf(fpy), 0.0, 1.0)

	# Read the four pixel values (red channel = height)
	var v00 := img.get_pixel(x0, y0).r
	var v10 := img.get_pixel(x1, y0).r
	var v01 := img.get_pixel(x0, y1).r
	var v11 := img.get_pixel(x1, y1).r

	# Bilinear blend
	return (v00 * (1.0 - fx) * (1.0 - fy)
			+ v10 * fx * (1.0 - fy)
			+ v01 * (1.0 - fx) * fy
			+ v11 * fx * fy)


## Cross-tile bilinear sampling for HEALPix tiles.
##
## When the 2×2 bilinear kernel extends past the tile edge, out-of-bounds
## texels are fetched from the neighbour tile (_get_pixel_healpix) — edge
## AND diagonal ones. That alone makes the surface continuous across the
## tile mosaic: the pack's tiles are samples of ONE relief at their texel
## centres, so the interpolation between the last texel of a tile and the
## first of its neighbour is the same from either side.
##
## There used to be a BLEND zone on top (4 texels wide, the sample faded
## towards the W/E then the S/N neighbour's own sample). It was asymmetric
## at tile CORNERS: two tiles sharing an edge faded towards DIFFERENT south
## neighbours, so their values along that edge disagreed — by 300 m within
## 800 m of a corner where tarsis_3's mesa cliff runs along the tile row
## (n1024 3358752/3358753 over 3358730/3358731). A chunk edge lying on that
## tile boundary picks tile A or B per vertex (vec2pix rounding), so its
## border row stepped away from its interior: the "landslide" wall along a
## chunk edge. Off the corners it still bent every slope within 4 texels of
## every tile edge by up to half a texel of relief. Gone — bilinear only.
func _sample_image_bilinear_healpix(
		floats: PackedFloat32Array, res: int, u_norm: float, v_norm: float,
		ipix: int, _cached_neighbors = null, nside: int = -1,
		frame: TileFrame = null) -> float:
	# Les tuiles sont carrées (tile_res × tile_res) et déjà validées à la lecture du pack.
	var w := res
	var h := res

	# Continuous pixel position (pixel centres are at +0.5)
	var fpx := u_norm * float(w) - 0.5
	var fpy := v_norm * float(h) - 0.5

	# Integer coordinates of the four surrounding pixels (MAY be out of bounds)
	var x0 := int(floorf(fpx))
	var y0 := int(floorf(fpy))
	var x1 := x0 + 1
	var y1 := y0 + 1

	# Fractional blend weights
	var fx := clampf(fpx - floorf(fpx), 0.0, 1.0)
	var fy := clampf(fpy - floorf(fpy), 0.0, 1.0)

	if x0 >= 0 and x1 < w and y0 >= 0 and y1 < h:
		var a00 := floats[y0 * w + x0]
		var a10 := floats[y0 * w + x1]
		var a01 := floats[y1 * w + x0]
		var a11 := floats[y1 * w + x1]
		return (a00 * (1.0 - fx) * (1.0 - fy)
				+ a10 * fx * (1.0 - fy)
				+ a01 * (1.0 - fx) * fy
				+ a11 * fx * fy)
	# Out-of-bounds kernel pixel — fetch from the neighbour tile(s)
	var ns := nside if nside > 0 else export_nside
	var v00 := _get_pixel_healpix(floats, x0, y0, w, h, ipix, _cached_neighbors, ns, frame)
	var v10 := _get_pixel_healpix(floats, x1, y0, w, h, ipix, _cached_neighbors, ns, frame)
	var v01 := _get_pixel_healpix(floats, x0, y1, w, h, ipix, _cached_neighbors, ns, frame)
	var v11 := _get_pixel_healpix(floats, x1, y1, w, h, ipix, _cached_neighbors, ns, frame)
	return (v00 * (1.0 - fx) * (1.0 - fy)
			+ v10 * fx * (1.0 - fy)
			+ v01 * (1.0 - fx) * fy
			+ v11 * fx * fy)


## Tuile voisine, prise dans le cadre du chunk quand il y en a un — le mélange de bord la
## redemandait au cache à CHAQUE échantillon, et elle est la même pour tout le chunk.
func _neighbor_floats(nb_ipix: int, ns: int, frame: TileFrame) -> PackedFloat32Array:
	if frame != null:
		return frame.floats(nb_ipix, ns)
	var floats := load_chunk_floats(nb_ipix, ns)
	if floats.is_empty() and TileResidency.on_its_way(self, nb_ipix, ns):
		climb_mark()  # as TileFrame.entry does
	return floats


## Read a single heightmap pixel, fetching from the neighbour HEALPix tile
## when (px, py) falls outside the current tile [0, w) × [0, h) — the
## DIAGONAL tile when it is out on both axes: a corner kernel texel used to
## be read from the W/E tile's far row, i.e. one tile off, which left the
## sampled surface discontinuous within a texel of every tile corner.
## Across a base-face border the neighbour (HEALPix.get_neighbors_nest, right since 2026-11-26) may have its axes
## turned: the texel is turned into them (HEALPix.neighbor_axis_bits). Twin: TileFrameNative.Texel, bit for bit.
func _get_pixel_healpix(floats: PackedFloat32Array, px: int, py: int,
		w: int, h: int, ipix: int, _cached_neighbors = null, nside: int = -1,
		frame: TileFrame = null) -> float:
	if px >= 0 and px < w and py >= 0 and py < h:
		return floats[py * w + px]

	var ns := nside if nside > 0 else export_nside
	# Out of bounds — try neighbor tile
	var neighbors: Dictionary
	if _cached_neighbors != null:
		neighbors = _cached_neighbors
	else:
		neighbors = HEALPix.get_neighbors_nest(ns, ipix)
	var nb_px := px
	var nb_py := py
	var ew := ""
	var sn := ""
	if px < 0:
		ew = "W"
		nb_px = w + px
	elif px >= w:
		ew = "E"
		nb_px = px - w
	if py < 0:
		sn = "S"
		nb_py = h + py
	elif py >= h:
		sn = "N"
		nb_py = py - h
	var nb_ipix: int = neighbors.get(sn + ew, -1)

	if nb_ipix >= 0:
		var nb := _neighbor_floats(nb_ipix, ns, frame)
		if nb.size() == w * h:
			nb_px = clampi(nb_px, 0, w - 1)
			nb_py = clampi(nb_py, 0, h - 1)
			# On another base face the neighbour's axes may be turned (two polar faces, a pole): its texel grid
			# is read in ITS axes (2026-11-26; before, the texel was taken as if both tiles shared theirs).
			@warning_ignore("integer_division")
			var nb_face := nb_ipix / (ns * ns)
			@warning_ignore("integer_division")
			var my_face := ipix / (ns * ns)
			if nb_face != my_face:
				var bits := HEALPix.neighbor_axis_bits(ns, ipix, 1 if px >= w else (-1 if px < 0 else 0),
						1 if py >= h else (-1 if py < 0 else 0))
				if bits != 0:
					var t := HEALPix.turn_texel(bits, nb_px, nb_py, w)
					nb_px = t.x
					nb_py = t.y
			return nb[nb_py * w + nb_px]

	return floats[clampi(py, 0, h - 1) * w + clampi(px, 0, w - 1)]


# ---------------------------------------------------------------------------
# Coordinate helpers
# ---------------------------------------------------------------------------

## Convert a unit direction vector to equirectangular UV in [0, 1].
## Matches the QGIS EPSG:4326 convention:
##   u  →  longitude  (0 = -180°, 1 = +180°)
##   v  →  latitude   (0 = +90° north pole, 1 = -90° south pole)
static func direction_to_uv(dir: Vector3) -> Vector2:
	var d := dir.normalized()
	var u := 0.5 + PortableMath.arc_tangent2(-d.z, d.x) / TAU
	var v := 0.5 - PortableMath.arc_sine(clampf(d.y, -1.0, 1.0)) / PI
	return Vector2(u, v)


## Convert cube-face local coordinates to a unit sphere direction.
## face: 0 = +X, 1 = -X, 2 = +Y, 3 = -Y, 4 = +Z, 5 = -Z
## u, v ∈ [-1, 1]
static func cube_to_sphere(face: int, u: float, v: float) -> Vector3:
	var point: Vector3
	match face:
		0: point = Vector3( 1.0,   v, -u)
		1: point = Vector3(-1.0,   v,  u)
		2: point = Vector3(   u, 1.0, -v)
		3: point = Vector3(   u,-1.0,  v)
		4: point = Vector3(   u,   v, 1.0)
		5: point = Vector3(  -u,   v,-1.0)
		_: point = Vector3.UP
	return point.normalized()


## Inverse of [method cube_to_sphere]: convert a unit direction back to
## cube-face coordinates.  Returns [code]{"face": int, "u": float, "v": float}[/code].
static func sphere_to_cube(dir: Vector3) -> Dictionary:
	var d := dir.normalized()
	var ax := absf(d.x)
	var ay := absf(d.y)
	var az := absf(d.z)
	var face: int = 0
	var u: float = 0.0
	var v: float = 0.0
	var s: float
	if ax >= ay and ax >= az:
		s = 1.0 / ax
		if d.x > 0.0:
			face = 0
			u = -d.z * s
			v = d.y * s
		else:
			face = 1
			u = d.z * s
			v = d.y * s
	elif ay >= ax and ay >= az:
		s = 1.0 / ay
		if d.y > 0.0:
			face = 2
			u = d.x * s
			v = -d.z * s
		else:
			face = 3
			u = d.x * s
			v = d.z * s
	else:
		s = 1.0 / az
		if d.z > 0.0:
			face = 4
			u = d.x * s
			v = d.y * s
		else:
			face = 5
			u = -d.x * s
			v = d.y * s
	return {"face": face, "u": u, "v": v}


# ---------------------------------------------------------------------------
# Texture sampling
# ---------------------------------------------------------------------------

## Sample the global heightmap and return the terrain height in meters.
## Prefer [method sample_height_for_chunk] when the chunk face & UV are known.
func sample_height_at(dir: Vector3) -> float:
	var img := _get_heightmap_image()
	if img == null:
		return 0.0
	var uv := direction_to_uv(dir)
	return _sample_image_bilinear(img, uv.x, uv.y) * max_height + height_offset


## Radial distance from the planet centre to the crack-aware surface along
## [param dir] (a planet-LOCAL unit direction).  This is the authoritative
## "ground" for server anti-tunnel clamps (player and props): the thin trimesh
## collision tunnels, so bodies below this are pushed back up to it. The crack
## is carved at FULL depth whatever the pitch (the sampler would gate it on
## vtx_spacing_m), under the chunks' zone rule (cracks_apply_at).
## [param nside] selects the pyramid level to sample: pass the chunk's own
## sample nside so a coarse chunk is validated against its own coarse tile
## rather than the finest level (which legitimately differs by kilometres on
## steep terrain and would false-trip the cache validator). nside <= 0 → finest.
## The biome relief (BiomeRelief, ≤ a couple of metres) is deliberately NOT
## added: under the 3 m anti-tunnel margin and the cache validator's tolerance.
## [param vtx_spacing_m] picks the mountains' LOD (0 = full detail).
func crack_aware_surface_dist(dir: Vector3, nside: int = -1, vtx_spacing_m: float = 0.0) -> float:
	var alt := sample_height_for_direction(dir, -1, -1, Vector2i(-1, -1), null, nside, null, vtx_spacing_m,
			CrackCarve.NONE)
	if corundum_default_biome:
		alt += CrackCarve.offset(self, dir, null, 0.0, CrackCarve.AUTO)
	return radius + alt


## The distance from the planet centre of the ground a body can STAND on
## along [param dir]: [method crack_aware_surface_dist] lowered to what a
## profiled line (railway, graded road) carved out of it — the floor of a
## cutting, the bed inside a tunnel — where the point lies within the line's
## band. Cracks and cuttings both remove ground; the raw relief knows neither.
##
## For the server's below-surface catch (PlayerServer): measured against the
## raw relief, a player driving into a 10 m cutting or a tunnel was "3 m under
## the ground" and thrown back onto the mountain every physics tick — the
## body hopping in the air before the tarsis_3 highway tunnel (2026-09-16).
## Costs the finest chunk's pieces and a nearest-segment walk: call it only
## once the cheap raw test has said "below".
## A terrain pad levels the ground under a building the same way, and for the
## same reason: the platform is real ground the body stands on, and a player
## walking onto a pad cut two metres into a slope is "under the relief" to
## every test that only knows the raw heightmap.
## [param memo]: a Dictionary to keep what this reads per chunk in, for many samples in a row on a ground
## that does not change meanwhile (a fence's posts: ~1.5 ms each without it).
var _carve_pieces_cache: Dictionary = {}
func carved_surface_dist(dir: Vector3, memo: Variant = null) -> float:
	var raw := crack_aware_surface_dist(dir)
	var lines := has_profiled_lines()
	var pads := has_pads()
	var beds := has_village_beds()
	if not lines and not pads and not beds:
		return raw
	var nside: int = 1 << max_quadtree_depth
	var ipix := HEALPix.vec2pix_nest(nside, dir)
	var lonlat := HEALPix.vec2lonlat(dir)
	var h := raw - radius
	# Same order as the chunk builders (GradeBed.apply): the line first, then the
	# village's ground, then the pad on top of what they left — a building beside
	# a road meets the road bed.
	if lines:
		h = _carved_line_height(h, nside, ipix, lonlat)
	var mpd := radius * PI / 180.0
	var chunk_beds: Array
	var chunk_roads: Array = []
	var near: Array = []
	if memo == null:
		chunk_beds = village_beds_for_chunk(nside, ipix) if beds else []
		chunk_roads = village_roads_for_chunk(nside, ipix) if beds else []
		near = PadBed.reaching(pads_for_chunk(nside, ipix), lonlat, mpd) if pads else []
	else:
		var known: Dictionary = (memo as Dictionary).get_or_add(ipix, {})
		if known.is_empty():
			known["beds"] = village_beds_for_chunk(nside, ipix) if beds else []
			known["roads"] = village_roads_for_chunk(nside, ipix) if beds else []
			known["cells"] = PadBed.cells_of(pads_for_chunk(nside, ipix) if pads else [], mpd)
		chunk_beds = known["beds"]
		chunk_roads = known["roads"]
		near = (known["cells"] as Dictionary).get(PadBed.cell_of(lonlat, mpd), [])
	if beds:
		h = VillageBed.apply(h, lonlat, chunk_beds, mpd)
	if pads:
		h = PadBed.apply(h, lonlat, near, mpd)
	if beds and not _village_roads.is_empty():
		h = VillageRoadBed.apply(h, lonlat, chunk_roads, chunk_beds, mpd, near)
	return radius + h


## The cutting / tunnel floor of a profiled line at [param lonlat], or
## [param h] unchanged when no line reaches it.
func _carved_line_height(h: float, nside: int, ipix: int, lonlat: Vector2) -> float:
	# The pieces of the finest chunk and its neighbours, kept per chunk: a
	# body in a tunnel asks every physics tick, and gathering them is the
	# bulk of the 0.5 ms this costs.
	var pieces: Array
	if _carve_pieces_cache.has(ipix):
		pieces = _carve_pieces_cache[ipix]
	else:
		pieces = GradeBed.gather_pieces(self, nside, ipix)
		if _carve_pieces_cache.size() >= 64:
			_carve_pieces_cache.clear()
		_carve_pieces_cache[ipix] = pieces
	if pieces.is_empty():
		return h
	var q := GradeGeom.nearest_on_pieces(pieces, lonlat, radius * PI / 180.0)
	if not q["hit"]:
		return h
	var prof := get_grade_profile(int(q["fid"]))
	if prof.is_empty():
		return h
	var along := float(q["along"])
	var lat_m := absf(float(q["lat_m"]))
	var seg := GradeProfile.segment_at(prof, along)
	if seg.is_empty():
		return h
	match int(seg["kind"]):
		GradeSettings.Kind.GROUND, GradeSettings.Kind.GORGE:
			h = GradeBed.carved_height(h, prof, along, lat_m)
		GradeSettings.Kind.TUNNEL:
			if lat_m <= GradeTunnel.bore_half_width(float(prof["hw_m"])):
				h = minf(h, GradeProfile.z_track_at(prof, along))
	return h


## Whether the corundum default biome is what the ground is made of along
## [param dir]: the flag is on and no populate zone naming a KNOWN biome covers
## the point. This is the single rule PlanetChunk applies per vertex, in the
## visual mesh and in the collision shape — see [method corundum_applies_to_zone]
## for the zone half, which the chunks call with the zone they already looked up.
func corundum_applies_at(dir: Vector3) -> bool:
	if not corundum_default_biome:
		return false
	return biome_at(dir) == null


## The zone half of [method corundum_applies_at]: given the FIRST populate zone
## containing a vertex (empty when none does), does corundum still apply there?
## Only a zone whose biome_type resolves to a BiomeDefinition displaces it.
func corundum_applies_to_zone(first_zone: Dictionary) -> bool:
	if not corundum_default_biome:
		return false
	if first_zone.is_empty():
		return true
	return get_biome_by_type(String(first_zone.get("biome_type", ""))) == null


## The sand-covered corundum biome: the crystal is under the dunes, the
## cracks do not show.
const CORUNDUM_SAND_DESERT_BIOME := "aride_desert-corundum_sand_desert"


## Does the crack network carve the ground under [param first_zone]? Where
## the ground IS corundum: the corundum default ([method corundum_applies_to_zone])
## — and any zone whose ground is a corundum rock (rock_type corundum_* or
## emery, or the corundum plateau biome itself), because an outcrop of blue
## corundum is one block of the same crystal and fractures like the rest of
## the planet. A zone of another rock, or the sand desert, stays uncarved.
## Needs the planet's network (corundum_default_biome, which owns the crack
## parameters). The single rule of the mesh, the collision, the server's
## surface catch and the bridges — see [method cracks_apply_at].
func cracks_apply_to_zone(first_zone: Dictionary) -> bool:
	if not corundum_default_biome:
		return false
	if corundum_applies_to_zone(first_zone):
		return true
	var biome_type := String(first_zone.get("biome_type", ""))
	if biome_type == CORUNDUM_SAND_DESERT_BIOME:
		return false
	if biome_type == ArideDesertCorundumPlateauTerrain.BIOME_TYPE:
		return true
	var rock_type := String(first_zone.get("rock_type", ""))
	return rock_type.begins_with("corundum") or rock_type == "emery"


## The direction half of [method cracks_apply_to_zone]: is the ground along
## [param dir] carved by the crack network?
func cracks_apply_at(dir: Vector3) -> bool:
	if not corundum_default_biome:
		return false
	return cracks_apply_to_zone(first_zone_at(dir))


## The POI spheres the crack network keeps whole: the baked ones and the
## networked ones, published together, safe to read from a worker (CrackPoiSet).
var _crack_set := CrackPoiSet.new()


## Give the crack network the BAKED POIs to keep whole (the planet's
## <planet>_poi.json, PlanetTerrain.poi_crack_exclusions) — MAIN THREAD, before
## the first chunk task and before the bridge spans (which walk the chasms).
## [param pois]: [{dir: Vector3 (planet-local unit), radius: float (m)}].
func set_crack_exclusions(pois: Array) -> void:
	_crack_set.set_baked(pois)


## Give the crack network the NETWORKED POIs (the POI villages) — MAIN THREAD,
## whenever they change, while chunks are being built: a worker holds either the
## old list or the new. The chunks a change reaches are rebuilt by PlanetTerrain
## (set_poi_zone).
func set_dynamic_crack_exclusions(pois: Array) -> void:
	_crack_set.set_networked(pois)
	_runtime_ground_moved()


## Every POI sphere, from any thread (never edited after publication).
func crack_pois() -> Array:
	return _crack_set.all()


## The POI spheres a chunk at [param nside] spares from the cracks: every one, or the baked ones alone on a
## chunk that takes no ground laid at run time (runtime_ground_applies). From any thread.
func crack_pois_for_nside(nside: int) -> Array:
	return _crack_set.all() if runtime_ground_applies(nside) else _crack_set.baked()


## The exclusions a chunk around [param center_dir] can meet: those whose
## sphere plus the margin reaches within [param reach_m] of its centre. The
## per-vertex test then loops over a handful instead of the planet's list.
func crack_pois_near(center_dir: Vector3, reach_m: float, pois: Array = crack_pois()) -> Array:
	if pois.is_empty():
		return []
	var out: Array = []
	for p in pois:
		var d_m: float = (center_dir - (p["dir"] as Vector3)).length() * radius
		if d_m < reach_m + float(p["radius"]) + crack_poi_margin_m:
			out.append(p)
	return out


## Depth factor of the crack network at [param dir] in [0, 1]: 0 inside a
## POI's sphere, 1 past the sphere plus crack_poi_margin_m, smooth between.
## [param pois] defaults to the planet's list; a chunk passes its
## [method crack_pois_near] subset. Pure — the mesh, the collision, the
## server's surface catch and the bridges multiply the same carve by it.
func crack_clearance(dir: Vector3, pois: Array = crack_pois()) -> float:
	var w := 1.0
	for p in pois:
		var d_m: float = (dir - (p["dir"] as Vector3)).length() * radius
		var r := float(p["radius"])
		if d_m <= r:
			return 0.0
		w = minf(w, smoothstep(r, r + crack_poi_margin_m, d_m))
	return w


## Depth factor of the crack network at [param dir] in [0, 1] — everything
## that keeps the ground whole, multiplied: the POI spheres
## ([method crack_clearance]) and the mountains (1 − [method mountain_mask]:
## a massif is not cut by the plateau's canyons, the network fades out over
## its feather). [param pois] / [param frame] as in the two halves; the four
## carve paths and the normal probes all multiply the same carve by it.
func crack_factor(dir: Vector3, pois: Array = crack_pois(), frame: TileFrame = null) -> float:
	var w := crack_clearance(dir, pois)
	if w <= 0.0 or (_has_mountains != 1 and _cy_tiles == null):
		return w
	if _has_mountains == 1:
		w = w * (1.0 - mountain_mask(dir, frame))
	# The pack's canyon lines keep the network off their walls, as the POI spheres do (TileFrameNative.Factor's
	# order).
	if _cy_tiles != null:
		w = w * (1.0 - pack_canyon_crack_mask(dir))
	return w


var _crack_noise: CrackNoise = null
## The planet's CrackNoise (the organic cracks), built once from the exports.
func crack_noise() -> CrackNoise:
	if _crack_noise == null:
		_crack_noise = CrackNoise.for_planet(self)
	return _crack_noise


## The crack network painted by the ground shader on the chunks too coarse to carve it (terrain_biome.gdshaderinc,
## crack_paint): this body's network given to [param material], so that the far ground shows the cracks before the
## carved chunks arrive, and past them. A body with no corundum network leaves the material alone (crack_paint 0).
## Main thread, client only.
func apply_crack_paint(material: Material) -> void:
	var sm := material as ShaderMaterial
	if sm == null or not corundum_default_biome or crack_width_m <= 0.0 or crack_spacing_m <= 0.0:
		return
	var nz := crack_noise()
	sm.set_shader_parameter("crack_paint", 1.0)
	sm.set_shader_parameter("crack_body_radius", radius)
	sm.set_shader_parameter("crack_spacing_m", crack_spacing_m)
	sm.set_shader_parameter("crack_width_m", crack_width_m)
	sm.set_shader_parameter("crack_depth_m", crack_depth_m)
	sm.set_shader_parameter("crack_seed", nz.seed_value)
	sm.set_shader_parameter("crack_meander_amp_m", nz.meander_amp_m)
	sm.set_shader_parameter("crack_meander_wavelength_m", nz.meander_wavelength_m)
	sm.set_shader_parameter("crack_rim_amp_m", nz.rim_amp_m)
	sm.set_shader_parameter("crack_rim_wavelength_m", nz.rim_wavelength_m)
	sm.set_shader_parameter("crack_finest_m", nz.finest_m)


## Re-keys the chunk cache: the BAKED exclusions are baked geometry (the
## networked ones are in no key, see chunk_cache_ineligible).
func crack_exclusion_fingerprint() -> String:
	var baked: Array = _crack_set.baked()
	if baked.is_empty():
		return ""
	var parts := PackedStringArray()
	for p in baked:
		var d: Vector3 = p["dir"]
		parts.append("%.5f,%.5f,%.5f,%.0f" % [d.x, d.y, d.z, float(p["radius"])])
	return ("%s|%.0f" % [",".join(parts), crack_poi_margin_m]).sha1_text().substr(0, 10)


## HEALPix nside for server COLLISION chunks pinned under active bodies: the
## export nside, or the client's FINEST LOD nside when the mesh carries what
## only the finest grid draws — with [method collision_col_res_for] the
## collision is then the finest mesh's own grid, bit-identical to it. That is
## the corundum cracks (no standing above or below a rendered crack), a road's
## 8 cm slab (RoadRibbon), a profiled line's cuttings and bed (GradeBed), a
## terrain pad's platform, the biome relief, the mountains and the shore profile. Only in file
## (chunk-heightmap) mode, whose shape task re-resolves the export tiles per vertex.
func collision_detail_nside() -> int:
	if chunk_heightmaps_dir == "" \
			or not (corundum_default_biome or has_profiled_lines()
					or has_relief_biomes() or has_roads() or has_mountains()
					or has_pads() or _shore_on):
		return export_nside
	return 1 << max_quadtree_depth


## Collision grid resolution for a chunk at [param nside].  Fine (crack) chunks
## at max_quadtree_nside use chunk_resolution to match the visual mesh's finest
## LOD grid exactly; coarse export-level chunks keep the denser recipe
## resolution so their larger tiles are still adequately sampled.
func collision_col_res_for(nside: int) -> int:
	if nside >= (1 << max_quadtree_depth):
		return chunk_resolution
	return maxi(_recipe_resolution, chunk_resolution)


## Sample the biome map and return the biome colour.
## Priority: 1) biomemap texture pixel  2) BiomeQuery → BiomeDefinition.color
## 3) fallback base colour (gray-brown, suits most rocky planets).
func sample_biome_at(dir: Vector3) -> Color:
	# ── Path 1: biomemap texture (equirectangular raster from QGIS) ──
	var img := get_biomemap_image()
	if img != null:
		var uv := direction_to_uv(dir)
		var px := clampi(int(uv.x * img.get_width()), 0, img.get_width() - 1)
		var py := clampi(int(uv.y * img.get_height()), 0, img.get_height() - 1)
		return img.get_pixel(px, py)

	# ── Path 2: populate zones → BiomeDefinition.color ──
	var bd := biome_at(dir)
	if bd != null:
		return bd.color

	# ── Path 3: fallback ──
	return Color(0.45, 0.35, 0.25, 1.0)


## The catalogue rock of the ground in direction [param dir] (rocks.json slug), or "" when no rock
## applies: the corundum default where it covers the zone, else the zone's own rock_type. The same
## rule as [method ground_albedo_at]; caves read it to grow the crystals of the rock they are dug in
## (CaveMineral). Main thread only, like [method first_zone_at].
func rock_at(dir: Vector3) -> String:
	return _rock_of_zone(first_zone_at(dir))


func _rock_of_zone(zone: Dictionary) -> String:
	if corundum_default_biome and corundum_applies_to_zone(zone):
		return corundum_default_rock
	if not zone.is_empty():
		return String(zone.get("rock_type", ""))
	return ""


## The colour the terrain SHOWS in direction `dir` -- the same decision PlanetChunk bakes into its
## vertex colours, so a fringe painted with it matches the ground it stands on.
##
## sample_biome_at is NOT that colour: it is only the LAST resort of the chain at
## planet_chunk.gd:1004-1047, reached when there is no corundum default, no catalogue rock, no
## biome and no zone colour. On a corundum world it never fires at all -- which is why a fringe fed
## from it comes out the wrong hue entirely rather than merely approximate.
##
## The duplication of that chain is deliberate and bounded. The chunk's copy is threaded through a
## vertex loop that also bakes impurity slots and crack distances, so lifting it out would touch the
## build loop and therefore the versioned disk cache. If that chain moves, this must move with it.
##
## On a body dressed by Nova (a client), where the zone's variant has a texture, it is the colour that ground
## SHOWS instead (nova_ground_at): Nova's textures, not the rock's tint alone, are what one sees there.
func ground_albedo_at(dir: Vector3) -> Color:
	var nova_look := nova_ground_at(dir)
	if not nova_look.is_empty():
		return nova_look.colour
	return ground_rock_albedo_at(dir)


## The colour the terrain bakes into its vertices in direction [param dir] (the rock's tint, the zone's biome…):
## [method ground_albedo_at] without Nova. What Nova's textures are tinted with.
func ground_rock_albedo_at(dir: Vector3) -> Color:
	var zone: Dictionary = first_zone_at(dir)
	# The ROCK first, not the biome. Where a catalogue rock applies, PlanetChunk bakes ITS shade
	# over the base colour (RockImpurity.tint, planet_chunk.gd:1299) -- on a corundum world that is
	# corundum_milky, a pale #E7E0D1, which is the near-white ground one actually sees. The plateau
	# biome's own colour is a different, darker beige that never reaches the screen there, so
	# reading the biome would paint a band in a colour the ground never shows.
	var rock := _rock_of_zone(zone)
	if not rock.is_empty() and RockCatalogue.has(rock):
		return RockCatalogue.tint(dir, radius, rock)
	if not zone.is_empty():
		var bd: BiomeDefinition = get_biome_by_type(String(zone.get("biome_type", "")))
		if bd != null:
			return bd.color
		var hex: String = String(zone.get("color_hex", ""))
		if not hex.is_empty():
			return Color(hex)
	if corundum_default_biome:
		var cor: BiomeDefinition = get_biome_by_type(ArideDesertCorundumPlateauTerrain.BIOME_TYPE)
		if cor != null:
			return cor.color
	return sample_biome_at(dir)


## The detail layer and tiling scale the terrain uses in direction `dir`, as (layer, scale) -- the
## same pair PlanetChunk writes into UV2 (planet_chunk.gd:1051-1053) and terrain_biome.gdshader
## reads to texture the ground. It lets a surface that is NOT terrain borrow the ground's own grain
## rather than approximate it with a flat colour, which is the difference between a fringe that
## reads as ground and one that reads as paint.
##
## scale == 0.0 means "this biome has no detail texture", and the caller must fall back to the flat
## colour -- exactly as the shader does with its `if (detail_scale > 0.0)`.
func ground_detail_at(dir: Vector3) -> Vector2:
	var bd: BiomeDefinition = null
	if corundum_default_biome and corundum_applies_at(dir):
		bd = get_biome_by_type(ArideDesertCorundumPlateauTerrain.BIOME_TYPE)
	if bd == null:
		bd = biome_at(dir)
	var layer: int = get_detail_layer(bd)
	return Vector2(float(layer), get_detail_scale_for_layer(layer))


## The material the terrain is ACTUALLY drawn with in direction `dir`.
##
## Not always terrain_material: a BiomeDefinition may carry a terrain_material_override, and the
## outcrop biomes do -- they run on planet_surface.gdshader with a real albedo texture, where
## terrain_biome.gdshader tints a vertex colour with a greyscale detail layer. The two are so
## different that borrowing the wrong one's texture produces a band that matches nothing: measured
## on Tarsis 3, where the ground is outcrop-plateau and the fringe was reading terrain_biome.
##
## Callers that want to look like the ground must ask THIS, then read whatever that material
## exposes -- there is no single parameter name common to both shaders.
##
## On a body dressed by Nova it is Nova's material everywhere: its chunks never wear a biome's override
## (PlanetChunk leaves them out under Nova), and a variant's textures are read with [method nova_ground_at].
func ground_material_at(dir: Vector3) -> Material:
	if nova != null and nova.material != null:
		return nova.material
	var bd: BiomeDefinition = biome_at(dir)
	if bd != null and bd.terrain_material_override != null:
		return bd.terrain_material_override
	return terrain_material


## The Nova variant id of the ground in direction [param dir]: that of its first zone, as the chunks bake it
## into their vertices (1, the ground outside zones, where none holds it); 0 on a body without Nova.
## Main thread only, like [method first_zone_at].
func nova_variant_at(dir: Vector3) -> int:
	return nova.variant_id_for_zone(first_zone_at(dir)) if nova != null else 0


## What Nova draws the ground with in direction [param dir], {} where it does not texture it (a body without
## Nova — the server's included —, or a variant naming no texture: the terrain's own look stands there). Else
## {look (NovaBody.ground_look), id, layer (the material covering most of the ground there), tint (the
## colour the shader starts from: NovaBody.biome_tint of the vertex colour), macro, colour (what it shows)}.
## [param height_m]: the ground's height over the reference sphere when the caller has it (NAN samples it).
## [param pos]: the ground point in the body's frame (metres) when the caller has it: the patches of the
## second and third materials, and the large-scale light and dark, are then read there; without it the colour
## is their average, and layer the material covering most of the variant.
func nova_ground_at(dir: Vector3, height_m: float = NAN, pos: Variant = null) -> Dictionary:
	if nova == null:
		return {}
	var id := nova_variant_at(dir)
	var look := nova.ground_look(id)
	if look.is_empty():
		return {}
	var vertex := ground_vertex_tint_at(dir, height_m)
	if vertex == Color(0, 0, 0, 0):  # nothing sampled (GroundLook.NO_SAMPLE)
		vertex = Color(0.45, 0.35, 0.25)  # sample_biome_at's own fallback
	var tint := nova.biome_tint(vertex)
	var weights := NovaBody.layer_weights(look, pos)
	var macro := NovaBody.macro_factor(look, pos)
	return {"look": look, "id": id, "layer": NovaBody.main_layer(weights), "tint": tint, "macro": macro,
			"colour": NovaBody.shown_colour(look, tint, weights, macro)}


## The colour the terrain bakes into its vertex at [param dir]: the planet's default rock or the zone's,
## shaded by RockImpurity at the surface (PlanetChunk.road_ground_tint, the terrain's own rule), the
## biome's colour else; Color(0, 0, 0, 0) where the biome map has nothing.
## [param height_m]: the ground's height there over the reference sphere when known; NAN samples it.
func ground_vertex_tint_at(dir: Vector3, height_m: float = NAN) -> Color:
	var zone: Dictionary = first_zone_at(dir)
	if zone.is_empty() and not corundum_default_biome:
		return ground_rock_albedo_at(dir)  # no zone here: the biome map (alpha 0 where it is empty)
	var cor_bd: BiomeDefinition = get_biome_by_type(ArideDesertCorundumPlateauTerrain.BIOME_TYPE) \
			if corundum_default_biome else null
	return PlanetChunk.road_ground_tint(self, dir, zone, cor_bd, height_m)


## The tone of the bare rock under the ground at [param dir], as a canyon's walls make their light and their dark of it
## (canyon_rock.gdshaderinc): the ground's [param vertex] colour where that rock is the ground itself, else what the ground
## shows, which is its light.
func bare_rock_tone_at(dir: Vector3, vertex: Color) -> Color:
	var shown := nova_ground_at(dir)
	return vertex if shown.is_empty() else (shown.colour as Color) / 0.72


## What has fallen from a canal's walls wears the colour they have this far up, from their foot's (0) to their rim's (1).
const FALLEN_FROM := 0.25


## The colour of a corundum plateau's rock at [param dir] for what lies in its canals (FALLEN_FROM; the walls' as the chunks'
## vertices say).
func canal_rock_tint_at(dir: Vector3) -> Color:
	var zone := first_zone_at(dir)
	var plateau := get_biome_by_type(ArideDesertCorundumPlateauTerrain.BIOME_TYPE)
	var height := sample_height_for_direction(dir, -1, -1, Vector2i(-1, -1), null, -1, null, 0.0, CrackCarve.NONE)
	return PlanetChunk.road_ground_tint(self, dir, zone, plateau, height, crack_depth_m, 0.0).lerp(
			PlanetChunk.road_ground_tint(self, dir, zone, plateau, height, 0.0, 0.0), FALLEN_FROM)


## Is [param dir] in a canal of the corundum plateau?
func in_canal(dir: Vector3) -> bool:
	return corundum_default_biome and crack_width_m > 0.0 and crack_spacing_m > 0.0 \
			and ArideDesertCorundumPlateauTerrain.crack_edge_distance_m(dir, radius, crack_spacing_m, crack_width_m, 0.0,
					crack_noise()) < 0.5 * crack_width_m and crack_factor(dir) > 0.5


## The BiomeDefinition covering a body-fixed direction, or null when we cannot tell.
##
## Deliberately the EXACT path only — the populate zones, which name their biome_type. The biome map
## raster is not usable here: it stores a COLOUR, and there is no reverse lookup, so answering from it
## would mean matching the nearest of 126 biome colours. A footstep built on that guess would sound
## confident and be wrong; null lets the caller fall back honestly.
func biome_at(dir: Vector3) -> BiomeDefinition:
	var zone := first_zone_at(dir)
	if zone.is_empty():
		return null
	return biome_of_zone(zone)


## The FIRST populate zone containing [param dir] — the one the chunk builders
## colour and detail a vertex from — or an empty Dictionary when none does.
## Main thread only (loads the export pixel's zones).
func first_zone_at(dir: Vector3) -> Dictionary:
	if export_nside <= 0:
		return {}
	var eipix := HEALPix.vec2pix_nest(export_nside, dir)
	var pz := get_chunk_populate_zones(eipix)
	if pz.is_empty():
		return {}
	var matched := PlanetChunk._query_zones_at_direction(dir, pz)
	if matched.is_empty():
		return {}
	return matched[0]


# ---------------------------------------------------------------------------
# LOD helpers
# ---------------------------------------------------------------------------

## Return the LOD tier (0–4) for a given distance from the planet surface.
func get_lod_level(surface_distance: float) -> int:
	if surface_distance < lod0_distance:
		return 0
	if surface_distance < lod1_distance:
		return 1
	if surface_distance < lod2_distance:
		return 2
	# Capped at 3: LOD 4 was a far-LOD placeholder SPHERE, now REMOVED by design — distant bodies render
	# their coarse LOD-3 chunks at every distance (on the celestial layer, lit by the star in the terrain
	# shader), so a planet keeps its real terrain instead of popping to a smooth sphere. Past lod2_distance
	# it is tier 3, whatever the distance.
	return 3


## Return the per-edge vertex count for a given LOD tier.
## Longest quad side of a far chunk, metres. A flat quad sags under the round planet by side^2 / 8R in
## its middle: 50 km keeps that under 50 m on Sandbox.
const FAR_QUAD_MAX_M := 50000.0
## And the most quads a far chunk side gets (a gas giant's n1 chunk would otherwise ask for 1 400).
const FAR_RES_MAX := 128
## The fewest quads per side of a chunk past LOD 0, set by a client's PlanetTerrain (0: the tiers as they
## are, as the server's collision wants them). A chunk's size already follows its distance, so one grid for
## every tier keeps a quad the same width on screen. At 8 quads, 50-200 km away, the horizon got one height
## every 3 km, and grids that differ between neighbours cannot be stitched.
var far_tier_res: int = 0
## The least distance (m) a normal's height probes stand off the vertex, set by a client's PlanetTerrain (0: a
## quarter cell of the chunk's grid, however fine). The heights are bilinear on a 198 m grid: probes metres
## apart read one facet or the next, which lit every ridge as a saw of 200 m teeth (2026-11-05). At 40 m the
## teeth go and the ridges stay; from 70 m the ground blurs and the cracks get halos.
var normal_probe_m: float = 0.0
## Build each visual chunk with its LOD morph offsets (PlanetChunk.lod_morph_offsets_for), set by a client's
## PlanetTerrain: a finer chunk then appears on its parent's shape and eases into its own.
var lod_morph: bool = false

## The level sea's material when the body names none (sea_material): the baseline of the ocean R&D.
const SEA_MATERIAL := "res://assets/_universe/environment/terrain/sea_surface.tres"
## Nova's body/sea_level_m for this session, set by PlanetTerrain._nova_setup when the body's Nova file sets it;
## NAN = none, the sea is water_level. Not saved with the planet.
var sea_level_override: float = NAN
## Nova's body/sea_material and body/sea_material_far for this session ("" = none). Not saved with the planet.
var sea_material_path_override := ""
var sea_material_far_path_override := ""
var _sea_materials: Dictionary = {}  # path or "" → resolved Material, see sea_surface_material
var _sea_materials_mutex := Mutex.new()


## Altitude of the body's sea over its radius (m): water_level, or Nova's body/sea_level_m for the session.
func sea_level() -> float:
	return water_level if is_nan(sea_level_override) else sea_level_override


## The material the level sea is drawn with, near or from afar ([param far]): Nova's for the session, else the
## planet's own, else [constant SEA_MATERIAL] (from afar too: never the near one, which may be a near-only
## technique). A .gdshader path is wrapped in a ShaderMaterial. Any thread (resolved once per path, under a lock).
func sea_surface_material(far := false) -> Material:
	var path := sea_material_far_path_override if far else sea_material_path_override
	var own: Material = sea_material_far if far else sea_material
	if path == "" and own != null:
		return own
	if path == "":
		path = SEA_MATERIAL
	_sea_materials_mutex.lock()
	var mat: Material = _sea_materials.get(path)
	if mat == null:
		mat = material_from_path(path)
		if mat == null and path != SEA_MATERIAL:
			push_warning("[PlanetData] %s: sea material '%s' cannot be loaded, the baseline is drawn" % [planet_name, path])
			mat = material_from_path(SEA_MATERIAL)
		_sea_materials[path] = mat
	_sea_materials_mutex.unlock()
	return mat


## The Material at [param path]: a material resource, or a shader wrapped in a new ShaderMaterial. Null if neither.
static func material_from_path(path: String) -> Material:
	if path == "" or not ResourceLoader.exists(path):
		return null
	var res := load(path)
	if res is Shader:
		var sm := ShaderMaterial.new()
		sm.shader = res
		return sm
	return res as Material


## Quads per side of a chunk at [param lod], whose HEALPix level is [param nside] (0 = unknown).
##
## The far tiers are NOT the coarsest: their chunks are the biggest, so they are cut by SIZE. At a fixed
## 4 quads an n8 chunk's 200 km quads sagged 0.8 km and an n2 chunk's 3 km — Sandbox's corundum veil is
## a 3.5 km slab on the ground, so from orbit its air came out bright on every vertex and edge and dark
## in every quad (2026-10-06); a fixed 16 still left the 100-200 km quads of the n2-n4 chunks seen from
## 6 000 km. Visual chunks only: the server builds collision for LOD 0 and 1.
func get_resolution_for_lod(lod: int, nside: int = 0) -> int:
	if far_tier_res > 0 and lod > 0:
		return maxi(far_tier_res, _tier_resolution(lod, nside))
	return _tier_resolution(lod, nside)


func _tier_resolution(lod: int, nside: int) -> int:
	match lod:
		0: return chunk_resolution        # e.g. 32
		1: return maxi(chunk_resolution / 2, 8)  # 16
		2: return maxi(chunk_resolution / 4, 4)  # 8
	var res := maxi(chunk_resolution / 2, 8)
	if nside > 0:
		var side := HEALPix.pixel_side_length(nside, radius)
		while res < FAR_RES_MAX and side / float(res) > FAR_QUAD_MAX_M:
			res *= 2
	return res


# ---------------------------------------------------------------------------
# Biome lookup
# ---------------------------------------------------------------------------
var _biome_by_index: Dictionary = {}  # int → BiomeDefinition
var _biome_by_type: Dictionary = {}   # String → BiomeDefinition
var _biome_cache_built: bool = false
## Builds the cache once whichever thread asks first: two workers arriving together on a cold cache (the star
## map's offline copy of a planet, 2026-11-01) both cleared and filled the same dictionaries — heap corruption.
## Built, the dictionaries are never written again and are read without it.
var _biome_cache_mutex := Mutex.new()

## Shared cache: all BiomeDefinitions auto-loaded from disk.
## Populated once, shared across all PlanetData instances.
static var _all_biomes_loaded: bool = false
static var _all_biomes: Array[BiomeDefinition] = []
## The same for the shared list: the flag is raised before the list is filled, so a second caller must wait.
static var _all_biomes_mutex := Mutex.new()

const BIOMES_DIR := "res://scenes/planet/biomes/"

## Hardcoded fallback list of every biome .tres filename.
## DirAccess cannot enumerate res:// in exported (packed) builds,
## so we keep this list as a reliable fallback.
const _BIOME_FILES: PackedStringArray = [
	"maritime_river-acid_lake.tres", "meadow_steppe-agriculture_land.tres",
	"wetland-ammonia_swamp.tres", "volcanic_geothermal-ash_desert.tres", "maritime_river-beach.tres",
	"wetland-bog.tres", "brine_basin.tres",
	"rocky_landform-canyon.tres", "meadow_steppe-chlorinated_field.tres", "rocky_landform-cliff.tres",
	"spatial-crater.tres",
	"icy-cryovolcanic.tres", "crystalline-crystalline_fields.tres", "aride_desert-rocky_desert.tres",
	"aride_desert-salt_desert.tres", "aride_desert-sandy_desert.tres", "aride_desert-dry_river_bed.tres",
	"aride_desert-dusty_plain.tres",
	"forest-boreal_forest.tres", "forest-dead_forest.tres", "forest-temperate_forest.tres",
	"forest-tropical_forest.tres", "icy-frozen_ocean.tres",
	"rocky_landform-cave.tres", "volcanic_geothermal-geothermal.tres", "icy-glacier.tres",
	"meadow_steppe-meadow.tres", "spatial-lunar_ground.tres", "icy-ice_crevasse.tres",
	"volcanic_geothermal-ice_geyser.tres", "icy-ice_plain.tres", "icy-ice_pick.tres",
	"aride_desert-iron_desert.tres", "maritime_river-lake.tres",
	"urban-landing_pad.tres", "volcanic_geothermal-lava_field.tres",
	"volcanic_geothermal-lava_lake.tres",
	"volcanic_geothermal-magmatic_crust.tres", "wetland-mangrove.tres", "spatial-lunar_pool.tres",
	"aride_desert-metal_plain.tres", "icy-hydrocarbon_dune.tres", "icy-methane_lake.tres",
	"volcanic_geothermal-mineral_thermal_source.tres", "urban-mining_excavation.tres",
	"rocky_landform-alpine_mountain.tres", "rocky_landform-raw_mountain.tres", "icy-nitrogen_ice.tres",
	"maritime_river-ocean.tres", "volcanic_geothermal-obsidian_field.tres", "icy-permafrost.tres",
	"rocky_landform-pressure_canyon.tres", "crystalline-quartz_desert.tres",
	"radioactive_waste.tres", "maritime_river-river.tres", "maritime_river-delta.tres",
	"urban-ruins.tres", "crystalline-salt_crystal_field.tres", "meadow_steppe-savanna.tres",
	"icy-snow.tres", "meadow_steppe-steppe.tres",
	"icy-sublimation_pit.tres", "meadow_steppe-sulfur_plain.tres", "volcanic_geothermal-sulfur_volcano.tres",
	"liquid_hydrocarbon_areas.tres", "wetland-swamp.tres", "tar_basin.tres",
	"forest-terraformed_forest.tres", "meadow_steppe-terraformed_grass.tres", "icy-tundra.tres",
	"urban-urban.tres",
	"volcanic_geothermal-volcanic_basalt.tres", "meadow_steppe-wasteland_irradiated.tres",
	"rocky_landform-mining_cave.tres",
	"volcanic_geothermal-columnar_basalt_vertical.tres",
	"aride_desert-anhydrite_desert.tres",
	"aride_desert-valley_of_fire.tres",
	"aride_desert-corundum_plateau.tres",
	"aride_desert-corundum_sand_desert.tres",
	"rocky_landform-arachnoide.tres",
	"rocky_landform-perforated_limestone.tres",
	"volcanic_geothermal-pele_haire.tres",
	"icy-frozen_methane.tres",
	"regolith-dust.tres", "regolith-sand.tres", "regolith-gravel.tres",
	"regolith-cobble.tres", "regolith-crystal.tres",
	"outcrop-plateau.tres", "outcrop-volcanic.tres",
]


## Scan the biomes directory and load every .tres file as a BiomeDefinition.
## Called once; the result is cached in the static _all_biomes array — for the
## whole editor process: a .tres added while the editor runs is only seen after
## a restart (symptom: get_biome_by_type() returns null for the new biome).
## Uses DirAccess first (works in editor), then falls back to the hardcoded
## _BIOME_FILES list (required for exported / packed builds).
static func _auto_load_all_biomes() -> void:
	PerfTasks.lock_serving(_all_biomes_mutex)
	_auto_load_all_biomes_locked()
	_all_biomes_mutex.unlock()


static func _auto_load_all_biomes_locked() -> void:
	if _all_biomes_loaded:
		return
	_all_biomes_loaded = true
	_all_biomes.clear()

	# --- Attempt 1: DirAccess scan (editor only) ---
	var dir := DirAccess.open(BIOMES_DIR)
	if dir != null:
		dir.list_dir_begin()
		var fname := dir.get_next()
		while fname != "":
			if not dir.current_is_dir() and fname.ends_with(".tres"):
				var res = PerfTasks.load_waitable(BIOMES_DIR + fname)
				if res is BiomeDefinition:
					_all_biomes.append(res)
				else:
					push_warning("PlanetData: '%s' loaded but is not BiomeDefinition (type=%s)" % [fname, type_string(typeof(res))])
			fname = dir.get_next()
		dir.list_dir_end()

	# --- Attempt 2: fallback to hardcoded list ---
	if _all_biomes.size() == 0:
		for fname in _BIOME_FILES:
			var path := BIOMES_DIR + fname
			if ResourceLoader.exists(path):
				var res = PerfTasks.load_waitable(path)
				if res is BiomeDefinition:
					_all_biomes.append(res)
				else:
					push_warning("PlanetData: '%s' loaded but is not BiomeDefinition (type=%s)" % [fname, type_string(typeof(res))])

	print("PlanetData: auto-loaded %d BiomeDefinitions from %s" % [
		_all_biomes.size(), BIOMES_DIR])


## BiomeDefinition properties that never reach a chunk's mesh or collision: text, gameplay, audio and what the
## assembly places on top (vegetation). Every OTHER exported property is in [method biome_signature] -- a field
## added later is in the chunk cache key unless it is listed here.
const BIOME_UNBAKED := ["display_name", "description", "category", "surface_family", "supports_vegetation",
	"default_vegetation_density", "default_tree_type", "ambient_sound", "wind_strength", "movement_speed_factor",
	"damage_per_second", "vehicle_traversable"]


## A fingerprint of every biome a chunk can be built with (the shared ones of BIOMES_DIR and this planet's
## biome_definitions): each one's exported properties but BIOME_UNBAKED, a resource by its path. Their colours,
## override materials, relief and the rest are baked into the cached meshes, and nothing re-keyed the cache when
## a biome was added or tuned (PlanetTerrain's cache key, "_bm"). "" without any biome.
func biome_signature() -> String:
	_auto_load_all_biomes()
	PerfTasks.lock_serving(_all_biomes_mutex)
	# The shared biomes' part once a session: walking ~80 property lists cost 27-42 ms of each body's
	# creation (pl:cache_key, 2026-12-04). They are loaded once a session too (_auto_load_all_biomes).
	if _shared_biome_parts.is_empty():
		for bd: BiomeDefinition in _all_biomes:
			if bd != null:
				_shared_biome_parts.append(_biome_part(bd))
	var parts := _shared_biome_parts.duplicate()
	_all_biomes_mutex.unlock()
	for bd: BiomeDefinition in biome_definitions:
		if bd != null:
			parts.append(_biome_part(bd))
	if parts.is_empty():
		return ""
	parts.sort()
	return "\n".join(parts).md5_text().substr(0, 12)


## The shared biomes' parts of [method biome_signature], made once a session.
static var _shared_biome_parts := PackedStringArray()


## One biome's part of [method biome_signature]: its exported properties but BIOME_UNBAKED, a resource by its path.
static func _biome_part(bd: BiomeDefinition) -> String:
	var fields := PackedStringArray()
	for prop: Dictionary in bd.get_property_list():
		var usage := int(prop["usage"])
		var name := str(prop["name"])
		if usage & PROPERTY_USAGE_SCRIPT_VARIABLE == 0 or usage & PROPERTY_USAGE_STORAGE == 0 \
				or BIOME_UNBAKED.has(name):
			continue
		var value: Variant = bd.get(name)
		if value is Resource:
			var res := value as Resource
			value = res.resource_path if res.resource_path != "" else "<%s>" % res.get_class()
		fields.append("%s=%s" % [name, str(value)])
	return " ".join(fields)


func _build_biome_cache() -> void:
	_biome_cache_mutex.lock()
	if not _biome_cache_built:
		_build_biome_cache_locked()
	_biome_cache_mutex.unlock()


func _build_biome_cache_locked() -> void:
	_biome_by_index.clear()
	_biome_by_type.clear()

	# 1) Load the shared set from disk (once across all planets).
	_auto_load_all_biomes()
	for bd in _all_biomes:
		if bd == null:
			continue
		if bd.biome_index >= 0:
			_biome_by_index[bd.biome_index] = bd
		if not bd.biome_type.is_empty():
			_biome_by_type[bd.biome_type] = bd

	# 2) Per-planet overrides take priority.
	for bd in biome_definitions:
		if bd == null:
			continue
		if bd.biome_index >= 0:
			_biome_by_index[bd.biome_index] = bd
		if not bd.biome_type.is_empty():
			_biome_by_type[bd.biome_type] = bd

	_biome_cache_built = true


## Look up a BiomeDefinition by its numeric index. Returns null if not found.
func get_biome_by_index(idx: int) -> BiomeDefinition:
	if not _biome_cache_built:
		_build_biome_cache()
	return _biome_by_index.get(idx)


## Look up a BiomeDefinition by its type string. Returns null if not found.
func get_biome_by_type(btype: String) -> BiomeDefinition:
	if not _biome_cache_built:
		_build_biome_cache()
	return _biome_by_type.get(btype)


## The definition of [param zone]'s biome — with the relief Nova sets for the zone's variant, when it
## sets one (NovaBody.relief_biome). What the chunk builders ask, mesh and collision alike.
func biome_of_zone(zone: Dictionary) -> BiomeDefinition:
	var bd := get_biome_by_type(zone.get("biome_type", ""))
	return nova_relief.relief_biome(zone, bd) if nova_relief != null else bd


## Force the biome cache to build now, on the calling thread.
## MUST be called on the main thread during setup, before any WorkerThreadPool
## chunk-generation task runs — otherwise concurrent workers race the lazy
## _build_biome_cache() and some receive null lookups (see planet_body._ready).
func warm_biome_cache() -> void:
	if not _biome_cache_built:
		_build_biome_cache()


## Return the terrain_material_override from the first liquid BiomeDefinition,
## or null if none exists.  Used by PlanetChunk to add per-chunk water surfaces.
func get_liquid_material() -> Material:
	if not _biome_cache_built:
		_build_biome_cache()
	# Check per-planet overrides first, then auto-loaded set.
	for bd in biome_definitions:
		if bd and bd.is_liquid and bd.terrain_material_override:
			return bd.terrain_material_override
	for bd in _all_biomes:
		if bd and bd.is_liquid and bd.terrain_material_override:
			return bd.terrain_material_override
	return null


## Return the shallow_water_material from the first BiomeDefinition that
## has has_shallow_water == true, or null if none.
func get_shallow_water_material() -> Material:
	if not _biome_cache_built:
		_build_biome_cache()
	for bd in biome_definitions:
		if bd and bd.has_shallow_water and bd.shallow_water_material:
			return bd.shallow_water_material
	for bd in _all_biomes:
		if bd and bd.has_shallow_water and bd.shallow_water_material:
			return bd.shallow_water_material
	return null


## Return the terrain_material_override from the river BiomeDefinition,
## or null if none exists.  Used by PlanetChunk for river water overlays.
func get_river_material() -> Material:
	if not _biome_cache_built:
		_build_biome_cache()
	var bd := get_biome_by_type("maritime_river-river")
	if bd and bd.terrain_material_override:
		return bd.terrain_material_override
	return null


## Load (and memoise) a road material by resource path — thread-safe.
##
## PlanetChunk.generate_mesh_healpix() runs on WorkerThreadPool tasks and used to do the
## has/load/store dance on _road_material_cache inline, unsynchronised: several
## mesh tasks could call ResourceLoader.load() for the same path and write the
## Dictionary concurrently. Negative results are cached too, so a missing .tres
## is not re-probed once per chunk.
func get_road_material_cached(mat_path: String) -> Material:
	_road_material_mutex.lock()
	if _road_material_cache.has(mat_path):
		var hit = _road_material_cache[mat_path]
		_road_material_mutex.unlock()
		return hit as Material
	var loaded: Material = null
	if ResourceLoader.exists(mat_path):
		var res = ResourceLoader.load(mat_path)
		if res is Material:
			loaded = res
	_road_material_cache[mat_path] = loaded
	_road_material_mutex.unlock()
	return loaded


## Return the terrain_material_override from the lunar ground
## BiomeDefinition, or null.  Used by PlanetChunk for lunar ground overlays.
func get_lunar_ground_material() -> Material:
	if not _biome_cache_built:
		_build_biome_cache()
	var bd := get_biome_by_type("spatial-lunar_ground")
	if bd and bd.terrain_material_override:
		return bd.terrain_material_override
	return null


## Return the terrain_material_override from the meadow_steppe-meadow
## BiomeDefinition, or null.  Used by PlanetChunk for grass ground overlays.
func get_meadow_material() -> Material:
	if not _biome_cache_built:
		_build_biome_cache()
	var bd := get_biome_by_type("meadow_steppe-meadow")
	if bd and bd.terrain_material_override:
		return bd.terrain_material_override
	return null


## Return the pebble texture material for dry riverbeds.  Used by PlanetChunk
## to overlay the riverbed floor with the ganges pebble texture.
func get_riverbed_material() -> Material:
	if not _biome_cache_built:
		_build_biome_cache()
	var bd := get_biome_by_type(ArideDesertDryRiverBedTerrain.BIOME_TYPE)
	if bd and bd.terrain_material_override:
		return bd.terrain_material_override
	# Fallback: load from the canonical material path.
	if ResourceLoader.exists(ArideDesertDryRiverBedTerrain.MATERIAL_PATH):
		return ResourceLoader.load(ArideDesertDryRiverBedTerrain.MATERIAL_PATH) as Material
	return null


## Return the leaf-litter ground material for temperate forest terrain.
## Used by PlanetChunk to overlay the forest floor with the leaves texture.
func get_forest_ground_material() -> Material:
	if not _biome_cache_built:
		_build_biome_cache()
	var bd := get_biome_by_type(ForestTemperateForestTerrain.BIOME_TYPE)
	if bd and bd.terrain_material_override:
		return bd.terrain_material_override
	if ResourceLoader.exists(ForestTemperateForestTerrain.MATERIAL_PATH):
		return ResourceLoader.load(ForestTemperateForestTerrain.MATERIAL_PATH) as Material
	return null


## Return the cliff face ORMMaterial3D.  Used by PlanetChunk for cliff
## face overlays on steep/vertical terrain within cliff biome polygons.
func get_cliff_material() -> Material:
	if not _biome_cache_built:
		_build_biome_cache()
	var bd := get_biome_by_type("rocky_landform-cliff")
	if bd and bd.terrain_material_override:
		return bd.terrain_material_override
	# Fallback: load from the canonical material path.
	if ResourceLoader.exists(RockyLandformCliffTerrain.MATERIAL_PATH):
		return ResourceLoader.load(RockyLandformCliffTerrain.MATERIAL_PATH) as Material
	return null


## Return the road overlay material for a given road_type and biome_type.
## Highway/road → always asphalt; path/trail → biome-adaptive material.
## Returns null if the material resource doesn't exist.
func get_road_material(road_type: String, biome_type: String = "") -> Material:
	var mat_path := RoadTerrain.get_material_path(road_type, biome_type)
	if _road_material_cache.has(mat_path):
		return _road_material_cache[mat_path]
	if ResourceLoader.exists(mat_path):
		var mat = ResourceLoader.load(mat_path)
		if mat is Material:
			_road_material_cache[mat_path] = mat
			return mat
		push_warning("PlanetData: '%s' is not a Material" % mat_path)
	else:
		push_warning("PlanetData: road material not found: '%s'" % mat_path)
	_road_material_cache[mat_path] = null
	return null


# ---------------------------------------------------------------------------
# Detail texture array
# ---------------------------------------------------------------------------

## Ordered list of detail texture filenames (index = layer in Texture2DArray).
## Layer 0 is always "blank" (flat grey, no detail).
const DETAIL_TEXTURE_NAMES: Array[String] = [
	"detail_blank",    # 0
	"detail_sand",     # 1
	"detail_rock",     # 2
	"detail_grass",    # 3
	"detail_forest",   # 4
	"detail_snow",     # 5
	"detail_volcanic", # 6
	"detail_mud",      # 7
	"detail_regolith", # 8
	"detail_cracked",  # 9
	"detail_crystal",  # 10
	"detail_martian",  # 11
]

const DETAIL_TEXTURES_DIR := "res://assets/textures/planet/detail/"

## Map: biome_type → detail layer index (overrides category default).
const DETAIL_BY_BIOME: Dictionary = {
	# terrestrial — most varied category, needs per-biome mapping
	"maritime_river-ocean": 0, "maritime_river-lake": 0, "maritime_river-river": 0,  # liquid → no detail
	"volcanic_geothermal-columnar_basalt_vertical": 2,  # rock
	"maritime_river-delta": 7,                     # mud
	"maritime_river-beach": 1, "aride_desert-sandy_desert": 1, "aride_desert-dusty_plain": 1,  # sand
	"aride_desert-rocky_desert": 2, "rocky_landform-cliff": 2, "rocky_landform-raw_mountain": 2, "rocky_landform-alpine_mountain": 2,
	"rocky_landform-canyon": 2, # rock
	"aride_desert-salt_desert": 9,                              # cracked
	"aride_desert-anhydrite_desert": 9,                          # cracked
	"aride_desert-valley_of_fire": 1,                             # sand
	"aride_desert-corundum_plateau": 2,                            # rock
	"aride_desert-corundum_sand_desert": 1,                        # sand
	"rocky_landform-arachnoide": 2,                                # rock
	# regolith / outcrop: the rock is a per-zone attribute (rock_type), the
	# detail layer only says how fine the ground is.
	"regolith-dust": 1, "regolith-sand": 1,                          # sand
	"regolith-gravel": 8,                                            # lunar ground (grainy)
	"regolith-cobble": 2, "regolith-crystal": 2,                     # rock
	"outcrop-plateau": 2, "outcrop-volcanic": 2,                     # rock
	"rocky_landform-perforated_limestone": 2,                     # rock
	"volcanic_geothermal-pele_haire": 2,                          # rock
	"meadow_steppe-meadow": 3, "meadow_steppe-savanna": 3, "meadow_steppe-steppe": 3,    # grass
	"forest-temperate_forest": 4, "forest-boreal_forest": 4, "forest-tropical_forest": 4,
	"forest-dead_forest": 4, "wetland-mangrove": 4, # forest
	"wetland-swamp": 7, "wetland-bog": 7,                   # mud
	"icy-tundra": 8, "icy-permafrost": 8,
	"spatial-crater": 8, "spatial-lunar_ground": 8,  # lunar ground
	"icy-snow": 5, "icy-glacier": 5,                  # snow
	# cryo
	"icy-ice_plain": 5, "icy-ice_crevasse": 9, "icy-ice_pick": 5,
	"icy-nitrogen_ice": 5, "icy-frozen_ocean": 5, "icy-sublimation_pit": 9,
	"volcanic_geothermal-ice_geyser": 5, "icy-methane_lake": 0, "icy-hydrocarbon_dune": 1,
	"icy-cryovolcanic": 6,
	"icy-frozen_methane": 5,                                     # snow/ice
	# atmosphere
	"rocky_landform-pressure_canyon": 2,
	"liquid_hydrocarbon_areas": 0,
	# toxic
	"meadow_steppe-sulfur_plain": 11, "volcanic_geothermal-sulfur_volcano": 6, "maritime_river-acid_lake": 0,
	"wetland-ammonia_swamp": 7, "meadow_steppe-chlorinated_field": 9, "radioactive_waste": 8,
	"tar_basin": 0, "brine_basin": 0,
	# mineral
	"crystalline-crystalline_fields": 10, "aride_desert-metal_plain": 10, "rocky_landform-cave": 10,
	"crystalline-quartz_desert": 10, "volcanic_geothermal-mineral_thermal_source": 7, "crystalline-salt_crystal_field": 9,
	# artificial
	"meadow_steppe-terraformed_grass": 3, "forest-terraformed_forest": 4,
	"urban-mining_excavation": 2, "urban-ruins": 2, "urban-urban": 2,
	"meadow_steppe-agriculture_land": 3, "urban-landing_pad": 0,
	"meadow_steppe-wasteland_irradiated": 8,
	"rocky_landform-mining_cave": 5,
}

## Fallback: category → detail layer index (used when biome_type not in map).
const DETAIL_BY_CATEGORY: Dictionary = {
	"terrestrial": 2,   # rock
	"volcanic": 6,
	"barren": 8,        # lunar ground
	"cryo": 5,          # snow
	"martian": 11,
	"atmosphere": 0,    # blank
	"toxic": 7,         # mud
	"mineral": 10,      # crystal
	"artificial": 2,    # rock
}

## World-space tiling scales per detail layer (tuned for planet scale ~2 Mm).
## Smaller = coarser tiling, larger = finer tiling.
const DETAIL_SCALE: Array[float] = [
	0.0,     # 0 blank — no sampling
	0.002,   # 1 sand — medium-fine
	0.001,   # 2 rock — medium
	0.003,   # 3 grass — fine
	0.0015,  # 4 forest — medium
	0.0008,  # 5 snow — coarse (smooth)
	0.001,   # 6 volcanic — medium
	0.0012,  # 7 mud — medium
	0.0025,  # 8 lunar ground — medium-fine
	0.0008,  # 9 cracked — coarse
	0.002,   # 10 crystal — medium-fine
	0.0015,  # 11 martian — medium
]

## Cached Texture2DArray for the shader.
var _detail_texture_array: Texture2DArray = null
var _detail_array_built: bool = false
## The detail array, built once for every body: they all read the same DETAIL_TEXTURE_NAMES, and their terrain
## material is one file they share (terrain_biome.tres). Built per body, each pushed its own copy into that material
## in turn, the last one replacing the others (VRAM for three, and the texture swapped under drawn chunks).
static var _shared_detail_array: Texture2DArray = null
static var _shared_detail_mutex := Mutex.new()


## Return the detail layer index for a given BiomeDefinition.
func get_detail_layer(bd: BiomeDefinition) -> int:
	if bd == null:
		return 0
	# Explicit per-biome mapping first.
	if DETAIL_BY_BIOME.has(bd.biome_type):
		return DETAIL_BY_BIOME[bd.biome_type]
	# Category fallback.
	if DETAIL_BY_CATEGORY.has(bd.category):
		return DETAIL_BY_CATEGORY[bd.category]
	return 0


## Return the tiling scale for a given detail layer index.
func get_detail_scale_for_layer(layer: int) -> float:
	if layer < 0 or layer >= DETAIL_SCALE.size():
		return 0.0
	return DETAIL_SCALE[layer]


## Build a Texture2DArray from the 12 detail PNGs and assign it to the
## terrain ShaderMaterial.  Called once lazily from get_detail_texture_array().
func _build_detail_texture_array() -> void:
	_detail_array_built = true
	_shared_detail_mutex.lock()
	if _shared_detail_array == null:
		_shared_detail_array = _new_detail_texture_array()
	_detail_texture_array = _shared_detail_array
	_shared_detail_mutex.unlock()
	# Push the array into the terrain ShaderMaterial if it exists.
	_apply_detail_to_material()


## The 12 detail PNGs as one Texture2DArray (a blank grey layer for one that does not load), null when it fails.
static func _new_detail_texture_array() -> Texture2DArray:
	var images: Array[Image] = []
	for tex_name in DETAIL_TEXTURE_NAMES:
		var path := DETAIL_TEXTURES_DIR + tex_name + ".png"
		var tex := ResourceLoader.load(path) as Texture2D
		if tex == null:
			push_warning("PlanetData: cannot load detail texture '%s'" % path)
			# Create a blank fallback image.
			var blank := Image.create(512, 512, false, Image.FORMAT_L8)
			blank.fill(Color(0.5, 0.5, 0.5))
			images.append(blank)
		else:
			var img := tex.get_image()
			if img == null:
				push_warning("PlanetData: get_image() returned null for '%s'" % path)
				var blank := Image.create(512, 512, false, Image.FORMAT_L8)
				blank.fill(Color(0.5, 0.5, 0.5))
				images.append(blank)
			else:
				# Ensure consistent format.
				if img.get_format() != Image.FORMAT_L8:
					img.convert(Image.FORMAT_L8)
				img.generate_mipmaps()
				images.append(img)

	var array := Texture2DArray.new()
	var err := array.create_from_images(images)
	if err != OK:
		push_error("PlanetData: failed to create detail Texture2DArray (err=%d)" % err)
		return null

	print("PlanetData: built detail Texture2DArray with %d layers (%dx%d)" % [
		images.size(),
		images[0].get_width() if images.size() > 0 else 0,
		images[0].get_height() if images.size() > 0 else 0])
	return array


## Push the detail Texture2DArray into terrain_material (if it is a ShaderMaterial).
func _apply_detail_to_material() -> void:
	if _detail_texture_array == null:
		return
	if terrain_material is ShaderMaterial:
		var sm := terrain_material as ShaderMaterial
		# Shared with the other bodies: set once, not again by each of them.
		if sm.get_shader_parameter("detail_textures") != _detail_texture_array:
			sm.set_shader_parameter("detail_textures", _detail_texture_array)


## Get (and lazily build) the detail texture array.
func get_detail_texture_array() -> Texture2DArray:
	if not _detail_array_built:
		_build_detail_texture_array()
	return _detail_texture_array


# ---------------------------------------------------------------------------
# Terrain pads — the levelled platforms under buildings
# ---------------------------------------------------------------------------

## The live pad registry. Unlike the roads and the profiled lines, pads are NOT
## baked data: a building placed in the editor, one instanced by the server and
## one created by the client on entering GORC range all register themselves
## through TerrainPad, so this index is filled at runtime and can change while
## chunks are resident. PlanetTerrain owns the consequence — it throws away and
## rebuilds the chunks a pad reaches.
var _pads: PadIndex = null
## uuid → {z, span} of pads whose altitude is settled. A pad only enters the
## index once it HAS an altitude: handing a worker a pad with a placeholder z
## would carve the ground to sea level.
var _pad_alt: Dictionary = {}
## uuid → record of pads refused for an elevation tile that is not readable
## yet, the same discipline as _grade_starved. Sampling the relief through a
## missing tile falls back to the flat global map, so the client and the server
## would level the ground at two different altitudes and the building would
## stand on one of them.
var _pads_starved: Dictionary = {}
## uuid → the tile (export_nside pixel) a starved pad was refused for (see _still_waiting_tile); absent
## when it was refused for something else, and then every retry measures it again.
var _pads_wait_tile: Dictionary = {}
## Uuids retry_starved_pads() gave an altitude, until PlanetTerrain takes them (take_caught_up_pads):
## their TerrainPad has to come back and seat its building on the platform it now has.
var _pads_caught_up: Array[String] = []
## feature_id → Array[Vector2] of along-intervals a pad's footprint covers.
## Rebuilt whole on every pad change and replaced in one assignment, like the
## index itself: the mesh workers read it while the main thread edits.
var _pad_road_excl: Dictionary = {}
## uuid → {feature_id: Array[Vector2]} — the along-intervals ONE pad cuts, unmerged. A pad that
## appears, moves or goes re-cuts only its own roads and re-merges only the features it touches:
## rebuilding every pad's cuts on every change was quadratic, ~20 ms a pad, and a cold boot that
## measures fifty pads one by one spent 35 s of main thread in it (2026-10-02).
var _pad_road_cuts: Dictionary = {}
## See take_moved_pads. Main thread only.
var _moved_pads: Array = []
var _pad_mutex: Mutex = Mutex.new()
## Where register_pads spent its time (µs) by phase since take_pad_phases: measure, clone, settle, cuts.
var _pad_phase_usec: Dictionary = {}


## Fingerprint of everything the pad sampler's heights depend on (elevation
## export, relief algorithms, mountains, cracks…), set by PlanetTerrain from the
## same parts as its chunk cache key, minus what only changes how the ground
## LOOKS. A building's persisted pad altitudes (terrain_settled) carry it, and
## are only trusted while it still matches. Empty until PlanetTerrain sets it:
## nothing persisted is trusted then, and nothing is published.
var relief_signature: String = ""
## The whole chunk cache key (relief AND look: rock tints, Nova, the build) hashed, set with it by
## PlanetTerrain: what a cache of something drawn from this planet's ground is keyed by (DustSeaMap).
## Empty until then: nothing is read from or written to such a cache.
var look_signature: String = ""


## The {z, span, talus_m} a building persisted for the pad [param rec] in its
## terrain_settled field [param settled], or {} when they cannot be trusted:
## the relief was re-exported since, or the building moved or was resized.
func pad_settled_stats(rec: Dictionary, settled: Dictionary) -> Dictionary:
	if relief_signature.is_empty() or str(settled.get("relief", "")) != relief_signature:
		return {}
	var pads = settled.get("pads", {})
	if not (pads is Dictionary):
		return {}
	var entry = (pads as Dictionary).get(str(rec.get("uuid", "")), {})
	return PadBed.settled_stats(rec, entry) if entry is Dictionary else {}


## What a building persists about its registered pad [param uuid] (one entry of
## terrain_settled.pads), {} while that pad has no altitude yet.
func pad_settled_entry(uuid: String) -> Dictionary:
	_pad_mutex.lock()
	var rec: Dictionary = _pads.get_rec(uuid) if _pads != null else {}
	var stats: Dictionary = _pad_alt.get(uuid, {})
	_pad_mutex.unlock()
	if rec.is_empty() or stats.is_empty():
		return {}
	return PadBed.settled_entry(rec, stats)


func _ensure_pads() -> PadIndex:
	if _pads == null:
		_pads = PadIndex.new(1 << maxi(max_quadtree_depth, 0))
		_pads.set_radius(radius)
	return _pads


## Does this body carry any pad? O(1) — asked by the chunk builders on every
## vertex loop and by collision_detail_nside() on every residency pass.
func has_pads() -> bool:
	var pads := _pad_index()
	return pads != null and not pads.is_empty()


## The published pad index, its reference taken under _pad_mutex. The main thread swaps
## [member _pads] (register_pad, copy-on-write) and drops the old index: a worker still inside
## it through the member read it freed. Workers read the index through this, never the member.
func _pad_index() -> PadIndex:
	_pad_mutex.lock()
	var pads := _pads
	_pad_mutex.unlock()
	return pads


## The sampler a pad's altitude is read with: the same function, with the same
## arguments, that PlanetTerrain.surface_point_for_direction uses for the
## editor snap. Client and server feed it the same heights.pack and therefore
## agree to the bit — the pattern grade_height_sampler() established.
##
## A pad inside a village is measured on the village's common ground (VillageBed), not on the raw
## relief: that is what puts the buildings of a village on one gentle plane. Inside a bed's footprint
## the relief is not even read. With [param rec], for reading around that pad only.
func pad_sampler(rec: Dictionary = {}) -> Callable:
	return _pad_sampler_on(rec, _village_beds)


## [method pad_sampler] over the village beds [param all_beds] instead of the published ones.
func _pad_sampler_on(rec: Dictionary, all_beds: Array) -> Callable:
	var raw := relief_sampler()
	var mpd := radius * PI / 180.0
	var beds: Array = all_beds if rec.is_empty() else VillageBed.near_pad(all_beds, rec, mpd)
	if beds.is_empty():
		return raw
	return func(dir: Vector3) -> float:
		var lonlat := HEALPix.vec2lonlat(dir)
		var floor_h := VillageBed.floor_at(lonlat, beds, mpd)
		if not is_nan(floor_h):
			return floor_h
		return VillageBed.apply(float(raw.call(dir)), lonlat, beds, mpd)


## The raw relief a village bed is fitted to: [method pad_sampler] without the beds.
##
## Sampled through one TileFrame per export tile, made on first use and kept for the life of the
## callable: its mountains resolved once (prepare_mountain_frame) and the C# sampler wherever it can
## answer — the chunk builders' path, the same heights to the bit (checked on 117 village beds, 289
## samples each). Without a frame every sample looked its mountains up again in script: 25-110 ms for
## one village bed, a whole planet's villages in one frame at boot (2026-11-07 measure). The callable is
## meant to be short-lived and used on one thread (its frames are its own).
##
## The C# is asked even under the profiling rig, which otherwise keeps every sample in script to count
## it: what the rig shows of these has to be what they cost in a build.
func relief_sampler() -> Callable:
	var frames := {}
	return func(dir: Vector3) -> float:
		var ipix := HEALPix.vec2pix_nest(export_nside, dir)
		var frame: TileFrame = frames.get(ipix)
		if frame == null:
			frame = make_tile_frame()
			prepare_mountain_frame(frame, export_nside, ipix)
			frames[ipix] = frame
		if frame.native_ok:
			var fast: float = frame.native.Sample(dir, ipix, export_nside, 0.0, CrackCarve.NONE)
			if not is_nan(fast):
				return fast
		# NaN: a tile the C# does not hold yet (this path adds it to the frame) or cannot answer exactly.
		return sample_height_for_direction(dir, ipix, -1, Vector2i(-1, -1), null, -1, frame, 0.0,
				CrackCarve.NONE)


# ── Village beds (VillageBed) ────────────────────────────────────────────

## The village beds of this body, published whole (copy-on-write, like the pad index): the mesh
## workers read it while the main thread edits. A handful per planet, so a plain array.
var _village_beds: Array = []
## uuid → record of beds waiting for an elevation tile under their fitting grid.
var _beds_starved: Dictionary = {}
## uuid → the tile (export_nside pixel) a starved bed was refused for (see _still_waiting_tile).
var _beds_wait_tile: Dictionary = {}


## Does this body carry any village bed? O(1): asked by the chunk builders (GradeBed.has_work) and
## by carved_surface_dist on every call.
func has_village_beds() -> bool:
	return not _village_beds.is_empty()


## The beds that can move a vertex of the chunk ([param nside], [param ipix]): every bed whose reach
## comes within the chunk's half diagonal of its centre.
func village_beds_for_chunk(nside: int, ipix: int) -> Array:
	var beds: Array = _village_beds
	if beds.is_empty() or not runtime_ground_applies(nside):
		return []
	var out: Array = []
	var c := HEALPix.pix2vec_nest(nside, ipix)
	var half_diag := _chunk_half_diag(nside)
	for rec: Dictionary in beds:
		if _near(HEALPix.lonlat2vec(float(rec["lon"]), float(rec["lat"])), PadBed.reach_m(rec), c, half_diag):
			out.append(rec)
	return out


## The registered (fitted) record of the village bed [param uuid], {} when there is none.
func _village_bed_of(uuid: String) -> Dictionary:
	for b: Dictionary in _village_beds:
		if str(b["uuid"]) == uuid:
			return b
	return {}


## Register or move the village bed [param rec_in] (VillageBed.record): its plane is fitted to the
## relief, and every pad its ground reaches is measured again on it. Returns the finest-level pixels
## whose chunks are now stale ({} when nothing changed, or while it waits for a tile).
##
## All of it on the calling thread: tools and tests. The game goes through [method submit_village_bed],
## which does the same two steps with the first one on a worker.
func register_village_bed(rec_in: Dictionary) -> Dictionary:
	var rec := PadBed.quantise(rec_in)
	var uuid := str(rec.get("uuid", ""))
	if uuid.is_empty() or _village_bed_unchanged(uuid, rec):
		return {}
	var old := _village_bed_of(uuid)
	return _apply_village_bed(rec, _prepare_village_bed(rec, _village_beds, old, _pads_reached_copy([rec, old])))


## Is [param rec] the ground the bed [param uuid] already has, measured and published?
func _village_bed_unchanged(uuid: String, rec: Dictionary) -> bool:
	var old := _village_bed_of(uuid)
	return not old.is_empty() and PadBed.same_geometry(old, rec) and not _beds_starved.has(uuid)


## Copies of the pads one of [param beds] reaches ({} entries skipped), for a worker to measure: the
## index's records are the main thread's.
func _pads_reached_copy(beds: Array) -> Array:
	var reach: Array = beds.filter(func(b: Dictionary) -> bool: return not b.is_empty())
	var out: Array = []
	if _pads == null or reach.is_empty():
		return out
	var mpd := radius * PI / 180.0
	_pad_mutex.lock()
	for p: Dictionary in _pads_near(reach):
		if not PadBed.is_notch(p) and VillageBed.reaches(reach, p, mpd):
			out.append(p.duplicate())
	_pad_mutex.unlock()
	return out


## The pads whose centre one of [param beds] can reach (a superset of VillageBed.reaches): looked up by
## pixel in the index — a walk over all of them cost 5-9 ms a village on a server (2026-11-07 measure).
func _pads_near(beds: Array) -> Array:
	var pixels := {}
	for b: Dictionary in beds:
		pixels.merge(_pads.pixels_of(b))
	return _pads.centred_in(pixels)


## The work of registering the bed [param rec] (quantised) over the published beds [param beds], where
## the bed of that uuid was [param old] ({} if none): pure, any thread. Reads the relief, nothing else of
## this body that a worker may not. Returns {missing: tile} while an elevation tile under its fitting grid
## is unreadable, else {rec: fitted, beds: the beds to publish, measures: uuid -> [pad as measured, stats]}
## for the pads of [param pads] its ground (or [param old]'s) reaches — a pad whose own tile is unreadable
## gets none, and register_pads finds that out again.
func _prepare_village_bed(rec: Dictionary, beds: Array, old: Dictionary, pads: Array) -> Dictionary:
	var mpd := radius * PI / 180.0
	var missing := _first_unreadable_tile(VillageBed.fit_dirs(rec, mpd))
	if missing >= 0:
		return {"missing": missing}
	var fitted := VillageBed.fit(rec, relief_sampler(), mpd)
	var uuid := str(fitted["uuid"])
	var next: Array = beds.filter(func(b: Dictionary) -> bool: return str(b["uuid"]) != uuid)
	next.append(fitted)
	next.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["uuid"]) < str(b["uuid"]))
	var reach: Array = [fitted] if old.is_empty() else [fitted, old]
	var measures := {}
	for p: Dictionary in pads:
		var q := PadBed.quantise(p)
		if PadBed.is_notch(q) or not VillageBed.reaches(reach, q, mpd):
			continue
		var stats := _pad_stats_on(q, next)
		if not stats.is_empty():
			measures[str(q["uuid"])] = [q, stats]
	return {"rec": fitted, "beds": next, "measures": measures}


## Publish what [method _prepare_village_bed] made of [param rec] (main thread). Returns the stale pixels.
##
## The plane is the relief's alone: a bed published while it was prepared changes nothing of it, only the
## list it goes into (made again here) and the measure of a pad standing near that other bed — dropped,
## and register_pads measures that pad as it would any other. So is a pad registered, moved or gone since.
## Throwing the whole preparation away instead made a server's boot prepare its 118 villages again one by
## one on the main thread, each publication outdating all the others (2026-11-07 measure: 1.4 s).
func _apply_village_bed(rec: Dictionary, prepared: Dictionary) -> Dictionary:
	var uuid := str(rec["uuid"])
	var old := _village_bed_of(uuid)
	if prepared.has("missing"):
		_beds_starved[uuid] = rec
		_beds_wait_tile[uuid] = int(prepared["missing"])
		return {}
	_beds_starved.erase(uuid)
	_beds_wait_tile.erase(uuid)
	var fitted: Dictionary = prepared["rec"]
	var next: Array = _village_beds.filter(func(b: Dictionary) -> bool: return str(b["uuid"]) != uuid)
	next.append(fitted)
	next.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["uuid"]) < str(b["uuid"]))
	var measures := _measures_still_true(prepared["measures"], prepared["beds"], next)
	_village_beds = next
	_runtime_ground_moved()
	var index := _ensure_pads()
	var dirty: Dictionary = index.pixels_of(fitted)
	if not old.is_empty():
		dirty.merge(index.pixels_of(old))
	# A village that moved: the pads its OLD ground reached were measured on it, and are measured again
	# too (on the relief, or on another bed now).
	dirty.merge(_remeasure_pads_on([fitted] if old.is_empty() else [fitted, old], measures))
	return dirty


## The [param measures] (uuid -> [pad, stats]) taken on the beds [param made_on] that the beds [param now]
## leave true: those of the pads whose nearby beds (VillageBed.near_pad, what their sampler reads) are the
## very same records in both. Records are never edited, only replaced, so identity says it.
func _measures_still_true(measures: Dictionary, made_on: Array, now: Array) -> Dictionary:
	if is_same(made_on, now) or measures.is_empty():
		return measures
	var mpd := radius * PI / 180.0
	var out := {}
	for uuid: String in measures:
		var pad: Dictionary = measures[uuid][0]
		var a := VillageBed.near_pad(made_on, pad, mpd)
		var b := VillageBed.near_pad(now, pad, mpd)
		var same := a.size() == b.size()
		for k in a.size():
			if not same:
				break
			same = is_same(a[k], b[k])
		if same:
			out[uuid] = measures[uuid]
	return out


# ── Village beds on a worker ─────────────────────────────────────────────

## uuid -> the bed being prepared on a worker: {task_id, result: [prepared], rec, pixels (the finest-level
## pixels it reaches), again: the record registered while it ran, to prepare next ({} if none)}.
var _bed_jobs: Dictionary = {}


## Register the village bed [param rec_in] as [method register_village_bed] does, the fit and the
## measures of its pads on a worker: they cost ~6 ms a bed and ~4 ms a pad on the main thread, 0.6 s
## for a village of 104 pads in one client frame, a planet's 117 villages at a server's boot (2026-11-07
## measure). [method collect_village_beds] publishes it. False when there is nothing to do: the same
## ground as published, or as the job already running for it.
func submit_village_bed(rec_in: Dictionary) -> bool:
	var rec := PadBed.quantise(rec_in)
	var uuid := str(rec.get("uuid", ""))
	if uuid.is_empty():
		return false
	if _bed_jobs.has(uuid):
		var job: Dictionary = _bed_jobs[uuid]
		if PadBed.same_geometry(job["rec"], rec):
			job["again"] = {}
			return false
		job["again"] = rec  # prepared once this one is done: what it makes would be stale
		return true
	if _village_bed_unchanged(uuid, rec):
		return false
	_beds_starved.erase(uuid)  # the job decides, and puts it back if a tile is still missing
	var beds: Array = _village_beds
	var old := _village_bed_of(uuid)
	var pads := _pads_reached_copy([rec, old])
	var result: Array = [null]
	var pixels := _ensure_pads().pixels_of(rec)
	if not old.is_empty():
		pixels.merge(_ensure_pads().pixels_of(old))
	var task_id := PerfTasks.add_task("terrain:village_bed", func() -> void:
		result[0] = _prepare_village_bed(rec, beds, old, pads))
	_bed_jobs[uuid] = {"task_id": task_id, "result": result, "rec": rec, "pixels": pixels, "again": {}}
	return true


## Publish the village beds whose worker is done (main thread). Returns [[uuid, stale pixels], …], one
## per bed published or set aside for a tile.
func collect_village_beds() -> Array:
	var out: Array = []
	if _bed_jobs.is_empty():
		return out
	for uuid: String in _bed_jobs.keys():
		var job: Dictionary = _bed_jobs[uuid]
		if not WorkerThreadPool.is_task_completed(int(job["task_id"])):
			continue
		PerfTasks.wait(int(job["task_id"]), "planet_data")
		_bed_jobs.erase(uuid)
		var again: Dictionary = job["again"]
		if not again.is_empty():
			submit_village_bed(again)
			continue
		out.append([uuid, _apply_village_bed(job["rec"], job["result"][0])])
	return out


## Is a village bed being prepared whose ground reaches the chunk ([param nside], [param ipix])? The
## server's collision waits for it: built without it, the chunk would be unloaded and loaded again the
## moment it lands, the ground gone from under whatever stands there.
func village_bed_pending_for_chunk(nside: int, ipix: int) -> bool:
	if _bed_jobs.is_empty() or nside <= 0:
		return false
	var finest := 1 << maxi(max_quadtree_depth, 0)
	var shift := 0
	var n := nside
	while n < finest:
		n <<= 1
		shift += 2
	for job: Dictionary in _bed_jobs.values():
		for p: int in job["pixels"]:
			if (p >> shift) == ipix:
				return true
	return false


## Is the bed [param uuid] being prepared on a worker?
func village_bed_in_flight(uuid: String) -> bool:
	return _bed_jobs.has(uuid)


## Wait for every village bed job (the terrain going away): they read this body.
func join_village_bed_jobs() -> void:
	for job: Dictionary in _bed_jobs.values():
		PerfTasks.wait(int(job["task_id"]), "planet_data")
	_bed_jobs.clear()




## Diagnostic: how far the pads standing on the village bed [param uuid] are drawn from its plane.
## One line for the plane, then the [param worst] pads: the level they are drawn at, the plane under
## their centre, and their own measured altitude — a drawn level that differs from the measured one was
## taken from a larger touching neighbour (PadLevels). Read-only, meant to be printed once, and only
## when its own switch is on (PlanetTerrain._village_bed_report_on).
func village_bed_report(uuid: String, worst: int = 8) -> String:
	var bed := _village_bed_of(uuid)
	if bed.is_empty():
		return "[VillageBed] %s: no ground registered" % uuid
	var mpd := radius * PI / 180.0
	var rows: Array = []
	if _pads != null:
		for rec: Dictionary in _pads.all():
			if PadBed.is_notch(rec):
				continue
			var c := Vector2(float(rec["lon"]), float(rec["lat"]))
			if PadBed.sdf_m(bed, c, mpd) > 0.0:
				continue  # its centre is off the village's footprint
			var plane := VillageBed.clamped_plane(bed, c, mpd)
			var drawn := float(rec["z"])
			var own := float((_pad_alt.get(str(rec["uuid"]), {}) as Dictionary).get("z", NAN))
			rows.append([absf(drawn - plane), rec, plane, drawn, own])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	var g := Vector2(float(bed["gx"]), float(bed["gy"]))
	var out := "[VillageBed] %s: plane z0 %.1f m, slope %.2f deg (gx %.4f, gy %.4f), footprint %.0f x %.0f m, %d pads on it" \
			% [uuid, float(bed["z0"]), rad_to_deg(atan(g.length())), g.x, g.y,
			float(bed["hx"]) * 2.0, float(bed["hy"]) * 2.0, rows.size()]
	for i in mini(worst, rows.size()):
		var r: Array = rows[i]
		var rec: Dictionary = r[1]
		var borrowed := not is_nan(float(r[4])) and absf(float(r[3]) - float(r[4])) > 0.01
		out += "\n  pad %s (%.0f x %.0f m): drawn at %.1f m, plane %.1f m (off by %+.1f m), measured %.1f m%s" % [
			str(rec["uuid"]).left(8), float(rec["hx"]) * 2.0, float(rec["hy"]) * 2.0, float(r[3]), float(r[2]),
			float(r[3]) - float(r[2]), float(r[4]), "  <- level of a larger neighbour" if borrowed else ""]
	return out


## Measure again every pad whose centre the ground of one of [param beds] reaches (VillageBed.reaches):
## their altitude follows the beds now. They are queued as caught up, so their buildings come down
## (or up) onto it. Each pad once, however many of [param beds] reach it. [param measures] (uuid -> [pad
## as measured, stats], _prepare_village_bed) are taken as they are for a pad of the same geometry,
## measured on the beds just published: nothing is sampled for it here.
##
## In ONE register_pads pass — one index clone, one levelling, one road-cut merge for the whole village —
## the same ground as one by one (test_terrain_pad_batch). One by one, each pad levelled the whole index
## again: 1.7 s of PadLevels.settle for the 99 pads of a village, in one client frame (2026-11-07 measure).
func _remeasure_pads_on(beds: Array, measures: Dictionary = {}) -> Dictionary:
	if _pads == null:
		return {}
	var mpd := radius * PI / 180.0
	var recs: Array = []
	_pad_mutex.lock()
	for rec: Dictionary in _pads_near(beds):
		if PadBed.is_notch(rec) or not VillageBed.reaches(beds, rec, mpd):
			continue
		var uuid := str(rec["uuid"])
		_pad_alt.erase(uuid)  # measured again, not answered from what it was
		var m: Variant = measures.get(uuid)
		if m != null and PadBed.same_geometry(m[0], rec):
			var r: Dictionary = rec.duplicate()
			r["measured"] = m[1]
			r["measured_on"] = _village_beds
			recs.append(r)
		else:
			recs.append(rec)
	_pad_mutex.unlock()
	if recs.is_empty():
		return {}
	var dirty := register_pads(recs)
	for rec: Dictionary in recs:
		var uuid := str(rec["uuid"])
		if not _pads_caught_up.has(uuid):
			_pads_caught_up.append(uuid)
	return dirty


## Is every elevation tile under [param dirs] readable? A direction that falls through to the flat
## global map would put the ground at two different altitudes on the client and on the server.
func _tiles_readable(dirs: PackedVector3Array) -> bool:
	return _first_unreadable_tile(dirs) < 0


## The first elevation tile (export_nside pixel) under [param dirs] that is not readable, -1 when all are.
func _first_unreadable_tile(dirs: PackedVector3Array) -> int:
	if chunk_heightmaps_dir == "":
		return -1
	var seen := {}
	for d in dirs:
		var ipix := HEALPix.vec2pix_nest(export_nside, d)
		if seen.has(ipix):
			continue
		seen[ipix] = true
		if not _grade_tile_available(ipix):
			return ipix
	return -1


## Is the starved pad or bed [param uuid] still waiting for the tile it was refused for? A retry then has
## nothing to gain: that tile alone is checked, not the whole footprint again (2-4 ms for a village bed,
## every 2 s and at every zone change, for a village whose tiles nobody loads — 2026-11-07 measure).
## Once that tile is there, the full check runs as before and may name the next missing one.
##
## [param looked]: tile -> readable, what this retry has already found out. A look costs 0.2-0.4 ms, and a
## village's bed and all its pads wait for the same tile or two.
func _still_waiting_tile(waits: Dictionary, uuid: String, looked: Dictionary = {}) -> bool:
	if chunk_heightmaps_dir == "":
		return false  # no tiles to wait for: every direction is readable (see _first_unreadable_tile)
	var ipix := int(waits.get(uuid, -1))
	if ipix < 0:
		return false
	if not looked.has(ipix):
		looked[ipix] = _grade_tile_available(ipix)
	return not looked[ipix]


## Register or move a pad. Returns the finest-level pixels whose chunks are now
## stale ({} when nothing changed, or when the pad is waiting for a tile).
##
## [param rec_in] may carry "settled": the {z, span, talus_m} its building
## persisted (see pad_settled_stats). They are taken as they are — no relief
## sample, and no wait for an elevation tile either.
func register_pad(rec_in: Dictionary) -> Dictionary:
	return register_pads([rec_in])


## [method register_pad] for many pads in one pass: one index clone, one re-levelling and one re-merge
## of the road cuts for all of them, and the union of their stale pixels for one rebuild. A city's 166
## pads registered one by one froze the server for 16 s (F0001, 2026-11-05). The ground comes out the
## same: a level depends on the set of pads, not on the order they came in (PadLevels).
func register_pads(recs_in: Array) -> Dictionary:
	_pad_mutex.lock()
	var idx := _ensure_pads()
	var next: PadIndex = null  # Cloned by the first pad that changes anything.
	var dirty := {}
	var seeds: Array = []
	var cuts := {}
	var dropped := false
	var m_per_deg := radius * PI / 180.0
	for rec_in: Dictionary in recs_in:
		var rec := PadBed.quantise(rec_in)
		var settled := _pad_settled_of(rec, m_per_deg)
		var measured: Dictionary = rec.get("measured", {})
		var measured_on: Variant = rec.get("measured_on")
		rec.erase("settled")
		rec.erase("measured")
		rec.erase("measured_on")
		# Measured by pad_with_measure on the beds still published.
		if not measured.is_empty() and is_same(measured_on, _village_beds):
			settled = measured
		var uuid := str(rec.get("uuid", ""))
		if uuid.is_empty():
			continue
		var current: PadIndex = next if next != null else idx
		var old := current.get_rec(uuid)
		# Nothing moved: answer before the ~145 relief samples and the index clone.
		# This is the common call — the client re-places the planet 3x/s, every
		# pad on it gets a transform notification and re-registers an identical
		# record, and pad_stats alone measures 3.3 ms a pad (test bench, 2026-09-24).
		if not old.is_empty() and _pad_alt.has(uuid) and not _pads_starved.has(uuid) \
				and PadBed.same_geometry(old, rec):
			continue
		var stats: Dictionary
		var missing: Array = []  # the tile _pad_stats_if_readable was refused for, if that is why
		if PadBed.is_notch(rec):
			# A notch's floor is authored (PadBed.notch_record): nothing to measure, no tile to wait for.
			stats = {"z": float(rec["z"]), "span": 0.0, "talus_m": 0.0}
		else:
			var t_measure := Time.get_ticks_usec()
			stats = settled if not settled.is_empty() else _pad_stats_if_readable(rec, missing)
			_pad_phase("measure", t_measure)
		if stats.is_empty():
			# Not readable yet: drop whatever was registered under this uuid rather
			# than leave a stale platform, and wait for the catch-up.
			_pads_starved[uuid] = rec
			if missing.is_empty():
				_pads_wait_tile.erase(uuid)
			else:
				_pads_wait_tile[uuid] = missing[0]
			if old.is_empty():
				continue
		# Copy-on-write: the workers read the published index, so it is the CLONE
		# that is edited and the reference that is swapped, in one assignment.
		if next == null:
			var t_clone := Time.get_ticks_usec()
			next = idx.clone()
			_pad_phase("clone", t_clone)
		if not old.is_empty():
			dirty.merge(idx.pixels_of(old))
		if stats.is_empty():
			next.unregister(uuid)
			_pad_alt.erase(uuid)
			cuts[uuid] = {}
			dropped = true
			continue
		_pads_starved.erase(uuid)
		_pads_wait_tile.erase(uuid)
		rec["z"] = float(stats["z"])
		rec["talus_m"] = float(stats["talus_m"])
		_pad_alt[uuid] = stats
		next.register(rec)
		seeds.append_array([old, rec])
		# A pad's road cuts follow its footprint only (PadBed.road_exclusion), never its level: a pad measured
		# again keeps them. A village bed laid remeasured its ~100 pads and walked the roads of 9 pixels around
		# each: 135 ms of a world entry's frame (2026-12-05).
		if old.is_empty() or not PadBed.same_geometry(old, rec):
			cuts[uuid] = rec
	var changed: Array[String] = []
	if not seeds.is_empty():
		var t_settle := Time.get_ticks_usec()
		changed = _settle_pad_levels(next, idx, seeds)
		_pad_phase("settle", t_settle)
	if changed.is_empty() and not dropped:
		_pad_mutex.unlock()
		return {}
	for u: String in changed:
		var published := idx.get_rec(u)
		if not published.is_empty():
			dirty.merge(idx.pixels_of(published))
			_moved_pads.append(published)
		dirty.merge(next.pixels_of(next.get_rec(u)))
		_moved_pads.append(next.get_rec(u))
	for uuid: String in cuts:
		if (cuts[uuid] as Dictionary).is_empty():
			_moved_pads.append(idx.get_rec(uuid))
	_pads = next
	_runtime_ground_moved()
	var t_cuts := Time.get_ticks_usec()
	_set_pads_road_cuts(cuts)
	_pad_phase("cuts", t_cuts)
	_pad_mutex.unlock()
	return dirty


func _pad_phase(phase: String, since_usec: int) -> void:
	_pad_phase_usec[phase] = int(_pad_phase_usec.get(phase, 0)) + Time.get_ticks_usec() - since_usec


## Where register_pads spent its time (µs) by phase since the last call, emptied by the call (the client's
## pad:* scopes, debug_perf).
func take_pad_phases() -> Dictionary:
	_pad_mutex.lock()
	var out := _pad_phase_usec
	_pad_phase_usec = {}
	_pad_mutex.unlock()
	return out


## What [param rec] persisted of its measure, unless it stands on a village's ground (VillageBed.reaches):
## that may have been measured before the village came, and is measured again instead.
func _pad_settled_of(rec: Dictionary, m_per_deg: float) -> Dictionary:
	var settled: Dictionary = rec.get("settled", {})
	if not settled.is_empty() and VillageBed.reaches(_village_beds, rec, m_per_deg):
		return {}
	return settled


## [param rec_in] carrying its measure, for a later [method register_pads] to spend no time on it: a city's
## 166 pads, ~3 ms each, measured in one frame cost 0.5 s. As it is when there is nothing to measure.
func pad_with_measure(rec_in: Dictionary) -> Dictionary:
	var rec := PadBed.quantise(rec_in)
	var m_per_deg := radius * PI / 180.0
	var old: Dictionary = _pads.get_rec(str(rec.get("uuid", ""))) if _pads != null else {}
	if PadBed.is_notch(rec) or not _pad_settled_of(rec, m_per_deg).is_empty() \
			or (not old.is_empty() and PadBed.same_geometry(old, rec)):
		return rec_in
	var stats := _pad_stats_if_readable(rec)
	if not stats.is_empty():
		rec["measured"] = stats
		rec["measured_on"] = _village_beds
	return rec


## The records of the pads that changed since the last call, as they were and as they are, emptied by
## the call: where the ground moved, finer than the pixels register_pads answers (a pixel is ~800 m).
func take_moved_pads() -> Array:
	var out := _moved_pads
	_moved_pads = []
	return out


## Remove a pad. Returns the finest-level pixels whose chunks are now stale.
func unregister_pad(uuid: String) -> Dictionary:
	_pad_mutex.lock()
	_pads_starved.erase(uuid)
	_pads_wait_tile.erase(uuid)
	_pad_alt.erase(uuid)
	var dirty := {}
	if _pads != null and not _pads.get_rec(uuid).is_empty():
		var next := _pads.clone()
		var rec := next.unregister(uuid)
		dirty = next.pixels_of(rec)
		_moved_pads.append(rec)
		# The pads that stood on its level go back to theirs (or to the next largest one's).
		for u: String in _settle_pad_levels(next, _pads, [rec]):
			dirty.merge(_pads.pixels_of(_pads.get_rec(u)))
			dirty.merge(next.pixels_of(next.get_rec(u)))
			_moved_pads.append(_pads.get_rec(u))
			_moved_pads.append(next.get_rec(u))
		_pads = next
		_runtime_ground_moved()
		_set_pad_road_cuts(uuid, {})
	_pad_mutex.unlock()
	return dirty


## Re-level the pads touching [param seeds] in [param next] (PadLevels.settle), and queue the ones
## whose level moved for their TerrainPad to re-seat its building. Call with _pad_mutex held.
func _settle_pad_levels(next: PadIndex, published: PadIndex, seeds: Array) -> Array[String]:
	var changed := PadLevels.settle(next, published, seeds, _pad_alt,
			1 << maxi(max_quadtree_depth, 0), radius * PI / 180.0, _village_beds)
	for u: String in changed:
		var pub: Dictionary = published.get_rec(u) if published != null else {}
		var cur: Dictionary = next.get_rec(u)
		if not pub.is_empty() and not cur.is_empty() and float(pub["z"]) != float(cur["z"]) \
				and not _pads_caught_up.has(u):
			_pads_caught_up.append(u)
	return changed


## Is a pad registered under [param uuid] (measured, in the index)? From any thread.
func has_pad(uuid: String) -> bool:
	var pads := _pad_index()
	return pads != null and not pads.get_rec(uuid).is_empty()


## The pads a chunk at (nside, ipix) must apply — its own HEALPix pixel and its
## eight neighbours, the same reach as GradeBed.gather_pieces. Read-only, and
## every record in it carries a settled `z`.
func pads_for_chunk(nside: int, ipix: int) -> Array:
	var pads := _pad_index()
	if pads == null or pads.is_empty() or not runtime_ground_applies(nside):
		return []
	return pads.gather(nside, ipix)


## The altitude [param rec] levels the ground to, or NAN while an elevation
## tile under it is unreadable. Pure — does not register anything, so the
## editor snap can ask before the pad exists.
func pad_altitude(rec: Dictionary) -> float:
	var uuid := str(rec.get("uuid", ""))
	if _pad_alt.has(uuid) and _pads != null \
			and PadBed.same_geometry(_pads.get_rec(uuid), rec):
		# The level the ground is drawn at: a larger touching pad's, if any (_settle_pad_levels).
		return float(_pads.get_rec(uuid)["z"])
	var stats := _pad_stats_if_readable(rec)
	return NAN if stats.is_empty() else float(stats["z"])


## How much height the talus of [param rec] has to absorb, or NAN when the
## altitude itself is unknown. TerrainPad warns on it in the inspector.
func pad_height_span(rec: Dictionary) -> float:
	var uuid := str(rec.get("uuid", ""))
	if _pad_alt.has(uuid) and _pads != null \
			and PadBed.same_geometry(_pads.get_rec(uuid), rec):
		return float((_pad_alt[uuid] as Dictionary)["span"])
	var stats := _pad_stats_if_readable(rec)
	return NAN if stats.is_empty() else float(stats["span"])


## The finest-level pixels a pad reaches — the chunks that draw and collide it.
func pad_pixels(rec: Dictionary) -> Dictionary:
	return _ensure_pads().pixels_of(rec)


## Retry the pads set aside for a missing tile. Returns the pixels whose chunks
## are now stale, so PlanetTerrain can rebuild them in one pass — the pad
## counterpart of retry_starved_grade_profiles().
##
## [param tiles] (export_nside pixels, the keys of [method starved_pad_tiles]): only what waits for one of
## them; everything when empty. A server knows every village of its planet, and nobody loads the tiles of
## those no player is near: a look at all 118 of tarsis_3 was 80-110 ms in one frame, every 2 s and at every
## frame a chunk waited to load — players stopped dead on their way through a village (prod, 2026-12-23).
func retry_starved_pads(tiles: Dictionary = {}) -> Dictionary:
	var dirty := {}
	var looked := {}
	# The village beds: on a worker (submit_village_bed), published by collect_village_beds, which
	# measures again the pads they reach — those caught up below included.
	for uuid: String in _beds_starved.keys():
		if not tiles.is_empty() and not tiles.has(int(_beds_wait_tile.get(uuid, -1))):
			continue
		if not _still_waiting_tile(_beds_wait_tile, uuid, looked):
			submit_village_bed(_beds_starved[uuid])
	for uuid: String in _pads_starved.keys():
		if not tiles.is_empty() and not tiles.has(int(_pads_wait_tile.get(uuid, -1))):
			continue
		if _still_waiting_tile(_pads_wait_tile, uuid, looked):
			continue
		var rec: Dictionary = _pads_starved[uuid]
		dirty.merge(register_pad(rec))
		if not _pads_starved.has(uuid):
			_pads_caught_up.append(uuid)
	return dirty


## The tiles (export_nside pixels) the starved pads and beds wait for, each once: what
## [method retry_starved_pads] can be asked about one at a time. -1 stands for those refused without a tile
## to name.
func starved_pad_tiles() -> Array[int]:
	var seen := {}
	for uuid: String in _beds_starved:
		seen[int(_beds_wait_tile.get(uuid, -1))] = true
	for uuid: String in _pads_starved:
		seen[int(_pads_wait_tile.get(uuid, -1))] = true
	var out: Array[int] = []
	out.assign(seen.keys())
	return out


## Those of [method starved_pad_tiles] whose pads or beds can reach the chunk ([param nside], [param ipix]):
## its own export tile and the ones round it (a village is far smaller than a tile), and -1. A chunk coarser
## than the export level holds many tiles: all of them then.
func starved_pad_tiles_near(nside: int, ipix: int) -> Array[int]:
	var waiting := starved_pad_tiles()
	if nside < export_nside or waiting.is_empty():
		return waiting
	var tile := ipix
	var ns := nside
	while ns > export_nside:
		tile >>= 2
		ns >>= 1
	var near := {-1: true, tile: true}
	for nb: int in HEALPix.get_neighbors_nest(export_nside, tile).values():
		near[nb] = true
	for nb: int in HEALPix.touching_across_faces(export_nside, tile):
		near[nb] = true
	return waiting.filter(func(t: int) -> bool: return near.has(t))


## The pads retry_starved_pads() gave an altitude since the last call, emptied by the call.
func take_caught_up_pads() -> Array[String]:
	var out := _pads_caught_up
	_pads_caught_up = []
	return out


## Are any pads still waiting for their elevation tiles?
func pads_incomplete() -> bool:
	return not _pads_starved.is_empty() or not _beds_starved.is_empty()


## {z, span} of [param rec], or {} when a tile under its footprint cannot be
## read. Every direction the median is taken over must resolve to a real tile:
## one that falls through to the flat global map would move the platform on one
## machine and not on the other.
func _pad_stats_if_readable(rec: Dictionary, missing_out: Array = []) -> Dictionary:
	return _pad_stats_on(rec, _village_beds, missing_out)


## The village beds as published now (an array never edited, only replaced: a worker may read it).
func village_beds_published() -> Array:
	return _village_beds


## What a worker measures of the pad [param rec] for PlanetTerrain.queue_terrain_pad: its stats over
## [param beds] ([method _pad_stats_on]), {} for a notch (authored floor) or when a tile is unreadable
## (register_pads then sets it aside to wait, as for any pad). Any thread.
func measure_pad_on(rec: Dictionary, beds: Array) -> Dictionary:
	var q := PadBed.quantise(rec)
	if PadBed.is_notch(q):
		return {}
	# The server's own measure, persisted with the building, is the one both sides level from: kept, unless
	# a village's ground reaches the pad (_pad_settled_of), which it may predate.
	var settled: Dictionary = rec.get("settled", {})
	if not settled.is_empty() and not VillageBed.reaches(beds, q, radius * PI / 180.0):
		return {}
	return _pad_stats_on(q, beds)


## [method _pad_stats_if_readable] on the village beds [param beds] instead of the published ones: any
## thread, given beds it may read (a published array is never edited, only replaced).
func _pad_stats_on(rec: Dictionary, beds: Array, missing_out: Array = []) -> Dictionary:
	var m_per_deg := radius * PI / 180.0
	var dirs := PadBed.sample_dirs(rec, m_per_deg)
	if dirs.is_empty():
		return {}
	var missing := _first_unreadable_tile(dirs)
	if missing >= 0:
		missing_out.append(missing)
		return {}
	return PadBed.quantise_stats(PadBed.pad_stats(rec, _pad_sampler_on(rec, beds), m_per_deg))


## Where a road must stop: the viaduct decks (bridges) AND the building pads it
## runs through, merged into one set of along-intervals for RoadCut.split.
##
## A pad cuts a road for the same reason a deck does. The ribbon is a slab laid
## ON the terrain, so over a levelled platform it sits its own thickness above
## it — and therefore above the building's floor, a strip of asphalt raised
## through the inside of the building (measured on tarsis_3: 10.8 cm, 3
## vertices of a path inside a cargo depot). A path does not run through a
## warehouse; it stops at the wall and resumes on the other side, which is what
## RoadCut.split already does for a bridge.
func road_exclusions_for_feature(fid: int) -> Array:
	# Swapped by the main thread (_set_pad_road_cuts) while the chunk builders read it: the
	# reference is taken under the lock, as for the pad index.
	_pad_mutex.lock()
	var pad_excl := _pad_road_excl
	_pad_mutex.unlock()
	var pads: Array = pad_excl.get(fid, [])
	var bridges := get_bridge_exclusions_for_feature(fid)
	if pads.is_empty():
		return bridges
	if bridges.is_empty():
		return pads
	return RoadCut.merge_intervals(bridges + pads)


## The along-intervals every registered pad covers, per road feature, merged —
## what road_exclusions_for_feature hands RoadCut.split. Kept up to date pad by
## pad (_set_pad_road_cuts); this full rebuild is the reference it must equal.
func _build_pad_road_exclusions(idx: PadIndex) -> Dictionary:
	var out := {}
	if idx == null or idx.is_empty():
		return out
	for rec: Dictionary in idx.all():
		var cuts := _pad_cuts_of(rec)
		for fid: int in cuts:
			if not out.has(fid):
				out[fid] = []
			(out[fid] as Array).append_array(cuts[fid])
	for fid: int in out:
		out[fid] = RoadCut.merge_intervals(out[fid])
	return out


## Pad [param uuid] now cuts its roads as [param rec] says ({} = it is gone):
## re-cut its own roads, then re-merge only the features its old or new cuts
## touch. The published table is replaced, never edited — the mesh workers read
## it while the main thread writes (call with _pad_mutex held).
func _set_pad_road_cuts(uuid: String, rec: Dictionary) -> void:
	_set_pads_road_cuts({uuid: rec})


## [method _set_pad_road_cuts] for many pads ({uuid: rec}, {} = it is gone), each feature re-merged once.
func _set_pads_road_cuts(recs: Dictionary) -> void:
	var touched := {}
	var boxes := {}  # road piece → its lon/lat box, for every pad of the batch (_pad_cuts_of)
	for uuid: String in recs:
		var rec: Dictionary = recs[uuid]
		for fid: int in _pad_road_cuts.get(uuid, {}):
			touched[fid] = true
		var cuts := _pad_cuts_of(rec, boxes) if not rec.is_empty() else {}
		for fid: int in cuts:
			touched[fid] = true
		if cuts.is_empty():
			_pad_road_cuts.erase(uuid)
		else:
			_pad_road_cuts[uuid] = cuts
	if touched.is_empty():
		return
	# Shallow copy: the untouched features keep their arrays, which nobody edits.
	var out := _pad_road_excl.duplicate()
	for fid: int in touched:
		var all: Array = []
		for u: String in _pad_road_cuts:
			all.append_array((_pad_road_cuts[u] as Dictionary).get(fid, []))
		if all.is_empty():
			out.erase(fid)
		else:
			out[fid] = RoadCut.merge_intervals(all)
	_pad_road_excl = out


## The lon/lat box of the line [param cl], or false when it crosses the antimeridian (no box then: walked).
static func _lonlat_box(cl: PackedVector2Array) -> Variant:
	var lo := cl[0]
	var hi := cl[0]
	for p: Vector2 in cl:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	if hi.x - lo.x > 180.0:
		return false
	return Rect2(lo, hi - lo)


## feature_id → Array[Vector2] of the along-intervals ONE pad's footprint covers,
## unmerged. {} without roads.
##
## [param boxes] (piece key → its lon/lat box), shared by the pads of one batch: a piece whose box, grown by
## what the pad can reach, does not hold the pad's centre is not walked. Pieces are kilometres long, and every
## pad of a village walked every segment of the pieces of its nine pixels: 90-135 ms for the pads a village
## bed lays (2026-12-05).
func _pad_cuts_of(rec: Dictionary, boxes: Dictionary = {}) -> Dictionary:
	var out := {}
	# has_roads() opens the pack if it is not open yet — the guard must not be
	# on _modifier_pack, which is still null the first time a pad registers.
	# A notch cuts no road: it lowers the ground, it does not stand on it.
	if PadBed.is_notch(rec) or not has_roads():
		return out
	var m_per_deg := radius * PI / 180.0
	var nside: int = 1 << maxi(max_quadtree_depth, 0)
	var ipix := HEALPix.vec2pix_nest(nside,
			HEALPix.lonlat2vec(float(rec["lon"]), float(rec["lat"])))
	var pix: Array = [ipix]
	for nb in HEALPix.get_neighbors_nest(nside, ipix).values():
		if int(nb) >= 0:
			pix.append(int(nb))
	var seen := {}
	var lon0 := float(rec["lon"])
	var lat0 := float(rec["lat"])
	var east_m_per_deg := maxf(PortableMath.cosine(deg_to_rad(clampf(lat0, -89.5, 89.5))), 1e-6) * m_per_deg
	for ip: int in pix:
		# Not a village's own roads: they run beside its buildings, by design. Cutting them into pieces
		# here, to skip them, was 20 ms a pad (3.3 s for a city's 166, 2026-11-05).
		for r: Dictionary in _pack_roads_for_chunk(nside, int(ip)):
			var cl: PackedVector2Array = r.get("centerline", PackedVector2Array())
			var cum: PackedFloat64Array = r.get("_cum_lengths", PackedFloat64Array())
			if cl.size() < 2 or cum.size() != cl.size():
				continue
			var fid := int(r.get("feature_id", -1))
			# The pack clips a feature per tile, so the same stretch can be
			# handed to us by several neighbours: key on the piece's start.
			var key := "%d_%.3f" % [fid, cum[0]]
			if seen.has(key):
				continue
			seen[key] = true
			var half_w := float(r.get("half_width_m", RoadTerrain.get_half_width_m(r)))
			# The reach road_exclusion itself works with: farther from the footprint's centre, no sample is in.
			var reach_m := Vector2(float(rec["hx"]), float(rec["hy"])).length() + PadSettings.ROAD_CUT_MARGIN_M \
					+ maxf(half_w, 0.0) + PadBed.ROAD_REJECT_SLACK_M + 1.0
			var box: Variant = boxes.get(key)
			if box == null:
				box = _lonlat_box(cl)
				boxes[key] = box
			if box is Rect2 and not (box as Rect2).grow_individual(reach_m / east_m_per_deg,
					reach_m / m_per_deg, reach_m / east_m_per_deg, reach_m / m_per_deg).has_point(Vector2(lon0, lat0)):
				continue
			var cuts := PadBed.road_exclusion(rec, cl, cum, m_per_deg, half_w)
			if cuts.is_empty():
				continue
			if not out.has(fid):
				out[fid] = []
			(out[fid] as Array).append_array(cuts)
	return out
