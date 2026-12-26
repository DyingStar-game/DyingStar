class_name CrowdBody
extends RefCounted

## CLIENT: the light body of a look, for the citizens seen from a little way off (CrowdFar). Made once per look from its
## baked body (HumanBuilder.Baked), on a worker: one surface, a few thousand triangles (MID) or a few hundred (FAR), the
## colours of the skin and the clothes in the vertices, the hair as one volume instead of hundreds of thousands of strips.
## Its movements (CLIPS) are written once in a texture that crowd_body.gdshader reads: the walk costs the CPU nothing.
##
## Why not the baked body itself: a MultiMesh has ONE level of detail for all its instances, and the crowd surrounds the
## camera, so every citizen was drawn at the finest, a head of hair of 700 000 vertices included.

const SKIN_SHADER := preload("res://scenes/_universe/characters/crowd/crowd_skin.gdshader")
const CLOTH_SHADER := preload("res://scenes/_universe/characters/crowd/crowd_cloth.gdshader")
const SHADER := preload("res://scenes/_universe/characters/crowd/crowd_body.gdshader")
## The walk, then the ways of standing (CrowdLooks.idle_of picks one per citizen). The shader holds 16 at most.
## Then what the storm makes them do (CrowdLooks.clip_of; "crowd/...": crowd_gestures.gd).
const CLIPS: Array[StringName] = [&"Walk", &"Idle", &"Idle_LookAround", &"Idle_FoldArms", &"Idle_Talking", &"Idle_Tired", RUN,
		&"crowd/Shield", &"crowd/RunShield", &"crowd/Fall", &"crowd/Trip", &"crowd/Kneel", &"crowd/Angry", &"crowd/Press", &"Crouch_Idle",
		&"crowd/Dismay"]
const Gestures := preload("res://scenes/_universe/characters/crowd/crowd_gestures.gd")
const RUN := &"Jog_Fwd"
const STARTLED := &"Surprise"
const FRAMES_A_SECOND := 12.0
const MAX_FRAMES := 60
## Triangles kept per surface, at most about this many, in the two bodies: [a garment or a limb, the face].
const MID_TRIANGLES := [900, 1500]
const FAR_TRIANGLES := [170, 130]
## And in the close body, which wears the game's own pictures.
const CLOSE_TRIANGLES := [3000, 5000]
const CLOSE_HAIR_M := 0.011
## Size (m) of the cells the hair's volume is made of.
const MID_HAIR_M := 0.017
const FAR_HAIR_M := 0.034
## Textures are read at this size at most (px): a vertex takes the mean colour around it, not a seam's or a logo's.
const SAMPLED_PX := 128
const SKIN_DIR := CharacterMaterials.SKIN_DIR
## The face's vertices this near (m) to a brow, a lash or a beard take its colour.
const FACE_HAIR_CELL_M := 0.007
const HAIR_POINTS := 24000

## A few metres past the real people: a surface per garment and part of the skin, with the players' own pictures.
var close: ArrayMesh = null
var mid: ArrayMesh = null
## The close body's hair alone, in the frame of the head's bone, for the full characters (CrowdNear); null: no hair.
var wig: ArrayMesh = null
var far: ArrayMesh = null
## Of the mid and far bodies, and of the close one's hair.
var material: ShaderMaterial = null
## All that move with the plan (`progress`).
var materials: Array[ShaderMaterial] = []
var _worn: Array = []  # what each surface of the close body is (dressed on the main thread: _dress)

static var _done: Dictionary = {}  # shape hash and colours -> CrowdBody
static var _running: Dictionary = {}  # the same key -> [task, result holder]
static var _images: Dictionary = {}  # texture path -> Image (workers, one at a time: _image_lock)
static var _image_lock := Mutex.new()


