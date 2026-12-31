class_name MineSite
extends Node3D
## A village mine as a networked prop (Horizon type "mine"): a shaft of 250 m to 1 km opened in the ground, levels
## along it and galleries leaving each level, straight or chaotic (MineLayout, from the seed). Its node holds the
## surface works (collar, pad); the rock is meshed around the people near it (MineCells): visuals on the client,
## collision on the server.
##
## Network fields: seed and style (the plan), faces (how far players dug each gallery, by id), face_step (how many
## layers fell at each face) and gallery_max_m (how far each gallery may ever go, measured once by the server and
## persisted, MineLayout.limits). A field this node does not know yet is waited for, never guessed.
##
## The ground opens under the shaft through PlanetTerrain.register_mine_hole; the server also opens it from the
## stored data before this node exists (server.gd), under the same id, so nothing is rebuilt when it comes.

## Horizon type of a mine.
const TYPE := "mine"
## The shaft's lift: the truck elevator (a concrete tower against the wall, its platform hanging in the shaft).
const LIFT_SCENE := "scenes/_universe/structures/industrial/truck_elevator/truck_elevator.tscn"
## Depth (m) of the elevator's tower behind the face of its rails (the lift's origin).
const LIFT_TOWER_DEPTH_M := 6.93
## Height (m) of the elevator's platform, at the bottom, above the shaft's floor: it stops level with the top of its
## pit, whose ramp goes down to the floor.
const LIFT_PIT_M := 2.10
## Distance (m) from the face of the elevator's rails (the lift's origin) to the front of its platform's deck.
const LIFT_PLATFORM_FRONT_M := 8.0
## Gap (m) between the front of the platform and the shaft's flat side it runs down (the stations' floor edge).
const LIFT_FRONT_GAP_M := 0.07
## Width (m) of the collar's ring round the hole, and of its gap at +Z for the road on top of the lift's tower (the
## road, 7 m, and the stairs either side).
const COLLAR_WIDTH_M := 4.0
const LIFT_ROAD_GAP_M := 10.5
## How long (s) a drilled layer's blocks wait for the server once the drilling ended, or for their rocks once the
## layer fell, before the client lets them go.
const FRACTURE_WAIT_S := 4.0
## Deeper than this (m) under the collar, a body under the ground near a mine is put back on its floor
## (mine_near); shallower, it sank through the ground round the collar and goes back on the surface.
const RESCUE_DEPTH_M := 8.0
## Blocks within this distance (m) of the drill shake while it hammers.
const SHAKE_RADIUS_M := 1.6

## Every live mine, for MineSite.contains_point (the below-surface rescue must not pull anyone out of one).
static var _live: Array[MineSite] = []

@export_group("Shaft")
## Shallowest shaft (m) a seed may draw. The depth of each mine is drawn between this and depth_max_m.
@export_range(50.0, 1000.0, 1.0, "suffix:m") var depth_min_m: float = 250.0
## Deepest shaft (m) a seed may draw. Deeper mines get more levels (one every level_spacing m).
@export_range(50.0, 1000.0, 1.0, "suffix:m") var depth_max_m: float = 1000.0
## Radius (m) of the shaft and of the hole in the ground. 8.5 m: the lift's tower (6.9 m deep) stands against the +Z
## wall, its back a metre in the rock, and its platform (8 m) reaches the shaft's flat side at -Z, where the stations
## open (MineLayout shaft_flat_m). Raising it sinks the tower deeper in the rock; lowering it leaves its back in the air.
@export_range(5.0, 40.0, 0.5, "suffix:m") var shaft_radius_m: float = 8.5
## Relief (m) of the shaft wall: higher = rougher rock, 0 = a smooth cylinder.
@export_range(0.0, 2.0, 0.05, "suffix:m") var shaft_roughness_m: float = 0.5
## Depth (m) of the first level under the ground.
@export_range(10.0, 200.0, 1.0, "suffix:m") var first_level_m: float = 40.0
## Smallest gap (m) between two levels: lower = more levels in the same depth.
@export_range(20.0, 300.0, 1.0, "suffix:m") var level_spacing_min_m: float = 60.0
## Largest gap (m) between two levels.
@export_range(20.0, 300.0, 1.0, "suffix:m") var level_spacing_max_m: float = 90.0

@export_group("Galleries")
## Style of the galleries: "seeded" = drawn from each mine's seed (half straight, half chaotic), "straight" = every
## mine's galleries run straight, "chaotic" = they wander and branch.
@export_enum("seeded", "straight", "chaotic") var force_style: String = "seeded"
## Fewest galleries a level gets.
@export_range(1, 12) var galleries_min: int = 2
## Most galleries a level gets.
@export_range(1, 12) var galleries_max: int = 6
## Width (m) of a gallery at its floor: 6 m lets a truck in, lower = tighter galleries.
@export_range(2.0, 12.0, 0.1, "suffix:m") var gallery_width_m: float = 6.0
## Height (m) of a gallery at its centre.
@export_range(2.0, 10.0, 0.1, "suffix:m") var gallery_height_m: float = 4.5
## Shortest length (m) a gallery is dug to before anyone mines it.
@export_range(5.0, 200.0, 1.0, "suffix:m") var initial_min_m: float = 20.0
## Longest length (m) a gallery is dug to before anyone mines it.
@export_range(5.0, 200.0, 1.0, "suffix:m") var initial_max_m: float = 60.0
## Longest a gallery may ever get (m), mined faces included. It stops sooner near another gallery or the surface.
@export_range(20.0, 2000.0, 1.0, "suffix:m") var gallery_cap_m: float = 500.0
## Relief (m) of the gallery walls: higher = rougher, more broken rock.
@export_range(0.0, 2.0, 0.05, "suffix:m") var wall_roughness_m: float = 0.6
## Size of that relief (1/m): higher = smaller bumps, lower = broad bulges.
@export_range(0.05, 1.0, 0.01) var wall_frequency: float = 0.35
## Rock (m) kept over a gallery: it stops before the ground above gets thinner than this.
@export_range(5.0, 200.0, 1.0, "suffix:m") var min_cover_m: float = 30.0

