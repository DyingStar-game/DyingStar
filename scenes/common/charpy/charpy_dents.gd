class_name CharpyDents
extends RefCounted
## Charpy, layer 4 (look): draws an object's dents on its own meshes. Client side only: the server keeps
## the dents as numbers (VehicleDamage), every client bends its copy of the meshes from them.
##
## A dent pushes the metal in along its push direction, deepest at its centre and fading to nothing at its
## edge (a smooth bump, (1 - s^2)^2 of the distance s across the push), and fading too with the distance
## ALONG the push, so a dent on the front of a cab never reaches its back wall. Its outline is an ellipse,
## longer along its axis by its aspect (the contact's long side, or the way it scraped), made irregular
## by a few waves around it whose phases come from the dent's position: no two dents alike, yet every
## client draws the same one, and the scrape shader the same outline. The lighting follows: each vertex's
## normal and tangent are bent by the dent's slope (the exact gradient, not a recomputed average), so a
## dent shows even where the light grazes it.
##
## A mesh is copied the first time a dent reaches it (imported meshes are shared by every copy of the model)
## and rebuilt from its original vertices whenever the dents change: dents never pile up error. The copy
## keeps the original's index buffers, so its LODs stay; a shadow mesh, if any, is dropped (the shadows then
## use the dented mesh itself). Metal surfaces also get the paint scraped off where the metal was hit and
## where it stretched, at the dent's rim (charpy_scrape.gdshader, a second pass over the surface's own
## material). A pane (a transparent glass surface) never bends: it cracks (charpy_cracks.gdshader), and
## under a dent at least SHATTER_DEPTH_M deep it shatters and is gone, leaving its frame empty. An opaque
## glass (a dark panel of the body) bends and cracks with the body, and never shatters. A repair (no
## dents) puts back the original meshes and materials.
##
## Rebuilding is spread over frames: process() rebuilds queued meshes until its time budget is spent (always
## at least one), so a blow never stalls a frame for every mesh of the vehicle at once.
##
## A body whose frame a blow bent (CharpyFrame) is drawn by CharpyMetalNative (C#), on worker threads: its metal follows the
## frame, folds and tears, dents included, and each mesh is shown at a few steps of the way over CRUSH_S, as the blow
## itself lasts. Without the C# assembly the frame moves the original vertices, once, here.
##
## Dents are dictionaries as VehicleDamage.dents() gives them: {position (m), push (unit vector, the way the
## metal moved), radius (m, across), depth (m), axis (unit vector across the push: the long side; optional),
## aspect (length over width, 1 = round; optional)}, in the frame of the node given to the constructor.

## Most dents drawn (the scrape shader's array size; VehicleDamage keeps as many).
const MAX_DENTS := 16
## Along the push, the dent is whole up to this share of its radius from the hit point, gone at AXIAL_END.
const AXIAL_START := 0.3
const AXIAL_END := 0.8
## How far the outline's waves move it in and out, as a share of the dent's size.
const WARP := 0.22
## Paint scrapes on surfaces whose material is of these families (mat_<family>_<what>), and these crack.
const SCRAPED_FAMILIES: Array[String] = ["metal"]
const CRACKED_FAMILIES: Array[String] = ["glass"]
const SCRAPE_SHADER := preload("res://scenes/common/charpy/charpy_scrape.gdshader")
const CRACK_SHADER := preload("res://scenes/common/charpy/charpy_cracks.gdshader")
## A pane under a dent at least this deep (m) shatters.
const SHATTER_DEPTH_M := 0.08
const METAL_PATH := "res://scenes/common/charpy/CharpyMetalNative.cs"
const METAL_METHODS: Array[String] = ["Start", "IsDone", "IsFolded", "Meshes", "Folded", "Shattered", "Moved", "Milliseconds",
		"Release", "Warm"]
## Steps of the way (0..1) a mesh is shown at, not folded yet, while a blow crushes it, spread over CRUSH_S (s).
const CRUSH_STEPS: Array[float] = [0.3, 0.6, 0.85, 1.0]
const CRUSH_S := 0.1
## Meta on a MeshInstance3D: what it was before any dent ({mesh, materials, arrays, aabb}).
const ORIGINAL_META := &"charpy_original"
## On an original mesh: what was read of it (read), for every object drawn with it.
const READ_META := &"charpy_read"

