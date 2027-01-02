class_name Warmup
extends Node

## While the main menu shows, gets ready what the game needs the moment it is in it, so it does not hold
## the game then: the first ration out of a dispenser froze it for a long moment (its scene read from the
## disk on the main thread, then its shaders compiled at its first frame; playtest 2026-10-21), and so
## did every place and prop seen for the first time.
##
## It loads, on worker threads, the layouts of the places the world spawns (loading one loads every scene
## it is built of), the vehicles and the items of the dispensers, and keeps them for the session: the
## game's own load() then finds them in memory. Then it puts their meshes out, a few at a time, HIDDEN in a
## viewport of its own: Godot compiles a surface's pipelines on worker threads as soon as a render meets it,
## shown or not, and those are the game's too (they follow the project's settings, not the viewport's). A
## frame that DREW a surface whose pipelines are not ready would block the main thread until they are, behind
## every compilation queued before them -- 12 to 17 s on a cold cache (the first launch, an update, a new
## driver), and Windows closes a game "not responding" after 5 (exit code 0xCFFFFFFF, 2026-11-16). So nothing
## is ever drawn here but SSS_PRIMER, once its own are ready, and nothing new is put out before what was put
## out last is compiled (a marker task queued behind it has run). Before that, its materials' shaders are
## compiled on their own (_compile): a material or an instance met by a render, even hidden, waits on the main
## thread for its shader -- 2 to 7 s on 4 threads with a cold cache (2026-11-19).
## Only meshes and materials are read from the scenes (PackedScene.get_state), and what the terrain reads of a
## layout (LayoutData), which instances it out of the tree: nothing of the game runs. Read at the first village
## met, that froze the game ~1 s.
##
## Client only, where something is drawn; one per session (start), under the tree's root so it goes on
## once the game is entered. While the menu shows, a line in its corner says how far it is.

