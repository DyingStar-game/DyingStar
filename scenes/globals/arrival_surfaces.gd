class_name ArrivalSurfaces
extends RefCounted
## What the arrival on a planet draws in materials no scene names -- the ground, the massifs' rock, the dust, the
## shuttle's fire -- for the warm-up (Warmup.RUNTIME_SURFACES) to compile ahead. Left out, they compiled when first
## seen: the ground alone froze the intro 9 s and the massifs' rock 3.7 s on 16 threads, after a warm-up run to its
## end (2026-12-16).
##
## A pipeline belongs to a shader AND a vertex format: each shader is put out on a small mesh of every format the
## game gives it (mesh_of). The formats are those of the code that builds the real meshes, checked against a real arrival
## in test_arrival_surfaces.gd.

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

const NOVA_GROUND := preload("res://assets/_universe/environment/terrain/terrain_biome_nova.gdshader")
const STAND_IN_GROUND := preload("res://scenes/planet/stand_in_ground.gd")
const GROUND_FRINGE := preload("res://assets/_universe/_shared/shaders/terrain_blend.gdshader")
## [shader, [vertex formats]].
const BY_FORMAT: Array = [
	[NOVA_GROUND, [CHUNK | SKIRT, CHUNK | SKIRT_CRACKS, CHUNK | SKIRT | ROCKS, CHUNK | SKIRT_CRACKS | ROCKS]],
	# The massifs and the volcanoes (DmFineField): its tiles, and the joins between them.
	[preload("res://scenes/planet/volcano/dm_roche.gdshader"), [VC, V]],
	[preload("res://scenes/planet/nova/nova_rock.gdshader"), [VU, VU | COMPRESSED]],
	# A volcano: its flying stones, those that landed, their trails, the lava on its flanks (VolcanoStoneField,
	# VolcanoVentGlow). All made as it comes into reach, 2 s in that frame.
	[preload("res://assets/_universe/environment/terrain/volcano/stones.gdshader"), [VU]],
	[preload("res://assets/_universe/environment/terrain/volcano/rock.gdshader"), [VU]],
	[preload("res://assets/_universe/environment/terrain/volcano/trails.gdshader"), [RIBBON]],
	[preload("res://assets/_universe/environment/terrain/volcano/flank_lava.gdshader"), [RIBBON]],
	# The roads' verges, and the bridges' decks.
	[preload("res://assets/_universe/environment/terrain/rocky_ground.gdshader"), [VU, VUC]],
	# The fringe of ground at the foot of what stands on it (TerrainBlend), an overlay of every kind of prop.
	[GROUND_FRINGE, [VU, VU | COMPRESSED, VUC, VUC | COMPRESSED]],
]
## [shader, a primitive mesh's class]: drawn on Godot's own meshes, whose format is theirs.
const BY_PRIMITIVE: Array = [
	[preload("res://scenes/_universe/environment/aerial_perspective.gdshader"), &"QuadMesh"],
	[preload("res://scenes/_universe/environment/medium.gdshader"), &"QuadMesh"],
	[preload("res://scenes/planet/weather/dust_wall_volume.gdshader"), &"BoxMesh"],
	[preload("res://scenes/planet/weather/dust_bolt.gdshader"), &"QuadMesh"],
	[preload("res://scenes/planet/weather/dust_devil.gdshader"), &"CylinderMesh"],
	[preload("res://assets/_universe/environment/terrain/volcano/plume.gdshader"), &"BoxMesh"],
	[preload("res://assets/_universe/environment/terrain/volcano/vent_halo.gdshader"), &"SphereMesh"],
	[GROUND_FRINGE, &"BoxMesh"],
]
## Scripts whose shader is written in their code (SHADER): the same text gives the same compiled shader.
const IN_CODE: Array = [
	["res://levels/intro_shuttle/engine_flames.gd", VU],
	["res://levels/intro_shuttle/reentry_plasma.gd", VU | COMPRESSED],
	["res://levels/intro_shuttle/reentry_plasma.gd", VUC | COMPRESSED],
]


## [mesh, [material]] of each, as Warmup.meshes_of lists a scene's.
static func warm_surfaces() -> Array:
	var out: Array = []
	for entry: Array in BY_FORMAT:
		var material := _material(entry[0])
		for format: int in entry[1]:
			out.append([mesh_of(format), [material]])
			if entry[0] == NOVA_GROUND:
				out.append([mesh_of(format), [_material(STAND_IN_GROUND.shader_of(NOVA_GROUND))]])
	for entry: Array in BY_PRIMITIVE:
		out.append([ClassDB.instantiate(entry[1]) as Mesh, [_material(entry[0])]])
	for entry: Array in IN_CODE:
		if not ResourceLoader.exists(entry[0]):
			continue  # the intro's folder may be taken out of the game (GameOrchestrator.has_intro)
		var shader := Shader.new()
		shader.code = str((load(entry[0]) as GDScript).get_script_constant_map()["SHADER"])
		out.append([mesh_of(entry[1]), [_material(shader)]])
	return out


static func _material(shader: Shader) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = shader
	return material


## A triangle in vertex format [param format] (Mesh.ARRAY_FORMAT_*, the custom channels' types, and
## ARRAY_FLAG_COMPRESS_ATTRIBUTES): what its pipelines depend on, not what it looks like. Pure.
static func mesh_of(format: int) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
	if format & Mesh.ARRAY_FORMAT_NORMAL:
		arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	if format & Mesh.ARRAY_FORMAT_TANGENT:
		arrays[Mesh.ARRAY_TANGENT] = PackedFloat32Array([1, 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1])
	if format & Mesh.ARRAY_FORMAT_COLOR:
		arrays[Mesh.ARRAY_COLOR] = PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE])
	var uv := PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN])
	if format & Mesh.ARRAY_FORMAT_TEX_UV:
		arrays[Mesh.ARRAY_TEX_UV] = uv
	if format & Mesh.ARRAY_FORMAT_TEX_UV2:
		arrays[Mesh.ARRAY_TEX_UV2] = uv
	if format & Mesh.ARRAY_FORMAT_INDEX:
		arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var flags: int = format & COMPRESSED
	for channel in 4:
		if not format & (Mesh.ARRAY_FORMAT_CUSTOM0 << channel):
			continue
		var shift: int = Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT + channel * Mesh.ARRAY_FORMAT_CUSTOM_BITS
		var kind: int = (format >> shift) & Mesh.ARRAY_FORMAT_CUSTOM_MASK
		flags |= kind << shift
		arrays[Mesh.ARRAY_CUSTOM0 + channel] = _custom(kind)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
	return mesh


## Three vertices' worth of zeros in custom channel type [param kind].
static func _custom(kind: int) -> Variant:
	match kind:
		Mesh.ARRAY_CUSTOM_RGBA8_UNORM, Mesh.ARRAY_CUSTOM_RGBA8_SNORM, Mesh.ARRAY_CUSTOM_RG_HALF:
			return _zeros(12)
		Mesh.ARRAY_CUSTOM_RGBA_HALF:
			return _zeros(24)
	var floats := PackedFloat32Array()
	floats.resize(3 * (kind - Mesh.ARRAY_CUSTOM_R_FLOAT + 1))
	return floats


static func _zeros(bytes: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(bytes)
	return out