@export_group("Face")
## Time (s) a player holds the mining tool on a face's fault before a layer of rock falls.
@export_range(1.0, 120.0, 0.5, "suffix:s") var face_seconds: float = 20.0
## Thickness (m) of a fallen layer: how far the gallery moves on each time, and how deep its blocks go. Lower =
## thinner blocks and more layers to mine.
@export_range(0.3, 3.0, 0.05, "suffix:m") var layer_m: float = 0.8
## How far (m) the player who broke a layer walks back on their own, down the gallery and away from the falling
## blocks. Stops sooner against a block, a truck or a wall. 0 = no walk back.
@export_range(0.0, 20.0, 0.5, "suffix:m") var retreat_m: float = 6.0
## Fewest blocks a layer breaks into. More blocks = smaller ones (a 6 × 4.5 m face in 25 blocks: about 0.9 m
## across), and more rigid bodies in the gallery.
@export_range(4, 80) var fragment_min: int = 20
## Most blocks a layer breaks into.
@export_range(4, 80) var fragment_max: int = 30
## How far (m) a cracked block comes out of the wall while the face is drilled: wider = cracks seen from further.
@export_range(0.0, 0.2, 0.005, "suffix:m") var crack_open_m: float = 0.03
## Largest tilt (degrees) of a cracked block as it comes out: higher = a more broken-looking face.
@export_range(0.0, 10.0, 0.1, "suffix:°") var crack_tilt_deg: float = 1.5
## Sound of a block cracking while the face is drilled (empty = silent).
@export var sfx_crack: AudioStream
## Loudness of that sound in decibels (0 = the sample's own level).
@export_range(-40.0, 12.0, 0.5) var sfx_crack_db: float = -6.0
## Lowest gold purity (0..1) a fallen layer may get; drawn once per layer, all its rocks carry it.
@export_range(0.0, 1.0, 0.01) var gold_min: float = 0.02
## Highest gold purity (0..1) a fallen layer may get.
@export_range(0.0, 1.0, 0.01) var gold_max: float = 0.30
## Sound of a layer falling, heard round the face (empty = silent).
@export var sfx_layer_fall: AudioStream
## Loudness of that sound in decibels (0 = the sample's own level).
@export_range(-40.0, 12.0, 0.5) var sfx_layer_fall_db: float = 0.0

@export_group("Broken rock")
## What each strike of the drill throws off the face: chips, dust, sparks.
@export var drill_blow: RockBlow = preload("res://scenes/_universe/structures/industrial/mines/shaft/blows/drill.tres")
## What comes out of a crack as it opens.
@export var crack_blow: RockBlow = preload("res://scenes/_universe/structures/industrial/mines/shaft/blows/crack.tres")
## The grit that keeps falling from the open cracks while the face is drilled, several times a second.
@export var trickle_blow: RockBlow = preload("res://scenes/_universe/structures/industrial/mines/shaft/blows/trickle.tres")
## What each block sheds as the layer falls.
@export var fall_blow: RockBlow = preload("res://scenes/_universe/structures/industrial/mines/shaft/blows/fall.tres")
## What each piece of the layer's thin rim, which makes no block, breaks into as the layer falls.
@export var burst_blow: RockBlow = preload("res://scenes/_universe/structures/industrial/mines/shaft/blows/burst.tres")

@export_group("Dust cloud")
## Time (s) the dust of a fallen layer takes to clear from the gallery: the view comes back slowly, then the gallery
## clears towards the end. Higher = the dust hangs longer.
@export_range(5.0, 180.0, 1.0, "suffix:s") var dust_clear_s: float = 40.0
## How far (m) up the gallery from the face the dust spreads (never past the station). Higher = more of the gallery
## blinded.
@export_range(5.0, 120.0, 1.0, "suffix:m") var dust_reach_m: float = 40.0
## Time (s) the dust takes to rush nine tenths of the way up the gallery: lower = a faster blast.
@export_range(0.5, 30.0, 0.5, "suffix:s") var dust_spread_s: float = 6.0
## How far (m) one sees in the dust at its thickest, a second after the fall: lower = nothing at all to be seen.
@export_range(0.1, 10.0, 0.1, "suffix:m") var dust_visibility_m: float = 0.8
## Colour of the dust (lit by the lights in it: dark in the dark, pale in a torch's beam).
@export var dust_color: Color = Color(0.62, 0.6, 0.56)

@export_group("Lift")
## Speed (m/s) of the shaft's vehicle lift: 10 m/s takes a kilometre in under two minutes.
@export_range(0.5, 10.0, 0.1, "suffix:m/s") var lift_speed_m_s: float = 10.0

@export_group("Rendering")
## Material of the rock walls (triplanar in the mine's frame).
@export var wall_material: Material = preload("res://scenes/planet/cave/libraries/gabarits/rock_wall.tres")
## Material of the floors.
@export var floor_material: Material = preload("res://scenes/planet/cave/libraries/gabarits/rock_floor.tres")
## Material of the fresh rock inside the cracks of a broken layer, and of its blocks' broken sides.
@export var crack_material: Material = preload("res://assets/_universe/_shared/materials/mat_rock_mine_crack/mat_rock_mine_crack.tres")
## How the mine shows the rock it is dug in (CaveMineralStyle): its walls, floor and broken blocks are the milky rock of
## a cave beside it, tinted alike, but raw and dull as the drill leaves it, not polished by water; without crystals, and
## lit by no sun nor sky past the shaft's first metres. Empty = the three materials above, as they are.
@export var mineral_style: CaveMineralStyle = preload("res://scenes/_universe/structures/industrial/mines/shaft/mine_mineral_style.tres")
## Distance (m) around the player within which the rock is built. Higher = seen further down the galleries, more
## cells in memory and more building.
@export_range(40.0, 600.0, 1.0, "suffix:m") var view_radius_m: float = 160.0

# Network fields (mine_def.json).
var seed: int = 0
var style: String = ""
var faces: Dictionary = {}
var face_step: Dictionary = {}
var gallery_max_m: Dictionary = {}
var lift_spawned: bool = false

## Set by the server (sleep, zone hand-over) or the client (out of range) before freeing this node while the mine
## stays in the world: its hole stays open, as TerrainPad.keep_on_exit.
var keep_on_exit := false

var _layout: Dictionary = {}
var _layout_key := ""
var _dug: Dictionary = {}
var _cells: MineCells = null
var _terrain: PlanetTerrain = null
var _hole_signature := ""
var _measuring := -1
var _measure_result: Array = []
## The open faces, by gallery id.
var _faces: Dictionary = {}
## The box holding the mine's air as dug now (mine frame, with a margin): what contains_global looks at first.
var _bounds := AABB()
## How far each gallery's rock is meshed: _dug, plus the layer a client shows open while it is being drilled.
var _cells_dug: Dictionary = {}
## Layers waited for (MineFracture.blocks_for): ref_key -> {ref, gap, waiters}.
var _fracture_jobs: Dictionary = {}
## CLIENT: the layer drilled at a face, by gallery id: {step, from, to, hit, state, progress, deadline, node, blocks,
## onsets, tilts, cracked, gone, breakage, rock}. state: "drilling", "done" (drilled, the server's answer awaited),
## "falling" (the layer fell, its rocks awaited) or "closing" (let go before the end: the wall shuts again). breakage:
## its MineBreakage. rock: MineCells.rock as the drilling began, the layer still shut.
var _previews: Dictionary = {}
## Client: the rock the mine is dug in as the caves show it ([method _mineral]), once looked up.
var _mineral_value: CaveMineral = null
var _mineral_known := false

## The PropSync child's uuid on the node itself: what makes the mine a networked parent (PropSpawn.find_net_parent).
var uuid: String:
    get:
        var sync := PropSync.of(self)
        return sync.uuid if sync != null else ""
    set(value):
        var sync := PropSync.of(self)
        if sync != null:
            sync.uuid = value