## The terrain's and the water's materials, loaded before anything else. Their NoiseTexture2D make their image
## the first time on the thread that loads them, at once: loaded by the game on the main thread, 23 of them froze
## the arrival on a planet 2.5 s (tarsis_3, 2026-11-24; 0.8 s for each water). Loaded here on a worker they are
## made there, and the game's load() finds them made. test_warmup lists every such material of the terrain.
const NOISE_MATERIALS: Array[String] = [
	"res://scenes/planet/terrain_mat.tres",
	"res://assets/_universe/_shared/materials/mat_ground_terrain_blend/mat_ground_terrain_blend.tres",
	"res://assets/_universe/environment/terrain/ocean_surface.tres",
	"res://assets/_universe/environment/terrain/ocean_surface_shallow.tres",
	"res://assets/_universe/environment/terrain/lake_surface.tres",
	"res://assets/_universe/environment/terrain/river_water.tres",
]
## Then every biome (read from the folder, so a new one is not forgotten): a planet loaded the 120 of them when
## it was made, 1.3 s on the main thread in the frame the player's planet arrived (tarsis_3, 2026-11-24). They
## are kept for the whole run anyway (PlanetData's shared biome list).
const BIOMES_DIR := "res://scenes/planet/biomes/"
## Then what a body's scene is made of but the body itself: its scripts, compiled with every class they name, and
## the material its ground is drawn with (its textures, 1.6 s): together the 2.3 s that scene took to load, in that
## same frame. Not the scenes: one kept here would keep its PlanetData alive for the session, and a body made again
## (out of range, then back) would get the same data with its caches already filled, instead of a new one. A
## script or a material holds nothing of the game.
const BODY_RESOURCES: Array[String] = [
	"res://scenes/planet/planet_body.gd",
	"res://scenes/planet/planet_data.gd",
	"res://scenes/planet/planet_terrain.gd",
	"res://scenes/planet/debug_chunk_exporter.gd",
	"res://scenes/planet/weather/weather_phenomena.gd",
	"res://assets/_universe/environment/terrain/terrain_biome.tres",
]
## And the scripts of the services tablet's panels (TerminalUI, built as the player appears), read from the folder:
## loaded there they compiled with every class they name, a good part of the 2.4 s of the frame the player
## appeared in (2026-11-24).
const SCRIPT_DIRS: Array[String] = ["res://ui/services/"]
## The scenes wanted with everything they are built of: the places the world spawns, the vehicles.
const SCENES: Array[String] = [
	# The railway's module (RailwayTrack.module_meshes): read from the disk on the main thread as a body with
	# railways was made, 141-205 ms of that frame (tarsis_3, 2026-11-28).
	"res://assets/_universe/structures/urban/railroad_01.glb",
	# The player: its instancing cost 211 ms as it appeared (2026-11-28), 35 ms here on a warm machine --
	# its meshes' materials, compiled when instanced.
	"res://scenes/player/player.tscn",
	"res://scenes/_universe/structures/urban/villages/ares_village_mining.tscn",
	"res://scenes/_universe/structures/urban/cities/ares_city_factory.tscn",
	"res://scenes/_universe/vehicles/ground/trucks/truck.tscn",
	ROCK_SCENE,
	# The mines' truck elevator: spawned over the network, its parts built at run time (VehicleLiftModel), so no
	# place's scene names them; seen first down a mine, they compiled there.
	ELEVATOR + "upper_landing.tscn",
	ELEVATOR + "lower_landing.tscn",
	ELEVATOR + "level_landing.tscn",
	ELEVATOR + "section.tscn",
	ELEVATOR + "platform.tscn",
]
## Scenes the server spawns that no place's scene names: read from the disk on the main thread when the first one
## came. A shelf, met while walking in the village, 30 to 44 ms in one frame; a lift 70 to 255 ms, its platform and
## the elevator's own scene 12 to 51 (prod, 2026-12-22).
const SPAWNED_SCENES: Array[String] = [
	"res://scenes/_universe/props/furniture/metal_shelf.tscn",
	LIFT + "vehicle_lift.tscn",
	LIFT + "platform/platform_system.tscn",
	LIFT + "platform/platform.tscn",
	ELEVATOR + "truck_elevator.tscn",
	ELEVATOR + "platform_system.tscn",
	# What a ship's way through a forest brings (ForestScar): 30 to 58 ms as the first tree broke (2027-01-02).
	"res://scenes/planet/nova/forest_scar.tscn",
]
const LIFT := "res://scenes/_universe/structures/industrial/vehicle_lift/"
## What the intro is made of, when it will be played (GameOrchestrator.enter_universe): its scene, which brings its
## scripts, the shuttle and its passengers.
const INTRO_SCENES: Array[String] = [
	"res://levels/intro_shuttle/intro_shuttle.tscn",
	"res://assets/_universe/vehicles/spaceship/ares_shuttle.glb",
	"res://levels/menu_stage/mannequin.tscn",
]
const ELEVATOR := "res://scenes/_universe/structures/industrial/truck_elevator/"
## The mines' rock, which no scene names either (MineSite gives it its milky rock at run time, CaveMineral),
## and the dust of a fallen layer: 72 pipelines compiled in one 10.7 s frame the first time a shaft was looked into
## (playtest 2026-11-11). Drawn on meshes made like the mine's own (mine_meshes), whose vertex format the pipelines
## depend on.
const MINE_ROCK: Array[String] = [
	"res://scenes/planet/cave/assets/mine_corundum/mine_corundum_wall.tres",
	"res://scenes/planet/cave/assets/mine_corundum/mine_corundum_floor.tres",
	"res://scenes/planet/cave/assets/mine_corundum/mine_corundum_crack.tres",
	"res://scenes/planet/cave/assets/mine_corundum/mine_corundum_block.tres",
]
const MINE_DUST_SHADER := preload("res://scenes/_universe/structures/industrial/mines/shaft/mine_dust.gdshader")
## A mining rock: drawn with its scene's materials and with the shader the game gives it at run time
## (MiningRock, rock_vein), which no scene names: the first rock met froze the game 2.7 s to compile it.
const ROCK_SCENE := "res://scenes/_universe/environment/terrain/rocks/rock_mining_md.tscn"
const ROCK_SHADER := preload("res://assets/_universe/environment/terrain/rocks/rock_vein.gdshader")
## Scripts that build surfaces at run time in materials no scene names, loaded here like the scenes: each lists
## them through its static warm_surfaces() ([mesh, [materials]], as meshes_of). A spawn building's walkways
## (BuildingWalkways): the first one built waited 212 ms for their shaders on arrival (2026-11-28).
const RUNTIME_SURFACES: Array[String] = [
	"res://scenes/_universe/structures/buildings/walkways/building_walkways.gd",
	# The stones' impacts; and starts the smoke's and stones' noise volumes on workers (NoiseVolume), ~1 s at once on
	# the main thread at the first volcano met otherwise (2026-11-28).
	"res://scenes/planet/volcano/volcano_plume.gd",
	# The carried crate's landing disc (CarryPlacementMarker): its materials, made as the player appears.
	"res://scenes/player/carry_placement_marker.gd",
	# The star chart's flat materials (StarMap), made with its face as the player appears.
	"res://scenes/ui/star_map/star_map.gd",
	# The arrival on a planet: its ground, the massifs' rock, the dust, the shuttle's fire.
	"res://scenes/globals/arrival_surfaces.gd",
	# The chips, dust and sparks of broken rock (RockSpray), made at a drill's first strike.
	"res://scenes/common/rock_spray/rock_spray.gd",
]
## Shaders compiled on the main thread when a material first uses them, on no mesh the warm-up draws: the
## sky and the aerial perspective, with their tables. The first player in the world paid them as it appeared,
## 106 ms in that frame (2026-11-28; the menu stage off, nothing had drawn a sky). Loaded here and kept, each
## gets a material on a hidden ColorRect once (_use): that compiles it, and the game's own materials then cost 0.4 ms.
const BY_USE_SHADERS: Array[String] = [
	"res://scenes/_universe/environment/sky.gdshader",
	"res://scenes/_universe/environment/atmosphere_transmittance_lut.gdshader",
	"res://scenes/_universe/environment/aerial_perspective.gdshader",
	"res://scenes/_universe/environment/aerial_perspective_lut.gdshader",
	# The Nova ground of a body (NovaBody.build_material): set on its material as the body is made, 139 ms of
	# the frame tarsis_3 was made in (2026-11-28).
	"res://assets/_universe/environment/terrain/terrain_biome_nova.gdshader",
	# A body's atmosphere seen from afar (AtmosphereLod): its shell, made as the body is.
	"res://scenes/_universe/environment/atmosphere_shell.gdshader",
	# The star chart's backdrop and ecliptic grid, made as the player appears (StarMap, EclipticGrid).
	"res://assets/shaders/starfield_sky.gdshader",
	"res://assets/shaders/ecliptic_grid.gdshader",
]
## Those of SCENES whose LayoutData is read ahead too.
const LAYOUTS: Array[String] = [
	"res://scenes/_universe/structures/urban/villages/ares_village_mining.tscn",
	"res://scenes/_universe/structures/urban/cities/ares_city_factory.tscn",
]
## The dispensers' item folders (DispenserCatalog): each item's scene is wanted too.
const CATALOGUES: Array[String] = [
	"res://scenes/_universe/vehicles/specs/",
	"res://scenes/_universe/props/food/dispenser_items/",
	"res://scenes/_universe/props/tools/dispenser_items/",
	"res://scenes/_universe/props/garage_items/",
	"res://scenes/_universe/vehicles/terminal_items/",
]
## The puppet a baked person is put out on (hidden), in its close-up materials then its far ones.
const PERSON_SCENE := "res://scenes/_universe/characters/humanoids/human_puppet.tscn"
## The last _person_step.
const PERSON_DONE: int = 7
## The first subsurface scattering DRAWN in a session (any viewport) turns on the engine's "advanced" shader
## group, and every shader then in memory compiles that group again (ShaderRD.enable_group): 4-6 s in one
## frame once the scenes below are loaded, even with warm caches. SSS_PRIMER is drawn before they are, when
## few shaders are in memory, and those loaded afterwards compile the group with the rest. With the option off
## (subsurface.gd) it asks for no scattering, and the group is never turned on.
const SSS_PRIMER := preload("res://assets/_universe/characters/human/shaders/sss_primer.gdshader")
## Meshes put out at a time; the next ones wait until their pipelines are compiled.
const MESHES_PER_BATCH := 8
## Main-thread time (ms) a frame spends putting meshes out before it stops: a material's first use translates
## its shader on this thread (0.2-0.5 s for a person's), and a scene taken in reads its meshes and layout.
const FRAME_BUDGET_MS := 50

