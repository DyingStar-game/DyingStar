extends RefCounted
## What stands round the eye, as the rays must meet it: the plants, each at the level of detail the field draws it at, the ground, and
## all that is drawn from a node. It takes note first (note_…); [method sort], the long part, touches nothing of the game: a worker
## runs it.

const RayThing := preload("res://scenes/planet/rays/ray_thing.gd")
const RayLook := preload("res://scenes/planet/rays/ray_look.gd")
const FoliageField := preload("res://scenes/planet/nova/foliage/foliage_field.gd")
## Folders of plants whose pictures the rays read at once (ray_trace.glsl). The plants of another are all of one colour.
const SHEETS := 4
## Pieces of the canopy seen from above: not plants.
const AFAR: Array[String] = ["lointain", "horizon"]
## A plant whose pictures are not read (linear).
const LEAVES := Color(0.045, 0.060, 0.018)
## The rays do not meet what is smaller than this (m, its radius), nor than this share of how far it is.
const SMALL_M := 0.12
const SMALL := 0.012
## The light of a shining thing that has a lamp so near (m) is the lamp's: a headlight's glass, a ceiling panel.
const LAMP_M := 0.5
## Time taken from a frame to look at what is there (microseconds).
const SLICE_US := 1000

var things: Array[RayThing] = []
var sheets: Array[TextureLayered] = []
## Every material that was seen -> what it paints, a Mesh or a MultiMesh of each format (RayMaterials); and the lamps.
var materials: Dictionary = {}
var lamps: Array[Light3D] = []
## Every node there was, seen or hidden (RayWatch).
var nodes: Array[VisualInstance3D] = []

var _eye: Vector3
var _reach: float
var _by_kind: Dictionary = {}  # RayThing.kind and which rays it stops -> RayThing
var _looks: Dictionary = {}  # a material -> RayLook
var _noted: Array[Dictionary] = []
var _many: Array[Dictionary] = []  # the same mesh many times over: its things, where its node is, its copies' places
var _asked := 0
var _shining: Array = []  # [node, mesh, surface]: whether a lamp stands there is known at the end
var _bodies: Dictionary = {}  # a skeleton -> [the box of what it wears, in its frame, what that looks like]

static var _boxes: Dictionary = {}  # [a mesh, its surface] -> that surface's box
static var _capsule: CapsuleMesh = null
static var _shapes: Dictionary = {}  # a mesh the engine works out (a box, a cylinder) -> the same as an ArrayMesh


## Round [param eye] (the home's frame: RayLight), as far as [param reach] (m).
func _init(eye: Vector3, reach: float) -> void:
	_eye = eye
	_reach = reach


## [param blocks] of [param field] (FoliageField.blocks_near), [param rows] their plants': id -> [the rows of a page…].
func note_plants(field: FoliageField, blocks: Dictionary, rows: Dictionary) -> void:
	var kinds := {}
	for id: int in blocks:
		var number: int = blocks[id].plant
		if not kinds.has(number):
			kinds[number] = _kind(field, number)
		if not kinds[number].is_empty():
			_noted.append({"kind": kinds[number], "at": blocks[id].at, "pages": rows[id]})


## The nodes that draw something in [param world] as far as [param reach] (m) from [param eye], both in [param home]'s frame.
static func round_it(world: World3D, home: Node3D, eye: Vector3, reach: float) -> PackedInt64Array:
	var half := Vector3.ONE * reach
	return RenderingServer.instances_cull_aabb(AABB(home.global_transform * eye - half, half * 2.0), world.scenario)


## Notes [param ids] (method round_it), a few at a time. The children of [param ground] are its chunks, which are as [param soil] says.
func note_nodes(ids: PackedInt64Array, home: Node3D, ground: Node3D, soil: RayLook) -> void:
	var from := Time.get_ticks_usec()
	var to_home := home.global_transform.affine_inverse()
	var eye := home.global_transform * _eye
	for id in ids:
		if Time.get_ticks_usec() - from > SLICE_US:
			await (Engine.get_main_loop() as SceneTree).process_frame
			if not is_instance_valid(home) or not home.is_inside_tree():
				return
			from = Time.get_ticks_usec()
			to_home = home.global_transform.affine_inverse()
			eye = home.global_transform * _eye
		var node := instance_from_id(id) as VisualInstance3D
		if node == null or not node.is_inside_tree():
			continue
		nodes.append(node)
		if not node.is_visible_in_tree():
			continue
		if node is Light3D:
			if not node is DirectionalLight3D:
				lamps.append(node)
		elif node is MeshInstance3D or node is CSGShape3D:
			_note_mesh(node, mesh_of(node), to_home, eye, soil if node.get_parent() == ground else null)
		elif node is MultiMeshInstance3D and not node.get_parent() is CrowdFar:  # the far crowd walks on the card alone
			_note_many(node, to_home, eye)
	for shining: Array in _shining:
		if is_instance_valid(shining[0]):
			_note_shining(shining[0], shining[1], shining[2], to_home)
	for skeleton: Variant in _bodies:
		if is_instance_valid(skeleton):
			_note_body(skeleton, to_home)


