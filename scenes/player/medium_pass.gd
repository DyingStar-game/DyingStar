class_name MediumPass
extends Node3D
## The medium: the dust walls and a volcano's smoke drawn in ONE full-screen pass (medium.gdshader) instead of each
## as its own transparent object, so that where they cross, what is nearer hides what is farther (Godot sorts
## transparent objects one by one, by their box: a wall behind a plume was drawn over it, 2026-12-01).
##
## Only while two of them overlap on the screen: there, and only there, their order can come out wrong. Elsewhere
## each keeps its own drawing, which costs less (docs/WEATHER.md, "Banc des volumes": the pass cost 11 % more than
## the separate shaders on the walls, 35 to 39 % more on the smoke, 2026-12-02).
##
## A prototype: the walls (WeatherPhenomena) and the smoke (VolcanoPlume) are still made and updated as before; each
## frame this reads their numbers -- their materials, their instances, their frames -- copies them into the pass, and
## takes their own drawing off the cameras. Off (`on` false: client.ini `debug_no_medium_pass=true`, to compare), it
## draws nothing and gives them back. At most WALLS walls (the nearest) and one plume (the nearest drawn) go through
## the pass; any other is still drawn the old way.

const SHADER := preload("res://scenes/_universe/environment/medium.gdshader")
## WeatherPhenomena's group: where the walls are found.
const PHENOMENA_GROUP := &"weather_phenomena"
## After the aerial pass (-100), before every other transparent thing.
const PRIORITY := -90
## As wall_medium.gdshaderinc.
const WALLS := 6
const SPARKS := 5
## One wall's ground maps (WallGround.SIZE, COLOUR_SIZE): the pass stacks them, wall k in band k.
const GROUND_SIZE := Vector2i(64, 24)
const COLOUR_SIZE := Vector2i(16, 4)
## The wall material's uniforms WeatherPhenomena sets the same on every wall: copied from the first one.
const WALL_SHARED := ["front_margin", "bow", "wander", "wander_m", "tail_fall", "tail_crest", "foot_pale"]
## The plume material's uniforms the pass reads (as plume_<name>).
const PLUME_COPIED := ["puff_a", "puff_b", "puff_c", "puff_count", "vent_alt_m", "sun_dir", "sun_color", "sky_color",
	"ground_color", "sigma", "sim_time", "glow", "lava_fill", "vent_y", "lava_reach", "flash_inner", "flash_tint",
	"flash_reach", "vent_probe", "ash_dark", "ash_light", "ash_warm", "cloud_tint", "billow_tex"]
const HALF := Vector3(0.5, 0.5, 0.5)

## Whether the pass draws the walls and the smoke where they overlap: on unless client.ini `debug_no_medium_pass=true`
## (each then drawn as its own object, a wall over the smoke it runs behind). The MediumBench turns it for its windows.
static var on: bool = not ClientConfig.get_bool("debug_no_medium_pass", false)

var _camera: Camera3D
var _material: ShaderMaterial
var _quad: MeshInstance3D
var _ground_image: Image
var _colour_image: Image
var _ground_texture: ImageTexture
var _colour_texture: ImageTexture
## The wall maps packed last in each band (packed again when the wall's own map is a new texture).
var _ground_of: Array = []
var _colour_of: Array = []
## The drawn parts this pass took off the cameras: instance id -> [part, its layers].
var _taken: Dictionary = {}


## A pass drawn for [param camera] (its child). Made by path: a class added without a re-import is not known by its
## name yet, even in its own file.
static func attach(camera: Camera3D) -> Node:
	var medium: Node = (load("res://scenes/player/medium_pass.gd") as GDScript).new()
	medium.name = "MediumPass"
	medium.set("_camera", camera)
	camera.add_child(medium)
	return medium