func apply_prop_data(data: Dictionary) -> void:
    var before := face_step.duplicate()
    for field: String in ["faces", "face_step", "gallery_max_m"]:
        if data.get(field) is Dictionary:
            set(field, (data[field] as Dictionary).duplicate())
    if data.has("seed") and data.seed != null:
        seed = int(data.seed)
    if data.has("style") and data.style != null:
        style = str(data.style)
    if data.has("lift_spawned") and data.lift_spawned != null:
        lift_spawned = bool(data.lift_spawned)
    if is_inside_tree() and not _layout.is_empty() and not GameOrchestrator.is_server():
        for key: String in face_step:
            if int(face_step[key]) > int(before.get(key, 0)):
                _layer_fell(int(key))  # where the old face stood, before the refresh moves it
    if is_inside_tree():
        PerfTasks.deferred("mine_site:refresh", _refresh)


func _enter_tree() -> void:
    if not _live.has(self):
        _live.append(self)
    set_notify_transform(true)
    _fit_collar()
    PerfTasks.deferred("mine_site:refresh", _refresh)


## The concrete collar round the hole, at the shaft's radius: a ring over the cut edge, a low parapet inside, and a
## gap at +Z where the road on top of the lift's tower comes in.
func _fit_collar() -> void:
    var ring := get_node_or_null("Collar/Ring") as CSGCylinder3D
    if ring == null:
        return
    var radius := shaft_radius_m
    ring.radius = radius + COLLAR_WIDTH_M
    (get_node("Collar/Ring/Bore") as CSGCylinder3D).radius = radius - 1.0
    (get_node("Collar/Parapet") as CSGCylinder3D).radius = radius - 0.6
    (get_node("Collar/Parapet/Inside") as CSGCylinder3D).radius = radius - 1.0
    var gap := get_node("Collar/LiftGap") as CSGBox3D
    var from := radius - 2.0
    var to := radius + COLLAR_WIDTH_M + 1.0
    gap.size = Vector3(LIFT_ROAD_GAP_M, 6.0, to - from)
    gap.position = Vector3(0.0, 0.0, (from + to) * 0.5)


func _exit_tree() -> void:
    _live.erase(self)
    _fracture_jobs.clear()  # the builds are shared (MineFracture): they finish for whoever asks next
    if _measuring >= 0:
        PerfTasks.wait(_measuring, "mine_site")
        _measuring = -1


func _notification(what: int) -> void:
    if what == NOTIFICATION_TRANSFORM_CHANGED:
        PerfTasks.deferred("mine_site:register_hole", _register_hole)  # the server seats the mine on its pad: the hole follows
    elif what == NOTIFICATION_PREDELETE and not keep_on_exit and is_instance_valid(_terrain) and not uuid.is_empty():
        _terrain.unregister_mine_hole(uuid)


## The tunables of MineLayout, from the exports.
func layout_settings() -> Dictionary:
    var out := {}
    for key: String in MineLayout.DEFAULTS:
        if key in self:
            out[key] = get(key)
    return out


## The plan of this mine, {} while its seed is unknown.
func layout() -> Dictionary:
    return _layout


## How far each gallery is dug (MineLayout.dug), by gallery id.
func dug() -> Dictionary:
    return _dug


## Is [param global_point] in the air of a live mine (shaft, station or dug gallery)?
static func contains_point(global_point: Vector3) -> bool:
    for mine in _live:
        if is_instance_valid(mine) and mine.contains_global(global_point):
            return true
    return false


## How far underground [param global_point] is, 0 (open air, or not in a mine) .. 1 (deep in a mine's air): the share
## of the sun, the moons and the sky's ambient a client takes off there (PlayerSunLight). The same curve as the rock's
## own open sky (MineMesher.open_sky), so the walls and what stands among them darken together.
static func underground_at(global_point: Vector3) -> float:
    var mine := mine_at(global_point)
    if mine == null:
        return 0.0
    var local := mine.global_transform.affine_inverse() * global_point
    return 1.0 - MineMesher.open_sky(-local.y)


## The live mine of uuid [param id], or null. The mine is a child of its village: it is not in the server's
## props_list under its own type, so the live list is what finds it.
static func find(id: String) -> MineSite:
    if id.is_empty():
        return null
    for mine in _live:
        if is_instance_valid(mine) and mine.uuid == id:
            return mine
    return null


## The live mine whose air holds [param global_point], or null.
static func mine_at(global_point: Vector3) -> MineSite:
    for mine in _live:
        if is_instance_valid(mine) and mine.contains_global(global_point):
            return mine
    return null


## The live mine whose rock [param global_point] is in or near (within [param margin_m] of its dug air) and deep
## under its collar (RESCUE_DEPTH_M), or null: who fell through a mine's floor belongs back in the mine, not on the
## ground above it. Someone who sank through the ground round the collar is not down the mine.
static func mine_near(global_point: Vector3, margin_m: float) -> MineSite:
    for mine in _live:
        if not is_instance_valid(mine) or mine._layout.is_empty() or not mine.is_inside_tree():
            continue
        var local := mine.global_transform.affine_inverse() * global_point
        if local.y < -RESCUE_DEPTH_M and mine._bounds.grow(margin_m).has_point(local):
            return mine
    return null


## The floor of this mine nearest [param global_point], back from the faces (world), raised by [param lift_m].
func floor_near_global(global_point: Vector3, lift_m: float) -> Vector3:
    var local := global_transform.affine_inverse() * global_point
    var floor := MineLayout.floor_near(_layout, _dug, local)
    if floor == Vector3.INF:
        floor = Vector3(0.0, -float(_layout.depth), 0.0)
    return global_transform * (floor + Vector3.UP * lift_m)


## Is the rock round [param global_point] (and a couple of metres under it) built with the latest geometry? What
## a body or a player waits for before falling there (server).
func rock_ready_at(global_point: Vector3) -> bool:
    if _cells == null:
        return false
    var local := global_transform.affine_inverse() * global_point
    return _cells.ready_at(local) and _cells.ready_at(local + Vector3.DOWN * 2.0)


func contains_global(global_point: Vector3) -> bool:
    if _layout.is_empty():
        return false
    var local := global_transform.affine_inverse() * global_point
    if not _bounds.has_point(local):
        return false
    return MineLayout.contains(_layout, _dug, local)


