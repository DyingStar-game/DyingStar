class_name GroundPassFlag
extends Node
## Tells the Nova ground's shader when the depth pass of the game's view draws it, so that it works out its rock once a frame.
##
## With an ambient occlusion or reflections option on (SSAO, SSIL, SSR: the High and Ultra presets), Godot draws the opaque
## objects twice: first their depth, normal and roughness, then their colours. The ground's shader is the heaviest of the
## game, and it ran whole in both. The first pass only feeds the occlusion and the reflections, which the mesh's own normal
## serves as well (measured on tarsis_3's plateau, 2026-12-23, RTX 4080, 1600x900, Ultra effects: 10.6 -> 7.8 ms a frame).
##
## A shader cannot ask which pass it is in. So a texture of one pixel says which view is in its depth pass: the camera's
## back axis (xyz) and its projection's vertical scale (w), written before the frame, wiped just before the colours
## (Mark). A mirror, a reflection probe or a thumbnail does not recognise itself in it and draws the whole ground, as
## does everything when nothing is written: the texture's default is zero.

const SHADER := "res://assets/_universe/environment/terrain/terrain_biome_nova.gdshader"
const PARAM := &"depth_pass_view"
## Nobody is in its depth pass.
const NOBODY := Color(0.0, 0.0, 0.0, 0.0)

var _mark: Mark = null
var _compositor: Compositor = null
var _texture: Texture2DRD = null
var _written := false


## Wipes the texture between the depth pass and the colours of the view that carries it.
class Mark:
	extends CompositorEffect
	var flag := RID()
	## Set when the wipe was recorded: the next frame may count on it.
	var ran := false

	func _init() -> void:
		effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_OPAQUE

	func _render_callback(_type: int, _data: RenderData) -> void:
		if flag.is_valid():
			RenderingServer.get_rendering_device().texture_clear(flag, NOBODY, 0, 1, 0, 1)
			ran = true


## What the shader compares its own view with (in_depth_pass, terrain_biome.gdshaderinc): the direction is told exactly
## wherever the camera is in the system, its position is not.
static func key_of(view: Transform3D, projection: Projection) -> Color:
	var back := view.basis.orthonormalized().z
	return Color(back.x, back.y, back.z, absf(projection.y.y))


## Whether [param environment] makes Godot draw the normals and the roughness in the depth pass.
static func wanted(environment: Environment) -> bool:
	return environment != null and (environment.ssao_enabled or environment.ssil_enabled or environment.ssr_enabled)


func _init() -> void:
	name = "GroundPassFlag"


func _ready() -> void:
	if RenderingServer.get_rendering_device() == null or RenderingServer.get_current_rendering_method() != "forward_plus":
		return
	if ClientConfig.get_bool("debug_no_ground_pass_flag", false):
		print("[Ground] !! debug_no_ground_pass_flag=true — the ground's rock worked out in the depth pass too, as before.")
		return
	_mark = Mark.new()
	_compositor = Compositor.new()
	_compositor.compositor_effects = [_mark]
	_texture = Texture2DRD.new()
	RenderingServer.call_on_render_thread(_make.bind(_mark))


func _enter_tree() -> void:
	RenderingServer.frame_pre_draw.connect(_before_frame)


func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(_before_frame)
	if _mark != null:
		_let_go(get_viewport().get_camera_3d())


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or _mark == null:
		return
	var shader := load(SHADER) as Shader
	if shader.get_default_texture_parameter(PARAM) == _texture:
		shader.set_default_texture_parameter(PARAM, null)
	_texture.texture_rd_rid = RID()
	var flag := _mark.flag
	_mark.flag = RID()
	if flag.is_valid():
		RenderingServer.call_on_render_thread(func() -> void: RenderingServer.get_rendering_device().free_rid(flag))


static func _make(mark: Mark) -> void:
	var format := RDTextureFormat.new()
	format.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	format.width = 1
	format.height = 1
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	var zero := PackedByteArray()
	zero.resize(16)
	mark.flag = RenderingServer.get_rendering_device().texture_create(format, RDTextureView.new(), [zero])


## The camera is where it will be drawn from: name its view, if the last frame showed that the wipe follows.
func _before_frame() -> void:
	if _mark == null or not _mark.flag.is_valid():
		return
	if not _texture.texture_rd_rid.is_valid():
		_texture.texture_rd_rid = _mark.flag
		(load(SHADER) as Shader).set_default_texture_parameter(PARAM, _texture)
	var viewport := get_viewport()
	var camera := viewport.get_camera_3d()
	if camera == null or viewport.use_xr or not wanted(_environment_of(camera)):
		_let_go(camera)
		return
	if camera.compositor == null:
		camera.compositor = _compositor
	if camera.compositor == _compositor and _mark.ran:
		_mark.ran = false
		_write(key_of(camera.get_camera_transform(), camera.get_camera_projection()))
	else:
		_write(NOBODY)


static func _environment_of(camera: Camera3D) -> Environment:
	return camera.environment if camera.environment != null else camera.get_world_3d().environment


func _let_go(camera: Camera3D) -> void:
	_mark.ran = false
	if camera != null and camera.compositor == _compositor:
		camera.compositor = null
	_write(NOBODY)


func _write(view: Color) -> void:
	if _mark == null or not _mark.flag.is_valid() or (view == NOBODY and not _written):
		return
	_written = view != NOBODY
	RenderingServer.call_on_render_thread(_clear_to.bind(_mark.flag, view))


static func _clear_to(flag: RID, view: Color) -> void:
	RenderingServer.get_rendering_device().texture_clear(flag, view, 0, 1, 0, 1)
