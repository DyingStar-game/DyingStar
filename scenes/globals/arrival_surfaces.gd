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

const Formats := preload("res://scenes/globals/surface_formats.gd")
const V := Formats.V
const VU := Formats.VU
const VC := Formats.VC
const VUC := Formats.VUC
const RIBBON := Formats.RIBBON
const COMPRESSED := Formats.COMPRESSED
const CHUNK := Formats.CHUNK
const SKIRT := Formats.SKIRT
const SKIRT_CRACKS := Formats.SKIRT_CRACKS
const ROCKS := Formats.ROCKS

const NOVA_GROUND := preload("res://assets/_universe/environment/terrain/terrain_biome_nova.gdshader")
const STAND_IN_GROUND := preload("res://scenes/planet/stand_in_ground.gd")
const GROUND_FRINGE := preload("res://assets/_universe/_shared/shaders/terrain_blend.gdshader")
## [shader, [vertex formats]].
const BY_FORMAT: Array = [
	[NOVA_GROUND, [CHUNK | SKIRT, CHUNK | SKIRT_CRACKS, CHUNK | SKIRT | ROCKS, CHUNK | SKIRT_CRACKS | ROCKS]],
	# The massifs and the volcanoes (DmFineField): its tiles, and the joins between them.
	[preload("res://scenes/planet/volcano/dm_roche.gdshader"), [VC, V]],
	# (A Dying Mountain massif has its own shaders since: world_surfaces.gd, with everything the arrival does not show.)
	[preload("res://scenes/planet/nova/nova_rock.gdshader"), [VU, VU | COMPRESSED, VC, VC | COMPRESSED]],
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
			out.append([Formats.mesh_of(format), [material]])
			if entry[0] == NOVA_GROUND:
				out.append([Formats.mesh_of(format), [_material(STAND_IN_GROUND.shader_of(NOVA_GROUND))]])
	for entry: Array in BY_PRIMITIVE:
		out.append([ClassDB.instantiate(entry[1]) as Mesh, [_material(entry[0])]])
	for entry: Array in IN_CODE:
		if not ResourceLoader.exists(entry[0]):
			continue  # the intro's folder may be taken out of the game (GameOrchestrator.has_intro)
		out.append([Formats.mesh_of(entry[1]), [_material(Formats.shader_in(load(entry[0]), "SHADER"))]])
	return out


static func _material(shader: Shader) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = shader
	return material
