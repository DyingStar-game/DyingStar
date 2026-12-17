extends Node3D
## Dying Cliffs: where the ground of a rock plateau turns to slabs near a shore cliff (Nova ground/shore_slab_*). A
## map around the viewer of how far inland of the nearest lip each point is (ShoreCliffNative.BandMap), handed to the
## body's Nova material (shore_band_* uniforms): the ground shader draws the slabs within shore_band_full_m of the lip
## and fades them out by shore_band_fade_m, along a broken edge. Made on a worker, again once the viewer has moved
## RECENTRE_M from its centre. A child of the terrain's chunks node: its local frame is the body's.

## Grid side (texels) and pitch (m): 12.8 km across, the slabs being drawn up to 6 km from the camera.
const SIZE := 256
const PITCH_M := 50.0
## The map is made again once the viewer's ground point is this far (m) from its centre.
const RECENTRE_M := 1800.0
## Above this height over the ground (m) no slab is near enough to be drawn: the map is left as it is.
const MAX_ALTITUDE_M := 6000.0
## The sunlight the shore cliffs' colours (slabs, wall) were set under: 16 h 30 at the first site (PlayerSunLight's
## colour there). Under another light they are drawn toward what they show at that hour (shore_light_comp, a
## shader global): at noon the light is bluer and the rose slabs turned violet.
const LIGHT_REF := Color(1.0, 0.889, 0.656)
## How much of that pull (0 = none, 1 = the same hue at every hour), and its bounds a channel.
const LIGHT_PULL := 0.8
const LIGHT_MIN := 0.7
const LIGHT_MAX := 1.3

var _data: PlanetData
var _material: ShaderMaterial
var _centre := Vector3.ZERO
var _task := -1
var _out := {}
var _tex: ImageTexture
var _sun: DirectionalLight3D
var _comp := Vector3.ONE
var _sun_search_at := 0
## How long the last map took to make on its worker (ms), for the probes.
var last_ms := 0.0


func setup(data: PlanetData, material: ShaderMaterial) -> void:
	_data = data
	_material = material
	_material.set_shader_parameter("shore_band_on", false)


func _process(_delta: float) -> void:
	_light_comp()
	var cam := get_viewport().get_camera_3d()
	if cam == null or _data == null or _material == null:
		return
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_apply(_out)
	var eye := to_local(cam.global_position)
	if eye.length() - _data.radius > MAX_ALTITUDE_M:
		return
	var dir := eye.normalized()
	if _centre != Vector3.ZERO and dir.angle_to(_centre) * _data.radius < RECENTRE_M:
		return
	_centre = dir
	_out = {}
	_task = PerfTasks.add_task("shore:band", _make.bind(_out, dir), false, "shore slab band")


## Worker: the map centred on unit [param dir].
func _make(out: Dictionary, dir: Vector3) -> void:
	var east := Vector3.UP.cross(dir)
	if east.length_squared() < 1e-8:
		east = Vector3.RIGHT
	east = east.normalized()
	var north := dir.cross(east).normalized()
	var t0 := Time.get_ticks_usec()
	var vals: PackedFloat32Array = _data._shore_native.BandMap(dir, east, north, SIZE, PITCH_M)
	out["ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	out["img"] = Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGF, vals.to_byte_array())
	out["frame"] = [dir * _data.radius, east, north]


func _apply(out: Dictionary) -> void:
	if not out.has("img"):
		return
	var img: Image = out.img
	if _tex == null:
		_tex = ImageTexture.create_from_image(img)
		_material.set_shader_parameter("shore_band_map", _tex)
	else:
		_tex.update(img)
	var f: Array = out.frame
	_material.set_shader_parameter("shore_band_centre", f[0])
	_material.set_shader_parameter("shore_band_east", f[1])
	_material.set_shader_parameter("shore_band_north", f[2])
	_material.set_shader_parameter("shore_band_span_m", SIZE * PITCH_M)
	_material.set_shader_parameter("shore_band_on", true)
	last_ms = float(out.ms)


## shore_light_comp from the sun's light now (LIGHT_REF over it, of luminance 1, pulled by LIGHT_PULL); white at night.
func _light_comp() -> void:
	if (_sun == null or not is_instance_valid(_sun)) and Time.get_ticks_msec() > _sun_search_at:
		_sun = null
		_sun_search_at = Time.get_ticks_msec() + 2000
		for n in get_tree().root.find_children("*", "DirectionalLight3D", true, false):
			if n.get("star_direction") != null:
				_sun = n
				break
	var comp := Vector3.ONE
	if _sun != null and _sun.visible:
		var l := _sun.light_color
		var raw := Vector3(LIGHT_REF.r / maxf(l.r, 0.05), LIGHT_REF.g / maxf(l.g, 0.05), LIGHT_REF.b / maxf(l.b, 0.05))
		raw /= 0.2126 * raw.x + 0.7152 * raw.y + 0.0722 * raw.z
		comp = Vector3.ONE.lerp(raw, LIGHT_PULL).clamp(Vector3.ONE * LIGHT_MIN, Vector3.ONE * LIGHT_MAX)
	if not comp.is_equal_approx(_comp):
		_comp = comp
		RenderingServer.global_shader_parameter_set(&"shore_light_comp", comp)


func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set(&"shore_light_comp", Vector3.ONE)
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
