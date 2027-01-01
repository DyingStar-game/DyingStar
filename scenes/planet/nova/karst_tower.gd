extends RefCounted
## The limestone towers of Tarsis IV's jungle: great models of the scatter that carry their own plants, the trees
## of their tops and ledges, the bushes of their cracks, the lianas that hang from their overhangs. Beside the model
## (<piece>.glb), <piece>_plants.json says where: [{model: [x, y, z, yaw, scale, ...]}, ...], a group for each of VIEWS_M, in the piece's
## frame (m, y up). The scatter lays
## them with the piece (NovaScatter.lay_chunk), so they stand at the same places for every player and on the server, where their
## trunks collide as any tree's. Any thread, once read. Loaded by path.

const NovaSites := preload("res://scenes/planet/nova/nova_sites.gd")
const Foliage := preload("res://scenes/planet/nova/foliage/foliage_library.gd")
## The mesh meta of a piece that carries plants: drawn a node each, and kept while its ground changes (FoliageStandIns).
const TOWER_META := &"nova_tower"
## How far (m) each group of the plants is drawn: the trees of the top, which make the piece's outline, then the young ones, then the
## shrubs, ferns and lianas, lost against the rock long before. Each has a layer of its own (tiers), laid no farther.
const VIEWS_M := [3200.0, 800.0, 350.0]
## A tower goes down until this share of what its rock holds under its foot is under the lowest ground round it, but no deeper than
## that share of its height: it does not stand there.
const FOOT_SHARE := 0.8
const DEEPEST_SHARE := 0.4
## Over a slope steeper than this (its normal's height), a tower's long side follows the hill, turned by at most this much (rad).
const LEVEL_COS := 0.985
const TURN := 0.7
## Numbers a plant: its foot, its yaw (rad), its scale.
const STEP := 5

static var _mutex := Mutex.new()
static var _wearers: Dictionary[ShaderMaterial, String] = {}  # -> the piece it was first seen on


## What grows on the piece at [param path], whose mesh is [param mesh]: [[plant's mesh, places, its tier (VIEWS_M), from which scale
## it stops anyone], ...]; [] for an ordinary model.
static func riders(path: String, mesh: Mesh) -> Array:
	var beside := path.get_basename() + "_plants.json"
	if path.get_extension() != "glb" or not FileAccess.file_exists(beside):
		return []
	var said: Variant = JSON.parse_string(FileAccess.get_file_as_string(beside))
	if not said is Array:
		push_warning("[KarstTower] unreadable plants: %s" % beside)
		return []
	mesh.set_meta(TOWER_META, true)
	_wear(mesh, path)
	var out: Array = []
	for tier in mini((said as Array).size(), VIEWS_M.size()):
		for model: String in said[tier]:
			var plant := NovaScatter.load_mesh(model)
			if plant == null or not plant.has_meta(Foliage.PLANT_META):
				push_warning("[KarstTower] no such plant: %s" % model)
				continue
			var stops := tier == 0 and Foliage.stops(plant.get_meta(Foliage.PLANT_META))  # a young tree gives way
			out.append([plant, PackedFloat32Array(said[tier][model]), tier, NovaScatter.solid_scale(plant.get_aabb(), 0.0) if stops else INF])
	return out


## The rocks' materials, which the banks of mist of the forest hide as they do its trees: FoliageField sets both.
static func wearers() -> Array[ShaderMaterial]:
	_mutex.lock()
	var out: Array[ShaderMaterial] = []
	out.assign(_wearers.keys())
	_mutex.unlock()
	return out


## Lets go of the rocks' materials, with the body that is left (NovaScatter.forget_models: [param left], empty for every one).
static func forget(left := {}) -> void:
	_mutex.lock()
	for mat: ShaderMaterial in _wearers.keys():
		if left.is_empty() or left.has(_wearers[mat]):
			_wearers.erase(mat)
	_mutex.unlock()


static func _wear(mesh: Mesh, path: String) -> void:
	for surface in mesh.get_surface_count():
		var mat := mesh.surface_get_material(surface) as ShaderMaterial
		if mat == null:
			continue
		_mutex.lock()
		if not _wearers.has(mat):
			mat.set_shader_parameter("gaps", load("res://scenes/planet/nova/foliage/foliage_gaps.png"))
			_wearers[mat] = path
		_mutex.unlock()


