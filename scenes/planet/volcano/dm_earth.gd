extends RefCounted
## The Earth-like massifs (Tarsis 4): a Dying Mountain massif (mountain_range record, `relief` = "dying_mountain") whose
## record also names a kind of Earth mountain (`dm_kind`, e.g. "alpine"). Its shape is a relief carved beforehand by water
## and ice (DmMassifShape.SetEarth); its look, dm_earth.gdshader. A massif without `dm_kind` is untouched.

## `relief` of a mountain_range record whose noise gives way to a carved plain (DmPlain): `dm_kind` names its valleys, `dm_lon`
## and `dm_lat` the centre of its region, `dm_hill_m` the height (m) of its rocky hills. `amplitude_m`: valley floor to back.
const RELIEF_PLAIN := "plain"
const DIR := "res://assets/_universe/environment/terrain/dm_earth/"
const TEX := "res://assets/_universe/environment/terrain/"
const SHADER := "res://scenes/planet/volcano/dm_earth.gdshader"
## The shader's images: those of every kind, then those carved for each.
const IMAGES := {
	"t_rock": TEX + "dm_rock_scans.png", "t_noise": TEX + "dm_rock_noise3d.png", "t_blocks": TEX + "dm_rock_blocks3d.png",
	"t_block_id": TEX + "dm_rock_blocks3d_id.png", "t_grass": TEX + "grass_ground_albedo.png",
	"t_gravel": TEX + "path_grass_albedo.png", "t_pebbles": TEX + "riverbed_pebbles_albedo.jpg",
}
const CARVED := {
	"t_relief_normal": DIR + "{kind}_normal.res", "t_relief_mask": DIR + "{kind}_mask.res", "t_relief_height": DIR + "{kind}_height.res",
}
## The rock of a massif, one set of its kind drawn per massif: [dark, grey, pale, rust, share of rust].
const ROCKS := {
	"alpine": [
		[Color(0.24, 0.24, 0.25), Color(0.385, 0.38, 0.375), Color(0.53, 0.52, 0.50), Color(0.46, 0.36, 0.28), 0.30],  # granite
		[Color(0.225, 0.22, 0.215), Color(0.36, 0.345, 0.33), Color(0.51, 0.485, 0.45), Color(0.45, 0.33, 0.245), 0.45],  # gneiss
		[Color(0.21, 0.22, 0.235), Color(0.335, 0.345, 0.355), Color(0.47, 0.475, 0.47), Color(0.41, 0.355, 0.30), 0.20],  # schist
	],
	"granite": [
		[Color(0.27, 0.26, 0.255), Color(0.44, 0.42, 0.40), Color(0.60, 0.57, 0.53), Color(0.50, 0.38, 0.28), 0.40],
		[Color(0.25, 0.235, 0.23), Color(0.42, 0.385, 0.36), Color(0.57, 0.52, 0.475), Color(0.50, 0.345, 0.25), 0.55],
	],
	"limestone": [
		[Color(0.36, 0.35, 0.33), Color(0.55, 0.535, 0.50), Color(0.70, 0.675, 0.625), Color(0.60, 0.47, 0.34), 0.30],
		[Color(0.33, 0.33, 0.325), Color(0.51, 0.505, 0.485), Color(0.66, 0.645, 0.61), Color(0.57, 0.48, 0.37), 0.20],
	],
	"old": [
		[Color(0.23, 0.225, 0.22), Color(0.36, 0.35, 0.335), Color(0.49, 0.47, 0.44), Color(0.42, 0.33, 0.25), 0.35],
	],
	"dry": [
		[Color(0.25, 0.175, 0.13), Color(0.42, 0.31, 0.225), Color(0.58, 0.465, 0.345), Color(0.47, 0.265, 0.165), 0.50],
		[Color(0.23, 0.195, 0.165), Color(0.385, 0.33, 0.27), Color(0.55, 0.485, 0.395), Color(0.44, 0.30, 0.20), 0.40],
	],
	"mesa": [
		[Color(0.27, 0.14, 0.095), Color(0.46, 0.25, 0.155), Color(0.64, 0.44, 0.305), Color(0.50, 0.225, 0.12), 0.40],
		[Color(0.29, 0.175, 0.12), Color(0.485, 0.31, 0.205), Color(0.67, 0.505, 0.36), Color(0.52, 0.275, 0.155), 0.40],
	],
	"shield": [
		[Color(0.165, 0.155, 0.145), Color(0.255, 0.24, 0.22), Color(0.35, 0.325, 0.295), Color(0.38, 0.245, 0.165), 0.50],
	],
	"cockpit": [
		[Color(0.30, 0.295, 0.27), Color(0.47, 0.46, 0.425), Color(0.62, 0.605, 0.555), Color(0.55, 0.42, 0.27), 0.30],
	],
	"karst": [
		[Color(0.20, 0.20, 0.19), Color(0.37, 0.365, 0.34), Color(0.55, 0.54, 0.50), Color(0.43, 0.34, 0.24), 0.25],
	],
}
## What else sets a kind apart, over the shader's own values (an alpine massif's).
const LOOKS := {
	"limestone": {"layers": Vector2(0.30, 42.0), "stone": Color(0.56, 0.545, 0.51)},
	"dry": {"layers": Vector2(0.40, 60.0), "stone": Color(0.46, 0.365, 0.265), "silt": Color(0.50, 0.42, 0.32), "flow": 0.0},
	"mesa": {"layers": Vector2(0.72, 36.0), "stone": Color(0.50, 0.315, 0.20), "silt": Color(0.55, 0.40, 0.28), "flow": 0.0},
	"shield": {"cling": 1.0, "stone": Color(0.31, 0.26, 0.215), "meadow": Color(0.25, 0.36, 0.14), "heath": Color(0.18, 0.285, 0.115),
			"bounce": Vector3(0.14, 0.17, 0.18)},
	"cockpit": {"cling": 1.0, "meadow": Color(0.20, 0.29, 0.11), "heath": Color(0.13, 0.21, 0.08), "bounce": Vector3(0.10, 0.12, 0.13)},
	"karst": {"cling": 0.65, "meadow": Color(0.235, 0.33, 0.13), "heath": Color(0.16, 0.25, 0.10), "bounce": Vector3(0.10, 0.12, 0.13)},
}
## The shader's names for the parts of a rock of ROCKS.
const ROCK_PARTS: Array[StringName] = [&"rock_dark", &"rock_grey", &"rock_pale", &"rock_rust", &"rust_share"]
const FINE_MESH := preload("res://scenes/planet/volcano/dm_fine_mesh.gd")


