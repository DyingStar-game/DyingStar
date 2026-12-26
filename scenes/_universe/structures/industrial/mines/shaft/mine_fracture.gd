class_name MineFracture
extends RefCounted
## A layer of a mine face broken into blocks: the rock between the face as it stands (the gallery dug to from_m) and
## the face one layer on (dug to to_m), cut by a Voronoi diagram on each side of the layer's fault
## (CaveNetworkMesher.BuildFragments). Its outer faces are the very wall the cells show, its cracks are planes and
## the fault is one of them.
##
## Everything follows from (mine seed, gallery, layer, from_m, to_m): the client draws the blocks cracking open while
## a player drills, the server makes them rocks when the layer falls, and each rock rebuilds its own shape from those
## numbers (MineRock). Seeds never depend on the rock's densities, so a different last bit on another machine changes
## a block's surface by a hair, never which blocks there are.

## Lattice spacing (m) of the blocks: the wall's relief is followed to about this. Their cracks are planes, cut exactly
## at any spacing: their edges are sharp.
const STEP_M := 0.22
## Gap (m) the server leaves between its blocks across every crack, so two rigid bodies never start interpenetrating.
## The client draws them without one: the cracks stay shut until they open.
const BODY_GAP_M := 0.015
## How far (m) a block's hull lies under its rock, on top of the gap: their edges are sharp, so blocks touching along
## whole faces wedged one another, and part of a layer stayed standing where it had been (one in three, at worst).
const HULL_INSET_M := 0.02
## A block smaller than this (m³) is dust: it shows in the wall, then never becomes a rock.
const DUST_M3 := 0.003
## Where the layer is thinner than this (m) it is dust, not blocks: round the face's rim the dome runs along the
## gallery's walls and the layer thins to nothing, so the blocks there grew thin tongues, toothed by the lattice.
## About two lattice steps, so a rock's thinnest edge is still drawn whole.
const THIN_M := 0.4
## When the cracks reach the farthest block, as a share of the drilling (the nearest cracks at ONSET_FIRST).
const ONSET_FIRST := 0.08
const ONSET_SPAN := 0.75


## The Voronoi sites of a layer, in the frame of its face (MineSite.face_frame at from_m): spread evenly over the
## face's quarter ellipsoid where the layer is thick enough to make rocks (the best of a few candidates each, by
## distance on it: spread over the face's outline instead, the sites stood far apart on its steep sides and the blocks
## there grew long), then set into the layer. A site on the thin rim would only make dust (THIN_M).
## {points: PackedVector3Array, sides: PackedInt32Array (1 = on the positive side of the fault)}.
static func seeds(mine_seed: int, id: int, step: int, half_width: float, height: float, layer: float,
        fault_normal: Vector2, fault_offset: float, count_min: int, count_max: int) -> Dictionary:
    var rng := RandomNumberGenerator.new()
    rng.seed = ("%d|fracture|%d|%d" % [mine_seed, id, step]).hash()
    var count := rng.randi_range(count_min, maxi(count_min, count_max))
    var taken: Array[Vector3] = []
    for k in count:
        taken.append(_best_candidate(rng, taken, half_width, height, layer, -1, fault_normal, fault_offset))
    # Both sides of the fault need sites: a side without one would leave its part of the layer unbroken.
    for side in 2:
        var on_side := 0
        for point: Vector3 in taken:
            on_side += 1 if _side(point, fault_normal, fault_offset) == side else 0
        while on_side < 2:
            taken.append(_best_candidate(rng, taken, half_width, height, layer, side, fault_normal, fault_offset))
            on_side += 1
    var points := PackedVector3Array()
    var sides := PackedInt32Array()
    for point: Vector3 in taken:
        # Into the rock along the gallery, to the middle of the layer give or take: the layer is the face pushed
        # back by its thickness.
        points.append(point + Vector3.FORWARD * layer * (0.5 + rng.randf_range(-0.25, 0.25)))
        sides.append(_side(point, fault_normal, fault_offset))
    return {"points": points, "sides": sides}


static func _side(point: Vector3, normal: Vector2, offset: float) -> int:
    return 1 if Vector2(point.x, point.y).dot(normal) - offset >= 0.0 else 0


