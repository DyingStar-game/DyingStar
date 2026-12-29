class_name PlanetSea
extends RefCounted
## The level sea of a PlanetTerrain (PlanetData.sea_surface), on a client: each chunk's water in a node of its own, its
## material near or far by its distance, Nova's settings, the wind, the waves (SeaWaveDriver) and the rivers that come
## down to it (RiverWater). See docs/SEA.md.

const GlobalsDefs := preload("res://scenes/globals/globals.gd")
## The instance uniforms a chunk's sea reads (terrain_far_light.gdshaderinc), copied from the chunk to its sea.
const INSTANCE_PARAMS: Array[String] = ["chunk_origin_mod", "chunk_center_local", "star_dir_world",
		"far_air_scattering", "far_air_absorption", "lod_morph", "lod_morph_edges"]
## Seconds the sea's materials are animated by (their "sea_time" uniform), wrapped every TIME_PERIOD s: the
## shader's own TIME wraps at the project's time rollover (an hour), and a float32 clock coarsens past a day.
const TIME_PERIOD := 65536.0
## The sea's optics when Nova says nothing (sea_common.gdshaderinc's defaults: clear ocean water).
const DEFAULT_ABSORPTION := Vector3(0.35, 0.06, 0.015)
const DEFAULT_BACKSCATTER := 0.003
## Seconds between two looks at the wind over the sea, and between two sortings of the chunks' seas into near and far.
const WIND_PERIOD_S := 1.0
const BAND_PERIOD_S := 0.25
## A chunk's sea goes far when its nearest point is past the far distance times (1 + this), near again under
## (1 - this): no flicker on the line.
const BAND_HYSTERESIS := 0.05

## What drives the waves; null once the terrain has left the tree.
var waves: SeaWaveDriver

var _wind_due := 0.0
var _band_due := 0.0
## Where a chunk's sea turns from the near material to the far one (m from the camera; Nova body/sea_far_distance_m,
## 0 = only on the celestial layer).
var _far_distance := 0.0
## The wind over the sea, its speed (m/s) and planet-local unit direction, from _update_wind.
var _wind_speed := 7.0
var _wind_dir := Vector3.ZERO
## The relief under the weather where the sea's wind is asked next and the open water there, read by a worker first
## (ClimateWeather.read_ahead, SeaState.fetch_of): its task (-1: none). In flight each second asks a new place: read by
## the frame itself, one frame a second took 24 ms more.
var _wind_task := -1
## The stretch of sea under the camera the wind is asked for (SeaState.cell_of), and the moment (SeaState.slot_of).
var _cell := -1
var _slot := -1
## The rivers' water, once the camera has been near a body that has some.
var _river_water: Node3D
var _terrain: PlanetTerrain
var _data: PlanetData:
	get:
		return _terrain.planet_data


func _init(terrain: PlanetTerrain) -> void:
	_terrain = terrain


## Lets go of the waves and of the wind's reading: the terrain leaves the tree.
func shutdown() -> void:
	if waves != null:
		waves.shutdown()
		waves = null
	if _wind_task >= 0:
		PerfTasks.wait(_wind_task, "sea:wind")
		_wind_task = -1


## The star has moved in the sky of the planet: [param dir] is its world direction.
func set_star(dir: Vector3) -> void:
	if is_instance_valid(_river_water):
		_river_water.set_star(dir)


func _camera() -> Camera3D:
	return _terrain.get_viewport().get_camera_3d() if _terrain.is_inside_tree() else null


## Where [param camera] stands in the planet's frame (m from its centre).
func _local_eye(camera: Camera3D) -> Vector3:
	return _terrain.global_transform.basis.inverse() * (camera.global_position - _terrain.global_position)


## The level sea of [param mi]'s chunk, drawn by a MeshInstance3D of its own under it (split_from), or null.
static func of_chunk(mi: MeshInstance3D) -> MeshInstance3D:
	if not is_instance_valid(mi) or not mi.has_meta(&"sea"):
		return null
	var sea: Variant = mi.get_meta(&"sea")
	return sea as MeshInstance3D if is_instance_valid(sea) and sea is MeshInstance3D else null


