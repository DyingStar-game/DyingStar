@tool
extends RefCounted

## The TurnTable's technical views of the asset on its stage: rendered as in the game, wireframe (alone or over
## the render), normals, front and back faces, one colour per material, a UV checker, the lighting alone, the
## colours alone; and one material picked out from the others.
##
## Everything goes on the copy on the stage, on instance properties only (material_override, material_overlay, cast_shadow,
## the per-node surface overrides) or on the stage's own debug_draw: the mesh and material resources, which the
## copy shares with the files on disk, are never written. What the copy had before is kept when the asset is
## taken in (take()) and put back exactly before any other view is laid on it.

## View modes: key, label.
const NORMAL := &"normal"
const WIREFRAME := &"wireframe"
const WIRE_OVER := &"wire_over"
const NORMALS := &"normals"
const FACES := &"faces"
const MATERIALS := &"materials"
const UV_CHECKER := &"uv"
const UV2_CHECKER := &"uv2"
const LIGHTING := &"lighting"
const ALBEDO := &"albedo"
const MODES := [
	[NORMAL, "Rendered"],
	[WIREFRAME, "Wireframe"],
	[WIRE_OVER, "Wireframe over render"],
	[NORMALS, "Normals (model axes)"],
	[FACES, "Front / back faces"],
	[MATERIALS, "One colour per material"],
	[UV_CHECKER, "UV checker (UV1)"],
	[UV2_CHECKER, "UV checker (UV2)"],
	[LIGHTING, "Lighting only"],
	[ALBEDO, "Colours only (unshaded)"],
]
## What each mode tells, for the toolbar's tooltip.
const HELP := {
	NORMAL: "The asset as the game draws it.",
	WIREFRAME: "Edges only: density, long thin triangles, hidden geometry.",
	WIRE_OVER: "Edges drawn over the render.",
	NORMALS: "Each face coloured by its normal in the model's axes (X red, Y green, Z blue): seams and flipped "
			+ "smoothing show as breaks of colour.",
	FACES: "Blue: front faces. Red: back faces seen through an opening or a flipped face (the art guide asks for "
			+ "faces checked outwards).",
	MATERIALS: "Each material in its own colour: which surface uses which.",
	UV_CHECKER: "A checker on the first UV map: stretched or uneven squares are distorted UVs; reddish squares are "
			+ "outside 0..1.",
	UV2_CHECKER: "The same on the second UV map (lightmaps).",
	LIGHTING: "The light alone, on a white asset.",
	ALBEDO: "The base colours alone, without light.",
}
## Colours of the "one colour per material" view, in order of first use.
const PALETTE := [Color("ffba08"), Color("3a86ff"), Color("ff006e"), Color("8ac926"), Color("8338ec"),
		Color("fb5607"), Color("00bbf9"), Color("f15bb5"), Color("9ef01a"), Color("ffd6a5")]

const _WIRE_SHADER := """shader_type spatial;
render_mode unshaded, wireframe, cull_disabled, shadows_disabled;
uniform vec4 color : source_color = vec4(1.0, 0.73, 0.03, 1.0);
void fragment() { ALBEDO = color.rgb; }
"""
## The views whose colours are a code to read as is: the lighting shows them without the game's grading.
const TRUE_COLOUR := [NORMALS, FACES]
## The views read on the asset's edges: the dimensions' labels would sit on the lines (the TurnTable hides them).
const WIREFRAMES := [WIREFRAME, WIRE_OVER]