## A point of the face's quarter ellipsoid (the smooth face: half width across and deep, height up) far from
## [param taken] (the best of 10 candidates); [param side] >= 0 keeps it on that side of the fault. Where the
## [param layer] is a quarter over THIN_M thick (the wall's relief), or as thick as it gets when it is thinner: the
## face pushed back along the gallery, it is the layer times the face's slope to the gallery there.
static func _best_candidate(rng: RandomNumberGenerator, taken: Array[Vector3], half_width: float, height: float,
        layer: float, side: int, normal: Vector2, offset: float) -> Vector3:
    var thick := minf(THIN_M * 1.25, layer * 0.9)
    var best := Vector3(0.0, height * 0.5, -half_width)
    var best_gap := -1.0
    for candidate in 10:
        var point := best
        for attempt in 64:
            var theta := rng.randf_range(0.0, PI)  # round the face: 0 = right floor, PI = left floor
            # Towards the tip, uniform in area: sin(phi) uniform.
            var phi := asin(rng.randf_range(0.2, 1.0))
            point = Vector3(half_width * cos(theta) * cos(phi), height * sin(theta) * cos(phi), -half_width * sin(phi))
            var slope := Vector3(point.x / (half_width * half_width), point.y / (height * height),
                point.z / (half_width * half_width)).normalized()
            if (side < 0 or _side(point, normal, offset) == side) and layer * absf(slope.z) >= thick:
                break
        var gap := INF
        for other: Vector3 in taken:
            gap = minf(gap, point.distance_squared_to(other))
        if gap > best_gap:
            best_gap = gap
            best = point
    return best


## When each block starts to crack, as a share of the drilling (0..1): the cracks run out from [param hit] (face
## frame), the nearest blocks first.
static func onsets(points: PackedVector3Array, hit: Vector3) -> PackedFloat32Array:
    var farthest := 0.0
    for point: Vector3 in points:
        farthest = maxf(farthest, point.distance_to(hit))
    var out := PackedFloat32Array()
    for point: Vector3 in points:
        out.append(ONSET_FIRST + ONSET_SPAN * point.distance_to(hit) / maxf(farthest, 1.0e-6))
    return out


## What breaking a layer of [param site] depends on, as plain data a rock can carry (MineRock.mine_block) and
## rebuild its block from anywhere, the mine near or not: the mine (uuid, seed, style, the tunables that differ from
## MineLayout.DEFAULTS), the layer (gallery, step, from_m, to_m), how far the galleries reaching it are dug, and the
## range of block counts.
static func layer_ref(site: MineSite, id: int, step: int, from_m: float, to_m: float) -> Dictionary:
    var layout := site.layout()
    var tuned := {}
    var settings := site.layout_settings()
    for key: String in MineLayout.DEFAULTS:
        if settings.has(key) and settings[key] != MineLayout.DEFAULTS[key]:
            tuned[key] = settings[key]
    var ref := {
        "mine": site.uuid, "seed": site.seed, "style": str(layout.style), "settings": tuned,
        "gallery": id, "step": step, "from_m": from_m, "to_m": to_m,
        "count": [site.fragment_min, site.fragment_max],
    }
    ref.near = MineLayout.galleries_near(layout, site.dug(), _mine_box(layout, ref))
    remember_layout(ref, layout)
    return ref


## Everything a worker needs to break the layer [param ref] names (see [method layer_ref]) in [param layout], with
## [param gap] (m) between blocks. Pure data. {} when the layer cannot be broken.
static func plan_from(layout: Dictionary, ref: Dictionary, gap: float) -> Dictionary:
    var id := int(ref.gallery)
    var from_m := float(ref.from_m)
    var to_m := float(ref.to_m)
    if layout.is_empty() or id < 0 or id >= (layout.galleries as Array).size() or to_m <= from_m:
        return {}
    var s: Dictionary = layout.settings
    var half_width := float(s.gallery_width_m) * 0.5
    var height := float(s.gallery_height_m)
    var frame := MineSite.face_frame_in(layout, id, from_m)
    var fault: Array = MineSite.fault_in(int(ref.seed), layout, id, int(ref.step))
    var box := _face_box(layout, to_m - from_m)
    var before: Dictionary = (ref.near as Dictionary).duplicate()
    before[id] = from_m
    var after := before.duplicate()
    after[id] = to_m
    var near := frame * box
    var count: Array = ref.get("count", [20, 30])
    var sites := seeds(int(ref.seed), id, int(ref.step), half_width, height, to_m - from_m, fault[0], float(fault[1]),
        int(count[0]), int(count[1]))
    return {
        "frame": frame,
        "box": box,
        "points": sites.points,
        "sides": sites.sides,
        "fault_normal": fault[0],
        "fault_offset": float(fault[1]),
        "gap": gap,
        "before": MineLayout.graph_near(layout, before, near),
        "after": MineLayout.graph_near(layout, after, near),
    }


## [method plan_from] for a layer of a live mine.
static func plan(site: MineSite, id: int, step: int, from_m: float, to_m: float, gap: float) -> Dictionary:
    if site.layout().is_empty():
        return {}
    return plan_from(site.layout(), layer_ref(site, id, step, from_m, to_m), gap)