## What [param node] draws; null: nothing of its own, or nothing yet.
static func mesh_of(node: Node) -> Mesh:
	if node is MeshInstance3D:
		return (node as MeshInstance3D).mesh
	var built := (node as CSGShape3D).get_meshes() if node is CSGShape3D and (node as CSGShape3D).is_root_shape() else []
	return built[1] if built.size() > 1 else null


## Whether the places of all that was noted are there.
func ready() -> bool:
	return _asked == 0


func sort() -> void:
	for noted in _noted:
		for rows: PackedFloat32Array in noted.pages:
			for o in range(0, rows.size(), FoliageField.ROW):
				_sort_plant(noted.kind, noted.at, rows, o)
	for many in _many:
		var rows: PackedFloat32Array = (many.rows[0] as PackedByteArray).to_float32_array()
		var places: Array[Transform3D] = []
		for o in range(0, mini(rows.size(), many.count * many.stride), many.stride):
			var place: Transform3D = many.home * Transform3D(Vector3(rows[o], rows[o + 4], rows[o + 8]),
					Vector3(rows[o + 1], rows[o + 5], rows[o + 9]), Vector3(rows[o + 2], rows[o + 6], rows[o + 10]),
					Vector3(rows[o + 3], rows[o + 7], rows[o + 11]))
			if _counts(place.origin.distance_to(_eye), many.radius * place.basis.x.length()):
				places.append(place)
		for thing: RayThing in many.things:
			thing.places.append_array(places)


## Whether something [param away] of that [param radius] (m) is worth a ray.
func _counts(away: float, radius: float) -> bool:
	return radius > SMALL_M and radius > SMALL * away and away - radius < _reach


func _note_mesh(node: GeometryInstance3D, mesh: Mesh, home: Transform3D, eye: Vector3, soil: RayLook) -> void:
	var surfaces := mesh.get_surface_count() if mesh != null else 0
	for surface in surfaces:
		_see(_painted(node, mesh, surface), mesh, [_format(mesh, surface), false])
	if surfaces == 0:
		return
	if node is MeshInstance3D and (node as MeshInstance3D).skin != null:
		_dress(node)
		return
	var box := node.global_transform * node.get_aabb()
	var away := eye.clamp(box.position, box.end).distance_to(eye)
	if not _counts(away, box.size.length() * 0.5) or not _drawn(node, eye.distance_to(box.get_center())):
		return
	for surface in surfaces:
		var look: RayLook = soil if soil != null else _look_of(_painted(node, mesh, surface))
		if look.shines():
			_shining.append([node, mesh, surface])
			continue
		var thing := _thing_of(node, mesh, surface, look)
		if thing != null:
			thing.wear(node, home)


## What surface [param surface] of [param mesh] is drawn with on [param node]. The engine has a material of its own for what nothing paints,
## out of a script's reach: the mesh is given the same, that can take the rays' light.
static func _painted(node: GeometryInstance3D, mesh: Mesh, surface: int) -> Material:
	var material := node.material_override
	if material == null and node is MeshInstance3D:
		material = (node as MeshInstance3D).get_active_material(surface)
	elif material == null:
		material = mesh.surface_get_material(surface)
	if material == null:
		material = RayLook.bare()
		mesh.surface_set_material(surface, material)
	return material


func _note_shining(node: GeometryInstance3D, mesh: Mesh, surface: int, home: Transform3D) -> void:
	var look := _look_of(_painted(node, mesh, surface))
	var thing := _thing_of(node, mesh, surface, look.unlit() if _by_a_lamp(node, mesh, surface) else look)
	if thing != null:
		thing.wear(node, home)