## By path, not by class name: a class added without a re-import is not known by its name yet.
const PrimerScript := preload("res://scenes/globals/render_primer.gd")
## Every other shader of the game, on the meshes it is drawn on: where a new one goes.
const WorldSurfaces := preload("res://scenes/globals/world_surfaces.gd")
const Stage := preload("res://scenes/globals/shader_stage.gd")
## How many of the resources kept for the first launch alone are let go of in a frame, once all is compiled.
const LET_GO_PER_FRAME: int = 2
## What fixed_surfaces is counted as (_left).
const FIXED := "fixed_surfaces"
const HEAP_TRIM_SCRIPT := "res://tools/native/HeapTrim.cs"

## What was loaded, kept for the session (path -> resource).
static var _held: Dictionary = {}
## The mesh a material is drawn on when the scene names the material without its mesh (an override on a
## node of an imported model): its shader is compiled all the same.
static var _stand_in: Mesh = BoxMesh.new()

var _loading: Array[String] = []
## What first_launch_only gives, when this launch compiles it (path -> [the resource, its surfaces, its shaders compiled
## by their use]): held until all is compiled -- a shader freed while others compile makes the main thread wait, 8.7 s in a
## frame (2027-01-01) --, then let go of, a few a frame.
var _first_only: Dictionary = {}
## The scenes, meshes and materials already gathered, over every scene loaded.
var _seen: Dictionary = {}
## [mesh, [materials or shaders], path it comes from] still to put out; no mesh: a shader compiled by its use (_use).
var _to_draw: Array = []
## [mesh, [materials], path] taken from _to_draw, put out once their shaders are compiled (_start_compiling).
var _next: Array = []
## What was put out last (hidden), freed once its pipelines are compiled.
var _batch: Array[Node] = []
var _viewport: SubViewport
var _wanted: int = 0
var _meshes_done: int = 0
## How many of them came in.
var _ready_count: int = 0
## How many are over with, all their shaders compiled, and for the others what is left to compile (path -> count): count.
var _over_with: int = 0
var _left: Dictionary = {}
## Where each thing in _batch comes from: one less to compile for it once the batch is.
var _put_out: Array[String] = []
## The neon signs of the layouts still to trace (NeonSign.mesh_params), one a frame.
var _signs: Array = []
## The compute shaders still to compile ([name, source, path]: compute_of), the task compiling one (-1: none), what it made and
## the path it comes from.
var _computes: Array = []
var _compute_from: String = ""
var _compute_task: int = -1
var _compute_made: Array[RID] = []
var _label: Label
var _primer: MeshInstance3D = null
## The picture's effects turned on one by one once SSS_PRIMER is drawn (RenderPrimer), null when done.
var _picture: PrimerScript = null
var _done: bool = false
var _person: Node = null
var _person_look: CharacterAppearance = null
## 0 not yet made, 1 imported body to put out, 2 baking, 3 baked body to put out, 4 hair and beards hair by hair, 5 far
## materials to put out, 6 to free, PERSON_DONE
var _person_step: int = 0
## Frames run since the warm-up began, and the one in which something was last put out (-1: none waiting).
var _frames: int = 0
var _put_out_at: int = -1
## The marker task queued behind the pipelines of what was put out, at the end _give_back (-1: none).
var _marker: int = -1
## Whether the loads were asked for (_request_loads): not before a menu stage being built is up.
var _requested: bool = false
## Whether the wait for the menu stage was written to the log (BootTrace), once.
var _said_waiting: bool = false


## A person's shaders (CharacterMaterials), put out on a stand-in too: a look met later may wear one the
## warmed person does not (a scalp, a shell of hair), and its shader is compiled ahead all the same.
static func person_shaders() -> Array[Shader]:
	return [
		CharacterMaterials.SKIN_SHADER, CharacterMaterials.SKIN_FAR_SHADER, CharacterMaterials.EYE_SHADER, CharacterMaterials.DYED_SHADER,
		CharacterMaterials.EYE_WET_SHADER, CharacterMaterials.IRIS_SHADER, CharacterMaterials.MOUTH_SHADER,
		CharacterMaterials.HAIR_SHADER,
		CharacterMaterials.HAIR_STRANDS_SHADER, CharacterMaterials.HAIR_SCALP_SHADER,
		HairPortrait.SHADER, HairPortrait.BEARD_SHADER,
	]


