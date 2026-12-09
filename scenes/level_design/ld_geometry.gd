class_name LdGeometry
extends RefCounted
## Builds what a volume is made of (LdShapes parts) as nodes: meshes, collision shapes, and — for a solid
## that cutters go through — one CSG combiner. The same code on the server (collision) and the clients
## (what is drawn, and the floor the footsteps read), so the two can never disagree about a wall.
##
## Plain meshes and primitive shapes for an uncut volume: nothing to compute, nothing to rebuild. CSG only
## where a percement cuts: its result is computed once per change of that volume or of a cutter in it.

const GRID_MATERIAL: Material = preload("res://assets/_universe/_shared/materials/mat_energy_ld_grid/mat_energy_ld_grid.tres")
const CUTTER_MATERIAL: Material = preload("res://assets/_universe/_shared/materials/mat_energy_ld_cutter/mat_energy_ld_cutter.tres")
## The percements' colour (ld_cutter.tres's), for what draws one before it exists (the ghost).
const CUTTER_COLOUR := Color(1.0, 0.3, 0.25)
## How far (m) a percement reaches past a face of its own that lies ON the solid's surface when it cuts
## (cut_part). A cutter exactly as thick as its wall leaves faces of the two in the same plane: the CSG
## keeps paper-thin slivers there and the screen flickers between them (z-fighting). Two centimetres
## through, the hole is clean.
const CUT_OVERSHOOT_M := 0.02
## How far (m) either side of a cutter's face the solid is looked for, to tell a face lying on the solid's
## surface (solid inside it, air beyond) from one in the solid's thickness.
const CUT_PROBE_M := 0.002
## Where on a cutter's face the solid is looked for, in half sides: a grid over it. The point of the face
## nearest to each part of the solid is looked at too, so a thin wall under a wide face is not missed.
const CUT_PROBE_SPOTS: Array[Vector2] = [
	Vector2(0, 0), Vector2(0.8, 0), Vector2(-0.8, 0), Vector2(0, 0.8), Vector2(0, -0.8),
	Vector2(0.8, 0.8), Vector2(-0.8, 0.8), Vector2(0.8, -0.8), Vector2(-0.8, -0.8),
]
## Round a cylinder's side, the directions (of 8) and the heights (in half heights) looked at.
const CUT_PROBE_TURNS := 8
const CUT_PROBE_HEIGHTS: Array[float] = [0.0, 0.8, -0.8]
## How far (m) a percement's own ghost is drawn past its faces, for the same reason against the walls.
const CUTTER_GHOST_MARGIN_M := 0.01
## How many straight lines draw a round outline's rim (a multiple of four).
const OUTLINE_TURNS := 32

static var _box_meshes: Dictionary = {}
## Palette index -> the grid material of that colour (grid_material).
static var _grid_materials: Dictionary = {}
static var _cylinder_meshes: Dictionary = {}
static var _wedge_meshes: Dictionary = {}


## The whitebox material of palette colour [param tint_index]: GRID_MATERIAL with its `tint`, one per
## colour, shared by every volume of that colour. Not an instance uniform: measured 2026-11-29, a colour
## set that way came back the same on every volume after a reload.
static func grid_material(tint_index: int) -> Material:
	var index: int = LdPalette.clamp_index(tint_index)
	if not _grid_materials.has(index):
		var material := GRID_MATERIAL.duplicate() as ShaderMaterial
		material.set_shader_parameter(&"tint", LdPalette.colour(index))
		material.set_shader_parameter(&"bare", index == 0)  # the bare grid looks like the floor
		_grid_materials[index] = material
	return _grid_materials[index]


## True when [param material] is a whitebox one (GRID_MATERIAL or a colour of it): it takes a grid offset.
static func is_grid(material: Material) -> bool:
	return material is ShaderMaterial and (material as ShaderMaterial).shader == (GRID_MATERIAL as ShaderMaterial).shader


## A MeshInstance3D per part under [param parent], with [param material]; [param grid_of] maps a part's
## origin to its grid offset (instance uniform), null to leave it at zero.
static func add_meshes(parent: Node3D, parts: Array[Dictionary], material: Material, grid_of: Callable,
		cast_shadow: bool) -> Array[Node]:
	var made: Array[Node] = []
	for part in parts:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh_of(part)
		mi.transform = LdShapes.part_frame(part)
		mi.material_override = material
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow \
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if is_grid(material):
			mi.set_instance_shader_parameter(&"grid_offset", grid_of.call(part["origin"]) if grid_of.is_valid() else Vector3.ZERO)
		parent.add_child(mi)
		made.append(mi)
	return made


