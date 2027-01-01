# gdlint: disable=max-public-methods
# The terrain manager's public surface, static helpers included, is what the rest of the planet calls.
@tool
class_name PlanetTerrain
extends Node3D
## Quadtree-based terrain manager for a planet.
##
## Uses **HEALPix NESTED** projection: 12 root base pixels, each recursively
## subdivided into a quadtree (4 children per pixel).  Leaf nodes are rendered
## as mesh chunks whose vertex density is driven by the LOD tier.
##
## **Multiplayer split**
##   • Client — visual MeshInstance3D chunks, no collision.
##   • Server — collision ConcavePolygonShape3D on a StaticBody3D for
##              LOD 0-1 chunks only.  A base SphereShape3D provides rough
##              collision at all distances.

## The terrain's collision bodies, which only the SERVER builds (the client has none): what must give the
## same answer on both sides leaves them out (MovingPart.free_reach).
const COLLISION_GROUP := &"terrain_collision"

## Emitted once when the first full set of visible chunks has been assembled.
signal initial_chunks_ready
## SERVER: the set of chunks this terrain WANTS (zone ∪ pins) changed. [param added] / [param removed]
## are chunk keys. Wanted, not assembled: the server streams the items standing on these chunks in and
## out (PropRegistry), and creates them while the collision is still being built — the ground-missing
## freeze holds their bodies until it lands. See residency_keys().
signal residency_changed(added: PackedStringArray, removed: PackedStringArray)
## The pads [param uuids], set aside for an elevation tile, have their altitude now: their TerrainPad
## comes back to seat its building and, on the server, persist the measure.
signal pads_caught_up(uuids: Array)

const BASE_PIXEL_COUNT := 12
## Seconds between full LOD-tree updates.
const UPDATE_INTERVAL := 0.25
## Disk cache of the client meshes of a body painted by Nova (see _nova_setup).
const NOVA_CACHE_BASE_DIR := "user://chunk_cache_nova/"
## _prefetch_look_ahead re-traverses only once its prediction has moved this far.
const PREFETCH_MIN_MOVE_M := 200.0
var _last_prefetch_cam := Vector3.INF
## Factor: subdivide when camera distance < chunk_diagonal * SUBDIVIDE_FACTOR.
const SUBDIVIDE_FACTOR := PlanetLod.SUBDIVIDE_FACTOR
## Back-face culling dot threshold (client only, skip chunks behind planet).
const BACKFACE_DOT := -0.3
## Extra angular margin (radians) added to the geometric horizon angle so
## chunks poking above the horizon (mountains, trees) aren't culled too early.
## ~0.02 rad ≈ 1.1° — covers ≈40 km at the planet surface.
const HORIZON_MARGIN_RAD := 0.02
## Seconds between editor camera tracking updates.
## Maximum concurrent recipe worker tasks (avoid flooding the thread pool).
const MAX_CONCURRENT_RECIPES := 8
## Maximum chunks assembled (MeshInstance3D + vegetation) per frame; ASSEMBLE_BUDGET_MS stops it first. A chunk
## read back assembles in ~0.1 ms, and 8 left 88 of them waiting all along a return to known ground (300 chunks/s
## at the ~37 fps of that moment, 2026-11-05).
const MAX_ASSEMBLE_PER_FRAME := 24
## Wall-clock budget of one assembly batch. A count alone let a warm-cache
## world entry sit at 5-20 fps for 25 s: eight chunks a frame at 5-20 ms each
## (`terrain_assemble=35-170ms` on every hitch line of the 2026-09-16 log), a
## rail chunk costing 400 ms on its own. The batch now stops once it has spent
## this long, and always assembles at least one chunk so the queue drains.
const ASSEMBLE_BUDGET_MS := 6.0
## Maximum concurrent server collision-chunk loading tasks (heightmap or shape phase).
const MAX_SERVER_CHUNK_TASKS := 4
## How long a frame may spend attaching finished collision chunks (us). At least one is attached.
const SERVER_ASSEMBLE_BUDGET_US := 8000
## The rendered frame that budget is for, when it ends, and whether a chunk was attached in it already.
var _server_assemble_frame: int = -1
var _server_assemble_end_us: int = 0
var _server_assemble_spent: bool = false
## Ring-buffer size for camera history (look-ahead prefetch).
const CAM_HISTORY_SIZE := 10
## Least distance (m) of a normal's height probes on a client (PlanetData.normal_probe_m).
const NORMAL_PROBE_M := 40.0
## How long a finer chunk takes to ease from its parent's shape into its own (ms).
const LOD_MORPH_MS := 600
## A chunk's four sides as HEALPix.get_neighbors_nest names them, and the PlanetChunk.STITCH_* bit of each.
const EDGE_SIDES := ["W", "E", "S", "N"]
const EDGE_BITS := [PlanetChunk.STITCH_LEFT, PlanetChunk.STITCH_RIGHT, PlanetChunk.STITCH_BOTTOM,
		PlanetChunk.STITCH_TOP]
## Closer than this (m), a chunk appears on its own shape at once: around the player, trees, rocks and roads are
## laid on that shape and would float while it eases. Past it the largest jumps were LOD 0 chunks too (83 of the
## 95 over 3.9 px, about 11 km away on a fast approach, 2026-11-08), so the tier is not the test.
const LOD_MORPH_NEAR_M := 1500.0
## Fast flight: [speed m/s, terrain mult]. From each speed on, the LOD distances beyond
## VIEW_DISTANCE_NEAR_M are scaled by that mult, as Graphics > Terrain distance does: 0.5 is
## one quadtree level coarser, 0.25 two. A fine ring the camera crosses in a few seconds
## is not worth building: at full detail the mesh tasks fall behind. They hold up to about 1 000 m/s
## (2026-11-05, i7-13700, unbuilt ground); from 150 m/s as before, the ground was half as fine in ordinary
## flight and took 8 s to come back after stopping. Trucks (~30 m/s) never reach the first step.
const SPEED_LOD_STEPS := [[1000.0, 0.5], [3000.0, 0.25]]
## A step already taken is left only below this share of its speed...
const SPEED_LOD_EXIT := 0.8
## Only chunks crossed in less than this (s) are coarsened so: a wider one is few, and stays in sight for long. Without it
## the scale reached the base pixels, their centres being thousands of km away: from 3 000 m/s on, the whole planet was
## drawn with 4 chunks, a coast as straight as their cells (2026-12-22).
const SPEED_LOD_CROSS_S := 8.0
## Nor is the chunk the camera flies over, this share of its width away or nearer: its centre being tens of km off, the scale
## put the camera, 6 km above the ground, over a chunk 94 km wide, for two seconds of a descent (2026-12-23).
const SPEED_LOD_OVER := 0.75
## ...and only once the speed has stayed there this long (ms): a ship easing off for a moment
## does not rebuild the fine ring just to drop it again.
const SPEED_LOD_HOLD_MS := 2000
## Then the detail comes back little by little, twice as far in this long (s). At once, every ring out to the horizon was
## cut again in the same update: 400 chunks to build and the whole landscape changing together (2026-12-22).
const SPEED_LOD_FINER_S := 8.0
## The LOD update's steps run under a time budget each (ms), so a leaf set that changes wholesale — the
## fast-flight scale switching, coming back to full detail after it — spreads over a few updates
## instead of one long frame: 30-60 ms frames for ~3 s on take-off, 105-135 ms on stopping (2026-10-02).
## Handing the chunks to the pipeline (_admit_pending): most time (ms) a frame spends on it. Done at each
## 4 Hz update under 6 ms, it admitted ~175 chunks/s (~115 us each), so ground already in the disk cache
## took 5-6 s to come back after a move, each read then taking only ~60 ms (2026-11-05).
const ADMIT_BUDGET_MS := 1.5
## A slow frame raises the admission and assembly budgets in proportion (frame time / 16.7 ms), up to this many
## times: they are a frame's, and at the 2-11 fps of a world entry (buildings and props arriving) the 486 chunks
## of the ground, all in the disk cache, waited 6-14 s in admission behind 1.5 ms of it a frame (2026-12-04).
## Spending the same share of a long frame changes nothing at 60 fps.
const SLOW_FRAME_BUDGET_MAX_SCALE := 4.0
## Only past this frame time (ms), a loading's: raised for any frame over 16.7 ms, the budgets held a flight over new
## ground at 25-35 fps, each slow frame giving the next one more to do (2026-12-22).
const SLOW_FRAME_MS := 60.0
## Chunks read or read and waiting for assembly at once, beyond which admission waits: what it admits
## faster than the assembly takes would only pile up, and go stale there if the camera moves on.
const ADMIT_MAX_UNASSEMBLED := 96
## Reads the disk-cache meshes: on threads of its own when the processor has few.
const LaneLoader := preload("res://scenes/globals/lane_loader.gd")
## Chunks this coarse or coarser (HEALPix nside) are the far shells: a handful covers a hemisphere, and with
## Nova one costs 1-27 s on a worker (2026-12-04 flight over tarsis_3: hp_n4_p49 26.6 s). They held the mesh
## slots, and every chunk near the camera that missed the cache waited 5-16 s behind them: they build in a lane
## of their own (_mesh_lane_for). They were never cached then (lines on whatever regions were merged, every pad
## of their area); they are now (PlanetData.get_grade_profile, RUNTIME_GROUND_MIN_NSIDE), built once per data.
const FAR_MESH_MAX_NSIDE := 8
## Far shells built at once, in their own lane.
const FAR_MESH_SLOTS := 1
## Near slots a far shell never borrows (_mesh_lane_for): kept for the ground the camera comes down to. A far shell
## borrows the others while no near chunk waits — from orbit, with a cold cache, a dozen shells of 1-2 min each
## went through the one far lane in turn and the planet stayed white for minutes (intro, 2026-12-14).
const NEAR_SLOTS_KEPT := 2
## The same while nothing of the planet is on screen yet (unseen), on a processor of FAR_LANE_OWN_THREADS threads
## or more, and on a smaller one, whose workers also load the scenes and the shaders.
const NEAR_SLOTS_KEPT_UNSEEN := 0
const NEAR_SLOTS_KEPT_UNSEEN_FEW_THREADS := 1
## A backlog drain that started nothing waits DRAIN_BARREN_BASE_MS << n before the next (n drains in a row, at
## most DRAIN_BARREN_MAX_STEPS: 32 ms, 64 ms… 1 s). See _drain_barren.
const DRAIN_BARREN_BASE_MS := 16
const DRAIN_BARREN_MAX_STEPS := 6
## Threads from which the far lane comes on top of the near slots; below, it is one of them (_near_slot_count).
const FAR_LANE_OWN_THREADS := 8
## Every stitch mask (PlanetChunk.STITCH_LEFT | RIGHT | BOTTOM | TOP).
const STITCH_MASKS := 16
## Most time (ms) a frame spends taking chunks off screen once what replaces them is there (_drain_retired).
const RETIRE_BUDGET_MS := 1.5
## Step 2, each phase: examining the chunks no longer desired, then taking them off screen. One not yet
## removed only stays on screen one update longer.
const STALE_BUDGET_MS := 4.0
## Registering a look-ahead result (_prefetch_step).
const PREFETCH_BUDGET_MS := 3.0
## How long a traversal trusts that a chunk's mesh is NOT in the disk cache before looking again.
const KNOWN_MISS_MS := 2000
## The mesh backlog and the assembly queue are ranked again (build_priority) once the view has turned
## PlanetLod.VIEW_RERANK_DOT since the last ranking, or once the camera has moved this far (m).
const QUEUE_RESORT_M := 200.0
## Most time (ms) a frame spends taking disk-cache reads over (_poll_cache_loads). Each costs a
## validation against the live surface; a fast flight over known ground finished hundreds at once,
## all in one frame (450-750 ms frames, 2026-10-02).
const CACHE_POLL_BUDGET_MS := 3.0

## Tolerance (m) for validating cached chunk geometry against the live surface
## (see _cached_geom_valid). Generous: cracks are ~200 m deep, the failure mode
## is 3000-6000 m off.
const _CACHE_GEOM_TOLERANCE_M := 1500.0

## Couches et masques, lus sur le SCRIPT et non sur le nœud autoload.
##
## L'autoload Globals n'est pas @tool : dans l'éditeur ses membres — constantes comprises —
## ne sont pas accessibles depuis le nœud, et chaque chunk assemblé y lèverait. Passer par
## le script résout les constantes à la compilation, dans l'éditeur comme en jeu, sans
## dupliquer les valeurs.
const GlobalsDefs := preload("res://scenes/globals/globals.gd")
const FAR_GROUND := preload("res://scenes/planet/far_ground.gd")
const STAND_IN_GROUND := preload("res://scenes/planet/stand_in_ground.gd")
const PLATEAU_BLOCKS := preload("res://scenes/planet/plateau_blocks.gd")
const CANAL_WALLS := preload("res://scenes/planet/canal_walls.gd")
const CANYON_BLOCKS := preload("res://scenes/planet/canyon_blocks.gd")
const CHUNK_WORK := preload("res://scenes/planet/chunk_work.gd")

## ── Editor ────────────────────────────────────────────────────────
## L'éditeur affiche EXACTEMENT les mêmes chunks que le jeu : même quadtree, mêmes LOD,
## même pipeline asynchrone, même streaming de tuiles — simplement autour de la caméra
## d'édition au lieu du joueur. Il n'y a donc plus de réglages de chunks propres à
## l'éditeur : une profondeur et un nombre d'anneaux fixés à la main ne montraient pas ce
## que le joueur verrait, et leur génération synchrone sur le fil de l'éditeur gelait
## celui-ci dès que les tuiles devaient être téléchargées.

## Maximum concurrent mesh-generation worker tasks.
## Set to 4 so all 4 HEALPix children of a split pixel compute in parallel.
@export_range(1, 8) var max_mesh_tasks: int = 4

## Visual mesh tasks of ALL client terrains together on the WorkerThreadPool: a third of its threads (at least one).
## A mesh task ends by writing the disk cache (ChunkDiskCache.write_mesh_pending), which reads the mesh back from
## the RenderingServer, and a worker thread's read-back waits for the main thread to serve it (see join_task).
## max_mesh_tasks is per terrain: the Nova game view builds every body of the system at once, 18 of them x 4 = 71
## tasks for 24 threads, and every thread of the pool sat in that read-back. A frame drawn meanwhile that needed
## the pool itself (the main thread then waits on a lock, not on the GPU) never ended, and no read-back was ever
## served: with tarsis_4's chunk cache filled, the game view hung at start-up every time (2026-11-26).
## The rest of the pool stays free for the engine and the cache reads.
static var _pool_mesh_budget := -1
## A chunk built in less than this (ms) stays out of the disk cache. Writing one reads it back from the graphics card, and
## a read-back holds the next frame until the card is done with all it was drawing: over new ground, 60 chunks a second
## built in 10 ms each, that halved the frame rate (30 against 52 images/s on tarsis_4, 2026-12-28). Back over known ground,
## the chunks are all there after the same 4 s, read or built.
const CACHE_FROM_BUILD_MS := 25.0
## The client terrains that have submitted mesh tasks, to count them all (_pool_mesh_tasks_in_flight).
static var _mesh_task_terrains: Array = []

## ── Editor navigation ─────────────────────────────────────────────
## Longitude (degrees) used by the "Go to lon/lat" button below.
@export var editor_goto_lon: float = 0.0
## Latitude (degrees) used by the "Go to lon/lat" button below.
@export var editor_goto_lat: float = 0.0
## Inspector button: put the viewport 200 m above the lon/lat above, upright,
## and update the x/y/z fields to match. Nothing else to press.
@export_tool_button("Go to lon/lat") var _goto_lonlat_action = _goto_lonlat
## Planet-local X/Y/Z used by the "Go to coordinates" button below. Any point
## in space is projected onto the surface along its direction from the centre.
@export var editor_goto_x: float = 0.0
## Planet-local Y (m) used by the "Go to coordinates" button below.
@export var editor_goto_y: float = 0.0
## Planet-local Z (m) used by the "Go to coordinates" button below.
@export var editor_goto_z: float = 0.0
## Inspector button: put the viewport 200 m above the x/y/z above, upright,
## and update the lon/lat fields to match.
@export_tool_button("Go to coordinates") var _goto_coords_action = _goto_coordinates
## When enabled, the editor camera fly speed and near/far clip planes are
## auto-tuned to the planet radius on load — essential for large planets,
## where the default 4 km far plane clips the whole surface.
@export var editor_auto_tune_camera: bool = true
## Inspector button: re-apply the camera auto-tune to the current planet now.
@export_tool_button("Tune camera to planet scale") var _tune_camera_action = _auto_tune_editor_camera

## ── Editor placement (used by the "Planet Tools" editor plugin) ───
## When snapping selected objects to the surface, also rotate them so their
## +Y axis points along the surface normal (radially outward). Disable to snap
## position only and keep the current rotation.
@export var editor_snap_align_to_normal: bool = true
## Extra height (metres) above the sampled surface for snapped objects — raise
## it if the object's origin sits above its base, lower it if it sits below.
## Read by the "Planet Tools" editor plugin's "Snap to surface" action.
@export var editor_snap_height_offset: float = 0.0

var planet_data: PlanetData
var stargrot_registry: CavePlanetRegistry
var is_server: bool = false

## Cached editor camera position (planet-local) to detect movement.
## Grace period (seconds) after a "Go to biome" to prevent camera tracking
## from immediately overwriting the biome-centred preview.

## ── Editor biome navigator ────────────────────────────────────────
## Populated from BiomeQuery on initialize; drives the dynamic dropdown.
var _editor_biome_entries: Array[Dictionary] = []
## Currently selected biome index in the dropdown (-1 = none).
var _editor_selected_biome_idx: int = -1
## Marker node dropped at the last "Go to" point (not saved, not selected).
var _editor_biome_focus: Node3D = null

## Camera altitude above the ACTUAL (crack-aware) terrain surface, sampled
## once per LOD update in _update_terrain and reused by every _traverse call.
## Metrics measured against sea level are wrong on high terrain: tarsis_3's
## plateau sits ~5.6 km above the sea-level radius, which inflated every
## distance by that much and stopped the quadtree from ever reaching its
## finest depth (so the render could never match the always-finest collision).
var _cam_alt_above_surface: float = 0.0
## Client: the last ground read whole under the camera (distance from the centre, m), and the camera there.
## See [method _ground_under_camera].
var _cam_ground_m: float = 0.0
var _cam_ground_at: Vector3 = Vector3.INF
const CAM_GROUND_KEPT_M := 1000.0

## Graphics > Terrain distance: stretches (> 1) or compresses (< 1) the LOD distance of every chunk
## BEYOND this radius around the camera. Inside it the ground is always cut at full detail, so the
## render keeps matching the always-finest server collision under the player (see above).
const VIEW_DISTANCE_NEAR_M := 200.0
## Graphics > Terrain distance, re-read once per LOD update (client only; the server keeps 1.0 and
## so its traversal, cache keys and all, is exactly what it always was).
var _terrain_mult: float = 1.0
## The fast-flight share of the terrain mult (SPEED_LOD_STEPS; 1.0 below the first step and
## on the server), and since when a finer one has been due (-1: none).
var _speed_lod_scale: float = 1.0
## The width (m) from which a chunk escapes it (speed_lod_span; 0: none is coarsened).
var _speed_lod_span: float = 0.0
## Where a client keeps its meshes. Read by initialize, before the cache opens: opening it under another key
## clears the folder.
var mesh_cache_base: String = ChunkDiskCache.BASE_DIR
var _speed_lod_finer_since: int = -1
## When the finer mult last moved (ms).
var _speed_lod_finer_at: int = 0
## client.ini debug_no_speed_lod, read once: -1 not read yet, 0 on, 1 off.
var _speed_lod_off: int = -1
## Chunks the last LOD update wanted on screen (see desired_chunk_count).
var _desired_count: int = 0

var _chunks_node: Node3D
## CLIENT: the level sea of a body that has one (PlanetData.sea_surface), null elsewhere.
var level_sea: PlanetSea
var _collision_body: StaticBody3D
var _chunk_cache: ChunkDiskCache

# chunk_key → { key, nside, ipix, depth, center, lod,
#               mesh_instance?, collision_shape? }
var _active_chunks: Dictionary = {}

## Bridges, keyed by SPAN — not by chunk. A deck must outlive the chunk that
## happened to trigger it: ownership used to be the quadtree LEAF, which is
## distance-driven, so the same span was owned by a coarse parent and its finer
## child at the same time (two exactly coincident StaticBody3Ds under the
## wheels) and was freed then rebuilt at every LOD flip (a hole in the deck a
## vehicle drives into). Keyed at export_nside instead, a bridge is built once
## and freed only when the LAST chunk that references it goes away.
var _bridge_nodes: Dictionary = {}        # span_key → Node3D
var _bridge_owners: Dictionary = {}       # span_key → { chunk_key: true }
var _bridge_orphan_since: Dictionary = {} # span_key → msec it lost its last owner
## Client: the bridge decks and village fences far from the camera are out of the physics space, back in
## as it comes near (ClientColliderRange). Nothing on a client queries them from afar.
var _far_colliders := ClientColliderRange.new()

## Prochain rattrapage des travées affamées, en ms depuis le boot. Voir
## [method _poll_starved_bridge_plans].
var _next_bridge_retry_ms: int = 0
## Intervalle entre deux tentatives de rattrapage. Assez court pour que le pont existe bien
## avant qu'un joueur n'atteigne le gouffre, assez long pour ne rien peser.
const BRIDGE_RETRY_INTERVAL_MS := 2000
## The crossings are looked at a few at a time, more often: a frame does not wait for thousands of them.
const BRIDGE_CATCH_UP_MS := 200
const BRIDGE_CLIENT_BUDGET_USEC := 2000
const BRIDGE_SERVER_BUDGET_USEC := 10000
## Same catch-up for the profiled lines (railways, graded roads), whose tiles
## are far more numerous than a bridge's: see [method _poll_starved_grade_profiles].
var _next_grade_retry_ms: int = 0
## Same catch-up for the terrain pads waiting on an elevation tile.
var _next_pad_retry_ms: int = 0
## The tiles still to look at in the pass under way (PlanetData.starved_pad_tiles).
var _pad_retry_tiles: Array[int] = []
## How long a physics step may spend looking at them (us), one tile at least. A look costs 0.2-0.4 ms and a
## server waits for the tile of every village nobody is near: 118 on tarsis_3, ~2 s a pass at this pace.
const PAD_RETRY_BUDGET_US := 500
## Bumped every time a profile is born late. A mesh task stamped with an
## older generation was built without that profile: its result is dropped if
## the chunk stands on the line, so the chunk is queued again with the bed.
var _grade_generation: int = 0
## Export tiles (and neighbours) of every line whose profile was born late.
var _grade_reborn_tiles: Dictionary = {}
## Finest-level pixels reached by a terrain pad that appeared, moved or went this session, and the counter of
## those changes: what the client's rebuilds and the server's collision count on. Whether a mesh built in the
## meantime is stale is told by what it lists (RUNTIME_GROUND_META, _runtime_ground_fits), not by them.
var _pad_dirty_pixels: Dictionary = {}
## Its own counter, NOT _grade_generation: every building entering GORC range
## registers a pad, and a shared counter made each of those registrations drop
## every mesh in flight along the whole railway (hundreds of tiles) as well.
var _pad_generation: int = 0
## The mesh meta listing the ground laid at run time a chunk was built with (PlanetData.runtime_ground_of_chunk),
## saved with it in the disk cache: see [method _runtime_ground_fits].
const RUNTIME_GROUND_META := &"runtime_ground"
## Ids (runtime_ground_of_chunk's) of the ground laid at run time that went away this session: a cached mesh
## still listing one is drawn again without it. Session only -- what went away while the player was not
## there was never heard of, and a client keeps a building that only left its zone (Client._retire).
var _runtime_ground_gone: Dictionary = {}
## [RuntimeGround] lines printed this session, and how many at most.
var _runtime_ground_diff_lines := 0
const RUNTIME_GROUND_DIFF_LINES := 60
## CLIENT: how often the chunks under newly registered pads are rebuilt (ms). A city's buildings enter
## GORC range one after the other: rebuilt per pad, the same chunks were thrown away and built again
## over and over. A pad on its own still goes at once; a burst waits for the next period, together.
const PAD_REBUILD_INTERVAL_MS := 1000
## CLIENT: the finest-level pixels waiting for that period, and why (the rebuild's log line).
var _pad_rebuild_pending: Dictionary = {}
var _pad_rebuild_why: String = ""
## CLIENT: not before this time (Time.get_ticks_msec), the next rebuild under pads.
var _next_pad_rebuild_ms: int = 0
## Between begin_terrain_pad_batch and end_terrain_pad_batch: where the pads registered meanwhile go.
var _pad_batch_open: bool = false
## CLIENT: the pads waiting for their measure (queue_terrain_pad), by uuid: {rec, pad, gen, sent}.
var _pad_queue: Dictionary = {}
var _pad_queue_gen: int = 0
## CLIENT: the measures running on a worker: {id, items: [{uuid, gen, rec}], beds, out}.
var _pad_jobs: Array = []
## CLIENT: measured pads waiting for their share of a frame's registration (PAD_SHARE).
var _pad_ready: Array = []
var _pad_pumping: bool = false
## CLIENT: at most this many measured pads registered in one frame (one index clone, one levelling and
## one road-cut merge each frame); the chunks they make stale are rebuilt once the last share is in.
const PAD_SHARE := 16
## SERVER: the pads applied within server_pad_window_ms, registered together (batch_terrain_pad): [{rec, pad}].
var _srv_pads: Array = []
var _srv_pads_since_ms: int = 0
var _srv_pads_pumping: bool = false
## SERVER: how long (ms) the pads of buildings arriving are gathered before they are registered together
## (a variable: the tests take 0, a pad then registered on the next frame).
static var server_pad_window_ms: int = 500
## SERVER: at most this many of them registered in one frame (each is measured: ~3 ms).
const SERVER_PAD_SHARE := 32
var _pad_batch: Array = []
## The pixels the shares of a layout's pads made stale, until they are all registered.
var _pad_shares_dirty: Dictionary = {}

## Grace period before an unreferenced bridge is actually freed.
##
## A chunk whose LOD merely changed is REMOVED and re-queued under the SAME key
## (_update_terrain step 3), and the rebuild is asynchronous. Freeing on the
## last release would therefore still take the deck's collision away for as long
## as the rebuild takes — on the server, a hole in the bridge. Waiting a few
## seconds costs one idle mesh and makes that impossible.
const BRIDGE_GRACE_MS := 5000
## Client: a deck is 35-80 ms of geometry (ClientPerf asm:bridge_spawn,
## 2026-09-24), and a chunk streaming wave asks for up to twenty at once —
## 700 ms frames when built in line, still 6 fps when built one per frame.
## Decks further than this from the camera go to _bridge_spawn_queue and their
## geometry is built on a worker (BridgeSpawner.build_geo), nearest first, at
## most BRIDGE_MAX_TASKS at a time; closer ones are built at once, so a
## vehicle never reaches a gorge before its deck.
const BRIDGE_SPAWN_NOW_M := 400.0
const BRIDGE_MAX_TASKS := 2
## span key → span, waiting for a worker (client only).
var _bridge_spawn_queue: Dictionary = {}
## span key → {task_id, prep, result: [geo]}, geometry being built.
var _bridge_tasks: Dictionary = {}
## Last rendered frame the client pipeline ran in, and the wall-clock stamp of
## the last LOD update (see _physics_process).
var _last_poll_frame: int = -1
var _last_update_msec: int = 0
## _balance_and_stitch memo: the last traversal's leaves (key → lod) and what
## the pass answered for it (leaves it split in, masks it set).
var _bal_prev_trav: Dictionary = {}
var _bal_prev_out: Dictionary = {}
var _bal_prev_removed: Array[String] = []
var _initialized: bool = false

## Server fixed-collision mode: all export-nside chunks loaded at startup.
## Maps chunk_key → per-chunk StaticBody3D (see _make_chunk_collision_body).
var _server_collision_chunks: Dictionary = {}
## The ground a chunk being rebuilt still stands on until its replacement is assembled: key -> {body,
## features}. A rebuild has to leave no hole: whatever drives there would fall into the safety net.
var _server_stale_chunks: Dictionary = {}
## True once _server_load_prebaked_collision() has finished.
var _server_collision_loaded: bool = false

## Pinned chunks that must never be evicted while pinned (e.g. an active
## RigidBody3D resting on them).  key → rank (0 = under a body, the higher
## the farther from one: the build order).  Pinned chunks are loaded
## on the next set_resident_chunks() / set_pinned_chunks() and outlive
## the zone-driven desired set until the pin is released.
var _pinned_chunks: Dictionary = {}
## Last desired set received from server.gd (zone residency).  Cached so
## set_pinned_chunks() can recompute the effective resident set without
## requiring server.gd to re-push the zone keys every tick.
var _last_desired_keys: PackedStringArray = PackedStringArray()
## SERVER: when the tiles of each missing chunk were asked for last (TileResidency.prefetch_due), and the worker task asking
## for the last ones (_prefetch_zone), -1 when none.
var _prefetch_asked: Dictionary = {}
var _prefetch_task := -1
## zone ∪ pins as of the last _apply_residency, BEFORE the coarse chunks under fine pins are dropped:
## the items on a coarse tile are still wanted when finer collision replaces its ground.
var _residency_keys: Dictionary = {}
## How far (m) from its own chunk a block of the plateau may stand: its cell (PlateauBlocksNative.CellM).
const OVERHANG_M := 182.0

## ── Async recipe generation ──────────────────────────────────────
## Tracks WorkerThreadPool tasks for recipe heightmap generation.
## export_key → { task_id: int, result: Variant, done: bool, export_ipix: int }
var _pending_recipes: Dictionary = {}
## Chunks waiting for a specific recipe to finish before their mesh can be generated.
## export_key → Dictionary (chunk_key → chunk_info dict)
var _recipe_waiters: Dictionary = {}
## Recipes that need submission but couldn't because MAX_CONCURRENT_RECIPES was
## reached.  export_key → { export_ipix: int }
var _deferred_recipe_queue: Dictionary = {}

## ── Async mesh generation ─────────────────────────────────────────
## In-flight mesh generation WorkerThreadPool tasks.
## chunk_key → { task_id: int, result_ref: Array, info: Dictionary }
## result_ref is a single-element Array so the lambda can write into it.
var _mesh_tasks: Dictionary = {}
## Mesh-data computed and ready to be assembled into scene objects (main thread).
## Each entry: { info: Dictionary, mesh: ArrayMesh }
var _assemble_queue: Array[Dictionary] = []
## Mesh tasks allowed at once, worked out on first use (_mesh_slot_count).
var _mesh_slots: int = 0
## Set by a scene that waits for this ground behind a loading screen, until it shows it: the far shells may then
## take nearly every slot (_near_slots_kept). From orbit they are all there is to build, and the screen waits for them.
var unseen := false
## Cached by _near_slot_count.
var _near_slots: int = 0
## For ClientPerf: mesh tasks finished, their summed submit-to-collect time (µs), and chunks
## sent back to the backlog because their tiles were not on disk yet.
var _stat_mesh_done: int = 0
var _stat_mesh_usec: int = 0
var _stat_tile_waits: int = 0
## For ClientPerf: why a chunk did not come from the mesh disk cache — no file for it, no file
## for its stitch mask though one exists unstitched, excluded (pads), or the file was unusable.
var _stat_cache_absent: int = 0
var _stat_cache_other_stitch: int = 0
var _stat_cache_ineligible: int = 0
var _stat_cache_rejected: int = 0
## For ClientPerf: chunks drawn from a cache file of another stitch mask (_stand_in_stitch).
var _stat_cache_stand_in: int = 0
## For ClientPerf: cache files built without the ground laid at run time known there now (_runtime_ground_fits).
var _stat_cache_ground_moved: int = 0
## Chronométrage voulu -> affiché de chaque chunk (client, debug_perf ou --perf) ; null éteint.
var _arrival: ChunkArrival = null
## How long the last frame took (ms) without what the scaled budgets spent in it, and when this one began (us):
## see _frame_budget_ms.
var _last_frame_ms := 16.7
var _frame_start_us := 0
## What the assembly and the admission (the budgets _frame_budget_ms scales) spent of this frame (us).
var _budgeted_us := 0
## The modifier-pack tiles a cached chunk's assembly reads (its volcanoes, its caves' zones), decoded on a worker
## while the file is read: "mp_n<nside>_p<ipix>" → task id (_warm_modifier_tile).
var _modifier_warm_tasks: Dictionary = {}
## Overflow queue when max_mesh_tasks is reached.
var _mesh_task_backlog: Array[Dictionary] = []
## The keys in _mesh_task_backlog, for a duplicate test that does not walk it. It used to be scanned
## and fully re-sorted on EVERY insert: a fast flight queues hundreds of chunks in one LOD pass into a
## backlog of thousands, and one pass took 0.5-3.6 s of the main thread (ClientPerf steps:new, EVA
## flight 2026-10-01). Both the backlog and _assemble_queue are now kept in service order instead
## (_queue_insert, _queue_refresh).
var _backlog_keys: Dictionary = {}
## While _drain_backlog runs: the chunks it put back, kept out of the backlog until it is done.
var _backlog_draining: bool = false
var _backlog_held: Array[Dictionary] = []
## Drains in a row that started nothing (every chunk tried went back to wait for its tiles or lines), and the
## time (ms) before which the next one is not tried: a body whose tiles never come (9 far chunks of tarsis_4,
## 4.8 ms each, every frame: 43 ms of every frame, 14 fps standing still, 2026-12-09) asks again 32 ms later,
## then 64, up to 1 s (DRAIN_BARREN_MAX_STEPS). A chunk newly wanted asks at once.
var _drain_barren: int = 0
var _drain_next_ms: int = 0
## Where the camera looks, in the planet's frame (unit; zero on the server and in the editor).
var _view_dir_local: Vector3 = Vector3.ZERO
## The camera and view the backlog's and the assembly queue's priorities were last worked out for.
var _backlog_rank_at: Array = [Vector3.INF, Vector3.ZERO]
var _assemble_rank_at: Array = [Vector3.INF, Vector3.ZERO]
## Disk-cache meshes being read by ResourceLoader's threads (reported as chunk_cache_reading).
## chunk_key → { info: Dictionary, path: String }. A synchronous read cost
## 5-15 ms of main thread a chunk (~140 ms a second in a rebuild wave).
var _cache_loads: Dictionary = {}
## Chunk keys the last LOD update found to hand to the pipeline, the best LAST (_admit_pending). Rebuilt
## by each update, so it never holds more than one update's view of what is wanted.
var _admit_queue: Array[String] = []
## Keys of chunks found replaced by an assembly, to take off screen under RETIRE_BUDGET_MS. Waiting for
## step 2 of the next update (4 Hz, under STALE_BUDGET_MS) kept old and new ground stacked ~2 s longer.
var _retired: Array[String] = []
## Keys of the chunks on screen that the last LOD update did not want: each stays until what replaces it
## has all come, and is drawn as a stand-in meanwhile (StandInGround) — a
## coarse one stands metres over the real ground where it is hollow, a ceiling over a player under it.
var _stand_ins: Dictionary = {}

## ── Initial-load tracking ─────────────────────────────────────────
var _initial_ready_emitted: bool = false

## True while this planet's chunks are on the CELESTIAL render layer (whole-planet LOD >= 3 = a distant
## body) rather than the LOCAL layer (near = lit by the per-player sun). Tracked so the switch only
## re-tags chunks on a transition.
var _chunks_on_celestial: bool = false
## How much of Godot's sun the chunks take, the rest of the star's light being emitted by themselves: eased over SUNLIGHT_MS
## when the body leaves the celestial layer or before it goes there (_ease_sunlight).
var _sun_taken := 1.0
var _sun_eased_at := 0
var _leaving_sun := false
const SUNLIGHT_MS := 1800.0
## Editor: build the ground alone — no vegetation, rails, point-biome props, fumaroles, scree or bridges.
## Set by the Nova dock ("Aperçu léger"); applies to the chunks assembled from then on. Those spawns run on
## the main thread and were the editor's last long frames while the camera travels (up to 284 ms).
var editor_bare := false
## Editor: ground radius under the camera as last measured, and the worker task measuring it
## (_editor_measure_ground).
var _editor_ground_r := 0.0
var _editor_ground_task := -1
## The LOD morph for every terrain built from now on. Off only to compare with and without (a checking run).
static var lod_morph_enabled := true
## Nova scatter tasks still running (task id → true, or a chunk's stop flag: NovaScatter.lay_chunk's cancel),
## stopped and joined before the terrain goes (_exit_tree).
var _nova_scatter_tasks := {}
## Laying tasks (lay_chunk) running at once, at most. Each holds a core for seconds — a village's chunk for tens
## of seconds — and four of them for two minutes after an arrival left the main thread 23 → 32 ms a frame
## beside them (2026-11-27: session logs, [CPerfW] nova:scatter_chunk=400%). The nearest chunk goes first.
const NOVA_SCATTER_MAX_TASKS := 2
## A laying takes along the other layers its chunk owes while it looks at no more cells than this, what a layer of plants 3 m
## apart alone has on a chunk of 734 m. Its answer comes back through the main thread, four or five a frame whatever they hold: one a
## layer, the 12 200 of a lakeside (its chunks go down to 23 m, 1.4 ms for all their layers) took 20 s to come (2026-12-29).
const NOVA_JOB_CELLS := 65536
## How old (s) the urgency order of the waiting layings may be before it is made again (_nova_pick_order).
## A queue of thousands (in flight) is looked at up to four times less often: 13 ms for 7 600 of them.
const NOVA_PICK_REFRESH_S := 0.25
## How many of the most urgent waiting layings the order keeps: two run at a time, a few start in a refresh.
const NOVA_PICK_KEEP := 32
## Layings waiting for a task: job number → [the job that starts it, its stop flag, the chunk's MeshInstance3D id, its first
## layer (the one seen from farthest), its blocks (a mask a layer), the nearest of the first layer's (chunk frame), its layers].
## Layers that look at many cells go by themselves: the big rocks of a chunk (few cells, seen from afar, the ones that
## collide) do not wait behind its pebbles.
var _nova_scatter_waiting := {}
## The waiting layings by urgency, the most urgent LAST (pop_back), made at most every NOVA_PICK_REFRESH_S
## (nova_job_order): each laying started scanned all the waiting ones -- 4.7 ms with the 1 200 of a village
## arrival, ~190 times a frame as layings ended (cancelled ones end at once): 885 ms frames, 7.4 s of an
## arrival (2026-11-28). The urgency moves with the camera, slowly: a quarter of a second old is as good.
var _nova_pick_order: Array[int] = []
var _nova_pick_at_usec: int = 0
## _nova_job_seq when the order was made: a used-up order is made again only when layings came since.
var _nova_pick_seq: int = 0
## Layings running, the same entries: stopped as soon as their chunk is gone or their blocks are no longer wanted.
var _nova_scatter_started := {}
var _nova_scatter_running := 0
var _nova_job_seq := 0
## The plants of the chunks taken off screen, until those of the chunks in their place are laid.
var _plants_kept := PLANTS_KEPT.new()
## Camera position (planet frame) the scatter was last laid around, and how far it moves before the chunks'
## layers are looked at again; a laid layer is kept out to NOVA_KEEP times its view distance.
var _nova_laid_from := Vector3.INF
const NOVA_RELAY_STEP_M := 30.0
const NOVA_KEEP := 1.25
## In fast flight a layer seen from NOVA_AHEAD_FROM_M or more is laid ahead: as far as the camera goes in NOVA_AHEAD_S, at most
## NOVA_AHEAD_MOST of its view distance (laid as it came into view only, a forest came after the ship had passed).
const NOVA_AHEAD_FROM_M := 4000.0
const NOVA_AHEAD_S := 1.5
const NOVA_AHEAD_MOST := 0.6
## How fast the camera goes over the ground (m/s, _update_speed_lod).
var _cam_speed := 0.0
## Time given to making scatter nodes in one frame, milliseconds (and NOVA_NODES_MIN nodes whatever they
## take, so the queue always moves). A fine chunk has hundreds of nodes; a node takes about half a
## millisecond to make. Made at once they took 24 to 37 ms; 100 a frame, then 30, still left frames of
## 20 ms in flight (2026-11-20). The objects fade in from afar, so the frames a node waits are not seen.
const NOVA_NODES_MS := 2.0
const NOVA_NODES_MIN := 3
## Time given in one frame to looking at the chunks again after the camera moved a step, milliseconds.
const NOVA_RELAY_MS := 1.5
## Seen from higher than this (m), the scatter leaves its time to the ground coming in the same frame
## (nova_share): what it lays is still far below, and the two together made 25-40 ms of a frame (2026-12-22).
const NOVA_YIELDS_ABOVE_M := 120.0
const NOVA_LEAST_SHARE := 0.25
## Nearer than this share of its view distance, a block's rocks come out of the ground rather than all at once.
const NOVA_GROW_WITHIN := 0.8
## A block gets its nodes from this share of its view distance on: a layer is laid as far as its biggest model is
## seen, and the nodes of the smaller ones, still out of sight, kept those in front of the camera waiting.
const NOVA_NODE_WITHIN := 1.15
## Added to an object's distance when it is weighed against how far it is seen (nova_urgency), metres: with the
## camera inside several layers' blocks, the big rocks come before the pebbles.
const NOVA_NEAR_M := 20.0
## Scatter blocks laid whose node is not made yet: number -> [the chunk's MeshInstance3D id, the block's key
## (NovaScatter.lay_chunk), its box (chunk frame), how far it is seen, the chunk's "nova_epoch"].
var _nova_owed := {}
## The most urgent of them, the most urgent LAST, and when the order was made (as _nova_pick_order).
var _nova_owed_order: Array[int] = []
var _nova_owed_at_usec: int = 0
var _nova_owed_seq: int = 0
var _nova_node_budget := 0
var _nova_node_deadline := 0  # ticks (usec) the frame's nodes are made until
## The chunks still to look at since the camera last moved a step (their info dictionaries).
var _nova_relay: Array = []
## client.ini debug_perf: how often the [NovaC] lines say what the scatter holds round the camera (_nova_diag),
## milliseconds, and how far round it.
const NOVA_DIAG_MS := 2000
const NOVA_DIAG_NEAR_M := 30.0
var _nova_diag_msec := 0

## World-space direction from THIS planet to the system star, computed in double precision (exact at
## ~3e10, unlike a float32 world_pos). Fed per-chunk to the terrain shader so distant chunks — which get
## no Godot light on the celestial layer — light themselves from the REAL star direction. Refreshed each
## terrain update; ~static while the planet does not orbit.
var _star_dir_world: Vector3 = Vector3.UP
## The sines of the star's height between which this body's light reddens (AtmosphereProfile.evening_sines), for the stones whose
## colour turns with it. Without a profile: as the star sets.
var _nova_evening := Vector2(0.0, 0.01)

## How much of this body's air the client draws, from how big it looks (client only, null without air).
var _atmosphere_lod: AtmosphereLod = null

## ── Look-ahead prefetch ───────────────────────────────────────────
## Ring-buffer of recent camera positions (planet-local) for velocity estimation.
var _cam_history: PackedVector3Array = PackedVector3Array()
## When each of _cam_history was taken (ms). An update comes at least UPDATE_INTERVAL after the last, later on a
## slow frame: at 15 images/s a steady 800 m/s read as 1 000, enough to coarsen the ground in mid-approach.
var _cam_history_ms: PackedInt64Array = PackedInt64Array()
## Chunks easing from their parent's shape: key -> when they appeared (ms).
var _morphing: Dictionary = {}
## Last known camera position in planet-local space (for distance priority).
var _last_local_cam: Vector3 = Vector3.ZERO
## The leaf set the last traversal + balance produced, and what it was computed for. Both depend only
## on the camera's place in the planet's frame and the terrain distance, so a camera that has not moved
## gets the same answer: the pass cost 10-14 ms four times a second standing still at the spawn —
## every one of the 17-34 ms frames of a quiet minute. The entries are SHARED with each pass's
## `desired`: nothing below may write into one — a chunk handed to the pipeline gets its own copy.
var _desired_cache: Dictionary = {}
var _desired_cache_cam: Vector3 = Vector3.INF
var _desired_cache_mult: float = -1.0
var _desired_cache_span: float = -1.0
## How far the camera may move (m) before any decision of the last traversal could change: the smallest
## gap, over every node it looked at, between the camera distance and the threshold that node was
## judged against (split, LOD tier, backface, horizon). Measured during the pass, so the reuse is exact:
## within it the same pass would give the same answer, and it shrinks on its own near a threshold.
## Speed needs no rule of its own: a truck spends the gap faster, so it recomputes more often.
var _desired_cache_slack: float = 0.0


## One traversal: its inputs, frozen when it starts — on the leaf-set worker, the main thread keeps
## updating the camera, _terrain_mult and _cam_alt_above_surface meanwhile — and what it measures.
## Built on the main thread by _new_pass.
class LodPass extends RefCounted:
	## Planet-local camera, its distance from the centre and its direction.
	var cam: Vector3
	var cam_r: float
	var cam_dir: Vector3
	var horizon_dot: float
	## Graphics > Terrain distance with the fast-flight share (_lod_mult), and without it: what a chunk
	## already in the mesh disk cache is cut by.
	var mult: float
	var full_mult: float
	## From this width (m) on, a chunk is cut by full_mult whatever the speed (speed_lod_span).
	var fast_span: float
	## Camera altitude above the real surface (_cam_alt_above_surface).
	var alt: float
	## The LOD tier edges (lod0..lod2_distance), for the slack.
	var tier_edges: PackedFloat64Array
	## node id → [centre dir, diagonal], kept across passes (_node_geom or _node_geom_prefetch).
	var geom: Dictionary
	## The leaves found: key → leaf record.
	var out: Dictionary = {}
	## Measure the slack (the main leaf set) or not (the look-ahead).
	var track_slack: bool
	## Running minimum of the gap to any threshold, in LOD-distance units (see _desired_cache_slack).
	var slack: float = INF
	## Chunks cut finer than the fast-flight scale allowed, their meshes being known.
	var known_splits: int = 0

	## The mult a chunk [param diag] across, [param dist] away, is judged by.
	func mult_of(diag: float, dist: float = INF) -> float:
		if full_mult == mult or diag >= fast_span:
			return full_mult
		gap(dist - diag * SPEED_LOD_OVER)
		return mult if dist > diag * SPEED_LOD_OVER else full_mult

	## Note a gap between a distance and the threshold it was judged against.
	func gap(value: float) -> void:
		if track_slack:
			slack = minf(slack, absf(value))

	## Note the gaps between [param dist] and every LOD tier edge.
	func tier_gaps(dist: float) -> void:
		if track_slack:
			for edge in tier_edges:
				slack = minf(slack, absf(dist - edge))


## Fast flight: (node id << 2 | LOD tier) → true when that chunk's unstitched mesh is in the disk
## cache, or the msec until which a miss stands (KNOWN_MISS_MS). Read and written by the traversal
## alone, one at a time; cleared with _node_geom.
var _known_mesh: Dictionary = {}
var _lod_result_known_splits: int = 0
## The worker computing the next leaf set (-1: none), and what it produced. A traversal and its balance
## read and write only these, _node_geom and the _bal_prev_* caches, and only one runs at a time.
var _lod_task: int = -1
var _lod_result: Dictionary = {}
var _lod_result_cam: Vector3 = Vector3.INF
var _lod_result_mult: float = -1.0
var _lod_result_span: float = -1.0
var _lod_result_slack: float = 0.0
var _lod_result_usec: int = 0
## Whether the running task computes a leaf set (else only a look-ahead traversal).
var _lod_task_desired: bool = false
## The look-ahead waiting for the next task, and the set the last task traversed for it.
var _pending_prefetch_cam: Vector3 = Vector3.INF
var _pending_prefetch_dot: float = -1.0
var _prefetch_result: Dictionary = {}
## A look-ahead result still being registered, a few per update (_prefetch_step); a newer one replaces it.
var _prefetch_todo: Array = []
## Where Step 2's examination of stale chunks resumes (it is budgeted: STALE_BUDGET_MS).
var _stale_cursor: int = 0

## Cache of feature nodes (caves) attached per chunk
## so we can free them when the chunk is unloaded.  key → Array[Node3D].
var _server_feature_nodes: Dictionary = {}
## Client / editor: one lava-lake + plume node per volcano (VolcanoFeatures),
## key -> {"node": Node3D, "chunks": {chunk key: true}, "vol": its Volcano, "fx": its lake and plume wanted} —
## refcounted by the chunks that own the summit, so overlapping LODs never draw two lakes. "node" is null while the
## volcano is too far to be seen (_look_at_volcanoes) or waits in _volcano_build_queue; "nothing": it has none to build.
var _volcano_nodes: Dictionary = {}
## Time (µs) of the next _look_at_volcanoes.
var _volcano_look_at: int = 0
## Keys of _volcano_nodes whose node is still to build (_pump_volcano_builds), a few a frame, nearest first.
var _volcano_build_queue: Dictionary = {}
## Key of _volcano_build_queue -> {"task": pool id (-1 once joined), "out": VolcanoFeatures.ground_of}: what its
## lake reads of the ground, worked out on a worker before it is built (VOLCANO_GROUND_TASKS at a time).
var _volcano_grounds: Dictionary = {}
## Client: the fine mesh fields of the Dying Mountain chains (_acquire_dm_chains),
## chain key -> {"node": DmFineField, "chunks": {chunk key: true}}.
var _dm_chain_nodes: Dictionary = {}
## Client: the shore cliffs' slabs band round the viewer (shore_slab_band.gd), made with the first shore field.
var _shore_band: Node3D = null
## Server: the fine collision tiles of the Dying Mountain reliefs and of the shore cliffs (dm_collision.gd), null where there are none.
var _dm_collision: RefCounted = null
## Canonical, bounded lava patches installed by authority; independent of chunk LOD.
var lava_runtime: Node3D
## A volcano's lake and plume show on chunks of this LOD or finer.
const VOLCANO_FEATURE_MAX_LOD := 4
## Main-thread time (ms) a frame spends building volcano nodes (_pump_volcano_builds), at least one a frame: a volcano
## costs ~100 ms (the ground's albedo, the lake's level), and a chunk of the Dying Mountain owns 50-90 of them —
## built in its assembly, they froze the intro 9-19 s at a time (2026-12-14).
const VOLCANO_BUILD_BUDGET_MS := 4.0
## Volcano ground readings (_start_volcano_grounds) running on the workers at once: the first reading of a tile
## costs 10-350 ms (its heights, Nova, the dune mask), which took the main thread at every volcano built until
## (vol:albedo, 2026-12-14); a few at a time leave the pool to the chunks.
const VOLCANO_GROUND_TASKS := 2
## Seconds between two looks at which volcanoes are near enough to have their nodes (_look_at_volcanoes).
const VOLCANO_LOOK_S := 0.25
## GPU bisection switches (client.ini, measurement only — they CHANGE WHAT YOU
## SEE): debug_no_volcano_fx hides the volcanoes' lava lakes, plumes and lights;
## debug_no_road_surfaces hides every road / lava crust surface. Read once.
static var _dbg_flags_read := false
static var _dbg_no_volcano_fx := false
static var _dbg_no_road_surfaces := false
## client.ini `debug_no_far_colliders`: far bridge decks and fences stay in the physics space, as before
## ClientColliderRange — to tell whether a stall comes from it.
static var _dbg_no_far_colliders := false


static func _read_dbg_flags() -> void:
	if _dbg_flags_read or Engine.is_editor_hint():
		return
	_dbg_flags_read = true
	_dbg_no_volcano_fx = ClientConfig.get_bool("debug_no_volcano_fx", false)
	_dbg_no_road_surfaces = ClientConfig.get_bool("debug_no_road_surfaces", false)
	_dbg_no_far_colliders = ClientConfig.get_bool("debug_no_far_colliders", false)
	if _dbg_no_far_colliders:
		print("[PlanetTerrain] !! debug_no_far_colliders=true — far bridge decks and fences stay in the physics space")
	if _dbg_no_volcano_fx:
		print("[PlanetTerrain] !! debug_no_volcano_fx=true — lava lakes, plumes and lights hidden")
	if _dbg_no_road_surfaces:
		print("[PlanetTerrain] !! debug_no_road_surfaces=true — road and lava crust surfaces hidden")

## The POIs listed in this body's <planet>_poi.json (StarMapPoi records), read at initialize. Baked:
## the crack network leaves them whole from the first chunk (PlanetData.set_crack_exclusions).
var _static_pois: Array[Dictionary] = []
## Ground point (planet frame) under each static POI, by index in _static_pois, once readable.
var _static_ground: Dictionary = {}
## The networked POI zones of this body — the POI villages — as uuid → {name, local_pos (planet
## frame), radius, ground (planet frame, null until the relief there could be read)}. They keep the
## crack network out (PlanetData.set_dynamic_crack_exclusions) and the mining zones away.
## Registered by the server for every village it knows (PropRegistry) and by a client for every
## village it receives; never dropped for being out of range, only when the village is deleted.
var _poi_zones: Dictionary = {}

## Buffered desired set when set_resident_chunks() is called before
## the planet finishes initializing (rare race during Horizon boot).
var _pending_desired_keys: PackedStringArray = PackedStringArray()

## ── Async server collision loading ───────────────────────────────
## In-flight chunk loading tasks, keyed by chunk_key.  Each entry passes
## through two phases: phase 0 = heightmap generation, phase 1 = collision
## shape generation.  Assembled on the main thread once phase 1 is done.
## key → { phase: int, task_id: int, result_ref: Array,
##          ipix: int, col_res: int, cached_shape: Variant, evicted: bool }
var _server_chunk_tasks: Dictionary = {}
## Never-stepped, empty physics space in which the chunk tasks build their shapes' Jolt meshes
## (see [method prebuild_jolt_shape]). Invalid until the first server chunk task.
var _prebuild_space: RID = RID()
## Chunks waiting for a free task slot (bounded by MAX_SERVER_CHUNK_TASKS).
## Each entry: { key: String, ipix: int, col_res: int }
var _server_chunk_queue: Array[Dictionary] = []


# ------------------------------------------------------------------
# Public API
# ------------------------------------------------------------------

func initialize(data: PlanetData, server_mode: bool) -> void:
	# pl:* (debug_perf): a body's terrain made, step by step (_pl_mark) -- 3.3 s in one frame for tarsis_3.
	var _pl := _perf_begin()
	data.join_preparation()  # what follows reads what it made (PlanetData.start_preparing)
	_pl = _pl_mark("preparation", _pl)
	planet_data = data
	is_server = server_mode
	# File mode: apply the chunk manifest (radius / export nside / tile res /
	# height range) before anything reads these values below.
	if data.chunk_heightmaps_dir != "":
		data.apply_chunk_manifest()
		# Every tile of the planet comes from the tile service, through its disk cache — elevation
		# and modifiers (roads, biomes, mountains…) alike; no local pack is read. Attached before
		# anything samples a height or opens the modifiers (the cache key below reads their
		# fingerprints). Null without a reachable service: the planet then runs on the global map.
		_pl = _pl_mark("start_manifest", _pl)
		var prepared := data.take_prepared_source()
		data.remote_source = prepared if prepared != null else RemoteTileSource.for_planet(data.planet_name)
		_pl = _pl_mark("start_tile_source", _pl)
		_warn_version_mismatch(data)
		data.attach_remote_modifiers()
		_pl = _pl_mark("start_modifiers", _pl)
	# Once the map is known: the rivers' caves are fitted to the one they were made on.
	var caves := data.cave_catalog if data.cave_catalog != null else data.river_caves()
	if caves != null:
		data.cave_placements = caves.sites.duplicate()
	# The visual mesh only: the server's collision keeps the tiers, probes and shape it always had.
	data.far_tier_res = 0 if server_mode else data.chunk_resolution
	data.normal_probe_m = 0.0 if server_mode else NORMAL_PROBE_M
	data.lod_morph = not server_mode and lod_morph_enabled
	if not _pending_village_beds.is_empty():
		_replay_pending_village_beds.call_deferred()
	_pl = _pl_mark("start", _pl)
	# Nova: before any chunk is built or keyed, the body's variants and its ground material.
	_nova_setup(data, server_mode)
	_pl = _pl_mark("nova", _pl)
	# The shore profile (ShoreProfile), once Nova's body/shore_* are read: before the key and the first chunk.
	data.prepare_shore()
	# The level sea's materials, loaded here on the main thread rather than by the first mesh task.
	if data.sea_surface and not server_mode:
		if level_sea == null:
			level_sea = PlanetSea.new(self)
		level_sea.read_settings()
	_pl = _pl_mark("sea", _pl)
	# The POIs the crack network keeps whole. Those listed in the planet's <planet>_poi.json are given to
	# the sampler here, before the key (they are baked geometry), before the bridge spans walk the chasms
	# and before any chunk carves — in the editor too: without them the editor's ground differed from the
	# game's, and the baked chasm crossings (grade_profiles.pack, keyed on them) were rejected and planned
	# again on the main thread, freezing the editor for minutes on opening tarsis_3.tscn. The networked
	# POIs (POI villages, set_poi_zone) arrive later and are in no key: a chunk one reaches stays out of
	# the disk cache.
	_static_pois = StarMapPoi.load_for(data.planet_name)
	# The canyon lines of the modifier pack (kind 13, CanyonLines): before the key. No canyon part in the pack:
	# nothing changes.
	data.prepare_pack_canyons()
	if data.has_pack_canyons():
		print("[canyon] %s: the pack's canyon lines are carved (%s)" % [data.planet_name, data.pack_canyon_signature()])
		# Their strata colours: the regional stack's LUT over this body's altitudes (canyon_strata.gdshaderinc).
		if not server_mode:
			data.apply_pack_canyon_globals()
	data.set_crack_exclusions(poi_crack_exclusions(data.planet_name))
	# The dune fields (DuneRelief) of the biomes that ask for them: after the baked POIs (the dunes keep off them),
	# before the key. No such biome on the body: nothing changes.
	data.prepare_dunes()
	# The shore cliffs (Dying Cliffs): before the key. No line on the body: nothing changes.
	data.prepare_shores()
	if data.has_shores():
		print("[shores] %s: shore cliffs are computed in the relief (%s)" % [data.planet_name, data.shore_signature()])
	# The rivers (RiverNetNative): before the key. No rivers file for the body: nothing changes.
	data.prepare_rivers()
	if data.has_dunes():
		print("[dunes] %s: dune fields are computed in the relief (%s)" % [data.planet_name, data.dune_signature()])
	_pl = _pl_mark("pois", _pl)

	# Initialize chunk disk cache (skipped in editor mode)
	if not Engine.is_editor_hint():
		# v13: collision col_res raised to _recipe_resolution to match the
		# heightmap that sample_height_for_direction returns; older caches
		# (v12 and earlier) stored coarse 16x16 grids that were tens to
		# hundreds of metres off from the visual mesh.
		# v14: skirt depth now derives from per-chunk relief (was global
		# max_height) — invalidates meshes baked with kilometre-tall skirts.
		# v15: relief-based skirt finalised.
		# v16: terrain_exaggeration added to the key so changing it re-bakes.
		# v17: skirt depth now from steepest cell step (was whole-chunk relief).
		# v18: corundum crack override + params in the key so toggling/tuning
		#      the crack network re-bakes both visual meshes and collision.
		# v19: corundum iron-impurity vertex colouring baked into the mesh.
		# v20: crack carve LOD-fades by vertex spacing (kills the LOD1 alias band).
		# v21: stronger LOD fade (gone by 0.5·width) + capped corundum skirt drop.
		# v24: crack GEOMETRY now gated on the corundum override flag (not the
		#      biome definition), so runtime client meshes carve cracks even
		#      when biome defs are unavailable — invalidates flat-baked meshes.
		# v25: crack depth no longer LOD-ramped (full depth wherever drawn) so
		#      the visual crack floor matches the full-depth physics floor.
		# corundum_default_rock is baked colour: a planet switched from the
		# milky rock to a red one must not serve milky meshes.
		# The static POIs the crack network keeps whole were set above (crack_exclusion_fingerprint).
		var _cor := "_cor%d_%.0f_%.0f_%.0f_dbg%d_%s_poi%s_cn%s" % [
			int(data.corundum_default_biome), data.crack_spacing_m,
			data.crack_width_m, data.crack_depth_m,
			int(data.debug_color_skirts), data.corundum_default_rock,
			data.crack_exclusion_fingerprint(), data.crack_noise().fingerprint()] \
			if data.corundum_default_biome else ""
		# tile_res belongs in the key: it sets the pyramid's sample spacing, so a
		# mesh or shape cached at another tile_res describes a DIFFERENT surface.
		# data.chunk_data_version is the exporter's own fingerprint of the baked
		# elevations (manifest "data_version"). It closes the hole that forced the
		# v26 bump below: moving the QGIS exporter to spherical-TIN sampling changed
		# every elevation while radius / max_height / height_offset / tile_res all
		# stayed identical, so the old key kept reporting "Cache valid" and served
		# pre-change terrain. Any re-export now changes this suffix by itself.
		# Empty for manifests baked before the field existed → the key is byte-for-
		# byte the one those planets already cached under, so they are not re-baked.
		var _dv := "_dv%s" % data.chunk_data_version if data.chunk_data_version != "" else ""
		# The vNN literal now only covers RUNTIME-side changes that no field
		# captures (mesh/skirt/crack logic below) — exporter changes no longer need
		# a manual bump, _dv handles them.
		# Bridges change the ribbon itself: it is CUT where a deck and its ramps
		# stand, so a ramp slope is baked geometry and a designer tweaking one
		# must invalidate the meshes. Materials are deliberately NOT in that
		# signature — they change how a bridge looks, not where the road stops.
		var _brg := ""
		if data.corundum_default_biome:
			_brg = "_brg%s" % data.get_bridge_profile().signature()
		# A profiled line (railway, graded road) is baked geometry too: the bed
		# sits on its own profile, the cuttings displace the grid and the fine
		# collision carries both. Every constant those depend on is folded into
		# the key by GradeSettings; a road's own max slope comes from the pack.
		var _rw := ""
		if data.has_profiled_lines():
			_rw = "_rw%s" % GradeSettings.signature()
		# Biome regions bake the vertex colours (rock tints) and the surface
		# split (outcrop material): the populate part's fingerprint, written by
		# export_biomes.py and echoed into the pack manifest, re-keys the cache
		# on every re-export of the regions.
		var _pz := ""
		var _pz_fp := data.populate_fingerprint()
		if _pz_fp != "":
			_pz = "_pz%s" % _pz_fp.substr(0, 12)
		# Procedural mountains (MountainRelief) displace the ground inside the
		# sampler: the mountain + ridge parts' fingerprint re-keys every chunk
		# on a re-export of the features; the debug injection keys on its own
		# fields. No part and no debug → empty, byte-identical key.
		var _mt := ""
		var _mt_fp := data.mountain_fingerprint()
		if _mt_fp != "":
			_mt = "_mt%s" % _mt_fp
		elif data.debug_mountain_enabled or data.debug_volcano_enabled or data.debug_rock_enabled:
			var _dbg: Array = [data.debug_mountain_lonlat,
					data.debug_mountain_radius_km, data.debug_mountain_style,
					data.debug_ridge_points, data.debug_ridge_style]
			if not data.debug_mountain_enabled:
				_dbg = ["no-mountain"]
			if data.debug_volcano_enabled:
				_dbg.append_array([data.debug_volcano_lonlat, data.debug_volcano_type,
						data.debug_volcano_style])
			if data.debug_rock_enabled:
				_dbg.append_array([data.debug_rock_lonlat, data.debug_rock_radius_km,
						data.debug_rock_style, data.debug_rock_overrides])
			_mt = "_mtdbg%08x" % (hash(str(_dbg)) & 0xFFFFFFFF)
		# Volcanoes: their fingerprint is in _mt; the relief ALGORITHM is keyed
		# here, only when the planet has one (byte-identical key otherwise).
		if data.volcano_fingerprint() != "" or data.debug_volcano_enabled:
			_mt += "_vr%d" % VolcanoRelief.ALGO_VERSION
			if not LavaSettings.runtime_policy.is_empty():
				_mt += "_" + LavaSettings.runtime_policy
			_mt += data.dm_volcano_signature()
		# Ridges: a record marked Dying Mountain leaves the terrain flat under its fine mesh (MountainRelief,
		# DM_CHAIN_VERSION), keyed only when the planet has a ridge part (byte-identical key otherwise).
		if data.ridge_fingerprint() != "":
			_mt += "_dc%d" % MountainRelief.DM_CHAIN_VERSION
		# The dune fields (DuneRelief): DuneRelief.ALGO_VERSION, "" on a body without any. In _mt, so in the
		# chunk key and in relief_signature alike.
		_mt += data.dune_signature()
		# The Dying Mountain massifs (their terrain layer adds nothing): "" on a body without any.
		_mt += data.dm_massif_signature()
		# The shore cliffs (the lines file's hash and ShoreCliffShape's version): "" on a body without any.
		_mt += data.shore_signature()
		# The pack's canyon lines: their part's fingerprint and CanyonLines.ALGO_VERSION, "" without any.
		_mt += data.pack_canyon_signature()
		# The computed beach (shore_profile) and the rivers' valleys and beds: "" on a body without them.
		_mt += data.beach_signature() + data.river_signature()
		# Rocky terrain: same rule, its algorithm keyed only where it is.
		if data.rocky_fingerprint() != "" or data.debug_rock_enabled:
			_mt += "_rk%d" % RockFieldRelief.ALGO_VERSION
		# Lava flows: their records and the constants of their crust and
		# channel (LavaSettings), only when the planet has one.
		if data.has_lava():
			_mt += "_lv%s_%s" % [data.lava_fingerprint().substr(0, 12), LavaSettings.signature()]
		# Fumarole fields: their deposit stain is in the vertex colours.
		if data.has_fumaroles():
			_mt += "_fm%s_%s" % [data.fumarole_fingerprint().substr(0, 12), FumaroleField.signature()]
		# Roads: ribbons, beds and cuttings are baked geometry. Their part had no key, and every
		# road re-export needed a vNN bump (v60, v69) — forgotten, a road stopped at the edge of a
		# chunk cached before it. Not in relief_signature: a road re-export does not ask every
		# building pad of the planet to settle again.
		var _rd := ""
		var _rd_fp := data.road_fingerprint()
		if _rd_fp != "":
			_rd = "_rd%s" % _rd_fp
		# v26 → v27: the road ribbon's perpendicular is now taken in metric
		# space. That widens every road that is not east-west, on EVERY planet
		# with roads, so it is a runtime change no data field captures.
		# v27 → v28: biome zones with a terrain_material_override are emitted as
		# their own mesh surface (outcrop rock), and rock_type zones bake the
		# rock tint — a runtime change no data field captures.
		# v28 → v29: biomes with relief_* displace the ground (BiomeRelief),
		# flattened under roads; mesh and collision shapes alike.
		# v29 → v30: the flat band under roads scales with the vertex pitch
		# (the interpolated surface pierced ribbons and beds).
		# v30 → v31: coarse LODs shave the terrain to the bed top around a
		# profiled line (GradeBed.make_coarse_ctx) instead of leaving it uncut.
		# v31 → v32: the cutting's refinement patch is built on surface-override
		# cells too (it skipped them as "overlay" — buried roads on outcrops).
		# v32 → v33: corundum is a DEFAULT biome, not an override: a zone naming
		# a known biome keeps its own colour / detail and is left uncarved, in
		# the mesh and in the collision — meshes baked with cracks and iron
		# tint under every zone are stale.
		# v33 → v34: a highway is lanes × 3.5 m + a 0.5 m median (two
		# carriageways, structure strip on a bed), every road is an 8 cm slab
		# with its own collision (RoadRibbon, in the chunk's shape too), and a
		# corundum highway bakes the ground tint into its vertex colour.
		# v34 → v35: the corundum highway surface also covers outcrop zones of
		# a corundum rock (corundum_white, emery — tarsis_3's), tinted like
		# that ground; v34 baked them as asphalt.
		# v35 → v36: the gaufrage tile faces each carriageway's own traffic
		# (rotated 180° on the +along side); v35 had the logo upside down there.
		# v36 → v37: the marking's left/right was mirrored — the planet frame
		# (east, north, up) is left-handed, +perp is the +along driver's RIGHT.
		# v37 → v38: the corundum highway's tint is resolved per VERTEX from
		# the chunk's zones (a coarse piece's midpoint missed the outcrop it
		# crossed: far road milky, near deck emery).
		# v38 → v39: road_corundum_melted.tres is less glossy (0.45, no
		# clearcoat) — the road materials are DUPLICATED INTO the cached mesh,
		# so a material tweak needs a bump too.
		# v39 → v40: road tops (ribbon, bed, median, skirts) are wound
		# FRONT-facing (RoadRibbon.quad_indices) — they were back faces, lit
		# with a flipped normal by the cull-disabled road materials: black.
		# v40 → v41: the corundum road's flanks / skirts get the plain melted
		# corundum (no engraving), the top 0.3 roughness + clearcoat again.
		# v41 → v42: (a) LOD-seam stitch — a chunk's edges facing a one-level-
		# coarser neighbour are baked on the parent grid (PlanetChunk
		# STITCH_*), one cached file per mask; (b) the tile sampler lost its
		# 4-texel edge blend and reads corner texels from the diagonal tile
		# (PlanetData._sample_image_bilinear_healpix): every vertex within
		# 800 m of a tile edge moves, cliffs at tile corners by hundreds of
		# metres. Collision shapes share this version and re-bake too.
		# v42 → v43: GradeRefine also refines every cell the bed's floor
		# reaches into (not only cells with a carved corner) and re-samples
		# the chunk-border edge when both chunks refine that cell — the
		# coarse triangles no longer run above the rails on ground runs.
		# v43 → v44: the stitch waits for the parent tiles and refuses an
		# edge over a cliff (STITCH_MAX_SLOPE); v43 caches hold stitched
		# borders built on floor-level ancestors, hundreds of metres off.
		# v44 → v45: meshes carry the "road_surfaces" meta the assembler
		# splits the road slabs off with (_split_road_surfaces); a v44 mesh
		# without it would keep its roads drawn under a finer chunk.
		# v45 → v46: a pruned tile now waits for its finest PUBLISHED
		# ancestor (TileResidency.tile_available); v45 caches may hold
		# chunks built on the floor levels and counted as legitimate climbs.
		# v46 → v47: no road overlay on LOD 2-3 meshes (RoadTerrain.
		# OVERLAY_MIN_RES); cached far meshes still carried theirs.
		# v47 → v48: tunnel tubes get a floor slab (GradeTunnel.FLOOR_M), in
		# the mesh and in the collision faces.
		# v48 → v49: rock vertex colours come from RockImpurity (mountain core,
		# carve depth, strata, dust) and the corundum default ground is the
		# catalogue rock corundum_default_rock — a v48 mesh holds the old
		# iron_tint / flat rock mottling.
		# v49 → v50: the crack network carves every corundum ground
		# (PlanetData.cracks_apply_to_zone) — an outcrop of blue corundum was
		# left whole in v49 meshes and collision shapes — and keeps the POI
		# spheres and the mountains whole (PlanetData.crack_factor).
		# v50 → v51: the vertices nearest a crack rim are slid onto it
		# (crack_rim_snap — no more crenellated canyon tops, the rim stays a
		# sharp edge) and the mountain mask fades over crack_mountain_fade_m
		# from the outline, not over the feather.
		# v51 → v52: the crack is a box section (vertical walls) whose rim AND
		# foot are snapped; a quad the wall cuts takes the diagonal that keeps
		# it vertical, and the wall triangles get their own flat-normal vertices
		# (PlanetChunk._quad_takes_other_diagonal / _split_crack_walls).
		# v52 → v53: the wall normals follow the winding (half of the v52 walls
		# faced the rock and were lit from behind).
		# v53 → v54: the crack Voronoi is jittered by an integer hash (a new
		# network, identical on every machine) and made organic by CrackNoise
		# (meander + rim noise, keyed by "_cn" above).
		# v55 → v56: a chasm crossing on a PRUNED export tile is planned on its
		# finest published ancestor instead of being refused — thousands more
		# decks on tarsis_3, each cutting the road ribbon under it.
		# v54 → v55: the legacy volcanic overlays are gone — the radial
		# active-volcano lava patch, the biome lava river carve and overlay,
		# the fumarole bowls (volcanoes, lava flows and fumaroles are
		# procedural kinds of their own: "_vr" / "_lv" / "_fm" above).
		# v56 → v57: no rim snap where the crack is not carved (a POI's or a
		# massif's ground): a flat rim crossing a village tore open the cells
		# a building pad refines (PlanetChunk._snap_lands_on_wall).
		# v57 → v58: a chunk border reads the tile across it even when that tile
		# is pruned (it climbs to its ancestor): both sides used to fall back to
		# their own tile and met with a step (PlanetData._pruned_tile_climbs).
		# v58 → v59: longitude runs the other way round the Y axis
		# (dir.z = -cos lat·sin lon): the planet was the QGIS map's mirror
		# image, every baked vertex moves to its east-west mirror.
		# v59 → v60: roads re-exported — the road part has no fingerprint in
		# the key. An exported build also keys on its own BuildInfo id (below).
		# v60 → v61: a cell refined around a line or a pad meets its unrefined
		# neighbour at the SNAPPED corners (GradeRefine coarse_world): beside a
		# crack rim the patch's edges ran between the grid corners and left
		# strips open, mesh and collision (tarsis_3, 39.556 W 24.785 N).
		# v61 → v62: the refinement patch, the bed, the road ribbon and the lava
		# crust read the CANONICAL tile on an export-tile border (sample_height_boundary),
		# as the coarse border vertices do: each chunk read its own and they met
		# with a 26 cm step (tarsis_3, 39.556 W 24.784 N).
		# v62 → v63: a zone's tile-clip edges are inclusive (PlanetChunk._on_clip_edge):
		# the four export tiles meeting at a diamond's corner answered in, in, out,
		# out for one zone, a 14 cm relief step there (tarsis_3, crack floor). And
		# the collision reads a vertex's zone at its GRID direction, as the mesh
		# does, not where the rim snap slid it (possibly into the next tile).
		# v63 → v64: GradeRefine asked a TOP border's neighbour cell about the wrong
		# outer corners (its cell row, not res + 1): the chunk below re-sampled the
		# shared edge, the one above interpolated it — a 10 cm open slit in village
		# M0001 (tarsis_3), and wherever a line or a pad refines a top border.
		# v64 → v65: a crack-wall quad of a corundum road surface whose diagonal the
		# wall flipped was taken for the refined cell to its right and drawn by
		# nothing — a 180 m hole in the canyon wall (tarsis_3, 39.521 W 24.746 N).
		# v65 → v66: a refined cell's re-sampled sub-vertices follow its corners' rim
		# snap (GradeRefine slide): on the grid, a corner slid 35 m onto the rim
		# stretched its sub-triangles over the next cells — two floors a few cm
		# apart flickering (tarsis_3, 39.521 W 24.747 N). Mesh AND collision.
		# v66 → v67: a refined cell's re-sampled sub-vertices carry the crack carve
		# (they were read without it): the cutting floor of a line crossing a canyon
		# was laid inside it, under the bridge (tarsis_3, 39.519 W 24.738 N).
		# v67 → v68: tarsis_3 re-exported from QGIS (roads, biomes, mountains) and its
		# grade profiles re-baked: meshes built on the old relief must not be served.
		# v68 → v69: tarsis_3 roads re-exported from QGIS — the road part has no
		# fingerprint in the key, meshes built on the old roads must not be served.
		# v69 → v70: no coarse-LOD shave on grids coarser than
		# GradeSettings.COARSE_SHAVE_MAX_VTX_SPACING_M (the far shells): their ground no
		# longer flattens tens of km around every line.
		# v70 → v71: a chunk too coarse to carve the cracks carries their depth factor in CUSTOM0.w (crack_paint).
		# Next to the chunks that carve them, it hangs a skirt a crack deep (PlanetChunk, _crack_ring): the gap at
		# the crack ends showed the sky through.
		# v71 → v72: a graded road's colour takes the ground's height at the chunk's own level (GradeBed.build_piece),
		# no longer at the finest one; and the far shells carry no road surfaces (PlanetChunk, _road_overlay_wanted).
		# v72 → v73: a road slab's flanks are bevelled out to the ground (RoadTerrain.EDGE_BEVEL_M, RoadRibbon), mesh
		# and collision: a truck climbing back onto the road hit the vertical 8 cm flank as a wall.
		# v73 → v74: a road / bed piece's ends are cut on the WHOLE road's perpendicular (RoadTerrain.perp_on_line)
		# and its inner vertices mitred: the pack decimates each tile apart, and the two pieces of a tile seam
		# turned a few degrees apart opened a wedge across the road (tarsis_3, 39.5643 W 24.8320 N).
		# v74 → v75: a tunnel ring on a piece's end runs along the whole line too (GradeTunnel.build_piece,
		# GradeGeom.with_tangent): the tube had the same wedge at a tile seam.
		# v75 → v76: a chunk that carves the corundum's canals carries the distance to their walls in CUSTOM0.w, and the
		# finest ones the rims their walls hang from (CanalWalls).
		# v76 → v90: only the finest chunks carve them (CARVE_PITCH), their steps to the parent's shape leave the canals
		# carved, and the plateau's blocks are kept with the mesh (PlateauBlocks.keep); a chunk's fifth variant and
		# beyond weigh nothing instead of wearing the first one's look (PlanetChunk.nova_palette); a canal's
		# wall goes on past its chunk's border (PlanetChunk.canal_wall_ends).
		# v90 → v91: the ground reaches the chunk's border where the rim snap drew its edge in (PlanetChunk.border_fill).
		# v91 → v92: the plateau's blocks climb the foot of a massif of its own rock (MassifCrystals).
		# v92 → v93: their height at the edge of the corundum follows that massif's (DmCrystalNative.Over); the ground's sines and
		# angles are CanyonMath's (PortableMath), the same bits on Linux and on Windows; a small crystal hanging over a tile's edge
		# is whole; the blocks' collision is closer to what is drawn, and a refined road no longer takes it away.
		# v93 → v95: the same, past the chunks kept while v93 was being written (v94 is another change's).
		# v75 → v96: a chunk waits for the lines of the chunks around it, and what was laid out before all its tiles were here (a
		# line, a bridge that is not one) is no longer kept (TileResidency, PlanetData; v76 to v95 are another change's).
		# v95, v96 → v97: the two together. The chunks kept as v96 were built without what v76 to v95 brought.
		# v96 → v100: mesh and shape keep the heights of the cells a road's cutting refines, for the scattered rocks to
		# stand on ("nova_fine", GradeRefine; v97 to v99 are other changes').
		# v97, v100 → v101: the two together. A chunk kept as v100 has no canal walls nor plateau blocks, one kept as v97 no
		# "nova_fine".
		# v97 → v105: a canyon's walls break into blocks, kept with the mesh and in the collision, and the scatter stands on their
		# finer ground (CanyonBlocks; v98 to v104 are other changes').
		# v101, v105 → v106: the two together, "nova_fine" in one form for both.
		# v106 → v107: the dunes are cut finer than the grid where they turn, on the ground drawn and in the collision
		# (DuneMesh), the scatter stands on that cut, and the vertices carry how much of a hollow they are (UV2.x's fraction).
		# v106, v107 → v108: the two together, those dunes and Tarsis 4's ground (HEALPix neighbours across the base faces, overlays
		# lit on the side they face).
		# v108 → v109: the floor of the canals keeps where the fallen rock lies at the foot of their walls, in the mesh and in the
		# collision (CanalTalus).
		# v108 → v110: a biome's relief fades out at its frontiers, on the ground drawn and in the collision
		# (PlanetChunk.relief_fades), a plateau's blocks come down towards its edge (PlanetChunk.block_heights) and the wall a
		# canal ends on is of the canal's rock (PlanetChunk.end_wall_rock).
		# v109, v110 → v111: the two together, and Tarsis 4's sea, rivers and marshes, which came without a new number.
		# The chunk skirt build switch (Globals.ENABLED_DEV_TOOLS) is baked
		# geometry too: a mesh cached with skirts must not be served without.
		var _sk := "_sk%d" % int(Globals.is_dev_tool_enabled(&"build_chunk_skirts"))
		# The rock catalogue (rocks.json) is baked colour too: a tint retouched
		# in rocks.py and re-exported must not be served from old meshes.
		var _rk := ""
		if FileAccess.file_exists(RockCatalogue.PATH):
			_rk = "_rk%s" % FileAccess.get_md5(RockCatalogue.PATH).substr(0, 8)
		var _cache_version := "%s_%d_%.0f_%.0f_%.1f_%.2f_tr%d_v111%s%s%s%s%s%s%s%s%s" % [
			data.planet_name, data.export_nside, data.radius,
			data.max_height, data.height_offset, data.terrain_exaggeration,
			data.chunk_heightmap_res, _cor, _brg, _rw, _dv, _pz, _mt, _rd, _sk, _rk]
		# The same key without the parts that only change how the ground looks (skirts, rock tints):
		# what a building's persisted pad altitude (terrain_settled) is checked against.
		data.relief_signature = ("%s_%d_%.0f_%.0f_%.1f_%.2f_tr%d_v69%s%s%s%s%s%s" % [
			data.planet_name, data.export_nside, data.radius,
			data.max_height, data.height_offset, data.terrain_exaggeration,
			data.chunk_heightmap_res, _cor, _brg, _rw, _dv, _pz, _mt]).md5_text().substr(0, 16)
		# "_hpx2" (2026-11-26): the HEALPix neighbours across base faces are right (HEALPix._get_cross_face_neighbor)
		# and a texel read across a face is turned into that face's axes (HEALPix.neighbor_axis_bits): the ground along
		# every base-face edge changed, mesh and collision, on EVERY body — all their caches rebuild once. Left out of
		# relief_signature ON PURPOSE: it would mark every fitted cave and every persisted pad altitude stale on every
		# body, while only those within a few texels of a face edge moved.
		_cache_version += "_hpx2"
		# "_ovl1" (2026-11-26): the ground overlay surfaces (meadow, lunar and forest ground, cliff, dry river bed) are
		# wound front-up (PlanetChunk._overlay_front_up): lit by the sun instead of from below. Visual meshes only (the
		# server's collision has no overlay surface): every body's visual cache rebuilds once.
		if not server_mode:
			_cache_version += "_ovl1"
		# Server collision shapes live in a dedicated folder so they don't
		# mix with client visual-mesh cache entries.  Server-only suffix:
		# "_colrel1" = chunk-local (float32-safe) faces; "_colbf2" = double-
		# sided (backface_collision) so bodies can't fall through the surface.
		# Bumping it invalidates stale shapes without a client visual re-bake.
		# "_skirt1": a bed's skirts and the road slabs read the plateau again, not
		# the canyon floor — 180 m invisible walls under a bridge (tarsis_3,
		# 39.561 W 24.842 N), since v67.
		var _cache_base := mesh_cache_base
		if server_mode:
			_cache_base = ChunkDiskCache.SERVER_COLLISION_BASE_DIR
			_cache_version += "_colrel1_colbf2_grid8k_skirt1"
			# The relief Nova sets for the body's zone types is in the collision too.
			if data.nova_relief != null:
				_cache_version += "_nr" + data.nova_relief.fingerprint()
		else:
			# Client-only suffix, for what only the visual meshes carry: "_far50km" = the far tiers
			# cut into quads of 50 km at most (PlanetData.get_resolution_for_lod) — no server
			# collision to re-bake; "_rail1" = the rail modules built with the mesh and saved on it
			# (RailwayTrack.RAILS_META); "_roadmat2" = the plain road materials are
			# StandardMaterial3D (RoadTerrain.is_lit_material) -- a road's material is saved with its mesh.
			# "_wallflat1" = flat ground where a canyon's carve starts keeps the ground's normals
			# (PlanetChunk.WALL_FLAT_COS): a cached mesh still has them pointing down.
			_cache_version += "_far50km_rail1_roadmat2_wallflat1"
			if data.far_tier_res > 0:
				_cache_version += "_dense%d" % data.far_tier_res
			if data.normal_probe_m > 0.0:
				_cache_version += "_np%d" % int(data.normal_probe_m)
			if data.lod_morph:
				_cache_version += "_gm3_rim1"
			# "_rg1": the ground laid at run time (pads, villages, networked caves) is in the cached
			# meshes, each listing what it was built with (RUNTIME_GROUND_META), and the chunks
			# coarser than PlanetData.RUNTIME_GROUND_MIN_NSIDE take none of it, nor the lines' regions.
			_cache_version += "_rg1"
			# Nova meshes carry other vertex channels and no outcrop surface: their own folder,
			# so turning Nova on or off never clears the regular cache.
			if data.nova != null:
				_cache_base = NOVA_CACHE_BASE_DIR
				_cache_version += "_nv" + data.nova.fingerprint()
			# The level sea is baked geometry (PlanetChunk.add_sea_surface): its level, its shore band and how it
			# is built. A body without it keeps its key byte for byte. Its material is not baked: set at assembly.
			if data.sea_surface:
				_cache_version += "_sea%d_%.3f_%.2f" % [PlanetChunk.SEA_BAKE_VERSION, data.sea_level(),
						data.sea_shore_band_m]
		# An exported build starts from an empty cache: a change no field above captures (a road
		# re-export, a forgotten vNN bump) cannot reach players through a mesh baked by the build
		# before. Not in relief_signature: the persisted pad altitudes survive a deploy. Empty in
		# the editor, where the key stays the one above.
		if BuildInfo.build_id() != "":
			_cache_version += "_b" + BuildInfo.build_id()
		_cache_version += data.stargrot_signature()
		# The pads and the village grounds are baked into a chunk's geometry (GradeBed.apply): every
		# constant and rule they are drawn with (PadSettings.signature, LEVEL_RULE included) re-keys the
		# cache. Not in relief_signature: the persisted pad measures carry their own rule (talus_rule).
		_cache_version += "_pd" + PadSettings.signature()
		# Data the fields above leave out (2026-12-04): the modifier pack's own digest of all its parts
		# (craters, rivers, radial features had no fingerprint here), the elevations the tile service
		# serves when they are not the local manifest's (_dv), and the line bake's format. Not in
		# relief_signature: they would ask every persisted pad measure to settle again.
		var _mp := data.modifier_data_version()
		if _mp != "":
			_cache_version += "_mp" + _mp.substr(0, 12)
		if data.remote_source != null and data.remote_source.version != "" \
				and data.remote_source.version != data.chunk_data_version:
			_cache_version += "_rv" + data.remote_source.version
		if data.has_profiled_lines():
			_cache_version += "_gb%d" % PlanetData.GRADE_BAKE_VERSION
		# The biomes (BiomeDefinition .tres): colours, override materials, relief... baked into every mesh. A
		# biome added or tuned re-keys the cache (PlanetData.biome_signature lists what it covers).
		var _bm := data.biome_signature()
		if _bm != "":
			_cache_version += "_bm" + _bm
		data.look_signature = _cache_version.md5_text().substr(0, 16)
		_chunk_cache = ChunkDiskCache.new(data.planet_name, _cache_version, _cache_base)
		if not server_mode and not Engine.is_editor_hint() and (PropNet.prof_on or ClientPerf.enabled):
			_arrival = ChunkArrival.new(data.planet_name)

	# The rail modules, loaded here on the main thread: the mesh tasks lay them (RailwayTrack.stamp_rails).
	_pl = _pl_mark("cache_key", _pl)
	if not server_mode and planet_data.has_railways():
		RailwayTrack.module_meshes()
	if not data.cave_placements.is_empty():
		stargrot_registry = CavePlanetRegistry.attach(self)

	# The geometry version is what a client and a server must SHARE for their
	# terrains to agree (the sampler, the carve, the stitch are all in it):
	# grep it in both logs before hunting a client/server height mismatch.
	_pl = _pl_mark("rails_caves", _pl)
	print("[PlanetTerrain] initialize: planet=%s radius=%.0f export_nside=%d server=%s geometry=%s" % [
		data.planet_name, data.radius, data.export_nside, server_mode,
		_chunk_cache.version if _chunk_cache else "no-cache"])

	# Chunks container
	if has_node("Chunks"):
		_chunks_node = $Chunks
	else:
		_chunks_node = Node3D.new()
		_chunks_node.name = "Chunks"
		add_child(_chunks_node)

	# Éditeur : seuls ces trois points lui sont propres. Tout le reste — préchauffage des
	# requêtes, quadtree, tâches de mesh, streaming — est le chemin commun, et c'est
	# précisément ce qu'on veut voir dans l'éditeur.
	if Engine.is_editor_hint():
		_populate_biome_entries()
		_print_biome_locations()
		if editor_auto_tune_camera:
			_auto_tune_editor_camera()
	elif not server_mode:
		_setup_atmosphere_lod()
		# Settings > Debug: the server's fallback collision, in red where it pokes
		# out of the ground.
		if not has_node("SafetyNetDebug"):
			var _net_debug := SafetyNetDebug.new()
			add_child(_net_debug)
			_net_debug.setup(self)

	# Server FALLBACK collision body (BaseSphere + SafetyNet only).
	# Terrain chunks each get their OWN small StaticBody3D at the chunk origin
	# (see _make_chunk_collision_body) — required for Jolt float32 narrowphase.
	# The two planet-wide fallback shapes stay here: they sit 100-200 m BELOW
	# the playable surface and only catch bodies that already fell through
	# everything, so contact noise on them is harmless.
	if is_server:
		planet_data.set_server_mode(true)
		_collision_body = StaticBody3D.new()
		_collision_body.name = "PlanetCollision"
		# Terrain IS the `world` layer (layer 1) and scans world | player |
		# vehicle | prop (masks 1–4 = GlobalsDefs.MASK_SOLID).
		_collision_body.collision_layer = GlobalsDefs.LAYER_WORLD
		_collision_body.set_collision_layer_value(GlobalsDefs.LAYER_WORLD, true)
		_collision_body.collision_mask = GlobalsDefs.MASK_SOLID
		_collision_body.add_to_group(COLLISION_GROUP)
		add_child(_collision_body)

		var base_sphere := SphereShape3D.new()
		# Below the deepest valley (base_sphere_radius), so it only catches
		# bodies that fell past every other collision layer. The client's
		# SafetyNetDebug draws this same sphere.
		base_sphere.radius = base_sphere_radius(planet_data)
		var base_col := CollisionShape3D.new()
		base_col.shape = base_sphere
		base_col.name = "BaseSphere"
		_collision_body.add_child(base_col)

		# Safety-net: coarse triangulated shell sitting just below the
		# deepest valley.  Always resident so nothing can fall through
		# when its export-nside chunk is not loaded.  ~384 triangles per
		# planet, generated from safety_mesh.json inside the planetpack.
		var safety_faces := planet_data.load_safety_mesh_faces()
		if safety_faces.size() >= 3:
			var safety_shape := ConcavePolygonShape3D.new()
			safety_shape.backface_collision = true  # solid from both sides (see chunk shape)
			safety_shape.set_faces(safety_faces)
			var safety_col := CollisionShape3D.new()
			safety_col.shape = safety_shape
			safety_col.name = "SafetyNet"
			_collision_body.add_child(safety_col)
			@warning_ignore("integer_division")
			var _safety_tris := safety_faces.size() / 3
			print("[PlanetTerrain] safety-net collision attached (%d tris)" % _safety_tris)
		else:
			push_warning("[PlanetTerrain] no safety-net mesh available for '%s'" % planet_data.planet_name)

	_pl = _pl_mark("atmo_collision", _pl)
	# Procedural mountains: resolve the planet gate and the debug features on
	# THIS thread, before the bridge spans and grade profiles below read the
	# sampler — they must stand on the mountains too.
	planet_data.warm_mountains()
	_pl = _pl_mark("mountains", _pl)
	# Fumarole fields and lava flows: same reason (the workers only read the
	# gates and the debug records built here).
	planet_data.warm_fumaroles()
	planet_data.has_lava()
	_pl = _pl_mark("fumaroles_lava", _pl)

	# Find the road/chasm crossings now rather than on the first chunk that
	# needs a bridge: the walk costs ~200 ms on tarsis_3 and would otherwise
	# land as a visible stall in the middle of flight. Memoised afterwards.
	planet_data.get_bridge_spans()
	_pl = _pl_mark("bridge_spans", _pl)
	# Plan the decks and ramps in the same breath, on THIS thread. The mesh
	# workers cut the road ribbon out from under those ramps, so they must read
	# a table that is already complete; building it lazily would let a worker
	# and the main thread disagree about where a bridge starts, and the ribbon
	# would be cut open where nothing spans it.
	planet_data.warm_bridge_plans()
	_pl = _pl_mark("bridge_plans", _pl)
	# Same reason, same place: the railway profiles feed the bed builders on
	# the mesh workers and the viaduct spawner on the main thread.
	planet_data.warm_grade_profiles()
	_pl = _pl_mark("grade_profiles", _pl)
	# Same reason again, one step further: a building placed in the editor
	# carries a TerrainPad that levels the ground under it, and the pad has to
	# be in the index BEFORE the first mesh task reads it — a chunk built
	# without it would draw the untouched slope and be thrown away a frame
	# later. Buildings that arrive afterwards (spawned by the server, received
	# by the client on entering GORC range) register themselves.
	warm_terrain_pads()
	_pl = _pl_mark("pads", _pl)
	# The coarsest modifier tiles, which every zone lookup ends up reading (PlanetData.MODIFIER_PIN_NSIDE): decoded
	# on workers now, not by the first chunk that needs one (an n1 tile of tarsis_3: 210 ms on the main thread).
	if not is_server and not Engine.is_editor_hint():
		var _pin_data := planet_data
		for tile: Vector2i in planet_data.pinned_modifier_tiles_to_warm():
			_modifier_warm_tasks["mp_n%d_p%d" % [tile.x, tile.y]] = PerfTasks.add_task("terrain:modifier_warm",
					func() -> void: _pin_data.get_chunk_modifiers(tile.x, tile.y), false, "modifier tile")
	_pl = _pl_mark("modifier_pin", _pl)

	_initialized = true
	if LavaSettings.simulated_craters and not Engine.is_editor_hint() and lava_runtime == null:
		lava_runtime = load("res://scenes/planet/lava/lava_planet_runtime.gd").new()
		lava_runtime.name = "ViscousLavaRuntime"
		lava_runtime.setup(planet_data, is_server)
		add_child(lava_runtime)

	# Server: zone-driven collision residency.  No chunks are loaded at boot;
	# the safety-net mesh attached above keeps the planet "solid" everywhere
	# until server.gd::manage_zone() pushes a desired chunk set via
	# set_resident_chunks().  This replaces the previous eager 49,152-chunk
	# loop that exhausted memory across 17 planets.
	if is_server and not Engine.is_editor_hint():
		_server_init_collision_root()
	if is_server and planet_data.has_rivers():
		# The rock the rivers fall from is walked on too.
		var crags: Node3D = (load("res://scenes/planet/rivers/river_crag_bodies.gd") as GDScript).new()
		crags.setup(self)
		add_child(crags)


## How far below the lowest relief (radius + height_offset) the server's
## fallback collision sphere sits, in metres.
const BASE_SPHERE_INSET_M := 100.0


## Radius of the server's fallback collision sphere ("BaseSphere"), in metres
## from the centre of [param data]'s body. Terrain triangles range from
## radius + height_offset up to radius + height_offset + max_height: a sphere at
## `radius` would stop a player at altitude 0, tens to hundreds of metres under
## the ground they see. Inset below the lowest relief, it only catches what fell
## through everything else — except where the ground is CARVED deeper than that
## (cracks, notches, cuttings), where it stands above it. Drawn in red by
## SafetyNetDebug (Settings > Debug).
static func base_sphere_radius(data: PlanetData) -> float:
	var r := data.radius + data.height_offset - BASE_SPHERE_INSET_M
	return r if r > 0.0 else data.radius * 0.5


# ------------------------------------------------------------------
# Server fixed-collision grid
# ------------------------------------------------------------------

## Initialise the server collision tracking and emit initial_chunks_ready.
## Per-chunk shapes are loaded lazily by set_resident_chunks() when the
## owning server's authoritative zone is established.  The base sphere and
## safety-net coarse mesh are already attached in initialize().
func _server_init_collision_root() -> void:
	_server_collision_loaded = true
	_initial_ready_emitted = true
	initial_chunks_ready.emit()
	print("[PlanetTerrain] server collision root ready (lazy residency, planet=%s)" % planet_data.planet_name)
	# Apply any zone request that arrived before initialise completed.
	if not _pending_desired_keys.is_empty():
		var pending := _pending_desired_keys
		_pending_desired_keys = PackedStringArray()
		set_resident_chunks(pending)


## Diff [param desired_keys] against the currently-resident chunk set and
## load/unload as needed.  Idempotent: callers can push the full desired set
## every tick.  Safe before the planet's first set_resident_chunks call —
## treats missing keys as "no resident chunks yet".
func set_resident_chunks(desired_keys: PackedStringArray) -> void:
	if not _server_collision_loaded:
		# Initialisation hasn't run yet (e.g. zone arrived before _ready).
		# Buffer the request — re-applied once initialise completes.
		_pending_desired_keys = desired_keys
		return

	_last_desired_keys = desired_keys
	_apply_residency()


## The collision chunk covering [param world_pos], as the key used throughout the residency system,
## or "" when this terrain cannot answer (no data, or the point sits on the centre).
##
## THE single definition of "which chunk covers this point". The pin sweep and anyone asking whether
## the ground exists must agree, or a body would wait on a chunk nobody ever requested.
##
## The direction is taken in the planet's OWN frame: vec2pix_nest expects it there, and the planet
## turns, so a world-frame direction resolves to the wrong tile.
func collision_chunk_key(world_pos: Vector3) -> String:
	if planet_data == null:
		return ""
	# Through the planet's own conversion, which the chunk pinning also uses — the two MUST agree on
	# which tile covers a point, or a body waits on a chunk nobody requested.
	var planet: Planet = get_parent() as Planet
	if planet == null:
		return ""
	var dir: Vector3 = planet.local_dir_of(world_pos)
	if dir.is_zero_approx():
		return ""
	# The client's FINEST LOD nside on crack planets, so collision is built on the same grid the
	# visual renders; the export nside otherwise (see PlanetData.collision_detail_nside).
	var nside: int = planet_data.collision_detail_nside()
	return "hp_n%d_p%d" % [nside, HEALPix.vec2pix_nest(nside, dir)]


## True when the chunk covering [param world_pos] already carries its collision body.
##
## The server builds terrain collision chunk by chunk, around the bodies that need it, and the
## generation runs on worker threads — so there is a window after a body is created where there is
## simply NOTHING under it. During that window the only shapes in reach are the planet-wide fallbacks,
## which sit 100-200 m below the playable surface: a body released into it falls straight through.
## Anything that would let a body fall must ask this first.
##
## NB: `initial_chunks_ready` cannot serve here — server-side it is emitted BEFORE any chunk loads.
##
## On a Dying Mountain massif the chunk is not the ground yet: its fine tiles are (_dm_collision_acquire), metres over it,
## and they come after it. A body let down between the two stood under the rock, and stayed there.
func has_collision_under(world_pos: Vector3) -> bool:
	if not _server_collision_loaded:
		return false
	var key: String = collision_chunk_key(world_pos)
	if key == "" or not (_server_collision_chunks.has(key) or _server_stale_chunks.has(key)):
		return false
	var dir := (get_parent() as Planet).local_dir_of(world_pos)
	# On a massif the ground is its fine tile: the chunk under it is the plain it stands on.
	return next_chunks_here(key, dir) and (_dm_collision == null or _dm_collision.ready_at(key, dir))


## Is each chunk near enough for a block of its plateau to stand over [param dir], in chunk [param key], built too? Let go
## before that block came, a body was under it, 50 m down (tarsis_3, 39.16885 W 24.68325 N, 2026-12-22). Only the chunks
## wanted here are waited for: the others never come.
func next_chunks_here(key: String, dir: Vector3) -> bool:
	if not planet_data.corundum_default_biome:
		return true
	var axes: Array = Planet.local_axes(dir)
	var nside := planet_data.collision_detail_nside()
	for y in range(-1, 2):
		for x in range(-1, 2):
			var off := ((axes[0] as Vector3) * x + (axes[1] as Vector3) * y) * OVERHANG_M / planet_data.radius
			var other := "hp_n%d_p%d" % [nside, HEALPix.vec2pix_nest(nside, (dir + off).normalized())]
			if other != key and _residency_keys.has(other) and not _server_collision_chunks.has(other) \
					and not _server_stale_chunks.has(other):
				return false
	return true


## Replace the pinned-chunk set and re-apply residency.  Pinned chunks
## are forcibly resident regardless of the zone's desired set, and are
## NEVER evicted by set_resident_chunks().  Use this for active-body
## pinning (RigidBody3D on a chunk → pin until it sleeps).  [param ranks] are
## the keys' places in the build order (see _next_queued_chunk), 0 without them.
func set_pinned_chunks(pin_keys: PackedStringArray, ranks := PackedInt32Array()) -> void:
	_pinned_chunks.clear()
	for i in pin_keys.size():
		_pinned_chunks[pin_keys[i]] = ranks[i] if i < ranks.size() else 0
	# Without a loaded root we can't materialise anything; the pin set is
	# applied after init.
	if _server_collision_loaded:
		_apply_residency()


## Compute the effective resident set as (desired ∪ pinned) and load /
## unload chunks accordingly.  Pinned chunks override eviction.
func _apply_residency() -> void:
	var effective: Dictionary = {}
	for k in _last_desired_keys:
		effective[k as String] = true
	for k in _pinned_chunks.keys():
		effective[k as String] = true

	_publish_residency(effective)

	# Fine collision chunks (deeper nside, pinned under active bodies) carve
	# the cracks the coarse export chunks flatten.  Drop the coarse export
	# chunk beneath each fine pin so its flat plateau doesn't overlay — and
	# block — the carved canyon underneath it.
	var export_nside := planet_data.export_nside
	for k in _pinned_chunks.keys():
		var kn := _parse_nside_from_key(k as String)
		if kn > export_nside:
			var kip := _parse_ipix_from_key(k as String)
			if kip >= 0:
				# NESTED ipix: parent export tile = ipix >> 2·log2(nside/export).
				var parent := kip
				var ns := kn
				while ns > export_nside:
					parent >>= 2
					ns >>= 1
				effective.erase("hp_n%d_p%d" % [export_nside, parent])

	# Unload chunks no longer in effective set (and not pinned).
	for k in _server_collision_chunks.keys().duplicate():
		if not effective.has(k):
			_unload_chunk(k as String)

	for k: String in _server_stale_chunks.keys():
		if not effective.has(k):
			_drop_stale_chunk(k)

	# Mark in-flight tasks for evicted chunks so the poll discards their result.
	for k in _server_chunk_tasks.keys():
		if not effective.has(k as String):
			_server_chunk_tasks[k as String]["evicted"] = true

	# Prune the backlog queue for chunks that are no longer wanted.
	var pruned: Array[Dictionary] = []
	for entry in _server_chunk_queue:
		if effective.has((entry as Dictionary)["key"]):
			pruned.append(entry)
	_server_chunk_queue = pruned

	# Load missing chunks (not resident and not already loading / queued).
	var missing: Array = []
	for k in effective.keys():
		var key := k as String
		if not _server_collision_chunks.has(key) and not _server_chunk_tasks.has(key):
			var _mn := _parse_nside_from_key(key)
			var _mi := _parse_ipix_from_key(key)
			if _mn > 0 and _mi >= 0:
				missing.append(Vector2i(_mn, _mi))
			_load_chunk(key)

	# Toutes les tuiles de la zone d'un coup, maintenant que le jeu désiré est connu.
	# Le garde n'examine que quatre chunks par frame : sans cette passe, une zone neuve
	# demanderait ses tuiles au compte-gouttes et mettrait des minutes à devenir solide.
	# Non bloquant, et sans effet sur une planète qui ne streame pas.
	_prefetch_zone(missing)

	# Bridges outlive the chunks that reference them; collect the ones nothing
	# has claimed back, after the load pass has had its chance to.
	_sweep_orphan_bridges()


## SERVER: asks for the tiles of the chunks of [param missing] that are due, on a worker, one task at a time: looking at a tile
## reads it when it is on the disk, and the first look at a zone held the main thread up to 0.8 s (Tarsis 3, 2026-12-24).
func _prefetch_zone(missing: Array) -> void:
	if _prefetch_task >= 0:
		if not WorkerThreadPool.is_task_completed(_prefetch_task):
			return  # the others at the next sweep, an eighth of a second later
		PerfTasks.wait(_prefetch_task, "planet_terrain")
		_prefetch_task = -1
	var due := TileResidency.prefetch_due(_prefetch_asked, missing, Time.get_ticks_msec())
	if due.is_empty() or (planet_data.remote_source == null and planet_data.remote_modifiers == null):
		return
	var data := planet_data
	_prefetch_task = PerfTasks.add_task("residency:prefetch", func() -> void: TileResidency.prefetch_chunks(data, due))


## SERVER: the chunk keys currently wanted (zone ∪ pins), as a set. Do not modify it.
func residency_keys() -> Dictionary:
	return _residency_keys


## Stargrot: stale chunks a cave's visitor must not see (key → true), hidden by _hide_stale_in_caves.
var _stargrot_hidden: Dictionary = {}


## Stargrot: a stale chunk kept on screen until its replacement arrives lies metres under the fine ground (a
## coarse parent cuts corners) and its material is double-sided. Seen from inside a cave it crossed the
## galleries as a flat slab of ground. From inside the rock (CavePlanetRegistry.inside_rock) the surface is
## only seen through the openings, so stale chunks are not drawn there; they come back on leaving.
func _hide_stale_in_caves(desired: Dictionary, local_cam: Vector3) -> void:
	var underground := CavePlanetRegistry.inside_rock(planet_data, local_cam) \
			or MineSite.contains_point(to_global(local_cam))
	for key: String in _stargrot_hidden.keys():
		if underground and _active_chunks.has(key) and not desired.has(key):
			continue
		var shown: MeshInstance3D = (_active_chunks.get(key, {}) as Dictionary).get("mesh_instance")
		if is_instance_valid(shown):
			shown.visible = true
		_stargrot_hidden.erase(key)
	if not underground:
		return
	for key: String in _active_chunks:
		if desired.has(key) or _stargrot_hidden.has(key):
			continue
		var hidden: MeshInstance3D = _active_chunks[key].get("mesh_instance")
		if is_instance_valid(hidden) and hidden.visible:
			hidden.visible = false
			_stargrot_hidden[key] = true


## client.ini [debug] debug_cave_chunks: every 3 s, the terrain chunks drawn over the mouth of each cave cut
## within 400 m of the camera, to tell a stale chunk left on screen from a wanted one built without the cut.
var _debug_cave_chunks: bool = ClientConfig.get_bool("debug_cave_chunks", false)
var _debug_cave_chunks_ms: int = 0


func _log_cave_chunks(desired: Dictionary, local_cam: Vector3) -> void:
	var now := Time.get_ticks_msec()
	if now - _debug_cave_chunks_ms < 3000:
		return
	_debug_cave_chunks_ms = now
	for site: CavePlacement in planet_data.stargrot_cut_sites:
		var mouth := site.surface_transform().origin
		var away := mouth.distance_to(local_cam)
		if away > 400.0:
			continue
		var found := PackedStringArray()
		for key: String in _active_chunks:
			var shown: MeshInstance3D = (_active_chunks[key] as Dictionary).get("mesh_instance")
			if not is_instance_valid(shown) or shown.mesh == null:
				continue
			if not (shown.transform * shown.mesh.get_aabb()).grow(2.0).has_point(mouth):
				continue
			found.append("%s %s %s clipped=%d" % [key, "wanted" if desired.has(key) else "STALE",
				"shown" if shown.visible else "hidden", int(shown.mesh.get_meta(CaveTerrainCut.CUT_META, 0))])
		print("[CaveChunks] '%s' mouth %.0f m away, inside rock=%s: %s" % [site.placement_id, away,
			str(CavePlanetRegistry.inside_rock(planet_data, local_cam)),
			", ".join(found) if not found.is_empty() else "no chunk over the mouth"])


## Both server zone/pins and client LOD publish their native desired leaves to shared subscribers.
func _publish_residency(effective: Dictionary) -> void:
	var diff: Array = residency_diff(_residency_keys, effective)
	_residency_keys = effective.duplicate()
	if not (diff[0] as PackedStringArray).is_empty() or not (diff[1] as PackedStringArray).is_empty():
		residency_changed.emit(diff[0], diff[1])


## [added, removed] between two key sets, both as PackedStringArray.
static func residency_diff(before: Dictionary, after: Dictionary) -> Array:
	var added := PackedStringArray()
	var removed := PackedStringArray()
	for k in after:
		if not before.has(k):
			added.append(k)
	for k in before:
		if not after.has(k):
			removed.append(k)
	return [added, removed]


## Enqueue a HEALPix chunk for async collision loading.  Returns immediately;
## the heavy work (heightmap + shape generation) runs in WorkerThreadPool tasks
## and the resulting CollisionShape3D is attached on the main thread by
## _server_poll_chunk_tasks() once both phases complete.
func _load_chunk(key: String) -> void:
	# Skip if already resident or already loading.
	if _server_collision_chunks.has(key) or _server_chunk_tasks.has(key):
		return

	var ipix := _parse_ipix_from_key(key)
	if ipix < 0:
		push_warning("[PlanetTerrain] _load_chunk: invalid key '%s'" % key)
		return
	var _nside := _parse_nside_from_key(key)
	if _nside <= 0:
		_nside = planet_data.export_nside
	# Fine (crack) chunks match the visual's finest LOD grid (chunk_resolution);
	# coarse export chunks keep the denser recipe resolution.
	var col_res := planet_data.collision_col_res_for(_nside)

	# Dedup against the backlog queue.
	for entry in _server_chunk_queue:
		if (entry as Dictionary).get("key", "") == key:
			return
	# Left to the next physics frame (_server_poll_chunk_tasks). Drained here, a zone that arrives had each of its 25
	# chunks look at eight of them, their tiles still on their way: 300 ms in one sweep (Tarsis 3, 2026-12-24).
	_server_chunk_queue.append({ "key": key, "ipix": ipix, "col_res": col_res })


## Free the collision shape and any spawned feature nodes for [param key].
## Also marks any in-flight async loading task as evicted so its result is
## discarded when the task completes.
func _unload_chunk(key: String) -> void:
	_drop_stale_chunk(key)
	if _server_collision_chunks.has(key):
		var body: Node = _server_collision_chunks[key]
		if PropNet.prof_on:
			PropNet.prof_chunk_unloads += 1  # TEMPORARY (étape 0d): measure the churn under the player
		body.queue_free()
		_server_collision_chunks.erase(key)
	_release_bridges(key)
	var rocks: Variant = _nova_rock_jobs.get(key)
	if rocks is Array:
		(rocks as Array)[0] = true  # its rocks' task stops where it is
	if _server_feature_nodes.has(key):
		for n in _server_feature_nodes[key]:
			if is_instance_valid(n):
				_free_chunk_feature(n)
		_server_feature_nodes.erase(key)
	if _dm_collision != null:
		_dm_collision.release(key)
	if _server_chunk_tasks.has(key):
		_server_chunk_tasks[key]["evicted"] = true


## The resident chunk [param key] is to be rebuilt: the residency sees it missing and loads it again,
## but its body and features stand until _server_assemble_chunk has the new ones.
func _keep_chunk_until_rebuilt(key: String) -> void:
	_release_bridges(key)
	_server_stale_chunks[key] = {"body": _server_collision_chunks[key],
			"features": _server_feature_nodes.get(key, [])}
	_server_collision_chunks.erase(key)
	_server_feature_nodes.erase(key)


## Free what [param key] was still standing on, if anything.
func _drop_stale_chunk(key: String) -> void:
	var stale: Dictionary = _server_stale_chunks.get(key, {})
	if stale.is_empty():
		return
	_server_stale_chunks.erase(key)
	(stale["body"] as Node).queue_free()
	for n in stale["features"]:
		if is_instance_valid(n):
			_free_chunk_feature(n)


# ------------------------------------------------------------------
# Async server collision loading
# ------------------------------------------------------------------

## Promote entries from _server_chunk_queue into active tasks up to
## MAX_SERVER_CHUNK_TASKS.  Called every physics frame (_server_poll_chunk_tasks),
## after the completed tasks are taken.
func _server_drain_chunk_queue() -> void:
	# Un chunk différé retourne en fin de file. Sans borne, le drain le ressortirait
	# aussitôt et tournerait sur la file entière à chaque appel — c'est ce motif exact
	# qui avait fait tomber le CLIENT à 0,2 FPS. Chaque entrée est donc examinée au plus
	# une fois par passage.
	# Deux fois les créneaux de tâche, comme le backlog du client : de quoi remplacer ce
	# qui vient de finir sans réexaminer une zone de plusieurs centaines de chunks à
	# chaque tick. La passe de prefetch ci-dessus a déjà demandé toutes les tuiles, donc
	# les différés ne le restent pas longtemps.
	var budget: int = mini(_server_chunk_queue.size(), MAX_SERVER_CHUNK_TASKS * 2)
	var deferred: Array[Dictionary] = []
	var pad_tiles_looked := {}
	while budget > 0 and _server_chunk_tasks.size() < MAX_SERVER_CHUNK_TASKS \
			and not _server_chunk_queue.is_empty():
		budget -= 1
		var entry: Dictionary = _server_chunk_queue.pop_at(_next_queued_chunk())
		var key: String = entry["key"]
		if _server_collision_chunks.has(key) or _server_chunk_tasks.has(key):
			continue  # Loaded or started since it was queued.
		# A pad waiting for its elevation tiles is waiting for the SAME tiles the chunk needs: if it only
		# came in at the next throttled poll (_poll_starved_pads), the chunk would be built bare and then
		# rebuilt — on the server an unload and a reload, the ground gone from under whatever stands on
		# it, and a truck parked there left sunk 3 m under the platform when the pad came back. Only the
		# tiles round this chunk, each once a drain (they do not move between two starts): a chunk that
		# waits is looked at again every frame, and the villages of the whole planet were with it.
		_catch_up_starved_pads_near(_parse_nside_from_key(key), entry["ipix"], pad_tiles_looked)
		if not _server_start_chunk_load(key, entry["ipix"], entry["col_res"], entry.get("skip_cache", false)):
			deferred.append(entry)
	_server_chunk_queue.append_array(deferred)


## Where in _server_chunk_queue the next chunk to build is: the nearest to a body on the ground (lowest
## pin rank), the oldest among equals. In plain order of arrival, the chunk under a truck waited behind a
## city's others, and a city's can take seconds each.
func _next_queued_chunk() -> int:
	var best := 0
	var best_rank := INF
	for i in _server_chunk_queue.size():
		var rank := float(_pinned_chunks.get(_server_chunk_queue[i]["key"], INF))
		if rank < best_rank:
			best = i
			best_rank = rank
	return best


## Begin async loading for one chunk.  A collision shape in the disk cache is
## read on a worker thread (phase 2, see [method _server_submit_cache_read]);
## without one, pre-loads recipe data on the main thread (~0.5 ms), then
## submits generate_heightmap to a worker thread (phase 0).  When that
## completes, _server_poll_chunk_tasks() stores the image and submits
## generate_collision_shape_healpix (phase 1).
## [param skip_cache]: the cached shape was read and refused, build it.
## Rend false quand le chunk est DIFFÉRÉ faute de tuiles : l'appelant le remet en file.
func _server_start_chunk_load(key: String, ipix: int, col_res: int, skip_cache: bool = false) -> bool:
	if stargrot_registry != null and not stargrot_registry.ready_for_chunk(key):
		return false
	# The starved pads round it were caught up by the caller (_server_drain_chunk_queue).
	if not skip_cache and _chunk_cache != null and _chunk_cache.has_collision(key, 0) \
			and not planet_data.chunk_cache_ineligible(_parse_nside_from_key(key), ipix):
		return _server_submit_cache_read(key, ipix, col_res)
	return _server_continue_chunk_load(key, ipix, col_res, null)


## Phase 2: read the cached collision shape of [param key] off the main thread. Read on the main thread it
## cost 8-15 ms a chunk, and a zone change starts five at once (2026-11-07 measure: 93-114 ms in one
## frame). [method _server_poll_chunk_tasks] validates it and carries on with
## [method _server_continue_chunk_load].
##
## The file is read by ResourceLoader's own threads ([code]load_threaded_request[/code], asked from here),
## NOT by a ResourceLoader.load inside a WorkerThreadPool task: on Godot 4.7.2 such a load never lets go of
## what it read, whatever the cache mode — every cached chunk the server ever read stayed in memory with its
## Jolt mesh, ~60 MiB per wave of players (heaptrack, test/perf/server_memory_soak, 2026-12-02). Each request
## is collected by [method _server_take_cache_read], evicted or not: one left uncollected leaks as well.
## Its shape is then prepared on a worker ([method prepare_chunk_shape]), as before.
## Same return as [method _server_start_chunk_load].
func _server_submit_cache_read(key: String, ipix: int, col_res: int) -> bool:
	var path := _chunk_cache.collision_path(key, 0)
	if ResourceLoader.load_threaded_request(path, "", false, ResourceLoader.CACHE_MODE_IGNORE) != OK:
		return _server_continue_chunk_load(key, ipix, col_res, null)
	# [shape, read µs]: the read's wall time, then the shape once the worker prepared it.
	var result_ref: Array = [null, Time.get_ticks_usec()]
	_server_chunk_tasks[key] = {
		"phase": 2, "task_id": -1, "result_ref": result_ref, "read_path": path,
		"ipix": ipix, "col_res": col_res, "evicted": false,
	}
	return true


## A phase-2 entry whose file is still being read ([code]read_path[/code]): once ResourceLoader is done, takes
## the shape (always: an uncollected request is never freed) and hands it to a worker to prepare. Returns
## whether the entry is finished with no task left to wait for (evicted, or nothing usable read).
## [param wait] blocks until the read is done (the planet going away).
func _server_take_cache_read(key: String, entry: Dictionary, wait: bool = false) -> bool:
	var path: String = entry["read_path"]
	if not wait and ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		return false
	var cs := ResourceLoader.load_threaded_get(path) as ConcavePolygonShape3D
	entry.erase("read_path")
	var result_ref: Array = entry["result_ref"]
	result_ref[1] = Time.get_ticks_usec() - int(result_ref[1])
	if cs == null or entry.get("evicted", false) or wait:
		return true
	var nside := _parse_nside_from_key(key)
	if nside <= 0:
		nside = planet_data.export_nside
	var ipix: int = entry["ipix"]
	entry["task_id"] = PerfTasks.add_task("terrain:srv_cache_prepare", func():
		prepare_chunk_shape(cs, nside, ipix)
		result_ref[0] = cs
	)
	return false


## The rest of [method _server_start_chunk_load], once the disk cache has answered: [param cached_shape]
## is its VALIDATED shape, or null to build one. Rend false quand le chunk est DIFFÉRÉ faute de tuiles.
func _server_continue_chunk_load(key: String, ipix: int, col_res: int,
		cached_shape: ConcavePolygonShape3D) -> bool:
	# File mode: skip recipe phase-0. The shape task lazily loads the .r32 tile
	# via load_chunk_heightmap() while sampling collision heights.
	var key_nside := _parse_nside_from_key(key)
	if key_nside <= 0:
		key_nside = planet_data.export_nside
	# A village's ground still being prepared on a worker (PlanetData.submit_village_bed) reaches this
	# chunk: wait for it, as for a tile. Built now, the chunk would be built without it and unloaded and
	# loaded again the moment it lands — the ground gone from under whatever stands on it.
	if planet_data.village_bed_pending_for_chunk(key_nside, ipix):
		return false

	# La MÊME garantie que côté client, et elle vaut davantage ici. Sans elle, une tuile
	# absente ne fait pas échouer l'échantillonnage : il retombe sur la carte
	# équirectangulaire globale, une surface plus plate de plusieurs centaines de mètres
	# (voir PlanetData.sample_height_for_direction). La forme est alors bâtie sur ce
	# repli, ÉCRITE DANS LE CACHE DISQUE, puis attachée — et le joueur traverse le sol
	# pour atterrir sur le filet de sécurité. _cached_shape_valid ne l'attrape pas : il ne
	# contrôle que les formes RELUES du cache, et il les compare à une surface vive qui,
	# tant que les tuiles manquent, est ce même repli. Les deux sont d'accord, à tort.
	#
	# Une forme déjà en cache et jugée valide n'a rien à attendre : elle porte du vrai
	# relief, c'est ce que _cached_shape_valid vient de vérifier.
	if cached_shape == null \
			and not TileResidency.request_chunk_tiles(planet_data, key_nside, ipix):
		return false
	# The line-bake regions, even under a cached shape: the chasm crossings of the chunk come from
	# them, and a deck is the only collision over a gorge (see LineBake).
	if not planet_data.line_regions_ready(key_nside, ipix):
		return false

	if planet_data.chunk_heightmaps_dir != "":
		if cached_shape != null:
			_server_submit_jolt_build(key, ipix, col_res, cached_shape)
		else:
			_server_submit_shape_task(key, ipix, col_res)
		return true

	# Fast-path: both image and shape already available — assemble now.
	if planet_data.is_chunk_cached(key):
		if cached_shape != null:
			_server_submit_jolt_build(key, ipix, col_res, cached_shape)
		else:
			_server_submit_shape_task(key, ipix, col_res)
		return true

	# Phase 0: pre-load recipe data sync on the main thread (~0.5 ms),
	# then submit the CPU-heavy generate_heightmap to a worker thread.
	var preloaded := planet_data._load_recipe_data_sync(ipix, key)
	if preloaded.is_empty():
		push_warning("[PlanetTerrain] _load_chunk: recipe '%s' not found — skipping." % key)
		return true

	var recipe_data: Dictionary = preloaded["recipe"]
	var resolution: int = planet_data._recipe_resolution
	var planet_radius: float = planet_data.radius
	var elev_min: float = planet_data.height_offset
	var elev_range: float = planet_data.max_height

	var result_ref: Array = [null]
	var task_entry := {
		"phase": 0, "task_id": -1, "result_ref": result_ref,
		"ipix": ipix, "col_res": col_res,
		"cached_shape": cached_shape, "evicted": false,
	}
	_server_chunk_tasks[key] = task_entry

	var task_id := PerfTasks.add_task("terrain:srv_chunk_load", func():
		var gen_result := ChunkRecipeGenerator.generate_heightmap(
			recipe_data, resolution, planet_radius, elev_min, elev_range)
		var populate_zones := ChunkRecipeGenerator.get_populate_zones(recipe_data)
		var linear_feats: Array = recipe_data.get("linear_features", [])
		var radial_feats: Array = recipe_data.get("radial_features", [])
		var img: Image = gen_result[0] as Image if gen_result.size() > 0 else null
		var craters: Array = gen_result[1] if gen_result.size() > 1 else []
		result_ref[0] = [img, craters, populate_zones, linear_feats, radial_feats]
	)
	task_entry["task_id"] = task_id
	return true


## Submit a phase-3 task that builds [param shape]'s Jolt mesh on a worker (see [method prebuild_jolt_shape]);
## [method _server_poll_chunk_tasks] assembles the chunk once it is done. [param shape] comes from a chunk
## task (generated or read from the disk cache) and was prepared there (see [method prepare_chunk_shape]).
func _server_submit_jolt_build(key: String, ipix: int, col_res: int, shape: ConcavePolygonShape3D) -> void:
	var space := _jolt_prebuild_space()
	# What the chunk task did to the shape — its faces, its winding, its debug colour — is still waiting in
	# the physics server's command queue: shape_set_data from another thread is queued for the main thread
	# (PhysicsServer3DWrapMT), so until it runs the Jolt shape is EMPTY. Any server call from the main
	# thread runs that queue first; this one does nothing else.
	PhysicsServer3D.space_is_active(space)
	# Fetched here: the server refuses it to other threads. The object itself is Jolt's, not wrapped, and
	# may be queried from a worker.
	var state := PhysicsServer3D.space_get_direct_state(space)
	var result_ref: Array = [shape]
	var task_entry := {
		"phase": 3, "task_id": -1, "result_ref": result_ref,
		"ipix": ipix, "col_res": col_res, "evicted": false,
	}
	_server_chunk_tasks[key] = task_entry
	task_entry["task_id"] = PerfTasks.add_task("terrain:srv_jolt", func():
		prebuild_jolt_shape(shape, state)
	)


## Submit a phase-1 WorkerThreadPool task that generates the collision shape.
## The heightmap image MUST already be stored in planet_data before calling.
func _server_submit_shape_task(key: String, ipix: int, col_res: int) -> void:
	if _late_pads_pending:
		_late_pads_fresh[key] = true  # started after the late pads entered the index: already right
	var pd := planet_data
	var nside := _parse_nside_from_key(key)
	if nside <= 0:
		nside = planet_data.export_nside
	# result_ref[1] porte la durée de génération : écrit par le worker sur un index qui
	# existe déjà, lu par le thread principal seulement après is_task_completed().
	var result_ref: Array = [null, 0]
	var task_entry := {
		"phase": 1, "task_id": -1, "result_ref": result_ref,
		"ipix": ipix, "col_res": col_res,
		"cached_shape": null, "evicted": false,
	}
	_server_chunk_tasks[key] = task_entry
	var task_id := PerfTasks.add_task("terrain:srv_shape", func():
		var _t0 := Time.get_ticks_usec() if PropNet.prof_on else 0
		var shape := PlanetChunk.generate_collision_shape_healpix(pd, nside, ipix, col_res)
		if _t0 != 0:
			result_ref[1] = Time.get_ticks_usec() - _t0
		if shape != null:
			prepare_chunk_shape(shape, nside, ipix)
		result_ref[0] = shape
	)
	task_entry["task_id"] = task_id


## Poll all in-flight server collision tasks.  Called every frame by
## _physics_process when is_server.  Stores heightmap results, promotes
## phase-0 completions to phase-1, and assembles finished shapes.
func _server_poll_chunk_tasks() -> void:
	if _server_chunk_tasks.is_empty():
		_server_drain_chunk_queue()
		return

	var completed_keys: Array[String] = []
	for key: String in _server_chunk_tasks:
		var entry: Dictionary = _server_chunk_tasks[key]
		if entry.has("read_path"):
			if _server_take_cache_read(key, entry):
				completed_keys.append(key)
			continue
		var tid: int = entry["task_id"]
		if tid >= 0 and WorkerThreadPool.is_task_completed(tid):
			completed_keys.append(key)

	# Over one rendered frame, whatever its catch-up physics steps: a big chunk's body costs ~50 ms to add,
	# and several in one frame added up.
	var frame := Engine.get_process_frames()
	if frame != _server_assemble_frame:
		_server_assemble_frame = frame
		_server_assemble_end_us = Time.get_ticks_usec() + SERVER_ASSEMBLE_BUDGET_US
		_server_assemble_spent = false
	for key in completed_keys:
		if _server_assemble_spent and Time.get_ticks_usec() >= _server_assemble_end_us:
			break
		_server_assemble_spent = true
		var entry: Dictionary = _server_chunk_tasks[key]
		if int(entry["task_id"]) >= 0:  # -1: a cache read that ended with no task (_server_take_cache_read)
			PerfTasks.wait(entry["task_id"], "planet_terrain")
		_server_chunk_tasks.erase(key)

		if entry.get("evicted", false):
			# Evicted to be rebuilt (a profile born under it), not dropped.
			if entry.get("reload", false) and not _server_stale_over_hole(key, entry):
				_load_chunk(key)
			continue

		var phase: int = entry["phase"]
		var ipix: int = entry["ipix"]
		var col_res: int = entry["col_res"]
		var nside := _parse_nside_from_key(key)
		if nside <= 0:
			nside = planet_data.export_nside

		if phase == 0:
			var arr: Array = entry["result_ref"][0] as Array \
					if entry["result_ref"][0] != null else []
			var img: Image = arr[0] as Image if arr.size() > 0 else null
			if img:
				var craters: Array = arr[1] if arr.size() > 1 else []
				var pz: Array = arr[2] if arr.size() > 2 else []
				var lf: Array = arr[3] if arr.size() > 3 else []
				var rf: Array = arr[4] if arr.size() > 4 else []
				planet_data.store_chunk_image(key, img, craters, pz, lf, rf)
			var cs: ConcavePolygonShape3D = \
					entry.get("cached_shape") as ConcavePolygonShape3D
			if cs != null:
				_server_submit_jolt_build(key, ipix, col_res, cs)
			elif img != null:
				_server_submit_shape_task(key, ipix, col_res)
			else:
				push_warning("[PlanetTerrain] async _load_chunk: recipe '%s' null — skipping." % key)

		elif phase == 1:
			var shape: ConcavePolygonShape3D = \
					entry["result_ref"][0] as ConcavePolygonShape3D
			var _cu: int = entry["result_ref"][1] if entry["result_ref"].size() > 1 else 0
			if _cu > 0:
				PropNet.prof_col_calls += 1
				PropNet.prof_col_usec += _cu
			if shape:
				if _chunk_cache and _persistable(shape) \
						and not planet_data.chunk_cache_ineligible(nside, ipix):
					_chunk_cache.save_collision(key, 0, shape)
				_server_submit_jolt_build(key, ipix, col_res, shape)
			else:
				push_warning("[PlanetTerrain] async _load_chunk: shape '%s' null — skipping." % key)

		elif phase == 2:
			# The disk cache's shape, read on a worker (_server_submit_cache_read): checked here, where
			# the live surface it is compared with may be sampled, then the load goes on as it always did.
			var cs: ConcavePolygonShape3D = entry["result_ref"][0] as ConcavePolygonShape3D
			if cs != null:
				_chunk_cache.cache_hits += 1
				if PropNet.prof_on:
					PropNet.prof_cache_load_calls += 1
					PropNet.prof_cache_load_usec += int(entry["result_ref"][1])
				# Discard a cached shape that was baked from fallback heights (see
				# _cached_geom_valid) — regenerating is far cheaper than a player
				# bouncing forever between a wrong collision floor and the real surface.
				if not _cached_shape_valid(cs, nside, ipix, key):
					cs = null
			if not _server_continue_chunk_load(key, ipix, col_res, cs):
				# Deferred for want of tiles: back in the queue, without reading the cache again.
				_server_chunk_queue.append({"key": key, "ipix": ipix, "col_res": col_res, "skip_cache": true})

		elif phase == 3:
			# Its Jolt mesh built on a worker (_server_submit_jolt_build): add_child only links it.
			_server_assemble_chunk(key, nside, ipix, entry["result_ref"][0] as ConcavePolygonShape3D)
			if entry.get("then_reload", false):
				# A stale shape over a hole (_server_stale_over_hole): standing, then built again.
				_keep_chunk_until_rebuilt(key)
				_load_chunk(key)

	_server_drain_chunk_queue()


## A collision shape that went stale while it was built (a pad changed its ground: evicted, to reload),
## over a HOLE -- no collision at all there yet, not even a stale one: it is installed all the same, then
## built again ([code]then_reload[/code]); kept out of the disk cache. Dropped, the village's ground under a
## player's home was thrown away build after build (~15 s each) while the village's pads kept coming in
## batches, and came up after the spawn hold had given up (20 s, 2026-11-29). Where a collision stands, the
## old one stays until the rebuild, as before. Returns whether it took the shape.
func _server_stale_over_hole(key: String, entry: Dictionary) -> bool:
	if _server_collision_chunks.has(key) or _server_stale_chunks.has(key):
		return false
	var phase := int(entry.get("phase", -1))
	if phase != 1 and phase != 3:
		return false
	var shape := entry["result_ref"][0] as ConcavePolygonShape3D
	if shape == null:
		return false
	if phase == 1:
		_server_submit_jolt_build(key, int(entry["ipix"]), int(entry["col_res"]), shape)
		_server_chunk_tasks[key]["then_reload"] = true
		return true
	var nside := _parse_nside_from_key(key)
	_server_assemble_chunk(key, nside if nside > 0 else planet_data.export_nside, int(entry["ipix"]), shape)
	_keep_chunk_until_rebuilt(key)
	_load_chunk(key)
	return true


## Chunk-local origin that server collision faces are rebased against
## (see [method PlanetChunk.generate_collision_shape]).  The CollisionShape3D
## is offset by exactly this value — applied in double precision by the node
## transform — so the small float32 faces land back on the visual surface.
## Cette géométrie a-t-elle le droit d'aller dans le cache disque ?
##
## Non si un seul de ses sommets a lu un ANCÊTRE faute d'avoir sa propre tuile alors que
## celle-ci est publiée : la surface obtenue est un parent plus lisse, dont l'écart n'est
## borné par rien (35,4 m mesurés sur tarsis_3), et une fois persistée plus rien ne la
## distingue d'une surface correcte — le validateur de version ne regarde que les
## paramètres de la planète, pas la provenance des hauteurs. La géométrie reste utilisée
## tout de suite : on refuse seulement de la graver. Voir PlanetData.climb_mark().
static func _persistable(geom: Resource) -> bool:
	return geom != null and int(geom.get_meta("provisional_climbs", 0)) == 0


func _chunk_collision_origin(nside: int, ipix: int) -> Vector3:
	return PlanetChunk.snap_to_f32(
		HEALPix.pix2vec_nest(nside, ipix) * planet_data.radius)


## Make [param shape] solid from both sides, wind its faces CLOCKWISE-front and give it its debug colour.
## Idempotent, and safe on a worker thread: the server runs it in its chunk tasks, before
## [method prebuild_jolt_shape], because each of these changes drops the Jolt shape already built
## (JoltConcavePolygonShape3D::set_data destroys it, even for an unchanged backface_collision) — made after
## the build, the whole build came back in add_child on the main thread.
##
## The winding: geometric normal (e1-e0)x(e2-e0) pointing INTO the ground. backface_collision keeps physics
## solid either way, but the NPC navmesh bake parses these bodies through the same face pipeline as mesh/CSG
## sources, which expects CW-front input (it flips for Recast internally): faces whose geometric normal points
## OUTWARD bake ZERO navmesh while raycasts hit them fine, sealing NPCs inside any building placed on terrain.
## Proven empirically on the real cached chunk hp_n8192_p214960184 (scratchpad navbake_chunk_test.gd,
## 2026-08-14): as-cached outward winding -> 0 polygons, flipped -> polygons. Winding is uniform within a chunk
## (HEALPix grid orientation varies per base face), so one detection on the first non-degenerate triangle
## suffices. Done after generation, not in the generator, so shapes reloaded from the prebaked disk cache are
## corrected too.
static func prepare_chunk_shape(shape: ConcavePolygonShape3D, nside: int, ipix: int) -> void:
	if not shape.backface_collision:
		shape.backface_collision = true  # solid from both sides (cached shapes too)
	# Debug builds (editor, debug export): CollisionShape3D.set_shape() hands the shape its debug colour, and
	# a ConcavePolygonShape3D re-sends all its data for it — the third setter that drops the Jolt build
	# (measured: 50 ms add_child left after a prebuild, 0.1 ms with this). A throwaway node does it here,
	# once; the shape then counts as edited and the body's CollisionShape3D takes its colour, leaving it be.
	tint_in_debug(shape)
	var faces := shape.get_faces()
	var outward := HEALPix.pix2vec_nest(nside, ipix)
	var probe := 0
	while probe + 2 < faces.size():
		var n := (faces[probe + 1] - faces[probe]).cross(faces[probe + 2] - faces[probe])
		if n.length_squared() > 0.000001:
			if n.dot(outward) > 0.0:
				for j in range(0, faces.size() - 2, 3):
					var tmp := faces[j + 1]
					faces[j + 1] = faces[j + 2]
					faces[j + 2] = tmp
				shape.set_faces(faces)
			break
		probe += 3


## Debug builds: [param shape]'s debug colour now, on this thread (see [method prepare_chunk_shape]).
static func tint_in_debug(shape: ConcavePolygonShape3D) -> void:
	if OS.is_debug_build():
		var tint := CollisionShape3D.new()
		tint.shape = shape
		tint.free()


## Build [param shape]'s Jolt mesh (bounding-volume tree, active edges) on the CALLING thread — a server chunk
## task — instead of in add_child on the main thread: ~1.5 µs a triangle, 23-48 ms for the 15-30 k triangle
## chunks along roads and villages, 2.5-3.5 ms for a plain one (2026-11-07 measure). A shape query builds the
## shape it is given (JoltShape3D::try_build, behind that shape's own mutex) and keeps the result, which the
## body then reuses. [param state] is the direct state of a private space that holds nothing and is never
## stepped, so the query neither waits for nor races the physics step of the world; it is fetched on the main
## thread ([method _server_submit_jolt_build]). Returns the time spent, in µs.
static func prebuild_jolt_shape(shape: Shape3D, state: PhysicsDirectSpaceState3D) -> int:
	if shape == null or state == null:
		return 0
	var t0 := Time.get_ticks_usec()
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape_rid = shape.get_rid()
	query.collision_mask = 0
	query.collide_with_bodies = false
	# A result of its own: this runs on several chunk tasks at once, a shared one would be written by all.
	var found := PhysicsIntersectShapeResult3D.new()
	found.max_intersections = 1
	state.intersect_shape_into(query, found)
	return Time.get_ticks_usec() - t0


## The private physics space of [method prebuild_jolt_shape], created on first use (main thread) and freed
## in [method _exit_tree] once every chunk task has been joined.
func _jolt_prebuild_space() -> RID:
	if not _prebuild_space.is_valid():
		_prebuild_space = PhysicsServer3D.space_create()
	return _prebuild_space


## Create a dedicated StaticBody3D for one chunk, positioned AT the chunk
## origin, with the shape at ZERO local offset.
##
## One small body per chunk instead of offset shapes on a single planet-wide
## body is REQUIRED for Jolt: Jolt's narrowphase runs in float32 relative to a
## body's origin (its double-precision mode only covers body POSITIONS).
## Shapes offset 6,356 km inside one planet-sized body put the contact math at
## float32 ULP ≈ 0.5 m — standing players/vehicles perpetually "danced" on
## centimetre-scale contact noise and vehicles never slept.  With the body
## origin at the chunk centre the narrowphase only ever sees ±~400 m values
## (ULP ≈ 60 µm).  A/B proof: scratchpad per_chunk_body_test.gd (2026-07-07).
## Also helps GodotPhysics' broadphase (many small AABBs vs one planet-sized).
func _make_chunk_collision_body(key: String, nside: int, ipix: int,
		shape: ConcavePolygonShape3D) -> StaticBody3D:
	# A no-op when the server's worker already did it (see prepare_chunk_shape).
	prepare_chunk_shape(shape, nside, ipix)
	var body := StaticBody3D.new()
	body.name = key + "_body"
	# Same identity as the legacy shared PlanetCollision body.
	body.collision_layer = GlobalsDefs.LAYER_WORLD
	body.set_collision_layer_value(GlobalsDefs.LAYER_WORLD, true)
	body.collision_mask = GlobalsDefs.MASK_SOLID
	body.add_to_group(COLLISION_GROUP)
	var col := CollisionShape3D.new()
	col.shape = shape
	col.name = key + "_col"
	body.add_child(col)
	body.position = _chunk_collision_origin(nside, ipix)
	return body


## Attach [param shape] to its own chunk collision body and spawn chunk
## features.  Must be called on the main thread only.  No-op if already
## assembled.
func _server_assemble_chunk(key: String, nside: int, ipix: int,
		shape: ConcavePolygonShape3D) -> void:
	if _server_collision_chunks.has(key):
		return  # Race guard: assembled by another path.
	_drop_stale_chunk(key)
	var body := _make_chunk_collision_body(key, nside, ipix, shape)
	add_child(body)
	_server_collision_chunks[key] = body
	# A shape that read an ANCESTOR tile for some vertex (its own not resident
	# yet) is a smoother parent surface — off by nothing on a plain, by
	# hundreds of metres on tarsis_3's mesa cliffs — and it stays attached
	# until the chunk unloads. Say so: it is the first thing to look for when
	# a player stands in the air or under the ground he sees.
	var _climbs := int(shape.get_meta("provisional_climbs", 0))
	if _climbs > 0:
		push_warning("[PlanetTerrain] SERVER collision %s built with %d vertex(es) on ancestor tiles"
				% [key, _climbs] + " — its surface may differ from the clients' by the parent/child gap")
	if PropNet.prof_on:
		PropNet.prof_chunk_loads += 1  # TEMPORARY (étape 0d): measure the churn under the player
	# get_faces() shares the shape's array (copy on write): only its size is read. The altitude span this
	# line used to give walked every vertex in script — 1-2 ms a plain chunk, 10-27 ms a 15-30 k triangle
	# one near a village, on the main thread at each zone change (2026-11-07 measure).
	var faces: PackedVector3Array = shape.get_faces()
	if faces.size() > 0:
		@warning_ignore("integer_division")
		var tri_count: int = faces.size() / 3
		print("[PlanetTerrain] loaded chunk ", key, " tris=", tri_count,
			" body_global=", body.global_position,
			" body_layer=", body.collision_layer,
			" body_mask=", body.collision_mask)
	# Chunk features (caves/fumaroles/etc.) are keyed at export granularity;
	# only spawn them for coarse export-nside chunks so fine collision
	# sub-chunks pinned under bodies don't duplicate them.
	if nside == planet_data.export_nside:
		_spawn_chunk_features(key, nside, ipix)
	_dm_collision_acquire(key, nside, ipix)
	# Rail modules stand on their own box colliders (RailwayTrack): the bed is
	# in the chunk shape, the rails are not. Built at the collision level, where
	# the chunk's pieces partition the track exactly once.
	if nside == planet_data.collision_detail_nside() and planet_data.has_railways():
		var rail_body := RailwayTrack.make_collision_body(
			planet_data, nside, ipix, _chunk_collision_origin(nside, ipix), key)
		if rail_body:
			_chunks_node.add_child(rail_body)
			if not _server_feature_nodes.has(key):
				_server_feature_nodes[key] = []
			(_server_feature_nodes[key] as Array).append(rail_body)
	# Nova's scattered rocks big enough to bump into (NovaRockCollision), on the finest chunks.
	_nova_lay_rocks(key, nside, ipix, shape)
	# Bridges. This path — not _create_chunk — is the live server residency, and
	# it did not build them: the deck existed on the client and nowhere else, so
	# a vehicle drove along the visible ribbon and fell through the gorge. The
	# deck carries the ONLY collision over a chasm, so the server needs it as
	# much as the terrain it replaces. Deduplicated by span, so a fine
	# sub-chunk pinned under a body cannot build a second one.
	_spawn_bridges({"key": key, "nside": nside, "ipix": ipix, "lod": 0})


## Parse the trailing ipix from a chunk key "hp_nN_pP".  Returns -1 on error.
static func _parse_ipix_from_key(key: String) -> int:
	var parts := key.split("_")
	if parts.size() < 3:
		return -1
	var p_part: String = parts[2]
	if not p_part.begins_with("p"):
		return -1
	return int(p_part.substr(1))


## Parse the nside from a chunk key "hp_nN_pP".  Returns 0 on error so callers
## can fall back to export_nside.  Lets fine (deeper-nside) collision chunks
## pinned under active bodies coexist with the coarse export-nside residency.
static func _parse_nside_from_key(key: String) -> int:
	var parts := key.split("_")
	if parts.size() < 2:
		return 0
	var n_part: String = parts[1]
	if not n_part.begins_with("n"):
		return 0
	return int(n_part.substr(1))


## Server: the fine tiles round a chunk that has just come (dm_collision.gd).
func _dm_collision_acquire(key: String, nside: int, ipix: int) -> void:
	if _dm_collision == null:
		if not planet_data.mountains_active() and not planet_data.has_shores():
			return
		_dm_collision = load("res://scenes/planet/volcano/dm_collision.gd").new(self, planet_data)
	_dm_collision.acquire(key, nside, ipix)


## Spawn cave/fumarole/volcano collision nodes from this chunk's populate
## zones.  Tracked in _server_feature_nodes so _unload_chunk can clean up.
func _spawn_chunk_features(key: String, nside: int, ipix: int) -> void:
	var info := {
		"key": key, "nside": nside, "ipix": ipix, "lod": 0,
		"center": HEALPix.pix2vec_nest(nside, ipix) * planet_data.radius,
	}
	var pz := _get_chunk_populate_zones(info)
	if pz.is_empty():
		return
	var spawned: Array = []
	for zone in pz:
		var bt: String = zone.get("biome_type", "")
		var bd = planet_data.get_biome_by_type(bt)
		if bd == null:
			continue
		var zone_dup: Dictionary = zone.duplicate()
		if not zone_dup.has("biome_index") and bd:
			zone_dup["biome_index"] = bd.biome_index
		if zone.get("coverage", "") == "point":
			if not zone_dup.has("polygon") and zone_dup.has("lon") and zone_dup.has("lat"):
				zone_dup["polygon"] = PackedVector2Array(
					[Vector2(zone_dup["lon"], zone_dup["lat"])])
		if CaveTerrain.is_cave_biome(bd):
			var cave_node := CaveSpawner.spawn(planet_data, info, zone_dup)
			if cave_node:
				_chunks_node.add_child(cave_node)
				spawned.append(cave_node)
	if not spawned.is_empty():
		_server_feature_nodes[key] = spawned


## Rebuild specific collision chunks after a biome update from Horizon.
## [param chunk_keys] — Array of chunk keys ("hp_nN_pP") to rebuild.
## [param biome_update] — Dictionary with biome data to inject before
##   regenerating the collision shape.  Keys:
##     biome_type: String (e.g. "cave", "road")
##     action: String ("add" or "remove")
##     geometry: Dictionary with type, vertices, width, depth
func rebuild_chunks(chunk_keys: Array, biome_update: Dictionary) -> void:
	if not _server_collision_loaded:
		push_warning("[PlanetTerrain] rebuild_chunks called before collision loaded.")
		return

	for key in chunk_keys:
		# Parse ipix/nside from key "hp_nN_pP".
		var parts := (key as String).split("_")
		if parts.size() < 3:
			push_warning("[PlanetTerrain] rebuild_chunks: invalid key '%s'" % key)
			continue
		var ipix := int(parts[2].substr(1))
		var nside := _parse_nside_from_key(key)
		if nside <= 0:
			nside = planet_data.export_nside
		var col_res := planet_data.collision_col_res_for(nside)

		# Inject biome modification into PlanetData.
		planet_data.inject_biome_feature(nside, ipix, biome_update)

		# Invalidate cached recipe so collision picks up the new data.
		planet_data.invalidate_chunk_cache(key)

		# If the chunk isn't currently resident (zone-scoped residency),
		# don't materialise it just for the rebuild — the recipe cache is
		# now invalidated, so the next set_resident_chunks(...) load will
		# pick up the new biome data automatically.  Also drop any stale
		# disk cache entry so the next load regenerates from the recipe.
		if not _server_collision_chunks.has(key):
			if _chunk_cache and _chunk_cache.has_collision(key, 0):
				# Save an empty placeholder is overkill; instead, force the
				# next load to regenerate by deleting the cached file via
				# DirAccess (cheap) — but for now we simply leave it: the
				# next physical load sees the updated recipe and overwrites.
				pass
			print("[PlanetTerrain] rebuild_chunks: '%s' not resident, recipe invalidated" % key)
			continue

		# Reload recipe.
		var result: Array = planet_data._load_recipe_heightmap(ipix, key)
		var img: Image = result[0] as Image if result.size() > 0 else null
		if img:
			var craters: Array = result[1] if result.size() > 1 else []
			var pz: Array = result[2] if result.size() > 2 else []
			var lf: Array = result[3] if result.size() > 3 else []
			var rf: Array = result[4] if result.size() > 4 else []
			planet_data.store_chunk_image(key, img, craters, pz, lf, rf)

		# Remove old chunk collision body.
		if _server_collision_chunks.has(key):
			var old_body: Node = _server_collision_chunks[key]
			old_body.queue_free()
			_server_collision_chunks.erase(key)

		# Regenerate collision shape on its own chunk body.
		var shape := PlanetChunk.generate_collision_shape_healpix(
			planet_data, nside, ipix, col_res)
		if shape:
			var body := _make_chunk_collision_body(key, nside, ipix, shape)
			add_child(body)
			_server_collision_chunks[key] = body
			# Update disk cache.
			if _chunk_cache and _persistable(shape) \
					and not planet_data.chunk_cache_ineligible(nside, ipix):
				_chunk_cache.save_collision(key, 0, shape)

		print("[PlanetTerrain] rebuild_chunks: rebuilt '%s'" % key)


## Offline authoring checkpoint: preserve native terrain/remote-source lifetimes,
## join workers before changing their inputs, and reuse native chunk retirement.
func refresh_stargrot_sites(placements: Array[CavePlacement]) -> void:
	assert(Globals.is_stargrot_explorer())
	await quiesce_stargrot()
	_join_lod_task()
	_join_worker_tasks()  # the pad measures with the rest
	for entry: Dictionary in _pad_queue.values():
		entry["sent"] = false  # measured again if this terrain comes back
	if _pad_pumping and get_tree().process_frame.is_connected(_pump_pad_queue):
		get_tree().process_frame.disconnect(_pump_pad_queue)
	_pad_pumping = false
	if _srv_pads_pumping and get_tree().process_frame.is_connected(_pump_server_pads):
		get_tree().process_frame.disconnect(_pump_server_pads)
	_srv_pads_pumping = false  # what waits is registered when this terrain comes back (batch_terrain_pad)
	_mesh_task_backlog.clear()
	_mesh_slots = 0
	_server_chunk_queue.clear()
	_clear_all_chunks()
	for key in _server_collision_chunks.keys():
		_unload_chunk(key)
	for key: String in _server_stale_chunks.keys():
		_drop_stale_chunk(key)
	if stargrot_registry != null:
		stargrot_registry.retire()
		stargrot_registry.queue_free()
		stargrot_registry = null
	var previous_signature := planet_data.stargrot_signature()
	planet_data.cave_placements = placements
	planet_data.stargrot_plans = []
	planet_data.stargrot_cut_sites = []
	if _chunk_cache != null:
		var version := _chunk_cache.version.trim_suffix(previous_signature) + planet_data.stargrot_signature()
		var base := ChunkDiskCache.SERVER_COLLISION_BASE_DIR if is_server else mesh_cache_base
		_chunk_cache = ChunkDiskCache.new(planet_data.planet_name, version, base)
	if not placements.is_empty():
		stargrot_registry = CavePlanetRegistry.attach(self)
		stargrot_registry.ensure_ready()
	if is_server and (stargrot_registry == null or stargrot_registry.prepared):
		_apply_residency()
	# Retired geometry must leave the tree before new chunks are assembled.
	await get_tree().process_frame
	set_process(true)
	set_physics_process(true)


## Authoring closes/refreshes a live world. Drain before leaving the tree: a worker
## may need main-thread deferred work as well as RenderingServer synchronization.
func quiesce_stargrot() -> void:
	assert(Globals.is_stargrot_explorer())
	await quiesce_offline()


## Standalone planet tests also need to drain native workers before closing their world.
func quiesce_offline() -> void:
	assert(Globals.is_offline_planet_tool())
	if lava_runtime != null:
		lava_runtime.process_mode = Node.PROCESS_MODE_DISABLED
	set_process(false)
	set_physics_process(false)
	var pending: Array[int] = []
	if _lod_task >= 0:
		pending.append(_lod_task)
	for tasks: Dictionary in [_mesh_tasks, _pending_recipes, _server_chunk_tasks, _bridge_tasks]:
		for entry: Dictionary in tasks.values():
			var id := int(entry.get("task_id", -1))
			if id > 0:  # 0 is no task (see _join_worker_tasks): asked about, it is never completed
				pending.append(id)
	while pending.any(func(id: int): return not WorkerThreadPool.is_task_completed(id)):
		await get_tree().process_frame


## Editor: measure the ground under the camera on a worker, into _editor_ground_r.
##
## On the main thread this sample froze the editor: after a "go to" the camera sits over tiles that are
## not loaded yet and the sample waits for them, behind the locks the chunk and bridge workers hold —
## measured 2.9 s for one call, 8.5 s out of 20 s of camera travel. Only the LOD reads the altitude, and
## one update late is harmless: until the answer comes the last ground radius stands.
func _editor_measure_ground(dir: Vector3) -> void:
	if _editor_ground_task >= 0:
		if not WorkerThreadPool.is_task_completed(_editor_ground_task):
			return
		PerfTasks.wait(_editor_ground_task, "planet_terrain")
	if _editor_ground_r <= 0.0:
		_editor_ground_r = planet_data.radius
	var data := planet_data
	_editor_ground_task = PerfTasks.add_task("terrain:editor_ground", func() -> void:
		set_deferred("_editor_ground_r", data.crack_aware_surface_dist(dir)), false, "editor_ground")


func _exit_tree() -> void:
	# Stop waiting on the network first: a chunk task in the middle of a tile download would otherwise hold
	# the joins below for its whole timeout, tile after tile (the editor "not responding" on close).
	if planet_data != null and planet_data.remote_source != null:
		planet_data.remote_source.abort()
	if _editor_ground_task >= 0:
		join_task(_editor_ground_task)
		_editor_ground_task = -1
	for body: Variant in _nova_rocks_coming + _nova_rocks_leaving:
		if is_instance_valid(body):
			for piece: Node in body.get_meta(NOVA_ROCKS.TO_COME, []):  # out of the tree: nothing else frees them
				piece.free()
			body.remove_meta(NOVA_ROCKS.TO_COME)
			if not (body as Node).is_inside_tree():
				(body as Node).free()
	_nova_rocks_coming.clear()
	_nova_rocks_leaving.clear()
	if level_sea != null:
		level_sea.shutdown()
	_reap_volcano_grounds(true)
	_assemble_queue.clear()
	CHUNK_WORK.join_all()
	for task_id: int in _nova_scatter_tasks:
		var stop: Variant = _nova_scatter_tasks[task_id]
		if stop is Array:
			(stop as Array)[0] = true  # a village's chunk is tens of seconds of lay_chunk: the game would not close
	for task_id: int in _nova_scatter_tasks:
		join_task(task_id)
	_nova_scatter_tasks.clear()
	_nova_scatter_waiting.clear()
	_nova_scatter_started.clear()
	_nova_scatter_running = 0
	# In the game the body outlives this terrain (PlanetData.nova_kept): what it still reads is the next one's.
	if Engine.is_editor_hint() and planet_data != null and planet_data.nova != null:
		planet_data.nova.join_textures()
		planet_data.nova.join_scatter()
	if stargrot_registry != null:
		stargrot_registry.retire()
	_join_lod_task()
	_join_worker_tasks()
	if _dm_collision != null:
		_dm_collision.join()
	if _prebuild_space.is_valid():  # after the join: no chunk task queries it any more
		PhysicsServer3D.free_rid(_prebuild_space)
		_prebuild_space = RID()
	if _chunk_cache != null:
		_chunk_cache.save_trusted(true)
	if _atmosphere_lod != null:
		_atmosphere_lod.release()
		_atmosphere_lod = null
	# Joindre le fil de téléchargement avant que la planète disparaisse. La source reste
	# attachée, arrêtée : les tâches de la carte stellaire qui lisent ces données (et que
	# _join_worker_tasks n'attend pas) la lisent sans verrou, et la remettre à null pouvait
	# libérer l'objet sous elles. Un nouveau terrain la remplace au démarrage.
	if planet_data != null and planet_data.remote_source != null:
		planet_data.remote_source.stop()



## Wait for every task still running on the WorkerThreadPool before the planet goes. They read
## planet_data and log as they work: left running while the scene is freed (quitting the game,
## entering it from the menu stage, back to the menu), they touched freed objects and the engine
## crashed on exit — seen as "Nonexistent function 'logs_info' in base 'previously freed'" from a
## mesh task, then signal 11. An entry is dropped once waited for, so each is joined exactly once.
func _join_worker_tasks() -> void:
	for key: String in _server_chunk_tasks:
		if _server_chunk_tasks[key].has("read_path"):  # collected, or ResourceLoader keeps it for good
			_server_take_cache_read(key, _server_chunk_tasks[key], true)
	for tasks: Dictionary in [_mesh_tasks, _pending_recipes, _server_chunk_tasks, _bridge_tasks]:
		for entry: Dictionary in tasks.values():
			var task_id : int = int(entry.get("task_id", -1))
			if task_id > 0:  # 0: a recipe answered without a task (_submit_recipe_task), nothing to wait for
				join_task(task_id)
			if is_same(tasks, _mesh_tasks):  # the thread its build left writing the cache file
				PerfTasks.wait_thread(entry.result_ref[2], "terrain_mesh_save")
		tasks.clear()
	for job: Dictionary in _pad_jobs:  # a pad measure reads planet_data on its worker
		join_task(int(job["id"]))
	_pad_jobs.clear()
	# The disk-cache reads in flight touch nothing of the planet: left to end by themselves.
	for key: String in _cache_loads:
		LaneLoader.leave(_cache_loads[key].path)
	_cache_loads.clear()
	for id: int in _modifier_warm_tasks.values():
		join_task(id)
	_modifier_warm_tasks.clear()
	for id in _forest_tasks:
		join_task(id)
	_forest_tasks.clear()
	_meadow_waiting.clear()
	if _meadow_job != null:
		_meadow_job[3][0] = true
		join_task(_meadow_job[0])
		_meadow_job = null
	if _prefetch_task >= 0:
		join_task(_prefetch_task)
		_prefetch_task = -1
	if planet_data != null:
		planet_data.join_village_bed_jobs()
		planet_data.join_line_merge()
		planet_data.join_grade_jobs()


## Wait for a task that may still be running, from the main thread (PerfTasks.wait keeps the workers' read-backs
## answered meanwhile).
static func join_task(task_id: int) -> void:
	PerfTasks.wait(task_id, "planet_terrain")


# ------------------------------------------------------------------
# Frame update
# ------------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	if not _initialized:
		return
	# Wait for canonical entrance tiles before any chunk can bake an uncut surface.
	if stargrot_registry != null and not stargrot_registry.ensure_ready():
		return
	# Editor flight: drive the body under the viewport camera BEFORE anything reads a
	# transform this frame, so the LOD and the camera agree on where the body is.
	if Engine.is_editor_hint():
		_editor_flight_step()
	TerrainProfiler.maybe_report(_mesh_task_backlog.size(), _mesh_tasks.size())

	# A line profile born late changes the chunks under it, on both sides.
	# Each timed (`pre:*` on the heartbeat): an unnamed 881 ms of this script in one physics step at a village
	# arrival came from somewhere in these (2026-11-28).
	var _tp := _perf_begin()
	_poll_starved_grade_profiles()
	_perf_end("pre:grade_profiles", _tp)
	_tp = _perf_begin()
	_poll_starved_bridge_plans()
	_perf_end("pre:bridge_plans", _tp)
	# So does a pad whose elevation tiles have only just arrived.
	_tp = _perf_begin()
	_poll_starved_pads()
	_perf_end("pre:starved_pads", _tp)
	# And a village's ground, prepared on a worker.
	_tp = _perf_begin()
	_collect_village_beds()
	_perf_end("pre:village_beds", _tp)
	_tp = _perf_begin()
	_flush_pad_rebuild()
	_perf_end("pre:pad_rebuild", _tp)
	_tp = _perf_begin()
	_step_fence_sampling()
	_perf_end("pre:fence_sampling", _tp)

	# ── Server: poll async collision chunk loading ────────────────
	if is_server:
		_pump_nova_rocks()
		planet_data.poll_line_merge()
		if _dm_collision != null:
			_dm_collision.poll(_jolt_prebuild_space)
		if PropNet.prof_on:
			var _t0: int = Time.get_ticks_usec()
			_server_poll_chunk_tasks()
			PropNet.prof_terrain_usec += Time.get_ticks_usec() - _t0
			return
		_server_poll_chunk_tasks()
		return

	# ── Once per RENDERED frame, whatever the physics clock does ──────
	# This runs in the physics step, and a slow frame makes the engine run up
	# to max_physics_steps_per_frame (8) catch-up steps in a row. Everything
	# below used to run in each of them: eight assembly batches, and the LOD
	# update — 100-250 ms of traversal, balance and diff — every 8/60 s of
	# SIMULATED time, i.e. every second frame instead of every 0.25 s. A slow
	# frame made the next one slower: the 1.4-3.1 s frames of the 2026-09-14
	# heartbeat (`gap<=3062 phys<=959`). Wall clock and frame count decide now.
	var frame := Engine.get_process_frames()
	if frame == _last_poll_frame:
		return
	_last_poll_frame = frame

	# ── Poll completed async work every frame (not rate-limited) ───────
	# This minimises the latency between a task finishing and its result
	# appearing on screen.  The actual heavy work runs on worker threads;
	# these polls are cheap (flag checks + bounded assembly).
	# Timed by ClientPerf (client.ini debug_perf): the heartbeat's hitch lines
	# then say whether a long frame sat in the assembly of finished meshes
	# (main-thread node creation + cache write) or in the LOD update below.
	var _now_us := Time.get_ticks_usec()
	if _frame_start_us > 0:
		# The frame without what the scaled budgets spent in it: counted in, a slow frame raised them, they made
		# the next frame slower, and so on (40-75 ms of terrain a frame after a world entry, 2026-12-04).
		_last_frame_ms = maxf((_now_us - _frame_start_us - _budgeted_us) / 1000.0, 0.0)
	_frame_start_us = _now_us
	_budgeted_us = 0
	var _tk := _perf_begin()
	_poll_pending_recipes()
	_collect_modifier_warm_tasks()
	_pump_meadow()
	planet_data.poll_line_merge()
	var _tkc := _perf_begin()
	_poll_cache_loads()
	_perf_end("asm:cache_poll", _tkc)
	_tkc = _perf_begin()
	_poll_mesh_tasks()
	_perf_end("asm:poll", _tkc)
	var _tb := Time.get_ticks_usec()
	_process_assemble_queue()
	_budgeted_us += Time.get_ticks_usec() - _tb
	_perf_end("terrain_assemble", _tk)
	_tk = _perf_begin()
	_drain_retired()
	_advance_morphs()
	_ease_sunlight()
	_tb = Time.get_ticks_usec()
	_admit_pending()
	_budgeted_us += Time.get_ticks_usec() - _tb
	_perf_end("terrain_admit", _tk)
	_tk = _perf_begin()
	_drain_bridge_spawn_queue()
	if not is_server:
		_far_colliders.update(_last_local_cam)
	_perf_end("bridge_queue", _tk)
	_tk = _perf_begin()
	_tb = Time.get_ticks_usec()
	_pump_volcano_builds()
	_budgeted_us += Time.get_ticks_usec() - _tb
	_perf_end("vol:queue", _tk)
	# Nova's scatter, every frame: its node and relay budgets are a frame's. Called from the 4 Hz update
	# below, they made 3 to 4 nodes every 0.25 s — a chunk's few hundred took a minute, and a truck ran into
	# a boulder laid 3 m ahead and still without its node (2026-11-28).
	if not is_server and _last_local_cam != Vector3.ZERO:
		_tk = _perf_begin()
		_nova_follow_camera()
		_perf_end("nova_follow", _tk)

	# ── Emit initial_chunks_ready once the pipeline drains ───────────
	# Every wanted chunk must be on screen too: the queues run dry between two handovers, which said
	# "ready" with 181 chunks of 1550 on screen (cache_probe, 2026-11-05).
	if not _initial_ready_emitted and not _active_chunks.is_empty() \
			and _recipe_waiters.is_empty() and _mesh_tasks.is_empty() and _cache_loads.is_empty() \
			and _assemble_queue.is_empty() and _mesh_task_backlog.is_empty() \
			and _pending_recipes.is_empty() and _admit_queue.is_empty() \
			and _desired_all_active():
		_initial_ready_emitted = true
		initial_chunks_ready.emit()
		print("[PlanetTerrain] initial_chunks_ready emitted (active=%d)" % _active_chunks.size())

	_update_atmosphere_lod()

	# ── Rate-limited LOD update, on the wall clock ───────────────────
	var now_msec := Time.get_ticks_msec()
	if now_msec - _last_update_msec < int(UPDATE_INTERVAL * 1000.0):
		return
	_last_update_msec = now_msec
	_tk = _perf_begin()
	_update_terrain()
	_perf_end("terrain_update", _tk)


## Ends the pl:<[param scope_name]> scope begun at [param tok] and begins the next (initialize, debug_perf).
func _pl_mark(scope_name: String, tok: int) -> int:
	_perf_end("pl:" + scope_name, tok)
	return _perf_begin()


## ClientPerf scopes, editor-safe: the autoload is not @tool, so its members
## do not exist under the editor preview (see _compute_star_dir), and the
## terrain's physics step runs there too. 0 = no timing, like scope_begin.
func _perf_begin() -> int:
	if Engine.is_editor_hint():
		return 0
	return ClientPerf.scope_begin()


func _perf_end(scope_name: String, token: int) -> void:
	if token != 0:
		ClientPerf.scope_end(scope_name, token)


## Client: give this body's air its levels of detail, if it has air. The shell is lit with the terrain
## material's own star light, so the limb and the ground under it agree.
func _setup_atmosphere_lod() -> void:
	var profile: AtmosphereProfile = planet_data.atmosphere_profile
	if not AtmosphereLod.has_air(profile):
		return
	var light_color := Color(1.0, 0.95, 0.85)
	var light_energy := 2.0
	var material := planet_data.terrain_material as ShaderMaterial
	if material != null:
		var color: Variant = material.get_shader_parameter("star_light_color")
		var energy: Variant = material.get_shader_parameter("star_light_energy")
		if color is Color:
			light_color = color
		if energy is float:
			light_energy = energy
	_atmosphere_lod = AtmosphereLod.new(profile, self, light_color, light_energy)


## Client, every rendered frame: this body's air level for the current camera, the shell in step, and
## the chunks told when the level changes. The player's own body is the one their camera belongs to:
## its air is AtmosphereRenderer's (the sky), never drawn twice.
func _update_atmosphere_lod() -> void:
	if _atmosphere_lod == null:
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var own_body: bool = Planet.of(camera) == Planet.of(self)
	if _atmosphere_lod.update(global_position, camera, own_body, _compute_star_dir()):
		var params := AtmosphereLod.chunk_params(planet_data.atmosphere_profile, _atmosphere_lod.level)
		for key: String in _active_chunks:
			var mi: MeshInstance3D = _active_chunks[key].get("mesh_instance")
			if is_instance_valid(mi):
				_set_far_air(mi, params)


func _set_far_air(mi: MeshInstance3D, params: Dictionary) -> void:
	for param: String in params:
		_set_chunk_param(mi, param, params[param])


## World-space unit direction from this planet's centre to the system star, in DOUBLE precision (exact
## at ~3e10). Fed to the terrain shader for the celestial-layer star lighting. Falls back to the last
## value if the star node is not resolvable yet.
func _compute_star_dir() -> Vector3:
	# Les autoloads ne sont pas @tool : dans l'éditeur leur script est bien nommé mais ses
	# membres n'existent pas, et lire universe_scene y lève à chaque frame. Il n'y a de
	# toute façon pas de scène d'univers dans l'éditeur — le terrain garde la direction
	# par défaut, comme le faisait l'ancien aperçu.
	if Engine.is_editor_hint():
		return _star_dir_world
	var scene: Node = NetworkOrchestrator.universe_scene
	if scene == null:
		return _star_dir_world
	var star: Node = scene.get_node_or_null("Star")
	if not (star is Node3D):
		return _star_dir_world
	var to_star: Vector3 = (star as Node3D).global_position - global_position
	if to_star.length_squared() < 1.0:
		return _star_dir_world
	return to_star.normalized()


## Distance from the centre of the ground under the camera at [param local_cam] (the body's frame), for the LOD's
## altitude. On a client it never waits for a dune mask (PlanetData.begin_dune_lag): read four times a second, it
## held the main thread 43-138 s of a cold intro at 4 CPUs, up to 42 s at once (2026-12-16). Until that mask is
## built the last ground read whole stands, the camera still near it (so a walk into a dune tile does not lift the
## altitude by a dune's height); further away, the relief without its dunes.
func _ground_under_camera(local_cam: Vector3) -> float:
	var dir := local_cam.normalized()
	if is_server:
		return planet_data.crack_aware_surface_dist(dir)
	var lagged := planet_data.dune_lagged
	planet_data.begin_dune_lag()
	var ground: float = planet_data.crack_aware_surface_dist(dir)
	planet_data.end_dune_lag()
	if planet_data.dune_lagged == lagged:
		_cam_ground_m = ground
		_cam_ground_at = local_cam
	elif _cam_ground_at.distance_to(local_cam) < CAM_GROUND_KEPT_M:
		return _cam_ground_m
	return ground


func _update_terrain() -> void:
	var camera_pos := _get_reference_position()
	if camera_pos == Vector3.INF:
		if _active_chunks.is_empty() and not is_server:
			print("[PlanetTerrain] _update_terrain: camera not available yet")
		return

	# Camera position in planet-local space.
	# global_transform.basis holds the planet's world rotation; inverting it
	# converts the world-space offset into the planet's local coordinate frame,
	# which is the space where HEALPix directions (pix2vec_nest) live.
	# Without this, any planet rotation causes the LOD tree to compare camera
	# directions in world space against chunk centers in local space → wrong
	# chunks selected (visible as thin radial slices far from the player).
	var local_cam := global_transform.basis.inverse() * (camera_pos - global_position)
	_last_local_cam = local_cam
	_view_dir_local = _local_view_dir()
	# The tile download serves the tiles nearest this first, those in view before those behind
	# (RemoteTileSource._take_next).
	if not is_server and planet_data.remote_source != null and local_cam != Vector3.ZERO:
		planet_data.remote_source.set_focus(local_cam.normalized(), _view_dir_local)
		# ClientPerf is an autoload, not @tool: its members are out of reach in the editor, and
		# reading .enabled there raised a script error with its backtrace every physics frame.
		if not Engine.is_editor_hint() and ClientPerf.enabled:
			var q: Dictionary = planet_data.remote_source.queue_stats()
			var who: String = str(get_parent().name)
			ClientPerf.gauge("tiles_queued:" + who, q["queued"])
			ClientPerf.gauge("tiles_oldest_ms:" + who, q["oldest_ms"])
			ClientPerf.gauge("tiles_fetched:" + who, q["fetched"])
			ClientPerf.gauge("tiles_downloaded:" + who, q["downloaded"])
			ClientPerf.gauge("tiles_already_cached:" + who, q["already_cached"])
			ClientPerf.gauge("tiles_fetch_ms_avg:" + who,
				float(q["fetch_usec"]) / 1000.0 / maxf(float(q["fetched"] + q["failed"]), 1.0))
			ClientPerf.gauge("mesh_running:" + who, _mesh_tasks.size())
			ClientPerf.gauge("mesh_backlog:" + who, _mesh_task_backlog.size())
			ClientPerf.gauge("mesh_slots:" + who, _mesh_slot_count())
			ClientPerf.gauge("mesh_done:" + who, _stat_mesh_done)
			ClientPerf.gauge("mesh_ms_avg:" + who,
				_stat_mesh_usec / 1000.0 / maxf(float(_stat_mesh_done), 1.0))
			ClientPerf.gauge("mesh_tile_waits:" + who, _stat_tile_waits)
			if _chunk_cache != null:
				ClientPerf.gauge("chunk_cache_hits:" + who, _chunk_cache.cache_hits)
			ClientPerf.gauge("chunk_cache_absent:" + who, _stat_cache_absent)
			ClientPerf.gauge("chunk_cache_other_stitch:" + who, _stat_cache_other_stitch)
			ClientPerf.gauge("chunk_cache_ineligible:" + who, _stat_cache_ineligible)
			ClientPerf.gauge("chunk_cache_rejected:" + who, _stat_cache_rejected)
			ClientPerf.gauge("chunk_cache_stand_in:" + who, _stat_cache_stand_in)
			ClientPerf.gauge("chunk_cache_ground_moved:" + who, _stat_cache_ground_moved)
			ClientPerf.gauge("chunk_cache_reading:" + who, _cache_loads.size())
	var cam_dist := local_cam.length()

	# Altitude above the real terrain surface (crack-aware), NOT sea level —
	# see _cam_alt_above_surface. One heightmap sample per update (0.25 s).
	if cam_dist > 0.0 and Engine.is_editor_hint():
		_editor_measure_ground(local_cam / cam_dist)
		_cam_alt_above_surface = maxf(cam_dist - _editor_ground_r, 0.0)
	elif cam_dist > 0.0:
		_cam_alt_above_surface = maxf(cam_dist - _ground_under_camera(local_cam), 0.0)
	else:
		_cam_alt_above_surface = 0.0
	if not is_server:
		_sync_distance_options()

	# Skip terrain entirely when the camera is deep inside the planet body.
	# This avoids rendering useless LOD4 shells for a gas-giant parent while
	# the player stands on a moon far inside that giant's radius.
	if cam_dist < planet_data.radius * 0.9:
		_clear_all_chunks()
		return

	# Altitude above the actual terrain (not sea level — high plateaus would
	# otherwise inflate this by their elevation). Already clamped ≥ 0, which
	# also treats "under surface" as "on surface" to avoid degenerate
	# quadtree subdivision when the player spawns slightly below ground.
	var surface_distance := _cam_alt_above_surface
	var planet_lod := planet_data.get_lod_level(surface_distance)

	# Distant bodies (whole-planet LOD >= 3) render their coarse chunks on the CELESTIAL layer, where the
	# LOCAL per-player sun (aimed at YOU, wrong for a distant body) is masked off. They light THEMSELVES
	# in the terrain shader from _star_dir_world (the real star direction, correct per-body day/night with
	# a clean terminator via the radial normal). Near (you are on/at the planet, LOD < 3) stays local so
	# the player's sun + shadows drive the surface. A per-planet switch, so your whole planet (horizon too)
	# stays local while other planets go celestial. Re-tag existing chunks only on a transition.
	if not is_server:
		if planet_lod < 3 and not Engine.is_editor_hint():
			NOVA_MEMORY.arrived(self)
		var next_star_dir := _compute_star_dir()
		var star_dir_changed := not next_star_dir.is_equal_approx(_star_dir_world)
		_star_dir_world = next_star_dir
		var want_celestial: bool = planet_lod >= 3
		if want_celestial and not _chunks_on_celestial and _sun_taken > 0.0 and not _active_chunks.is_empty():
			_leaving_sun = true  # its ground lights itself first, then the layer changes (_ease_sunlight)
			want_celestial = false
		else:
			_leaving_sun = false
		var layer_changed := want_celestial != _chunks_on_celestial
		if layer_changed or star_dir_changed:
			if layer_changed:
				_sun_taken = 0.0
			_chunks_on_celestial = want_celestial
			var layer: int = GlobalsDefs.RENDER_MASK_CELESTIAL if want_celestial else GlobalsDefs.RENDER_MASK_LOCAL
			if level_sea != null:
				level_sea.set_star(_star_dir_world)
			for ck in _active_chunks:
				var cmi: MeshInstance3D = _active_chunks[ck].get("mesh_instance")
				if is_instance_valid(cmi):
					cmi.layers = layer
					if cmi.has_meta(&"canyon_shadow") and is_instance_valid(cmi.get_meta(&"canyon_shadow")):
						(cmi.get_meta(&"canyon_shadow") as MeshInstance3D).layers = layer
					cmi.set_instance_shader_parameter("star_dir_world", _star_dir_world)
					if layer_changed:
						if level_sea != null:
							level_sea.dress(cmi, want_celestial or bool(_active_chunks[ck].get("sea_far", false)))
						FAR_GROUND.apply(cmi, want_celestial)  # native distant materials
						cmi.set_instance_shader_parameter("chunk_sunlight", _sunlight())

	# Update camera history ring-buffer for look-ahead prefetch.
	_cam_history.append(local_cam)
	_cam_history_ms.append(Time.get_ticks_msec())
	if _cam_history.size() > CAM_HISTORY_SIZE:
		_cam_history.remove_at(0)
		_cam_history_ms.remove_at(0)
	if not is_server:
		_update_speed_lod()

	# One-shot debug on first valid update
	# if _active_chunks.is_empty():
	# 	print("[PlanetTerrain] first update: cam=%s  surface_dist=%.0f  lod=%d  chunk_count=%d" % [
	# 		camera_pos, surface_distance, planet_lod, _active_chunks.size()])

	# Build the desired set of leaf chunks across all 12 HEALPix base pixels
	# ── Horizon culling: precompute the cosine threshold ──────────
	# A chunk whose center-direction dot with the camera-direction is
	# below this value is beyond the geometric horizon and invisible.
	#   horizon_angle = acos(R / cam_dist)  (tangent line from camera to sphere)
	# We add a margin for mountains/trees and the chunk's own angular radius.
	var horizon_dot := -1.0  # default: no culling (camera inside planet or very far)
	if cam_dist > planet_data.radius:
		var horizon_angle := acos(planet_data.radius / cam_dist) + HORIZON_MARGIN_RAD
		# cos(PI - horizon_angle) = -cos(horizon_angle)
		# But we compare dot(cam_dir, chunk_dir) — both point from planet center.
		# Chunk is visible when angle between cam_dir and chunk_dir < horizon_angle.
		# dot = cos(angle), so visible when dot > cos(horizon_angle).
		horizon_dot = cos(horizon_angle)

	# The leaf set, read in place — no copy (~500 entries, 4 Hz): this pass only reads it, and a leaf-set
	# pass never writes into a set it handed over. Each builds a NEW dictionary of NEW entries; the ones
	# it carries over from the last pass (_bal_prev_out) are re-inserted, not written. What the pipeline
	# takes gets its own copy (steps 1 and 3).
	var desired: Dictionary = {}
	var _tk := _perf_begin()
	_collect_lod_task()
	_prefetch_step()
	if (_desired_cache_cam != Vector3.INF and _desired_cache_mult == _lod_mult() and _desired_cache_span == _speed_lod_span
			and local_cam.distance_to(_desired_cache_cam) < _desired_cache_slack):
		desired = _desired_cache
		_perf_end("terrain_reuse", _tk)
	elif _lod_on_worker() and _desired_cache_cam != Vector3.INF:
		# The camera has moved: the new leaf set is worked out on a worker, and this pass carries on
		# with the last one — one update (0.25 s) behind, which is what a step at 4 Hz always was.
		if _lod_task < 0:
			_start_lod_task(local_cam, horizon_dot)
		desired = _desired_cache
		_perf_end("terrain_reuse", _tk)
	else:
		_compute_desired(_new_pass(local_cam, horizon_dot, _node_geom, true))
		_adopt_lod_result()
		desired = _desired_cache
		_perf_end("terrain_traverse", _tk)
	_tk = _perf_begin()

	_desired_count = desired.size()
	if stargrot_registry != null:
		_publish_residency(desired)
	# One-shot: log chunk count breakdown by LOD
	if _active_chunks.is_empty() and not desired.is_empty():
		var lod_counts := [0, 0, 0, 0, 0]
		for key in desired:
			var l: int = desired[key].lod
			if l < lod_counts.size():
				lod_counts[l] += 1
		print("[PlanetTerrain] desired %d chunks: LOD0=%d LOD1=%d LOD2=%d LOD3=%d LOD4=%d" % [
			desired.size(), lod_counts[0], lod_counts[1], lod_counts[2], lod_counts[3], lod_counts[4]])

	# Step 1 — Queue new chunks FIRST so children/parents are in the pipeline
	# before we decide whether to remove their counterparts.
	# This ensures _has_pending_replacement / _has_pending_coarser can see them.
	# Sort by distance to camera so nearby (LOD0) chunks get pipeline priority
	# over distant (LOD2/LOD3) chunks — avoids far chunks starving the recipe
	# and mesh-task slots while the player sees no terrain underfoot.
	# One snapshot of the pipeline's keys for the whole pass: the per-key
	# query scanned the backlog, the assembly queue and the recipe waiters
	# linearly — 570 keys × a 500-entry backlog at world entry, four times
	# per second, inside the physics step. Keys this pass queues are added
	# as it goes, so the snapshot stays exact.
	_prune_backlog(desired)
	var pipeline := _pipeline_keys()
	# Handed over a little every frame (_admit_pending), new chunks and other qualities ranked together.
	_admit_queue.clear()
	# Only what is neither on screen nor in flight gets sorted: in steady
	# state that is a handful of keys, where sorting all ~480 with a distance
	# lambda cost 4 ms of every update.
	var _new_keys: Array = []
	for key in desired:
		if pipeline.has(key):
			continue
		if not _active_chunks.has(key) or _quality_differs(_active_chunks[key], desired[key]):
			_new_keys.append(key)
	if _new_keys.size() > 1:
		# Nearest first, those in view before those behind (build_priority). Worked out once per key:
		# the sort compares each many times.
		var prio := {}
		for key in _new_keys:
			prio[key] = build_priority(desired[key].center, local_cam, _view_dir_local,
					_chunk_side_m(desired[key]))
		_new_keys.sort_custom(func(a: String, b: String) -> bool:
			return prio[a] < prio[b])
	var _tks := _perf_begin()
	for i in range(_new_keys.size() - 1, -1, -1):
		_admit_queue.append(_new_keys[i])
	if _arrival != null:
		_arrival.wanted(_new_keys, desired, Time.get_ticks_msec())
		_arrival.maybe_report(Time.get_ticks_msec(), _arrival_locator())
	_perf_end("steps:new", _tks)
	_tks = _perf_begin()

	# Step 2 — Remove chunks no longer desired, but only after their
	# replacements (finer children or coarser parent) are queued above.
	# This guarantees the old chunk stays visible until the new one arrives.
	var to_remove: Array = []
	# The chunks in flight, indexed once for the whole pass: the per-key
	# _has_pending_replacement / _has_pending_coarser walked every task, the
	# backlog, the assembly queue and the recipe waiters for EACH stale chunk
	# — 200-440 ms a pass for a minute and more after a catch-up rebuild near
	# a lava flow (hundreds in flight × hundreds stale), in the physics step.
	var _flight := _pipeline_tree_index()
	var _flight_anc: Dictionary = _flight[0]
	var _flight_self: Dictionary = _flight[1]
	var stale: Array[String] = []
	for key: String in _active_chunks:
		if not desired.has(key):
			stale.append(key)
	_mark_stand_ins(stale, desired)
	# Examined under STALE_BUDGET_MS, resuming where the last update stopped so every one is reached.
	var t_stale := Time.get_ticks_usec()
	var n_stale := stale.size()
	var examined := 0
	while examined < n_stale:
		if examined > 0 and Time.get_ticks_usec() - t_stale >= STALE_BUDGET_MS * 1000.0:
			break
		var key: String = stale[(_stale_cursor + examined) % n_stale]
		examined += 1
		# A stale chunk whose area is already fully covered by ACTIVE finer
		# chunks must go NOW, regardless of pipeline state: its replacement
		# is on screen, so no hole is possible. Without this, the constant
		# pipeline churn near the player (per-chunk LOD re-queues) keeps
		# _has_pending_replacement() true forever and the coarse parent
		# lingers as a second, uncarved surface stacked over the fine one.
		var st_nside := _parse_nside_from_key(key)
		var st_ipix := _parse_ipix_from_key(key)
		if st_nside > 0 and st_ipix >= 0 \
				and _covered_by_active_descendants(st_nside, st_ipix):
			to_remove.append(key)
		elif st_nside > 0 and st_ipix >= 0:
			if not _flight_anc.has(_flight_id(st_nside, st_ipix)) \
					and not _flight_has_ancestor(_flight_self, st_nside, st_ipix):
				to_remove.append(key)
		elif not _has_pending_replacement(key) and not _has_pending_coarser(key):
			to_remove.append(key)
	_stale_cursor = (_stale_cursor + examined) % maxi(n_stale, 1)
	_perf_end("steps:scan_remove", _tks)
	_tks = _perf_begin()
	# Off screen under the same budget; one left over is found stale again next update.
	var t_remove := Time.get_ticks_usec()
	for i in to_remove.size():
		if i > 0 and Time.get_ticks_usec() - t_remove >= STALE_BUDGET_MS * 1000.0:
			break
		_remove_chunk(to_remove[i])
	_perf_end("steps:remove", _tks)
	if stargrot_registry != null and not is_server:
		_hide_stale_in_caves(desired, local_cam)
		if _debug_cave_chunks:
			_log_cave_chunks(desired, local_cam)
	_tks = _perf_begin()

	# Step 3 — a chunk at another quality (same key, other lod or stitch) is in _admit_queue with the new
	# ones, ranked with them, and swapped: the old mesh stays on screen until the new quality is assembled.

	_perf_end("terrain_steps", _tk)

	# Bridges outlive the chunks that ask for them, so they are collected here
	# rather than in _remove_chunk — after steps 1-3 have had their chance to
	# claim them back.
	_sweep_orphan_bridges()

	# Look-ahead: prefetch chunks along the predicted camera trajectory so
	# they're ready before the player reaches them.
	_tk = _perf_begin()
	_prefetch_look_ahead(local_cam, horizon_dot)
	TileResidency.prefetch(planet_data, local_cam, _cam_history)
	_perf_end("terrain_prefetch", _tk)


# ------------------------------------------------------------------
# Editor camera
# ------------------------------------------------------------------

## Get the editor 3D viewport camera position in planet-local space.
func _get_editor_camera_local() -> Vector3:
	if not Engine.is_editor_hint():
		return Vector3.INF
	var ei = Engine.get_singleton("EditorInterface")
	if ei == null:
		return Vector3.INF
	var viewport = ei.get_editor_viewport_3d(0)
	if viewport == null:
		return Vector3.INF
	var cam = viewport.get_camera_3d()
	if cam == null:
		return Vector3.INF
	return cam.global_position - global_position


## Print the 3D world positions of all biome zone centroids so you know
## where to point the editor camera.  Called once on initialize().
func _print_biome_locations() -> void:
	var all_zones := planet_data.get_all_populate_zones()
	if all_zones.is_empty():
		print("[PlanetTerrain] No populate zones loaded — cannot print biome locations.")
		return
	print("[PlanetTerrain] ── Biome locations (move editor camera here) ──")
	for zone in all_zones:
		var bt: String = zone.get("biome_type", "")
		var centroid := Vector2.ZERO
		var cov: String = zone.get("coverage", "")
		if cov == "point":
			centroid = Vector2(zone.get("lon", 0.0), zone.get("lat", 0.0))
		elif cov == "partial":
			var verts: Array = zone.get("vertices", [])
			if verts.size() > 0:
				for v in verts:
					centroid += Vector2(v[0], v[1])
				centroid /= float(verts.size())
		else:
			continue  # "full" zones have no geometry — skip
		var lon_rad := deg_to_rad(centroid.x)
		var lat_rad := deg_to_rad(centroid.y)
		var dir := Vector3(
			cos(lat_rad) * cos(lon_rad),
			sin(lat_rad),
			-cos(lat_rad) * sin(lon_rad)).normalized()
		var world_pos := dir * (planet_data.radius + 50.0)
		var lonlat := HEALPix.vec2lonlat(dir)
		print("  %-25s  lon=%.4f  lat=%.4f  world_pos=(%d, %d, %d)" % [
			bt, lonlat.x, lonlat.y,
			int(world_pos.x), int(world_pos.y), int(world_pos.z)])
	print("[PlanetTerrain] ── Tip: select a biome from the dropdown in the Inspector ──")


# ------------------------------------------------------------------
# Editor biome navigator (dynamic dropdown + goto)
# ------------------------------------------------------------------

## Build the list of biome entries from populate zones for the dropdown.
func _populate_biome_entries() -> void:
	_editor_biome_entries.clear()
	var all_zones := planet_data.get_all_populate_zones()
	if all_zones.is_empty():
		return
	var counts: Dictionary = {}
	for zone in all_zones:
		var bt: String = zone.get("biome_type", "")
		var cov: String = zone.get("coverage", "")
		var centroid := Vector2.ZERO
		if cov == "point":
			centroid = Vector2(zone.get("lon", 0.0), zone.get("lat", 0.0))
		elif cov == "partial":
			var verts: Array = zone.get("vertices", [])
			if verts.size() > 0:
				for v in verts:
					centroid += Vector2(v[0], v[1])
				centroid /= float(verts.size())
		else:
			continue  # "full" zones have no geometry — skip
		counts[bt] = counts.get(bt, 0) + 1
		var label := "%s #%d" % [bt, counts[bt]]
		var lon_rad := deg_to_rad(centroid.x)
		var lat_rad := deg_to_rad(centroid.y)
		var dir := Vector3(
			cos(lat_rad) * cos(lon_rad),
			sin(lat_rad),
			-cos(lat_rad) * sin(lon_rad)).normalized()
		_editor_biome_entries.append({
			"label": label,
			"dir": dir,
			"world_pos": dir * (planet_data.radius + 200.0),
		})
	notify_property_list_changed()


## Expose a dynamic dropdown in the Inspector listing all loaded biomes.
func _get_property_list() -> Array[Dictionary]:
	var props: Array[Dictionary] = []
	if Engine.is_editor_hint() and not _editor_biome_entries.is_empty():
		var names := ""
		for i in _editor_biome_entries.size():
			if i > 0:
				names += ","
			names += _editor_biome_entries[i].label
		props.append({
			"name": "editor_goto_biome",
			"type": TYPE_INT,
			"hint": PROPERTY_HINT_ENUM,
			"hint_string": names,
			"usage": PROPERTY_USAGE_EDITOR,
		})
	return props


func _set(property: StringName, value: Variant) -> bool:
	if property == &"editor_goto_biome":
		_editor_selected_biome_idx = int(value)
		if _initialized:
			_goto_selected_biome()
		return true
	return false


func _get(property: StringName) -> Variant:
	if property == &"editor_goto_biome":
		return _editor_selected_biome_idx
	return null


## Teleport the editor preview to the selected biome and place a focus marker.
func _goto_selected_biome() -> void:
	if _editor_selected_biome_idx < 0 \
			or _editor_selected_biome_idx >= _editor_biome_entries.size():
		return
	var entry: Dictionary = _editor_biome_entries[_editor_selected_biome_idx]
	_editor_goto_surface_point(entry.dir, "biome: %s" % entry.label)


## Teleport the editor preview to the [member editor_goto_lon] /
## [member editor_goto_lat] surface point, and update the x/y/z fields to the
## matching surface coordinates. Bound to the "Go to lon/lat" inspector button.
func _goto_lonlat() -> void:
	if not _initialized:
		return
	var dir := HEALPix.lonlat2vec(editor_goto_lon, editor_goto_lat)
	# Sync x/y/z to the surface point in that direction.
	var surface: Vector3 = surface_point_for_direction(dir)
	editor_goto_x = surface.x
	editor_goto_y = surface.y
	editor_goto_z = surface.z
	notify_property_list_changed()
	_editor_goto_surface_point(
		dir, "lon=%.4f lat=%.4f" % [editor_goto_lon, editor_goto_lat])


## Teleport the editor preview to the [member editor_goto_x] /
## [member editor_goto_y] / [member editor_goto_z] point (projected onto the
## surface along its direction from the planet centre), and update the lon/lat
## fields to match. Bound to the "Go to coordinates" inspector button.
func _goto_coordinates() -> void:
	if not _initialized:
		return
	var pos := Vector3(editor_goto_x, editor_goto_y, editor_goto_z)
	if pos.length_squared() < 1.0:
		push_warning("[PlanetTerrain] Go to coordinates: x/y/z is at the "
			+ "planet centre — cannot derive a direction.")
		return
	var dir := pos.normalized()
	# Sync lon/lat to this direction.
	var lonlat := HEALPix.vec2lonlat(dir)
	editor_goto_lon = lonlat.x
	editor_goto_lat = lonlat.y
	notify_property_list_changed()
	_editor_goto_surface_point(
		dir, "x=%.0f y=%.0f z=%.0f (lon=%.4f lat=%.4f)" % [
			editor_goto_x, editor_goto_y, editor_goto_z, lonlat.x, lonlat.y])


## Put the editor viewport 200 m above the ground at unit [param dir], upright.
## Shared by the biome dropdown and the two "Go to" buttons.
##
## The camera cannot be driven (see the editor-flight section), so the BODY is
## brought under it — the same trick as flight, applied once: the camera keeps
## its world position and the body is placed so that this ground point sits
## straight below it, at GOTO_ALTITUDE. That replaces the old "select a marker,
## then press F" dance, which also placed the camera wrongly: F only moves the
## orbit target and keeps the current orbit DISTANCE, so after zooming out over
## a planet the camera landed tens of kilometres behind the marker along the
## view direction — underground unless you happened to be looking down.
##
## With flight on, the flight state is re-seeded so the next step carries on
## from here instead of dragging the body back. With flight off the body is
## left where it was put (never saved: see Planet.editor_set_flight_transform),
## and switching flight on later seeds from it.
##
## A focus marker is still dropped as a child, for whoever wants to find the
## point again in the scene tree — it is NOT selected, so the inspector stays
## on this node.
func _editor_goto_surface_point(dir: Vector3, label: String, above_ground: float = GOTO_ALTITUDE) -> void:
	if planet_data == null:
		return
	var altitude: float = planet_data.sample_height_for_direction(dir) + above_ground
	# Above the GROUND, not above sea level — planet-local.
	var local_pos: Vector3 = dir * (planet_data.radius + altitude)

	if not _editor_biome_focus or not is_instance_valid(_editor_biome_focus):
		_editor_biome_focus = Node3D.new()
		_editor_biome_focus.name = "BiomeFocus"
		add_child(_editor_biome_focus)
		# Ensure the marker is not saved with the scene.
		_editor_biome_focus.owner = null
	_editor_biome_focus.position = local_pos

	var placed := _editor_bring_under_camera(dir, altitude)
	print("[PlanetTerrain] Go to %s — local=(%d, %d, %d)%s" % [
		label, int(local_pos.x), int(local_pos.y), int(local_pos.z),
		"" if placed else " — no editor camera: select BiomeFocus and press F"])


## Editor: put the viewport [param above_ground] metres above the ground at unit [param dir] (this body's
## frame), upright — the "Go to" buttons' move, for tools (the Nova dock's map and its "Voir" buttons).
func editor_goto_direction(dir: Vector3, above_ground: float, label: String) -> void:
	if Engine.is_editor_hint() and _initialized:
		_editor_goto_surface_point(dir.normalized(), label, above_ground)


## Editor: the ground point under the viewport camera, as a unit direction in this body's frame;
## Vector3.ZERO without an editor camera.
func editor_camera_direction() -> Vector3:
	var cam := _editor_camera_world()
	if cam == Vector3.INF:
		return Vector3.ZERO
	var local := global_transform.basis.inverse() * (cam - global_position)
	return local.normalized() if local.length_squared() > 1.0 else Vector3.ZERO


## Editor: move the viewport over the body like a game camera (Nova's flight mode). [param move] is a
## displacement in world space, of which only the part level with the ground counts; [param climb] is
## metres upwards. The view stays upright and never comes closer than [param clearance] metres to the
## ground, nor further than FLY_MAX_RADII radii from the centre. Like the "go to" moves, the body is
## rolled under the camera and nothing reaches the scene file (Planet.editor_set_flight_transform).
## With [param stick] the view stands exactly [param clearance] above the ground and follows the relief (on
## foot): the ground is then measured again at every call instead of four times a second.
func editor_fly(move: Vector3, climb: float, clearance: float, stick: bool = false) -> void:
	var planet := get_parent() as Planet
	var cam := _editor_camera_world()
	if not Engine.is_editor_hint() or not _initialized or planet == null or cam == Vector3.INF:
		return
	var to_cam := cam - planet.global_position
	var dist := to_cam.length()
	if dist < 1.0:
		return
	var up := to_cam / dist
	var flat := move - up * move.dot(up)
	var span := flat.length()
	var over := up  # the ground point to stand over, world space
	if span > 0.0:
		over = Basis(up.cross(flat / span).normalized(), span / dist) * up
	# The ground as last measured under the camera (_editor_measure_ground, on a worker): a moment late
	# while travelling, exact once the view rests.
	var ground := (_editor_ground_r if _editor_ground_r > 0.0 else planet_data.radius) - planet_data.radius
	var altitude := clampf(dist - planet_data.radius + climb, ground + clearance,
			planet_data.radius * (FLY_MAX_RADII - 1.0))
	var dir := (planet.global_transform.basis.inverse() * over).normalized()
	if stick:
		# Eased, so a step in the measured ground is a short ramp and not a jolt.
		altitude = lerpf(dist - planet_data.radius, ground + clearance, 0.3)
		_editor_measure_ground(dir)
	_editor_bring_under_camera(dir, altitude)


## Editor: height of the viewport above the ground, metres (as the LOD reads it).
func editor_camera_height() -> float:
	return _cam_alt_above_surface


## Editor: the upward direction where the viewport stands, world space; UP without a camera.
func editor_camera_up() -> Vector3:
	var cam := _editor_camera_world()
	var planet := get_parent() as Node3D
	if cam == Vector3.INF or planet == null:
		return Vector3.UP
	return (cam - planet.global_position).normalized()


## Place the body so that ground point [param dir] (unit, body frame) sits
## straight below the editor camera, [param altitude] metres above the
## reference sphere. Returns false when there is no editor camera to read.
func _editor_bring_under_camera(dir: Vector3, altitude: float) -> bool:
	var planet := get_parent() as Planet
	if planet == null or planet_data == null:
		return false
	var cam := _editor_camera_world()
	if cam == Vector3.INF:
		return false
	_flight_dir = dir
	_flight_alt = altitude
	# The camera has not moved: the next flight step must see no delta and no jump.
	_flight_last_cam = cam
	if editor_planet_flight:
		_flight_was_on = true
	_editor_flight_place(planet, cam, planet_data.radius)
	return true


## Auto-tune the editor 3D viewport camera to the planet's scale: a far clip
## plane that clears the whole planet, a small near plane for surface detail,
## and a freelook fly speed proportional to the radius. Applied on load (when
## [member editor_auto_tune_camera] is set) and via the inspector button.
func _auto_tune_editor_camera() -> void:
	if not Engine.is_editor_hint():
		return
	var ei = Engine.get_singleton("EditorInterface")
	if ei == null:
		return
	var es = ei.get_editor_settings()
	if es == null:
		return
	var r: float = planet_data.radius if planet_data else 1000.0
	# Far plane must clear the far side of the planet plus atmosphere; near
	# plane stays small so surface geometry doesn't clip when flying low.
	var z_far: float = maxf(r * 4.0, 100000.0)
	var fly_speed: float = maxf(r * 0.02, 100.0)
	es.set_setting("editors/3d/default_z_near", 0.5)
	es.set_setting("editors/3d/default_z_far", z_far)
	es.set_setting("editors/3d/freelook/freelook_base_speed", fly_speed)
	print("[PlanetTerrain] Camera tuned to radius=%.0f — z_far=%.0f, fly_speed=%.0f" % [
		r, z_far, fly_speed])


## Planet-local position of the terrain surface along unit [param dir]: sea
## level plus the elevation sampled from the heightmap pyramid.
##
## Sea level alone ([code]dir * radius[/code]) is NOT the surface — tarsis_3
## spans −1700 m to +9000 m, so a point built that way sits kilometres below
## the ground on any highland. Every lon/lat → position conversion in the
## editor goes through here for that reason.
##
## Samples at the finest pyramid level, which is the surface the runtime
## collision mesh is built from; a coarse editor preview may render a slightly
## smoother shape, but the finest level is the authoritative ground.
func surface_point_for_direction(dir: Vector3) -> Vector3:
	if planet_data == null:
		return dir
	# No crack: pad_sampler reads this very function, and a pad levels the ground whole.
	return dir * (planet_data.radius
		+ planet_data.sample_height_for_direction(dir, -1, -1, Vector2i(-1, -1), null, -1, null, 0.0,
				CrackCarve.NONE))


## Compute the global transform that places [param n3] on the planet surface
## directly below it (radially, toward the planet centre). Samples the terrain
## heightmap along the object's own direction from the centre — no physics
## raycast needed, so it works even though the editor preview chunks have no
## collision, and it follows the sphere's true "down" instead of global −Y.
## When [member editor_snap_align_to_normal] is set, the object is also
## rotated so its +Y points along the surface normal (heading preserved).
## Returns the object's current transform unchanged if it sits at the planet
## centre (no direction to snap along). Pure — does not mutate [param n3];
## the "Planet Tools" editor plugin applies the result through UndoRedo.
func compute_surface_transform(n3: Node3D) -> Transform3D:
	var xform := n3.global_transform
	if planet_data == null:
		return xform
	# Sample in the PLANET frame, not the world frame. The heightmap is
	# indexed by body-local direction (HEALPix lon/lat), and the body is
	# rotated whenever "Fly in planet frame" is on (Planet.editor_set_flight_
	# transform), when the system scene places it with a tilt, or by the spin
	# at runtime. Feeding the world-space direction to the sampler then reads
	# the altitude of some OTHER point of the planet — on a mountain that put
	# the snapped object hundreds of metres under the ground.
	var planet_xform := global_transform
	var local_pos := planet_xform.affine_inverse() * n3.global_position
	if local_pos.length_squared() < 1.0:
		return xform  # at the planet centre — no radial direction
	var local_dir := local_pos.normalized()
	var h := planet_data.sample_height_for_direction(local_dir, -1, -1, Vector2i(-1, -1), null, -1,
			null, 0.0, CrackCarve.NONE)
	# A building that levels the ground under it must be snapped to the LEVELLED
	# altitude, not to the raw relief it replaces — otherwise the snap puts it
	# on the slope and the terrain then flattens out from under it. The pad node
	# can sit anywhere in the building, so its radial offset from the object's
	# own origin is preserved.
	var pad := _terrain_pad_of(n3)
	if pad != null:
		var z := pad.pad_altitude()
		if not is_nan(z):
			# Measured at the pad's ground reference (the box's underside), the
			# same point the server re-seats a networked building on.
			var pad_local := planet_xform.affine_inverse() * pad.ground_reference_global()
			h = z + (local_pos.length() - pad_local.length())
	var surface_pos: Vector3 = planet_xform \
		* (local_dir * (planet_data.radius + h + editor_snap_height_offset))
	# Radial "up" in world space, for the alignment below.
	var dir := (planet_xform.basis * local_dir).normalized()

	if not editor_snap_align_to_normal:
		# Position only — preserve the current rotation and scale.
		xform.origin = surface_pos
		return xform

	# Rotate so +Y points along the surface normal, keeping the object's
	# current heading (its −Z) projected onto the tangent plane so it doesn't
	# spin unpredictably. Preserve the object's global scale.
	var gscale := n3.global_transform.basis.get_scale()
	var y_axis := dir
	var z_axis := n3.global_transform.basis.z
	z_axis = z_axis - y_axis * z_axis.dot(y_axis)
	if z_axis.length_squared() < 1e-6:
		z_axis = y_axis.cross(Vector3.RIGHT)
		if z_axis.length_squared() < 1e-6:
			z_axis = y_axis.cross(Vector3.BACK)
	z_axis = z_axis.normalized()
	var x_axis := y_axis.cross(z_axis).normalized()
	z_axis = x_axis.cross(y_axis).normalized()
	var basis := Basis(x_axis, y_axis, z_axis).scaled(gscale)
	return Transform3D(basis, surface_pos)


## The TerrainPad [param n3] carries, if any: itself, or the first one below
## it. A building declares exactly one; the first found is that one.
func _terrain_pad_of(n3: Node) -> TerrainPad:
	if n3 is TerrainPad:
		return n3 as TerrainPad
	for child: Node in n3.get_children():
		var found := _terrain_pad_of(child)
		if found != null:
			return found
	return null


# ------------------------------------------------------------------
# POI zones (the networked POI villages)
# ------------------------------------------------------------------

## The crack exclusions of the POIs listed in [param body_key]'s <body>_poi.json, as
## PlanetData.set_crack_exclusions takes them — for the planet at initialize and for whoever samples
## a planet that is not loaded (the grade bake, the star chart). Static: the file is all it reads.
static func poi_crack_exclusions(body_key: String) -> Array:
	var out: Array = []
	for p: Dictionary in StarMapPoi.load_for(body_key):
		if float(p.get("radius_m", 0.0)) > 0.0:
			out.append({"dir": p["dir"], "radius": float(p["radius_m"])})
	return out


## Register or update the POI zone [param uuid]: a sphere of [param radius_m] around
## [param local_pos] (planet frame) that the crack network leaves whole and the mining zones keep
## away from. A real change re-carves the chunks it reaches — on the server an unload and reload, on
## a client a swap — and keeps them out of the disk cache from now on.
##
## With its [param layout] (the village's spawn_scene) and its heading [param basis] (planet frame),
## the village also gets its common ground (VillageBed) over the layout's footprint.
func set_poi_zone(uuid: String, poi_name: String, local_pos: Vector3, radius_m: float,
		basis: Basis = Basis.IDENTITY, layout: String = "") -> void:
	if uuid.is_empty() or radius_m <= 0.0 or local_pos.length_squared() < 1.0:
		return
	if layout != "":
		_register_village_bed(uuid, local_pos, basis, layout)
	var old: Dictionary = _poi_zones.get(uuid, {})
	var dir := local_pos.normalized()
	if not old.is_empty() and float(old["radius"]) == radius_m \
			and (old["local_pos"] as Vector3).normalized().distance_to(dir) * _poi_radius_m() < 0.5:
		old["name"] = poi_name
		old["basis"] = basis
		old["layout"] = layout
		return  # the same ground: a village re-seated radially, or a mere update
	_poi_zones[uuid] = {"name": poi_name, "local_pos": local_pos, "radius": radius_m, "ground": null,
			"basis": basis, "layout": layout}
	_poi_zones_changed([old, _poi_zones[uuid]])


## The villages among the POI zones, those registered with a layout: {local_pos, basis, layout} each,
## in the planet's frame -- where a village stands, how it is turned and what it is made of, for what
## must reach a place INSIDE one rather than its centre (VillageArrival).
func village_zones() -> Array:
	var out: Array = []
	for zone: Dictionary in _poi_zones.values():
		if str(zone.get("layout", "")) != "":
			out.append({"local_pos": zone["local_pos"], "basis": zone["basis"], "layout": zone["layout"]})
	return out


## The common ground of the village [param uuid] (VillageBed): its [param layout]'s footprint
## (LayoutFootprint), laid at [param local_pos] with the heading of [param basis] (planet frame), then
## what the layout draws on it — its roads, its levelled areas, its fences. Orchestration only: the
## layout is read once (LayoutData), the ground is PlanetData's, the fences LayoutFences'.
## Registering the same ground again changes nothing.
func _register_village_bed(uuid: String, local_pos: Vector3, basis: Basis, layout: String) -> void:
	if planet_data == null:
		# The first villages (the start villages, prespawned) can come before this terrain has its
		# data: dropped here, their ground and fences were never laid, and on the server the player
		# walked through fences only the client drew. Kept until initialize() replays them.
		_pending_village_beds[uuid] = [local_pos, basis, layout]
		print("[VillageBed] village:%s: ground on hold (the terrain has no data yet)" % uuid)
		return
	var parts := LayoutData.of(layout)
	var fp: Dictionary = parts["footprint"]
	if fp.is_empty():
		return
	var bed := _village_bed_record(uuid, local_pos, basis, fp)
	if bed.is_empty():
		return
	var bed_uuid := str(bed["uuid"])
	# What stands on the ground waits for it: the bed is fitted, and its pads measured, on a worker
	# (PlanetData.submit_village_bed), and _collect_village_beds lays the rest once it is published.
	_village_bed_after[bed_uuid] = [parts, bed, fp["centre"]]
	if not planet_data.submit_village_bed(bed) and not planet_data.village_bed_in_flight(bed_uuid):
		_village_bed_laid(bed_uuid)  # the same ground as published: nothing to wait for


## bed uuid -> [layout parts, bed record, layout centre] of a village whose ground is being prepared:
## what _village_bed_laid lays on it once it is published.
var _village_bed_after: Dictionary = {}


## Publish the village beds whose worker is done (PlanetData.collect_village_beds), rebuild their
## chunks, and lay on them what their village draws.
func _collect_village_beds() -> void:
	if planet_data == null:
		return
	var _tk := _perf_begin()
	var beds := planet_data.collect_village_beds()
	_perf_end("bed:collect", _tk)
	for done: Array in beds:
		_tk = _perf_begin()
		_pads_changed(done[1], {}, "a village's ground")
		_perf_end("bed:pads_changed", _tk)
		_tk = _perf_begin()
		_announce_caught_up_pads()
		_perf_end("bed:caught_up", _tk)
		_tk = _perf_begin()
		_village_bed_laid(str(done[0]))
		_perf_end("bed:laid", _tk)


## The half of _register_village_bed that stands on the village's ground: its report, the roads, the
## levelled areas and the fences of its layout — laid when the ground is, as they always were.
func _village_bed_laid(bed_uuid: String) -> void:
	if not _village_bed_after.has(bed_uuid):
		return
	var after: Array = _village_bed_after[bed_uuid]
	_village_bed_after.erase(bed_uuid)
	var parts: Dictionary = after[0]
	var bed: Dictionary = after[1]
	var centre: Vector2 = after[2]
	var mpd := planet_data.radius * PI / 180.0
	_schedule_village_bed_report(bed_uuid)
	# The roads drawn inside the layout (VillageRoad), laid on the same bed: painted on its plane.
	var roads := LayoutRoads.to_zones(parts["roads"], bed, centre, mpd)
	_pads_changed(planet_data.register_village_roads(bed_uuid, roads), {}, "a village's roads")
	# The areas the layout levels on their own (a TerrainPad under its root: the mine's yard).
	for pad_rec: Dictionary in LayoutPads.to_records(parts["pads"], bed, centre, mpd):
		register_terrain_pad(pad_rec)
	# The fences drawn in the layout (VillageFence), built on the ground just laid.
	_lay_village_fences(bed, centre, parts["fences"])


## The village bed record (VillageBed.record) of the village [param uuid] whose layout footprint is
## [param fp] (LayoutFootprint), laid at [param local_pos] with the heading of [param basis] (planet
## frame); {} when TerrainPad refuses the box.
func _village_bed_record(uuid: String, local_pos: Vector3, basis: Basis, fp: Dictionary) -> Dictionary:
	var centre: Vector2 = fp["centre"]
	var half: Vector2 = fp["half"]
	var planet := get_parent() as Node3D
	var to_terrain := global_transform.affine_inverse() * planet.global_transform \
			if planet != null else Transform3D.IDENTITY
	var rel := to_terrain * Transform3D(basis.orthonormalized(), local_pos)
	var rec := TerrainPad.record_from(planet_data, rel, Vector3(half.x * 2.0, 1.0, half.y * 2.0),
			Transform3D(Basis.IDENTITY, Vector3(centre.x, 0.0, centre.y)), 0.0, 0.0, "village:" + uuid)
	if rec.has("_refusal"):
		return {}
	return VillageBed.record(str(rec["uuid"]), float(rec["lon"]), float(rec["lat"]),
			float(rec["yaw"]), float(rec["hx"]), float(rec["hy"]))


## Build the [param fences] (LayoutFences.of) of the village bed [param bed], whose centre is the
## layout point [param centre], unless they already stand on that same bed.
func _lay_village_fences(bed: Dictionary, centre: Vector2, fences: Array) -> void:
	if fences.is_empty():
		return
	var bed_uuid := str(bed["uuid"])
	var old: Dictionary = _village_fences.get(bed_uuid, {})
	if PadBed.same_geometry(old.get("bed", {}), bed) \
			and (is_instance_valid(old.get("node", null)) or _fences_sampling.has(bed_uuid)):
		return  # the same village registered again: its fences stand already, or are being laid
	if is_instance_valid(old.get("node", null)):
		(old["node"] as Node).queue_free()
	_village_fences[bed_uuid] = {"bed": bed, "centre": centre, "fences": fences, "pixels": {}}
	_build_village_fences(bed_uuid)


## uuid → [local_pos, basis, layout] of the village beds that came before this terrain's data.
var _pending_village_beds: Dictionary = {}


## Lay the village beds that came before this terrain's data (initialize).
func _replay_pending_village_beds() -> void:
	var pending := _pending_village_beds
	_pending_village_beds = {}
	for uuid: String in pending:
		var p: Array = pending[uuid]
		print("[VillageBed] village:%s: ground replayed now the terrain has its data" % uuid)
		_register_village_bed(uuid, p[0], p[1], p[2])


## Seconds of quiet ground before the fences standing on it are built again.
const FENCE_REBUILD_DELAY_S := 3.0
## How long a frame may spend sampling the ground under fences (us). Raising it lays them faster and
## costs every frame that much more until they are done; a city's 1 029 posts take ~0.5 s of it.
const FENCE_SAMPLE_BUDGET_US := 3000
## SERVER: how often (ms) the villages waiting for their fences are checked against the pinned chunks.
const FENCE_PIN_SCAN_MS := 250
## SERVER: how often (ms) the state of the fences near the bodies is logged ([VillageFence] state).
const FENCE_REPORT_MS := 15000
## bed uuid -> the fences being sampled (_new_fence_sampling), oldest first.
var _fences_sampling: Dictionary = {}
## The rendered frame the sampling last had its share in.
var _fence_sample_frame: int = -1
## The village whose fences are being sampled (_fence_village_to_sample), and the next look for another.
var _fence_wanted: String = ""
var _fence_next_scan_ms: int = 0
var _fence_next_report_ms: int = 0
## SERVER: the villages awake (want_village_fences), by bed uuid: their fences go before any other.
var _fences_awake: Dictionary = {}
## bed uuid → {bed, centre, fences (LayoutFences.of), pixels: the finest pixels its posts stand on, node}.
var _village_fences: Dictionary = {}
## bed uuid → {full: all its posts are to sample again, pads: else the records of the pads that moved
## near them} for the villages whose fences wait for the next rebuild (_fences_ground_moved).
var _fences_stale: Dictionary = {}
## The pending rebuild of the stale fences, pushed back while the ground keeps moving.
var _fence_timer: SceneTreeTimer


## Build (again) the fences of the village bed [param bed_uuid] on the ground as it stands: posts on
## carved_surface_dist (relief, village bed, pads, roads), panels left open where a village road
## crosses (VillageRoadBed.distance_out_m). The terrain samples the ground, a share each frame
## (_step_fence_sampling); LayoutFences.build_node then builds the node (meshes and collision), added
## under this terrain, in its frame. The old node stands until then.
func _build_village_fences(bed_uuid: String) -> void:
	var job: Dictionary = _village_fences.get(bed_uuid, {})
	_fences_sampling.erase(bed_uuid)
	if job.is_empty() or planet_data == null:
		return
	var mpd := planet_data.radius * PI / 180.0
	var bed: Dictionary = job["bed"]
	var centre: Vector2 = job["centre"]
	var finest: int = 1 << maxi(planet_data.max_quadtree_depth, 0)
	# The pixels first: a fence that waits for its ground is found again when that ground comes.
	var pixels := {}
	var pin_pixels := {}
	var pin_nside: int = planet_data.collision_detail_nside()
	for f: Dictionary in job["fences"]:
		for p_layout: Vector2 in (f["points"] as PackedVector2Array):
			var p0 := p_layout - centre
			var post_dir := PadBed.dir_at(bed, p0.x, -p0.y, mpd)
			pixels[HEALPix.vec2pix_nest(finest, post_dir)] = true
			pin_pixels[HEALPix.vec2pix_nest(pin_nside, post_dir)] = true
	job["pixels"] = pixels
	var pins := {}
	for ip: int in pin_pixels:
		pins["hp_n%d_p%d" % [pin_nside, ip]] = true
	job["pins"] = pins
	if not planet_data.has_village_bed(bed_uuid):
		return  # its plane waits for a tile: built again on the next change of ground (_fences_ground_moved)
	var laid: Array = []
	var sampling := _new_fence_sampling(laid, true)
	sampling["roads"] = planet_data.village_roads_of(bed_uuid)
	for f: Dictionary in job["fences"]:
		var feet := PackedVector3Array()
		var ups := PackedVector3Array()
		var lonlats := PackedVector2Array()
		for p_layout: Vector2 in (f["points"] as PackedVector2Array):
			var p := p_layout - centre
			var d := PadBed.dir_at(bed, p.x, -p.y, mpd)
			_queue_fence_post(sampling, laid.size(), feet.size())
			feet.append(d)
			ups.append(d)
			lonlats.append(HEALPix.vec2lonlat(d))
		var open: Array = []
		open.resize(maxi(lonlats.size() - 1, 0))  # told post by post, as they are sampled (_sample_fence_post)
		open.fill(false)
		laid.append({"fence": f, "feet": feet, "ups": ups, "lonlats": lonlats, "open": open})
	if not (sampling["todo"] as Array).is_empty():
		_fences_sampling[bed_uuid] = sampling


## What _step_fence_sampling works on for one village: the pads still to look at and the posts still to
## sample (Vector2i(entry, post), queued once) in the fences [param laid]. [param full]: they are all new.
func _new_fence_sampling(laid: Array, full: bool) -> Dictionary:
	return {"laid": laid, "full": full, "pads": [], "pad_at": 0, "todo": [], "at": 0, "queued": {}, "sampled": 0,
			"memo": {}}


func _queue_fence_post(sampling: Dictionary, entry: int, post: int) -> void:
	var key := Vector2i(entry, post)
	if not (sampling["queued"] as Dictionary).has(key):
		sampling["queued"][key] = true
		(sampling["todo"] as Array).append(key)


## A share of the fences' sampling: FENCE_SAMPLE_BUDGET_US at most, once a rendered frame, of the village
## _fence_village_to_sample gives, or all of it with [param whole]. All of it in one frame froze the server
## and the client up to 3 s for a city.
func _step_fence_sampling(whole: bool = false) -> void:
	_report_fences()
	if _fences_sampling.is_empty():
		return
	if not whole and _fence_sample_frame == Engine.get_process_frames():
		return
	_fence_sample_frame = Engine.get_process_frames()
	var villages: Array = _fences_sampling.keys() if whole else [_fence_village_to_sample()]
	if villages[0] == "":
		return
	var end := Time.get_ticks_usec() + FENCE_SAMPLE_BUDGET_US
	var mpd := planet_data.radius * PI / 180.0
	for uuid: String in villages:
		var s: Dictionary = _fences_sampling[uuid]
		var pads: Array = s["pads"]
		var laid: Array = s["laid"]
		var todo: Array = s["todo"]
		while int(s["pad_at"]) < pads.size():
			for entry in laid.size():
				for k: int in PadBed.points_reached(pads[s["pad_at"]], laid[entry]["lonlats"], mpd):
					_queue_fence_post(s, entry, k)
			s["pad_at"] = int(s["pad_at"]) + 1
			if not whole and Time.get_ticks_usec() >= end:
				return
		while int(s["at"]) < todo.size():
			var key: Vector2i = todo[s["at"]]
			s["at"] = int(s["at"]) + 1
			(s["queued"] as Dictionary).erase(key)
			_sample_fence_post(s, laid[key.x], key.y, mpd)
			s["sampled"] = int(s["sampled"]) + 1
			if not whole and Time.get_ticks_usec() >= end:
				return
		_fences_sampling.erase(uuid)
		_fence_sampling_done(uuid, s)
		if not whole:
			return  # a node was built: enough for this frame


## Post [param k] of [param entry] on the ground, and, the first time, whether a village road crosses its
## panel. Told here rather than all at once: a city's 1 000 panels over its roads were 200 ms in one frame.
func _sample_fence_post(s: Dictionary, entry: Dictionary, k: int, mpd: float) -> void:
	var up: Vector3 = (entry["ups"] as PackedVector3Array)[k]
	var feet: PackedVector3Array = entry["feet"]
	feet[k] = up * planet_data.carved_surface_dist(up, s["memo"])
	var roads: Array = s.get("roads", [])
	var lonlats: PackedVector2Array = entry["lonlats"]
	if not roads.is_empty() and k < lonlats.size() - 1:
		var mid := (lonlats[k] + lonlats[k + 1]) * 0.5
		entry["open"][k] = VillageRoadBed.distance_out_m(mid, roads, mpd) <= 0.0


## SERVER: the village [param uuid] is awake, so a body is around: its fences go first.
func want_village_fences(uuid: String) -> void:
	_fences_awake["village:" + uuid] = true


## SERVER: where the fences near the bodies stand, in the log. They are only seen by walking into them, so
## this line is what tells a fence not laid from a fence that does not stop anything.
func _report_fences() -> void:
	if not is_server or _village_fences.is_empty() or _pinned_chunks.is_empty():
		return
	var now := Time.get_ticks_msec()
	if now < _fence_next_report_ms:
		return
	_fence_next_report_ms = now + FENCE_REPORT_MS
	print("[VillageFence] state: %s" % fence_state_report())


## One line: all the villages, then those with a post on a pinned chunk.
func fence_state_report() -> String:
	var laid := 0
	var near: PackedStringArray = []
	for uuid: String in _village_fences:
		var job: Dictionary = _village_fences[uuid]
		laid += 1 if is_instance_valid(job.get("node", null)) else 0
		for key: String in (job.get("pins", {}) as Dictionary):
			if _pinned_chunks.has(key):
				near.append(_fence_state_of(uuid))
				break
	var awake: PackedStringArray = []
	for uuid: String in _fences_awake:
		awake.append(_fence_state_of(uuid))
	return "%d village(s), %d laid, %d sampling, %d stale (timer %.1f s), wanted '%s', %d pinned chunk(s), near: %s, awake: %s" % [
			_village_fences.size(), laid, _fences_sampling.size(), _fences_stale.size(),
			_fence_timer.time_left if _fence_timer != null else -1.0, _fence_wanted.trim_prefix("village:").left(8),
			_pinned_chunks.size(), ", ".join(near) if not near.is_empty() else "none",
			", ".join(awake) if not awake.is_empty() else "none"]


func _fence_state_of(uuid: String) -> String:
	var job: Dictionary = _village_fences.get(uuid, {})
	var s: Dictionary = _fences_sampling.get(uuid, {})
	return "%s(job=%s bed=%s node=%s post %s/%s)" % [uuid.trim_prefix("village:").left(8), not job.is_empty(),
			planet_data.has_village_bed(uuid), is_instance_valid(job.get("node", null)), s.get("at", "-"),
			(s.get("todo", []) as Array).size()]


## The village whose fences get this frame's share, "" for none. The one already started; else on a client
## the oldest, a client knowing only the villages around it. A server knows the planet's: all its fences
## are 50 000 posts, 15 minutes of shares in which a city waited behind villages nobody visits and the
## player drove through its fences (2026-11-06). So only those of a village awake, then where a body has
## its ground pinned: nothing can touch a fence anywhere else.
func _fence_village_to_sample() -> String:
	if _fences_sampling.has(_fence_wanted):
		return _fence_wanted
	_fence_wanted = ""
	if not is_server:
		_fence_wanted = _fences_sampling.keys()[0]
		return _fence_wanted
	for uuid: String in _fences_awake:
		if _fences_sampling.has(uuid):
			_fence_wanted = uuid
			return uuid
	var now := Time.get_ticks_msec()
	if now < _fence_next_scan_ms or _pinned_chunks.is_empty():
		return ""
	_fence_next_scan_ms = now + FENCE_PIN_SCAN_MS
	for uuid: String in _fences_sampling:
		var pins: Dictionary = (_village_fences.get(uuid, {}) as Dictionary).get("pins", {})
		for key: String in pins:
			if _pinned_chunks.has(key):
				_fence_wanted = uuid
				return uuid
	return ""


## The posts of [param s] stand on the ground: the node of its fences replaces the one standing, if any
## post was sampled at all.
func _fence_sampling_done(bed_uuid: String, s: Dictionary) -> void:
	var job: Dictionary = _village_fences.get(bed_uuid, {})
	if job.is_empty() or int(s["sampled"]) == 0:
		return
	job["laid"] = s["laid"]
	if bool(s["full"]):
		job["origin"] = (s["laid"][0]["feet"] as PackedVector3Array)[0]
	var old: Node = job.get("node", null)
	if is_instance_valid(old):
		old.queue_free()
	_place_village_fences(bed_uuid, job)


## The node of the fences as [param job] last laid them.
func _place_village_fences(bed_uuid: String, job: Dictionary) -> void:
	var node := LayoutFences.build_node("VillageFences_%s" % bed_uuid.replace(":", "_"), job["origin"], job["laid"],
			not is_server)
	add_child(node)
	job["node"] = node
	if _far_colliders_on():
		var body := LayoutFences.body_of(node)
		if body != null:
			_far_colliders.track(body, LayoutFences.laid_box(job["laid"]), _last_local_cam)
	print("[VillageFence] %s: %d fence(s) laid on the ground" % [bed_uuid, (job["laid"] as Array).size()])


## The pads [param pads] moved: sample again only the posts they can reach, and build the node again
## only if there is one. A city's 1 029 posts, sampled again for each of its pads anywhere in the same
## 800 m pixels, froze the client 3 s at a time, 15 times on the way in (F0001, 2026-11-05).
func _fences_pads_moved(bed_uuid: String, pads: Array) -> void:
	var job: Dictionary = _village_fences.get(bed_uuid, {})
	if job.is_empty() or planet_data == null:
		return
	var sampling: Dictionary = _fences_sampling.get(bed_uuid, {})
	if sampling.is_empty():
		if not is_instance_valid(job.get("node", null)) or not job.has("laid"):
			_build_village_fences(bed_uuid)
			return
		sampling = _new_fence_sampling(job["laid"], false)
		_fences_sampling[bed_uuid] = sampling
	(sampling["pads"] as Array).append_array(pads)
	(sampling["memo"] as Dictionary).clear()


## The ground under some fences moved ([param dirty]: finest pixels): build them again once it has
## been quiet for FENCE_REBUILD_DELAY_S — a village's pads arrive by the dozen. [param pads]: the
## records of the pads that moved, when only pads did; empty, the ground moved in another way and
## all the posts in these pixels are sampled again.
func _fences_ground_moved(dirty: Dictionary, pads: Array = []) -> void:
	if _village_fences.is_empty() or not is_inside_tree():
		return
	for uuid: String in _village_fences:
		var job: Dictionary = _village_fences[uuid]
		# Not built yet (its ground was missing): try again.
		var full: bool = not is_instance_valid(job.get("node", null)) and not _fences_sampling.has(uuid)
		if not full:
			var px: Dictionary = job["pixels"]
			var hit := false
			for ip: int in dirty:
				if px.has(ip):
					hit = true
					break
			if not hit:
				continue
			full = pads.is_empty()
		var stale: Dictionary = _fences_stale.get_or_add(uuid, {"full": false, "pads": []})
		stale["full"] = bool(stale["full"]) or full
		if not full:
			(stale["pads"] as Array).append_array(pads)
	if _fences_stale.is_empty():
		return
	if _fence_timer != null and _fence_timer.time_left > 0.0:
		_fence_timer.time_left = FENCE_REBUILD_DELAY_S
		return
	_fence_timer = get_tree().create_timer(FENCE_REBUILD_DELAY_S)
	_fence_timer.timeout.connect(_rebuild_stale_fences)


func _rebuild_stale_fences() -> void:
	var stale := _fences_stale
	_fences_stale = {}
	for uuid: String in stale:
		if bool(stale[uuid]["full"]):
			_build_village_fences(uuid)
		else:
			_fences_pads_moved(uuid, stale[uuid]["pads"])


## Seconds after a village's ground is registered before its report is printed: time for its
## buildings to register their pads.
const VILLAGE_BED_REPORT_DELAY_S := 120.0
## bed uuid → true once its report is scheduled: one report a village a run.
var _village_bed_reports: Dictionary = {}
## The report's own switch, read at its first use (_village_bed_report_on): -1 not read yet, 0 off, 1 on.
var _village_bed_report_switch: int = -1


## Is the [VillageBed] diagnostic report on? Off by default (~120 lines a start): its own switch,
## `[debug] village_bed_report=true` in server.ini on the server, `village_bed_report=true` in
## client.ini on a client (any section, ClientConfig), or DS_VILLAGE_BED_REPORT=1 in the environment
## on either (DS_VILLAGE_BED_REPORT=0 keeps it off). Never tied to DS_PERF: a heavy diagnostic has
## its own switch. Read at first use, not in a static initialiser: the settings may not be ready then.
func _village_bed_report_on() -> bool:
	if _village_bed_report_switch < 0:
		var env := SettingsManager.env_flag(OS.get_environment("DS_VILLAGE_BED_REPORT"))
		var on: bool
		if env >= 0:
			on = env == 1
		elif is_server:
			on = SettingsManager._server_ini_flag("debug", "village_bed_report")
		else:
			on = ClientConfig.get_bool("village_bed_report", false)
		_village_bed_report_switch = 1 if on else 0
	return _village_bed_report_switch == 1


## Print once, a while after its registration, how the pads of the village bed [param bed_uuid] sit on
## its plane (PlanetData.village_bed_report) — the server and the clients both print it, to compare.
## Only when its switch is on ([method _village_bed_report_on]).
func _schedule_village_bed_report(bed_uuid: String) -> void:
	if _village_bed_reports.has(bed_uuid) or not is_inside_tree() or not _village_bed_report_on():
		return
	_village_bed_reports[bed_uuid] = true
	get_tree().create_timer(VILLAGE_BED_REPORT_DELAY_S).timeout.connect(_print_village_bed_report.bind(bed_uuid))


## The delayed half of [method _schedule_village_bed_report]: a method of this terrain, so a terrain
## freed before the timer fires is simply not called.
func _print_village_bed_report(bed_uuid: String) -> void:
	if planet_data != null:
		print(planet_data.village_bed_report(bed_uuid))


## Forget the POI zone [param uuid] (its village was deleted): the cracks come back under it.
func remove_poi_zone(uuid: String) -> void:
	if not _poi_zones.has(uuid):
		return
	var old: Dictionary = _poi_zones[uuid]
	_poi_zones.erase(uuid)
	_runtime_ground_went("poi:" + uuid)
	_poi_zones_changed([old])


## Hand the zones to the sampler and re-carve the chunks the [param changed] ones reach.
func _poi_zones_changed(changed: Array) -> void:
	if planet_data == null:
		return
	var excl: Array = []
	for uuid: String in _poi_zones:
		var z: Dictionary = _poi_zones[uuid]
		excl.append({"dir": (z["local_pos"] as Vector3).normalized(), "radius": float(z["radius"]), "id": uuid})
	planet_data.set_dynamic_crack_exclusions(excl)
	if not _initialized:
		return  # no chunk built yet
	# The pixels of a grid about as fine as the zone is wide: _chunk_touches_tiles maps them onto
	# chunks of every LOD, coarser or finer.
	var reach := 0.0
	for z in changed:
		if not (z as Dictionary).is_empty():
			reach = maxf(reach, float(z["radius"]) + planet_data.crack_poi_margin_m)
	if reach <= 0.0:
		return
	var nside := 1
	while nside < (1 << planet_data.max_quadtree_depth) \
			and HEALPix.pixel_side_length(nside * 2, planet_data.radius) > reach * 0.5:
		nside *= 2
	var tiles := {}
	for z in changed:
		if (z as Dictionary).is_empty():
			continue
		var centre: Vector3 = (z["local_pos"] as Vector3).normalized()
		var r := float(z["radius"]) + planet_data.crack_poi_margin_m
		tiles[HEALPix.vec2pix_nest(nside, centre)] = true
		var side := HEALPix.pixel_side_length(nside, planet_data.radius)
		var east := Vector3.UP.cross(centre)
		if east.length_squared() < 1e-12:
			east = Vector3.RIGHT
		east = east.normalized()
		var north := centre.cross(east).normalized()
		var rings := maxi(1, ceili(r / maxf(side * 0.5, 1.0)))
		var steps := maxi(8, ceili(TAU * r / maxf(side * 0.5, 1.0)))
		for ri in range(1, rings + 1):
			var rr := r * float(ri) / float(rings) / planet_data.radius
			for k in steps:
				var a := TAU * float(k) / float(steps)
				var d := (centre + (east * cos(a) + north * sin(a)) * rr).normalized()
				tiles[HEALPix.vec2pix_nest(nside, d)] = true
	_rebuild_chunks_on_tiles(tiles, nside, "a POI zone", {}, true)
	_invalidate_nav_over(tiles, nside)


func _poi_radius_m() -> float:
	return planet_data.radius if planet_data != null else 1.0


## The POIs as [code]{name, position (world), radius}[/code], for a distance test (mining zone
## siting, rock culling — see first_blocking_poi): those of the JSON and the networked ones. The
## position is the ground under the POI's centre, not a village's own stored altitude: a village
## stored kilometres off its ground must still keep a deposit away. Read once per POI, as soon as
## the relief there is readable (the JSON carries no altitude).
##
## [param near] (a world position) and [param reach] (m): only the POIs whose sphere may come within
## [param reach] of it, the others left out before their ground is read. That read is the full height
## sampler (massifs, canyons, cracks), ~30 ms a POI the first time: all of a planet's (142 on tarsis_3)
## stalled the server's physics step 4 s when a mining field was laid. Without [param near], every POI.
func poi_spheres(near: Variant = null, reach: float = 0.0) -> Array:
	var planet := get_parent() as Node3D
	var xf: Transform3D = planet.global_transform if planet != null else global_transform
	var near_dir := Vector3.ZERO
	if near is Vector3:
		near_dir = (xf.affine_inverse() * (near as Vector3)).normalized()
	var out: Array = []
	for i in _static_pois.size():
		var p: Dictionary = _static_pois[i]
		var sdir: Vector3 = p["dir"]
		if float(p.get("radius_m", 0.0)) <= 0.0:
			continue
		if near is Vector3 and _poi_out_of_reach(near_dir, sdir, float(p["radius_m"]) + reach):
			continue
		if not _static_ground.has(i) and planet_data != null and planet_data.height_ready_at(sdir) == 1:
			_static_ground[i] = surface_point_for_direction(sdir)
		var slocal: Vector3 = _static_ground.get(i, sdir * (planet_data.radius if planet_data != null else 1.0))
		out.append({"name": p.get("name", ""), "position": xf * slocal, "radius": float(p["radius_m"])})
	for z: Dictionary in _poi_zones.values():
		var dir: Vector3 = (z["local_pos"] as Vector3).normalized()
		if near is Vector3 and _poi_out_of_reach(near_dir, dir, float(z["radius"]) + reach):
			continue
		if z["ground"] == null and planet_data != null and planet_data.height_ready_at(dir) == 1:
			z["ground"] = surface_point_for_direction(dir)
		var local: Vector3 = z["ground"] if z["ground"] != null else z["local_pos"]
		out.append({"name": z["name"], "position": xf * local, "radius": float(z["radius"])})
	return out


## How far (m) the ground may sink below the reference sphere, for [method _poi_out_of_reach]: two points
## on the ground are at least their directions' chord times the lower of their radii apart.
const POI_REACH_DEPTH_M := 50000.0


## True when no point of the ground along [param poi_dir] can be within [param dist] metres of the ground
## along [param from_dir]: the chord between the two directions, at the lowest radius the ground reaches,
## is already longer (it is a lower bound of their distance, whatever the heights).
func _poi_out_of_reach(from_dir: Vector3, poi_dir: Vector3, dist: float) -> bool:
	var r: float = planet_data.radius if planet_data != null else 1.0
	return from_dir.distance_to(poi_dir) * maxf(r - POI_REACH_DEPTH_M, r * 0.5) > dist


## The first POI in [param spheres] whose influence sphere, grown by [param margin], contains
## [param world_pos] — as {name, position, radius, distance}. Empty when the point is clear.
##
## Static and taking the list explicitly so the geometry can be exercised without a scene tree, and
## so every consumer (MiningZonePlanner picking a site, MiningZone placing a rock) shares ONE
## definition of "inside a POI". Two definitions would let a zone be sited legally while its rocks
## are culled by a different rule, or worse, the reverse.
static func first_blocking_poi(world_pos: Vector3, spheres: Array, margin: float) -> Dictionary:
	for poi in spheres:
		var d: float = world_pos.distance_to(poi["position"] as Vector3)
		if d < float(poi["radius"]) + margin:
			var hit: Dictionary = (poi as Dictionary).duplicate()
			hit["distance"] = d
			return hit
	return {}


# ------------------------------------------------------------------
# Quadtree traversal
# ------------------------------------------------------------------

## Per-node geometry of the quadtree, memoised: (nside << 32) | ipix →
## [center_dir, chunk_diag]. The traversal visits the same ~800 nodes every
## 0.25 s and each visit cost three pix2vec and the corner trigonometry —
## 20 ms of the update, i.e. of the physics step. Bounded by the nodes ever
## visited on this planet (a few thousand); cleared with the chunks.
var _node_geom: Dictionary = {}
## The same, for the look-ahead traversal: it runs on the main thread while the leaf-set worker may be
## writing _node_geom, so the two never share one.
var _node_geom_prefetch: Dictionary = {}


## A traversal's inputs, frozen now, on the main thread: [param cam] planet-local, [param geom] the
## node geometry memo it may fill (_node_geom for the leaf set, _node_geom_prefetch for the look-ahead).
func _new_pass(cam: Vector3, horizon_dot: float, geom: Dictionary, track_slack: bool) -> LodPass:
	var p := LodPass.new()
	p.cam = cam
	p.cam_r = cam.length()
	p.cam_dir = cam / p.cam_r if p.cam_r > 0.0 else Vector3.ZERO
	p.horizon_dot = horizon_dot
	p.mult = _lod_mult()
	p.full_mult = _terrain_mult
	p.fast_span = _speed_lod_span
	p.alt = _cam_alt_above_surface
	p.tier_edges = PackedFloat64Array([planet_data.lod0_distance, planet_data.lod1_distance,
			planet_data.lod2_distance])
	p.geom = geom
	p.track_slack = track_slack
	return p


## [centre direction, diagonal] of a quadtree node, memoised in the pass's geometry dictionary.
## Shared with the star chart, which cuts its ground by the same rule (PlanetLod).
func _node_geom_of(p: LodPass, nside: int, ipix: int) -> Array:
	var node_id := (nside << 32) | ipix
	var geom: Array = p.geom.get(node_id, [])
	if geom.is_empty():
		geom = [HEALPix.pix2vec_nest(nside, ipix), PlanetLod.chunk_diagonal(nside, ipix, planet_data.radius)]
		p.geom[node_id] = geom
	return geom


## A node's LOD distance for the pass's camera, through [param mult] (p.mult or p.full_mult).
##
## LOD distance = max(surface distance to the chunk, camera altitude above
## the ACTUAL terrain surface).  Straight-line distance to the sea-level
## chunk centre is wrong twice over: cracks/valleys put the camera below
## the centres, and high terrain (tarsis_3's plateau is ~5.6 km above the
## sea-level radius) inflates EVERY distance by its elevation — so the
## quadtree never reached its finest depth and the render sat coarser than
## the always-finest collision (player under the displayed floor).  The
## surface (horizontal) distance ignores the radial gap entirely; the
## terrain-relative altitude still coarsens the view from high up / space.
func _lod_dist(p: LodPass, center_dir: Vector3, mult: float) -> float:
	var cam_dir := p.cam_dir if p.cam_r > 0.0 else center_dir
	return _view_scaled(PlanetLod.distance(cam_dir, center_dir, planet_data.radius, p.alt), mult)


func _traverse(p: LodPass, nside: int, ipix: int, depth: int) -> void:
	var geom := _node_geom_of(p, nside, ipix)
	var center_dir: Vector3 = geom[0]
	var center_pos := center_dir * planet_data.radius
	var chunk_diag: float = geom[1]
	var mult := p.mult_of(chunk_diag, _lod_dist(p, center_dir, 1.0))
	var dist := _lod_dist(p, center_dir, mult)
	# Fast flight (p.mult below p.full_mult): what the chunk would be cut by without it. Ground
	# already in the mesh disk cache is cut by this one — the scale is there to spare BUILDING a ring
	# crossed in seconds, and reading a known mesh back costs no mesh task.
	var dist_full := dist
	if p.full_mult != mult:
		dist_full = _lod_dist(p, center_dir, p.full_mult)

	# Client-side back-face culling (skip chunks behind the planet)
	if not is_server:
		var _bf_dot: float = center_dir.dot(p.cam_dir)
		p.gap((_bf_dot - BACKFACE_DOT) * p.cam_r)
		if _bf_dot < BACKFACE_DOT:
			return

	# ── Horizon culling ──────────────────────────────────────────
	# Skip chunks whose centre is beyond the geometric horizon.
	# Add the chunk's angular half-size so partially-visible chunks
	# at the horizon edge are kept.
	if not is_server and p.horizon_dot > -1.0:
		var chunk_angular_radius := 0.0
		if planet_data.radius > 0.0:
			chunk_angular_radius = (chunk_diag * 0.5) / planet_data.radius
		var dot_val := center_dir.dot(p.cam_dir)
		# visible when dot_val > horizon_dot - chunk_angular_radius
		p.gap((dot_val - (p.horizon_dot - chunk_angular_radius)) * p.cam_r)
		if dot_val < p.horizon_dot - chunk_angular_radius:
			return

	# Decide whether to subdivide
	var should_subdivide := false
	if depth < planet_data.max_quadtree_depth:
		p.gap(dist - chunk_diag * SUBDIVIDE_FACTOR)
		if PlanetLod.wants_split(dist, chunk_diag):
			should_subdivide = true
		elif dist_full != dist:
			# Tracked whether or not it splits: approaching this threshold changes the answer too.
			p.gap(dist_full - chunk_diag * SUBDIVIDE_FACTOR)
			if PlanetLod.wants_split(dist_full, chunk_diag) and _children_known(p, nside, ipix):
				should_subdivide = true
				p.known_splits += 1
	elif depth == planet_data.max_quadtree_depth and not is_server and planet_data.shore_fine_mesh_on():
		# The shore profile's extra level (PlanetData.shore_fine_mesh): a finest chunk holding the shoreline splits
		# once more by the same distance rule, so its beach face and berm get twice the vertices.
		p.gap(dist - chunk_diag * SUBDIVIDE_FACTOR)
		if PlanetLod.wants_split(dist, chunk_diag) and _shore_split_wanted(p, nside, ipix):
			should_subdivide = true

	if not should_subdivide and not is_server and planet_data.has_rivers() and depth >= planet_data.max_quadtree_depth \
			and depth < planet_data.max_quadtree_depth + planet_data.bank_levels():
		# Along a river's bank the ground goes on splitting by the same distance rule, down to some 3 m between two points; a marsh's, to 0.75 m.
		p.gap(dist - chunk_diag * SUBDIVIDE_FACTOR)
		if PlanetLod.wants_split(dist, chunk_diag) and _river_split_wanted(p, nside, ipix):
			should_subdivide = true

	if should_subdivide:
		var child_nside := nside * 2
		for child_ipix in HEALPix.child_pixels(ipix):
			_traverse(p, child_nside, child_ipix, depth + 1)
	else:
		# Leaf — record desired chunk
		# Per-chunk LOD: use camera-to-chunk distance (not altitude-based).
		var lod := planet_data.get_lod_level(dist)
		p.tier_gaps(dist)
		if dist_full != dist:
			var lod_full := planet_data.get_lod_level(dist_full)
			p.tier_gaps(dist_full)
			if lod_full != lod and _mesh_known(nside, ipix, lod_full):
				lod = lod_full
		var key := _chunk_key_hp(nside, ipix)
		# Snap centre to float32 so mi.position matches the cc_f32 used
		# inside generate_mesh_healpix.  Without this, the float64→float32 delta
		# (~0.12 m per component at planet radius) shifts adjacent chunks'
		# shared-edge vertices apart, creating visible seams.
		p.out[key] = {
			"key": key,
			"nside": nside,
			"ipix": ipix,
			"depth": depth,
			"center": PlanetChunk.snap_to_f32(center_pos),
			"lod": lod,
		}


## Does the finest chunk (nside, ipix) split once more for the shore (PlanetData.shore_holds_waterline)? Memoised in
## the pass's geometry dictionary (bit 62 of the node id), the answer once known; not where a profiled line, a pad or
## a cave opening is carved — those are cut into the finest grid only (GradeBed.carve_enabled, CaveRefine).
func _shore_split_wanted(p: LodPass, nside: int, ipix: int) -> bool:
	var memo_id := (1 << 62) | (nside << 32) | ipix
	var memo: Variant = p.geom.get(memo_id)
	if memo != null:
		return bool(memo)
	var holds := planet_data.shore_holds_waterline(nside, ipix)
	if holds < 0:
		return false  # a tile not there yet: asked again next pass
	var want := holds == 1
	if want:
		var pitch := HEALPix.pixel_side_length(nside, planet_data.radius) / float(planet_data.chunk_resolution)
		if GradeBed.has_work(planet_data) and not GradeBed.make_ctx(planet_data, nside, ipix, pitch).is_empty():
			want = false
		elif not CaveRefine.zones(planet_data, nside, ipix, pitch).is_empty():
			want = false
	p.geom[memo_id] = want
	return want


## Does the chunk (nside, ipix), at the finest level or under it, split once more for a river's bank? Memoised like
## _shore_split_wanted (bit 61), and like it not where a line, a pad or a cave is carved.
func _river_split_wanted(p: LodPass, nside: int, ipix: int) -> bool:
	var memo_id := (1 << 61) | (nside << 32) | ipix
	var memo: Variant = p.geom.get(memo_id)
	if memo != null:
		return bool(memo)
	var want := planet_data.river_banks_in(nside, ipix)
	if want and nside == 1 << planet_data.max_quadtree_depth:
		var pitch := HEALPix.pixel_side_length(nside, planet_data.radius) / float(planet_data.chunk_resolution)
		if GradeBed.has_work(planet_data) and not GradeBed.make_ctx(planet_data, nside, ipix, pitch).is_empty():
			want = false
		elif not CaveRefine.zones(planet_data, nside, ipix, pitch).is_empty():
			want = false
	p.geom[memo_id] = want
	return want


## The finest HEALPix level a visual chunk may be drawn at: the quadtree's, one more with the shore's extra level.
func _finest_drawn_nside() -> int:
	return 1 << (planet_data.max_quadtree_depth + maxi(1 if planet_data.shore_fine_mesh_on() else 0, planet_data.bank_levels()))


## Are the four children of (nside, ipix) all in the mesh disk cache, at the tier they would get
## without the fast-flight scale? Traversal only.
func _children_known(p: LodPass, nside: int, ipix: int) -> bool:
	if _chunk_cache == null:
		return false
	var child_nside := nside * 2
	for child_ipix in HEALPix.child_pixels(ipix):
		var d := _lod_dist(p, _node_geom_of(p, child_nside, child_ipix)[0], p.full_mult)
		if not _mesh_known(child_nside, child_ipix, planet_data.get_lod_level(d)):
			return false
	return true


## Is this chunk's unstitched mesh at [param lod] in the disk cache? A file found stays known; a miss
## is looked at again after KNOWN_MISS_MS, since the chunk may have been built since. Traversal only.
func _mesh_known(nside: int, ipix: int, lod: int) -> bool:
	if _chunk_cache == null:
		return false
	var id := ((((nside << 32) | ipix)) << 2) | lod
	var seen: Variant = _known_mesh.get(id)
	if seen is bool:
		return true
	var now := Time.get_ticks_msec()
	if seen != null and now < int(seen):
		return false
	if _chunk_cache.has_mesh(_chunk_key_hp(nside, ipix), lod):
		_known_mesh[id] = true
		return true
	_known_mesh[id] = now + KNOWN_MISS_MS
	return false


## A chunk's LOD distance as Graphics > Terrain distance sees it: unchanged within
## VIEW_DISTANCE_NEAR_M of the camera, stretched (mult > 1: detail reaches
## further) or compressed (mult < 1) beyond — continuous at the boundary, so
## no chunk jumps a level for crossing it.
static func _view_scaled(dist: float, mult: float) -> float:
	if dist <= VIEW_DISTANCE_NEAR_M:
		return dist
	return VIEW_DISTANCE_NEAR_M + (dist - VIEW_DISTANCE_NEAR_M) / mult


## How many chunks this planet currently has on screen (the debug panel's Client section): the
## quadtree cut, not a per-planet setting — see PlanetLod.wants_split and Graphics > Terrain distance.
func active_chunk_count() -> int:
	return _active_chunks.size()


## The finest chunk drawn under [param dir] (a direction from the planet's centre), its mesh on
## screen; null while nothing is drawn there yet. What stands on the ground must stand on THIS
## surface: a height query (carved, crack-aware, plus the biome relief) is what the chunk was built
## from, not what it shows — the outpost's plateau is drawn 20 cm above its relief query (2026-10-09),
## and the figures sank by that much.
## One key lookup a level, finest first: a walk of every active chunk cost one HEALPix lookup each
## (1 500 of them), 60 ms a second while the menu stage put its 40 props back on the ground.
func drawn_mesh_at(dir: Vector3) -> MeshInstance3D:
	var nside: int = _finest_drawn_nside()
	while nside >= 1:
		var rec: Dictionary = _active_chunks.get(_chunk_key_hp(nside, HEALPix.vec2pix_nest(nside, dir)), {})
		var mi: MeshInstance3D = rec.get("mesh_instance")
		if mi != null and mi.mesh != null:
			return mi
		nside >>= 1
	return null


## How many chunks the last LOD update asked for (the menu's loading bar: active / desired).
func desired_chunk_count() -> int:
	return _desired_count


## How much of the ground the last LOD update asked for is on screen (0..1): the loading splashes' bar.
func built_fraction() -> float:
	return clampf(float(active_chunk_count()) / _desired_count, 0.0, 1.0) if _desired_count > 0 else 0.0


## The same as figures, "412 / 1550", for the loading splashes' step line.
func built_text() -> String:
	return "%d / %d" % [mini(active_chunk_count(), _desired_count), _desired_count]


## Whether the ground is on screen for someone standing along [param dir] (a direction from the planet's
## centre): every chunk the last LOD update asked for is drawn, one of them under that direction, and no
## building's pad is still being cut into them. What the loading splash waits for before it lifts.
func ground_ready_at(dir: Vector3) -> bool:
	return _desired_all_active() and drawn_mesh_at(dir) != null and not _pad_pumping


## Whether the ground wears its textures: Nova's arrays are made on a worker and set later
## (NovaBody.textures_ready). True for a body without Nova, whose material carries its own.
func ground_textures_ready() -> bool:
	return planet_data == null or planet_data.nova == null or planet_data.nova.textures_ready()


## Re-read Graphics > Terrain distance. The traversal that follows uses it; nothing else to do —
## the decorations' distances (grass, trees, roads, rails) follow their own options through DrawRange.
func _sync_distance_options() -> void:
	if Engine.is_editor_hint():
		return  # no SettingsManager in the editor: the preview keeps 1.0
	var was := _terrain_mult
	_terrain_mult = DrawRange.multiplier("terrain_distance")
	if _terrain_mult != was:
		_nova_view_changed()


## The mult a traversal runs with: Graphics > Terrain distance, coarsened in fast flight.
func _lod_mult() -> float:
	return _terrain_mult * _speed_lod_scale


## Camera speed over the last second, from the history (one sample per UPDATE_INTERVAL), into
## _speed_lod_scale. Coarser at once; finer only after SPEED_LOD_HOLD_MS below the step, over SPEED_LOD_FINER_S.
func _update_speed_lod() -> void:
	if _speed_lod_off < 0:
		_speed_lod_off = 1 if ClientConfig.get_bool("debug_no_speed_lod", false) else 0
	var n := _cam_history.size()
	if n < 2 or _speed_lod_off == 1:
		_speed_lod_scale = 1.0
		_speed_lod_span = 0.0
		return
	var back := mini(n - 1, 4)
	var seconds := maxf((_cam_history_ms[n - 1] - _cam_history_ms[n - 1 - back]) / 1000.0, UPDATE_INTERVAL)
	var speed := _cam_history[n - 1].distance_to(_cam_history[n - 1 - back]) / seconds
	_cam_speed = speed
	var want := speed_lod_scale(speed, _speed_lod_scale)
	if want <= _speed_lod_scale:
		_speed_lod_scale = want
		_speed_lod_finer_since = -1
	elif _speed_lod_finer_since < 0:
		_speed_lod_finer_since = Time.get_ticks_msec()
		_speed_lod_finer_at = _speed_lod_finer_since + SPEED_LOD_HOLD_MS
	elif Time.get_ticks_msec() > _speed_lod_finer_at:
		var now := Time.get_ticks_msec()
		_speed_lod_scale = speed_lod_finer(_speed_lod_scale, want, (now - _speed_lod_finer_at) / 1000.0)
		_speed_lod_finer_at = now
		if _speed_lod_scale >= want:
			_speed_lod_finer_since = -1
	_speed_lod_span = speed_lod_span(speed, _speed_lod_span) if _speed_lod_scale < 1.0 else 0.0
	if not Engine.is_editor_hint() and ClientPerf.enabled and get_parent() != null:
		ClientPerf.gauge("terrain_speed_ms:" + str(get_parent().name), speed)
		ClientPerf.gauge("terrain_speed_scale:" + str(get_parent().name), _speed_lod_scale)


## The mult [param current] on its way to the finer [param want], [param seconds] later.
static func speed_lod_finer(current: float, want: float, seconds: float) -> float:
	return minf(want, current * pow(2.0, seconds / SPEED_LOD_FINER_S))


## How far a chunk centred at [param centre] (the body's frame) is for the LOD now: what its cut is decided on, the fast
## flight's mult included. The great blocks rise by it (PlateauBlocks).
func lod_distance_of(centre: Vector3) -> float:
	if _last_local_cam == Vector3.ZERO:
		return 0.0
	return _view_scaled(PlanetLod.distance(_last_local_cam.normalized(), centre.normalized(), planet_data.radius,
			_cam_alt_above_surface), _lod_mult())


## The SPEED_LOD_STEPS mult for a camera at [param speed] m/s, [param current] being the one in
## use: a step it already holds is left only below SPEED_LOD_EXIT of its speed.
static func speed_lod_scale(speed: float, current: float) -> float:
	var scale := 1.0
	for step: Array in SPEED_LOD_STEPS:
		var at: float = step[0]
		if current <= float(step[1]):
			at *= SPEED_LOD_EXIT
		if speed >= at:
			scale = step[1]
	return scale


## The width from which chunks are not coarsened at [param speed] (SPEED_LOD_CROSS_S), a power of two so that the leaf set
## is not cut anew at every change of speed; [param current], the one in use, is left only well below it.
static func speed_lod_span(speed: float, current: float) -> float:
	var wide := maxf(speed, 1.0) * SPEED_LOD_CROSS_S
	if wide <= current and wide > current * 0.5 * SPEED_LOD_EXIT:
		return current
	return pow(2.0, ceilf(log(wide) / log(2.0)))


## The leaf record _traverse would have written for (nside, ipix) — for the
## chunks the 2:1 balance pass adds after the traversal.
func _leaf_info(p: LodPass, nside: int, ipix: int, depth: int) -> Dictionary:
	var center_dir := HEALPix.pix2vec_nest(nside, ipix)
	var dist := _lod_dist(p, center_dir, p.mult_of(_node_geom_of(p, nside, ipix)[1], _lod_dist(p, center_dir, 1.0)))
	var key := _chunk_key_hp(nside, ipix)
	return {
		"key": key,
		"nside": nside,
		"ipix": ipix,
		"depth": depth,
		"center": PlanetChunk.snap_to_f32(center_dir * planet_data.radius),
		"lod": planet_data.get_lod_level(dist),
	}


## The leaf set of pass [param p]: the traversal and its 2:1 balance, into _lod_result*.
## Runs on a worker (_start_lod_task) or inline; touches no scene node and no live member but those
## listed with _lod_task.
func _compute_desired(p: LodPass) -> void:
	var t0 := Time.get_ticks_usec()
	for base_pix in BASE_PIXEL_COUNT:
		_traverse(p, 1, base_pix, 0)
	_balance_and_stitch(p.out, p)
	_lod_result = p.out
	_lod_result_cam = p.cam
	_lod_result_mult = p.mult
	_lod_result_span = p.fast_span
	# Back to metres of camera motion: beyond VIEW_DISTANCE_NEAR_M a distance runs 1/mult as fast as the
	# camera (_view_scaled); half of it keeps clear of rounding and of the altitude term.
	_lod_result_slack = 0.5 * p.slack * minf(p.mult, 1.0)
	_lod_result_known_splits = p.known_splits
	_lod_result_usec = Time.get_ticks_usec() - t0


func _lod_on_worker() -> bool:
	return not is_server and not Engine.is_editor_hint()


## [param with_desired]: also compute the leaf set (else only the waiting look-ahead, if any).
func _start_lod_task(local_cam: Vector3, horizon_dot: float, with_desired: bool = true) -> void:
	_lod_task_desired = with_desired
	var desired_pass: LodPass = _new_pass(local_cam, horizon_dot, _node_geom, true) if with_desired else null
	var prefetch_pass: LodPass = null
	if _pending_prefetch_cam != Vector3.INF:
		prefetch_pass = _new_pass(_pending_prefetch_cam, _pending_prefetch_dot, _node_geom_prefetch, false)
	_pending_prefetch_cam = Vector3.INF
	_lod_task = PerfTasks.add_task("terrain:lod", _lod_work.bind(desired_pass, prefetch_pass), false, "terrain_lod")


## Worker: the leaf set and/or the look-ahead traversal, from the passes _start_lod_task froze.
func _lod_work(desired_pass: LodPass, prefetch_pass: LodPass) -> void:
	if desired_pass != null:
		_compute_desired(desired_pass)
	if prefetch_pass != null:
		for base_pix in BASE_PIXEL_COUNT:
			_traverse(prefetch_pass, 1, base_pix, 0)
		_prefetch_result = prefetch_pass.out


## A finished worker hands its leaf set over; one still running is left alone.
func _collect_lod_task() -> void:
	if _lod_task < 0 or not WorkerThreadPool.is_task_completed(_lod_task):
		return
	PerfTasks.wait(_lod_task, "planet_terrain")
	_lod_task = -1
	if _lod_task_desired:
		_adopt_lod_result()
	if not _prefetch_result.is_empty():
		# Registered a few per update (_prefetch_step): all at once cost ~16 ms on take-off.
		_prefetch_todo = _prefetch_result.values()
		_prefetch_result = {}


func _adopt_lod_result() -> void:
	_desired_cache = _lod_result
	_desired_cache_cam = _lod_result_cam
	_desired_cache_mult = _lod_result_mult
	_desired_cache_span = _lod_result_span
	_desired_cache_slack = _lod_result_slack
	_lod_result = {}
	# Not in the editor: ClientPerf is a placeholder there, every call on it is a script error.
	if not is_server and not Engine.is_editor_hint():
		ClientPerf.gauge("terrain_slack_m:" + str(get_parent().name), _desired_cache_slack)
		ClientPerf.gauge("terrain_lod_ms:" + str(get_parent().name), _lod_result_usec / 1000.0)
		ClientPerf.gauge("terrain_known_splits:" + str(get_parent().name), _lod_result_known_splits)


## Wait for the leaf-set worker, if one runs: before the state it writes is cleared, and before exit.
func _join_lod_task() -> void:
	if _lod_task >= 0:
		PerfTasks.wait(_lod_task, "planet_terrain")
		_lod_task = -1
		_lod_result = {}
		_prefetch_result = {}
		_pending_prefetch_cam = Vector3.INF
	_prefetch_todo.clear()


## 2:1 balance of the leaf set, then the LOD-seam stitch mask of every leaf.
##
## Balance: no leaf may share an edge with a leaf more than ONE quadtree level
## coarser — the stitch (PlanetChunk._stitch_edge_heights) bakes a chunk's
## border on its PARENT grid, which is only the neighbour's grid at exactly
## one level of difference. The split factor makes deeper jumps rare, not
## impossible (HEALPix pixels distort near the poles); a too-coarse neighbour
## is split until it is one level away. A culled neighbour (horizon / back
## face, absent from the set) constrains nothing.
##
## Mask (client only — the server's finest-grid collision never stitches):
## bit per edge whose same-level neighbour is absent while its parent is a
## leaf. Left to 0 on the levels PlanetChunk.edge_stitch_applies rules out,
## so those chunks keep one cache file and never re-bake for a neighbour.
func _balance_and_stitch(desired: Dictionary, p: LodPass) -> void:
	if desired.is_empty():
		_bal_prev_trav.clear()
		_bal_prev_out.clear()
		_bal_prev_removed.clear()
		return
	# Same leaf set as last time (the common case: the camera has not crossed
	# a split threshold since 0.25 s ago) → same splits and masks. The pass
	# costs 60 ms on tarsis_3's ~570 leaves, three times the traversal; the
	# cached answer is a dictionary copy. LODs are part of the answer (a mask
	# needs same-quality neighbours), so a changed lod invalidates it.
	var same := desired.size() == _bal_prev_trav.size()
	if same:
		for key in desired:
			var prev: Variant = _bal_prev_trav.get(key)
			if prev == null or int(prev) != int(desired[key].lod):
				same = false
				break
	if same:
		for key in _bal_prev_removed:
			desired.erase(key)  # a leaf the balance split away
		for key in _bal_prev_out:
			var cached: Dictionary = _bal_prev_out[key]
			if desired.has(key):
				if cached.has("stitch"):
					desired[key]["stitch"] = cached["stitch"]
			else:
				desired[key] = cached  # a leaf the balance split in
		return
	_bal_prev_trav.clear()
	for key in desired:
		_bal_prev_trav[key] = int(desired[key].lod)

	# Integer leaf ids: (nside << 32) | ipix — the traversal walks thousands
	# of neighbours here, no string keys on that path. Neighbours are looked
	# up once per leaf and kept for the mask pass.
	var leaves: Dictionary = {}
	for key in desired:
		var d: Dictionary = desired[key]
		leaves[(int(d.nside) << 32) | int(d.ipix)] = key
	var nbs_of: Dictionary = {}
	var edge_dirs := EDGE_SIDES

	# ── 2:1 balance ─────────────────────────────────────────────
	var changed := true
	var guard := 0
	while changed and guard < 16:
		changed = false
		guard += 1
		for id in leaves.keys():
			if not leaves.has(id):
				continue  # split away earlier in this pass
			var nside: int = id >> 32
			var ipix: int = id & 0xFFFFFFFF
			if nside < 4:
				continue
			var nb: Dictionary
			if nbs_of.has(id):
				nb = nbs_of[id]
			else:
				nb = HEALPix.get_neighbors_nest(nside, ipix)
				nbs_of[id] = nb
			for dname in edge_dirs:
				var nip: int = nb[dname]
				if nip < 0:
					continue
				if leaves.has((nside << 32) | nip) \
						or leaves.has(((nside >> 1) << 32) | (nip >> 2)):
					continue
				# Same level and parent absent: is an older ancestor the leaf?
				var a_nside: int = nside >> 2
				var a_ipix: int = nip >> 4
				while a_nside >= 1:
					var aid := (a_nside << 32) | a_ipix
					if leaves.has(aid):
						_split_leaf(desired, leaves, aid, p)
						changed = true
						break
					a_nside >>= 1
					a_ipix >>= 2

	# ── Stitch mask ─────────────────────────────────────────────
	if not is_server:
		var edge_bits := EDGE_BITS
		for id in leaves:
			var nside: int = id >> 32
			if not PlanetChunk.edge_stitch_applies(planet_data, nside):
				continue
			var ipix: int = id & 0xFFFFFFFF
			var mine: Dictionary = desired[leaves[id]]
			var nb: Dictionary
			if nbs_of.has(id):
				nb = nbs_of[id]
			else:
				nb = HEALPix.get_neighbors_nest(nside, ipix)
			var mask := 0
			for i in edge_dirs.size():
				var nip: int = nb[edge_dirs[i]]
				if nip < 0 or leaves.has((nside << 32) | nip):
					continue
				var pid := ((nside >> 1) << 32) | (nip >> 2)
				if not leaves.has(pid):
					continue
				if _stitch_meets(desired[leaves[pid]], mine):
					mask |= edge_bits[i]
			if mask != 0:
				mine["stitch"] = mask

	# Remember the answer for the next identical traversal: masks, the leaves
	# the balance added and the ones it split away.
	_bal_prev_out.clear()
	_bal_prev_removed.clear()
	for key in desired:
		var d: Dictionary = desired[key]
		if d.has("stitch") or not _bal_prev_trav.has(key):
			_bal_prev_out[key] = d
	for key in _bal_prev_trav:
		if not desired.has(key):
			_bal_prev_removed.append(key)


## Replace leaf [param id] by its four children in both [param desired] and
## the integer index [param leaves].
func _split_leaf(desired: Dictionary, leaves: Dictionary, id: int, p: LodPass) -> void:
	var key: String = leaves[id]
	var depth: int = int(desired[key].depth)
	desired.erase(key)
	leaves.erase(id)
	var nside: int = (id >> 32) << 1
	for cip in HEALPix.child_pixels(id & 0xFFFFFFFF):
		var info := _leaf_info(p, nside, cip, depth + 1)
		desired[info.key] = info
		leaves[(nside << 32) | cip] = info.key


# ------------------------------------------------------------------
# Async pipeline helpers
# ------------------------------------------------------------------

## Every chunk key currently in the async pipeline — recipe_waiters,
## mesh_tasks, mesh_task_backlog, assemble_queue — as one Dictionary, built
## once for a pass that tests hundreds of keys.
func _pipeline_keys() -> Dictionary:
	var out := {}
	for mk: String in _mesh_tasks:
		out[mk] = true
	for lk: String in _cache_loads:
		out[lk] = true
	for item in _assemble_queue:
		out[String(item.info.key)] = true
	for item in _mesh_task_backlog:
		out[String(item.key)] = true
	for ek in _recipe_waiters:
		for ck in _recipe_waiters[ek]:
			out[String(ck)] = true
	return out


## [ancestors, selves] of every chunk in flight (mesh tasks, backlog, assembly
## queue, recipe waiters), as ids of [method _flight_id]: `ancestors` holds
## every STRICT ancestor of a chunk in flight — a key there has a pending
## finer replacement (_has_pending_replacement); `selves` the chunks
## themselves — a key with an ancestor there has a pending coarser one
## (_has_pending_coarser). Same answers, one walk of the pipeline per pass.
func _pipeline_tree_index() -> Array:
	var anc := {}
	var selves := {}
	for mk: String in _mesh_tasks:
		var ci: Dictionary = _mesh_tasks[mk].info
		_flight_add(anc, selves, int(ci.nside), int(ci.ipix))
	for ci: Dictionary in _mesh_task_backlog:
		_flight_add(anc, selves, int(ci.nside), int(ci.ipix))
	for lk: String in _cache_loads:
		var ci: Dictionary = _cache_loads[lk].info
		_flight_add(anc, selves, int(ci.nside), int(ci.ipix))
	for item: Dictionary in _assemble_queue:
		var ci: Dictionary = item.info
		_flight_add(anc, selves, int(ci.nside), int(ci.ipix))
	for ek: String in _recipe_waiters:
		for ck: String in _recipe_waiters[ek]:
			var ci: Dictionary = _recipe_waiters[ek][ck]
			_flight_add(anc, selves, int(ci.nside), int(ci.ipix))
	# Waiting for admission is not "no replacement coming": without these, the chunks that admission
	# had not reached yet lost the ground they were to replace, and the hole lasted until they had
	# been read and assembled.
	for key: String in _admit_queue:
		var ci: Dictionary = _desired_cache.get(key, {})
		if not ci.is_empty():
			_flight_add(anc, selves, int(ci.nside), int(ci.ipix))
	return [anc, selves]


static func _flight_id(nside: int, ipix: int) -> int:
	return (nside << 32) | ipix


static func _flight_add(anc: Dictionary, selves: Dictionary, nside: int, ipix: int) -> void:
	selves[_flight_id(nside, ipix)] = true
	var ns := nside
	var ip := ipix
	while ns > 1:
		ns >>= 1
		ip >>= 2
		var id := _flight_id(ns, ip)
		if anc.has(id):
			break  # its own ancestors are already in
		anc[id] = true


## Is a STRICT ancestor of (nside, ipix) in [param selves]?
static func _flight_has_ancestor(selves: Dictionary, nside: int, ipix: int) -> bool:
	var ns := nside
	var ip := ipix
	while ns > 1:
		ns >>= 1
		ip >>= 2
		if selves.has(_flight_id(ns, ip)):
			return true
	return false


## Draw the chunks of [param stale] as stand-ins, and those of them [param desired] wants again as ground.
func _mark_stand_ins(stale: Array[String], desired: Dictionary) -> void:
	for key: String in _stand_ins.keys():
		if desired.has(key) or not _active_chunks.has(key):
			if _active_chunks.has(key):
				_draw_as_stand_in(key, false)
			_stand_ins.erase(key)
	for key: String in stale:
		if not _stand_ins.has(key):
			_stand_ins[key] = true
			_draw_as_stand_in(key, true)
	if not _stand_ins.is_empty():
		STAND_IN_GROUND.follow_grounds()


## A stand-in is drawn whole with its ground, as stand-ins wear it (StandInGround): a biome's own material (the meadow's, a
## plain two-sided one) kept its underside over the player.
func _draw_as_stand_in(key: String, on: bool) -> void:
	var mi: MeshInstance3D = (_active_chunks[key] as Dictionary).get("mesh_instance") as MeshInstance3D
	if not is_instance_valid(mi) or mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return
	var ground := STAND_IN_GROUND.ground_of(mi)
	var worn := STAND_IN_GROUND.material_of(ground) if on else null
	for surface in mi.mesh.get_surface_count():
		if mi.mesh.surface_get_name(surface) == PlanetChunk.SEA_SURFACE:
			continue  # the level sea stays water: it is level, no coarser shape of it stands over the ground
		mi.set_surface_override_material(surface, worn)
	if not on and ground != mi.mesh.surface_get_material(0):
		mi.set_surface_override_material(0, ground)


## An instance uniform of a chunk, set on its ground and on its level sea alike (PlanetSea).
static func _set_chunk_param(mi: MeshInstance3D, param: StringName, value: Variant) -> void:
	mi.set_instance_shader_parameter(param, value)
	var sea := PlanetSea.of_chunk(mi)
	if sea != null:
		sea.set_instance_shader_parameter(param, value)


func _process(delta: float) -> void:
	if level_sea != null:
		level_sea.update(delta)


## Returns true when the area of chunk (nside, ipix) is FULLY covered by
## active finer chunks: every direct child is either active itself or
## (recursively) covered by its own children. Used by the desired-set diff to
## drop a stale coarse chunk the moment its finer replacements are all on
## screen — pipeline churn must not keep both surfaces stacked.
## [param max_depth] bounds the recursion (LOD split is 1 level at a time in
## practice; 4 covers any transient mixed state).
func _covered_by_active_descendants(nside: int, ipix: int, max_depth: int = 4) -> bool:
	if max_depth <= 0:
		return false
	var child_nside := nside * 2
	# No chunks exist finer than the quadtree's max depth — stop descending
	# (also keeps child ipix values inside int32 for HEALPix.child_pixels).
	if child_nside > _finest_drawn_nside():
		return false
	for child_ipix: int in HEALPix.child_pixels(ipix):
		if _active_chunks.has(_chunk_key_hp(child_nside, child_ipix)):
			continue
		if not _covered_by_active_descendants(child_nside, child_ipix, max_depth - 1):
			return false
	return true


## Returns true if any chunk in the async pipeline is a HEALPix descendant
## (finer subdivision) of [param key], so the active chunk should stay visible
## while its children are loading.  Key format: "hp_nN_pP".
func _has_pending_replacement(key: String) -> bool:
	var parts := key.split("_")
	if parts.size() < 3:
		return false
	var a_nside := int(parts[1].substr(1))  # "nN" -> N
	var a_ipix  := int(parts[2].substr(1))  # "pP" -> P

	# Check mesh_tasks
	for mk: String in _mesh_tasks:
		var ci: Dictionary = _mesh_tasks[mk].info
		if _hp_is_descendant(a_nside, a_ipix, ci.nside, ci.ipix):
			return true
	# Check backlog
	for ci: Dictionary in _mesh_task_backlog:
		if _hp_is_descendant(a_nside, a_ipix, ci.nside, ci.ipix):
			return true
	for lk: String in _cache_loads:
		var ci: Dictionary = _cache_loads[lk].info
		if _hp_is_descendant(a_nside, a_ipix, ci.nside, ci.ipix):
			return true
	# Check assemble_queue
	for item: Dictionary in _assemble_queue:
		var ci: Dictionary = item.info
		if _hp_is_descendant(a_nside, a_ipix, ci.nside, ci.ipix):
			return true
	# Check recipe_waiters
	for ek: String in _recipe_waiters:
		for ck: String in _recipe_waiters[ek]:
			var ci: Dictionary = _recipe_waiters[ek][ck]
			if _hp_is_descendant(a_nside, a_ipix, ci.nside, ci.ipix):
				return true
	return false


## Returns true if any chunk in the async pipeline is a HEALPix ANCESTOR
## (coarser subdivision) of [param key], so the active chunk should stay
## visible while its coarser replacement is still loading.
## Prevents holes when the player moves away and 4 fine children merge into 1.
func _has_pending_coarser(key: String) -> bool:
	var parts := key.split("_")
	if parts.size() < 3:
		return false
	var a_nside := int(parts[1].substr(1))
	var a_ipix  := int(parts[2].substr(1))

	# ci is an ancestor of (a_nside, a_ipix) when (a_nside, a_ipix) is a
	# descendant of ci — i.e. _hp_is_descendant(ci, a) is true.
	for mk: String in _mesh_tasks:
		var ci: Dictionary = _mesh_tasks[mk].info
		if _hp_is_descendant(ci.nside, ci.ipix, a_nside, a_ipix):
			return true
	for ci: Dictionary in _mesh_task_backlog:
		if _hp_is_descendant(ci.nside, ci.ipix, a_nside, a_ipix):
			return true
	for lk: String in _cache_loads:
		var ci: Dictionary = _cache_loads[lk].info
		if _hp_is_descendant(ci.nside, ci.ipix, a_nside, a_ipix):
			return true
	for item: Dictionary in _assemble_queue:
		var ci: Dictionary = item.info
		if _hp_is_descendant(ci.nside, ci.ipix, a_nside, a_ipix):
			return true
	for ek: String in _recipe_waiters:
		for ck: String in _recipe_waiters[ek]:
			var ci: Dictionary = _recipe_waiters[ek][ck]
			if _hp_is_descendant(ci.nside, ci.ipix, a_nside, a_ipix):
				return true
	return false


## Returns true if (b_nside, b_ipix) is a strict descendant of (a_nside, a_ipix)
## in HEALPix NESTED ordering.  In NESTED, each parent contains exactly 4
## children, so: parent(b) at nside a_nside == a_ipix iff
##   b_ipix >> (2 * log2(b_nside / a_nside)) == a_ipix.
static func _hp_is_descendant(a_nside: int, a_ipix: int, b_nside: int, b_ipix: int) -> bool:
	if b_nside <= a_nside:
		return false
	@warning_ignore("integer_division")
	var ratio: int = b_nside / a_nside
	# ratio must be a power of 2
	var shift := 0
	var r := ratio
	while r > 1:
		if r % 2 != 0:
			return false
		r /= 2
		shift += 2  # 2 bits per level in NESTED
	return (b_ipix >> shift) == a_ipix


# ------------------------------------------------------------------
# Async recipe pre-warming
# ------------------------------------------------------------------

## Queue a chunk for async generation.
## If the recipe heightmap is already cached, the mesh task is submitted
## immediately.  Otherwise the chunk is registered as a recipe waiter and
## won't be created until the recipe arrives.
## This replaces the old _try_create_or_defer which always created chunks
## synchronously with fallback heights.
func _try_create_or_defer(info: Dictionary) -> void:
	# Find the export-level pixel that covers this chunk.
	var runtime_nside: int = info.nside
	var runtime_ipix: int = info.ipix
	var epd_nside := planet_data.export_nside

	var export_ipix := runtime_ipix
	var cur_nside := runtime_nside

	# Walk UP the tree: chunk is finer than export → find ancestor pixel.
	while cur_nside > epd_nside:
		export_ipix = HEALPix.parent_pixel(export_ipix)
		cur_nside /= 2

	# Walk DOWN the tree: chunk is coarser than export → first descendant.
	while cur_nside < epd_nside:
		export_ipix = export_ipix * 4
		cur_nside *= 2

	var export_key := "hp_n%d_p%d" % [epd_nside, export_ipix]
	var chunk_center: Vector3 = info.center
	var cam_dist_sq: float = chunk_center.distance_squared_to(_last_local_cam)

	# ── File mode: per-chunk .r32 elevation tiles, no recipe pipeline ──
	# load_chunk_heightmap() lazily loads the exported tile (on the worker
	# thread for client meshes, on the calling thread for server collision)
	# while sampling heights, so we create the chunk directly instead of
	# waiting on a recipe-generation task.
	if planet_data.chunk_heightmaps_dir != "":
		if is_server:
			_create_chunk(info)
			return
		# Client: respect the mesh disk cache, otherwise mesh asynchronously. A chunk whose
		# line-bake regions are not merged yet waits for them in the mesh backlog: assembled from
		# the cache now, it would spawn none of its decks (their crossings come from the regions).
		var _tka := _perf_begin()
		var _lines_ready := planet_data.line_regions_ready(info.nside, info.ipix)
		_perf_end("adm:lines", _tka)
		if _arrival != null:
			ChunkArrival.step_cost(info, "lignes", _tka)
		if not _lines_ready:
			if _arrival != null:
				var _has_file := _chunk_cache != null \
						and _chunk_cache.has_mesh(info.key, info.lod, int(info.get("stitch", 0)))
				ChunkArrival.route(info, "lignes+fichier" if _has_file else "lignes")
			# Waits in the mesh backlog; once its regions are merged it is read from the cache if it can be
			# (_queue_mesh_task), not built: it used to be, file or not.
			info["_lines_waited"] = true
			_queue_mesh_task(info)
			return
		_tka = _perf_begin()
		var _from_cache := _request_cache_load(info)
		_perf_end("adm:cache", _tka)
		if _arrival != null:
			ChunkArrival.step_cost(info, "cache", _tka)
		if _from_cache:
			return
		_tka = _perf_begin()
		_queue_mesh_task(info)
		_perf_end("adm:mesh_task", _tka)
		if _arrival != null:
			ChunkArrival.step_cost(info, "tache", _tka)
		return

	if is_server:
		# Server: keep old immediate + rebuild behavior (no visual concern).
		if planet_data.is_chunk_cached(export_key):
			_create_chunk(info)
			return
		# Register waiter so _poll_pending_recipes can rebuild with real heights.
		if not _recipe_waiters.has(export_key):
			_recipe_waiters[export_key] = {}
		_recipe_waiters[export_key][info.key] = info
		# Create now with fallback heights (server needs collision ASAP).
		_create_chunk(info)
		_submit_recipe_if_needed(export_key, export_ipix, cam_dist_sq)
		return

	# ── Client: check disk cache first ──────────────────────────────
	if _request_cache_load(info):
		# Still trigger recipe generation for vegetation height sampling
		# (a failed read comes back through here without the cache).
		if not planet_data.is_chunk_cached(export_key):
			_submit_recipe_if_needed(export_key, export_ipix, cam_dist_sq)
		return

	# ── Client: fully async ─────────────────────────────────────────
	if planet_data.is_chunk_cached(export_key):
		# Recipe ready — submit mesh generation to WorkerThreadPool.
		_queue_mesh_task(info)
		return

	# Recipe not yet cached — register as a waiter.
	if not _recipe_waiters.has(export_key):
		_recipe_waiters[export_key] = {}
	_recipe_waiters[export_key][info.key] = info
	_submit_recipe_if_needed(export_key, export_ipix, cam_dist_sq)


## Does [param active], on screen, differ from [param wanted] in what its mesh is built with?
static func _quality_differs(active: Dictionary, wanted: Dictionary) -> bool:
	return int(active.lod) != int(wanted.lod) or int(active.get("stitch", 0)) != int(wanted.get("stitch", 0))


## Is every chunk of the last leaf set on screen, at any quality?
func _desired_all_active() -> bool:
	if _desired_cache.is_empty():
		return false
	for key: String in _desired_cache:
		if not _active_chunks.has(key):
			return false
	return true


## Hand the chunks the last LOD update asked for to the pipeline, best first, for at most [param budget_ms]:
## a frame always hands over at least one, so a long queue does drain, and none while ADMIT_MAX_UNASSEMBLED are
## between read and assembly. An entry is looked at again here: what it was queued for may have been served
## since, or no longer be wanted.
func _admit_pending(budget_ms: float = -1.0) -> void:
	if _admit_queue.is_empty():
		return
	if budget_ms < 0.0:
		budget_ms = _frame_budget_ms(ADMIT_BUDGET_MS)
	var budget_us := budget_ms * 1000.0
	var t0 := Time.get_ticks_usec()
	var done := 0
	while not _admit_queue.is_empty():
		if done > 0 and Time.get_ticks_usec() - t0 >= budget_us:
			return
		if _cache_loads.size() + _assemble_queue.size() >= ADMIT_MAX_UNASSEMBLED:
			return
		var key: String = _admit_queue.pop_back()
		var wanted: Dictionary = _desired_cache.get(key, {})
		if wanted.is_empty() or _cache_loads.has(key) or _mesh_tasks.has(key) or _backlog_keys.has(key):
			continue
		var active: Dictionary = _active_chunks.get(key, {})
		if not active.is_empty() and not _quality_differs(active, wanted):
			continue
		var info: Dictionary = wanted.duplicate()  # the pipeline writes into it (_swap)
		if not active.is_empty():
			info["_swap"] = true  # the old mesh stays on screen until the new quality is assembled
		if _arrival != null:
			ChunkArrival.stamp(info, "admit")
			var _t_adm := Time.get_ticks_usec()
			_try_create_or_defer(info)
			_arrival.admit_cost(Time.get_ticks_usec() - _t_adm, info)
		else:
			_try_create_or_defer(info)
		done += 1


## [param info] has just been assembled: note what it replaces, for _drain_retired. Below it, every
## chunk drawn there (it covers their area on its own). Above it, its ancestors: _drain_retired takes one
## only once finer chunks cover the whole of it. _active_desc_count says at once when there is nothing
## below, which is every chunk that did not replace finer ones.
func _note_replaced(info: Dictionary) -> void:
	if not _desired_cache.has(info.key):
		return
	var nside := int(info.nside)
	var ipix := int(info.ipix)
	if _active_desc_count.has((nside << 32) | ipix):
		_note_drawn_below(nside, ipix)
	while nside > 1:
		nside >>= 1
		ipix >>= 2
		var key := _chunk_key_hp(nside, ipix)
		if _active_chunks.has(key):
			_retired.append(key)


func _note_drawn_below(nside: int, ipix: int) -> void:
	var child_nside := nside * 2
	for child: int in HEALPix.child_pixels(ipix):
		var key := _chunk_key_hp(child_nside, child)
		if _active_chunks.has(key):
			_retired.append(key)
		if _active_desc_count.has((child_nside << 32) | child):
			_note_drawn_below(child_nside, child)


## Can a chunk noted by _note_replaced go? Not if the last LOD update still wants it; if it is what stands
## over the area, it must not leave a part of it uncovered: finer chunks all over it, or a wanted coarser
## one on screen above it.
func _replaced_now(key: String) -> bool:
	if not _active_chunks.has(key) or _desired_cache.has(key):
		return false
	var nside := _parse_nside_from_key(key)
	var ipix := _parse_ipix_from_key(key)
	if nside <= 0 or ipix < 0:
		return false
	if _covered_by_active_descendants(nside, ipix):
		return true
	while nside > 1:
		nside >>= 1
		ipix >>= 2
		var above := _chunk_key_hp(nside, ipix)
		if _active_chunks.has(above) and _desired_cache.has(above):
			return true
	return false


## Take the chunks found replaced off screen, for at most RETIRE_BUDGET_MS and at least one. Looked at
## again here: an ancestor is noted by each of its children, and goes only with the last.
## Does this chunk appear where a coarser one of its ancestors is on screen? Then it starts on that shape.
## Not a chunk that only changes quality (the same key on screen), nor one appearing over nothing.
func _lod_morph_starts(info: Dictionary) -> bool:
	if not planet_data.lod_morph or _active_chunks.has(info.key):
		return false
	if (info.center as Vector3).distance_to(_last_local_cam) < LOD_MORPH_NEAR_M:
		return false
	var nside := int(info.nside) >> 1
	var ipix := int(info.ipix) >> 2
	while nside >= 1:
		if _active_chunks.has(_chunk_key_hp(nside, ipix)):
			return true
		nside >>= 1
		ipix >>= 2
	return false


## Is the ground on screen where this chunk comes a coarser one, that draws no great block (PlateauBlocks)?
func _over_ground_without_blocks(info: Dictionary) -> bool:
	var nside := int(info.nside) >> 1
	var ipix := int(info.ipix) >> 2
	while nside >= 1:
		var on: Dictionary = _active_chunks.get(_chunk_key_hp(nside, ipix), {})
		var mi: Variant = on.get("mesh_instance")
		if is_instance_valid(mi):
			return (mi as Node).get_node_or_null("PlateauBlocks") == null
		nside >>= 1
		ipix >>= 2
	return false


## [edges, start]: the STITCH_* edges of this chunk that may move while it eases, and when its ease starts (ms).
## An edge moves unless the same-level neighbour across it is on screen and settled: that one keeps its border,
## and a border moving against it would open the seam. A neighbour easing too gives its start, so the two
## borders move together; siblings of one split come in on consecutive frames. An edge against a coarser chunk
## is stitched (PlanetChunk) and its odd vertices already sit on the coarse chord.
func _lod_morph_edges(info: Dictionary) -> Array:
	var nside := int(info.nside)
	var neighbours: Dictionary = HEALPix.get_neighbors_nest(nside, int(info.ipix))
	var mask := 0
	var start := Time.get_ticks_msec()
	for i in EDGE_SIDES.size():
		var nip: int = neighbours[EDGE_SIDES[i]]
		if nip < 0:
			continue
		var other := _chunk_key_hp(nside, nip)
		if _morphing.has(other):
			start = mini(start, int(_morphing[other]))
			mask |= EDGE_BITS[i]
		elif not _active_chunks.has(other):
			mask |= EDGE_BITS[i]
	return [mask, start]


## A LOD morph uniform of a chunk, set on its ground and on a canyon chunk's shadow twin alike (_canyon_shadow_twin).
static func _set_morph_param(mi: MeshInstance3D, param: StringName, value: Variant) -> void:
	_set_chunk_param(mi, param, value)
	if mi.has_meta(&"canyon_shadow"):
		var twin: Variant = mi.get_meta(&"canyon_shadow")
		if is_instance_valid(twin):
			(twin as MeshInstance3D).set_instance_shader_parameter(param, value)


## A canyon's refined chunk (PlanetChunk: mesh meta "canyon_refined") casts its shadow through a twin of the same mesh
## with a plain shader (canyon_shadow.gdshader), SHADOWS_ONLY, while the chunk itself casts none: the same triangles
## (so the same shadows) without the terrain shader in every shadow cascade — the refined chunks' shadows were 13 ms
## of the frame on the rim and 35 ms on the floor (RTX 4080), about 1 ms through their twins. Only canyon chunks: every
## other chunk of every body casts as it always did. Kept in mi's meta "canyon_shadow".
func _canyon_shadow_twin(mi: MeshInstance3D, mesh: ArrayMesh) -> void:
	if not bool(mesh.get_meta("canyon_refined", false)):
		return
	var twin := MeshInstance3D.new()
	twin.name = "canyon_shadow"
	twin.mesh = mesh
	twin.material_override = CANYON_BLOCKS.shadow_material()
	twin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	twin.layers = mi.layers
	for p: StringName in [&"lod_morph", &"lod_morph_edges"]:
		var v: Variant = mi.get_instance_shader_parameter(p)
		if v != null:
			twin.set_instance_shader_parameter(p, v)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.add_child(twin)
	mi.set_meta(&"canyon_shadow", twin)


## What a chunk's shader is told of what lights it (chunk_sunlight).
func _sunlight() -> Vector2:
	return Vector2(1.0, 1.0) if _chunks_on_celestial else Vector2(_sun_taken, 1.0 - _sun_taken)


## From the star's light its ground emits to Godot's sun, or back, over SUNLIGHT_MS.
func _ease_sunlight() -> void:
	var now := Time.get_ticks_msec()
	var step := minf(now - _sun_eased_at, 100.0) / SUNLIGHT_MS
	_sun_eased_at = now
	if _chunks_on_celestial or _sun_taken == (0.0 if _leaving_sun else 1.0):
		return
	_sun_taken = clampf(_sun_taken + (-step if _leaving_sun else step), 0.0, 1.0)
	for info: Dictionary in _active_chunks.values():
		var mi: Variant = info.get("mesh_instance")
		if is_instance_valid(mi):
			(mi as MeshInstance3D).set_instance_shader_parameter("chunk_sunlight", _sunlight())


## Every easing chunk one step on: smoothstep from 1 to 0 over LOD_MORPH_MS.
func _advance_morphs() -> void:
	if _morphing.is_empty():
		return
	var now := Time.get_ticks_msec()
	for key: String in _morphing.keys():
		var info: Dictionary = _active_chunks.get(key, {})
		var mi: MeshInstance3D = info.get("mesh_instance")
		if mi == null:
			_morphing.erase(key)
			continue
		var t := clampf(float(now - int(_morphing[key])) / LOD_MORPH_MS, 0.0, 1.0)
		_set_morph_param(mi, &"lod_morph", 1.0 - t * t * (3.0 - 2.0 * t))
		if t >= 1.0:
			_morphing.erase(key)


func _drain_retired() -> void:
	if _retired.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	var removed := 0
	while not _retired.is_empty():
		if removed > 0 and Time.get_ticks_usec() - t0 >= RETIRE_BUDGET_MS * 1000.0:
			return
		var key: String = _retired.pop_back()
		if _replaced_now(key):
			_remove_chunk(key)
			removed += 1


## May a mesh built with the ground laid at run time [param have] (its RUNTIME_GROUND_META) stand for a chunk
## whose ground is [param now] (PlanetData.runtime_ground_of_chunk)? Yes while every element known now is in it
## with the same signature, and none it has is known elsewhere (moved away) or went away this session
## (_runtime_ground_gone). One it has and this session never heard of -- a building not received yet, out of
## reach -- is no reason to rebuild: that is the file to draw when the building comes.
##
## A pad listed in both with the same place and shape but another level (PlanetData.pad_ground_sig) stands too
## while the file holds pads this session has not received: the level comes from the pads around it
## (PadLevels), and the file was built knowing more of them -- a village's chunk on screen was rebuilt for every
## pad of the village arriving, then again (2026-12-04 flight: 17 pads in the mesh, 7 received). Once they
## are all here, the level must match.
func _runtime_ground_fits(have: Dictionary, now: Dictionary) -> bool:
	var unheard := -1  # does [param have] hold a pad this session never heard of? Worked out once, if asked.
	for id: String in now:
		var h := str(have.get(id, ""))
		var n := str(now[id])
		if h == n:
			continue
		if h != "" and id.begins_with("pad:") and h.get_slice("/", 0) == n.get_slice("/", 0):
			if unheard < 0:
				unheard = 1 if _holds_unheard_pad(have, now) else 0
			if unheard == 1:
				continue
		return false
	# Every id of [param now] is in [param have]: only a longer list holds others.
	if have.size() > now.size():
		for id: String in have:
			if not now.has(id) and (_runtime_ground_gone.has(id) or _runtime_ground_known(id)):
				return false
	return true


## Does [param have] list a pad that [param now] does not, and that this session never heard of (not registered
## anywhere, not gone)?
func _holds_unheard_pad(have: Dictionary, now: Dictionary) -> bool:
	for id: String in have:
		if id.begins_with("pad:") and not now.has(id) and not _runtime_ground_gone.has(id) \
				and not _runtime_ground_known(id):
			return true
	return false


## Is the ground laid at run time listed under [param id] (PlanetData.runtime_ground_of_chunk) registered now,
## wherever it stands?
func _runtime_ground_known(id: String) -> bool:
	if planet_data == null:
		return false
	var at := id.find(":")
	var what := id.substr(at + 1)
	match id.substr(0, at):
		"pad":
			return planet_data.has_pad(what)
		"bed":
			return planet_data.has_village_bed(what)
		"vroads":
			return not planet_data.village_roads_of(what).is_empty()
		"poi":
			return _poi_zones.has(what)
		"cave":
			return _runtime_cave_sigs.has(what)
	return false


## What keeps a mesh built with [param have] from standing for [param now] (_runtime_ground_fits), at most
## [param limit] ids: "id file=<sig|absent> now=<sig|absent>". For the [RuntimeGround] lines (ChunkArrival on):
## a pad absent from the file is a file built before it came (it heals once rebuilt), a signature that
## differs for the same pad from one session to the next would be a bug.
func _runtime_ground_diff(have: Dictionary, now: Dictionary, limit: int = 3) -> String:
	var out := PackedStringArray()
	for id: String in now:
		if str(have.get(id, "")) != str(now[id]):
			out.append("%s file=%s now=%s" % [id, str(have.get(id, "absent")), str(now[id])])
			if out.size() >= limit:
				return ", ".join(out)
	for id: String in have:
		if not now.has(id) and (_runtime_ground_gone.has(id) or _runtime_ground_known(id)):
			out.append("%s file=%s now=%s" % [id, str(have[id]),
					"gone" if _runtime_ground_gone.has(id) else "elsewhere"])
			if out.size() >= limit:
				break
	return ", ".join(out)


## Print why a cached or built mesh of [param info] does not fit the ground laid at run time now, the first
## RUNTIME_GROUND_DIFF_LINES times in a session (ChunkArrival on).
func _say_runtime_ground_diff(info: Dictionary, where: String, have: Dictionary, now: Dictionary) -> void:
	if _arrival == null or _runtime_ground_diff_lines >= RUNTIME_GROUND_DIFF_LINES:
		return
	_runtime_ground_diff_lines += 1
	print("[RuntimeGround] %s %s lod%d st%d (%d in the mesh, %d now): %s" % [where, str(info.key),
			int(info.get("lod", -1)), int(info.get("stitch", 0)), have.size(), now.size(),
			_runtime_ground_diff(have, now)])


## Note that the ground laid at run time listed under [param id] went away (see _runtime_ground_gone).
func _runtime_ground_went(id: String) -> void:
	_runtime_ground_gone[id] = true


## Is this disk-cache read for a chunk or a quality the last LOD update no longer wants? Dropping it
## costs nothing, the file is still there: only built meshes are worth assembling whatever happens.
func _read_went_stale(info: Dictionary) -> bool:
	if not info.get("_from_disk_cache", false):
		return false
	var wanted: Dictionary = _desired_cache.get(info.key, {})
	if wanted.is_empty():
		return true
	# A stand-in file (_stand_in_stitch) was read for the stitch asked, not for the one it carries.
	return int(info.lod) != int(wanted.lod) \
			or int(info.get("_stitch_asked", info.get("stitch", 0))) != int(wanted.get("stitch", 0))


## Sanity-check cached chunk geometry against the live analytic surface.
## A chunk baked while the per-chunk .r32 elevation tiles were unreadable was
## built from the flat equirect fallback — its surface sits kilometres away
## from the real one (the tarsis_3 "3-6 km" bug). The cache version hash can't
## capture that failure, so validate at LOAD time: reconstruct one vertex's
## planet-local radial distance and compare it to the crack-aware surface in
## that direction. Tolerance is generous (cracks are ~200 m deep; the failure
## mode is 3000-6000 m), so legitimate geometry never trips it.
## [param first_vertex] is a vertex in chunk-local space, [param origin] the
## chunk origin in planet-local space (mesh: info.center / collision:
## _chunk_collision_origin).
## [param sample_nside] is the pyramid level this chunk baked its heights from
## (PlanetData.sample_nside_for(hp_nside)); the live surface is sampled at the
## same level so a coarse chunk isn't compared against the finest tile.
func _cached_geom_valid(first_vertex: Vector3, origin: Vector3, key: String,
		sample_nside: int = -1, vtx_spacing_m: float = 0.0) -> bool:
	var p := origin + first_vertex
	var r := p.length()
	if r <= 0.0:
		return false
	var surf: float = planet_data.crack_aware_surface_dist(p / r, sample_nside, vtx_spacing_m)
	if absf(r - surf) <= _CACHE_GEOM_TOLERANCE_M:
		return true
	print("[PlanetTerrain] cache STALE for '%s': cached radial=%.0fm vs live surface=%.0fm — discarding, will regenerate" % [
		key, r, surf])
	return false


## Mesh variant of _cached_geom_valid: pulls the first vertex out of the mesh.
func _cached_mesh_valid(mesh: ArrayMesh, info: Dictionary) -> bool:
	var v0: Variant = ChunkDiskCache.first_vertex(mesh)
	if v0 == null:
		return false
	var _ns: int = info.get("nside", 0)
	var _res: int = planet_data.get_resolution_for_lod(info.get("lod", 0), _ns)
	var _pitch := 0.0
	if _ns > 0 and _res > 0:
		_pitch = HEALPix.pixel_side_length(_ns, planet_data.radius) / float(_res)
	return _cached_geom_valid(v0 as Vector3, info.center, info.key,
			planet_data.sample_nside_for(_ns), _pitch)


## Collision variant of _cached_geom_valid: pulls the first face vertex.
func _cached_shape_valid(shape: ConcavePolygonShape3D, nside: int, ipix: int, key: String) -> bool:
	var faces := shape.get_faces()
	if faces.is_empty():
		return false
	var _pitch := 0.0
	var _cres := planet_data.collision_col_res_for(nside)
	if nside > 0 and _cres > 0:
		_pitch = HEALPix.pixel_side_length(nside, planet_data.radius) / float(_cres)
	return _cached_geom_valid(Vector3(faces[0]), _chunk_collision_origin(nside, ipix), key,
			planet_data.sample_nside_for(nside), _pitch)


## Submit a recipe task if one isn't already in-flight or deferred.
## [param min_dist_sq] is the squared distance from the camera to the nearest
## chunk that needs this recipe — used to prioritize the deferred queue so
## nearby terrain loads before distant chunks.
func _submit_recipe_if_needed(export_key: String, export_ipix: int,
		min_dist_sq: float = INF) -> void:
	if _pending_recipes.has(export_key):
		return  # already in-flight
	if _pending_recipes.size() < MAX_CONCURRENT_RECIPES:
		_submit_recipe_task(export_key, export_ipix)
	else:
		if _deferred_recipe_queue.has(export_key):
			# Update distance if this chunk is closer.
			var existing: Dictionary = _deferred_recipe_queue[export_key]
			existing["min_dist_sq"] = minf(existing.get("min_dist_sq", INF), min_dist_sq)
		else:
			_deferred_recipe_queue[export_key] = {
				"export_ipix": export_ipix,
				"min_dist_sq": min_dist_sq,
			}


## Submit a single recipe generation task to the WorkerThreadPool.
## Strategy: pre-load the recipe data (file I/O, ~2 ms) synchronously on
## the main thread, then submit ONLY the CPU-heavy
## [method ChunkRecipeGenerator.generate_heightmap] call to the thread pool.
## Because generate_heightmap is a static func it acquires no GDScript object
## lock, so all MAX_CONCURRENT_RECIPES tasks truly run in parallel.
## Without this split, calling pd._load_recipe_heightmap() from the lambda
## would acquire pd's GDScript instance lock and serialize every task.
func _submit_recipe_task(export_key: String, export_ipix: int) -> void:
	var pending_entry := {
		"task_id": -1,
		"result": null as Variant,
		"done": false,
		"export_key": export_key,
		"export_ipix": export_ipix,
	}
	_pending_recipes[export_key] = pending_entry

	# ── Fast sync part (main thread): load recipe dict + merge craters ──
	var preloaded := planet_data._load_recipe_data_sync(export_ipix, export_key)
	if preloaded.is_empty():
		pending_entry["result"] = [null, []]
		pending_entry["done"] = true
		pending_entry["task_id"] = 0
		return

	# Capture scalars so the lambda holds no reference to planet_data.
	var recipe_data: Dictionary = preloaded["recipe"]
	var fmt: String = preloaded["format"]
	var file_size: int = preloaded["size"]
	var resolution: int = planet_data._recipe_resolution
	var planet_radius: float = planet_data.radius
	var elev_min: float = planet_data.height_offset
	var elev_range: float = planet_data.max_height

	# ── Slow async part (worker thread): pure CPU — no object lock ──
	var task_id := PerfTasks.add_task("terrain:recipe",
		func():
			var t0 := Time.get_ticks_usec()
			var gen_result := ChunkRecipeGenerator.generate_heightmap(
				recipe_data, resolution, planet_radius, elev_min, elev_range)
			var t_generate := Time.get_ticks_usec() - t0
			if t_generate > 500_000:
				print("[RecipeTiming] %s [%s]: generate=%.1fms  file_size=%d" % [
					export_key, fmt, t_generate / 1000.0, file_size])
			var populate_zones := ChunkRecipeGenerator.get_populate_zones(recipe_data)
			var linear_feats: Array = recipe_data.get("linear_features", [])
			var radial_feats: Array = recipe_data.get("radial_features", [])
			var result: Array
			if gen_result.size() >= 2:
				result = [gen_result[0], gen_result[1], populate_zones, linear_feats, radial_feats]
			else:
				result = [gen_result[0] if gen_result.size() > 0 else null, [], populate_zones, linear_feats, radial_feats]
			pending_entry["result"] = result
			pending_entry["done"] = true
	)
	pending_entry["task_id"] = task_id


## Poll all pending recipe tasks.  On completion: stores the Image via the
## thread-safe store_chunk_image() accessor, then promotes waiting chunks:
##   Client → queues mesh generation (WorkerThreadPool).
##   Server → synchronous remove+recreate with correct heights.
func _poll_pending_recipes() -> void:
	if _pending_recipes.is_empty() and _deferred_recipe_queue.is_empty():
		return

	var completed_keys: Array[String] = []
	for export_key: String in _pending_recipes:
		var entry: Dictionary = _pending_recipes[export_key]
		var task_id: int = entry.task_id
		if task_id < 0 or not entry.get("done", false):
			continue

		# 0: answered without a task. A real one sets `done` as its last line, before it returns: taken on the
		# next poll, once it can be waited for -- dropped now, nothing ever released it.
		if task_id > 0:
			if not WorkerThreadPool.is_task_completed(task_id):
				continue
			PerfTasks.wait(task_id, "planet_terrain")
		completed_keys.append(export_key)

		var result: Array = entry.get("result", [null, []]) as Array
		var img: Image = result[0] as Image if result.size() > 0 else null
		var craters: Array = result[1] if result.size() > 1 else []
		var populate_zones: Array = result[2] if result.size() > 2 else []
		var linear_feats: Array = result[3] if result.size() > 3 else []
		var radial_feats: Array = result[4] if result.size() > 4 else []

		if img != null:
			print("[PlanetTerrain] recipe '%s' ready (%dx%d)" % [
				export_key, img.get_width(), img.get_height()])
			planet_data.store_chunk_image(export_key, img, craters,
				populate_zones, linear_feats, radial_feats)
		else:
			push_warning("[PlanetTerrain] recipe '%s' returned null — chunks will retry" % export_key)

		# Promote waiting chunks now that their heightmap is available.
		if _recipe_waiters.has(export_key):
			for ck: String in _recipe_waiters[export_key]:
				var ci: Dictionary = _recipe_waiters[export_key][ck]
				if is_server:
					# Server: rebuild with real heights synchronously.
					if _active_chunks.has(ci.key):
						_remove_chunk(ci.key)
					if img != null:
						_create_chunk(ci)
				else:
					# Client: queue background mesh generation.
					if img != null:
						_queue_mesh_task(ci)
					# If img is null, ci is not in _active_chunks and will be
					# retried by _update_terrain on the next cycle.
			_recipe_waiters.erase(export_key)

	for k in completed_keys:
		_pending_recipes.erase(k)

	# Submit deferred recipes now that slots freed up — nearest first.
	if not _deferred_recipe_queue.is_empty():
		var _dk_sorted := _deferred_recipe_queue.keys()
		_dk_sorted.sort_custom(func(a: String, b: String) -> bool:
			return _deferred_recipe_queue[a].get("min_dist_sq", INF) < _deferred_recipe_queue[b].get("min_dist_sq", INF))
		var submitted: Array[String] = []
		for dk: String in _dk_sorted:
			if _pending_recipes.size() >= MAX_CONCURRENT_RECIPES:
				break
			var deferred: Dictionary = _deferred_recipe_queue[dk]
			if planet_data.is_chunk_cached(dk):
				# Recipe sneaked in via another path — promote waiters immediately.
				if _recipe_waiters.has(dk):
					for ck: String in _recipe_waiters[dk]:
						var ci: Dictionary = _recipe_waiters[dk][ck]
						if is_server:
							if _active_chunks.has(ci.key):
								_remove_chunk(ci.key)
							_create_chunk(ci)
						else:
							_queue_mesh_task(ci)
					_recipe_waiters.erase(dk)
				submitted.append(dk)
				continue
			_submit_recipe_task(dk, deferred.export_ipix)
			submitted.append(dk)
		for dk2 in submitted:
			_deferred_recipe_queue.erase(dk2)


# ------------------------------------------------------------------
# Async mesh generation (client only)
# ------------------------------------------------------------------

## For ChunkArrival's report: a callable telling where a wanted chunk waits. The queues that are arrays are
## indexed once here (a report every 10 s), not walked for each key.
func _arrival_locator() -> Callable:
	var admit := {}
	for k: String in _admit_queue:
		admit[k] = true
	var asm := {}
	for item: Dictionary in _assemble_queue:
		asm[item.info.key] = true
	var backlog := {}
	for item: Dictionary in _mesh_task_backlog:
		backlog[item.key] = str(item.get("_ca_wait", "?"))
	return func(key: String) -> String:
		if _cache_loads.has(key):
			return "lecture"
		if _mesh_tasks.has(key):
			return "construction"
		if asm.has(key):
			return "assemblage"
		if backlog.has(key):
			return "file:" + str(backlog[key])
		if admit.has(key):
			return "admission"
		for ek: String in _recipe_waiters:
			if (_recipe_waiters[ek] as Dictionary).has(key):
				return "recette"
		if _backlog_keys.has(key):
			return "file:clé_seule"
		var active: Dictionary = _active_chunks.get(key, {})
		if not active.is_empty():
			var want: Dictionary = _desired_cache.get(key, {})
			if want.is_empty() or not _quality_differs(active, want):
				return ChunkArrival.DRAWN
			return "affiché:lod%d/st%d,voulu:lod%d/st%d" % [int(active.lod), int(active.get("stitch", 0)),
					int(want.get("lod", -1)), int(want.get("stitch", 0))]
		return "ailleurs"


## For ChunkArrival: why [param info] has no cache file. Excluded from the cache (never written), or a file
## for the same chunk at another stitch mask or another LOD (the cache keys on all three: crossing the same
## ground on another line or at another height misses it), or never built here. Up to 16 + 5 file tests, on
## a miss and with the probe on only.
func _arrival_miss_kind(info: Dictionary) -> String:
	var excluded := planet_data.chunk_cache_ineligible_reason(info.nside, info.ipix, true)
	if excluded != "":
		return "exclu:" + excluded
	var lod := int(info.lod)
	var st := int(info.get("stitch", 0))
	for other in STITCH_MASKS:
		if other != st and _chunk_cache.has_mesh(info.key, lod, other):
			return "autre_stitch"
	# The other LODs at the common masks only: all 16 of each made a miss cost ~3 ms of admission (96 file tests)
	# on a cold cache, 2026-12-04.
	for other_lod in 5:
		if other_lod == lod:
			continue
		for other in [0, st]:
			if _chunk_cache.has_mesh(info.key, other_lod, other):
				return "autre_lod"
	return "jamais_construit"


## A stitch mask with a cache file for [param info] at its LOD when there is none at its own, -1 when there is
## none at all or none may stand in. The cache keys on the chunk, its LOD AND its stitch mask (which edges
## meet a coarser neighbour), and that mask follows the LOD rings around the camera: flying over the same
## ground on another line or at another height asks for other masks, and known ground was rebuilt chunk after
## chunk, 5-16 s each behind the mesh slots (2026-12-04 flight over tarsis_3 at 8.8 km: hp_n2048_p13435021 had
## its st6 file, the pass asked st4). A file of another mask is the same ground with other seams: drawn at
## once, it may leave a hairline at an edge until the right mask, queued as a swap by the next LOD update
## (_quality_differs), replaces it. Never over a chunk already on screen (a swap): what is there stays until
## the right one is ready. The mask sharing the most edges with the one asked for is preferred.
func _stand_in_stitch(info: Dictionary) -> int:
	if info.get("_swap", false) or _active_chunks.has(info.key):
		return -1
	var st := int(info.get("stitch", 0))
	var best := -1
	var best_shared := -1
	for other in STITCH_MASKS:
		if other == st or not _chunk_cache.has_mesh(info.key, info.lod, other):
			continue
		var shared := 4 - _bit_count(other ^ st)
		if shared > best_shared:
			best = other
			best_shared = shared
	return best


static func _bit_count(v: int) -> int:
	var n := 0
	while v != 0:
		n += v & 1
		v >>= 1
	return n


## Start reading the cached mesh of [param info] on ResourceLoader's threads;
## false when there is none to read (build it). [method _poll_cache_loads]
## takes the result to the assembly queue, or back to [method
## _try_create_or_defer] without the cache when the file is unusable.
func _request_cache_load(info: Dictionary) -> bool:
	if _chunk_cache == null or info.get("_skip_disk_cache", false):
		if _arrival != null:
			ChunkArrival.route(info, ("rejeté" + str(info.get("_skip_why", ""))) \
					if info.get("_skip_disk_cache", false) else "sans_cache")
		return false
	if _cache_loads.has(info.key):
		return true
	var st: int = int(info.get("stitch", 0))
	var read_st := st
	if not _chunk_cache.has_mesh(info.key, info.lod, st):
		var _tks := _perf_begin()
		read_st = _stand_in_stitch(info)
		_perf_end("adm:stand_in", _tks)
		if read_st < 0:
			if st != 0 and _chunk_cache.has_mesh(info.key, info.lod, 0):
				_stat_cache_other_stitch += 1
			else:
				_stat_cache_absent += 1
			if _arrival != null:
				ChunkArrival.route(info, _arrival_miss_kind(info))
			return false
	var _tki := _perf_begin()
	if _arrival != null:
		var _why := planet_data.chunk_cache_ineligible_reason(info.nside, info.ipix, true)
		_perf_end("adm:ineligible", _tki)
		if _why != "":
			_stat_cache_ineligible += 1
			ChunkArrival.route(info, "exclu:" + _why)
			return false
	elif planet_data.chunk_cache_ineligible(info.nside, info.ipix, true):
		_perf_end("adm:ineligible", _tki)
		_stat_cache_ineligible += 1
		return false
	else:
		_perf_end("adm:ineligible", _tki)
	var _tkc := _perf_begin()
	var path := _chunk_cache.mesh_path(info.key, info.lod, read_st)
	var err := LaneLoader.request(path, ResourceLoader.CACHE_MODE_IGNORE)
	_perf_end("steps:cache_load", _tkc)
	if err != OK:
		return false
	if read_st != st:
		# Drawn with the seams of the file; the stitch asked for is kept for what compares it with the LOD
		# update (_read_went_stale), which queues the right one as a swap once this one is on screen.
		info["_stitch_asked"] = st
		info["stitch"] = read_st
		_stat_cache_stand_in += 1
	if _arrival != null:
		ChunkArrival.route(info, "cache" if read_st == st else "cache:autre_stitch")
		ChunkArrival.stamp(info, "read0")
	_cache_loads[info.key] = {"info": info, "path": path}
	_warm_modifier_tile(info)
	return true


## Hand the finished disk-cache reads over: a valid mesh to the assembly
## queue, anything else back to the builder.
##
## One walk in request order — the loading threads finish them roughly in
## that order — under ONE budget for the status checks and the takes together.
## A first version scanned every read in flight, then took what was done under
## a budget: the reads it left loaded piled up, the scan grew with them, and a
## fast flight over known ground spent 600 ms/s here (72 fps, 2026-10-02). What
## the walk does not reach waits for the next frame.
func _poll_cache_loads() -> void:
	if _cache_loads.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	var taken := 0
	# A snapshot: a take erases its entry.
	for key: String in _cache_loads.keys():
		if taken > 0 and (Time.get_ticks_usec() - t0) >= CACHE_POLL_BUDGET_MS * 1000.0:
			break
		if LaneLoader.status(_cache_loads[key].path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		taken += 1
		var entry: Dictionary = _cache_loads[key]
		_cache_loads.erase(key)
		var info: Dictionary = entry.info
		if _arrival != null:
			ChunkArrival.stamp(info, "read1")
		var mesh: ArrayMesh = null
		mesh = LaneLoader.take(entry.path) as ArrayMesh
		# Built without a pad, a village or a cave this session knows of there (or with one that went away):
		# the file is sound, it is the ground that moved. Built again, and written over.
		var _rg_have: Dictionary = mesh.get_meta(RUNTIME_GROUND_META, {}) if mesh != null else {}
		var _rg_now: Dictionary = planet_data.runtime_ground_of_chunk(info.nside, info.ipix) if mesh != null else {}
		if mesh != null and not _runtime_ground_fits(_rg_have, _rg_now):
			_say_runtime_ground_diff(info, "file", _rg_have, _rg_now)
			_stat_cache_ground_moved += 1
			info["_skip_disk_cache"] = true
			info["_skip_why"] = ":sol_réseau"
			if info.has("_stitch_asked"):
				info["stitch"] = info["_stitch_asked"]
				info.erase("_stitch_asked")
			_try_create_or_defer(info)
			continue
		# A file found good once, or published from a good tile, is not checked again (ChunkDiskCache.trust).
		if mesh != null and (_chunk_cache.is_trusted(entry.path) or _cached_mesh_valid(mesh, info)):
			_chunk_cache.trust(entry.path)
			_chunk_cache.cache_hits += 1
			info["_from_disk_cache"] = true
			_queue_assembly(info, mesh)
		else:
			_chunk_cache.distrust(entry.path)
			_stat_cache_rejected += 1
			info["_skip_disk_cache"] = true
			# A stand-in file rejected: the chunk is built with the stitch it was asked with.
			if info.has("_stitch_asked"):
				info["stitch"] = info["_stitch_asked"]
				info.erase("_stitch_asked")
			_try_create_or_defer(info)
	_chunk_cache.save_trusted()


## Submit a mesh generation task to WorkerThreadPool for [param info].
## When the task completes, the resulting ArrayMesh is placed in
## _assemble_queue for assembly on the main thread.
func _queue_mesh_task(info: Dictionary) -> void:
	var key: String = info.key
	# Avoid duplicates.
	if _mesh_tasks.has(key):
		return
	for item in _assemble_queue:
		if item.info.key == key:
			return

	# Its line-bake regions (LineBake): its rails, bed and decks read their exact knots. Asked ONCE here: asked
	# again below, a merge published in between (poll_line_merge) built a chunk sent here to wait for them.
	var lines_ready := planet_data.line_regions_ready(info.nside, info.ipix)
	# Sent here to wait for its line-bake regions (_try_create_or_defer): once they are merged its cache file is as
	# good as a build, and reading it needs no mesh slot.
	if lines_ready and info.get("_lines_waited", false):
		info.erase("_lines_waited")
		if _request_cache_load(info):
			return

	var lane := _mesh_lane_for(info)
	if lane == "":
		# Backlog — kept in service order (_queue_insert), served by _drain_backlog.
		if _arrival != null:
			info["_ca_wait"] = "voie_lointaine" if _is_far_mesh(info) else "slots"
		_backlog_push(info)
		return

	var _tkr := _perf_begin()
	# Streaming : une tâche mesh ne peut pas attendre une socket, donc le chunk repart au
	# backlog tant que ses tuiles manquent. Sans source distante, toujours true.
	var tiles_ready := TileResidency.request_chunk_tiles(planet_data, info.nside, info.ipix,
			int(info.get("stitch", 0)) != 0, true)
	_perf_end("asm:tiles", _tkr)
	if not tiles_ready or not lines_ready:
		if _arrival != null:
			info["_ca_wait"] = "tuiles" if not tiles_ready else "lignes"
		_backlog_push(info)  # never twice the same chunk waiting
		_stat_tile_waits += 1
		return

	var lod: int = info.lod
	var res := planet_data.get_resolution_for_lod(lod, info.nside)
	var chunk_center: Vector3 = info.center
	var pd := planet_data
	var nside: int = info.nside
	var ipix: int = info.ipix

	# result_ref[0] will be set to the ArrayMesh (or null on failure),
	# result_ref[1] to the unpublished disk-cache copy (see _publish_cache_write),
	# result_ref[2] to the Thread that writes it, started by the task as it ends.
	var result_ref: Array = [null, "", null]
	var cache := _chunk_cache
	# Découpage par phase du coût de génération (phase 0 de PLANET_CHUNK_STREAMING).
	# Un Dictionary PAR TÂCHE : seul le thread de cette tâche y écrit, et le thread
	# principal ne le lit qu'après is_task_completed(). Aucun verrou nécessaire.
	var prof: Dictionary = {}
	info["grade_gen"] = _grade_generation
	info["pad_gen"] = _pad_generation
	# What the build will read of the ground laid at run time, taken BEFORE it: one that comes during the build
	# is then missing from the list, never listed without being built in (the assembly drops such a mesh).
	var runtime_ground := planet_data.runtime_ground_of_chunk(nside, ipix)
	if _arrival != null:
		ChunkArrival.stamp(info, "task0")
	var task_entry := {
		"task_id": -1,
		"result_ref": result_ref,
		"info": info,
		"prof": prof,
		"t0": Time.get_ticks_usec(),
		"lane": lane,
	}
	_mesh_tasks[key] = task_entry
	if not _mesh_task_terrains.has(self):
		_mesh_task_terrains.append(self)

	var stitch: int = int(info.get("stitch", 0))
	var task_id := PerfTasks.add_task("terrain:mesh",
		func():
			var began := Time.get_ticks_usec()
			var mesh: ArrayMesh = PlanetChunk.generate_mesh_healpix(
				pd, nside, ipix, res, chunk_center, prof, stitch)
			var build_ms := (Time.get_ticks_usec() - began) / 1000.0
			if mesh != null:
				mesh.set_meta(RUNTIME_GROUND_META, runtime_ground)
			# Its rail modules too, here rather than in the assembly (RailwayTrack.RAILS_META).
			if lod <= RailwaySettings.RAIL_MAX_LOD and pd.has_railways():
				RailwayTrack.stamp_rails(mesh, pd, nside, ipix, chunk_center, lod)
			result_ref[0] = mesh
			# The cache write before the mesh is handed over: once assembled,
			# _split_road_surfaces edits it. On its own thread, not this worker:
			# it reads the mesh back (PerfTasks.start_thread).
			if cache != null and build_ms >= CACHE_FROM_BUILD_MS and _persistable(mesh):
				result_ref[2] = PerfTasks.start_thread("terrain:mesh_save", func() -> void:
					result_ref[1] = cache.write_mesh_pending(key, lod, mesh, stitch))
	)
	task_entry["task_id"] = task_id


## Vide le backlog, en BORNANT les tentatives à son contenu initial : sinon un chunk remis
## en attente d'un téléchargement relancerait la boucle sans fin (phase 3 du doc).
func _drain_backlog() -> void:
	# Plafonné : évaluer la résidence d'un chunk coûte une passe sur sa tuile et ses huit
	# voisines, et le backlog peut contenir des centaines d'entrées. Il est rangé par priorité
	# (build_priority), la meilleure en fin de liste, donc s'arrêter tôt sert d'abord ce qui est
	# sous le joueur et devant lui.
	if _drain_barren > 0 and Time.get_ticks_msec() < _drain_next_ms:
		return
	var tries := mini(_mesh_task_backlog.size(), (_mesh_slot_count() + FAR_MESH_SLOTS) * 2)
	if tries > 0:
		_queue_refresh(_mesh_task_backlog, _backlog_rank_at)
	var _tried := 0
	var _waits0 := _stat_tile_waits
	# A chunk whose tiles are still missing goes back to the backlog — at the same priority, so still
	# the best: put back at once, the next pop would take it again and spend every try on it. Those
	# are held aside (_backlog_push) and go back in once the drain is done.
	_backlog_draining = true
	while tries > 0 and not _mesh_task_backlog.is_empty():
		var at := _backlog_next_servable()
		if at < 0:
			break
		var info: Dictionary = _mesh_task_backlog[at]
		_mesh_task_backlog.remove_at(at)
		_backlog_keys.erase(info.key)
		_queue_mesh_task(info)
		tries -= 1
		_tried += 1
	_backlog_draining = false
	if _tried > 0 and _stat_tile_waits - _waits0 == _tried:
		_drain_barren = mini(_drain_barren + 1, DRAIN_BARREN_MAX_STEPS)
		_drain_next_ms = Time.get_ticks_msec() + (DRAIN_BARREN_BASE_MS << _drain_barren)
	elif _tried > 0:
		_drain_barren = 0
	for info: Dictionary in _backlog_held:
		_queue_insert(_mesh_task_backlog, info, info.center)
	_backlog_held.clear()


## Visual mesh tasks every client terrain may have on the WorkerThreadPool together ([member _pool_mesh_budget]):
## a third of the pool's threads (threading/worker_pool/max_threads, the processor count when it is -1), at least 1.
static func pool_mesh_budget() -> int:
	if _pool_mesh_budget < 0:
		var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
		if threads <= 0:
			threads = OS.get_processor_count()
		_pool_mesh_budget = maxi(1, floori(threads / 3.0))
	return _pool_mesh_budget


## Visual mesh tasks of every client terrain still on the WorkerThreadPool.
static func _pool_mesh_tasks_in_flight() -> int:
	var n := 0
	for i in range(_mesh_task_terrains.size() - 1, -1, -1):
		var t: Variant = _mesh_task_terrains[i]
		if is_instance_valid(t):
			n += (t as PlanetTerrain)._mesh_tasks.size()
		else:
			_mesh_task_terrains.remove_at(i)
	return n


## May one more visual mesh task go to the WorkerThreadPool, under the budget of all terrains? The bodies seen from
## afar (_pool_far) hold at most half of it together while a body the camera is near has chunks waiting: with the
## whole budget shared first come, first served, the 17 far bodies' coarse chunks (never disk-cached) took every
## slot for 20 s and tarsis_4's last 43 chunks waited behind them -- a filled-cache start went from 25-33 s to
## 52-57 s on develop of 2026-11-29 (desktop Gaea_carte_factice\develop_2026-11-29\demarrage, essai_6_diag_pool).
func _pool_slot_free() -> bool:
	var budget := pool_mesh_budget()
	if _pool_mesh_tasks_in_flight() >= budget:
		return false
	if not _pool_far():
		return true
	var far_tasks := 0
	var near_waiting := false
	for t: Variant in _mesh_task_terrains:
		if not is_instance_valid(t):
			continue
		var pt := t as PlanetTerrain
		if pt._pool_far():
			far_tasks += pt._mesh_tasks.size()
		elif not pt._mesh_task_backlog.is_empty():
			near_waiting = true
	return not near_waiting or far_tasks < maxi(1, floori(budget / 2.0))


## Camera distances, in planet radii, past which a body counts as seen from afar for the shared mesh budget.
const POOL_FAR_RADII := 3.0


## Is this body seen from afar (camera further than POOL_FAR_RADII radii from its centre)? False before the camera
## is known.
func _pool_far() -> bool:
	if planet_data == null or _last_local_cam == Vector3.ZERO:
		return false
	return _last_local_cam.length() > POOL_FAR_RADII * planet_data.radius


## Is [param info] one of the far shells, built in their own lane (FAR_MESH_MAX_NSIDE)?
static func _is_far_mesh(info: Dictionary) -> bool:
	return int(info.get("nside", 0)) <= FAR_MESH_MAX_NSIDE


## The lane a build of [param info] may start in now: "near" (one of the [method _near_slot_count] slots),
## "far" (the FAR_MESH_SLOTS lane), "borrowed" (a near slot lent to a far shell), "" when none is free (it waits
## in the backlog). A far shell takes the far lane, and a near slot only while no near chunk waits and more than
## _near_slots_kept of them are free: it never holds a slot the ground near the camera needs. A near chunk takes
## the far lane too when it is free: a near build lasts a fraction of a second, a far shell waits no longer than
## that for it.
func _mesh_lane_for(info: Dictionary) -> String:
	# Local: the budget of all terrains together (_pool_slot_free: a third of the pool), on top of the lanes.
	if not _pool_slot_free():
		return ""
	var near_busy := 0
	var far_busy := 0
	var borrowed := 0
	for k: String in _mesh_tasks:
		match str(_mesh_tasks[k].get("lane", "near")):
			"far":
				far_busy += 1
			"borrowed":
				borrowed += 1
			_:
				near_busy += 1
	var far := _is_far_mesh(info)
	if not far and near_busy + borrowed < _near_slot_count():
		return "near"
	if far_busy < FAR_MESH_SLOTS:
		return "far"
	if far and near_busy + borrowed < _near_slot_count() - _near_slots_kept() and not _backlog_has_near():
		return "borrowed"
	return ""


## Near slots the far shells leave free: NEAR_SLOTS_KEPT, fewer while the ground is [member unseen].
func _near_slots_kept() -> int:
	if not unseen:
		return NEAR_SLOTS_KEPT
	return NEAR_SLOTS_KEPT_UNSEEN if OS.get_processor_count() >= FAR_LANE_OWN_THREADS \
			else NEAR_SLOTS_KEPT_UNSEEN_FEW_THREADS


## Does a near chunk (not a far shell) wait in the backlog.
func _backlog_has_near() -> bool:
	for info: Dictionary in _mesh_task_backlog:
		if not _is_far_mesh(info):
			return true
	return false


## The backlog entry a free lane can take, -1 when none: the best one (at the end) when its lane is free,
## else the best of the other kind (a near chunk while the far lane is free, or the reverse).
func _backlog_next_servable() -> int:
	var last := _mesh_task_backlog.size() - 1
	if last < 0:
		return -1
	if _mesh_lane_for(_mesh_task_backlog[last]) != "":
		return last
	var far := _is_far_mesh(_mesh_task_backlog[last])
	for i in range(last - 1, -1, -1):
		if _is_far_mesh(_mesh_task_backlog[i]) != far:
			return i if _mesh_lane_for(_mesh_task_backlog[i]) != "" else -1
	return -1


## Slots for the near chunks: [method _mesh_slot_count], one fewer on a processor of fewer than
## FAR_LANE_OWN_THREADS threads, where the far lane is taken out of them instead of added — as many builds at
## once as before there. Not every player has 16 threads.
func _near_slot_count() -> int:
	if _near_slots == 0:
		_near_slots = _mesh_slot_count()
		if OS.get_processor_count() < FAR_LANE_OWN_THREADS:
			_near_slots = maxi(_near_slots - 1, 1)
	return _near_slots


## Mesh tasks allowed at once: [member max_mesh_tasks], unless client.ini forces another.
func _mesh_slot_count() -> int:
	if _mesh_slots == 0:
		# Measurement switch (client.ini `debug_mesh_tasks`): compare another count with the
		# default on the same flight.
		var forced := 0 if is_server else ClientConfig.get_int("debug_mesh_tasks", 0)
		_mesh_slots = forced if forced > 0 else max_mesh_tasks
	return _mesh_slots


## Which chunk to build first: the squared distance from [param cam] to [param center], stretched
## by [method PlanetLod.view_weight] for lying away from [param view] (zero: distance alone). The
## chunk under the player still comes first — it is metres away, the rest kilometres.
## [param side_m] (the chunk's side, 0 = not weighed): the distance counted in chunk sides, so the big coarse
## chunks of the far ground come before the fine ones near the camera that a closer level would want. After a
## jump (Nova's "go to", 500 m to 1 000 km up) the far ground stayed empty 5 to 20 s, the dust sea drawn over the
## hole in square steps along the chunks' edges (2026-12-06); the chunk underfoot (metres away) still comes first.
static func build_priority(center: Vector3, cam: Vector3, view: Vector3, side_m := 0.0) -> float:
	var to := center - cam
	var d2 := to.length_squared()
	if side_m > 0.0:
		d2 = d2 / maxf(side_m * side_m, 1.0) * 1.0e6
	if view == Vector3.ZERO or d2 <= 0.0:
		return d2
	return PlanetLod.view_stretched(d2, to.dot(view) / sqrt(d2))


## Where the active camera looks, in the planet's frame; zero on the server, in the editor or with no
## camera. In VR this is the head.
func _local_view_dir() -> Vector3:
	if is_server or Engine.is_editor_hint():
		return Vector3.ZERO
	var vp := get_viewport()
	var cam: Camera3D = vp.get_camera_3d() if vp != null else null
	if cam == null:
		return Vector3.ZERO
	return (global_transform.basis.inverse() * -cam.global_transform.basis.z).normalized()


## The stitch bakes the parent grid at THIS chunk's resolution: it only meets a parent drawn at that same
## resolution, whatever their LOD tiers. Across another resolution, the edge keeps its skirt.
func _stitch_meets(parent: Dictionary, mine: Dictionary) -> bool:
	return planet_data.get_resolution_for_lod(int(parent.lod), int(parent.nside)) \
			== planet_data.get_resolution_for_lod(int(mine.lod), int(mine.nside))


## Forget what waits for a mesh task and the last LOD update no longer wants as it is: nothing took it out
## before. At 3 000 m/s the backlog reached 3 000 chunks of ground already left behind, all built one by
## one, and the ground under a stopped camera took 54 s to settle. One wanted at another quality is admitted
## again by this same update. Keeps the order: the backlog stays sorted.
func _prune_backlog(desired: Dictionary) -> void:
	if _mesh_task_backlog.is_empty():
		return
	var kept: Array[Dictionary] = []
	for info: Dictionary in _mesh_task_backlog:
		var wanted: Variant = desired.get(info.key)
		if wanted != null and not _quality_differs(info, wanted):
			kept.append(info)
		else:
			_backlog_keys.erase(info.key)
	_mesh_task_backlog = kept


## Put a chunk in the backlog unless it already waits there.
func _backlog_push(info: Dictionary) -> void:
	if _backlog_keys.has(info.key):
		return
	_backlog_keys[info.key] = true
	if _backlog_draining:
		_backlog_held.append(info)
		return
	_drain_barren = 0  # newly wanted: served at the next drain
	_queue_insert(_mesh_task_backlog, info, info.center)


## Put [param item] into [param queue] at its place in service order — the one to serve first LAST,
## so taking it is a pop_back and not a remove_at(0) that moves the whole array. [param center] is
## the chunk's centre; it and the priority are kept on the item ("_center", "_prio").
func _queue_insert(queue: Array, item: Dictionary, center: Vector3) -> void:
	item["_center"] = center
	item["_side"] = _chunk_side_m(item)
	item["_prio"] = build_priority(center, _last_local_cam, _view_dir_local, item["_side"])
	queue.insert(queue.bsearch_custom(item, _serve_later), item)


## Rework every priority of [param queue] and sort it again, once the camera has moved
## QUEUE_RESORT_M or the view turned past PlanetLod.VIEW_RERANK_DOT since [param rank_at] (camera, view)
## — what comes first has changed.
func _queue_refresh(queue: Array, rank_at: Array) -> void:
	# No view (server, editor): the camera's move alone counts.
	var turned := _view_dir_local != Vector3.ZERO \
			and _view_dir_local.dot(rank_at[1]) < PlanetLod.VIEW_RERANK_DOT
	if _last_local_cam.distance_to(rank_at[0]) < QUEUE_RESORT_M and not turned:
		return
	for item: Dictionary in queue:
		item["_prio"] = build_priority(item["_center"], _last_local_cam, _view_dir_local, float(item.get("_side", 0.0)))
	queue.sort_custom(_serve_later)
	rank_at[0] = _last_local_cam
	rank_at[1] = _view_dir_local


## The side (m) of the chunk [param info] describes (its HEALPix pixel), 0 when it names no nside.
func _chunk_side_m(info: Dictionary) -> float:
	var ns := int(info.get("nside", 0))
	return HEALPix.pixel_side_length(ns, planet_data.radius) if ns > 0 and planet_data != null else 0.0


## Service order: [param a] before [param b] in the array when it is to be served LATER.
static func _serve_later(a: Dictionary, b: Dictionary) -> bool:
	return float(a["_prio"]) > float(b["_prio"])


## Poll completed mesh tasks and move them to _assemble_queue.
func _poll_mesh_tasks() -> void:
	if _mesh_tasks.is_empty():
		# Drain backlog into mesh slots when available.
		_drain_backlog()
		return

	for key: String in _mesh_tasks.keys():
		var entry: Dictionary = _mesh_tasks[key]
		var task_id: int = entry.task_id
		if task_id < 0:
			continue
		if not WorkerThreadPool.is_task_completed(task_id):
			continue
		var writer: Thread = entry.result_ref[2]
		if writer != null and writer.is_alive():
			continue  # built, its cache file still being written
		PerfTasks.wait_thread(writer, "terrain_mesh_save")
		PerfTasks.wait(task_id, "planet_terrain")
		# Out of the table at once: a task id can be waited for only once. Left in until the end of this loop,
		# an error below kept a spent id there for good — its slot never freed, and _exit_tree's join_task
		# waited for it forever (is_task_completed never says true for an id the pool no longer knows).
		_mesh_tasks.erase(key)
		_stat_mesh_done += 1
		if _arrival != null:
			ChunkArrival.stamp(entry.info, "task1")
		_stat_mesh_usec += Time.get_ticks_usec() - int(entry.get("t0", 0))
		# A chunk built by the GDScript vertex loop where the C# one exists: said in the log, with why.
		var _gd_reason: String = str((entry.get("prof", {}) as Dictionary).get("gd_reason", ""))
		if _gd_reason != "" and _gd_reason != "legacy":
			TerrainProfiler.note_gdscript(_gd_reason, Time.get_ticks_usec() - int(entry.get("t0", 0)))
		TerrainProfiler.maybe_report_gdscript()
		TerrainProfiler.note_slow(entry.get("prof", {}), key, Time.get_ticks_usec() - int(entry.get("t0", 0)))
		if PropNet.prof_on:
			TerrainProfiler.commit_mesh(entry.get("prof", {}))
		var mesh: ArrayMesh = entry.result_ref[0] as ArrayMesh
		if mesh != null:
			if not String(entry.result_ref[1]).is_empty():
				entry.info["_cache_pending"] = entry.result_ref[1]
			_queue_assembly(entry.info, mesh)
		else:
			push_warning("[PlanetTerrain] mesh task for '%s' returned null" % key)

	# Drain backlog into the freed slots.
	var _tk := _perf_begin()
	_drain_backlog()
	_perf_end("asm:drain", _tk)


## [param base_ms], a budget for a 60 fps frame, for the frame that just took _last_frame_ms: the same share of
## it from SLOW_FRAME_MS on, up to SLOW_FRAME_BUDGET_MAX_SCALE times [param base_ms].
func _frame_budget_ms(base_ms: float) -> float:
	return budget_for(base_ms, _last_frame_ms)


static func budget_for(base_ms: float, frame_ms: float) -> float:
	return base_ms if frame_ms < SLOW_FRAME_MS else base_ms * minf(frame_ms / 16.7, SLOW_FRAME_BUDGET_MAX_SCALE)


## Decode on a worker the modifier-pack tile the assembly of [param info] will read (PlanetData.get_chunk_modifiers:
## its volcanoes, the zones of its caves). A chunk read from the disk cache never went through a worker, and its
## assembly decoded that tile on the main thread: asm:volcano ~1 ms a chunk over a world entry, 2026-12-04.
func _warm_modifier_tile(info: Dictionary) -> void:
	var nside := int(info.get("nside", 0))
	var ip := int(info.get("ipix", -1))
	if is_server or nside <= 0 or ip < 0 or planet_data == null or not planet_data.mountains_active():
		return
	while nside > planet_data.export_nside:
		ip >>= 2
		nside >>= 1
	var key := "mp_n%d_p%d" % [nside, ip]
	if _modifier_warm_tasks.has(key) or planet_data.has_decoded_modifier_tile(nside, ip):
		return
	var pd := planet_data
	_modifier_warm_tasks[key] = PerfTasks.add_task("terrain:modifier_warm",
			func() -> void: pd.get_chunk_modifiers(nside, ip), false, "modifier tile")


## Release the finished _warm_modifier_tile and _scatter_forest tasks.
func _collect_modifier_warm_tasks() -> void:
	for i in range(_forest_tasks.size() - 1, -1, -1):
		if WorkerThreadPool.is_task_completed(_forest_tasks[i]):
			PerfTasks.wait(_forest_tasks[i], "planet_terrain")
			_forest_tasks.remove_at(i)
	for key: String in _modifier_warm_tasks.keys():
		var id: int = _modifier_warm_tasks[key]
		if WorkerThreadPool.is_task_completed(id):
			PerfTasks.wait(id, "planet_terrain")
			_modifier_warm_tasks.erase(key)


## Hands [param mesh] to the assembly, the great blocks standing on it started on a worker: it waits for them there.
func _queue_assembly(info: Dictionary, mesh: ArrayMesh) -> void:
	var _tk := _perf_begin()
	var blocks: RefCounted = PLATEAU_BLOCKS.prepare(mesh, planet_data, int(info.get("nside", 0)), int(info.get("ipix", -1)), info.center)
	_perf_end("asm:prepare", _tk)
	_queue_insert(_assemble_queue, {"info": info, "mesh": mesh, "blocks": blocks}, info.center)


## Assemble up to MAX_ASSEMBLE_PER_FRAME chunks from _assemble_queue per call.
## Assembly creates the MeshInstance3D, MultiMeshes, and point-biome nodes
## on the main thread — none of those can be created from worker threads.
## Nearest chunks are assembled first so the player sees terrain underfoot
## before distant LODs.
func _process_assemble_queue() -> void:
	# Sort nearest-first so close terrain appears before distant shells.
	var _tks := _perf_begin()
	_queue_refresh(_assemble_queue, _assemble_rank_at)
	_perf_end("asm:sort", _tks)
	var assembled := 0
	var waiting: Array[Dictionary] = []
	var _batch_t0 := Time.get_ticks_usec()
	var _budget_ms := _frame_budget_ms(ASSEMBLE_BUDGET_MS)
	while assembled < MAX_ASSEMBLE_PER_FRAME and not _assemble_queue.is_empty():
		if assembled > 0 and (Time.get_ticks_usec() - _batch_t0) / 1000.0 >= _budget_ms:
			break
		var item: Dictionary = _assemble_queue.pop_back()
		var info: Dictionary = item.info
		var mesh: ArrayMesh = item.mesh
		if _read_went_stale(info):
			if _arrival != null:
				_arrival.stale_read()
			continue
		if stargrot_registry != null and not stargrot_registry.ready_for_chunk(info.key):
			# Keep the old ground visible until the cavity is ready. Reinsert after the drain so
			# a nearby pending cave cannot keep us popping the same item or starve other chunks.
			if _residency_keys.has(info.key):
				waiting.append(item)
			else:
				_drop_cache_write(info)  # The visitor left: do not retain an unwanted mesh forever.
			continue
		# Its blocks are not ready: the ground already there stays, never a plateau bare for a moment.
		var blocks: RefCounted = item.get("blocks")
		if blocks != null and not blocks.done():
			waiting.append(item)
			continue
		# Built before a line profile was born under it (the mesh has the
		# terrain-hugging ribbon where the bed now goes), or before a pad
		# levelled its ground: dropped. Checked BEFORE the swap below, which
		# would otherwise take the old mesh off screen for a result we throw
		# away. A chunk still on screen is queued again right here, as a swap —
		# nothing else would: _update_terrain only builds what is not active.
		var stale: bool = int(info.get("grade_gen", _grade_generation)) != _grade_generation \
					and _chunk_touches_tiles(info.nside, info.ipix, _grade_reborn_tiles)
		# Or the ground laid at run time moved since the build or the read began (a pad, a village, a cave, a
		# POI zone): what the mesh was built with (RUNTIME_GROUND_META) against what is there now. It replaces
		# the pad generation test (pad_gen against every pixel a pad had moved this session), which only ever
		# grew: flying over villages, each pad received elsewhere during a build made a village chunk stale,
		# and rebuilt chunks were drawn but never written to the cache (2026-12-04 flights).
		var runtime_ground: Dictionary = mesh.get_meta(RUNTIME_GROUND_META, {}) if mesh != null else {}
		info["runtime_ground"] = runtime_ground
		if not stale and planet_data != null and info.has("nside"):
			var _rg_now := planet_data.runtime_ground_of_chunk(int(info.nside), int(info.get("ipix", -1)))
			if not _runtime_ground_fits(runtime_ground, _rg_now):
				_say_runtime_ground_diff(info, "assembly", runtime_ground, _rg_now)
				stale = true
		if stale and _active_chunks.has(info.key):
			_requeue_as_swap(_active_chunks[info.key])
			_drop_cache_write(info)
			assembled += 1
			continue
		# Stale, with NOTHING on screen there: drawn all the same (not cached), and built again at once as a
		# swap. Dropped, a hole stayed a hole: a village's chunk takes 15-20 s to build and its pads change
		# every second while its buildings stream in, so the ground under a player's home was thrown away
		# build after build and came up ~20 s after the last pad (2026-11-29 playtest, terrain:mesh oldest
		# 19.7 s). A pad not yet flattened for a moment is better than no ground.
		if stale:
			_drop_cache_write(info)
		# Guard against stale entries (chunk was removed while mesh was computing).
		if _active_chunks.has(info.key):
			if not info.get("_swap", false):
				_drop_cache_write(info)
				assembled += 1
				continue
			# Swap (stitch mask changed, or ground rebuilt under a new line or
			# pad): the replacement is ready, the old mesh can go.
			_remove_chunk(info.key)
			info.erase("_swap")
		var _tka := _perf_begin()
		_assemble_visual_chunk(info, mesh, blocks)
		_perf_end("asm:visual", _tka)
		if _arrival != null:
			_arrival.assembled(info, Time.get_ticks_msec())
		_note_replaced(info)
		# An assembly that returned before its cache section.
		_drop_cache_write(info)
		if stale and _active_chunks.has(info.key):
			_requeue_as_swap(_active_chunks[info.key])  # its ground as it is now, in place of this one
		assembled += 1
	for item: Dictionary in waiting:
		_queue_insert(_assemble_queue, item, item.info.center)


## Forget the worker's unpublished cache copy of a mesh that will not be shown.
func _drop_cache_write(info: Dictionary) -> void:
	if info.has("_cache_pending"):
		ChunkDiskCache.discard_pending(String(info["_cache_pending"]))
		info.erase("_cache_pending")


## Look-ahead prefetch: estimate camera velocity from history and submit
## recipe + mesh tasks for chunks the camera is moving towards.
func _prefetch_look_ahead(local_cam: Vector3, horizon_dot: float) -> void:
	var predicted_cam := _prefetch_target(local_cam)
	if predicted_cam == Vector3.INF:
		return
	if _lod_on_worker():
		# The traversal goes to the leaf-set worker (one task at a time); its result is registered when
		# collected. A newer prediction replaces one still waiting.
		_pending_prefetch_cam = predicted_cam
		_pending_prefetch_dot = horizon_dot
		if _lod_task < 0:
			_start_lod_task(local_cam, horizon_dot, false)
		return
	var p := _new_pass(predicted_cam, horizon_dot, _node_geom_prefetch, false)
	for base_pix in BASE_PIXEL_COUNT:
		_traverse(p, 1, base_pix, 0)
	_prefetch_register(p.out)


## Where the camera will be in LOOKAHEAD_S, or INF when there is nothing new to prefetch for.
func _prefetch_target(local_cam: Vector3) -> Vector3:
	if _cam_history.size() < 2:
		return Vector3.INF
	# Velocity = average of recent frame deltas (planet-local space).
	var vel := Vector3.ZERO
	for i in range(1, _cam_history.size()):
		vel += _cam_history[i] - _cam_history[i - 1]
	vel /= float(_cam_history.size() - 1)
	# Predict two seconds ahead (UPDATE_INTERVAL * frames / interval).
	const LOOKAHEAD_S := 2.0
	var lead: Vector3 = vel * (LOOKAHEAD_S / UPDATE_INTERVAL)
	# A camera that has not moved a chunk's worth predicts the leaf set the
	# main traversal just built: a second full traversal for nothing (20 ms
	# in the physics step, every 0.25 s, standing still).
	if lead.length() < 50.0:
		return Vector3.INF
	var predicted_cam := local_cam + lead
	# Nor does a prediction that has barely moved since the last one: a
	# finest chunk is ~800 m across on tarsis_3, and redoing the traversal
	# for a point a few tens of metres on cost 7-12 ms every update in a
	# moving vehicle (ClientPerf terrain_prefetch, 2026-09-24).
	if predicted_cam.distance_to(_last_prefetch_cam) < PREFETCH_MIN_MOVE_M:
		return Vector3.INF
	_last_prefetch_cam = predicted_cam
	return predicted_cam


## Queue what a look-ahead traversal found that is neither on screen nor in flight (main thread).
func _prefetch_register(prefetch_desired: Dictionary) -> void:
	# One snapshot, not one linear scan of the backlog per predicted key.
	var pipeline := _pipeline_keys()
	for key: String in prefetch_desired:
		_prefetch_register_one(prefetch_desired[key], pipeline)


## Register what is left of a look-ahead result under PREFETCH_BUDGET_MS — it is advisory, the LOD
## pass builds what it needs anyway.
func _prefetch_step() -> void:
	if _prefetch_todo.is_empty():
		return
	var pipeline := _pipeline_keys()
	var t0 := Time.get_ticks_usec()
	var done := 0
	while not _prefetch_todo.is_empty():
		if done > 0 and Time.get_ticks_usec() - t0 >= PREFETCH_BUDGET_MS * 1000.0:
			break
		_prefetch_register_one(_prefetch_todo.pop_back(), pipeline)
		done += 1


## Queue the recipe (or warm the tile) one predicted chunk will need, unless it is on screen or in
## flight ([param pipeline]: _pipeline_keys()).
func _prefetch_register_one(info: Dictionary, pipeline: Dictionary) -> void:
	var key: String = info.key
	if _active_chunks.has(key) or pipeline.has(key):
		return
	# File/pyramid mode has no recipe pipeline — chunks lazy-load their .r32
	# tiles on the worker thread. Warm the exact pyramid tile the mesh will
	# sample so that task doesn't stall on disk I/O, then skip the recipe path
	# (submitting recipes without a pack is what spams "Invalid Task ID").
	if planet_data.chunk_heightmaps_dir != "":
		var _ht := TileResidency.chunk_tile(planet_data, info.nside, info.ipix)
		if _ht.x >= 0:
			planet_data.load_chunk_heightmap(_ht.x, _ht.y)
		return
	# Only prefetch recipes (light I/O), not mesh tasks (CPU-heavy) to
	# avoid starving the current-frame mesh pipeline.
	var epd_nside := planet_data.export_nside
	var export_ipix: int = info["ipix"]
	var cur_nside: int = info["nside"]
	while cur_nside > epd_nside:
		export_ipix = HEALPix.parent_pixel(export_ipix)
		cur_nside /= 2
	while cur_nside < epd_nside:
		export_ipix = export_ipix * 4
		cur_nside *= 2
	var export_key := "hp_n%d_p%d" % [epd_nside, export_ipix]
	if not planet_data.is_chunk_cached(export_key):
		if not _recipe_waiters.has(export_key):
			_recipe_waiters[export_key] = {}
		_recipe_waiters[export_key][key] = info
		_submit_recipe_if_needed(export_key, export_ipix)


# ------------------------------------------------------------------
# Nova (scenes/planet/nova, docs/NOVA.md)
# ------------------------------------------------------------------

## What every chunk lays (NovaScatter.layer_descs), rebuilt when the scatter settings change.
var _nova_descs: Array = []
## SERVER: the colliders of the scattered rocks (by path: no class_name to register).
const PLANTS_KEPT := preload("res://scenes/planet/nova/foliage/foliage_stand_ins.gd")
## The grass round the camera, on the kinds of zone that wear some.
const GRASS_KEEPER := preload("res://scenes/planet/nova/grass/grass_keeper.gd")
## CLIENT: one body's scatter in memory at a time.
const NOVA_MEMORY := preload("res://scenes/planet/nova/nova_memory.gd")
const NOVA_ROCKS := preload("res://scenes/planet/nova/nova_rock_collision.gd")
## SERVER: the trunks among them that the great cyclone throws down.
const NOVA_BLOWN := preload("res://scenes/planet/nova/nova_blown.gd")
## SERVER: the scatter layers that can hold a colliding rock (NovaRockCollision.layer_descs), read on a worker.
var _nova_rock_descs: Array = []
## SERVER: chunk key → the stop flag of its rocks' task still running (see _nova_lay_rocks).
var _nova_rock_jobs := {}
var _grass := GRASS_KEEPER.new()
## Bumped on every scatter rebuild: a worker result of an older generation is dropped.
var _nova_scatter_gen := 0
## The blocks of rocks coming up out of the ground (NovaScatter.grown_at): node id → since when (ms).
var _nova_growing := {}
## The longest view distance (m) of _nova_descs' layers: past it a chunk carries nothing.
var _nova_farthest_m := 0.0


## Opens the body's Nova data when it has some (client and editor only).
func _nova_setup(data: PlanetData, server_mode: bool) -> void:
	data.nova = null
	data.nova_relief = null
	data.sea_level_override = NAN
	data.sea_material_path_override = ""
	data.sea_material_far_path_override = ""
	data.shore_overrides = {}
	_nova_descs = []
	if not NovaBody.is_enabled_for(data.planet_name) or data.chunk_heightmaps_dir == "":
		return
	var tk := _perf_begin()
	# In the game a client keeps the body from one scene to the next (the menu, the intro, the game): its material, its
	# textures and the rocks it laid are the same. Read anew in the editor, whose dock edits its settings.
	var kept: NovaBody = null if server_mode or Engine.is_editor_hint() else data.nova_kept
	if kept != null:
		var pack := NovaBody.pack_for(data.planet_name)
		if kept.read_from != (pack.get_path() if pack != null else ""):
			kept = null  # another version of the planet, or the tile service answers at last
	var body := kept if kept != null else NovaBody.open_body(data.planet_name)
	tk = _pl_mark("nova_open", tk)
	data.nova_relief = body
	# The sea: PlanetData.water_level is its datum; a body whose Nova file sets body/sea_level_m moves it for the
	# session (before the chunk cache is keyed), and the wet band follows the planet's level when it does not.
	body.planet_sea_level_m = data.water_level
	if body.sets_sea_level():
		data.sea_level_override = body.sea_level_m()
	data.sea_material_path_override = body.sea_material_path()
	data.sea_material_far_path_override = body.sea_material_path(true)
	# The shore profile's settings the body's file sets (body/shore_*): the shape of the ground, server too.
	data.shore_overrides = body.shore_overrides()
	if server_mode:
		# The shape of the ground, and the colliders of the rocks big enough to bump into: no material, no
		# scatter drawn, no link to the dock.
		_nova_read_rock_descs(data, body)
		return
	if kept == null:
		body.build_material(data.terrain_material)
		data.nova_kept = body
	# The crack network painted on the far ground (the chunks too coarse to carve it): on Nova's own material, the
	# body's terrain material being one file every body shares.
	data.apply_crack_paint(body.material)
	if data.atmosphere_profile != null:
		_nova_evening = data.atmosphere_profile.evening_sines()
	body.material.set_shader_parameter("nova_evening", _nova_evening)
	tk = _pl_mark("nova_material", tk)
	data.nova = body
	NOVA_MEMORY.follow(self, body)
	_nova_read_descs(data)
	_pl_mark("nova_descs", tk)
	# A game the editor runs listens to the Nova dock (NovaLink). One body at a time: the first on the line,
	# or the one the game view stands on (NovaLink.only_body).
	if EngineDebugger.is_active() and not Engine.is_editor_hint() \
			and not EngineDebugger.has_capture(NovaLink.CHANNEL) \
			and (NovaLink.only_body == "" or NovaLink.only_body == data.planet_name):
		var link := NovaLink.new()
		link.body_name = data.planet_name
		add_child(link)
	print("[Nova] %s: %d variants" % [data.planet_name, body.variants.size()])


## Asks the body for what every chunk lays (NovaBody.read_scatter, read on a thread), then lays it on the chunks
## shown. Until the answer comes the chunks keep what they have; a newer request drops an older answer.
## [param again]: the scatter settings changed, what was read no longer stands.
func _nova_read_descs(data: PlanetData, again := false) -> void:
	_nova_scatter_gen += 1
	data.nova.read_scatter(data.radius, data.default_rock(), _nova_descs_read.bind(_nova_scatter_gen), again)


func _nova_descs_read(descs: Array, gen: int) -> void:
	if gen != _nova_scatter_gen:
		return
	_nova_descs = descs
	_nova_farthest_m = 0.0
	for d: Dictionary in descs:
		_nova_farthest_m = maxf(_nova_farthest_m, float(d.view_m))
	for info: Dictionary in _active_chunks.values():
		var mi = info.get("mesh_instance")
		if mi is MeshInstance3D and is_instance_valid(mi):
			_nova_clear_scatter(mi)
			if mi.mesh != null and mi.mesh.has_meta("nova"):
				_nova_scatter_chunk(info, mi.mesh, mi)


## SERVER: reads the layers whose rocks can collide on a worker (their models are loaded: a second of work).
## Chunks assembled before the answer get no rocks until they are built again — the first ones under a
## player at boot; then every chunk does.
func _nova_read_rock_descs(data: PlanetData, body: NovaBody) -> void:
	var radius := data.radius
	var rock := data.default_rock()
	var slot := [-1]
	slot[0] = PerfTasks.add_task("nova:read_rock_descs", func() -> void:
		PerfTasks.deferred("nova:rock_descs_read", _nova_rock_descs_read.bind(slot, NOVA_ROCKS.layer_descs(body, radius, rock))))
	_nova_scatter_tasks[slot[0]] = true


func _nova_rock_descs_read(slot: Array, descs: Array) -> void:
	PerfTasks.wait(slot[0], "planet_terrain")
	_nova_scatter_tasks.erase(slot[0])
	_nova_rock_descs = descs
	print("[NovaRocks] %d scatter layer(s) can collide" % descs.size())
	# The finest chunks already standing: their rocks now.
	for key: String in _server_collision_chunks:
		var nside := _parse_nside_from_key(key)
		if nside == 1 << planet_data.max_quadtree_depth:
			_nova_lay_rocks(key, nside, _parse_ipix_from_key(key), null)


## The rocks' and trunks' bodies whose pieces are still to enter the tree (NovaRockCollision.set_apart), and those on their way out.
var _nova_rocks_coming: Array[Node] = []
var _nova_rocks_leaving: Array[Node] = []
var _nova_blown := NOVA_BLOWN.new()
## How long a physics step gives them (us): a jungle's chunk is there, or gone, in a second or two.
const NOVA_ROCKS_STEP_USEC := 1200


## Adds and frees the pieces of the rocks' bodies, a few a step.
func _pump_nova_rocks() -> void:
	var until := Time.get_ticks_usec() + NOVA_ROCKS_STEP_USEC
	while not _nova_rocks_coming.is_empty():
		var body: Variant = _nova_rocks_coming[0]
		if is_instance_valid(body):
			while NOVA_ROCKS.add_next(body):
				if Time.get_ticks_usec() >= until:
					return
		_nova_rocks_coming.pop_front()
	while not _nova_rocks_leaving.is_empty():
		var body: Variant = _nova_rocks_leaving[0]
		if is_instance_valid(body):
			var pieces: Array = body.get_meta(NOVA_ROCKS.TO_COME, [])
			while not pieces.is_empty() or (body as Node).get_child_count() > 0:
				if Time.get_ticks_usec() >= until:
					return
				if pieces.is_empty():
					(body as Node).get_child(-1).free()
				else:
					(pieces.pop_back() as Node).free()
			(body as Node).free()
		_nova_rocks_leaving.pop_front()
	_nova_blown.pump(Planet.of(self), _chunks_node)


## Frees a node beside a chunk; a rocks' body of many pieces, a few a step (_pump_nova_rocks).
func _free_chunk_feature(node: Node) -> void:
	if node.get_child_count() <= NOVA_ROCKS.AT_ONCE and not node.has_meta(NOVA_ROCKS.TO_COME) or not node.is_in_group(NOVA_ROCKS.GROUP):
		node.queue_free()
		return
	node.remove_from_group(NOVA_ROCKS.GROUP)
	_nova_rocks_coming.erase(node)
	_nova_rocks_leaving.append(node)


## SERVER: lays the colliders of the rocks of finest chunk [param key] on a worker, then adds their body
## beside the chunk's (a chunk feature: freed with it). [param shape]: the chunk's collision shape, whose grid
## the rocks stand on (NovaRockCollision.chunk_ground), null to build it again.
func _nova_lay_rocks(key: String, nside: int, ipix: int, shape: ConcavePolygonShape3D) -> void:
	if _nova_rock_descs.is_empty() or planet_data.nova_relief == null or ipix < 0 \
			or nside != 1 << planet_data.max_quadtree_depth or not _server_collision_chunks.has(key):
		return
	var older: Variant = _nova_rock_jobs.get(key)
	if older is Array:
		(older as Array)[0] = true
	var cancel := [false]
	_nova_rock_jobs[key] = cancel
	var chunk: Node = _server_collision_chunks[key]
	var chunk_id: int = chunk.get_instance_id()
	if shape == null:  # the chunk's own shape, which keeps the grid (_make_chunk_collision_body)
		var col := chunk.get_child(0) as CollisionShape3D if chunk.get_child_count() > 0 else null
		shape = col.shape as ConcavePolygonShape3D if col != null else null
	var descs := _nova_rock_descs
	var data := planet_data
	var origin := _chunk_collision_origin(nside, ipix)
	var planet := Planet.of(self)
	var now := ClimateWeather.now()  # read here: a worker cannot ask the tree
	var slot := [-1]
	slot[0] = PerfTasks.add_task("nova:lay_rocks", func() -> void:
		var t0 := Time.get_ticks_usec()
		var ground: Array = NOVA_ROCKS.chunk_ground(data, nside, ipix, shape)
		var t1 := Time.get_ticks_usec()
		var boxes: Array = NOVA_ROCKS.lay(descs, data, data.nova_relief, nside, ipix, ground[0], origin, cancel, ground[1])
		var t2 := Time.get_ticks_usec()
		var body: StaticBody3D = NOVA_ROCKS.make_body(boxes, key, origin)
		NOVA_BLOWN.lay_down(body, planet, now)
		NOVA_ROCKS.set_apart(body)
		var count := boxes.size()
		boxes.clear()  # let go of here: _nova_rocks_done waits for the end of this task, 5-11 ms for 20 000 trunks
		var times := Vector3(t1 - t0, t2 - t1, Time.get_ticks_usec() - t2) / 1000.0
		PerfTasks.deferred("nova:rocks_done", _nova_rocks_done.bind(slot, key, chunk_id, cancel, body, count, times)))
	_nova_scatter_tasks[slot[0]] = cancel


func _nova_rocks_done(slot: Array, key: String, chunk_id: int, cancel: Array, body: StaticBody3D, count: int,
		times: Vector3) -> void:
	PerfTasks.wait(slot[0], "planet_terrain")
	_nova_scatter_tasks.erase(slot[0])
	if _nova_rock_jobs.get(key) == cancel:
		_nova_rock_jobs.erase(key)
	var chunk: Node = _server_collision_chunks.get(key)
	# Stopped, or the chunk went or was built again meanwhile (its new body lays its own rocks).
	if cancel[0] or chunk == null or chunk.get_instance_id() != chunk_id:
		if body != null:
			_nova_rocks_leaving.append(body)
		return
	var t0 := Time.get_ticks_usec()
	if body != null:
		_chunks_node.add_child(body)
		if not _server_feature_nodes.has(key):
			_server_feature_nodes[key] = []
		(_server_feature_nodes[key] as Array).append(body)
		if body.has_meta(NOVA_ROCKS.TO_COME):
			var places := PackedVector3Array()
			for who: Node in get_tree().get_nodes_in_group(&"player"):
				if who is Node3D:
					places.append(body.to_local((who as Node3D).global_position))
			NOVA_ROCKS.nearest_first(body, places)
			_nova_rocks_coming.append(body)
	print("[NovaRocks] %s: %d rock collider(s), grid %.1f ms, lay %.1f ms, body %.1f ms (worker), add %.1f ms"
			% [key, count, times.x, times.y, times.z, (Time.get_ticks_usec() - t0) / 1000.0])


## Nova's material on a Nova chunk, and its scatter (computed on a worker).
func _nova_dress_chunk(info: Dictionary, mesh: Mesh, mi: MeshInstance3D) -> void:
	var nova := planet_data.nova
	if nova == null or not mesh.has_meta("nova"):
		return
	if mesh.get_surface_count() > 0 and mesh.surface_get_material(0) == planet_data.terrain_material:
		mi.set_surface_override_material(0, nova.material)
	_nova_scatter_chunk(info, mesh, mi)


## The height (m) of the Earth-like massif's rock under the camera over the plain, and the camera it was measured for.
var _nova_rock_m := 0.0
var _nova_rock_seen := Vector3.INF


func _nova_look_for_rock() -> void:
	if _nova_rock_seen != _last_local_cam:
		_nova_rock_seen = _last_local_cam
		_nova_rock_m = MountainRelief.earth_rock_over(planet_data, _last_local_cam.normalized())


## The blocks of each scatter layer a chunk should carry now (_nova_descs order; bit bx + by × blocks,
## NovaScatter.layer_blocks): those the layer is drawn on — their ground within its view distance times
## Graphics > Terrain distance (NovaScatter.VIEW_OPTION), one look ahead (the blocks are looked at every
## NOVA_RELAY_STEP_M). A block already asked for ([param asked]) stays a little further out (NOVA_KEEP), so
## standing on the limit does not lay and drop it over and over. A layer with no limit of its own (large rocks
## seen from afar) is laid whole, on the chunks it reaches. A small layer seen from 60 m used to be laid on the
## whole of every chunk near the camera, 16 blocks of 200 m each, for the handful it is drawn on: most of a
## village's minute of laying (2026-11-27).
func _nova_wanted_blocks(info: Dictionary, mi: MeshInstance3D, asked: PackedInt64Array) -> PackedInt64Array:
	var away := _nova_away(info)
	var cam := Vector3(_last_local_cam - Vector3(mi.position))
	var wanted := PackedInt64Array()
	# What climbs an Earth-like massif lies on its rock, up to kilometres over this ground: the camera is as near to it as it
	# would be to this ground, lowered by the height of the rock under it.
	_nova_look_for_rock()
	var away_rock := _nova_away(info, _nova_rock_m)
	var cam_rock := cam - _last_local_cam.normalized() * _nova_rock_m
	wanted.resize(_nova_descs.size())
	for i in _nova_descs.size():
		var d: Dictionary = _nova_descs[i]
		var view := float(d.view_m) * _terrain_mult
		var had: int = asked[i] if i < asked.size() else 0
		var ahead := minf(_cam_speed * NOVA_AHEAD_S, view * NOVA_AHEAD_MOST) if view >= NOVA_AHEAD_FROM_M else 0.0
		var lay_reach := view + NOVA_RELAY_STEP_M + ahead
		var keep_reach := maxf(view * NOVA_KEEP, view + NOVA_RELAY_STEP_M * 2.0) + ahead
		var climbs := _nova_rock_m > 0.0 and bool(d.on_massif)
		if (away_rock if climbs else away) > (keep_reach if had != 0 else lay_reach):
			continue
		if float(d.view_limit) <= 0.0:
			wanted[i] = NovaScatter.ALL_BLOCKS
			continue
		var boxes := _nova_block_boxes(mi, NovaScatter.layer_blocks(d, int(info.nside), int(info.ipix)))
		var from := cam_rock if climbs else cam
		wanted[i] = NovaScatter.blocks_within(boxes, from, lay_reach) \
				| (had & NovaScatter.blocks_within(boxes, from, keep_reach))
	return wanted


## How far (m) the camera is from chunk [param info], at the least. Along the ground, then up to the camera: a
## chunk's centre is on the reference sphere, kilometres under a high plateau, so the straight line to it says
## nothing of how near the chunk is.
func _nova_away(info: Dictionary, rock_m: float = 0.0) -> float:
	var reach := HEALPix.pixel_side_length(int(info.nside), planet_data.radius) * 0.75
	var along := _last_local_cam.length() * (info.center as Vector3).normalized().angle_to(_last_local_cam.normalized())
	var up := _cam_alt_above_surface if rock_m <= 0.0 else maxf(_cam_alt_above_surface - rock_m, 0.0)
	return maxf(Vector2(along, up).length() - reach, 0.0)


## The blocks' boxes of [param mi]'s ground cut [param blocks] a side (NovaScatter.block_boxes), kept on the
## chunk for its mesh.
func _nova_block_boxes(mi: MeshInstance3D, blocks: int) -> Array[AABB]:
	var all: Dictionary = mi.get_meta("nova_boxes", {})
	if not all.has(blocks):
		all[blocks] = NovaScatter.block_boxes(mi.mesh.get_meta("nova_grid"), int(mi.mesh.get_meta("nova_res")), blocks)
		mi.set_meta("nova_boxes", all)
	return all[blocks]


## CLIENT, client.ini debug_perf: a [NovaC] line every NOVA_DIAG_MS per chunk within NOVA_DIAG_NEAR_M of the
## camera — the colliding rocks laid near it, chunk-local, and whether their node is there (the server's
## "[NovaRocks] knock" lines name the collider a vehicle hit, in the same chunk frame), the layers whose blocks
## are not all laid yet (wanted / asked / laid masks, in hex) and the layings on their way to the chunk.
func _nova_diag() -> void:
	var now := Time.get_ticks_msec()
	if now - _nova_diag_msec < NOVA_DIAG_MS:
		return
	_nova_diag_msec = now
	for info: Dictionary in _active_chunks.values():
		var mi = info.get("mesh_instance")
		if not (mi is MeshInstance3D and is_instance_valid(mi) and mi.mesh != null and mi.mesh.has_meta("nova_grid")):
			continue
		var cam := Vector3(_last_local_cam - Vector3(mi.position))
		var whole: AABB = _nova_block_boxes(mi, 1)[0]
		if cam.distance_to(cam.clamp(whole.position, whole.end)) > NOVA_DIAG_NEAR_M:
			continue
		var laid: Dictionary = mi.get_meta("nova_laid", {})
		var nodes: Dictionary = mi.get_meta("nova_nodes", {})
		var near: Array = []  # [distance, text]
		var solid := 0
		var drawn := 0
		for key: Array in laid:
			# Only the layers that can collide: a pebble layer holds tens of thousands of rows a chunk.
			if int(key[3]) >= _nova_descs.size() or not NovaScatter.layer_can_collide(_nova_descs[int(key[3])]):
				continue
			var rows: PackedFloat32Array = laid[key]
			var node := nodes.get(key) as GeometryInstance3D
			for at in range(0, rows.size(), NovaScatter.ROW):
				if rows[at + 15] <= 0.0:
					continue
				var o := Vector3(rows[at + 3], rows[at + 7], rows[at + 11])
				var d := o.distance_to(cam)
				if d > NOVA_DIAG_NEAR_M:
					continue
				solid += 1
				var shown := node != null and is_instance_valid(node) and node.is_visible_in_tree()
				drawn += int(shown)
				near.append([d, "%.1fm %s@%s%s" % [d, str((key[0] as Mesh).get_meta("nova_path", "?")).get_file().get_basename(),
						str(o.snappedf(0.1)), "" if shown else " NO-NODE"]])
		near.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
		var asked: PackedInt64Array = mi.get_meta("nova_asked", PackedInt64Array())
		var laid_masks: PackedInt64Array = mi.get_meta("nova_laid_masks", PackedInt64Array())
		var wanted := _nova_wanted_blocks(info, mi, asked)
		var open := PackedStringArray()
		for i in _nova_descs.size():
			var a: int = asked[i] if i < asked.size() else 0
			var l: int = laid_masks[i] if i < laid_masks.size() else 0
			if wanted[i] != l or a != l:
				open.append("L%d(s%d v%d) w=%x a=%x l=%x" % [i, int(_nova_descs[i].slot), int(_nova_descs[i].variant),
						wanted[i], a, l])
		var waiting := 0
		var running := 0
		var id: int = mi.get_instance_id()
		for e: Array in _nova_scatter_waiting.values():
			waiting += int(int(e[2]) == id)
		for e: Array in _nova_scatter_started.values():
			running += int(int(e[2]) == id)
		print(("[NovaC] %s res %d cam %s | solid rocks within %.0f m: %d laid, %d drawn | jobs %d waiting %d running"
				+ " | relay %d left, %.0f m from its start | open: %s | nearest: %s") % [
				mi.name, int(mi.mesh.get_meta("nova_res")), str(cam.snappedf(0.1)), NOVA_DIAG_NEAR_M, solid, drawn,
				waiting, running, _nova_relay.size(), _last_local_cam.distance_to(_nova_laid_from),
				", ".join(open) if not open.is_empty() else "none",
				", ".join(PackedStringArray(near.slice(0, 6).map(func(n: Array) -> String: return str(n[1]))))])


## Lay or clear the blocks of the chunks the camera has come near to or gone away from. The scatter is laid
## around the camera only: laid on every loaded chunk it was 1.2 million objects in 125 000 nodes on
## tarsis_3, 9 to 20 frames a second and stalls of seconds.
func _nova_follow_camera() -> void:
	if _nova_descs.is_empty():
		return
	# Every frame: where the camera is, for the rocks' fade in (nova_rock.gdshader) — one camera, and one
	# body near enough to lay a scatter, so the value is the whole game's.
	var cam_parts := NovaScatter.fade_parts(_last_local_cam)
	RenderingServer.global_shader_parameter_set("nova_cam_cell", cam_parts[0])
	RenderingServer.global_shader_parameter_set("nova_cam_rest", cam_parts[1])
	# How far the evening is there (0 = day, 1 = evening and night), for the stones whose colour turns with the light, and
	# the planet's turn, for the mounds that wear the ground's patches (crystal_field.gdshader).
	var to_planet := global_transform.basis.orthonormalized().inverse()
	var star_height := _star_dir_world.dot((global_transform.basis * _last_local_cam).normalized())
	RenderingServer.global_shader_parameter_set("nova_evening_here",
			1.0 - smoothstep(_nova_evening.x, _nova_evening.y, star_height))
	RenderingServer.global_shader_parameter_set("nova_to_planet", to_planet)
	NovaScatter.turn_massif_rocks(to_planet)
	_nova_grow()
	_grass.follow(self, planet_data, _active_chunks, _last_local_cam)
	_nova_stop_unwanted()
	_plants_kept.look(_nova_layer_laid)
	if not Engine.is_editor_hint() and ClientPerf.enabled:
		_nova_diag()
	# And the nodes still owed, within the frame's budget.
	var share := nova_share(_budgeted_us / 1000.0, _cam_alt_above_surface)
	_nova_node_budget = maxi(int(NOVA_NODES_MIN * share), 1)
	_nova_node_deadline = Time.get_ticks_usec() + int(NOVA_NODES_MS * share * 1000.0)
	_nova_make_nodes()
	# The chunks are looked at again each time the camera has moved a step — a few a frame, within
	# NOVA_RELAY_MS: all at once was a frame of 20 ms every 30 m of flight (2026-11-20).
	# A new look starts once the last one is through: started over at every step, a fast flight would
	# never reach the chunks at the end of the list.
	if _nova_relay.is_empty() and _last_local_cam.distance_to(_nova_laid_from) >= NOVA_RELAY_STEP_M:
		_nova_laid_from = _last_local_cam
		# Nearest last: the list is taken from its end, the chunks under the camera first.
		var cam := _last_local_cam
		_nova_relay = _active_chunks.values()
		_nova_relay.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return cam.distance_squared_to(a.center) > cam.distance_squared_to(b.center))
	var until := Time.get_ticks_usec() + int(NOVA_RELAY_MS * share * 1000.0)
	while not _nova_relay.is_empty() and Time.get_ticks_usec() < until:
		var info: Dictionary = _nova_relay.pop_back()
		var mi = info.get("mesh_instance")
		# A chunk can have gone since the list was made, frames ago: is it still there, before what it is.
		if not (is_instance_valid(mi) and mi is MeshInstance3D and mi.is_inside_tree() and mi.mesh != null
				and mi.mesh.has_meta("nova_grid")):
			continue
		_nova_scatter_chunk(info, mi.mesh, mi)


## The share of its time the scatter takes in a frame the ground has had [param ground_ms] of, [param height] m up.
static func nova_share(ground_ms: float, height: float) -> float:
	return 1.0 if height < NOVA_YIELDS_ABOVE_M else clampf(1.0 - ground_ms / ASSEMBLE_BUDGET_MS, NOVA_LEAST_SHARE, 1.0)


## The blocks of rocks laid in plain view one step further out of the ground.
func _nova_grow() -> void:
	var now := Time.get_ticks_msec()
	for id: int in _nova_growing.keys():
		var node := instance_from_id(id) as GeometryInstance3D
		var share := NovaScatter.grown_at(now - int(_nova_growing[id]))
		if node != null:
			node.set_instance_shader_parameter("grown", share)
		if node == null or share >= 1.0:
			_nova_growing.erase(id)


## Is scatter layer [param layer] laid, nodes and all, on what is drawn over pixel ([param nside], [param ipix])? By the chunk
## there, the finer ones all over it, or the coarser one above it.
func _nova_layer_laid(nside: int, ipix: int, layer: int) -> bool:
	var key := _chunk_key_hp(nside, ipix)
	if _active_chunks.has(key):
		return _nova_laid_on(_active_chunks[key], layer)
	if _active_desc_count.has((nside << 32) | ipix):
		for child: int in HEALPix.child_pixels(ipix):
			if not _nova_layer_laid_below(nside * 2, child, layer):
				return false
		return true
	return _nova_layer_laid_above(nside, ipix, layer)


func _nova_layer_laid_below(nside: int, ipix: int, layer: int) -> bool:
	var key := _chunk_key_hp(nside, ipix)
	if _active_chunks.has(key):
		return _nova_laid_on(_active_chunks[key], layer)
	if not _active_desc_count.has((nside << 32) | ipix):
		return _nova_layer_laid_above(nside, ipix, layer)
	for child: int in HEALPix.child_pixels(ipix):
		if not _nova_layer_laid_below(nside * 2, child, layer):
			return false
	return true


func _nova_layer_laid_above(nside: int, ipix: int, layer: int) -> bool:
	while nside > 1:
		nside >>= 1
		ipix >>= 2
		var key := _chunk_key_hp(nside, ipix)
		if _active_chunks.has(key):
			return _nova_laid_on(_active_chunks[key], layer)
	return false


func _nova_laid_on(info: Dictionary, layer: int) -> bool:
	var mi: Variant = info.get("mesh_instance")
	if not (is_instance_valid(mi) and mi is MeshInstance3D) or (mi as MeshInstance3D).mesh == null:
		return false
	if not (mi as MeshInstance3D).mesh.has_meta("nova_grid"):
		return true  # it lays nothing
	var asked: PackedInt64Array = mi.get_meta("nova_asked", PackedInt64Array())
	var laid: PackedInt64Array = mi.get_meta("nova_laid_masks", PackedInt64Array())
	if layer < _nova_descs.size() and int(_nova_descs[layer].nside) > int(info.nside) << NovaScatter.MAX_DEPTH:
		return false  # too wide a chunk for it (NovaScatter.chunk_cells): it lays none of it
	return layer < asked.size() and asked[layer] & ~laid[layer] == 0 \
			and (mi.get_meta("nova_owed", {}) as Dictionary).is_empty()


## Frees the nodes of the scatter blocks dropped from chunk [param mi], and owes one to each block laid without:
## _nova_make_nodes makes them, the most urgent of all the chunks first.
func _nova_queue_blocks(mi: MeshInstance3D) -> void:
	var laid: Dictionary = mi.get_meta("nova_laid", {})
	var nodes: Dictionary = mi.get_meta("nova_nodes", {})
	var owed: Dictionary = mi.get_meta("nova_owed", {})
	for key: Array in nodes.keys():
		if not laid.has(key):
			(nodes[key] as Node).queue_free()
			nodes.erase(key)
	mi.set_meta("nova_nodes", nodes)
	var cuts := {}  # layer -> its blocks a side
	for key: Array in laid:
		if nodes.has(key) or owed.has(key):
			continue
		var layer := int(key[3])
		var box := AABB()
		if layer < _nova_descs.size() and mi.has_meta("nova_ipix"):
			if not cuts.has(layer):
				cuts[layer] = NovaScatter.layer_blocks(_nova_descs[layer], int(mi.get_meta("nova_nside")),
						int(mi.get_meta("nova_ipix")))
			var boxes := _nova_block_boxes(mi, int(cuts[layer]))
			box = boxes[clampi(int(key[1]), 0, boxes.size() - 1)]
		_nova_owed_seq += 1
		owed[key] = _nova_owed_seq
		_nova_owed[_nova_owed_seq] = [mi.get_instance_id(), key, box, NovaScatter.view_of(key[0], float(key[2])),
				int(mi.get_meta("nova_epoch", 0))]
	mi.set_meta("nova_owed", owed)


## Makes the nodes owed to the laid blocks (_nova_queue_blocks), the most urgent first, until the frame's budget
## runs out.
func _nova_make_nodes() -> void:
	while not _nova_owed.is_empty() and (_nova_node_budget > 0 or Time.get_ticks_usec() <= _nova_node_deadline):
		var _tk := _perf_begin()
		var id := _nova_next_owed()
		_perf_end("nshow:owed", _tk)
		if id < 0:
			return
		var entry: Array = _nova_owed[id]
		var urgency := _nova_owed_urgency(entry)
		_nova_owed.erase(id)
		var mi := instance_from_id(int(entry[0])) as MeshInstance3D
		var key: Array = entry[1]
		(mi.get_meta("nova_owed") as Dictionary).erase(key)
		_nova_node_budget -= 1
		_tk = _perf_begin()
		var rows: PackedFloat32Array = (mi.get_meta("nova_laid") as Dictionary)[key]
		var node := NovaScatter.build_node(key, rows, mi.layers, mi.position, _terrain_mult, _nova_casts_shadow(key))
		if not Engine.is_editor_hint() and urgency < NOVA_GROW_WITHIN:
			node.set_instance_shader_parameter("grown", 0.0)
			_nova_growing[node.get_instance_id()] = Time.get_ticks_msec()
		mi.add_child(node)
		(mi.get_meta("nova_nodes") as Dictionary)[key] = node
		_perf_end("nshow:build", _tk)


## The most urgent block still owed a node, -1 when none in sight is (NOVA_NODE_WITHIN); those dropped since are forgotten.
## The order is made again as _nova_next_job's: when it is old, or used up and blocks came since.
func _nova_next_owed() -> int:
	var now := Time.get_ticks_usec()
	var late := now - _nova_owed_at_usec > int(NOVA_PICK_REFRESH_S * 1_000_000.0 * clampf(_nova_owed.size() / 1500.0, 1.0, 4.0))
	for attempt in 2:
		if late or _nova_owed_order.is_empty():
			for id: int in _nova_owed.keys():
				if not _nova_owed_stands(_nova_owed[id]):
					_nova_owed.erase(id)
			_nova_owed_order = nova_job_order(_nova_owed, _nova_owed_urgency, NOVA_PICK_KEEP)
			_nova_owed_at_usec = now
			late = false
		while not _nova_owed_order.is_empty():
			var id: int = _nova_owed_order.pop_back()
			if not _nova_owed.has(id):
				continue
			if not _nova_owed_stands(_nova_owed[id]):
				_nova_owed.erase(id)
				continue
			if _nova_owed_urgency(_nova_owed[id]) > NOVA_NODE_WITHIN:
				_nova_owed_order.append(id)  # out of sight, and so are those after it: looked at again at the next order
				return -1
			return id
		if _nova_owed.is_empty():
			break
	return -1


## Whether the block of [param entry] (_nova_owed's) is still laid on its chunk, without a node.
func _nova_owed_stands(entry: Array) -> bool:
	var mi := instance_from_id(int(entry[0])) as MeshInstance3D
	if mi == null or not mi.is_inside_tree() or int(mi.get_meta("nova_epoch", 0)) != int(entry[4]):
		return false
	var key: Array = entry[1]
	if (mi.get_meta("nova_laid", {}) as Dictionary).has(key):
		return true
	(mi.get_meta("nova_owed", {}) as Dictionary).erase(key)  # laid again later, it is owed again
	return false


## How urgent the node of [param entry] (_nova_owed's) is (nova_urgency).
func _nova_owed_urgency(entry: Array) -> float:
	var mi := instance_from_id(int(entry[0])) as MeshInstance3D
	if mi == null:
		return INF
	var cam := Vector3(_last_local_cam - mi.position)
	var box: AABB = entry[2]
	return nova_urgency(cam.distance_to(cam.clamp(box.position, box.end)), float(entry[3]) * _terrain_mult)


## How urgent an object [param away] metres from the camera and seen from [param view] metres is, lower is sooner:
## the share of its view distance it stands at. A model is seen from as far as its size allows (NovaScatter.view_of),
## so this goes by how big it is on screen: the boulder in front of the camera before one kilometres away.
static func nova_urgency(away: float, view: float) -> float:
	return (away + NOVA_NEAR_M) / maxf(view, 1.0)


## Whether the objects of scatter block [param key] (lay_chunk's) cast a shadow: their model's, in its layer
## (NovaScatter.SHADOW_MIN_PROUD_M).
func _nova_casts_shadow(key: Array) -> bool:
	var layer := int(key[3])
	if layer >= _nova_descs.size():
		return true
	var d: Dictionary = _nova_descs[layer]
	var shadows: PackedByteArray = d.get("shadows", PackedByteArray())
	var model := (d.meshes as Array).find(key[0])
	return model < 0 or model >= shadows.size() or shadows[model] == 1


## Lays the blocks chunk [param mi] (of [param mesh]) should carry and has not been given yet, and drops those
## it no longer should (_nova_wanted_blocks). A laying adds blocks to the chunk's: each block is laid whole and
## alone, so the blocks laid one walk after another are those a laying of the whole chunk would have given.
## A new mesh (another grid under the objects) or other layers start the chunk over: what was on its way
## is stopped and its answer dropped (a chunk rebuilt when a village's pads level its ground was laid twice).
func _nova_scatter_chunk(info: Dictionary, mesh: Mesh, mi: MeshInstance3D) -> void:
	if _nova_descs.is_empty() or not mesh.has_meta("nova_grid"):
		return
	# Most chunks carry nothing and stay so: 330 of them looked at every 30 m, a few near the camera
	# (session of 2026-12-22).
	if not mi.has_meta("nova_asked") and not mi.has_meta("nova_laid"):
		_nova_look_for_rock()
		if _nova_away(info, _nova_rock_m) > _nova_farthest_m * _terrain_mult + NOVA_RELAY_STEP_M:
			return
	if int(mi.get_meta("nova_mesh_id", 0)) != mesh.get_instance_id() \
			or int(mi.get_meta("nova_gen", -1)) != _nova_scatter_gen:
		_nova_clear_scatter(mi, int(mi.get_meta("nova_gen", -1)) == _nova_scatter_gen)
		mi.set_meta("nova_mesh_id", mesh.get_instance_id())
		mi.set_meta("nova_gen", _nova_scatter_gen)
		mi.set_meta("nova_nside", int(info.nside))
		mi.set_meta("nova_ipix", int(info.ipix))
	var laid_masks: PackedInt64Array = mi.get_meta("nova_laid_masks", PackedInt64Array())
	var asked: PackedInt64Array = mi.get_meta("nova_asked", PackedInt64Array())
	laid_masks.resize(_nova_descs.size())
	asked.resize(_nova_descs.size())
	var wanted := _nova_wanted_blocks(info, mi, asked)
	# Blocks gone out of reach: their objects and nodes go, a later look lays them again.
	var dropped := false
	for i in _nova_descs.size():
		if asked[i] & ~wanted[i] != 0:
			laid_masks[i] &= wanted[i]
			asked[i] &= wanted[i]
			dropped = true
	if dropped:
		var laid: Dictionary = mi.get_meta("nova_laid", {})
		for key: Array in laid.keys():
			if (asked[int(key[3])] >> int(key[1])) & 1 == 0:
				laid.erase(key)
	# Blocks come into reach: one laying for all of them.
	var missing := PackedInt64Array()
	missing.resize(_nova_descs.size())
	var any := false
	for i in _nova_descs.size():
		missing[i] = wanted[i] & ~asked[i]
		if missing[i] != 0:
			asked[i] |= missing[i]
			any = true
	mi.set_meta("nova_laid_masks", laid_masks)
	mi.set_meta("nova_asked", asked)
	if dropped or mi.has_meta("nova_laid"):
		_nova_queue_blocks(mi)
	if not any:
		return
	var descs := _nova_descs
	var gen := _nova_scatter_gen
	var epoch := int(mi.get_meta("nova_epoch", 0))
	var nside := int(info.nside)
	var ipix := int(info.ipix)
	var res := int(mesh.get_meta("nova_res"))
	var grid: PackedVector3Array = mesh.get_meta("nova_grid")
	var vid: PackedInt32Array = mesh.get_meta("nova_vid")
	var fine: Array = mesh.get_meta("nova_fine", [])
	var center: Vector3 = info.center
	var data := planet_data
	var mi_id := mi.get_instance_id()
	var cancels: Array = mi.get_meta("nova_cancels", [])
	var owed := PackedInt32Array()
	var cells := PackedInt64Array()
	cells.resize(_nova_descs.size())
	var views := PackedFloat32Array()
	views.resize(_nova_descs.size())
	for i in _nova_descs.size():
		if missing[i] != 0 and _nova_can_stand(mi, i):
			var r := int(NovaScatter.chunk_cells(nside, ipix, int(_nova_descs[i].nside)).get("r", 0))
			owed.append(i)
			cells[i] = r * r
			views[i] = _nova_descs[i].view_m
	for layers: PackedInt32Array in nova_job_layers(owed, cells, views):
		var masks := PackedInt64Array()
		masks.resize(_nova_descs.size())
		for i in layers:
			masks[i] = missing[i]
		var first := layers[0]
		var cancel := [false]
		cancels.append(cancel)
		_nova_job_seq += 1
		var job_id := _nova_job_seq
		var slot := [-1]  # the task's id, known only once it is added
		var job := func() -> void:
			slot[0] = PerfTasks.add_task("nova:scatter_chunk", func() -> void:
				# The zones and the ground kept clear round the chunk, read here and not on the main thread: their
				# modifier tiles may be decoded, the roads, pads and village beds gathered (as the chunk builders do).
				var zones := NovaScatter.zone_context(data, nside, ipix)
				var laid := NovaScatter.split_canals(NovaScatter.lay_chunk(descs, nside, ipix,
						NovaScatter.Ground.new(res, grid, vid, center, fine), zones, cancel, false, masks), descs, zones, data, center)
				PerfTasks.deferred("nova:scatter_done", _nova_scatter_done.bind(slot, job_id, mi_id, gen, epoch, cancel, masks,
						laid, zones.get("candidates", {}))))
			_nova_scatter_tasks[slot[0]] = cancel
		var boxes := _nova_block_boxes(mi, NovaScatter.layer_blocks(_nova_descs[first], nside, ipix))
		_nova_scatter_waiting[job_id] = [job, cancel, mi_id, first, masks,
				NovaScatter.nearest_block(boxes, missing[first], Vector3(_last_local_cam - mi.position)), layers]
	mi.set_meta("nova_cancels", cancels)
	_nova_pump_scatter()


## The layings that lay the layers [param owed] of a chunk, each a list of layers, the one seen from farthest first: as many
## together as look at no more than NOVA_JOB_CELLS cells. [param cells], [param views]: a layer's cells on the chunk, and from
## how far it is seen (m). Pure.
static func nova_job_layers(owed: PackedInt32Array, cells: PackedInt64Array, views: PackedFloat32Array) -> Array[PackedInt32Array]:
	var order := Array(owed)
	order.sort_custom(func(a: int, b: int) -> bool: return views[a] > views[b] or (views[a] == views[b] and a < b))
	var out: Array[PackedInt32Array] = []
	var room := -1
	for i: int in order:
		if out.is_empty() or cells[i] > room:
			out.append(PackedInt32Array())
			room = NOVA_JOB_CELLS
		out[-1].append(i)
		room = maxi(room - cells[i], 0)
	return out


## The most urgent waiting laying still wanted, taken off the urgency order (made again when it is older than
## NOVA_PICK_REFRESH_S or used up); -1 when none is. The unwanted ones met are dropped.
func _nova_next_job() -> int:
	var now := Time.get_ticks_usec()
	for attempt in 2:
		if attempt == 1 or _nova_pick_order.is_empty() \
				or now - _nova_pick_at_usec > int(NOVA_PICK_REFRESH_S * 1_000_000.0
						* clampf(_nova_scatter_waiting.size() / 1500.0, 1.0, 4.0)):
			# Used up: made again only for the layings that came since (the order held the most urgent of the
			# others, and a fresh one is due at NOVA_PICK_REFRESH_S anyway).
			if attempt == 1 and (now == _nova_pick_at_usec or _nova_job_seq == _nova_pick_seq):
				return -1
			for id: int in _nova_scatter_waiting.keys():
				if not _nova_job_wanted(_nova_scatter_waiting[id]):
					_nova_scatter_waiting.erase(id)
			_nova_pick_order = nova_job_order(_nova_scatter_waiting, _nova_job_urgency, NOVA_PICK_KEEP)
			_nova_pick_at_usec = now
			_nova_pick_seq = _nova_job_seq
		while not _nova_pick_order.is_empty():
			var id: int = _nova_pick_order.pop_back()
			if not _nova_scatter_waiting.has(id):
				continue
			if _nova_job_wanted(_nova_scatter_waiting[id]):
				return id
			_nova_scatter_waiting.erase(id)
	return -1


## How urgent waiting laying [param entry] is, by its nearest block (nova_urgency).
func _nova_job_urgency(entry: Array) -> float:
	var mi := instance_from_id(int(entry[2])) as MeshInstance3D
	if mi == null:
		return INF
	return nova_urgency(_last_local_cam.distance_to(mi.position + (entry[5] as Vector3)),
			float(_nova_descs[int(entry[3])].view_m) * _terrain_mult)


## The ids of the [param keep] most urgent of [param waiting] (id -> entry) by [param urgency] (entry -> float,
## lower is sooner; 0 = all of them), the most urgent LAST; ties by id, the oldest last. One pass that keeps
## the best few in order, not a sort of all: 1 200 sorted with a script comparator cost 20 ms. Pure.
static func nova_job_order(waiting: Dictionary, urgency: Callable, keep: int = 0) -> Array[int]:
	var us := PackedFloat64Array()  # the kept, most urgent first
	var ids: Array[int] = []
	for id: int in waiting:
		var u := float(urgency.call(waiting[id]))
		if keep > 0 and ids.size() >= keep and not (u < us[us.size() - 1] or (u == us[us.size() - 1]
				and id < ids[ids.size() - 1])):
			continue
		var at := us.bsearch(u, true)  # among the equal ones, after the older ids
		while at < ids.size() and us[at] == u and ids[at] < id:
			at += 1
		us.insert(at, u)
		ids.insert(at, id)
		if keep > 0 and ids.size() > keep:
			us.remove_at(us.size() - 1)
			ids.pop_back()
	ids.reverse()
	return ids


## Whether laying [param entry] (_nova_scatter_waiting's) is still worth it: its chunk is there and still wants
## some of its blocks.
func _nova_job_wanted(entry: Array) -> bool:
	var mi := instance_from_id(int(entry[2])) as MeshInstance3D
	if (entry[1] as Array)[0] or mi == null or not mi.is_inside_tree():
		return false
	var asked: PackedInt64Array = mi.get_meta("nova_asked", PackedInt64Array())
	var masks: PackedInt64Array = entry[4]
	for layer: int in entry[6]:
		if layer < asked.size() and asked[layer] & masks[layer] != 0 and _nova_can_stand(mi, layer):
			return true
	return false


## Whether scatter layer [param layer] can have objects on chunk [param mi]: its variant is one of those its first
## laying found round the chunk (NovaScatter.zone_context), or none has answered yet. A plateau of one colour used to
## be asked for the layers of the twelve others: 94 % of a landing's 14 700 layings laid nothing (2026-12-22).
func _nova_can_stand(mi: MeshInstance3D, layer: int) -> bool:
	var present: Dictionary = mi.get_meta("nova_present", {})
	var d: Dictionary = _nova_descs[layer]
	return present.is_empty() or present.has(d.variant) or bool(d.get("body_wide", false))


## Stops the layings running for nothing: their chunk gone (a finer mesh took its place as the camera came
## near), or their blocks left behind. They held one of the NOVA_SCATTER_MAX_TASKS for tens of seconds.
func _nova_stop_unwanted() -> void:
	for job_id: int in _nova_scatter_started:
		var entry: Array = _nova_scatter_started[job_id]
		if not _nova_job_wanted(entry):
			(entry[1] as Array)[0] = true


## Starts the waiting layings while fewer than NOVA_SCATTER_MAX_TASKS run, the most urgent first: the one whose
## nearest block is the nearest to coming into view (its distance minus its layer's view distance) — the rocks
## seen from afar before the pebbles at one's feet, and in front before behind. A laying no longer wanted is
## dropped.
func _nova_pump_scatter() -> void:
	if not Engine.is_editor_hint():
		ClientPerf.gauge("nova_waiting", _nova_scatter_waiting.size())
	var most := NOVA_SCATTER_MAX_TASKS * (2 if _cam_speed >= float(SPEED_LOD_STEPS[0][0]) else 1)  # the ground goes by fast
	while _nova_scatter_running < most and not _nova_scatter_waiting.is_empty():
		var _tk := _perf_begin()
		var best := _nova_next_job()
		_perf_end("npump:pick", _tk)
		if best < 0:
			return
		var entry: Array = _nova_scatter_waiting[best]
		_nova_scatter_waiting.erase(best)
		_nova_scatter_started[best] = entry
		_nova_scatter_running += 1
		_tk = _perf_begin()
		(entry[0] as Callable).call()
		_perf_end("npump:start", _tk)


## A laying's answer: the blocks of [param masks] it laid join the chunk's, those still wanted.
func _nova_scatter_done(slot: Array, job_id: int, mi_id: int, gen: int, epoch: int, cancel: Array,
		masks: PackedInt64Array, laid: Dictionary, present := {}) -> void:
	PerfTasks.wait(slot[0], "planet_terrain")
	_nova_scatter_tasks.erase(slot[0])
	_nova_scatter_started.erase(job_id)
	_nova_scatter_running = maxi(_nova_scatter_running - 1, 0)
	var mi := instance_from_id(mi_id) as MeshInstance3D
	if mi != null and gen == _nova_scatter_gen and int(mi.get_meta("nova_epoch", 0)) == epoch:
		mi.set_meta("nova_present", present)
	# nscat:* (debug_perf): the parts of a laying's hand-over (PerfTasks defer:nova:scatter_done).
	var _tk := _perf_begin()
	_nova_pump_scatter()
	_perf_end("nscat:pump", _tk)
	if mi == null or not mi.is_inside_tree():
		return
	var cancels: Array = mi.get_meta("nova_cancels", [])
	for k in cancels.size():
		if is_same(cancels[k], cancel):  # by identity: every flag reads [false]
			cancels.remove_at(k)
			break
	if cancel[0] or gen != _nova_scatter_gen or int(mi.get_meta("nova_epoch", 0)) != epoch:
		return
	_tk = _perf_begin()
	var asked: PackedInt64Array = mi.get_meta("nova_asked", PackedInt64Array())
	var laid_masks: PackedInt64Array = mi.get_meta("nova_laid_masks", PackedInt64Array())
	var have: Dictionary = mi.get_meta("nova_laid", {})
	for key: Array in laid:
		if (asked[int(key[3])] >> int(key[1])) & 1 == 1:
			have[key] = laid[key]
	for i in mini(masks.size(), laid_masks.size()):
		laid_masks[i] |= masks[i] & asked[i]
	# The layers that cannot stand here have nothing to lay: as good as laid.
	for i in laid_masks.size():
		if not _nova_can_stand(mi, i):
			laid_masks[i] = asked[i]
	mi.set_meta("nova_laid", have)
	mi.set_meta("nova_laid_masks", laid_masks)
	_perf_end("nscat:merge", _tk)
	_tk = _perf_begin()
	_nova_queue_blocks(mi)
	_perf_end("nscat:show", _tk)


## Takes every scatter object off chunk [param mi] and stops the layings on their way to it. [param keep]: its plants stay
## until they are laid again (_plants_kept).
func _nova_clear_scatter(mi: MeshInstance3D, keep := false) -> void:
	if keep:
		_plants_kept.keep(mi.get_meta("nova_nodes", {}), int(mi.get_meta("nova_nside")), int(mi.get_meta("nova_ipix")))
	for node: Node in (mi.get_meta("nova_nodes", {}) as Dictionary).values():
		node.queue_free()
	for stop: Array in mi.get_meta("nova_cancels", []):
		stop[0] = true
	mi.set_meta("nova_epoch", int(mi.get_meta("nova_epoch", 0)) + 1)
	for meta: StringName in [&"nova_laid", &"nova_nodes", &"nova_laid_masks", &"nova_asked", &"nova_boxes",
			&"nova_cancels", &"nova_owed", &"nova_present"]:
		mi.remove_meta(meta)


## Graphics > Terrain distance moved: the blocks are looked at again at once (more laid, or dropped), and the
## rocks already drawn fade in over their new distance (their nodes' range follows by itself: DrawRange).
func _nova_view_changed() -> void:
	_nova_laid_from = Vector3.INF
	for info: Dictionary in _active_chunks.values():
		var mi = info.get("mesh_instance")
		if mi is MeshInstance3D and is_instance_valid(mi):
			for node: Node in ((mi as MeshInstance3D).get_meta("nova_nodes", {}) as Dictionary).values():
				NovaScatter.set_view_mult(node as GeometryInstance3D, _terrain_mult)


## Re-lays the scatter of chunk [param mi] from scratch (Nova's game view, after a hand edit it cannot show by
## itself: a removed rock given back once its chunk was laid again without it).
func nova_relay_chunk(mi: MeshInstance3D) -> void:
	for info: Dictionary in _active_chunks.values():
		if info.get("mesh_instance") == mi and mi.mesh != null and mi.mesh.has_meta("nova"):
			_nova_clear_scatter(mi)
			_nova_scatter_chunk(info, mi.mesh, mi)
			return


## Re-lays the scatter of every shown chunk from the current settings (Nova dock). The ground
## needs nothing of the kind: its settings live in the material.
func nova_refresh_scatter() -> void:
	if planet_data == null or planet_data.nova == null:
		return
	_nova_read_descs(planet_data, true)


## Assemble a client-side visual chunk from a pre-computed [param mesh].
## Called on the main thread from _process_assemble_queue() after the mesh
## was generated on a WorkerThreadPool task.
## Handles MeshInstance3D creation, vegetation MultiMeshes, and point biomes.
func _assemble_visual_chunk(info: Dictionary, mesh: ArrayMesh, blocks: RefCounted = null) -> void:
	var _t0 := Time.get_ticks_usec()
	var key: String = info.key
	var lod: int = info.lod
	var chunk_center: Vector3 = info.center
	# Same warning as the server's collision (see _server_assemble_chunk): a
	# visual built on an ancestor tile is not persisted, but it IS shown.
	var _climbs := int(mesh.get_meta("provisional_climbs", 0))
	if _climbs > 0 and not info.get("_from_disk_cache", false):
		push_warning("[PlanetTerrain] CLIENT mesh %s lod%d built with %d vertex(es) on ancestor tiles"
				% [key, lod, _climbs] + " — the surface shown may differ from the server's collision")

	# Phased ClientPerf scopes: the heartbeat's `asm:*` totals say which part
	# of a chunk's assembly the main thread pays for.
	var _tk := _perf_begin()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.name = key
	mi.position = chunk_center
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var _wrap := 8192.0
	mi.set_instance_shader_parameter("chunk_origin_mod", Vector3(
		fposmod(chunk_center.x, _wrap),
		fposmod(chunk_center.y, _wrap),
		fposmod(chunk_center.z, _wrap)))
	# Full planet-local chunk centre for the terrain shader's true-radial normal (far terminator fix).
	mi.set_instance_shader_parameter("chunk_center_local", chunk_center)
	# Nova: the chunk's palette of variant ids (PlanetChunk.nova_palette), one for the whole chunk.
	if mesh.has_meta("nova_palette"):
		mi.set_instance_shader_parameter("nova_palette", mesh.get_meta("nova_palette"))
		# And the chunk centre's altitude, from doubles: the shader's wet band needs centimetres, which the
		# float32 centre (chunk_center_local) cannot give at a planet's radius.
		mi.set_instance_shader_parameter("nova_center_alt", chunk_center.length() - planet_data.radius)
	if _lod_morph_starts(info):
		var edges := _lod_morph_edges(info)
		mi.set_instance_shader_parameter("lod_morph", 1.0)
		mi.set_instance_shader_parameter("lod_morph_edges", edges[0])
		_morphing[key] = edges[1]
	# Star direction for the shader's celestial-layer star lighting (see _star_dir_world).
	mi.set_instance_shader_parameter("star_dir_world", _star_dir_world)
	# The chunk's vertex pitch (m), as PlanetChunk gates its features on it: where the crack network is too narrow
	# for this chunk to carve it, the ground shader paints it instead (terrain_biome.gdshaderinc, crack_paint).
	var pitch_nside := int(info.get("nside", 0))
	if pitch_nside > 0:
		mi.set_instance_shader_parameter("chunk_pitch_m", HEALPix.pixel_side_length(pitch_nside, planet_data.radius)
				/ float(maxi(planet_data.get_resolution_for_lod(lod, pitch_nside), 1)))
	# Born on the celestial layer when this planet is currently a distant body (star-lit), else local.
	mi.layers = GlobalsDefs.RENDER_MASK_CELESTIAL if _chunks_on_celestial else GlobalsDefs.RENDER_MASK_LOCAL
	if _sunlight() != Vector2(1.0, 0.0):
		mi.set_instance_shader_parameter("chunk_sunlight", _sunlight())
	if _chunks_on_celestial:
		FAR_GROUND.apply(mi, true)  # every ground lights itself from afar (FarGround)
	# Its air, at the body's current level of detail (see AtmosphereLod).
	if _atmosphere_lod != null:
		_set_far_air(mi, AtmosphereLod.chunk_params(planet_data.atmosphere_profile, _atmosphere_lod.level))
	_canyon_shadow_twin(mi, mesh)
	var _tkm := _perf_begin()
	_chunks_node.add_child(mi)
	info["mesh_instance"] = mi
	_perf_end("asm:enter", _tkm)
	_tkm = _perf_begin()
	_nova_dress_chunk(info, mesh, mi)
	_perf_end("asm:nova", _tkm)
	_tkm = _perf_begin()
	CANAL_WALLS.dress(mi, planet_data)
	CANYON_BLOCKS.dress(mi, planet_data, int(info.get("nside", 0)), int(info.get("ipix", -1)), lod_distance_of)
	_perf_end("asm:walls", _tkm)
	_tkm = _perf_begin()
	if blocks != null:
		PLATEAU_BLOCKS.hang(mi, blocks, planet_data, int(info.nside), _over_ground_without_blocks(info), lod_distance_of)
	_perf_end("asm:blocks", _tkm)
	if is_instance_valid(lava_runtime):
		lava_runtime.register_terrain_mesh(mi)
	_perf_end("asm:mesh", _tk)
	_tk = _perf_begin()

	# Editor, bare preview (editor_bare): the ground alone, none of the decor below.
	var decor := not (editor_bare and Engine.is_editor_hint())
	# ---------- Vegetation MultiMesh ----------
	if decor and not planet_data.vegetation_rules.is_empty():
		var dominated_lods: Array[int] = []
		for rule: VegetationRule in planet_data.vegetation_rules:
			print("[VEG] rule '%s' spawn_lod_levels=%s (size=%d)" % [
				rule.rule_name, rule.spawn_lod_levels, rule.spawn_lod_levels.size()])
			for l in rule.spawn_lod_levels:
				if not dominated_lods.has(l):
					dominated_lods.append(l)
		if not (lod in dominated_lods):
			if _active_chunks.size() < 10:
				print("[VEG] chunk %s: LOD %d not in dominated_lods %s — skipping vegetation" % [key, lod, dominated_lods])
		var _pz_veg := _get_chunk_populate_zones(info)
		if lod in dominated_lods and not _pz_veg.is_empty():
			var mm := PlanetVegetation.scatter_chunk_hp(
				planet_data,
				planet_data.vegetation_rules,
				info.nside, info.ipix,
				chunk_center,
				_pz_veg
			)
			if mm:
				var mmi := MultiMeshInstance3D.new()
				mmi.multimesh = mm
				mmi.name = key + "_veg"
				mmi.position = chunk_center
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				_chunks_node.add_child(mmi)
				info["vegetation"] = mmi

				# --- DEBUG: vegetation diagnostics ---
				var mesh_ref: Mesh = mm.mesh
				var aabb := mesh_ref.get_aabb() if mesh_ref else AABB()
				var t0 := mm.get_instance_transform(0) if mm.instance_count > 0 else Transform3D()
				print("[VEG_DEBUG] key=%s lod=%d instances=%d" % [key, lod, mm.instance_count])
				print("[VEG_DEBUG]   mmi.position=%s  mmi.global_pos=%s" % [mmi.position, mmi.global_position])
				print("[VEG_DEBUG]   mesh_aabb=%s  surfaces=%d" % [aabb, mesh_ref.get_surface_count() if mesh_ref else 0])
				print("[VEG_DEBUG]   instance[0].origin=%s  basis_scale=%s" % [t0.origin, t0.basis.get_scale()])
				if mesh_ref and mesh_ref.get_surface_count() > 0:
					var arr := mesh_ref.surface_get_arrays(0)
					var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX] if arr[Mesh.ARRAY_VERTEX] else PackedVector3Array()
					var norms = arr[Mesh.ARRAY_NORMAL]
					print("[VEG_DEBUG]   surface[0]: %d verts, has_normals=%s" % [verts.size(), norms != null])
					if verts.size() > 0:
						print("[VEG_DEBUG]   vert[0]=%s vert[-1]=%s" % [verts[0], verts[verts.size()-1]])
					var mat := mesh_ref.surface_get_material(0)
					print("[VEG_DEBUG]   material[0]=%s" % [mat])
				# --- END DEBUG ---

	# ---------- Meadow grass scatter ----------
	if decor and lod <= MeadowSteppeMeadowTerrain.GRASS_MAX_LOD:
		var _pz_grass := _get_chunk_populate_zones(info)
		var _has_meadow := _zones_have_biome(_pz_grass, MeadowSteppeMeadowTerrain.BIOME_TYPE)
		_has_meadow = _has_meadow and not _grass.replaces_meadow(planet_data)
		if _has_meadow:
			_scatter_meadow(info, mi, _pz_grass)

	# ---------- Forest tree scatter ----------
	if decor and lod <= ForestTemperateForestSpawner.get_max_lod():
		var _pz_forest := _get_chunk_populate_zones(info)
		var _has_forest := _zones_have_biome(_pz_forest, ForestTemperateForestTerrain.BIOME_TYPE)
		if _has_forest:
			_scatter_forest(info, mi, _pz_forest, planet_data.get_chunk_linear_features(_get_export_ipix(info)))

	_perf_end("asm:flora", _tk)
	_tk = _perf_begin()
	# ---------- Railway: rail modules + their collision boxes ----------
	# The bed itself is part of the chunk mesh/shape; the modules are instanced
	# here, one MultiMesh per stretch of track (see RailwayTrack), and stand on
	# box colliders in their own body. The transforms are computed once and
	# shared by both.
	if decor and lod <= RailwaySettings.RAIL_MAX_LOD and planet_data.has_railways():
		var rail_groups: Array = RailwayTrack.rail_groups(mesh, planet_data, info.nside, info.ipix,
				chunk_center, lod)
		if not rail_groups.is_empty():
			var rails := Node3D.new()
			rails.name = key + "_rails"
			rails.position = chunk_center
			var corners_rail: Array = HEALPix.get_pixel_corners(info.nside, info.ipix)
			var rail_diag: float = (corners_rail[0] * planet_data.radius).distance_to(
				corners_rail[2] * planet_data.radius)
			var rail_far: float = minf(rail_diag * RailwaySettings.RAIL_VISIBILITY_DIAG,
					RailwaySettings.RAIL_FAR_VISIBILITY_M)
			for grp in rail_groups:
				var rail_mmi := MultiMeshInstance3D.new()
				rail_mmi.multimesh = grp["mm"]
				rail_mmi.position = grp["center"]
				rail_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				# One node per module tier, each visible in its own distance
				# band (see RailwayTrack.build_multimeshes): the renderer
				# picks the tier per group, the coarsest one up to the chunk's
				# own limit.
				var r_end: float = float(grp["range_end"])
				DrawRange.track(rail_mmi, "structures_distance", float(grp["range_begin"]),
					rail_far if r_end <= 0.0 else minf(r_end, rail_far))
				rail_mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
				rail_mmi.layers = mi.layers
				rails.add_child(rail_mmi)
			_chunks_node.add_child(rails)
			info["railway_rails"] = rails
			if lod == 0:
				var rail_body := RailwayTrack.make_collision_body(
					planet_data, info.nside, info.ipix, chunk_center, key)
				if rail_body:
					_chunks_node.add_child(rail_body)
					info["railway_rails_col"] = rail_body

	_perf_end("asm:rails", _tk)
	_tk = _perf_begin()
	# asm:zones split (debug_perf): asm:caves, asm:volcano, asm:dm, asm:fumaroles, asm:scree.
	var _ztk := _perf_begin()
	# ---------- Point-biome 3D instances at close LODs ----------
	if decor and lod <= 2:
		var _pz_point := _get_chunk_populate_zones(info)
		var _spawned_from_pz := false
		if not _pz_point.is_empty():
			_spawned_from_pz = true
			for pz in _pz_point:
				var bt: String = pz.get("biome_type", "")
				var zbd := planet_data.get_biome_by_type(bt)
				if zbd == null:
					continue
				# Volcanoes and fumaroles are procedural kinds of their own now
				# (VolcanoFeatures, FumaroleSpawner): only the caves are left here.
				if not CaveTerrain.is_cave_biome(zbd):
					continue
				# Build a compatible zone dict for spawners.
				var zone: Dictionary = pz.duplicate()
				if not zone.has("biome_index") and zbd:
					zone["biome_index"] = zbd.biome_index
				# For point coverage, use lon/lat directly.
				if pz.get("coverage", "") == "point":
					if not zone.has("polygon") and zone.has("lon") and zone.has("lat"):
						zone["polygon"] = PackedVector2Array([Vector2(zone["lon"], zone["lat"])])
				var cave_node := CaveSpawner.spawn(planet_data, info, zone)
				if cave_node:
					_chunks_node.add_child(cave_node)
					info["cave"] = cave_node
	_perf_end("asm:caves", _ztk)
	_ztk = _perf_begin()
	_acquire_volcano_nodes(info)
	_perf_end("asm:volcano", _ztk)
	_ztk = _perf_begin()
	_acquire_dm_chains(info)
	_perf_end("asm:dm", _ztk)
	_ztk = _perf_begin()
	# Fumarole vents: decoration of the finest LOD (FumaroleSpawner).
	if decor and lod == 0 and not is_server and planet_data.has_fumaroles():
		var fum := FumaroleSpawner.build(planet_data, int(info.nside), int(info.ipix),
				chunk_center, true)
		if fum:
			_chunks_node.add_child(fum)
			info["fumaroles"] = fum
	_perf_end("asm:fumaroles", _ztk)
	_ztk = _perf_begin()
	# Rocky terrain scree: decoration of the finest LOD (RockFieldScree), placed
	# by the chunk worker into the mesh's "rock_scree" meta.
	if decor and lod == 0 and not is_server and info.has("mesh_instance") and info.mesh_instance:
		var _scree := RockFieldScree.build(info.mesh_instance.mesh, chunk_center)
		if _scree:
			_chunks_node.add_child(_scree)
			info["rock_scree"] = _scree
	_perf_end("asm:scree", _ztk)
	_perf_end("asm:zones", _tk)
	# Its own scope: road bridges AND railway viaducts are built here, on the
	# main thread, and asm:zones alone could not tell them from the point-biome
	# spawners above (2026-09-24: 100-130 ms per chunk while travelling).
	_tk = _perf_begin()
	if decor:
		_spawn_bridges(info)
	_perf_end("asm:bridges", _tk)
	_tk = _perf_begin()
	# Save terrain mesh to disk cache for future restarts — but ONLY if the
	# chunk's export elevation tile is actually available. If the .r32 tile was
	# missing/unreadable when the mesh was built, generate_mesh_healpix sampled the flat
	# equirect fallback, collapsing high plateaus toward sea level (the tarsis_3
	# "terrain 3-6 km below the props" bug). Persisting such a mesh makes the bad
	# bake "valid" forever, while the editor (fresh regen) and server collision
	# (already guarded in _create_chunk) stay correct. Skip the write so the
	# chunk regenerates once the tile is resident. Mirrors the server guard.
	# The ready-made road mesh (meta "roads_mesh", built by the worker) is
	# written to the cache file WITH the chunk mesh, on purpose: a cache load
	# then finds it too, and _split_road_surfaces skips the RenderingServer
	# readback for those chunks as well (~15 ms a chunk when a wave of cached
	# chunks came back at once, 2026-09-25). Cache files written before it
	# existed have no meta and take the readback path.
	var _roads_mesh: ArrayMesh = null
	if mesh and mesh.has_meta("roads_mesh"):
		_roads_mesh = mesh.get_meta("roads_mesh")
	if info.has("_cache_pending"):
		# Gate on the SAME pyramid tile the mesh sampled (coarse chunks read a
		# coarse tile, not the finest), so a good coarse bake isn't rejected.
		var _ht := TileResidency.chunk_tile(planet_data, info.nside, info.ipix)
		# has_usable_tile : sur un pack creux une tuile absente est normale, et refuser
		# d'y cacher le mesh empêcherait le cache de se remplir.
		# Nor a chunk on a line whose profile is still waiting for its tiles:
		# it carries the terrain-hugging ribbon now and the bed later.
		var _ok := _ht.x >= 0 and planet_data.has_usable_tile(_ht.x, _ht.y) \
				and _persistable(mesh) \
				and not planet_data.chunk_cache_ineligible(info.nside, info.ipix, true)
		var _pending := String(info["_cache_pending"])
		info.erase("_cache_pending")
		if not _pending.is_empty():
			# Written by the mesh worker: publishing it is a rename.
			if _ok:
				_chunk_cache.commit_pending(_pending, key, lod, int(info.get("stitch", 0)), true)
			else:
				ChunkDiskCache.discard_pending(_pending)
		elif _ok:
			_chunk_cache.save_mesh(key, lod, mesh, int(info.get("stitch", 0)))

	# The road slabs and beds on their own node (after the cache write: the
	# cached mesh keeps every surface), so they can be hidden on a coarse
	# chunk the moment a finer one covers part of its area — the coarse
	# ribbon rides the coarse relief, metres to tens of metres from the fine
	# one, and a coarse chunk lingers while its other children load.
	_perf_end("asm:cache", _tk)
	_tk = _perf_begin()
	_split_road_surfaces(info, mi, mesh, _roads_mesh)
	if level_sea != null:
		level_sea.split_from(info, mi, mesh)
	_active_chunks[key] = info
	_count_active_descendant(info.nside, info.ipix, 1)
	_refresh_road_visibility_around(info.nside, info.ipix)
	_perf_end("asm:roads", _tk)
	var _elapsed_ms := (Time.get_ticks_usec() - _t0) / 1000.0
	if PropNet.prof_on:
		PropNet.prof_asm_calls += 1
		PropNet.prof_asm_usec += int(_elapsed_ms * 1000.0)
	var _cache_tag := " [from cache]" if info.get("_from_disk_cache", false) else ""
	# print("[PlanetTerrain] _assemble_visual_chunk '%s' lod=%d res=%d took %.1f ms (active=%d)%s" % [
	# 	key, lod, res, _elapsed_ms, _active_chunks.size(), _cache_tag])


## Create a server-side collision chunk.  No visual mesh is generated.
## Still synchronous — servers don't have visual freeze concerns.
func _create_chunk(info: Dictionary) -> void:
	var _t0 := Time.get_ticks_usec()
	var key: String = info.key
	var lod: int = info.lod
	var res := planet_data.get_resolution_for_lod(lod, info.get("nside", 0))

	# ---------- Server: collision shape for LOD 0–1 ----------
	if is_server and lod <= 1:
		var shape: ConcavePolygonShape3D = null
		var _col_from_cache := false
		# Check disk cache first
		if _chunk_cache and not planet_data.chunk_cache_ineligible(info.nside, info.ipix):
			shape = _chunk_cache.load_collision(key, lod)
			# Reject shapes baked from fallback heights (see _cached_geom_valid).
			if shape != null and not _cached_shape_valid(shape, info.nside, info.ipix, key):
				shape = null
			_col_from_cache = shape != null
		if shape == null:
			@warning_ignore("integer_division")
			var col_res := maxi(res / 2, 4)
			shape = PlanetChunk.generate_collision_shape_healpix(
				planet_data,
				info.nside, info.ipix,
				col_res
			)
		if shape:
			var body := _make_chunk_collision_body(key, info.nside, info.ipix, shape)
			add_child(body)
			info["collision_shape"] = body  # freed by _remove_chunk
			# Save to disk if generated with real recipe heights
			if not _col_from_cache and _chunk_cache:
				var _epd := planet_data.export_nside
				var _eip := info.ipix as int
				var _cns := info.nside as int
				while _cns > _epd:
					_eip = HEALPix.parent_pixel(_eip)
					_cns /= 2
				while _cns < _epd:
					_eip *= 4
					_cns *= 2
				if planet_data.is_chunk_cached("hp_n%d_p%d" % [_epd, _eip]) \
						and _persistable(shape) \
						and not planet_data.chunk_cache_ineligible(info.nside, info.ipix):
					_chunk_cache.save_collision(key, lod, shape)

		# Server also needs cave/fumarole collision so players don't fall through.
		var _pz_srv := _get_chunk_populate_zones(info)
		var _srv_spawned_from_pz := false
		if not _pz_srv.is_empty():
			_srv_spawned_from_pz = true
			for pz_s in _pz_srv:
				var bt_s: String = pz_s.get("biome_type", "")
				var zbd_s := planet_data.get_biome_by_type(bt_s)
				if zbd_s == null:
					continue
				if not CaveTerrain.is_cave_biome(zbd_s):
					continue
				var zone_s: Dictionary = pz_s.duplicate()
				if not zone_s.has("biome_index") and zbd_s:
					zone_s["biome_index"] = zbd_s.biome_index
				if pz_s.get("coverage", "") == "point":
					if not zone_s.has("polygon") and zone_s.has("lon") and zone_s.has("lat"):
						zone_s["polygon"] = PackedVector2Array([Vector2(zone_s["lon"], zone_s["lat"])])
				var cave_node := CaveSpawner.spawn(planet_data, info, zone_s)
				if cave_node:
					_chunks_node.add_child(cave_node)
					info["cave"] = cave_node

	# The server needs bridges too: the deck carries the ONLY collision over a
	# chasm. Without it a vehicle drives along the road ribbon — which flies over
	# the gorge at rim altitude — and falls straight through.
	_spawn_bridges(info)

	_active_chunks[key] = info
	# Ce print sortait une ligne PAR CHUNK : chaque print traverse le pont OpenTelemetry
	# et coûte des millisecondes, donc il mesurait surtout son propre coût.
	if PropNet.prof_on:
		var _elapsed_ms := (Time.get_ticks_usec() - _t0) / 1000.0
		PropNet.prof_col_calls += 1
		PropNet.prof_col_usec += int(_elapsed_ms * 1000.0)


## Rattrape les travées que la planification avait dû refuser faute de tuile d'élévation.
##
## Pourquoi cela existe : warm_bridge_plans() tourne dans initialize(), et un serveur qui
## vient de redémarrer a un cache de tuiles VIDE. Sans rattrapage il imprimait
## "0 bridge plan(s) — 37 skipped" et gardait ce verdict toute la session, alors que le
## tablier porte la SEULE collision au-dessus d'un gouffre : le joueur traversait un pont
## que son client, cache chaud, lui affichait normalement.
##
## Cadencé, pas par frame : la planification lit des tuiles, et rien ne presse à 60 Hz.
func _poll_starved_bridge_plans() -> void:
	if planet_data == null or not planet_data.bridge_plans_incomplete():
		return
	var now := Time.get_ticks_msec()
	if now < _next_bridge_retry_ms:
		return
	_next_bridge_retry_ms = now + BRIDGE_CATCH_UP_MS
	var born := planet_data.retry_starved_bridge_plans(BRIDGE_SERVER_BUDGET_USEC if is_server else BRIDGE_CLIENT_BUDGET_USEC)
	if born.is_empty():
		return
	# The road built there runs down into the chasm: laid again, cut open under the deck and its ramps.
	var tiles := planet_data.bridge_plan_tiles(born)
	_grade_reborn_tiles.merge(tiles)
	_grade_generation += 1
	_rebuild_chunks_on_tiles(tiles, -1, "a crossing planned late")
	if not is_server:
		return  # its decks come with the chunks
	# Un plan né en retard ne se pose pas tout seul : les chunks qui le possèdent sont déjà
	# résidents et ne rappelleront pas _spawn_bridges. On repasse dessus — l'appel est
	# idempotent (il saute les travées dont le tablier existe déjà).
	for key: String in _server_collision_chunks.keys():
		var ipix := _parse_ipix_from_key(key)
		if ipix < 0:
			continue
		var nside := _parse_nside_from_key(key)
		if nside <= 0:
			nside = planet_data.export_nside
		_spawn_bridges({"key": key, "nside": nside, "ipix": ipix, "lod": 0})


## Rattrape les lignes profilées (voies ferrées, routes à pente bornée) que warm_grade_profiles()
## avait dû laisser sans profil faute de tuiles.
##
## Pourquoi cela existe : une voie de 600 km (tarsis_3) traverse ~190 tuiles d'export, à
## ~150 ms la tuile sur le réseau — le préchargement de 5 s n'en ramène qu'un tiers, et
## le verdict « 0 profil » tenait toute la session : le lit suivait le terrain et la
## voie s'enfonçait dans la colline là où le profil aurait creusé un tunnel. Ici, une
## fois les tuiles arrivées (elles sont en file sur le fil de streaming), le profil naît
## et les chunks déjà bâtis sur la ligne sont refaits : leur lit, leurs tranchées et
## leurs tunnels sont cuits DANS le mesh et la collision, pas posés à côté.
##
## Cadencé comme les ponts, des deux côtés : le client cuit le lit dans ses meshes, le
## serveur dans sa collision.
func _poll_starved_grade_profiles() -> void:
	if planet_data == null or not planet_data.grade_profiles_incomplete():
		return
	var now := Time.get_ticks_msec()
	if now < _next_grade_retry_ms:
		return
	_next_grade_retry_ms = now + BRIDGE_RETRY_INTERVAL_MS
	var born := planet_data.retry_starved_grade_profiles()
	if born.is_empty():
		return
	var tiles := {}
	for fid: int in born:
		tiles.merge(planet_data.grade_line_export_tiles(fid))
	_grade_reborn_tiles.merge(tiles)
	_grade_generation += 1
	_rebuild_chunks_on_tiles(tiles)


## Does chunk (nside, ipix) stand on one of [param tiles]?
##
## [param tiles_nside] is the level the keys of [param tiles] are stated at —
## the export level by default (a line's tiles), or the finest level for the
## pixels a terrain pad reaches.
func _chunk_touches_tiles(nside: int, ipix: int, tiles: Dictionary,
		tiles_nside: int = -1) -> bool:
	if tiles.is_empty() or nside <= 0 or ipix < 0:
		return false
	var export_nside: int = tiles_nside if tiles_nside > 0 else planet_data.export_nside
	if nside >= export_nside:
		var e := ipix
		var ns := nside
		while ns > export_nside:
			e >>= 2
			ns >>= 1
		return tiles.has(e)
	var shift := 0
	var ns := nside
	while ns < export_nside:
		shift += 2
		ns <<= 1
	for t: int in tiles:
		if (t >> shift) == ipix:
			return true
	return false


## Throw away and rebuild every resident chunk standing on [param tiles]:
## the client's visual chunks (removed; _update_terrain queues them again),
## the server's collision chunks (kept until the residency has reloaded them) and
## the tasks in flight on either side (their result is dropped, then
## queued again). Idempotent for anything not on the tiles.
##
## [param runtime_ground]: the rebuild is for the ground laid at run time (a pad, a village, a cave): a client
## chunk on screen whose mesh already has it as it is now (drawn from a cache file built with it,
## _runtime_ground_fits) stays.
func _rebuild_chunks_on_tiles(tiles: Dictionary, tiles_nside: int = -1,
		why: String = "a profiled line born late", skip: Dictionary = {}, runtime_ground: bool = false) -> void:
	if tiles.is_empty():
		return
	# Out of the tree nothing is drawn any more, and _exit_tree has already joined every task. A village's
	# mine and pads give their ground back as the game quits (the mine at PREDELETE, after every _exit_tree):
	# the chunks they queued were never joined, and each waited for its mesh read back through the
	# RenderingServer, which the main thread no longer flushes — the client froze on quit, 2026-11-24.
	if not is_inside_tree():
		return
	var n := 0
	# Which grids the rebuilt chunks were on. A pad is only CARVED on
	# hp_nside == 1 << max_quadtree_depth (GradeBed.carve_enabled); anything
	# coarser only gets the clamp, so this line is what tells a "the ground is
	# still in my building" report apart: LOD and nside are independent here
	# (lod comes from camera distance, nside from the quadtree depth), so
	# being on LOD 0 does not mean being on the grid the pad is cut into.
	var by_nside := {}
	if is_server:
		for key: String in _server_collision_chunks.keys().duplicate():
			if skip.has(key):
				continue
			if _chunk_touches_tiles(_parse_nside_from_key(key), _parse_ipix_from_key(key),
					tiles, tiles_nside):
				by_nside[_parse_nside_from_key(key)] = int(by_nside.get(_parse_nside_from_key(key), 0)) + 1
				_keep_chunk_until_rebuilt(key)
				n += 1
		for key: String in _server_chunk_tasks.keys():
			if skip.has(key):
				continue
			if _chunk_touches_tiles(_parse_nside_from_key(key), _parse_ipix_from_key(key),
					tiles, tiles_nside):
				_server_chunk_tasks[key]["evicted"] = true
				_server_chunk_tasks[key]["reload"] = true
				n += 1
		if n > 0:
			_apply_residency()
	else:
		# Rebuilt as a SWAP, not removed: removing took the mesh, the
		# vegetation, the rails and the collision off screen at once, and the
		# ground under the player stayed a hole until the rebuild came back —
		# seconds on a rail chunk. The old chunk stays until its replacement
		# is assembled.
		var kept := 0
		for key: String in _active_chunks.keys().duplicate():
			var info: Dictionary = _active_chunks[key]
			if _chunk_touches_tiles(int(info.get("nside", 0)), int(info.get("ipix", -1)),
					tiles, tiles_nside):
				if runtime_ground:
					var _rg_have: Dictionary = info.get("runtime_ground", {})
					var _rg_now := planet_data.runtime_ground_of_chunk(int(info.nside), int(info.ipix))
					if _runtime_ground_fits(_rg_have, _rg_now):
						kept += 1
						continue
					_say_runtime_ground_diff(info, "on screen", _rg_have, _rg_now)
				var k := "n%d/lod%d" % [int(info.get("nside", 0)), int(info.get("lod", -1))]
				by_nside[k] = int(by_nside.get(k, 0)) + 1
				_requeue_as_swap(info)
				n += 1
		# Tasks already running were stamped with the old generation and are
		# dropped at assembly; the backlog is stamped when it is submitted.
		if kept > 0 and n == 0:
			print("[PlanetTerrain] %d chunk(s) of '%s' already drawn with %s — none rebuilt"
					% [kept, planet_data.planet_name, why])
	if n == 0:
		return
	print("[PlanetTerrain] %d chunk(s) of '%s' rebuilt on the %d tile(s) of %s %s — finest grid: n%d"
			% [n, planet_data.planet_name, tiles.size(), why, str(by_nside),
			1 << planet_data.max_quadtree_depth])


## Queue a rebuild of the visual chunk [param info] that keeps it on screen
## until the new mesh is assembled (see the swap in the assembly loop).
func _requeue_as_swap(info: Dictionary) -> void:
	var key: String = info.key
	# A build of this key already waiting was queued as a plain one: at
	# assembly it would be skipped as a duplicate of the chunk on screen, and
	# the chunk would keep its old ground for good.
	for item: Dictionary in _mesh_task_backlog:
		if item.key == key:
			item["_swap"] = true
	for ek in _recipe_waiters:
		if _recipe_waiters[ek].has(key):
			_recipe_waiters[ek][key]["_swap"] = true
	_try_create_or_defer({
		"key": key,
		"nside": int(info.nside),
		"ipix": int(info.ipix),
		"depth": int(info.get("depth", 0)),
		"center": info.center,
		"lod": int(info.lod),
		# Drawn from a stand-in file (_stand_in_stitch): rebuilt with the stitch it was asked with.
		"stitch": int(info.get("_stitch_asked", info.get("stitch", 0))),
		"_swap": true,
	})


# ------------------------------------------------------------------
# Terrain pads (levelled platforms under buildings)
# ------------------------------------------------------------------

## Register or move the pad [param rec] and rebuild the chunks it reaches.
## Called by TerrainPad, which is the only thing that builds a record.
func register_terrain_pad(rec: Dictionary) -> void:
	if planet_data == null:
		return
	if _pad_batch_open:
		_pad_batch.append(planet_data.pad_with_measure(rec))
		return
	# pad:* on the [CPerf+] heartbeat (debug_perf): the phases of a pad's registration.
	var tok := _perf_begin()
	var dirty := planet_data.register_pad(rec)
	if tok != 0:
		_perf_end("pad:data", tok)
		var phases := planet_data.take_pad_phases()
		for phase: String in phases:
			_perf_end("pad:" + phase, Time.get_ticks_usec() - int(phases[phase]))
	tok = _perf_begin()
	_pads_changed(dirty)
	_perf_end("pad:changed", tok)
	# Touching pads it pulled onto its level (or released): their buildings must sit on it.
	tok = _perf_begin()
	_announce_caught_up_pads()
	_perf_end("pad:announce", tok)


## Until [method end_terrain_pad_batch], add the pads registered to [param recs], measured, instead of
## registering them: [method register_terrain_pad_batch] does, for all of them in one pass. Closed again
## before the caller's frame ends, so that nothing else ever finds its pad held.
func begin_terrain_pad_batch(recs: Array) -> void:
	_pad_batch_open = true
	_pad_batch = recs


func end_terrain_pad_batch() -> void:
	_pad_batch_open = false
	_pad_batch = []


## CLIENT: register the pad [param rec] of [param pad] soon, not now. Its relief is measured on a worker
## (PlanetData._pad_stats_on), then it is registered in a share of a frame's pads (PAD_SHARE), and
## [param pad] is told (_on_pad_registered). A village's 103 pads arriving with its props were each
## measured and levelled on the main thread, ~8 ms a pad, 100-250 ms frames (2026-11-29 preprod log).
## The pad stays what it was (or none) meanwhile: the client only draws the ground, the server levels it.
func queue_terrain_pad(rec: Dictionary, pad: Node) -> void:
	if planet_data == null:
		return
	_pad_queue_gen += 1
	_pad_queue[str(rec["uuid"])] = {"rec": rec, "pad": pad, "gen": _pad_queue_gen, "sent": false}
	if not _pad_pumping and is_inside_tree():
		# A signal, not a coroutine: a terrain freed with pads in its queue drops the connection with it,
		# where an awaiting coroutine would resume on a freed instance.
		_pad_pumping = true
		get_tree().process_frame.connect(_pump_pad_queue)


## SERVER: register the pad [param rec] of [param pad] with the others applied within server_pad_window_ms,
## SERVER_PAD_SHARE a frame, each share one PlanetData.register_pads (one levelling, one road-cut merge) and
## one rebuild of the chunks under it; then [param pad] is told (_on_pad_registered: it seats its building).
## A village's 116 buildings streaming in after a cold boot registered their pads one by one: 94 rebuilds
## of the village's chunks, and the one under a player's home built last, after they had stepped out of
## it onto nothing (2026-11-29 local server log).
func batch_terrain_pad(rec: Dictionary, pad: Node) -> void:
	if planet_data == null:
		return
	var uuid := str(rec["uuid"])
	for i in range(_srv_pads.size() - 1, -1, -1):
		if str((_srv_pads[i]["rec"] as Dictionary)["uuid"]) == uuid:
			_srv_pads.remove_at(i)  # moved again before its turn: its last record goes
	if _srv_pads.is_empty():
		_srv_pads_since_ms = Time.get_ticks_msec()
	_srv_pads.append({"rec": rec, "pad": pad})
	if not _srv_pads_pumping and is_inside_tree():
		_srv_pads_pumping = true
		get_tree().process_frame.connect(_pump_server_pads)


## SERVER: whether the pad [param uuid] waits for batch_terrain_pad's batch.
func is_terrain_pad_batched(uuid: String) -> bool:
	return _srv_pads.any(func(e: Dictionary) -> bool: return str((e["rec"] as Dictionary)["uuid"]) == uuid)


func _pump_server_pads() -> void:
	if not _srv_pads.is_empty() and Time.get_ticks_msec() - _srv_pads_since_ms >= server_pad_window_ms:
		var share: Array = _srv_pads.slice(0, SERVER_PAD_SHARE)
		_srv_pads = _srv_pads.slice(SERVER_PAD_SHARE)
		var tok := _perf_begin()
		_pads_changed(planet_data.register_pads(share.map(func(e: Dictionary) -> Dictionary: return e["rec"])))
		_announce_caught_up_pads()
		_perf_end("pad:server_share", tok)
		for entry: Dictionary in share:
			var pad: Variant = entry["pad"]
			if is_instance_valid(pad) and (pad as Node).has_method("_on_pad_registered"):
				pad._on_pad_registered(entry["rec"])
	if _srv_pads.is_empty():
		_srv_pads_pumping = false
		get_tree().process_frame.disconnect(_pump_server_pads)


## CLIENT: whether the pad [param uuid] waits in queue_terrain_pad's queue.
func is_terrain_pad_queued(uuid: String) -> bool:
	return _pad_queue.has(uuid)


## Once a frame while pads wait: send the new ones to be measured, take the measures done, register a share.
func _pump_pad_queue() -> void:
	var tok := _perf_begin()
	_send_pad_measures()
	_collect_pad_measures()
	_register_pad_share()
	_perf_end("pad:queue", tok)
	if _pad_queue.is_empty() and _pad_jobs.is_empty() and _pad_ready.is_empty():
		_pad_pumping = false
		get_tree().process_frame.disconnect(_pump_pad_queue)


## The pads queued since the last frame, measured together on one worker.
func _send_pad_measures() -> void:
	var items: Array = []
	for uuid: String in _pad_queue:
		var entry: Dictionary = _pad_queue[uuid]
		if not entry["sent"]:
			entry["sent"] = true
			items.append({"uuid": uuid, "gen": entry["gen"], "rec": entry["rec"]})
	if items.is_empty():
		return
	# The beds as published now: an array is never edited, only replaced, so the worker may read it. A bed
	# published meanwhile makes register_pads measure that pad again itself (measured_on).
	var job := {"items": items, "beds": planet_data.village_beds_published(), "out": []}
	var data := planet_data
	job["id"] = PerfTasks.add_task("terrain:pad_measure", func() -> void:
		var out: Array = []
		for item: Dictionary in job["items"]:
			out.append(data.measure_pad_on(item["rec"], job["beds"]))
		job["out"] = out)
	_pad_jobs.append(job)


func _collect_pad_measures() -> void:
	for i in range(_pad_jobs.size() - 1, -1, -1):
		var job: Dictionary = _pad_jobs[i]
		if not WorkerThreadPool.is_task_completed(int(job["id"])):
			continue
		PerfTasks.wait(int(job["id"]), "planet_terrain")
		_pad_jobs.remove_at(i)
		var out: Array = job["out"]
		for k in (job["items"] as Array).size():
			var item: Dictionary = job["items"][k]
			var entry: Variant = _pad_queue.get(item["uuid"])
			if entry == null or int(entry["gen"]) != int(item["gen"]):
				continue  # moved again since (a newer measure is on its way), or gone
			_pad_queue.erase(item["uuid"])
			var rec: Dictionary = (item["rec"] as Dictionary).duplicate()
			var stats: Dictionary = out[k] if k < out.size() else {}
			if not stats.is_empty():
				rec["measured"] = stats
				rec["measured_on"] = job["beds"]
			_pad_ready.append({"rec": rec, "pad": entry["pad"]})


func _register_pad_share() -> void:
	if _pad_ready.is_empty():
		return
	var share: Array = _pad_ready.slice(0, PAD_SHARE)
	_pad_ready = _pad_ready.slice(PAD_SHARE)
	register_terrain_pads_share(share.map(func(r: Dictionary) -> Dictionary: return r["rec"]))
	if _pad_ready.is_empty():
		terrain_pad_shares_done()  # the chunks under this frame's measures rebuilt once
	for ready: Dictionary in share:
		var pad: Variant = ready["pad"]
		if is_instance_valid(pad) and (pad as Node).has_method("_on_pad_registered"):
			pad._on_pad_registered(ready["rec"])


## Register in one pass a share of the pads held by a batch (PlanetData.register_pads). The chunks they
## make stale wait for [method terrain_pad_shares_done], so that a whole layout rebuilds them once.
func register_terrain_pads_share(recs: Array) -> void:
	if planet_data != null:
		_pad_shares_dirty.merge(planet_data.register_pads(recs))


func terrain_pad_shares_done() -> void:
	var dirty := _pad_shares_dirty
	_pad_shares_dirty = {}
	_pads_changed(dirty)
	_announce_caught_up_pads()


## Drop the pad [param uuid] and give its ground back its natural relief.
func unregister_terrain_pad(uuid: String) -> void:
	_pad_queue.erase(uuid)  # waiting for its measure: it never registers
	for i in range(_srv_pads.size() - 1, -1, -1):
		if str((_srv_pads[i]["rec"] as Dictionary)["uuid"]) == uuid:
			_srv_pads.remove_at(i)  # waiting for its batch: it never registers
	if planet_data == null:
		return
	_runtime_ground_went("pad:" + uuid)
	_pads_changed(planet_data.unregister_pad(uuid), {}, "a building pad", false)
	_announce_caught_up_pads()


## Finest-level pixels each cave registered at run time reaches, by placement id ("mine:<id>" for a mine's hole).
var _runtime_cave_pixels: Dictionary = {}
## The signature of each of them (CavePlacement.signature), by the same key: what a cached chunk lists it with.
var _runtime_cave_sigs: Dictionary = {}
## Caves registered at run time that were refused, by placement id: [definition signature, reason]. The same
## definition is not tried again; a new one is.
var _cave_refusals: Dictionary = {}
## The holes village mines opened (MinePlacement), by mine id.
var _mine_holes_by_id: Dictionary = {}
## SERVER: the networked caves waiting for their fit to this relief, made on the first request.
var _cave_fit_queue: CaveFitQueue = null


## SERVER: fit [param site] (a CaveSite near a player) to this relief, after the caves already asked for.
func request_cave_fit(site: CaveSite) -> void:
	if _cave_fit_queue == null:
		_cave_fit_queue = CaveFitQueue.new()
		_cave_fit_queue.name = "CaveFitQueue"
		add_child(_cave_fit_queue)
	_cave_fit_queue.request(site, planet_data)


## Add or update a cave that arrives at run time: a networked "cave" prop (CaveSite), or the server from the
## prop's stored data before its node exists (server.gd). Its openings are cut into the chunks it reaches,
## which are rebuilt, and its network is meshed while they are resident. The same definition again changes
## nothing; a refused one (another relief, too close to another cave) is skipped with one warning and never
## takes the other caves with it.
func register_cave_site(placement: CavePlacement) -> void:
	if planet_data == null or placement == null:
		return
	var id := placement.placement_id
	var signature := placement.signature()
	var previous: CavePlacement = stargrot_registry.networked_site(id) if stargrot_registry != null else null
	if previous != null and previous.signature() == signature:
		return
	if (_cave_refusals.get(id, [""]) as Array)[0] == signature:
		return
	if stargrot_registry == null:
		stargrot_registry = CavePlanetRegistry.attach(self)
	var error := stargrot_registry.set_site(placement)
	if not error.is_empty():
		if previous != null:
			unregister_cave_site(id)
		_refuse_cave_site(id, signature, error)
		return
	_cave_refusals.erase(id)
	var dirty: Dictionary = _runtime_cave_pixels.get(id, {})
	_runtime_cave_pixels[id] = CavePlanetRegistry.site_tiles(planet_data, placement, 1 << planet_data.max_quadtree_depth)
	_runtime_cave_sigs[id] = signature
	dirty = dirty.merged(_runtime_cave_pixels[id])
	_publish_runtime_cave_pixels()
	_pads_changed(dirty, {}, "a cave")


## Drop a cave registered at run time: the ground it opened closes again.
func unregister_cave_site(id: String) -> void:
	_cave_refusals.erase(id)
	if planet_data == null or stargrot_registry == null or not stargrot_registry.remove_site(id):
		return
	var dirty: Dictionary = _runtime_cave_pixels.get(id, {})
	_runtime_cave_pixels.erase(id)
	_runtime_cave_sigs.erase(id)
	_runtime_ground_went("cave:" + id)
	_publish_runtime_cave_pixels()
	_pads_changed(dirty, {}, "a cave", false)


## Open (or move) the hole a village mine's shaft cuts in the ground (MinePlacement): the chunks it reaches are
## rebuilt without the ground inside its outline. The same hole again changes nothing.
func register_mine_hole(placement: MinePlacement) -> void:
	if planet_data == null or placement == null:
		return
	var id := placement.placement_id
	var previous: MinePlacement = _mine_holes_by_id.get(id)
	if previous != null and previous.signature() == placement.signature():
		return
	_mine_holes_by_id[id] = placement
	_publish_mine_holes()
	var key := "mine:" + id
	var dirty: Dictionary = _runtime_cave_pixels.get(key, {})
	var tiles := {}
	var reach := placement.radius_m + 5.0
	CavePlanetRegistry._collect_tiles(planet_data, placement.frame, -reach, reach, reach, tiles,
			1 << planet_data.max_quadtree_depth)
	_runtime_cave_pixels[key] = tiles
	_runtime_cave_sigs[key] = placement.signature()
	dirty = dirty.merged(tiles)
	_publish_runtime_cave_pixels()
	_pads_changed(dirty, {}, "a mine")


## Close the hole of the mine [param id]: the ground comes back.
func unregister_mine_hole(id: String) -> void:
	if planet_data == null or not _mine_holes_by_id.has(id):
		return
	_mine_holes_by_id.erase(id)
	_publish_mine_holes()
	var key := "mine:" + id
	var dirty: Dictionary = _runtime_cave_pixels.get(key, {})
	_runtime_cave_pixels.erase(key)
	_runtime_cave_sigs.erase(key)
	_runtime_ground_went("cave:" + key)
	_publish_runtime_cave_pixels()
	_pads_changed(dirty, {}, "a mine", false)


## The open mine hole under [param id], or null.
func mine_hole(id: String) -> MinePlacement:
	return _mine_holes_by_id.get(id)


func _publish_mine_holes() -> void:
	var holes: Array[CavePlacement] = []
	for hole: MinePlacement in _mine_holes_by_id.values():
		holes.append(hole)
	planet_data.mine_holes = holes


## The network of a cave registered at run time could not be built (CavePlanetRegistry.site_failed): drop it.
func drop_failed_cave_site(id: String, error: String) -> void:
	var site: CavePlacement = stargrot_registry.networked_site(id) if stargrot_registry != null else null
	if site == null:
		return
	unregister_cave_site(id)
	_refuse_cave_site(id, site.signature(), error)


func _refuse_cave_site(id: String, signature: String, error: String) -> void:
	push_warning("[PlanetTerrain] grotte '%s' refusée sur '%s' : %s" % [id, planet_data.planet_name, error])
	_cave_refusals[id] = [signature, error]


func _publish_runtime_cave_pixels() -> void:
	var union := {}
	for key: String in _runtime_cave_pixels:
		var sig := str(_runtime_cave_sigs.get(key, ""))
		for p: int in _runtime_cave_pixels[key]:
			(union.get_or_add(p, {}) as Dictionary)[key] = sig
	planet_data.set_stargrot_runtime_pixels(union)


## The altitude a pad levels the ground to, NAN while its tiles are unreadable.
func terrain_pad_altitude(rec: Dictionary) -> float:
	return planet_data.pad_altitude(rec) if planet_data != null else NAN


## How much height that pad's talus has to absorb.
func terrain_pad_height_span(rec: Dictionary) -> float:
	return planet_data.pad_height_span(rec) if planet_data != null else NAN


## Register every TerrainPad already standing on this body. The buildings are
## siblings of this node under the Planet root, so the walk starts there.
func warm_terrain_pads() -> void:
	if planet_data == null:
		return
	var root: Node = get_parent() if get_parent() != null else self
	var n := _register_pads_under(root)
	if n > 0:
		print("[PlanetTerrain] %d pad(s) de bâtiment enregistré(s) sur '%s'"
				% [n, planet_data.planet_name])


func _register_pads_under(node: Node) -> int:
	var n := 0
	for child: Node in node.get_children():
		if child is PlanetTerrain:
			continue  # the chunk tree, never a building
		if child is TerrainPad:
			(child as TerrainPad).register_now()
			n += 1
		n += _register_pads_under(child)
	return n


## Rattrape les pads laissés de côté faute de tuile d'élévation lisible.
##
## Même raison que pour les lignes profilées : échantillonner le relief à
## travers une tuile absente retombe sur la carte globale plate, et le client
## et le serveur aplaniraient le sol à deux altitudes différentes — le bâtiment
## se retrouverait posé sur l'une des deux. Le pad attend donc, et le terrain
## sous lui reste naturel jusqu'à ce que ses tuiles soient là.
##
## A pass over the tiles waited for starts every BRIDGE_RETRY_INTERVAL_MS at most, spread over the steps
## (PAD_RETRY_BUDGET_US). The chunk about to be built does not wait for it (_catch_up_starved_pads_near).
func _poll_starved_pads() -> void:
	if planet_data == null or not planet_data.pads_incomplete():
		_pad_retry_tiles.clear()
		return
	if _pad_retry_tiles.is_empty():
		var now := Time.get_ticks_msec()
		if now < _next_pad_retry_ms:
			return
		_next_pad_retry_ms = now + BRIDGE_RETRY_INTERVAL_MS
		_pad_retry_tiles = planet_data.starved_pad_tiles()
	var end := Time.get_ticks_usec() + PAD_RETRY_BUDGET_US
	var dirty := {}
	while not _pad_retry_tiles.is_empty():
		dirty.merge(planet_data.retry_starved_pads({_pad_retry_tiles.pop_back(): true}))
		if Time.get_ticks_usec() >= end:
			break
	_pads_changed(dirty)
	_announce_caught_up_pads()


func _announce_caught_up_pads() -> void:
	var uuids := planet_data.take_caught_up_pads()
	if not uuids.is_empty():
		pads_caught_up.emit(uuids)


## A pad appeared, moved or went: [param dirty] holds the finest-level pixels
## whose chunks no longer describe the ground. Throw them away on whichever
## side we are — the client's meshes, the server's collision — and tell the NPC
## navigation its baked boxes over that ground are stale.
## Pads caught up from inside the chunk-load path (see _server_start_chunk_load): their dirty pixels
## and the chunks started since, which already carry them. Flushed on the next idle frame, outside
## the queue drain — _pads_changed re-enters the residency, which drains that very queue.
var _late_pads_dirty: Dictionary = {}
var _late_pads_fresh: Dictionary = {}
var _late_pads_pending := false


## The starved pads and village beds that can reach the chunk ([param nside], [param ipix]).
## [param looked]: the tiles already looked at in this drain, completed here.
func _catch_up_starved_pads_near(nside: int, ipix: int, looked: Dictionary) -> void:
	if planet_data == null or not planet_data.pads_incomplete():
		return
	var tiles := {}
	for t: int in planet_data.starved_pad_tiles_near(nside if nside > 0 else planet_data.export_nside, ipix):
		if not looked.has(t):
			looked[t] = true
			tiles[t] = true
	if tiles.is_empty():
		return
	var dirty: Dictionary = planet_data.retry_starved_pads(tiles)
	_announce_caught_up_pads()
	if dirty.is_empty():
		return
	_late_pads_dirty.merge(dirty)
	if not _late_pads_pending:
		_late_pads_pending = true
		_flush_late_pads.call_deferred()


func _flush_late_pads() -> void:
	_late_pads_pending = false
	var dirty := _late_pads_dirty
	var fresh := _late_pads_fresh
	_late_pads_dirty = {}
	_late_pads_fresh = {}
	_pads_changed(dirty, fresh)


## [param skip]: server chunk tasks already built with these pads — nothing to redo for them.
## Also the path of a cave registered at run time ([param why]): same pixels, same stale-result guard.
##
## [param at_once]: false for ground that went away (a pad, a cave, a mine unregistered): the client rebuilds
## it at its next frame (_process), never now. They go as their nodes leave the tree, and they leave first
## when the whole world does (a disconnection, a quit): rebuilt now, a chunk was queued, read from the disk
## cache and swapped in while the planet was being taken down: 2 "Invalid Task ID" (prod logs,
## 2026-12-19). The terrain leaves the tree in the same pass and never sees that next frame.
func _pads_changed(dirty: Dictionary, skip: Dictionary = {}, why: String = "a building pad",
		at_once: bool = true) -> void:
	if dirty.is_empty() or planet_data == null:
		return
	var moved := planet_data.take_moved_pads()
	_fences_ground_moved(dirty, moved if why == "a building pad" else [])
	# The chunks built in the meantime already read the new pads: only the ones standing go stale for
	# a moment, and the server's collision never waits. Nor does the editor, which has no burst.
	if not is_server and _initialized and not Engine.is_editor_hint():
		_pad_rebuild_pending.merge(dirty)
		_pad_rebuild_why = why
		if at_once:
			_flush_pad_rebuild()
		return
	_rebuild_under_pads(dirty, skip, why)


## CLIENT: rebuild the chunks under the pads pending, unless the last rebuild is too recent.
func _flush_pad_rebuild() -> void:
	if _pad_rebuild_pending.is_empty() or Time.get_ticks_msec() < _next_pad_rebuild_ms:
		return
	_next_pad_rebuild_ms = Time.get_ticks_msec() + PAD_REBUILD_INTERVAL_MS
	var dirty := _pad_rebuild_pending
	_pad_rebuild_pending = {}
	_rebuild_under_pads(dirty, {}, _pad_rebuild_why)


func _rebuild_under_pads(dirty: Dictionary, skip: Dictionary, why: String) -> void:
	_pad_dirty_pixels.merge(dirty)
	# Tasks already in flight were started on the old ground; stamping a new
	# generation is what drops their result instead of drawing it.
	_pad_generation += 1
	if not _initialized:
		return  # warm-up: no chunk has been built yet
	var nside: int = 1 << planet_data.max_quadtree_depth
	_rebuild_chunks_on_tiles(dirty, nside, why, skip, true)
	_invalidate_nav_over(dirty, nside)


## The NPC navigation bakes its boxes from the terrain collision, so ground
## that just moved leaves stale boxes behind — an NPC would walk the slope the
## pad replaced. One invalidation over the whole dirty area, not one per pixel.
func _invalidate_nav_over(dirty: Dictionary, nside: int) -> void:
	if not is_server or dirty.is_empty():
		return
	var c := Vector3.ZERO
	for ip: int in dirty:
		c += HEALPix.pix2vec_nest(nside, ip)
	if c.length_squared() < 1e-12:
		return
	var centre := global_transform * (c.normalized() * planet_data.radius)
	var side := HEALPix.pixel_side_length(nside, planet_data.radius)
	# Half the diagonal of the dirty block, plus a pixel of slack.
	var reach := side * (0.5 * sqrt(float(dirty.size())) + 1.0)
	NpcNavCache.invalidate_around_all(centre, reach)


## Spawn a bridge for every road/chasm crossing this chunk owns.
##
## Ownership is by span MIDPOINT, resolved at EXPORT_NSIDE — deliberately not at
## the chunk's own leaf nside.
##
## The leaf nside is distance-driven, and that made a bridge a function of where
## the camera stood, with two failures a driver actually feels:
##   · _update_terrain keeps a stale coarse parent alive while its finer
##     children are still in the pipeline, so the same span was owned by BOTH
##     for a while — two exactly coincident deck colliders under the wheels,
##     which is contact chatter and lost grip, not a cosmetic double;
##   · a chunk whose LOD merely changed is removed and re-queued, which freed
##     the deck's collision for as long as the rebuild took. On the server that
##     is a hole in the bridge.
## export_nside is fixed, so a span has ONE owning pixel forever, the client and
## the server agree on it without replicating anything, and the deck is built
## once. The chunk only REFERENCES it: the node is freed when the last chunk
## resolving to that pixel goes away.
func _spawn_bridges(info: Dictionary) -> void:
	if planet_data == null or int(info.get("lod", 99)) > BridgeSpawner.MAX_LOD:
		return
	# Road bridges over the crack field, plus railway viaducts over valleys:
	# same span shape, same ownership rule, same spawner.
	var eipix := _get_export_ipix(info)
	if eipix < 0:
		return
	var mine := planet_data.spans_owned_by_export_pixel(eipix)
	if mine.is_empty():
		return
	var chunk_key: String = info.get("key", "")
	for s in mine:
		var sk: String = _bridge_span_key(s)
		if not _bridge_owners.has(sk):
			_bridge_owners[sk] = {}
		(_bridge_owners[sk] as Dictionary)[chunk_key] = true
		_bridge_orphan_since.erase(sk)
		if _bridge_nodes.has(sk):
			continue
		# The server builds at once: the deck is its collision. So does the
		# client for a deck near the camera.
		if not is_server and _bridge_far_from_camera(s):
			if not _bridge_tasks.has(sk):
				_bridge_spawn_queue[sk] = s
			continue
		_build_bridge(sk, s)


## Build the deck of span [param s] under key [param sk].
func _build_bridge(sk: String, s: Dictionary) -> void:
	_bridge_spawn_queue.erase(sk)
	# No height tile is passed: the deck resolves its own at export_nside
	# from the span midpoint, so its altitude cannot depend on which chunk
	# happened to ask for it (see BridgeSpawner.spawn).
	var _tk := _perf_begin()
	var b := BridgeSpawner.spawn(planet_data, s)
	if b:
		_chunks_node.add_child(b)
		_bridge_nodes[sk] = b
		_track_far_bridge(b)
	_perf_end("asm:bridge_spawn", _tk)


## Client: whether far decks and fences leave the physics space (ClientColliderRange).
func _far_colliders_on() -> bool:
	if is_server or Engine.is_editor_hint():
		return false
	_read_dbg_flags()
	return not _dbg_no_far_colliders


## Client: hand deck [param b] to _far_colliders, with its box in the planet's frame (the deck mesh's).
func _track_far_bridge(b: Node3D) -> void:
	if not _far_colliders_on() or not b is CollisionObject3D:
		return
	var deck := b.get_node_or_null("Deck") as MeshInstance3D
	if deck == null or deck.mesh == null:
		return
	var box: AABB = _chunks_node.transform * (b.transform * (deck.transform * deck.mesh.get_aabb()))
	_far_colliders.track(b as CollisionObject3D, box, _last_local_cam)


func _bridge_far_from_camera(s: Dictionary) -> bool:
	var mid: Vector3 = (s["mid_dir"] as Vector3) * planet_data.radius
	return mid.distance_to(_last_local_cam) > BRIDGE_SPAWN_NOW_M


## Collect the decks whose geometry is ready, then hand the nearest queued
## spans to the workers. A deck whose chunks all went away meanwhile, or that
## was built in line in the meantime, is dropped.
func _drain_bridge_spawn_queue() -> void:
	for sk: String in _bridge_tasks.keys():
		var t: Dictionary = _bridge_tasks[sk]
		if not WorkerThreadPool.is_task_completed(int(t["task_id"])):
			continue
		PerfTasks.wait(int(t["task_id"]), "planet_terrain")
		_bridge_tasks.erase(sk)
		if (_bridge_owners.get(sk, {}) as Dictionary).is_empty() or _bridge_nodes.has(sk):
			continue
		var _tk := _perf_begin()
		var b := BridgeSpawner.instantiate(t["prep"], t["result"][0])
		if b:
			_chunks_node.add_child(b)
			_bridge_nodes[sk] = b
			_track_far_bridge(b)
		_perf_end("asm:bridge_instantiate", _tk)
	if _bridge_spawn_queue.is_empty() or _bridge_tasks.size() >= BRIDGE_MAX_TASKS:
		return
	var cam_dir := _last_local_cam.normalized()
	var keys := _bridge_spawn_queue.keys()
	keys.sort_custom(func(a: String, b: String) -> bool:
		return (_bridge_spawn_queue[a]["mid_dir"] as Vector3).distance_squared_to(cam_dir) \
				< (_bridge_spawn_queue[b]["mid_dir"] as Vector3).distance_squared_to(cam_dir))
	for sk: String in keys:
		if _bridge_tasks.size() >= BRIDGE_MAX_TASKS:
			break
		var s: Dictionary = _bridge_spawn_queue[sk]
		_bridge_spawn_queue.erase(sk)
		if (_bridge_owners.get(sk, {}) as Dictionary).is_empty() or _bridge_nodes.has(sk):
			continue
		var _tk := _perf_begin()
		var prep := BridgeSpawner.prepare(planet_data, s)
		_perf_end("asm:bridge_prepare", _tk)
		if prep.is_empty():
			continue
		var result: Array = [{}]
		var pd := planet_data
		var tid := PerfTasks.add_task("terrain:bridge_geo", func() -> void:
			result[0] = BridgeSpawner.build_geo(pd, prep))
		_bridge_tasks[sk] = {"task_id": tid, "prep": prep, "result": result}


## Stable identity of a span, independent of the chunk that reported it.
static func _bridge_span_key(span: Dictionary) -> String:
	return PlanetData.bridge_span_key(span)


## Drop [param chunk_key]'s claim on every bridge. Nothing is freed here — a
## bridge that loses its last owner is only MARKED, and _sweep_orphan_bridges
## frees it once the grace period has passed without anyone claiming it back.
func _release_bridges(chunk_key: String) -> void:
	if _bridge_owners.is_empty():
		return
	var now := Time.get_ticks_msec()
	for sk in _bridge_owners:
		var owners: Dictionary = _bridge_owners[sk]
		if not owners.has(chunk_key):
			continue
		owners.erase(chunk_key)
		if owners.is_empty() and not _bridge_orphan_since.has(sk):
			_bridge_orphan_since[sk] = now


## Free the bridges nothing has referenced for BRIDGE_GRACE_MS.
func _sweep_orphan_bridges() -> void:
	if _bridge_orphan_since.is_empty():
		return
	var now := Time.get_ticks_msec()
	for sk in _bridge_orphan_since.keys():
		if now - int(_bridge_orphan_since[sk]) < BRIDGE_GRACE_MS:
			continue
		_bridge_orphan_since.erase(sk)
		_bridge_owners.erase(sk)
		_bridge_spawn_queue.erase(sk)
		var node: Node3D = _bridge_nodes.get(sk, null)
		if node:
			node.queue_free()
		_bridge_nodes.erase(sk)


## Move the road surfaces of [param mesh] (meta "road_surfaces", set by
## PlanetChunk.generate_mesh_healpix) to a MeshInstance3D of their own under
## [param mi], kept in info["roads_mi"]. The chunk mesh itself is left whole.
func _split_road_surfaces(info: Dictionary, mi: MeshInstance3D, mesh: ArrayMesh,
		prebuilt: ArrayMesh = null) -> void:
	assert(mi.mesh == mesh)
	var road_surfaces: PackedInt32Array = mesh.get_meta("road_surfaces", PackedInt32Array())
	if road_surfaces.is_empty():
		return
	var sorted := Array(road_surfaces)
	sorted.sort()
	# [param prebuilt]: the same surfaces, already committed to their own mesh
	# by the worker (PlanetChunk, meta "roads_mesh"). Only a mesh loaded from
	# the disk cache still has to be read back and re-uploaded here.
	var roads_mesh := prebuilt
	if roads_mesh == null or roads_mesh.get_surface_count() != sorted.size():
		roads_mesh = ArrayMesh.new()
		for si: int in sorted:
			if si < 0 or si >= mesh.get_surface_count():
				continue
			var arrays := mesh.surface_get_arrays(si)
			var out_si := roads_mesh.get_surface_count()
			roads_mesh.add_surface_from_arrays(mesh.surface_get_primitive_type(si), arrays)
			roads_mesh.surface_set_material(out_si, mesh.surface_get_material(si))
	# Then out of the chunk mesh, highest index first. This mesh is ours: the
	# worker's fresh result, or a cache load with CACHE_MODE_IGNORE — and the
	# cache file was written with every surface, just above.
	sorted.reverse()
	for si: int in sorted:
		if si >= 0 and si < mesh.get_surface_count():
			mesh.surface_remove(si)
	mesh.remove_meta("road_surfaces")
	if mesh.has_meta("roads_mesh"):
		mesh.remove_meta("roads_mesh")
	var roads_mi := MeshInstance3D.new()
	roads_mi.name = String(info.key) + "_roads"
	roads_mi.mesh = roads_mesh
	roads_mi.layers = mi.layers
	roads_mi.cast_shadow = mi.cast_shadow
	_read_dbg_flags()
	if _dbg_no_road_surfaces:
		roads_mi.layers = 0
	# Not drawn past RoadTerrain.FAR_VISIBILITY_M from the chunk's centre,
	# like the rail modules. A flat cap, not a chunk-diagonal multiple: a
	# LOD-0 chunk lives up to 5 km away and its road must not vanish before
	# the chunk itself changes LOD.
	DrawRange.track(roads_mi, "structures_distance", 0.0, RoadTerrain.FAR_VISIBILITY_M)
	roads_mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	mi.add_child(roads_mi)
	info["roads_mi"] = roads_mi


## Number of ACTIVE chunks strictly finer than each ancestor pixel, keyed
## (nside << 32) | ipix, maintained by _assemble_visual_chunk / _remove_chunk
## — so "does a finer chunk cover part of this one" is one lookup, not a
## walk of 340 descendant keys per chunk event.
var _active_desc_count: Dictionary = {}


## Add [param delta] to the finer-active count of every ancestor of (nside, ipix).
func _count_active_descendant(nside: int, ipix: int, delta: int) -> void:
	var ns := nside >> 1
	var ip := ipix >> 2
	while ns >= 1:
		var id := (ns << 32) | ip
		var n := int(_active_desc_count.get(id, 0)) + delta
		if n <= 0:
			_active_desc_count.erase(id)
		else:
			_active_desc_count[id] = n
		if ns == 1:
			break
		ns >>= 1
		ip >>= 2


## Show the roads (slabs, beds, rail modules) of an active chunk only while no
## finer active chunk covers part of it: the fine chunk's roads ride the fine
## relief, the coarse chunk's ride the coarse one, and both drawn at once is
## the "road floating above / sunk under the ground" of a lingering coarse
## chunk. Called for (nside, ipix) and every ancestor whenever a chunk is
## assembled or removed there.
func _refresh_road_visibility_around(nside: int, ipix: int) -> void:
	var ns := nside
	var ip := ipix
	while ns >= 1:
		var key := _chunk_key_hp(ns, ip)
		if _active_chunks.has(key):
			var info: Dictionary = _active_chunks[key]
			var show := int(_active_desc_count.get((ns << 32) | ip, 0)) == 0
			var roads_mi: Variant = info.get("roads_mi")
			if roads_mi != null and is_instance_valid(roads_mi):
				(roads_mi as MeshInstance3D).visible = show
			var rails: Variant = info.get("railway_rails")
			if rails != null and is_instance_valid(rails):
				(rails as Node3D).visible = show
		if ns == 1:
			break
		ns >>= 1
		ip >>= 2


## The tasks looking for the trees of a temperate forest (_scatter_forest) not joined yet.
var _forest_tasks: Array[int] = []


## The trees of the temperate forests [param zones] of chunk [param info], shown by [param mi]: looked for on a worker, 14-16 ms of
## the main thread each time such a chunk came (Tarsis 4, 2026-12-24), then stood by _show_forest. Along an old river bed
## ([param features]), here: looking there writes in the bed's record, which every thread shares.
func _scatter_forest(info: Dictionary, mi: MeshInstance3D, zones: Array, features: Array) -> void:
	var data := planet_data
	var nside := int(info.nside)
	var ipix := int(info.ipix)
	var center := mi.position
	var lod := int(info.lod)
	if features.any(func(f: Dictionary) -> bool: return f.get("type", "") == "maritime_river-river"):
		_show_forest(info, mi.get_instance_id(),
				ForestTemperateForestSpawner.scatter_trees_hp(data, null, nside, ipix, center, lod, zones, features))
		return
	var chunk_id := mi.get_instance_id()
	_forest_tasks.append(PerfTasks.add_task("flora:forest", func() -> void:
		var trees := ForestTemperateForestSpawner.scatter_trees_hp(data, null, nside, ipix, center, lod, zones, features)
		if trees != null:
			PerfTasks.deferred("flora:forest_shown", _show_forest.bind(info, chunk_id, trees))))


## Stands [param trees] by the chunk of [param info], unless the mesh they were made for ([param chunk_id]) has gone meanwhile.
func _show_forest(info: Dictionary, chunk_id: int, trees: MultiMesh) -> void:
	if trees != null and _is_mesh_of(info, chunk_id):
		info["forest"] = _stand_plants(info, trees, "_forest_trees", 3.0, true)


## Whether the mesh node [param chunk_id] is still the one of the chunk [param info].
func _is_mesh_of(info: Dictionary, chunk_id: int) -> bool:
	var mi := instance_from_id(chunk_id) as MeshInstance3D
	return mi != null and not mi.is_queued_for_deletion() and info.get("mesh_instance") == mi


## A node drawing [param plants] on the chunk of [param info], seen from [param reach] times its diagonal.
func _stand_plants(info: Dictionary, plants: MultiMesh, suffix: String, reach: float, shadows: bool) -> MultiMeshInstance3D:
	var node := MultiMeshInstance3D.new()
	node.multimesh = plants
	node.name = str(info.key) + suffix
	node.position = (info.mesh_instance as MeshInstance3D).position
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var corners: Array = HEALPix.get_pixel_corners(int(info.nside), int(info.ipix))
	DrawRange.track(node, "foliage_distance", 0.0, (corners[0] * planet_data.radius).distance_to(corners[2] * planet_data.radius) * reach)
	node.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	_chunks_node.add_child(node)
	return node


## The meadows waiting for their stalks, [info, mesh node's id, zones]; the one on a worker, null without any: [task, info,
## mesh node's id, stop flag].
var _meadow_waiting: Array[Array] = []
var _meadow_job: Variant = null


## The stalks of the meadow on the chunk of [param info], made on a worker: a chunk has up to 500 000 of them, and on the
## main thread each such chunk stopped the picture 4 to 9 s (Tarsis 4 without Nova, 2026-12-28). One chunk at a time, the
## nearest first, so that the ground keeps the other workers; a chunk that leaves stops its own.
func _scatter_meadow(info: Dictionary, mi: MeshInstance3D, zones: Array) -> void:
	_meadow_waiting.append([info, mi.get_instance_id(), zones])


func _pump_meadow() -> void:
	if _meadow_job != null:
		if not _is_mesh_of(_meadow_job[1], _meadow_job[2]):
			_meadow_job[3][0] = true
		if not WorkerThreadPool.is_task_completed(_meadow_job[0]):
			return
		join_task(_meadow_job[0])
		_meadow_job = null
	if _meadow_waiting.is_empty():
		return
	_meadow_waiting = _meadow_waiting.filter(func(w: Array) -> bool: return _is_mesh_of(w[0], w[1]))
	var next: Array = []
	var nearest := INF
	for waiting: Array in _meadow_waiting:
		var away := _last_local_cam.distance_squared_to(waiting[0].center)
		if away < nearest:
			nearest = away
			next = waiting
	if next.is_empty():
		return
	_meadow_waiting.erase(next)
	var info: Dictionary = next[0]
	var data := planet_data
	var stop := [false]
	MeadowSteppeMeadowSpawner.get_grass_mesh(int(info.lod))  # made once a tier, here: the workers then only read it
	var work := func() -> void:
		var grass := MeadowSteppeMeadowSpawner.scatter_grass_hp(data, null, int(info.nside), int(info.ipix), info.center,
				int(info.lod), next[2], stop)
		if grass != null:
			PerfTasks.deferred("flora:meadow_shown", _show_meadow.bind(info, next[1], grass))
	_meadow_job = [PerfTasks.add_task("flora:meadow", work), info, next[1], stop]


func _show_meadow(info: Dictionary, chunk_id: int, grass: MultiMesh) -> void:
	if _is_mesh_of(info, chunk_id):
		info["meadow"] = _stand_plants(info, grass, "_grass", 2.0, int(info.lod) == 0)


func _remove_chunk(key: String) -> void:
	_morphing.erase(key)
	if not _active_chunks.has(key):
		return
	var info: Dictionary = _active_chunks[key]
	_release_bridges(key)
	_release_volcano_nodes(key, info)
	_release_dm_chains(key, info)
	if info.has("mesh_instance") and info.mesh_instance:
		if not is_server and _over_ground_without_blocks(info):
			PLATEAU_BLOCKS.let_go(info.mesh_instance)
		if not is_server and is_instance_valid(info.mesh_instance) and info.mesh_instance.has_meta("nova_nodes"):
			_plants_kept.keep(info.mesh_instance.get_meta("nova_nodes"), int(info.nside), int(info.ipix))
		info.mesh_instance.queue_free()
	if info.has("vegetation") and info.vegetation:
		info.vegetation.queue_free()
	if info.has("cave") and info.cave:
		info.cave.queue_free()
	if info.has("fumaroles") and is_instance_valid(info.fumaroles):
		info.fumaroles.queue_free()
	if info.has("rock_scree") and is_instance_valid(info.rock_scree):
		info.rock_scree.queue_free()
	if info.has("meadow") and info.meadow:
		info.meadow.queue_free()
	if info.has("forest") and info.forest:
		info.forest.queue_free()
	if info.has("railway_rails") and info.railway_rails:
		info.railway_rails.queue_free()
	if info.has("railway_rails_col") and info.railway_rails_col:
		info.railway_rails_col.queue_free()
	if info.has("collision_shape") and info.collision_shape:
		info.collision_shape.queue_free()
	_active_chunks.erase(key)
	# A coarser chunk over this area may be showing again (its finer cover is
	# gone): give it its roads back — or keep them hidden if another finer
	# chunk remains. The roads node dies with mesh_instance (its child).
	if not is_server and int(info.get("nside", 0)) > 0 and info.has("mesh_instance"):
		_count_active_descendant(int(info.nside), int(info.ipix), -1)
		_refresh_road_visibility_around(int(info.nside), int(info.ipix))


## Give chunk [param info] the lake / plume nodes of the volcanoes whose summit
## it owns (creating a node for the first chunk that asks).
func _acquire_volcano_nodes(info: Dictionary) -> void:
	_read_dbg_flags()
	if _dbg_no_volcano_fx or is_server or int(info.get("lod", 99)) > VOLCANO_FEATURE_MAX_LOD \
			or not planet_data.mountains_active():
		return
	var keys: Array = []
	var _otk := _perf_begin()
	var owned := planet_data.volcanoes_owned_by(int(info.get("nside", 0)), int(info.get("ipix", -1)))
	_perf_end("vol:owned", _otk)
	for v in owned:
		var vol: VolcanoRelief.Volcano = v
		var wants_fx := VolcanoFeatures.wants_node(vol, VolcanoActivityProfile.for_planet(planet_data.planet_name))
		if not wants_fx and vol.dm == null:
			continue
		var vkey := VolcanoFeatures.key_of(vol)
		var entry: Dictionary = _volcano_nodes.get(vkey, {})
		if entry.is_empty():
			# Built once the eye is near (_look_at_volcanoes), a few a frame (_pump_volcano_builds).
			entry = {"node": null, "chunks": {}, "vol": vol, "fx": wants_fx, "nothing": false}
			_volcano_nodes[vkey] = entry
			_volcano_look_at = 0
		(entry["chunks"] as Dictionary)[info.key] = true
		keys.append(vkey)
	if not keys.is_empty():
		info["volcano_keys"] = keys


## Queues the volcanoes that came near enough to be seen or heard (VolcanoFeatures.in_reach) and frees the nodes of
## those left behind. [param eye]: the camera in the planet's frame (m).
func _look_at_volcanoes(eye: Vector3) -> void:
	for vkey: Variant in _volcano_nodes:
		var entry: Dictionary = _volcano_nodes[vkey]
		var node: Variant = entry["node"]
		if VolcanoFeatures.in_reach(entry["vol"], eye, planet_data.radius, node != null):
			if node == null and not bool(entry["nothing"]):
				_volcano_build_queue[vkey] = true
			continue
		_volcano_build_queue.erase(vkey)
		if node != null:
			if is_instance_valid(node):
				(node as Node).queue_free()
			entry["node"] = null


## Builds the nodes of the volcanoes _look_at_volcanoes queued, nearest the camera first, for
## VOLCANO_BUILD_BUDGET_MS a frame (at least one). A volcano whose chunks all left meanwhile is not built.
func _pump_volcano_builds() -> void:
	_reap_volcano_grounds()
	var now := Time.get_ticks_usec()
	var looks := now >= _volcano_look_at and not _volcano_nodes.is_empty()
	if not looks and _volcano_build_queue.is_empty():
		return
	var cam: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	# The editor looks through its own camera, which the chunks' update follows.
	var eye := _last_local_cam if cam == null or Engine.is_editor_hint() else _chunks_node.to_local(cam.global_position)
	if looks:
		_volcano_look_at = now + int(VOLCANO_LOOK_S * 1e6)
		_look_at_volcanoes(eye)
	eye = eye.normalized()
	_start_volcano_grounds(eye)
	var t0 := Time.get_ticks_usec()
	var budget_ms := _frame_budget_ms(VOLCANO_BUILD_BUDGET_MS)
	var built := 0
	while not _volcano_build_queue.is_empty():
		if built > 0 and (Time.get_ticks_usec() - t0) / 1000.0 >= budget_ms:
			break
		var vkey: Variant = null
		var best := -INF
		for k: Variant in _volcano_build_queue:
			var e: Dictionary = _volcano_nodes.get(k, {})
			if not e.is_empty() and bool(e["fx"]) and int((_volcano_grounds.get(k, {"task": 0}) as Dictionary)["task"]) >= 0:
				continue  # its ground is still being read
			var near := (e["vol"] as VolcanoRelief.Volcano).c.dot(eye) if not e.is_empty() else INF
			if near > best:
				best = near
				vkey = k
		if vkey == null:
			break
		_volcano_build_queue.erase(vkey)
		var ground: Dictionary = (_volcano_grounds.get(vkey, {}) as Dictionary).get("out", {})
		_volcano_grounds.erase(vkey)
		var entry: Dictionary = _volcano_nodes.get(vkey, {})
		if entry.is_empty():
			continue  # released before its turn
		built += 1
		var vol: VolcanoRelief.Volcano = entry["vol"]
		# vol:build / vol:enter (debug_perf): its nodes made, then entering the tree (the plume's _ready).
		var _vtk := _perf_begin()
		var node: Node3D = VolcanoFeatures.build(planet_data, vol, ground) if bool(entry["fx"]) else null
		# A Dying Mountain volcano: its fine mesh over the terrain, held with its lake and plume.
		var fine: Node3D = _dm_field_of_volcano(vol)
		if fine != null:
			var both := Node3D.new()
			both.name = "DmVolcano"
			if node != null:
				both.add_child(node)
			both.add_child(fine)
			node = both
		_perf_end("vol:build", _vtk)
		if node == null:
			entry["nothing"] = true
			continue
		_vtk = _perf_begin()
		_chunks_node.add_child(node)
		_perf_end("vol:enter", _vtk)
		entry["node"] = node


## Starts reading the ground of the queued volcanoes with a lake or a plume (VolcanoFeatures.ground_of) on the
## workers, nearest [param eye] (unit, in the planet's frame) first, VOLCANO_GROUND_TASKS at a time.
func _start_volcano_grounds(eye: Vector3) -> void:
	var running := 0
	for k: Variant in _volcano_grounds:
		if int(_volcano_grounds[k]["task"]) >= 0:
			running += 1
	while running < VOLCANO_GROUND_TASKS:
		var vkey: Variant = null
		var best := -INF
		for k: Variant in _volcano_build_queue:
			if _volcano_grounds.has(k):
				continue
			var e: Dictionary = _volcano_nodes.get(k, {})
			if e.is_empty() or not bool(e["fx"]):
				continue
			var near := (e["vol"] as VolcanoRelief.Volcano).c.dot(eye)
			if near > best:
				best = near
				vkey = k
		if vkey == null:
			return
		var out := {}
		var vol: VolcanoRelief.Volcano = _volcano_nodes[vkey]["vol"]
		var job := func() -> void: out.merge(VolcanoFeatures.ground_of(planet_data, vol))
		_volcano_grounds[vkey] = {"task": PerfTasks.add_task("vol:ground", job, false, "vol:ground"), "out": out}
		running += 1


## Joins the ground readings that are done (each task once); [param all]: every one, done or not.
func _reap_volcano_grounds(all := false) -> void:
	for k: Variant in _volcano_grounds.keys():
		var g: Dictionary = _volcano_grounds[k]
		var task := int(g["task"])
		if task >= 0 and (all or WorkerThreadPool.is_task_completed(task)):
			PerfTasks.wait(task, "planet_terrain")
			g["task"] = -1
		if int(g["task"]) < 0 and (all or not _volcano_build_queue.has(k) or not _volcano_nodes.has(k)):
			_volcano_grounds.erase(k)


## By path: DmFineField is loaded where a Dying Mountain relief is first met, not with the terrain.
const _DM_FIELD := "res://scenes/planet/volcano/dm_fine_field.gd"
const _SHORE_BAND := "res://scenes/planet/volcano/shore_slab_band.gd"


## The fine mesh field of a Dying Mountain volcano (DmFineField), null for a cone.
func _dm_field_of_volcano(vol: VolcanoRelief.Volcano) -> Node3D:
	var field: GDScript = load(_DM_FIELD)
	var rel: RefCounted = field.relief_of_volcano(planet_data, vol)
	if rel == null:
		return null
	var foot: Vector3 = (vol.c + rel.east * (vol.reach_m() / planet_data.radius)).normalized()
	return field.build(rel, DmFineMeshNode.material(rel.east, rel.c, rel.north, planet_data.ground_albedo_at(foot),
			vol.h, vol.rc))


## Client: the fine mesh fields of the Dying Mountain chains (ridge records with relief = dying_mountain) whose
## reach touches chunk [param info] — one field a chain, shared by the chunks that touch it.
func _acquire_dm_chains(info: Dictionary) -> void:
	if is_server or int(info.get("lod", 99)) > VOLCANO_FEATURE_MAX_LOD:
		return
	var _stk := _perf_begin()
	_acquire_shore_fields(info)
	_perf_end("asm:shores", _stk)
	if not planet_data.mountains_active():
		return
	# The chunk's export tile, as prepare_mountain_frame reads it: sampling only the centre child misses distant crests.
	var level := int(info.get("nside", 1))
	var ip := int(info.get("ipix", 0))
	while level > planet_data.export_nside:
		level >>= 1
		ip >>= 2
	var keys: Array = []
	for rr in planet_data.get_chunk_ridges(level, ip):
		var ridge: MountainRelief.Ridge = rr
		if ridge.dm == null:
			continue
		var entry: Dictionary = _dm_chain_nodes.get(ridge.dm_key, {})
		if entry.is_empty():
			var field: GDScript = load(_DM_FIELD)
			var rel: RefCounted = field.relief_of_chain(planet_data, ridge)
			var node: Node3D = field.build_chain(rel, ridge.centerline[0])
			_chunks_node.add_child(node)
			entry = {"node": node, "chunks": {}}
			_dm_chain_nodes[ridge.dm_key] = entry
		(entry["chunks"] as Dictionary)[info.key] = true
		keys.append(ridge.dm_key)
	# The Dying Mountain massifs (mountain_range records with relief = dying_mountain): one field a massif too.
	for zz in planet_data.get_chunk_mountain_zones(level, ip):
		var zone: MountainRelief.Zone = zz
		if zone.dm == null:
			continue
		var mentry: Dictionary = _dm_chain_nodes.get(zone.dm_key, {})
		if mentry.is_empty():
			var mfield: GDScript = load(_DM_FIELD)
			var mrel: RefCounted = mfield.relief_of_massif(planet_data, zone)
			var mnode: Node3D = mfield.build_chain(mrel, HEALPix.vec2lonlat(zone.dm.Centre()))
			if mrel.crystals != null:
				mnode.star_of = func() -> Vector3: return _star_dir_world
			_chunks_node.add_child(mnode)
			mentry = {"node": mnode, "chunks": {}}
			_dm_chain_nodes[zone.dm_key] = mentry
		(mentry["chunks"] as Dictionary)[info.key] = true
		keys.append(zone.dm_key)
	if not keys.is_empty():
		info["dm_chain_keys"] = (info.get("dm_chain_keys", []) as Array) + keys


## Shore line (its index in ShoreCliffNative) -> its key in _dm_chain_nodes, once built.
var _shore_keys: Dictionary = {}


## Client: the fine mesh fields of the shore cliffs (Dying Cliffs) whose band comes near chunk [param info] — one
## field a line, shared with the Dying Mountain ones' bookkeeping (_dm_chain_nodes, info.dm_chain_keys).
func _acquire_shore_fields(info: Dictionary) -> void:
	# Without the C# assembly (ShoreCliffRelief, the terrain layer alone) there is no fine relief nor band map.
	if not planet_data.has_shores() or not planet_data._shore_native.has_method("BandMap"):
		return
	if _shore_band == null and planet_data.nova != null and planet_data.nova.material != null:
		_shore_band = (load(_SHORE_BAND) as GDScript).new()
		_shore_band.name = "ShoreSlabBand"
		_shore_band.setup(planet_data, planet_data.nova.material)
		_chunks_node.add_child(_shore_band)
	var dir := HEALPix.pix2vec_nest(int(info.get("nside", 1)), int(info.get("ipix", 0)))
	var half := 0.75 * planet_data.radius * sqrt(PI / 3.0) / float(int(info.get("nside", 1)))
	var keys: Array = info.get("dm_chain_keys", [])
	for i in planet_data.shores_near(dir, half):
		# Its relief is made for a line not on screen yet only: made for every line of every chunk, the assembly gave it
		# 6 ms a chunk (2026-12-22).
		var key: String = _shore_keys.get(i, "")
		var entry: Dictionary = _dm_chain_nodes.get(key, {})
		if entry.is_empty():
			var field: GDScript = load(_DM_FIELD)
			var rel: RefCounted = field.relief_of_shore(planet_data, i)
			if rel == null:
				continue
			key = rel.key
			_shore_keys[i] = key
			var node: Node3D = field.build_chain(rel, HEALPix.vec2lonlat(rel.c))
			_chunks_node.add_child(node)
			entry = {"node": node, "chunks": {}}
			_dm_chain_nodes[key] = entry
		(entry["chunks"] as Dictionary)[info.key] = true
		keys.append(key)
	if not keys.is_empty():
		info["dm_chain_keys"] = keys


func _release_dm_chains(key: String, info: Dictionary) -> void:
	for ckey in info.get("dm_chain_keys", []):
		var entry: Dictionary = _dm_chain_nodes.get(ckey, {})
		if entry.is_empty():
			continue
		(entry["chunks"] as Dictionary).erase(key)
		if (entry["chunks"] as Dictionary).is_empty():
			if is_instance_valid(entry["node"]):
				(entry["node"] as Node).queue_free()
			_dm_chain_nodes.erase(ckey)


## Rebuild only VFX after an offline profile edit; terrain geometry is unchanged.
func refresh_volcano_features() -> void:
	assert(Globals.is_offline_planet_tool())
	for key: String in _active_chunks:
		_release_volcano_nodes(key, _active_chunks[key])
		_active_chunks[key].erase("volcano_keys")
	for info: Dictionary in _active_chunks.values():
		_acquire_volcano_nodes(info)


func _release_volcano_nodes(key: String, info: Dictionary) -> void:
	for vkey in info.get("volcano_keys", []):
		var entry: Dictionary = _volcano_nodes.get(vkey, {})
		if entry.is_empty():
			continue
		(entry["chunks"] as Dictionary).erase(key)
		if (entry["chunks"] as Dictionary).is_empty():
			var node: Node = entry["node"]
			if is_instance_valid(node):
				node.queue_free()
			_volcano_nodes.erase(vkey)


func _clear_all_chunks() -> void:
	_morphing.clear()
	_join_lod_task()  # it writes _node_geom, cleared below
	_desired_cache_cam = Vector3.INF  # the next pass recomputes from scratch
	_admit_queue.clear()
	_retired.clear()
	_stand_ins.clear()
	for key in _active_chunks.keys():
		_remove_chunk(key)
	_plants_kept.clear()
	_node_geom.clear()
	_node_geom_prefetch.clear()
	_known_mesh.clear()


# ------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------

func _chunk_key_hp(nside: int, ipix: int) -> String:
	return "hp_n%d_p%d" % [nside, ipix]


## Resolve the export-level ipix for a given chunk nside/ipix and return
## the populate zones cached from the recipe (v7+).
## Returns an empty Array if zones are not available (pre-v7 recipes or
## recipe not yet loaded).
## The local manifest.json (radius, nside, tile_res, data_version) and the elevation version the
## service serves should be the same export. They can drift: a re-export committed but not yet
## published, or published but not pulled. Said loudly, since the cache key and the geometry then
## follow the manifest while the tiles follow the service.
func _warn_version_mismatch(data: PlanetData) -> void:
	if data.remote_source == null or data.chunk_data_version == "":
		return
	if data.remote_source.version != data.chunk_data_version:
		push_warning("[PlanetTerrain] '%s': manifest.json is data_version %s but the tile service serves %s "
				% [data.planet_name, data.chunk_data_version, data.remote_source.version]
				+ "(channel %s) — pull the export or publish it." % StreamChannel.configured_name(data.planet_name))


func _get_chunk_populate_zones(info: Dictionary) -> Array:
	var nside: int = info.get("nside", 0)
	var ipix: int = info.get("ipix", -1)
	if nside <= 0 or ipix < 0:
		return []
	var export_ipix := ipix
	var cur_nside := nside
	while cur_nside > planet_data.export_nside:
		export_ipix = HEALPix.parent_pixel(export_ipix)
		cur_nside /= 2
	return planet_data.get_chunk_populate_zones(export_ipix)


## Map a chunk's runtime ipix to the export-level ipix by walking the HEALPix
## quadtree until nside matches planet_data.export_nside.
##
## Walks DOWN as well as up: a chunk coarser than export_nside covers four (or
## more) export pixels, and taking its FIRST child is what _try_create_or_defer
## already does to pick a recipe. Callers that only need "one export pixel this
## chunk belongs to" — bridge ownership does — get a stable answer either way.
func _get_export_ipix(info: Dictionary) -> int:
	var eipix: int = info.get("ipix", -1)
	var ns: int = info.get("nside", 0)
	if eipix < 0 or ns <= 0:
		return -1
	while ns > planet_data.export_nside:
		eipix = HEALPix.parent_pixel(eipix)
		ns /= 2
	while ns < planet_data.export_nside:
		eipix *= 4
		ns *= 2
	return eipix


## Pyramid tile [ipix, nside] a chunk actually samples its heights from — mirrors
## the logic in PlanetChunk (finer→walk up to nside_max; own level if baked).
## Returns ipix == -1 when the chunk is coarser than the coarsest baked level
## (per-vertex resolution, no single tile to gate a cache write on).
## Check if populate zones contain a specific biome type.
static func _zones_have_biome(zones: Array, biome_type: String) -> bool:
	for z in zones:
		if z.get("biome_type", "") == biome_type:
			return true
	return false


## Get zones matching a specific biome type from populate zones.
static func _zones_for_biome(zones: Array, biome_type: String) -> Array:
	var result: Array = []
	for z in zones:
		if z.get("biome_type", "") == biome_type:
			result.append(z)
	return result


## Compute the centroid of a biome zone polygon (in lon/lat degrees) and
## return it as a unit sphere direction vector.
static func _zone_centroid_dir(zone: Dictionary) -> Vector3:
	var poly: PackedVector2Array = zone.get("polygon", PackedVector2Array())
	var centroid := Vector2.ZERO
	if poly.size() > 0:
		for pt in poly:
			centroid += pt
		centroid /= float(poly.size())
	else:
		# Fallback: use bbox center.
		centroid = (zone.bbox_min + zone.bbox_max) * 0.5
	var lon_rad := deg_to_rad(centroid.x)
	var lat_rad := deg_to_rad(centroid.y)
	return Vector3(
		cos(lat_rad) * cos(lon_rad),
		sin(lat_rad),
		-cos(lat_rad) * sin(lon_rad)
	).normalized()


## Returns the world position used as the LOD reference point.
##   Client → active camera.
##   Server → closest connected player.
func _get_reference_position() -> Vector3:
	# Dans l'éditeur, get_viewport().get_camera_3d() ne rend pas la caméra de la vue 3D :
	# c'est EditorInterface qui la porte. Sans cela le quadtree n'aurait aucune référence
	# et l'éditeur n'afficherait rien.
	if Engine.is_editor_hint():
		var ed_local := _get_editor_camera_local()
		return Vector3.INF if ed_local == Vector3.INF else global_position + ed_local
	if is_server:
		var closest_dist := INF
		var closest_pos := Vector3.INF
		if NetworkOrchestrator and NetworkOrchestrator.players:
			for player in NetworkOrchestrator.players.values():
				if player and player is Node3D:
					var d := global_position.distance_to(player.global_position)
					if d < closest_dist:
						closest_dist = d
						closest_pos = player.global_position
		return closest_pos
	var vp := get_viewport()
	if vp:
		var cam := vp.get_camera_3d()
		if cam:
			return cam.global_position
		if _active_chunks.is_empty():
			print("[PlanetTerrain] _get_reference_position: viewport exists but NO active camera")
	else:
		if _active_chunks.is_empty():
				print("[PlanetTerrain] _get_reference_position: NO viewport")
	return Vector3.INF


# -- Editor flight ---------------------------------------------------------------------------------
#
# Fly the editor viewport as if it were over the body: local up always world up, forward following
# the curvature. The camera cannot be driven (see Planet's editor-flight section), so the BODY is
# moved under it instead — and the trick is that only the camera's DELTA matters, so it works whatever
# the editor does with the camera.
#
# Each frame:
#   * the body centre goes on the world -Y axis under the camera, at radius + altitude. The local up
#     where the camera stands is then world +Y BY CONSTRUCTION, wherever the editor put it;
#   * the body is turned so the tracked ground point sits under the camera;
#   * the camera's movement since the last frame is split: its vertical part changes the altitude, its
#     horizontal part ROLLS the tracked point across the surface by distance / (radius + altitude).

## Fly the editor camera in this body's frame instead of the world's. EDITOR ONLY: the body's
## transform is driven while this is on, and never saved (see Planet.editor_set_flight_transform).
##
## Normally toggled from the "Fly in planet frame" button in the 3D viewport toolbar rather than
## here — the toolbar keeps it reachable while you have the object you are PLACING selected, which
## is the whole point. This export is the state the button reads and writes.
@export var editor_planet_flight: bool = false

## Ground point under the camera, as a unit direction in the BODY's own frame.
var _flight_dir: Vector3 = Vector3.UP
## Height of the camera above the reference sphere, in metres.
var _flight_alt: float = 0.0
## Camera world position last frame; INF means "not seeded yet".
var _flight_last_cam: Vector3 = Vector3.INF
var _flight_was_on: bool = false

## A camera move larger than this fraction of (radius + altitude) is a TELEPORT, not flying — pressing
## F to frame a node, or typing coordinates. Rolling the surface by it would fling you across the
## globe, so the tracked point is re-seeded from where the camera actually is instead.
const FLIGHT_JUMP_FRACTION: float = 0.05

## Furthest editor_fly lets the viewport go, in radii from the body's centre: the whole body in view.
const FLY_MAX_RADII: float = 5.0

## Height above the GROUND at which the "Go to" buttons put the camera, in metres.
const GOTO_ALTITUDE: float = 200.0

## Drive the body under the editor camera. Called every frame from _physics_process, editor only.
func _editor_flight_step() -> void:
	var planet := get_parent() as Planet
	if planet == null or planet_data == null:
		return
	if not editor_planet_flight:
		if _flight_was_on:
			_flight_was_on = false
			_flight_last_cam = Vector3.INF
			planet.editor_end_flight()
		return

	var cam := _editor_camera_world()
	if cam == Vector3.INF:
		return
	var radius: float = planet_data.radius

	# Seeding, and re-seeding after a teleport: keep the camera exactly where it is and read the
	# ground point and altitude from the body as it stands right now, so switching the mode on (or
	# pressing F) never moves the view.
	var jumped: bool = _flight_last_cam != Vector3.INF 		and _flight_last_cam.distance_to(cam) > (radius + _flight_alt) * FLIGHT_JUMP_FRACTION
	if not _flight_was_on or _flight_last_cam == Vector3.INF or jumped:
		var to_cam: Vector3 = cam - planet.global_position
		var dist: float = to_cam.length()
		if dist < 1.0:
			return  # inside the centre: no direction to read
		_flight_alt = dist - radius
		_flight_dir = (planet.global_transform.basis.inverse() * (to_cam / dist)).normalized()
		_flight_was_on = true
		_flight_last_cam = cam
		_editor_flight_place(planet, cam, radius)
		return

	var move: Vector3 = cam - _flight_last_cam
	_flight_last_cam = cam

	# Vertical: straight onto the altitude. Clamped well above the centre so radius + altitude can
	# never reach zero, which would make the roll angle explode.
	_flight_alt = maxf(_flight_alt + move.y, -radius * 0.5)

	# Horizontal: roll the tracked point along the surface by the arc the camera just covered.
	var flat := Vector3(move.x, 0.0, move.z)
	var span: float = flat.length()
	if span > 0.0:
		var angle: float = span / maxf(radius + _flight_alt, 1.0)
		# Done in WORLD space and converted back, rather than reasoning about local axes: the tracked
		# point is at world +Y by construction, so rotating THAT is unambiguous.
		var axis: Vector3 = Vector3.UP.cross(flat / span)
		if axis.length_squared() > 0.000001:
			var moved: Vector3 = Basis(axis.normalized(), angle) * Vector3.UP
			_flight_dir = (planet.global_transform.basis.inverse() * moved).normalized()

	_editor_flight_place(planet, cam, radius)

## Put the body where the camera stands over `_flight_dir` at `_flight_alt`.
func _editor_flight_place(planet: Planet, cam: Vector3, radius: float) -> void:
	# Rotation taking the tracked ground point to world +Y, then the centre straight down from the
	# camera by radius + altitude. Both together put the camera over that point, upright.
	var basis := Basis(Quaternion(_flight_dir, Vector3.UP))
	var origin: Vector3 = cam - Vector3.UP * (radius + _flight_alt)
	planet.editor_set_flight_transform(Transform3D(basis, origin))

## The editor viewport camera in WORLD space. _get_editor_camera_local() answers relative to this
## body, which is no use here — flight is what moves the body.
func _editor_camera_world() -> Vector3:
	var local := _get_editor_camera_local()
	return Vector3.INF if local == Vector3.INF else global_position + local