# Normals in the axes of the whole asset, not of each mesh: every instance gets the normal matrix from its own
# axes to the asset root's (set_instance_shader_parameter, see _normals). The colour is the usual normal-map code
# (0.5 + 0.5 n) as it is meant to be seen on screen, so it is turned back to linear for the renderer.
const _NORMALS_SHADER := """shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled;
instance uniform vec3 to_asset_x = vec3(1.0, 0.0, 0.0);
instance uniform vec3 to_asset_y = vec3(0.0, 1.0, 0.0);
instance uniform vec3 to_asset_z = vec3(0.0, 0.0, 1.0);
varying vec3 asset_normal;
void vertex() { asset_normal = mat3(to_asset_x, to_asset_y, to_asset_z) * NORMAL; }
void fragment() {
	vec3 code = normalize(asset_normal) * 0.5 + 0.5;
	ALBEDO = mix(code / 12.92, pow((code + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), code));
}
"""
const _FACES_SHADER := """shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
void fragment() {
	float facing = 0.45 + 0.55 * abs(dot(NORMAL, VIEW));
	ALBEDO = (FRONT_FACING ? vec3(0.03, 0.2, 1.0) : vec3(1.0, 0.02, 0.02)) * facing * facing;
}
"""
const _CHECKER_SHADER := """shader_type spatial;
render_mode cull_back;
uniform bool use_uv2 = false;
uniform float cells = 8.0;
void fragment() {
	vec2 uv = use_uv2 ? UV2 : UV;
	// Box-filtered checker: where cells get smaller than a pixel it fades to grey instead of sparkling.
	vec2 p = uv * cells;
	vec2 w = fwidth(p) + 1e-4;
	vec2 i = 2.0 * (abs(fract((p - 0.5 * w) * 0.5) - 0.5) - abs(fract((p + 0.5 * w) * 0.5) - 0.5)) / w;
	vec3 colour = vec3(mix(0.85, 0.18, 0.5 - 0.5 * i.x * i.y));
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		colour *= vec3(1.0, 0.55, 0.55);
	}
	ALBEDO = colour;
	ROUGHNESS = 0.8;
}
"""

var _stage: SubViewport
var _root: Node3D
var _mode: StringName = NORMAL
var _picked: Material = null
## GeometryInstance3D -> {override, overlay, surfaces: Array[Material], cast_shadow} as they were taken in.
var _kept: Dictionary = {}
var _materials: Dictionary = {}  # cached materials of the views, by key
var _surface_colours: Dictionary = {}  # Material -> Color, for the "one colour per material" view


func _init(stage: SubViewport) -> void:
	_stage = stage


## Take in the asset under [param root] (just put on the stage): what it carries is kept, and the current view
## is laid on it.
func take(root: Node3D) -> void:
	_root = root
	_kept.clear()
	_surface_colours.clear()
	_picked = null
	if root == null:
		return
	var pending: Array[Node] = [root]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		pending.append_array(node.get_children())
		var geometry := node as GeometryInstance3D
		if geometry == null or node.get_parent() == null:
			continue
		var surfaces: Array = []
		var instance := geometry as MeshInstance3D
		if instance != null and instance.mesh != null:
			for surface in instance.mesh.get_surface_count():
				surfaces.append(instance.get_surface_override_material(surface))
		_kept[geometry] = {"override": geometry.material_override, "overlay": geometry.material_overlay,
				"surfaces": surfaces, "cast_shadow": geometry.cast_shadow}
	set_mode(_mode)


## The view now laid on the asset.
func mode() -> StringName:
	return _mode