## The light body of [param look], or null while it is being made (ask again at a later frame). Main thread.
static func request(look: CharacterAppearance) -> CrowdBody:
	var key: int = hash(look.to_bytes())
	if _done.has(key):
		return _done[key]
	if _running.has(key):
		var task: Array = _running[key]
		if not WorkerThreadPool.is_task_completed(task[0]):
			return null
		PerfTasks.wait(task[0], "crowd_body")
		_running.erase(key)
		if (task[1] as Array).is_empty():
			return null
		(task[1][0] as CrowdBody)._dress(look)
		_done[key] = task[1][0]
		return _done[key]
	var baked := HumanMeshCache.request(look, true)
	if baked == null or _running.size() >= HumanMeshCache.MAX_RUNNING:
		return null
	var holder: Array = []
	var bank: HumanBank = HumanMorph.shared().bank
	# A look of its own for the worker: to_bytes writes in the look it reads (canonicalise), and this function calls it on
	# [param look] at each frame. Shared, the worker now and then read half a look, had none, and the game crashed.
	var own := look.duplicate_appearance()
	_running[key] = [PerfTasks.add_task("crowd:body", func() -> void: holder.append(build(own, baked, bank)), false,
			"CrowdBody"), holder]
	return null


## The body of [param look] from its baked one (any thread).
static func build(look: CharacterAppearance, baked: HumanBuilder.Baked, bank: HumanBank) -> CrowdBody:
	var out := CrowdBody.new()
	var surfaces: Array = []  # what the two bodies are cut from: [arrays, lods, colour source, is a face]
	var marks: Dictionary = {}  # Vector3i -> Color: where the brows, lashes and beard lie on the face
	for pair: Array in [[baked.mesh, baked.surface_assets, false], [baked.far_head_mesh, baked.far_head_surface_assets, true]]:
		var mesh: ArrayMesh = pair[0]
		if mesh == null:
			continue
		for s in mesh.get_surface_count():
			var what: Variant = pair[1][s]
			var arrays := mesh.surface_get_arrays(s)
			if what is HumanAssetData and String((what as HumanAssetData).kind) != "garment":
				_mark(marks, arrays[Mesh.ARRAY_VERTEX], _hair_colour(what, look), what.kind == &"hair" and baked.hair_mesh != null,
						what.kind != &"eyelashes" and (what.kind != &"eyebrows" or look.brow_shade == 0))
			else:
				surfaces.append([arrays, _levels(mesh, s, arrays), what, pair[2]])
	var head: int = bank.bone_names.find("Head")
	var hair := _hair_points(baked, look, head)
	for level in 2:
		var cut := Cut.new()
		var kept: Array = MID_TRIANGLES if level == 0 else FAR_TRIANGLES
		for surface: Array in surfaces:
			_cut(cut, surface, look, marks, kept[1] if surface[3] else kept[0])
		if not hair.is_empty():
			_hair_volume(cut, hair, MID_HAIR_M if level == 0 else FAR_HAIR_M, head)
		if level == 0:
			out.mid = cut.mesh()
		else:
			out.far = cut.mesh()
	out.material = _poses(baked, bank, look)
	out._make_close(surfaces, marks, hair, head, baked.skin.get_bind_pose(head) if head >= 0 else Transform3D.IDENTITY)
	return out