## Gives the DmMassifNative [param massif] the shape of its [param kind] of mountain. Any thread; the relief's file is read
## once a kind. False, and the massif keeps its own shape, for a kind that is not known.
static func shape(massif: RefCounted, kind: String) -> bool:
	if massif.SetEarth(kind, null):
		return true
	var relief := _relief(kind)
	return relief != null and massif.SetEarth(kind, relief)


## Gives the MountainZoneNative [param zone] of the record [param z] (relief = RELIEF_PLAIN) its carved ground. Any thread.
## False, and the zone keeps its noise, when the record names no known relief.
static func plain(zone: RefCounted, z: Dictionary) -> bool:
	var kind := str(z.get("dm_kind", ""))
	var centre := HEALPix.lonlat2vec(float(z.get("dm_lon", 0.0)), float(z.get("dm_lat", 0.0)))
	var hill := float(z.get("dm_hill_m", 0.0))
	if zone.SetPlain(kind, null, centre, hill):
		return true
	var relief := _relief(kind)
	return relief != null and zone.SetPlain(kind, relief, centre, hill)


static func _relief(kind: String) -> Image:
	var path := DIR + kind + "_relief.res"
	if not ResourceLoader.exists(path):
		push_warning("[DmEarth] no carved relief '%s'" % kind)
		return null
	return load(path)


## What the drawing needs of a massif's record [param z]: its kind and the altitudes (m) of its snow and of its trees.
static func look(z: Dictionary) -> Dictionary:
	return {"kind": str(z.get("dm_kind", "")), "snow_m": float(z.get("dm_snow_m", 3000.0)), "tree_m": float(z.get("dm_tree_m", 2100.0))}