## The level sea of a chunk mesh (PlanetChunk.SEA_SURFACE) moved to a MeshInstance3D of its own under [param mi]
## (meta "sea" on mi, info["sea_mi"]), like the roads (after the cache write: the cached mesh keeps the surface).
## It casts NO shadow: water lets the sun through, and as a surface of the chunk it was drawn in every shadow
## cascade, which doubled the chunks' draw calls at the beach (1020 -> 1993, ocean step 1); and it takes its own
## material, near or far by its distance (_update_bands). The worker's copy (meta PlanetChunk.SEA_MESH_META)
## saves reading the surface back; a mesh of an older cache file is read back.
func split_from(info: Dictionary, mi: MeshInstance3D, mesh: ArrayMesh) -> void:
	if _data == null or not _data.sea_surface or mesh == null:
		return
	var s := -1
	for k in mesh.get_surface_count():
		if mesh.surface_get_name(k) == PlanetChunk.SEA_SURFACE:
			s = k
	var sea_mesh: ArrayMesh = null
	if mesh.has_meta(PlanetChunk.SEA_MESH_META):
		sea_mesh = mesh.get_meta(PlanetChunk.SEA_MESH_META) as ArrayMesh
		mesh.remove_meta(PlanetChunk.SEA_MESH_META)
	if s < 0:
		return
	if sea_mesh == null:
		sea_mesh = ArrayMesh.new()
		sea_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(s), [], {},
				PlanetChunk.sea_surface_flags(mesh.surface_get_format(s)))
		sea_mesh.surface_set_name(0, PlanetChunk.SEA_SURFACE)
	mesh.surface_remove(s)
	var sea := MeshInstance3D.new()
	sea.name = String(info.key) + "_sea"
	sea.mesh = sea_mesh
	sea.layers = mi.layers
	sea.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for param: String in INSTANCE_PARAMS:
		var value: Variant = mi.get_instance_shader_parameter(param)
		if value != null:
			sea.set_instance_shader_parameter(param, value)
	mi.add_child(sea)
	mi.set_meta(&"sea", sea)
	info["sea_mi"] = sea
	info["sea_far"] = _far_for(info, bool(info.get("sea_far", false)))
	dress(mi, _terrain._chunks_on_celestial or bool(info["sea_far"]))


## The level sea of [param mi]'s chunk in the material of the moment, near or from afar ([param far]); on the
## ground, the water's optics when that material leaves them to it (technique B, sea_coverage: instance uniform
## sea_bed_optics of terrain_biome), none otherwise.
func dress(mi: MeshInstance3D, far: bool) -> void:
	if _data == null or not _data.sea_surface or not is_instance_valid(mi):
		return
	var sea := of_chunk(mi)
	if sea == null:
		return
	sea.material_override = _data.sea_surface_material(far)
	sea.layers = mi.layers
	# From the NEAR material, on far chunks too: their skirts hang under the near chunks' water, and seen through
	# it untinted they drew bright lines along the near / far line (technique B, 10 km, 2026-11-23). Under the
	# opaque far sea the tint is not seen.
	mi.set_instance_shader_parameter(&"sea_bed_optics", _bed_optics(_data.sea_surface_material(false)))


## What the ground under [param mat] must do of the water (terrain_biome's sea_bed_optics): the absorption and
## backscattering of a material whose shader says SEA_GROUND_ABSORBS; (0, 0, 0, -1) for one that says
## SEA_GROUND_MATTE (technique A: it draws the water over the bed's picture itself, the bed only loses its air-side
## gloss under water); zero for every other.
static func _bed_optics(mat: Material) -> Vector4:
	var sm := mat as ShaderMaterial
	if sm != null and sm.shader != null and sm.shader.code.contains("SEA_GROUND_MATTE"):
		return Vector4(0.0, 0.0, 0.0, -1.0)
	if sm == null or sm.shader == null or not sm.shader.code.contains("SEA_GROUND_ABSORBS"):
		return Vector4.ZERO
	var a: Variant = sm.get_shader_parameter(&"absorption_per_m")
	var b: Variant = sm.get_shader_parameter(&"backscatter_per_m")
	var ab: Vector3 = a if a is Vector3 else DEFAULT_ABSORPTION
	return Vector4(ab.x, ab.y, ab.z, float(b) if b != null else DEFAULT_BACKSCATTER)