func _ready() -> void:
	process_priority = 100  # after the walls and the smoke have set their numbers this frame
	_material = ShaderMaterial.new()
	_material.shader = SHADER
	_material.render_priority = PRIORITY
	AtmosphereRenderer.share_air(_material)
	_ground_image = Image.create_empty(GROUND_SIZE.x, GROUND_SIZE.y * WALLS, false, Image.FORMAT_RF)
	_colour_image = Image.create_empty(COLOUR_SIZE.x, COLOUR_SIZE.y * WALLS, false, Image.FORMAT_RGBF)
	_ground_texture = ImageTexture.create_from_image(_ground_image)
	_colour_texture = ImageTexture.create_from_image(_colour_image)
	_material.set_shader_parameter("wall_ground", _ground_texture)
	_material.set_shader_parameter("wall_colours", _colour_texture)
	_ground_of.resize(WALLS)
	_colour_of.resize(WALLS)
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	_quad = MeshInstance3D.new()
	_quad.name = "Medium"
	_quad.mesh = quad
	_quad.material_override = _material
	_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_quad.extra_cull_margin = 16384.0
	_quad.layers = Globals.RENDER_MASK_LOCAL
	# Its own child, on the camera (this node is the camera's, at its origin), as the aerial pass: never culled, and
	# gone with this node. On the camera itself, a pass that left the tree and came back (the camera moved to a seat)
	# freed it and went on using it: thousands of errors a minute (2026-12-02).
	_quad.position = Vector3(0.0, 0.0, -1.0)
	_quad.visible = false
	add_child(_quad)
	if not on:
		print("[MediumPass] !! debug_no_medium_pass=true -- the dust walls and the smoke each drawn alone: where they"
				+ " overlap, a wall can be drawn over the smoke it runs behind.")


func _exit_tree() -> void:
	_give_back({})


func _process(_delta: float) -> void:
	var view := _camera.global_transform if is_instance_valid(_camera) else Transform3D()
	var walls: Array[Node3D] = _nearest_walls(view) if is_instance_valid(_camera) else []
	# The effects drawn after the walls fade behind them (WallVeil), whether or not this pass draws them.
	if is_instance_valid(_camera):
		WallVeil.feed(view.origin, walls)
	if not on or not is_instance_valid(_camera):
		if _quad.visible:
			_quad.visible = false
			_give_back({})
		return
	var plume := _nearest_plume()
	if not _overlapping(walls, plume):
		if _quad.visible:
			_quad.visible = false
		_give_back({})
		return
	_quad.visible = true
	DustSea.light_material(_material)
	var taking := {}
	_push_walls(view, walls, taking)
	_push_plume(view, plume, taking)
	_give_back(taking)


## The walls WeatherPhenomena draws, the nearest first (the nearest point of their box), WALLS at most.
func _nearest_walls(view: Transform3D) -> Array[Node3D]:
	var found: Array = []
	for phenomena: Node in get_tree().get_nodes_in_group(PHENOMENA_GROUP):
		for entry: Array in (phenomena.get("_shown") as Dictionary).values():
			if not (entry[3] as Dictionary).has("length_m"):
				continue
			var node: Node3D = entry[0]
			if not is_instance_valid(node) or node.get_child_count() == 0:
				continue
			var box := node.global_transform
			var nearest := box * (box.affine_inverse() * view.origin).clamp(-HALF, HALF)
			found.append([view.origin.distance_to(nearest), node])
	found.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var out: Array[Node3D] = []
	for k in mini(found.size(), WALLS):
		out.append(found[k][1])
	return out


## The plume drawn this frame nearest the camera, or null.
static func _nearest_plume() -> VolcanoPlume:
	var best: VolcanoPlume = null
	for plume: VolcanoPlume in VolcanoPlume._alive:
		var smoke := plume.get_node_or_null("Smoke") as GeometryInstance3D
		if smoke != null and smoke.visible and (best == null or plume._dist < best._dist):
			best = plume
	return best


## Whether two of the volumes -- [param walls]' boxes, [param plume]'s box round its puffs -- overlap on the screen.
func _overlapping(walls: Array[Node3D], plume: VolcanoPlume) -> bool:
	var rects: Array[Rect2] = []
	for node: Node3D in walls:
		rects.append(_on_screen(node.global_transform))
	if plume != null:
		var smoke := plume.get_node("Smoke") as MeshInstance3D
		rects.append(_on_screen(plume.global_transform
				* Transform3D(Basis.from_scale((smoke.mesh as BoxMesh).size), smoke.position)))
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			if rects[i].intersects(rects[j]):
				return true
	return false


