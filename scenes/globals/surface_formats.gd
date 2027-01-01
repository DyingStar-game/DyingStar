extends RefCounted
## The vertex formats the warm-up compiles shaders for (ArrivalSurfaces, WorldSurfaces), and a small mesh in any of them: a
## pipeline belongs to a shader, a vertex format and a kind of primitive, whatever the mesh looks like.

const V := Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TANGENT | Mesh.ARRAY_FORMAT_INDEX
const VU := V | Mesh.ARRAY_FORMAT_TEX_UV
const VC := V | Mesh.ARRAY_FORMAT_COLOR
const VUC := VU | Mesh.ARRAY_FORMAT_COLOR
## A ribbon laid flat by its shader: no normals.
const RIBBON := Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_INDEX
const COMPRESSED := Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
## A chunk's base surface (PlanetChunk): both UVs, colours, the LOD morph, Nova's weights; its skirt offsets with or
## without the crack paint's weight, its rock field or not.
const CHUNK := VUC | Mesh.ARRAY_FORMAT_TEX_UV2 \
		| Mesh.ARRAY_FORMAT_CUSTOM2 | (Mesh.ARRAY_CUSTOM_RGBA_HALF << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT) \
		| Mesh.ARRAY_FORMAT_CUSTOM3 | (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)
const SKIRT := Mesh.ARRAY_FORMAT_CUSTOM0 | (Mesh.ARRAY_CUSTOM_RGB_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
const SKIRT_CRACKS := Mesh.ARRAY_FORMAT_CUSTOM0 | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
const ROCKS := Mesh.ARRAY_FORMAT_CUSTOM1 | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
## Meta on a shader that has no file: the script its text is written in.
const SOURCE_META := &"warmup_source"
## The points of a mesh_of: two triangles, or three lines.
const POINTS: int = 6


## A mesh in vertex format [param format] (Mesh.ARRAY_FORMAT_*, the custom channels' types, and
## ARRAY_FLAG_COMPRESS_ATTRIBUTES), drawn as [param primitive]: what its pipelines depend on, not what it looks like. Pure.
static func mesh_of(format: int, primitive := Mesh.PRIMITIVE_TRIANGLES) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
	if format & Mesh.ARRAY_FORMAT_NORMAL:
		var normals := PackedVector3Array()
		normals.resize(POINTS)
		normals.fill(Vector3.BACK)
		arrays[Mesh.ARRAY_NORMAL] = normals
	if format & Mesh.ARRAY_FORMAT_TANGENT:
		arrays[Mesh.ARRAY_TANGENT] = PackedFloat32Array([1, 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1])
	if format & Mesh.ARRAY_FORMAT_COLOR:
		var colours := PackedColorArray()
		colours.resize(POINTS)
		colours.fill(Color.WHITE)
		arrays[Mesh.ARRAY_COLOR] = colours
	var uv := PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN, Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN])
	if format & Mesh.ARRAY_FORMAT_TEX_UV:
		arrays[Mesh.ARRAY_TEX_UV] = uv
	if format & Mesh.ARRAY_FORMAT_TEX_UV2:
		arrays[Mesh.ARRAY_TEX_UV2] = uv
	if format & Mesh.ARRAY_FORMAT_INDEX:
		arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 3, 4, 5])
	var flags: int = format & COMPRESSED
	for channel in 4:
		if not format & (Mesh.ARRAY_FORMAT_CUSTOM0 << channel):
			continue
		var shift: int = Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT + channel * Mesh.ARRAY_FORMAT_CUSTOM_BITS
		var kind: int = (format >> shift) & Mesh.ARRAY_FORMAT_CUSTOM_MASK
		flags |= kind << shift
		arrays[Mesh.ARRAY_CUSTOM0 + channel] = _custom(kind)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(primitive, arrays, [], {}, flags)
	return mesh


## POINTS vertices' worth of zeros in custom channel type [param kind].
static func _custom(kind: int) -> Variant:
	match kind:
		Mesh.ARRAY_CUSTOM_RGBA8_UNORM, Mesh.ARRAY_CUSTOM_RGBA8_SNORM, Mesh.ARRAY_CUSTOM_RG_HALF:
			return _zeros(4 * POINTS)
		Mesh.ARRAY_CUSTOM_RGBA_HALF:
			return _zeros(8 * POINTS)
	var floats := PackedFloat32Array()
	floats.resize(POINTS * (kind - Mesh.ARRAY_CUSTOM_R_FLOAT + 1))
	return floats


static func _zeros(bytes: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(bytes)
	return out


## The shader whose text is [param script]'s constant [param constant].
static func shader_in(script: Resource, constant: String) -> Shader:
	var shader := Shader.new()
	shader.code = str((script as GDScript).get_script_constant_map()[constant])
	shader.set_meta(SOURCE_META, script.resource_path)
	return shader