## The face's quarter ellipsoid, a layer of [param layer] m behind it and the wall's relief round both, in the face
## frame.
static func _face_box(layout: Dictionary, layer: float) -> AABB:
    var s: Dictionary = layout.settings
    var half_width := float(s.gallery_width_m) * 0.5
    var height := float(s.gallery_height_m)
    var relief := float(s.wall_roughness_m) * 1.6 + 0.6
    return AABB(Vector3(-half_width - relief, -0.6, -(half_width + layer + relief)),
        Vector3(2.0 * (half_width + relief), height + relief + 0.6, half_width + layer + 2.0 * relief))


static func _mine_box(layout: Dictionary, ref: Dictionary) -> AABB:
    var frame := MineSite.face_frame_in(layout, int(ref.gallery), float(ref.from_m))
    return frame * _face_box(layout, float(ref.to_m) - float(ref.from_m))


## The cache key of a layer's blocks (its rocks' index left out).
static func key(id: int, step: int, from_m: float, to_m: float, gap: float) -> String:
    return "%d|%d|%.3f|%.3f|%.4f" % [id, step, from_m, to_m, gap]


static func ref_key(ref: Dictionary, gap: float) -> String:
    return "%d|%s|%s|%s" % [int(ref.seed), str(ref.get("style", "")), str(ref.get("settings", {})),
        key(int(ref.gallery), int(ref.step), float(ref.from_m), float(ref.to_m), gap)]


# ------------------------------------------------------------------------------------- shared builds (main thread)

## Blocks of the layers broken lately, by ref_key, oldest first in _order; layers being built on a worker.
static var _blocks: Dictionary = {}
static var _order: Array[String] = []
static var _jobs: Dictionary = {}
## Mine plans by seed, style and tunables: the rocks of a mine share one. Filled by workers: under _layouts_lock.
static var _layouts: Dictionary = {}
static var _layouts_lock := Mutex.new()
const KEEP_LAYERS := 16


## The blocks of the layer [param ref] names, with [param gap] (m) between them: an Array once built ([] when it
## could not be), null while a worker builds it (the first call starts it; ask again on a later frame). Main thread.
static func blocks_for(ref: Dictionary, gap: float) -> Variant:
    var k := ref_key(ref, gap)
    if _blocks.has(k):
        return _blocks[k]
    var job: Variant = _jobs.get(k)
    if job == null:
        var result: Array = [[]]
        var layer_ref_copy := ref.duplicate(true)
        var task := PerfTasks.add_task("mine:fracture", func(): result[0] = build(plan_from(layout_for(layer_ref_copy),
            layer_ref_copy, gap)))
        _jobs[k] = {"task": task, "result": result}
        return null
    if not WorkerThreadPool.is_task_completed(job.task):
        return null
    PerfTasks.wait(job.task, "mine_fracture")
    _jobs.erase(k)
    var blocks: Array = job.result[0]
    _blocks[k] = blocks
    _order.append(k)
    while _order.size() > KEEP_LAYERS:
        _blocks.erase(_order.pop_front())
    return blocks


## The plan of the mine [param ref] belongs to, generated once per seed, style and tunables. Any thread.
static func layout_for(ref: Dictionary) -> Dictionary:
    var k := "%d|%s|%s" % [int(ref.seed), str(ref.get("style", "")), str(ref.get("settings", {}))]
    _layouts_lock.lock()
    var known: Variant = _layouts.get(k)
    _layouts_lock.unlock()
    if known != null:
        return known
    var layout := MineLayout.generate(int(ref.seed), ref.get("settings", {}), str(ref.get("style", "")))
    _layouts_lock.lock()
    _layouts[k] = layout
    _layouts_lock.unlock()
    return layout


## A live mine hands its own plan over, so its rocks never generate it again.
static func remember_layout(ref: Dictionary, layout: Dictionary) -> void:
    var k := "%d|%s|%s" % [int(ref.seed), str(ref.get("style", "")), str(ref.get("settings", {}))]
    _layouts_lock.lock()
    if not _layouts.has(k):
        _layouts[k] = layout
    _layouts_lock.unlock()