## The hair and the beards of the nearest people, drawn hair by hair (HairPortrait): their shaders on a few hairs of a mesh
## like theirs, whose format the pipelines depend on -- a head of them takes seconds to build. [[mesh, material]].
static func portrait_surfaces() -> Array:
	if not HairPortrait.wanted():
		return []
	return [HairPortrait.SHADER, HairPortrait.BEARD_SHADER].map(func(shader: Shader) -> Array:
			var material := ShaderMaterial.new()
			material.shader = shader
			# (Some hairs in every layer, at every level of detail.)
			return [HairPortrait.mesh_of(1, HairPortrait.HAIRS_STEP), material])


## Start the warm-up once per session, where something is drawn; [param trace]: with the start's trace in the log
## (BootTrace), when no menu stage has started it.
static func start(tree: SceneTree, trace := false) -> void:
	if DisplayServer.get_name() == "headless" or tree.root.has_node(^"Warmup"):
		return
	if trace:
		BootTrace.start(tree)
	var warmup := Warmup.new()
	warmup.name = "Warmup"
	tree.root.add_child.call_deferred(warmup)


## Whether this session's warm-up is over: run behind the splash (shader_stage.gd), or behind an earlier menu.
static func ran(tree: SceneTree) -> bool:
	var warmup := tree.root.get_node_or_null(^"Warmup") as Warmup
	return warmup != null and warmup.is_done()


## Everything to load at a first launch: what every launch loads, and the shaders of first_launch_only.
static func wanted() -> Array[String]:
	return each_launch() + first_launch_only()


## The rest of the world's shaders (world_surfaces.gd): compiled while this machine has never finished the stage for this game and
## this driver (ShaderStage), then let go of. Later launches do without: the caches on the disk then give the game each in a few
## ms, and kept they took 0.4 to 2.5 GiB of memory, for planets the player may not see (2027-01-01).
static func first_launch_only() -> Array[String]:
	var rest := each_launch()
	return WorldSurfaces.paths().filter(func(path: String) -> bool: return not path in rest)


## Everything to load: the NOISE_MATERIALS, the biomes, the BODY_RESOURCES and the SCRIPT_DIRS' scripts first (what
## entering the world needs at once), the SCENES and each catalogue item's scene.
static func each_launch() -> Array[String]:
	var paths: Array[String] = NOISE_MATERIALS.duplicate()
	paths.append_array(folder_resources(BIOMES_DIR))
	paths.append_array(BODY_RESOURCES)
	for dir: String in SCRIPT_DIRS:
		paths.append_array(folder_resources(dir, ".gd"))
	paths.append_array(SCENES)
	paths.append_array(SPAWNED_SCENES)
	if GameOrchestrator.has_intro() and not GameOrchestrator.intro_seen():
		paths.append_array(INTRO_SCENES)
	paths.append_array(RUNTIME_SURFACES)
	paths.append_array(BY_USE_SHADERS)
	for dir: String in CATALOGUES:
		for item: Resource in DispenserCatalog.all(dir):
			var path: String = str(item.scene_path)
			if not path in paths:
				paths.append(path)
	return paths


## The files of [param dir] ending in [param suffix], sorted. ResourceLoader's listing: an exported game has the
## same names as the project.
static func folder_resources(dir: String, suffix := ".tres") -> Array[String]:
	var out: Array[String] = []
	for entry: String in ResourceLoader.list_directory(dir):
		if entry.ends_with(suffix):
			out.append(dir + entry)
	out.sort()
	return out


## [mesh, [materials]] of a mine's run-time surfaces (MINE_ROCK, MINE_DUST_SHADER): a rock cell's mesh (vertices,
## normals, colours: MineMesher.to_mesh), a fractured block's (indexed: MineFracture.to_mesh) and the dust's box.
static func mine_meshes() -> Array:
	var rock: Array = []
	for path in MINE_ROCK:
		if ResourceLoader.exists(path):
			rock.append(load(path))
	var points := PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0)])
	var normals := PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	var cell_arrays := []
	cell_arrays.resize(Mesh.ARRAY_MAX)
	cell_arrays[Mesh.ARRAY_VERTEX] = points
	cell_arrays[Mesh.ARRAY_NORMAL] = normals
	cell_arrays[Mesh.ARRAY_COLOR] = PackedColorArray([Color.BLACK, Color.BLACK, Color.BLACK])
	var cell := ArrayMesh.new()
	cell.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, cell_arrays)
	var block_arrays := []
	block_arrays.resize(Mesh.ARRAY_MAX)
	block_arrays[Mesh.ARRAY_VERTEX] = points
	block_arrays[Mesh.ARRAY_NORMAL] = normals
	block_arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var block := ArrayMesh.new()
	block.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, block_arrays)
	var dust := ShaderMaterial.new()
	dust.shader = MINE_DUST_SHADER
	return [[cell, rock.duplicate()], [block, rock], [BoxMesh.new(), [dust]]]


## Add the mining rocks' run-time shader to the materials of [param meshes] ([method meshes_of]).
static func with_rock_shader(meshes: Array) -> void:
	var material := ShaderMaterial.new()
	material.shader = ROCK_SHADER
	for entry: Array in meshes:
		(entry[1] as Array).append(material)