## Microseconds process() may spend per call before leaving the rest of the queue to the next one.
var budget_usec: int = 2000
## Since the last set_dents(): meshes rebuilt, vertices moved and microseconds of work (the step-4
## measurements; the work is spread over frames, see process()).
var cycle_stats: Dictionary = {"meshes": 0, "moved": 0, "usec": 0}

var _frame: Node3D
var _targets: Array[MeshInstance3D] = []
var _dents: Array[Dictionary] = []
var _queue: Array[MeshInstance3D] = []
var _bent: CharpyFrame = null  # the body's shape, null = as new
var _bent_before: CharpyFrame = null  # the one shown before it
var _jobs: Array[Dictionary] = []  # meshes being bent: {mesh (instance), metal (CharpyMetalNative), dents, meshes, shown (step)}
var _leaving: Array[RefCounted] = []  # the metal of jobs no longer wanted, let go once the workers are done with it
var _bend_again: bool = false  # dents came while _jobs was busy: bent once it is done
var _crushing: bool = false  # whether _jobs shows a blow as it happens
var _crush_from: int = -1  # when the meshes of _jobs began to be shown (usec), -1 = not yet
static var _prepared_frame: int = -1  # the last frame prepare() worked in
static var _metal_tried := false
static var _metal_script: Script = null
static var _gone: StandardMaterial3D = null  # what a shattered pane is drawn with: nothing


## [param frame]: the node the dents' positions are written in (the vehicle).
func _init(frame: Node3D) -> void:
	_frame = frame


## The meshes dents may bend (descendants of the frame): wheels and other parts that move on their own
## are left out by the caller.
func set_targets(targets: Array[MeshInstance3D]) -> void:
	_targets = targets


## New dents: queues the meshes whose own dents changed (a new dent reaches them, or one that bent them
## went), so another blow elsewhere on the vehicle leaves them alone. [param frame]: the shape the body was crushed into,
## null when nothing bent it; a new one queues every mesh. [param live]: it happens now, before our eyes (the body is seen
## crushed step by step), not a state we only learn of.
func set_dents(dents: Array[Dictionary], frame: CharpyFrame = null, live: bool = true) -> void:
	_dents = []
	for dent in dents.slice(0, MAX_DENTS):
		_dents.append(shaped(dent))
	_queue.clear()
	cycle_stats = {"meshes": 0, "moved": 0, "usec": 0}
	var crushed := frame != _bent
	if crushed:
		_bent_before = _bent
		_bent = frame
	if frame != null and _metal() != null:
		if crushed or _jobs.is_empty():
			_bend(crushed, live)
		else:
			_bend_again = true  # the blow's own marks come while its metal still goes in: after it
		return
	_drop_jobs()
	_bend_again = false
	for mi in _targets:
		if not is_instance_valid(mi) or mi.mesh == null:
			continue
		var applied: Array = mi.get_meta(ORIGINAL_META).get("applied", []) if mi.has_meta(ORIGINAL_META) else []
		if crushed or _dents_of(mi) != applied:
			_queue.append(mi)


## Whether meshes are still waiting for their rebuild.
func is_pending() -> bool:
	return not _queue.is_empty() or not _jobs.is_empty() or not _leaving.is_empty()


## Rebuilds queued meshes until budget_usec is spent (always one at least).
func process() -> void:
	if not _leaving.is_empty():
		_let_go()
	if not _jobs.is_empty():
		_show_bent()
	if _queue.is_empty():
		return
	var start := Time.get_ticks_usec()
	while not _queue.is_empty():
		var mi: MeshInstance3D = _queue.pop_front()
		if is_instance_valid(mi):
			cycle_stats.moved += _rebuild(mi)
			cycle_stats.meshes += 1
		if Time.get_ticks_usec() - start >= budget_usec:
			break
	cycle_stats.usec += Time.get_ticks_usec() - start


## Puts every mesh back as it was (the object leaves, the dents are dropped).
func clear() -> void:
	set_dents([])
	while is_pending():
		process()


# ------------------------------------------------------------------------------
# The metal of a bent frame (CharpyMetalNative)
# ------------------------------------------------------------------------------

static func _metal() -> Script:
	if not _metal_tried:
		_metal_tried = true
		_metal_script = NativeScript.load_usable(METAL_PATH, METAL_METHODS)
	return _metal_script


