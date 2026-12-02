class_name LdDecor
extends RefCounted
## The DECORS of the level designers' library: models of the project put down as they are, inert, to judge
## sizes against — a container, a pallet, a bed, a lamppost, a habitat. A decor is an object volume
## (LdItems.DECOR) whose item names a key of ENTRIES: the client sends the key, never a path, and the
## server takes the scene from here.
##
## The model is centred on its volume (the middle of its box) and gets one box of collision, so the
## models without collision of their own are walked on too. A decor never runs game logic: a .glb is a
## bare model, and a .tscn of the game (a building, a truck, a kiosk) is COPIED mesh by mesh off its
## SceneState (inert_copy), never instanced, so none of its scripts runs. The game's own scene is preferred
## to its bare .glb: that is where the shared materials are put on the model's meshes. A character stands in a pose
## of its animations, to judge a door, a ceiling, a counter against a person.
##
## An entry: {name (localisation key), scene, category (CATEGORIES), pose (a character's animation)}.

const _BUILDINGS := "res://assets/_universe/structures/"
const _SCENES := "res://scenes/_universe/"
const _HUMANS := "res://assets/_universe/characters/humanoids/"
const _MANNEQUIN := "res://assets/Universal Animation Library/Female Mannequin/Unreal-Godot/Mannequin_F.glb"

## The library's families of decors.
const CATEGORIES: Array[String] = ["props", "furniture", "buildings", "vehicles", "characters"]
## The animations a character's model is posed with.
const HUMAN_ANIMATIONS := "res://assets/_universe/characters/humanoids/man_ddurieux_animations.res"