## The [mesh, [materials or shaders]] put out for [param loaded], read from [param path] (one of [method wanted]): the one
## list of what the warm-up draws, for the game and for the check that no shader is left out
## (tools/ci/shader_warmup_check.gd). [param seen]: as in [method meshes_of].
static func surfaces_of(path: String, loaded: Resource, seen: Dictionary = {}) -> Array:
	if loaded is PackedScene:
		var meshes := meshes_of(loaded as PackedScene, seen)
		if path == ROCK_SCENE:
			with_rock_shader(meshes)
		return meshes
	if RUNTIME_SURFACES.has(path):
		return (loaded as Script).call("warm_surfaces")
	return WorldSurfaces.surfaces_of(path, loaded)


## The shaders compiled by their use alone ([method _use]) for [param loaded], read from [param path].
static func by_use_of(path: String, loaded: Resource) -> Array[Shader]:
	var out: Array[Shader] = []
	if BY_USE_SHADERS.has(path) and loaded is Shader:
		out.append(loaded as Shader)
	out.append_array(WorldSurfaces.by_use_of(path, loaded))
	return out


## The compute shaders to make a pipeline of once ([method _compile_compute]) for [param loaded], read from [param path]:
## [[name, its SPIR-V (RDShaderFile) or its GLSL (String)]].
static func compute_of(path: String, loaded: Resource) -> Array:
	return WorldSurfaces.compute_of(path, loaded)


## What is put out whatever is loaded: the mines' rock and dust, a person's shaders (each one's material is made when it
## is put out, _material).
static func fixed_surfaces() -> Array:
	var out := mine_meshes()
	for shader in person_shaders():
		out.append([_stand_in, [shader]])
	return out


## The [mesh, [materials]] of [param scene] and of the scenes it instances, each once: what is drawn
## to compile their shaders. [param seen] gathers the scenes, meshes and materials already listed.
static func meshes_of(scene: PackedScene, seen: Dictionary = {}) -> Array:
	var out: Array = []
	if scene == null or seen.has(scene):
		return out
	seen[scene] = true
	var state: SceneState = scene.get_state()
	for node in state.get_node_count():
		var inner: PackedScene = state.get_node_instance(node)
		if inner != null:
			out.append_array(meshes_of(inner, seen))
		var mesh: Mesh = null
		var materials: Array = []
		for prop in state.get_node_property_count(node):
			var value: Variant = state.get_node_property_value(node, prop)
			if value is Mesh:
				mesh = value
			elif value is Material and not seen.has(value):
				seen[value] = true
				materials.append(value)
		if mesh != null and not seen.has(mesh):
			seen[mesh] = true
			out.append([mesh, materials])
		elif not materials.is_empty():
			out.append([_stand_in, materials])
	return out


## The bodies' scenes among the loads (SystemScenes.all_body_paths): read, never held.
var _body_paths: Dictionary = {}


func _ready() -> void:
	_viewport = SubViewport.new()
	_viewport.own_world_3d = true  # out of the game's world: nothing drawn here shows anywhere else
	_viewport.size = Vector2i(64, 64)
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_viewport)
	var camera := Camera3D.new()
	camera.position = Vector3(0.0, 0.0, 6.0)
	_viewport.add_child(camera)
	# With shadows, as in the game: a mesh is also drawn in the shadow passes, with pipelines of their own,
	# and those were still compiling when a place was first seen (the sun's cascades, a lamp's atlas).
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.8, 0.4, 0.0)
	sun.shadow_enabled = true
	_viewport.add_child(sun)
	var lamp := OmniLight3D.new()
	lamp.position = Vector3(1.0, 1.0, 1.0)
	lamp.omni_range = 10.0
	lamp.shadow_enabled = true
	_viewport.add_child(lamp)
	var primer := ShaderMaterial.new()
	primer.shader = SSS_PRIMER
	_primer = _instance(_stand_in, primer)
	_put_out_at = 0
	BootTrace.step("warmup: SSS primer put out")


func _exit_tree() -> void:
	if _marker != -1:
		PerfTasks.wait(_marker, "warmup")
		_marker = -1
	if _compute_task != -1:
		PerfTasks.wait(_compute_task, "warmup")
		_free_compute()


## Whether the loads must wait: a menu stage is being built (MenuStage.BUILDING_GROUP). Its world and its
## planet's biomes load on worker threads too, the biomes wearing the very water materials this loads first
## (NOISE_MATERIALS), and the two together hung the start for good on some PCs, the warm-up at 1 % (RTX 4080 /
## i7-13700, every launch, 2026-11-27; fine with the stage switched off). One after the other: the stage, then
## the warm-up.
static func waits_for_menu_stage(tree: SceneTree) -> bool:
	return tree.get_first_node_in_group(MenuStage.BUILDING_GROUP) != null


## Load the scenes, one at a time (_request_next), and list the mines' meshes and a person's shaders: once
## SSS_PRIMER was drawn and no menu stage is being built (waits_for_menu_stage).
func _request_loads() -> void:
	if Stage.recorded() != Stage.signature():
		for path in first_launch_only():
			_first_only[path] = null
	for path: String in each_launch() + _first_only.keys():
		if not _held.has(path) and ResourceLoader.exists(path):
			_loading.append(path)
	# Last: the bodies' scenes, read for their values only (SystemScenes.remember_values), never kept.
	for path: String in SystemScenes.all_body_paths():
		if not path in _loading and ResourceLoader.exists(path):
			_body_paths[path] = true
			_loading.append(path)
	_wanted = _loading.size()
	BootTrace.step("warmup: %d loads asked for, one at a time" % _wanted)
	_request_next()
	_queue(FIXED, fixed_surfaces(), [], [])


