class_name CharpyDents
extends RefCounted
## Charpy, layer 4 (look): draws an object's dents on its own meshes. Client side only: the server keeps
## the dents as numbers (VehicleDamage), every client bends its copy of the meshes from them.
##
## A dent pushes the metal in along its push direction, deepest at its centre and fading to nothing at its
## radius (a smooth bump, (1 - s^2)^2 of the distance s across the push), and fading too with the distance
## ALONG the push, so a dent on the front of a cab never reaches its back wall. The lighting follows: each
## vertex's normal and tangent are bent by the dent's slope (the exact gradient, not a recomputed average),
## so a dent shows even where the light grazes it.
##
## A mesh is copied the first time a dent reaches it (imported meshes are shared by every copy of the model)
## and rebuilt from its original vertices whenever the dents change: dents never pile up error. The copy
## keeps the original's index buffers, so its LODs stay; a shadow mesh, if any, is dropped (the shadows then
## use the dented mesh itself). Metal surfaces also get the paint scraped off where the metal was hit and
## where it stretched, at the dent's rim (charpy_scrape.gdshader, a second pass over the surface's own
## material). A repair (no dents) puts back the original meshes and materials.
##
## Rebuilding is spread over frames: process() rebuilds queued meshes until its time budget is spent (always
## at least one), so a blow never stalls a frame for every mesh of the vehicle at once.
##
## Dents are dictionaries as VehicleDamage.dents() gives them: {position (m), push (unit vector, the way the
## metal moved), radius (m), depth (m)}, in the frame of the node given to the constructor.

## Most dents drawn (the scrape shader's array size; VehicleDamage keeps as many).
const MAX_DENTS := 16
## Along the push, the dent is whole up to this share of its radius from the hit point, gone at AXIAL_END.
const AXIAL_START := 0.3
const AXIAL_END := 0.8
## Paint scrapes on surfaces whose material is of these families (mat_<family>_<what>).
const SCRAPED_FAMILIES: Array[String] = ["metal"]
const SCRAPE_SHADER := preload("res://scenes/common/charpy/charpy_scrape.gdshader")
## Meta on a MeshInstance3D: what it was before any dent ({mesh, materials, arrays, aabb}).
const ORIGINAL_META := &"charpy_original"

## Microseconds process() may spend per call before leaving the rest of the queue to the next one.
var budget_usec: int = 2000
## Since the last set_dents(): meshes rebuilt, vertices moved and microseconds of work (the step-4
## measurements; the work is spread over frames, see process()).
var cycle_stats: Dictionary = {"meshes": 0, "moved": 0, "usec": 0}

var _frame: Node3D
var _targets: Array[MeshInstance3D] = []
var _dents: Array[Dictionary] = []
var _queue: Array[MeshInstance3D] = []


## [param frame]: the node the dents' positions are written in (the vehicle).
func _init(frame: Node3D) -> void:
	_frame = frame


## The meshes dents may bend (descendants of the frame): wheels and other parts that move on their own
## are left out by the caller.
func set_targets(targets: Array[MeshInstance3D]) -> void:
	_targets = targets


## New dents: queues the meshes whose own dents changed (a new dent reaches them, or one that bent them
## went), so another blow elsewhere on the vehicle leaves them alone.
func set_dents(dents: Array[Dictionary]) -> void:
	_dents = dents.slice(0, MAX_DENTS)
	_queue.clear()
	cycle_stats = {"meshes": 0, "moved": 0, "usec": 0}
	for mi in _targets:
		if not is_instance_valid(mi) or mi.mesh == null:
			continue
		var applied: Array = mi.get_meta(ORIGINAL_META).get("applied", []) if mi.has_meta(ORIGINAL_META) else []
		if _dents_of(mi) != applied:
			_queue.append(mi)


## Whether meshes are still waiting for their rebuild.
func is_pending() -> bool:
	return not _queue.is_empty()


## Rebuilds queued meshes until budget_usec is spent (always one at least).
func process() -> void:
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
# The dent itself: pure functions, in the dents' frame
# ------------------------------------------------------------------------------

## Displacement of [param point] by [param dents], and its Jacobian (d displacement / d point) as three
## columns: [displacement, column_x, column_y, column_z].
static func displace(point: Vector3, dents: Array[Dictionary]) -> Array[Vector3]:
	var moved := Vector3.ZERO
	var gx := Vector3.ZERO
	var gy := Vector3.ZERO
	var gz := Vector3.ZERO
	for dent in dents:
		var radius: float = dent.radius
		var r: Vector3 = point - (dent.position as Vector3)
		if r.length_squared() >= radius * radius * 1.64:  # past R across and 0.8 R along: out of reach
			continue
		var push: Vector3 = dent.push
		var depth: float = dent.depth
		var along := r.dot(push)
		var across := r - push * along
		var s := across.length() / radius
		if s >= 1.0:
			continue
		var a := absf(along) / radius
		if a >= AXIAL_END:
			continue
		var bump := (1.0 - s * s) * (1.0 - s * s)
		var fade := 1.0 - _smooth(AXIAL_START, AXIAL_END, a)
		moved += push * (depth * bump * fade)
		# Gradient of depth * bump * fade: across the push from the bump, along it from the fade.
		var grad := Vector3.ZERO
		if s > 1e-6:
			grad += across / (s * radius) * (-4.0 * s * (1.0 - s * s) / radius) * fade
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
		if box.grow(float(dent.radius)).has_point(dent.position as Vector3):
			mine.append(dent)
	return mine