## Whether a lit lamp stands at what shines there. The box of one surface among others is only asked for if need be: it waits for the card.
func _by_a_lamp(node: GeometryInstance3D, mesh: Mesh, surface: int) -> bool:
	var near := lamps.map(func(lamp: Light3D) -> Vector3: return node.to_local(lamp.global_position)) \
			.filter(func(at: Vector3) -> bool: return mesh.get_aabb().grow(LAMP_M).has_point(at))
	if near.is_empty() or mesh.get_surface_count() == 1:
		return not near.is_empty()
	var key := [mesh, surface]
	if not _boxes.has(key):
		_boxes[key] = RenderingServer.mesh_get_surface(mesh.get_rid(), surface).aabb
	return near.any(func(at: Vector3) -> bool: return (_boxes[key] as AABB).grow(LAMP_M).has_point(at))


## What bends stands where only the card knows: its whole body is one capsule, as thick as it is deep, of its clothes' mean colour.
func _dress(node: MeshInstance3D) -> void:
	var skeleton := node.get_node_or_null(node.skeleton) as Skeleton3D
	var look := _look_of(node.get_active_material(0))
	if skeleton == null or not look.solid:
		return
	var box := node.transform * node.mesh.get_aabb() if node.get_parent() == skeleton else node.mesh.get_aabb()
	if not _bodies.has(skeleton):
		_bodies[skeleton] = [box, look]
	elif box.get_volume() > (_bodies[skeleton][0] as AABB).get_volume():
		_bodies[skeleton] = [box.merge(_bodies[skeleton][0]), look]
	else:
		_bodies[skeleton][0] = (_bodies[skeleton][0] as AABB).merge(box)


func _note_body(skeleton: Skeleton3D, home: Transform3D) -> void:
	var box: AABB = _bodies[skeleton][0]
	if _capsule == null:
		_capsule = CapsuleMesh.new()
		_capsule.radial_segments = 12
		_capsule.rings = 3
	var thick := minf(box.size.x, box.size.z)
	var thing := _thing(_array_mesh(_capsule), 0, _bodies[skeleton][1], -1, RayThing.ALL)
	thing.hollow = true
	thing.wear(skeleton, home, Transform3D(Basis.from_scale(Vector3(thick, box.size.y * 0.5, thick)), box.get_center()))


func _note_many(node: MultiMeshInstance3D, home: Transform3D, eye: Vector3) -> void:
	var many := node.multimesh
	if many == null or many.mesh == null or many.instance_count == 0 or many.transform_format != MultiMesh.TRANSFORM_3D:
		return
	for surface in many.mesh.get_surface_count():
		_see(_painted(node, many.mesh, surface), many, [_format(many.mesh, surface), true])
	if many.mesh.get_aabb().size.length() * 0.5 * node.global_basis.x.length() * 4.0 < SMALL_M \
			or not _drawn(node, eye.distance_to(node.global_transform * node.get_aabb().get_center())):
		return
	var of: Array[RayThing] = []
	for surface in many.mesh.get_surface_count():
		var thing := _thing_of(node, many.mesh, surface, _look_of(_painted(node, many.mesh, surface)))
		if thing != null:
			of.append(thing)
	if of.is_empty():
		return
	var noted := {"things": of, "home": home * node.global_transform, "radius": many.mesh.get_aabb().size.length() * 0.5, "rows": [],
			"count": many.visible_instance_count if many.visible_instance_count >= 0 else many.instance_count,
			"stride": 12 + (4 if many.use_colors else 0) + (4 if many.use_custom_data else 0)}
	_many.append(noted)
	_asked += 1
	RenderingServer.call_on_render_thread(_ask.bind(many.get_rid(), noted.rows))


func _ask(many: RID, rows: Array) -> void:
	var buffer := RenderingServer.multimesh_get_buffer_rd_rid(many)
	var take := func(data: PackedByteArray) -> void:
		rows.append(data)
		_asked -= 1
	if not buffer.is_valid() or RenderingServer.get_rendering_device().buffer_get_data_async(buffer, take) != OK:
		take.call(PackedByteArray())


## Whether [param node] is drawn from so far away.
static func _drawn(node: GeometryInstance3D, away: float) -> bool:
	return away >= node.visibility_range_begin and (node.visibility_range_end <= 0.0 or away < node.visibility_range_end)