func _refresh() -> void:
    if not is_inside_tree() or Engine.is_editor_hint():
        return
    var server: bool = GameOrchestrator.is_server()
    if seed == 0:
        if not server or uuid.is_empty():
            return  # the server draws it from the uuid and persists it
        seed = _seed_from(uuid)
        _persist({"seed": seed})
    var wanted := style
    if force_style == MineLayout.STYLE_STRAIGHT or force_style == MineLayout.STYLE_CHAOTIC:
        wanted = force_style
    var settings := layout_settings()
    var key := "%d|%s|%s" % [seed, wanted, settings]
    var fresh := key != _layout_key
    if fresh:
        _layout_key = key
        _layout = MineLayout.generate(seed, settings, wanted)
        if server and style != str(_layout.style):
            style = str(_layout.style)
            _persist({"style": style})
            if wanted.is_empty():
                # The same plan as forcing the style drawn (the seed draws it first either way): not a new mine.
                _layout_key = "%d|%s|%s" % [seed, style, settings]
    _dug = MineLayout.dug(_layout, faces, gallery_max_m)
    _bounds = (MineLayout.graph(_layout, _dug).bounds as AABB).grow(5.0)
    _sync_cells(fresh)
    _update_faces()
    _register_hole()
    if server and gallery_max_m.is_empty():
        _measure_limits()
    if server and not lift_spawned:
        _spawn_lift()
    if not server and get_node_or_null("Crowd") == null:
        var crowd := MineCrowd.new()
        crowd.name = "Crowd"
        add_child(crowd)


## A stable seed from the mine's uuid (never 0).
static func _seed_from(id: String) -> int:
    var digest := id.sha256_buffer()
    var value := 0
    for index in 6:
        value = (value << 8) | digest[index]
    return maxi(1, value)


func _persist(update: Dictionary) -> void:
    var sync := PropSync.of(self)
    if sync != null and GameOrchestrator.is_server():
        sync.server_prop_update(update)


## The cells a change of dug lengths from [param before] to [param after] reshapes.
func _changed_cells(before: Dictionary, after: Dictionary) -> Dictionary:
    var out := {}
    for id: int in before.keys() + after.keys():
        var from := float(before.get(id, 0.0))
        var to := float(after.get(id, 0.0))
        if is_equal_approx(from, to):
            continue
        out.merge(MineLayout.face_cells(_layout, _layout.galleries[id], from, to, MineCells.CELL_M))
    return out


## Mesh the rock as dug, plus the layers a client shows open while they are drilled. [param fresh]: a new plan,
## every cell again.
func _sync_cells(fresh: bool = false) -> void:
    var wanted := _dug.duplicate()
    for id: int in _previews:
        var preview: Dictionary = _previews[id]
        if str(preview.state) != "closing" and wanted.has(id):
            wanted[id] = maxf(float(wanted[id]), float(preview.to))
    _ensure_cells()
    if _cells != null:
        if fresh:
            _cells.set_graph(MineLayout.graph(_layout, wanted))
        elif wanted != _cells_dug:
            _cells.set_graph(MineLayout.graph(_layout, wanted), _changed_cells(_cells_dug, wanted))
    _cells_dug = wanted


func _ensure_cells() -> void:
    if _cells != null:
        return
    if not MineMesher.warm():
        push_warning("[MineSite] %s : module natif absent, la roche de la mine n'est pas construite" % name)
        return
    _cells = MineCells.new()
    _cells.name = "Rock"
    _cells.physics = GameOrchestrator.is_server()
    var mineral := wall_mineral()
    _cells.wall_material = mineral.surface_material("wall", wall_material, mineral_style) if mineral else wall_material
    _cells.floor_material = mineral.surface_material("floor", floor_material, mineral_style) if mineral else floor_material
    if mineral != null:
        # Open sky read from the vertex colour (MineMesher.to_mesh): the shaft's top keeps the daylight.
        _cells.dress = func(instance: GeometryInstance3D) -> void: mineral.dress_surface(instance, mineral_style, 1)
    _cells.view_radius_m = view_radius_m
    _cells.step_m = float(MineLayout.DEFAULTS.cell_m)
    _cells.viewers = _viewers
    add_child(_cells)


## Where the people who need the rock are, in the mine frame: every player on the server, the camera on a client.
func _viewers() -> Array:
    var out: Array = []
    var inverse := global_transform.affine_inverse()
    if GameOrchestrator.is_server():
        for player in get_tree().get_nodes_in_group("player"):
            if player is Node3D:
                out.append(inverse * (player as Node3D).global_position)
    else:
        var camera := get_viewport().get_camera_3d()
        if camera != null:
            out.append(inverse * camera.global_position)
    return out


func _register_hole() -> void:
    if _layout.is_empty() or uuid.is_empty():
        return
    var terrain := _planet_terrain()
    if terrain == null:
        return
    if _terrain != null and _terrain != terrain and is_instance_valid(_terrain):
        _terrain.unregister_mine_hole(uuid)
    _terrain = terrain
    var frame := frame_in(terrain)
    var hole := MinePlacement.make(uuid, frame, shaft_radius_m, float(_layout.depth))
    if hole.signature() == _hole_signature:
        return
    _hole_signature = hole.signature()
    terrain.register_mine_hole(hole)


## The frame of gallery [param id]'s face [param distance] m along it: origin on the floor there, -Z along the
## gallery (level), +Y up.
func face_frame(id: int, distance: float) -> Transform3D:
    return face_frame_in(_layout, id, distance)


## [method face_frame] in the plan [param layout].
static func face_frame_in(layout: Dictionary, id: int, distance: float) -> Transform3D:
    var gallery: Dictionary = layout.galleries[id]
    var forward := MineLayout.direction_at(gallery, distance)
    forward = Vector3(forward.x, 0.0, forward.z).normalized()
    var back := -forward
    return Transform3D(Basis(Vector3.UP.cross(back), Vector3.UP, back), MineLayout.point_at(gallery, distance))


## The fault of layer [param step] of gallery [param id]'s face, seeded: [normal in the face's XY plane, offset].
## Through the gallery's axis, at any tilt, within 0.6 m of the face's middle.
func fault_of(id: int, step: int) -> Array:
    return fault_in(seed, _layout, id, step)


## [method fault_of] for the mine of seed [param mine_seed] and plan [param layout].
static func fault_in(mine_seed: int, layout: Dictionary, id: int, step: int) -> Array:
    var rng := RandomNumberGenerator.new()
    rng.seed = ("%d|fault|%d|%d" % [mine_seed, id, step]).hash()
    var angle := rng.randf_range(0.0, PI)
    var normal := Vector2(cos(angle), sin(angle))
    var center := Vector2(0.0, float(layout.settings.gallery_height_m) * 0.45)
    return [normal, center.dot(normal) + rng.randf_range(-0.6, 0.6)]


## One MineFace per gallery whose face can still move on, kept at its dug end with the current fault.
func _update_faces() -> void:
    var open := {}
    if not _layout.is_empty() and not gallery_max_m.is_empty():
        for id: int in _dug:
            if MineLayout.face_open(_layout, id, faces, gallery_max_m):
                open[id] = true
    for id: int in _faces.keys():
        if not open.has(id):
            (_faces[id] as Node).queue_free()
            _faces.erase(id)
    var client: bool = not GameOrchestrator.is_server()
    for id: int in open:
        var step := int(face_step.get(str(id), 0))
        var frame := face_frame(id, float(_dug[id]))
        var face: MineFace = _faces.get(id)
        if face != null and face.step == step and face.transform.is_equal_approx(frame):
            continue
        if face == null:
            face = MineFace.new()
            face.name = "Face%d" % id
            add_child(face)
            _faces[id] = face
        var fault := fault_of(id, step)
        face.mine = self
        face.gallery = id
        face.step = step
        face.half_width = float(_layout.settings.gallery_width_m) * 0.5
        face.height = float(_layout.settings.gallery_height_m)
        face.fault_normal = fault[0]
        face.fault_offset = fault[1]
        face.transform = frame
        face.build(client)