func _process(_delta: float) -> void:
	_frames += 1
	_take_loaded()
	if not _signs.is_empty():
		NeonSign.shared_mesh(_signs.pop_back())
	_step_compute()
	_show_progress()
	if not _compiled():
		return  # what was put out last is still compiling: nothing new meanwhile, the frames go on
	for node in _batch:
		node.queue_free()
	_batch.clear()
	for path in _put_out:
		_settle(path)
	_put_out.clear()
	if _primer != null:
		if not _primer.visible:
			_primer.visible = true  # its pipelines are ready: drawn this frame, the SSS turned on
			BootTrace.step("warmup: drawing the SSS primer")
			return
		if _picture == null:
			_picture = PrimerScript.new(_viewport, _viewport.get_camera_3d(), get_tree().root,
					PrimerScript.effects_of(SettingsManager.render))
		if _picture.advance():
			return
		_picture = null
		_primer.queue_free()  # drawn: the shaders and pipelines it made Godot redo were queued in that render
		_primer = null
		_put_out_at = _frames - 1
		BootTrace.step("warmup: SSS primer drawn, recompiling for it")
		return
	if not _requested:
		if waits_for_menu_stage(get_tree()):
			if not _said_waiting:
				BootTrace.step("warmup: waits for the menu stage")
				_said_waiting = true
			return
		_requested = true
		_request_loads()
		return
	if _loading.is_empty() and _person_step < PERSON_DONE:
		BootTrace.step("warmup: person, step %d" % _person_step, true)
		_step_person()
		return
	if not _next.is_empty():
		for entry: Array in _next:  # their shaders are compiled: put out, their pipelines compile
			for material: Variant in entry[1]:
				_batch.append(_instance(entry[0], material) if entry[0] != null else _use(material))
			_meshes_done += 1
			_put_out.append(entry[2])
		BootTrace.step("warmup: pipelines of %d/%d meshes" % [_meshes_done, _meshes_done + _to_draw.size()], true)
		_next.clear()
		_put_out_at = _frames
		return
	var started: int = Time.get_ticks_msec()
	for i in mini(MESHES_PER_BATCH, _to_draw.size()):
		if i > 0 and Time.get_ticks_msec() - started > FRAME_BUDGET_MS:
			break
		var entry: Array = _to_draw.pop_front()  # in the order they came: what is over with (count) grows steadily
		var materials: Array = []
		for material: Variant in ([null] if (entry[1] as Array).is_empty() else entry[1]):
			if material is Shader:
				(material as Shader).get_rid()  # starts compiling it, on the workers
			materials.append(_material(material))
			_start_compiling(entry[0], materials.back())
		_next.append([entry[0], materials, entry[2]])
		_put_out_at = _frames  # nothing drawn: the marker queued next frame waits for the shaders
	if _loading.is_empty() and _to_draw.is_empty() and _next.is_empty() and _batch.is_empty() \
			and _signs.is_empty() and _computes.is_empty() and _compute_task == -1 and _put_out_at == -1:
		if not _first_only.is_empty():
			for path: String in _first_only.keys().slice(0, LET_GO_PER_FRAME):
				_first_only.erase(path)
			if _first_only.is_empty():
				_marker = PerfTasks.add_task("warmup:trim", _give_back.bind(load(HEAP_TRIM_SCRIPT).new()), false, "Warmup memory")
			return
		print("[Warmup] %d scenes ready, their pipelines compiled" % _ready_count)
		BootTrace.finish(get_tree(), "warmup: done, %d scenes ready" % _ready_count)
		_done = true
		_viewport.queue_free()
		if _label != null:
			_label.get_parent().queue_free()
		set_process(false)


## Whether the pipelines of what was put out are compiled: a render meets it in the frame it was put out in,
## which queues them; the next frame queues a high-priority marker task behind them, and once that has run,
## so have they (the queue is first in, first out). False meanwhile.
func _compiled() -> bool:
	if _put_out_at != -1 and _frames > _put_out_at:
		_marker = PerfTasks.add_task("warmup:marker", _mark, true, "Warmup pipelines")
		_put_out_at = -1
		return false
	if _marker != -1:
		if not WorkerThreadPool.is_task_completed(_marker):
			return false
		PerfTasks.wait(_marker, "warmup")
		_marker = -1
	return _put_out_at == -1


static func _mark() -> void:
	pass


## The memory all that compiling took and freed, given back to the system ([param trim]: HeapTrim, Linux only): 2.4 GiB of it
## stayed with the game at the end of a first launch (2027-01-01).
static func _give_back(trim: RefCounted) -> void:
	trim.call("Trim")


## Start compiling the shaders [param mesh] is drawn with in [param material] (its own surfaces' when null),
## on the workers, without drawing it.
static func _start_compiling(mesh: Mesh, material: Variant) -> void:
	if material != null:
		_compile(material as Material)
		return
	for surface in mesh.get_surface_count():
		_compile(mesh.surface_get_material(surface))


## Start compiling [param material]'s shader and its next passes', without making the material itself: a new
## material is set up at the next draw, which waits for its shader. A ShaderMaterial's shader started compiling
## when it was loaded. A StandardMaterial3D makes its shader when first asked for it, and get_rid would make
## the material too: inspect_native_shader_code is the one call that makes the shader alone (it also asks the
## editor's shader viewer to show it, a group that does not exist in the game).
static func _compile(material: Material) -> void:
	while material != null:
		if not material is ShaderMaterial:
			material.inspect_native_shader_code()
		material = material.next_pass