## Where the unit box placed by [param box] (-0.5 to 0.5 each way) lies on the screen: the rectangle round its
## corners, or the whole screen when a corner is behind the camera (the eye in the box, or beside it).
func _on_screen(box: Transform3D) -> Rect2:
	var screen := Rect2(Vector2.ZERO, _camera.get_viewport().get_visible_rect().size)
	var out := Rect2()
	for corner in 8:
		var at := box * (Vector3(corner & 1, (corner >> 1) & 1, (corner >> 2) & 1) - HALF)
		if _camera.is_position_behind(at):
			return screen
		var seen := _camera.unproject_position(at)
		out = Rect2(seen, Vector2.ZERO) if corner == 0 else out.expand(seen)
	return out.intersection(screen)


## [param walls]' numbers into the pass, their parts into [param taking].
func _push_walls(view: Transform3D, walls: Array[Node3D], taking: Dictionary) -> void:
	var count := walls.size()
	var from_view: Array[Projection] = []
	var sizes := PackedVector4Array()
	var forms := PackedVector4Array()
	var suns := PackedVector4Array()
	var tints := PackedVector4Array()
	var tints_high := PackedVector4Array()
	var grounds := PackedVector4Array()
	var sun_tints := PackedVector4Array()
	var sparks := PackedVector4Array()
	var packed := false
	for k in WALLS:
		if k >= count:
			# Packed arrays are values: each appended to by name.
			from_view.append(Projection.IDENTITY)
			sizes.append(Vector4.ZERO)
			forms.append(Vector4.ZERO)
			suns.append(Vector4.ZERO)
			tints.append(Vector4.ZERO)
			tints_high.append(Vector4.ZERO)
			grounds.append(Vector4.ZERO)
			sun_tints.append(Vector4.ZERO)
			for j in SPARKS:
				sparks.append(Vector4.ZERO)
			continue
		var node: Node3D = walls[k]
		var part := node.get_child(0) as GeometryInstance3D
		var wall := part.material_override as ShaderMaterial
		from_view.append(Projection(node.global_transform.affine_inverse() * view))
		var size: Vector3 = _instance(part, "size", Vector3(8000.0, 1500.0, 3000.0))
		sizes.append(Vector4(size.x, size.y, size.z, _instance(part, "bottom_m", 0.0)))
		forms.append(Vector4(_instance(part, "wall_tall_m", 1500.0), _instance(part, "body", 0.4),
				_instance(part, "spent", 0.0), _instance(part, "strength", 1.0)))
		var sun: Vector3 = _instance(part, "sun_local", Vector3.UP)
		suns.append(Vector4(sun.x, sun.y, sun.z, _instance(part, "light", 1.0)))
		var tint: Color = _colour(_instance(part, "tint", Color(0.74, 0.60, 0.42)))
		tints.append(Vector4(tint.r, tint.g, tint.b, _instance(part, "open_air", 1.0)))
		var high: Color = _colour(_instance(part, "tint_high", Color(0.92, 0.88, 0.82)))
		var colour_on := int(_param(wall, "ground_colour_on", 0)) != 0
		tints_high.append(Vector4(high.r, high.g, high.b, 1.0 if colour_on else 0.0))
		var span: Vector2 = _param(wall, "ground_span", Vector2.ONE)
		var shift: Vector2 = _param(wall, "ground_shift", Vector2.ZERO)
		grounds.append(Vector4(span.x, span.y, shift.x, shift.y))
		var hue: Vector3 = _param(wall, "sun_tint", Vector3.ONE)
		sun_tints.append(Vector4(hue.x, hue.y, hue.z, 0.0))
		var lit: Variant = _param(wall, "sparks", null)
		for j in SPARKS:
			sparks.append(lit[j] if lit is PackedVector4Array and j < (lit as PackedVector4Array).size() else Vector4.ZERO)
		packed = _pack(k, _param(wall, "ground_map", null), _param(wall, "ground_colour", null)) or packed
		if k == 0:
			_material.set_shader_parameter("wall_billows", _param(wall, "billows", null))
			for key: String in WALL_SHARED:
				var value: Variant = _param(wall, key, null)
				if value != null:
					_material.set_shader_parameter("wall_" + key, value)
		taking[part.get_instance_id()] = part
	if packed:
		_ground_texture.update(_ground_image)
		_colour_texture.update(_colour_image)
	_material.set_shader_parameter("wall_count", count)
	_material.set_shader_parameter("wall_from_view", from_view)
	_material.set_shader_parameter("wall_size", sizes)
	_material.set_shader_parameter("wall_form", forms)
	_material.set_shader_parameter("wall_sun", suns)
	_material.set_shader_parameter("wall_tint", tints)
	_material.set_shader_parameter("wall_tint_high", tints_high)
	_material.set_shader_parameter("wall_ground_at", grounds)
	_material.set_shader_parameter("wall_sun_tint", sun_tints)
	_material.set_shader_parameter("wall_sparks", sparks)