## The edges of every part, as lines in [param colour] drawn over everything: how a percement shows its
## shape while staying see-through (its fill is nearly clear).
static func add_outline(parent: Node3D, parts: Array[Dictionary], colour: Color) -> Node:
	var mesh := ArrayMesh.new()
	var points := PackedVector3Array()
	for part in parts:
		var size: Vector3 = part["size"]
		var frame: Transform3D = LdShapes.part_frame(part)
		var corners: PackedVector3Array = LdShapes.wedge_points(size) if str(part["kind"]) == "wedge" else PackedVector3Array()
		if str(part["kind"]) == LdShapes.CYLINDER:
			# A round one: its two rims, and four lines down its side.
			var r: float = size.x * 0.5
			for i in OUTLINE_TURNS:
				var a := Vector3(cos(TAU * i / OUTLINE_TURNS) * r, 0.0, sin(TAU * i / OUTLINE_TURNS) * r)
				var b := Vector3(cos(TAU * (i + 1) / OUTLINE_TURNS) * r, 0.0, sin(TAU * (i + 1) / OUTLINE_TURNS) * r)
				for y: float in [-size.y * 0.5, size.y * 0.5]:
					points.append(frame * (a + Vector3(0.0, y, 0.0)))
					points.append(frame * (b + Vector3(0.0, y, 0.0)))
				if i % (OUTLINE_TURNS / 4) == 0:
					points.append(frame * (a - Vector3(0.0, size.y * 0.5, 0.0)))
					points.append(frame * (a + Vector3(0.0, size.y * 0.5, 0.0)))
		elif corners.is_empty():
			var h := size * 0.5
			for i in 8:
				corners.append(Vector3(h.x if i & 1 else -h.x, h.y if i & 2 else -h.y, h.z if i & 4 else -h.z))
			for e in [[0, 1], [2, 3], [4, 5], [6, 7], [0, 2], [1, 3], [4, 6], [5, 7], [0, 4], [1, 5], [2, 6], [3, 7]]:
				points.append(frame * corners[e[0]])
				points.append(frame * corners[e[1]])
		else:
			for e in [[0, 1], [1, 2], [2, 3], [3, 0], [3, 4], [2, 5], [4, 5], [0, 4], [1, 5]]:
				points.append(frame * corners[e[0]])
				points.append(frame * corners[e[1]])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = colour
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


## [param part] larger by [param margin] m on every side.
static func grown(part: Dictionary, margin: float) -> Dictionary:
	var out: Dictionary = part.duplicate()
	out["size"] = (part["size"] as Vector3) + Vector3.ONE * margin * 2.0
	return out


## A CollisionShape3D per part under [param body].
static func add_shapes(body: CollisionObject3D, parts: Array[Dictionary]) -> Array[Node]:
	var made: Array[Node] = []
	for part in parts:
		var cs := CollisionShape3D.new()
		cs.shape = shape_of(part)
		cs.transform = LdShapes.part_frame(part)
		body.add_child(cs)
		made.append(cs)
	return made


## One CSG combiner: the solid's parts united, then every cutter part subtracted. [param cutters] is a
## list of {parts, transform} — each cutter's parts and its frame relative to the solid. Order matters:
## CSG applies its children one after the other, so every union comes before the first subtraction.
static func csg_of(parts: Array[Dictionary], cutters: Array, tint_index: int, grid_offset: Vector3,
		with_collision: bool) -> CSGCombiner3D:
	var combiner := CSGCombiner3D.new()
	combiner.material_override = grid_material(tint_index)
	combiner.set_instance_shader_parameter(&"grid_offset", grid_offset)
	combiner.use_collision = with_collision
	for part in parts:
		combiner.add_child(_csg_part(part, LdShapes.part_frame(part), CSGShape3D.OPERATION_UNION))
	for cutter in cutters:
		var frame: Transform3D = cutter["transform"]
		for part in cutter["parts"]:
			var fitted: Dictionary = cut_part(part, frame * LdShapes.part_frame(part), parts)
			combiner.add_child(_csg_part(fitted["part"], fitted["frame"], CSGShape3D.OPERATION_SUBTRACTION))
	return combiner


