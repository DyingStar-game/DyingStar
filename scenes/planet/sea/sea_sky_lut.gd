class_name SeaSkyLut
extends Node
## The sky the level sea mirrors, as a small table filled every frame (ocean step 5, docs/SEA.md, Shore):
## two SubViewports. The first marches the atmosphere's sky (scatter(), with the wind's dust over it) once per texel of
## a 64 x 64 grid of (azimuth from the sun, height over the horizon) from the sea under the camera
## (sea_sky_lut_raw.gdshader); the second blurs it into SEA_LUT_LEVELS bands by the spread of a mirrored ray over a sea
## of given slopes, the fold under the horizon included (sea_sky_lut_blur.gdshader). The sea's materials read it
## (sea_common's sea_sky_lut_read) instead of marching the sky, and the wind's dust, for every pixel of sea: the sky's
## reflection blurs with the slopes no wave draws, and costs a texture read. Past sea_sky_lut_range from the table's
## place the sea marches the sky as before (orbit views: the sun stands elsewhere there).

const RAW_SHADER := "res://assets/_universe/environment/terrain/sea_sky_lut_raw.gdshader"
const BLUR_SHADER := "res://assets/_universe/environment/terrain/sea_sky_lut_blur.gdshader"
const SIZE := Vector2i(64, 64)
## sea_common's SEA_LUT_LEVELS.
const LEVELS := 5
## How far from the table's place it serves (m): the sun's height there is within about 1.4 degrees.
const RANGE_M := 150000.0

var _raw_vp: SubViewport
var _blur_vp: SubViewport
var raw_material: ShaderMaterial
var blur_material: ShaderMaterial


func _ready() -> void:
	_raw_vp = _viewport("SeaSkyLutRaw", SIZE)
	raw_material = ShaderMaterial.new()
	raw_material.shader = load(RAW_SHADER)
	raw_material.set_shader_parameter(&"lut_size", Vector2(SIZE))
	_fill(_raw_vp, raw_material, SIZE)
	_blur_vp = _viewport("SeaSkyLutBlur", Vector2i(SIZE.x, SIZE.y * LEVELS))
	blur_material = ShaderMaterial.new()
	blur_material.shader = load(BLUR_SHADER)
	blur_material.set_shader_parameter(&"lut_size", Vector2(SIZE))
	blur_material.set_shader_parameter(&"raw_lut", _raw_vp.get_texture())
	_fill(_blur_vp, blur_material, Vector2i(SIZE.x, SIZE.y * LEVELS))
	# The atmosphere's constants and the wind's dust, every frame, as the aerial pass has them.
	AtmosphereRenderer.share_aerial(raw_material)


func _viewport(n: String, size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.name = n
	vp.size = size
	vp.use_hdr_2d = true
	vp.disable_3d = true
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	# What the table costs (the bench reads gpu_ms): the main viewport's time does not hold its SubViewports'.
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	return vp


## GPU milliseconds the two passes of the table took (last measured frame).
func gpu_ms() -> float:
	var ms := 0.0
	for vp: SubViewport in [_raw_vp, _blur_vp]:
		if vp != null:
			ms += RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid())
	return ms


func _fill(vp: SubViewport, mat: ShaderMaterial, size: Vector2i) -> void:
	var rect := ColorRect.new()
	rect.size = size
	rect.material = mat
	vp.add_child(rect)


## The blurred table (the sea's sea_sky_lut).
func texture() -> Texture2D:
	return _blur_vp.get_texture() if _blur_vp != null else null


## Where the table is taken this frame: [param origin] the sea under the camera (camera-relative), [param up] its up
## (world).
func aim(origin: Vector3, up: Vector3) -> void:
	if raw_material == null:
		return
	raw_material.set_shader_parameter(&"lut_origin", origin)
	raw_material.set_shader_parameter(&"lut_up", up)