## SERVER: a player held the tool [param face_seconds] on the face of gallery [param id], layer [param step], at
## [param hit] (mine frame). A layer falls if it was the current layer's face (anywhere on it), within reach; the
## player then walks back [member retreat_m] down the gallery. True when it fell.
func server_perforate_face(player: Node3D, id: int, step: int, hit: Vector3) -> bool:
    var who := str(player.get("client_uuid")) if player != null else "?"
    var face: MineFace = _faces.get(id)
    if face == null:
        push_warning("[MineSite] %s: %s perforated gallery %d, which has no open face" % [name, who, id])
        return false
    if step != face.step or step != int(face_step.get(str(id), 0)):
        # Another player's layer fell meanwhile: not a disagreement, the client sees the new face shortly.
        print("[MineSite] %s: %s perforated layer %d of gallery %d, already at layer %d"
                % [name, who, step, id, int(face_step.get(str(id), 0))])
        return false
    var local := face.transform.affine_inverse() * hit
    if not face.is_on_face_local(local):
        push_warning("[MineSite] %s: %s hit gallery %d off its face (%.2v in the face's frame)" % [name, who, id, local])
        return false
    if player != null:
        var reach := (global_transform * hit).distance_to(player.global_position)
        if reach > 5.0:
            push_warning("[MineSite] %s: %s hit gallery %d's face from %.1f m (5 m at most)" % [name, who, id, reach])
            return false
    print("[MineSite] %s: %s broke layer %d of gallery %d" % [name, who, step, id])
    server_break_face(id)
    if player != null and retreat_m > 0.0 and player.has_method("server_retreat"):
        # Down the gallery, out of the way of the blocks: the face frame's +Z (its -Z runs into the rock).
        var frame: Transform3D = global_transform if is_inside_tree() else transform
        player.server_retreat((frame.basis * face.transform.basis.z).normalized(), retreat_m)
    return true


## SERVER: layer [member face_step] of gallery [param id]'s face falls: the gallery moves on by layer_m (never past
## its limit) and the layer's rocks drop in front of the old face.
func server_break_face(id: int) -> void:
    if not MineLayout.face_open(_layout, id, faces, gallery_max_m):
        return
    var key := str(id)
    var gallery: Dictionary = _layout.galleries[id]
    var reach := minf(float(gallery_max_m[key]), float(_layout.settings.gallery_cap_m))
    var from := float(_dug.get(id, gallery.initial_m))
    var step := int(face_step.get(key, 0))
    faces[key] = minf(float(faces.get(key, 0.0)) + layer_m, reach - float(gallery.initial_m))
    face_step[key] = step + 1
    var to := minf(float(gallery.initial_m) + float(faces[key]), reach)
    _persist({"faces": faces, "face_step": face_step})
    if is_inside_tree() and to > from:
        var purity := layer_purity(id, step)
        var ref := MineFracture.layer_ref(self, id, step, from, to)
        fragments_for(id, step, from, to, MineFracture.BODY_GAP_M,
            func(blocks: Array) -> void: _spawn_fragments(id, step, ref, purity, blocks))
    _refresh()


## The gold purity (0..1) of layer [param step] of gallery [param id]: drawn once, every block of the layer carries it.
func layer_purity(id: int, step: int) -> float:
    var rng := RandomNumberGenerator.new()
    rng.seed = ("%d|debris|%d|%d" % [seed, id, step]).hash()
    return rng.randf_range(minf(gold_min, gold_max), maxf(gold_min, gold_max))


## SERVER: the blocks of layer [param step] of gallery [param id] (it stood from [param from] to [param to] m along
## the gallery) become mining rocks (MineRock), each where it stood in the wall, kept still until the new rock is
## built round it. Minable like any rock, cut until carried. Gold, at one purity for the layer (their ore_seed);
## the dust stays dust.
func _spawn_fragments(id: int, step: int, ref: Dictionary, purity: float, blocks: Array) -> void:
    if not is_inside_tree() or blocks.is_empty():
        return
    var host := _host_rock()
    var density := RockMining.INERT_DENSITY_DEFAULT
    if MineralRegistry.has_mineral(StringName(host)):
        density = MineralRegistry.get_mineral(StringName(host)).density_kg_m3
    var layer := "%s|layer|%d|%d" % [uuid, id, step]
    var tint := _wall_tint()
    var rocks: Array = []
    for block: Dictionary in blocks:
        if MineFracture.is_dust(block):
            continue
        var at: Vector3 = block.centroid
        var block_ref := ref.duplicate(true)
        block_ref.index = int(block.index)
        block_ref.tint = tint
        rocks.append({
            "type": MineRock.TYPE,
            "uuid": PropSpawn.stable_uuid("%s#%d" % [layer, int(block.index)]),
            "position": {"x": at.x, "y": at.y, "z": at.z},
            "rotation": {"x": 0.0, "y": 0.0, "z": 0.0},
            "scenename": MineRock.SCENE,
            "parent_id": uuid,
            "mine_block": block_ref,
            "ore_seed": gold_seed(layer, int(block.index), purity),
            "mineral_id": "gold",
            "host_rock_id": host,
            "inert_density": density,
            "ground_color": "",
        })
    print("[MineSite] %s: layer %d of gallery %d broke into %d rocks (%d blocks, gold %.0f %%)"
            % [name, step, id, rocks.size(), blocks.size(), purity * 100.0])
    if not rocks.is_empty():
        NetworkOrchestrator.spawn_props_authoritative(rocks)


## The blocks of layer [param step] of gallery [param id], standing from [param from_m] to [param to_m] along it, with
## [param gap] (m) between them (MineFracture.blocks_for, shared with the rocks): given to [param done] (an Array of
## blocks, [] when they cannot be built) at once when known, else once a worker made them.
func fragments_for(id: int, step: int, from_m: float, to_m: float, gap: float, done: Callable) -> void:
    if _layout.is_empty():
        done.call([])
        return
    var ref := MineFracture.layer_ref(self, id, step, from_m, to_m)
    var blocks: Variant = MineFracture.blocks_for(ref, gap)
    if blocks != null:
        done.call(blocks)
        return
    var key := MineFracture.ref_key(ref, gap)
    if not _fracture_jobs.has(key):
        _fracture_jobs[key] = {"ref": ref, "gap": gap, "waiters": []}
    (_fracture_jobs[key].waiters as Array).append(done)
    set_process(true)


