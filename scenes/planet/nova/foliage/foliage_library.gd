extends RefCounted
## The jungle's plants, read once: each model's levels of detail (<plant>_LOD0..3 of its GLB, and <plant>_OMBRE, what a
## tree casts its shadow with) with the one shared material,
## its figures (<plant>.json beside it, the workshop's flore.py) and its place in the far trees' photographs
## (jungle_vues.json). A model without such a .json is none of ours (is_plant). Loaded by path (NovaScatter, FoliageField).
## Thread-safe: the scatter's models are read on a thread of their own.

const SHADER := preload("res://scenes/planet/nova/foliage/foliage.gdshader")
const SHADE_SHADER := preload("res://scenes/planet/nova/foliage/foliage_shade.gdshader")
const CARD_SHADER := preload("res://scenes/planet/nova/foliage/foliage_card.gdshader")
## The pictures of a folder's two materials, parameter -> file. Read when a plant of the folder is first drawn (dressed),
## not with the plants: a body names folders the player never comes near, and one holds up to 750 MiB of them.
## They go once its forest is left (undress).
const NEAR_PICTURES := {"sheet_color": "flore_couleur.webp", "sheet_nte": "flore_nte.webp", "sheet_ro": "flore_roc.png",
		"season": "teintes.png",  # for a folder whose trees turn, each to its own colour
		# the far carpet's, for a folder that has one
		"crowns_color": "cimes_couleur.png", "crowns_normal": "cimes_normale.png",
		"low_color": "cimes_basses_couleur.png", "low_normal": "cimes_basses_normale.png"}
const CARD_PICTURES := {"view_color": "jungle_vues_couleur.png", "view_ndg": "jungle_vues_ndl.png", "season": "teintes.png"}
## The mesh meta that marks a plant's level 0, as the scatter knows it: the model's path.
const PLANT_META := &"nova_foliage"

static var _mutex := Mutex.new()
static var _plants: Dictionary = {}  # path -> plant, or {} for a model that is not one
static var _materials: Dictionary = {}  # folder -> {"near": ShaderMaterial, "card": ShaderMaterial, "views": Dictionary}
static var _undressed: Dictionary = {}  # folder -> [[material, parameter, file]…] its materials still want (main thread)


## Whether the model at [param path] is a plant of the workshop: its figures lie beside it.
static func is_plant(path: String) -> bool:
	return path.get_extension() == "glb" and FileAccess.file_exists(path.get_basename() + ".json") \
			and FileAccess.file_exists(path.get_base_dir().path_join("jungle_vues.json"))


## The plant at [param path]: {path, meshes (level 0 first), shade (or null), info, view (its index in the photographs, -1), near, card
## (its folder's materials)}; {} when it is none.
static func plant(path: String) -> Dictionary:
	_mutex.lock()
	var known: Variant = _plants.get(path)
	_mutex.unlock()
	if known != null:
		return known
	# Read outside the lock: a reading waits for the main thread, which may be asking for a plant too. Two threads reading
	# the same one keep the first's.
	var read := _read(path) if is_plant(path) else {}
	_mutex.lock()
	if not _plants.has(path):
		_plants[path] = read
	var out: Dictionary = _plants[path]
	_mutex.unlock()
	return out


## Whether the materials of [param of] (a plant) wear their pictures, which are asked for on the loader's threads the first
## time: nothing of the plant is drawn before. Main thread. [param now]: read here and at once, whatever it costs.
static func dressed(of: Dictionary, now := false) -> bool:
	var dir := str(of.path).get_base_dir()
	if of.near == null or _undressed.get(dir, [null]).is_empty():
		return true
	if not _undressed.has(dir):
		_undressed[dir] = _pictures(of.near, NEAR_PICTURES, dir) + _pictures(of.card, CARD_PICTURES, dir)
		for want: Array in _undressed[dir]:
			ResourceLoader.load_threaded_request(want[2])
	for want: Array in _undressed[dir]:
		if not now and ResourceLoader.load_threaded_get_status(want[2]) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return false
	for want: Array in _undressed[dir]:
		(want[0] as ShaderMaterial).set_shader_parameter(want[1], ResourceLoader.load_threaded_get(want[2]))
	_undressed[dir] = []
	return true


## Takes their pictures off the materials of the folder [param dir], of which nothing is drawn any more: dressed asks for them
## again. Nothing while they are still being read. Main thread.
static func undress(dir: String) -> void:
	_mutex.lock()
	var of: Dictionary = _materials.get(dir, {})
	_mutex.unlock()
	if of.get("near") == null or not (_undressed.get(dir, [null]) as Array).is_empty():
		return
	for worn: Array in [[of.near, NEAR_PICTURES], [of.card, CARD_PICTURES]]:
		for key: String in worn[1]:
			(worn[0] as ShaderMaterial).set_shader_parameter(key, null)
	_undressed.erase(dir)


static func _pictures(mat: ShaderMaterial, files: Dictionary, dir: String) -> Array:
	return files.keys().map(func(key: String) -> Array: return [mat, key, dir.path_join(files[key])]).filter(
			func(want: Array) -> bool: return ResourceLoader.exists(want[2]))