## Wall [param k]'s ground maps into band k of the stacked ones, when they are new. True when anything was copied.
func _pack(k: int, height: Variant, colour: Variant) -> bool:
	var copied := false
	if height is Texture2D and height != _ground_of[k]:
		_ground_of[k] = height
		_band(_ground_image, (height as Texture2D).get_image(), k, GROUND_SIZE, Image.FORMAT_RF)
		copied = true
	if colour is Texture2D and colour != _colour_of[k]:
		_colour_of[k] = colour
		_band(_colour_image, (colour as Texture2D).get_image(), k, COLOUR_SIZE, Image.FORMAT_RGBF)
		copied = true
	return copied


## [param source] into band [param k] of [param stack]: as is when it has the band's size, else its first texel
## over the whole band (a wall's flat map before its ground is read, WallGround).
static func _band(stack: Image, source: Image, k: int, band: Vector2i, format: Image.Format) -> void:
	if source == null or source.is_empty():
		return
	if source.get_format() != format:
		source.convert(format)
	if source.get_size() == band:
		stack.blit_rect(source, Rect2i(Vector2i.ZERO, band), Vector2i(0, k * band.y))
	else:
		stack.fill_rect(Rect2i(Vector2i(0, k * band.y), band), source.get_pixel(0, 0))


## [param best]'s numbers into the pass (none when null), its smoke into [param taking].
func _push_plume(view: Transform3D, best: VolcanoPlume, taking: Dictionary) -> void:
	_material.set_shader_parameter("plume_on", best != null)
	if best == null:
		return
	var source: ShaderMaterial = best._mat
	for key: String in PLUME_COPIED:
		var value: Variant = source.get_shader_parameter(key)
		if value != null:
			_material.set_shader_parameter("plume_" + key, value)
	_material.set_shader_parameter("plume_from_view", Projection(best.global_transform.affine_inverse() * view))
	var smoke := best.get_node("Smoke") as MeshInstance3D
	_material.set_shader_parameter("plume_box_center", smoke.position)
	_material.set_shader_parameter("plume_box_size", (smoke.mesh as BoxMesh).size)
	taking[smoke.get_instance_id()] = smoke


## Off the cameras what is in [param taking]; back on them what was taken before and is not any more.
func _give_back(taking: Dictionary) -> void:
	for id: int in _taken.keys():
		if taking.has(id):
			continue
		var held: Array = _taken[id]
		if is_instance_valid(held[0]):
			(held[0] as GeometryInstance3D).layers = held[1]
		_taken.erase(id)
	# Off the cameras again every frame: whoever drew it may have put it back meanwhile.
	for id: int in taking:
		var part := taking[id] as GeometryInstance3D
		if not _taken.has(id):
			_taken[id] = [part, part.layers]
		part.layers = 0


static func _instance(part: GeometryInstance3D, key: String, fallback: Variant) -> Variant:
	var value: Variant = part.get_instance_shader_parameter(key)
	return value if value != null else fallback


static func _param(material: ShaderMaterial, key: String, fallback: Variant) -> Variant:
	var value: Variant = material.get_shader_parameter(key)
	return value if value != null else fallback


## A tint as the instances hold it: a Color, or a Vector3.
static func _colour(value: Variant) -> Color:
	if value is Vector3:
		return Color((value as Vector3).x, (value as Vector3).y, (value as Vector3).z)
	return value as Color