## How a tower stands on a massif at unit [param up], where the rock's normal is [param normal]: [how far it goes down (m), where its
## long side points, ZERO for any way]; [] where one of its sides would hang in the air. [param box]: its model's, laid [param grown]
## times as large. [param turn]: a draw, 0 to 1. The same on the server.
static func foot(sites: Array, up: Vector3, radius: float, normal: Vector3, box: AABB, grown: float, turn: float) -> Array:
	var level := normal.cross(up)
	var along := Vector3.ZERO
	if normal.dot(up) < LEVEL_COS and level.length_squared() > 1e-8:
		along = level.normalized().rotated(up, (turn - 0.5) * TURN)
	var x := along if along != Vector3.ZERO else NovaScatter._basis_on(up, turn * TAU).x
	var z := x.cross(up).normalized()
	var here := NovaSites.rock_at(sites, up, 4.0)
	var lowest := here
	for i in 16:
		var a := TAU * i / 16.0
		var to := x * (PortableMath.cosine(a) * box.size.x * 0.5) + z * (PortableMath.sine(a) * box.size.z * 0.5)
		lowest = minf(lowest, NovaSites.rock_at(sites, (up + to * (grown / radius)).normalized(), 4.0))
	var down := maxf(here - lowest + box.position.y * FOOT_SHARE * grown, 0.0)
	return [down, along] if down < DEEPEST_SHARE * box.end.y * grown else []


## The layers of the plants of layer [param d] (NovaScatter.layer_descs), if its models carry any: the same pieces at the same places,
## not drawn again, laid round the camera as far as those plants are drawn. The server asks them of [param d] itself.
static func tiers(d: Dictionary) -> Array:
	var out: Array = []
	for tier in VIEWS_M.size():
		if not (d.riders as Array).any(func(on: Array) -> bool: return on.any(func(r: Array) -> bool: return r[2] == tier)):
			continue
		var own := d.duplicate()
		own["tier"] = tier
		own["view_m"] = minf(VIEWS_M[tier], float(d.view_m))
		var never := PackedFloat32Array()
		never.resize((d.meshes as Array).size())
		never.fill(INF)
		own["solid_scales"] = never
		out.append(own)
	return out


## Adds to [param out] (lay_chunk's) the plants [param on] (riders') of the piece laid at [param piece] (chunk frame), under [param up], the
## vertical there. [param key]: the piece's own, whose block and layer are theirs. [param tier]: only those of that tier; [param
## solid_only]: of any, only those that collide.
static func lay(on: Array, piece: Transform3D, up: Vector3, key: Array, slot: float, tier: int, solid_only: bool, out: Dictionary) -> void:
	for rider: Array in on:
		if rider[2] != tier and not solid_only:
			continue
		var places: PackedFloat32Array = rider[1]
		var grown := sqrt(piece.basis.x.length())  # a tower twice as tall does not bear trees twice as tall
		var rows := PackedFloat32Array()
		for at in range(0, places.size(), STEP):
			var size := places[at + 4] * grown
			var solid := size >= float(rider[3])
			if solid_only and not solid:
				continue
			var foot := piece * Vector3(places[at], places[at + 1], places[at + 2])
			var axes := Basis(up, places[at + 3]) * piece.basis.orthonormalized() * size
			rows.append_array([axes.x.x, axes.y.x, axes.z.x, foot.x, axes.x.y, axes.y.y, axes.z.y, foot.y,
					axes.x.z, axes.y.z, axes.z.z, foot.z, foot.x, foot.y, foot.z, slot if solid else -slot])
		if rows.is_empty():
			continue
		var own := [rider[0], key[1], VIEWS_M[rider[2]], key[3]]
		if out.has(own):
			rows = (out[own] as PackedFloat32Array) + rows
		out[own] = rows


## Takes the node of a piece (or the nodes of several) off its chunk, about to be freed, and leaves it where it stands. The node to free
## later, null when there is none.
static func outlive(node: Node3D) -> Node3D:
	var chunk := node.get_parent() as Node3D
	if chunk == null or chunk.get_parent() == null:
		return null
	var at := chunk.transform * node.transform
	chunk.remove_child(node)
	chunk.get_parent().add_child(node)
	node.transform = at
	return node