## Rebuild [param mi] from its original vertices and the current dents; returns the vertices moved.
func _rebuild(mi: MeshInstance3D) -> int:
	var to_frame := _to_frame(mi)
	var mine := _dents_of(mi)
	if mine.is_empty():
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
	for i in surfaces.size():
		var arrays: Array = (original.arrays as Array)[i]
		var dented := arrays.duplicate()  # shallow: the arrays below are replaced, not written into
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null \
				else PackedVector3Array()
		var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT] if arrays[Mesh.ARRAY_TANGENT] != null \
				else PackedFloat32Array()
		var new_points := points.duplicate()
		var new_normals := normals.duplicate()
		var new_tangents := tangents.duplicate()
		for v in points.size():
			var q := to_frame * points[v]
			var d := displace(q, mine)
			if d[0] == Vector3.ZERO and d[1] == Vector3.ZERO and d[2] == Vector3.ZERO and d[3] == Vector3.ZERO:
				continue
			moved += 1
			new_points[v] = from_frame * (q + d[0])
			var bend := bend_basis(d)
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
		out_surfaces.append(_surface_like(surfaces[i], dented, src.surface_get_primitive_type(i)))
	copy.set("_surfaces", out_surfaces)  # names and materials come with the surfaces
	mi.mesh = copy
	original["applied"] = mine
	_scrape(mi, to_frame, mine)
	return moved


## The original surface [param surface] (as ArrayMesh's "_surfaces" holds it) with the vertices of
## [param arrays]: the vertex buffers are encoded again (same format and compression), the index buffers,
## LODs and material kept as they were.
static func _surface_like(surface: Dictionary, arrays: Array, primitive: Mesh.PrimitiveType) -> Dictionary:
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
	return out


## What [param mi] was before any dent, saved the first time (its mesh, its materials, its decoded
## vertices per surface); {} for a mesh that cannot be copied (not an ArrayMesh, blend shapes).
func _original_of(mi: MeshInstance3D) -> Dictionary:
	if mi.has_meta(ORIGINAL_META):
		return mi.get_meta(ORIGINAL_META)
	var src := mi.mesh as ArrayMesh
	if src == null or src.get_blend_shape_count() > 0:
		return {}
	var arrays: Array = []
	var materials: Array = []
	for i in src.get_surface_count():
		arrays.append(src.surface_get_arrays(i))
		materials.append(mi.get_surface_override_material(i))
	var original := {"mesh": src, "surfaces": src.get("_surfaces"), "arrays": arrays,
			"materials": materials, "aabb": src.get_aabb()}
	mi.set_meta(ORIGINAL_META, original)
	return original


func _restore(mi: MeshInstance3D) -> void:
	if not mi.has_meta(ORIGINAL_META):
		return
	var original: Dictionary = mi.get_meta(ORIGINAL_META)
	mi.mesh = original.mesh
	for i: int in original.get("scraped", []):  # only the surfaces we gave a material: lamps keep theirs
		mi.set_surface_override_material(i, original.materials[i])
	mi.remove_meta(ORIGINAL_META)


## Paint scraped off the metal surfaces of [param mi]: each gets its own material with the scrape pass.
func _scrape(mi: MeshInstance3D, to_frame: Transform3D, dents: Array[Dictionary]) -> void:
	var original: Dictionary = mi.get_meta(ORIGINAL_META)
	var pass_material: ShaderMaterial = null
	var scraped_surfaces: Array[int] = []
	for i in mi.mesh.get_surface_count():
		var base: Material = original.materials[i] if original.materials[i] != null \
				else (original.mesh as ArrayMesh).surface_get_material(i)
		if base == null or not scraped(base):
			continue
		if pass_material == null:
			pass_material = scrape_material(to_frame, dents)
		var own := base.duplicate() as Material  # the shared material stays clean for the other vehicles
		own.next_pass = pass_material
		mi.set_surface_override_material(i, own)
		scraped_surfaces.append(i)
	original["scraped"] = scraped_surfaces


## Whether paint scrapes off [param material] (a library material of a scraped family).
static func scraped(material: Material) -> bool:
	var id := material.resource_name
	if id.is_empty() and not material.resource_path.is_empty():
		id = material.resource_path.get_file().get_basename()
	var parts := id.split("_")
	return parts.size() > 2 and parts[0] == "mat" and parts[1] in SCRAPED_FAMILIES


## The scrape pass for a mesh at [param to_frame] in the dents' frame.
static func scrape_material(to_frame: Transform3D, dents: Array[Dictionary]) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = SCRAPE_SHADER
	var at := PackedVector4Array()
	var push := PackedVector4Array()
	for dent in dents:
		var p: Vector3 = dent.position
		var u: Vector3 = dent.push
		at.append(Vector4(p.x, p.y, p.z, float(dent.radius)))
		push.append(Vector4(u.x, u.y, u.z, float(dent.depth)))
	while at.size() < MAX_DENTS:
		at.append(Vector4.ZERO)
		push.append(Vector4.ZERO)
	mat.set_shader_parameter("dent_at", at)
	mat.set_shader_parameter("dent_push", push)
	mat.set_shader_parameter("dent_count", dents.size())
	mat.set_shader_parameter("mesh_to_frame", Projection(to_frame))
	return mat