## A cutter's [param part], placed by [param frame] in the solid's own frame, as it is subtracted from
## the solid made of [param solid_parts]: {part, frame}. Each face of it lying ON the solid's surface (solid
## just inside it, air just beyond) reaches CUT_OVERSHOOT_M further, so no sliver is left across the
## opening. A face in the solid's THICKNESS stays where it was drawn: a door's sill is level with the floor
## beside it and its jambs in line with the next wall — growing them too left a step of two centimetres
## all round the hole (Mapper, 2026-12-02). A cylinder stays round; a wedge grows on every side. Pure, for
## the tests.
static func cut_part(part: Dictionary, frame: Transform3D, solid_parts: Array[Dictionary]) -> Dictionary:
	var kind: String = str(part["kind"])
	if kind == "wedge":
		return {"part": grown(part, CUT_OVERSHOOT_M), "frame": frame}
	var half: Vector3 = (part["size"] as Vector3) * 0.5
	var lo: Vector3 = -half
	var hi: Vector3 = half
	var round: bool = kind == LdShapes.CYLINDER
	var near: Array[Dictionary] = _solids_near(frame, half, solid_parts)
	for axis in 3:
		if round and axis != 1:
			continue
		for sign: float in [-1.0, 1.0]:
			if _face_on_surface(frame, half, axis, sign, round, near):
				if sign < 0.0:
					lo[axis] -= CUT_OVERSHOOT_M
				else:
					hi[axis] += CUT_OVERSHOOT_M
	if round and _side_on_surface(frame, half, near):
		lo -= Vector3(CUT_OVERSHOOT_M, 0.0, CUT_OVERSHOOT_M)
		hi += Vector3(CUT_OVERSHOOT_M, 0.0, CUT_OVERSHOOT_M)
	var fitted: Dictionary = part.duplicate()
	fitted["size"] = hi - lo
	return {"part": fitted, "frame": frame * Transform3D(Basis(), (lo + hi) * 0.5)}