## The level sea's material again on every chunk shown, after Nova's body/sea_* settings changed (NovaLink): the
## test bench swaps the water technique without rebuilding a chunk.
func refresh_material() -> void:
	if _data == null or not _data.sea_surface:
		return
	if _data.nova_relief != null:
		_data.sea_material_path_override = _data.nova_relief.sea_material_path()
		_data.sea_material_far_path_override = _data.nova_relief.sea_material_path(true)
	read_settings()
	for key: String in _terrain._active_chunks:
		var info: Dictionary = _terrain._active_chunks[key]
		var mi = info.get("mesh_instance")
		if mi is MeshInstance3D and is_instance_valid(mi):
			info["sea_far"] = _far_for(info, bool(info.get("sea_far", false)))
			dress(mi, _terrain._chunks_on_celestial or bool(info["sea_far"]))


## Nova's sea settings onto the sea's materials (near and far: they share sea_common's uniforms), and the far
## distance. The materials are the loaded resources, shared by every chunk: one write each.
func read_settings() -> void:
	var nova: NovaBody = _data.nova_relief
	var absorption := DEFAULT_ABSORPTION
	var backscatter := DEFAULT_BACKSCATTER
	_far_distance = 0.0
	if nova != null:
		absorption = Vector3(float(nova.resolve(1, "body/sea_absorption_r")), float(nova.resolve(1, "body/sea_absorption_g")),
				float(nova.resolve(1, "body/sea_absorption_b")))
		backscatter = float(nova.resolve(1, "body/sea_backscatter_m"))
		_far_distance = float(nova.resolve(1, "body/sea_far_distance_m"))
	for far: bool in [false, true]:
		var mat := _data.sea_surface_material(far) as ShaderMaterial
		if mat == null:
			continue
		mat.set_shader_parameter(&"absorption_per_m", absorption)
		mat.set_shader_parameter(&"backscatter_per_m", backscatter)
		mat.set_shader_parameter(&"sea_far_distance_m", _far_distance)
		# The sea mirrors the atmosphere's sky (sea_common), and a transparent technique adds the aerial pass's air
		# itself: both read the aerial pass's uniforms. Only those its shader declares are handed over.
		AtmosphereRenderer.share_aerial(mat)
	_wind_due = 0.0
	if waves == null:
		waves = SeaWaveDriver.new(_terrain, _data)
	waves.read_settings(nova)


## Is the sea of the chunk [param info] past the far distance (its nearest point, from the camera), given it was
## ([param was])?
func _far_for(info: Dictionary, was: bool) -> bool:
	if _far_distance <= 0.0 or _data == null:
		return false
	return far_band(_terrain._last_local_cam.distance_to(info.center),
			HEALPix.pixel_side_length(int(info.get("nside", 1)), _data.radius) * 0.75, _far_distance, was)


## The near / far choice of a chunk's sea: [param center_dist] from the camera to the chunk's centre,
## [param half_size] its half diagonal, [param far_distance] the line, [param was] the last choice (hysteresis).
static func far_band(center_dist: float, half_size: float, far_distance: float, was: bool) -> bool:
	if far_distance <= 0.0:
		return false
	var nearest := center_dist - half_size
	return nearest > far_distance * ((1.0 - BAND_HYSTERESIS) if was else (1.0 + BAND_HYSTERESIS))


## Every chunk's sea in the material of its distance band: re-dressed when its band changes.
func _update_bands() -> void:
	if _terrain._chunks_on_celestial:
		return
	for key: String in _terrain._active_chunks:
		var info: Dictionary = _terrain._active_chunks[key]
		if not info.has("sea_mi"):
			continue
		var was := bool(info.get("sea_far", false))
		var far := _far_for(info, was)
		if far != was:
			info["sea_far"] = far
			dress(info.get("mesh_instance"), far)