func _collect_fractures() -> void:
    for key: String in _fracture_jobs.keys():
        var job: Dictionary = _fracture_jobs[key]
        var blocks: Variant = MineFracture.blocks_for(job.ref, float(job.gap))
        if blocks == null:
            continue
        _fracture_jobs.erase(key)
        if (blocks as Array).is_empty():
            push_warning("[MineSite] %s: layer %s could not be broken (native mesher missing?)" % [name, key])
        for waiter: Callable in job.waiters:
            if waiter.is_valid():
                waiter.call(blocks)


func _process(delta: float) -> void:
    _collect_fractures()
    if not _previews.is_empty():
        _update_previews(delta)
    if _fracture_jobs.is_empty() and _previews.is_empty():
        set_process(false)


# ------------------------------------------------------------------------------------------------ the drilled face

## CLIENT: a player started drilling gallery [param id]'s face at [param hit] (world): its layer shows, its blocks
## crack open as the drilling goes on (fracture_progress). Returns where the bit meets the rock one sees (world): the
## face's shell the tool hits is behind it.
func fracture_begin(id: int, hit: Vector3) -> Vector3:
    if GameOrchestrator.is_server() or not _dug.has(id) or not MineLayout.face_open(_layout, id, faces, gallery_max_m):
        return hit
    var step := int(face_step.get(str(id), 0))
    var from := float(_dug[id])
    var reach := minf(float(gallery_max_m.get(str(id), 0.0)), float(_layout.settings.gallery_cap_m))
    var to := minf(from + layer_m, reach)
    if to - from < 0.05:
        return hit
    var local_hit := face_frame(id, from).affine_inverse() * (global_transform.affine_inverse() * hit)
    var preview: Variant = _previews.get(id)
    if preview != null and int(preview.step) == step and str(preview.state) != "falling":
        preview.state = "drilling"
        preview.hit = local_hit
        preview.progress = 0.0
        preview.onsets = PackedFloat32Array()
        _sync_cells()
        _apply_onsets(id)
        return _aim_bit(id, hit)
    if preview != null:
        _drop_preview(id)
    _previews[id] = {"step": step, "from": from, "to": to, "hit": local_hit, "state": "drilling", "progress": 0.0,
        "deadline": 0.0, "node": null, "blocks": [], "onsets": PackedFloat32Array(), "tilts": [], "cracked": {},
        "gone": {}, "shown": false, "breakage": MineBreakage.new(self, id, from),
        "rock": _cells.rock() if _cells != null else null}
    set_process(true)
    _sync_cells()
    fragments_for(id, step, from, to, 0.0, func(blocks: Array) -> void: _preview_ready(id, step, blocks))
    return _aim_bit(id, hit)


## The bit of the tool that hits gallery [param id]'s shell at [param hit] stands on the rock one sees before it, at
## the point returned (both in the world).
func _aim_bit(id: int, hit: Vector3) -> Vector3:
    var preview: Dictionary = _previews[id]
    var at := global_transform.affine_inverse() * hit
    var out := face_frame(id, float(preview.from)).basis.z
    if preview.rock != null:
        at = MineCells.way_out(preview.rock, at, out, MineFace.SHELL_BEHIND_M * 5.0)
    (preview.breakage as MineBreakage).aim(at)
    return global_transform * at


## CLIENT: how far (0..1) the drilling of gallery [param id]'s face has gone.
func fracture_progress(id: int, progress: float) -> void:
    var preview: Variant = _previews.get(id)
    if preview != null and str(preview.state) == "drilling":
        preview.progress = clampf(progress, 0.0, 1.0)


## CLIENT: the drill strikes gallery [param id]'s face.
func drill_strike(id: int) -> void:
    var preview: Variant = _previews.get(id)
    if preview != null and str(preview.state) == "drilling":
        (preview.breakage as MineBreakage).drill()


## CLIENT: the drilling of gallery [param id]'s face stopped: [param completed] = held to the end (the layer falls
## once the server says so), else let go (the cracks close).
func fracture_end(id: int, completed: bool) -> void:
    var preview: Variant = _previews.get(id)
    if preview == null or str(preview.state) != "drilling":
        return
    if completed:
        preview.state = "done"
        preview.progress = 1.0
        preview.deadline = Time.get_ticks_msec() / 1000.0 + FRACTURE_WAIT_S
    else:
        preview.state = "closing"
        _sync_cells()


## CLIENT: rock [param index] of layer [param step] of gallery [param id] is here (MineRock): its block in the wall
## goes.
func rock_arrived(id: int, step: int, index: int) -> void:
    var preview: Variant = _previews.get(id)
    if preview == null or int(preview.step) != step:
        return
    (preview.gone as Dictionary)[index] = true
    var node: Node3D = preview.node
    if node != null and is_instance_valid(node):
        var block := node.get_node_or_null("Block%d" % index) as Node3D
        if block != null:
            block.visible = false


func _preview_ready(id: int, step: int, blocks: Array) -> void:
    var preview: Variant = _previews.get(id)
    if preview == null or int(preview.step) != step or blocks.is_empty():
        if preview != null and blocks.is_empty():
            _drop_preview(id)
        return
    var node := Node3D.new()
    node.name = "Fracture%d" % id
    node.visible = false
    add_child(node)
    var rng := RandomNumberGenerator.new()
    rng.seed = ("%d|tilt|%d|%d" % [seed, id, step]).hash()
    var tilts: Array = []
    var mineral := wall_mineral()
    var walls := mineral.surface_material("wall", wall_material, mineral_style) if mineral else wall_material
    var cracks := mineral.surface_material("decor", crack_material, mineral_style) if mineral else crack_material
    for block: Dictionary in blocks:
        var axis := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0))
        tilts.append([axis.normalized() if axis.length() > 0.01 else Vector3.RIGHT, rng.randf_range(0.3, 1.0)])
        var mesh := MineFracture.to_mesh(block, walls, cracks)
        var instance := MeshInstance3D.new()
        instance.name = "Block%d" % int(block.index)
        instance.mesh = mesh
        if mineral != null:
            mineral.dress_surface(instance, mineral_style, 0)  # deep in the rock: no vertex colour, no sky
        instance.visible = mesh != null and not (preview.gone as Dictionary).has(int(block.index))
        node.add_child(instance)
    preview.node = node
    preview.blocks = blocks
    preview.tilts = tilts
    _apply_onsets(id)


func _apply_onsets(id: int) -> void:
    var preview: Dictionary = _previews[id]
    var blocks: Array = preview.blocks
    if blocks.is_empty():
        return
    var points := PackedVector3Array()
    var inverse := face_frame(id, float(preview.from)).affine_inverse()
    for block: Dictionary in blocks:
        points.append(inverse * (block.centroid as Vector3))
    preview.onsets = MineFracture.onsets(points, preview.hit)
    preview.cracked = {}


## The face's rock, round gallery [param id]'s layer, meshed as the cells now want it (no older cell left)?
func _cells_current(id: int, preview: Dictionary) -> bool:
    if _cells == null:
        return false
    var gallery: Dictionary = _layout.galleries[id]
    return _cells.current(MineLayout.face_cells(_layout, gallery, float(preview.from), float(preview.to), MineCells.CELL_M))


