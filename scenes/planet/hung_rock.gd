@tool
extends Node3D
## The rock hung on a terrain chunk's own node, in front of its ground (CanalWalls, PlateauBlocks, CanyonBlocks): its meshes
## wear the chunk's material and are told what the chunk's shader is told.

const PARAMETERS := [&"chunk_origin_mod", &"chunk_center_local", &"chunk_pitch_m"]
## The one that changes once the chunk is there: where the star is.
const STAR := &"star_dir_world"
const CHECK_S := 0.2

const ChunkWork := preload("res://scenes/planet/chunk_work.gd")
const STAND_IN_GROUND := preload("res://scenes/planet/stand_in_ground.gd")

var _chunk: MeshInstance3D
var _star: Variant
var _wait := 0.0


## The share [param step] of the way back to where a mesh started, as drawn: without a jerk at either end.
static func eased(step: float) -> float:
	return step * step * (3.0 - 2.0 * step)


## [param mesh] hung as the chunk's own ground, [param morph] of the way back to where it starts (lod_morph).
func _hung(mesh: ArrayMesh, morph: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = STAND_IN_GROUND.ground_of(_chunk)
	mi.layers = _chunk.layers
	for p: StringName in PARAMETERS:
		mi.set_instance_shader_parameter(p, _chunk.get_instance_shader_parameter(p))
	mi.set_instance_shader_parameter(STAR, _chunk.get_instance_shader_parameter(STAR))
	mi.set_instance_shader_parameter("nova_palette", _chunk.get_instance_shader_parameter("nova_palette"))
	mi.set_instance_shader_parameter(&"lod_morph", morph)
	add_child(mi)
	return mi


## The star has moved since the last look: all of them are told.
func _turn_to_star() -> void:
	var star: Variant = _chunk.get_instance_shader_parameter(STAR)
	if star == _star:
		return
	_star = star
	for mi: MeshInstance3D in get_children():
		mi.set_instance_shader_parameter(STAR, star)


## The arrays of a mesh as the terrain's shader reads them, CUSTOM0 to 3 in the formats its chunks have.
static func _mesh_from(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, colours: PackedColorArray,
		uvs: Variant, offsets: PackedFloat32Array, steps: PackedByteArray, weights: PackedByteArray, uv2s: Variant = null) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_CUSTOM0] = offsets
	arrays[Mesh.ARRAY_CUSTOM2] = steps
	arrays[Mesh.ARRAY_CUSTOM3] = weights
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			(Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
			| (Mesh.ARRAY_CUSTOM_RGBA_HALF << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT)
			| (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT))
	return mesh