const ENTRIES: Dictionary = {
	"container": {
		"name": "%%LD_DECOR_CONTAINER", "scene": _SCENES + "props/containers/container_standard_a_1200x240x240.tscn", "category": "props",
	},
	"container_benne": {
		"name": "%%LD_DECOR_CONTAINER_BENNE", "scene": _SCENES + "props/containers/container_benne_1200x240x240.tscn", "category": "props",
	},
	"container_liquid": {
		"name": "%%LD_DECOR_CONTAINER_LIQUID", "scene": _SCENES + "props/containers/container_liquid_1200x240x240.tscn", "category": "props",
	},
	"pallet_crate": {
		"name": "%%LD_DECOR_PALLET_CRATE", "scene": _SCENES + "props/containers/pallet_crate_120x80x100.tscn", "category": "props",
	},
	"pallet_plate": {
		"name": "%%LD_DECOR_PALLET_PLATE", "scene": _SCENES + "props/containers/pallet_plate_120x80x100.tscn", "category": "props",
	},
	"crate_canister": {
		"name": "%%LD_DECOR_CANISTER", "scene": _SCENES + "props/containers/crate_canister.tscn", "category": "props",
	},
	"box_4m": {
		"name": "%%LD_DECOR_BOX_4M", "scene": _SCENES + "props/containers/box_4m.tscn", "category": "props",
	},
	"pallet_transporter": {
		"name": "%%LD_DECOR_PALLET_TRANSPORTER", "scene": _SCENES + "props/handling/cargo_pallet_transporter.tscn", "category": "props",
	},
	"rocks": {
		"name": "%%LD_DECOR_ROCKS", "scene": "res://assets/_universe/environment/terrain/rocks/rocks.glb", "category": "props",
	},
	"bed": {
		"name": "%%LD_DECOR_BED", "scene": _SCENES + "props/furniture/chamber/bed.tscn", "category": "furniture",
	},
	"table_bed": {
		"name": "%%LD_DECOR_TABLE_BED", "scene": _SCENES + "props/furniture/chamber/table_bed.tscn", "category": "furniture",
	},
	"wardrobe": {
		"name": "%%LD_DECOR_WARDROBE", "scene": _SCENES + "props/furniture/chamber/wardrobe.tscn", "category": "furniture",
	},
	"shelf": {
		"name": "%%LD_DECOR_SHELF", "scene": _SCENES + "props/furniture/metal_shelf.tscn", "category": "furniture",
	},
	"sink": {
		"name": "%%LD_DECOR_SINK", "scene": _SCENES + "props/furniture/hygene/bathroom_sink.tscn", "category": "furniture",
	},
	"mirror": {
		"name": "%%LD_DECOR_MIRROR", "scene": _SCENES + "props/furniture/hygene/mirror.tscn", "category": "furniture",
	},
	"shower": {
		"name": "%%LD_DECOR_SHOWER", "scene": _SCENES + "props/furniture/hygene/shower_cabin.tscn", "category": "furniture",
	},
	"restroom": {
		"name": "%%LD_DECOR_RESTROOM", "scene": _SCENES + "props/furniture/hygene/restroom_cabin.tscn", "category": "furniture",
	},
	"lamppost": {
		"name": "%%LD_DECOR_LAMPPOST", "scene": _SCENES + "props/furniture/furn_lamppost_outdoor_3.4m.tscn", "category": "furniture",
	},
	"lamppost_small": {
		"name": "%%LD_DECOR_LAMPPOST_SMALL", "scene": _SCENES + "props/furniture/furn_lamppost_outdoor_2.2m.tscn", "category": "furniture",
	},
	"floodlight": {
		"name": "%%LD_DECOR_FLOODLIGHT", "scene": _SCENES + "props/furniture/furn_floodlight_outdoor_lg.tscn", "category": "furniture",
	},
	"led_panel": {
		"name": "%%LD_DECOR_LED_PANEL", "scene": _SCENES + "props/lighting/led_panel_1x1m.tscn", "category": "furniture",
	},
	"led_bar": {
		"name": "%%LD_DECOR_LED_BAR", "scene": _SCENES + "props/lighting/led_bar_2m.tscn", "category": "furniture",
	},
	"food_dispenser": {
		"name": "%%LD_DECOR_FOOD_DISPENSER", "scene": _SCENES + "structures/dispenser/food_dispenser.tscn", "category": "furniture",
	},
	"tool_dispenser": {
		"name": "%%LD_DECOR_TOOL_DISPENSER", "scene": _SCENES + "structures/dispenser/tool_dispenser.tscn", "category": "furniture",
	},
	"vehicle_terminal": {
		"name": "%%LD_DECOR_VEHICLE_TERMINAL", "scene": _SCENES + "structures/dispenser/vehicle_terminal.tscn", "category": "furniture",
	},
	"mission_kiosk": {
		"name": "%%LD_DECOR_MISSION_KIOSK", "scene": _SCENES + "structures/missions/mission_kiosk.tscn", "category": "furniture",
	},
	"mission_board": {
		"name": "%%LD_DECOR_MISSION_BOARD", "scene": _SCENES + "structures/missions/mission_board.tscn", "category": "furniture",
	},
	"bollards": {
		"name": "%%LD_DECOR_BOLLARDS", "scene": _SCENES + "structures/urban/streets/bollard_row_6m.tscn", "category": "furniture",
	},
	"habitat_6": {
		"name": "%%LD_DECOR_HABITAT_6", "scene": _BUILDINGS + "buildings/habitat_6x2.6.glb", "category": "buildings",
	},
	"habitat_12": {
		"name": "%%LD_DECOR_HABITAT_12", "scene": _BUILDINGS + "buildings/habitat_12x2.6.glb", "category": "buildings",
	},
	"garage": {
		"name": "%%LD_DECOR_GARAGE", "scene": _SCENES + "structures/industrial/garage.tscn", "category": "buildings",
	},
	"container_apartment": {
		"name": "%%LD_DECOR_CONTAINER_APARTMENT", "scene": _SCENES + "structures/buildings/container_apartment.tscn", "category": "buildings",
	},
	"worker_houses": {
		"name": "%%LD_DECOR_WORKER_HOUSES", "scene": _SCENES + "structures/buildings/houses/worker_houses.tscn", "category": "buildings",
	},
	"dormitory": {
		"name": "%%LD_DECOR_DORMITORY", "scene": _SCENES + "structures/buildings/houses/dormitory.tscn", "category": "buildings",
	},
	"clinic": {
		"name": "%%LD_DECOR_CLINIC", "scene": _SCENES + "structures/buildings/civic/clinic.tscn", "category": "buildings",
	},
	"guard_post": {
		"name": "%%LD_DECOR_GUARD_POST", "scene": _SCENES + "structures/buildings/civic/guard_post.tscn", "category": "buildings",
	},
	"bar": {
		"name": "%%LD_DECOR_BAR", "scene": _SCENES + "structures/buildings/commerce/bar.tscn", "category": "buildings",
	},
	"canteen": {
		"name": "%%LD_DECOR_CANTEEN", "scene": _SCENES + "structures/buildings/commerce/canteen.tscn", "category": "buildings",
	},
	"retail_shop": {
		"name": "%%LD_DECOR_RETAIL_SHOP", "scene": _SCENES + "structures/buildings/commerce/retail_shop.tscn", "category": "buildings",
	},
	"teleporter": {
		"name": "%%LD_DECOR_TELEPORTER", "scene": _SCENES + "structures/buildings/teleporter/teleporter.tscn", "category": "buildings",
	},
	"stairs_half": {
		"name": "%%LD_DECOR_STAIRS_HALF", "scene": _SCENES + "structures/buildings/walkways/stair_half_flight.tscn", "category": "buildings",
	},
	"wall_20": {
		"name": "%%LD_DECOR_WALL_20", "scene": _SCENES + "structures/urban/walls/wall_segment_20m.tscn", "category": "buildings",
	},
	"wind_turbine": {
		"name": "%%LD_DECOR_WIND_TURBINE", "scene": _SCENES + "structures/industrial/power/wind_turbine.tscn", "category": "buildings",
	},
	"truck": {
		"name": "%%LD_DECOR_TRUCK", "scene": _SCENES + "vehicles/ground/trucks/truck.tscn", "category": "vehicles",
	},
	"mini_truck": {
		"name": "%%LD_DECOR_MINI_TRUCK", "scene": _SCENES + "vehicles/ground/trucks/flatbed_small_mini_truck.tscn", "category": "vehicles",
	},
	"spaceship": {
		"name": "%%LD_DECOR_SPACESHIP", "scene": _SCENES + "vehicles/spaceship/spaceship.tscn", "category": "vehicles",
	},
	"man": {
		"name": "%%LD_DECOR_MAN", "scene": _HUMANS + "man_ddurieux.glb", "category": "characters", "pose": "Idle",
	},
	"astronaut": {
		"name": "%%LD_DECOR_ASTRONAUT", "scene": _HUMANS + "astronaut/astronaut.glb", "category": "characters",
	},
	"mannequin": {
		"name": "%%LD_DECOR_MANNEQUIN", "scene": _MANNEQUIN, "category": "characters",
	},
}