func _update_previews(delta: float) -> void:
    var now := Time.get_ticks_msec() / 1000.0
    for id: int in _previews.keys():
        var preview: Dictionary = _previews[id]
        var state := str(preview.state)
        var node: Node3D = preview.node
        if state == "done" and now > float(preview.deadline):
            preview.state = "closing"  # the server never let the layer fall: the wall shuts again
            state = "closing"
            _sync_cells()
        if state == "falling" and now > float(preview.deadline):
            _drop_preview(id)
            continue
        if state == "closing":
            preview.progress = maxf(0.0, float(preview.progress) - delta * 2.0)
            if node == null or (_cells_current(id, preview) and float(preview.progress) <= 0.0):
                _drop_preview(id)
                continue
        if node == null:
            continue
        # The blocks show once the cells round them are open: never a hole, never the wall over them.
        if not bool(preview.shown) and (state == "falling" or _cells_current(id, preview)):
            preview.shown = true
            node.visible = true
        _pose_blocks(id, preview)
        if state == "drilling":
            (preview.breakage as MineBreakage).work(delta)


## Where each block of a drilled layer stands: shut until the cracks reach it, then out of the wall by up to
## crack_open_m, tilted, shaking near the drill.
func _pose_blocks(id: int, preview: Dictionary) -> void:
    var node: Node3D = preview.node
    var blocks: Array = preview.blocks
    var onsets: PackedFloat32Array = preview.onsets
    if onsets.size() != blocks.size():
        return
    var frame := face_frame(id, float(preview.from))
    var out := frame.basis.z
    var hit := frame * (preview.hit as Vector3)
    var drilling := str(preview.state) == "drilling"
    var progress := float(preview.progress)
    for index in blocks.size():
        var block: Dictionary = blocks[index]
        var instance := node.get_node_or_null("Block%d" % int(block.index)) as Node3D
        if instance == null:
            continue
        var opened := smoothstep(onsets[index], onsets[index] + 0.12, progress)
        var centroid: Vector3 = block.centroid
        if opened > 0.05 and not (preview.cracked as Dictionary).has(index):
            preview.cracked[index] = true
            if drilling:
                (preview.breakage as MineBreakage).crack(block)
                if not Sfx3D.muted():
                    Sfx3D.play_pitched(self, sfx_crack, sfx_crack_db, 3.0, 30.0, Sfx3D.Attenuation.REALISTIC, 1.0, centroid)
        var tilt: Array = preview.tilts[index]
        var basis := Basis(tilt[0], deg_to_rad(crack_tilt_deg) * float(tilt[1]) * opened)
        var shift := out * crack_open_m * opened
        if drilling and opened > 0.0:
            var near := 1.0 - centroid.distance_to(hit) / SHAKE_RADIUS_M
            if near > 0.0:
                shift += Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)) * 0.004 * near
        instance.transform = Transform3D(basis, centroid + shift - basis * centroid)


func _drop_preview(id: int) -> void:
    var preview: Variant = _previews.get(id)
    _previews.erase(id)
    if preview != null:
        (preview.breakage as MineBreakage).end()
    if preview != null and preview.node != null and is_instance_valid(preview.node):
        (preview.node as Node).queue_free()
    _sync_cells()


## The ore_seed of rock [param index] of a layer ([param seed_str]) whose purity (RockMining.ore_richness: the
## seed's hash, modulo 1000) is within 0.01 of [param purity]. Candidates are digests, not "…|k": Godot's string
## hash of "…|0", "…|1"… are consecutive integers, so counting k only walks a few thousandths of purity.
static func gold_seed(seed_str: String, index: int, purity: float) -> String:
    var best := ""
    var best_err := INF
    for k in 512:
        var candidate := "%s|ore%d|%s" % [seed_str, index, ("%d|%d" % [index, k]).sha256_text().substr(0, 12)]
        var err := absf(float(absi(candidate.hash()) % 1000) / 1000.0 - purity)
        if err < best_err:
            best_err = err
            best = candidate
        if err <= 0.01:
            break
    return best


## The rock the mine is dug in: the planet's mining host rock (granite when unknown).
func _host_rock() -> String:
    var terrain := _planet_terrain()
    if terrain != null and terrain.planet_data != null and not terrain.planet_data.mining_zone_host_rock.is_empty():
        return terrain.planet_data.mining_zone_host_rock
    return "granite"


## The colour of the mine's walls (html), "" where no catalogue rock applies. Its blocks carry it: far from the mine, a
## client still shows them in that colour (MineRock).
func _wall_tint() -> String:
    var mineral := _planet_mineral()
    return mineral.wall_tint.to_html(false) if mineral != null else ""


## CLIENT: a layer of gallery [param id] fell: its blocks drilled here wait for their rocks, dust where its face
## stood, and its sound.
func _layer_fell(id: int) -> void:
    if not _dug.has(id):
        return
    var preview: Variant = _previews.get(id)
    var breakage: MineBreakage = null
    var blocks: Array = []
    if preview != null and int(preview.step) < int(face_step.get(str(id), 0)):
        preview.state = "falling"
        preview.progress = 1.0
        preview.deadline = Time.get_ticks_msec() / 1000.0 + FRACTURE_WAIT_S
        breakage = preview.breakage
        blocks = preview.blocks
        for block: Dictionary in blocks:
            if MineFracture.is_dust(block):
                rock_arrived(id, int(preview.step), int(block.index))  # dust: no rock will come
    if breakage == null:
        breakage = MineBreakage.new(self, id, float(_dug[id]))
    breakage.fall(blocks)
    _raise_dust_cloud(id)
    if not Sfx3D.muted():
        var middle := face_frame(id, float(_dug[id])) * Vector3(0.0, 1.8, -1.0)
        Sfx3D.play_pitched(self, sfx_layer_fall, sfx_layer_fall_db, 6.0, 60.0, Sfx3D.Attenuation.REALISTIC, 1.0, middle)


## CLIENT: the dust of a fallen layer of gallery [param id] rushes up the gallery from the face and clears in
## dust_clear_s (MineDustCloud).
func _raise_dust_cloud(id: int) -> void:
    if dust_clear_s <= 0.0 or not _dug.has(id):
        return
    var width := float(_layout.settings.gallery_width_m)
    var height := float(_layout.settings.gallery_height_m)
    var path := MineDustCloud.gallery_path(_layout, id, float(_dug[id]), dust_reach_m, height * 0.5)
    var cloud := MineDustCloud.new()
    cloud.name = "DustCloud%d" % id
    cloud.clear_s = dust_clear_s
    cloud.spread_s = dust_spread_s
    cloud.visibility_m = dust_visibility_m
    add_child(cloud)
    cloud.setup(path, maxf(width, height) * 0.5 + 1.0, dust_color)