## Asks the wind over the camera's stretch of sea: at once where the weather answers at once, after a worker has read
## the relief there otherwise.
func _ask_wind() -> void:
	var camera := _camera()
	var planet := Planet.of(_terrain)
	if camera == null or planet == null:
		_update_wind()
		return
	var at := planet.to_local(camera.global_position)
	var cell := SeaState.cell_of(at)
	var slot := SeaState.slot_of(Globals.reference_time())
	if cell == _cell and slot == _slot:
		return
	_cell = cell
	_slot = slot
	var source := planet.current_weather_source() as ClimateWeather
	var profile := _data.atmosphere_profile
	if source == null or profile == null or planet.elevation_of(camera.global_position) > profile.atmosphere_top:
		_update_wind()
		return
	var middle := SeaState.middle_of(cell)
	var lonlat := HEALPix.vec2lonlat(middle)
	var axes := Planet.local_axes(middle)
	var wind := Vector2(_wind_dir.dot(axes[0]), _wind_dir.dot(axes[1])) * _wind_speed
	var data := _data
	var low := _over_sea(at) < SeaNearPatch.MAX_ALTITUDE_M
	_wind_task = PerfTasks.add_task("sea:wind", func() -> void:
		source.read_ahead(data, lonlat.x, lonlat.y, wind)
		if low:
			SeaState.fetch_of(data, cell, INF), false, "sea wind's relief")


## How high (m) over the sea's level the planet-frame point [param at] is.
func _over_sea(at: Vector3) -> float:
	return at.length() - _data.radius - _data.sea_level()


## The wind over the camera's stretch of sea (the weather's, or Nova's body/sea_wind_mps when set), rounded (SeaState), onto the sea's
## materials: it roughens the water (sea_common, Cox-Munk).
func _update_wind() -> void:
	var camera := _camera()
	var planet := Planet.of(_terrain)
	var wind := Vector3.RIGHT * 0.01
	if camera != null and planet != null and _cell >= 0:
		wind = SeaState.wind_of(planet, _cell)
	_wind_speed = wind.length()
	_wind_dir = wind.normalized()
	if waves != null:
		waves.cell = _cell if camera != null and _over_sea(_terrain.to_local(camera.global_position)) < SeaNearPatch.MAX_ALTITUDE_M else -1
	var dir := (_terrain.global_basis * _wind_dir).normalized()
	for far: bool in [false, true]:
		var mat := _data.sea_surface_material(far) as ShaderMaterial
		if mat != null:
			mat.set_shader_parameter(&"sea_wind", Vector4(dir.x, dir.y, dir.z, _wind_speed))


## Every frame (PlanetTerrain._process): the clock, the wind, the near and far seas, the rivers, the waves.
func update(delta: float) -> void:
	if _data == null or not _data.sea_surface:
		return
	var t := fmod(Time.get_ticks_usec() / 1.0e6, TIME_PERIOD)
	for far: bool in [false, true]:
		var mat := _data.sea_surface_material(far) as ShaderMaterial
		if mat != null:
			mat.set_shader_parameter("sea_time", t)
	_wind_due -= delta
	if _wind_task >= 0:
		if WorkerThreadPool.is_task_completed(_wind_task):
			PerfTasks.wait(_wind_task, "sea:wind")
			_wind_task = -1
			_update_wind()
	elif _wind_due <= 0.0:
		_wind_due = WIND_PERIOD_S
		_ask_wind()
	_band_due -= delta
	if _band_due <= 0.0:
		_band_due = BAND_PERIOD_S
		_update_bands()
	var camera := _camera()
	if camera != null and _data.has_rivers():
		_follow_rivers(camera, t)
	if waves != null and camera != null and _wind_dir != Vector3.ZERO:
		var layer: int = GlobalsDefs.RENDER_MASK_CELESTIAL if _terrain._chunks_on_celestial else GlobalsDefs.RENDER_MASK_LOCAL
		waves.update(_local_eye(camera), _wind_speed, _wind_dir, _data.sea_surface_material(false), _data.sea_surface_material(true),
				layer, _terrain._chunks_node)


## The rivers' water (RiverWater), hung under the chunks at the first river.
func _follow_rivers(camera: Camera3D, time_s: float) -> void:
	if not is_instance_valid(_river_water):
		_river_water = (load("res://scenes/planet/rivers/river_water.gd") as GDScript).new()
		_river_water.name = "RiverWater"
		_terrain.add_child(_river_water)
		_river_water.chunks = _terrain._chunks_node
		_river_water.setup(_data)
	_river_water.follow(_local_eye(camera), time_s, _wind_dir, _wind_speed, _terrain._chunks_on_celestial,
			_data.sea_surface_material(false) as ShaderMaterial, _data.sea_surface_material(true) as ShaderMaterial)