## CLIENT: what the first blow on the body [param targets] belong to would otherwise wait for, one mesh a frame for the whole
## game: its meshes read back from the graphics card, the metal's code compiled. Whether all of it is done.
static func prepare(targets: Array[MeshInstance3D]) -> bool:
	if _prepared_frame == Engine.get_process_frames():
		return false
	_prepared_frame = Engine.get_process_frames()
	if not _metal_tried and _metal() != null:
		_metal_script.new().call("Warm")
	for mi in targets:
		var src: ArrayMesh = mi.mesh as ArrayMesh if is_instance_valid(mi) and not mi.has_meta(ORIGINAL_META) else null
		if src != null and not src.has_meta(READ_META):
			read(src)
			return false
	return true


## Have every mesh the frame or a dent moves bent by the workers: in steps when a blow just [param crushed] the body, else
## (a dent more, a stroke of the wrench, a wreck met on the way) at once.
func _bend(crushed: bool, live: bool) -> void:
	var before := _bent_before.moved if crushed and _bent_before != null else PackedInt32Array()
	var shares := PackedFloat32Array(CRUSH_STEPS if crushed and live else [])
	_drop_jobs()
	_bend_again = false
	_crush_from = -1
	_crushing = not shares.is_empty()
	for mi in _targets:
		if not is_instance_valid(mi) or mi.mesh == null:
			continue
		var mine := _dents_of(mi)
		var original := _original_of(mi)
		if original.is_empty() or (not crushed and mine == original.get("applied", [])):
			continue
		var panes := PackedInt32Array()
		var stretches := PackedFloat32Array()
		for i in (original.surfaces as Array).size():
			var material := _base_material(original, i)
			panes.append(int(is_pane(material)))
			stretches.append(CharpyMaterial.of(material).beside_steel()[3])
		var metal: RefCounted = _metal_script.new()
		metal.call("Start", original.surfaces, original.arrays, panes, stretches, _to_frame(mi), _bent.origin, _bent.cell, _bent.size, before,
				_bent.moved, _dent_numbers(mine), shares)
		_jobs.append({"mesh": mi, "metal": metal, "dents": mine, "meshes": [], "shown": -1})


## The meshes being bent are no longer wanted: a new blow came, or none is left.
func _drop_jobs() -> void:
	for job: Dictionary in _jobs:
		_leaving.append(job.metal)
	_jobs.clear()


## Lets go of what the workers are done with.
func _let_go() -> void:
	for i in range(_leaving.size() - 1, -1, -1):
		if _leaving[i].call("IsFolded"):
			_leaving[i].call("Release")
			_leaving.remove_at(i)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:  # its own functions cannot be called any more: said in full
		for job: Dictionary in _jobs:
			job.metal.call("Release")
		for metal in _leaving:
			metal.call("Release")


## Shows the steps that are due of the meshes that are ready, then their folds.
func _show_bent() -> void:
	var start := Time.get_ticks_usec()
	for job: Dictionary in _jobs:
		if not job.metal.call("IsDone"):
			return  # shown together, or the body would come apart for a moment
	if _crush_from < 0:
		_crush_from = start
		for job: Dictionary in _jobs:
			job.meshes = job.metal.call("Meshes")
	var gone := (start - _crush_from) * 1e-6 / CRUSH_S if _crushing else 1.0
	var left: Array[Dictionary] = []
	for job: Dictionary in _jobs:
		var mi: MeshInstance3D = job.mesh if is_instance_valid(job.mesh) else null
		if mi == null:
			_leaving.append(job.metal)
			continue
		var meshes: Array = job.meshes
		if job.metal.call("IsFolded") and gone >= 1.0:
			_show_folded(mi, job)
			continue
		left.append(job)
		var step := mini(int(gone * meshes.size()), meshes.size() - 1)
		if step > int(job.shown):
			job.shown = step
			mi.mesh = _dressed(meshes[step], mi)
	_jobs = left
	if left.is_empty() and _bend_again:
		_bend(false, false)
	cycle_stats.usec += Time.get_ticks_usec() - start