## Lay the view [param mode] (one of [constant MODES]) on the asset.
func set_mode(mode: StringName) -> void:
	_mode = mode
	_restore()
	_stage.debug_draw = Viewport.DEBUG_DRAW_DISABLED
	match mode:
		WIREFRAME:
			# On the asset only: the stage's wireframe drawing (debug_draw) would turn the floor and the guides'
			# labels into triangles too. Edges cast no solid shadow.
			_override(_material(&"wire", _WIRE_SHADER))
			_each(func(geometry: GeometryInstance3D) -> void:
				geometry.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		WIRE_OVER:
			_each(func(geometry: GeometryInstance3D) -> void: geometry.material_overlay = _material(&"wire", _WIRE_SHADER))
		NORMALS:
			_override(_material(&"normals", _NORMALS_SHADER))
			_normals_in_asset_axes()
		FACES:
			_override(_material(&"faces", _FACES_SHADER))
		UV_CHECKER, UV2_CHECKER:
			var checker := _material(mode, _CHECKER_SHADER)
			checker.set_shader_parameter(&"use_uv2", mode == UV2_CHECKER)
			_override(checker)
		MATERIALS:
			_colour_per_material()
		LIGHTING:
			_stage.debug_draw = Viewport.DEBUG_DRAW_LIGHTING
		ALBEDO:
			_stage.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
	if _picked != null:
		_dim_all_but(_picked)


## Pick [param material] out: the surfaces that do not use it are greyed and see-through. Null shows all again.
func pick_material(material: Material) -> void:
	_picked = material
	set_mode(_mode)


## Put back what the asset carried when it was taken in, and the stage's normal drawing.
func release() -> void:
	_picked = null
	_restore()
	_stage.debug_draw = Viewport.DEBUG_DRAW_DISABLED


func _restore() -> void:
	for geometry: GeometryInstance3D in _kept.keys():
		if not is_instance_valid(geometry):
			continue
		var kept: Dictionary = _kept[geometry]
		geometry.material_override = kept["override"]
		geometry.material_overlay = kept["overlay"]
		geometry.cast_shadow = kept["cast_shadow"]
		var instance := geometry as MeshInstance3D
		if instance != null:
			var surfaces: Array = kept["surfaces"]
			for surface in surfaces.size():
				instance.set_surface_override_material(surface, surfaces[surface])


func _each(apply: Callable) -> void:
	for geometry: GeometryInstance3D in _kept.keys():
		if is_instance_valid(geometry):
			apply.call(geometry)


func _override(material: Material) -> void:
	_each(func(geometry: GeometryInstance3D) -> void: geometry.material_override = material)


## Give every instance the normal matrix from its own axes to the asset root's: a face then has the same
## colour whatever node carries it, and the colour does not change while the turntable turns.
func _normals_in_asset_axes() -> void:
	if _root == null or not _root.is_inside_tree():
		return
	var root_basis := _root.global_basis.inverse()
	for geometry: GeometryInstance3D in _kept.keys():
		if not is_instance_valid(geometry) or not geometry.is_inside_tree():
			continue
		var normal_matrix := (root_basis * geometry.global_basis).inverse().transposed()
		geometry.set_instance_shader_parameter(&"to_asset_x", normal_matrix.x)
		geometry.set_instance_shader_parameter(&"to_asset_y", normal_matrix.y)
		geometry.set_instance_shader_parameter(&"to_asset_z", normal_matrix.z)


func _colour_per_material() -> void:
	for geometry: GeometryInstance3D in _kept.keys():
		var instance := geometry as MeshInstance3D
		if not is_instance_valid(instance) or instance.mesh == null:
			continue
		for surface in instance.mesh.get_surface_count():
			instance.set_surface_override_material(surface, _flat(_colour_of(instance.get_active_material(surface))))


func _colour_of(material: Material) -> Color:
	if material == null:
		return Color(0.5, 0.5, 0.5)
	if not _surface_colours.has(material):
		_surface_colours[material] = PALETTE[_surface_colours.size() % PALETTE.size()]
	return _surface_colours[material]


## The colour the "one colour per material" view gives [param material] (the inspector shows the same swatch).
func colour_of(material: Material) -> Color:
	return _colour_of(material)


## Grey out every surface whose own material (as the asset carries it) is not [param material]; the others keep
## the current view (its whole-node material moves onto them, since a node-wide one would cover the grey).
func _dim_all_but(material: Material) -> void:
	var dim := _material(&"dim", "")
	for geometry: GeometryInstance3D in _kept.keys():
		var instance := geometry as MeshInstance3D
		if not is_instance_valid(instance) or instance.mesh == null:
			continue
		var kept: Dictionary = _kept[geometry]
		var view_override := geometry.material_override if geometry.material_override != kept["override"] else null
		geometry.material_override = null
		for surface in instance.mesh.get_surface_count():
			var kept_surface: Material = kept["surfaces"][surface]
			var original: Material = kept["override"] if kept["override"] != null else (
					kept_surface if kept_surface != null else instance.mesh.surface_get_material(surface))
			if original != material:
				instance.set_surface_override_material(surface, dim)
			elif view_override != null:
				instance.set_surface_override_material(surface, view_override)
			elif kept["override"] != null:
				instance.set_surface_override_material(surface, kept["override"])


func _material(key: StringName, code: String) -> Material:
	if _materials.has(key):
		return _materials[key]
	var material: Material
	if key == &"dim":
		var flat := StandardMaterial3D.new()
		flat.albedo_color = Color(0.55, 0.55, 0.55, 0.12)
		flat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		flat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material = flat
	else:
		var shader := Shader.new()
		shader.code = code
		var shaded := ShaderMaterial.new()
		shaded.shader = shader
		material = shaded
	_materials[key] = material
	return material


func _flat(colour: Color) -> StandardMaterial3D:
	var key := StringName("flat_%s" % colour.to_html())
	if not _materials.has(key):
		var flat := StandardMaterial3D.new()
		flat.albedo_color = colour
		flat.roughness = 0.7
		_materials[key] = flat
	return _materials[key]