## The parts of the solid a cutter part (half sides [param half], placed by [param frame]) can touch, each
## ready to be asked many points: [{part, inverse (of its frame), centre}]. A curved corridor is dozens of
## parts; a door meets two or three of them.
static func _solids_near(frame: Transform3D, half: Vector3, solid_parts: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var reach: float = half.length() + CUT_OVERSHOOT_M
	for solid in solid_parts:
		var at: Transform3D = LdShapes.part_frame(solid)
		if at.origin.distance_to(frame.origin) <= reach + (solid["size"] as Vector3).length() * 0.5:
			out.append({"part": solid, "inverse": at.affine_inverse(), "centre": at.origin})
	return out


## True when the face of a cutter part (half sides [param half], placed by [param frame]) across
## [param axis] on its [param sign] side lies on the solid's surface somewhere: the solid just inside it,
## nothing of it just beyond. [param round]: a cylinder's cap, a disc. [param solid_parts]: _solids_near's.
static func _face_on_surface(frame: Transform3D, half: Vector3, axis: int, sign: float, round: bool,
		solid_parts: Array[Dictionary]) -> bool:
	var u: int = (axis + 1) % 3
	var v: int = (axis + 2) % 3
	var spots: Array[Vector2] = []
	for spot in CUT_PROBE_SPOTS:
		spots.append((spot.limit_length(0.8) if round else spot) * Vector2(half[u], half[v]))
	var to_cutter: Transform3D = frame.affine_inverse()
	for solid in solid_parts:
		var c: Vector3 = to_cutter * (solid["centre"] as Vector3)
		var near := Vector2(clampf(c[u], -half[u], half[u]), clampf(c[v], -half[v], half[v])) * 0.98
		spots.append(near.limit_length(half[u] * 0.98) if round else near)
	var out := Vector3.ZERO
	out[axis] = sign
	for spot in spots:
		var p := Vector3.ZERO
		p[axis] = sign * half[axis]
		p[u] = spot.x
		p[v] = spot.y
		if _in_solid(frame * (p - out * CUT_PROBE_M), solid_parts) and not _in_solid(frame * (p + out * CUT_PROBE_M), solid_parts):
			return true
	return false


## The same for a cylinder's round side (its axis is Y, its radius half.x).
static func _side_on_surface(frame: Transform3D, half: Vector3, solid_parts: Array[Dictionary]) -> bool:
	for i in CUT_PROBE_TURNS:
		var a: float = TAU * i / CUT_PROBE_TURNS
		var out := Vector3(cos(a), 0.0, sin(a))
		for k in CUT_PROBE_HEIGHTS:
			var p: Vector3 = out * half.x + Vector3(0.0, k * half.y, 0.0)
			if _in_solid(frame * (p - out * CUT_PROBE_M), solid_parts) and not _in_solid(frame * (p + out * CUT_PROBE_M), solid_parts):
				return true
	return false


## True when [param point] (the solid's frame) is in one of [param solid_parts] (_solids_near's).
static func _in_solid(point: Vector3, solid_parts: Array[Dictionary]) -> bool:
	for solid in solid_parts:
		if LdShapes.part_holds(solid["part"], (solid["inverse"] as Transform3D) * point):
			return true
	return false


static func _csg_part(part: Dictionary, frame: Transform3D, operation: int) -> CSGShape3D:
	var size: Vector3 = part["size"]
	var node: CSGShape3D
	match str(part["kind"]):
		LdShapes.CYLINDER:
			var cylinder := CSGCylinder3D.new()
			cylinder.radius = size.x * 0.5
			cylinder.height = size.y
			cylinder.sides = 24
			node = cylinder
		"wedge":
			var mesh_node := CSGMesh3D.new()
			mesh_node.mesh = mesh_of(part)
			node = mesh_node
		_:
			var box := CSGBox3D.new()
			box.size = size
			node = box
	node.operation = operation
	node.transform = frame
	return node


## The mesh of a part, shared between every part of the same kind and size.
static func mesh_of(part: Dictionary) -> Mesh:
	var size: Vector3 = part["size"]
	match str(part["kind"]):
		LdShapes.CYLINDER:
			if not _cylinder_meshes.has(size):
				var c := CylinderMesh.new()
				c.top_radius = size.x * 0.5
				c.bottom_radius = size.x * 0.5
				c.height = size.y
				c.radial_segments = 32
				_cylinder_meshes[size] = c
			return _cylinder_meshes[size]
		"wedge":
			if not _wedge_meshes.has(size):
				_wedge_meshes[size] = _wedge_mesh(size)
			return _wedge_meshes[size]
		_:
			if not _box_meshes.has(size):
				var b := BoxMesh.new()
				b.size = size
				_box_meshes[size] = b
			return _box_meshes[size]


## The collision shape of a part. Not shared: a shape is cheap, and a shared one changed by an edit would
## change every volume of that size.
static func shape_of(part: Dictionary) -> Shape3D:
	var size: Vector3 = part["size"]
	match str(part["kind"]):
		LdShapes.CYLINDER:
			var c := CylinderShape3D.new()
			c.radius = size.x * 0.5
			c.height = size.y
			return c
		"wedge":
			var w := ConvexPolygonShape3D.new()
			w.points = LdShapes.wedge_points(size)
			return w
		_:
			var b := BoxShape3D.new()
			b.size = size
			return b


## A right prism (a ramp), flat on its bottom and its vertical face at +Z: five faces, two triangles each
## on the quads, outward normals.
static func _wedge_mesh(size: Vector3) -> ArrayMesh:
	var p: PackedVector3Array = LdShapes.wedge_points(size)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# FLAT normals (smooth group -1). The default group smooths faces that share a corner: at the wedge's
	# sharp edges opposite normals cancelled out, the light came out invalid and the bloom turned the ramp
	# into a glowing white blade (playtest 2026-11-29).
	st.set_smooth_group(-1)
	# Godot's front faces wind clockwise seen from outside, i.e. their right-hand normal points INSIDE:
	# every face below is listed that way (checked by test_ld_geometry). Bottom (-Y), back (+Z,
	# vertical), slope, then the two sides.
	var quads: Array = [[p[0], p[3], p[2], p[1]], [p[3], p[4], p[5], p[2]], [p[0], p[1], p[5], p[4]]]
	for q in quads:
		_triangle(st, q[0], q[1], q[2])
		_triangle(st, q[0], q[2], q[3])
	_triangle(st, p[0], p[4], p[3])  # left (-X)
	_triangle(st, p[1], p[2], p[5])  # right (+X)
	st.generate_normals()
	return st.commit()


static func _triangle(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)