## A body being put together: its vertices and triangles.
class Cut:
	extends RefCounted
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var bones := PackedByteArray()
	var weights := PackedByteArray()
	var colours := PackedByteArray()
	var darks := PackedByteArray()
	var index := PackedInt32Array()

	func add(at: Vector3, normal: Vector3, bone: PackedInt32Array, weight: PackedFloat32Array, colour: Color, kind: float,
			dark: Color = Color(0, 0, 0, 0)) -> int:
		points.append(at)
		normals.append(normal)
		for i in 4:
			bones.append(bone[i])
			weights.append(clampi(roundi(weight[i] * 255.0), 0, 255))
		colours.append(clampi(roundi(colour.r * 255.0), 0, 255))
		colours.append(clampi(roundi(colour.g * 255.0), 0, 255))
		colours.append(clampi(roundi(colour.b * 255.0), 0, 255))
		colours.append(clampi(roundi(kind * 255.0), 0, 255))
		for v: float in [dark.r, dark.g, dark.b, dark.a]:
			darks.append(clampi(roundi(v * 255.0), 0, 255))
		return points.size() - 1

	## The same as a plain mesh in the frame of the bone whose bind pose is [param bind]: its shade in the vertices' colour.
	func on_bone(bind: Transform3D) -> ArrayMesh:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = bind * points
		var turned := PackedVector3Array()
		var shades := PackedColorArray()
		for i in points.size():
			turned.append((bind.basis * normals[i]).normalized())
			shades.append(Color8(colours[i * 4], colours[i * 4 + 1], colours[i * 4 + 2]))
		arrays[Mesh.ARRAY_NORMAL] = turned
		arrays[Mesh.ARRAY_COLOR] = shades
		arrays[Mesh.ARRAY_INDEX] = index
		var out := ArrayMesh.new()
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return out

	func mesh() -> ArrayMesh:
		var out := ArrayMesh.new()
		add_to(out)
		return out

	func add_to(out: ArrayMesh, uv := PackedVector2Array(), tangents := PackedFloat32Array()) -> void:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = points
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_CUSTOM0] = bones
		arrays[Mesh.ARRAY_CUSTOM1] = weights
		arrays[Mesh.ARRAY_CUSTOM2] = colours
		arrays[Mesh.ARRAY_CUSTOM3] = darks
		arrays[Mesh.ARRAY_INDEX] = index
		if not uv.is_empty():
			arrays[Mesh.ARRAY_TEX_UV] = uv
		if tangents.size() == points.size() * 4:
			arrays[Mesh.ARRAY_TANGENT] = tangents
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
				(Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
				| (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
				| (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT)
				| (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT))


## The levels of detail of a surface, finest first: PackedInt32Array of triangles' vertices each.
static func _levels(mesh: ArrayMesh, surface: int, arrays: Array) -> Array:
	var out: Array = [arrays[Mesh.ARRAY_INDEX]]
	var wide: bool = (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() > 65536
	for lod: Dictionary in RenderingServer.mesh_get_surface(mesh.get_rid(), surface).get("lods", []):
		var bytes: PackedByteArray = lod["index_data"]
		if wide:
			out.append(bytes.to_int32_array())
			continue
		var index := PackedInt32Array()
		index.resize(bytes.size() >> 1)
		for i in index.size():
			index[i] = bytes.decode_u16(i * 2)
		out.append(index)
	return out


## The triangles of the coarsest level of [param surface] that still has about [param triangles].
static func _level(surface: Array, triangles: int) -> PackedInt32Array:
	var index: PackedInt32Array = surface[1][0]
	for level: PackedInt32Array in surface[1]:
		if index.size() <= triangles * 3 * 1.3:
			break
		if level.size() >= 3 and level.size() < index.size():
			index = level
	return index


## One surface of the baked body into [param cut], at the finest level that has about [param triangles] at most.
static func _cut(cut: Cut, surface: Array, look: CharacterAppearance, marks: Dictionary, triangles: int) -> void:
	var arrays: Array = surface[0]
	var index := _level(surface, triangles)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var paint := _paint(surface[2])
	var skin := paint.size() == 2
	var warm := look.skin_warmth - 0.5
	var warmth := Color(1.0 + warm * 0.1, 1.0 + warm * 0.02, 1.0 - warm * 0.3)
	var new_of: Dictionary = {}
	var inside := _inside(index, uv)
	for v in index:
		var n: int = new_of.get(v, -1)
		if n < 0:
			var colour := _mean(paint[0], inside[v])
			var dark := Color(0, 0, 0, 0)
			if skin:
				colour = (colour.srgb_to_linear() * warmth).linear_to_srgb()
				dark = (_mean(paint[1], inside[v]).srgb_to_linear() * warmth).linear_to_srgb()
				dark.a = 0.0
				var mark: Variant = marks.get(_cell(points[v], FACE_HAIR_CELL_M)) if surface[3] else null
				if mark != null and mark[1]:  # of the hair's colour: each citizen's own
					dark.a = (mark[0] as Color).a
				elif mark != null:
					colour = colour.lerp(mark[0], (mark[0] as Color).a)
					dark = Color(dark.lerp(mark[0], (mark[0] as Color).a), 0.0)
			n = cut.add(points[v], normals[v], bones.slice(v * 4, v * 4 + 4), weights.slice(v * 4, v * 4 + 4),
					colour, SKIN if skin else CLOTH, dark)
			new_of[v] = n
		cut.index.append(n)


## What a vertex is, for the shader (CUSTOM2's alpha).
const SKIN := 0.2
const CLOTH := 0.5
const HAIR := 0.8


## The close body: each garment and part of the skin with its own pictures (_dress), the hair as a finer volume.
func _make_close(surfaces: Array, marks: Dictionary, hair: PackedVector3Array, head: int, head_bind: Transform3D) -> void:
	close = ArrayMesh.new()
	for surface: Array in surfaces:
		var from: Array = surface[0]
		var index := _level(surface, CLOSE_TRIANGLES[1] if surface[3] else CLOSE_TRIANGLES[0])
		var points: PackedVector3Array = from[Mesh.ARRAY_VERTEX]
		var cut := Cut.new()
		var uv := PackedVector2Array()
		var tangents := PackedFloat32Array()
		var new_of: Dictionary = {}
		for v in index:
			var n: int = new_of.get(v, -1)
			if n < 0:
				var mark: Variant = marks.get(_cell(points[v], FACE_HAIR_CELL_M)) if surface[3] else null
				n = cut.add(points[v], from[Mesh.ARRAY_NORMAL][v], (from[Mesh.ARRAY_BONES] as PackedInt32Array).slice(v * 4, v * 4 + 4),
						(from[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array).slice(v * 4, v * 4 + 4),
						mark[0] if mark != null else Color(0, 0, 0), (mark[0] as Color).a if mark != null else 0.0,
						Color(0, 0, 0, 1.0 if mark != null and mark[1] else 0.0))
				uv.append(from[Mesh.ARRAY_TEX_UV][v])
				if from[Mesh.ARRAY_TANGENT] != null:
					tangents.append_array((from[Mesh.ARRAY_TANGENT] as PackedFloat32Array).slice(v * 4, v * 4 + 4))
				new_of[v] = n
			cut.index.append(n)
		cut.add_to(close, uv, tangents)
		_worn.append(surface[2])
	if not hair.is_empty():
		var cut := Cut.new()
		_hair_volume(cut, hair, CLOSE_HAIR_M, head)
		cut.add_to(close)
		wig = cut.on_bone(head_bind)
		_worn.append(null)


## The close body's materials (main thread: they are shared with the players' pictures).
func _dress(look: CharacterAppearance) -> void:
	materials = [material]
	for s in _worn.size():
		var what: Variant = _worn[s]
		if what == null:
			close.surface_set_material(s, material)
			continue
		var made := material.duplicate() as ShaderMaterial
		var garment := what as HumanAssetData if what is HumanAssetData else null
		if garment != null:
			made.shader = CLOTH_SHADER
			made.set_shader_parameter(&"albedo_texture", garment.albedo)
			if garment.normal != null:
				made.set_shader_parameter(&"normal_texture", garment.normal)
			if garment.ao != null:
				made.set_shader_parameter(&"ao_texture", garment.ao)
			var role := CharacterMaterials.garment_role(garment)
			made.set_shader_parameter(&"roughness", 0.88 if role == CharacterMaterials.Role.CLOTH else 0.6)
			made.set_shader_parameter(&"dyeable", role == CharacterMaterials.Role.CLOTH)
		else:
			made.shader = SKIN_SHADER
			var worn := CharacterMaterials.human_material(what, look, false) as ShaderMaterial
			for name: StringName in [&"albedo_light", &"albedo_dark", &"normal_texture", &"roughness_texture"]:
				if worn != null:
					made.set_shader_parameter(name, worn.get_shader_parameter(name))
			made.set_shader_parameter(&"warmth", look.skin_warmth)
		close.surface_set_material(s, made)
		materials.append(made)


## Per vertex, where to read its colour: a little inside each triangle around it. At the vertex itself there is often a seam,
## and past a seam another cloth's picture.
static func _inside(index: PackedInt32Array, uv: PackedVector2Array) -> Dictionary:
	var out: Dictionary = {}
	for i in range(0, index.size(), 3):
		var middle := (uv[index[i]] + uv[index[i + 1]] + uv[index[i + 2]]) / 3.0
		for k in 3:
			var v := index[i + k]
			var at: Array = out.get_or_add(v, [])
			at.append(uv[v].lerp(middle, 0.35))
			at.append(uv[v].lerp(middle, 0.7))
	return out


## The colour most of the points [param at] have in [param picture]: the one nearest to all the others, so that a logo's or a
## trim's is not mixed into the cloth's.
static func _mean(picture: Image, at: Array) -> Color:
	var colours: Array[Color] = []
	for uv: Vector2 in at:
		colours.append(_texel(picture, uv))
	var best := colours[0]
	var least := INF
	for c in colours:
		var sum := 0.0
		for d in colours:
			sum += absf(c.r - d.r) + absf(c.g - d.g) + absf(c.b - d.b)
		if sum < least:
			least = sum
			best = c
	return best


## What a surface is painted with: [light skin, dark skin] for a zone of the body, [albedo] for a garment.
static func _paint(what: Variant) -> Array:
	if what is HumanAssetData:
		return [_image((what as HumanAssetData).albedo)]
	var zone := String(what).to_lower()
	if not zone in ["face", "torso", "arms", "legs"]:
		return [null]
	return [_image(load(SKIN_DIR + "vitruvian_%s_light.webp" % zone)), _image(load(SKIN_DIR + "vitruvian_%s_dark.webp" % zone))]


## A texture's picture, small and readable (kept: a few garments and the skin dress a whole village).
static func _image(texture: Texture2D) -> Image:
	if texture == null:
		return null
	_image_lock.lock()
	var key: int = texture.get_rid().get_id()
	if not _images.has(key):
		_images[key] = _small(texture.get_image())
	var out: Image = _images[key]
	_image_lock.unlock()
	return out


static func _small(full: Image) -> Image:
	if full == null:
		return null
	# The mip of the wanted size, taken as it is: decompressing a 4K picture whole would take a hundred times longer.
	var size := full.get_size()
	var level := 0
	while maxi(size.x, size.y) > SAMPLED_PX and level < full.get_mipmap_count():
		level += 1
		size = Vector2i(maxi(size.x >> 1, 1), maxi(size.y >> 1, 1))
	var out := full
	if level > 0:
		var from := full.get_mipmap_offset(level)
		var to := full.get_mipmap_offset(level + 1) if level < full.get_mipmap_count() else full.get_data_size()
		out = Image.create_from_data(size.x, size.y, false, full.get_format(), full.get_data().slice(from, to))
	if out.is_compressed():
		out.decompress()
	return out


static func _texel(picture: Image, uv: Vector2) -> Color:
	if picture == null:
		return Color(0.35, 0.35, 0.35)
	return picture.get_pixel(clampi(int(fposmod(uv.x, 1.0) * picture.get_width()), 0, picture.get_width() - 1),
			clampi(int(fposmod(uv.y, 1.0) * picture.get_height()), 0, picture.get_height() - 1))


static func _cell(at: Vector3, size: float) -> Vector3i:
	return Vector3i(floori(at.x / size), floori(at.y / size), floori(at.z / size))


## The colour hairs give the skin they grow on (alpha: how much of it they hide).
static func _hair_colour(asset: HumanAssetData, look: CharacterAppearance) -> Color:
	match String(asset.kind):
		"eyelashes":
			return Color(0.06, 0.05, 0.05, 0.4)
		"eyebrows":
			return Color(look.brow_colour(), 0.6)
		"beard":
			return Color(look.hair_colour(), 0.8)
	return Color(look.hair_colour(), 0.85)


static func _mark(marks: Dictionary, points: PackedVector3Array, colour: Color, skip: bool, own: bool) -> void:
	if skip:
		return
	for i in range(0, points.size(), maxi(points.size() / 6000, 1)):
		marks[_cell(points[i], FACE_HAIR_CELL_M)] = [colour, own]


## Points of the hair as it is worn (its length kept), in the frame the body's vertices are in.
static func _hair_points(baked: HumanBuilder.Baked, look: CharacterAppearance, head: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	if baked.hair_mesh == null or head < 0:
		return out
	var place := baked.skin.get_bind_pose(head).affine_inverse() * baked.hair_transform
	var kept := lerpf(HumanAppearance.MIN_HAIR_KEPT, 1.0, look.hair_length)
	for s in baked.hair_mesh.get_surface_count():
		var arrays := baked.hair_mesh.surface_get_arrays(s)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var along: Variant = arrays[Mesh.ARRAY_CUSTOM0]
		var packed: bool = along is PackedByteArray and (along as PackedByteArray).size() == points.size() * 4
		# An odd stride: a strip's two sides alternate, and hairs all have the same number of points.
		for i in range(0, points.size(), maxi(points.size() / HAIR_POINTS, 1) | 1):
			if packed and float((along as PackedByteArray).decode_s8(i * 4 + 3)) / 127.0 > kept:
				continue
			out.append(place * points[i])
	return out


## The hair as one closed volume around its points: the cells they fall in, the inside filled, its skin smoothed
## (surface nets). [param cell] m: finer = nearer to the hairstyle, more triangles.
static func _hair_volume(cut: Cut, points: PackedVector3Array, cell: float, head: int) -> void:
	var lo := points[0]
	var hi := points[0]
	for p in points:
		lo = lo.min(p)
		hi = hi.max(p)
	lo -= Vector3.ONE * cell * 2.0
	var size := Vector3i(((hi - lo) / cell).ceil()) + Vector3i(2, 2, 2)
	var sx := size.x
	var sxy := size.x * size.y
	var count := sxy * size.z
	if count > 400000:
		return
	var full := PackedByteArray()  # 0 unknown, 1 hair, 2 outside
	full.resize(count)
	for p in points:
		var c := Vector3i((p - lo) / cell)
		full[c.x + c.y * sx + c.z * sxy] = 1
	var open := PackedInt32Array([0])
	full[0] = 2
	while not open.is_empty():
		var at: int = open[open.size() - 1]
		open.remove_at(open.size() - 1)
		var x := at % sx
		var y := (at / sx) % size.y
		var z := at / sxy
		for step: Array in [[x > 0, -1], [x < sx - 1, 1], [y > 0, -sx], [y < size.y - 1, sx], [z > 0, -sxy], [z < size.z - 1, sxy]]:
			if step[0] and full[at + int(step[1])] == 0:
				full[at + int(step[1])] = 2
				open.append(at + int(step[1]))
	# A vertex in each cube of 8 cells the skin passes through, at the mean of where it crosses the cube's edges.
	var corners: Array[int] = [0, 1, sx, sx + 1, sxy, sxy + 1, sxy + sx, sxy + sx + 1]
	var vertex_of: Dictionary = {}
	var bone := PackedInt32Array([head, 0, 0, 0])
	var weight := PackedFloat32Array([1.0, 0.0, 0.0, 0.0])
	for z in size.z - 1:
		for y in size.y - 1:
			for x in sx - 1:
				var at := x + y * sx + z * sxy
				var mask := 0
				for k in 8:
					if full[at + corners[k]] != 2:
						mask |= 1 << k
				if mask == 0 or mask == 255:
					continue
				var mean := Vector3.ZERO
				var out := Vector3.ZERO
				var crossings := 0
				for k in 8:
					var corner := Vector3(k & 1, (k >> 1) & 1, (k >> 2) & 1)
					out += (corner - Vector3(0.5, 0.5, 0.5)) * (-1.0 if mask & (1 << k) else 1.0)
					for bit: int in [1, 2, 4]:
						if k & bit == 0 and ((mask >> k) & 1) != ((mask >> (k | bit)) & 1):
							mean += corner + Vector3(bit & 1, (bit >> 1) & 1, (bit >> 2) & 1) * 0.5
							crossings += 1
				mean /= crossings
				# Locks: a little lighter or darker from one place to the next.
				var shade := 0.82 + 0.36 * float(CrowdPlan.mix(at, 7) & 0xFF) / 255.0
				var normal := out.normalized() if out.length_squared() > 1e-6 else Vector3.UP
				# Drawn in by almost half a cell: the cells hold the hair whole, their skin stands outside it.
				vertex_of[at] = cut.add(lo + (Vector3(x, y, z) + mean + Vector3(0.5, 0.5, 0.5) - normal * 0.4) * cell,
						normal, bone, weight,
						Color(shade, shade, shade).linear_to_srgb(), HAIR)
	# A quad across each edge between a full cell and an open one, joining the four cubes around it.
	for at: int in vertex_of:
		for axis in 3:
			var step: int = [1, sx, sxy][axis]
			var u: int = [sx, sxy, 1][axis]
			var v: int = [sxy, 1, sx][axis]
			var inside: bool = full[at] != 2
			if inside == (full[at + step] != 2):
				continue
			var a: int = vertex_of.get(at, -1)
			var b: int = vertex_of.get(at - u, -1)
			var c: int = vertex_of.get(at - u - v, -1)
			var d: int = vertex_of.get(at - v, -1)
			if a < 0 or b < 0 or c < 0 or d < 0:
				continue
			# Front faces are clockwise: turned so that each looks out of the hair.
			cut.index.append_array(PackedInt32Array([a, b, c, a, c, d] if not inside else [a, c, b, a, d, c]))


## The material of the body: CLIPS as the matrices that carry each bone's vertices, a line a frame.
static func _poses(baked: HumanBuilder.Baked, bank: HumanBank, look: CharacterAppearance) -> ShaderMaterial:
	var bones := bank.bone_names.size()
	var parents := PackedInt32Array()
	var rest: Array[Transform3D] = []  # of each bone in its parent's frame
	var binds: Array[Transform3D] = []
	for b in bones:
		parents.append(bank.bone_names.find(bank.bone_parents[b]))
		rest.append(baked.rests[parents[b]].affine_inverse() * baked.rests[b] if parents[b] >= 0 else baked.rests[b])
		binds.append(baked.skin.get_bind_pose(b))
	var rows := PackedFloat32Array()
	var clips := PackedVector4Array()
	var line := 0
	for clip in CLIPS:
		var animation: Animation = Gestures.animation(clip)
		var frames := clampi(roundi(animation.length * FRAMES_A_SECOND), 2, MAX_FRAMES)
		clips.append(Vector4(line, frames, frames / animation.length, 0.0))
		line += frames
		var turn_of := PackedInt32Array()
		var place_of := PackedInt32Array()
		for b in bones:
			turn_of.append(-1)
			place_of.append(-1)
		for t in animation.get_track_count():
			var b := bank.bone_names.find(animation.track_get_path(t).get_concatenated_subnames())
			if b < 0:
				continue
			if animation.track_get_type(t) == Animation.TYPE_ROTATION_3D:
				turn_of[b] = t
			elif animation.track_get_type(t) == Animation.TYPE_POSITION_3D:
				place_of[b] = t
		for frame in frames:
			var time := animation.length * frame / frames
			var posed: Array[Transform3D] = []
			for b in bones:
				var local := rest[b]
				if turn_of[b] >= 0:
					local.basis = Basis(animation.rotation_track_interpolate(turn_of[b], time))
				if place_of[b] >= 0:
					local.origin = animation.position_track_interpolate(place_of[b], time) * baked.hips_height
				posed.append(posed[parents[b]] * local if parents[b] >= 0 else local)
				var m := posed[b] * binds[b]
				rows.append_array(PackedFloat32Array([m.basis.x.x, m.basis.y.x, m.basis.z.x, m.origin.x,
						m.basis.x.y, m.basis.y.y, m.basis.z.y, m.origin.y, m.basis.x.z, m.basis.y.z, m.basis.z.z, m.origin.z]))
	var picture := Image.create_from_data(bones * 3, line, false, Image.FORMAT_RGBAF, rows.to_byte_array())
	var out := ShaderMaterial.new()
	out.shader = SHADER
	out.set_shader_parameter(&"poses", ImageTexture.create_from_image(picture))
	while clips.size() < 16:
		clips.append(clips[1])
	out.set_shader_parameter(&"clips", clips)
	var dyes := PackedVector3Array()
	for tint in GarmentTint.DYES.size() + 1:
		dyes.append(GarmentTint.vector(tint))
	var hairs := PackedColorArray()
	for k in CrowdLooks.HAIRS.size():
		hairs.append(CrowdLooks.coloured(look, 16 * k).hair_colour())
	var tones := PackedFloat32Array()
	for k in CrowdLooks.SKINS.size():
		tones.append(CrowdLooks.coloured(look, 256 * k).skin_tone)
	out.set_shader_parameter(&"dyes", dyes)
	out.set_shader_parameter(&"hairs", hairs)
	out.set_shader_parameter(&"tones", tones)
	return out