static var _boxes: Dictionary = {}
## Each decor's collision shapes, read once (shapes_of).
static var _shape_lists: Dictionary = {}


## A decor key a client sent, or "" when it is none: a key of ENTRIES, or a model of the generated list
## (LdCatalog: its res:// path is its key).
static func valid_key(value: Variant) -> String:
	var key := str(value) if value is String else ""
	return key if is_known(key) else ""


## True when [param key] is a decor: one of ENTRIES or a file of LdCatalog.
static func is_known(key: String) -> bool:
	return ENTRIES.has(key) or LdCatalog.has(key)


## Decor [param key]'s entry: {name, scene, category[, pose]} — a file of LdCatalog under its file name and
## the "files" family — or {} for none.
static func entry(key: String) -> Dictionary:
	if ENTRIES.has(key):
		return ENTRIES[key]
	if LdCatalog.has(key):
		return {"name": LdCatalog.name_of(key), "scene": key, "category": LdCatalog.CATEGORY}
	return {}


## Decor [param key]'s name as shown: its translated name, or a file's own name.
static func name_of(key: String) -> String:
	return TranslationServer.translate(str(entry(key).get("name", "")))


## The box decor [param key]'s model fills, in its own frame (measured once, then remembered); a 1 m box
## for an unknown key or a model that would not load.
static func box_of(key: String) -> AABB:
	if _boxes.has(key):
		return _boxes[key]
	var box := AABB(Vector3.ONE * -0.5, Vector3.ONE)
	var model: Node3D = _model(key)
	if model != null:
		var measured: AABB = _merged_aabb(model, Transform3D.IDENTITY)
		if measured.size.length_squared() > 0.0001:
			box = measured
		model.free()
	_boxes[key] = box
	return box


