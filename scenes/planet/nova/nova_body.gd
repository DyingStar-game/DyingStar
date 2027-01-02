@tool
class_name NovaBody
extends RefCounted
## Nova for ONE body: its variants (found in the QGIS export), their settings through live
## inheritance, the ids the terrain bakes into its vertices, and the GPU data the ground shader reads.
##
## Variants. A variant is a biome_type plus the zone's DISCRETE (text) attributes — rock_type, clarity…
## Numeric attributes (density, depth) never split a biome into variants. Ids: 1 is the body's ground
## outside any zone ("_default"), then 2… in the sorted order of the variant keys found in the export, so an
## id only changes when the regions are re-exported, which already re-keys the chunk cache.
##
## Settings. Resolution walks variant → body biome → archetype → NovaSchema default (see chain_paths).
## Editing a ground setting rewrites a small parameter texture: no chunk is rebuilt.

const MEMORY := preload("res://scenes/planet/nova/nova_memory.gd")
## Root of every Nova file.
const ROOT := "res://nova"
## Key and file stem of the body's ground outside any zone.
const DEFAULT_KEY := "_default"
## Zone fields that are never a variant axis.
const NOT_AXES := ["name", "color_hex", "biome_type", "biome_index", "coverage", "polygon", "vertices", "lon", "lat"]
## Bump when what a chunk bakes for Nova changes (vertex channels, routing).
const BAKE_VERSION := 5
## Columns of the parameter texture, one RGBA float texel each (see terrain_biome.gdshader, nova_*).
## Column 27: the wetness over the body's sea (ground/wet_*).
const PARAM_COLUMNS := 28
## The ground shader with Nova's code compiled in (terrain_biome.gdshader leaves it out, for every other body).
const NOVA_SHADER := "res://assets/_universe/environment/terrain/terrain_biome_nova.gdshader"
## The micro-grain every ground can lay over itself close to the camera ("ground/grain_*", "ground/sparkle_*"),
## made by tools/nova/make_grain_texture.py: normal in R, G, brightness in B, height in A.
const GRAIN_TEXTURE := "res://assets/_universe/_shared/materials/mat_nova_grain/tex_nova_grain.png"
## The photographed rock the ground's slabs are drawn in (Nova ground/slab_*), the shore cliff wall's own.
const SLAB_ROCK_TEXTURE := "res://assets/_universe/environment/terrain/dm_rock_scans.png"
## The settings that name an albedo texture, and those that name a normal map: one array of each for all.
const ALBEDO_KEYS: Array[String] = ["ground/albedo_texture", "ground/layer2_albedo", "ground/layer3_albedo"]
const NORMAL_KEYS: Array[String] = ["ground/normal_texture", "ground/layer2_normal", "ground/layer3_normal"]
## And those that name an occlusion / roughness / height image (R, G, B).
const ORH_KEYS: Array[String] = ["ground/orh_texture", "ground/layer2_orh", "ground/layer3_orh"]
## Side of every layer of the texture arrays, pixels.
const TEX_SIZE := 1024
## Pack levels read by discover stop past this many tiles (tarsis_3: levels 1 to 16, about 60 ms).
const DISCOVER_MAX_TILES := 4096
## Bump when what _read_variants keeps per key changes (see zones_cache_path).
const ZONES_FORMAT := 1

## The body ("tarsis_3").
var planet_name := ""
## Variants, index = id - 1: {id, key, biome_type, attrs, slug, label}.
var variants: Array[Dictionary] = []
## The material Nova chunks use: the body's terrain material plus Nova uniforms.
var material: ShaderMaterial
## The planet's own sea level (PlanetData.water_level), set by the terrain that opens the body: the wet band's
## when the body's file does not set body/sea_level_m.
var planet_sea_level_m := 0.0

var _id_by_key: Dictionary = {}
var _profiles: Dictionary = {}  # path → NovaProfile, loaded or created on demand
## Guards _profiles: the scatter's models are read on a worker (PlanetTerrain) while the dock resolves.
var _profiles_mutex := Mutex.new()
## Variants already read from a pack in this process, by the pack's path, date and size: reading them is
## 0.4 s on tarsis_3, and the dock and the terrain both ask when a body opens.
static var _discovered: Dictionary = {}
## Held while a pack is read: the planet's preparation asks on its thread, the star map or a terrain on the main one.
static var _discovered_mutex := Mutex.new()
## Tiles a worker decodes at a time (_read_level).
const READ_BATCH := 64
## Variant id → [min, max, wavelength] of the relief its profile sets, read once on the main thread
## ([method fingerprint]); a variant that sets none is absent.
var _relief: Dictionary = {}
var _relief_read := false
## Variant id → the width of its transitions, metres (read with the reliefs).
var _transition: Dictionary = {}
var _transition_max := 0.0
var _spill_max := 0.0
var _own_meadow: Dictionary = {}  # ids of the meadows with a ground of their own (own_meadow)
var _own_forest: Dictionary = {}  # ids of the temperate forests with a ground of their own (own_forest)
## Variant id -> how much of the vertices' colour, the rock's, its ground is drawn with, 0 to 1 (0: its own tints are its
## colour). Read-only, from any thread, once [method fingerprint] ran.
var rock_share: Dictionary = {}
## Variant id → the biome's definition with that relief, made on first use by a chunk builder (any thread).
var _relief_biomes: Dictionary = {}
var _relief_mutex := Mutex.new()
## The thread making the texture arrays in the game (_refresh_textures_later), null when none.
var _textures_thread: Thread = null
## False while that thread reads the ground images' mean colours: what asks for a ground colour on pool workers
## (DmFineField) waits for it. Read by each of them, the images held all four workers of a small machine at once, each
## waiting for the main thread, which waited for a worker: the game froze for good (2026-12-17).
var means_ready := true
## The ground's images whose means were read, kept: a mean is known by its texture's instance.
var _mean_textures: Array[Texture2D] = []
## The pack the variants were read from ([method ModifierPack.get_path]), "" without any: a body kept from one scene to
## the next stands while the planet's pack is the same (PlanetTerrain._nova_setup).
var read_from := ""
## What the chunks lay (NovaScatter.layer_descs), kept for the terrains to come; null until read. Main thread.
var _scatter_descs: Variant = null
## The thread reading it, null when none runs.
var _scatter_thread: Thread = null
## Who waits for that reading: Callables taking the descs.
var _scatter_waiting: Array[Callable] = []
## Bumped by each reading: an older one's answer is dropped.
var _scatter_gen := 0
## The terrain that draws it (WeakRef), and whether what it lays was let go, the camera on another body (nova_memory.gd).
var drawn_by: WeakRef = null
var scatter_gone := false
## The texture arrays asked for (_refresh_textures_later) are not on the material yet: the ground is drawn
## without its textures meanwhile.
var _textures_pending := false
var _params_img: Image
var _params_tex: ImageTexture
var _albedo_paths := PackedStringArray()
var _normal_paths := PackedStringArray()
var _orh_paths := PackedStringArray()
## Variant id → its ground_look, read once (cleared by refresh_ground); guarded: the scatter reads it on a worker.
var _looks: Dictionary = {}
var _looks_mutex := Mutex.new()
## Mean colour of a texture, linear (an albedo) or raw (a data image), by "instance id|srgb" (texture_mean).
static var _means: Dictionary = {}
static var _means_mutex := Mutex.new()

## The ground shader's constants the ground's look is read with (terrain_biome.gdshaderinc, NOVA_*): the tiling
## grid, the occlusion's weight, where the close-up tile shows (in times its own length), the patches' rim.
const WRAP := 8192.0
const AO_WEIGHT := 0.85
const DETAIL_NEAR := 5.0
const DETAIL_FAR := 18.0
const PATCH_RIM := 0.07
## Cells a side a texture is brought down to before its mean is taken (texture_mean).
const MEAN_SIDE := 32
## Points a side a height image is read at (_height_samples).
const HEIGHT_SAMPLES := 16


# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------

## Folder of a body's files.
static func body_dir(body: String) -> String:
	return ROOT.path_join("bodies").path_join(body)


## The file whose existence turns Nova on for [param body].
static func enable_path(body: String) -> String:
	return body_dir(body).path_join(DEFAULT_KEY + ".tres")


## True when [param body] has Nova data (its terrain then uses it).
static func is_enabled_for(body: String) -> bool:
	return body != "" and ResourceLoader.exists(enable_path(body))


## Archetype file of a biome type ("_default" for the ground outside zones).
static func archetype_path(biome_type: String) -> String:
	return ROOT.path_join("archetypes").path_join(_file_stem(biome_type) + ".tres")


