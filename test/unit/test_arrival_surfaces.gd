extends GutTest
## What the arrival on a planet draws in materials no scene names is compiled ahead (ArrivalSurfaces), on meshes of the
## very vertex formats the game draws them in: a format off, and the pipeline is another one, compiled in the intro.

const Surfaces := preload("res://scenes/globals/arrival_surfaces.gd")
## The bits of a format that say which version of Godot packed it.
const FORMAT_VERSION := 0xff << 35
## Formats listed in a real arrival on tarsis_3 (2026-12-16): [shader, format]. Without the index bit: a pipeline does not
## depend on it.
const DRAWN: Array = [
	["terrain_biome_nova", 34361832447], ["terrain_biome_nova", 34361373567], ["terrain_biome_nova", 34361365375],
	["dm_roche", 34359742479], ["dm_roche", 34359742471], ["nova_rock", 34359742487], ["nova_rock", 34896613399],
	["rocky_ground", 34359742487], ["rocky_ground", 34359738399],
	["terrain_blend", 34359742487], ["terrain_blend", 34896613399], ["terrain_blend", 34359742495],
]


func test_what_an_arrival_draws_is_put_out_in_its_own_vertex_formats() -> void:
	var listed: Dictionary = {}
	for entry: Array in Surfaces.warm_surfaces():
		assert_true(entry[0] is Mesh, "a mesh")
		for material: ShaderMaterial in entry[1]:
			assert_not_null(material.shader, "a shader")
			if entry[0] is ArrayMesh:
				var file := material.shader.resource_path.get_file().get_basename()
				listed["%s %d" % [file, (entry[0] as ArrayMesh).surface_get_format(0) & ~Mesh.ARRAY_FORMAT_INDEX]] = true
	for row: Array in DRAWN:
		assert_has(listed, "%s %d" % [row[0], int(row[1]) & ~Mesh.ARRAY_FORMAT_INDEX])


func test_a_mesh_is_made_in_the_format_asked_for() -> void:
	for format: int in [Surfaces.V, Surfaces.VUC, Surfaces.VU | Surfaces.COMPRESSED, Surfaces.CHUNK | Surfaces.SKIRT,
			Surfaces.CHUNK | Surfaces.SKIRT_CRACKS | Surfaces.ROCKS]:
		var made: int = Surfaces.Formats.mesh_of(format).surface_get_format(0)
		assert_eq(made & ~FORMAT_VERSION, format)


func test_the_volcano_s_meshes_are_in_the_formats_put_out() -> void:
	VolcanoStoneField.warm_surfaces()
	var rocks: Array = [VolcanoStoneField._shared_flying_mesh, VolcanoStoneField._shared_meshes[0]]
	for rock: ArrayMesh in rocks:
		assert_eq(rock.surface_get_format(0) & ~FORMAT_VERSION, Surfaces.VU, "a stone's")
	var field: VolcanoStoneField = add_child_autofree(VolcanoStoneField.new(VolcanoPlumeModel.new(), Callable()))
	assert_eq(field._trails.multimesh.mesh.surface_get_format(0) & ~FORMAT_VERSION, Surfaces.RIBBON, "a trail's")


func test_the_warm_up_loads_it() -> void:
	assert_has(Warmup.RUNTIME_SURFACES, "res://scenes/globals/arrival_surfaces.gd")
	for entry: Array in Surfaces.IN_CODE:
		assert_string_contains(str((load(entry[0]) as GDScript).get_script_constant_map().get("SHADER", "")), "shader_type")
	for path: String in Warmup.INTRO_SCENES:
		assert_true(ResourceLoader.exists(path), path)