## Decor [param key]'s own collision, read off its scene (never instanced): [{shape, transform (from
## the model's origin)}] — the walls, shelves and doors the game gives it, not its triggers (an Area3D's
## shapes). Empty for a bare model (a .glb) or a scene with none.
static func shapes_of(key: String) -> Array:
	if _shape_lists.has(key):
		return _shape_lists[key]
	var out: Array = []
	var path: String = str(entry(key).get("scene", ""))
	var scene: PackedScene = load(path) as PackedScene if path.get_extension() == "tscn" else null
	if scene != null:
		var scratch := Node3D.new()
		inert_copy(scene, scratch, Transform3D.IDENTITY, 0, {}, out)
		scratch.free()
	_shape_lists[key] = out
	return out


## CLIENT and SERVER: decor [param key]'s collision under [param volume] — its scene's own shapes, moved
## as its model is (centred on the volume); one box of the volume's size when it has none. Returns the
## nodes made.
static func add_collision(volume: CollisionObject3D, key: String, size: Vector3) -> Array[Node]:
	var own: Array = shapes_of(key)
	if own.is_empty():
		return LdGeometry.add_shapes(volume, [{"kind": LdShapes.BOX, "size": size, "origin": Vector3.ZERO}])
	var made: Array[Node] = []
	var offset := Transform3D(Basis(), -box_of(key).get_center())
	for entry: Dictionary in own:
		var node := CollisionShape3D.new()
		node.shape = entry["shape"]
		node.transform = offset * (entry["transform"] as Transform3D)
		volume.add_child(node)
		made.append(node)
	return made


## The size of decor [param key]'s volume.
static func size_of(key: String) -> Vector3:
	return LdShapes.clamp_size(LdShapes.BOX, box_of(key).size)


## Decor [param key]'s model, moved so its box is centred on the origin (the volume's), or null.
static func instance(key: String) -> Node3D:
	var model: Node3D = _model(key)
	if model == null:
		return null
	model.position = -box_of(key).get_center()
	var pose: String = str(entry(key).get("pose", ""))
	if pose != "":
		_pose(model, pose)
	return model


## The category of decor [param key] (CATEGORIES).
static func category_of(key: String) -> String:
	return str(entry(key).get("category", "props"))


## The decor's model: a .glb as it is (a bare model), a .tscn as its meshes only (inert_copy).
static func _model(key: String) -> Node3D:
	if not is_known(key):
		return null
	var path: String = str(entry(key)["scene"])
	var scene: PackedScene = load(path) as PackedScene
	if scene == null:
		return null
	if path.get_extension() in ["glb", "gltf"]:
		return scene.instantiate() as Node3D
	var copy := Node3D.new()
	inert_copy(scene, copy, Transform3D.IDENTITY, 0)
	return copy


## Stand a character in the first frame of animation [param pose]: an AnimationPlayer of its own drives
## the model's skeleton once, then is stopped, so it holds the pose and costs nothing more.
static func _pose(model: Node3D, pose: String) -> void:
	var library := load(HUMAN_ANIMATIONS) as AnimationLibrary
	if library == null or not library.has_animation(pose):
		return
	var player := AnimationPlayer.new()
	player.name = "Pose"
	model.add_child(player)
	player.root_node = NodePath("..")
	player.add_animation_library(&"", library)
	player.play(pose)
	player.seek(0.0, true)
	player.pause()