func _see(material: Material, drawn: Resource, format: Array) -> void:
	while material != null and not materials.get(material, {}).has(format):
		if not materials.has(material):
			materials[material] = {}
		materials[material][format] = drawn
		material = material.next_pass


static func _format(mesh: Mesh, surface: int) -> int:
	return (mesh as ArrayMesh).surface_get_format(surface) if mesh is ArrayMesh else 0


func _look_of(material: Material) -> RayLook:
	if not _looks.has(material):
		_looks[material] = RayLook.new(material)
	return _looks[material]


## The thing surface [param surface] of [param mesh] is, as [param node] draws it; null if no ray stops on it.
func _thing_of(node: GeometryInstance3D, mesh: Mesh, surface: int, look: RayLook) -> RayThing:
	var shape := _array_mesh(mesh)
	if not look.solid or shape == null or shape.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
		return null
	var met_by := RayThing.ALL
	if node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
		met_by = RayThing.BOUNCES
	elif node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
		met_by = RayThing.SUN
	return _thing(shape, surface, look, -1, met_by)


static func _array_mesh(mesh: Mesh) -> ArrayMesh:
	if mesh is ArrayMesh:
		return mesh
	if not mesh is PrimitiveMesh:
		return null
	if not _shapes.has(mesh):
		var same := ArrayMesh.new()
		same.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, (mesh as PrimitiveMesh).get_mesh_arrays())
		_shapes[mesh] = same
	return _shapes[mesh]


func _sort_plant(kind: Dictionary, at: Vector3, rows: PackedFloat32Array, o: int) -> void:
	var foot := at + Vector3(rows[o + 3], rows[o + 7], rows[o + 11])
	var away := foot.distance_to(_eye)
	if away > _reach:
		return
	var basis := Basis(Vector3(rows[o], rows[o + 4], rows[o + 8]), Vector3(rows[o + 1], rows[o + 5], rows[o + 9]),
			Vector3(rows[o + 2], rows[o + 6], rows[o + 10]))
	var level := level_at(kind.ends, away / basis.y.length())
	if level >= kind.levels.size():
		if not kind.tree:
			return  # no longer drawn
		level = kind.levels.size() - 1  # a tree becomes its photograph: to the rays it keeps its last shape
	(kind.levels[level] as RayThing).places.append(Transform3D(basis, foot))
	if kind.shade != null:
		(kind.shade as RayThing).places.append(Transform3D(basis, foot))


## Which level of detail is drawn so far away ([param ends]: FoliageField.level_ends).
static func level_at(ends: Array, away: float) -> int:
	var level := 0
	while level < ends.size() and away > float(ends[level]):
		level += 1
	return level


## What is to be known of plant [param number] of [param field]; {}: no ray meets it.
func _kind(field: FoliageField, number: int) -> Dictionary:
	var plant := field.plant(number)
	if str(plant.info.etage) in AFAR:
		return {}
	var sheet := _sheet_of((plant.near as ShaderMaterial).get_shader_parameter("sheet_color"))
	var look: RayLook = RayLook.plain(LEAVES)
	# A tree lets the sun by as the game has it: its crown as drawn, all cards, would let none through.
	var tree: bool = int(plant.view) >= 0
	var levels: Array[RayThing] = []
	for mesh: ArrayMesh in plant.meshes:
		levels.append(_thing(mesh, 0, look, sheet, RayThing.BOUNCES if tree else RayThing.ALL))
	return {"levels": levels, "ends": FoliageField.level_ends(plant, field.view_of(number)), "tree": tree,
			"shade": _thing(field.shade_mesh(plant), 0, look, sheet, RayThing.SUN) if tree else null}


func _sheet_of(pictures: TextureLayered) -> int:
	var known := sheets.find(pictures)
	if known < 0 and pictures != null and sheets.size() < SHEETS:
		known = sheets.size()
		sheets.append(pictures)
	return known


func _thing(mesh: ArrayMesh, surface: int, look: RayLook, sheet: int, met_by: int) -> RayThing:
	var key := [mesh, surface, sheet, look.values(), met_by]
	if not _by_kind.has(key):
		var thing := RayThing.new()
		thing.mesh = mesh
		thing.surface = surface
		thing.look = look
		thing.sheet = sheet
		thing.met_by = met_by
		_by_kind[key] = thing
		things.append(thing)
	return _by_kind[key]
