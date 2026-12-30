extends RefCounted
## Between a planet's terrain and its grass: PlanetTerrain calls follow every frame; the first time the camera is near a planet
## one of whose biomes wears grass (NovaSchema.GRASS, set per kind of zone in the Nova dock), it hangs a GrassField under the
## chunks, and keeps it told of the wind, the sun and who walks there. Client only. Loaded by path.

const Species := preload("res://scenes/planet/nova/grass/grass_species.gd")
const Massif := preload("res://scenes/planet/nova/grass/grass_massif.gd")
const FIELD := "res://scenes/planet/nova/grass/grass_field.gd"
## With the editor's dock on the line, the settings are read again this often (ms).
const LIVE_EVERY_MS := 700
## How far a walker parts the grass (m), and from how far one is looked for.
const WALKER_M := 0.55
const WALKERS_NEAR_M := 40.0
## The ground's own colour, the map's, comes back between these distances (m), beyond the meadow's (grass_floor.gdshaderinc).
const FLOOR_BACK_M := Vector2(2500.0, 12000.0)

var _field: Node3D = null
var _body: NovaBody = null
var _worn: Dictionary = {}
var _read_msec := -100000
var _sun_msec := -100000
var _range := 1.0


## [param terrain]: the parent of the chunks; [param chunks]: chunk key -> {nside, ipix, center, mesh_instance...}; [param eye]:
## the camera, in the planet's frame.
func follow(terrain: Node3D, data: PlanetData, chunks: Dictionary, eye: Vector3) -> void:
	var now := Time.get_ticks_msec()
	if data.nova != _body or (EngineDebugger.is_active() and now - _read_msec > LIVE_EVERY_MS):
		_read(data.nova)
	if _worn.is_empty():
		return
	if not is_instance_valid(_field):
		if Engine.is_editor_hint() or not _can_draw():
			return
		_field = (load(FIELD) as GDScript).new()
		_range = 1.0
		_field.name = "GrassField"
		_field.chunks_of = func() -> Array: return chunks.values() + Massif.tiles_of(terrain)
		_field.cover_of = Massif.over_chunk.bind(data)
		_field.shore_of = data.shore_distance_sampler()
		_field.set_species(_worn)
		terrain.add_child(_field)
	_field.radius = data.radius
	_field.sea_m = data.sea_level()
	_field.wind = CloudSky.wind
	_field.walkers = _who_walks(terrain, eye)
	if now - _sun_msec > DayLight.SUN_EVERY_MS:
		_sun_msec = now
		_field.sun = DayLight.brightest_sun(terrain)
		if _body.material != null and _field.sun != null:
			Massif.tell_shaders(terrain, _body.material, _field.sun.global_basis.z.normalized())
		var asked := DrawRange.multiplier("foliage_distance")
		if asked != _range:
			_range = asked
			_field.set_range(asked)


## Whether these blades stand in for the meadow's scattered stalks (MeadowSteppeMeadowSpawner) on this body: one or the other.
func replaces_meadow(data: PlanetData) -> bool:
	if data.nova == null or not _can_draw():
		return false
	if data.nova != _body:
		_read(data.nova)
	for v: Dictionary in data.nova.variants:
		if _worn.has(int(v.id)) and str(v.biome_type) == MeadowSteppeMeadowTerrain.BIOME_TYPE:
			return true
	return false


func _read(body: NovaBody) -> void:
	_read_msec = Time.get_ticks_msec()
	var worn := species_of_body(body) if body != null else {}
	var changed := body != _body or worn.hash() != _worn.hash()
	_body = body
	_worn = worn
	if changed:
		lay_floor(true)
		if is_instance_valid(_field):
			_field.set_species(_worn)


## Tells the ground's shader what each kind of zone wears (grass_floor.gdshaderinc); [param on] false: nothing.
func lay_floor(on: bool) -> void:
	if _body == null or _body.material == null:
		return
	if _worn.is_empty() or not on:
		_body.material.set_shader_parameter("grass_floor_m", Vector3.ZERO)
		return
	var img := Image.create_empty(256, 2, false, Image.FORMAT_RGBAF)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var patch := 0.0
	for id: int in _worn:
		var s: Dictionary = _worn[id]
		if s.shore_min > 0.0 or s.shore_max > 0.0:
			continue  # a dune's: the sand shows between its tufts, and goes on without them
		var both: Array[Color] = Species.from_afar(s)
		img.set_pixel(id, 0, both[0])
		img.set_pixel(id, 1, both[1])
		patch = maxf(patch, float(s.patch_m))
	_body.material.set_shader_parameter("grass_floor", ImageTexture.create_from_image(img))
	_body.material.set_shader_parameter("grass_floor_m", Vector3(patch * 2.0, FLOOR_BACK_M.x, FLOOR_BACK_M.y))


static func _can_draw() -> bool:
	return DisplayServer.get_name() != "headless" and RenderingServer.get_rendering_device() != null


## {variant id: species} of the kinds of zone that wear grass.
static func species_of_body(body: NovaBody) -> Dictionary:
	var out := {}
	for v: Dictionary in body.variants:
		if bool(body.resolve(v.id, "grass/enabled")):
			var read := {}
			for f: Array in NovaSchema.GRASS:
				read[f[0]] = body.resolve(v.id, f[0])
			out[int(v.id)] = Species.from_settings(read)
			out[int(v.id)].clear = NovaScatter.clumps_of(body, v, int(read["grass/clear_of"]))
	return out


## The players near the camera: [feet in the planet's frame, how far they part the grass].
static func _who_walks(terrain: Node3D, eye: Vector3) -> Array:
	var out: Array = []
	for who in terrain.get_tree().get_nodes_in_group(&"player"):
		if who is Node3D and out.size() < 8:
			var at := terrain.to_local((who as Node3D).global_position)
			if at.distance_to(eye) < WALKERS_NEAR_M:
				out.append([at, WALKER_M])
	return out