## The last of [param job]'s meshes: cut, folded and scraped.
func _show_folded(mi: MeshInstance3D, job: Dictionary) -> void:
	var folded: Mesh = job.metal.call("Folded")
	if folded == null:  # nothing came near it
		if (job.dents as Array).is_empty():
			_restore(mi)
		job.metal.call("Release")
		return
	mi.mesh = _dressed(folded, mi)
	var original: Dictionary = mi.get_meta(ORIGINAL_META)
	original["applied"] = job.dents
	var whole: Array = original.get("shattered", [])
	original["shattered"] = Array(job.metal.call("Shattered"))
	if _crushing and _frame is PhysicsBody3D and VehicleScraps.drawn(_frame):
		for i: int in original.shattered:
			if not whole.has(i):
				VehicleScraps.shatter(_frame as PhysicsBody3D, mi, (original.surfaces[i] as Dictionary).aabb)
	_scrape(mi, _to_frame(mi), job.dents)
	cycle_stats.meshes += 1
	cycle_stats.moved += job.metal.call("Moved")
	cycle_stats["workers_ms"] = float(cycle_stats.get("workers_ms", 0.0)) + float(job.metal.call("Milliseconds"))
	job.meshes = []
	job.metal.call("Release")


## [param mesh] with the materials of [param mi]'s own.
static func _dressed(mesh: ArrayMesh, mi: MeshInstance3D) -> ArrayMesh:
	var surfaces: Array = mi.get_meta(ORIGINAL_META).surfaces
	for i in surfaces.size():
		mesh.surface_set_material(i, surfaces[i].get("material"))
	return mesh


## [param dents] as CharpyMetalNative reads them.
static func _dent_numbers(dents: Array[Dictionary]) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for dent in dents:
		if float(dent.depth) <= 0.0:
			continue  # a scar: the paint only
		for part: Vector3 in [dent.position, dent.push, dent.e, dent.f, Vector3(dent.radius, dent.aspect, dent.depth), dent.phases]:
			out.append_array([part.x, part.y, part.z])
	return out


# ------------------------------------------------------------------------------
# The dent itself: pure functions, in the dents' frame
# ------------------------------------------------------------------------------

## The two unit vectors across [param push] that a dent's axis angle is counted from: [e, f], f = push x e.
## The server writes the angle from them and the clients read it back: same integers in, same axes out.
static func base_axis(push: Vector3) -> Array[Vector3]:
	var u := push.normalized() if push.length_squared() > 1e-8 else Vector3.BACK
	var e := u.cross(Vector3.UP if absf(u.y) < 0.9 else Vector3.RIGHT).normalized()
	return [e, u.cross(e)]


## [param dent] with what drawing it needs: "e" (its long axis), "f" (across it), "aspect", "reach" (the
## farthest any of its points is from its centre, across the push) and "phases" (of its outline's waves).
static func shaped(dent: Dictionary) -> Dictionary:
	if dent.has("e"):
		return dent
	var out := dent.duplicate()
	var push: Vector3 = (dent.push as Vector3).normalized() if (dent.push as Vector3).length_squared() > 1e-8 \
			else Vector3.BACK
	var e: Vector3 = dent.get("axis", Vector3.ZERO)
	e = e - push * e.dot(push)
	e = e.normalized() if e.length_squared() > 1e-8 else base_axis(push)[0]
	var aspect := maxf(float(dent.get("aspect", 1.0)), 1.0)
	out.push = push
	out.e = e
	out.f = push.cross(e)
	out.aspect = aspect
	out.reach = float(dent.radius) * aspect * (1.0 + WARP)
	var at: Vector3 = dent.position
	out.phases = Vector3(_phase(at, 12.9898), _phase(at, 78.233), _phase(at, 37.719))
	return out


## A phase (rad) drawn from a dent's centre (to the centimetre, as the server sends it).
static func _phase(at: Vector3, salt: float) -> float:
	var seed := roundf(at.x * 100.0) * 0.137 + roundf(at.y * 100.0) * 0.291 + roundf(at.z * 100.0) * 0.413
	var x := sin(seed * salt) * 43758.5453
	return (x - floorf(x)) * TAU


## Where [param point] (dents' frame) lies in [param dent]'s footprint: 0 at its centre, 1 on its outline
## (waves included), more outside, INF past its reach along the push. What breaks under a dent (a lamp, a
## window) asks this, so it agrees with the dent drawn.
static func footprint(point: Vector3, dent: Dictionary) -> float:
	var d := shaped(dent)
	var radius: float = d.radius
	var r: Vector3 = point - (d.position as Vector3)
	if absf(r.dot(d.push as Vector3)) >= AXIAL_END * radius:
		return INF
	var u1 := r.dot(d.e as Vector3) / (radius * float(d.aspect))
	var u2 := r.dot(d.f as Vector3) / radius
	var theta := atan2(u2, u1)
	var phases: Vector3 = d.phases
	return sqrt(u1 * u1 + u2 * u2) / (1.0 + _wave(theta, phases))