## Copy the visible meshes of [param packed] (and of the scenes it instances) under [param parent], placed
## as in the scene, WITHOUT instancing it: meshes, materials and transforms are read off its SceneState,
## so none of its scripts runs. What a scene changes on the nodes of a model it instances (a material put
## on a mesh of a .glb — the usual way the shared materials reach a model) is carried down as
## [param overrides]: {path inside this scene: {property: value}}. Its decals (a logo, a marking) are
## copied too, bare like the meshes. Returns how many meshes were copied. Also draws the library's pictures.
static func inert_copy(packed: PackedScene, parent: Node3D, base: Transform3D, depth: int,
		overrides: Dictionary = {}, shapes: Variant = null, in_area: bool = false) -> int:
	if depth > 4:
		return 0
	var state: SceneState = packed.get_state()
	# This scene's own changes to nodes of the scenes it instances; what an outer scene says wins.
	var changes: Dictionary = {}
	for i in range(1, state.get_node_count()):
		if state.get_node_type(i) == &"" and state.get_node_instance(i) == null:
			changes[_path(state.get_node_path(i))] = _props(state, i)
	for key: String in overrides:
		changes[key] = (changes.get(key, {}) as Dictionary).merged(overrides[key], true)
	var xforms: Dictionary = {}  # node path -> its transform from the scene's root
	var areas: Dictionary = {}  # node path -> whether it stands in an Area3D (a door's trigger, not a wall)
	var count := 0
	for i in state.get_node_count():
		var path: String = _path(state.get_node_path(i))
		var props: Dictionary = _props(state, i)
		if changes.has(path) and i > 0:
			props.merge(changes[path], true)
		var local := Transform3D.IDENTITY
		if props.has(&"transform"):
			local = props[&"transform"]
		elif props.has(&"position"):
			local.origin = props[&"position"]
		var here := Transform3D.IDENTITY
		if i > 0:
			here = (xforms.get(_path(state.get_node_path(i, true)), Transform3D.IDENTITY) as Transform3D) * local
		xforms[path] = here
		var parent_path: String = _path(state.get_node_path(i, true)) if i > 0 else ""
		var inside: bool = bool(areas.get(parent_path, in_area)) or state.get_node_type(i) == &"Area3D"
		areas[path] = inside
		if shapes is Array and not inside and props.get(&"shape") is Shape3D and not bool(props.get(&"disabled", false)):
			(shapes as Array).append({"shape": props[&"shape"], "transform": base * here})
		if not bool(props.get(&"visible", true)):
			continue
		if state.get_node_type(i) == &"Decal":
			parent.add_child(_decal_copy(props, base * here))
		var mesh: Mesh = props.get(&"mesh") as Mesh
		if mesh != null:
			var copy := MeshInstance3D.new()
			copy.mesh = mesh
			copy.transform = base * here
			for prop: StringName in props:
				var named: String = str(prop)
				if named == "material_override" or named.begins_with("surface_material_override/"):
					copy.set(prop, props[prop])
			parent.add_child(copy)
			count += 1
		var inner: PackedScene = state.get_node_instance(i)
		if inner != null:
			var below: Dictionary = {}  # the changes aimed inside that instance, relative to it
			for key: String in changes:
				if key.begins_with(path + "/"):
					below[key.substr(path.length() + 1)] = changes[key]
			count += inert_copy(inner, parent, base * here, depth + 1, below, shapes, inside)
	return count


## A bare Decal with the [param props] a scene set on one (texture, size, tint, fade…), at [param at]; its
## script and its own placement left out.
static func _decal_copy(props: Dictionary, at: Transform3D) -> Decal:
	var decal := Decal.new()
	for prop: StringName in props:
		if not prop in [&"script", &"transform", &"position", &"rotation", &"rotation_degrees", &"quaternion",
				&"scale", &"basis"]:
			decal.set(prop, props[prop])
	decal.transform = at
	return decal


## A node path of a SceneState as a plain relative path: "." for the root, "a/b" below it.
static func _path(path: NodePath) -> String:
	var s: String = str(path)
	return s.substr(2) if s.begins_with("./") else s


## The properties a SceneState sets on node [param i].
static func _props(state: SceneState, i: int) -> Dictionary:
	var out: Dictionary = {}
	for j in state.get_node_property_count(i):
		out[state.get_node_property_name(i, j)] = state.get_node_property_value(i, j)
	return out


## The box of every mesh under [param node], in the frame [param frame] says [param node] is in.
static func _merged_aabb(node: Node, frame: Transform3D) -> AABB:
	var here: Transform3D = frame * (node as Node3D).transform if node is Node3D else frame
	var box := AABB()
	var first := true
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		box = here * (node as MeshInstance3D).mesh.get_aabb()
		first = false
	for child in node.get_children():
		var sub: AABB = _merged_aabb(child, here)
		if sub.size.length_squared() <= 0.0:
			continue
		box = sub if first else box.merge(sub)
		first = false
	return box
