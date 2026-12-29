class_name GarmentLibrary
extends RefCounted

## The garments the game can dress a body in: each its own imported file (GarmentFormat.path_of), loaded the
## first time it is worn and kept, with its topology made once (the builder's bakes run on two workers at a
## time: everything here is behind one mutex, and what it hands out is only read afterwards).

static var _mutex: Mutex = Mutex.new()
static var _assets: Dictionary = {}  # garment id -> HumanAssetData (null: missing, said once)
static var _topology: Dictionary = {}  # HumanAssetData instance id -> [index clockwise, bones int32]
static var _foot: Dictionary = {}  # HumanAssetData instance id -> its vertices around a foot
static var _on_thigh: Dictionary = {}  # ... and on a thigh


## The garment [param id] (its catalogue id), loaded once; null when it has no file (the error is pushed once).
static func asset(id: String) -> HumanAssetData:
	_mutex.lock()
	var known: bool = _assets.has(id)
	var found: HumanAssetData = _assets.get(id)
	_mutex.unlock()
	if known:
		return found
	var path: String = GarmentFormat.path_of(id)
	var loaded: HumanAssetData = null
	if ResourceLoader.exists(path):
		loaded = load(path) as HumanAssetData
	if loaded == null:
		push_error("garment '%s': no imported %s" % [id, path])
	_mutex.lock()
	if not _assets.has(id):
		_assets[id] = loaded
		if loaded != null:
			_topology[loaded.get_instance_id()] = HumanBuilder.topology_of(loaded)
	found = _assets[id]
	_mutex.unlock()
	return found


## The garments worn by [param appearance], inside out (the order they are drawn in); missing files left out.
static func worn(appearance: CharacterAppearance) -> Array[HumanAssetData]:
	var out: Array[HumanAssetData] = []
	for entry: Dictionary in appearance.worn_garments():
		var a: HumanAssetData = asset(String(entry["id"]))
		if a != null:
			out.append(a)
	return out


## [index clockwise, bones int32] of a garment this library loaded, or [] for another asset.
static func topology(a: HumanAssetData) -> Array:
	_mutex.lock()
	var out: Array = _topology.get(a.get_instance_id(), [])
	_mutex.unlock()
	return out


## The render vertices of the garment [param a] that go with one foot (its bones [param foot] and [param toes]) more than
## with any other bone: found once. Empty for what does not reach the feet.
static func around_the_foot(a: HumanAssetData, foot: int, toes: int) -> PackedInt32Array:
	return _kept(_foot, a, PackedInt32Array([foot, toes]))


## The same with one thigh (its bone [param thigh]).
static func on_the_thigh(a: HumanAssetData, thigh: int) -> PackedInt32Array:
	return _kept(_on_thigh, a, PackedInt32Array([thigh]))


static func _kept(known: Dictionary, a: HumanAssetData, with: PackedInt32Array) -> PackedInt32Array:
	_mutex.lock()
	var found: Variant = known.get(a.get_instance_id())
	_mutex.unlock()
	if found != null:
		return found
	var out: PackedInt32Array = most_on(a.bones, a.bone_weights, with)
	_mutex.lock()
	known[a.get_instance_id()] = out
	_mutex.unlock()
	return out


## The vertices, of all those whose 4 [param bones] have these [param weights], that go with one of the bones [param with] more
## than with any other. Pure.
static func most_on(bones: PackedByteArray, weights: PackedFloat32Array, with: PackedInt32Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for v in bones.size() / 4:
		var most: int = v * 4
		for k in range(v * 4 + 1, v * 4 + 4):
			if weights[k] > weights[most]:
				most = k
		if with.has(bones[most]):
			out.append(v)
	return out


## Per garment vertex of [param a], 1 when it hangs only on skin hidden by a garment worn over it ([param over]:
## per compact body vertex, 1 when hidden): a trouser leg inside a boot, a T-shirt under a jacket. A triangle of it
## with one such corner is not drawn, as the body's own (HumanMorph.visible_triangles).
static func hidden_under(a: HumanAssetData, over: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(a.offsets.size())
	for v in out.size():
		var all_hidden: bool = true
		for k in 3:
			if a.weights[v * 3 + k] > 1e-4 and over[a.refs[v * 3 + k]] == 0:
				all_hidden = false
				break
		out[v] = 1 if all_hidden else 0
	return out