## The outline's waves at angle [param theta]: how far out (share of the dent's size) it goes there.
static func _wave(theta: float, phases: Vector3) -> float:
	return WARP * (0.5 * sin(3.0 * theta + phases.x) + 0.3 * sin(5.0 * theta + phases.y)
			+ 0.2 * sin(7.0 * theta + phases.z))


## Displacement of [param point] by [param dents], and its Jacobian (d displacement / d point) as three
## columns: [displacement, column_x, column_y, column_z].
static func displace(point: Vector3, dents: Array[Dictionary]) -> Array[Vector3]:
	var moved := Vector3.ZERO
	var gx := Vector3.ZERO
	var gy := Vector3.ZERO
	var gz := Vector3.ZERO
	for raw in dents:
		var dent := shaped(raw)
		var radius: float = dent.radius
		var r: Vector3 = point - (dent.position as Vector3)
		var reach: float = dent.reach
		if r.length_squared() >= reach * reach + (AXIAL_END * radius) ** 2:  # out of reach both ways
			continue
		var push: Vector3 = dent.push
		var along := r.dot(push)
		var a := absf(along) / radius
		if a >= AXIAL_END:
			continue
		# Elliptic coordinates across the push, then the outline's waves around them.
		var e: Vector3 = dent.e
		var f: Vector3 = dent.f
		var long_r: float = radius * float(dent.aspect)
		var u1 := r.dot(e) / long_r
		var u2 := r.dot(f) / radius
		var s0 := sqrt(u1 * u1 + u2 * u2)
		if s0 >= 1.0 + WARP:
			continue
		var phases: Vector3 = dent.phases
		var theta := atan2(u2, u1)
		var wave := _wave(theta, phases)
		var s := s0 / (1.0 + wave)
		if s >= 1.0:
			continue
		var depth: float = dent.depth
		var bump := (1.0 - s * s) * (1.0 - s * s)
		var fade := 1.0 - _smooth(AXIAL_START, AXIAL_END, a)
		moved += push * (depth * bump * fade)
		# Gradient of depth * bump * fade: across the push from the bump (through s0 and theta), along it
		# from the fade.
		var grad := Vector3.ZERO
		if s0 > 1e-6:
			var wave_slope := WARP * (1.5 * cos(3.0 * theta + phases.x) + 1.5 * cos(5.0 * theta + phases.y)
					+ 1.4 * cos(7.0 * theta + phases.z))
			var d_u1 := e / long_r
			var d_u2 := f / radius
			var d_s0 := (d_u1 * u1 + d_u2 * u2) / s0
			var d_theta := (d_u2 * u1 - d_u1 * u2) / (s0 * s0)
			var d_s := d_s0 / (1.0 + wave) - d_theta * (s0 * wave_slope / ((1.0 + wave) * (1.0 + wave)))
			grad += d_s * (-4.0 * s * (1.0 - s * s)) * fade
		grad += push * (-signf(along) * _smooth_slope(AXIAL_START, AXIAL_END, a) / radius) * bump
		grad *= depth
		gx += push * grad.x
		gy += push * grad.y
		gz += push * grad.z
	return [moved, gx, gy, gz]


## The basis that maps a vector at the original point to the dented surface (identity + the Jacobian).
static func bend_basis(jacobian: Array[Vector3]) -> Basis:
	return Basis(Vector3.RIGHT + jacobian[1], Vector3.UP + jacobian[2], Vector3.BACK + jacobian[3])