## Lets go of the plants read, with their materials and pictures: read again when named. [param left]: only those (path -> true), and
## the pictures of the folders where no other plant is left. Empty: every one. Main thread.
static func forget(left := {}) -> void:
	_mutex.lock()
	for path: String in _plants.keys():
		if left.is_empty() or left.has(path):
			_plants.erase(path)
	var lived_in := {}
	for path: String in _plants:
		if not (_plants[path] as Dictionary).is_empty():
			lived_in[path.get_base_dir()] = true
	for dir: String in _materials.keys():
		if not lived_in.has(dir):
			_materials.erase(dir)
	_mutex.unlock()
	for dir: String in _undressed.keys():
		if not lived_in.has(dir):
			_undressed.erase(dir)


## Whether the plant at [param path] stops anyone: it has a trunk (its scene's collision shape), or its .json says "solide" (roots
## one walks on); a fern, a leaf or the far carpet has none, however large.
static func stops(path: String) -> bool:
	var p := plant(path)
	return not p.is_empty() and (bool(p.info.get("tronc", false)) or walked_on(path))


## Whether the plant at [param path] is a mat of roots one walks on, however low: its .json says "solide".
static func walked_on(path: String) -> bool:
	return bool((plant(path).get("info", {}) as Dictionary).get("solide", false))


## Whether the plant at [param path] is a piece of the canopy seen from afar, not a plant of its own.
static func is_sheet(path: String) -> bool:
	return str((plant(path).get("info", {}) as Dictionary).get("etage", "")) in ["lointain", "horizon"]


static func _read(path: String) -> Dictionary:
	var info: Variant = JSON.parse_string(FileAccess.get_file_as_string(path.get_basename() + ".json"))
	var scene := load(path) as PackedScene
	if not (info is Dictionary) or not (info as Dictionary).has("etage") or scene == null:
		return {}
	var mats := _folder(path.get_base_dir())
	var root := scene.instantiate()
	var meshes: Array[Mesh] = []
	for level in 4:
		for node in root.find_children("*_LOD%d" % level, "MeshInstance3D", true, false):
			var mesh := (node as MeshInstance3D).mesh.duplicate() as ArrayMesh
			mesh.surface_set_material(0, mats.near)
			meshes.append(mesh)
	var shade: Mesh = null
	for node in root.find_children("*_OMBRE", "MeshInstance3D", true, false):
		shade = (node as MeshInstance3D).mesh.duplicate() as ArrayMesh
		shade.surface_set_material(0, mats.near)
	root.free()
	if meshes.is_empty():
		return {}
	meshes[0].set_meta(PLANT_META, path)
	return {"path": path, "meshes": meshes, "shade": shade, "info": info, "near": mats.near, "card": mats.card, "ground": mats.ground,
			"view": (mats.views.ordre as Array).find(info.nom) if info.has("vue") else -1}


## The materials the plants of one folder share, and the order of its photographs. A plant whose .json says "epars" stands
## scattered: it makes no forest (FoliageField: no shade under it, no wind held back).
static func _folder(dir: String) -> Dictionary:
	_mutex.lock()
	var known: Variant = _materials.get(dir)
	_mutex.unlock()
	if known != null:
		return known
	var views: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("jungle_vues.json")))
	if DisplayServer.get_name() == "headless":  # a server only needs the shapes
		return _keep(dir, {"near": null, "card": null, "ground": null, "views": views})
	var near := ShaderMaterial.new()
	near.shader = SHADER
	var card := ShaderMaterial.new()
	card.shader = CARD_SHADER
	card.render_priority = 1  # after the trees near and the ground, which hide most of them (FoliageField.DRAWN_NEAR)
	var frames := PackedVector4Array()
	frames.resize(16)
	for i in (views.ordre as Array).size():
		var info: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join(str(views.ordre[i]) + ".json")))
		var v: Dictionary = info.vue
		frames[i] = Vector4(v.rayon, v.rayon_h, v.centre, info.hauteur)
		card.set_shader_parameter("grid", float(v.grille))
	card.set_shader_parameter("frames", frames)
	var ground: ShaderMaterial = null
	if bool(views.get("ombre_au_sol", false)):  # its far trees throw a shadow on the ground
		ground = ShaderMaterial.new()
		ground.shader = SHADE_SHADER
		ground.render_priority = -99  # after the air (-100), before the clouds, the fog and the water (-98), which hide it
		ground.set_shader_parameter("frames", frames)
	# What a folder wants otherwise than the jungle: plants of the open have little mist, and no shade over them.
	var own: Dictionary = views.get("reglages", {})
	for key: String in own:
		near.set_shader_parameter(key, own[key])
		card.set_shader_parameter(key, own[key])
	return _keep(dir, {"near": near, "card": card, "ground": ground, "views": views})


static func _keep(dir: String, made: Dictionary) -> Dictionary:
	_mutex.lock()
	if not _materials.has(dir):
		_materials[dir] = made
	var out: Dictionary = _materials[dir]
	_mutex.unlock()
	return out