## Where the lift stands in the mine frame (the face of its rails, at the ground): its platform's front just short of
## the shaft's flat side at -Z, where the stations open (lift_basis), its tower's back in the +Z wall.
func lift_origin() -> Vector3:
    var settings: Dictionary = _layout.settings if not _layout.is_empty() else MineLayout.DEFAULTS
    return Vector3(0.0, 0.0, -float(settings.shaft_flat_m) + LIFT_PLATFORM_FRONT_M + LIFT_FRONT_GAP_M)


## The lift's orientation in the mine frame: turned half a turn, its +Z (where its platform goes) towards -Z.
static func lift_basis() -> Basis:
    return Basis(Vector3.UP, PI)


## The lift's stops: every level but the bottom one (its lower landing), as depths under the rim.
static func lift_stops(plan: Dictionary) -> PackedFloat32Array:
    var stops := PackedFloat32Array()
    for level: Dictionary in plan.levels:
        var depth := -float(level.y)
        if depth < float(plan.depth) - 1.0:
            stops.append(depth)
    return stops


## SERVER: spawn the shaft's vehicle lift under this mine, once: down to the bottom, a stop at each level.
## Its uuid is drawn from ours, so a lost lift_spawned flag upserts the same lift instead of piling copies.
func _spawn_lift() -> void:
    if lift_spawned or uuid.is_empty() or _layout.is_empty():
        return
    lift_spawned = true
    var lift_uuid := PropSpawn.stable_uuid("%s|lift" % uuid)
    NetworkOrchestrator.protected_prop_uuids[lift_uuid] = true  # world infrastructure
    var origin := lift_origin()
    NetworkOrchestrator.spawn_prop_authoritative({
        "type": "vehicle_lift",
        "uuid": lift_uuid,
        "position": {"x": origin.x, "y": origin.y, "z": origin.z},
        "rotation": {"x": 0.0, "y": PI, "z": 0.0},
        "scenename": LIFT_SCENE,
        "parent_id": uuid,
        "name": "MineLift",
        # The platform's last stop is level with the top of the pit, whose ramp goes down to the shaft's floor.
        "descent_depth": float(_layout.depth) - LIFT_PIT_M,
        "stop_depths": Array(lift_stops(_layout)),
        "guide_z_offset": 0.0,
        "max_speed": lift_speed_m_s,
        "notch_length_m": 0.0,
    })
    _persist({"lift_spawned": true})


## The hole of the mine [param uuid] from its stored data (server.gd, before its node exists): same id and same
## frame as the node registers later, so nothing is rebuilt then. The depth does not change the cut.
static func hole_from_data(id: String, frame: Transform3D) -> MinePlacement:
    return MinePlacement.make(id, frame, float(MineLayout.DEFAULTS.shaft_radius_m), float(MineLayout.DEFAULTS.depth_min_m))


## SERVER: measure how far each gallery may go (MineLayout.limits) on a worker, once the relief over the mine can be
## read; then persist it. A mine already measured is never measured again.
func _measure_limits() -> void:
    if _measuring >= 0 or _layout.is_empty():
        return
    var terrain := _planet_terrain()
    if terrain == null or terrain.planet_data == null:
        return
    var data := terrain.planet_data
    var frame := frame_in(terrain)
    var tiles := {}
    for gallery: Dictionary in _layout.galleries:
        for point: Vector3 in gallery.points:
            tiles[HEALPix.vec2pix_nest(data.export_nside, (frame * point).normalized())] = true
    if not CavePlanetRegistry.request_tiles(data, tiles):
        get_tree().create_timer(2.0).timeout.connect(_measure_limits)
        return
    var plan := _layout
    _measure_result = [null]
    var result := _measure_result
    var cover := func(point: Vector3) -> float:
        var at := frame * point
        return CaveGround.surface_dist(data, at.normalized()) - at.length()
    _measuring = PerfTasks.add_task("mine:limits", func(): result[0] = CaveGround.run(data, func(): return MineLayout.limits(plan, cover)))
    PerfTasks.deferred("mine_site:await_limits", _await_limits)


func _await_limits() -> void:
    while _measuring >= 0 and not WorkerThreadPool.is_task_completed(_measuring):
        await get_tree().process_frame
        if not is_inside_tree():
            return
    if _measuring < 0:
        return
    PerfTasks.wait(_measuring, "mine_site")
    _measuring = -1
    var limits: Variant = _measure_result[0]
    if not (limits is Dictionary) or (limits as Dictionary).is_empty():
        get_tree().create_timer(5.0).timeout.connect(_measure_limits)
        return
    gallery_max_m = limits
    _persist({"gallery_max_m": gallery_max_m})
    print("[MineSite] %s : %d galeries mesurées, profondeur %d m, style %s" % [name, gallery_max_m.size(),
        int(_layout.depth), _layout.style])
    _refresh()


## CLIENT: the planet's rock at the mine as a cave there shows it (CaveMineral.at), or null on the server, without a
## style, or where no catalogue rock applies (the mine keeps its own materials then). Kept once found.
func wall_mineral() -> CaveMineral:
    if _mineral_known or GameOrchestrator.is_server() or mineral_style == null:
        return _mineral_value
    _mineral_value = _planet_mineral()
    # Not found is asked again next time: the planet's zones may not be read yet.
    _mineral_known = _mineral_value != null
    return _mineral_value


## The gravity (m/s²) of the body the mine is dug in.
func gravity() -> float:
    var terrain := _planet_terrain()
    return terrain.planet_data.surface_gravity if terrain != null and terrain.planet_data != null else PlanetData.new().surface_gravity


## The planet's rock at the mine, or null without a planet or where no catalogue rock applies.
func _planet_mineral() -> CaveMineral:
    var terrain := _planet_terrain()
    if terrain == null or terrain.planet_data == null:
        return null
    var data := terrain.planet_data
    var dir := (terrain.global_transform.affine_inverse() * global_position).normalized()
    return CaveMineral.for_slug(data.rock_at(dir), dir, data.radius)


## This mine's frame in [param terrain]'s, composed from the local transforms up to their common Planet: exact and
## steady. Through the global transforms (~1e10 m from the origin) it moved by fractions of a millimetre each time a
## client re-placed the spinning planet, and every move re-cut the ground over the hole (a chunk rebuilt every 2 s,
## the ground there hardly ever shown).
func frame_in(terrain: PlanetTerrain) -> Transform3D:
    return _up_to_planet(terrain).affine_inverse() * _up_to_planet(self)


## [param node]'s transform in its nearest Planet ancestor's frame (its global one when it has none).
static func _up_to_planet(node: Node3D) -> Transform3D:
    var out := Transform3D.IDENTITY
    var at: Node = node
    while at != null and not at is Planet:
        if at is Node3D:
            out = (at as Node3D).transform * out
        at = at.get_parent()
    return out if at is Planet else node.global_transform


## The terrain of the body this mine belongs to: its nearest Planet ancestor's.
func _planet_terrain() -> PlanetTerrain:
    var n: Node = get_parent()
    while n != null:
        if n is Planet:
            return (n as Planet).planet_terrain
        n = n.get_parent()
    return null
