class_name LdGeometry
extends RefCounted
## Builds what a volume is made of (LdShapes parts) as nodes: meshes, collision shapes, and — for a solid
## that cutters go through — one CSG combiner. The same code on the server (collision) and the clients
## (what is drawn, and the floor the footsteps read), so the two can never disagree about a wall.
##
## Plain meshes and primitive shapes for an uncut volume: nothing to compute, nothing to rebuild. CSG only
## where a percement cuts: its result is computed once per change of that volume or of a cutter in it.

const GRID_MATERIAL: Material = preload("res://scenes/level_design/materials/ld_grid.tres")
const CUTTER_MATERIAL: Material = preload("res://scenes/level_design/materials/ld_cutter.tres")
## The percements' colour (ld_cutter.tres's), for what draws one before it exists (the ghost).
const CUTTER_COLOUR := Color(1.0, 0.3, 0.25)
## How far (m) a percement reaches past its own faces when it cuts. A cutter exactly as thick as its wall
## leaves faces of the two in the same plane: the CSG keeps paper-thin slivers there and the screen
## flickers between them (z-fighting). Two centimetres through, the hole is clean.
const CUT_OVERSHOOT_M := 0.02
## How far (m) a percement's own ghost is drawn past its faces, for the same reason against the walls.
const CUTTER_GHOST_MARGIN_M := 0.01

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
		if corners.is_empty():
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
			combiner.add_child(_csg_part(grown(part, CUT_OVERSHOOT_M), frame * LdShapes.part_frame(part),
					CSGShape3D.OPERATION_SUBTRACTION))
	return combiner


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
