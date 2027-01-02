extends Node
## Has every lit material of the game take the rays' light: adds RAY_LIT (ray_light.gdshaderinc) at the end of its shader, on the card
## only. The game's files do not change, nor anything until the option is first turned on; off again, the lines add nothing.
## A shader takes seconds to compile the first time (the engine and the driver keep the result on the disk): each is compiled as a twin of
## its own first, on the workers, then worn by hidden copies of what it paints, for what the card makes of it. The game's takes the
## same lines once all that is there to be found.

const RayLook := preload("res://scenes/planet/rays/ray_look.gd")
const RayWorkers := preload("res://scenes/planet/rays/ray_workers.gd")
const SOURCE := "shader_type spatial;\n#include \"res://scenes/planet/rays/ray_light.gdshaderinc\"\nvoid fragment() {\nRAY_LIT\n}\n"
## The engine has these look at the shader of a StandardMaterial3D, which a script cannot ask for (inspect_native_shader_code).
const ASKED := &"_native_shader_source_visualizer"
const MARK := "ray_light_ends"


class Twin:
	extends RefCounted
	var of := RID()
	var code := ""
	var shapes: Dictionary = {}  # what it paints, until the card knows it (RaySurvey.materials)
	var shader := RID()
	var material := RID()
	var copies: Array[RID] = []


var taught := 0

var _seen: Dictionary = {}  # a material's id, or a shader -> its Twin
var _asked: Array = []  # for each material whose shader the engine is asked for, in turn: what it paints
var _waiting: Array[Twin] = []
var _making: Twin = null  # one at a time: physics needs workers too
var _done: Array[Twin] = []  # let go of once all is compiled: a shader freed while others compile makes the main thread wait
var _workers: RayWorkers = null  # once they were given something
var _parts := PackedStringArray()  # what comes before fragment(), what comes at its end


func _init() -> void:
	add_to_group(ASKED)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for twin: Twin in _done + ([_making] if _making != null else []):
			_drop(twin)


func _process(_delta: float) -> void:
	if _making != null:
		_go_on()
	elif not _waiting.is_empty():
		_making = _waiting.pop_front()
		_making.shader = RenderingServer.shader_create()
		RenderingServer.shader_set_code(_making.shader, _making.code)
	elif not _done.is_empty():
		_drop(_done.pop_back())


## The next step of the shader under way, once what the last one asked for is ready. The workers are first asked a frame later: what is put
## out is only met by the picture in between.
func _go_on() -> void:
	if _workers == null:
		_workers = RayWorkers.new()
	if not _workers.are_through():
		return
	_workers = null
	if not _making.shapes.is_empty():
		_wear(_making)
		return
	if _game_has(_making.of):
		RenderingServer.shader_set_code(_making.of, _making.code)
		taught += 1
	_done.append(_making)
	_making = null


## Has [param twin] painted on the next of what the game's is painted on, hidden: the engine makes ready what will draw it. One at a time:
## what the ground needs takes gigabytes of memory to make.
func _wear(twin: Twin) -> void:
	if not twin.material.is_valid():
		twin.material = RenderingServer.material_create()
		RenderingServer.material_set_shader(twin.material, twin.shader)
	var format: Array = twin.shapes.keys()[0]
	var copy := RenderingServer.instance_create2((twin.shapes[format] as Resource).get_rid(), get_viewport().find_world_3d().scenario)
	twin.shapes.erase(format)
	RenderingServer.instance_set_visible(copy, false)
	RenderingServer.instance_geometry_set_material_override(copy, twin.material)
	twin.copies.append(copy)


## How many shaders are still to come.
func left() -> int:
	return _waiting.size() + int(_making != null)


## [param materials]: RaySurvey.materials.
func teach(materials: Dictionary) -> void:
	for material: Material in materials:
		if _seen.has(material.get_instance_id()):
			continue
		_seen[material.get_instance_id()] = true
		if material is ShaderMaterial:
			if (material as ShaderMaterial).shader != null:
				_learn((material as ShaderMaterial).shader.get_rid(), materials[material])
		elif material is BaseMaterial3D:
			_asked.append(materials[material])
			material.inspect_native_shader_code()


## The engine's answer, at the end of the frame, in the order it was asked.
func _inspect_shader(shader: RID) -> void:
	_learn(shader, _asked.pop_front())


func _learn(shader: RID, shapes: Dictionary) -> void:
	var twin: Twin = _seen.get(shader)
	if twin != null:
		if twin in _waiting:
			twin.shapes.merge(shapes)
		return
	twin = Twin.new()
	twin.of = shader
	_seen[shader] = twin
	var code := RenderingServer.shader_get_code(shader)
	twin.code = lit_by_rays(code, _lines())
	if twin.code != code:
		twin.shapes = shapes.duplicate()
		_waiting.append(twin)


## Whether [param shader] is still there: a StandardMaterial3D's goes with the last that wears it.
static func _game_has(shader: RID) -> bool:
	return not RenderingServer.shader_get_code(shader).is_empty()


static func _drop(twin: Twin) -> void:
	for rid: RID in twin.copies + [twin.material, twin.shader]:
		if rid.is_valid():
			RenderingServer.free_rid(rid)


## The lines to add, as the engine reads them once what they include is there.
func _lines() -> PackedStringArray:
	if _parts.is_empty():
		var shader := Shader.new()
		shader.code = SOURCE
		_parts = _parted(RenderingServer.shader_get_code(shader.get_rid()))
	return _parts


static func _parted(code: String) -> PackedStringArray:
	var body := _body(code)
	return [code.substr(0, code.rfind("void", body.x)).replace("shader_type spatial;", ""), code.substr(body.x, body.y - body.x)]


## [param code] with [param lines] in it; as it is if it is not lit, lets what is behind it show, or has them already.
static func lit_by_rays(code: String, lines: PackedStringArray) -> String:
	if (not code.contains("shader_type spatial") or code.contains(MARK) or not RayLook.is_solid(code)
			or code.contains("ambient_light_disabled")):
		return code
	var body := _body(code)
	if body.x < 0:
		return code + lines[0] + "\nvoid fragment() {" + lines[1] + "}\n"
	var start := code.rfind("void", body.x)
	return code.substr(0, start) + lines[0] + "\n" + code.substr(start, body.y - start) + "\n" + lines[1] + code.substr(body.y)


## From where to where fragment()'s own lines go, in [param code] without comments; x -1 if it has none.
static func _body(code: String) -> Vector2i:
	var found := RegEx.create_from_string("void\\s+fragment\\s*\\(\\s*\\)\\s*\\{").search(code)
	if found == null:
		return Vector2i(-1, -1)
	var at := found.get_end()
	var deep := 1
	while deep > 0:
		var opens := code.find("{", at)
		var closes := code.find("}", at)
		var opening := opens >= 0 and opens < closes
		deep += 1 if opening else -1
		at = (opens if opening else closes) + 1
	return Vector2i(found.get_end(), at - 1)