## The body's own file of a biome type.
static func body_biome_path(body: String, biome_type: String) -> String:
	return body_dir(body).path_join(_file_stem(biome_type) + ".tres")


## The file of [param variant] on [param body]; the body biome file when the variant has no attribute.
static func variant_path(body: String, variant: Dictionary) -> String:
	if variant.key == DEFAULT_KEY:
		return enable_path(body)
	if str(variant.slug) == "":
		return body_biome_path(body, variant.biome_type)
	return body_dir(body).path_join(_file_stem(variant.biome_type)).path_join(str(variant.slug) + ".tres")


## Files that set [param variant]'s values, most specific first.
static func chain_paths(body: String, variant: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	if variant.key == DEFAULT_KEY:
		out.append(enable_path(body))
		out.append(archetype_path(DEFAULT_KEY))
		return out
	var vp := variant_path(body, variant)
	out.append(vp)
	var bp := body_biome_path(body, variant.biome_type)
	if bp != vp:
		out.append(bp)
	out.append(archetype_path(variant.biome_type))
	return out


static func _file_stem(s: String) -> String:
	return "_none" if s == "" else s.validate_filename()


# ---------------------------------------------------------------------------
# Variants
# ---------------------------------------------------------------------------

## The discrete attributes of a populate zone: text fields that are not identity or geometry.
static func attrs_of(zone: Dictionary) -> Dictionary:
	var out := {}
	for k in zone.keys():
		var ks := str(k)
		if ks.begins_with("_") or NOT_AXES.has(ks):
			continue
		if typeof(zone[k]) == TYPE_STRING and str(zone[k]) != "":
			out[ks] = str(zone[k])
	return out


## Variant key of a zone: "outcrop-plateau|clarity=milky|rock_type=corundum_red".
static func zone_key(zone: Dictionary) -> String:
	if zone.is_empty():
		return DEFAULT_KEY
	var attrs := attrs_of(zone)
	var names := attrs.keys()
	names.sort()
	var key := str(zone.get("biome_type", ""))
	for n in names:
		key += "|%s=%s" % [n, attrs[n]]
	return key


## File-name slug of a variant's attributes: "clarity-milky__rock_type-corundum_red".
static func slug_of(attrs: Dictionary) -> String:
	var names := attrs.keys()
	names.sort()
	var parts := PackedStringArray()
	for n in names:
		parts.append(("%s-%s" % [n, attrs[n]]).validate_filename())
	return "__".join(parts)


## Every variant found in a modifier pack, sorted by key, the "_default" ground first. Ids are 1-based
## positions. The coarse levels are read: the coarsest alone is not enough, a small zone can vanish from it.
## Of a streamed pack, the levels that arrive whole (its floor: every client and the server hold the same);
## of a pack on disk, the levels until one holds more than [constant DISCOVER_MAX_TILES] tiles. A null
## pack (no tile service) gives the "_default" ground alone.
static func discover(pack: ModifierPack) -> Array[Dictionary]:
	var known := pack.get_path() if pack != null else ""
	_discovered_mutex.lock()
	if not _discovered.has(known):
		_discovered[known] = _read_variants(pack)
	var out: Array[Dictionary] = []
	for v: Dictionary in _discovered[known]:
		out.append(v.duplicate(true))
	_discovered_mutex.unlock()
	return out


static func _read_variants(pack: ModifierPack) -> Array[Dictionary]:
	var keys: Dictionary = {}
	var cache := zones_cache_path(pack)
	var cached: Variant = read_zones(cache) if cache != "" else null
	if cached != null:
		keys = cached
	elif pack != null:
		var complete := true
		var floor_max := (pack as RemoteModifierPack).source.floor_nside_max if pack is RemoteModifierPack else 0
		for level in pack.get_levels():
			if floor_max > 0 and int(level) > floor_max:
				break
			var tiles := pack.get_tile_ipix(int(level))
			if floor_max == 0 and tiles.size() > DISCOVER_MAX_TILES and not keys.is_empty():
				break
			complete = _read_level(pack, int(level), tiles, keys) and complete
		if cache != "" and complete:
			write_zones(cache, keys)
	var sorted := keys.keys()
	sorted.sort()
	var out: Array[Dictionary] = [_variant(1, DEFAULT_KEY, {})]
	for k in sorted:
		out.append(_variant(out.size() + 1, k, keys[k]))
	return out


## Adds to [param keys] the zones of the [param tiles] of one level, each key's first one in the tiles' order. False
## when a tile could not be read. Decoded on the workers, a batch each: one tile after the other, tarsis_3's 4 092
## were 6.4 s of the first launch (2026-12-17).
static func _read_level(pack: ModifierPack, level: int, tiles: PackedInt64Array, keys: Dictionary) -> bool:
	@warning_ignore("integer_division")
	var batches := (tiles.size() + READ_BATCH - 1) / READ_BATCH
	var found: Array = []  # per batch: [its zones by key, all its tiles read]; a worker writes its own alone
	for i in batches:
		found.append([{}, true])
	var read := func(i: int) -> void:
		for at in range(i * READ_BATCH, mini((i + 1) * READ_BATCH, tiles.size())):
			var bytes := pack.read_tile(level, tiles[at])
			if bytes.is_empty():
				found[i][1] = false
			for zone: Dictionary in pack.decode_tile(bytes, 0.0, ModifierPack.MASK_POPULATE).get("populate_zones", []):
				var k := zone_key(zone)
				if not (found[i][0] as Dictionary).has(k):
					found[i][0][k] = zone
	if batches > 1:
		PerfTasks.wait_group(PerfTasks.add_group_task("nova:read_zones", read, batches), "nova_body")
	elif batches == 1:
		read.call(0)
	var complete := true
	for batch: Array in found:
		complete = complete and batch[1]
		for k: String in batch[0]:
			if not keys.has(k):
				keys[k] = batch[0][k]
	return complete


## Where the zones a streamed pack's floor holds are kept once read, beside its tiles: decoding the 3890 tiles
## of tarsis_3's floor again was 2.5 s on the main thread at every arrival on the planet (2026-11-24). A
## version is immutable, and its folder goes with it when the version changes. "" for a pack on disk.
static func zones_cache_path(pack: ModifierPack) -> String:
	if not pack is RemoteModifierPack:
		return ""
	var src: RemoteTileSource = (pack as RemoteModifierPack).source
	if src == null or src.floor_nside_max <= 0 or src.version == "":
		return ""
	# Not .bin: the tile cache's eviction counts every .bin of the folder as a tile.
	return "%s%s/%s/nova_zones.var" % [src.cache_root, src.planet, src.version]


## The zones written at [param path] (zone key -> zone), or null when there are none or they are not of
## this format.
static func read_zones(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var held: Variant = bytes_to_var(FileAccess.get_file_as_bytes(path))
	if not held is Dictionary or int((held as Dictionary).get("format", 0)) != ZONES_FORMAT \
			or not (held as Dictionary).get("zones") is Dictionary:
		return null
	return (held as Dictionary)["zones"]


static func write_zones(path: String, zones: Dictionary) -> void:
	AtomicFile.write_buffer(path, var_to_bytes({"format": ZONES_FORMAT, "zones": zones}))


static func _variant(id: int, key: String, zone: Dictionary) -> Dictionary:
	if key == DEFAULT_KEY:
		return {"id": id, "key": key, "biome_type": "", "attrs": {}, "slug": "", "label": "Sol hors zone"}
	var attrs := attrs_of(zone)
	var bt := str(zone.get("biome_type", ""))
	# What tells the variants of a biome apart comes first, the rock before the rest: "corundum red, milky".
	var names := attrs.keys()
	names.sort()
	if names.has("rock_type"):
		names.erase("rock_type")
		names.push_front("rock_type")
	var vals := PackedStringArray()
	for n in names:
		vals.append(str(attrs[n]).replace("_", " "))
	var label := bt if bt != "" else "(zone sans biome)"
	if not vals.is_empty():
		label = "%s — %s" % [", ".join(vals), label]
	return {"id": id, "key": key, "biome_type": bt, "attrs": attrs, "slug": slug_of(attrs), "label": label}


## The modifier pack of [param body] ("tarsis_3"): streamed from the tile service, as the terrain reads it
## (RemoteModifierPack). Null when no service serves it.
static func pack_for(body: String) -> ModifierPack:
	return RemoteModifierPack.shared_for(body)


## A body with the variants of its modifier pack.
static func open_body(body: String) -> NovaBody:
	var b := NovaBody.new()
	b.planet_name = body
	var pack := pack_for(body)
	b.variants = discover(pack)
	for v in b.variants:
		b._id_by_key[v.key] = v.id
	b.read_from = pack.get_path() if pack != null else ""
	return b


## Id baked for a vertex whose first zone is [param zone] (empty = no zone). Thread-safe (read-only).
func variant_id_for_zone(zone: Dictionary) -> int:
	return int(_id_by_key.get(zone_key(zone), 1))


## The variant of id [param id] ({} when out of range).
func variant(id: int) -> Dictionary:
	return variants[id - 1] if id >= 1 and id <= variants.size() else {}


## The rock (rocks.json slug) of variant [param id]'s ground, "" when it has none: its rock_type, or
## [param default_rock] for the ground outside any zone. The one answer for the ground's tint at a
## frontier, the scattered rocks' colour and the dock's map.
func rock_of(id: int, default_rock := "") -> String:
	var v := variant(id)
	if v.is_empty():
		return ""
	return default_rock if v.key == DEFAULT_KEY else str((v.attrs as Dictionary).get("rock_type", ""))


## What the chunk cache folds into its key: the variant ids, how they are baked, and the settings a chunk
## bakes into its mesh (relief, transition width, whose colour a frontier's vertices take). Main thread, before any chunk
## is built: it reads the settings the builders will ask for from their threads.
func fingerprint() -> String:
	var keys := PackedStringArray()
	for v in variants:
		keys.append(v.key)
	_read_baked()
	for id: int in _relief:
		keys.append("relief %d %s" % [id, _relief[id]])
	for id: int in _transition:
		keys.append("transition %d %s, rock %s" % [id, _transition[id], rock_share[id]])
	for id: int in _own_meadow:
		keys.append("meadow %d" % id)
	for id: int in _own_forest:
		keys.append("forest %d" % id)
	# PlanetChunk leaves the wetlands' sheet of water out of its coarse chunks (SHALLOW_WATER_MIN_NSIDE).
	if variants.any(func(v: Dictionary) -> bool: return str(v.key).begins_with("wetland-")):
		keys.append("wetland far")
	return ("v%d|%s" % [BAKE_VERSION, "\n".join(keys)]).md5_text().substr(0, 12)


func _read_baked() -> void:
	_relief.clear()
	_transition.clear()
	_own_meadow.clear()
	_own_forest.clear()
	_transition_max = 0.0
	_spill_max = 0.0
	rock_share.clear()
	for v in variants:
		var low := float(resolve(v.id, "ground/relief_min_m"))
		var high := float(resolve(v.id, "ground/relief_max_m"))
		if high > low:
			_relief[v.id] = [low, high, float(resolve(v.id, "ground/relief_wavelength_m"))]
			var far: Color = resolve(v.id, "ground/far_color")
			if far.r + far.g + far.b > 0.0:
				(_relief[v.id] as Array).append(far)
		_transition[v.id] = float(resolve(v.id, "ground/transition_m"))
		_transition_max = maxf(_transition_max, _transition[v.id])
		for slot in range(1, NovaSchema.SCATTER_SLOTS + 1):
			if bool(resolve(v.id, NovaSchema.scatter_key(slot, "enabled"))):
				_spill_max = maxf(_spill_max, float(resolve(v.id, NovaSchema.scatter_key(slot, "spill_m"))))
		if str(v.key).begins_with(MeadowSteppeMeadowTerrain.BIOME_TYPE) and str(resolve(v.id, "ground/albedo_texture")) != "":
			_own_meadow[v.id] = true
		if str(v.key).begins_with(ForestTemperateForestTerrain.BIOME_TYPE) and str(resolve(v.id, "ground/albedo_texture")) != "":
			_own_forest[v.id] = true
		rock_share[v.id] = 1.0 if bool(resolve(v.id, "ground/corundum")) else 1.0 - float(resolve(v.id, "ground/own_color"))
	_relief_read = true


## Whether the meadow of [param zone] wears a ground of its own, set in Nova: a chunk then leaves out the game's meadow
## ground (PlanetChunk's yellow grass surface), which would lie over it. Thread-safe once [method fingerprint] ran.
func own_meadow(zone: Dictionary) -> bool:
	return _own_meadow.has(variant_id_for_zone(zone))


## The same for the temperate forest of [param zone]: a chunk then leaves out the game's leaf-litter surface, whose
## whole quads drew it as dark diamonds from orbit.
func own_forest(zone: Dictionary) -> bool:
	return _own_forest.has(variant_id_for_zone(zone))


## How wide the ground of variant [param id] blends into its neighbours, metres (0 before
## [method fingerprint] ran). Thread-safe (read-only).
func transition_m(id: int) -> float:
	return float(_transition.get(id, 0.0))


## The widest transition of the body's variants, metres.
func max_transition_m() -> float:
	return _transition_max


## The farthest an object of one of the body's variants can stand from its frontier, metres.
func max_spill_m() -> float:
	return maxf(_transition_max, _spill_max)


## The definition whose relief [param zone]'s ground follows: [param bd] (its biome's), or a copy of it
## with the relief the zone's variant sets in Nova. One copy per variant, so the chunk builders can tell
## two reliefs of one biome apart by the definition they hold. Thread-safe once [method fingerprint] ran.
func relief_biome(zone: Dictionary, bd: BiomeDefinition) -> BiomeDefinition:
	if bd == null or not _relief_read:
		return bd
	var id := variant_id_for_zone(zone)
	if not _relief.has(id):
		return bd
	_relief_mutex.lock()
	var custom: BiomeDefinition = _relief_biomes.get(id)
	if custom == null:
		var rel: Array = _relief[id]
		custom = bd.duplicate()
		custom.relief_min_m = rel[0]
		custom.relief_max_m = rel[1]
		if float(rel[2]) > 0.0:
			custom.relief_wavelength_m = rel[2]
		if rel.size() > 3:
			custom.color = rel[3]  # ground/far_color
		_relief_biomes[id] = custom
	_relief_mutex.unlock()
	return custom


# ---------------------------------------------------------------------------
# Settings (live inheritance)
# ---------------------------------------------------------------------------

## The profile stored at [param path], or null when the file does not exist (and was not created here).
func profile_at(path: String) -> NovaProfile:
	_profiles_mutex.lock()
	if not _profiles.has(path):
		var p: NovaProfile = null
		if ResourceLoader.exists(path):
			p = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE) as NovaProfile
		_profiles[path] = p  # null too: a missing file is asked for once, not at every resolve
	var found: NovaProfile = _profiles[path]
	_profiles_mutex.unlock()
	return found


## The profile at [param path], created in memory when missing (saved by save_profile).
func profile_for_edit(path: String) -> NovaProfile:
	var p := profile_at(path)
	if p == null:
		p = NovaProfile.new()
		_profiles_mutex.lock()
		_profiles[path] = p
		_profiles_mutex.unlock()
	return p


## Writes the profile at [param path] to disk (creating its folder).
func save_profile(path: String) -> Error:
	var p := profile_at(path)
	if p == null:
		return ERR_DOES_NOT_EXIST
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	return ResourceSaver.save(p, path)


## Resolved value of [param key] for variant [param id]. A body setting ("body/…") is the same for every
## variant: the body's "_default" file, else the default.
func resolve(id: int, key: String) -> Variant:
	var path := origin_of(id, key)
	return profile_at(path).own(key) if path != "" else NovaSchema.default_of(key)


## Does the body's own file set its sea level (body/sea_level_m)? Then it replaces PlanetData.water_level for the
## session (PlanetTerrain._nova_setup); else the planet's level is the sea's and the wet band's.
func sets_sea_level() -> bool:
	return origin_of(1, "body/sea_level_m") != ""


## The sea level the ground is wetted at (m over the radius): the body's body/sea_level_m when it sets it, else
## the planet's ([member planet_sea_level_m]).
func sea_level_m() -> float:
	return float(resolve(1, "body/sea_level_m")) if sets_sea_level() else planet_sea_level_m


## The shore profile's settings the body's own file sets (NovaSchema.SHORE_KEYS): PlanetData property → value, the
## percentages turned into tan. The others stay the planet's (PlanetData.shore_*).
func shore_overrides() -> Dictionary:
	var out := {}
	for key: String in NovaSchema.SHORE_KEYS:
		if origin_of(1, key) == "":
			continue
		var prop: String = NovaSchema.SHORE_KEYS[key]
		var v: Variant = resolve(1, key)
		out[prop] = float(v) / 100.0 if key.ends_with("_pct") else v
	return out


## The material (or shader) the body's level sea is drawn with, near or from afar ([param far]): body/sea_material,
## body/sea_material_far; "" = the planet's own (PlanetData.sea_surface_material).
func sea_material_path(far := false) -> String:
	return str(resolve(1, "body/sea_material_far" if far else "body/sea_material"))


## Where [param key] of variant [param id] comes from: the file that sets it, or "" for the default.
func origin_of(id: int, key: String) -> String:
	if key.begins_with("body/"):
		var bp := enable_path(planet_name)
		var own := profile_at(bp)
		return bp if own != null and own.has_own(key) else ""
	var v := variant(id)
	if v.is_empty():
		return ""
	for path in chain_paths(planet_name, v):
		var p := profile_at(path)
		if p != null and p.has_own(key):
			return path
	return ""


# ---------------------------------------------------------------------------
# The ground's look (what the ground fringe, the blown dust and the rocks' foot copy)
# ---------------------------------------------------------------------------

## What the ground of variant [param id] is drawn with, read from the settings refresh_ground hands the ground
## shader: {} when the variant names no albedo texture (its ground then keeps the terrain's own look, the detail
## layer of terrain_biome). Else {id, layers, fine_scale, fine_near, fine_far, strength, contrast, macro_strength,
## macro_scale}. [code]layers[/code]: the ground's material first, then its second and third when they load and
## cover a share, each {tex, orh (null without one), scale (per metre, snapped like the shader's), share,
## patch_scale, offset (the noise offset of its patches: 0 for the second, 1 for the third), gain}. The close-up
## tile (fine_*) is the first material's only, as in the shader. Thread-safe.
func ground_look(id: int) -> Dictionary:
	_looks_mutex.lock()
	var known: Variant = _looks.get(id)
	_looks_mutex.unlock()
	if known != null:
		return known
	var look := _read_look(id)
	_looks_mutex.lock()
	_looks[id] = look
	_looks_mutex.unlock()
	return look


func _read_look(id: int) -> Dictionary:
	var base := _texture_at(id, "ground/albedo_texture")
	# A corundum plateau's rock (corundum_rock.gdshaderinc) reads no texture of the ground's: nothing to copy at a foot.
	if base == null or (corundum_look(id).c0 as Color).a > 0.0:
		return {}
	# albedo_layer / orh_layer: where the ground shader's arrays hold these images (refresh_ground's rows),
	# -1 when they do not (no arrays made, an image that does not load).
	var layers: Array = [{"tex": base, "orh": _texture_at(id, "ground/orh_texture"),
			"albedo_layer": _albedo_paths.find(str(resolve(id, "ground/albedo_texture"))),
			"orh_layer": _orh_paths.find(str(resolve(id, "ground/orh_texture"))),
			"scale": snap_scale(1.0 / maxf(float(resolve(id, "ground/tile_m")), 0.01)), "share": 1.0,
			"patch_scale": 0.0, "offset": -1, "gain": float(resolve(id, "ground/texture_gain")),
			"tint": _colour_of(resolve(id, "ground/tint"))}]
	for k in 2:
		var key := "ground/layer%d_" % (k + 2)
		var tex := _texture_at(id, key + "albedo")
		var share := float(resolve(id, key + "share"))
		if tex == null or share <= 0.0:
			continue
		layers.append({"tex": tex, "orh": _texture_at(id, key + "orh"),
				"albedo_layer": _albedo_paths.find(str(resolve(id, key + "albedo"))),
				"orh_layer": _orh_paths.find(str(resolve(id, key + "orh"))),
				"scale": snap_scale(1.0 / maxf(float(resolve(id, key + "tile_m")), 0.01)), "share": share,
				"patch_scale": snap_scale(1.0 / maxf(float(resolve(id, key + "patch_m")), 1.0)), "offset": k,
				"gain": float(resolve(id, key + "gain")), "tint": _colour_of(resolve(id, key + "tint"))})
	var fine_tile := float(resolve(id, "ground/detail_tile_m"))
	return {
		"id": id,
		"layers": layers,
		"fine_scale": snap_scale(1.0 / maxf(fine_tile, 0.05)) if fine_tile > 0.0 else 0.0,
		"fine_near": fine_tile * DETAIL_NEAR,
		"fine_far": fine_tile * DETAIL_FAR,
		"strength": float(resolve(id, "ground/texture_strength")),
		"contrast": float(resolve(id, "ground/texture_contrast")),
		"own_color": float(resolve(id, "ground/own_color")),
		"macro_strength": float(resolve(id, "ground/macro_strength")),
		"macro_scale": snap_scale(1.0 / maxf(float(resolve(id, "ground/macro_size_m")), 1.0)),
	}


## Dying Cliffs: the slabs of variant [param id]'s ground near a shore cliff, one rule for every rock. prm: size,
## joints, veins, gloss (Vector4, 0 size = none); c0..c2: the ground/shore_slab_tint* drawn toward the rock's hue
## (rock_hue_mod); mod: that pull, for the cliff's wall (white = none, as on white corundum); tint: the rock's own
## colour the wall's hues are mixed with (rock_wall_tint: its chroma in rgb, the share in a; 0 share = none).
func shore_look(id: int) -> Dictionary:
	var mod := rock_hue_mod(rock_of(id), float(resolve(id, "ground/shore_rock_hue")))
	var out := {"prm": Vector4(float(resolve(id, "ground/shore_slab_m")), float(resolve(id, "ground/shore_slab_joint_m")),
			float(resolve(id, "ground/shore_slab_vein")), float(resolve(id, "ground/shore_slab_gloss"))), "mod": mod,
			"tint": rock_wall_tint(rock_of(id), float(resolve(id, "ground/shore_wall_rock_tint")))}
	for k in 3:
		var t := _colour_of(resolve(id, "ground/shore_slab_tint%d" % (k + 1)))
		out["c%d" % k] = Color(minf(t.r * mod.r, 1.0), minf(t.g * mod.g, 1.0), minf(t.b * mod.b, 1.0))
	return out


## The corundum rock of variant [param id]'s ground (corundum_rock.gdshaderinc): c0 its light tint and how much of this
## look there is (0 = none: a rock without colours, or ground/corundum 0), c1 its dark tint and the gloss, c2 its core's
## and the veins, all from rocks.json, linear; clarity: how deep the eye reads into it.
func corundum_look(id: int) -> Dictionary:
	var pair := RockCatalogue.colors_of(rock_of(id))
	if pair.size() < 2 or not bool(resolve(id, "ground/corundum")):
		return {"c0": Color(0, 0, 0, 0), "c1": Color(0, 0, 0, 0), "c2": Color(0, 0, 0, 0), "clarity": 0.0}
	var core := RockCatalogue.core_colors_of(rock_of(id))
	var c0 := (pair[0] as Color).srgb_to_linear()
	var c1 := (pair[1] as Color).srgb_to_linear()
	var c2 := (core[1] as Color).srgb_to_linear() if core.size() >= 2 else c1
	c0.a = 1.0
	c1.a = float(resolve(id, "ground/corundum_gloss"))
	c2.a = float(resolve(id, "ground/corundum_vein"))
	return {"c0": c0, "c1": c1, "c2": c2, "clarity": float(resolve(id, "ground/corundum_clarity"))}


## The rock this pull is measured from: its hue changes nothing.
const NEUTRAL_ROCK := "corundum_white"


## How much a rock's colour (rocks.json, the mean of its light and dark tints) pulls a colour set for white rock, by
## [param share] (0..1): its hue, each channel over the luminance raised to the share and kept within 0.6..1.4, then
## made of luminance 1; times its lightness against white corundum's, raised to a third of the share (a dark rock gives
## darker colours, no lower than 0.45). White for white corundum, a rock without colours, or share 0.
static func rock_hue_mod(slug: String, share: float) -> Color:
	var cs := RockCatalogue.colors_of(slug)
	var ref := RockCatalogue.colors_of(NEUTRAL_ROCK)
	if cs.size() < 2 or ref.size() < 2 or share <= 0.0 or slug == NEUTRAL_ROCK:
		return Color.WHITE
	var m: Color = (cs[0] as Color).lerp(cs[1], 0.5)
	var w: Color = (ref[0] as Color).lerp(ref[1], 0.5)
	var lum := 0.2126 * m.r + 0.7152 * m.g + 0.0722 * m.b
	var lum_w := 0.2126 * w.r + 0.7152 * w.g + 0.0722 * w.b
	if lum < 1e-4 or lum_w < 1e-4:
		return Color.WHITE
	var k := Vector3(m.r, m.g, m.b) / lum
	k = Vector3(clampf(pow(k.x, share), 0.6, 1.4), clampf(pow(k.y, share), 0.6, 1.4), clampf(pow(k.z, share), 0.6, 1.4))
	k /= 0.2126 * k.x + 0.7152 * k.y + 0.0722 * k.z
	var light := clampf(pow(lum / lum_w, share / 3.0), 0.45, 1.0)
	return Color(k.x * light, k.y * light, k.z * light)


## The colour of a rock the shore cliff's wall hues are mixed with, by [param share] (0..1), in rgb, the share in a:
## its chroma (rocks.json, the mean of its light and dark tints, each channel over the luminance raised to
## ROCK_TINT_POWER and kept within 0.5..1.6, then of luminance 1), times its lightness against ROCK_TINT_MID_LUM to the
## power 0.4 (within 0.8..1.25). A wall hue h becomes mix(h, lum(h) × that colour, share): the stone keeps about its
## lightness and takes the rock's colour (a multiplication alone never made a red wall green). Share 0 for white
## corundum (the first site's look), a rock without colours or share 0.
static func rock_wall_tint(slug: String, share: float) -> Color:
	var cs := RockCatalogue.colors_of(slug)
	if cs.size() < 2 or share <= 0.0 or slug == NEUTRAL_ROCK:
		return Color(1.0, 1.0, 1.0, 0.0)
	var m: Color = (cs[0] as Color).lerp(cs[1], 0.5)
	var lum := 0.2126 * m.r + 0.7152 * m.g + 0.0722 * m.b
	if lum < 1e-4:
		return Color(1.0, 1.0, 1.0, 0.0)
	var k := Vector3(m.r, m.g, m.b) / lum
	k = Vector3(clampf(pow(k.x, ROCK_TINT_POWER), 0.5, 1.6), clampf(pow(k.y, ROCK_TINT_POWER), 0.5, 1.6),
			clampf(pow(k.z, ROCK_TINT_POWER), 0.5, 1.6))
	k /= 0.2126 * k.x + 0.7152 * k.y + 0.0722 * k.z
	# A light rock lightens the stone a little, a dark one darkens it (yellow and pink corundum read brown otherwise).
	k *= clampf(pow(lum / ROCK_TINT_MID_LUM, 0.4), 0.8, 1.25)
	return Color(k.x, k.y, k.z, share)


## How much rock_wall_tint sharpens a rock's chroma (its tints are pale averaged: the light and the dark one).
const ROCK_TINT_POWER := 2.0
## The rock lightness that leaves the stone's own (rock_wall_tint).
const ROCK_TINT_MID_LUM := 0.5


## A tint setting as a Color: white when it is not one (an older file, a default).
static func _colour_of(v: Variant) -> Color:
	return v if v is Color else Color.WHITE


## The texture variant [param id] names at [param key], null when it names none or the file is gone (the ground
## shader then leaves that material out: refresh_ground finds no layer for it).
func _texture_at(id: int, key: String) -> Texture2D:
	var path := str(resolve(id, key))
	return load(path) as Texture2D if path != "" and ResourceLoader.exists(path) else null


## The colour the ground shader starts from for the vertex colour [param vertex]: mix(base_color, COLOR,
## vertex_color_strength) × albedo_multiplier, read off the body's material (the terrain's defaults without one).
func biome_tint(vertex: Color) -> Color:
	var base := Color(0.45, 0.35, 0.25)
	var strength := 1.0
	var mult := 0.4
	if material != null:
		var b: Variant = material.get_shader_parameter(&"base_color")
		var s: Variant = material.get_shader_parameter(&"vertex_color_strength")
		var m: Variant = material.get_shader_parameter(&"albedo_multiplier")
		base = b if b is Color else base
		strength = float(s) if s != null else strength
		mult = float(m) if m != null else mult
	# base_color is a source_color uniform (decoded); the vertex colour is read as it is.
	var c := base.srgb_to_linear().lerp(vertex, clampf(strength, 0.0, 1.0))
	return Color(c.r * mult, c.g * mult, c.b * mult)


## How much of each of [param look]'s layers covers the ground at [param pos] (a point of the ground in the
## body's frame, metres), as the ground shader lays its patches there: the same noise, at the same place (its
## texture position is the body's frame wrapped every WRAP metres), the same rim. Without a position, the share
## each covers on the whole. The shader also lets a patch fill the hollows of the ground's own image first,
## which is not known here: near a rim the answer may be the other side's.
static func layer_weights(look: Dictionary, pos: Variant = null) -> PackedFloat32Array:
	var layers: Array = look.get("layers", [])
	var w := PackedFloat32Array()
	w.resize(layers.size())
	if w.is_empty():
		return w
	w[0] = 1.0
	var where := patch_where(look, pos) if pos is Vector3 else Vector2(-1.0, -1.0)
	# The first material's heights: a patch fills its hollows first (the shader's (0.5 - height) * 0.35).
	var heights := _height_samples(layers[0].get("orh"))
	for i in range(1, layers.size()):
		var l: Dictionary = layers[i]
		var share := clampf(float(l.share), 0.0, 1.0)
		var over := share
		if pos is Vector3:
			var wh := where.x if i == 1 else where.y
			over = 0.0
			for h in heights:
				over += smoothstep(1.0 - share - PATCH_RIM, 1.0 - share + PATCH_RIM, wh + (0.5 - h) * 0.35)
			over /= heights.size()
		# Laid one over the other, as the shader mixes them: what lies under keeps the rest.
		for j in i:
			w[j] *= 1.0 - over
		w[i] = over
	return w


## The patch noise of [param look]'s second and third layers (x, y; -1 for a layer it does not have) at
## [param pos] (the body's frame, metres), stretched and clamped as the ground shader has it before it adds the
## first material's height: the fringe shader finishes the rule pixel by pixel (blend_nova_where).
static func patch_where(look: Dictionary, pos: Vector3) -> Vector2:
	var layers: Array = look.get("layers", [])
	var out := Vector2(-1.0, -1.0)
	var p := wrapped(pos)
	for i in range(1, mini(layers.size(), 3)):
		var l: Dictionary = layers[i]
		var sp := float(l.patch_scale)
		var off := Vector3(17.0, 31.0, 5.0) * float(l.offset)
		var where := noise(p * sp + off, WRAP * sp) * 0.65 + noise(p * sp * 2.0 + off, WRAP * sp * 2.0) * 0.35
		out[i - 1] = clampf((where - 0.5) * 1.8 + 0.5, 0.0, 1.0)
	return out


## Heights (the blue of an occlusion / roughness / height image) at HEIGHT_SAMPLES² points of [param orh], read
## once: their spread is what lets a patch fill the hollows first. [0.5] without an image, or one that cannot be
## read (the shader then takes the texel's brightness: its mean is close enough). Any thread.
static func _height_samples(orh: Texture2D) -> PackedFloat32Array:
	if orh == null:
		return PackedFloat32Array([0.5])
	var key := "h|%d" % orh.get_instance_id()
	_means_mutex.lock()
	var known: Variant = _means.get(key)
	_means_mutex.unlock()
	if known != null:
		return known
	var out := PackedFloat32Array([0.5])
	var img: Image = orh.get_image()
	if img != null and not img.is_empty():
		img = img.duplicate() as Image
		if img.is_compressed():
			img.decompress()
		img.clear_mipmaps()
		img.convert(Image.FORMAT_RGBA8)
		# Nearest: single texels, so the spread of the heights survives (an average would flatten it).
		img.resize(HEIGHT_SAMPLES, HEIGHT_SAMPLES, Image.INTERPOLATE_NEAREST)
		out = PackedFloat32Array()
		for y in HEIGHT_SAMPLES:
			for x in HEIGHT_SAMPLES:
				out.append(img.get_pixel(x, y).b)
	_means_mutex.lock()
	_means[key] = out
	_means_mutex.unlock()
	return out


## The index of the layer covering most of [param weights] (layer_weights).
static func main_layer(weights: PackedFloat32Array) -> int:
	var best := 0
	for i in weights.size():
		if weights[i] > weights[best]:
			best = i
	return best


## The large-scale light and dark of [param look]'s ground at [param pos] (the body's frame, metres), the factor
## the shader multiplies it by: 1 without a position or without that variation.
static func macro_factor(look: Dictionary, pos: Variant = null) -> float:
	var strength := float(look.get("macro_strength", 0.0))
	if strength <= 0.0 or not pos is Vector3:
		return 1.0
	var p := wrapped(pos)
	var sm := float(look.macro_scale)
	var m := noise(p * sm, WRAP * sm) * 0.65 + noise(p * sm * 2.0, WRAP * sm * 2.0) * 0.35
	return 1.0 + (m - 0.5) * 2.0 * strength


## What layer [param i] of [param look] multiplies the biome tint by, on average: mix(1, texture × gain,
## strength) × mix(1, occlusion, AO_WEIGHT), read off the means of its images (the contrast keeps the mean).
static func layer_factor(look: Dictionary, i: int) -> Color:
	var l: Dictionary = look.layers[i]
	var mean := texture_mean(l.tex, true)
	var g := float(l.gain)
	var c := Color.WHITE.lerp(Color(mean.r * g, mean.g * g, mean.b * g), clampf(float(look.strength), 0.0, 1.0))
	var ao := ao_factor(l)
	# Its tint (ground/tint, ground/layerN_tint), multiplied as the shader does; white without one.
	var t: Color = l.get("tint", Color.WHITE)
	return Color(c.r * ao * t.r, c.g * ao * t.g, c.b * ao * t.b)


## mix(1, the occlusion image's mean, AO_WEIGHT): what a layer's hollows darken it by on average; 1 without one.
static func ao_factor(layer: Dictionary) -> float:
	var orh: Texture2D = layer.get("orh")
	return lerpf(1.0, texture_mean(orh, false).r, AO_WEIGHT) if orh != null else 1.0


## The colour [param look]'s ground shows under the biome tint [param tint] (biome_tint), its layers weighed by
## [param weights] (layer_weights), times [param macro] (macro_factor): the shader's ALBEDO on average.
static func shown_colour(look: Dictionary, tint: Color, weights: PackedFloat32Array, macro: float = 1.0) -> Color:
	var sum := Color(0, 0, 0)
	for i in mini(weights.size(), (look.get("layers", []) as Array).size()):
		var f := layer_factor(look, i)
		sum += Color(f.r * weights[i], f.g * weights[i], f.b * weights[i])
	# Its own colour (ground/own_color): the shader divides the rock's hue out by that share, so the tints are the
	# colour (cols *= mix(1, 1 / max(biome_color, 0.02), own)).
	var own := clampf(float(look.get("own_color", 0.0)), 0.0, 1.0)
	if own > 0.0:
		sum = Color(sum.r * lerpf(1.0, 1.0 / maxf(tint.r, 0.02), own), sum.g * lerpf(1.0, 1.0 / maxf(tint.g, 0.02), own),
				sum.b * lerpf(1.0, 1.0 / maxf(tint.b, 0.02), own))
	return Color(clampf(tint.r * sum.r * macro, 0.0, 1.0), clampf(tint.g * sum.g * macro, 0.0, 1.0),
			clampf(tint.b * sum.b * macro, 0.0, 1.0))


## The mean colour of [param tex], read once: linear when [param srgb] (an albedo, which the shader decodes before
## averaging), the raw numbers otherwise (an occlusion / roughness / height image). White when its pixels cannot
## be read (no renderer). Any thread.
static func texture_mean(tex: Texture2D, srgb: bool) -> Color:
	if tex == null:
		return Color.WHITE
	var key := "%d|%s" % [tex.get_instance_id(), srgb]
	_means_mutex.lock()
	var known: Variant = _means.get(key)
	_means_mutex.unlock()
	if known != null:
		return known
	var mean := Color.WHITE
	var img: Image = tex.get_image()
	if img != null and not img.is_empty():
		img = img.duplicate() as Image  # the texture's own image is left as it is
		if img.is_compressed():
			img.decompress()
		img.clear_mipmaps()
		img.convert(Image.FORMAT_RGBA8)
		# Brought down to MEAN_SIDE² cells first (trilinear: each cell the average of its block), then decoded
		# cell by cell before the last average, as the GPU decodes before it blends: the mean of a contrasted
		# albedo is darker decoded than encoded. Texel by texel was 4 million reads for a 2048 px texture.
		img.resize(MEAN_SIDE, MEAN_SIDE, Image.INTERPOLATE_TRILINEAR)
		var sum := Color(0, 0, 0)
		for y in MEAN_SIDE:
			for x in MEAN_SIDE:
				var c := img.get_pixel(x, y)
				sum += c.srgb_to_linear() if srgb else c
		mean = Color(sum.r / (MEAN_SIDE * MEAN_SIDE), sum.g / (MEAN_SIDE * MEAN_SIDE), sum.b / (MEAN_SIDE * MEAN_SIDE))
	_means_mutex.lock()
	_means[key] = mean
	_means_mutex.unlock()
	return mean


## A tiling scale snapped to the seamless grid, as the ground shader's snap_scale.
static func snap_scale(raw: float) -> float:
	return maxf(roundf(raw * WRAP), 1.0) / WRAP


## [param pos] (the body's frame) where the ground shader reads its textures and noises: wrapped every WRAP metres,
## like its texture position (chunk_origin_mod + the vertex), whose patterns repeat on that period.
static func wrapped(pos: Vector3) -> Vector3:
	return Vector3(fposmod(pos.x, WRAP), fposmod(pos.y, WRAP), fposmod(pos.z, WRAP))


## The ground shader's value noise (nova_noise): [param x] in lattice cells, wrapping every [param period] cells.
static func noise(x: Vector3, period: float) -> float:
	var i := x.floor()
	var f := x - i
	f = f * f * (Vector3(3.0, 3.0, 3.0) - 2.0 * f)
	var n000 := _hash(_wrap_cell(i, period))
	var n100 := _hash(_wrap_cell(i + Vector3(1, 0, 0), period))
	var n010 := _hash(_wrap_cell(i + Vector3(0, 1, 0), period))
	var n110 := _hash(_wrap_cell(i + Vector3(1, 1, 0), period))
	var n001 := _hash(_wrap_cell(i + Vector3(0, 0, 1), period))
	var n101 := _hash(_wrap_cell(i + Vector3(1, 0, 1), period))
	var n011 := _hash(_wrap_cell(i + Vector3(0, 1, 1), period))
	var n111 := _hash(_wrap_cell(i + Vector3(1, 1, 1), period))
	return lerpf(lerpf(lerpf(n000, n100, f.x), lerpf(n010, n110, f.x), f.y),
			lerpf(lerpf(n001, n101, f.x), lerpf(n011, n111, f.x), f.y), f.z)


static func _wrap_cell(c: Vector3, period: float) -> Vector3:
	return Vector3(fposmod(c.x, period), fposmod(c.y, period), fposmod(c.z, period))


## The ground shader's nova_hash.
static func _hash(q: Vector3) -> float:
	var p := q * 0.1031
	p -= p.floor()
	p += Vector3.ONE * p.dot(Vector3(p.z, p.y, p.x) + Vector3.ONE * 31.32)
	var h := (p.x + p.y) * p.z
	return h - floorf(h)


# ---------------------------------------------------------------------------
# GPU data
# ---------------------------------------------------------------------------

## Nova's material built on the body's terrain material [param base] (a terrain_biome ShaderMaterial): its
## settings, drawn by terrain_biome_nova.gdshader (the same shader with Nova's palette compiled in).
func build_material(base: Material) -> ShaderMaterial:
	if base is ShaderMaterial:
		material = (base as ShaderMaterial).duplicate() as ShaderMaterial
	else:
		material = ShaderMaterial.new()
	material.shader = load(NOVA_SHADER)
	material.set_shader_parameter("nova_on", true)
	# The slabs' photographed rock (ground_slabs.gdshaderinc), the shore cliff's wall's own (one shared texture).
	material.set_shader_parameter("slab_rock", load(SLAB_ROCK_TEXTURE))
	if Engine.is_editor_hint():
		material.set_shader_parameter("nova_grain", grain_texture())
		refresh_textures()
	else:
		_refresh_textures_later()
	refresh_ground()
	return material


## In the game: the texture arrays made on a thread of their own (they read images back: PerfTasks.start_thread),
## set on the material once made (the chunks take longer to be built). Made here they were 1.2 s on the main thread
## in the frame the player's planet arrived (2026-11-24).
## The paths are read now: refresh_ground places each variant's layers by them.
func _refresh_textures_later() -> void:
	join_textures()
	_textures_pending = true
	means_ready = false
	var spec := _arrays_spec()
	var albedo := _albedo_paths.duplicate()
	var orh := _orh_paths.duplicate()
	var make := func() -> void:
		_read_means(albedo, orh)
		means_ready = true
		# The micro-grain (one 1024 px image, loaded once per process) with the arrays, off the main thread too.
		var made := _texture_arrays(spec)
		made["nova_grain"] = grain_texture()
		PerfTasks.deferred("nova:set_arrays", _set_arrays.bind(made))
	_textures_thread = PerfTasks.start_lasting_thread("nova:textures", make, [false])
	if _textures_thread == null:
		make.call()


## The mean colours and the heights ground_look's readers ask for (texture_mean, _height_samples), read ahead.
func _read_means(albedo: PackedStringArray, orh: PackedStringArray) -> void:
	var kept: Array[Texture2D] = []
	for path in albedo:
		var tex := load(path) as Texture2D if ResourceLoader.exists(path) else null
		texture_mean(tex, true)
		kept.append(tex)
	for path in orh:
		var tex := load(path) as Texture2D if ResourceLoader.exists(path) else null
		texture_mean(tex, false)
		_height_samples(tex)
		kept.append(tex)
	_mean_textures = kept


## Wait for the texture arrays still being made, from the main thread (PlanetTerrain._exit_tree, before the body
## goes).
func join_textures() -> void:
	if _textures_thread == null:
		return
	PerfTasks.wait_thread(_textures_thread, "nova_textures")
	_textures_thread = null


## Hands [param done] what the chunks lay (NovaScatter.layer_descs), at a later message flush: what was read already,
## else the reading under way, else a new one, on a thread of its own (it reads models and images back:
## PerfTasks.start_thread; as a pool task it held a worker 4 min 40 with 2 CPUs). Loading the rocks' models is 20 to
## 30 s of that thread on tarsis_3 the first time. The reading belongs to the body, not to the terrain that asked: the
## menu's terrain goes while it runs and the intro's takes it over, where leaving the menu waited 7-10 s for it, to
## read it all again after (2026-12-17). [param again]: the settings changed, read it anew. Main thread.
func read_scatter(radius: float, rock: String, done: Callable, again := false) -> void:
	if again:
		_scatter_descs = null
	elif _scatter_descs != null:
		PerfTasks.deferred("nova:descs_read", done.bind(_scatter_descs))
		return
	_scatter_waiting.append(done)
	if _scatter_thread != null and not again:
		return
	_scatter_gen += 1
	var stop := [false]
	var slot := [null]  # the thread, known only once it is started
	var read := _scatter_reading(slot, _scatter_gen, radius, rock, stop)
	slot[0] = PerfTasks.start_lasting_thread("nova:read_descs", read, stop)
	if slot[0] == null:
		read.call()
	else:
		_scatter_thread = slot[0]


## The work of [method read_scatter]'s thread. It holds the body (a Callable on a method would not).
func _scatter_reading(slot: Array, gen: int, radius: float, rock: String, stop: Array) -> Callable:
	var body := self
	return func() -> void:
		var descs := NovaScatter.layer_descs(body, radius, rock, false, stop)
		PerfTasks.deferred("nova:descs_read", func() -> void: body._scatter_read(slot, gen, descs, stop[0]))


func _scatter_read(slot: Array, gen: int, descs: Array, stopped: bool) -> void:
	PerfTasks.wait_thread(slot[0], "nova_descs")
	if _scatter_thread == slot[0]:
		_scatter_thread = null
	if stopped or gen != _scatter_gen:
		return
	_scatter_descs = descs
	MEMORY.holds(self, descs)
	var waiting := _scatter_waiting
	_scatter_waiting = []
	for done in waiting:
		if done.is_valid():  # its terrain is gone otherwise
			done.call(descs)


## Wait for the reading under way. The editor only, where nothing else joins it (a terrain closed while it runs).
func join_scatter() -> void:
	PerfTasks.wait_thread(_scatter_thread, "nova_descs")
	_scatter_thread = null


func _set_arrays(made: Dictionary) -> void:
	join_textures()  # done: releases the thread
	_textures_pending = false
	if material == null:
		return
	for parameter: String in made:
		material.set_shader_parameter(parameter, made[parameter])


static var _grain: Texture2D


## The micro-grain texture ([constant GRAIN_TEXTURE]) with its mipmaps, loaded once per process; a flat
## grain (no relief, mean brightness) when the file is missing.
static func grain_texture() -> Texture2D:
	if _grain == null:
		var img: Image = null
		if ResourceLoader.exists(GRAIN_TEXTURE):
			var tex := load(GRAIN_TEXTURE) as Texture2D
			img = tex.get_image() if tex != null else null
		if img == null:
			img = Image.create(4, 4, false, Image.FORMAT_RGBA8)
			img.fill(Color(0.5, 0.5, 0.5, 0.5))
		img = img.duplicate()
		if img.is_compressed():
			img.decompress()
		img.clear_mipmaps()
		img.convert(Image.FORMAT_RGBA8)
		img.generate_mipmaps()
		_grain = ImageTexture.create_from_image(img)
	return _grain


## Whether the ground's textures are on its material: false from build_material until the arrays made on a
## worker are set (the loading splash waits for them, the ground is black meanwhile).
func textures_ready() -> bool:
	return not _textures_pending


## Rewrites the parameter texture from the resolved settings: the ground shows it at once.
func refresh_ground() -> void:
	_looks_mutex.lock()
	_looks.clear()  # the ground's look follows the settings (ground_look)
	_looks_mutex.unlock()
	if material == null:
		return
	var albedo := _texture_paths(ALBEDO_KEYS)
	var normal := _texture_paths(NORMAL_KEYS)
	if albedo != _albedo_paths or normal != _normal_paths or _texture_paths(ORH_KEYS) != _orh_paths:
		refresh_textures()
	var rows := variants.size() + 1
	if _params_img == null or _params_img.get_height() != rows:
		_params_img = Image.create(PARAM_COLUMNS, rows, false, Image.FORMAT_RGBAF)
		_params_tex = null
	for v in variants:
		var id: int = v.id
		var a_layer := _albedo_paths.find(str(resolve(id, "ground/albedo_texture")))
		var n_layer := _normal_paths.find(str(resolve(id, "ground/normal_texture")))
		_params_img.set_pixel(0, id, Color(a_layer, n_layer,
				float(resolve(id, "ground/tile_m")), float(resolve(id, "ground/texture_strength"))))
		_params_img.set_pixel(1, id, Color(float(resolve(id, "ground/texture_gain")),
				float(resolve(id, "ground/normal_strength")), float(resolve(id, "ground/roughness")),
				float(resolve(id, "ground/blend_sharpness"))))
		# The fourth number: the layer of the occlusion / roughness / height image, -1 without one.
		_params_img.set_pixel(2, id, Color(float(resolve(id, "ground/macro_strength")),
				float(resolve(id, "ground/macro_size_m")), float(resolve(id, "ground/anti_tiling")),
				_orh_paths.find(str(resolve(id, "ground/orh_texture")))))
		# The second and third materials, two columns each (the shader reads both with one loop): its layers,
		# its tile, its share of the ground; then its patches, its gain and its occlusion image. The last
		# number is the ground's own: its close-up tile beside the second, its hex tiling beside the third.
		for k in 2:
			var layer := "ground/layer%d_" % (k + 2)
			_params_img.set_pixel(3 + 2 * k, id, Color(_albedo_paths.find(str(resolve(id, layer + "albedo"))),
					_normal_paths.find(str(resolve(id, layer + "normal"))),
					float(resolve(id, layer + "tile_m")), float(resolve(id, layer + "share"))))
			_params_img.set_pixel(4 + 2 * k, id, Color(float(resolve(id, layer + "patch_m")),
					float(resolve(id, layer + "gain")), _orh_paths.find(str(resolve(id, layer + "orh"))),
					float(resolve(id, "ground/detail_tile_m")) if k == 0
					else (1.0 if bool(resolve(id, "ground/hex_tiling")) else 0.0)))
		# The depth of the steep parallax (m), the textures' contrast round their mean colour, the micro-grain's tile
		# (m), the share of its own colour. The micro-grain's strength is in column 12.
		_params_img.set_pixel(7, id, Color(float(resolve(id, "ground/parallax_cm")) * 0.01,
				float(resolve(id, "ground/texture_contrast")), float(resolve(id, "ground/grain_tile_cm")) * 0.01,
				float(resolve(id, "ground/own_color"))))
		# The tints of the three materials; beside them the sparkle and the two others' roughness offsets.
		var tint: Color = resolve(id, "ground/tint")
		_params_img.set_pixel(8, id, Color(tint.r, tint.g, tint.b, float(resolve(id, "ground/sparkle_strength"))))
		for k in 2:
			var layer := "ground/layer%d_" % (k + 2)
			var lt: Color = resolve(id, layer + "tint")
			_params_img.set_pixel(9 + k, id, Color(lt.r, lt.g, lt.b, float(resolve(id, layer + "roughness"))))
		# Column 11: the slabs (their size, their joints' width, the veins, the gloss); 0 size = none.
		_params_img.set_pixel(11, id, Color(float(resolve(id, "ground/slab_m")), float(resolve(id, "ground/slab_joint_m")),
				float(resolve(id, "ground/slab_vein")), float(resolve(id, "ground/slab_gloss"))))
		# Columns 13 to 16: the slabs near a shore cliff (Dying Cliffs, ShoreSlabBand), as column 11, then their three
		# tints, already drawn toward the rock's hue (shore_look).
		var sl := shore_look(id)
		var sp: Vector4 = sl.prm
		_params_img.set_pixel(13, id, Color(sp.x, sp.y, sp.z, sp.w))
		for k in 3:
			_params_img.set_pixel(14 + k, id, sl["c%d" % k])
		# Column 17: the pull of the rock on the cliff wall's hues (white on white corundum), for the terrain's own walls
		# near a lip (terrain_biome shore_wall_rock).
		_params_img.set_pixel(17, id, sl.mod)
		# Column 18: the rock's own colour mixed into those hues (rock_wall_tint: chroma, share).
		_params_img.set_pixel(18, id, sl.tint)
		# Columns 19 to 22: the corundum rock (corundum_rock.gdshaderinc): its three tints, how much of it, its gloss, its
		# veins, its clarity.
		var cor := corundum_look(id)
		for k in 3:
			_params_img.set_pixel(19 + k, id, cor["c%d" % k])
		_params_img.set_pixel(22, id, Color(float(cor.clarity), 0.0, 0.0, 0.0))
		# Columns 23 and 24: the first two materials' tints when the star is low, beside them how much and the softness of
		# the second's edge.
		var night: Color = resolve(id, "ground/night_tint")
		_params_img.set_pixel(23, id, Color(night.r, night.g, night.b, float(resolve(id, "ground/night_share"))))
		night = resolve(id, "ground/layer2_night_tint")
		_params_img.set_pixel(24, id, Color(night.r, night.g, night.b, float(resolve(id, "ground/layer2_soft"))))
		# Column 25: the wind ripples, the overcast's modelling of the slopes, the glow at night.
		_params_img.set_pixel(25, id, Color(float(resolve(id, "ground/ripples")),
				float(resolve(id, "ground/overcast_shade")), float(resolve(id, "ground/night_glow")), 0.0))
		# Column 26: the third material's tint when the star is low.
		night = resolve(id, "ground/layer3_night_tint")
		_params_img.set_pixel(26, id, Color(night.r, night.g, night.b, 0.0))
		# Then the sparkle's density, the first material's roughness offset, the grain's strength.
		_params_img.set_pixel(12, id, Color(float(resolve(id, "ground/sparkle_density")),
				float(resolve(id, "ground/roughness_offset")), float(resolve(id, "ground/grain_strength")), 0.0))
		# Column 19: wetness over the body's sea: the band's height (m), soaked brightness and roughness, how far the
		# second material follows it (terrain_biome, nova_sea_level_m).
		_params_img.set_pixel(27, id, Color(float(resolve(id, "ground/wet_band_m")),
				float(resolve(id, "ground/wet_darkening")), float(resolve(id, "ground/wet_roughness")),
				float(resolve(id, "ground/layer2_wet_bias"))))
	material.set_shader_parameter("nova_sea_level_m", sea_level_m())
	if _params_tex == null:
		_params_tex = ImageTexture.create_from_image(_params_img)
		material.set_shader_parameter("nova_params", _params_tex)
	else:
		_params_tex.update(_params_img)


## Rebuilds the albedo and normal texture arrays from the textures the variants name, now.
func refresh_textures() -> void:
	if material == null:
		return
	join_textures()  # an older making would set its arrays over these
	_set_arrays(_texture_arrays(_arrays_spec()))


## Reads the variants' texture paths, and gives what each array is made of: [shader parameter, paths, the flat
## colour of a layer that does not load].
func _arrays_spec() -> Array:
	_albedo_paths = _texture_paths(ALBEDO_KEYS)
	_normal_paths = _texture_paths(NORMAL_KEYS)
	_orh_paths = _texture_paths(ORH_KEYS)
	return [["nova_orh", _orh_paths, Color(1.0, 0.9, 0.5)], ["nova_albedo", _albedo_paths, Color(0.5, 0.5, 0.5)],
			["nova_normal", _normal_paths, Color(0.5, 0.5, 1.0)]]


## The arrays of [param spec] (_arrays_spec): shader parameter -> Texture2DArray. Any thread. One whose textures are all
## compressed alike keeps their own blocks (_compressed_layers), the others are fitted in RGBA8: those of tarsis_3 and
## tarsis_4 alone took 450 MB of a card of 6 GB that way (2027-01-02).
static func _texture_arrays(spec: Array) -> Dictionary:
	var made := {}
	var sources: Array[Image] = []
	var fallbacks: Array[Color] = []
	var fitted: Array = []
	for a: Array in spec:
		var read := _read_layers(a[1])
		var layers := _compressed_layers(read)
		if not layers.is_empty():
			made[a[0]] = _texture_array(layers, a[2])
			continue
		fitted.append(a)
		for image in read:
			sources.append(image)
			fallbacks.append(a[2])
	var images := _layer_images(sources, fallbacks)
	var at := 0
	for a: Array in fitted:
		var n := (a[1] as PackedStringArray).size()
		made[a[0]] = _texture_array(images.slice(at, at + n), a[2])
		at += n
	return made


func _texture_paths(keys: Array[String]) -> PackedStringArray:
	var out := PackedStringArray()
	for v in variants:
		for key in keys:
			var p := str(resolve(v.id, key))
			if p != "" and not out.has(p) and ResourceLoader.exists(p):
				out.append(p)
	return out


static func _texture_array(images: Array[Image], fallback: Color) -> Texture2DArray:
	if images.is_empty():
		images = [_flat_image(fallback)]
	var arr := Texture2DArray.new()
	arr.create_from_images(images)
	return arr


## The image of every texture of [param paths], read on the calling thread; null for one that does not load. Called from
## a worker, the main thread must not wait for it without flushing the RenderingServer (join_textures).
static func _read_layers(paths: PackedStringArray) -> Array[Image]:
	var images: Array[Image] = []
	for path in paths:
		var tex := load(path) as Texture2D
		images.append(tex.get_image() if tex != null else null)
	return images


## [param sources] as the layers of one array without working a pixel out: the blocks the import made, from the mipmap
## TEX_SIZE wide down. None when one of them is missing, too small, without mipmaps, not square, or in another format than
## the first (an array has one): a game that is exported cannot compress an image itself.
static func _compressed_layers(sources: Array[Image]) -> Array[Image]:
	var layers: Array[Image] = []
	for source in sources:
		if source == null or not source.is_compressed() or not source.has_mipmaps() or source.get_format() != sources[0].get_format() \
				or source.get_width() != source.get_height():
			return []
		var level := 0
		while source.get_width() >> level > TEX_SIZE:
			level += 1
		if source.get_width() >> level != TEX_SIZE:
			return []
		layers.append(source if level == 0 else Image.create_from_data(TEX_SIZE, TEX_SIZE, true, source.get_format(),
				source.get_data().slice(source.get_mipmap_offset(level))))
	return layers


## The layer of every image of [param sources], TEX_SIZE square with its mipmaps, in RGBA8; [param fallbacks]' flat colour
## for a null one. Fitted on the workers, all at once: one at a time on the main thread, the 2048 and 4096 px ones took
## 2.1 s when the body opened (tarsis_3, 2026-11-24).
static func _layer_images(sources: Array[Image], fallbacks: Array[Color]) -> Array[Image]:
	var slots: Array = []  # [image] per layer, each its own array: a worker writes its slot alone
	var read: Array[bool] = []  # false: the flat colour, already a layer
	for img in sources:
		read.append(img != null)
		slots.append([img if img != null else _flat_image(fallbacks[slots.size()])])
	var fit := func(i: int) -> void:
		if read[i]:
			slots[i][0] = _fit_layer(slots[i][0])
	if slots.size() > 1:
		PerfTasks.wait_group(PerfTasks.add_group_task("nova:layer_fit", fit, slots.size()), "nova_body")
	elif slots.size() == 1:
		fit.call(0)
	var images: Array[Image] = []
	for slot: Array in slots:
		images.append(slot[0])
	return images


## [param source] as a layer: RGBA8, TEX_SIZE square, its mipmaps made again. A copy: the texture's own image
## is left as it is. Any thread.
static func _fit_layer(source: Image) -> Image:
	var img := source.duplicate() as Image
	if img.is_compressed():
		img.decompress()
	img.clear_mipmaps()
	img.convert(Image.FORMAT_RGBA8)
	if img.get_width() != TEX_SIZE or img.get_height() != TEX_SIZE:
		img.resize(TEX_SIZE, TEX_SIZE, Image.INTERPOLATE_CUBIC)
	img.generate_mipmaps()
	return img


static func _flat_image(c: Color) -> Image:
	var img := Image.create(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	img.fill(c)
	img.generate_mipmaps()
	return img