## [param material] on a hidden ColorRect, for a shader drawn on no mesh: what the game's first material in it would wait for is
## then made. Put out once its shader is compiled, like a mesh: a material in use makes the next frame wait for its shader, and
## behind the whole queue that was 60 s in one frame (2027-01-01).
func _use(material: Material) -> ColorRect:
	var rect := ColorRect.new()
	rect.visible = false
	rect.material = material
	add_child(rect)
	return rect


## One compute shader at a time, on a worker, beside the rest. High priority, as the marker: queued behind everything else, these
## 6 s of work made a first launch 45 s longer (335 s, 290 s since; 2027-01-01).
func _step_compute() -> void:
	if _compute_task != -1:
		if not WorkerThreadPool.is_task_completed(_compute_task):
			return
		PerfTasks.wait(_compute_task, "warmup")
		_free_compute()
		_settle(_compute_from)
	if _computes.is_empty():
		return
	var rd := RenderingServer.get_rendering_device()
	if rd == null:  # the Compatibility renderer: no compute
		for entry: Array in _computes:
			_settle(entry[2])
		_computes.clear()
		return
	var entry: Array = _computes.pop_front()
	_compute_from = entry[2]
	if _compute_from in WorldSurfaces.WITH_RAYS and not rd.has_feature(RenderingDevice.SUPPORTS_RAY_QUERY):
		_settle(_compute_from)
		return
	_compute_task = PerfTasks.add_task("warmup:compute", _compile_compute.bind(rd, entry[0], entry[1], _compute_made), true,
			"Warmup compute shader")


func _free_compute() -> void:
	_compute_task = -1
	var rd := RenderingServer.get_rendering_device()
	for rid in _compute_made:
		rd.free_rid(rid)
	_compute_made.clear()


## Makes the pipeline of compute shader [param called], from [param source] (RDShaderFile, or its GLSL), into [param made]
## (the pipeline, then its shader: the order they are freed in): the driver then has it in its cache. Any thread.
static func _compile_compute(rd: RenderingDevice, called: String, source: Variant, made: Array[RID]) -> void:
	var spirv: RDShaderSPIRV
	if source is RDShaderFile:
		spirv = (source as RDShaderFile).get_spirv()
	else:
		var text := RDShaderSource.new()
		text.language = RenderingDevice.SHADER_LANGUAGE_GLSL
		text.source_compute = source
		spirv = rd.shader_compile_spirv_from_source(text)
	if spirv == null or spirv.compile_error_compute != "":
		push_warning("[Warmup] %s: %s" % [called, spirv.compile_error_compute if spirv != null else "no compute shader"])
		return
	var shader := rd.shader_create_from_spirv(spirv, "warmup_" + called)
	if shader.is_valid():
		made.append(rd.compute_pipeline_create(shader))
		made.append(shader)


## A shader put out on its own gets its material here, when put out: making it translates the shader.
static func _material(what: Variant) -> Variant:
	if what is Shader:
		var material := ShaderMaterial.new()
		material.shader = what
		return material
	return what


## One scene loaded since: kept, its meshes listed, its layout's signs read (one a frame: a layout read here
## takes a second).
func _take_loaded() -> void:
	for path: String in _loading.slice(0, 1):
		var status := ResourceLoader.load_threaded_get_status(path)
		if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		_loading.erase(path)
		if _loading.is_empty() and _wanted > 0:
			BootTrace.step("warmup: all %d loaded, compiling their pipelines" % _wanted)
		_request_next()
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			var loaded: Resource = ResourceLoader.load_threaded_get(path)
			# A body's scene: its values read, the scene let go. Kept, it kept its PlanetData alive for the
			# session, a body made again reused it, and the game corrupted its heap at quit (2026-11-24).
			if _body_paths.has(path):
				SystemScenes.remember_values(path, loaded as PackedScene)
				_over_with += 1
				return
			_ready_count += 1
			var surfaces := surfaces_of(path, loaded, _seen)
			var by_use := by_use_of(path, loaded)
			if _first_only.has(path):
				_first_only[path] = [loaded, surfaces, by_use]
			else:
				_held[path] = loaded
			if LAYOUTS.has(path):
				_signs.append_array(LayoutData.of(path)["signs"])
			_queue(path, surfaces, by_use, compute_of(path, loaded))
		else:
			_over_with += 1  # cannot be loaded
		return


## What [param path] has to compile, queued: its surfaces, its shaders compiled by their use, its compute shaders.
func _queue(path: String, surfaces: Array, by_use: Array, computes: Array) -> void:
	for entry: Array in surfaces:
		_to_draw.append([entry[0], entry[1], path])
	for shader: Shader in by_use:
		_to_draw.append([null, [shader], path])
	for entry: Array in computes:
		_computes.append([entry[0], entry[1], path])
	_left[path] = surfaces.size() + by_use.size() + computes.size() + 1
	_settle(path)  # the one more: itself, loaded


## One less to compile for [param path]; over with at the last.
func _settle(path: String) -> void:
	_left[path] -= 1
	if _left[path] == 0:
		_left.erase(path)
		_over_with += 1


## How far the warm-up is, out of how much: what it loads, each over with once all its shaders are compiled, the fixed_surfaces
## and the steps of the person. The total is its own lists', known before the first load: a shader added to them counts. (0, 0)
## before it knows them.
func count() -> Vector2i:
	return Vector2i(_over_with + _person_step, _wanted + 1 + PERSON_DONE) if _requested else Vector2i.ZERO


