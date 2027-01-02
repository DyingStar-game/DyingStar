extends RefCounted
## What a material sends back of the light it gets, and its own shine, each as one colour: rays that bounce do not look closer.

## What the game's own shaders call their colour and their picture; the first a shader has is taken.
const COLOURS: Array[StringName] = [&"tint", &"albedo", &"albedo_color", &"paint_color", &"base_color", &"basalt_color",
		&"marble_base_color", &"milk_color", &"body_deep", &"rock_grey", &"hue_rose", &"soil", &"surface_albedo", &"crust_color", &"color_large"]
const PICTURES: Array[StringName] = [&"albedo_texture", &"own_albedo", &"albedo_tex", &"texture_albedo", &"t_couleur", &"grid_texture"]
## A material that says nothing of its colour (linear).
const PLAIN := Color(0.2, 0.2, 0.2)

static var _bare: StandardMaterial3D = null
static var _shaders: Dictionary = {}  # a shader's id -> {"solid", "colour", "picture"}

## Linear; times the mean of its picture, if it has one.
var colour := PLAIN
var picture: Texture2D = null
var glow := Color.BLACK
var glow_picture: Texture2D = null
## Whether a ray stops on it: not on glass, nor on what is cut out of its picture or only painted over something else.
var solid := true


func _init(material: Material = null) -> void:
	if material is BaseMaterial3D:
		_read_standard(material)
	elif material is ShaderMaterial and (material as ShaderMaterial).shader != null:
		_read_own(material)


## The same look as what the engine draws without a material (scene_shader_forward_clustered.cpp, default_shader).
static func bare() -> StandardMaterial3D:
	if _bare == null:
		_bare = StandardMaterial3D.new()
		_bare.albedo_color = Color(0.6, 0.6, 0.6).linear_to_srgb()
		_bare.roughness = 0.8
		_bare.metallic = 0.2
	return _bare


static func plain(of: Color) -> RefCounted:
	var look := new()
	look.colour = of
	return look


func values() -> Array:
	return [colour, picture, glow, glow_picture]


func shines() -> bool:
	return glow.get_luminance() > 0.0


## The same, out.
func unlit() -> RefCounted:
	var look := new()
	look.colour = colour
	look.picture = picture
	look.solid = solid
	return look


func _read_standard(material: BaseMaterial3D) -> void:
	solid = material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED and material.blend_mode == BaseMaterial3D.BLEND_MODE_MIX
	colour = material.albedo_color.srgb_to_linear()
	picture = material.albedo_texture
	if material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:  # a screen: it shows its colours whatever the light
		glow = colour
		glow_picture = picture
		colour = Color.BLACK
		picture = null
	elif material.emission_enabled:
		glow = material.emission.srgb_to_linear() * material.emission_energy_multiplier
		glow_picture = material.emission_texture
		if glow_picture != null and material.emission_operator == BaseMaterial3D.EMISSION_OP_ADD and glow.get_luminance() <= 0.0:
			glow = Color.WHITE * material.emission_energy_multiplier


func _read_own(material: ShaderMaterial) -> void:
	var known := _of_shader(material.shader)
	solid = known.solid
	picture = _value(material, known.picture) as Texture2D
	var own: Variant = _value(material, known.colour)
	if own is Color:
		colour = (own as Color).srgb_to_linear()
	elif own is Vector3:
		colour = Color(own.x, own.y, own.z).srgb_to_linear()
	elif picture != null:
		colour = Color.WHITE


static func _value(material: ShaderMaterial, called: StringName) -> Variant:
	if called == &"":
		return null
	var set_to: Variant = material.get_shader_parameter(called)
	return set_to if set_to != null else RenderingServer.shader_get_parameter_default(material.shader.get_rid(), called)


static func _of_shader(shader: Shader) -> Dictionary:
	var id := shader.get_instance_id()
	if not _shaders.has(id):
		var names := shader.get_shader_uniform_list().map(func(uniform: Dictionary) -> StringName: return uniform.name)
		_shaders[id] = {"solid": is_solid(RenderingServer.shader_get_code(shader.get_rid())), "colour": _first(COLOURS, names),
				"picture": _first(PICTURES, names)}
	return _shaders[id]


static func _first(of: Array[StringName], names: Array) -> StringName:
	for one in of:
		if one in names:
			return one
	return &""


## Whether what shader [param code] paints hides all that is behind it, and is lit.
static func is_solid(code: String) -> bool:
	return RegEx.create_from_string("\\bALPHA\\s*[-+*/]?=").search(code) == null \
			and RegEx.create_from_string("render_mode[^;]*\\b(unshaded|blend_add|blend_sub|blend_mul|blend_premul_alpha|depth_draw_never)\\b") \
			.search(code) == null
