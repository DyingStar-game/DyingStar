class_name StandInGround
extends RefCounted
## The ground worn by a chunk kept on screen only until the finer ones that replace it have all come (PlanetTerrain,
## stand-ins): the same, less what is seen of it from below (terrain_stand_in.gdshaderinc).
##
## It is a shader of its own, for the `discard` that takes it. In the shader every chunk wears, reached or not, that line
## took tarsis_3's ground from 12 to 34 ms a frame, and from 15 to 28 on the plateau (RTX 4080, 1600x900, 2026-12-30).

const DEFINE := "#define GROUND_STAND_IN"
const SPATIAL := "shader_type spatial;"
const GROUND := &"stand_in_of"

## [a ground's shader, a define] -> the one made of them, and a ground's shader -> the names of its settings.
static var _shaders: Dictionary = {}
static var _settings: Dictionary = {}
## The instance id of a ground's material -> what its stand-ins wear, which carries that id (GROUND).
static var _twins: Dictionary = {}


## The shader of [param ground] with [param define] set: a stand-in's, or another ground's that has to discard.
static func shader_of(ground: Shader, define := DEFINE) -> Shader:
	var key := [ground, define]
	if not _shaders.has(key):
		var made := Shader.new()
		made.code = ground.code.replace(SPATIAL, SPATIAL + "\n" + define)
		_shaders[key] = made
	var shader: Shader = _shaders[key]
	# The view in its depth pass is told to the shader, not to a material (GroundPassFlag).
	var flag := ground.get_default_texture_parameter(GroundPassFlag.PARAM)
	if shader.get_default_texture_parameter(GroundPassFlag.PARAM) != flag:
		shader.set_default_texture_parameter(GroundPassFlag.PARAM, flag)
	return shader


## What a chunk of ground [param ground] wears as a stand-in. A material without a shader of ours has no such twin: itself.
static func material_of(ground: Material) -> Material:
	var source := ground as ShaderMaterial
	if source == null or source.shader == null:
		return ground
	var id := source.get_instance_id()
	if not _twins.has(id):
		_twins[id] = ShaderMaterial.new()
		_twins[id].set_meta(GROUND, id)
		_follow(source, _twins[id])
	return _twins[id]


## Give every twin the settings its ground has now, and let go of those whose ground is gone.
static func follow_grounds() -> void:
	for id: int in _twins.keys():
		var source := instance_from_id(id) as ShaderMaterial
		if source == null:
			_twins.erase(id)
		else:
			_follow(source, _twins[id])


## The ground of [param chunk], whatever it stands in for.
static func ground_of(chunk: MeshInstance3D) -> Material:
	var worn := chunk.get_active_material(0)
	return instance_from_id(worn.get_meta(GROUND)) as Material if worn != null and worn.has_meta(GROUND) else worn


static func _follow(source: ShaderMaterial, twin: ShaderMaterial) -> void:
	var shader := shader_of(source.shader)
	if twin.shader != shader:
		twin.shader = shader
	if not _settings.has(source.shader):
		_settings[source.shader] = source.shader.get_shader_uniform_list().map(func(u: Dictionary) -> String: return u.name)
	for setting: String in _settings[source.shader]:
		var value: Variant = source.get_shader_parameter(setting)
		if not is_same(value, twin.get_shader_parameter(setting)):
			twin.set_shader_parameter(setting, value)