## Starts reading, on the loading threads, what material() of the look [param prm] draws with: read in one go when the massif
## comes into range, its images held the frame for 90 ms. Main thread. Gives {path: null}, for warmed().
static func warm(prm: Dictionary) -> Dictionary:
	var out := {}
	for path: String in [SHADER] + IMAGES.values() + CARVED.values():
		path = path.replace("{kind}", str(prm.kind))
		ResourceLoader.load_threaded_request(path)
		out[path] = null
	return out


## Whether all that [param files] (warm()) names has been read; it holds them from then on. Main thread, never waits.
static func warmed(files: Dictionary) -> bool:
	for path: String in files:
		if files[path] == null:
			if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				return false
			files[path] = ResourceLoader.load_threaded_get(path)
			if files[path] == null:
				files[path] = path  # unreadable: said once by the loader, and the massif is drawn without it
	return true


## The material of a massif in the plane (east, up, north) of a body of [param radius] (m). [param look_seed]: its record's
## seed; [param prm]: look() of its record; [param massif]: its DmMassifNative, for the window of the relief it reads.
static func material(east: Vector3, up: Vector3, north: Vector3, radius: float, massif: RefCounted, look_seed: int,
		prm: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(SHADER)
	for image: String in IMAGES:
		m.set_shader_parameter(image, load(IMAGES[image]))
	for image: String in CARVED:
		m.set_shader_parameter(image, load(CARVED[image].replace("{kind}", str(prm.kind))))
	var w: Vector4 = massif.Window()
	var side: float = massif.ReliefSide()
	m.set_shader_parameter("window", Vector4(w.x / side, w.y / side, w.z, w.w))
	m.set_shader_parameter("relief_side", side)
	m.set_shader_parameter("tall", float(massif.Tall()))
	m.set_shader_parameter("planet_radius", radius)
	m.set_shader_parameter("snow_m", float(prm.snow_m))
	m.set_shader_parameter("tree_m", float(prm.tree_m))
	m.set_shader_parameter("sun_south", 1.0 if up.y >= 0.0 else -1.0)
	m.set_shader_parameter("monde_vers_site", Transform3D(Basis(east, up, -north).transposed(), Vector3.ZERO))
	m.set_shader_parameter("joints", Basis(Vector3.RIGHT, 0.12 + 0.3 * FINE_MESH._look_draw(look_seed, 5))
			* Basis(Vector3.UP, TAU * FINE_MESH._look_draw(look_seed, 4)))
	m.set_shader_parameter("massif_offset", Vector3(FINE_MESH._look_draw(look_seed, 1), FINE_MESH._look_draw(look_seed, 2),
			FINE_MESH._look_draw(look_seed, 3)))
	var own: Dictionary = LOOKS.get(prm.kind, {})
	for what: String in own:
		m.set_shader_parameter(what, own[what])
	var rock := _rock(str(prm.kind), look_seed)
	for i in 5:
		m.set_shader_parameter(ROCK_PARTS[i], rock[i])
	return m


## The rock of the massif of that kind and seed, one of ROCKS.
static func _rock(kind: String, look_seed: int) -> Array:
	var rocks: Array = ROCKS.get(kind, ROCKS.alpine)
	return rocks[int(FINE_MESH._look_draw(look_seed, 0) * rocks.size())]


## The blocks [param piece] fell from the massif of record seed [param look_seed] and look() [param prm]: they are its rock
## (scree_rock.gdshader), overgrown where its slopes are.
static func dress(piece: GeometryInstance3D, prm: Dictionary, look_seed: int) -> void:
	var rock := _rock(str(prm.kind), look_seed)
	for i in 4:
		var c: Color = (rock[i] as Color).srgb_to_linear()
		piece.set_instance_shader_parameter(ROCK_PARTS[i], Vector3(c.r, c.g, c.b))
	var own: Dictionary = LOOKS.get(prm.kind, {})
	var moss: Color = (own.get("heath", Color.BLACK) as Color).srgb_to_linear()
	piece.set_instance_shader_parameter("growth", Vector4(moss.r, moss.g, moss.b, float(own.get("cling", 0.0))))
	piece.set_instance_shader_parameter("rust_beds", Vector2(float(rock[4]), (own.get("layers", Vector2.ZERO) as Vector2).x))