static func _smooth(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / (edge1 - edge0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func _smooth_slope(edge0: float, edge1: float, x: float) -> float:
	if x <= edge0 or x >= edge1:
		return 0.0
	var t := (x - edge0) / (edge1 - edge0)
	return 6.0 * t * (1.0 - t) / (edge1 - edge0)


# ------------------------------------------------------------------------------
# Meshes
# ------------------------------------------------------------------------------

## Mesh [param mi] to the dents' frame, by its parents' local transforms (no global transform: exact far
## from the world's origin).
func _to_frame(mi: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node = mi
	while n != null and n != _frame:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


## The dents that reach [param mi] (its box, as it was before any dent, grown by their radius).
func _dents_of(mi: MeshInstance3D) -> Array[Dictionary]:
	var mine: Array[Dictionary] = []
	if _dents.is_empty():
		return mine
	var local_box: AABB = mi.get_meta(ORIGINAL_META).aabb if mi.has_meta(ORIGINAL_META) else mi.mesh.get_aabb()
	var box := _to_frame(mi) * local_box
	for dent in _dents:
		if box.grow(float(dent.reach)).has_point(dent.position as Vector3):
			mine.append(dent)
	return mine


## Rebuild [param mi] from its original vertices and the current dents; returns the vertices moved.
func _rebuild(mi: MeshInstance3D) -> int:
	var to_frame := _to_frame(mi)
	var mine := _dents_of(mi)
	if mine.is_empty() and _bent == null:
		_restore(mi)
		return 0
	var original := _original_of(mi)
	if original.is_empty():
		return 0
	var from_frame := to_frame.affine_inverse()
	var normal_to_frame := to_frame.basis.inverse().transposed()
	var normal_from_frame := to_frame.basis.transposed()
	var src: ArrayMesh = original.mesh
	var surfaces: Array = original.surfaces
	var copy := ArrayMesh.new()
	var out_surfaces: Array = []
	var moved := 0
	var deepest := 0.0 if _bent == null else 0.05
	for dent in mine:
		deepest = maxf(deepest, float(dent.depth))
	var shattered: Array[int] = []
	for i in surfaces.size():
		var arrays: Array = (original.arrays as Array)[i]
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		if is_pane(_base_material(original, i)):  # glass does not bend: it cracks, or shatters
			if _shatters(points, to_frame, mine):
				shattered.append(i)
			out_surfaces.append(surfaces[i])
			continue
		var in_frame := to_frame * points
		var touched := _within(in_frame, mine) if _bent == null else PackedInt32Array(range(in_frame.size()))
		if touched.is_empty():
			out_surfaces.append(surfaces[i])
			continue
		var dented := arrays.duplicate()  # shallow: the arrays below are replaced, not written into
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null \
				else PackedVector3Array()
		var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT] if arrays[Mesh.ARRAY_TANGENT] != null \
				else PackedFloat32Array()
		var new_points := points.duplicate()
		var new_normals := normals.duplicate()
		var new_tangents := tangents.duplicate()
		for v in touched:
			var q := in_frame[v]
			var d := displace(q, mine)
			var crushed := Transform3D.IDENTITY
			if _bent != null:
				crushed = _bent.carried(Transform3D(Basis.IDENTITY, q))
				d[0] += crushed.origin - q
			if d[0] == Vector3.ZERO and d[1] == Vector3.ZERO and d[2] == Vector3.ZERO and d[3] == Vector3.ZERO:
				continue
			moved += 1
			new_points[v] = from_frame * (q + d[0])
			var bend := crushed.basis * bend_basis(d)
			if not normals.is_empty():
				var n := (normal_to_frame * normals[v]).normalized()
				n = (bend.inverse().transposed() * n).normalized()
				new_normals[v] = (normal_from_frame * n).normalized()
			if not tangents.is_empty():
				var t := to_frame.basis * Vector3(tangents[v * 4], tangents[v * 4 + 1], tangents[v * 4 + 2])
				t = to_frame.basis.inverse() * (bend * t)
				var nn: Vector3 = new_normals[v] if not new_normals.is_empty() else Vector3.UP
				t = (t - nn * nn.dot(t)).normalized()
				new_tangents[v * 4] = t.x
				new_tangents[v * 4 + 1] = t.y
				new_tangents[v * 4 + 2] = t.z
		dented[Mesh.ARRAY_VERTEX] = new_points
		if not normals.is_empty():
			dented[Mesh.ARRAY_NORMAL] = new_normals
		if not tangents.is_empty():
			dented[Mesh.ARRAY_TANGENT] = new_tangents
		out_surfaces.append(_surface_like(surfaces[i], dented, src.surface_get_primitive_type(i), deepest))
	copy.set("_surfaces", out_surfaces)  # names and materials come with the surfaces
	mi.mesh = copy
	original["applied"] = mine
	original["shattered"] = shattered
	_scrape(mi, to_frame, mine)
	return moved


## The indices of [param points] (dents' frame) a dent of [param dents] can move: displace() leaves the others where
## they are. A dent moves a few dozen of the 7500 vertices of a truck's body: working out the bend of every one
## took 39 ms for its largest mesh, in one frame (2026-12-23).
static func _within(points: PackedVector3Array, dents: Array[Dictionary]) -> PackedInt32Array:
	var centres := PackedVector3Array()
	var reaches := PackedFloat64Array()  # squared
	for dent in dents:
		centres.append(dent.position as Vector3)
		reaches.append(float(dent.reach) ** 2 + (AXIAL_END * float(dent.radius)) ** 2)
	var out := PackedInt32Array()
	var count := centres.size()
	for v in points.size():
		var point := points[v]
		for i in count:
			if point.distance_squared_to(centres[i]) < reaches[i]:
				out.append(v)
				break
	return out


## Whether a pane of [param points] (its mesh's frame, [param to_frame] to the dents') shatters: a dent at
## least SHATTER_DEPTH_M deep reaches one of its vertices.
static func _shatters(points: PackedVector3Array, to_frame: Transform3D, dents: Array[Dictionary]) -> bool:
	for dent in dents:
		if float(dent.get("scar", dent.depth)) < SHATTER_DEPTH_M:  # a pane mended in the field stays broken
			continue
		for p in points:
			if footprint(to_frame * p, dent) < 1.0:
				return true
	return false


## Whether [param material] is a pane: a glass one (mat_glass_*), transparent. An opaque glass is a dark
## panel of the body.
static func is_pane(material: Material) -> bool:
	return material is BaseMaterial3D and of_family(material, CRACKED_FAMILIES) \
			and (material as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED


## The material surface [param i] is drawn with, before any dent: its override, else the mesh's own.
static func _base_material(original: Dictionary, i: int) -> Material:
	var own: Material = original.materials[i]
	return own if own != null else (original.mesh as ArrayMesh).surface_get_material(i)


## What a shattered pane is drawn with: fully transparent, so nothing shows.
static func gone_material() -> StandardMaterial3D:
	if _gone == null:
		_gone = StandardMaterial3D.new()
		_gone.resource_name = "charpy_shattered"
		_gone.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_gone.albedo_color = Color(1, 1, 1, 0)
		_gone.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return _gone


## The original surface [param surface] (as ArrayMesh's "_surfaces" holds it) with the vertices of
## [param arrays]: the vertex buffers are encoded again (same format and compression), the index buffers and
## material kept as they were. So are the LODs, each now wrong by [param depth] (m) more: a flat panel's coarser
## levels were exact, so the engine drew them right before our eyes, and its dents did not show.
static func _surface_like(surface: Dictionary, arrays: Array, primitive: Mesh.PrimitiveType, depth: float) -> Dictionary:
	var format := int(surface.format)
	var scratch := ArrayMesh.new()
	scratch.add_surface_from_arrays(primitive, arrays, [], {}, format & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	var encoded: Dictionary = (scratch.get("_surfaces") as Array)[0]
	var out := surface.duplicate()
	for key: String in ["format", "vertex_data", "attribute_data", "aabb", "uv_scale"]:
		if encoded.has(key):
			out[key] = encoded[key]
		else:
			out.erase(key)
	if surface.has("lods"):
		var lods: Array = (surface.lods as Array).duplicate()  # its error (m), its indices, the next one's...
		for i in range(0, lods.size(), 2):
			lods[i] = float(lods[i]) + depth
		out["lods"] = lods
	return out


## What [param mi] was before any dent, saved the first time (its mesh, its materials, its decoded
## vertices per surface); {} for a mesh that cannot be copied (not an ArrayMesh, blend shapes).
func _original_of(mi: MeshInstance3D) -> Dictionary:
	if mi.has_meta(ORIGINAL_META):
		return mi.get_meta(ORIGINAL_META)
	var src := mi.mesh as ArrayMesh
	if src == null or src.get_blend_shape_count() > 0:
		return {}
	var materials: Array = []
	for i in src.get_surface_count():
		materials.append(mi.get_surface_override_material(i))
	var read := read(src)
	var original := {"mesh": src, "surfaces": read.surfaces, "arrays": read.arrays,
			"materials": materials, "aabb": src.get_aabb()}
	mi.set_meta(ORIGINAL_META, original)
	return original


## The surfaces and the decoded vertices of [param src], read once and kept with it: reading a mesh back waits for
## the graphics card, and every truck of a village shares the same ones.
static func read(src: ArrayMesh) -> Dictionary:
	if not src.has_meta(READ_META):
		var arrays: Array = []
		for i in src.get_surface_count():
			arrays.append(src.surface_get_arrays(i))
		src.set_meta(READ_META, {"surfaces": src.get("_surfaces"), "arrays": arrays})
	return src.get_meta(READ_META)


func _restore(mi: MeshInstance3D) -> void:
	if not mi.has_meta(ORIGINAL_META):
		return
	var original: Dictionary = mi.get_meta(ORIGINAL_META)
	mi.mesh = original.mesh
	for i: int in original.get("scraped", []):  # only the surfaces we gave a material: lamps keep theirs
		mi.set_surface_override_material(i, original.materials[i])
	mi.remove_meta(ORIGINAL_META)


## Paint scraped off the metal surfaces of [param mi], cracks on its glass, its shattered panes gone: each
## such surface gets its own material.
func _scrape(mi: MeshInstance3D, to_frame: Transform3D, dents: Array[Dictionary]) -> void:
	var original: Dictionary = mi.get_meta(ORIGINAL_META)
	var passes := {}  # shader -> its material for this mesh
	var scraped_surfaces: Array[int] = []
	var shattered: Array = original.get("shattered", [])
	for i in mi.mesh.get_surface_count():
		var base: Material = _base_material(original, i)
		if shattered.has(i):
			mi.set_surface_override_material(i, gone_material())
			scraped_surfaces.append(i)
			continue
		var shader: Shader = null
		if base != null and of_family(base, SCRAPED_FAMILIES):
			shader = SCRAPE_SHADER
		elif base != null and of_family(base, CRACKED_FAMILIES):
			shader = CRACK_SHADER
		if shader == null:
			continue
		if not passes.has(shader):
			passes[shader] = dent_material(shader, to_frame, dents)
		var own := base.duplicate() as Material  # the shared material stays clean for the other vehicles
		own.next_pass = passes[shader]
		mi.set_surface_override_material(i, own)
		scraped_surfaces.append(i)
	original["scraped"] = scraped_surfaces


## Whether paint scrapes off [param material] (a library material of a scraped family).
static func scraped(material: Material) -> bool:
	return of_family(material, SCRAPED_FAMILIES)


## Whether [param material] is a library material (mat_<family>_<what>) of one of [param families].
static func of_family(material: Material, families: Array[String]) -> bool:
	var id := material.resource_name
	if id.is_empty() and not material.resource_path.is_empty():
		id = material.resource_path.get_file().get_basename()
	var parts := id.split("_")
	return parts.size() > 2 and parts[0] == "mat" and parts[1] in families


## The scrape pass for a mesh at [param to_frame] in the dents' frame.
static func scrape_material(to_frame: Transform3D, dents: Array[Dictionary]) -> ShaderMaterial:
	return dent_material(SCRAPE_SHADER, to_frame, dents)


## A pass of [param shader] (scrape, cracks: both read the dents the same way) for a mesh at
## [param to_frame] in the dents' frame.
static func dent_material(shader: Shader, to_frame: Transform3D, dents: Array[Dictionary]) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = shader
	var at := PackedVector4Array()
	var push := PackedVector4Array()
	var axis := PackedVector4Array()
	var phase := PackedVector4Array()
	for raw in dents:
		var dent := shaped(raw)
		var p: Vector3 = dent.position
		var u: Vector3 = dent.push
		var e: Vector3 = dent.e
		var w: Vector3 = dent.phases
		at.append(Vector4(p.x, p.y, p.z, float(dent.radius)))
		push.append(Vector4(u.x, u.y, u.z, float(dent.get("scar", dent.depth))))  # paint and glass: not mended
		axis.append(Vector4(e.x, e.y, e.z, float(dent.aspect)))
		phase.append(Vector4(w.x, w.y, w.z, 0.0))
	while at.size() < MAX_DENTS:
		at.append(Vector4.ZERO)
		push.append(Vector4.ZERO)
		axis.append(Vector4(1.0, 0.0, 0.0, 1.0))
		phase.append(Vector4.ZERO)
	mat.set_shader_parameter("dent_at", at)
	mat.set_shader_parameter("dent_push", push)
	mat.set_shader_parameter("dent_axis", axis)
	mat.set_shader_parameter("dent_phase", phase)
	mat.set_shader_parameter("dent_count", dents.size())
	mat.set_shader_parameter("mesh_to_frame", Projection(to_frame))
	return mat