## Load the first scene still wanted, on one worker thread and without sub-threads; the next once it is in.
## All at once, with sub-threads, they deadlocked in exported games (2026-11-19): a mesh made on a loader
## thread waits for its pipelines (mesh_generate_pipelines), and a worker that waits runs other tasks
## meanwhile -- another scene's load, which then waited for the GDScript loading lock held below it. The
## warm-up never ended, its scenes were never warmed, and their loads hung for good.
func _request_next() -> void:
	while not _loading.is_empty():
		if ResourceLoader.load_threaded_request(_loading[0], "", false) == OK:
			BootTrace.step("warmup: loading %d/%d %s" % [_wanted - _loading.size() + 1, _wanted, _loading[0]], true)
			return
		_loading.pop_front()  # cannot be loaded: skipped
		_over_with += 1


## A person (hidden): a baked body is built at run time (HumanAppearance), so no scene names its skin, eye and
## hair materials, and the first avatar seen froze the game to compile them. Its imported body is put out
## first (every avatar shows it until its own is baked), then the baked one, in its close-up materials, then
## its far ones -- each once its shaders are compiled: the baked body swapped in before held the main thread
## 6.6 s (2026-11-19).
func _step_person() -> void:
	match _person_step:
		0:
			_person = (load(PERSON_SCENE) as PackedScene).instantiate()  # not in the tree yet: nothing runs
			var skeletons: Array[Node] = _person.find_children("*", "Skeleton3D", true, false)
			if _person.get_node_or_null(^"HumanAppearance") == null or skeletons.is_empty():
				_person.free()
				_person = null
				_person_step = PERSON_DONE
				return
			HumanMeshCache.set_template(skeletons[0] as Skeleton3D)  # as its HumanAppearance does in the tree
			# The materials its CharacterAnimator gives the imported body (CharacterMaterials.apply), made
			# here without being set: a mesh given one makes it at once, and the next draw waits for its shader.
			for node in _person.find_children("*", "MeshInstance3D", true, false):
				var mesh := node as MeshInstance3D
				if mesh.mesh == null:
					continue
				for surface in mesh.mesh.get_surface_count():
					var source := mesh.mesh.surface_get_material(surface) as BaseMaterial3D
					_compile(CharacterMaterials.material_for(CharacterMaterials.role_of(String(mesh.name)), source))
			_person_look = CharacterAppearance.preset("default_male")
			_put_out_at = _frames
			_person_step = 1
		1:
			(_person as Node3D).visible = false
			_viewport.add_child(_person)  # its imported body, in its materials, met by this frame's render
			_put_out_at = _frames
			_person_step = 2
		2:
			if not HumanBuilder.warm():
				return
			HumanMeshCache.poll()
			var baked: HumanBuilder.Baked = HumanMeshCache.request(_person_look)
			if baked == null:
				return
			# The inside of the mouth is the live head's alone (a face seen close up): not in this bake, met then.
			var live_only: Array = [StringName(HumanBuilder.MOUTH_ZONE)]
			for near in [true, false]:
				for what: Variant in baked.surface_assets + baked.head_surface_assets + live_only + [baked.hair_asset]:
					if what != null:
						_compile(CharacterMaterials.human_material(what, _person_look, near))
			_put_out_at = _frames
			_person_step = 3
		3:
			# Baked: swapped in at once, in its close-up materials, met by this frame's render.
			(_person.get_node(^"HumanAppearance") as HumanAppearance).set_appearance(_person_look)
			_put_out_at = _frames
			_person_step = 4
		4:
			_batch.append_array(portrait_surfaces().map(func(surface: Array) -> Node: return _instance(surface[0], surface[1])))
			_put_out_at = _frames
			_person_step = 5
		5:
			(_person.get_node(^"HumanAppearance") as HumanAppearance).set_detail(false)
			_put_out_at = _frames
			_person_step = 6
		_:
			_person.queue_free()
			_person = null
			_person_step = PERSON_DONE


## How far it is (0..1): the scenes loaded for one half, the meshes drawn for the other. Pure.
static func progress(wanted: int, loading: int, drawn: int, to_draw: int) -> float:
	var loaded: float = 1.0 if wanted == 0 else float(wanted - loading) / float(wanted)
	var compiled: float = 1.0 if drawn + to_draw == 0 else float(drawn) / float(drawn + to_draw)
	return 0.5 * loaded + 0.5 * (compiled if loading == 0 else 0.0)


func is_done() -> bool:
	return _done


## The line in the menu's corner: shown while the menu is up, gone in the game (the work goes on).
func _show_progress() -> void:
	if _label == null:
		var layer := CanvasLayer.new()
		layer.layer = 100
		add_child(layer)
		_label = Label.new()
		_label.add_theme_font_size_override("font_size", 16)
		_label.modulate = Color(1.0, 1.0, 1.0, 0.7)
		_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(_label)
		_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 16)
		_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_label.visible = get_tree().get_first_node_in_group(MenuStage.GROUP) != null
	if not _requested:
		# Waiting for the menu stage (waits_for_menu_stage): a line without a figure, "0 %" for a minute would read
		# as a hang.
		_label.text = tr("%%MENU_WARMUP_WAITING")
		return
	var line: String = tr("%%MENU_WARMUP")
	if "%d" in line:  # a translation not imported yet comes back as its key, with nothing to fill
		line = line % roundi(100.0 * progress(_wanted, _loading.size(), _meshes_done, _to_draw.size()))
	_label.text = line


## [param mesh] in [param material], hidden in the viewport: its pipelines compile all the same.
func _instance(mesh: Mesh, material: Variant) -> MeshInstance3D:
	var shown := MeshInstance3D.new()
	shown.mesh = mesh
	shown.material_override = material
	shown.scale = Vector3.ONE / maxf(mesh.get_aabb().get_longest_axis_size(), 0.001)
	shown.visible = false
	_viewport.add_child(shown)
	return shown