## The blocks of [param layer_plan] (see [method plan_from]): one dictionary per site, in order (index, site, side,
## dust, vertices, normals, corners, wall and crack triangle indices, centroid, volume, size; mine frame), then the dust of
## the cells reaching where the layer is under THIN_M thick (index from the sites' count on). [] when the native
## mesher is missing. Any thread.
static func build(layer_plan: Dictionary) -> Array:
    if layer_plan.is_empty() or not MineMesher.warm():
        return []
    var before := MineMesher.configure(layer_plan.before)
    var after := MineMesher.configure(layer_plan.after)
    if before == null or after == null:
        return []
    return before.call("BuildFragments", after, layer_plan.frame, layer_plan.box, STEP_M, layer_plan.points,
        layer_plan.sides, layer_plan.fault_normal, layer_plan.fault_offset, layer_plan.gap, THIN_M)


## A fragment that shows in the wall, then never becomes a rock: a layer's thin rim, or a block too small.
static func is_dust(block: Dictionary) -> bool:
    return bool(block.get("dust", false)) or float(block.volume) < DUST_M3


## Where the cracks of [param block] show in the wall: the points its outer rock and its cracks share (mine frame), or
## all of its rock where it shows none. Kept with the block, like its meshes. Main thread.
static func rim_points(block: Dictionary) -> PackedVector3Array:
    if block.has("rim"):
        return block.rim
    var vertices: PackedVector3Array = block.get("vertices", PackedVector3Array())
    var outer := {}
    for index: int in block.get("wall", PackedInt32Array()):
        outer[vertices[index]] = true
    var rim := PackedVector3Array()
    for index: int in block.get("crack", PackedInt32Array()):
        if outer.erase(vertices[index]):
            rim.append(vertices[index])
    block["rim"] = rim if not rim.is_empty() else vertices
    return block.rim


## The visible mesh of a block in the wall, in the mine frame (the walls' triplanar texture then lines up with the
## cells'): its outer rock with [param wall_material], its cracks with [param crack_material]. Null when empty.
static func to_mesh(block: Dictionary, wall_material: Material, crack_material: Material) -> ArrayMesh:
    var mesh := ArrayMesh.new()
    var vertices: PackedVector3Array = block.get("vertices", PackedVector3Array())
    if vertices.is_empty():
        return null
    for part: Array in [["wall", wall_material], ["crack", crack_material]]:
        var indices: PackedInt32Array = block.get(part[0], PackedInt32Array())
        if indices.is_empty():
            continue
        var arrays := []
        arrays.resize(Mesh.ARRAY_MAX)
        arrays[Mesh.ARRAY_VERTEX] = vertices
        arrays[Mesh.ARRAY_NORMAL] = block.get("normals", PackedVector3Array())
        arrays[Mesh.ARRAY_INDEX] = indices
        mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
        if part[1] != null:
            mesh.surface_set_material(mesh.get_surface_count() - 1, part[1])
    return mesh if mesh.get_surface_count() > 0 else null


## A block as a rock's source mesh: one closed surface (its cuts carve it), centred on its centroid (where its body
## stands). One mesh per block, shared by the block and all its pieces. Null when empty.
static func rock_mesh(block: Dictionary) -> ArrayMesh:
    if block.has("rock_mesh"):
        return block.rock_mesh
    var arrays := rock_arrays(block)
    if arrays.is_empty():
        return null
    var mesh := ArrayMesh.new()
    mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
    block["rock_mesh"] = mesh
    return mesh


## The surface arrays of [method rock_mesh]. [] when empty. Main thread, like it.
static func rock_arrays(block: Dictionary) -> Array:
    if block.has("rock_arrays"):
        return block.rock_arrays
    var vertices: PackedVector3Array = block.get("vertices", PackedVector3Array())
    if vertices.is_empty():
        return []
    var centroid: Vector3 = block.centroid
    var centred := PackedVector3Array()
    centred.resize(vertices.size())
    for index in vertices.size():
        centred[index] = vertices[index] - centroid
    var indices: PackedInt32Array = (block.get("wall", PackedInt32Array()) as PackedInt32Array).duplicate()
    indices.append_array(block.get("crack", PackedInt32Array()))
    var arrays := []
    arrays.resize(Mesh.ARRAY_MAX)
    arrays[Mesh.ARRAY_VERTEX] = centred
    arrays[Mesh.ARRAY_NORMAL] = block.get("normals", PackedVector3Array())
    arrays[Mesh.ARRAY_INDEX] = indices
    block["rock_arrays"] = arrays
    return arrays


## The hull points of a block, relative to its centroid (where its body stands), HULL_INSET_M under its surface.
static func hull_points(block: Dictionary) -> PackedVector3Array:
    var centroid: Vector3 = block.centroid
    var out := PackedVector3Array()
    for corner: Vector3 in block.get("corners", PackedVector3Array()):
        var arm := corner - centroid
        out.append(arm - arm.limit_length(minf(HULL_INSET_M, arm.length() * 0.5)))
    return out
