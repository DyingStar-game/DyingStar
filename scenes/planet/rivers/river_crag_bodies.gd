extends Node3D
## The rock the rivers fall from (RiverFallShape) where a server's ground is kept: a body a stretch with falls, near the chunks
## PlanetTerrain holds. The same shape as the one drawn (RiverWater), a little coarser. Hung under that terrain, made on its workers.

const GlobalsDefs := preload("res://scenes/globals/globals.gd")
const CLIFFS := preload("res://scenes/planet/rivers/river_cliffs.gd")
## Metres between two of its points, and how far (m) from a held chunk's middle, over the chunk's own half size, a stretch still counts.
const PITCH_M := 1.0
const NEAR_M := 200.0

var _terrain: PlanetTerrain
var _data: PlanetData
var _stale := true
var _caves := -1
var _made: Dictionary = {}    # stretch -> its body, null without any rock
var _making: Dictionary = {}  # stretch -> [task, [shape], step, middle]


func setup(terrain: PlanetTerrain) -> void:
	name = "RiverCragBodies"
	_terrain = terrain
	_data = terrain.planet_data
	terrain.residency_changed.connect(func(_added: PackedStringArray, _removed: PackedStringArray) -> void: _stale = true)


func _physics_process(_delta: float) -> void:
	_collect()
	if not _making.is_empty():
		return
	if _data.stargrot_cut_sites.size() != _caves:
		_caves = _data.stargrot_cut_sites.size()
		_data._river_native.Uncut()
		_keep({})
		_stale = true
	if _stale:
		_stale = false
		_look()


func _look() -> void:
	var near := {}
	var finest := _data.collision_detail_nside()
	for key: String in _terrain.residency_keys():
		var nside := PlanetTerrain._parse_nside_from_key(key)
		if nside < finest:
			continue
		var half := sqrt(PI / 3.0) * _data.radius / nside
		var found: Array = _data._river_native.Near(HEALPix.pix2vec_nest(nside, PlanetTerrain._parse_ipix_from_key(key)), half + NEAR_M, 0.0)
		var ids: PackedInt32Array = found[0]
		var v: PackedFloat64Array = found[1]
		for i in ids.size():
			near[ids[i]] = Vector3(v[5 * i + 2], v[5 * i + 3], v[5 * i + 4])
	_keep(near)
	for id: int in near:
		if not _made.has(id):
			var out := [null]
			var task := PerfTasks.add_task("river_crag_bodies", _shape.bind(out, id, near[id], _data.stargrot_cut_sites.duplicate()), false,
					"river rock")
			_making[id] = [task, out, 0, near[id]]


## Lets go of every stretch that is not in [param near].
func _keep(near: Dictionary) -> void:
	for id: int in _made.keys():
		if not near.has(id):
			if is_instance_valid(_made[id]):
				(_made[id] as Node).queue_free()
			_made.erase(id)


## A worker's.
func _shape(out: Array, id: int, middle: Vector3, caves: Array) -> void:
	CLIFFS.ask(_data, id, caves)
	var arrays: Array = _data._river_native.Crags(id, middle, PITCH_M)
	if arrays.is_empty():
		return
	var at: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var faces := PackedVector3Array()
	faces.resize(index.size())
	for k in index.size():
		faces[k] = at[index[k]]
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	out[0] = shape


func _collect() -> void:
	for id: int in _making.keys():
		var m: Array = _making[id]
		if not WorkerThreadPool.is_task_completed(m[0]):
			continue
		PerfTasks.wait(m[0], "river_crag_bodies")
		var shape: ConcavePolygonShape3D = m[1][0]
		if shape == null:
			_making.erase(id)
			_made[id] = null
		elif m[2] == 0:
			# Its tree is built on a worker too, not when the body is added (PlanetTerrain.prebuild_jolt_shape).
			var space := _terrain._jolt_prebuild_space()
			PhysicsServer3D.space_is_active(space)
			var state := PhysicsServer3D.space_get_direct_state(space)
			m[0] = PerfTasks.add_task("river_crag_bodies", PlanetTerrain.prebuild_jolt_shape.bind(shape, state), false, "river rock tree")
			m[2] = 1
		else:
			_making.erase(id)
			var body := StaticBody3D.new()
			body.name = "Rock%d" % id
			body.collision_layer = GlobalsDefs.LAYER_WORLD
			body.collision_mask = 0
			body.position = m[3]
			var holder := CollisionShape3D.new()
			holder.shape = shape
			body.add_child(holder)
			add_child(body)
			_made[id] = body


func _exit_tree() -> void:
	for m: Array in _making.values():
		PerfTasks.wait(m[0], "river_crag_bodies")
	_making.clear()
